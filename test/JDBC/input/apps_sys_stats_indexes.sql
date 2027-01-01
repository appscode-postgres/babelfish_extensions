-- every index has a statistics row of the same name (mssql-jdbc getIndexInfo joins on it)
CREATE TABLE apps_st (a int, b int)
GO
CREATE INDEX Apps_St_Long_Index_Name_That_Does_Not_Fit_After_The_Hash ON apps_st (a, b)
GO
SELECT s.name, s.auto_created, s.user_created
FROM sys.stats s WHERE s.object_id = OBJECT_ID('apps_st') ORDER BY s.name
GO
SELECT i.name, c.key_ordinal
FROM sys.indexes i join sys.index_columns c on i.object_id=c.object_id and i.index_id=c.index_id
join sys.stats s on i.object_id=s.object_id and i.name=s.name
WHERE i.object_id = OBJECT_ID('apps_st') ORDER BY c.key_ordinal
GO
EXEC sp_statistics_100 @table_name='apps_st', @table_owner='dbo', @is_unique='N', @accuracy='Q'
GO
DROP TABLE apps_st
GO
