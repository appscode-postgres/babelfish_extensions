-- Liquibase (Keycloak) runs: exec sp_rename 'OLD', 'NEW' with no @objtype
CREATE TABLE apps_rn_t1 (Id int, Col1 int, Col2 int)
GO
CREATE INDEX apps_rn_ix1 ON apps_rn_t1 (Col1)
GO

-- a table
EXEC sp_rename 'apps_rn_t1', 'apps_rn_t2'
GO
SELECT name FROM sys.tables WHERE name LIKE 'apps_rn_t%'
GO

-- table.column
EXEC sp_rename 'apps_rn_t2.Col1', 'Renamed1'
GO
SELECT name FROM sys.columns WHERE object_id = OBJECT_ID('apps_rn_t2') ORDER BY column_id
GO

-- schema qualified
EXEC sp_rename 'dbo.apps_rn_t2', 'apps_rn_t3'
GO
SELECT name FROM sys.tables WHERE name LIKE 'apps_rn_t%'
GO

-- nothing of that name
EXEC sp_rename 'apps_rn_missing', 'apps_rn_other'
GO
EXEC sp_rename 'apps_rn_t3.nocolumn', 'other'
GO

-- a procedure
CREATE PROCEDURE apps_rn_p1 AS SELECT 1
GO
EXEC sp_rename 'apps_rn_p1', 'apps_rn_p2'
GO
EXEC apps_rn_p2
GO

DROP PROCEDURE apps_rn_p2
GO
DROP TABLE apps_rn_t3
GO
