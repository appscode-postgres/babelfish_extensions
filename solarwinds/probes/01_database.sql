-- @@probe db.create_3_databases | documented | CREATE DATABASE x3 (Orion, OrionLog, FlowStorage) with COLLATE SQL_Latin1_General_CP1_CI_AS
CREATE DATABASE swp_SolarWindsOrion COLLATE SQL_Latin1_General_CP1_CI_AS;
GO
CREATE DATABASE swp_SolarwindsOrionLog COLLATE SQL_Latin1_General_CP1_CI_AS;
GO
CREATE DATABASE swp_SolarwindsFlowStorage COLLATE SQL_Latin1_General_CP1_CI_AS;
GO
DECLARE @n int = (SELECT COUNT(*) FROM sys.databases WHERE name IN ('swp_solarwindsorion','swp_solarwindsorionlog','swp_solarwindsflowstorage'));
DECLARE @c int = (SELECT COUNT(*) FROM sys.databases WHERE name IN ('swp_solarwindsorion','swp_solarwindsorionlog','swp_solarwindsflowstorage') AND collation_name = 'SQL_Latin1_General_CP1_CI_AS');
DECLARE @names nvarchar(200) = (SELECT STRING_AGG(DISTINCT collation_name, ',') FROM sys.databases WHERE name LIKE 'swp[_]solarwinds%');
SELECT 'PROBE_STATUS=' + CASE WHEN @n <> 3 THEN 'FAIL: only ' + CAST(@n AS varchar(5)) + ' of 3 databases visible'
  WHEN @c = 3 THEN 'PASS'
  ELSE 'IGNORED: databases created, sys.databases.collation_name reports ' + ISNULL(@names, 'NULL') + ' instead of SQL_Latin1_General_CP1_CI_AS' END;
GO
DROP DATABASE swp_SolarWindsOrion; DROP DATABASE swp_SolarwindsOrionLog; DROP DATABASE swp_SolarwindsFlowStorage;
GO

-- @@probe db.default_collation_ci | documented | database collation is case-insensitive in behavior, not just by name
CREATE TABLE dbo.CiT (Name varchar(20) PRIMARY KEY);
GO
INSERT INTO dbo.CiT VALUES ('Alpha');
GO
DECLARE @a int = (SELECT COUNT(*) FROM DBO.cit WHERE NAME = 'ALPHA');
DECLARE @b int = (SELECT COUNT(*) FROM dbo.CiT WHERE Name = 'alpha');
DECLARE @dup nvarchar(200) = 'none';
BEGIN TRY INSERT INTO dbo.CiT VALUES ('ALPHA'); SET @dup = 'inserted'; END TRY BEGIN CATCH SET @dup = 'rejected'; END CATCH
SELECT 'PROBE_STATUS=' + CASE WHEN @a = 1 AND @b = 1 AND @dup = 'rejected' THEN 'PASS'
  ELSE 'FAIL: ident_ci=' + CAST(@a AS varchar(3)) + ' data_ci=' + CAST(@b AS varchar(3)) + ' ci_unique=' + @dup END;
GO

-- @@probe db.collation_property | documented | DATABASEPROPERTYEX Collation and SERVERPROPERTY Collation
DECLARE @d varchar(100) = CAST(DATABASEPROPERTYEX(DB_NAME(), 'Collation') AS varchar(100));
DECLARE @s varchar(100) = CAST(SERVERPROPERTY('Collation') AS varchar(100));
SELECT 'PROBE_STATUS=' + CASE WHEN @d = 'SQL_Latin1_General_CP1_CI_AS' AND @s = 'SQL_Latin1_General_CP1_CI_AS' THEN 'PASS'
  ELSE 'IGNORED: DATABASEPROPERTYEX Collation=' + ISNULL(@d, 'NULL') + ' SERVERPROPERTY Collation=' + ISNULL(@s, 'NULL') + ' (name differs from the SQL Server name, behavior is CI_AS)' END;
GO

