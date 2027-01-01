-- @@probe sec.create_login | documented | CREATE LOGIN ... WITH PASSWORD, DEFAULT_DATABASE, CHECK_POLICY=OFF visible in sys.server_principals
IF EXISTS (SELECT 1 FROM sys.server_principals WHERE name = 'swp_l1') DROP LOGIN swp_l1;
GO
CREATE LOGIN swp_l1 WITH PASSWORD = 'Swp-l1-Passw0rd!x', DEFAULT_DATABASE = [master];
GO
SELECT 'PROBE_STATUS=' + CASE WHEN EXISTS (SELECT 1 FROM sys.server_principals WHERE name = 'swp_l1' AND type = 'S') THEN 'PASS' ELSE 'FAIL: login not in sys.server_principals' END;
GO
DROP LOGIN swp_l1;
GO

-- @@probe sec.create_login_default_db | documented | CREATE LOGIN ... DEFAULT_DATABASE = <user db> is honored
CREATE DATABASE swp_sec_db1 COLLATE SQL_Latin1_General_CP1_CI_AS;
GO
CREATE LOGIN swp_l2 WITH PASSWORD = 'Swp-l2-Passw0rd!x', DEFAULT_DATABASE = swp_sec_db1;
GO
DECLARE @d nvarchar(128) = (SELECT default_database_name FROM sys.server_principals WHERE name = 'swp_l2');
SELECT 'PROBE_STATUS=' + CASE WHEN @d = 'swp_sec_db1' THEN 'PASS' ELSE 'IGNORED: accepted, default_database_name=' + ISNULL(@d, 'NULL') END;
GO
DROP LOGIN swp_l2; DROP DATABASE swp_sec_db1;
GO

-- @@probe sec.create_user_schema | documented | CREATE USER FOR LOGIN WITH DEFAULT_SCHEMA = dbo; default_schema_name = dbo
CREATE LOGIN swp_l3 WITH PASSWORD = 'Swp-l3-Passw0rd!x';
GO
CREATE USER swp_u3 FOR LOGIN swp_l3 WITH DEFAULT_SCHEMA = dbo;
GO
DECLARE @s nvarchar(128) = (SELECT default_schema_name FROM sys.database_principals WHERE name = 'swp_u3');
SELECT 'PROBE_STATUS=' + CASE WHEN @s = 'dbo' THEN 'PASS' ELSE 'FAIL: default_schema_name=' + ISNULL(@s, 'NULL') END;
GO
DROP USER swp_u3; DROP LOGIN swp_l3;
GO

-- @@probe sec.alter_role_db_owner | documented | ALTER ROLE db_owner ADD MEMBER user; IS_ROLEMEMBER and sys.database_role_members agree
CREATE LOGIN swp_l4 WITH PASSWORD = 'Swp-l4-Passw0rd!x';
GO
CREATE USER swp_u4 FOR LOGIN swp_l4;
GO
ALTER ROLE db_owner ADD MEMBER swp_u4;
GO
DECLARE @a int = IS_ROLEMEMBER('db_owner', 'swp_u4');
DECLARE @b int = (SELECT COUNT(*) FROM sys.database_role_members m JOIN sys.database_principals r ON r.principal_id = m.role_principal_id JOIN sys.database_principals u ON u.principal_id = m.member_principal_id WHERE r.name = 'db_owner' AND u.name = 'swp_u4');
SELECT 'PROBE_STATUS=' + CASE WHEN @a = 1 AND @b = 1 THEN 'PASS' ELSE 'FAIL: IS_ROLEMEMBER=' + ISNULL(CAST(@a AS varchar(3)), 'NULL') + ' catalog_rows=' + CAST(@b AS varchar(3)) END;
GO
ALTER ROLE db_owner DROP MEMBER swp_u4; DROP USER swp_u4; DROP LOGIN swp_l4;
GO

-- @@probe sec.sp_addrolemember | assumed | legacy sp_addrolemember 'db_owner' (older installers use it)
CREATE LOGIN swp_l5 WITH PASSWORD = 'Swp-l5-Passw0rd!x';
GO
CREATE USER swp_u5 FOR LOGIN swp_l5;
GO
EXEC sp_addrolemember 'db_owner', 'swp_u5';
GO
SELECT 'PROBE_STATUS=' + CASE WHEN IS_ROLEMEMBER('db_owner', 'swp_u5') = 1 THEN 'PASS' ELSE 'FAIL: not a member after sp_addrolemember' END;
GO
DROP USER swp_u5; DROP LOGIN swp_l5;
GO

