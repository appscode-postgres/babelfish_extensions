-- Gitea: ALTER DATABASE CURRENT COLLATE Latin1_General_CS_AS on its empty database
CREATE DATABASE apps_coll_db
GO
CREATE DATABASE apps_coll_ci
GO
SELECT collation_name FROM sys.databases WHERE name = 'apps_coll_db'
GO
USE apps_coll_db
GO
ALTER DATABASE CURRENT COLLATE Latin1_General_CS_AS
GO
SELECT collation_name FROM sys.databases WHERE name = 'apps_coll_db'
GO
SELECT DATABASEPROPERTYEX(DB_NAME(), 'Collation')
GO
-- the collation governs comparisons of the objects created afterwards, not only the catalog
CREATE TABLE apps_coll_t (a varchar(10), b nvarchar(10), CONSTRAINT apps_coll_uq UNIQUE (a))
GO
INSERT INTO apps_coll_t VALUES ('Abc', N'Abc')
GO
-- a case-differing key is a different key under a case-sensitive collation
INSERT INTO apps_coll_t VALUES ('abc', N'abc')
GO
SELECT COUNT(*) FROM apps_coll_t WHERE a = 'abc'
GO
SELECT COUNT(*) FROM apps_coll_t WHERE b = N'ABC'
GO
SELECT COUNT(*) FROM apps_coll_t WHERE a LIKE 'a%'
GO
SELECT a FROM apps_coll_t ORDER BY a
GO
SELECT CASE WHEN 'a' = 'A' THEN 'equal' ELSE 'different' END
GO
-- now it holds a table: no further change
ALTER DATABASE CURRENT COLLATE Latin1_General_CI_AS
GO
-- the same collation is always accepted
ALTER DATABASE CURRENT COLLATE Latin1_General_CS_AS
GO
DROP TABLE apps_coll_t
GO
USE apps_coll_ci
GO
-- the untouched database stays case-insensitive: same statements, other answers
SELECT DATABASEPROPERTYEX(DB_NAME(), 'Collation')
GO
CREATE TABLE apps_coll_t (a varchar(10), b nvarchar(10), CONSTRAINT apps_coll_uq UNIQUE (a))
GO
INSERT INTO apps_coll_t VALUES ('Abc', N'Abc')
GO
INSERT INTO apps_coll_t VALUES ('abc', N'abc')
GO
SELECT COUNT(*) FROM apps_coll_t WHERE a = 'abc'
GO
SELECT COUNT(*) FROM apps_coll_t WHERE b = N'ABC'
GO
SELECT CASE WHEN 'a' = 'A' THEN 'equal' ELSE 'different' END
GO
DROP TABLE apps_coll_t
GO
USE master
GO
-- an unknown collation
ALTER DATABASE apps_coll_db COLLATE No_Such_Collation
GO
DROP DATABASE apps_coll_db
GO
DROP DATABASE apps_coll_ci
GO