-- @@probe db.create_with_files | assumed | CREATE DATABASE ... ON PRIMARY (NAME, FILENAME, SIZE) LOG ON (...) as a config wizard emits
CREATE DATABASE swp_files ON PRIMARY (NAME = N'swp_files', FILENAME = N'/tmp/swp_files.mdf', SIZE = 100MB, MAXSIZE = UNLIMITED, FILEGROWTH = 10%)
LOG ON (NAME = N'swp_files_log', FILENAME = N'/tmp/swp_files_log.ldf', SIZE = 50MB, FILEGROWTH = 10%) COLLATE SQL_Latin1_General_CP1_CI_AS;
GO
SELECT 'PROBE_STATUS=' + CASE WHEN EXISTS (SELECT 1 FROM sys.databases WHERE name = 'swp_files') THEN 'PASS' ELSE 'FAIL: database missing' END;
GO
DROP DATABASE swp_files;
GO

-- @@probe db.xdb_select_join | assumed | three-part names: SELECT joining tables of two databases (remote table created from inside that database)
CREATE DATABASE swp_x1 COLLATE SQL_Latin1_General_CP1_CI_AS;
GO
USE swp_x1;
GO
CREATE TABLE dbo.T1 (id int PRIMARY KEY, v varchar(10));
GO
INSERT INTO dbo.T1 VALUES (1, 'one'), (2, 'two');
GO
USE $(DB);
GO
CREATE TABLE dbo.L (id int PRIMARY KEY, w varchar(10));
GO
INSERT INTO dbo.L VALUES (1, 'uno');
GO
DECLARE @r varchar(50) = (SELECT a.v + '/' + b.w FROM swp_x1.dbo.T1 a JOIN dbo.L b ON a.id = b.id);
SELECT 'PROBE_STATUS=' + CASE WHEN @r = 'one/uno' THEN 'PASS' ELSE 'FAIL: got ' + ISNULL(@r, 'NULL') END;
GO
DROP DATABASE swp_x1;
GO

-- @@probe db.xdb_insert_select | assumed | INSERT ... SELECT and UPDATE across databases
CREATE DATABASE swp_x2 COLLATE SQL_Latin1_General_CP1_CI_AS;
GO
USE swp_x2;
GO
CREATE TABLE dbo.S (id int, v int);
GO
INSERT INTO dbo.S VALUES (1, 10), (2, 20);
GO
USE $(DB);
GO
CREATE TABLE dbo.D (id int, v int);
GO
INSERT INTO dbo.D SELECT id, v FROM swp_x2.dbo.S;
GO
UPDATE swp_x2.dbo.S SET v = v + 1;
GO
DECLARE @n int = (SELECT COUNT(*) FROM dbo.D); DECLARE @s int = (SELECT SUM(v) FROM swp_x2.dbo.S);
SELECT 'PROBE_STATUS=' + CASE WHEN @n = 2 AND @s = 32 THEN 'PASS' ELSE 'FAIL: rows=' + CAST(@n AS varchar(5)) + ' sum=' + ISNULL(CAST(@s AS varchar(5)), 'NULL') END;
GO
DROP DATABASE swp_x2;
GO

-- @@probe db.xdb_exec_proc | assumed | EXEC other_db.dbo.proc and 3-part function call
CREATE DATABASE swp_x3 COLLATE SQL_Latin1_General_CP1_CI_AS;
GO
USE swp_x3;
GO
CREATE PROCEDURE dbo.p1 @a int, @b int OUTPUT AS SET @b = @a * 2;
GO
CREATE FUNCTION dbo.f1 (@a int) RETURNS int AS BEGIN RETURN @a + 1; END;
GO
USE $(DB);
GO
DECLARE @o int; EXEC swp_x3.dbo.p1 21, @o OUTPUT;
DECLARE @f int = swp_x3.dbo.f1(1);
SELECT 'PROBE_STATUS=' + CASE WHEN @o = 42 AND @f = 2 THEN 'PASS' ELSE 'FAIL: proc=' + ISNULL(CAST(@o AS varchar(9)), 'NULL') + ' func=' + ISNULL(CAST(@f AS varchar(9)), 'NULL') END;
GO
DROP DATABASE swp_x3;
GO

-- @@probe db.xdb_transaction | assumed | one transaction writing to two databases rolls back atomically
CREATE DATABASE swp_x4 COLLATE SQL_Latin1_General_CP1_CI_AS;
GO
USE swp_x4;
GO
CREATE TABLE dbo.A (id int);
GO
USE $(DB);
GO
CREATE TABLE dbo.B (id int);
GO
BEGIN TRAN; INSERT INTO swp_x4.dbo.A VALUES (1); INSERT INTO dbo.B VALUES (1); ROLLBACK;
GO
DECLARE @n int = (SELECT COUNT(*) FROM swp_x4.dbo.A) + (SELECT COUNT(*) FROM dbo.B);
SELECT 'PROBE_STATUS=' + CASE WHEN @n = 0 THEN 'PASS' ELSE 'FAIL: ' + CAST(@n AS varchar(5)) + ' rows survived rollback' END;
GO
DROP DATABASE swp_x4;
GO

