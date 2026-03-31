create database ArteCryptoFinal
go 

use ArteCryptoFinal

-- =======================
-- PRINCIPALES / SEGURIDAD
-- =======================

CREATE TABLE [User] (
  [user_id] INT IDENTITY(1,1) PRIMARY KEY,
  [name] VARCHAR(150) NOT NULL,
  [email] VARCHAR(200) NOT NULL UNIQUE,
  [status] VARCHAR(20) NOT NULL,      -- 'Active' | 'Blocked'
  [created_at] DATETIME NOT NULL
);
GO

CREATE TABLE [Role] (
  [role_id] SMALLINT IDENTITY(1,1) PRIMARY KEY,
  [name] VARCHAR(20) NOT NULL UNIQUE  -- 'Artist','Collector','Curator','Admin'
);
GO

CREATE TABLE [UserRole] (
  [user_id] INT NOT NULL,
  [role_id] SMALLINT NOT NULL,
  CONSTRAINT PK_UserRole PRIMARY KEY ([user_id],[role_id]),
  CONSTRAINT FK_UserRole_User FOREIGN KEY ([user_id]) REFERENCES [User]([user_id]),
  CONSTRAINT FK_UserRole_Role FOREIGN KEY ([role_id]) REFERENCES [Role]([role_id])
);
GO

-- Subtipos (PK=FK a User)
CREATE TABLE [Artist] (
  [user_id] INT NOT NULL PRIMARY KEY,
  CONSTRAINT FK_Artist_User FOREIGN KEY ([user_id]) REFERENCES [User]([user_id])
);
GO

CREATE TABLE [Collector] (
  [user_id] INT NOT NULL PRIMARY KEY,
  CONSTRAINT FK_Collector_User FOREIGN KEY ([user_id]) REFERENCES [User]([user_id])
);
GO

CREATE TABLE [Curator] (
  [user_id] INT NOT NULL PRIMARY KEY,
  CONSTRAINT FK_Curator_User FOREIGN KEY ([user_id]) REFERENCES [User]([user_id])
);
GO

CREATE TABLE [Admin] (
  [user_id] INT NOT NULL PRIMARY KEY,
  CONSTRAINT FK_Admin_User FOREIGN KEY ([user_id]) REFERENCES [User]([user_id])
);
GO

-- =======================
-- CATALOGOS / PARAMETROS
-- =======================

CREATE TABLE [Currency] (
  [currency_id] SMALLINT IDENTITY(1,1) PRIMARY KEY,
  [code] VARCHAR(20) NOT NULL UNIQUE   -- 'ETH', etc.
);
GO

CREATE TABLE [ContentType] (
  [content_type_id] SMALLINT IDENTITY(1,1) PRIMARY KEY,
  [mime] VARCHAR(50) NOT NULL UNIQUE,  -- 'image/png','video/mp4', ...
  [extension] VARCHAR(10) NULL,
  [max_size_mb] DECIMAL(10,2) NOT NULL,
  [min_width_px] INT NULL,
  [min_height_px] INT NULL,
  [is_animated] BIT NOT NULL DEFAULT (0),
  CONSTRAINT CK_ContentType_MaxSize_Positive CHECK ([max_size_mb] > 0),
  CONSTRAINT CK_ContentType_Dimensions_Positive CHECK (([min_width_px] IS NULL OR [min_width_px] >= 0) AND ([min_height_px] IS NULL OR [min_height_px] >= 0))
);
GO

CREATE TABLE [NFTState] (
  [nft_state_id] SMALLINT IDENTITY(1,1) PRIMARY KEY,
  [code] VARCHAR(20) NOT NULL UNIQUE,  -- 'PENDING','APPROVED','REJECTED'
  [is_final] BIT NOT NULL DEFAULT (0)
);
GO

CREATE TABLE [AuctionStatus] (
  [auction_status_id] SMALLINT IDENTITY(1,1) PRIMARY KEY,
  [code] VARCHAR(20) NOT NULL UNIQUE   -- 'SCHEDULED','ACTIVE','FINISHED','CANCELLED'
);
GO

CREATE TABLE [BidStatus] (
  [bid_status_id] SMALLINT IDENTITY(1,1) PRIMARY KEY,
  [code] VARCHAR(20) NOT NULL UNIQUE   -- 'HIGHEST','OUTBID','TIED_LOSER','WINNER'
);
GO

CREATE TABLE [HoldStatus] (
  [hold_status_id] SMALLINT IDENTITY(1,1) PRIMARY KEY,
  [code] VARCHAR(20) NOT NULL UNIQUE   -- 'ACTIVE','RELEASED','CAPTURED'
);
GO

