-- CONVERT between binary and text with style 1 (0x...) and style 2 (without 0x)
SELECT CONVERT(varchar(20), 0x0100FF, 1), CONVERT(varchar(20), 0x0100FF, 2), CONVERT(nvarchar(20), 0x0100FF, 1), CONVERT(varchar(max), 0x0100FF, 1), CONVERT(nvarchar(max), 0x0100FF, 2), CONVERT(varchar, 0x0100FF, 1), CONVERT(sysname, 0x0100FF, 1)
GO
SELECT '[' + CONVERT(char(10), 0x0100FF, 1) + ']', '[' + CONVERT(nchar(10), 0x0100FF, 2) + ']', '[' + CONVERT(varchar(20), 0x, 1) + ']', '[' + CONVERT(varchar(20), 0x, 2) + ']', CONVERT(varchar(20), CAST(NULL AS varbinary(8)), 1), CONVERT(varchar(20), CAST(0x0100FF AS binary(5)), 1)
GO
-- only whole bytes of what fits
SELECT '[' + CONVERT(varchar(1), 0x0100FF, 1) + ']', '[' + CONVERT(varchar(2), 0x0100FF, 1) + ']', '[' + CONVERT(varchar(3), 0x0100FF, 1) + ']', '[' + CONVERT(varchar(5), 0x0100FF, 1) + ']', '[' + CONVERT(nvarchar(7), 0x0100FF, 1) + ']', '[' + CONVERT(char(5), 0x0100FF, 1) + ']', '[' + CONVERT(varchar(1), 0x0100FF, 2) + ']', '[' + CONVERT(varchar(3), 0x0100FF, 2) + ']', '[' + CONVERT(nchar(5), 0x0100FF, 2) + ']'
GO
SELECT CONVERT(varchar(32), HASHBYTES('MD5', 'a'), 2), CONVERT(varchar(20), HASHBYTES('MD5', 'a'), 2), CONVERT(varchar(20), CAST(CAST(0x0100FF AS varbinary(8)) AS sql_variant), 1), TRY_CONVERT(varchar(5), 0x0100FF, 1)
GO
-- and back
SELECT CONVERT(varbinary(8), '0x0100FF', 1), CONVERT(varbinary(8), N'0X0100ff', 1), CONVERT(varbinary(8), '0100ff', 2), CONVERT(varbinary(8), '0x', 1), CONVERT(varbinary(8), '', 2), CONVERT(varbinary(8), '0x01 ', 1), CONVERT(varbinary(max), '0x0100FF', 1)
GO
SELECT CONVERT(varbinary(2), '0x0100FF', 1), CONVERT(binary(2), '0100FF', 2), CONVERT(binary(5), '0x0100FF', 1), CONVERT(varbinary(8), CAST('0x0100FF' AS char(12)), 1), CONVERT(varbinary(8), CAST(NULL AS varchar(12)), 1)
GO
-- what is not hexadecimal notation is an error, never other bytes
SELECT CONVERT(varbinary(8), '', 1)
GO
SELECT CONVERT(varbinary(8), '0x010', 1)
GO
SELECT CONVERT(varbinary(8), '0100FF', 1)
GO
SELECT CONVERT(varbinary(8), '0x01 00', 1)
GO
SELECT CONVERT(varbinary(8), ' 0x01', 1)
GO
SELECT CONVERT(binary(8), '0x0G', 1)
GO
SELECT CONVERT(varbinary(8), '010', 2)
GO
SELECT CONVERT(varbinary(8), '0x0100FF', 2)
GO
SELECT CONVERT(varbinary(8), '01 00', 2)
GO
SELECT TRY_CONVERT(varbinary(8), '', 1), TRY_CONVERT(varbinary(8), '0x010', 1), TRY_CONVERT(varbinary(8), '0x01 00', 1), TRY_CONVERT(varbinary(8), '01 00', 2), TRY_CONVERT(binary(8), '0G', 2), TRY_CONVERT(varbinary(8), '0x0100FF', 1)
GO
-- a handle as text and back
DECLARE @h varbinary(64), @t varchar(130)
SELECT @h = sql_handle FROM sys.dm_exec_requests WHERE session_id = @@SPID
SET @t = CONVERT(varchar(130), @h, 1)
SELECT CASE WHEN @t LIKE '0x%' AND LEN(@t) = 2 + 2 * DATALENGTH(@h) AND CONVERT(varbinary(64), @t, 1) = @h THEN 'the same' ELSE 'another' END
GO
-- other styles as before
SELECT CONVERT(varchar(20), 0x414243), CONVERT(varchar(20), 0x414243, 0), CONVERT(varbinary(8), 'ABC', 0), CONVERT(varchar(20), CAST('2024-02-03' AS date), 1), CONVERT(varchar(20), 1234.5, 1)
GO
-- a type that cannot be cast to sql_variant
SELECT CONVERT(varchar(20), CAST('128.0.0.0/16' AS pg_catalog.cidr)), CONVERT(varchar(20), CAST('128.0.0.0/16' AS pg_catalog.cidr), 1)
GO
