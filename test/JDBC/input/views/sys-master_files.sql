-- the sizes depend on the server
SELECT database_id, file_id, type, type_desc, data_space_id, name, RIGHT(physical_name, 4) AS extension, state, state_desc,
  CASE WHEN size > 0 THEN 1 ELSE 0 END AS has_size, max_size, growth, is_media_read_only, is_read_only, is_sparse, is_percent_growth
FROM sys.master_files WHERE database_id IN (1, 2) ORDER BY database_id, file_id
GO
