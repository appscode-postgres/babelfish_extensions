-- DROP INDEX <index> ON <table> after the table was renamed
CREATE TABLE apps_ri_old (a int, b int)
GO
CREATE INDEX apps_ri_idx ON apps_ri_old (b)
GO
EXEC sp_rename 'apps_ri_old', 'apps_ri_new'
GO
SELECT COUNT(*) FROM sys.indexes WHERE object_id = OBJECT_ID('apps_ri_new') AND name = 'apps_ri_idx'
GO
DROP INDEX apps_ri_idx ON apps_ri_new
GO
SELECT COUNT(*) FROM sys.indexes WHERE object_id = OBJECT_ID('apps_ri_new') AND name = 'apps_ri_idx'
GO
DROP TABLE apps_ri_new
GO
