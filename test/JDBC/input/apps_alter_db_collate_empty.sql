-- Gitea: ALTER DATABASE CURRENT COLLATE Latin1_General_CS_AS on its empty database
CREATE DATABASE apps_coll_db
GO
SELECT collation_name FROM sys.databases WHERE name = 'apps_coll_db'
GO
USE apps_coll_db
GO
ALTER DATABASE CURRENT COLLATE Latin1_General_CS_AS
GO
SELECT collation_name FROM sys.databases WHERE name = 'apps_coll_db'
GO
CREATE TABLE apps_coll_t (a varchar(10))
GO
INSERT INTO apps_coll_t VALUES ('Abc')
GO
SELECT COUNT(*) FROM apps_coll_t WHERE a = 'abc'
GO
SELECT COUNT(*) FROM apps_coll_t WHERE a = 'Abc'
GO
-- now it holds a table: no further change
ALTER DATABASE CURRENT COLLATE Latin1_General_CI_AS
GO
-- the same collation is always accepted
ALTER DATABASE CURRENT COLLATE Latin1_General_CS_AS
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
