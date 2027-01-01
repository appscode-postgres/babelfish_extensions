SET NOCOUNT ON;
GO

-- Lengths, precisions and scales of parameters and variables
CREATE TYPE babel_typmod_dec FROM decimal(20,4)
GO
CREATE TYPE babel_typmod_str FROM varchar(5)
GO

-- decimal(20,4)
DECLARE @c decimal(20,4); EXEC sp_executesql N'SELECT @c=123456.7891; SELECT ''in'', @c', N'@c decimal(20,4) OUTPUT', @c OUTPUT; SELECT 'out', @c
GO
DECLARE @c decimal(20,4); EXEC sp_executesql N'SET @c=123456.7891', N'@c decimal(20,4) OUTPUT', @c OUTPUT; SELECT 'set out', @c
GO
EXEC sp_executesql N'SELECT ''param'', @c', N'@c decimal(20,4)', 123456.7891
GO
DECLARE @h int, @c decimal(20,4); EXEC sp_prepare @h OUTPUT, N'@c decimal(20,4) OUTPUT', N'SELECT @c=123456.7891'; EXEC sp_execute @h, @c OUTPUT; SELECT 'prepare', @c; EXEC sp_unprepare @h
GO
DECLARE @h int, @c decimal(20,4); EXEC sp_prepexec @h OUTPUT, N'@c decimal(20,4) OUTPUT', N'SELECT @c=123456.7891', @c OUTPUT; SELECT 'prepexec', @c; EXEC sp_unprepare @h
GO
DECLARE @h int; EXEC sp_cursoropen @h OUTPUT, N'SELECT ''cursor'', @c', 2, 8193, 1, N'@c decimal(20,4)', 123456.7891; EXEC sp_cursorfetch @h, 2, 0, 1; EXEC sp_cursorclose @h
GO

-- numeric(10,2)
DECLARE @c numeric(10,2); EXEC sp_executesql N'SELECT @c=12.345; SELECT ''in'', @c', N'@c numeric(10,2) OUTPUT', @c OUTPUT; SELECT 'out', @c
GO
DECLARE @c numeric(10,2); EXEC sp_executesql N'SET @c=12.345', N'@c numeric(10,2) OUTPUT', @c OUTPUT; SELECT 'set out', @c
GO
EXEC sp_executesql N'SELECT ''param'', @c', N'@c numeric(10,2)', 12.345
GO
DECLARE @h int, @c numeric(10,2); EXEC sp_prepare @h OUTPUT, N'@c numeric(10,2) OUTPUT', N'SELECT @c=12.345'; EXEC sp_execute @h, @c OUTPUT; SELECT 'prepare', @c; EXEC sp_unprepare @h
GO
DECLARE @h int, @c numeric(10,2); EXEC sp_prepexec @h OUTPUT, N'@c numeric(10,2) OUTPUT', N'SELECT @c=12.345', @c OUTPUT; SELECT 'prepexec', @c; EXEC sp_unprepare @h
GO
DECLARE @h int; EXEC sp_cursoropen @h OUTPUT, N'SELECT ''cursor'', @c', 2, 8193, 1, N'@c numeric(10,2)', 12.345; EXEC sp_cursorfetch @h, 2, 0, 1; EXEC sp_cursorclose @h
GO

-- decimal
DECLARE @c decimal; EXEC sp_executesql N'SELECT @c=12.6; SELECT ''in'', @c', N'@c decimal OUTPUT', @c OUTPUT; SELECT 'out', @c
GO
DECLARE @c decimal; EXEC sp_executesql N'SET @c=12.6', N'@c decimal OUTPUT', @c OUTPUT; SELECT 'set out', @c
GO
EXEC sp_executesql N'SELECT ''param'', @c', N'@c decimal', 12.6
GO
DECLARE @h int, @c decimal; EXEC sp_prepare @h OUTPUT, N'@c decimal OUTPUT', N'SELECT @c=12.6'; EXEC sp_execute @h, @c OUTPUT; SELECT 'prepare', @c; EXEC sp_unprepare @h
GO
DECLARE @h int, @c decimal; EXEC sp_prepexec @h OUTPUT, N'@c decimal OUTPUT', N'SELECT @c=12.6', @c OUTPUT; SELECT 'prepexec', @c; EXEC sp_unprepare @h
GO
DECLARE @h int; EXEC sp_cursoropen @h OUTPUT, N'SELECT ''cursor'', @c', 2, 8193, 1, N'@c decimal', 12.6; EXEC sp_cursorfetch @h, 2, 0, 1; EXEC sp_cursorclose @h
GO