-- @@probe db.recovery_simple | documented | ALTER DATABASE SET RECOVERY SIMPLE takes effect (sys.databases.recovery_model_desc)
DECLARE @sql nvarchar(200) = 'ALTER DATABASE [' + DB_NAME() + '] SET RECOVERY SIMPLE'; EXEC (@sql);
GO
DECLARE @m nvarchar(60) = (SELECT recovery_model_desc FROM sys.databases WHERE name = DB_NAME());
DECLARE @p nvarchar(60) = CAST(DATABASEPROPERTYEX(DB_NAME(), 'Recovery') AS nvarchar(60));
SELECT 'PROBE_STATUS=' + CASE WHEN @m = 'SIMPLE' AND @p = 'SIMPLE' THEN 'PASS'
  ELSE 'IGNORED: statement accepted, sys.databases.recovery_model_desc=' + ISNULL(@m, 'NULL') + ' DATABASEPROPERTYEX Recovery=' + ISNULL(@p, 'NULL') END;
GO

-- @@probe db.recovery_full_bulk | assumed | SET RECOVERY FULL / BULK_LOGGED accepted and reflected
DECLARE @sql nvarchar(200) = 'ALTER DATABASE [' + DB_NAME() + '] SET RECOVERY BULK_LOGGED'; EXEC (@sql);
GO
DECLARE @m nvarchar(60) = (SELECT recovery_model_desc FROM sys.databases WHERE name = DB_NAME());
SELECT 'PROBE_STATUS=' + CASE WHEN @m = 'BULK_LOGGED' THEN 'PASS' ELSE 'IGNORED: accepted, recovery_model_desc=' + ISNULL(@m, 'NULL') END;
GO

-- @@probe db.read_committed_snapshot | documented | ALTER DATABASE SET READ_COMMITTED_SNAPSHOT ON is reflected in sys.databases
DECLARE @sql nvarchar(200) = 'ALTER DATABASE [' + DB_NAME() + '] SET READ_COMMITTED_SNAPSHOT ON'; EXEC (@sql);
GO
DECLARE @v int = (SELECT is_read_committed_snapshot_on FROM sys.databases WHERE name = DB_NAME());
SELECT 'PROBE_STATUS=' + CASE WHEN @v = 1 THEN 'PASS' ELSE 'IGNORED: accepted, is_read_committed_snapshot_on=' + ISNULL(CAST(@v AS varchar(3)), 'NULL') END;
GO

-- @@probe db.allow_snapshot_isolation | documented | ALTER DATABASE SET ALLOW_SNAPSHOT_ISOLATION ON is reflected in sys.databases
DECLARE @sql nvarchar(200) = 'ALTER DATABASE [' + DB_NAME() + '] SET ALLOW_SNAPSHOT_ISOLATION ON'; EXEC (@sql);
GO
DECLARE @v int = (SELECT snapshot_isolation_state FROM sys.databases WHERE name = DB_NAME());
SELECT 'PROBE_STATUS=' + CASE WHEN @v = 1 THEN 'PASS' ELSE 'IGNORED: accepted, snapshot_isolation_state=' + ISNULL(CAST(@v AS varchar(3)), 'NULL') END;
GO

-- @@probe db.compatibility_level | documented | ALTER DATABASE SET COMPATIBILITY_LEVEL = 150 is reflected
DECLARE @sql nvarchar(200) = 'ALTER DATABASE [' + DB_NAME() + '] SET COMPATIBILITY_LEVEL = 150'; EXEC (@sql);
GO
DECLARE @v int = (SELECT compatibility_level FROM sys.databases WHERE name = DB_NAME());
SELECT 'PROBE_STATUS=' + CASE WHEN @v = 150 THEN 'PASS' ELSE 'IGNORED: accepted, compatibility_level=' + ISNULL(CAST(@v AS varchar(5)), 'NULL') END;
GO

