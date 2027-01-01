-- collation names are reported in the SQL Server spelling (clients look for _CI_ / _CS_AS)
SELECT CASE WHEN CAST(DATABASEPROPERTYEX(DB_NAME(), 'Collation') AS varchar(100)) LIKE '%[_]CI[_]%' COLLATE Latin1_General_CS_AS THEN 'ci upper' ELSE 'other' END
GO
SELECT CASE WHEN CAST(SERVERPROPERTY('Collation') AS varchar(100)) LIKE '%[_]CI[_]%' COLLATE Latin1_General_CS_AS THEN 'ci upper' ELSE 'other' END
GO
SELECT COUNT(*) FROM sys.fn_helpcollations() WHERE name = 'Latin1_General_CS_AS' COLLATE Latin1_General_CS_AS
GO
SELECT COUNT(*) FROM sys.fn_helpcollations() WHERE name LIKE '%[_]CS[_]AS%' COLLATE Latin1_General_CS_AS
GO