-- decimal(38,10)
DECLARE @c decimal(38,10); EXEC sp_executesql N'SELECT @c=12345678901234567890.0123456789; SELECT ''in'', @c', N'@c decimal(38,10) OUTPUT', @c OUTPUT; SELECT 'out', @c
GO
DECLARE @c decimal(38,10); EXEC sp_executesql N'SET @c=12345678901234567890.0123456789', N'@c decimal(38,10) OUTPUT', @c OUTPUT; SELECT 'set out', @c
GO
EXEC sp_executesql N'SELECT ''param'', @c', N'@c decimal(38,10)', 12345678901234567890.0123456789
GO
DECLARE @h int, @c decimal(38,10); EXEC sp_prepare @h OUTPUT, N'@c decimal(38,10) OUTPUT', N'SELECT @c=12345678901234567890.0123456789'; EXEC sp_execute @h, @c OUTPUT; SELECT 'prepare', @c; EXEC sp_unprepare @h
GO
DECLARE @h int, @c decimal(38,10); EXEC sp_prepexec @h OUTPUT, N'@c decimal(38,10) OUTPUT', N'SELECT @c=12345678901234567890.0123456789', @c OUTPUT; SELECT 'prepexec', @c; EXEC sp_unprepare @h
GO
DECLARE @h int; EXEC sp_cursoropen @h OUTPUT, N'SELECT ''cursor'', @c', 2, 8193, 1, N'@c decimal(38,10)', 12345678901234567890.0123456789; EXEC sp_cursorfetch @h, 2, 0, 1; EXEC sp_cursorclose @h
GO

-- varchar(5)
DECLARE @c varchar(5); EXEC sp_executesql N'SELECT @c=''abcdefgh''; SELECT ''in'', @c', N'@c varchar(5) OUTPUT', @c OUTPUT; SELECT 'out', @c
GO
DECLARE @c varchar(5); EXEC sp_executesql N'SET @c=''abcdefgh''', N'@c varchar(5) OUTPUT', @c OUTPUT; SELECT 'set out', @c
GO
EXEC sp_executesql N'SELECT ''param'', @c', N'@c varchar(5)', 'abcdefgh'
GO
DECLARE @h int, @c varchar(5); EXEC sp_prepare @h OUTPUT, N'@c varchar(5) OUTPUT', N'SELECT @c=''abcdefgh'''; EXEC sp_execute @h, @c OUTPUT; SELECT 'prepare', @c; EXEC sp_unprepare @h
GO
DECLARE @h int, @c varchar(5); EXEC sp_prepexec @h OUTPUT, N'@c varchar(5) OUTPUT', N'SELECT @c=''abcdefgh''', @c OUTPUT; SELECT 'prepexec', @c; EXEC sp_unprepare @h
GO
DECLARE @h int; EXEC sp_cursoropen @h OUTPUT, N'SELECT ''cursor'', @c', 2, 8193, 1, N'@c varchar(5)', 'abcdefgh'; EXEC sp_cursorfetch @h, 2, 0, 1; EXEC sp_cursorclose @h
GO