CREATE TABLE [TxnType] (
  [txn_type_id] SMALLINT IDENTITY(1,1) PRIMARY KEY,
  [code] VARCHAR(30) NOT NULL UNIQUE   -- 'DEPOSIT','WITHDRAW','PAY_ARTIST','REFUND_BIDDER','RESERVE_RELEASE'
);
GO

CREATE TABLE [OwnershipSource] (
  [ownership_source_id] SMALLINT IDENTITY(1,1) PRIMARY KEY,
  [code] VARCHAR(20) NOT NULL UNIQUE   -- 'MINT','AUCTION','TRANSFER'
);
GO

-- =======================
-- NUEVOS: PLATFORM / CATEGORY
-- =======================

CREATE TABLE [Platform] (
  [platform_id] INT IDENTITY(1,1) PRIMARY KEY,
  [auction_default_duration_hours] INT NOT NULL DEFAULT (72),
  [auction_base_price_eth] DECIMAL(18,8) NOT NULL DEFAULT (0.1),
  [min_bid_increment_rule_pct] DECIMAL(9,4) NOT NULL DEFAULT (5.00),
  [updated_at] DATETIME NOT NULL
);
GO

CREATE TABLE [Category] (
  [category_id] INT IDENTITY(1,1) PRIMARY KEY,
  [name] VARCHAR(100) NOT NULL UNIQUE
);
GO

-- Puente N:M entre Collector y Category
CREATE TABLE [CollectorCategory] (
  [user_id] INT NOT NULL,           -- Collector.user_id
  [category_id] INT NOT NULL,       -- Category.category_id
  CONSTRAINT PK_CollectorCategory PRIMARY KEY ([user_id],[category_id]),
  CONSTRAINT FK_CollectorCategory_Collector FOREIGN KEY ([user_id]) REFERENCES [Collector]([user_id]),
  CONSTRAINT FK_CollectorCategory_Category  FOREIGN KEY ([category_id]) REFERENCES [Category]([category_id])
);
GO

-- =========
-- BILLETERA
-- =========

CREATE TABLE [Wallet] (
  [wallet_id] INT IDENTITY(1,1) PRIMARY KEY,
  [user_id] INT NOT NULL UNIQUE,
  [currency_id] SMALLINT NOT NULL,
  [available_balance] DECIMAL(18,8) NOT NULL DEFAULT (0),
  [created_at] DATETIME NOT NULL,
  CONSTRAINT FK_Wallet_User     FOREIGN KEY ([user_id])    REFERENCES [User]([user_id]),
  CONSTRAINT FK_Wallet_Currency FOREIGN KEY ([currency_id]) REFERENCES [Currency]([currency_id]),
  );
GO

-- =========
-- NFT / CURACION
-- =========

CREATE TABLE [NFT] (
  [nft_id] INT IDENTITY(1,1) PRIMARY KEY,
  [artist_id] INT NOT NULL,                   -- FK a Artist
  [category_id] INT NULL,                     -- 1:N Category -> NFT
  [name] VARCHAR(200) NOT NULL,
  [description] NVARCHAR(MAX) NULL,
  [media_url] VARCHAR(500) NOT NULL,
  [content_type_id] SMALLINT NOT NULL,
  [hash_hex] VARCHAR(128) NOT NULL UNIQUE,
  [nft_state_id] SMALLINT NOT NULL,
  [suggested_price_eth] DECIMAL(18,8) NULL,
  [rejection_reason] VARCHAR(500) NULL,
  [created_at] DATETIME NOT NULL,
  CONSTRAINT FK_NFT_Artist       FOREIGN KEY ([artist_id])      REFERENCES [Artist]([user_id]),
  CONSTRAINT FK_NFT_ContentType  FOREIGN KEY ([content_type_id]) REFERENCES [ContentType]([content_type_id]),
  CONSTRAINT FK_NFT_State        FOREIGN KEY ([nft_state_id])    REFERENCES [NFTState]([nft_state_id]),
  CONSTRAINT FK_NFT_Category     FOREIGN KEY ([category_id])     REFERENCES [Category]([category_id]),
  CONSTRAINT CK_NFT_SuggestedPrice_Positive CHECK ([suggested_price_eth] IS NULL OR [suggested_price_eth] >= 0),
  CONSTRAINT CK_NFT_Hash_Length CHECK (LEN([hash_hex]) = 64)
);
GO

--CREATE INDEX IX_NFT_Artist ON [NFT]([artist_id]);
--CREATE INDEX IX_NFT_State  ON [NFT]([nft_state_id]);
--GO

