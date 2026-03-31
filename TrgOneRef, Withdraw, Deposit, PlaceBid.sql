use ArteCryptoFinal
/*
IMPORTANTE: Falta agregarle a cada una de los procedimientos el insert a la tabla de notificaciones por correo, 
			Falta agregar la tabla de errores y actualizar los sp para que ingresen los errores ahi
*/


--Creacion de Trigger de Integridad, una WalletTxn tiene que tener OBLIGATORIAMENTE
--solo un auction_id o Bid_id siempre y cuando este no sea un deposito o un retiro
CREATE TRIGGER trg_WalletTxn_ExactlyOneRef on dbo.WalletTxn
AFTER INSERT, UPDATE
AS
BEGIN	
	--SET NOCOUNT ON;		--Evitar que se impriman mensajes innecesarios

	--Si los case dan una suma distinta de uno siginifa que los dos son NULL o tiene ambos
	--Si existe quiere decir que hay un error
	IF EXISTS (Select 1	from inserted i
				Inner Join TxnType T on T.txn_type_id = i.txn_type_id
				where T.code != 'DEPOSIT'		--Que no sea un deposito o un retiro
					AND T.code != 'WITHDRAW'
					AND ((CASE WHEN i.auction_id is not NULL THEN 1 ELSE 0 END + 
						 CASE WHEN i.bid_id is not NULL THEN 1 ELSE 0 END) <> 1)) 
	 BEGIN;
		Throw 50001, 'WalletTxn: se requiere exactamente una referencia (auction_id XOR Bid_id)', 1;
	 END
END

drop Trigger dbo.trg_WalletHold_ValidateTransitions
--Trigger que verifica que en la tabla solo se pueda realizar ciertas acciones en concreto
CREATE TRIGGER trg_WalletHold_ValidateTransitions on dbo.WalletHold
AFTER INSERT, UPDATE
as
BEGIN
	--Set Nocount on
	CREATE TABLE #inserted (
		hold_id INT, wallet_id INT, bid_id INT, amount DECIMAL(18,8),
		created_at DATETIME, released_at DATETIME, new_status NVARCHAR(20)
	);
	insert into #inserted
	Select i.hold_id, i.wallet_id, i.bid_id, i.amount, i.created_at, i.released_at, hs.code
	from inserted i
	Inner Join HoldStatus hs on hs.hold_status_id = i.hold_status_id

	CREATE TABLE #deleted (
		hold_id INT, wallet_id INT, bid_id INT, amount DECIMAL(18,8),
		created_at DATETIME, released_at DATETIME, old_status NVARCHAR(20)
	);
	insert into #deleted
	Select d.hold_id, d.wallet_id, d.bid_id, d.amount, d.created_at, d.released_at, hs.code
	from deleted d
	Inner Join HoldStatus hs on hs.hold_status_id = d.hold_status_id

	--1. Los valores a insertar solo deben ser ACTIVE
	 IF exists (Select * from #inserted i
				LEFT JOIN #deleted d on i.hold_id = d.hold_id
				where d.hold_id is null
					AND (i.new_status <> 'ACTIVE'))
	BEGIN
		;Throw 62001, 'WalletHold INSERT invalido: solo ACTIVE, sin released_at y amount > 0.', 1;
	END

	--2. El update solo puede ser de ACTIVE a RELEASED o CAPTURED
	If EXISTS (
		Select *
		from #inserted i
		Inner JOIN #deleted d on d.hold_id = i.hold_id
		where not (d.old_status = 'ACTIVE' 
					AND i.new_status in ('RELEASED', 'CAPTURED'))
	)
	BEGIN
		;Throw 62002, 'Transicion invalida: solo se permite ACTIVE a RELEASED o ACTIVE a CAPTURED.', 1;
	END
END



