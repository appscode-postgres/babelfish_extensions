-- CREATE OR ALTER keeps a valid definition text; ALTER PROCEDURE may rename parameters and change table types;
-- ALTER of a table-valued function may change its columns; sp_refreshsqlmodule refreshes such a function.
CREATE TYPE apf_ids AS TABLE (id int)
GO
CREATE PROCEDURE apf_p @old_name int AS SELECT @old_name AS v
GO
ALTER PROCEDURE apf_p @new_name int, @extra int = 5 AS SELECT @new_name + @extra AS v
GO
EXEC apf_p @new_name = 1
GO
CREATE OR ALTER PROCEDURE apf_p @ids apf_ids READONLY AS SELECT COUNT(*) AS n FROM @ids
GO
DECLARE @x apf_ids
INSERT @x VALUES (1), (2), (3)
EXEC apf_p @ids = @x
GO
CREATE OR ALTER PROCEDURE apf_p2 AS SELECT 1
GO
CREATE OR ALTER FUNCTION apf_f() RETURNS int AS BEGIN RETURN 1 END
GO
-- the stored text says CREATE, in every spelling
SELECT LEFT(LTRIM(definition), 22) FROM sys.sql_modules WHERE object_id IN (OBJECT_ID(N'apf_p2'), OBJECT_ID(N'apf_f')) ORDER BY 1
GO
CREATE TABLE apf_t (id int, a int)
INSERT apf_t VALUES (1, 10)
GO
CREATE FUNCTION apf_tvf() RETURNS TABLE AS RETURN SELECT * FROM apf_t
GO
ALTER TABLE apf_t ADD b int NULL
GO
UPDATE apf_t SET b = 100
GO
EXEC sp_refreshsqlmodule N'apf_tvf'
GO
SELECT * FROM apf_tvf()
GO
ALTER FUNCTION apf_tvf() RETURNS TABLE AS RETURN SELECT id, b FROM apf_t
GO
SELECT * FROM apf_tvf()
GO
DROP FUNCTION apf_tvf
DROP FUNCTION apf_f
DROP PROCEDURE apf_p2
DROP PROCEDURE apf_p
DROP TABLE apf_t
DROP TYPE apf_ids
GO
