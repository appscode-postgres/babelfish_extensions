-- INSERT ... EXEC: the forms EXEC @rc = name and EXEC @name, views, and
-- explicit identity values
CREATE TABLE iet_log(k int IDENTITY, n int, s varchar(30))
GO
CREATE TABLE iet(id int IDENTITY(10,5) PRIMARY KEY, a int NOT NULL, b varchar(10) DEFAULT 'dflt', c AS a*2, e decimal(9,2) DEFAULT 1.5)
GO
CREATE TABLE iet_all(a int, b varchar(10))
GO
CREATE TRIGGER iet_tr ON iet AFTER INSERT AS INSERT iet_log SELECT COUNT(*), MAX(b) FROM inserted
GO
CREATE TRIGGER iet_all_tr ON iet_all AFTER INSERT AS INSERT iet_log SELECT COUNT(*), MAX(b) FROM inserted
GO
CREATE PROCEDURE iet_temp AS BEGIN CREATE TABLE #z(a int); INSERT #z VALUES(1),(2); INSERT iet_log VALUES(0, 'in procedure'); SELECT a, 'z' FROM #z END
GO
CREATE PROCEDURE iet_out @n int, @o int = NULL OUTPUT AS BEGIN SET @o = @n * 10; SELECT @n, 'x' + CAST(@n AS varchar(5)); SELECT @n + 1, 'y'; RETURN 7 END
GO

-- return code and OUTPUT
DECLARE @r int, @o int
INSERT iet(b, a) EXEC @r = iet_out 3, @o OUTPUT
SELECT @r, @o
GO
DECLARE @r int, @o int
INSERT iet(a, b) EXEC @r = iet_out 3, @o OUTPUT
SELECT @@ROWCOUNT, @r, @o
INSERT INTO iet_all (a, b) EXECUTE @r=dbo.iet_out @n = 5
SELECT @@ROWCOUNT, @r
GO
DECLARE @r int = 1
INSERT iet_all EXEC @r = sp_executesql N'SELECT 8, ''sp'''
SELECT @r
GO

-- the name in a variable
DECLARE @q sysname = 'iet_out', @r int, @o int
EXEC @q 5
EXEC @r = @q 5, @o OUTPUT
SELECT @r, @o
INSERT iet_all EXEC @q 20
INSERT iet_all(a, b) EXEC @r = @q @n = 30, @o = @o OUTPUT
SELECT @r, @o
SET @q = '[dbo].[iet_temp]'
INSERT iet_all EXEC @q
SET @q = DB_NAME() + '..iet_out'
INSERT iet_all EXEC @q 40
SET @q = 'sp_executesql'
INSERT iet_all EXEC @q N'SELECT @p, ''sp''', N'@p int', 50
SELECT a, b FROM iet_all WHERE a >= 20 ORDER BY a
GO
CREATE FUNCTION iet_fn(@a int) RETURNS int AS BEGIN RETURN @a + 1 END
GO
DECLARE @q sysname = 'iet_fn', @r int
EXEC @r = @q 5
SELECT @r
GO
DECLARE @q sysname = 'iet_nothing'
BEGIN TRY EXEC @q 5 END TRY BEGIN CATCH SELECT ERROR_NUMBER(), XACT_STATE() END CATCH
BEGIN TRY INSERT iet_all EXEC @q 5 END TRY BEGIN CATCH SELECT ERROR_NUMBER(), XACT_STATE() END CATCH
SET @q = NULL
BEGIN TRY EXEC @q 5 END TRY BEGIN CATCH SELECT ERROR_NUMBER(), XACT_STATE() END CATCH
GO
EXEC @undeclared
GO
BEGIN TRY EXEC('INSERT iet_all EXEC @undeclared') END TRY BEGIN CATCH SELECT ERROR_NUMBER(), XACT_STATE() END CATCH
BEGIN TRY EXEC('INSERT iet_all EXEC @undeclared = iet_temp') END TRY BEGIN CATCH SELECT ERROR_NUMBER(), XACT_STATE() END CATCH
GO
-- another procedure each time, one of them calling itself
CREATE PROCEDURE iet_rec @next sysname, @n int AS IF @n > 0 BEGIN DECLARE @m int = @n - 1; EXEC @next @next, @m; INSERT iet_log VALUES(@n, @next) END
GO
TRUNCATE TABLE iet_log
GO
DECLARE @i int = 0, @q sysname
WHILE @i < 4 BEGIN SET @q = CASE WHEN @i % 2 = 0 THEN 'iet_rec' ELSE 'dbo.iet_rec' END; EXEC @q @q, @i; SET @i = @i + 1 END
SELECT s, COUNT(*), SUM(n) FROM iet_log GROUP BY s ORDER BY s
GO

