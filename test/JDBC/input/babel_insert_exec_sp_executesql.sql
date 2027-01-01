CREATE TABLE babel_ies_t(id int identity(1,1), a int, b varchar(10))
GO
CREATE TABLE babel_ies_log(a int)
GO

-- without and with parameters, positional and named
INSERT babel_ies_t(a, b) EXEC sp_executesql N'SELECT 1, ''x'''
INSERT babel_ies_t(a, b) EXEC sys.sp_executesql N'SELECT @a, @b', N'@a int, @b varchar(10)', 2, 'y'
INSERT INTO babel_ies_t(a, b) EXECUTE sp_executesql @stmt = N'SELECT @a, ''z''', @params = N'@a int', @a = 3;
SELECT a, b FROM babel_ies_t ORDER BY id
GO

-- OUTPUT parameters, return code, SCOPE_IDENTITY and @@ROWCOUNT
DECLARE @o int, @rc int, @sql nvarchar(200) = N'SELECT @a, ''o''; SELECT @a + 1, ''p''; SET @o = @a * 10';
INSERT babel_ies_t(a, b) EXEC @rc = sp_executesql @sql, N'@a int, @o int OUTPUT', 4, @o OUTPUT;
SELECT @@ROWCOUNT, SCOPE_IDENTITY(), @o, @rc
GO
SELECT a, b FROM babel_ies_t ORDER BY id
GO

-- temporary table and table variable as targets; the caller's temporary
-- table is visible in the string and the string's own goes away with it
CREATE TABLE #src(a int); INSERT #src VALUES (7);
CREATE TABLE #dst(a int);
INSERT #dst EXEC sp_executesql N'CREATE TABLE #inner(a int); INSERT #inner SELECT a FROM #src; SELECT a FROM #inner';
SELECT a FROM #dst;
DECLARE @tv TABLE(a int);
INSERT @tv EXEC sp_executesql N'SELECT a FROM #src';
SELECT a FROM @tv;
SELECT a FROM #inner
GO

-- NULL and empty strings insert nothing
DECLARE @null nvarchar(10)
INSERT babel_ies_log EXEC sp_executesql @null
INSERT babel_ies_log EXEC sp_executesql N''
SELECT COUNT(*) FROM babel_ies_log
GO

-- a statement that fails inside does not stop the rest
INSERT babel_ies_log EXEC sp_executesql N'SELECT 1; SELECT 1/0; SELECT 2'
SELECT a FROM babel_ies_log ORDER BY a
GO
DELETE babel_ies_log
GO
BEGIN TRY
	INSERT babel_ies_log EXEC sp_executesql N'SELECT 1; SELECT CAST(''abc'' AS int)'
END TRY
BEGIN CATCH
	SELECT ERROR_NUMBER()
END CATCH
GO
SELECT COUNT(*) FROM babel_ies_log
GO

-- nested INSERT EXEC is refused
INSERT babel_ies_log EXEC sp_executesql N'INSERT babel_ies_log EXEC sp_executesql N''SELECT 1'''
GO

-- inside a procedure and a transaction
CREATE PROCEDURE babel_ies_p @n int AS
BEGIN
	DECLARE @o int;
	INSERT babel_ies_log EXEC sp_executesql N'SELECT @n; SET @o = @n + 1', N'@n int, @o int OUTPUT', @n, @o OUTPUT;
	SELECT @o
END
GO
BEGIN TRAN
EXEC babel_ies_p 5
EXEC babel_ies_p 6
SELECT a FROM babel_ies_log ORDER BY a
ROLLBACK
SELECT COUNT(*) FROM babel_ies_log
GO

-- EXEC of a variable holding the name
DECLARE @p sysname = 'sp_executesql', @o int, @rc int;
EXEC @p N'SELECT 10';
EXEC @rc = @p N'SET @o = 11', N'@o int OUTPUT', @o OUTPUT;
SELECT @o, @rc;
SET @p = '[sys].[sp_executesql]';
EXEC @p N'SELECT @a', N'@a int', 12;
INSERT babel_ies_log EXEC @p N'SELECT 13';
SELECT a FROM babel_ies_log
GO

-- the rows go to the columns listed, in that order, and the other columns get
-- their defaults, identity included; strings, sp_executesql and procedures
CREATE PROCEDURE babel_ies_rows AS
BEGIN
	CREATE TABLE #in(x int, y varchar(5));
	INSERT #in VALUES (3, 'z'), (4, NULL);
	SELECT x, y FROM #in
END
GO
CREATE TABLE #g(id int identity(1,1), a int, b varchar(10) DEFAULT 'def')
INSERT #g EXEC('SELECT 1, ''x''')
INSERT #g(a) EXEC('SELECT 2')
SELECT SCOPE_IDENTITY()
INSERT #g(b, a) EXEC sp_executesql N'SELECT ''y'', 3'
INSERT #g(a, b) EXEC babel_ies_rows
SELECT SCOPE_IDENTITY()
SELECT id, a, b FROM #g ORDER BY id
GO
CREATE TABLE #d(a int DEFAULT 42, b varchar(10), d int)
INSERT #d(d, b) EXEC('SELECT 7, ''x''')
SELECT a, b, d FROM #d
GO
DECLARE @t TABLE(id int identity(5,5), v nvarchar(10))
INSERT @t(v) EXEC('SELECT N''one''; SELECT N''two''')
SELECT id, v FROM @t ORDER BY id
GO
-- a procedure that runs again, with a new temporary table each time
CREATE PROCEDURE babel_ies_again AS
BEGIN
	CREATE TABLE #again(n int identity(1,1), y varchar(5), x int);
	INSERT #again(x, y) EXEC babel_ies_rows;
	INSERT #again(x) EXEC('SELECT 9');
	INSERT #again(x) EXEC sp_executesql N'SELECT @p', N'@p int', 10;
	SELECT n, x, y FROM #again ORDER BY n
END
GO
EXEC babel_ies_again
EXEC babel_ies_again
GO
EXEC babel_ies_again
GO
DROP PROCEDURE babel_ies_rows, babel_ies_again
GO

-- OUTPUT values of a loop, long ones too
CREATE TABLE #l(a int)
DECLARE @i int = 0, @o varchar(50), @n decimal(20,4), @m varchar(max);
WHILE @i < 100
BEGIN
	SET @i += 1;
	INSERT #l EXEC sp_executesql N'SELECT @i; SET @o = CONCAT(''out'', @i); SET @n = @i * 1.5; SET @m = REPLICATE(CAST(''q'' AS varchar(max)), 9000)',
		N'@i int, @o varchar(50) OUTPUT, @n decimal(20,4) OUTPUT, @m varchar(max) OUTPUT', @i, @o OUTPUT, @n OUTPUT, @m OUTPUT;
END
SELECT @o, @n, LEN(@m), COUNT(*) FROM #l
GO

-- rows that do not fit: 213, 8114 and 8152; ROLLBACK is refused with 3915
INSERT babel_ies_log EXEC('SELECT 1, 2')
GO
INSERT babel_ies_log EXEC sp_executesql N'SELECT 99999999999'
GO
CREATE TABLE #s(a varchar(2))
INSERT #s EXEC('SELECT ''abcdef''')
SELECT COUNT(*) FROM #s
GO
BEGIN TRAN
INSERT babel_ies_log EXEC('SELECT 1; ROLLBACK')
GO
IF @@TRANCOUNT > 0 ROLLBACK
GO
SELECT COUNT(*) FROM babel_ies_log
GO

DROP PROCEDURE babel_ies_p
GO
DROP TABLE babel_ies_t, babel_ies_log
GO
