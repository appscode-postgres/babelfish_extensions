-- sys.partitions.rows is right at once, without ANALYZE, and inside the transaction
CREATE TABLE prc_n (i int)
INSERT prc_n SELECT TOP 3000 ROW_NUMBER() OVER (ORDER BY (SELECT 1)) FROM sys.all_columns a CROSS JOIN sys.all_columns b
GO
CREATE TABLE prc_a (i int PRIMARY KEY, v varchar(50))
CREATE INDEX prc_ax ON prc_a (v)
CREATE TABLE prc_empty (i int)
CREATE TABLE prc_gone (i int)
INSERT prc_a SELECT i, 'x' FROM prc_n WHERE i <= 1000
DELETE prc_a WHERE i > 900
INSERT prc_gone SELECT i FROM prc_n
DELETE prc_gone
GO
SELECT OBJECT_NAME(object_id), index_id, rows FROM sys.partitions WHERE object_id IN (OBJECT_ID('prc_a'), OBJECT_ID('prc_empty'), OBJECT_ID('prc_gone'), OBJECT_ID('prc_n')) ORDER BY 1, 2
GO
-- a transaction sees its own changes, a savepoint and a TRUNCATE are undone
CREATE TABLE prc_t (i int)
INSERT prc_t VALUES (1), (2), (3)
BEGIN TRANSACTION
INSERT prc_t VALUES (4)
SAVE TRANSACTION s
INSERT prc_t VALUES (5), (6)
DELETE prc_t WHERE i = 1
SELECT 'five', rows FROM sys.partitions WHERE object_id = OBJECT_ID('prc_t')
ROLLBACK TRANSACTION s
SELECT 'four', rows FROM sys.partitions WHERE object_id = OBJECT_ID('prc_t')
TRUNCATE TABLE prc_t
SELECT 'none', rows FROM sys.partitions WHERE object_id = OBJECT_ID('prc_t')
INSERT prc_t VALUES (7)
SELECT 'one', rows FROM sys.partitions WHERE object_id = OBJECT_ID('prc_t')
ROLLBACK
SELECT 'three', rows FROM sys.partitions WHERE object_id = OBJECT_ID('prc_t')
UPDATE prc_t SET i = i + 1
SELECT 'three', rows FROM sys.partitions WHERE object_id = OBJECT_ID('prc_t')
TRUNCATE TABLE prc_t
SELECT 'none', rows FROM sys.partitions WHERE object_id = OBJECT_ID('prc_t')
GO
SELECT i, i * 2 AS j INTO prc_into FROM prc_n WHERE i <= 77
SELECT 'into', rows FROM sys.partitions WHERE object_id = OBJECT_ID('prc_into')
GO
-- each partition has its own count
CREATE PARTITION FUNCTION prc_pf (int) AS RANGE RIGHT FOR VALUES (100, 200)
GO
CREATE PARTITION SCHEME prc_ps AS PARTITION prc_pf ALL TO ([PRIMARY])
GO
CREATE TABLE prc_p (i int NOT NULL, j int) ON prc_ps (i)
GO
INSERT prc_p SELECT i, 1 FROM prc_n WHERE i <= 150
CREATE INDEX prc_px ON prc_p (j)
SELECT index_id, partition_number, rows FROM sys.partitions WHERE object_id = OBJECT_ID('prc_p') ORDER BY 1, 2
GO
DROP TABLE prc_n, prc_a, prc_empty, prc_gone, prc_t, prc_into, prc_p
GO
DROP PARTITION SCHEME prc_ps
GO
DROP PARTITION FUNCTION prc_pf
GO
