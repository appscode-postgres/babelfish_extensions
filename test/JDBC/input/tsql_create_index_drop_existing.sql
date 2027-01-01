-- DROP_EXISTING = ON replaces the index of that name, a filtered one as well
CREATE TABLE ide_t (a int, b int, c int, [d e] int)
CREATE INDEX ide_1 ON ide_t (a) WHERE a IS NOT NULL
CREATE INDEX ide_2 ON ide_t (a) INCLUDE (b)
GO
CREATE NONCLUSTERED INDEX ide_1 ON ide_t (a, c) WHERE a IS NOT NULL WITH (DROP_EXISTING = ON)
GO
CREATE NONCLUSTERED INDEX ide_2 ON ide_t (a DESC, c ASC) INCLUDE (b) WITH (DROP_EXISTING = ON, FILLFACTOR = 80)
GO
SELECT i.name, COUNT(*) FROM sys.indexes i JOIN sys.index_columns ic ON ic.object_id = i.object_id AND ic.index_id = i.index_id WHERE i.object_id = OBJECT_ID('ide_t') GROUP BY i.name ORDER BY i.name
GO
CREATE INDEX ide_2 ON ide_t ([d e]) WHERE [d e] > 5 AND (c < 9) WITH (DROP_EXISTING = ON)
GO
CREATE INDEX ide_1 ON ide_t (c) WHERE c IN (1, 2)WITH(DROP_EXISTING=ON)
GO
SELECT i.name, COUNT(*) FROM sys.indexes i JOIN sys.index_columns ic ON ic.object_id = i.object_id AND ic.index_id = i.index_id WHERE i.object_id = OBJECT_ID('ide_t') GROUP BY i.name ORDER BY i.name
GO
-- without it the name is taken
CREATE INDEX ide_1 ON ide_t (b) WITH (DROP_EXISTING = OFF)
GO
DROP TABLE ide_t
GO
