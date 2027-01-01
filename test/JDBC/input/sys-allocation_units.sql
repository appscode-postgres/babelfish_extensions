CREATE TABLE au_a (i int PRIMARY KEY, v varchar(50))
CREATE TABLE au_lob (a int, b varchar(max))
INSERT au_a SELECT TOP 100 ROW_NUMBER() OVER (ORDER BY (SELECT 1)), 'x' FROM sys.all_columns
GO
DECLARE @i int = 0
WHILE @i < 5
BEGIN
  INSERT au_lob SELECT @i, STRING_AGG(CAST(NEWID() AS varchar(max)), '') FROM (SELECT TOP 100 a.i FROM au_a a CROSS JOIN au_a b) q
  INSERT au_lob SELECT @i, b + b FROM au_lob
  SET @i += 1
END
GO
SELECT c.name, t.name, c.max_length FROM sys.all_columns c JOIN sys.types t ON t.user_type_id = c.user_type_id WHERE c.object_id = OBJECT_ID('sys.allocation_units') ORDER BY c.column_id
GO
-- the usual way to get the size of a table, by partition_id or by hobt_id
SELECT o.name, a.type, a.type_desc, CASE WHEN SUM(a.total_pages) >= SUM(a.used_pages) AND SUM(a.used_pages) > 0 THEN 'ok' ELSE 'wrong' END, MAX(CASE WHEN a.data_pages > 0 THEN 1 ELSE 0 END)
FROM sys.objects o JOIN sys.partitions p ON p.object_id = o.object_id JOIN sys.allocation_units a ON a.container_id = p.partition_id WHERE o.name LIKE 'au[_]%' GROUP BY o.name, a.type, a.type_desc ORDER BY 1, 2
SELECT COUNT(*) FROM sys.partitions p JOIN sys.allocation_units a ON a.container_id = p.hobt_id AND a.type = 1 WHERE p.object_id = OBJECT_ID('au_a')
SELECT SUM(a.total_pages) - (SELECT SUM(reserved_page_count) FROM sys.dm_db_partition_stats WHERE object_id = OBJECT_ID('au_lob')) FROM sys.partitions p JOIN sys.allocation_units a ON a.container_id = p.partition_id WHERE p.object_id = OBJECT_ID('au_lob')
SELECT COUNT(*) - COUNT(DISTINCT allocation_unit_id) FROM sys.allocation_units
GO
DROP TABLE au_a, au_lob
GO