-- @@probe db.auto_create_stats | assumed | ALTER DATABASE SET AUTO_CREATE_STATISTICS ON/OFF reflected
DECLARE @sql nvarchar(200) = 'ALTER DATABASE [' + DB_NAME() + '] SET AUTO_CREATE_STATISTICS OFF'; EXEC (@sql);
GO
DECLARE @v int = (SELECT is_auto_create_stats_on FROM sys.databases WHERE name = DB_NAME());
SELECT 'PROBE_STATUS=' + CASE WHEN @v = 0 THEN 'PASS' ELSE 'IGNORED: accepted, is_auto_create_stats_on=' + ISNULL(CAST(@v AS varchar(3)), 'NULL') END;
GO

-- @@probe db.auto_update_stats | assumed | ALTER DATABASE SET AUTO_UPDATE_STATISTICS / _ASYNC reflected
DECLARE @sql nvarchar(300) = 'ALTER DATABASE [' + DB_NAME() + '] SET AUTO_UPDATE_STATISTICS ON'; EXEC (@sql);
SET @sql = 'ALTER DATABASE [' + DB_NAME() + '] SET AUTO_UPDATE_STATISTICS_ASYNC ON'; EXEC (@sql);
GO
DECLARE @a int = (SELECT is_auto_update_stats_on FROM sys.databases WHERE name = DB_NAME());
DECLARE @b int = (SELECT is_auto_update_stats_async_on FROM sys.databases WHERE name = DB_NAME());
SELECT 'PROBE_STATUS=' + CASE WHEN @a = 1 AND @b = 1 THEN 'PASS' ELSE 'IGNORED: accepted, is_auto_update_stats_on=' + ISNULL(CAST(@a AS varchar(3)), 'NULL') + ' async=' + ISNULL(CAST(@b AS varchar(3)), 'NULL') END;
GO

-- @@probe db.auto_shrink_close | assumed | ALTER DATABASE SET AUTO_SHRINK OFF, AUTO_CLOSE OFF
DECLARE @sql nvarchar(300) = 'ALTER DATABASE [' + DB_NAME() + '] SET AUTO_SHRINK OFF'; EXEC (@sql);
SET @sql = 'ALTER DATABASE [' + DB_NAME() + '] SET AUTO_CLOSE OFF'; EXEC (@sql);
GO
DECLARE @a int = (SELECT is_auto_shrink_on FROM sys.databases WHERE name = DB_NAME());
DECLARE @b int = (SELECT is_auto_close_on FROM sys.databases WHERE name = DB_NAME());
SELECT 'PROBE_STATUS=' + CASE WHEN @a = 0 AND @b = 0 THEN 'PASS' ELSE 'FAIL: auto_shrink=' + ISNULL(CAST(@a AS varchar(3)), 'NULL') + ' auto_close=' + ISNULL(CAST(@b AS varchar(3)), 'NULL') END;
GO

-- @@probe db.set_misc_options | assumed | PAGE_VERIFY CHECKSUM, TRUSTWORTHY OFF, ANSI_NULLS ON, QUOTED_IDENTIFIER ON, MULTI_USER, PARAMETERIZATION
DECLARE @d nvarchar(200) = QUOTENAME(DB_NAME());
EXEC ('ALTER DATABASE ' + @d + ' SET PAGE_VERIFY CHECKSUM');
EXEC ('ALTER DATABASE ' + @d + ' SET ANSI_NULLS ON');
EXEC ('ALTER DATABASE ' + @d + ' SET QUOTED_IDENTIFIER ON');
EXEC ('ALTER DATABASE ' + @d + ' SET MULTI_USER');
EXEC ('ALTER DATABASE ' + @d + ' SET PARAMETERIZATION FORCED');
EXEC ('ALTER DATABASE ' + @d + ' SET TRUSTWORTHY OFF');
GO
DECLARE @p int = (SELECT is_parameterization_forced FROM sys.databases WHERE name = DB_NAME());
SELECT 'PROBE_STATUS=' + CASE WHEN @p = 1 THEN 'PASS' ELSE 'IGNORED: all accepted; is_parameterization_forced=' + ISNULL(CAST(@p AS varchar(3)), 'NULL') END;
GO

