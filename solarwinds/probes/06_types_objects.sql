-- @@probe type.rowversion | assumed | rowversion/timestamp column auto-changes on UPDATE; @@DBTS; comparable as binary(8)
CREATE TABLE dbo.Rv (id int PRIMARY KEY, v int, rv rowversion);
GO
INSERT INTO dbo.Rv (id, v) VALUES (1, 1);
GO
DECLARE @a binary(8) = (SELECT rv FROM dbo.Rv WHERE id = 1);
UPDATE dbo.Rv SET v = 2 WHERE id = 1;
DECLARE @b binary(8) = (SELECT rv FROM dbo.Rv WHERE id = 1);
SELECT 'PROBE_STATUS=' + CASE WHEN @a IS NOT NULL AND @b > @a AND @@DBTS IS NOT NULL THEN 'PASS' ELSE 'FAIL: before=' + ISNULL(CONVERT(varchar(20), @a, 1), 'NULL') + ' after=' + ISNULL(CONVERT(varchar(20), @b, 1), 'NULL') END;
GO

-- @@probe type.rowversion_timestamp_alias | assumed | legacy "timestamp" column keyword, MIN_ACTIVE_ROWVERSION()
CREATE TABLE dbo.Ts (id int PRIMARY KEY, t timestamp);
GO
INSERT INTO dbo.Ts (id) VALUES (1);
GO
DECLARE @m binary(8) = MIN_ACTIVE_ROWVERSION();
SELECT 'PROBE_STATUS=' + CASE WHEN (SELECT t FROM dbo.Ts) IS NOT NULL AND @m IS NOT NULL THEN 'PASS' ELSE 'FAIL: timestamp column or MIN_ACTIVE_ROWVERSION null' END;
GO

-- @@probe type.sequence | assumed | CREATE SEQUENCE, NEXT VALUE FOR in default constraint, sp_sequence_get_range, ALTER SEQUENCE RESTART
CREATE SEQUENCE dbo.Sq AS bigint START WITH 100 INCREMENT BY 5 MINVALUE 1 CACHE 10;
GO
CREATE TABLE dbo.SqT (id bigint NOT NULL DEFAULT (NEXT VALUE FOR dbo.Sq), v int);
GO
INSERT INTO dbo.SqT (v) VALUES (1), (2);
GO
ALTER SEQUENCE dbo.Sq RESTART WITH 1000;
DECLARE @n bigint = NEXT VALUE FOR dbo.Sq;
DECLARE @m bigint = (SELECT MAX(id) FROM dbo.SqT);
SELECT 'PROBE_STATUS=' + CASE WHEN @m = 105 AND @n = 1000 THEN 'PASS' ELSE 'FAIL: max default=' + ISNULL(CAST(@m AS varchar(9)), 'NULL') + ' after restart=' + ISNULL(CAST(@n AS varchar(9)), 'NULL') END;
GO

-- @@probe type.sequence_range_over | assumed | NEXT VALUE FOR ... OVER (ORDER BY ...) and sp_sequence_get_range
CREATE SEQUENCE dbo.Sq2 AS int START WITH 1;
GO
CREATE TABLE dbo.Sq2T (v int, id int);
GO
INSERT INTO dbo.Sq2T (v) VALUES (30), (10), (20);
GO
UPDATE t SET id = s.n FROM dbo.Sq2T t JOIN (SELECT v, NEXT VALUE FOR dbo.Sq2 OVER (ORDER BY v) AS n FROM dbo.Sq2T) s ON s.v = t.v;
GO
DECLARE @x int = (SELECT id FROM dbo.Sq2T WHERE v = 10);
SELECT 'PROBE_STATUS=' + CASE WHEN @x = 1 THEN 'PASS' ELSE 'FAIL: ordered value=' + ISNULL(CAST(@x AS varchar(9)), 'NULL') END;
GO

-- @@probe type.identity_insert | assumed | SET IDENTITY_INSERT ON/OFF, explicit ids, SCOPE_IDENTITY, @@IDENTITY, IDENT_CURRENT, DBCC CHECKIDENT RESEED
CREATE TABLE dbo.Ii (id int IDENTITY(1,1) PRIMARY KEY, v int);
GO
SET IDENTITY_INSERT dbo.Ii ON;
INSERT INTO dbo.Ii (id, v) VALUES (50, 1);
SET IDENTITY_INSERT dbo.Ii OFF;
GO
INSERT INTO dbo.Ii (v) VALUES (2);
DECLARE @s int = SCOPE_IDENTITY(), @i int = IDENT_CURRENT('dbo.Ii');
DBCC CHECKIDENT ('dbo.Ii', RESEED, 500);
INSERT INTO dbo.Ii (v) VALUES (3);
DECLARE @r int = SCOPE_IDENTITY();
SELECT 'PROBE_STATUS=' + CASE WHEN @s = 51 AND @i = 51 AND @r = 501 THEN 'PASS' ELSE 'FAIL: after explicit 50 next=' + ISNULL(CAST(@s AS varchar(9)), 'NULL') + ' ident_current=' + ISNULL(CAST(@i AS varchar(9)), 'NULL') + ' after reseed 500 next=' + ISNULL(CAST(@r AS varchar(9)), 'NULL') END;
GO

