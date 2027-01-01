-- INSERT ... EXEC into a table with an AFTER trigger, from a procedure with
-- statements of its own: the rows for the trigger were kept in freed memory
CREATE TABLE ietr_log(k int IDENTITY, n int, s varchar(30))
GO
CREATE TABLE ietr(id int IDENTITY(10,5) PRIMARY KEY, a int NOT NULL, b varchar(10) DEFAULT 'dflt', c AS a*2, e decimal(9,2) DEFAULT 1.5)
GO
CREATE TABLE ietr_all(a int, b varchar(10))
GO
CREATE TRIGGER ietr_tr ON ietr AFTER INSERT AS INSERT ietr_log SELECT COUNT(*), MAX(b) FROM inserted
GO
CREATE TRIGGER ietr_all_tr ON ietr_all AFTER INSERT AS INSERT ietr_log SELECT COUNT(*), MAX(b) FROM inserted
GO
CREATE PROCEDURE ietr_temp AS BEGIN CREATE TABLE #z(a int); INSERT #z VALUES(1),(2); INSERT ietr_log VALUES(0, 'in procedure'); SELECT a, 'z' FROM #z END
GO
CREATE PROCEDURE ietr_bad AS BEGIN CREATE TABLE #z(a int); INSERT #z VALUES(1); SELECT a, 'z' FROM #z; SELECT 1/0, 'z' END
GO

-- a trigger reads the rows a procedure with statements of its own made
INSERT ietr(a, b) EXEC ietr_temp
GO
INSERT ietr_all EXEC ietr_temp
GO
INSERT ietr_all EXEC('CREATE TABLE #y(a int); INSERT #y VALUES(3); SELECT a, ''string'' FROM #y')
GO
SELECT a, b FROM ietr ORDER BY id
SELECT a, b FROM ietr_all ORDER BY a
SELECT n, s FROM ietr_log ORDER BY k
GO
-- after a procedure that fails, in a transaction that goes on
BEGIN TRAN
BEGIN TRY INSERT ietr_all EXEC ietr_bad END TRY BEGIN CATCH SELECT ERROR_NUMBER(), XACT_STATE() END CATCH
INSERT ietr_all EXEC ietr_temp
SELECT COUNT(*) FROM ietr_all
ROLLBACK
GO
-- a trigger that runs an INSERT ... EXEC itself
CREATE TABLE ietr_outer(a int)
GO
CREATE TRIGGER ietr_outer_tr ON ietr_outer AFTER INSERT AS BEGIN INSERT ietr_all EXEC ietr_temp; INSERT ietr_log SELECT COUNT(*), 'outer' FROM inserted END
GO
TRUNCATE TABLE ietr_log
GO
INSERT ietr_outer VALUES (1), (2), (3)
SELECT n, s FROM ietr_log ORDER BY k
GO

DROP TABLE ietr_outer
DROP TABLE ietr
DROP TABLE ietr_all
DROP TABLE ietr_log
DROP PROCEDURE ietr_temp
DROP PROCEDURE ietr_bad
GO