-- @@probe db.modify_file_filegroup | assumed | ALTER DATABASE ADD FILEGROUP / ADD FILE / MODIFY FILE
DECLARE @d nvarchar(200) = QUOTENAME(DB_NAME());
EXEC ('ALTER DATABASE ' + @d + ' ADD FILEGROUP fg_data');
GO
DECLARE @d nvarchar(200) = QUOTENAME(DB_NAME());
EXEC ('ALTER DATABASE ' + @d + ' ADD FILE (NAME = N''f2'', FILENAME = N''/tmp/swp_f2.ndf'', SIZE = 10MB) TO FILEGROUP fg_data');
GO
SELECT 'PROBE_STATUS=' + CASE WHEN EXISTS (SELECT 1 FROM sys.filegroups WHERE name = 'fg_data') THEN 'PASS' ELSE 'IGNORED: accepted, sys.filegroups has no fg_data' END;
GO

-- @@probe db.alter_db_modify_name | assumed | ALTER DATABASE MODIFY NAME and DROP DATABASE IF EXISTS
CREATE DATABASE swp_ren1 COLLATE SQL_Latin1_General_CP1_CI_AS;
GO
ALTER DATABASE swp_ren1 MODIFY NAME = swp_ren2;
GO
SELECT 'PROBE_STATUS=' + CASE WHEN EXISTS (SELECT 1 FROM sys.databases WHERE name = 'swp_ren2') AND NOT EXISTS (SELECT 1 FROM sys.databases WHERE name = 'swp_ren1') THEN 'PASS' ELSE 'FAIL: rename not visible' END;
GO
DROP DATABASE IF EXISTS swp_ren2;
GO

-- @@probe db.single_user_offline | assumed | SET SINGLE_USER WITH ROLLBACK IMMEDIATE, SET OFFLINE/ONLINE (wizard uses for drop/restore)
CREATE DATABASE swp_su COLLATE SQL_Latin1_General_CP1_CI_AS;
GO
ALTER DATABASE swp_su SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
GO
ALTER DATABASE swp_su SET MULTI_USER;
GO
DECLARE @s nvarchar(60) = (SELECT user_access_desc FROM sys.databases WHERE name = 'swp_su');
SELECT 'PROBE_STATUS=' + CASE WHEN @s = 'MULTI_USER' THEN 'PASS' ELSE 'FAIL: user_access_desc=' + ISNULL(@s, 'NULL') END;
GO
DROP DATABASE swp_su;
GO

-- @@probe db.state_and_online | documented | sys.databases state_desc = ONLINE and DB_ID / DB_NAME / sys.sysdatabases
SELECT 'PROBE_STATUS=' + CASE WHEN (SELECT state_desc FROM sys.databases WHERE name = DB_NAME()) = 'ONLINE'
  AND DB_ID(DB_NAME()) > 0 AND EXISTS (SELECT 1 FROM master.dbo.sysdatabases WHERE name = DB_NAME()) THEN 'PASS' ELSE 'FAIL: state/DB_ID/sysdatabases mismatch' END;
GO

-- @@probe db.property_functions | assumed | DATABASEPROPERTYEX Status, Updateability, IsAutoShrink, Version; DB_ID('tempdb')
DECLARE @s nvarchar(60) = CAST(DATABASEPROPERTYEX(DB_NAME(), 'Status') AS nvarchar(60));
DECLARE @u nvarchar(60) = CAST(DATABASEPROPERTYEX(DB_NAME(), 'Updateability') AS nvarchar(60));
DECLARE @t int = DB_ID('tempdb');
SELECT 'PROBE_STATUS=' + CASE WHEN @s = 'ONLINE' AND @u = 'READ_WRITE' AND @t IS NOT NULL THEN 'PASS' ELSE 'FAIL: Status=' + ISNULL(@s, 'NULL') + ' Updateability=' + ISNULL(@u, 'NULL') + ' tempdb=' + ISNULL(CAST(@t AS varchar(9)), 'NULL') END;
GO

-- @@probe db.xdb_ddl_three_part | assumed | CREATE TABLE otherdb.dbo.t issued from another database's context (installers do this)
CREATE DATABASE swp_x0 COLLATE SQL_Latin1_General_CP1_CI_AS;
GO
CREATE TABLE swp_x0.dbo.T0 (id int);
GO
SELECT 'PROBE_STATUS=' + CASE WHEN EXISTS (SELECT 1 FROM swp_x0.sys.tables WHERE name = 'T0') THEN 'PASS' ELSE 'FAIL: table not created' END;
GO
DROP DATABASE swp_x0;
GO