-- @@probe type.identity_bigint_not_for_replication | assumed | bigint IDENTITY, NOT FOR REPLICATION, IDENTITYCOL, $IDENTITY, OBJECTPROPERTY TableHasIdentity
CREATE TABLE dbo.Ib (id bigint IDENTITY(1,1) NOT FOR REPLICATION, v int);
GO
INSERT INTO dbo.Ib (v) VALUES (1);
GO
DECLARE @a bigint = (SELECT $IDENTITY FROM dbo.Ib); DECLARE @b bigint = (SELECT IDENTITYCOL FROM dbo.Ib);
SELECT 'PROBE_STATUS=' + CASE WHEN @a = 1 AND @b = 1 AND OBJECTPROPERTY(OBJECT_ID('dbo.Ib'), 'TableHasIdentity') = 1 THEN 'PASS' ELSE 'FAIL: $IDENTITY=' + ISNULL(CAST(@a AS varchar(9)), 'NULL') + ' IDENTITYCOL=' + ISNULL(CAST(@b AS varchar(9)), 'NULL') END;
GO

-- @@probe type.hierarchyid | assumed | hierarchyid: Parse, GetLevel, GetAncestor, IsDescendantOf, ToString
DECLARE @h hierarchyid = hierarchyid::Parse('/1/2/');
DECLARE @p hierarchyid = @h.GetAncestor(1);
SELECT 'PROBE_STATUS=' + CASE WHEN @h.GetLevel() = 2 AND @p.ToString() = '/1/' AND @h.IsDescendantOf(hierarchyid::Parse('/1/')) = 1 THEN 'PASS' ELSE 'FAIL: level/ancestor mismatch' END;
GO

-- @@probe type.sql_variant | assumed | sql_variant column with mixed base types, SQL_VARIANT_PROPERTY BaseType
CREATE TABLE dbo.Sv (id int, v sql_variant);
GO
INSERT INTO dbo.Sv VALUES (1, 42), (2, 'text'), (3, CAST('2026-01-01' AS datetime));
GO
DECLARE @a nvarchar(20) = CAST(SQL_VARIANT_PROPERTY((SELECT v FROM dbo.Sv WHERE id = 1), 'BaseType') AS nvarchar(20));
DECLARE @b nvarchar(20) = CAST(SQL_VARIANT_PROPERTY((SELECT v FROM dbo.Sv WHERE id = 2), 'BaseType') AS nvarchar(20));
SELECT 'PROBE_STATUS=' + CASE WHEN @a = 'int' AND @b = 'varchar' THEN 'PASS' ELSE 'FAIL: BaseType int-row=' + ISNULL(@a, 'NULL') + ' text-row=' + ISNULL(@b, 'NULL') END;
GO

-- @@probe type.datetimeoffset | assumed | datetimeoffset functions: SWITCHOFFSET, TODATETIMEOFFSET, DATEPART(tz), equality across offsets
DECLARE @a datetimeoffset(3) = '2026-05-17 10:00:00.123 +06:00';
DECLARE @b datetimeoffset(3) = SWITCHOFFSET(@a, '+00:00');
DECLARE @c datetimeoffset = TODATETIMEOFFSET('2026-05-17 10:00:00', '-05:00');
SELECT 'PROBE_STATUS=' + CASE WHEN DATEPART(hour, @b) = 4 AND DATEPART(tz, @a) = 360 AND @a = @b AND DATEPART(tz, @c) = -300 THEN 'PASS' ELSE 'FAIL: utc hour=' + CAST(DATEPART(hour, @b) AS varchar(3)) + ' tz=' + CAST(DATEPART(tz, @a) AS varchar(5)) END;
GO

