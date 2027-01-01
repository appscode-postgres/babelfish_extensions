-- Emulation of columnstore indexes by row storage (escape_hatch_index_columnstore)
GO

CREATE TABLE cs_strict (a int, b int)
GO

CREATE CLUSTERED COLUMNSTORE INDEX cs_strict_i ON cs_strict
GO

CREATE NONCLUSTERED COLUMNSTORE INDEX cs_strict_i ON cs_strict (a, b)
GO

CREATE COLUMNSTORE INDEX cs_strict_i ON cs_strict (a)
GO

CREATE TABLE cs_strict2 (a int, INDEX i CLUSTERED COLUMNSTORE)
GO

ALTER INDEX cs_strict_i ON cs_strict REBUILD
GO

ALTER INDEX ALL ON cs_strict REORGANIZE
GO

SELECT count(*) FROM sys.indexes WHERE object_id = OBJECT_ID('cs_strict') AND type <> 0
GO

SELECT set_config('babelfishpg_tsql.escape_hatch_index_columnstore', 'ignore', 'false')
GO

-- clustered, without options and with every option
GO

CREATE TABLE cs_cci (id int, d datetime, v nvarchar(100), amount decimal(18,4))
GO

INSERT INTO cs_cci VALUES (1, '2026-01-01', N'one', 1.5), (2, '2026-01-02', N'two', 2.5)
GO

CREATE CLUSTERED COLUMNSTORE INDEX cci ON cs_cci
GO

CREATE CLUSTERED COLUMNSTORE INDEX cci ON cs_cci WITH (DROP_EXISTING = ON)
GO

CREATE CLUSTERED COLUMNSTORE INDEX cci ON cs_cci WITH (DROP_EXISTING = ON, MAXDOP = 4)
GO

CREATE CLUSTERED COLUMNSTORE INDEX cci ON cs_cci WITH (DROP_EXISTING = ON, COMPRESSION_DELAY = 0)
GO

CREATE CLUSTERED COLUMNSTORE INDEX cci ON cs_cci WITH (DROP_EXISTING = ON, COMPRESSION_DELAY = 10 MINUTES)
GO

CREATE CLUSTERED COLUMNSTORE INDEX cci ON cs_cci WITH (DROP_EXISTING = ON, DATA_COMPRESSION = COLUMNSTORE)
GO

CREATE CLUSTERED COLUMNSTORE INDEX cci ON cs_cci WITH (DROP_EXISTING = ON, DATA_COMPRESSION = COLUMNSTORE_ARCHIVE)
GO

CREATE CLUSTERED COLUMNSTORE INDEX cci ON cs_cci ORDER (d, id) WITH (DROP_EXISTING = ON)
GO

CREATE CLUSTERED COLUMNSTORE INDEX cci ON cs_cci WITH (DROP_EXISTING = ON) ON [PRIMARY]
GO

CREATE CLUSTERED COLUMNSTORE INDEX cci ON dbo.cs_cci WITH (DROP_EXISTING = ON);
GO

DROP INDEX cci ON cs_cci
GO

CREATE CLUSTERED COLUMNSTORE INDEX cci ON cs_cci WITH (DROP_EXISTING = OFF, MAXDOP = 1)
GO

DROP INDEX cci ON cs_cci
GO

CREATE CLUSTERED COLUMNSTORE INDEX [cci] ON [dbo].[cs_cci] WITH (DROP_EXISTING = ON) ON [PRIMARY]
GO

SELECT name, type, type_desc, is_unique, is_padded, index_id FROM sys.indexes WHERE object_id = OBJECT_ID('cs_cci') ORDER BY index_id
GO

SELECT INDEXPROPERTY(OBJECT_ID('cs_cci'), 'cci', 'IsColumnstore'), INDEXPROPERTY(OBJECT_ID('cs_cci'), 'cci', 'IsClustered'), INDEXPROPERTY(OBJECT_ID('cs_cci'), 'cci', 'IsUnique'), INDEXPROPERTY(OBJECT_ID('cs_cci'), 'cci', 'IndexId')
GO

