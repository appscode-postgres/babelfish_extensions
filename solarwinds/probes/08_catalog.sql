-- @@probe cat.serverproperty_version | documented | SERVERPROPERTY('ProductMajorVersion') >= 14 (SolarWinds supports SQL Server 2017+) and ProductVersion format
DECLARE @maj int = TRY_CAST(SERVERPROPERTY('ProductMajorVersion') AS int);
DECLARE @pv nvarchar(50) = CAST(SERVERPROPERTY('ProductVersion') AS nvarchar(50));
SELECT 'PROBE_STATUS=' + CASE WHEN @maj >= 14 THEN 'PASS' ELSE 'FAIL: ProductMajorVersion=' + ISNULL(CAST(@maj AS varchar(9)), 'NULL') + ' ProductVersion=' + ISNULL(@pv, 'NULL') + ' (needs >= 14 for SQL Server 2017 or later)' END;
GO

-- @@probe cat.version_string | documented | @@VERSION starts with 'Microsoft SQL Server 20xx' (installers parse it)
DECLARE @v nvarchar(max) = @@VERSION;
SELECT 'PROBE_STATUS=' + CASE WHEN @v LIKE 'Microsoft SQL Server 20%' THEN 'PASS' ELSE 'FAIL: @@VERSION starts "' + LEFT(@v, 60) + '"' END;
GO

-- @@probe cat.serverproperty_edition | documented | SERVERPROPERTY Edition / EngineEdition (Standard/Enterprise gate for columnstore and partitioning features)
DECLARE @e nvarchar(100) = CAST(SERVERPROPERTY('Edition') AS nvarchar(100)); DECLARE @ee int = CAST(SERVERPROPERTY('EngineEdition') AS int);
SELECT 'PROBE_STATUS=' + CASE WHEN @e LIKE '%Enterprise%' OR @e LIKE '%Standard%' OR @e LIKE '%Developer%' THEN 'PASS' ELSE 'FAIL: Edition=' + ISNULL(@e, 'NULL') + ' EngineEdition=' + ISNULL(CAST(@ee AS varchar(3)), 'NULL') END;
GO

-- @@probe cat.serverproperty_misc | assumed | ServerName, MachineName, InstanceName, IsClustered, IsIntegratedSecurityOnly, IsFullTextInstalled, ProductLevel, IsHadrEnabled
DECLARE @n int = 0;
IF SERVERPROPERTY('ServerName') IS NULL SET @n += 1;
IF SERVERPROPERTY('MachineName') IS NULL SET @n += 1;
IF SERVERPROPERTY('IsClustered') IS NULL SET @n += 1;
IF SERVERPROPERTY('IsIntegratedSecurityOnly') IS NULL SET @n += 1;
IF SERVERPROPERTY('ProductLevel') IS NULL SET @n += 1;
IF SERVERPROPERTY('IsHadrEnabled') IS NULL SET @n += 1;
SELECT 'PROBE_STATUS=' + CASE WHEN @n = 0 THEN 'PASS' ELSE 'FAIL: ' + CAST(@n AS varchar(3)) + ' of 6 properties are NULL' END;
GO

-- @@probe cat.sys_databases_columns | documented | sys.databases columns: recovery_model_desc, collation_name, state_desc, compatibility_level, is_read_committed_snapshot_on, snapshot_isolation_state, is_broker_enabled, page_verify_option_desc [accept-only]
SELECT TOP 1 recovery_model_desc, collation_name, state_desc, compatibility_level, is_read_committed_snapshot_on, snapshot_isolation_state, is_broker_enabled, page_verify_option_desc, is_auto_update_stats_async_on, create_date FROM sys.databases;
GO
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe cat.sys_master_files | documented | sys.master_files / sys.database_files return one data and one log file per database with sizes
DECLARE @a int = (SELECT COUNT(*) FROM sys.master_files WHERE database_id = DB_ID());
DECLARE @b int = (SELECT COUNT(*) FROM sys.database_files);
SELECT 'PROBE_STATUS=' + CASE WHEN @a >= 2 AND @b >= 2 THEN 'PASS' ELSE 'FAIL: sys.master_files rows=' + CAST(@a AS varchar(9)) + ' sys.database_files rows=' + CAST(@b AS varchar(9)) + ' (expected a data and a log file)' END;
GO

