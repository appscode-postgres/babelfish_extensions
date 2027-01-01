-- INSERT ... EXEC of a procedure that returns a code and has no OUTPUT
-- parameter: the code was taken for the address of the OUTPUT values
CREATE TABLE ierc(a int)
GO
CREATE TABLE ierc_log(k int IDENTITY, n int)
GO
CREATE PROCEDURE ierc_const AS BEGIN SELECT 1; RETURN 1 END
GO
CREATE PROCEDURE ierc_p @n int = 0 AS BEGIN SELECT @n; RETURN @n + 1 END
GO
CREATE PROCEDURE ierc_some @n int AS BEGIN IF @n = 1 SELECT @n; RETURN -@n END
GO
CREATE PROCEDURE ierc_null @n int AS BEGIN SELECT @n; RETURN NULL END
GO
CREATE PROCEDURE ierc_out @n int, @o int OUTPUT, @s varchar(100) OUTPUT AS BEGIN SELECT @n; SET @o = @n * 10; SET @s = REPLICATE('x', @n); RETURN @n + 2 END
GO

INSERT ierc EXEC ierc_const
GO
DECLARE @r int, @o int, @s varchar(100), @p sysname = 'ierc_p'
INSERT ierc EXEC ierc_p 2
INSERT ierc EXEC @r = ierc_p 3
SELECT @r
INSERT ierc EXEC @r = @p 4
SELECT @r
INSERT ierc EXEC @r = ierc_null 5
SELECT @r
INSERT ierc EXEC @r = ierc_some 6
SELECT @r
INSERT ierc EXEC @r = ierc_out 7, @o OUTPUT, @s OUTPUT
SELECT @r, @o, @s
INSERT ierc EXEC ierc_p 8
SELECT @r, @o, @s
SELECT a FROM ierc ORDER BY a
GO

-- a trigger that calls the same procedure
CREATE TRIGGER ierc_tr ON ierc AFTER INSERT AS BEGIN DECLARE @r int; EXEC @r = ierc_some 9; INSERT ierc_log VALUES(@r); EXEC @r = ierc_p 10; INSERT ierc_log VALUES(@r) END
GO
TRUNCATE TABLE ierc
GO
DECLARE @r int, @p sysname = 'ierc_p'
INSERT ierc EXEC ierc_p 1
INSERT ierc EXEC @r = ierc_some 1
SELECT @r
INSERT ierc EXEC @r = @p 41
SELECT @r
SELECT a FROM ierc ORDER BY a
SELECT n FROM ierc_log ORDER BY k
GO

-- and whose own INSERT ... EXEC fires another one that calls it again
CREATE TABLE ierc_first(a int)
GO
CREATE TRIGGER ierc_first_tr ON ierc_first AFTER INSERT AS BEGIN DECLARE @r int; INSERT ierc EXEC @r = ierc_p 20; INSERT ierc_log VALUES(@r) END
GO
TRUNCATE TABLE ierc
TRUNCATE TABLE ierc_log
GO
INSERT ierc_first VALUES(1)
GO
SELECT a FROM ierc ORDER BY a
SELECT n FROM ierc_log ORDER BY k
GO

DROP TABLE ierc_first
DROP TABLE ierc
DROP TABLE ierc_log
DROP PROCEDURE ierc_const
DROP PROCEDURE ierc_p
DROP PROCEDURE ierc_some
DROP PROCEDURE ierc_null
DROP PROCEDURE ierc_out
GO
