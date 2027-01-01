-- global cursors with recursion, errors, triggers, INSERT ... EXEC and sp_reset_connection
SET NOCOUNT ON
GO

CREATE TABLE src(a int PRIMARY KEY, s varchar(10)); INSERT src VALUES(1,'one'),(2,'two'),(3,'three'); CREATE TABLE lg(x int)
GO

-- R1 recursion with a LOCAL cursor and a cursor variable
CREATE PROCEDURE rec @n int AS BEGIN DECLARE @a int, @v CURSOR, @b int; DECLARE r CURSOR LOCAL FOR SELECT a FROM src WHERE a>=@n ORDER BY a; SET @v=CURSOR FOR SELECT a*10 FROM src WHERE a>=@n ORDER BY a; OPEN r; OPEN @v; FETCH r INTO @a; IF @n<3 BEGIN SET @n+=1; EXEC rec @n END; FETCH @v INTO @b; SELECT @n,@a,@b; FETCH r INTO @a; SELECT @a,@@FETCH_STATUS END
GO

EXEC rec 1; EXEC rec 3
GO

-- R2 error while a row is computed: LOCAL and GLOBAL, with and without TRAN, in TRY
DECLARE e CURSOR FOR SELECT 6/(a-2) FROM src ORDER BY a; OPEN e; SELECT @@ERROR; FETCH e; SELECT @@ERROR, @@FETCH_STATUS; FETCH e; SELECT @@ERROR, @@FETCH_STATUS, CURSOR_STATUS('global','e'); FETCH e; SELECT @@ERROR
GO

SELECT CURSOR_STATUS('global','e'), @@TRANCOUNT; IF CURSOR_STATUS('global','e')>-3 DEALLOCATE e
GO

BEGIN TRAN; DECLARE e CURSOR FOR SELECT 6/(a-2) FROM src ORDER BY a; BEGIN TRY OPEN e; FETCH e; FETCH e END TRY BEGIN CATCH SELECT ERROR_NUMBER(), XACT_STATE(), CURSOR_STATUS('global','e') END CATCH; IF @@TRANCOUNT>0 ROLLBACK; IF CURSOR_STATUS('global','e')>-3 DEALLOCATE e
GO

-- R3 nested loops over global cursors with statements in them
DECLARE @a int, @b int; DECLARE o CURSOR FOR SELECT a FROM src ORDER BY a; OPEN o; FETCH o INTO @a; WHILE @@FETCH_STATUS=0 BEGIN DECLARE i CURSOR FOR SELECT a FROM src WHERE a>@a ORDER BY a; OPEN i; FETCH i INTO @b; WHILE @@FETCH_STATUS=0 BEGIN INSERT lg VALUES(@a*10+@b); FETCH i INTO @b END; CLOSE i; DEALLOCATE i; FETCH o INTO @a END; CLOSE o; DEALLOCATE o; SELECT x FROM lg; DELETE lg
GO

-- R4 trigger with a default cursor over inserted, twice, without DEALLOCATE
CREATE TRIGGER tr ON src AFTER UPDATE AS BEGIN DECLARE @a int; DECLARE ti CURSOR FOR SELECT a FROM inserted ORDER BY a; OPEN ti; FETCH ti INTO @a; WHILE @@FETCH_STATUS=0 BEGIN INSERT lg VALUES(@a); FETCH ti INTO @a END; CLOSE ti END
GO

UPDATE src SET s='x' WHERE a>1; SELECT @@ERROR, CURSOR_STATUS('global','ti')
GO

UPDATE src SET s='y' WHERE a>1; SELECT @@ERROR, CURSOR_STATUS('global','ti'); IF @@TRANCOUNT>0 ROLLBACK
GO

SELECT x FROM lg; DELETE lg; IF CURSOR_STATUS('global','ti')>-3 DEALLOCATE ti
GO

ALTER TABLE src DISABLE TRIGGER tr
GO

DROP TRIGGER tr
GO

-- R5 @@FETCH_STATUS: new batch, a function and a procedure with their own cursors in between
CREATE FUNCTION ff(@x int) RETURNS int AS BEGIN DECLARE @r int; DECLARE f CURSOR LOCAL FOR SELECT a FROM src WHERE a>100; OPEN f; FETCH f INTO @r; RETURN @x END
GO

CREATE FUNCTION fg(@x int) RETURNS int AS BEGIN RETURN @x END
GO

DECLARE @a int; DECLARE c5 CURSOR FOR SELECT a FROM src ORDER BY a; OPEN c5; FETCH c5 INTO @a; SELECT @@FETCH_STATUS, dbo.fg(1), @@FETCH_STATUS; SELECT @@FETCH_STATUS; EXEC sp_executesql N'SELECT @@FETCH_STATUS'; SET @a=dbo.ff(5); SELECT @@FETCH_STATUS
GO

