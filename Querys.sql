--Crear los querys

-- 1. Eficiencia de curadores
DECLARE @from DATETIME = DATEADD(DAY, -30, GETUTCDATE());
DECLARE @to   DATETIME = GETUTCDATE();

;WITH base AS (
  SELECT
    cr.curator_id,
    cr.nft_id,
    cr.reviewed_at,
    cr.decision,  -- 1=aprobado, 0=rechazado
    n.created_at AS nft_created_at,
    -- Cambiamos HOUR por MINUTE y lo dividimos entre 60.0 para conservar los decimales
    CAST(DATEDIFF(MINUTE, n.created_at, cr.reviewed_at) / 60.0 AS DECIMAL(9,2)) AS review_hours
  FROM dbo.CurationReview cr
  JOIN dbo.NFT n ON n.nft_id = cr.nft_id
  WHERE cr.reviewed_at BETWEEN @from AND @to
)
SELECT
  cu.user_id AS curator_id,
  u.name AS curator_name,
  COUNT(*) AS total_reviewed,
  CAST(AVG(b.review_hours) AS DECIMAL(9,2)) AS avg_review_hours,
  SUM(CASE WHEN b.decision = 1 THEN 1 ELSE 0 END) AS approved,
  SUM(CASE WHEN b.decision = 0 THEN 1 ELSE 0 END) AS rejected,
  CAST(
    100.0 * SUM(CASE WHEN b.decision = 0 THEN 1 ELSE 0 END) / NULLIF(COUNT(*), 0)
    AS DECIMAL(5,2)
  ) AS reject_rate_pct
FROM base b
JOIN dbo.Curator cu ON cu.user_id = b.curator_id
JOIN dbo.[User] u ON u.user_id = cu.user_id
GROUP BY cu.user_id, u.name
ORDER BY total_reviewed DESC, avg_review_hours ASC;

-----------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------

-- 2. Actividad de coleccionistas 
DECLARE @from DATETIME = DATEADD(DAY,-30,GETUTCDATE());
DECLARE @to   DATETIME = GETUTCDATE();

;WITH
-- Ofertas hechas por usuario en el periodo
bids_agg AS (
  SELECT
    b.bidder_id,
    COUNT(*)                   AS total_bids,
    COUNT(DISTINCT b.auction_id) AS auctions_participated
  FROM dbo.Bid b
  WHERE b.placed_at BETWEEN @from AND @to
  GROUP BY b.bidder_id
),

-- Subastas ganadas: contamos cuántas subastas cerradas en el periodo ganó cada usuario
wins_agg AS (
  SELECT
    b.bidder_id AS winner_user_id,
    COUNT(DISTINCT a.auction_id) AS auctions_won
  FROM dbo.Auction a
  JOIN dbo.AuctionStatus s ON s.auction_status_id = a.auction_status_id AND s.code = 'FINISHED'
  JOIN dbo.Bid b ON b.bid_id = a.winner_bid_id            -- obtenemos el bidder_id del bid ganador
  WHERE a.closed_at BETWEEN @from AND @to
  GROUP BY b.bidder_id
),

-- Cargos reales (lo que se debitó) por user_id en el periodo. Aseguramos decimal con escala
charges_agg AS (
  SELECT
    w.user_id,
    SUM(CAST(wt.amount AS DECIMAL(18,8))) AS total_invested_eth
  FROM dbo.WalletTxn wt
  JOIN dbo.TxnType tt ON tt.txn_type_id = wt.txn_type_id AND tt.code = 'AUCTION_CHARGE'
  JOIN dbo.Wallet w   ON w.wallet_id = wt.wallet_id
  WHERE wt.created_at BETWEEN @from AND @to
  GROUP BY w.user_id
)

SELECT
  u.user_id                     AS collector_id,
  u.name                        AS collector_name,
  u.email,
  u.created_at                  AS registered_at,
  ISNULL(bi.total_bids,0)       AS total_bids,
  ISNULL(wi.auctions_won,0)     AS auctions_won,
  CAST(ISNULL(ch.total_invested_eth,0) AS DECIMAL(18,8)) AS total_invested_eth,
  CAST(
    100.0 * ISNULL(wi.auctions_won,0) / NULLIF(ISNULL(bi.auctions_participated,0),0)
    AS DECIMAL(5,2)
  ) AS success_rate_pct,
  CAST(
    1.0 * ISNULL(bi.total_bids,0) / NULLIF(ISNULL(bi.auctions_participated,0),0)
    AS DECIMAL(9,2)
  ) AS avg_bids_per_auction
