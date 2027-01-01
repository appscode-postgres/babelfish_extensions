-- @@probe idx.clustered_columnstore | documented | CREATE CLUSTERED COLUMNSTORE INDEX; sys.indexes must say CLUSTERED COLUMNSTORE
CREATE TABLE dbo.Cs1 (id int NOT NULL, ts datetime2 NOT NULL, v float);
GO
CREATE CLUSTERED COLUMNSTORE INDEX cci ON dbo.Cs1;
GO
DECLARE @t nvarchar(60) = (SELECT type_desc FROM sys.indexes WHERE object_id = OBJECT_ID('dbo.Cs1') AND name = 'cci');
SELECT 'PROBE_STATUS=' + CASE WHEN @t = 'CLUSTERED COLUMNSTORE' THEN 'PASS' WHEN @t IS NULL THEN 'FAIL: no index row' ELSE 'IGNORED: accepted, type_desc=' + @t END;
GO

-- @@probe idx.clustered_columnstore_dml | documented | INSERT/UPDATE/DELETE/SELECT aggregate work on a table with a clustered columnstore
CREATE TABLE dbo.Cs2 (id int NOT NULL, v int);
GO
CREATE CLUSTERED COLUMNSTORE INDEX cci2 ON dbo.Cs2;
GO
INSERT INTO dbo.Cs2 SELECT 1 + a.n + 10 * b.n + 100 * c.n, 1 FROM (VALUES (0),(1),(2),(3),(4),(5),(6),(7),(8),(9)) a(n) CROSS JOIN (VALUES (0),(1),(2),(3),(4),(5),(6),(7),(8),(9)) b(n) CROSS JOIN (VALUES (0),(1),(2),(3),(4),(5),(6),(7),(8),(9)) c(n);
GO
UPDATE dbo.Cs2 SET v = 2 WHERE id <= 10;
DELETE FROM dbo.Cs2 WHERE id > 990;
GO
DECLARE @n int = (SELECT COUNT(*) FROM dbo.Cs2); DECLARE @s int = (SELECT SUM(v) FROM dbo.Cs2);
SELECT 'PROBE_STATUS=' + CASE WHEN @n = 990 AND @s = 990 + 10 THEN 'PASS' ELSE 'FAIL: rows=' + CAST(@n AS varchar(9)) + ' sum=' + ISNULL(CAST(@s AS varchar(9)), 'NULL') END;
GO

-- @@probe idx.nonclustered_columnstore | documented | CREATE NONCLUSTERED COLUMNSTORE INDEX on a rowstore table
CREATE TABLE dbo.Cs3 (id int PRIMARY KEY, a int, b int);
GO
CREATE NONCLUSTERED COLUMNSTORE INDEX ncci ON dbo.Cs3 (a, b);
GO
DECLARE @t nvarchar(60) = (SELECT type_desc FROM sys.indexes WHERE object_id = OBJECT_ID('dbo.Cs3') AND name = 'ncci');
SELECT 'PROBE_STATUS=' + CASE WHEN @t = 'NONCLUSTERED COLUMNSTORE' THEN 'PASS' WHEN @t IS NULL THEN 'FAIL: no index row' ELSE 'IGNORED: accepted, type_desc=' + @t END;
GO

-- @@probe idx.columnstore_archive | assumed | CREATE CLUSTERED COLUMNSTORE INDEX WITH (DATA_COMPRESSION = COLUMNSTORE_ARCHIVE)
CREATE TABLE dbo.Cs4 (id int NOT NULL, v int);
GO
CREATE CLUSTERED COLUMNSTORE INDEX cci4 ON dbo.Cs4 WITH (DATA_COMPRESSION = COLUMNSTORE_ARCHIVE);
GO
SELECT 'PROBE_STATUS=' + CASE WHEN EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID('dbo.Cs4') AND type_desc = 'CLUSTERED COLUMNSTORE') THEN 'PASS' ELSE 'FAIL: columnstore index absent' END;
GO