SELECT @@FETCH_STATUS; FETCH LAST FROM c5; DEALLOCATE c5
GO

-- R6 table with a column named like a cursor; cursor named like a column
DECLARE a CURSOR FOR SELECT a FROM src ORDER BY a; OPEN a; FETCH a; SELECT a FROM src WHERE a=2; DEALLOCATE a
GO

-- R7 INSERT EXEC of a procedure with global cursors, left open
CREATE PROCEDURE p7 AS BEGIN DECLARE @a int; DECLARE c7 CURSOR FOR SELECT a FROM src ORDER BY a; OPEN c7; FETCH c7 INTO @a; SELECT @a END
GO

INSERT lg EXEC p7; SELECT x FROM lg; FETCH c7; DEALLOCATE c7; DELETE lg
GO

-- R8 one transaction, cursor left by a procedure, error in between, commit
BEGIN TRAN; EXEC p7; INSERT src VALUES(1,'dup'); SELECT @@ERROR; FETCH c7; COMMIT; FETCH c7; FETCH c7; SELECT @@FETCH_STATUS; DEALLOCATE c7
GO

CREATE TRIGGER tr ON src AFTER UPDATE AS BEGIN DECLARE @a int; DECLARE ts CURSOR STATIC FOR SELECT a FROM inserted ORDER BY a; OPEN ts; FETCH ts INTO @a; INSERT lg VALUES(@a) END
GO

UPDATE src SET s='x' WHERE a>1; SELECT 'static inserted', @@ERROR, CURSOR_STATUS('global','ts')
GO

DROP TRIGGER tr
GO

CREATE PROCEDURE po @c CURSOR VARYING OUTPUT AS BEGIN DECLARE gg CURSOR FOR SELECT a FROM src ORDER BY a; SET @c=gg; OPEN @c END
GO

DECLARE @c CURSOR, @a int; EXEC po @c OUTPUT; FETCH @c INTO @a; SELECT 'out', @a, CURSOR_STATUS('variable','@c'), CURSOR_STATUS('global','gg'); FETCH gg INTO @a; SELECT @a
GO

DECLARE @a int; FETCH gg INTO @a; SELECT 'next batch', @a
GO

EXEC sp_reset_connection
GO

SELECT 'after reset', CURSOR_STATUS('global','gg')
GO

DECLARE gg CURSOR FOR SELECT a FROM src; OPEN gg
GO

BEGIN TRAN; DECLARE g2 CURSOR FOR SELECT a FROM src; OPEN g2; FETCH g2
GO

EXEC sp_reset_connection
GO

SELECT 'after reset in tran', CURSOR_STATUS('global','gg'), CURSOR_STATUS('global','g2'), @@TRANCOUNT
GO

DECLARE gg CURSOR FOR SELECT a FROM src; OPEN gg; FETCH gg; CLOSE gg; DEALLOCATE gg
GO

DECLARE @r CURSOR, @n sysname, @s int; DECLARE lc CURSOR FOR SELECT 1; OPEN lc; EXEC sp_cursor_list @r OUTPUT, 3; FETCH @r; CLOSE @r; DEALLOCATE @r; EXEC sp_describe_cursor @r OUTPUT, N'global', N'lc'; FETCH @r; DEALLOCATE lc
GO

-- cursors over table variables and temporary tables, when the routine is called again
CREATE FUNCTION ftv(@n int) RETURNS int AS BEGIN DECLARE @t TABLE(a int); DECLARE @a int; INSERT @t VALUES(@n),(@n+1); DECLARE c CURSOR LOCAL FOR SELECT a FROM @t ORDER BY a DESC; OPEN c; FETCH c INTO @a; RETURN @a END
GO

SELECT dbo.ftv(1), dbo.ftv(5)
GO

SELECT dbo.ftv(7)
GO

CREATE PROCEDURE ptv @n int AS BEGIN DECLARE @t TABLE(a int); DECLARE @a int, @v CURSOR; CREATE TABLE #t(b int); INSERT #t VALUES(@n*10); INSERT @t VALUES(@n); DECLARE c CURSOR FOR SELECT a, b FROM @t, #t; OPEN c; FETCH c; SET @v=CURSOR FOR SELECT b+1 FROM #t; OPEN @v; FETCH @v; IF @n<3 BEGIN SET @n+=1; CLOSE c; DEALLOCATE c; EXEC ptv @n END ELSE BEGIN CLOSE c; DEALLOCATE c END END
GO

EXEC ptv 1
GO

EXEC ptv 2
GO

DROP FUNCTION ftv; DROP PROCEDURE ptv
GO

DROP PROCEDURE IF EXISTS rec, p7, po; DROP FUNCTION IF EXISTS ff; DROP FUNCTION IF EXISTS fg; DROP TABLE src, lg
GO
