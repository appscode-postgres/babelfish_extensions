SET NOCOUNT ON
CREATE TABLE #i (attribute_id int, attribute_name varchar(60), attribute_value varchar(255))
INSERT #i EXEC sp_server_info
SELECT attribute_id, attribute_name, CASE WHEN attribute_id IN (2, 500) THEN 'version' ELSE attribute_value END AS attribute_value FROM #i ORDER BY attribute_id
SELECT COUNT(*) FROM #i WHERE attribute_id = 2 AND attribute_value LIKE 'Microsoft SQL Server 20__ - %' OR attribute_id = 500 AND attribute_value LIKE '[1-9]%'
GO
EXEC sp_server_info 1
GO
EXEC sp_server_info @attribute_id = 77
GO