-- @@probe cat.dm_db_partition_stats | documented | sys.dm_db_partition_stats row_count for a table matches COUNT(*)
CREATE TABLE dbo.Dp (id int PRIMARY KEY, v int);
GO
INSERT INTO dbo.Dp VALUES (1, 1), (2, 2), (3, 3);
GO
DECLARE @r bigint = (SELECT SUM(row_count) FROM sys.dm_db_partition_stats WHERE object_id = OBJECT_ID('dbo.Dp') AND index_id IN (0, 1));
SELECT 'PROBE_STATUS=' + CASE WHEN @r = 3 THEN 'PASS' ELSE 'FAIL: row_count=' + ISNULL(CAST(@r AS varchar(20)), 'NULL') + ' (expected 3)' END;
GO

-- @@probe cat.dm_db_partition_stats_pages | assumed | used_page_count / reserved_page_count non-zero (size reporting, "database size" pages)
CREATE TABLE dbo.Dq (id int PRIMARY KEY, v char(200));
GO
INSERT INTO dbo.Dq SELECT TOP (500) ROW_NUMBER() OVER (ORDER BY (SELECT NULL)), 'x' FROM sys.objects a CROSS JOIN sys.objects b;
GO
DECLARE @p bigint = (SELECT SUM(used_page_count) FROM sys.dm_db_partition_stats WHERE object_id = OBJECT_ID('dbo.Dq'));
SELECT 'PROBE_STATUS=' + CASE WHEN @p > 0 THEN 'PASS' ELSE 'FAIL: used_page_count=' + ISNULL(CAST(@p AS varchar(20)), 'NULL') END;
GO

-- @@probe cat.dm_exec_sessions | documented | sys.dm_exec_sessions lists the current session (session_id = @@SPID, login_name, host_name, program_name)
DECLARE @l nvarchar(128) = (SELECT login_name FROM sys.dm_exec_sessions WHERE session_id = @@SPID);
SELECT 'PROBE_STATUS=' + CASE WHEN @l IS NOT NULL THEN 'PASS' ELSE 'FAIL: current session not listed' END;
GO

-- @@probe cat.dm_exec_requests | documented | sys.dm_exec_requests shows the running request with sql_handle / status
DECLARE @s nvarchar(30) = (SELECT status FROM sys.dm_exec_requests WHERE session_id = @@SPID);
SELECT 'PROBE_STATUS=' + CASE WHEN @s IS NOT NULL THEN 'PASS' ELSE 'FAIL: own request not listed' END;
GO

-- @@probe cat.dm_exec_sql_text | assumed | sys.dm_exec_sql_text(sql_handle) CROSS APPLY from dm_exec_requests
DECLARE @t nvarchar(max) = (SELECT t.text FROM sys.dm_exec_requests r CROSS APPLY sys.dm_exec_sql_text(r.sql_handle) t WHERE r.session_id = @@SPID);
SELECT 'PROBE_STATUS=' + CASE WHEN @t IS NOT NULL THEN 'PASS' ELSE 'FAIL: no SQL text' END;
GO

-- @@probe cat.dm_exec_connections | assumed | sys.dm_exec_connections with encrypt_option, client_net_address, net_transport
DECLARE @n int = (SELECT COUNT(*) FROM sys.dm_exec_connections WHERE session_id = @@SPID);
SELECT 'PROBE_STATUS=' + CASE WHEN @n = 1 THEN 'PASS' ELSE 'FAIL: rows for own session=' + CAST(@n AS varchar(3)) END;
GO

-- @@probe cat.dm_exec_query_stats | assumed | sys.dm_exec_query_stats / dm_exec_cached_plans (top-N query monitoring) [accept-only]
DECLARE @n int = (SELECT COUNT(*) FROM sys.dm_exec_query_stats);
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe cat.dm_os_sys_info | documented | sys.dm_os_sys_info cpu_count, physical_memory_kb, sqlserver_start_time
DECLARE @c int = (SELECT cpu_count FROM sys.dm_os_sys_info); DECLARE @m bigint = (SELECT physical_memory_kb FROM sys.dm_os_sys_info);
SELECT 'PROBE_STATUS=' + CASE WHEN @c > 0 AND @m > 0 THEN 'PASS' ELSE 'FAIL: cpu_count=' + ISNULL(CAST(@c AS varchar(9)), 'NULL') + ' physical_memory_kb=' + ISNULL(CAST(@m AS varchar(20)), 'NULL') END;
GO

