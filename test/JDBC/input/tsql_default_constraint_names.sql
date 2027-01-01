-- A default constraint keeps the name a script gives it; an unnamed one gets a generated name, and both
-- are reported by sys.default_constraints and can be dropped by that name.
CREATE TABLE dcn_t (a int, b bit NOT NULL DEFAULT 1, c int DEFAULT 5, d int CONSTRAINT DF_dcn_t_d DEFAULT 7, e int)
GO
SELECT LOWER(name), is_system_named FROM sys.default_constraints WHERE parent_object_id = OBJECT_ID(N'dcn_t') AND name = N'DF_dcn_t_d'
GO
SELECT COUNT(*) FROM sys.default_constraints WHERE parent_object_id = OBJECT_ID(N'dcn_t')
GO
SELECT COUNT(*) FROM sys.default_constraints WHERE parent_object_id = OBJECT_ID(N'dcn_t') AND is_system_named = 1
GO
ALTER TABLE dcn_t ADD CONSTRAINT DF_dcn_t_e DEFAULT 9 FOR e
GO
INSERT dcn_t (a) VALUES (1)
SELECT a, b, c, d, e FROM dcn_t
GO
-- drop by the name the script gave
ALTER TABLE dcn_t DROP CONSTRAINT DF_dcn_t_d
GO
-- drop by the name sys.default_constraints reports (generated name)
DECLARE @sql nvarchar(max)
SELECT @sql = N'ALTER TABLE dcn_t DROP CONSTRAINT ' + QUOTENAME(df.name)
FROM sys.columns c INNER JOIN sys.default_constraints df ON df.object_id = c.default_object_id
WHERE c.object_id = OBJECT_ID(N'dcn_t') AND c.name = N'c'
EXEC sp_executesql @sql
GO
ALTER TABLE dcn_t DROP CONSTRAINT DF_dcn_t_e
GO
INSERT dcn_t (a) VALUES (2)
SELECT a, b, c, d, e FROM dcn_t ORDER BY a
GO
SELECT COUNT(*) FROM sys.default_constraints WHERE parent_object_id = OBJECT_ID(N'dcn_t')
GO
-- an unknown name is an error
ALTER TABLE dcn_t DROP CONSTRAINT DF_dcn_t_nope
GO
-- the name can be used again once the constraint is gone
ALTER TABLE dcn_t ADD CONSTRAINT DF_dcn_t_d DEFAULT 70 FOR d
GO
INSERT dcn_t (a) VALUES (3)
SELECT a, d FROM dcn_t WHERE a = 3
GO
DROP TABLE dcn_t
GO