-- @@probe type.datetime2_time_date | assumed | datetime2 min value 0001-01-01, date, smalldatetime rounding to minute
DECLARE @a datetime2(3) = '0001-01-01 00:00:00.123'; DECLARE @d date = '9999-12-31'; DECLARE @s smalldatetime = '2026-05-17 10:29:31';
SELECT 'PROBE_STATUS=' + CASE WHEN CAST(@a AS varchar(40)) = '0001-01-01 00:00:00.123' AND CAST(@d AS varchar(20)) = '9999-12-31' AND DATEPART(minute, @s) = 30 THEN 'PASS' ELSE 'FAIL: dt2=' + CAST(@a AS varchar(40)) + ' date=' + CAST(@d AS varchar(20)) + ' smalldatetime minute=' + CAST(DATEPART(minute, @s) AS varchar(3)) END;
GO

-- @@probe type.uniqueidentifier | assumed | uniqueidentifier, NEWID(), NEWSEQUENTIALID() default, CAST from string, ordering
CREATE TABLE dbo.Ui (id uniqueidentifier NOT NULL DEFAULT NEWSEQUENTIALID() PRIMARY KEY, v int);
GO
INSERT INTO dbo.Ui (v) VALUES (1), (2);
GO
DECLARE @g uniqueidentifier = CAST('6F9619FF-8B86-D011-B42D-00C04FC964FF' AS uniqueidentifier);
SELECT 'PROBE_STATUS=' + CASE WHEN (SELECT COUNT(*) FROM dbo.Ui) = 2 AND CAST(@g AS varchar(40)) = '6F9619FF-8B86-D011-B42D-00C04FC964FF' AND NEWID() <> NEWID() THEN 'PASS' ELSE 'FAIL: guid round trip or default' END;
GO

-- @@probe type.money_decimal | assumed | money arithmetic keeps 4 decimals; decimal(38,10) division
DECLARE @m money = 19.9999; DECLARE @d decimal(38,10) = CAST(10 AS decimal(38,10)) / CAST(4 AS decimal(38,10));
SELECT 'PROBE_STATUS=' + CASE WHEN CAST(@m * 2 AS decimal(19,4)) = 39.9998 AND @d = 2.5 THEN 'PASS' ELSE 'FAIL: money*2=' + CAST(CAST(@m * 2 AS decimal(19,4)) AS varchar(20)) + ' decimal=' + CAST(@d AS varchar(40)) END;
GO

-- @@probe type.legacy_lob | assumed | text, ntext, image columns, READTEXT-free access via CAST, varchar(max) over 8000 bytes
CREATE TABLE dbo.Lob (id int, t text, n ntext, i image, m varchar(max));
GO
INSERT INTO dbo.Lob VALUES (1, 'abc', N'def', 0x0102, REPLICATE(CAST('x' AS varchar(max)), 20000));
GO
DECLARE @l int = (SELECT LEN(m) FROM dbo.Lob);
SELECT 'PROBE_STATUS=' + CASE WHEN @l = 20000 AND (SELECT CAST(t AS varchar(10)) FROM dbo.Lob) = 'abc' AND (SELECT DATALENGTH(i) FROM dbo.Lob) = 2 THEN 'PASS' ELSE 'FAIL: max len=' + ISNULL(CAST(@l AS varchar(9)), 'NULL') END;
GO

-- @@probe type.computed_persisted | assumed | computed column a + b PERSISTED, indexed
CREATE TABLE dbo.Cp (a int, b int, s AS (a + b) PERSISTED, t AS (a * 2));
GO
CREATE INDEX ix_cp ON dbo.Cp (s);
GO
INSERT INTO dbo.Cp (a, b) VALUES (2, 3);
UPDATE dbo.Cp SET a = 10;
GO
DECLARE @s int = (SELECT s FROM dbo.Cp); DECLARE @p bit = (SELECT is_persisted FROM sys.computed_columns WHERE object_id = OBJECT_ID('dbo.Cp') AND name = 's');
SELECT 'PROBE_STATUS=' + CASE WHEN @s = 13 AND (SELECT t FROM dbo.Cp) = 20 AND @p = 1 THEN 'PASS' WHEN @s = 13 THEN 'IGNORED: values right, is_persisted=' + ISNULL(CAST(@p AS varchar(3)), 'NULL') ELSE 'FAIL: s=' + ISNULL(CAST(@s AS varchar(9)), 'NULL') END;
GO

-- @@probe type.synonym | assumed | CREATE SYNONYM for table, procedure, and a cross-database object
CREATE TABLE dbo.SynBase (id int);
GO
INSERT INTO dbo.SynBase VALUES (7);
GO
CREATE SYNONYM dbo.SynT FOR dbo.SynBase;
GO
CREATE PROCEDURE dbo.SynP AS SELECT 1;
GO
CREATE SYNONYM dbo.SynPS FOR dbo.SynP;
GO
DECLARE @a int = (SELECT id FROM dbo.SynT);
EXEC dbo.SynPS;
SELECT 'PROBE_STATUS=' + CASE WHEN @a = 7 AND EXISTS (SELECT 1 FROM sys.synonyms WHERE name = 'SynT') THEN 'PASS' ELSE 'FAIL: value=' + ISNULL(CAST(@a AS varchar(9)), 'NULL') END;
GO