-- @@probe cat.dm_os_wait_stats | documented | sys.dm_os_wait_stats rows (wait_type, waiting_tasks_count, wait_time_ms)
DECLARE @n int = (SELECT COUNT(*) FROM sys.dm_os_wait_stats);
SELECT 'PROBE_STATUS=' + CASE WHEN @n > 0 THEN 'PASS' ELSE 'FAIL: empty' END;
GO

-- @@probe cat.dm_os_performance_counters | documented | sys.dm_os_performance_counters (Batch Requests/sec, Page life expectancy)
DECLARE @n int = (SELECT COUNT(*) FROM sys.dm_os_performance_counters);
SELECT 'PROBE_STATUS=' + CASE WHEN @n > 0 THEN 'PASS' ELSE 'FAIL: empty' END;
GO

-- @@probe cat.dm_os_sys_memory | documented | sys.dm_os_sys_memory total_physical_memory_kb / available_physical_memory_kb
DECLARE @t bigint = (SELECT total_physical_memory_kb FROM sys.dm_os_sys_memory);
SELECT 'PROBE_STATUS=' + CASE WHEN @t > 0 THEN 'PASS' ELSE 'FAIL: NULL or 0' END;
GO

-- @@probe cat.dm_os_process_memory | documented | sys.dm_os_process_memory physical_memory_in_use_kb
DECLARE @t bigint = (SELECT physical_memory_in_use_kb FROM sys.dm_os_process_memory);
SELECT 'PROBE_STATUS=' + CASE WHEN @t > 0 THEN 'PASS' ELSE 'FAIL: NULL or 0' END;
GO

-- @@probe cat.dm_os_schedulers | documented | sys.dm_os_schedulers rows with status VISIBLE ONLINE
DECLARE @n int = (SELECT COUNT(*) FROM sys.dm_os_schedulers WHERE status = 'VISIBLE ONLINE');
SELECT 'PROBE_STATUS=' + CASE WHEN @n > 0 THEN 'PASS' ELSE 'FAIL: no VISIBLE ONLINE scheduler' END;
GO

-- @@probe cat.dm_db_index_physical_stats | assumed | sys.dm_db_index_physical_stats(db_id, object_id, NULL, NULL, 'LIMITED') avg_fragmentation_in_percent (index maintenance jobs)
CREATE TABLE dbo.Dx2 (id int PRIMARY KEY, v int);
GO
DECLARE @n int = (SELECT COUNT(*) FROM sys.dm_db_index_physical_stats(DB_ID(), OBJECT_ID('dbo.Dx2'), NULL, NULL, 'LIMITED'));
SELECT 'PROBE_STATUS=' + CASE WHEN @n >= 1 THEN 'PASS' ELSE 'FAIL: returned ' + CAST(@n AS varchar(3)) + ' rows' END;
GO

-- @@probe cat.dm_db_index_usage_missing | assumed | sys.dm_db_index_usage_stats, sys.dm_db_missing_index_details [accept-only]
DECLARE @a int = (SELECT COUNT(*) FROM sys.dm_db_index_usage_stats);
DECLARE @b int = (SELECT COUNT(*) FROM sys.dm_db_missing_index_details);
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe cat.dm_tran_locks | assumed | sys.dm_tran_locks shows locks held by an open transaction (blocking analysis)
CREATE TABLE dbo.Lk (id int PRIMARY KEY);
GO
BEGIN TRAN; INSERT INTO dbo.Lk VALUES (1);
DECLARE @n int = (SELECT COUNT(*) FROM sys.dm_tran_locks WHERE request_session_id = @@SPID);
ROLLBACK;
SELECT 'PROBE_STATUS=' + CASE WHEN @n > 0 THEN 'PASS' ELSE 'FAIL: no lock rows for own open transaction' END;
GO