--Sp para realizar depositos en la wallet de la plataforma
ALTER PROCEDURE dbo.sp_WalletDeposit (@Wallet_ID int, @Amount decimal(18,8))
AS
BEGIN
	--Set Nocount on
	Set Xact_Abort on;
	BEGIN TRY
		BEGIN TRAN
			
			--Verificar que el monto no sea negativo
			IF @Amount <= 0
				Throw 60001, 'El monto a depositar debe de ser > 0.', 1;
			
			--Verificar que exista la Wallet
			IF not EXISTS (Select 1 from Wallet	where wallet_id = @Wallet_ID)
				Throw 60002, 'Wallet no existe', 1;
			
			--Si todo cumple procedemos con la actualizacion del saldo
			Update w
			Set available_balance += @Amount
			from Wallet w
			where wallet_id = @Wallet_ID

			--Obtenemos el Id de DEPOSIT
			declare @DepositID int

			Select @DepositID = txn_type_id
			from TxnType
			where code = 'DEPOSIT'

			--Si no existe hay un error en la base de datos
			IF (@DepositID is null)
				Throw 51003, 'El catalogo txn_type_id no tiene "DEPOSIT"', 1;

			--Registramos la transaccion en WalletTxn
			Insert into WalletTxn
			VALUES (@Wallet_ID, @DepositID, @Amount, GETDATE(), NULL, NULL)
			declare @deposit_id int = SCOPE_IDENTITY()

			--Ingresar el deposito y enviar correo
			declare @user_id int = (Select user_id from Wallet where wallet_id = @Wallet_ID)
			
			INSERT INTO dbo.EmailLog(user_id, template, subject, body, ref_table, ref_id)
			Values (@user_id, 'DEPOSIT', 'Tu Deposito fue realizado correctamente', 
			CONCAT(N'Tu deposito de  "', @Amount, N'" fue realizado correctamente'), 'WALLETTXN', @deposit_id);

			COMMIT;
	END TRY

	BEGIN CATCH
		--Preparar la insercion a la tabla de errores
		declare @err_number  INT = ERROR_NUMBER(), @err_message NVARCHAR(4000)= ERROR_MESSAGE(),
				@err_line INT = ERROR_LINE(), @err_proc SYSNAME = ISNULL(ERROR_PROCEDURE(), 'sp_WalletDeposit');

		declare @context_json NVARCHAR(MAX) =			
			CONCAT(
			N'{"proc":"', @err_proc,
			N'","line":', @err_line,
			N',"user_id":',        COALESCE(CONVERT(VARCHAR(20), @user_id), 'null'),
			N',"wallet_id":',      COALESCE(CONVERT(VARCHAR(20), @Wallet_ID), 'null'),			
			N'}'
			);

		--Insertar a la tabla de errores
		Insert into ErrorLog
		VALUES (@err_number, 'sp_WalletDeposit', @err_message, @context_json,GETDATE());

		IF XACT_STATE() <> 0 Rollback;
		Throw;
	END CATCH
END