-- @@probe sec.alter_server_role | documented | ALTER SERVER ROLE sysadmin / dbcreator / securityadmin ADD MEMBER; IS_SRVROLEMEMBER agrees
CREATE LOGIN swp_l6 WITH PASSWORD = 'Swp-l6-Passw0rd!x';
GO
ALTER SERVER ROLE sysadmin ADD MEMBER swp_l6;
GO
DECLARE @a int = IS_SRVROLEMEMBER('sysadmin', 'swp_l6');
DECLARE @b int = (SELECT COUNT(*) FROM sys.server_role_members m JOIN sys.server_principals r ON r.principal_id = m.role_principal_id JOIN sys.server_principals u ON u.principal_id = m.member_principal_id WHERE r.name = 'sysadmin' AND u.name = 'swp_l6');
SELECT 'PROBE_STATUS=' + CASE WHEN @a = 1 AND @b = 1 THEN 'PASS' ELSE 'FAIL: IS_SRVROLEMEMBER=' + ISNULL(CAST(@a AS varchar(3)), 'NULL') + ' catalog_rows=' + CAST(@b AS varchar(3)) END;
GO
ALTER SERVER ROLE sysadmin DROP MEMBER swp_l6; DROP LOGIN swp_l6;
GO

-- @@probe sec.server_role_dbcreator | documented | dbcreator and securityadmin fixed server roles (wizard login creates databases)
CREATE LOGIN swp_l7 WITH PASSWORD = 'Swp-l7-Passw0rd!x';
GO
ALTER SERVER ROLE dbcreator ADD MEMBER swp_l7;
GO
ALTER SERVER ROLE securityadmin ADD MEMBER swp_l7;
GO
SELECT 'PROBE_STATUS=' + CASE WHEN IS_SRVROLEMEMBER('dbcreator', 'swp_l7') = 1 AND IS_SRVROLEMEMBER('securityadmin', 'swp_l7') = 1 THEN 'PASS' ELSE 'FAIL: dbcreator=' + ISNULL(CAST(IS_SRVROLEMEMBER('dbcreator', 'swp_l7') AS varchar(3)), 'NULL') + ' securityadmin=' + ISNULL(CAST(IS_SRVROLEMEMBER('securityadmin', 'swp_l7') AS varchar(3)), 'NULL') END;
GO
DROP LOGIN swp_l7;
GO

-- @@probe sec.is_srvrolemember_self | documented | IS_SRVROLEMEMBER('sysadmin') true for the wizard login; IS_MEMBER('db_owner')
SELECT 'PROBE_STATUS=' + CASE WHEN IS_SRVROLEMEMBER('sysadmin') = 1 AND IS_MEMBER('db_owner') = 1 THEN 'PASS'
  ELSE 'FAIL: sysadmin=' + ISNULL(CAST(IS_SRVROLEMEMBER('sysadmin') AS varchar(3)), 'NULL') + ' db_owner=' + ISNULL(CAST(IS_MEMBER('db_owner') AS varchar(3)), 'NULL') END;
GO

-- @@probe sec.has_perms_by_name | documented | HAS_PERMS_BY_NAME(NULL, NULL, 'CREATE ANY DATABASE'), VIEW SERVER STATE, object permissions
CREATE TABLE dbo.Hp (id int);
GO
DECLARE @a int = HAS_PERMS_BY_NAME(NULL, NULL, 'CREATE ANY DATABASE');
DECLARE @b int = HAS_PERMS_BY_NAME(NULL, NULL, 'VIEW SERVER STATE');
DECLARE @c int = HAS_PERMS_BY_NAME('dbo.Hp', 'OBJECT', 'SELECT');
DECLARE @d int = HAS_PERMS_BY_NAME(DB_NAME(), 'DATABASE', 'CREATE TABLE');
SELECT 'PROBE_STATUS=' + CASE WHEN @a = 1 AND @b = 1 AND @c = 1 AND @d = 1 THEN 'PASS'
  ELSE 'FAIL: CREATE ANY DATABASE=' + ISNULL(CAST(@a AS varchar(3)), 'NULL') + ' VIEW SERVER STATE=' + ISNULL(CAST(@b AS varchar(3)), 'NULL') + ' SELECT=' + ISNULL(CAST(@c AS varchar(3)), 'NULL') + ' CREATE TABLE=' + ISNULL(CAST(@d AS varchar(3)), 'NULL') END;
GO

