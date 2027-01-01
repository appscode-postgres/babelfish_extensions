-- ALTER COLUMN and DROP COLUMN of a column that a WITH SCHEMABINDING view reads (also through another
-- schema bound view) are refused with errors 5074 and 4922, and change nothing.
CREATE TABLE sbv_t (id int PRIMARY KEY, a int NOT NULL, b varchar(10) NULL, free_col int NULL)
INSERT sbv_t VALUES (1, 10, 'x', 5)
GO
CREATE VIEW sbv_v1 WITH SCHEMABINDING AS SELECT id, a FROM dbo.sbv_t
GO
CREATE VIEW sbv_v2 WITH SCHEMABINDING AS SELECT id, a FROM dbo.sbv_v1
GO
CREATE VIEW sbv_plain AS SELECT id, b FROM sbv_t
GO
ALTER TABLE sbv_t ALTER COLUMN a bigint NOT NULL
GO
ALTER TABLE sbv_t DROP COLUMN a
GO
ALTER TABLE sbv_t ALTER COLUMN id bigint NOT NULL
GO
-- nothing changed
SELECT COLUMN_NAME, DATA_TYPE FROM INFORMATION_SCHEMA.COLUMNS WHERE TABLE_NAME = 'sbv_t' ORDER BY ORDINAL_POSITION
GO
SELECT id, a FROM sbv_v2
GO
-- a column that only a view without SCHEMABINDING reads, and a column no view reads
ALTER TABLE sbv_t ALTER COLUMN b varchar(30) NULL
GO
ALTER TABLE sbv_t ALTER COLUMN free_col bigint NULL
GO
SELECT COLUMN_NAME, DATA_TYPE FROM INFORMATION_SCHEMA.COLUMNS WHERE TABLE_NAME = 'sbv_t' ORDER BY ORDINAL_POSITION
GO
-- the refusal inside a transaction leaves the transaction usable
BEGIN TRAN
ALTER TABLE sbv_t ALTER COLUMN a bigint NOT NULL
GO
SELECT @@TRANCOUNT
GO
ROLLBACK
GO
-- once the views are gone the column can change
DROP VIEW sbv_v2
DROP VIEW sbv_v1
GO
ALTER TABLE sbv_t ALTER COLUMN a bigint NOT NULL
GO
DROP VIEW sbv_plain
DROP TABLE sbv_t
GO