--Procedimientos para poder realizar retiros en la Wallet
CREATE PROCEDURE WALLET_WITHDRAW (@Wallet_ID int, @Amount decimal(18,8))
AS
BEGIN
	--Set Nocount on
	Set Xact_Abort on

	BEGIN TRY
		BEGIN TRAN

			--Verificar que el monto sea mayor a 0
			IF (@Amount <= 0)
				Throw 60003, 'El monto a retirar debe ser > 0', 1

			--Verificar que exista la Wallet
			IF not EXISTS (Select 1 from Wallet	where wallet_id = @Wallet_ID)
				Throw 60004, 'Wallet no existe', 1;

			--Si todo bien, continuamos con la transaccion actualizando el saldo
			Update w
			Set available_balance -= @Amount
			from Wallet w
			where wallet_id = @Wallet_ID

			--Obtenemos el Id del tipo WITHDRAW
			declare @WithdrawID int

			Select @WithdrawID = txn_type_id 
			from TxnType 
			where code = 'WITHDRAW'

			--Si no existiera devolvemos un error en la base de datos
			IF (@WithdrawID is null)
				Throw 51002, 'El catalogo txn_type no cuenta con WITHDRAW', 1;

			--Registramos la transaccion
			Insert into WalletTxn
			Values (@Wallet_ID, @WithdrawID, @Amount, GETDATE(), Null, NULL) --El trg permite ambos null, porque es un retiro
			declare @withdraw_id int = SCOPE_IDENTITY();
			--Enviar correo
			declare @user_id int = (Select user_id from Wallet where wallet_id = @Wallet_ID)
			
			INSERT INTO dbo.EmailLog(user_id, template, subject, body, ref_table, ref_id)
			Values (@user_id, 'WITHDRAW', 'Tu Retiro fue realizado correctamente', 
			CONCAT(N'Tu retiro de  "', @Amount, N'" fue realizado correctamente'), 'WALLETTXN', @withdraw_id);

			COMMIT;
	END TRY
	BEGIN CATCH
		--Preparar la insercion a la tabla de errores
		declare @err_number  INT = ERROR_NUMBER(), @err_message NVARCHAR(4000)= ERROR_MESSAGE(),
				@err_line INT = ERROR_LINE(), @err_proc SYSNAME = ISNULL(ERROR_PROCEDURE(), 'sp_WalletWithdraw');

		declare @context_json NVARCHAR(MAX) =			
			CONCAT(
			N'{"proc":"', @err_proc,
			N'","line":', @err_line,
			N',"user_id":',        COALESCE(CONVERT(VARCHAR(20), @user_id), 'null'),
			N',"wallet_id":',      COALESCE(CONVERT(VARCHAR(20), @Wallet_ID), 'null'),			
			N'}'
			);

		--Insertar a la tabla de errores
		Insert into ErrorLog
		VALUES (@err_number, 'sp_WalletWithdraw', @err_message, @context_json,GETDATE());

		IF XACT_STATE() <> 0 Rollback;
		Throw;									--Re lanza el error original
	END CATCH
END