-- varchar
DECLARE @c varchar; EXEC sp_executesql N'SELECT @c=''abc''; SELECT ''in'', @c', N'@c varchar OUTPUT', @c OUTPUT; SELECT 'out', @c
GO
DECLARE @c varchar; EXEC sp_executesql N'SET @c=''abc''', N'@c varchar OUTPUT', @c OUTPUT; SELECT 'set out', @c
GO
EXEC sp_executesql N'SELECT ''param'', @c', N'@c varchar', 'abc'
GO
DECLARE @h int, @c varchar; EXEC sp_prepare @h OUTPUT, N'@c varchar OUTPUT', N'SELECT @c=''abc'''; EXEC sp_execute @h, @c OUTPUT; SELECT 'prepare', @c; EXEC sp_unprepare @h
GO
DECLARE @h int, @c varchar; EXEC sp_prepexec @h OUTPUT, N'@c varchar OUTPUT', N'SELECT @c=''abc''', @c OUTPUT; SELECT 'prepexec', @c; EXEC sp_unprepare @h
GO
DECLARE @h int; EXEC sp_cursoropen @h OUTPUT, N'SELECT ''cursor'', @c', 2, 8193, 1, N'@c varchar', 'abc'; EXEC sp_cursorfetch @h, 2, 0, 1; EXEC sp_cursorclose @h
GO

-- varchar(max)
DECLARE @c varchar(max); EXEC sp_executesql N'SELECT @c=''abcdefgh''; SELECT ''in'', @c', N'@c varchar(max) OUTPUT', @c OUTPUT; SELECT 'out', @c
GO
DECLARE @c varchar(max); EXEC sp_executesql N'SET @c=''abcdefgh''', N'@c varchar(max) OUTPUT', @c OUTPUT; SELECT 'set out', @c
GO
EXEC sp_executesql N'SELECT ''param'', @c', N'@c varchar(max)', 'abcdefgh'
GO
DECLARE @h int, @c varchar(max); EXEC sp_prepare @h OUTPUT, N'@c varchar(max) OUTPUT', N'SELECT @c=''abcdefgh'''; EXEC sp_execute @h, @c OUTPUT; SELECT 'prepare', @c; EXEC sp_unprepare @h
GO
DECLARE @h int, @c varchar(max); EXEC sp_prepexec @h OUTPUT, N'@c varchar(max) OUTPUT', N'SELECT @c=''abcdefgh''', @c OUTPUT; SELECT 'prepexec', @c; EXEC sp_unprepare @h
GO
DECLARE @h int; EXEC sp_cursoropen @h OUTPUT, N'SELECT ''cursor'', @c', 2, 8193, 1, N'@c varchar(max)', 'abcdefgh'; EXEC sp_cursorfetch @h, 2, 0, 1; EXEC sp_cursorclose @h
GO

-- nvarchar(5)
DECLARE @c nvarchar(5); EXEC sp_executesql N'SELECT @c=N''abcdefgh''; SELECT ''in'', @c', N'@c nvarchar(5) OUTPUT', @c OUTPUT; SELECT 'out', @c
GO
DECLARE @c nvarchar(5); EXEC sp_executesql N'SET @c=N''abcdefgh''', N'@c nvarchar(5) OUTPUT', @c OUTPUT; SELECT 'set out', @c
GO
EXEC sp_executesql N'SELECT ''param'', @c', N'@c nvarchar(5)', N'abcdefgh'
GO
DECLARE @h int, @c nvarchar(5); EXEC sp_prepare @h OUTPUT, N'@c nvarchar(5) OUTPUT', N'SELECT @c=N''abcdefgh'''; EXEC sp_execute @h, @c OUTPUT; SELECT 'prepare', @c; EXEC sp_unprepare @h
GO
DECLARE @h int, @c nvarchar(5); EXEC sp_prepexec @h OUTPUT, N'@c nvarchar(5) OUTPUT', N'SELECT @c=N''abcdefgh''', @c OUTPUT; SELECT 'prepexec', @c; EXEC sp_unprepare @h
GO
DECLARE @h int; EXEC sp_cursoropen @h OUTPUT, N'SELECT ''cursor'', @c', 2, 8193, 1, N'@c nvarchar(5)', N'abcdefgh'; EXEC sp_cursorfetch @h, 2, 0, 1; EXEC sp_cursorclose @h
GO

