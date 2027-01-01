-- Gitea: SELECT * FROM sys.fn_helpcollations() WHERE name LIKE '%[_]CS[_]AS%'
SELECT COUNT(*) FROM sys.fn_helpcollations() WHERE name LIKE '%[_]CS[_]AS%'
GO
SELECT name FROM sys.fn_helpcollations() WHERE name = 'Latin1_General_CS_AS'
GO
SELECT name FROM sys.fn_helpcollations() WHERE name IN ('SQL_Latin1_General_CP1_CI_AS', 'Latin1_General_100_CI_AS', 'Latin1_General_BIN2') ORDER BY name
GO
-- the name column compares case insensitively, as in SQL Server
SELECT COUNT(*) FROM sys.fn_helpcollations() WHERE name = 'latin1_general_cs_as'
GO
SELECT COUNT(*) FROM sys.fn_helpcollations() WHERE name = DATABASEPROPERTYEX(DB_NAME(), 'Collation')
GO