SELECT id, v, amount FROM cs_cci ORDER BY id
GO

SELECT index_id, column_id, key_ordinal FROM sys.index_columns WHERE object_id = OBJECT_ID('cs_cci')
GO

-- errors
GO

CREATE CLUSTERED COLUMNSTORE INDEX cci ON cs_cci
GO

CREATE CLUSTERED COLUMNSTORE INDEX cci2 ON cs_cci
GO

CREATE UNIQUE CLUSTERED COLUMNSTORE INDEX u ON cs_cci
GO

CREATE NONCLUSTERED COLUMNSTORE INDEX u ON cs_cci
GO

CREATE NONCLUSTERED COLUMNSTORE INDEX u ON cs_cci (nope)
GO

CREATE NONCLUSTERED COLUMNSTORE INDEX u ON cs_cci (id, id)
GO

CREATE CLUSTERED COLUMNSTORE INDEX u ON cs_nosuchtable
GO

SELECT count(*) FROM sys.indexes WHERE object_id = OBJECT_ID('cs_cci') AND type <> 0
GO

-- nonclustered
GO

CREATE TABLE cs_ncci (id int PRIMARY KEY, d datetime, v nvarchar(100), amount decimal(18,4))
GO

CREATE NONCLUSTERED COLUMNSTORE INDEX ncci ON cs_ncci (id, d, v, amount)
GO

CREATE NONCLUSTERED COLUMNSTORE INDEX ncci ON cs_ncci (id, d) WHERE amount > 10 WITH (DROP_EXISTING = ON, MAXDOP = 2, COMPRESSION_DELAY = 5, DATA_COMPRESSION = COLUMNSTORE_ARCHIVE) ON [PRIMARY]
GO

CREATE COLUMNSTORE INDEX ncci2 ON cs_ncci (d)
GO

CREATE NONCLUSTERED COLUMNSTORE INDEX ncci3 ON cs_ncci (id, v) ORDER (id)
GO

CREATE INDEX cs_ncci_bt ON cs_ncci (d, amount)
GO

SELECT name, type, type_desc, is_unique, is_primary_key, is_padded FROM sys.indexes WHERE object_id = OBJECT_ID('cs_ncci') AND name IN ('ncci', 'ncci2', 'ncci3', 'cs_ncci_bt') ORDER BY name
GO

-- DROP_EXISTING replaces a btree index but never a constraint
GO

CREATE NONCLUSTERED COLUMNSTORE INDEX cs_ncci_bt ON cs_ncci (d) WITH (DROP_EXISTING = ON)
GO

SELECT name, type FROM sys.indexes WHERE object_id = OBJECT_ID('cs_ncci') AND name = 'cs_ncci_bt'
GO

CREATE TABLE cs_pkn (id int CONSTRAINT cs_pkn_pk PRIMARY KEY NONCLUSTERED, x int)
GO

CREATE CLUSTERED COLUMNSTORE INDEX cs_pkn_pk ON cs_pkn WITH (DROP_EXISTING = ON)
GO

CREATE CLUSTERED COLUMNSTORE INDEX cci ON cs_pkn
GO
SELECT name, type, type_desc, is_primary_key, is_unique, index_id FROM sys.indexes WHERE object_id = OBJECT_ID('cs_pkn') ORDER BY index_id
GO

CREATE UNIQUE INDEX cs_pkn_u ON cs_pkn (x)
GO

INSERT INTO cs_pkn VALUES (1, 1), (2, 2)
GO

INSERT INTO cs_pkn VALUES (1, 3)
GO

INSERT INTO cs_pkn VALUES (3, 2)
GO

SELECT * FROM cs_pkn ORDER BY id
GO

-- ALTER INDEX
GO

ALTER INDEX cci ON cs_cci REORGANIZE
GO

