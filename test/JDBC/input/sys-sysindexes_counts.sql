CREATE TABLE sic_a (i int PRIMARY KEY, v varchar(50))
CREATE INDEX sic_ax ON sic_a (v)
CREATE TABLE sic_h (a int)
CREATE TABLE sic_e (a int)
INSERT sic_a SELECT TOP 500 ROW_NUMBER() OVER (ORDER BY (SELECT 1)), 'x' FROM sys.all_columns a CROSS JOIN sys.all_columns b
INSERT sic_h VALUES (1), (2)
GO
SELECT OBJECT_NAME(id), indid, rowcnt, rows, CASE WHEN dpages > 0 THEN 1 ELSE 0 END, CASE WHEN used > 0 AND reserved >= used AND used >= dpages THEN 'ok' ELSE 'none' END FROM sys.sysindexes WHERE id IN (OBJECT_ID('sic_a'), OBJECT_ID('sic_h'), OBJECT_ID('sic_e')) ORDER BY 1, 2
-- used and reserved of the table include its indexes
SELECT i.used - (SELECT SUM(in_row_used_page_count) FROM sys.dm_db_partition_stats WHERE object_id = i.id), i.reserved - (SELECT SUM(in_row_reserved_page_count) FROM sys.dm_db_partition_stats WHERE object_id = i.id) FROM sys.sysindexes i WHERE i.id = OBJECT_ID('sic_a') AND i.indid = 1
GO
DROP TABLE sic_a, sic_h, sic_e
GO
