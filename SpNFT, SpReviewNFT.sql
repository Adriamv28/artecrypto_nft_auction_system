use ArteCryptoFinal

--Proceso para la creacion de NFTs 
/* Importante:
	- Debe existir Artist.user_id para asignarselo al NFT como foreign key
	- Debe existir en content type
	- El hash hex debe ser unico segun el contraint (CHECK Len = 64)
	- Suggested Price debe ser >= 0 o fallara por el constraint
*/
CREATE PROCEDURE sp_CreateNFT (@artist_id int, @category_id int, @name varchar(200), @description Nvarchar(MAX), @media_url varchar(500), 
	@content_typeid smallint, @hash_hex varchar(128), @suggested_price Decimal(10,8) = NULL)
as
BEGIN
	declare @out_nft_id int, @State_Pending smallint;
	

	Set NOCOUNT on;			--No mostrar el mensaje de cuantas filas se afectaron
	Set Xact_Abort on;		--Hace rollback automatico en caso de cualquier error en la transaccion

	BEGIN TRY
		BEGIN TRAN			--Importante que todo lo que esta es en conjunto, o todo se hace o se revierte completo 
			-- 1 Validacion de Content Type
			IF NOT EXISTS (SELECT 1 FROM dbo.ContentType WITH (READCOMMITTED) WHERE content_type_id = @content_typeid)					 
			BEGIN
				Throw 50001,'Content type Invalido o inexistente', 1;	
			END
			

			-- 2 Verificacion de unicidad del hash con bloqueos 
			-- UPDLOCK + HOLDLOCK serializa el patron check then insert
			-- impidiendo que otro concurrente inserte el mismo hash entre medio

			IF Exists (	Select 1
				from dbo.NFT WITH(UPDLOCK, HOLDLOCK) --Bloque para evitar race conditions
				where hash_hex = @hash_hex)
			BEGIN
				THROW 50002, 'El hash ya existe para otro NFT (duplicado).', 1;
			END

			--3 Insertar el NFT en estado PENDING

			--Busca cual es el ID del estado PENDING y lo asigna
			Select @State_Pending = nft_state_id
			from dbo.NFTState Where code = 'PENDING'

			If @State_Pending is NULL
			BEGIN
				THROW 50003, 'Catálogo NFTState no contiene "PENDING".', 1;
			END
			

			Insert into dbo.NFT (artist_id, category_id, [name], [description], media_url, content_type_id, hash_hex, nft_state_id, 
				suggested_price_eth, rejection_reason, created_at)
			VALUES
			  (@artist_id, @category_id, @name, @description, @media_url, @content_typeid,
			   @hash_hex, @state_pending, @suggested_price, NULL, GETDATE());
			
			-- Recupera la clave generada por la última INSERT con IDENTITY dentro del mismo scope
			Set @out_nft_id = SCOPE_IDENTITY();

			Print 'Se genero el NFT con id:' + CAST(@out_nft_id as Nvarchar(10));

			--4 Registrar un correo de recepcion para la bitacora
			Insert into dbo.EmailLog(user_id, template, subject, body, ref_table, ref_id)
				Values (@artist_id,'NFT_RECEIVED','Hemos recibido tu NFT', CONCAT(N'Se registró tu obra "', @name, N'" con estado PENDING.'),
			  'NFT', @out_nft_id);
			
			--5 Confirmar la transaccion
			COMMIT
	END TRY
	BEGIN CATCH
		--Preparar la insercion a la tabla de errores
		declare @err_number  INT = ERROR_NUMBER(), @err_message NVARCHAR(4000)= ERROR_MESSAGE(),
				@err_line INT = ERROR_LINE(), @err_proc SYSNAME = ISNULL(ERROR_PROCEDURE(), 'sp_CreateNFT');

		declare @context_json NVARCHAR(MAX) =			
			CONCAT(
			N'{"proc":"', @err_proc,
			N'","line":', @err_line,
			N',"artist_id":',        COALESCE(CONVERT(VARCHAR(20), @artist_id), 'null'),
			N',"category_id":',      COALESCE(CONVERT(VARCHAR(20), @category_id), 'null'),
			N',"content_typeid":',   COALESCE(CONVERT(VARCHAR(20), @content_typeid), 'null'),
			N',"hash_hex":"',        REPLACE(ISNULL(@hash_hex,''), '"','\"'),
			N'","out_nft_id":',      COALESCE(CONVERT(VARCHAR(20), @out_nft_id), 'null'),
			N'}'
			);

		--Insertar a la tabla de errores
		Insert into ErrorLog
		VALUES (@err_number, 'sp_CreateNFT', @err_message, @context_json,GETDATE());

		IF XACT_STATE() <> 0 ROLLBACK;
		Throw;
	END CATCH
END

--------------------------------------------------------------------------------------------------------------------------------------------------
--------------------------------------------------------------------------------------------------------------------------------------------------
--------------------------------------------------------------------------------------------------------------------------------------------------
--------------------------------------------------------------------------------------------------------------------------------------------------
--Ingresa la Review, y si el NFT fue aceptado crea la Auction Directamente