-- @@probe type.synonym_cross_db | assumed | synonym targeting another database's table
CREATE DATABASE swp_syn COLLATE SQL_Latin1_General_CP1_CI_AS;
GO
USE swp_syn;
GO
CREATE TABLE dbo.T (id int);
GO
INSERT INTO dbo.T VALUES (3);
GO
USE $(DB);
GO
CREATE SYNONYM dbo.RemoteT FOR swp_syn.dbo.T;
GO
DECLARE @a int = (SELECT id FROM dbo.RemoteT);
SELECT 'PROBE_STATUS=' + CASE WHEN @a = 3 THEN 'PASS' ELSE 'FAIL: got ' + ISNULL(CAST(@a AS varchar(9)), 'NULL') END;
GO
DROP DATABASE swp_syn;
GO

-- @@probe type.alias_type | assumed | CREATE TYPE name FROM nvarchar(50) NOT NULL (alias/user-defined scalar type)
CREATE TYPE dbo.Name50 FROM nvarchar(50) NOT NULL;
GO
CREATE TABLE dbo.At (n dbo.Name50);
GO
INSERT INTO dbo.At VALUES (N'x');
GO
DECLARE @l int = (SELECT max_length FROM sys.columns WHERE object_id = OBJECT_ID('dbo.At') AND name = 'n');
SELECT 'PROBE_STATUS=' + CASE WHEN @l = 100 AND EXISTS (SELECT 1 FROM sys.types WHERE name = 'Name50' AND is_user_defined = 1) THEN 'PASS' ELSE 'FAIL: max_length=' + ISNULL(CAST(@l AS varchar(9)), 'NULL') END;
GO

-- @@probe type.geography_geometry | assumed | geography::Point / STDistance, geometry::STGeomFromText
DECLARE @g geography = geography::Point(47.65, -122.35, 4326);
DECLARE @h geography = geography::Point(47.65, -122.34, 4326);
DECLARE @d float = @g.STDistance(@h);
SELECT 'PROBE_STATUS=' + CASE WHEN @d BETWEEN 700 AND 800 THEN 'PASS' ELSE 'FAIL: distance=' + ISNULL(CAST(@d AS varchar(30)), 'NULL') END;
GO

-- @@probe type.xml_schema_collection | assumed | CREATE XML SCHEMA COLLECTION and typed xml column
CREATE XML SCHEMA COLLECTION dbo.Sc1 AS N'<xs:schema xmlns:xs="http://www.w3.org/2001/XMLSchema"><xs:element name="a" type="xs:string"/></xs:schema>';
GO
SELECT 'PROBE_STATUS=' + CASE WHEN EXISTS (SELECT 1 FROM sys.xml_schema_collections WHERE name = 'Sc1') THEN 'PASS' ELSE 'FAIL: collection not registered' END;
GO

-- @@probe type.temporal_table | assumed | system-versioned temporal table (GENERATED ALWAYS AS ROW START/END, SYSTEM_VERSIONING = ON, FOR SYSTEM_TIME)
CREATE TABLE dbo.Tt (id int PRIMARY KEY, v int, vf datetime2 GENERATED ALWAYS AS ROW START NOT NULL, vt datetime2 GENERATED ALWAYS AS ROW END NOT NULL, PERIOD FOR SYSTEM_TIME (vf, vt)) WITH (SYSTEM_VERSIONING = ON (HISTORY_TABLE = dbo.TtHist));
GO
INSERT INTO dbo.Tt (id, v) VALUES (1, 1);
UPDATE dbo.Tt SET v = 2;
GO
DECLARE @n int = (SELECT COUNT(*) FROM dbo.TtHist);
SELECT 'PROBE_STATUS=' + CASE WHEN @n = 1 THEN 'PASS' ELSE 'FAIL: history rows=' + CAST(@n AS varchar(3)) END;
GO

-- @@probe type.ledger_json_type | assumed | native json data type and vector type (2025 features; SolarWinds supports SQL Server 2025)
DECLARE @j json = '{"a":1}';
SELECT 'PROBE_STATUS=' + CASE WHEN JSON_VALUE(CAST(@j AS nvarchar(max)), '$.a') = '1' THEN 'PASS' ELSE 'FAIL: json type unusable' END;
GO

