-- INSERT ... EXEC (@string), EXEC (@a + N'text' + @b) and strings of max types as the source, also from
-- sp_executesql, prepared and in triggers; sp_execute and sp_prepexec as the source.
CREATE DATABASE babel_iexs_db
GO
USE babel_iexs_db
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

-- EXEC(@var) forms
DECLARE @a nvarchar(100)=N'SELECT i, s ', @b varchar(max)='FROM src', @c nvarchar(max)=NULL, @r int; DROP TABLE IF EXISTS #t; CREATE TABLE #t(i int, s varchar(20)); INSERT #t EXEC(@a+@b); SELECT @@ROWCOUNT; INSERT INTO #t (i,s) EXECUTE(@a + N' FROM' + ' src WHERE i=' + '1'); SELECT @@ROWCOUNT; SET @b=REPLICATE(CAST(' ' AS varchar(max)),9000)+@b; INSERT #t EXEC(@a+@b); SELECT @@ROWCOUNT; INSERT #t EXEC(@c); SELECT @@ROWCOUNT; INSERT #t EXEC(''); SELECT @@ROWCOUNT; DECLARE @v TABLE(i int, s varchar(20)); INSERT @v EXEC(@a+@b); SELECT COUNT(*) FROM @v; SELECT COUNT(*) FROM #t; INSERT #t EXEC('p_spx'); SELECT @@ROWCOUNT; INSERT #t(s,i) EXEC ('EXEC p_plain'); SELECT @@ROWCOUNT;
GO
DECLARE @a nvarchar(100)=N'SELECT 1,2,3'; INSERT tgt EXEC(@a); SELECT 'next';
GO
DECLARE @a nvarchar(100)=N'SELECT FROM WHERE'; INSERT tgt EXEC(@a); SELECT 'next';
GO
DECLARE @a nvarchar(100)=N'USE tempdb; SELECT 1, DB_NAME()'; INSERT tgt EXEC(@a); SELECT * FROM tgt; SELECT CASE WHEN DB_NAME()='tempdb' THEN 'moved' ELSE 'back' END; TRUNCATE TABLE tgt;
GO
DECLARE @a int=5; INSERT tgt EXEC(@a); SELECT 'next';
GO

-- outer sp_executesql does the INSERT EXEC itself, and prepared
DROP TABLE IF EXISTS #t; CREATE TABLE #t(i int, s varchar(20)); EXEC sp_executesql N'INSERT #t EXEC p_spx; SELECT @@ROWCOUNT; INSERT #t EXEC(@q); SELECT @@ROWCOUNT', N'@q nvarchar(100)', N'EXEC p_spx'; SELECT COUNT(*) FROM #t; DECLARE @h int; EXEC sp_prepexec @h OUTPUT, N'@q nvarchar(100)', N'INSERT #t EXEC(@q)', N'EXEC p_spx'; EXEC sp_execute @h, N'SELECT 1,''z'''; EXEC sp_unprepare @h; SELECT COUNT(*) FROM #t;
GO

-- INSERT EXEC in trigger and in function
CREATE TABLE tr25(i int);
GO
CREATE TRIGGER t25 ON tr25 AFTER INSERT AS INSERT tgt EXEC p_spx; DECLARE @q varchar(99)='SELECT 9,''tr'''; INSERT tgt EXEC(@q);
GO
INSERT tr25 VALUES(1); SELECT * FROM tgt; TRUNCATE TABLE tgt;
GO

-- COMMIT with two open transactions outside
CREATE PROCEDURE b01 AS SELECT 1,'x'; EXEC('COMMIT'); SELECT @@TRANCOUNT,'y';
GO
BEGIN TRAN; BEGIN TRAN; INSERT tgt EXEC b01; SELECT @@ERROR, @@TRANCOUNT;
GO
SELECT @@TRANCOUNT; IF @@TRANCOUNT>0 ROLLBACK; SELECT * FROM tgt; TRUNCATE TABLE tgt;
GO

-- sp_execute and sp_prepexec as the source
DECLARE @h int; EXEC sp_prepare @h OUTPUT, N'@p int', N'SELECT @p, ''prep'''; INSERT tgt EXEC sp_execute @h, 5; SELECT @@ROWCOUNT; EXEC sp_unprepare @h; SELECT * FROM tgt; TRUNCATE TABLE tgt;
GO
DECLARE @h int; INSERT tgt EXEC sp_prepexec @h OUTPUT, N'@p int', N'SELECT @p, ''prepexec''', 6; SELECT @@ROWCOUNT; SELECT CASE WHEN @h>0 THEN 'handle' END; SELECT * FROM tgt; TRUNCATE TABLE tgt;
GO
CREATE PROCEDURE b02 AS DECLARE @h int; EXEC sp_prepexec @h OUTPUT, N'@p int', N'SELECT @p, ''prepexec''', 6; EXEC sp_execute @h, 7; EXEC sp_unprepare @h;
GO
INSERT tgt EXEC b02; SELECT @@ROWCOUNT; SELECT * FROM tgt; TRUNCATE TABLE tgt;
GO