-- @@probe cat.dm_io_virtual_file_stats | assumed | sys.dm_io_virtual_file_stats(NULL, NULL) io_stall (disk latency monitoring)
DECLARE @n int = (SELECT COUNT(*) FROM sys.dm_io_virtual_file_stats(NULL, NULL));
SELECT 'PROBE_STATUS=' + CASE WHEN @n > 0 THEN 'PASS' ELSE 'FAIL: empty' END;
GO

-- @@probe cat.dm_tran_active_transactions | assumed | sys.dm_tran_active_transactions / dm_tran_session_transactions / dm_tran_database_transactions [accept-only]
DECLARE @n int = (SELECT COUNT(*) FROM sys.dm_tran_active_transactions);
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe cat.dm_exec_plan_attributes | assumed | sys.dm_exec_query_plan / dm_exec_text_query_plan / dm_exec_plan_attributes [accept-only]
DECLARE @n int = (SELECT COUNT(*) FROM sys.dm_exec_cached_plans);
SELECT TOP 1 * FROM sys.dm_exec_cached_plans CROSS APPLY sys.dm_exec_query_plan(plan_handle);
GO
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe cat.dm_server_registry_services | assumed | sys.dm_server_registry / sys.dm_server_services (SQL service account, startup type) [accept-only]
SELECT * FROM sys.dm_server_services;
GO
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe cat.dm_hadr_ag | assumed | sys.availability_groups / sys.dm_hadr_availability_replica_states (HA detection; 0 rows is the expected answer) [accept-only]
DECLARE @n int = (SELECT COUNT(*) FROM sys.availability_groups);
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe cat.sys_objects_family | documented | sys.tables, sys.columns, sys.indexes (index_id > 0), sys.key_constraints, sys.default_constraints, sys.check_constraints row counts for one table
CREATE TABLE dbo.Cm (id int PRIMARY KEY, v varchar(5) DEFAULT 'x' CHECK (v <> ''));
GO
DECLARE @t int = (SELECT COUNT(*) FROM sys.tables WHERE name = 'Cm');
DECLARE @c int = (SELECT COUNT(*) FROM sys.columns WHERE object_id = OBJECT_ID('dbo.Cm'));
DECLARE @i int = (SELECT COUNT(*) FROM sys.indexes WHERE object_id = OBJECT_ID('dbo.Cm') AND index_id > 0);
DECLARE @k int = (SELECT COUNT(*) FROM sys.key_constraints WHERE parent_object_id = OBJECT_ID('dbo.Cm'));
DECLARE @d int = (SELECT COUNT(*) FROM sys.default_constraints WHERE parent_object_id = OBJECT_ID('dbo.Cm'));
DECLARE @x int = (SELECT COUNT(*) FROM sys.check_constraints WHERE parent_object_id = OBJECT_ID('dbo.Cm'));
SELECT 'PROBE_STATUS=' + CASE WHEN @t = 1 AND @c = 2 AND @i = 1 AND @k = 1 AND @d = 1 AND @x = 1 THEN 'PASS' ELSE 'FAIL: tables=' + CAST(@t AS varchar(3)) + ' columns=' + CAST(@c AS varchar(3)) + ' indexes=' + CAST(@i AS varchar(3)) + ' key_constraints=' + CAST(@k AS varchar(3)) + ' defaults=' + CAST(@d AS varchar(3)) + ' checks=' + CAST(@x AS varchar(3)) END;
GO

-- @@probe cat.sys_sql_modules_definition | assumed | sys.sql_modules.definition and OBJECT_DEFINITION return the original CREATE text
CREATE PROCEDURE dbo.Sm AS SELECT 1 AS a;
GO
DECLARE @d nvarchar(max) = OBJECT_DEFINITION(OBJECT_ID('dbo.Sm'));
DECLARE @e nvarchar(max) = (SELECT definition FROM sys.sql_modules WHERE object_id = OBJECT_ID('dbo.Sm'));
SELECT 'PROBE_STATUS=' + CASE WHEN @d LIKE '%SELECT 1 AS a%' AND @e LIKE '%CREATE PROCEDURE%' THEN 'PASS' ELSE 'FAIL: OBJECT_DEFINITION=' + ISNULL(LEFT(@d, 60), 'NULL') + ' sql_modules=' + ISNULL(LEFT(@e, 60), 'NULL') END;
GO