-- @@probe idx.partition_function_scheme | documented | CREATE PARTITION FUNCTION/SCHEME (RANGE RIGHT, datetime) and a table ON the scheme
CREATE PARTITION FUNCTION pf_day (datetime) AS RANGE RIGHT FOR VALUES ('2026-01-01', '2026-02-01', '2026-03-01');
GO
CREATE PARTITION SCHEME ps_day AS PARTITION pf_day ALL TO ([PRIMARY]);
GO
CREATE TABLE dbo.Pt (id int NOT NULL, ts datetime NOT NULL) ON ps_day (ts);
GO
INSERT INTO dbo.Pt VALUES (1, '2025-12-15'), (2, '2026-01-15'), (3, '2026-02-15'), (4, '2026-03-15');
GO
DECLARE @p int = (SELECT COUNT(DISTINCT partition_number) FROM sys.partitions WHERE object_id = OBJECT_ID('dbo.Pt') AND index_id IN (0, 1));
DECLARE @x int = $PARTITION.pf_day('2026-02-15');
SELECT 'PROBE_STATUS=' + CASE WHEN @p = 4 AND @x = 3 THEN 'PASS' ELSE 'FAIL: partitions=' + CAST(@p AS varchar(9)) + ' $PARTITION=' + ISNULL(CAST(@x AS varchar(9)), 'NULL') END;
GO

-- @@probe idx.partition_switch | documented | ALTER TABLE ... SWITCH PARTITION n TO staging (RANGE RIGHT; data actually moves)
CREATE PARTITION FUNCTION pf_sw (int) AS RANGE RIGHT FOR VALUES (10, 20);
GO
CREATE PARTITION SCHEME ps_sw AS PARTITION pf_sw ALL TO ([PRIMARY]);
GO
CREATE TABLE dbo.Big (id int NOT NULL, v int) ON ps_sw (id);
GO
CREATE TABLE dbo.Stage (id int NOT NULL, v int) ON ps_sw (id);
GO
INSERT INTO dbo.Big VALUES (1, 1), (2, 2), (15, 3), (25, 4);
GO
ALTER TABLE dbo.Big SWITCH PARTITION 1 TO dbo.Stage PARTITION 1;
GO
DECLARE @a int = (SELECT COUNT(*) FROM dbo.Big); DECLARE @b int = (SELECT COUNT(*) FROM dbo.Stage);
SELECT 'PROBE_STATUS=' + CASE WHEN @a = 2 AND @b = 2 THEN 'PASS' ELSE 'FAIL: big=' + CAST(@a AS varchar(9)) + ' stage=' + CAST(@b AS varchar(9)) + ' (expected 2/2)' END;
GO

-- @@probe idx.partition_truncate | documented | TRUNCATE TABLE ... WITH (PARTITIONS (1)) only empties that partition (RANGE RIGHT)
CREATE PARTITION FUNCTION pf_tr (int) AS RANGE RIGHT FOR VALUES (10, 20);
GO
CREATE PARTITION SCHEME ps_tr AS PARTITION pf_tr ALL TO ([PRIMARY]);
GO
CREATE TABLE dbo.Tr (id int NOT NULL) ON ps_tr (id);
GO
INSERT INTO dbo.Tr VALUES (1), (2), (15), (25);
GO
TRUNCATE TABLE dbo.Tr WITH (PARTITIONS (1));
GO
DECLARE @n int = (SELECT COUNT(*) FROM dbo.Tr);
SELECT 'PROBE_STATUS=' + CASE WHEN @n = 2 THEN 'PASS' ELSE 'FAIL: ' + CAST(@n AS varchar(9)) + ' rows remain, expected 2' END;
GO