ALTER PROCEDURE dbo.sp_ReviewNFT (@nft_id int, @curator_id int, @originality_ok bit, @quality_ok bit, @decision bit, @comments varchar(1000) = null)
as
BEGIN
	declare @out_auction_id int, @artist_id int, @nft_name Varchar(200); --Variables para generar el email


	Set Nocount on;						--Evitar que se imprima en pantalla el numero de filas afectadas
	Set XACT_ABORT on;					--Ante cualquier error hace rollback
	
	BEGIN TRY
		BEGIN TRAN

		--1. Leer el NFT con UPDLOCK + HOLDLOCK para que mientras este proceso se decide no se pueda modificar el NFT
		Select @artist_id = n.artist_id, @nft_name = n.name
		from dbo.NFT as n WITH (UPDLOCK, HOLDLOCK)
		where n.nft_id = @nft_id

		If @artist_id is NULL
		BEGIN
			THROW 50010, 'El NFT no existe.', 1;
		END

		--2. Insertar la revision de curaduria de NFT
		Insert into dbo.CurationReview (nft_id, curator_id, originality_ok, quality_ok, decision, comments, reviewed_at)
		VALUES (@nft_id, @curator_id, @originality_ok, @quality_ok, @decision, @comments, GETDATE());

		--3. Transicion de estado del NFT (APPROVED/ REJECTED)
		--Encontrar el codigo de APPROVED y REJECTED
		DECLARE @state_approved SMALLINT = (SELECT nft_state_id FROM dbo.NFTState WHERE code='APPROVED');
		DECLARE @state_rejected SMALLINT = (SELECT nft_state_id FROM dbo.NFTState WHERE code='REJECTED');

		IF @state_approved is NULL or @state_rejected is NULL 
		BEGIN
			THROW 50011, 'Catálogo NFTState incompleto (falta APPROVED o REJECTED).', 1;
		END

		UPDATE dbo.NFT
		SET nft_state_id     = CASE WHEN @decision = 1 THEN @state_approved ELSE @state_rejected END,
			rejection_reason = CASE WHEN @decision = 1 THEN NULL            ELSE @comments       END
		WHERE nft_id = @nft_id;


		--4. Email con el resultado de la curation Review
		If @decision = 1
		BEGIN
			Insert into dbo.EmailLog (user_id, template, subject, body, ref_table, ref_id)
			Values (@artist_id, 'NFT_APPROVED', 'Tu NFT fue Aprobado', 
				CONCAT(N'La obra "', @nft_name, N'" fue aprobada. Se activara la subasta automaticamente'), 'NFT', @nft_id);
		END
		ELSE 
		BEGIN
			INSERT INTO dbo.EmailLog(user_id, template, subject, body, ref_table, ref_id)
			Values (@artist_id, 'NFT_REJECTED', 'Tu NFT fue rechazado', 
				CONCAT(N'La obra "', @nft_name, N'" fue rechazada. Motivo: ', COALESCE(@comments, '')), 'NFT', @nft_id)
		END


		--5. Si la decision fue approved, crear la subasta en la misma transaccion para evitar Que exista un NFT aprobado
		--		sin una subasta creada

		If @decision = 1
		BEGIN
			-- Obtener la configuracion vigente de la plataforma
			declare @dur_hours int, @base_price Decimal(18,8);

			Select Top(1) @dur_hours = auction_default_duration_hours, @base_price = auction_base_price_eth
			from dbo.Platform
			order by updated_at DESC			--Para obtener la ultima configuracion

			If @dur_hours is NULL or @base_price is NULL
			BEGIN
				THROW 50012, 'No hay configuración válida en Platform.', 1;
			END

			--Determinar el precio de inicio
			declare @suggested Decimal(10,8) = (Select suggested_price_eth from dbo.NFT where nft_id = @nft_id)
			declare @start_price Decimal(10,8) = COALESCE(@suggested, @base_price);

			--Obtener el Id de estado Active para auction
			DECLARE @status_active SMALLINT = (SELECT auction_status_id FROM dbo.AuctionStatus WHERE code='ACTIVE');

			IF @status_active IS NULL
			BEGIN
				THROW 50013, 'Catalogo AuctionStatus no contiene "ACTIVE".', 1;
			END

			--Insertar Auction 
			Insert into dbo.Auction (nft_id, auction_status_id, start_time, end_time, start_price_eth, current_price_eth, winner_bid_id,
				closed_at)
			Values (@nft_id,@status_active, GETDATE(), DATEADD(HOUR, @dur_hours, GETDATE()), @start_price, @start_price, NULL, NULL);

			--Obtener el Id de la subasta creada
			Set @out_auction_id = SCOPE_IDENTITY();


			--Email de activacion de Subasta
			Insert into dbo.EmailLog (user_id, template, subject, body, ref_table, ref_id)
			Values (@artist_id, 'AUCTION_STARTED', 'Tu subasta esta activa', 
				CONCAT(N'Se creo la subasta para "', @nft_name, N'". Finaliza en ', CONVERT(varchar(120),@dur_hours), 'horas.')
				, 'Auction', @out_auction_id)
		END

		--6. Confirmar
		Commit;
	END TRY
	BEGIN CATCH
		IF XACT_STATE() <> 0 Rollback;
		--Preparar la insercion a la tabla de errores
		declare @err_number  INT = ERROR_NUMBER(), @err_message NVARCHAR(4000)= ERROR_MESSAGE(),
				@err_line INT = ERROR_LINE(), @err_proc SYSNAME = ISNULL(ERROR_PROCEDURE(), 'sp_ReviewNFT');

		declare @context_json NVARCHAR(MAX) =			
			CONCAT(
			N'{"proc":"', @err_proc,
			N'","line":', @err_line,
			N',"nft_id":',        COALESCE(CONVERT(VARCHAR(20), @nft_id), 'null'),
			N',"curator_id":',      COALESCE(CONVERT(VARCHAR(20), @curator_id), 'null'),
			N',"artist_id":',   COALESCE(CONVERT(VARCHAR(20), @artist_id), 'null'),
			N'}'
			);

		--Insertar a la tabla de errores
		Insert into ErrorLog
		VALUES (@err_number, 'sp_ReviewNFT', @err_message, @context_json,GETDATE());

		
		Throw;
	END CATCH
END



