-- MERGE into a CTE, UPDATE and DELETE of a CTE, and MERGE TOP lock the rows they change first; the
-- statements work the same in the places a statement can be: variables in the WITH clause and the ON
-- condition, a procedure that runs twice, TRY/CATCH, an explicit transaction, composed with OUTPUT INTO.
CREATE TABLE lf_t (id int PRIMARY KEY, v int, grp int)
INSERT lf_t VALUES (1, 10, 1), (2, 20, 1), (3, 30, 2)
GO
DECLARE @g int = 1, @add int = 100
WITH c AS (SELECT id, v FROM lf_t WHERE grp = @g)
UPDATE c SET v += @add WHERE id = 1
SELECT @@ROWCOUNT
SELECT id, v FROM lf_t ORDER BY id
GO
CREATE PROCEDURE lf_p @g int, @id int AS
BEGIN
    WITH c AS (SELECT id, v, grp FROM lf_t WHERE grp = @g)
    MERGE c USING (VALUES (@id, 1), (9, 9)) s(id, v) ON c.id = s.id
    WHEN MATCHED THEN UPDATE SET v = c.v + s.v
    WHEN NOT MATCHED THEN INSERT (id, v, grp) VALUES (s.id, s.v, @g)
    WHEN NOT MATCHED BY SOURCE AND c.id = 2 THEN DELETE
    OUTPUT $action, inserted.id, inserted.v, deleted.v;
END
GO
EXEC lf_p 1, 1
GO
SELECT id, v, grp FROM lf_t ORDER BY id
GO
EXEC lf_p 1, 1
GO
SELECT id, v, grp FROM lf_t ORDER BY id
GO
BEGIN TRY
    BEGIN TRAN
    WITH c AS (SELECT id, v FROM lf_t WHERE grp = 1)
    DELETE c OUTPUT deleted.id WHERE id = 1
    SELECT @@TRANCOUNT
    RAISERROR('stop', 16, 1)
    COMMIT
END TRY
BEGIN CATCH
    ROLLBACK
    SELECT ERROR_MESSAGE(), @@TRANCOUNT
END CATCH
GO
SELECT id, v, grp FROM lf_t ORDER BY id
GO
-- MERGE TOP (n) into a table
MERGE TOP (1) lf_t AS t USING (VALUES (1, 1), (3, 3)) s(id, v) ON t.id = s.id
WHEN MATCHED THEN UPDATE SET v = t.v + s.v;
SELECT @@ROWCOUNT
GO
SELECT id, v, grp FROM lf_t ORDER BY id
GO
-- TOP in the CTE and compound assignments
WITH c AS (SELECT TOP (1) id, v FROM lf_t ORDER BY id)
UPDATE c SET v *= 2
GO
SELECT id, v, grp FROM lf_t ORDER BY id
GO
-- composed: the rows of the MERGE go on into a table
CREATE TABLE lf_log (act nvarchar(10), id int, v int)
GO
INSERT lf_log (act, id, v)
SELECT x.a, x.id, x.v FROM (
    WITH c AS (SELECT id, v, grp FROM lf_t WHERE grp = 1)
    MERGE c USING (VALUES (1, 5), (7, 7)) s(id, v) ON c.id = s.id
    WHEN MATCHED THEN UPDATE SET v = c.v + s.v
    WHEN NOT MATCHED THEN INSERT (id, v, grp) VALUES (s.id, s.v, 1)
    OUTPUT $action, inserted.id, inserted.v) AS x(a, id, v)
GO
SELECT act, id, v FROM lf_log ORDER BY id
GO
-- a common table expression with the name of its table
CREATE TABLE lf_same (id int, v int, grp int)
INSERT lf_same VALUES (1, 1, 1), (2, 2, 1), (3, 3, 2)
GO
WITH lf_same AS (SELECT id, v FROM dbo.lf_same WHERE grp = 1) UPDATE lf_same SET v = v + 10
SELECT @@ROWCOUNT
GO
WITH lf_same AS (SELECT id, v FROM dbo.lf_same WHERE grp = 1) UPDATE lf_same SET v = v + 10 OUTPUT inserted.v
GO
WITH lf_same AS (SELECT id, v FROM dbo.lf_same WHERE grp = 1) DELETE lf_same WHERE id = 1
SELECT @@ROWCOUNT
GO
WITH lf_same AS (SELECT id, v, grp FROM dbo.lf_same WHERE grp = 1) MERGE lf_same USING (VALUES (2), (7)) s(id) ON lf_same.id = s.id
WHEN MATCHED THEN UPDATE SET v = lf_same.v + 100
WHEN NOT MATCHED THEN INSERT (id, v, grp) VALUES (s.id, 0, 1);
GO
SELECT id, v, grp FROM lf_same ORDER BY id
GO
DROP TABLE lf_same
GO
-- not supported: UPDATE of a CTE as the nested statement
CREATE TABLE lf_n (id int, v int)
GO
WITH c AS (SELECT id, v FROM lf_n) INSERT INTO lf_log (act, id, v) SELECT 'u', x.id, x.v FROM (UPDATE c SET v = v + 1 OUTPUT inserted.id, inserted.v) AS x(id, v)
GO
DROP TABLE lf_n
GO
DROP PROCEDURE lf_p
DROP TABLE lf_log
DROP TABLE lf_t
GO
