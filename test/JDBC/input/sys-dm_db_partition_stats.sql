SELECT c.name, t.name, c.max_length FROM sys.all_columns c JOIN sys.types t ON t.user_type_id = c.user_type_id WHERE c.object_id = OBJECT_ID('sys.dm_db_partition_stats') ORDER BY c.column_id
GO
CREATE TABLE dps_a (i int PRIMARY KEY, v varchar(50))
CREATE INDEX dps_ax ON dps_a (v)
CREATE TABLE dps_h (a int)
CREATE TABLE dps_e (a int)
CREATE TABLE dps_lob (a int, b varchar(max))
INSERT dps_a SELECT TOP 1000 ROW_NUMBER() OVER (ORDER BY (SELECT 1)), 'x' FROM sys.all_columns a CROSS JOIN sys.all_columns b
DELETE dps_a WHERE i > 900
INSERT dps_h SELECT TOP 10 i FROM dps_a
GO
-- values that cannot be compressed
DECLARE @i int = 0
WHILE @i < 20
BEGIN
  INSERT dps_lob SELECT @i, STRING_AGG(CAST(NEWID() AS varchar(max)), '') FROM (SELECT TOP 300 i FROM dps_a) q
  SET @i += 1
END
GO
SELECT OBJECT_NAME(object_id), index_id, partition_number, row_count, CASE WHEN in_row_data_page_count > 0 THEN 1 ELSE 0 END, CASE WHEN lob_used_page_count > 0 THEN 1 ELSE 0 END, row_overflow_used_page_count,
  CASE WHEN in_row_data_page_count <= in_row_used_page_count AND in_row_used_page_count <= in_row_reserved_page_count AND lob_used_page_count <= lob_reserved_page_count
    AND used_page_count = in_row_used_page_count + lob_used_page_count AND reserved_page_count = in_row_reserved_page_count + lob_reserved_page_count THEN 'ok' ELSE 'wrong' END
FROM sys.dm_db_partition_stats WHERE object_id IN (OBJECT_ID('dps_a'), OBJECT_ID('dps_h'), OBJECT_ID('dps_e'), OBJECT_ID('dps_lob')) ORDER BY 1, 2
GO
-- the ids are those of sys.partitions and sys.indexes
SELECT COUNT(*) FROM sys.dm_db_partition_stats s JOIN sys.partitions p ON p.partition_id = s.partition_id AND p.index_id = s.index_id AND p.rows = s.row_count
  JOIN sys.indexes i ON i.object_id = s.object_id AND i.index_id = s.index_id JOIN sys.objects o ON o.object_id = s.object_id WHERE o.name LIKE 'dps[_]%'
GO
-- in an open transaction
BEGIN TRANSACTION
INSERT dps_h VALUES (1), (2)
SELECT 'twelve', row_count FROM sys.dm_db_partition_stats WHERE object_id = OBJECT_ID('dps_h')
ROLLBACK
SELECT 'ten', row_count FROM sys.dm_db_partition_stats WHERE object_id = OBJECT_ID('dps_h')
GO
DROP TABLE dps_a, dps_h, dps_e, dps_lob
GO