ALTER INDEX cci ON cs_cci REORGANIZE WITH (COMPRESS_ALL_ROW_GROUPS = ON)
GO

ALTER INDEX cci ON dbo.cs_cci REBUILD
GO

ALTER INDEX [cci] ON [dbo].[cs_cci] REBUILD WITH (MAXDOP = 2, DATA_COMPRESSION = COLUMNSTORE_ARCHIVE);
GO

ALTER INDEX cci ON cs_cci REBUILD PARTITION = ALL
GO

ALTER INDEX ALL ON cs_cci REBUILD
GO

ALTER INDEX ALL ON cs_cci REORGANIZE
GO

ALTER INDEX nope ON cs_cci REBUILD
GO

ALTER INDEX cci ON cs_nosuchtable REBUILD
GO

ALTER INDEX cs_ncci_bt ON cs_ncci REBUILD
GO

-- ordinary indexes are not covered by the columnstore escape hatch
GO

ALTER INDEX ncci2 ON cs_cci REBUILD
GO

ALTER INDEX cs_pkn_u ON cs_pkn REBUILD
GO

ALTER INDEX cci ON cs_cci DISABLE
GO

CREATE TABLE cs_none (a int)
GO

ALTER INDEX ALL ON cs_none REBUILD
GO

CREATE PROCEDURE cs_p AS ALTER INDEX cci ON cs_cci REORGANIZE
GO

EXEC cs_p
GO

-- inline indexes
GO

CREATE TABLE cs_in1 (a int, b nvarchar(max), INDEX i CLUSTERED COLUMNSTORE)
GO

CREATE TABLE cs_in2 (a int, b int, INDEX i NONCLUSTERED COLUMNSTORE (a, b))
GO

CREATE TABLE cs_in3 (a int, b int INDEX i CLUSTERED COLUMNSTORE)
GO

CREATE TABLE cs_in4 (a int NOT NULL, b int, CONSTRAINT cs_in4_pk PRIMARY KEY NONCLUSTERED (a) INDEX i CLUSTERED COLUMNSTORE, INDEX j COLUMNSTORE (b) WHERE b > 0)
GO

CREATE TABLE cs_in5 (a int, b int, [index] int, INDEX [i] CLUSTERED COLUMNSTORE WITH (COMPRESSION_DELAY = 10, DATA_COMPRESSION = COLUMNSTORE) ON [PRIMARY]) ON [PRIMARY]
GO

CREATE TABLE cs_in6 (a int PRIMARY KEY NONCLUSTERED, b int, INDEX i CLUSTERED COLUMNSTORE ORDER (a))
GO

CREATE TABLE #cs_tmp (a int, b nvarchar(max), INDEX i CLUSTERED COLUMNSTORE)
GO

INSERT INTO #cs_tmp VALUES (1, REPLICATE(CAST(N'y' AS nvarchar(max)), 20000))
SELECT a, LEN(b) FROM #cs_tmp
GO

CREATE NONCLUSTERED COLUMNSTORE INDEX j ON #cs_tmp (a)
GO

ALTER INDEX j ON #cs_tmp REBUILD
GO

DROP TABLE #cs_tmp
GO

SELECT t.name, i.name, i.type, i.type_desc FROM sys.indexes i JOIN sys.tables t ON t.object_id = i.object_id WHERE t.name LIKE 'cs[_]in%' AND i.name IS NOT NULL ORDER BY t.name, i.name
GO

-- rejected inline forms leave no table behind
GO

CREATE TABLE cs_inbad (a int, INDEX i CLUSTERED COLUMNSTORE, INDEX j CLUSTERED COLUMNSTORE)
GO

CREATE TABLE cs_inbad (a int, INDEX i NONCLUSTERED COLUMNSTORE (nope))
GO

CREATE TABLE cs_inbad (a int, INDEX i UNIQUE CLUSTERED COLUMNSTORE)
GO