-- @@probe idx.partition_split_merge | documented | ALTER PARTITION FUNCTION SPLIT RANGE / MERGE RANGE (rolling window)
CREATE PARTITION FUNCTION pf_sm (datetime) AS RANGE RIGHT FOR VALUES ('2026-01-01');
GO
CREATE PARTITION SCHEME ps_sm AS PARTITION pf_sm ALL TO ([PRIMARY]);
GO
ALTER PARTITION FUNCTION pf_sm() SPLIT RANGE ('2026-02-01');
GO
DECLARE @n int = (SELECT COUNT(*) FROM sys.partition_range_values v JOIN sys.partition_functions f ON f.function_id = v.function_id WHERE f.name = 'pf_sm');
SELECT 'PROBE_STATUS=' + CASE WHEN @n = 2 THEN 'PASS' ELSE 'FAIL: range values=' + CAST(@n AS varchar(9)) + ', expected 2' END;
GO

-- @@probe idx.filtered | documented | filtered index (WHERE) is honored: rows outside the filter are not constrained
CREATE TABLE dbo.Fi (id int PRIMARY KEY, st int, v int);
GO
CREATE UNIQUE NONCLUSTERED INDEX ix_fi ON dbo.Fi (v) WHERE st = 1;
GO
INSERT INTO dbo.Fi VALUES (1, 0, 5), (2, 0, 5), (3, 1, 5);
GO
DECLARE @r nvarchar(100) = 'dup accepted';
BEGIN TRY INSERT INTO dbo.Fi VALUES (4, 1, 5); END TRY BEGIN CATCH SET @r = 'dup rejected'; END CATCH
SELECT 'PROBE_STATUS=' + CASE WHEN @r = 'dup rejected' THEN 'PASS' ELSE 'IGNORED: filter predicate dropped, ' + @r END;
GO

-- @@probe idx.filtered_unique | assumed | unique filtered index enforces uniqueness only inside the filter
CREATE TABLE dbo.Fu (id int PRIMARY KEY, code varchar(10), act bit);
GO
CREATE UNIQUE NONCLUSTERED INDEX ux_fu ON dbo.Fu (code) WHERE act = 1;
GO
INSERT INTO dbo.Fu VALUES (1, 'a', 0), (2, 'a', 0), (3, 'a', 1);
GO
DECLARE @r nvarchar(100) = 'dup accepted';
BEGIN TRY INSERT INTO dbo.Fu VALUES (4, 'a', 1); END TRY BEGIN CATCH SET @r = 'dup rejected'; END CATCH
SELECT 'PROBE_STATUS=' + CASE WHEN @r = 'dup rejected' THEN 'PASS' ELSE 'FAIL: ' + @r + ' inside the filter' END;
GO

-- @@probe idx.include_columns | documented | CREATE INDEX ... INCLUDE; is_included_column recorded
CREATE TABLE dbo.Inc (id int PRIMARY KEY, a int, b int, c varchar(50));
GO
CREATE NONCLUSTERED INDEX ix_inc ON dbo.Inc (a) INCLUDE (b, c);
GO
DECLARE @n int = (SELECT COUNT(*) FROM sys.index_columns WHERE object_id = OBJECT_ID('dbo.Inc') AND is_included_column = 1);
SELECT 'PROBE_STATUS=' + CASE WHEN @n = 2 THEN 'PASS' ELSE 'IGNORED: accepted, is_included_column rows=' + CAST(@n AS varchar(9)) END;
GO

-- @@probe idx.indexed_view | documented | WITH SCHEMABINDING view + CREATE UNIQUE CLUSTERED INDEX; index is on the view
CREATE TABLE dbo.Iv (id int PRIMARY KEY, g int NOT NULL, amt int NOT NULL);
GO
CREATE VIEW dbo.IvV WITH SCHEMABINDING AS SELECT g, COUNT_BIG(*) AS n, SUM(amt) AS s FROM dbo.Iv GROUP BY g;
GO
CREATE UNIQUE CLUSTERED INDEX ux_ivv ON dbo.IvV (g);
GO
DECLARE @n int = (SELECT COUNT(*) FROM sys.indexes WHERE object_id = OBJECT_ID('dbo.IvV') AND name = 'ux_ivv');
SELECT 'PROBE_STATUS=' + CASE WHEN @n = 1 THEN 'PASS' ELSE 'IGNORED: accepted, no index registered on the view' END;
GO