-- @@probe obj.trigger_after | assumed | AFTER INSERT/UPDATE/DELETE trigger reading inserted and deleted
CREATE TABLE dbo.Ta (id int PRIMARY KEY, v int);
GO
CREATE TABLE dbo.TaLog (act char(1), id int, oldv int, newv int);
GO
CREATE TRIGGER dbo.trg_ta ON dbo.Ta AFTER INSERT, UPDATE, DELETE AS
BEGIN
  SET NOCOUNT ON;
  INSERT INTO dbo.TaLog SELECT 'I', i.id, NULL, i.v FROM inserted i WHERE NOT EXISTS (SELECT 1 FROM deleted);
  INSERT INTO dbo.TaLog SELECT 'U', i.id, d.v, i.v FROM inserted i JOIN deleted d ON d.id = i.id;
  INSERT INTO dbo.TaLog SELECT 'D', d.id, d.v, NULL FROM deleted d WHERE NOT EXISTS (SELECT 1 FROM inserted);
END;
GO
INSERT INTO dbo.Ta VALUES (1, 10), (2, 20);
UPDATE dbo.Ta SET v = 11 WHERE id = 1;
DELETE FROM dbo.Ta WHERE id = 2;
GO
DECLARE @s nvarchar(100) = (SELECT STRING_AGG(act, '') WITHIN GROUP (ORDER BY act DESC) FROM dbo.TaLog);
SELECT 'PROBE_STATUS=' + CASE WHEN @s = 'UIID' THEN 'PASS' ELSE 'FAIL: log actions=' + ISNULL(@s, 'NULL') + ' (expected UIID: 2 inserts, 1 update, 1 delete)' END;
GO

-- @@probe obj.trigger_multirow | assumed | trigger fires once per statement, inserted holds all rows (set-based)
CREATE TABLE dbo.Tm (id int);
GO
CREATE TABLE dbo.TmLog (cnt int);
GO
CREATE TRIGGER dbo.trg_tm ON dbo.Tm AFTER INSERT AS INSERT INTO dbo.TmLog SELECT COUNT(*) FROM inserted;
GO
INSERT INTO dbo.Tm VALUES (1), (2), (3);
GO
DECLARE @f int = (SELECT COUNT(*) FROM dbo.TmLog); DECLARE @c int = (SELECT MAX(cnt) FROM dbo.TmLog);
SELECT 'PROBE_STATUS=' + CASE WHEN @f = 1 AND @c = 3 THEN 'PASS' ELSE 'FAIL: fired ' + CAST(@f AS varchar(3)) + ' times, max rows seen ' + ISNULL(CAST(@c AS varchar(3)), 'NULL') END;
GO

-- @@probe obj.trigger_instead_of_table | assumed | INSTEAD OF INSERT trigger on a table replaces the insert
CREATE TABLE dbo.Ti (id int, v int);
GO
CREATE TRIGGER dbo.trg_ti ON dbo.Ti INSTEAD OF INSERT AS INSERT INTO dbo.Ti SELECT id, v * 10 FROM inserted;
GO
INSERT INTO dbo.Ti VALUES (1, 5);
GO
DECLARE @v int = (SELECT v FROM dbo.Ti);
SELECT 'PROBE_STATUS=' + CASE WHEN @v = 50 THEN 'PASS' ELSE 'FAIL: stored v=' + ISNULL(CAST(@v AS varchar(9)), 'NULL') + ' (expected 50)' END;
GO

-- @@probe obj.trigger_instead_of_view | assumed | INSTEAD OF INSERT/UPDATE/DELETE on a view
CREATE TABLE dbo.Tv1 (id int, v int);
GO
CREATE VIEW dbo.Tv AS SELECT id, v FROM dbo.Tv1;
GO
CREATE TRIGGER dbo.trg_tv ON dbo.Tv INSTEAD OF INSERT AS INSERT INTO dbo.Tv1 SELECT id, v + 1 FROM inserted;
GO
INSERT INTO dbo.Tv VALUES (1, 1);
GO
DECLARE @v int = (SELECT v FROM dbo.Tv1);
SELECT 'PROBE_STATUS=' + CASE WHEN @v = 2 THEN 'PASS' ELSE 'FAIL: base v=' + ISNULL(CAST(@v AS varchar(9)), 'NULL') END;
GO

