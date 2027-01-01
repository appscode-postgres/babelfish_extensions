-- N strings keep every character when they are fitted to the length of a
-- variable, a parameter of sp_executesql, a procedure or a function, and are
-- cut without an error, by UTF-16 units. Only the bytes show what is stored.
-- variables, sp_executesql, procedure, function
DECLARE @a NCHAR(6) = N'a🙂'; SELECT 'nchar', CAST(@a AS varbinary(20))
DECLARE @b NVARCHAR(6) = N'a🙂'; SELECT 'nvarchar', CAST(@b AS varbinary(20))
DECLARE @c NVARCHAR(6); SET @c = N'a🙂'; SELECT 'nvarchar set', CAST(@c AS varbinary(20))
DECLARE @d NVARCHAR(max) = N'a🙂'; SELECT 'nvarchar max', CAST(@d AS varbinary(20))
DECLARE @e NVARCHAR(6) = N'a尔'; SELECT 'nvarchar bmp', CAST(@e AS varbinary(20))
DECLARE @f NCHAR(6) = N'a尔'; SELECT 'nchar bmp', CAST(@f AS varbinary(20))
DECLARE @g NCHAR(6); SELECT @g = N'a尔'; SELECT 'nchar select', CAST(@g AS varbinary(20))
DECLARE @h VARCHAR(6) = 'aé'; SELECT 'varchar', CAST(@h AS varbinary(20))
SELECT 'cast nchar', CAST(CAST(N'a尔' AS nchar(6)) AS varbinary(20))
EXEC sp_executesql N'SELECT ''param nchar'', CAST(@p AS varbinary(20))', N'@p nchar(6)', N'a尔'
EXEC sp_executesql N'SELECT ''param nvarchar'', CAST(@p AS varbinary(20))', N'@p nvarchar(6)', N'a尔'
CREATE TABLE #n(a nchar(6), b nvarchar(6)); INSERT #n VALUES(N'a尔', N'a尔'); SELECT 'table', CAST(a AS varbinary(20)), CAST(b AS varbinary(20)) FROM #n
SELECT 'case', CAST(CASE WHEN 1=1 THEN N'a尔' END AS varbinary(20))
GO
CREATE PROCEDURE babel_nstr_2p @p nchar(6) AS SELECT 'proc nchar', CAST(@p AS varbinary(20))
GO
EXEC babel_nstr_2p N'a尔'; DROP PROCEDURE babel_nstr_2p
GO
CREATE FUNCTION babel_nstr_2f(@p nchar(6)) RETURNS nchar(6) AS BEGIN RETURN @p END
GO
SELECT 'func nchar', CAST(dbo.babel_nstr_2f(N'a尔') AS varbinary(20))
GO
DROP FUNCTION babel_nstr_2f
GO
-- SET, SELECT, OUTPUT
DECLARE @a NCHAR(6) = N'a尔'; SELECT 'decl', CAST(@a AS varbinary(20))
DECLARE @b NCHAR(6); SET @b = N'a尔'; SELECT 'set', CAST(@b AS varbinary(20))
DECLARE @v nvarchar(9) = N'a尔'; SET @b = @v; SELECT 'set var', CAST(@b AS varbinary(20))
SELECT @b = @v; SELECT 'sel var', CAST(@b AS varbinary(20))
SET @b = N'a尔' + N'b'; SELECT 'set expr', CAST(@b AS varbinary(20))
DECLARE @x nchar(6) = N'尔'; EXEC sp_executesql N'SELECT @p = N''b尔''', N'@p nchar(6) OUTPUT', @x OUTPUT; SELECT 'out', CAST(@x AS varbinary(20))
EXEC sp_executesql N'SELECT ''param var'', CAST(@p AS varbinary(20))', N'@p nchar(6)', @v
EXEC sp_executesql N'SELECT ''param default len'', CAST(@p AS varbinary(20))', N'@p nchar', N'尔'
GO
-- too long, user-defined types
CREATE TYPE babel_nstr_4t FROM nchar(4); CREATE TYPE babel_nstr_4v FROM nvarchar(4)
GO
DECLARE @a nvarchar(4) = N'a尔🙂bcd'; SELECT 'nvarchar', CAST(@a AS varbinary(20)), LEN(@a)
DECLARE @b nchar(4) = N'a尔🙂bcd'; SELECT 'nchar', CAST(@b AS varbinary(20))
DECLARE @c babel_nstr_4t = N'a尔bcde'; SELECT 'udt nchar', CAST(@c AS varbinary(20))
DECLARE @d babel_nstr_4v = N'a尔bcde'; SELECT 'udt nvarchar', CAST(@d AS varbinary(20))
DECLARE @e char(4) = 'aébcd'; SELECT 'char', CAST(@e AS varbinary(20))
DECLARE @f varchar(4) = 'aébcd'; SELECT 'varchar', CAST(@f AS varbinary(20))
DECLARE @g varchar(4) = N'a尔bcd'; SELECT 'varchar', CAST(@g AS varbinary(20))
GO
CREATE PROCEDURE babel_nstr_4p @a nvarchar(4), @b nchar(4), @c babel_nstr_4t, @d babel_nstr_4v, @e char(4) AS SELECT 'proc', CAST(@a AS varbinary(20)), CAST(@b AS varbinary(20)), CAST(@c AS varbinary(20)), CAST(@d AS varbinary(20)), CAST(@e AS varbinary(20))
GO
EXEC babel_nstr_4p N'a尔bcde', N'a尔bcde', N'a尔bcde', N'a尔bcde', N'a尔bcde'
GO
DROP PROCEDURE babel_nstr_4p; DROP TYPE babel_nstr_4t; DROP TYPE babel_nstr_4v
GO
-- procedure argument: literal, variable, by name
CREATE PROCEDURE babel_nstr_5a @p nchar(6) AS SELECT 'proc lit', CAST(@p AS varbinary(20))
GO
DECLARE @v nvarchar(6)=N'a尔', @n nchar(6); SELECT @n=@v;
EXEC babel_nstr_5a N'a尔'; EXEC babel_nstr_5a @v; EXEC babel_nstr_5a @n; EXEC babel_nstr_5a @p=N'a尔'
GO
DROP PROCEDURE babel_nstr_5a
GO
-- OUTPUT arguments, of the same and of another type and length
CREATE PROCEDURE babel_nstr_out @a nchar(6) OUTPUT, @b nvarchar(4) OUTPUT AS SELECT 'in', CAST(@a AS varbinary(20)), CAST(@b AS varbinary(20)); SELECT @a = N'b尔', @b = N'尔尔尔尔尔'
GO
DECLARE @a nchar(6) = N'a尔', @b nvarchar(4) = N'a尔'; EXEC babel_nstr_out @a OUTPUT, @b OUTPUT; SELECT 'out', CAST(@a AS varbinary(20)), CAST(@b AS varbinary(20))
GO
DECLARE @a nvarchar(9) = N'a尔', @b nchar(3) = N'a尔'; EXEC babel_nstr_out @a OUTPUT, @b = @b OUTPUT; SELECT 'out', CAST(@a AS varbinary(20)), CAST(@b AS varbinary(20))
GO
DECLARE @a varchar(9) = 'aé', @b nvarchar(max) = N'a尔'; EXEC babel_nstr_out @a OUTPUT, @b OUTPUT; SELECT 'out', CAST(@a AS varbinary(20)), CAST(@b AS varbinary(20))
GO
DROP PROCEDURE babel_nstr_out
GO
-- surrogate pairs, empty, NULL, max, binary
DECLARE @a nvarchar(3)=N'ab🙂c'; SELECT 'clip surrogate', CAST(@a AS varbinary(20))
DECLARE @b nvarchar(4)=N'ab🙂c'; SELECT 'fit', CAST(@b AS varbinary(20))
DECLARE @c nchar(4)=N'🙂'; SELECT 'pad', CAST(@c AS varbinary(20))
DECLARE @d nchar(4)=''; SELECT 'empty', CAST(@d AS varbinary(20))
DECLARE @e nchar(4)=NULL; SELECT 'null', CAST(@e AS varbinary(20))
DECLARE @f nvarchar(max)=N'a尔🙂'; SELECT 'max', CAST(@f AS varbinary(20))
DECLARE @h binary(4)=0x0102; SELECT 'binary', @h; DECLARE @i varbinary(2)=0x010203; SELECT 'varbinary', @i
GO