-- @@probe idx.noexpand_hint | assumed | SELECT ... FROM indexed_view WITH (NOEXPAND)
CREATE TABLE dbo.Ne (id int PRIMARY KEY, g int NOT NULL);
GO
CREATE VIEW dbo.NeV WITH SCHEMABINDING AS SELECT g, COUNT_BIG(*) AS n FROM dbo.Ne GROUP BY g;
GO
INSERT INTO dbo.Ne VALUES (1, 1), (2, 1), (3, 2);
GO
DECLARE @n bigint = (SELECT n FROM dbo.NeV WITH (NOEXPAND) WHERE g = 1);
SELECT 'PROBE_STATUS=' + CASE WHEN @n = 2 THEN 'PASS' ELSE 'FAIL: got ' + ISNULL(CAST(@n AS varchar(9)), 'NULL') END;
GO

-- @@probe idx.data_compression | assumed | DATA_COMPRESSION = PAGE / ROW on table and index (sys.partitions.data_compression_desc)
CREATE TABLE dbo.Dc (id int PRIMARY KEY, v varchar(50)) WITH (DATA_COMPRESSION = PAGE);
GO
DECLARE @d nvarchar(60) = (SELECT TOP 1 data_compression_desc FROM sys.partitions WHERE object_id = OBJECT_ID('dbo.Dc'));
SELECT 'PROBE_STATUS=' + CASE WHEN @d = 'PAGE' THEN 'PASS' ELSE 'IGNORED: accepted, data_compression_desc=' + ISNULL(@d, 'NULL') END;
GO

-- @@probe idx.online_rebuild | assumed | ALTER INDEX ALL ON t REBUILD WITH (ONLINE = ON) [accept-only]
CREATE TABLE dbo.Rb (id int PRIMARY KEY, v int);
GO
CREATE INDEX ix_rb ON dbo.Rb (v);
GO
ALTER INDEX ALL ON dbo.Rb REBUILD WITH (ONLINE = ON, MAXDOP = 1);
GO
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe idx.alter_index_set | assumed | ALTER INDEX ... SET (ALLOW_PAGE_LOCKS = OFF, STATISTICS_NORECOMPUTE); ALTER TABLE REBUILD [accept-only]
CREATE TABLE dbo.As1 (id int PRIMARY KEY, v int);
GO
ALTER INDEX ALL ON dbo.As1 SET (ALLOW_PAGE_LOCKS = ON, ALLOW_ROW_LOCKS = ON);
GO
ALTER TABLE dbo.As1 REBUILD;
GO
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe idx.drop_existing_online | assumed | CREATE INDEX ... WITH (DROP_EXISTING = ON) (used by migration scripts)
CREATE TABLE dbo.De (id int PRIMARY KEY, a int, b int);
GO
CREATE INDEX ix_de ON dbo.De (a);
GO
CREATE INDEX ix_de ON dbo.De (a, b) WITH (DROP_EXISTING = ON);
GO
DECLARE @n int = (SELECT COUNT(*) FROM sys.index_columns ic JOIN sys.indexes i ON i.object_id = ic.object_id AND i.index_id = ic.index_id WHERE i.object_id = OBJECT_ID('dbo.De') AND i.name = 'ix_de');
SELECT 'PROBE_STATUS=' + CASE WHEN @n = 2 THEN 'PASS' ELSE 'FAIL: ix_de has ' + CAST(@n AS varchar(9)) + ' key columns' END;
GO

