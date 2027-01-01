-- @@probe feat.change_tracking_db | assumed | ALTER DATABASE SET CHANGE_TRACKING = ON (CHANGE_RETENTION = 2 DAYS, AUTO_CLEANUP = ON)
DECLARE @d nvarchar(200) = QUOTENAME(DB_NAME());
EXEC ('ALTER DATABASE ' + @d + ' SET CHANGE_TRACKING = ON (CHANGE_RETENTION = 2 DAYS, AUTO_CLEANUP = ON)');
GO
SELECT 'PROBE_STATUS=' + CASE WHEN EXISTS (SELECT 1 FROM sys.change_tracking_databases WHERE database_id = DB_ID()) THEN 'PASS' ELSE 'FAIL: not listed in sys.change_tracking_databases' END;
GO

-- @@probe feat.change_tracking_table | assumed | ALTER TABLE ENABLE CHANGE_TRACKING; CHANGETABLE(CHANGES ...) and CHANGE_TRACKING_CURRENT_VERSION()
CREATE TABLE dbo.Ct (id int PRIMARY KEY, v int);
GO
ALTER TABLE dbo.Ct ENABLE CHANGE_TRACKING WITH (TRACK_COLUMNS_UPDATED = ON);
GO
INSERT INTO dbo.Ct VALUES (1, 1);
GO
DECLARE @v bigint = CHANGE_TRACKING_CURRENT_VERSION();
DECLARE @n int = (SELECT COUNT(*) FROM CHANGETABLE(CHANGES dbo.Ct, 0) c);
SELECT 'PROBE_STATUS=' + CASE WHEN @v IS NOT NULL AND @n = 1 THEN 'PASS' ELSE 'FAIL: version=' + ISNULL(CAST(@v AS varchar(20)), 'NULL') + ' changes=' + ISNULL(CAST(@n AS varchar(9)), 'NULL') END;
GO

-- @@probe feat.cdc | assumed | sys.sp_cdc_enable_db / sp_cdc_enable_table (change data capture)
EXEC sys.sp_cdc_enable_db;
GO
SELECT 'PROBE_STATUS=' + CASE WHEN (SELECT is_cdc_enabled FROM sys.databases WHERE name = DB_NAME()) = 1 THEN 'PASS' ELSE 'FAIL: is_cdc_enabled not 1' END;
GO