-- char(5)
DECLARE @c char(5); EXEC sp_executesql N'SELECT @c=''ab''; SELECT ''in'', @c', N'@c char(5) OUTPUT', @c OUTPUT; SELECT 'out', @c
GO
DECLARE @c char(5); EXEC sp_executesql N'SET @c=''ab''', N'@c char(5) OUTPUT', @c OUTPUT; SELECT 'set out', @c
GO
EXEC sp_executesql N'SELECT ''param'', @c', N'@c char(5)', 'ab'
GO
DECLARE @h int, @c char(5); EXEC sp_prepare @h OUTPUT, N'@c char(5) OUTPUT', N'SELECT @c=''ab'''; EXEC sp_execute @h, @c OUTPUT; SELECT 'prepare', @c; EXEC sp_unprepare @h
GO
DECLARE @h int, @c char(5); EXEC sp_prepexec @h OUTPUT, N'@c char(5) OUTPUT', N'SELECT @c=''ab''', @c OUTPUT; SELECT 'prepexec', @c; EXEC sp_unprepare @h
GO
DECLARE @h int; EXEC sp_cursoropen @h OUTPUT, N'SELECT ''cursor'', @c', 2, 8193, 1, N'@c char(5)', 'ab'; EXEC sp_cursorfetch @h, 2, 0, 1; EXEC sp_cursorclose @h
GO

-- nchar(5)
DECLARE @c nchar(5); EXEC sp_executesql N'SELECT @c=N''ab''; SELECT ''in'', @c', N'@c nchar(5) OUTPUT', @c OUTPUT; SELECT 'out', @c
GO
DECLARE @c nchar(5); EXEC sp_executesql N'SET @c=N''ab''', N'@c nchar(5) OUTPUT', @c OUTPUT; SELECT 'set out', @c
GO
EXEC sp_executesql N'SELECT ''param'', @c', N'@c nchar(5)', N'ab'
GO
DECLARE @h int, @c nchar(5); EXEC sp_prepare @h OUTPUT, N'@c nchar(5) OUTPUT', N'SELECT @c=N''ab'''; EXEC sp_execute @h, @c OUTPUT; SELECT 'prepare', @c; EXEC sp_unprepare @h
GO
DECLARE @h int, @c nchar(5); EXEC sp_prepexec @h OUTPUT, N'@c nchar(5) OUTPUT', N'SELECT @c=N''ab''', @c OUTPUT; SELECT 'prepexec', @c; EXEC sp_unprepare @h
GO
DECLARE @h int; EXEC sp_cursoropen @h OUTPUT, N'SELECT ''cursor'', @c', 2, 8193, 1, N'@c nchar(5)', N'ab'; EXEC sp_cursorfetch @h, 2, 0, 1; EXEC sp_cursorclose @h
GO

-- varbinary(4)
DECLARE @c varbinary(4); EXEC sp_executesql N'SELECT @c=0x0102030405060708; SELECT ''in'', @c', N'@c varbinary(4) OUTPUT', @c OUTPUT; SELECT 'out', @c
GO
DECLARE @c varbinary(4); EXEC sp_executesql N'SET @c=0x0102030405060708', N'@c varbinary(4) OUTPUT', @c OUTPUT; SELECT 'set out', @c
GO
EXEC sp_executesql N'SELECT ''param'', @c', N'@c varbinary(4)', 0x0102030405060708
GO
DECLARE @h int, @c varbinary(4); EXEC sp_prepare @h OUTPUT, N'@c varbinary(4) OUTPUT', N'SELECT @c=0x0102030405060708'; EXEC sp_execute @h, @c OUTPUT; SELECT 'prepare', @c; EXEC sp_unprepare @h
GO
DECLARE @h int, @c varbinary(4); EXEC sp_prepexec @h OUTPUT, N'@c varbinary(4) OUTPUT', N'SELECT @c=0x0102030405060708', @c OUTPUT; SELECT 'prepexec', @c; EXEC sp_unprepare @h
GO
DECLARE @h int; EXEC sp_cursoropen @h OUTPUT, N'SELECT ''cursor'', @c', 2, 8193, 1, N'@c varbinary(4)', 0x0102030405060708; EXEC sp_cursorfetch @h, 2, 0, 1; EXEC sp_cursorclose @h
GO