-- views
CREATE VIEW iet_v AS SELECT b, a, id FROM iet
GO
CREATE VIEW iet_v2 AS SELECT a AS a2, b AS b2 FROM iet_v WHERE a < 1000
GO
CREATE VIEW iet_v3 AS SELECT b, a + 1 AS a FROM iet_all
GO
CREATE VIEW iet_v4 AS SELECT b, a FROM iet_all
GO
CREATE VIEW iet_v5 AS SELECT b, a FROM iet_all
GO
CREATE TRIGGER iet_v5_tr ON iet_v5 INSTEAD OF INSERT AS INSERT iet_log SELECT a, 'instead ' + b FROM inserted
GO
DELETE iet
DELETE iet_all
TRUNCATE TABLE iet_log
GO
INSERT iet_v EXEC('SELECT ''v1'', 100')
INSERT iet_v(a, b) EXEC('SELECT 101, ''v2''')
INSERT iet_v2 EXEC sp_executesql N'SELECT 102, ''v3'''
INSERT iet_v2(b2, a2) EXEC('SELECT ''v4'', 103')
SELECT a, b, c, e FROM iet ORDER BY a
GO
INSERT iet_v4 EXEC('SELECT ''v5'', 104')
INSERT iet_v4(a) EXEC iet_out 7
GO
CREATE PROCEDURE iet_one AS SELECT 105
GO
INSERT iet_v4(a) EXEC iet_one
SELECT a, b FROM iet_all ORDER BY a
GO
INSERT iet_v3 EXEC('SELECT ''v'', 1')
GO
INSERT iet_v5 EXEC('SELECT ''v6'', 106')
SELECT n, s FROM iet_log WHERE s LIKE 'instead%'
GO

-- the refusals can be caught and leave the transaction as it is
BEGIN TRAN
BEGIN TRY INSERT iet(a, id) EXEC('SELECT 1, 500') END TRY BEGIN CATCH SELECT ERROR_NUMBER(), XACT_STATE() END CATCH
BEGIN TRY INSERT iet(a, c) EXEC('SELECT 1, 500') END TRY BEGIN CATCH SELECT ERROR_NUMBER(), XACT_STATE() END CATCH
BEGIN TRY INSERT iet_v3 EXEC('SELECT 1, 500') END TRY BEGIN CATCH SELECT ERROR_NUMBER(), XACT_STATE() END CATCH
COMMIT
GO
-- explicit identity values
INSERT iet(a, id) EXEC('SELECT 1, 500')
GO
SET IDENTITY_INSERT iet ON
GO
INSERT iet(a, id) EXEC('SELECT 1, 500 UNION ALL SELECT 2, 600')
SELECT SCOPE_IDENTITY(), IDENT_CURRENT('iet')
GO
INSERT iet_v(a, id) EXEC('SELECT 3, 700')
GO
INSERT iet(a) EXEC('SELECT 4')
GO
SET IDENTITY_INSERT iet OFF
GO
INSERT iet(a) EXEC('SELECT 5')
SELECT id, a, b FROM iet WHERE id >= 500 ORDER BY id
GO
-- a computed column
INSERT iet(a, c) EXEC('SELECT 1, 2')
GO

DROP VIEW iet_v5
DROP VIEW iet_v4
DROP VIEW iet_v3
DROP VIEW iet_v2
DROP VIEW iet_v
DROP PROCEDURE iet_temp
DROP PROCEDURE iet_out
DROP PROCEDURE iet_one
DROP PROCEDURE iet_rec
DROP FUNCTION iet_fn
DROP TABLE iet
DROP TABLE iet_all
DROP TABLE iet_log
GO
