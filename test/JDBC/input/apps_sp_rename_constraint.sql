-- sp_rename of the index of a constraint and of a constraint, also after the table was renamed
CREATE TABLE apps_rc_old (Id int NOT NULL CONSTRAINT PK_Apps_Rc PRIMARY KEY, Val int CONSTRAINT UQ_Apps_Rc UNIQUE, Other int)
GO
EXEC sp_rename 'apps_rc_old', 'apps_rc_new'
GO
EXEC sp_rename 'dbo.apps_rc_new.UQ_Apps_Rc', 'UQ_Apps_Rc2'
GO
SELECT name FROM sys.indexes WHERE object_id = OBJECT_ID('apps_rc_new') AND name IS NOT NULL ORDER BY index_id
GO
SELECT COUNT(*) FROM sys.key_constraints WHERE parent_object_id = OBJECT_ID('apps_rc_new') AND name IN ('uq_apps_rc2', 'UQ_Apps_Rc2')
GO
EXEC sp_rename 'dbo.PK_Apps_Rc', 'PK_Apps_Rc2'
GO
SELECT name FROM sys.indexes WHERE object_id = OBJECT_ID('apps_rc_new') AND name IS NOT NULL ORDER BY index_id
GO
INSERT INTO apps_rc_new VALUES (1, 1, 1)
GO
INSERT INTO apps_rc_new VALUES (1, 2, 2)
GO
-- nothing by that name
EXEC sp_rename 'dbo.apps_rc_nothing', 'x'
GO
EXEC sp_rename 'dbo.apps_rc_new.Nothing', 'x'
GO
DROP TABLE apps_rc_new
GO