-- binary(4)
DECLARE @c binary(4); EXEC sp_executesql N'SELECT @c=0x01; SELECT ''in'', @c', N'@c binary(4) OUTPUT', @c OUTPUT; SELECT 'out', @c
GO
DECLARE @c binary(4); EXEC sp_executesql N'SET @c=0x01', N'@c binary(4) OUTPUT', @c OUTPUT; SELECT 'set out', @c
GO
EXEC sp_executesql N'SELECT ''param'', @c', N'@c binary(4)', 0x01
GO
DECLARE @h int, @c binary(4); EXEC sp_prepare @h OUTPUT, N'@c binary(4) OUTPUT', N'SELECT @c=0x01'; EXEC sp_execute @h, @c OUTPUT; SELECT 'prepare', @c; EXEC sp_unprepare @h
GO
DECLARE @h int, @c binary(4); EXEC sp_prepexec @h OUTPUT, N'@c binary(4) OUTPUT', N'SELECT @c=0x01', @c OUTPUT; SELECT 'prepexec', @c; EXEC sp_unprepare @h
GO
DECLARE @h int; EXEC sp_cursoropen @h OUTPUT, N'SELECT ''cursor'', @c', 2, 8193, 1, N'@c binary(4)', 0x01; EXEC sp_cursorfetch @h, 2, 0, 1; EXEC sp_cursorclose @h
GO

-- datetime2(3)
DECLARE @c datetime2(3); EXEC sp_executesql N'SELECT @c=''2027-01-01 10:11:12.3456''; SELECT ''in'', @c', N'@c datetime2(3) OUTPUT', @c OUTPUT; SELECT 'out', @c
GO
DECLARE @c datetime2(3); EXEC sp_executesql N'SET @c=''2027-01-01 10:11:12.3456''', N'@c datetime2(3) OUTPUT', @c OUTPUT; SELECT 'set out', @c
GO
EXEC sp_executesql N'SELECT ''param'', @c', N'@c datetime2(3)', '2027-01-01 10:11:12.3456'
GO
DECLARE @h int, @c datetime2(3); EXEC sp_prepare @h OUTPUT, N'@c datetime2(3) OUTPUT', N'SELECT @c=''2027-01-01 10:11:12.3456'''; EXEC sp_execute @h, @c OUTPUT; SELECT 'prepare', @c; EXEC sp_unprepare @h
GO
DECLARE @h int, @c datetime2(3); EXEC sp_prepexec @h OUTPUT, N'@c datetime2(3) OUTPUT', N'SELECT @c=''2027-01-01 10:11:12.3456''', @c OUTPUT; SELECT 'prepexec', @c; EXEC sp_unprepare @h
GO
DECLARE @h int; EXEC sp_cursoropen @h OUTPUT, N'SELECT ''cursor'', @c', 2, 8193, 1, N'@c datetime2(3)', '2027-01-01 10:11:12.3456'; EXEC sp_cursorfetch @h, 2, 0, 1; EXEC sp_cursorclose @h
GO

-- datetime2(0)
DECLARE @c datetime2(0); EXEC sp_executesql N'SELECT @c=''2027-01-01 10:11:12.6''; SELECT ''in'', @c', N'@c datetime2(0) OUTPUT', @c OUTPUT; SELECT 'out', @c
GO
DECLARE @c datetime2(0); EXEC sp_executesql N'SET @c=''2027-01-01 10:11:12.6''', N'@c datetime2(0) OUTPUT', @c OUTPUT; SELECT 'set out', @c
GO
EXEC sp_executesql N'SELECT ''param'', @c', N'@c datetime2(0)', '2027-01-01 10:11:12.6'
GO
DECLARE @h int, @c datetime2(0); EXEC sp_prepare @h OUTPUT, N'@c datetime2(0) OUTPUT', N'SELECT @c=''2027-01-01 10:11:12.6'''; EXEC sp_execute @h, @c OUTPUT; SELECT 'prepare', @c; EXEC sp_unprepare @h
GO
DECLARE @h int, @c datetime2(0); EXEC sp_prepexec @h OUTPUT, N'@c datetime2(0) OUTPUT', N'SELECT @c=''2027-01-01 10:11:12.6''', @c OUTPUT; SELECT 'prepexec', @c; EXEC sp_unprepare @h
GO
DECLARE @h int; EXEC sp_cursoropen @h OUTPUT, N'SELECT ''cursor'', @c', 2, 8193, 1, N'@c datetime2(0)', '2027-01-01 10:11:12.6'; EXEC sp_cursorfetch @h, 2, 0, 1; EXEC sp_cursorclose @h
GO

