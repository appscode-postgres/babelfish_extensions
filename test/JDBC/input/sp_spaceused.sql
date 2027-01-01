CREATE TABLE spu_a (i int PRIMARY KEY, v varchar(50))
CREATE INDEX spu_ax ON spu_a (v)
CREATE TABLE spu_e (a int)
INSERT spu_a SELECT TOP 1000 ROW_NUMBER() OVER (ORDER BY (SELECT 1)), 'x' FROM sys.all_columns a CROSS JOIN sys.all_columns b
DELETE spu_a WHERE i > 900
GO
CREATE VIEW spu_v AS SELECT a FROM spu_e
GO
EXEC sp_spaceused 'spu_e'
EXEC sp_spaceused 'dbo.[SPU_E]', 'true'
EXEC sp_spaceused 'spu_v'
EXEC sys.sp_spaceused @objname = N'master.dbo.spu_e', @updateusage = 'false', @mode = 'ALL', @oneresultset = 1
GO
-- the sizes depend on the server, so only how they fit together
CREATE TABLE spu_r (name nvarchar(128), rows char(20), reserved varchar(18), data varchar(18), index_size varchar(18), unused varchar(18))
INSERT spu_r EXEC sp_spaceused 'spu_a'
SELECT name, rows + '|', CASE WHEN reserved LIKE '% KB' AND CAST(REPLACE(reserved, ' KB', '') AS int) = CAST(REPLACE(data, ' KB', '') AS int) + CAST(REPLACE(index_size, ' KB', '') AS int) + CAST(REPLACE(unused, ' KB', '') AS int)
  AND CAST(REPLACE(data, ' KB', '') AS int) > 0 AND CAST(REPLACE(index_size, ' KB', '') AS int) > 0 THEN 'ok' ELSE 'wrong' END FROM spu_r
GO
CREATE TABLE spu_d (database_name nvarchar(128), database_size varchar(18), unallocated varchar(18), reserved varchar(18), data varchar(18), index_size varchar(18), unused varchar(18))
INSERT spu_d EXEC sp_spaceused @oneresultset = 1
SELECT database_name, unallocated, CASE WHEN database_size LIKE '%.__ MB' AND reserved LIKE '% KB' AND CAST(REPLACE(reserved, ' KB', '') AS int) > 0 THEN 'ok' ELSE 'wrong' END FROM spu_d
GO
DECLARE @r int
EXEC @r = sp_spaceused 'spu_nosuch'
SELECT @r
GO
EXEC sp_spaceused 'spu_ax'
GO
EXEC sp_spaceused 'nosuchdb.dbo.spu_a'
GO
EXEC sp_spaceused 'spu_a', 'maybe'
GO
EXEC sp_spaceused @mode = 'x'
GO
EXEC sp_spaceused @mode = 'REMOTE_ONLY'
GO
-- each call in a transaction counts again
BEGIN TRANSACTION
INSERT spu_e VALUES (1)
DELETE spu_r
INSERT spu_r EXEC sp_spaceused 'spu_e'
INSERT spu_e VALUES (2)
INSERT spu_r EXEC sp_spaceused 'spu_e'
SELECT name, rows FROM spu_r ORDER BY rows
ROLLBACK
GO
DROP VIEW spu_v
DROP TABLE spu_a, spu_e, spu_r, spu_d
GO