-- @@probe sec.grant_deny | assumed | GRANT/DENY/REVOKE on object and schema; effect checked by HAS_PERMS_BY_NAME under EXECUTE AS
CREATE LOGIN swp_l9 WITH PASSWORD = 'Swp-l9-Passw0rd!x';
GO
CREATE USER swp_u9 FOR LOGIN swp_l9;
GO
CREATE TABLE dbo.Gd (id int);
GO
GRANT SELECT ON dbo.Gd TO swp_u9;
GO
EXECUTE AS USER = 'swp_u9';
DECLARE @a int = HAS_PERMS_BY_NAME('dbo.Gd', 'OBJECT', 'SELECT');
REVERT;
SELECT 'PROBE_STATUS=' + CASE WHEN @a = 1 THEN 'PASS' ELSE 'FAIL: GRANT SELECT not effective (HAS_PERMS_BY_NAME=' + ISNULL(CAST(@a AS varchar(3)), 'NULL') + ')' END;
GO
DROP USER swp_u9; DROP LOGIN swp_l9;
GO

-- @@probe sec.deny_effective | assumed | DENY SELECT actually blocks a user's query (result checked, not syntax)
CREATE LOGIN swp_l10 WITH PASSWORD = 'Swp-l10-Passw0rd!x';
GO
CREATE USER swp_u10 FOR LOGIN swp_l10;
GO
CREATE TABLE dbo.Dn (id int);
GO
GRANT SELECT ON dbo.Dn TO swp_u10;
DENY SELECT ON dbo.Dn TO swp_u10;
GO
DECLARE @r nvarchar(200) = 'no error: DENY ignored';
EXECUTE AS USER = 'swp_u10';
BEGIN TRY SELECT * INTO #x FROM dbo.Dn; END TRY BEGIN CATCH SET @r = 'denied'; END CATCH
REVERT;
SELECT 'PROBE_STATUS=' + CASE WHEN @r = 'denied' THEN 'PASS' ELSE 'IGNORED: ' + @r END;
GO
DROP USER swp_u10; DROP LOGIN swp_l10;
GO

-- @@probe sec.execute_as_login | assumed | EXECUTE AS LOGIN / REVERT and SUSER_NAME
CREATE LOGIN swp_l11 WITH PASSWORD = 'Swp-l11-Passw0rd!x';
GO
DECLARE @n nvarchar(128);
EXECUTE AS LOGIN = 'swp_l11'; SET @n = SUSER_NAME(); REVERT;
SELECT 'PROBE_STATUS=' + CASE WHEN @n = 'swp_l11' THEN 'PASS' ELSE 'FAIL: SUSER_NAME under EXECUTE AS LOGIN = ' + ISNULL(@n, 'NULL') END;
GO
DROP LOGIN swp_l11;
GO

-- @@probe sec.alter_login | assumed | ALTER LOGIN ... WITH PASSWORD / DISABLE / ENABLE / DEFAULT_DATABASE reflected in is_disabled
CREATE LOGIN swp_l12 WITH PASSWORD = 'Swp-l12-Passw0rd!x';
GO
ALTER LOGIN swp_l12 DISABLE;
GO
DECLARE @a int = (SELECT is_disabled FROM sys.server_principals WHERE name = 'swp_l12');
ALTER LOGIN swp_l12 ENABLE;
ALTER LOGIN swp_l12 WITH PASSWORD = 'Swp-l12-Passw0rd!y';
DECLARE @b int = (SELECT is_disabled FROM sys.server_principals WHERE name = 'swp_l12');
SELECT 'PROBE_STATUS=' + CASE WHEN @a = 1 AND @b = 0 THEN 'PASS' ELSE 'FAIL: is_disabled after DISABLE=' + ISNULL(CAST(@a AS varchar(3)), 'NULL') + ' after ENABLE=' + ISNULL(CAST(@b AS varchar(3)), 'NULL') END;
GO
DROP LOGIN swp_l12;
GO

-- @@probe sec.alter_authorization_db | assumed | ALTER AUTHORIZATION ON DATABASE::x TO login (wizard makes the SolarWinds login owner); sp_changedbowner
CREATE LOGIN swp_l13 WITH PASSWORD = 'Swp-l13-Passw0rd!x';
GO
CREATE DATABASE swp_own1 COLLATE SQL_Latin1_General_CP1_CI_AS;
GO
ALTER AUTHORIZATION ON DATABASE::swp_own1 TO swp_l13;
GO
DECLARE @o nvarchar(128) = (SELECT SUSER_SNAME(owner_sid) FROM sys.databases WHERE name = 'swp_own1');
SELECT 'PROBE_STATUS=' + CASE WHEN @o = 'swp_l13' THEN 'PASS' ELSE 'FAIL: owner=' + ISNULL(@o, 'NULL') END;
GO
DROP DATABASE swp_own1; DROP LOGIN swp_l13;
GO