FROM bids_agg bi
JOIN dbo.[User] u ON u.user_id = bi.bidder_id
LEFT JOIN wins_agg wi ON wi.winner_user_id = u.user_id
LEFT JOIN charges_agg ch ON ch.user_id = u.user_id
ORDER BY total_invested_eth DESC, auctions_won DESC, total_bids DESC;

-----------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------


-- 3. Valorización de artistas en el tiempo
DECLARE @from DATETIME = DATEADD(DAY,-365,GETUTCDATE());
DECLARE @to   DATETIME = GETUTCDATE();

;WITH sold AS (
  SELECT 
    a.auction_id,
    a.nft_id,
    a.closed_at,
    CAST(a.current_price_eth AS DECIMAL(18,8)) AS current_price_eth
  FROM dbo.Auction a
  JOIN dbo.AuctionStatus s
    ON s.auction_status_id = a.auction_status_id AND s.code = 'FINISHED'
  WHERE a.winner_bid_id IS NOT NULL
    AND a.closed_at BETWEEN @from AND @to
),
rn AS (
  SELECT
    n.nft_id,
    n.[name] AS nft_name,
    n.artist_id,
    s.closed_at,
    s.current_price_eth,
    ROW_NUMBER() OVER (PARTITION BY n.nft_id ORDER BY s.closed_at ASC) AS rn_asc,
    ROW_NUMBER() OVER (PARTITION BY n.nft_id ORDER BY s.closed_at DESC) AS rn_desc
  FROM sold s
  JOIN dbo.NFT n ON n.nft_id = s.nft_id
),
first_sale AS (
  SELECT 
    nft_id, nft_name, artist_id,
    closed_at AS first_sale_at,
    current_price_eth AS first_price_eth
  FROM rn
  WHERE rn_asc = 1
),
last_sale AS (
  SELECT 
    nft_id,
    closed_at AS last_sale_at,
    current_price_eth AS last_price_eth
  FROM rn
  WHERE rn_desc = 1
),
per_nft AS (
  SELECT 
    f.nft_id,
    f.nft_name,
    f.artist_id,
    f.first_sale_at,
    l.last_sale_at,
    f.first_price_eth,
    l.last_price_eth,
    CASE 
      WHEN f.first_price_eth > 0 THEN 
      CAST(l.last_price_eth - f.first_price_eth AS DECIMAL(18,8)) / NULLIF(CAST(f.first_price_eth AS DECIMAL(18,8)),0)
      ELSE NULL 
    END AS revaluation_ratio
  FROM first_sale f
  JOIN last_sale l ON l.nft_id = f.nft_id
),
artist_sales_base AS (
  SELECT 
    n.artist_id,
    s.closed_at,
    s.current_price_eth,
    MIN(s.closed_at) OVER (PARTITION BY n.artist_id) AS min_closed_at
  FROM sold s
  JOIN dbo.NFT n ON n.nft_id = s.nft_id
),
price_trend AS (
  SELECT 
    artist_id,
    COUNT(*) AS total_sales,
    SUM(DATEDIFF(DAY, min_closed_at, closed_at)) AS time_sum,
    SUM(current_price_eth) AS price_sum,
    SUM(DATEDIFF(DAY, min_closed_at, closed_at) * current_price_eth) AS time_price_sum,
    SUM(POWER(DATEDIFF(DAY, min_closed_at, closed_at), 2)) AS time_sq_sum,
    SUM(POWER(current_price_eth, 2)) AS price_sq_sum
  FROM artist_sales_base
  GROUP BY artist_id
)
SELECT
  a.user_id AS artist_id,
  u.name AS artist_name,
  COUNT(DISTINCT p.nft_id) AS nfts_with_sales,
  CAST(100.0 * AVG(CAST(p.revaluation_ratio AS DECIMAL(18,8))) AS DECIMAL(10,4)) AS avg_revaluation_pct,
  MIN(p.first_sale_at) AS earliest_sale,
  MAX(p.last_sale_at) AS latest_sale,
  CAST(
    CASE 
      WHEN pt.total_sales > 1 AND 
           (pt.time_sq_sum - POWER(pt.time_sum,2)/pt.total_sales) <> 0 AND 
           (pt.price_sq_sum - POWER(pt.price_sum,2)/pt.total_sales) <> 0
      THEN
        (pt.time_price_sum - (pt.time_sum * pt.price_sum / pt.total_sales)) /
        SQRT(
          (pt.time_sq_sum - POWER(pt.time_sum,2)/pt.total_sales) * 
          (pt.price_sq_sum - POWER(pt.price_sum,2)/pt.total_sales)
        )
      ELSE 0
    END AS DECIMAL(6,3)
  ) AS corr_price_time,
  ISNULL(pt.total_sales,0) AS total_sales