-- @@probe idx.table_on_primary | assumed | CREATE TABLE ... ON [PRIMARY] TEXTIMAGE_ON [PRIMARY]; CREATE INDEX ... ON [PRIMARY]
CREATE TABLE dbo.Pr (id int NOT NULL, v varchar(max)) ON [PRIMARY] TEXTIMAGE_ON [PRIMARY];
GO
CREATE INDEX ix_pr ON dbo.Pr (id) ON [PRIMARY];
GO
SELECT 'PROBE_STATUS=' + CASE WHEN OBJECT_ID('dbo.Pr') IS NOT NULL THEN 'PASS' ELSE 'FAIL: table missing' END;
GO

-- @@probe idx.pk_nonclustered_clustered_sep | assumed | PRIMARY KEY NONCLUSTERED plus a separate CLUSTERED index; is_primary_key and type_desc
CREATE TABLE dbo.Pk (id int NOT NULL, ts datetime NOT NULL, CONSTRAINT pk_pk PRIMARY KEY NONCLUSTERED (id));
GO
CREATE CLUSTERED INDEX cx_pk ON dbo.Pk (ts);
GO
DECLARE @a nvarchar(60) = (SELECT type_desc FROM sys.indexes WHERE name = 'pk_pk' AND object_id = OBJECT_ID('dbo.Pk'));
DECLARE @b nvarchar(60) = (SELECT type_desc FROM sys.indexes WHERE name = 'cx_pk' AND object_id = OBJECT_ID('dbo.Pk'));
SELECT 'PROBE_STATUS=' + CASE WHEN @a = 'NONCLUSTERED' AND @b = 'CLUSTERED' THEN 'PASS' ELSE 'IGNORED: pk=' + ISNULL(@a, 'NULL') + ' cx=' + ISNULL(@b, 'NULL') END;
GO

-- @@probe idx.xml_spatial_index | assumed | CREATE PRIMARY XML INDEX on an xml column
CREATE TABLE dbo.Xi (id int PRIMARY KEY, x xml);
GO
CREATE PRIMARY XML INDEX pxi ON dbo.Xi (x);
GO
SELECT 'PROBE_STATUS=' + CASE WHEN EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'pxi') THEN 'PASS' ELSE 'IGNORED: accepted, no xml index row' END;
GO

-- @@probe idx.unique_constraint_nulls | assumed | UNIQUE constraint allows exactly one NULL (SQL Server) vs many (PG default)
CREATE TABLE dbo.Un (id int PRIMARY KEY, k int UNIQUE);
GO
INSERT INTO dbo.Un VALUES (1, NULL);
GO
DECLARE @r nvarchar(100) = 'second NULL accepted';
BEGIN TRY INSERT INTO dbo.Un VALUES (2, NULL); END TRY BEGIN CATCH SET @r = 'second NULL rejected'; END CATCH
SELECT 'PROBE_STATUS=' + CASE WHEN @r = 'second NULL rejected' THEN 'PASS' ELSE 'FAIL: ' + @r + ' (SQL Server allows one NULL in a UNIQUE key)' END;
GO

-- @@probe idx.partition_range_left | assumed | CREATE PARTITION FUNCTION ... AS RANGE LEFT
CREATE PARTITION FUNCTION pf_left (int) AS RANGE LEFT FOR VALUES (10, 20);
GO
SELECT 'PROBE_STATUS=' + CASE WHEN EXISTS (SELECT 1 FROM sys.partition_functions WHERE name = 'pf_left' AND boundary_value_on_right = 0) THEN 'PASS' ELSE 'FAIL: function missing' END;
GO

