-- SQL Server keeps the case of a column name in the catalog views
CREATE TABLE apps_cc_t (Id int, [Mixed Name] int, ABC int, lower_c int)
GO
SELECT name FROM sys.columns WHERE object_id = OBJECT_ID('apps_cc_t') ORDER BY column_id
GO
SELECT name FROM sys.all_columns WHERE object_id = OBJECT_ID('apps_cc_t') ORDER BY column_id
GO
SELECT COLUMN_NAME FROM INFORMATION_SCHEMA.COLUMNS WHERE TABLE_NAME = 'apps_cc_t' ORDER BY ORDINAL_POSITION
GO

-- the statement SqlClient 7 uses to list the destination columns of SqlBulkCopy
DECLARE @Object_ID INT = OBJECT_ID('[apps_cc_t]');
DECLARE @Column_Names NVARCHAR(MAX) = NULL;
SELECT @Column_Names = COALESCE(@Column_Names + ', ', '') + QUOTENAME([name]) FROM [sys].[all_columns] WHERE [object_id] = @Object_ID ORDER BY [column_id] ASC;
SELECT @Column_Names;
GO

-- case insensitive comparison still works
SELECT COUNT(*) FROM sys.columns WHERE object_id = OBJECT_ID('apps_cc_t') AND name = 'ABC'
GO
SELECT COUNT(*) FROM sys.columns WHERE object_id = OBJECT_ID('apps_cc_t') AND name = 'abc'
GO
DROP TABLE apps_cc_t
GO