-- time(2)
DECLARE @c time(2); EXEC sp_executesql N'SELECT @c=''10:11:12.3456''; SELECT ''in'', @c', N'@c time(2) OUTPUT', @c OUTPUT; SELECT 'out', @c
GO
DECLARE @c time(2); EXEC sp_executesql N'SET @c=''10:11:12.3456''', N'@c time(2) OUTPUT', @c OUTPUT; SELECT 'set out', @c
GO
EXEC sp_executesql N'SELECT ''param'', @c', N'@c time(2)', '10:11:12.3456'
GO
DECLARE @h int, @c time(2); EXEC sp_prepare @h OUTPUT, N'@c time(2) OUTPUT', N'SELECT @c=''10:11:12.3456'''; EXEC sp_execute @h, @c OUTPUT; SELECT 'prepare', @c; EXEC sp_unprepare @h
GO
DECLARE @h int, @c time(2); EXEC sp_prepexec @h OUTPUT, N'@c time(2) OUTPUT', N'SELECT @c=''10:11:12.3456''', @c OUTPUT; SELECT 'prepexec', @c; EXEC sp_unprepare @h
GO
DECLARE @h int; EXEC sp_cursoropen @h OUTPUT, N'SELECT ''cursor'', @c', 2, 8193, 1, N'@c time(2)', '10:11:12.3456'; EXEC sp_cursorfetch @h, 2, 0, 1; EXEC sp_cursorclose @h
GO

-- datetimeoffset(1)
DECLARE @c datetimeoffset(1); EXEC sp_executesql N'SELECT @c=''2027-01-01 10:11:12.3456 +05:30''; SELECT ''in'', @c', N'@c datetimeoffset(1) OUTPUT', @c OUTPUT; SELECT 'out', @c
GO
DECLARE @c datetimeoffset(1); EXEC sp_executesql N'SET @c=''2027-01-01 10:11:12.3456 +05:30''', N'@c datetimeoffset(1) OUTPUT', @c OUTPUT; SELECT 'set out', @c
GO
EXEC sp_executesql N'SELECT ''param'', @c', N'@c datetimeoffset(1)', '2027-01-01 10:11:12.3456 +05:30'
GO
DECLARE @h int, @c datetimeoffset(1); EXEC sp_prepare @h OUTPUT, N'@c datetimeoffset(1) OUTPUT', N'SELECT @c=''2027-01-01 10:11:12.3456 +05:30'''; EXEC sp_execute @h, @c OUTPUT; SELECT 'prepare', @c; EXEC sp_unprepare @h
GO
DECLARE @h int, @c datetimeoffset(1); EXEC sp_prepexec @h OUTPUT, N'@c datetimeoffset(1) OUTPUT', N'SELECT @c=''2027-01-01 10:11:12.3456 +05:30''', @c OUTPUT; SELECT 'prepexec', @c; EXEC sp_unprepare @h
GO
DECLARE @h int; EXEC sp_cursoropen @h OUTPUT, N'SELECT ''cursor'', @c', 2, 8193, 1, N'@c datetimeoffset(1)', '2027-01-01 10:11:12.3456 +05:30'; EXEC sp_cursorfetch @h, 2, 0, 1; EXEC sp_cursorclose @h
GO

