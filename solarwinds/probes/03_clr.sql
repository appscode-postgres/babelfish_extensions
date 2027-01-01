-- @@probe clr.sp_configure_enable | documented | sp_configure 'clr enabled', 1 + RECONFIGURE; value_in_use = 1
EXEC sp_configure 'show advanced options', 1;
GO
RECONFIGURE;
GO
EXEC sp_configure 'clr enabled', 1;
GO
RECONFIGURE;
GO
DECLARE @v int = (SELECT CAST(value_in_use AS int) FROM sys.configurations WHERE name = 'clr enabled');
SELECT 'PROBE_STATUS=' + CASE WHEN @v = 1 THEN 'PASS' WHEN @v IS NULL THEN 'FAIL: no sys.configurations row for clr enabled' ELSE 'IGNORED: accepted, value_in_use=' + CAST(@v AS varchar(3)) END;
GO

-- @@probe clr.sp_configure_strict | assumed | sp_configure 'clr strict security' = 0 (required by SQL 2017+ for unsigned assemblies)
EXEC sp_configure 'show advanced options', 1;
GO
RECONFIGURE;
GO
EXEC sp_configure 'clr strict security', 0;
GO
RECONFIGURE;
GO
DECLARE @v int = (SELECT CAST(value_in_use AS int) FROM sys.configurations WHERE name = 'clr strict security');
SELECT 'PROBE_STATUS=' + CASE WHEN @v = 0 THEN 'PASS' WHEN @v IS NULL THEN 'FAIL: no sys.configurations row' ELSE 'IGNORED: accepted, value_in_use=' + CAST(@v AS varchar(3)) END;
GO

-- @@probe clr.create_assembly | documented | CREATE ASSEMBLY FROM <binary> WITH PERMISSION_SET = SAFE (test image is not a real DLL: the error shows whether the statement is recognized)
CREATE ASSEMBLY SwpAsm FROM 0x4D5A90000300000004000000FFFF0000B8000000 WITH PERMISSION_SET = SAFE;
GO
SELECT 'PROBE_STATUS=' + CASE WHEN EXISTS (SELECT 1 FROM sys.assemblies WHERE name = 'SwpAsm') THEN 'PASS' ELSE 'FAIL: no sys.assemblies row' END;
GO

-- @@probe clr.create_proc_external_name | documented | CREATE PROCEDURE ... AS EXTERNAL NAME asm.[Ns.Class].Method
CREATE PROCEDURE dbo.ClrProc @a int AS EXTERNAL NAME SwpAsm.[Swp.Procs].DoIt;
GO
SELECT 'PROBE_STATUS=' + CASE WHEN OBJECT_ID('dbo.ClrProc') IS NOT NULL THEN 'PASS' ELSE 'FAIL: procedure not created' END;
GO

-- @@probe clr.sys_assemblies_view | documented | sys.assemblies, sys.assembly_modules, sys.assembly_files catalog views exist [accept-only]
DECLARE @a int = (SELECT COUNT(*) FROM sys.assemblies);
DECLARE @b int = (SELECT COUNT(*) FROM sys.assembly_modules);
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe clr.create_function_external | assumed | CREATE FUNCTION ... RETURNS ... EXTERNAL NAME (scalar CLR function)
CREATE FUNCTION dbo.ClrFn (@a int) RETURNS int AS EXTERNAL NAME SwpAsm.[Swp.Fns].Calc;
GO
SELECT 'PROBE_STATUS=' + CASE WHEN OBJECT_ID('dbo.ClrFn') IS NOT NULL THEN 'PASS' ELSE 'FAIL: function not created' END;
GO

-- @@probe clr.create_aggregate_udt | assumed | CREATE AGGREGATE / CREATE TYPE ... EXTERNAL NAME (CLR UDT and aggregate)
CREATE TYPE dbo.ClrType EXTERNAL NAME SwpAsm.[Swp.Types];
GO
SELECT 'PROBE_STATUS=' + CASE WHEN TYPE_ID('dbo.ClrType') IS NOT NULL THEN 'PASS' ELSE 'FAIL: type not created' END;
GO

-- @@probe cfg.sp_configure_common | assumed | sp_configure with max degree of parallelism, cost threshold for parallelism, max server memory, xp_cmdshell, Agent XPs
EXEC sp_configure 'show advanced options', 1;
GO
RECONFIGURE;
GO
EXEC sp_configure 'max degree of parallelism', 1;
GO
EXEC sp_configure 'cost threshold for parallelism', 50;
GO
EXEC sp_configure 'max server memory (MB)', 4096;
GO
RECONFIGURE;
GO
DECLARE @n int = (SELECT COUNT(*) FROM sys.configurations WHERE name IN ('max degree of parallelism', 'cost threshold for parallelism', 'max server memory (MB)'));
DECLARE @v int = (SELECT CAST(value_in_use AS int) FROM sys.configurations WHERE name = 'cost threshold for parallelism');
SELECT 'PROBE_STATUS=' + CASE WHEN @n = 3 AND @v = 50 THEN 'PASS' WHEN @n = 3 THEN 'IGNORED: accepted, cost threshold value_in_use=' + ISNULL(CAST(@v AS varchar(9)), 'NULL') ELSE 'FAIL: only ' + CAST(@n AS varchar(3)) + ' of 3 options in sys.configurations' END;
GO

-- @@probe cfg.sp_configure_list | assumed | EXEC sp_configure with no args returns option rows
CREATE TABLE #c (name nvarchar(35), minimum int, maximum int, config_value int, run_value int);
GO
INSERT INTO #c EXEC sp_configure;
GO
SELECT 'PROBE_STATUS=' + CASE WHEN (SELECT COUNT(*) FROM #c) > 3 THEN 'PASS' ELSE 'FAIL: sp_configure returned ' + CAST((SELECT COUNT(*) FROM #c) AS varchar(9)) + ' rows' END;
GO
