CREATE TRIGGER dbo.trg_WalletHold_ModifyBalance
ON dbo.WalletHold
AFTER INSERT, UPDATE
AS
BEGIN
  SET NOCOUNT ON;

  -- Proyección de estados (sin devolver resultados)
  DECLARE @i TABLE(hold_id INT, wallet_id INT, amount DECIMAL(18,8), new_status NVARCHAR(20));
  INSERT INTO @i
  SELECT i.hold_id, i.wallet_id, i.amount, hs.code
  FROM inserted i
  JOIN dbo.HoldStatus hs ON hs.hold_status_id = i.hold_status_id;

  DECLARE @d TABLE(hold_id INT, wallet_id INT, amount DECIMAL(18,8), old_status NVARCHAR(20));
  INSERT INTO @d
  SELECT d.hold_id, d.wallet_id, d.amount, hs.code
  FROM deleted d
  JOIN dbo.HoldStatus hs ON hs.hold_status_id = d.hold_status_id;

  -- 1) INSERTs nuevos en ACTIVE => restar saldo (sumado por wallet)
  UPDATE w
  SET w.available_balance = w.available_balance - ia.total_amount
  FROM dbo.Wallet w
  JOIN (
    SELECT i.wallet_id, SUM(i.amount) AS total_amount
    FROM @i i
    LEFT JOIN @d d ON d.hold_id = i.hold_id
    WHERE d.hold_id IS NULL            -- filas nuevas
      AND i.new_status = 'ACTIVE'
    GROUP BY i.wallet_id
  ) ia ON ia.wallet_id = w.wallet_id;

  -- 2) UPDATE ACTIVE→RELEASED => sumar saldo (sumado por wallet)
  UPDATE w
  SET w.available_balance = w.available_balance + tr.total_amount
  FROM dbo.Wallet w
  JOIN (
    SELECT i.wallet_id, SUM(d.amount) AS total_amount
    FROM @i i
    JOIN @d d ON d.hold_id = i.hold_id
    WHERE d.old_status = 'ACTIVE' AND i.new_status = 'RELEASED'
    GROUP BY i.wallet_id
  ) tr ON tr.wallet_id = w.wallet_id;

  -- ACTIVE→CAPTURED => sin efecto en saldo (ya se descontó en el INSERT)
END
GO
