-- xorm (Gitea) reads column defaults through sys.syscomments on every start
CREATE TABLE apps_sc_t (a int, b int DEFAULT 5, c varchar(10) DEFAULT 'x')
GO
SELECT c.name, REPLACE(REPLACE(ISNULL(sc.text, ''), '(', ''), ')', '') AS vdefault
FROM sys.columns c
LEFT JOIN sys.syscomments sc ON c.default_object_id = sc.id
WHERE c.object_id = OBJECT_ID('apps_sc_t') ORDER BY c.column_id
GO
CREATE VIEW apps_sc_v AS SELECT a FROM apps_sc_t
GO
SELECT COUNT(*) FROM sys.syscomments WHERE id = OBJECT_ID('apps_sc_v') AND text LIKE '%apps_sc_t%'
GO
DROP VIEW apps_sc_v
GO
DROP TABLE apps_sc_t
GO
