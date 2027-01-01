-- An assignment cuts a long string silently, INSERT and UPDATE raise an error.
-- An assignment that fails must not leave the session cutting silently.
CREATE TABLE babel_tae_t(id int, v varchar(2), n nvarchar(2), c char(2), b varbinary(2))
GO
INSERT babel_tae_t VALUES(1, 'ab', N'ab', 'ab', 0x0102)
GO
CREATE PROCEDURE babel_tae_store AS
BEGIN
	SET NOCOUNT ON
	-- no assignment before the first INSERT: a successful one hides the fault
	DECLARE @r varchar(200)
	BEGIN TRY INSERT babel_tae_t(id, v) VALUES(2, 'abc') END TRY BEGIN CATCH SET @r = 'varchar ' END CATCH
	BEGIN TRY INSERT babel_tae_t(id, n) VALUES(3, N'abc') END TRY BEGIN CATCH SET @r = ISNULL(@r, '') + 'nvarchar ' END CATCH
	BEGIN TRY INSERT babel_tae_t(id, c) VALUES(4, 'abc') END TRY BEGIN CATCH SET @r += 'char ' END CATCH
	BEGIN TRY UPDATE babel_tae_t SET v = 'abc' END TRY BEGIN CATCH SET @r += 'update ' END CATCH
	SELECT @r AS refused, COUNT(*) AS number_of_rows FROM babel_tae_t
END
GO
-- each batch below must report all four as refused, and 1 row
EXEC babel_tae_store
GO

-- a failing SET, the plain case
DECLARE @v nvarchar(9) = N'abc', @z int; SET @z = @v
GO
INSERT babel_tae_t(id, v) VALUES(6, 'abc')
GO
UPDATE babel_tae_t SET n = N'xyz'
GO
DECLARE @v nvarchar(9) = N'abc', @z int; SET @z = @v
GO
INSERT babel_tae_t(id, b) VALUES(7, 0x010203)
GO
SELECT id, v, n, c, b FROM babel_tae_t
GO
EXEC babel_tae_store
GO

-- a failing SELECT @v =
DECLARE @z int; SELECT @z = v FROM babel_tae_t
GO
EXEC babel_tae_store
GO

-- inside TRY/CATCH, without and with a transaction
DECLARE @z int
BEGIN TRY SET @z = 'abc' END TRY BEGIN CATCH SELECT 'caught' END CATCH
EXEC babel_tae_store
GO
DECLARE @z tinyint, @i int = 300
BEGIN TRAN
BEGIN TRY SET @z = @i END TRY BEGIN CATCH SELECT 'caught' END CATCH
EXEC babel_tae_store
IF @@TRANCOUNT > 0 ROLLBACK
GO

-- a failing RETURN of a function
CREATE FUNCTION babel_tae_ret(@s varchar(10)) RETURNS int AS BEGIN RETURN @s END
GO
SELECT dbo.babel_tae_ret('abc')
GO
EXEC babel_tae_store
GO
DECLARE @z int
BEGIN TRY SET @z = dbo.babel_tae_ret('abc') END TRY BEGIN CATCH SELECT 'caught' END CATCH
EXEC babel_tae_store
GO

-- in a procedure, a string and sp_executesql
CREATE PROCEDURE babel_tae_fail AS BEGIN DECLARE @z int; SET @z = 'abc' END
GO
EXEC babel_tae_fail
GO
EXEC babel_tae_store
GO
EXEC('DECLARE @z int; SET @z = ''abc''')
GO
EXEC babel_tae_store
GO
EXEC sp_executesql N'SET @z = @s', N'@z int OUTPUT, @s varchar(10)', @z = 1, @s = 'abc'
GO
EXEC babel_tae_store
GO
EXEC sp_executesql N'SELECT @z', N'@z int', @z = 'abc'
GO
EXEC babel_tae_store
GO

-- in a trigger
CREATE TABLE babel_tae_tr(a int)
GO
CREATE TRIGGER babel_tae_trg ON babel_tae_tr AFTER INSERT AS BEGIN DECLARE @z int; SET @z = 'abc' END
GO
INSERT babel_tae_tr VALUES(1)
GO
EXEC babel_tae_store
GO

-- the next user of a pooled connection
DECLARE @z int; SET @z = 'abc'
GO
EXEC sys.sp_reset_connection
GO
EXEC babel_tae_store
GO

-- a function called by an assignment: its own statements refuse long values,
-- its assignments and the one that called it cut them
CREATE FUNCTION babel_tae_ok() RETURNS varchar(20) AS
BEGIN
	DECLARE @s varchar(2)
	DECLARE @t TABLE(a varchar(2))
	SET @s = 'pqrs'
	INSERT @t VALUES(@s)
	RETURN (SELECT a + '-long' FROM @t)
END
GO
DECLARE @s varchar(4); SET @s = dbo.babel_tae_ok(); SELECT @s
SELECT @s = dbo.babel_tae_ok() + 'x'; SELECT @s
GO
CREATE FUNCTION babel_tae_bad() RETURNS varchar(20) AS
BEGIN
	DECLARE @t TABLE(a varchar(2))
	INSERT @t VALUES('abc')
	RETURN (SELECT a FROM @t)
END
GO
DECLARE @s varchar(4); SET @s = dbo.babel_tae_bad(); SELECT @s
GO
EXEC babel_tae_store
GO

-- UPDATE() reports the columns of this statement, not of one that failed
CREATE TABLE babel_tae_u(a int CHECK (a < 10), b int)
GO
INSERT babel_tae_u VALUES(1, 1)
GO
CREATE TRIGGER babel_tae_utrg ON babel_tae_u AFTER UPDATE AS
	SELECT CASE WHEN UPDATE(a) THEN 1 ELSE 0 END AS a, CASE WHEN UPDATE(b) THEN 1 ELSE 0 END AS b
GO
UPDATE babel_tae_u SET a = 50
GO
UPDATE babel_tae_u SET b = 2
GO
UPDATE babel_tae_u SET a = 3
GO

-- a failing conversion in INSERT ... EXEC
CREATE TABLE babel_tae_i(a int)
GO
INSERT babel_tae_i EXEC('SELECT ''abc''')
GO
EXEC babel_tae_store
GO

DROP TABLE babel_tae_t, babel_tae_tr, babel_tae_u, babel_tae_i
DROP PROCEDURE babel_tae_store, babel_tae_fail
DROP FUNCTION babel_tae_ret, babel_tae_ok, babel_tae_bad
GO