CREATE TABLE [CurationReview] (
  [review_id] INT IDENTITY(1,1) PRIMARY KEY,
  [nft_id] INT NOT NULL,
  [curator_id] INT NOT NULL,
  [originality_ok] BIT NOT NULL,
  [quality_ok] BIT NOT NULL,
  [decision] BIT NOT NULL,                -- 1=APPROVE, 0=REJECT (o cambia por catálogo si prefieres)
  [comments] VARCHAR(1000) NULL,
  [reviewed_at] DATETIME NOT NULL,
  CONSTRAINT FK_CurationReview_NFT     FOREIGN KEY ([nft_id])    REFERENCES [NFT]([nft_id]),
  CONSTRAINT FK_CurationReview_Curator FOREIGN KEY ([curator_id]) REFERENCES [Curator]([user_id])
);
GO

--CREATE INDEX IX_CR_NFT_ReviewedAt     ON [CurationReview]([nft_id],[reviewed_at]);
--CREATE INDEX IX_CR_Curator_ReviewedAt ON [CurationReview]([curator_id],[reviewed_at]);
--GO

-- =========
-- SUBASTA / OFERTAS
-- =========

CREATE TABLE [Auction] (
  [auction_id] INT IDENTITY(1,1) PRIMARY KEY,
  [nft_id] INT NOT NULL UNIQUE,
  [auction_status_id] SMALLINT NOT NULL,
  [start_time] DATETIME NOT NULL,
  [end_time] DATETIME NOT NULL,
  [start_price_eth] DECIMAL(18,8) NOT NULL,
  [current_price_eth] DECIMAL(18,8) NOT NULL,
  [winner_bid_id] INT NULL,  -- FK se agrega después por circularidad
  [closed_at] DATETIME NULL,
  CONSTRAINT FK_Auction_NFT     FOREIGN KEY ([nft_id])            REFERENCES [NFT]([nft_id]),
  CONSTRAINT FK_Auction_Status  FOREIGN KEY ([auction_status_id]) REFERENCES [AuctionStatus]([auction_status_id]),
  CONSTRAINT CK_Auction_StartPrice_Positive CHECK ([start_price_eth] >= 0),
  CONSTRAINT CK_Auction_CurrentPrice_Min CHECK ([current_price_eth] >= [start_price_eth]),
  CONSTRAINT CK_Auction_TimeRange CHECK ([end_time] > [start_time])
);
GO

--CREATE INDEX IX_Auction_Status_EndTime ON [Auction]([auction_status_id],[end_time]);
--GO

CREATE TABLE [Bid] (
  [bid_id] INT IDENTITY(1,1) PRIMARY KEY,
  [auction_id] INT NOT NULL,
  [bidder_id] INT NOT NULL,                  -- Collector.user_id
  [amount_eth] DECIMAL(18,8) NOT NULL,
  [bid_status_id] SMALLINT NOT NULL,
  [placed_at] DATETIME NOT NULL,
  CONSTRAINT FK_Bid_Auction   FOREIGN KEY ([auction_id])   REFERENCES [Auction]([auction_id]),
  CONSTRAINT FK_Bid_Bidder    FOREIGN KEY ([bidder_id])    REFERENCES [Collector]([user_id]),
  CONSTRAINT FK_Bid_Status    FOREIGN KEY ([bid_status_id]) REFERENCES [BidStatus]([bid_status_id]),
  CONSTRAINT CK_Bid_Amount_Positive CHECK ([amount_eth] > 0)
);
GO

-- Índice para resolver empates por tiempo (DESC soportado en SQL Server)
--CREATE INDEX IX_Bid_Auction_Amount_Time ON [Bid]([auction_id], [amount_eth] DESC, [placed_at] ASC);
--CREATE INDEX IX_Bid_Bidder_Time         ON [Bid]([bidder_id], [placed_at]);
--GO

-- =========
-- RESERVAS / MOVIMIENTOS / PROPIEDAD
-- =========

CREATE TABLE [WalletHold] (
  [hold_id] INT IDENTITY(1,1) PRIMARY KEY,
  [wallet_id] INT NOT NULL,
  [bid_id] INT NOT NULL UNIQUE,            -- 1:1 reserva por oferta
  [amount] DECIMAL(18,8) NOT NULL,
  [hold_status_id] SMALLINT NOT NULL,
  [created_at] DATETIME NOT NULL,
  [released_at] DATETIME NULL,
  CONSTRAINT FK_WalletHold_Wallet  FOREIGN KEY ([wallet_id])     REFERENCES [Wallet]([wallet_id]),
  CONSTRAINT FK_WalletHold_Bid     FOREIGN KEY ([bid_id])        REFERENCES [Bid]([bid_id]),
  CONSTRAINT FK_WalletHold_Status  FOREIGN KEY ([hold_status_id]) REFERENCES [HoldStatus]([hold_status_id]),
  CONSTRAINT CK_WalletHold_Amount_Positive CHECK ([amount] > 0)
);
GO

--CREATE INDEX IX_WalletHold_Wallet_Status ON [WalletHold]([wallet_id],[hold_status_id]);
--GO

