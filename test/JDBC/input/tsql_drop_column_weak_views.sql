-- DROP COLUMN of a column that a view reads: the view stays (T-SQL allows it) and fails when it is used;
-- sp_refreshview and sp_refreshsqlmodule bind "SELECT *" again.
EXEC sp_babelfish_configure 'babelfishpg_tsql.weak_view_binding', 'on'
GO
CREATE TABLE dcw_t (id int PRIMARY KEY, a int, b int)
INSERT dcw_t VALUES (1, 10, 100)
GO
CREATE VIEW dcw_v AS SELECT id, a FROM dcw_t
GO
CREATE VIEW dcw_star AS SELECT * FROM dcw_t
GO
SELECT * FROM dcw_star
GO
ALTER TABLE dcw_t ADD c int NULL
GO
UPDATE dcw_t SET c = 1000
GO
-- the view still shows the old column list until it is refreshed
SELECT * FROM dcw_star
GO
EXEC sp_refreshview N'dcw_star'
GO
SELECT * FROM dcw_star
GO
EXEC sp_refreshsqlmodule N'dcw_star'
GO
SELECT * FROM dcw_star
GO
-- a leading comment that says the word view does not confuse the refresh
CREATE OR ALTER VIEW dcw_star AS
/* this view reads everything */
SELECT * FROM dcw_t
GO
EXEC sp_refreshview N'dcw_star'
GO
SELECT * FROM dcw_star
GO
-- an unknown name
EXEC sp_refreshview N'dcw_nothere'
GO
ALTER TABLE dcw_t DROP COLUMN a
GO
SELECT id FROM dcw_v
GO
DROP VIEW dcw_v
DROP VIEW dcw_star
DROP TABLE dcw_t
GO
EXEC sp_babelfish_configure 'babelfishpg_tsql.weak_view_binding', 'off'
GO
