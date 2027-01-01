-- ADD COLUMN ... DEFAULT: existing rows stay NULL unless the column is NOT NULL or WITH VALUES is given
CREATE TABLE apps_wv (a int)
GO
INSERT INTO apps_wv VALUES (1), (2)
GO
ALTER TABLE apps_wv ADD v int CONSTRAINT DF_apps_wv_v DEFAULT 7 WITH VALUES
GO
ALTER TABLE apps_wv ADD n int DEFAULT 5
GO
ALTER TABLE apps_wv ADD nn int NOT NULL DEFAULT 6
GO
ALTER TABLE apps_wv ADD CONSTRAINT DF_apps_wv_named DEFAULT 8 FOR a
GO
ALTER TABLE apps_wv ADD c1 int DEFAULT 1, c2 varchar(5) DEFAULT 'x' WITH VALUES, c3 int NULL DEFAULT 3
GO
SELECT a, v, n, nn, c1, c2, c3 FROM apps_wv ORDER BY a
GO
-- the default is there for new rows
INSERT INTO apps_wv (a) VALUES (3)
GO
SELECT a, v, n, nn, c1, c2, c3 FROM apps_wv ORDER BY a
GO
SELECT COUNT(*) FROM sys.default_constraints WHERE parent_object_id = OBJECT_ID('apps_wv')
GO
DROP TABLE apps_wv
GO