--Procedimiento para hacer una puja
CREATE PROCEDURE dbo.Sp_PlaceBid (@Auction_ID int, @Bidder_ID int, @Amount decimal(18,8))
AS
BEGIN
	--Set Nocount on
	--Set Xact_Abort on

	BEGIN TRY
		BEGIN TRAN

		--1. Cargar las subasta con bloqueo fuerte para evitar que ingresen otras ofertas
		declare @cur_Price decimal(18,8), @end datetime, @status smallint	--Informacion de la subasta
		declare @now datetime = GETDATE();	--Guardarlo aqui para evitar el tiempo que tarda de aqui a la validacion

		Select @cur_Price = current_price_eth, @end = end_time, @status = auction_status_id --Obtener la informacion
		from Auction with (UPDLOCK, HOLDLOCK)	--Importante que no se pueda actualizar la subasta mientras ingresamos el bid
		where auction_id = @Auction_ID

		--Validar que la subasta si exista
		IF (@cur_Price is null)		
			Throw 61001, 'La subasta no existe' , 1;

		--Validar que la subasta no haya terminado
		IF (@now > @end)
			Throw 61002, 'La subasta ya ha terminado', 2;

		--Validar que la subasta esta activa
		IF @status <> (Select auction_status_id from AuctionStatus where code = 'ACTIVE')
			Throw 61003, 'La subasta no esta activa', 1;

		--2. Validar la regla del incremento minimo

		--Obtener el incremento minimo de la plataforma
		declare @min_increment Decimal(10,4) = (Select Top(1) min_bid_increment_rule_pct from Platform order by updated_at desc)
		IF (@min_increment is null) Set @min_increment = 5.00;		--Por si acaso

		--Obtener cuanto es el minimo para una bid 
		declare @min_bid decimal(18,8) = @cur_Price * (1 + (@min_increment / 100));		--Dividido 100 porque es un porcentaje

		IF (@Amount < @min_bid)
			Throw 61004, 'El monto de la apuesta es menor al minimo incremento requerido', 1;

		--3. Validar saldos de la wallet

		--Verificar que la wallet exista
		declare @Wallet_ID int, @balance decimal (18,8)

		Select @Wallet_ID = wallet_id, @balance = available_balance 
		from Wallet with (UPDLOCK, HOLDLOCK)		--Que no pueda retirar fondos antes de que se realice la reserva
		where [user_id] = @Bidder_ID

		IF (@Wallet_ID is null)
			Throw 61005, 'El postor no tiene Wallet', 1;
		
		--Verificar que si cuenta con el dinero en su wallet
		IF (@Amount > @balance)
			Throw 61006, 'El postor no cuenta con fondos suficientes en su wallet',1;
		
		declare @Hihgest_ID smallint = (Select bid_status_id from BidStatus where code = 'HIGHEST')

		--Obtener la mayor oferta previa
		declare @Prev_Highest_ID int = (
			Select Top(1) bid_id 
			from Bid
			where auction_id = @Auction_ID
				AND bid_status_id = @Hihgest_ID
			order by amount_eth Desc, placed_at Asc				--En caso de empate toma la que se haya hecho antes
		)

		--4. Insertar la nueva oferta
		
		--Obtener el Highest id
		
		declare @ActualBid_ID int;

		--Insertar la nueva oferta
		Insert into Bid
		values (@Auction_ID, @Bidder_ID, @Amount, @Hihgest_ID, @now)
		Set @ActualBid_ID = SCOPE_IDENTITY();							--Guardar el Id de la puja

		--Mandar correo al registrar la puja
		INSERT INTO dbo.EmailLog(user_id, template, subject, body, ref_table, ref_id)
			Values (@Bidder_ID, 'BID', 'Tu puja fue registrada', 
			CONCAT(N'Tu puja a la subasta  "', @Auction_ID, N'" fue realizada correctamente'), 'AUCTION', @Auction_ID);

		--Insertar la reserva de fondos y restar los fondos
		-- (ya existe un trigger que al momento del insert restara los fondos a su wallet)
		declare @ActivoID smallint = (Select hold_status_id from HoldStatus where code = 'ACTIVE')

		Insert into WalletHold
		values (@Wallet_ID, @ActualBid_ID,@Amount, @ActivoID, GETDATE(), Null)	
		
		-- 5. Marcar como outbid la oferta anterior y liberar su saldo en hold
		IF (@Prev_Highest_ID is not null)
		BEGIN
			--Colocar su puja como superada
			Update b
			Set bid_status_id = (Select bid_status_id from BidStatus	where code = 'OUTBID')
			from Bid b
			where bid_id = @Prev_Highest_ID

			declare @Released_ID smallint = (Select hold_status_id from HoldStatus where code = 'RELEASED')

			--Hacer update a su hold, como devuelto
			-- el trg devolvera su dinero automaticamente
			update w
			Set hold_status_id = @Released_ID,
				released_at = GETDATE()
			from WalletHold w
			where bid_id = @Prev_Highest_ID

		END

		--6. Actualizar el precio actual de la subasta
		Update A
		Set current_price_eth = @Amount
		from Auction A
		where auction_id = @Auction_ID

		COMMIT;
	END TRY

	BEGIN CATCH
		--Preparar la insercion a la tabla de errores
		declare @err_number  INT = ERROR_NUMBER(), @err_message NVARCHAR(4000)= ERROR_MESSAGE(),
				@err_line INT = ERROR_LINE(), @err_proc SYSNAME = ISNULL(ERROR_PROCEDURE(), 'sp_PlaceBid');

		declare @context_json NVARCHAR(MAX) =			
			CONCAT(
			N'{"proc":"', @err_proc,
			N'","line":', @err_line,
			N',"user_id":',        COALESCE(CONVERT(VARCHAR(20), @Bidder_ID), 'null'),
			N',"Auction_id":',      COALESCE(CONVERT(VARCHAR(20), @Auction_ID), 'null'),			
			N'}'
			);

		--Insertar a la tabla de errores
		Insert into ErrorLog
		VALUES (@err_number, 'sp_PlaceBid', @err_message, @context_json,GETDATE());

		If XACT_STATE() <> 0 Rollback;
		Throw;
	END CATCH
END