CREATE TABLE cs_inbad (a int, INDEX i CLUSTERED COLUMNSTORE, INDEX k (a))
GO

CREATE TABLE cs_inbad (a int, INDEX k (a))
GO

SELECT count(*) FROM sys.tables WHERE name = 'cs_inbad'
GO

DECLARE @t TABLE (a int, INDEX i CLUSTERED COLUMNSTORE)
GO

-- more columns than a btree allows, and values larger than a btree entry
GO

CREATE TABLE cs_wide (id int, c01 nvarchar(max), c02 nvarchar(max), c03 nvarchar(max), c04 nvarchar(max), c05 nvarchar(max), c06 nvarchar(max), c07 nvarchar(max), c08 nvarchar(max), c09 nvarchar(max), c10 nvarchar(max), c11 nvarchar(max), c12 nvarchar(max), c13 nvarchar(max), c14 nvarchar(max), c15 nvarchar(max), c16 nvarchar(max), c17 nvarchar(max), c18 nvarchar(max), c19 nvarchar(max), c20 nvarchar(max), c21 nvarchar(max), c22 nvarchar(max), c23 nvarchar(max), c24 nvarchar(max), c25 nvarchar(max), c26 nvarchar(max), c27 nvarchar(max), c28 nvarchar(max), c29 nvarchar(max), c30 nvarchar(max), c31 nvarchar(max), c32 nvarchar(max), c33 nvarchar(max), c34 nvarchar(max), c35 nvarchar(max), c36 nvarchar(max), c37 nvarchar(max), c38 nvarchar(max), c39 nvarchar(max), c40 nvarchar(max))
GO

CREATE NONCLUSTERED COLUMNSTORE INDEX wide ON cs_wide (c01, c02, c03, c04, c05, c06, c07, c08, c09, c10, c11, c12, c13, c14, c15, c16, c17, c18, c19, c20, c21, c22, c23, c24, c25, c26, c27, c28, c29, c30, c31, c32, c33, c34, c35, c36, c37, c38, c39, c40)
GO

CREATE TABLE cs_lob (a nvarchar(max), b varchar(max), c varbinary(max), d ntext, e xml, INDEX i CLUSTERED COLUMNSTORE)
GO

CREATE NONCLUSTERED COLUMNSTORE INDEX j ON cs_lob (a, b, c, d, e)
GO

INSERT INTO cs_wide VALUES (1, REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100), REPLICATE(N'x', 100))
GO

SET NOCOUNT ON
DECLARE @s varchar(max) = '', @i int = 0
WHILE @i < 400
BEGIN
    SET @s = @s + CAST(NEWID() AS varchar(36))
    SET @i = @i + 1
END
SET NOCOUNT OFF
INSERT INTO cs_wide (id, c01, c40) VALUES (2, @s, @s)
INSERT INTO cs_lob VALUES (@s, @s, CAST(@s AS varbinary(max)), @s, '<a/>')
UPDATE cs_lob SET a = @s + @s
GO

SELECT id, LEN(c01), LEN(c40) FROM cs_wide ORDER BY id
GO

SELECT LEN(a), LEN(b), DATALENGTH(c), DATALENGTH(d) FROM cs_lob
GO

-- same results as a plain table
GO

CREATE TABLE cs_plain (id int PRIMARY KEY, g int, v nvarchar(max), d date)
GO

CREATE TABLE cs_col (id int PRIMARY KEY NONCLUSTERED, g int, v nvarchar(max), d date, INDEX cci CLUSTERED COLUMNSTORE)
GO

CREATE NONCLUSTERED COLUMNSTORE INDEX ncci ON cs_col (g, d) WHERE g > 3
GO

CREATE TABLE cs_log (what varchar(10), n int)
GO