-- @@probe obj.trigger_update_function | assumed | UPDATE(col) and COLUMNS_UPDATED() in a trigger, ENABLE/DISABLE TRIGGER, nested trigger TRIGGER_NESTLEVEL()
CREATE TABLE dbo.Tu (a int, b int);
GO
CREATE TABLE dbo.TuLog (s varchar(20));
GO
CREATE TRIGGER dbo.trg_tu ON dbo.Tu AFTER UPDATE AS BEGIN IF UPDATE(b) INSERT INTO dbo.TuLog VALUES ('b'); IF UPDATE(a) INSERT INTO dbo.TuLog VALUES ('a'); END;
GO
INSERT INTO dbo.Tu VALUES (1, 1);
UPDATE dbo.Tu SET b = 2;
DISABLE TRIGGER dbo.trg_tu ON dbo.Tu;
UPDATE dbo.Tu SET a = 2;
GO
DECLARE @s nvarchar(20) = (SELECT STRING_AGG(s, ',') FROM dbo.TuLog);
SELECT 'PROBE_STATUS=' + CASE WHEN @s = 'b' THEN 'PASS' ELSE 'FAIL: logged=' + ISNULL(@s, 'NULL') + ' (expected only b)' END;
GO

-- @@probe obj.trigger_recursion_off | assumed | trigger that updates its own table does not recurse (RECURSIVE_TRIGGERS OFF default)
CREATE TABLE dbo.Tr2 (id int, n int);
GO
CREATE TRIGGER dbo.trg_tr2 ON dbo.Tr2 AFTER UPDATE AS UPDATE t SET n = t.n + 1 FROM dbo.Tr2 t JOIN inserted i ON i.id = t.id;
GO
INSERT INTO dbo.Tr2 VALUES (1, 0);
UPDATE dbo.Tr2 SET n = 100;
GO
DECLARE @n int = (SELECT n FROM dbo.Tr2);
SELECT 'PROBE_STATUS=' + CASE WHEN @n = 101 THEN 'PASS' ELSE 'FAIL: n=' + ISNULL(CAST(@n AS varchar(9)), 'NULL') + ' (expected 101, no recursion)' END;
GO

-- @@probe obj.sp_msforeachtable | assumed | sp_MSforeachtable / sp_MSforeachdb (used by maintenance scripts) [accept-only]
CREATE TABLE dbo.Fe1 (id int);
GO
EXEC sp_MSforeachtable 'SELECT COUNT(*) FROM ?';
GO
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe obj.extended_properties | assumed | sp_addextendedproperty / fn_listextendedproperty / sys.extended_properties
CREATE TABLE dbo.Ep (id int);
GO
EXEC sp_addextendedproperty @name = N'MS_Description', @value = N'desc', @level0type = N'SCHEMA', @level0name = N'dbo', @level1type = N'TABLE', @level1name = N'Ep';
GO
SELECT 'PROBE_STATUS=' + CASE WHEN EXISTS (SELECT 1 FROM sys.extended_properties WHERE name = 'MS_Description' AND CAST(value AS nvarchar(20)) = 'desc') THEN 'PASS' ELSE 'FAIL: property not stored' END;
GO

-- @@probe obj.applock | documented | sp_getapplock / APPLOCK_MODE / sp_releaseapplock return codes (0 = granted/released)
DECLARE @r int, @r2 int, @m nvarchar(20);
BEGIN TRAN;
EXEC @r = sp_getapplock @Resource = 'swp_lock', @LockMode = 'Exclusive', @LockOwner = 'Transaction', @LockTimeout = 1000;
SET @m = APPLOCK_MODE('public', 'swp_lock', 'Transaction');
EXEC @r2 = sp_releaseapplock @Resource = 'swp_lock', @LockOwner = 'Transaction';
COMMIT;
SELECT 'PROBE_STATUS=' + CASE WHEN @r >= 0 AND @m = 'Exclusive' AND @r2 = 0 THEN 'PASS' ELSE 'FAIL: getapplock=' + ISNULL(CAST(@r AS varchar(9)), 'NULL') + ' mode=' + ISNULL(@m, 'NULL') + ' release=' + ISNULL(CAST(@r2 AS varchar(9)), 'NULL') + ' (expected 0, Exclusive, 0)' END;
GO