CREATE TABLE [WalletTxn] (
  [txn_id] INT IDENTITY(1,1) PRIMARY KEY,
  [wallet_id] INT NOT NULL,
  [txn_type_id] SMALLINT NOT NULL,
  [amount] DECIMAL(18,8) NOT NULL,
  [created_at] DATETIME NOT NULL,
  [auction_id] INT NULL,   -- referencia opcional (exclusiva con bid_id, validar con trigger)
  [bid_id] INT NULL,
  CONSTRAINT FK_WalletTxn_Wallet  FOREIGN KEY ([wallet_id])  REFERENCES [Wallet]([wallet_id]),
  CONSTRAINT FK_WalletTxn_Type    FOREIGN KEY ([txn_type_id]) REFERENCES [TxnType]([txn_type_id]),
  CONSTRAINT FK_WalletTxn_Auction FOREIGN KEY ([auction_id]) REFERENCES [Auction]([auction_id]),
  CONSTRAINT FK_WalletTxn_Bid     FOREIGN KEY ([bid_id])     REFERENCES [Bid]([bid_id]),
  CONSTRAINT CK_WalletTxn_Amount_Positive CHECK ([amount] > 0)

);
GO

--CREATE INDEX IX_WalletTxn_Wallet_Created ON [WalletTxn]([wallet_id],[created_at]);
--CREATE INDEX IX_WalletTxn_Auction        ON [WalletTxn]([auction_id]);
--CREATE INDEX IX_WalletTxn_Bid            ON [WalletTxn]([bid_id]);
--GO

CREATE TABLE [OwnershipLedger] (
  [entry_id] INT IDENTITY(1,1) PRIMARY KEY,
  [nft_id] INT NOT NULL,
  [owner_user_id] INT NOT NULL, -- cualquier User (ganador/transfer)
  [acquired_at] DATETIME NOT NULL,
  [ownership_source_id] SMALLINT NOT NULL, -- 'MINT','AUCTION','TRANSFER'
  [auction_id] INT NULL,                   -- si source='AUCTION'
  [transfer_id] INT NULL,                  -- reservado por si modelas Transfer
  CONSTRAINT FK_OwnerLed_NFT     FOREIGN KEY ([nft_id])             REFERENCES [NFT]([nft_id]),
  CONSTRAINT FK_OwnerLed_User    FOREIGN KEY ([owner_user_id])      REFERENCES [User]([user_id]),
  CONSTRAINT FK_OwnerLed_Source  FOREIGN KEY ([ownership_source_id]) REFERENCES [OwnershipSource]([ownership_source_id]),
  CONSTRAINT FK_OwnerLed_Auction FOREIGN KEY ([auction_id])         REFERENCES [Auction]([auction_id]),
  CONSTRAINT CK_OwnerLedger_NoFuture CHECK ([acquired_at] <= SYSUTCDATETIME())

);
GO

--CREATE INDEX IX_OwnerLed_NFT_Acq    ON [OwnershipLedger]([nft_id],[acquired_at]);
--CREATE INDEX IX_OwnerLed_User_Acq   ON [OwnershipLedger]([owner_user_id],[acquired_at]);
--CREATE INDEX IX_OwnerLed_Source     ON [OwnershipLedger]([ownership_source_id]);
--GO

-- ==========================
-- FALTA 1 FK POR CIRCULARIDAD
-- ==========================
-- Auction.winner_bid_id -> Bid.bid_id (solo posible después de crear Bid)
ALTER TABLE [Auction]
  ADD CONSTRAINT FK_Auction_WinnerBid
  FOREIGN KEY ([winner_bid_id]) REFERENCES [Bid]([bid_id]);
GO

--Tabla para guardar el registro de los emails que deben ser enviados o que han sido enviados
CREATE TABLE EmailLog(
	email_id int IDENTITY(1,1) PRIMARY KEY,
	user_id int NULL,										--destinatario
	template varchar(50) NOT NULL,							--'NFT_RECEIVED','NFT_APPROVED','NFT_REJECTED','AUCTION_STARTED'
	subject varchar(200) NOT NULL,
	body Nvarchar(MAX) NOT NULL,
	ref_table varchar(30) NULL,								--'NFT','Auction','CurationReview'...
	ref_id int NULL,										--id de la tabla referida
	sent_at DATETIME NOT NULL DEFAULT (GETDATE())
);
GO

--Tabla para guardar errores 
CREATE TABLE dbo.ErrorLog (
  error_id      Int IDENTITY PRIMARY KEY,
  error_number  INT            NULL,
  error_table varchar(100) Null,
  error_message NVARCHAR(4000) NULL,
  context_json  NVARCHAR(MAX)  NULL,            -- metadatos: ids involucrados
  created_at    DATETIME       NOT NULL DEFAULT GETUTCDATE()
);