CREATE TRIGGER cs_col_trg ON cs_col AFTER INSERT, UPDATE, DELETE AS
INSERT INTO cs_log SELECT CASE WHEN EXISTS (SELECT 1 FROM inserted) THEN 'ins/upd' ELSE 'del' END, (SELECT count(*) FROM inserted) + (SELECT count(*) FROM deleted)
GO

SET NOCOUNT ON
DECLARE @i int = 0
WHILE @i < 500
BEGIN
    INSERT INTO cs_plain VALUES (@i, @i % 7, REPLICATE(N'v', @i % 50), DATEADD(day, @i % 90, '2026-01-01'))
    SET @i = @i + 1
END
INSERT INTO cs_col SELECT * FROM cs_plain
SET NOCOUNT OFF
GO

UPDATE cs_plain SET g = g + 1, v = v + N'u' WHERE id % 3 = 0
DELETE FROM cs_plain WHERE id % 11 = 0
GO

UPDATE cs_col SET g = g + 1, v = v + N'u' WHERE id % 3 = 0
DELETE FROM cs_col WHERE id % 11 = 0
GO
INSERT INTO cs_plain VALUES (10000, 100, N'late', '2026-06-01')
INSERT INTO cs_col VALUES (10000, 100, N'late', '2026-06-01')
GO
SELECT (SELECT count(*) FROM cs_plain), (SELECT count(*) FROM cs_col)
GO

SELECT count(*) FROM (SELECT * FROM cs_plain EXCEPT SELECT * FROM cs_col) x
GO

SELECT count(*) FROM (SELECT * FROM cs_col EXCEPT SELECT * FROM cs_plain) x
GO

SELECT g, count(*), sum(LEN(v)), min(d), max(d) FROM cs_col WHERE g > 3 GROUP BY g ORDER BY g
GO

SELECT what, sum(n) FROM cs_log GROUP BY what ORDER BY what
GO

-- foreign keys
GO

CREATE TABLE cs_parent (id int PRIMARY KEY NONCLUSTERED, INDEX cci CLUSTERED COLUMNSTORE)
GO

CREATE TABLE cs_child (id int, pid int REFERENCES cs_parent (id) ON DELETE CASCADE)
GO

CREATE CLUSTERED COLUMNSTORE INDEX cci ON cs_child
GO

INSERT INTO cs_parent VALUES (1), (2)
INSERT INTO cs_child VALUES (10, 1), (20, 2)
GO

INSERT INTO cs_child VALUES (30, 3)
GO

DELETE FROM cs_parent WHERE id = 1
GO

SELECT * FROM cs_child ORDER BY id
GO

-- columns can still be altered and dropped
GO

CREATE TABLE cs_alter (a int, b int, c int)
GO

CREATE NONCLUSTERED COLUMNSTORE INDEX i ON cs_alter (a, b)
GO

ALTER TABLE cs_alter ALTER COLUMN a bigint
GO

ALTER TABLE cs_alter DROP COLUMN b
GO

ALTER TABLE cs_alter ADD d int
GO

INSERT INTO cs_alter VALUES (1, 2, 3)
SELECT * FROM cs_alter
GO

SELECT name, type FROM sys.indexes WHERE object_id = OBJECT_ID('cs_alter') AND type <> 0
GO

EXEC sp_rename 'cs_alter.i', 'i_renamed', 'INDEX'
GO

SELECT name, type FROM sys.indexes WHERE object_id = OBJECT_ID('cs_alter') AND type <> 0
GO

TRUNCATE TABLE cs_alter
GO

DROP INDEX cs_alter.i_renamed
GO

SELECT name, type FROM sys.indexes WHERE object_id = OBJECT_ID('cs_alter') ORDER BY type
GO

-- partitioned table
GO

CREATE PARTITION FUNCTION cs_pf (int) AS RANGE RIGHT FOR VALUES (10, 20)
GO

CREATE PARTITION SCHEME cs_ps AS PARTITION cs_pf ALL TO ([PRIMARY])
GO

CREATE TABLE cs_part (a int, b nvarchar(max)) ON cs_ps (a)
GO

