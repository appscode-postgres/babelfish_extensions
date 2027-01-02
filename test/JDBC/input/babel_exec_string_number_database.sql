-- EXEC (string + @n) makes a string of a number or date, and NULL adds nothing; EXEC db..sp_executesql, also under another name and as the
-- source of an INSERT, runs the string in that database; USE in the string ends with it; INSERT ... EXEC
-- starts a transaction under SET IMPLICIT_TRANSACTIONS ON, its TOP is refused, and AT and AS are as in EXEC.
CREATE DATABASE babel_iexd_db
GO
USE babel_iexd_db
GO
SET NOCOUNT ON
GO
CREATE TABLE src(i int, s varchar(20)); INSERT src VALUES (1,'a'),(2,'b'),(3,'c');
CREATE TABLE lg(n int IDENTITY, t varchar(60));
CREATE TABLE tgt(i int, s varchar(20));
GO
CREATE PROCEDURE p_plain AS SELECT i, s FROM src;
GO
CREATE PROCEDURE p_spx AS EXEC sp_executesql N'SELECT i, s FROM src WHERE i>=@m', N'@m int', @m=2;
GO

-- number variables in EXEC (string + @n)
DECLARE @n int=5, @d decimal(9,3)=1.5, @f float=2.5, @m money=3.456, @b bit=1, @t tinyint=7, @g bigint=9000000000, @z int; EXEC('SELECT '+@n+', '+@d+', '+@f+', '+@m+', '+@b+', '+@t+', '+@g); EXEC(@n+'0+1'); EXEC('SELECT 1'+@n+@t); EXEC('SELECT 1'+@z)
GO
DECLARE @n int=5; INSERT tgt EXEC('SELECT '+@n+', ''n''; SELECT i, s FROM src WHERE i<'+@n); SELECT * FROM tgt ORDER BY i, s; TRUNCATE TABLE tgt
GO

-- the database of sp_executesql
EXEC master..sp_executesql N'SELECT 1, DB_NAME()'; EXEC tempdb.sys.sp_executesql N'SELECT @p, DB_NAME(); EXEC(''SELECT 2, DB_NAME()'')', N'@p int', 3; SELECT COUNT(*) FROM src; DECLARE @s sysname=N'[tempdb].sys.[sp_executesql]'; EXEC @s N'SELECT 4, DB_NAME()'; INSERT tgt EXEC @s N'SELECT 5, DB_NAME()'; INSERT tgt EXEC master.dbo.sp_executesql N'SELECT @p, DB_NAME()', N'@p int', 6; SELECT * FROM tgt ORDER BY i; TRUNCATE TABLE tgt; SELECT CASE WHEN DB_NAME() IN ('master','tempdb') THEN 'moved' ELSE 'back' END;
GO
DECLARE @o int, @r int; EXEC @r=master..sp_executesql N'SELECT @o=COUNT(*) FROM sys.databases WHERE name=''master''; USE tempdb; SELECT DB_NAME()', N'@o int OUTPUT', @o OUTPUT; SELECT @o, @r; SELECT CASE WHEN DB_NAME() IN ('master','tempdb') THEN 'moved' ELSE 'back' END;
GO
EXEC master..sp_executesql N'SELECT COUNT(*) FROM src'; SELECT @@ERROR, CASE WHEN DB_NAME()='master' THEN 'moved' ELSE 'back' END;
GO
BEGIN TRY EXEC tempdb..sp_executesql N'SELECT 1/0' END TRY BEGIN CATCH SELECT ERROR_NUMBER(), CASE WHEN DB_NAME()='tempdb' THEN 'moved' ELSE 'back' END END CATCH;
GO
EXEC nosuchdb..sp_executesql N'SELECT 1'; SELECT @@ERROR;
GO
INSERT tgt EXEC nosuchdb..sp_executesql N'SELECT 1,''x'''; SELECT @@ERROR;
GO

-- implicit transactions
SET IMPLICIT_TRANSACTIONS ON; INSERT tgt EXEC p_plain; SELECT @@TRANCOUNT; ROLLBACK; SET IMPLICIT_TRANSACTIONS OFF; SELECT COUNT(*) FROM tgt
GO
SET IMPLICIT_TRANSACTIONS ON; INSERT tgt EXEC('SELECT 1,''x'''); SELECT @@TRANCOUNT; ROLLBACK; DECLARE @q varchar(99)='SELECT 1,''y'''; INSERT tgt EXEC(@q); SELECT @@TRANCOUNT; ROLLBACK; INSERT tgt EXEC sp_executesql N'SELECT 1,''z'''; SELECT @@TRANCOUNT; COMMIT; SET IMPLICIT_TRANSACTIONS OFF; SELECT COUNT(*) FROM tgt; TRUNCATE TABLE tgt
GO

-- temp table and proc of another database
CREATE TABLE #t(i int); INSERT #t VALUES(1); EXEC tempdb..sp_executesql N'SELECT COUNT(*) FROM #t; INSERT #t VALUES(2)'; SELECT COUNT(*) FROM #t; INSERT #t EXEC tempdb..sp_executesql N'SELECT i+10 FROM #t'; SELECT * FROM #t ORDER BY i; DROP TABLE #t
GO
DECLARE @s varchar(20), @n nvarchar(20), @i int; EXEC('SELECT 1, ''a'+@s+'''') ; EXEC(N'SELECT 2, ''b'+@n+N''''); EXEC('SELECT 3, '''+@s+@n+@i+''''); EXEC(@s+@n)
GO
DECLARE @d datetime='2020-01-02 03:04:05', @g uniqueidentifier='00000000-0000-0000-0000-000000000001'; EXEC('SELECT 5, '''+@d+''''); EXEC('SELECT 6, '''+@g+'''')
GO
DECLARE @s varchar(20); INSERT tgt EXEC('SELECT 7, ''x'+@s+''''); SELECT * FROM tgt; TRUNCATE TABLE tgt
GO

INSERT TOP (2) INTO tgt EXEC p_plain
GO
INSERT TOP (2) INTO tgt EXEC ('SELECT 1, ''x''')
GO
INSERT tgt EXEC ('SELECT 1, ''x''') AT srv
GO
INSERT tgt EXEC ('SELECT 1, ''x''') AS USER = 'dbo'
GO
SELECT COUNT(*) FROM tgt
GO

-- sp_executesql of another database as the source
DROP TABLE IF EXISTS #n; CREATE TABLE #n(a int, b varchar(128)); INSERT #n EXEC master..sp_executesql N'SELECT 1, DB_NAME()'; INSERT #n EXEC master.dbo.sp_executesql N'SELECT 2, DB_NAME()'; INSERT #n EXEC master.sys.sp_executesql N'EXEC(''SELECT 3, DB_NAME()'')'; SELECT * FROM #n;
GO

DROP TABLE IF EXISTS #t, #x, #s, #c, #w, #d, #n
GO
USE master
GO
DROP DATABASE babel_iexd_db
GO