-- money
DECLARE @c money; EXEC sp_executesql N'SELECT @c=1.23456; SELECT ''in'', @c', N'@c money OUTPUT', @c OUTPUT; SELECT 'out', @c
GO
DECLARE @c money; EXEC sp_executesql N'SET @c=1.23456', N'@c money OUTPUT', @c OUTPUT; SELECT 'set out', @c
GO
EXEC sp_executesql N'SELECT ''param'', @c', N'@c money', 1.23456
GO
DECLARE @h int, @c money; EXEC sp_prepare @h OUTPUT, N'@c money OUTPUT', N'SELECT @c=1.23456'; EXEC sp_execute @h, @c OUTPUT; SELECT 'prepare', @c; EXEC sp_unprepare @h
GO
DECLARE @h int, @c money; EXEC sp_prepexec @h OUTPUT, N'@c money OUTPUT', N'SELECT @c=1.23456', @c OUTPUT; SELECT 'prepexec', @c; EXEC sp_unprepare @h
GO
DECLARE @h int; EXEC sp_cursoropen @h OUTPUT, N'SELECT ''cursor'', @c', 2, 8193, 1, N'@c money', 1.23456; EXEC sp_cursorfetch @h, 2, 0, 1; EXEC sp_cursorclose @h
GO

-- float
DECLARE @c float; EXEC sp_executesql N'SELECT @c=1.2345; SELECT ''in'', @c', N'@c float OUTPUT', @c OUTPUT; SELECT 'out', @c
GO
DECLARE @c float; EXEC sp_executesql N'SET @c=1.2345', N'@c float OUTPUT', @c OUTPUT; SELECT 'set out', @c
GO
EXEC sp_executesql N'SELECT ''param'', @c', N'@c float', 1.2345
GO
DECLARE @h int, @c float; EXEC sp_prepare @h OUTPUT, N'@c float OUTPUT', N'SELECT @c=1.2345'; EXEC sp_execute @h, @c OUTPUT; SELECT 'prepare', @c; EXEC sp_unprepare @h
GO
DECLARE @h int, @c float; EXEC sp_prepexec @h OUTPUT, N'@c float OUTPUT', N'SELECT @c=1.2345', @c OUTPUT; SELECT 'prepexec', @c; EXEC sp_unprepare @h
GO
DECLARE @h int; EXEC sp_cursoropen @h OUTPUT, N'SELECT ''cursor'', @c', 2, 8193, 1, N'@c float', 1.2345; EXEC sp_cursorfetch @h, 2, 0, 1; EXEC sp_cursorclose @h
GO

-- babel_typmod_dec
DECLARE @c babel_typmod_dec; EXEC sp_executesql N'SELECT @c=123456.78915; SELECT ''in'', @c', N'@c babel_typmod_dec OUTPUT', @c OUTPUT; SELECT 'out', @c
GO
DECLARE @c babel_typmod_dec; EXEC sp_executesql N'SET @c=123456.78915', N'@c babel_typmod_dec OUTPUT', @c OUTPUT; SELECT 'set out', @c
GO
EXEC sp_executesql N'SELECT ''param'', @c', N'@c babel_typmod_dec', 123456.78915
GO
DECLARE @h int, @c babel_typmod_dec; EXEC sp_prepare @h OUTPUT, N'@c babel_typmod_dec OUTPUT', N'SELECT @c=123456.78915'; EXEC sp_execute @h, @c OUTPUT; SELECT 'prepare', @c; EXEC sp_unprepare @h
GO
DECLARE @h int, @c babel_typmod_dec; EXEC sp_prepexec @h OUTPUT, N'@c babel_typmod_dec OUTPUT', N'SELECT @c=123456.78915', @c OUTPUT; SELECT 'prepexec', @c; EXEC sp_unprepare @h
GO
DECLARE @h int; EXEC sp_cursoropen @h OUTPUT, N'SELECT ''cursor'', @c', 2, 8193, 1, N'@c babel_typmod_dec', 123456.78915; EXEC sp_cursorfetch @h, 2, 0, 1; EXEC sp_cursorclose @h
GO

