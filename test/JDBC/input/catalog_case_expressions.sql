-- CASE, IIF, NULLIF and others in the definitions that the catalog views show
CREATE TABLE cce_k1 (a int, b int, s varchar(10),
  CONSTRAINT cce_ck1 CHECK (CASE WHEN a = 1 THEN b ELSE 0 END < 10),
  CONSTRAINT cce_ck2 CHECK (CASE s WHEN 'x' THEN 1 WHEN 'y' THEN 2 END = 1 OR a IS NULL),
  CONSTRAINT cce_ck3 CHECK (NULLIF(a, 5) IS NOT NULL AND s IN ('x', 'y', 'z')),
  CONSTRAINT cce_ck4 CHECK (CASE WHEN a > 1 THEN CASE b WHEN 1 THEN 1 ELSE 0 END ELSE 1 END = 1))
GO
SELECT name, definition FROM sys.check_constraints WHERE name LIKE 'cce_%' ORDER BY name
GO
CREATE TABLE cce_k2 (a int, b int CONSTRAINT cce_df2 DEFAULT (CASE WHEN DATEPART(year, GETDATE()) > 2000 THEN 1 ELSE 2 END),
  c int CONSTRAINT cce_df3 DEFAULT (IIF(1 = 2, 3, 4)), d datetime CONSTRAINT cce_df4 DEFAULT CURRENT_TIMESTAMP,
  e sysname CONSTRAINT cce_df5 DEFAULT USER_NAME(), f int DEFAULT 7, g AS (a + 1) PERSISTED)
GO
SELECT name, definition FROM sys.default_constraints WHERE name LIKE 'cce_%' ORDER BY name
GO
CREATE TABLE cce_k3 (a int, b AS (CASE a WHEN 1 THEN 'x' ELSE 'y' END), c AS IIF(a = 1, 2, 3), d AS NULLIF(a, 1), e AS ISNULL(a, 0), f AS COALESCE(a, 1) PERSISTED)
GO
SELECT name, definition FROM sys.computed_columns WHERE object_id = OBJECT_ID('cce_k3') ORDER BY column_id
SELECT COUNT(*) FROM sys.columns WHERE object_id = OBJECT_ID('cce_k3')
GO
-- the values are as defined
INSERT cce_k2 (a) VALUES (1)
INSERT cce_k3 (a) VALUES (1), (2), (NULL)
SELECT a, b, c, f, g FROM cce_k2
SELECT * FROM cce_k3 ORDER BY a
GO
-- the id of a default, by its name and from its table
SELECT COUNT(*) FROM sys.syscomments WHERE id = OBJECT_ID('cce_df2')
SELECT COUNT(*) FROM sys.syscomments WHERE id = OBJECT_ID('dbo.CCE_DF3', 'D') AND text LIKE '%CASE%'
SELECT COUNT(*) FROM sys.syscomments WHERE id = OBJECT_ID('cce_ck1')
SELECT OBJECT_NAME(OBJECT_ID('cce_df2')), OBJECT_ID('cce_ck1', 'D'), OBJECT_ID('cce_df2', 'C'), OBJECT_ID('cce_df9')
-- the name that was made up for a default without one, and no name for a computed column
SELECT COUNT(*) FROM sys.default_constraints WHERE parent_object_id = OBJECT_ID('cce_k2') AND is_system_named = 1 AND OBJECT_ID(name) = object_id AND OBJECT_NAME(object_id) = name
SELECT a.name, c.text FROM sys.columns a LEFT JOIN sys.syscomments c ON a.default_object_id = c.id WHERE a.object_id = OBJECT_ID('cce_k2') AND a.name IN ('a', 'b', 'c', 'f') ORDER BY a.column_id
GO
-- a default that comes and goes is found at once
SELECT OBJECT_ID('cce_dfa')
ALTER TABLE cce_k2 ADD CONSTRAINT cce_dfa DEFAULT 9 FOR a
SELECT CASE WHEN OBJECT_ID('cce_dfa') IS NULL THEN 'not found' ELSE 'found' END
BEGIN TRANSACTION
ALTER TABLE cce_k2 DROP CONSTRAINT cce_dfa
SELECT CASE WHEN OBJECT_ID('cce_dfa') IS NULL THEN 'not found' ELSE 'found' END
ROLLBACK
SELECT CASE WHEN OBJECT_ID('cce_dfa') IS NULL THEN 'not found' ELSE 'found' END
ALTER TABLE cce_k2 DROP CONSTRAINT cce_dfa
SELECT CASE WHEN OBJECT_ID('cce_dfa') IS NULL THEN 'not found' ELSE 'found' END
GO
-- another database sees its own objects only
CREATE DATABASE cce_db
GO
USE cce_db
GO
CREATE TABLE z (a int CONSTRAINT cce_dfz DEFAULT 5, CONSTRAINT cce_ckz CHECK (a > 0))
GO
SELECT name, definition FROM sys.check_constraints
SELECT name, definition FROM sys.default_constraints
SELECT COUNT(*) FROM sys.syscomments WHERE id = OBJECT_ID('cce_dfz')
SELECT COUNT(*) FROM sys.syscomments WHERE text LIKE '%CASE%' AND id IN (SELECT object_id FROM sys.default_constraints UNION ALL SELECT object_id FROM sys.check_constraints)
SELECT OBJECT_ID('cce_df2')
GO
USE master
GO
DROP DATABASE cce_db
GO
DROP TABLE cce_k1, cce_k2, cce_k3
GO
