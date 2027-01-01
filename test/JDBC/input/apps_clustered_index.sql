-- which index is the clustered one: what the statement says, else the primary key
CREATE TABLE apps_ci_h1 (a int NOT NULL CONSTRAINT apps_ci_pk1 PRIMARY KEY NONCLUSTERED, b int)
GO
CREATE TABLE apps_ci_h2 (a int NOT NULL CONSTRAINT apps_ci_pk2 PRIMARY KEY NONCLUSTERED, b int)
GO
CREATE CLUSTERED INDEX apps_ci_cx2 ON apps_ci_h2 (b)
GO
CREATE TABLE apps_ci_h3 (a int)
GO
CREATE TABLE apps_ci_h4 (a int NOT NULL PRIMARY KEY, b int UNIQUE, c int)
GO
CREATE INDEX apps_ci_ix4 ON apps_ci_h4 (c)
GO
CREATE TABLE apps_ci_h5 (a int NOT NULL, b int, CONSTRAINT apps_ci_pk5 PRIMARY KEY CLUSTERED (a), CONSTRAINT apps_ci_uq5 UNIQUE NONCLUSTERED (b))
GO
CREATE TABLE apps_ci_h6 (a int, b int)
GO
CREATE UNIQUE CLUSTERED INDEX apps_ci_cx6 ON apps_ci_h6 (a) WHERE a > 0
GO
CREATE NONCLUSTERED INDEX apps_ci_nx6 ON apps_ci_h6 (b)
GO
ALTER TABLE apps_ci_h3 ADD CONSTRAINT apps_ci_pk3 PRIMARY KEY (a)
GO
SELECT OBJECT_NAME(object_id), ISNULL(name, '-'), index_id, type, type_desc
FROM sys.indexes WHERE object_id IN (OBJECT_ID('apps_ci_h1'), OBJECT_ID('apps_ci_h2'), OBJECT_ID('apps_ci_h3'), OBJECT_ID('apps_ci_h4'), OBJECT_ID('apps_ci_h5'), OBJECT_ID('apps_ci_h6'))
ORDER BY 1, 3
GO
-- index_columns and stats agree on the index ids
SELECT OBJECT_NAME(ic.object_id), i.name, ic.index_id, ic.key_ordinal
FROM sys.index_columns ic JOIN sys.indexes i ON i.object_id = ic.object_id AND i.index_id = ic.index_id
WHERE ic.object_id IN (OBJECT_ID('apps_ci_h2'), OBJECT_ID('apps_ci_h4')) ORDER BY 1, 3
GO
SELECT OBJECT_NAME(object_id), name, stats_id FROM sys.stats
WHERE object_id IN (OBJECT_ID('apps_ci_h2'), OBJECT_ID('apps_ci_h4')) ORDER BY 1, 3
GO
EXEC sp_statistics 'apps_ci_h4'
GO
DROP TABLE apps_ci_h1, apps_ci_h2, apps_ci_h3, apps_ci_h4, apps_ci_h5, apps_ci_h6
GO
