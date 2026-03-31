Use ArteCryptoFinal

--Datos necesarios para los catalogos

--Datos Necesarios para el catalogo de BID Status
Insert into BidStatus Values ('HIGHEST'), ('OUTBID'), ('WINNER');

--Datos Necesarios para el catalogo de Txn_Type
Insert into TxnType Values ('DEPOSIT'), ('WITHDRAW'), ('PAY_ARTIST'),('AUCTION_CHARGE' )

--Datos necesarios para el catalogo de AuctioStatus
Insert Into AuctionStatus Values ('ACTIVE'),('FINISHED'), ('CANCELLED')

--Datos para el catalogo HOLDSTATUS
Insert into HoldStatus Values ('ACTIVE'), ('RELEASED'), ('CAPTURED')

--Datos necesarios para el catalogo OWNERSHIP_SOURCE
Insert into OwnershipSource Values ('MINT'), ('AUCTION'), ('TRANSFER')

--Datos necesarios para el Currency
Insert into Currency Values ('Ethereum')

--Datos necesarios para NFT State
Insert into NFTState Values ('PENDING',0),('APPROVED',1),('REJECTED',1)

--Datos necesarios ContentType
Insert into ContentType Values ('image/png','png',100,800,600,0)

--Datos necesarios para platform
Insert into Platform Values (72,0.1,5,GETDATE())

