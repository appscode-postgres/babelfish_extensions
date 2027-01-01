-- An INSERT ... EXEC is still active while its triggers run: another one in a
-- trigger is refused with 8164, as one in the procedure is
CREATE TABLE ient(a int)
GO
CREATE TABLE ient_log(a int)
GO
CREATE PROCEDURE ient_p @n int = 0 AS BEGIN SELECT @n; RETURN @n + 1 END
GO
CREATE PROCEDURE ient_q AS SELECT 5
GO
CREATE TRIGGER ient_tr ON ient AFTER INSERT AS BEGIN INSERT ient_log EXEC ient_p 9; INSERT ient_log VALUES(-1) END
GO

-- ends the batch and the transaction
INSERT ient EXEC ient_p 1
SELECT 'not here'
GO
INSERT ient EXEC ient_q
GO
INSERT ient EXEC('SELECT 1')
GO
INSERT ient EXEC sp_executesql N'SELECT 1'
GO
DECLARE @p sysname = 'ient_q'
INSERT ient EXEC @p
GO
BEGIN TRAN
INSERT ient_log VALUES(5)
INSERT ient EXEC ient_p 1
SELECT 'not here'
GO
SELECT @@TRANCOUNT, (SELECT COUNT(*) FROM ient), (SELECT COUNT(*) FROM ient_log)
GO
-- caught, and the transaction is doomed
BEGIN TRAN
BEGIN TRY INSERT ient EXEC ient_p 1 END TRY BEGIN CATCH SELECT ERROR_NUMBER(), ERROR_SEVERITY(), ERROR_STATE(), ERROR_PROCEDURE(), XACT_STATE(), @@TRANCOUNT END CATCH
ROLLBACK
GO
BEGIN TRY INSERT ient EXEC ient_p 1 END TRY BEGIN CATCH SELECT ERROR_NUMBER(), XACT_STATE() END CATCH
SELECT 'goes on', COUNT(*) FROM ient
GO
-- legal: no INSERT ... EXEC outside, also after the errors
INSERT ient VALUES(1)
INSERT ient SELECT 2
SELECT a FROM ient_log ORDER BY a
GO
TRUNCATE TABLE ient
TRUNCATE TABLE ient_log
DROP TRIGGER ient_tr
GO

-- in a trigger further down
CREATE TABLE ient_2(a int)
GO
CREATE TRIGGER ient_2_tr ON ient_2 AFTER INSERT AS BEGIN CREATE TABLE #z(a int); INSERT #z EXEC('SELECT 1'); INSERT ient_log SELECT a FROM #z END
GO
CREATE TRIGGER ient_tr ON ient AFTER INSERT AS INSERT ient_2 VALUES(3)
GO
INSERT ient EXEC ient_p 1
GO
INSERT ient VALUES(1)
GO
SELECT (SELECT COUNT(*) FROM ient), (SELECT COUNT(*) FROM ient_2), (SELECT COUNT(*) FROM ient_log)
GO
-- and in an INSTEAD OF trigger
CREATE TABLE ient_3(a int)
GO
CREATE TRIGGER ient_3_tr ON ient_3 INSTEAD OF INSERT AS INSERT ient_log EXEC ient_q
GO
INSERT ient_3 EXEC ient_p 1
GO
INSERT ient_3 VALUES(1)
GO
SELECT a FROM ient_log ORDER BY a
GO

DROP TABLE ient_3
DROP TABLE ient_2
DROP TABLE ient
DROP TABLE ient_log
DROP PROCEDURE ient_p
DROP PROCEDURE ient_q
GO
