-- the catalog views, asked for one object: by its id, by a join of the views, and with the id compared as int
CREATE TYPE cli_ty FROM varchar(20) NOT NULL
GO
CREATE TABLE cli_t (Id int NOT NULL CONSTRAINT cli_pk PRIMARY KEY, B_Mixed cli_ty, c decimal(7,3) CONSTRAINT cli_df DEFAULT 1.5, d AS (Id + 1) PERSISTED)
CREATE INDEX cli_ix ON cli_t (c DESC) INCLUDE (B_Mixed)
GO
CREATE VIEW cli_v AS SELECT Id, B_Mixed AS x FROM cli_t
GO
SELECT c.name, t.name, c.max_length, c.precision, c.scale, c.is_nullable, c.is_computed, s.text
FROM sys.columns c JOIN sys.types t ON t.user_type_id = c.user_type_id LEFT JOIN sys.syscomments s ON s.id = c.default_object_id
WHERE c.object_id = OBJECT_ID('cli_t') ORDER BY c.column_id
SELECT i.name, i.index_id, i.type_desc, i.is_primary_key, c.name, ic.is_included_column, ic.is_descending_key
FROM sys.indexes i JOIN sys.index_columns ic ON ic.object_id = i.object_id AND ic.index_id = i.index_id JOIN sys.columns c ON c.object_id = ic.object_id AND c.column_id = ic.column_id
WHERE OBJECT_NAME(i.object_id) = 'cli_t' ORDER BY i.index_id, ic.index_column_id
SELECT name, is_user_defined, is_nullable FROM sys.types WHERE user_type_id = TYPE_ID('cli_ty')
SELECT text FROM sys.syscomments WHERE id = OBJECT_ID('cli_v')
GO
-- "+ 0" keeps the comparison an int one
SELECT (SELECT COUNT(*) FROM sys.columns WHERE object_id = OBJECT_ID('cli_t')), (SELECT COUNT(*) FROM sys.columns WHERE object_id + 0 = OBJECT_ID('cli_t'))
SELECT (SELECT COUNT(*) FROM sys.objects WHERE parent_object_id = OBJECT_ID('cli_t')), (SELECT COUNT(*) FROM sys.objects WHERE parent_object_id + 0 = OBJECT_ID('cli_t'))
SELECT (SELECT COUNT(*) FROM sys.objects WHERE object_id = -1), (SELECT COUNT(*) FROM sys.objects WHERE object_id = NULL), (SELECT COUNT(*) FROM sys.objects WHERE parent_object_id = 0 AND name = 'cli_t')
DECLARE @id int = OBJECT_ID('cli_t'); SELECT COUNT(*) FROM sys.columns a LEFT JOIN sys.objects b ON a.default_object_id = b.object_id WHERE @id = a.object_id AND b.name IS NULL
GO
DROP VIEW cli_v
DROP TABLE cli_t
GO
DROP TYPE cli_ty
GO
