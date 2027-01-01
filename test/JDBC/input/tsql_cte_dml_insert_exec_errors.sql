-- UPDATE, DELETE and MERGE of a CTE lock their rows first. INSERT ... EXEC and triggers around and inside them,
-- with an error in the lock step, in the statement and in a trigger: what they set up is taken down in each case.
CREATE TABLE cie_t (id int PRIMARY KEY, v int, d int)
CREATE TABLE cie_log (n int IDENTITY, what varchar(40), rows int)
CREATE TABLE cie_out (id int, v int)
INSERT cie_t VALUES (1, 10, 1), (2, 20, 0), (3, 30, 1)
GO
CREATE TRIGGER cie_tr ON cie_t AFTER UPDATE AS
BEGIN
  DECLARE @n int = (SELECT COUNT(*) FROM inserted)
  INSERT cie_log (what, rows) VALUES ('trigger', @n)
  IF EXISTS (SELECT 1 FROM inserted WHERE v = 666) THROW 50001, 'refused by the trigger', 1;
  WITH c AS (SELECT TOP (1) * FROM cie_log WHERE what = 'trigger' ORDER BY n DESC) UPDATE c SET what = 'trigger, changed'
END
GO
CREATE PROCEDURE cie_p @mode varchar(20) AS
BEGIN
  IF @mode = 'ok' WITH c AS (SELECT TOP (2) * FROM cie_t ORDER BY id) UPDATE c SET v = v + 1
  IF @mode = 'lock' WITH c AS (SELECT * FROM cie_t WHERE 10 / d > 0) UPDATE c SET v = v + 1
  IF @mode = 'set' WITH c AS (SELECT * FROM cie_t) UPDATE c SET v = 10 / d
  IF @mode = 'trigger' WITH c AS (SELECT TOP (1) * FROM cie_t ORDER BY id) UPDATE c SET v = 666
  IF @mode = 'merge' WITH c AS (SELECT TOP (2) * FROM cie_t ORDER BY id) MERGE c USING (VALUES (1), (9)) s(id) ON c.id = s.id WHEN MATCHED THEN UPDATE SET v = c.v + 100;
  SELECT id, v FROM cie_t
END
GO
CREATE PROCEDURE cie_try @mode varchar(20) AS
BEGIN
  BEGIN TRY
    INSERT cie_out EXEC cie_p @mode
  END TRY
  BEGIN CATCH
    SELECT ERROR_NUMBER() AS number, ERROR_MESSAGE() AS message, XACT_STATE() AS state
  END CATCH
END
GO
INSERT cie_out EXEC cie_p 'ok'
SELECT * FROM cie_out ORDER BY id, v
SELECT * FROM cie_log ORDER BY n
GO
EXEC cie_try 'lock'
EXEC cie_try 'set'
EXEC cie_try 'trigger'
EXEC cie_try 'merge'
SELECT * FROM cie_t ORDER BY id
SELECT COUNT(*) FROM cie_out
SELECT what, rows FROM cie_log ORDER BY n
GO
-- the same without INSERT ... EXEC, and with a good statement after each error
DELETE cie_out
DELETE cie_log
GO
EXEC cie_p 'lock'
GO
EXEC cie_p 'ok'
GO
EXEC cie_p 'trigger'
GO
EXEC cie_p 'merge'
GO
SELECT what, rows FROM cie_log ORDER BY n
GO
-- in a transaction
BEGIN TRANSACTION
EXEC cie_try 'lock'
SELECT @@TRANCOUNT, XACT_STATE()
IF XACT_STATE() = 1 EXEC cie_try 'ok'
IF @@TRANCOUNT > 0 ROLLBACK
SELECT COUNT(*) FROM cie_out
GO
BEGIN TRANSACTION
EXEC cie_try 'ok'
EXEC cie_try 'ok'
COMMIT
SELECT COUNT(*) FROM cie_out
SELECT * FROM cie_t ORDER BY id
GO
-- INSERT ... EXEC into a table with a trigger that changes the rows through a CTE
CREATE TRIGGER cie_tr2 ON cie_out AFTER INSERT AS
BEGIN
  WITH c AS (SELECT o.id, o.v, ROW_NUMBER() OVER (PARTITION BY id ORDER BY v DESC) rn FROM cie_out o) DELETE c WHERE rn > 1
  IF EXISTS (SELECT 1 FROM cie_t WHERE id = 99) WITH c AS (SELECT * FROM cie_out WHERE 1 / (v - v) = 1) UPDATE c SET v = 0
END
GO
INSERT cie_out EXEC cie_p 'ok'
SELECT * FROM cie_out ORDER BY id
GO
INSERT cie_t VALUES (99, 99, 1)
EXEC cie_try 'ok'
DELETE cie_t WHERE id = 99
EXEC cie_try 'ok'
SELECT * FROM cie_out ORDER BY id
GO
-- a trigger of a CTE statement that runs INSERT ... EXEC of a procedure with a CTE statement
CREATE TABLE cie_u (id int, v int)
INSERT cie_u VALUES (1, 1), (2, 2)
GO
CREATE PROCEDURE cie_q AS
BEGIN
  WITH c AS (SELECT TOP (1) * FROM cie_out ORDER BY id) UPDATE c SET v = v + 1000
  SELECT 1, MAX(v) FROM cie_out
END
GO
CREATE TRIGGER cie_tr3 ON cie_u AFTER UPDATE AS
BEGIN
  DECLARE @r TABLE (id int, v int)
  INSERT @r EXEC cie_q
  INSERT cie_log (what, rows) SELECT 'from cie_q', v FROM @r
END
GO
WITH c AS (SELECT TOP (1) * FROM cie_u ORDER BY id DESC) UPDATE c SET v = 5 OUTPUT inserted.id, inserted.v
SELECT * FROM cie_u ORDER BY id
SELECT what, rows FROM cie_log WHERE what = 'from cie_q'
GO
DROP TABLE cie_u
DROP TABLE cie_t
DROP TABLE cie_log
DROP TABLE cie_out
DROP PROCEDURE cie_p
DROP PROCEDURE cie_q
DROP PROCEDURE cie_try
GO
