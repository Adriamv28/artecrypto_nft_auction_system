use ArteCryptoFinal

--Creacion del procedimiento encargado de cerrar las subastas que puedan seguir activas
ALTER PROCEDURE dbo.sp_CloseAuctionBatch 
as
BEGIN
	declare @max_to_close INT = 50

	--Set Nocount on;
	Set Xact_Abort on;

	declare @closed int = 0;
	--El proceso se repetira hasta que se alcance el maximo determinado para un lote
	while (@closed < @max_to_close)
	BEGIN
		BEGIN TRY
			BEGIN TRAN;
			--Variables para guardar la informacion de la subasta a cerrar
			declare @auction_id int, @nft_id int

			--1. Tomar una subasta que siga activa vencida, y bloquearla mientras esta es cerrada
			Select TOP (1) @auction_id = a.auction_id, @nft_id = a.nft_id
			from Auction a --With (UPDLOCK, HOLDLOCK)
			Inner Join AuctionStatus s on s.auction_status_id = a.auction_status_id
			where a.end_time <= GETDATE()
				AND s.code = 'ACTIVE'					--Verificar que la subasta siga activa
			order by a.end_time ASC, a.auction_id ASC	--Intentar obtener los mas antiguos primero

			--Si el auction_id es nulo es porque ya no existen mas subastas por cerrar
			If (@auction_id is null)
			BEGIN
				Rollback;
				Break;		--No hay mas subastas por cerrar
			END

			--2. Obtener los datos del ganador si existiera
			declare @winner_bid_id int, @final_price decimal (18,8), @winner_user_id int

			Select @winner_bid_id = b.bid_id, @final_price = b.amount_eth, @winner_user_id = b.bidder_id 
			from Bid b
			Inner Join BidStatus s on s.bid_status_id = b.bid_status_id
			where b.auction_id = @auction_id
				AND s.code = 'HIGHEST'
			order by b.amount_eth DESC, b.placed_at ASC			--Por si algo con el status no funcionara, esto asegura que sea la correcta

			--Obtener que numero es el status finished
			DECLARE @st_FINISHED SMALLINT = (SELECT auction_status_id FROM dbo.AuctionStatus WHERE code='FINISHED');
			IF @st_FINISHED IS NULL THROW 62010, 'Catálogo AuctionStatus no tiene FINISHED.', 1;


			--3. Si no tuviera ofertas solo cerrar la subasta y notificar con el email
			If (@winner_bid_id is null)
			BEGIN
				--Cerrar la subasta
				update a
				Set auction_status_id = @st_FINISHED,
					closed_at = GETDATE()
				from Auction a
				where a.auction_id = @auction_id

				--Aqui colocar el insert a la tabla de correros
				declare @artist_id INT, @nft_name VARCHAR(200);
				SELECT @artist_id = n.artist_id, @nft_name = n.name
				FROM dbo.NFT AS n
				WHERE n.nft_id = @nft_id;

				-- Email al artista: subasta cerró sin ofertas
				INSERT dbo.EmailLog(user_id, template, subject, body, ref_table, ref_id)
				VALUES (
				  @artist_id,
				  'AUCTION_CLOSED_NO_BIDS',
				  'Tu subasta cerró sin ofertas',
				  CONCAT(N'La subasta de "', @nft_name, N'" (Auction ID ', @auction_id, N') cerró sin ofertas.'),
				  'Auction', @auction_id
				);


				COMMIT;
				Set @closed += 1
				CONTINUE;
			END

			--4. Si existe un ganador, actualizamos estados 
			--Obtener datos de catalogos
			declare @bs_WINNER    SMALLINT = (SELECT bid_status_id  FROM dbo.BidStatus  WHERE code='WINNER'),
					@hs_CAPTURED  SMALLINT = (SELECT hold_status_id FROM dbo.HoldStatus WHERE code='CAPTURED');

			--Marcar la subasta como Finalizada y colocar el ID de la puja ganadora
			update a
			Set auction_status_id = @st_FINISHED,
				winner_bid_id = @winner_bid_id,
				closed_at = GETDATE()
			from Auction a
			where a.auction_id = @auction_id

			--Colocar el status del bid ganador como WINNER
			update b
			Set bid_status_id = @bs_WINNER
			from Bid b
			where b.bid_id = @winner_bid_id

			--Cambiar el hold del ganador de ACTIVE a CAPTURED (no modifica nada en el saldo)
			update wh
			Set hold_status_id = @hs_CAPTURED
			from WalletHold wh
			Inner Join HoldStatus hs on hs.hold_status_id = wh.hold_status_id
			where wh.bid_id = @winner_bid_id
				AND hs.code = 'ACTIVE'
			--Los holds de perdedores no es necesario actualizarlos ya que esto se hace al ingresar una nueva puja

			--5. Contabilidad: charge ganador y pago al artista
			declare @artist2_id int, @artist_wallet_id int, @winner_wallet_id int, @nft2_name varchar(200)

			--Obtener datos del nft y su artista
			Select @artist2_id = n.artist_id, @nft2_name = n.name
			from NFT n
			where n.nft_id = @nft_id

			--Obtener wallets 
			Select @artist_wallet_id = w.wallet_id from Wallet w where w.user_id = @artist2_id;
			Select @winner_wallet_id = w.wallet_id from Wallet w where w.user_id = @winner_user_id;

			declare @tt_PAY_ARTIST     SMALLINT = (SELECT txn_type_id FROM dbo.TxnType WHERE code='PAY_ARTIST'),
					@tt_AUCTION_CHARGE SMALLINT = (SELECT txn_type_id FROM dbo.TxnType WHERE code='AUCTION_CHARGE');
			
			--Winner Charge (Retiro de fondos del ganador)			
			Insert WalletTxn
			values (@winner_wallet_id, @tt_AUCTION_CHARGE, @final_price, GETDATE(), Null, @winner_bid_id)

			--Pago al artista (Sumar al balance y insertar la txn)
			Update w
			Set available_balance += @final_price
			from Wallet w
			where w.user_id = @artist_wallet_id

			Insert WalletTxn
			Values (@artist_wallet_id, @tt_PAY_ARTIST, @final_price, GETDATE(), @auction_id, Null);


			--6. Propiedad, insertar a OwnershipLedger para llevar el registro de la propiedad del nft
			DECLARE @own_AUCTION SMALLINT = (SELECT ownership_source_id FROM dbo.OwnershipSource WHERE code='AUCTION');

			Insert OwnershipLedger 
			Values (@nft_id, @winner_user_id, GETDATE(), @own_AUCTION, @auction_id, Null)

			--7. Aqui colocar los Emails, tanto al ganador como al artista
			INSERT dbo.EmailLog(user_id, template, subject, body, ref_table, ref_id)
			VALUES (
			@winner_user_id,
			'AUCTION_WON',
			'¡Ganaste la subasta!',
			CONCAT(N'Ganaste la subasta (ID ', @auction_id, N') por ', CONVERT(VARCHAR(50), @final_price), N' ETH.'),
			'Auction', @auction_id
			);

			INSERT dbo.EmailLog(user_id, template, subject, body, ref_table, ref_id)
			VALUES (
			@artist2_id,
			'AUCTION_SOLD',
			'Tu obra fue vendida',
			CONCAT(N'Tu obra "', @nft2_name, N'" se vendió por ', CONVERT(VARCHAR(50), @final_price), N' ETH. Los fondos ya fueron acreditados en tu wallet.'),
			'Auction', @auction_id
			);
			
			COMMIT;
			Set @closed += 1
		END TRY

		BEGIN CATCH				
			If XACT_STATE() <> 0 Rollback;
			Throw;
		END CATCH
	END

	Select @closed
END