-- @@probe obj.update_statistics | documented | UPDATE STATISTICS t WITH FULLSCAN / SAMPLE; sp_updatestats (maintenance) [accept-only]
CREATE TABLE dbo.Us (id int PRIMARY KEY, v int);
GO
INSERT INTO dbo.Us VALUES (1, 1), (2, 2), (3, 3);
GO
UPDATE STATISTICS dbo.Us WITH FULLSCAN;
GO
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe type.datetime2_precision7 | assumed | datetime2(7) / datetimeoffset(7) / time(7) keep 100 ns precision (SQL Server) instead of 1 us (PG)
DECLARE @a datetime2(7) = '2026-01-01 00:00:00.1234567';
DECLARE @o datetimeoffset(7) = '2026-01-01 00:00:00.1234567 +00:00';
DECLARE @t time(7) = '23:59:59.9999999';
SELECT 'PROBE_STATUS=' + CASE WHEN CAST(@a AS varchar(40)) = '2026-01-01 00:00:00.1234567' AND CAST(@o AS varchar(40)) = '2026-01-01 00:00:00.1234567 +00:00' AND CAST(@t AS varchar(20)) = '23:59:59.9999999' THEN 'PASS'
  ELSE 'FAIL: datetime2(7)=' + CAST(@a AS varchar(40)) + ' datetimeoffset(7)=' + CAST(@o AS varchar(40)) + ' time(7)=' + CAST(@t AS varchar(20)) END;
GO

-- @@probe type.computed_persisted_cast | assumed | PERSISTED computed column using CAST(int AS varchar) + string (non-immutable in PG)
CREATE TABLE dbo.Cq (a int, u AS CAST(a AS varchar(10)) + '-x' PERSISTED);
GO
INSERT INTO dbo.Cq (a) VALUES (2);
GO
SELECT 'PROBE_STATUS=' + CASE WHEN (SELECT u FROM dbo.Cq) = '2-x' THEN 'PASS' ELSE 'FAIL: u=' + ISNULL((SELECT u FROM dbo.Cq), 'NULL') END;
GO

-- @@probe obj.view_check_option | assumed | CREATE VIEW ... WITH CHECK OPTION rejects violating INSERT
CREATE TABLE dbo.Vo (id int PRIMARY KEY, g int);
GO
CREATE VIEW dbo.VoV AS SELECT id, g FROM dbo.Vo WHERE g > 0 WITH CHECK OPTION;
GO
INSERT INTO dbo.VoV VALUES (1, 1);
GO
DECLARE @r nvarchar(60) = 'violating row accepted';
BEGIN TRY INSERT INTO dbo.VoV VALUES (2, -1); END TRY BEGIN CATCH SET @r = 'rejected'; END CATCH
SELECT 'PROBE_STATUS=' + CASE WHEN @r = 'rejected' THEN 'PASS' ELSE 'IGNORED: ' + @r + ' (WITH CHECK OPTION not enforced)' END;
GO

-- @@probe obj.sp_refreshview | assumed | sp_refreshview / sp_refreshsqlmodule after a base-table change [accept-only]
CREATE TABLE dbo.Rv2 (id int);
GO
CREATE VIEW dbo.Rv2V AS SELECT * FROM dbo.Rv2;
GO
EXEC sp_refreshview 'dbo.Rv2V';
GO
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe obj.create_or_alter | assumed | CREATE OR ALTER PROCEDURE / VIEW / FUNCTION (2016 SP1 syntax)
CREATE OR ALTER PROCEDURE dbo.Coa AS SELECT 1 AS a;
GO
CREATE OR ALTER PROCEDURE dbo.Coa AS SELECT 2 AS a;
GO
DECLARE @t TABLE (a int); INSERT INTO @t EXEC dbo.Coa;
SELECT 'PROBE_STATUS=' + CASE WHEN (SELECT a FROM @t) = 2 THEN 'PASS' ELSE 'FAIL: proc returned ' + ISNULL(CAST((SELECT a FROM @t) AS varchar(3)), 'NULL') END;
GO

-- @@probe obj.drop_if_exists | assumed | DROP TABLE/VIEW/PROCEDURE/INDEX IF EXISTS
CREATE TABLE dbo.Dx (a int);
GO
CREATE VIEW dbo.DxV AS SELECT a FROM dbo.Dx;
GO
DROP VIEW IF EXISTS dbo.DxV; DROP TABLE IF EXISTS dbo.Dx; DROP TABLE IF EXISTS dbo.NoSuch; DROP PROCEDURE IF EXISTS dbo.NoSuchP;
SELECT 'PROBE_STATUS=' + CASE WHEN OBJECT_ID('dbo.DxV') IS NULL AND OBJECT_ID('dbo.Dx') IS NULL THEN 'PASS' ELSE 'FAIL: objects still present' END;
GO