INSERT INTO cs_part VALUES (1, N'x'), (15, N'y'), (25, N'z')
GO

CREATE CLUSTERED COLUMNSTORE INDEX cci ON cs_part ON cs_ps (a)
GO

CREATE NONCLUSTERED COLUMNSTORE INDEX ncci ON cs_part (a, b) ON cs_ps (a)
GO

CREATE TABLE cs_part2 (a int, INDEX cci CLUSTERED COLUMNSTORE) ON cs_ps (a)
GO

INSERT INTO cs_part VALUES (5, REPLICATE(CAST(N'q' AS nvarchar(max)), 20000))
INSERT INTO cs_part2 VALUES (1), (100)
GO

UPDATE cs_part SET a = 30 WHERE a = 1
GO

SELECT a, LEN(b) FROM cs_part ORDER BY a
GO

SELECT a FROM cs_part2 ORDER BY a
GO
SELECT t.name, count(*) FROM sys.partitions p JOIN sys.tables t ON t.object_id = p.object_id WHERE t.name IN ('cs_part', 'cs_part2') AND p.index_id IN (0, 1) GROUP BY t.name ORDER BY t.name
GO

SELECT name, type, index_id FROM sys.indexes WHERE object_id = OBJECT_ID('cs_part') ORDER BY index_id
GO

ALTER INDEX ALL ON cs_part REBUILD PARTITION = 2
GO

-- rollback
GO

CREATE TABLE cs_tx (a int)
GO

BEGIN TRAN
CREATE CLUSTERED COLUMNSTORE INDEX cci ON cs_tx
SELECT name, type FROM sys.indexes WHERE object_id = OBJECT_ID('cs_tx')
ROLLBACK
GO

SELECT name, type FROM sys.indexes WHERE object_id = OBJECT_ID('cs_tx')
GO

BEGIN TRAN
CREATE TABLE cs_tx2 (a int, INDEX i CLUSTERED COLUMNSTORE)
ROLLBACK
GO

SELECT count(*) FROM sys.tables WHERE name = 'cs_tx2'
GO

CREATE CLUSTERED COLUMNSTORE INDEX cci ON cs_tx
GO

BEGIN TRAN
DROP INDEX cci ON cs_tx
ROLLBACK
GO

BEGIN TRAN
CREATE NONCLUSTERED COLUMNSTORE INDEX cci ON cs_tx (a) WITH (DROP_EXISTING = ON)
ROLLBACK
GO

SELECT name, type FROM sys.indexes WHERE object_id = OBJECT_ID('cs_tx') AND type <> 0
GO

BEGIN TRY
    CREATE CLUSTERED COLUMNSTORE INDEX cci2 ON cs_tx
END TRY
BEGIN CATCH
    SELECT ERROR_MESSAGE()
END CATCH
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'cci' AND object_id = OBJECT_ID('cs_tx'))
    CREATE CLUSTERED COLUMNSTORE INDEX cci ON cs_tx
ELSE
    SELECT 'exists'
GO

-- back to strict
GO

SELECT set_config('babelfishpg_tsql.escape_hatch_index_columnstore', 'strict', 'false')
GO

CREATE CLUSTERED COLUMNSTORE INDEX cci2 ON cs_none
GO

ALTER INDEX cci ON cs_cci REBUILD
GO

DROP PROCEDURE cs_p
GO

DROP TABLE cs_strict, cs_cci, cs_ncci, cs_pkn, cs_none
GO

DROP TABLE cs_in1, cs_in2, cs_in3, cs_in4, cs_in5, cs_in6
GO

DROP TABLE cs_wide, cs_lob, cs_plain, cs_col, cs_log, cs_child, cs_parent, cs_alter, cs_tx
GO

DROP TABLE cs_part, cs_part2
GO

DROP PARTITION SCHEME cs_ps
GO

DROP PARTITION FUNCTION cs_pf
GO