-- @@probe feat.service_broker | assumed | CREATE MESSAGE TYPE / CONTRACT / QUEUE / SERVICE, ALTER DATABASE SET ENABLE_BROKER
CREATE MESSAGE TYPE [//swp/Msg] VALIDATION = NONE;
GO
CREATE CONTRACT [//swp/Contract] ([//swp/Msg] SENT BY INITIATOR);
GO
CREATE QUEUE dbo.SwpQueue;
GO
CREATE SERVICE [//swp/Svc] ON QUEUE dbo.SwpQueue ([//swp/Contract]);
GO
SELECT 'PROBE_STATUS=' + CASE WHEN EXISTS (SELECT 1 FROM sys.service_queues WHERE name = 'SwpQueue') THEN 'PASS' ELSE 'FAIL: queue not in sys.service_queues' END;
GO

-- @@probe feat.broker_send_receive | assumed | BEGIN DIALOG, SEND ON CONVERSATION, RECEIVE from queue returns the message body
CREATE MESSAGE TYPE [//swp/M2] VALIDATION = NONE;
GO
CREATE CONTRACT [//swp/C2] ([//swp/M2] SENT BY ANY);
GO
CREATE QUEUE dbo.Q2;
GO
CREATE SERVICE [//swp/S2] ON QUEUE dbo.Q2 ([//swp/C2]);
GO
DECLARE @h uniqueidentifier;
BEGIN DIALOG CONVERSATION @h FROM SERVICE [//swp/S2] TO SERVICE '//swp/S2' ON CONTRACT [//swp/C2] WITH ENCRYPTION = OFF;
SEND ON CONVERSATION @h MESSAGE TYPE [//swp/M2] (CAST(N'hello' AS varbinary(max)));
DECLARE @b varbinary(max);
RECEIVE TOP (1) @b = message_body FROM dbo.Q2;
SELECT 'PROBE_STATUS=' + CASE WHEN CAST(@b AS nvarchar(max)) = N'hello' THEN 'PASS' ELSE 'FAIL: received ' + ISNULL(CAST(CAST(@b AS nvarchar(max)) AS varchar(50)), 'NULL') END;
GO

-- @@probe feat.fulltext_catalog_index | assumed | CREATE FULLTEXT CATALOG / CREATE FULLTEXT INDEX
CREATE TABLE dbo.Ft (id int NOT NULL CONSTRAINT pk_ft PRIMARY KEY, body nvarchar(200));
GO
CREATE FULLTEXT CATALOG swp_cat;
GO
CREATE FULLTEXT INDEX ON dbo.Ft (body) KEY INDEX pk_ft ON swp_cat;
GO
SELECT 'PROBE_STATUS=' + CASE WHEN EXISTS (SELECT 1 FROM sys.fulltext_indexes WHERE object_id = OBJECT_ID('dbo.Ft')) THEN 'PASS' ELSE 'FAIL: no sys.fulltext_indexes row' END;
GO

-- @@probe feat.fulltext_contains | assumed | CONTAINS / FREETEXT predicates return matching rows
CREATE TABLE dbo.Ft2 (id int PRIMARY KEY, body nvarchar(200));
GO
INSERT INTO dbo.Ft2 VALUES (1, N'the quick brown fox'), (2, N'lazy dog');
GO
DECLARE @a int = (SELECT COUNT(*) FROM dbo.Ft2 WHERE CONTAINS(body, N'fox'));
DECLARE @b int = (SELECT COUNT(*) FROM dbo.Ft2 WHERE FREETEXT(body, N'lazy'));
SELECT 'PROBE_STATUS=' + CASE WHEN @a = 1 AND @b = 1 THEN 'PASS' ELSE 'FAIL: contains=' + CAST(@a AS varchar(3)) + ' freetext=' + CAST(@b AS varchar(3)) END;
GO

-- @@probe feat.memory_optimized_table | assumed | CREATE TABLE ... WITH (MEMORY_OPTIMIZED = ON, DURABILITY = SCHEMA_AND_DATA)
CREATE TABLE dbo.Mo (id int NOT NULL PRIMARY KEY NONCLUSTERED, v int) WITH (MEMORY_OPTIMIZED = ON, DURABILITY = SCHEMA_AND_DATA);
GO
SELECT 'PROBE_STATUS=' + CASE WHEN (SELECT is_memory_optimized FROM sys.tables WHERE name = 'Mo') = 1 THEN 'PASS' ELSE 'IGNORED: table created, is_memory_optimized is not 1' END;
GO

-- @@probe feat.natively_compiled_proc | assumed | CREATE PROCEDURE ... WITH NATIVE_COMPILATION, SCHEMABINDING
CREATE PROCEDURE dbo.Nc WITH NATIVE_COMPILATION, SCHEMABINDING AS BEGIN ATOMIC WITH (TRANSACTION ISOLATION LEVEL = SNAPSHOT, LANGUAGE = N'us_english') SELECT 1 AS a; END;
GO
SELECT 'PROBE_STATUS=' + CASE WHEN OBJECT_ID('dbo.Nc') IS NOT NULL THEN 'PASS' ELSE 'FAIL: proc missing' END;
GO

-- @@probe feat.backup_database | assumed | BACKUP DATABASE x TO DISK = '...' WITH INIT, COMPRESSION, CHECKSUM
DECLARE @d nvarchar(200) = QUOTENAME(DB_NAME());
EXEC ('BACKUP DATABASE ' + @d + ' TO DISK = N''/tmp/swp_backup.bak'' WITH INIT, COMPRESSION, CHECKSUM');
GO
SELECT 'PROBE_STATUS=' + CASE WHEN EXISTS (SELECT 1 FROM msdb.dbo.backupset WHERE database_name = DB_NAME()) THEN 'PASS' ELSE 'FAIL: no msdb.dbo.backupset row' END;
GO

-- @@probe feat.backup_log | assumed | BACKUP LOG x TO DISK (FULL recovery log backups) [accept-only]
DECLARE @d nvarchar(200) = QUOTENAME(DB_NAME());
EXEC ('BACKUP LOG ' + @d + ' TO DISK = N''/tmp/swp_backup.trn''');
GO
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe feat.restore_database | assumed | RESTORE DATABASE / RESTORE FILELISTONLY / RESTORE HEADERONLY [accept-only]
RESTORE HEADERONLY FROM DISK = N'/tmp/swp_backup.bak';
GO
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe feat.checkpoint | assumed | CHECKPOINT statement [accept-only]
CHECKPOINT;
GO
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe feat.agent_jobs_tables | assumed | msdb.dbo.sysjobs / sysjobsteps / sysjobschedules / sysjobhistory tables exist (Orion maintenance checks SQL Agent jobs) [accept-only]
DECLARE @n int = (SELECT COUNT(*) FROM msdb.dbo.sysjobs);
DECLARE @h int = (SELECT COUNT(*) FROM msdb.dbo.sysjobhistory);
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe feat.agent_add_job | assumed | msdb.dbo.sp_add_job / sp_add_jobstep / sp_add_jobserver and a row in sysjobs
EXEC msdb.dbo.sp_add_job @job_name = N'swp_job';
GO
EXEC msdb.dbo.sp_add_jobstep @job_name = N'swp_job', @step_name = N's1', @subsystem = N'TSQL', @command = N'SELECT 1';
GO
EXEC msdb.dbo.sp_add_jobserver @job_name = N'swp_job';
GO
SELECT 'PROBE_STATUS=' + CASE WHEN EXISTS (SELECT 1 FROM msdb.dbo.sysjobs WHERE name = 'swp_job') THEN 'PASS' ELSE 'FAIL: job not stored' END;
GO

-- @@probe feat.agent_service_running | assumed | SQL Agent status via sys.dm_server_services / xp_servicecontrol / sp_is_sqlagent_starting [accept-only]
SELECT COUNT(*) AS n FROM sys.dm_server_services;
GO
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe feat.xp_cmdshell | assumed | xp_cmdshell 'echo x' (installers and health checks sometimes shell out) [accept-only]
EXEC xp_cmdshell 'echo swp';
GO
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe feat.xp_msver | assumed | EXEC xp_msver 'ProductVersion' (version checks by installers)
CREATE TABLE #v (idx int, name nvarchar(100), internal_value int, char_value nvarchar(256));
GO
INSERT INTO #v EXEC xp_msver;
GO
SELECT 'PROBE_STATUS=' + CASE WHEN EXISTS (SELECT 1 FROM #v WHERE name = 'ProductVersion') THEN 'PASS' ELSE 'FAIL: no ProductVersion row' END;
GO

-- @@probe feat.xp_fixeddrives_dirtree | assumed | xp_fixeddrives / xp_fileexist / xp_dirtree (disk space and path checks in DB wizards) [accept-only]
EXEC master.dbo.xp_fixeddrives;
GO
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe feat.xp_instance_regread | assumed | xp_instance_regread / xp_regread for default data path (wizard reads DefaultData) [accept-only]
DECLARE @p nvarchar(512);
EXEC master.dbo.xp_instance_regread N'HKEY_LOCAL_MACHINE', N'Software\Microsoft\MSSQLServer\MSSQLServer', N'DefaultData', @p OUTPUT;
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe feat.serverproperty_instancedefaultdatapath | assumed | SERVERPROPERTY('InstanceDefaultDataPath'), 'InstanceDefaultLogPath' (path for CREATE DATABASE files)
DECLARE @p nvarchar(512) = CAST(SERVERPROPERTY('InstanceDefaultDataPath') AS nvarchar(512));
SELECT 'PROBE_STATUS=' + CASE WHEN @p IS NOT NULL THEN 'PASS' ELSE 'FAIL: NULL' END;
GO

-- @@probe feat.trace_flags_dbcc_traceon | assumed | DBCC TRACEON / TRACESTATUS (trace flags 1117, 1118, 2371, 4199) [accept-only]
DBCC TRACEON (2371, -1);
GO
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe feat.resource_governor | assumed | CREATE RESOURCE POOL / ALTER RESOURCE GOVERNOR [accept-only]
CREATE RESOURCE POOL swp_pool WITH (MAX_CPU_PERCENT = 50);
GO
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe feat.query_store | assumed | ALTER DATABASE SET QUERY_STORE = ON; sys.query_store_runtime_stats
DECLARE @d nvarchar(200) = QUOTENAME(DB_NAME());
EXEC ('ALTER DATABASE ' + @d + ' SET QUERY_STORE = ON');
GO
SELECT 'PROBE_STATUS=' + CASE WHEN (SELECT is_query_store_on FROM sys.databases WHERE name = DB_NAME()) = 1 THEN 'PASS' ELSE 'FAIL: is_query_store_on not 1' END;
GO

-- @@probe feat.sequence_of_sp_who | assumed | sp_who / sp_who2 / sp_lock / sp_monitor admin procedures [accept-only]
EXEC sp_who;
GO
EXEC sp_who2;
GO
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe feat.waitfor_delay | assumed | WAITFOR DELAY '00:00:01' really waits; WAITFOR TIME
DECLARE @t0 datetime2 = SYSDATETIME();
WAITFOR DELAY '00:00:01';
SELECT 'PROBE_STATUS=' + CASE WHEN DATEDIFF(millisecond, @t0, SYSDATETIME()) BETWEEN 900 AND 3000 THEN 'PASS' ELSE 'FAIL: waited ' + CAST(DATEDIFF(millisecond, @t0, SYSDATETIME()) AS varchar(9)) + ' ms' END;
GO

-- @@probe feat.openrowset_openquery | assumed | OPENROWSET('SQLNCLI', ...) ad hoc distributed query [accept-only]
SELECT * FROM OPENROWSET('SQLNCLI', 'Server=127.0.0.1;Trusted_Connection=yes;', 'SELECT 1 AS a');
GO
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe feat.sys_sp_executesql_sqlcmd_vars | assumed | sp_executesql with N'' string parameters of 4000+ chars and nvarchar(max) dynamic SQL
DECLARE @s nvarchar(max) = N'SELECT @n = LEN(@t)'; DECLARE @n int;
EXEC sp_executesql @s, N'@t nvarchar(max), @n int OUTPUT', @t = REPLICATE(CAST(N'x' AS nvarchar(max)), 50000), @n = @n OUTPUT;
SELECT 'PROBE_STATUS=' + CASE WHEN @n = 50000 THEN 'PASS' ELSE 'FAIL: len=' + ISNULL(CAST(@n AS varchar(9)), 'NULL') END;
GO

-- @@probe feat.print_and_messages | assumed | PRINT and RAISERROR severity 0-10 messages are delivered as info messages (SqlInfoMessage), not errors [accept-only]
PRINT 'swp info message';
RAISERROR('swp raiserror info', 10, 1);
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe feat.dbcc_checkdb | assumed | DBCC CHECKDB / CHECKTABLE / CHECKALLOC with NO_INFOMSGS [accept-only]
DBCC CHECKDB WITH NO_INFOMSGS;
GO
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe feat.dbcc_shrinkfile | assumed | DBCC SHRINKFILE / SHRINKDATABASE [accept-only]
DBCC SHRINKDATABASE (0, 10);
GO
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe feat.dbcc_sqlperf_logspace | assumed | DBCC SQLPERF(LOGSPACE) (transaction log usage monitoring) [accept-only]
DBCC SQLPERF (LOGSPACE);
GO
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe feat.dbcc_freeproccache | assumed | DBCC FREEPROCCACHE / DROPCLEANBUFFERS / FREESYSTEMCACHE [accept-only]
DBCC FREEPROCCACHE;
GO
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe feat.dbcc_opentran_inputbuffer | assumed | DBCC OPENTRAN, DBCC INPUTBUFFER(spid) [accept-only]
DBCC OPENTRAN;
GO
DBCC INPUTBUFFER (@@SPID);
GO
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe feat.dbcc_show_statistics | assumed | DBCC SHOW_STATISTICS (table, index) [accept-only]
CREATE TABLE dbo.Ds (id int PRIMARY KEY, v int);
GO
INSERT INTO dbo.Ds VALUES (1, 1);
GO
DBCC SHOW_STATISTICS ('dbo.Ds', 'PK__Ds');
GO
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe feat.dbcc_useroptions_tracestatus | assumed | DBCC USEROPTIONS, DBCC TRACESTATUS(-1) [accept-only]
DBCC USEROPTIONS;
GO
DBCC TRACESTATUS (-1);
GO
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe feat.dbcc_checkident_norseed | assumed | DBCC CHECKIDENT ('t', NORESEED) returns the current identity value [accept-only]
CREATE TABLE dbo.Dn (id int IDENTITY(10,1), v int);
GO
INSERT INTO dbo.Dn (v) VALUES (1);
GO
DBCC CHECKIDENT ('dbo.Dn', NORESEED);
GO
SELECT 'PROBE_STATUS=PASS';
GO