FROM per_nft p
JOIN dbo.Artist a ON a.user_id = p.artist_id
JOIN dbo.[User] u ON u.user_id = a.user_id
LEFT JOIN price_trend pt ON pt.artist_id = a.user_id
GROUP BY 
  a.user_id, 
  u.name, 
  pt.total_sales, pt.time_sum, pt.price_sum, 
  pt.time_price_sum, pt.time_sq_sum, pt.price_sq_sum
ORDER BY avg_revaluation_pct DESC, total_sales DESC;

-----------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------
-----------------------------------------------------------------------------------------------


--4. Metricas de desempeño
DECLARE @from DATETIME = DATEADD(MONTH,-6,GETUTCDATE()); -- últimos 6 meses
DECLARE @to   DATETIME = GETUTCDATE();

;WITH finished AS (
  SELECT a.auction_id, a.nft_id, a.closed_at, a.winner_bid_id, a.current_price_eth
  FROM dbo.Auction a
  JOIN dbo.AuctionStatus s ON s.auction_status_id = a.auction_status_id AND s.code='FINISHED'
  WHERE a.closed_at BETWEEN @from AND @to
),
bids AS (
  SELECT b.auction_id, COUNT(*) AS bids_count
  FROM dbo.Bid b
  WHERE b.placed_at BETWEEN @from AND @to
  GROUP BY b.auction_id
),
pay_artist AS (
  SELECT wt.auction_id, SUM(wt.amount) AS amount_eth
  FROM dbo.WalletTxn wt
  JOIN dbo.TxnType tt ON tt.txn_type_id = wt.txn_type_id AND tt.code='PAY_ARTIST'
  WHERE wt.created_at BETWEEN @from AND @to
  GROUP BY wt.auction_id
),
artist_per_auction AS (
  SELECT f.auction_id, n.artist_id
  FROM finished f
  JOIN dbo.NFT n ON n.nft_id = f.nft_id
)
SELECT
  DATEFROMPARTS(YEAR(f.closed_at), MONTH(f.closed_at), 1) AS period_month,
  COUNT(*)                                                AS auctions_finished,
  COUNT(DISTINCT a.artist_id)                             AS unique_artists,
  SUM(ISNULL(b.bids_count,0))                             AS total_bids,
  SUM(ISNULL(p.amount_eth,0))                             AS total_moved_eth,
  CAST(1.0 * SUM(ISNULL(b.bids_count,0)) / NULLIF(COUNT(*),0) AS DECIMAL(9,2)) AS avg_bids_per_auction,
  CAST(AVG(CASE WHEN f.winner_bid_id IS NOT NULL THEN f.current_price_eth END) AS DECIMAL(18,8)) AS avg_sale_price_eth,
  CAST(100.0 * SUM(CASE WHEN f.winner_bid_id IS NOT NULL THEN 1 ELSE 0 END) / NULLIF(COUNT(*),0) AS DECIMAL(5,2)) AS success_rate_pct
FROM finished f
LEFT JOIN bids b                ON b.auction_id = f.auction_id
LEFT JOIN pay_artist p          ON p.auction_id = f.auction_id
LEFT JOIN artist_per_auction a  ON a.auction_id = f.auction_id
GROUP BY DATEFROMPARTS(YEAR(f.closed_at), MONTH(f.closed_at), 1)
ORDER BY period_month DESC;



--Query 3 correjido
-- 3. Valorización de artistas en el tiempo (versión robusta: sin divide-by-zero)
DECLARE @from DATETIME = DATEADD(DAY,-365,GETUTCDATE());
DECLARE @to   DATETIME = GETUTCDATE();