-- conversions
CREATE TABLE cv(i int); CREATE TABLE cd(d datetime); CREATE TABLE cs(s varchar(5)); CREATE TABLE cn(n decimal(4,2)); CREATE TABLE cb(b varbinary(4));
GO
INSERT cv EXEC('SELECT 3000000000'); SELECT @@ERROR;
GO
INSERT cv EXEC('SELECT 12.7'); SELECT @@ERROR; SELECT * FROM cv;
GO
INSERT cd EXEC('SELECT 5'); SELECT @@ERROR; SELECT * FROM cd;
GO
INSERT cd EXEC('SELECT ''notadate'''); SELECT @@ERROR;
GO
INSERT cs EXEC('SELECT 123456'); SELECT @@ERROR;
GO
INSERT cs EXEC('SELECT CAST(''ab'' AS char(20))'); SELECT @@ERROR; SELECT s, DATALENGTH(s) FROM cs;
GO
INSERT cn EXEC('SELECT 123.456'); SELECT @@ERROR;
GO
INSERT cn EXEC('SELECT 12.345'); SELECT @@ERROR; SELECT * FROM cn;
GO

-- system procedure with several result sets; sp_help; DBCC; no columns
INSERT tgt EXEC ('DBCC CHECKIDENT(''lg'', NORESEED) WITH NO_INFOMSGS'); SELECT @@ROWCOUNT;
GO
INSERT tgt EXEC nosuchproc; SELECT @@ERROR;
GO
INSERT tgt EXEC ('EXEC nosuchproc'); SELECT @@ERROR;
GO
INSERT nosuchtable EXEC p_plain; SELECT @@ERROR;
GO

-- target columns: computed, rowversion, list
CREATE TABLE tc(a int, b AS a+1, d varchar(9) DEFAULT 'dd', g uniqueidentifier DEFAULT NEWID(), k int IDENTITY);
GO
CREATE PROCEDURE b13 AS EXEC('SELECT 5; SELECT 6');
GO
INSERT tc(a) EXEC b13; SELECT a,b,d,k,CASE WHEN g IS NULL THEN 'null' ELSE 'guid' END FROM tc;
GO
INSERT tc(b) EXEC b13; SELECT @@ERROR;
GO
INSERT tc(a,a) EXEC('SELECT 1,2'); SELECT @@ERROR;
GO

-- RECOMPILE and RESULT SETS
INSERT tgt EXEC p_plain WITH RECOMPILE; SELECT @@ROWCOUNT; INSERT tgt EXEC sp_executesql N'SELECT 1,''r''' WITH RECOMPILE; SELECT @@ROWCOUNT; TRUNCATE TABLE tgt
GO
INSERT tgt EXEC sp_executesql N'SELECT 1,''r''' WITH RESULT SETS ((a int, b varchar(9)))
GO
-- double quotes, a variable only known in a procedure, a long concatenation, a table variable, a default database
SET QUOTED_IDENTIFIER OFF
GO
DECLARE @w varchar(20) = "FROM src"; INSERT tgt EXEC("SELECT i, 'it''s' " + @w + " WHERE i < 3"); SELECT @@ROWCOUNT; SELECT i, s FROM tgt ORDER BY i; TRUNCATE TABLE tgt
GO
SET QUOTED_IDENTIFIER ON
GO
CREATE PROCEDURE c01 @where nvarchar(max), @n int OUTPUT AS DECLARE @v TABLE(i int, s varchar(20)); INSERT @v (s, i) EXEC (N'SELECT s, i FROM src ' + @where + N' ORDER BY i DESC'); SET @n = @@ROWCOUNT; SELECT i, s FROM @v ORDER BY i;
GO
DECLARE @n int; EXEC c01 N'WHERE i > 1', @n OUTPUT; SELECT @n; EXEC c01 N'WHERE i > 99', @n OUTPUT; SELECT @n
GO
DECLARE @s varchar(max) = 'SELECT 1, ''tail''', @pad varchar(max) = REPLICATE(CAST('-- a comment line' + CHAR(10) AS varchar(max)), 20000); INSERT babel_iexs_db.dbo.tgt EXEC (@pad + @s); SELECT LEN(@pad); SELECT i, s FROM tgt; TRUNCATE TABLE tgt
GO
-- as often as the loop runs
DECLARE @i int = 0, @s nvarchar(100); WHILE @i < 5 BEGIN SET @s = N'SELECT ' + CAST(@i AS nvarchar(5)) + N', ''loop'''; INSERT tgt EXEC (@s); SET @i = @i + 1 END; SELECT i, s FROM tgt ORDER BY i; TRUNCATE TABLE tgt
GO

-- options and clauses with a procedure as the source
INSERT tgt EXEC p_plain WITH RECOMPILE; SELECT @@ROWCOUNT; TRUNCATE TABLE tgt;
GO
INSERT TOP (2) INTO tgt EXEC p_plain; SELECT @@ROWCOUNT;
GO
TRUNCATE TABLE tgt; INSERT tgt EXEC ('SELECT 1, USER_NAME()') AS USER='dbo'; SELECT * FROM tgt; TRUNCATE TABLE tgt;
GO

DROP TABLE IF EXISTS #t, #x, #s, #c, #w, #d, #n
GO
USE master
GO
DROP DATABASE babel_iexs_db
GO