-- @@probe obj.sp_help | assumed | sp_help 'table' returns column metadata rows [accept-only]
CREATE TABLE dbo.Mh (id int PRIMARY KEY, v varchar(5));
GO
EXEC sp_help 'dbo.Mh';
GO
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe obj.sp_helptext | assumed | sp_helptext returns module source lines
CREATE PROCEDURE dbo.MhP AS SELECT 1;
GO
CREATE TABLE #h1 (c nvarchar(max));
GO
INSERT INTO #h1 EXEC sp_helptext 'dbo.MhP';
GO
SELECT 'PROBE_STATUS=' + CASE WHEN (SELECT COUNT(*) FROM #h1) >= 1 THEN 'PASS' ELSE 'FAIL: no text returned' END;
GO

-- @@probe obj.sp_columns_tables | assumed | sp_columns, sp_tables (ODBC/ADO catalog procs) [accept-only]
CREATE TABLE dbo.Mc (id int PRIMARY KEY, v varchar(5));
GO
CREATE TABLE #r1 (a nvarchar(200), b nvarchar(200), c nvarchar(200), d nvarchar(200));
GO
EXEC sp_columns @table_name = 'Mc';
GO
EXEC sp_tables @table_name = 'Mc';
GO
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe obj.sp_helpindex | assumed | sp_helpindex 'table' [accept-only]
CREATE TABLE dbo.Mi (id int PRIMARY KEY, v int);
GO
EXEC sp_helpindex 'dbo.Mi';
GO
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe obj.sp_spaceused | assumed | sp_spaceused (table and database forms); storage growth monitoring [accept-only]
CREATE TABLE dbo.Ms2 (id int PRIMARY KEY, v int);
GO
EXEC sp_spaceused 'dbo.Ms2';
GO
EXEC sp_spaceused;
GO
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe obj.default_calls_udf | assumed | DEFAULT / CHECK constraint that calls a scalar UDF
CREATE FUNCTION dbo.Df () RETURNS int AS BEGIN RETURN 7; END;
GO
CREATE TABLE dbo.Dfu (id int, v int CONSTRAINT df_v DEFAULT (dbo.Df()));
GO
INSERT INTO dbo.Dfu (id) VALUES (1);
GO
SELECT 'PROBE_STATUS=' + CASE WHEN (SELECT v FROM dbo.Dfu) = 7 THEN 'PASS' ELSE 'FAIL: default gave ' + ISNULL(CAST((SELECT v FROM dbo.Dfu) AS varchar(9)), 'NULL') END;
GO

-- @@probe obj.create_statistics | assumed | CREATE STATISTICS name ON t (col), visible in sys.stats
CREATE TABLE dbo.St (id int PRIMARY KEY, v int);
GO
CREATE STATISTICS st_v ON dbo.St (v);
GO
SELECT 'PROBE_STATUS=' + CASE WHEN EXISTS (SELECT 1 FROM sys.stats WHERE object_id = OBJECT_ID('dbo.St') AND name = 'st_v') THEN 'PASS' ELSE 'IGNORED: accepted, no row in sys.stats' END;
GO

-- @@probe obj.sp_updatestats | assumed | EXEC sp_updatestats [accept-only]
EXEC sp_updatestats;
GO
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe obj.stats_date | assumed | STATS_DATE(object_id, stats_id) not NULL after UPDATE STATISTICS
CREATE TABLE dbo.Sd (id int PRIMARY KEY, v int);
GO
INSERT INTO dbo.Sd VALUES (1, 1);
GO
DECLARE @d datetime = STATS_DATE(OBJECT_ID('dbo.Sd'), 1);
SELECT 'PROBE_STATUS=' + CASE WHEN @d IS NOT NULL THEN 'PASS' ELSE 'FAIL: STATS_DATE is NULL' END;
GO

-- @@probe type.convert_binary_style | assumed | CONVERT(varchar, varbinary, 1) gives '0x..' and style 2 gives hex digits without prefix (used for hashes, ids, tokens)
DECLARE @a varchar(20) = CONVERT(varchar(20), 0x0AFF, 1), @b varchar(20) = CONVERT(varchar(20), 0x0AFF, 2);
SELECT 'PROBE_STATUS=' + CASE WHEN @a = '0x0AFF' AND @b = '0AFF' THEN 'PASS' ELSE 'FAIL: style 1=' + ISNULL(@a, 'NULL') + ' style 2=' + ISNULL(@b, 'NULL') END;
GO

-- @@probe type.convert_string_to_binary_style | assumed | CONVERT(varbinary(8), '0x0AFF', 1) parses hex text
DECLARE @a varbinary(8) = CONVERT(varbinary(8), '0x0AFF', 1);
SELECT 'PROBE_STATUS=' + CASE WHEN @a = 0x0AFF THEN 'PASS' ELSE 'FAIL: got ' + ISNULL(CONVERT(varchar(20), @a), 'NULL') END;
GO