;WITH sold AS (
  SELECT 
    a.auction_id,
    a.nft_id,
    a.closed_at,
    CAST(a.current_price_eth AS DECIMAL(18,8)) AS current_price_eth
  FROM dbo.Auction a
  JOIN dbo.AuctionStatus s
    ON s.auction_status_id = a.auction_status_id AND s.code = 'FINISHED'
  WHERE a.winner_bid_id IS NOT NULL
    AND a.closed_at BETWEEN @from AND @to
),
rn AS (
  SELECT
    n.nft_id,
    n.[name] AS nft_name,
    n.artist_id,
    s.closed_at,
    s.current_price_eth,
    ROW_NUMBER() OVER (PARTITION BY n.nft_id ORDER BY s.closed_at ASC, s.auction_id ASC)  AS rn_asc,
    ROW_NUMBER() OVER (PARTITION BY n.nft_id ORDER BY s.closed_at DESC, s.auction_id DESC) AS rn_desc
  FROM sold s
  JOIN dbo.NFT n ON n.nft_id = s.nft_id
),
first_sale AS (
  SELECT 
    nft_id, nft_name, artist_id,
    closed_at AS first_sale_at,
    current_price_eth AS first_price_eth
  FROM rn
  WHERE rn_asc = 1
),
last_sale AS (
  SELECT 
    nft_id,
    closed_at AS last_sale_at,
    current_price_eth AS last_price_eth
  FROM rn
  WHERE rn_desc = 1
),
per_nft AS (
  SELECT 
    f.nft_id,
    f.nft_name,
    f.artist_id,
    f.first_sale_at,
    l.last_sale_at,
    f.first_price_eth,
    l.last_price_eth,
    CASE 
      WHEN f.first_price_eth > 0 THEN 
        CAST(l.last_price_eth - f.first_price_eth AS DECIMAL(18,8)) 
        / NULLIF(CAST(f.first_price_eth AS DECIMAL(18,8)),0)
      ELSE NULL 
    END AS revaluation_ratio
  FROM first_sale f
  JOIN last_sale  l ON l.nft_id = f.nft_id
),
artist_sales_base AS (
  SELECT 
    n.artist_id,
    s.closed_at,
    s.current_price_eth,
    MIN(s.closed_at) OVER (PARTITION BY n.artist_id) AS min_closed_at
  FROM sold s
  JOIN dbo.NFT n ON n.nft_id = s.nft_id
),
price_trend AS (
  -- Agregamos con casts a FLOAT para estadística robusta
  SELECT 
    artist_id,
    COUNT(*)                                               AS total_sales,
    SUM(CAST(DATEDIFF(DAY, min_closed_at, closed_at) AS FLOAT))                 AS time_sum,
    SUM(CAST(current_price_eth AS FLOAT))                                      AS price_sum,
    SUM(CAST(DATEDIFF(DAY, min_closed_at, closed_at) AS FLOAT) 
        * CAST(current_price_eth AS FLOAT))                                     AS time_price_sum,
    SUM(POWER(CAST(DATEDIFF(DAY, min_closed_at, closed_at) AS FLOAT), 2.0))     AS time_sq_sum,
    SUM(POWER(CAST(current_price_eth AS FLOAT), 2.0))                            AS price_sq_sum
  FROM artist_sales_base
  GROUP BY artist_id
),
price_trend_stats AS (
  -- Precalcular covarianza y varianzas con protección NULLIF
  SELECT
    pt.artist_id,
    pt.total_sales,
    -- Varianza del tiempo (Sxx) y del precio (Syy)
    (pt.time_sq_sum  - (pt.time_sum  * pt.time_sum  / NULLIF(CAST(pt.total_sales AS FLOAT),0))) AS var_time,
    (pt.price_sq_sum - (pt.price_sum * pt.price_sum / NULLIF(CAST(pt.total_sales AS FLOAT),0))) AS var_price,
    -- Covarianza (Sxy)
    (pt.time_price_sum - (pt.time_sum * pt.price_sum / NULLIF(CAST(pt.total_sales AS FLOAT),0))) AS cov_time_price
  FROM price_trend pt
)
SELECT
  a.user_id AS artist_id,
  u.name    AS artist_name,
  COUNT(DISTINCT p.nft_id) AS nfts_with_sales,
  -- Promedio de revalorización en %
  CAST(100.0 * AVG(CAST(p.revaluation_ratio AS FLOAT)) AS DECIMAL(10,4)) AS avg_revaluation_pct,
  MIN(p.first_sale_at) AS earliest_sale,
  MAX(p.last_sale_at)  AS latest_sale,
  -- Correlación precio-tiempo (r = Sxy / sqrt(Sxx*Syy)); si no hay varianza, devolver 0
  CAST(
    CASE 
      WHEN pts.total_sales > 1
       AND NULLIF(pts.var_time ,0) IS NOT NULL
       AND NULLIF(pts.var_price,0) IS NOT NULL
       AND (pts.var_time > 0 AND pts.var_price > 0)
      THEN 
        pts.cov_time_price / NULLIF(SQRT(pts.var_time * pts.var_price), 0.0)
      ELSE 0.0
    END AS DECIMAL(6,3)
  ) AS corr_price_time,
  ISNULL(pts.total_sales,0) AS total_sales
FROM per_nft p
JOIN dbo.Artist a   ON a.user_id = p.artist_id
JOIN dbo.[User] u   ON u.user_id = a.user_id
LEFT JOIN price_trend_stats pts ON pts.artist_id = a.user_id
GROUP BY 
  a.user_id, 
  u.name, 
  pts.total_sales, pts.var_time, pts.var_price, pts.cov_time_price
ORDER BY avg_revaluation_pct DESC, total_sales DESC;