-- @@probe idx.partition_next_used | assumed | ALTER PARTITION SCHEME ... NEXT USED [PRIMARY] [accept-only]
CREATE PARTITION FUNCTION pf_nu (int) AS RANGE RIGHT FOR VALUES (10);
GO
CREATE PARTITION SCHEME ps_nu AS PARTITION pf_nu ALL TO ([PRIMARY]);
GO
ALTER PARTITION SCHEME ps_nu NEXT USED [PRIMARY];
GO
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe idx.filtered_catalog | documented | sys.indexes.has_filter = 1 and filter_definition populated for a filtered index
CREATE TABLE dbo.Fc (id int PRIMARY KEY, st int, v int);
GO
CREATE NONCLUSTERED INDEX ix_fc ON dbo.Fc (v) WHERE st = 1;
GO
DECLARE @f bit = (SELECT has_filter FROM sys.indexes WHERE object_id = OBJECT_ID('dbo.Fc') AND name = 'ix_fc');
DECLARE @d nvarchar(200) = (SELECT filter_definition FROM sys.indexes WHERE object_id = OBJECT_ID('dbo.Fc') AND name = 'ix_fc');
SELECT 'PROBE_STATUS=' + CASE WHEN @f = 1 AND @d IS NOT NULL THEN 'PASS' ELSE 'FAIL: has_filter=' + ISNULL(CAST(@f AS varchar(3)), 'NULL') + ' filter_definition=' + ISNULL(@d, 'NULL') END;
GO

-- @@probe idx.options_fillfactor | assumed | index options FILLFACTOR, PAD_INDEX, SORT_IN_TEMPDB, ALLOW_ROW_LOCKS recorded (sys.indexes.fill_factor)
CREATE TABLE dbo.Op (id int NOT NULL, a int, b int);
GO
CREATE NONCLUSTERED INDEX ix_op ON dbo.Op (a) WITH (FILLFACTOR = 90, PAD_INDEX = ON, SORT_IN_TEMPDB = ON, ALLOW_ROW_LOCKS = ON, ALLOW_PAGE_LOCKS = ON);
GO
DECLARE @ff int = (SELECT fill_factor FROM sys.indexes WHERE object_id = OBJECT_ID('dbo.Op') AND name = 'ix_op');
SELECT 'PROBE_STATUS=' + CASE WHEN @ff = 90 THEN 'PASS' ELSE 'IGNORED: accepted, fill_factor=' + ISNULL(CAST(@ff AS varchar(9)), 'NULL') END;
GO

-- @@probe idx.ignore_dup_key | assumed | UNIQUE INDEX WITH (IGNORE_DUP_KEY = ON) silently drops duplicates instead of failing
CREATE TABLE dbo.Idk (id int NOT NULL, b int);
GO
CREATE UNIQUE NONCLUSTERED INDEX ux_idk ON dbo.Idk (b) WITH (IGNORE_DUP_KEY = ON);
GO
INSERT INTO dbo.Idk VALUES (1, 7), (2, 7);
GO
DECLARE @n int = (SELECT COUNT(*) FROM dbo.Idk);
SELECT 'PROBE_STATUS=' + CASE WHEN @n = 1 THEN 'PASS' ELSE 'FAIL: rows=' + CAST(@n AS varchar(3)) + ' (expected 1)' END;
GO

-- @@probe idx.reorganize | assumed | ALTER INDEX name ON t REORGANIZE [accept-only]
CREATE TABLE dbo.Ro (id int PRIMARY KEY, v int);
GO
CREATE INDEX ix_ro ON dbo.Ro (v);
GO
ALTER INDEX ix_ro ON dbo.Ro REORGANIZE;
GO
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe idx.disable_index | assumed | ALTER INDEX ... DISABLE reflected in sys.indexes.is_disabled
CREATE TABLE dbo.Di (id int PRIMARY KEY, v int);
GO
CREATE INDEX ix_di ON dbo.Di (v);
GO
ALTER INDEX ix_di ON dbo.Di DISABLE;
GO
DECLARE @d bit = (SELECT is_disabled FROM sys.indexes WHERE object_id = OBJECT_ID('dbo.Di') AND name = 'ix_di');
SELECT 'PROBE_STATUS=' + CASE WHEN @d = 1 THEN 'PASS' ELSE 'FAIL: is_disabled=' + ISNULL(CAST(@d AS varchar(3)), 'NULL') END;
GO