-- @@probe cat.information_schema | documented | INFORMATION_SCHEMA.TABLES / COLUMNS / ROUTINES / TABLE_CONSTRAINTS / KEY_COLUMN_USAGE
CREATE TABLE dbo.Is1 (id int PRIMARY KEY, v varchar(5) NOT NULL);
GO
DECLARE @a int = (SELECT COUNT(*) FROM INFORMATION_SCHEMA.TABLES WHERE TABLE_NAME = 'Is1');
DECLARE @b int = (SELECT COUNT(*) FROM INFORMATION_SCHEMA.COLUMNS WHERE TABLE_NAME = 'Is1');
DECLARE @c int = (SELECT COUNT(*) FROM INFORMATION_SCHEMA.KEY_COLUMN_USAGE WHERE TABLE_NAME = 'Is1');
DECLARE @d int = (SELECT COUNT(*) FROM INFORMATION_SCHEMA.ROUTINES);
SELECT 'PROBE_STATUS=' + CASE WHEN @a = 1 AND @b = 2 AND @c = 1 THEN 'PASS' ELSE 'FAIL: tables=' + CAST(@a AS varchar(3)) + ' columns=' + CAST(@b AS varchar(3)) + ' key_usage=' + CAST(@c AS varchar(3)) END;
GO

-- @@probe cat.sys_sysobjects_legacy | assumed | legacy sysobjects / syscolumns / sysindexes / sysusers compatibility views [accept-only]
DECLARE @a int = (SELECT COUNT(*) FROM sys.sysobjects);
DECLARE @b int = (SELECT COUNT(*) FROM sys.syscolumns);
DECLARE @c int = (SELECT COUNT(*) FROM sys.sysindexes);
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe cat.function_object_id | documented | OBJECT_ID, OBJECTPROPERTY, COLUMNPROPERTY, COL_LENGTH, OBJECT_NAME, SCHEMA_NAME, INDEXPROPERTY, TYPEPROPERTY
CREATE TABLE dbo.Of2 (id int IDENTITY PRIMARY KEY, v varchar(20) NOT NULL);
GO
DECLARE @a int = OBJECTPROPERTY(OBJECT_ID('dbo.Of2'), 'IsUserTable');
DECLARE @b int = COLUMNPROPERTY(OBJECT_ID('dbo.Of2'), 'id', 'IsIdentity');
DECLARE @c int = COL_LENGTH('dbo.Of2', 'v');
DECLARE @d nvarchar(128) = OBJECT_NAME(OBJECT_ID('dbo.Of2'));
DECLARE @e nvarchar(128) = SCHEMA_NAME(SCHEMA_ID('dbo'));
DECLARE @f int = COLUMNPROPERTY(OBJECT_ID('dbo.Of2'), 'v', 'AllowsNull');
SELECT 'PROBE_STATUS=' + CASE WHEN @a = 1 AND @b = 1 AND @c = 20 AND @d = 'Of2' AND @e = 'dbo' AND @f = 0 THEN 'PASS' ELSE 'FAIL: IsUserTable=' + ISNULL(CAST(@a AS varchar(3)), 'NULL') + ' IsIdentity=' + ISNULL(CAST(@b AS varchar(3)), 'NULL') + ' COL_LENGTH=' + ISNULL(CAST(@c AS varchar(9)), 'NULL') + ' AllowsNull=' + ISNULL(CAST(@f AS varchar(3)), 'NULL') END;
GO

-- @@probe cat.session_context_functions | documented | HOST_NAME, APP_NAME, ORIGINAL_LOGIN, SUSER_SNAME, USER_NAME, CONTEXT_INFO, SESSION_CONTEXT, @@SPID, @@SERVERNAME, @@SERVICENAME, @@LANGUAGE, @@MAX_CONNECTIONS
SET CONTEXT_INFO 0x0102;
EXEC sp_set_session_context @key = N'k', @value = N'v';
DECLARE @sc nvarchar(10) = CAST(SESSION_CONTEXT(N'k') AS nvarchar(10));
DECLARE @ci varbinary(128) = CONTEXT_INFO();
SELECT 'PROBE_STATUS=' + CASE WHEN @@SPID > 0 AND @@SERVERNAME IS NOT NULL AND ORIGINAL_LOGIN() IS NOT NULL AND APP_NAME() IS NOT NULL AND @sc = 'v' AND SUBSTRING(@ci, 1, 2) = 0x0102 AND @@MAX_CONNECTIONS > 0 THEN 'PASS'
  ELSE 'FAIL: SPID=' + CAST(@@SPID AS varchar(9)) + ' SERVERNAME=' + ISNULL(@@SERVERNAME, 'NULL') + ' SESSION_CONTEXT=' + ISNULL(@sc, 'NULL') + ' CONTEXT_INFO=' + ISNULL(CONVERT(varchar(20), @ci, 1), 'NULL') END;