-- babel_typmod_str
DECLARE @c babel_typmod_str; EXEC sp_executesql N'SELECT @c=''abcdefgh''; SELECT ''in'', @c', N'@c babel_typmod_str OUTPUT', @c OUTPUT; SELECT 'out', @c
GO
DECLARE @c babel_typmod_str; EXEC sp_executesql N'SET @c=''abcdefgh''', N'@c babel_typmod_str OUTPUT', @c OUTPUT; SELECT 'set out', @c
GO
EXEC sp_executesql N'SELECT ''param'', @c', N'@c babel_typmod_str', 'abcdefgh'
GO
DECLARE @h int, @c babel_typmod_str; EXEC sp_prepare @h OUTPUT, N'@c babel_typmod_str OUTPUT', N'SELECT @c=''abcdefgh'''; EXEC sp_execute @h, @c OUTPUT; SELECT 'prepare', @c; EXEC sp_unprepare @h
GO
DECLARE @h int, @c babel_typmod_str; EXEC sp_prepexec @h OUTPUT, N'@c babel_typmod_str OUTPUT', N'SELECT @c=''abcdefgh''', @c OUTPUT; SELECT 'prepexec', @c; EXEC sp_unprepare @h
GO
DECLARE @h int; EXEC sp_cursoropen @h OUTPUT, N'SELECT ''cursor'', @c', 2, 8193, 1, N'@c babel_typmod_str', 'abcdefgh'; EXEC sp_cursorfetch @h, 2, 0, 1; EXEC sp_cursorclose @h
GO

-- assigning to a narrower variable truncates silently
CREATE PROCEDURE babel_typmod_p @a varchar(10) OUTPUT, @d decimal(20,4) OUTPUT, @t datetime2(0) OUTPUT AS SELECT @a='abcdefgh', @d=12.3456, @t='2027-01-01 10:11:12.6'
GO
DECLARE @a varchar(3), @d decimal(9,2), @t datetime2(0); EXEC babel_typmod_p @a OUTPUT, @d OUTPUT, @t OUTPUT; SELECT @a, @d, @t
GO
DECLARE @a varchar(3), @d decimal(9,2); EXEC sp_executesql N'SELECT @a=''abcdefgh'', @d=12.3456', N'@a varchar(10) OUTPUT, @d decimal(20,4) OUTPUT', @a OUTPUT, @d OUTPUT; SELECT @a, @d
GO
DECLARE @a varchar(3)='ab'; EXEC sp_executesql N'SELECT @a+=''cdefghijkl''; SELECT @a', N'@a varchar(5) OUTPUT', @a OUTPUT; SELECT @a
GO
-- a number that does not fit is still an error
DECLARE @a decimal(5,2); EXEC sp_executesql N'SELECT @a=123456', N'@a decimal(5,2) OUTPUT', @a OUTPUT
GO
DECLARE @s varchar(3); EXEC sp_executesql N'SELECT @s', N'@s varchar(3)', 12345
GO
-- sum, and sp_cursorprepare / sp_cursorexecute
DECLARE @c decimal(20,4); EXEC sp_executesql N'SELECT @c=SUM(v) FROM (VALUES(CAST(1.25 AS decimal(20,4))),(2.5)) t(v)', N'@c decimal(20,4) OUTPUT', @c OUTPUT; SELECT @c
GO
DECLARE @p int, @h int; EXEC sp_cursorprepare @p OUTPUT, N'@s varchar(3), @d decimal(9,2)', N'SELECT @s, @d', 1, 2, 8193; EXEC sp_cursorexecute @p, @h OUTPUT, 2, 8193, 1, 'abcdefgh', '12.345'; EXEC sp_cursorfetch @h, 2, 0, 1; EXEC sp_cursorclose @h; EXEC sp_cursorunprepare @p
GO
DROP PROCEDURE babel_typmod_p
GO
DROP TYPE babel_typmod_dec
GO
DROP TYPE babel_typmod_str
GO