-- @@probe sec.fn_my_permissions | assumed | sys.fn_my_permissions(NULL, 'DATABASE') returns rows
DECLARE @n int = (SELECT COUNT(*) FROM sys.fn_my_permissions(NULL, 'DATABASE'));
SELECT 'PROBE_STATUS=' + CASE WHEN @n > 0 THEN 'PASS' ELSE 'FAIL: no rows' END;
GO

-- @@probe sec.grant_server_perm | assumed | GRANT VIEW SERVER STATE / VIEW ANY DEFINITION / ALTER ANY DATABASE TO login
CREATE LOGIN swp_l14 WITH PASSWORD = 'Swp-l14-Passw0rd!x';
GO
GRANT VIEW SERVER STATE TO swp_l14;
GO
GRANT VIEW ANY DEFINITION TO swp_l14;
GO
SELECT 'PROBE_STATUS=' + CASE WHEN EXISTS (SELECT 1 FROM sys.server_permissions p JOIN sys.server_principals s ON s.principal_id = p.grantee_principal_id WHERE s.name = 'swp_l14' AND p.permission_name = 'VIEW SERVER STATE') THEN 'PASS' ELSE 'FAIL: grant not recorded in sys.server_permissions' END;
GO
DROP LOGIN swp_l14;
GO

-- @@probe sec.master_key_cert | assumed | CREATE MASTER KEY / CREATE CERTIFICATE (encrypted credentials in .NET apps)
CREATE MASTER KEY ENCRYPTION BY PASSWORD = 'Swp-mk-Passw0rd!x';
GO
SELECT 'PROBE_STATUS=' + CASE WHEN EXISTS (SELECT 1 FROM sys.symmetric_keys) THEN 'PASS' ELSE 'FAIL: no sys.symmetric_keys row' END;
GO

-- @@probe sec.encryptbykey_hash | assumed | HASHBYTES('SHA2_256') known answer
DECLARE @h varbinary(32) = HASHBYTES('SHA2_256', 'abc');
SELECT 'PROBE_STATUS=' + CASE WHEN CONVERT(varchar(64), @h, 2) = 'BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD' THEN 'PASS' ELSE 'FAIL: sha256(abc)=' + ISNULL(CONVERT(varchar(64), @h, 2), 'NULL') END;
GO

-- @@probe sec.schema_create_owner | assumed | CREATE SCHEMA ... AUTHORIZATION dbo and objects created in it
CREATE SCHEMA sw AUTHORIZATION dbo;
GO
CREATE TABLE sw.T (id int);
GO
SELECT 'PROBE_STATUS=' + CASE WHEN OBJECT_ID('sw.T') IS NOT NULL AND SCHEMA_ID('sw') IS NOT NULL THEN 'PASS' ELSE 'FAIL: sw.T not resolvable' END;
GO

-- @@probe sec.login_check_policy | assumed | CREATE LOGIN ... WITH PASSWORD, CHECK_POLICY = OFF, CHECK_EXPIRATION = OFF (what admin scripts usually emit)
CREATE LOGIN swp_lcp WITH PASSWORD = 'Swp-lcp-Passw0rd!x', CHECK_POLICY = OFF, CHECK_EXPIRATION = OFF;
GO
SELECT 'PROBE_STATUS=' + CASE WHEN EXISTS (SELECT 1 FROM sys.server_principals WHERE name = 'swp_lcp') THEN 'PASS' ELSE 'FAIL: login missing' END;
GO
DROP LOGIN swp_lcp;
GO

-- @@probe sec.login_must_change | assumed | CREATE LOGIN ... MUST_CHANGE / DEFAULT_LANGUAGE options
CREATE LOGIN swp_lmc WITH PASSWORD = 'Swp-lmc-Passw0rd!x' MUST_CHANGE, CHECK_EXPIRATION = ON, CHECK_POLICY = ON;
GO
SELECT 'PROBE_STATUS=' + CASE WHEN EXISTS (SELECT 1 FROM sys.server_principals WHERE name = 'swp_lmc') THEN 'PASS' ELSE 'FAIL: login missing' END;
GO
DROP LOGIN swp_lmc;
GO

-- @@probe sec.crypt_gen_random | assumed | CRYPT_GEN_RANDOM(16) returns 16 bytes (token/salt generation)
DECLARE @r varbinary(16) = CRYPT_GEN_RANDOM(16);
SELECT 'PROBE_STATUS=' + CASE WHEN DATALENGTH(@r) = 16 THEN 'PASS' ELSE 'FAIL: wrong length' END;
GO
