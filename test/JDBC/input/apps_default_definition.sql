-- the definition of a default the way SQL Server writes it
CREATE TABLE apps_dd (a int DEFAULT 5, b varchar(10) DEFAULT 'x', c int DEFAULT -1, d decimal(5,2) DEFAULT 1.5, e int)
GO
SELECT c.name, d.definition FROM sys.default_constraints d JOIN sys.columns c ON c.object_id = d.parent_object_id AND c.column_id = d.parent_column_id
WHERE d.parent_object_id = OBJECT_ID('apps_dd') ORDER BY c.column_id
GO
SELECT REPLACE(REPLACE(sc.text, '(', '<'), ')', '>') FROM sys.syscomments sc JOIN sys.columns c ON c.default_object_id = sc.id
WHERE c.object_id = OBJECT_ID('apps_dd') ORDER BY c.column_id
GO
DROP TABLE apps_dd
GO