GO

-- @@probe cat.sp_databases_helpdb | assumed | sp_databases, sp_helpdb, sp_helpdb 'name' (database pickers in installers) [accept-only]
EXEC sp_databases;
GO
EXEC sp_helpdb;
GO
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe cat.sp_server_info_linked | assumed | sp_server_info, sp_linkedservers, sp_helpserver (driver metadata) [accept-only]
EXEC sp_server_info;
GO
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe cat.sp_who_sp_lock | assumed | sp_lock lists locks [accept-only]
EXEC sp_lock;
GO
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe cat.sp_executesql_sysprocs_sproc_columns | assumed | sp_sproc_columns, sp_stored_procedures, sp_pkeys, sp_fkeys, sp_statistics (ODBC catalog functions SqlClient.GetSchema uses) [accept-only]
CREATE TABLE dbo.Ck (id int PRIMARY KEY, v int);
GO
EXEC sp_pkeys @table_name = 'Ck';
GO
EXEC sp_fkeys @pktable_name = 'Ck';
GO
EXEC sp_statistics @table_name = 'Ck';
GO
EXEC sp_stored_procedures;
GO
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe cat.master_sysdatabases_syslogins | assumed | master.dbo.sysdatabases / master.dbo.syslogins / sys.syslogins legacy views [accept-only]
DECLARE @a int = (SELECT COUNT(*) FROM master.dbo.sysdatabases);
DECLARE @b int = (SELECT COUNT(*) FROM sys.syslogins);
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe cat.fn_helpcollations | assumed | sys.fn_helpcollations() and COLLATIONPROPERTY('SQL_Latin1_General_CP1_CI_AS', 'CodePage')
DECLARE @n int = (SELECT COUNT(*) FROM sys.fn_helpcollations() WHERE name = 'SQL_Latin1_General_CP1_CI_AS');
DECLARE @cp int = CAST(COLLATIONPROPERTY('SQL_Latin1_General_CP1_CI_AS', 'CodePage') AS int);
SELECT 'PROBE_STATUS=' + CASE WHEN @n = 1 AND @cp = 1252 THEN 'PASS' ELSE 'FAIL: fn_helpcollations rows=' + CAST(@n AS varchar(3)) + ' CodePage=' + ISNULL(CAST(@cp AS varchar(9)), 'NULL') END;
GO

-- @@probe cat.sys_time_zone_info | assumed | sys.time_zone_info (Windows zone names for AT TIME ZONE)
DECLARE @n int = (SELECT COUNT(*) FROM sys.time_zone_info WHERE name = 'Pacific Standard Time');
SELECT 'PROBE_STATUS=' + CASE WHEN @n = 1 THEN 'PASS' ELSE 'FAIL: rows=' + CAST(@n AS varchar(3)) END;
GO

-- @@probe cat.pk_is_clustered_in_catalog | assumed | a default PRIMARY KEY shows as CLUSTERED in sys.indexes and there is no extra HEAP row (index_id 0)
CREATE TABLE dbo.Pc2 (id int PRIMARY KEY, v int);
GO
DECLARE @t nvarchar(60) = (SELECT type_desc FROM sys.indexes WHERE object_id = OBJECT_ID('dbo.Pc2') AND is_primary_key = 1);
DECLARE @h int = (SELECT COUNT(*) FROM sys.indexes WHERE object_id = OBJECT_ID('dbo.Pc2') AND type = 0);
SELECT 'PROBE_STATUS=' + CASE WHEN @t = 'CLUSTERED' AND @h = 0 THEN 'PASS' ELSE 'FAIL: PK type_desc=' + ISNULL(@t, 'NULL') + ' heap rows=' + CAST(@h AS varchar(3)) END;
GO
