-- UPDATE, DELETE and MERGE of a CTE that reads a table variable or a temporary table
DECLARE @t TABLE(id int, v int)
INSERT @t VALUES(1,1),(2,2),(3,3);
WITH c AS (SELECT *, ROW_NUMBER() OVER (ORDER BY id) rn FROM @t) DELETE c WHERE rn>1
SELECT @@ROWCOUNT
SELECT * FROM @t
GO
DECLARE @t TABLE(id int, v int)
INSERT @t VALUES(1,1),(2,2),(3,3);
WITH c AS (SELECT x.id, x.v, ROW_NUMBER() OVER (ORDER BY id DESC) rn FROM @t AS x) UPDATE c SET v = v * 10 + rn OUTPUT deleted.v, inserted.v WHERE rn < 3
SELECT @@ROWCOUNT
SELECT * FROM @t ORDER BY id
GO
-- TOP, a CTE on a CTE, OUTPUT INTO, a compound assignment, another case of the name
DECLARE @t TABLE(id int, v int)
DECLARE @o TABLE(id int, v int)
DECLARE @n int = 2;
INSERT @t VALUES(1,1),(2,2),(3,3),(4,4);
WITH a AS (SELECT TOP (@n) id, v AS w FROM @T ORDER BY id), c AS (SELECT * FROM a WHERE w > 1) UPDATE c SET w += 5 OUTPUT inserted.id, inserted.w INTO @o
SELECT @@ROWCOUNT
SELECT * FROM @o
SELECT * FROM @t ORDER BY id
GO
-- rows of a random order: the CTE is evaluated once
DECLARE @t TABLE(id int, v int);
INSERT @t SELECT n, 0 FROM (VALUES (1),(2),(3),(4),(5),(6),(7),(8)) x(n);
WITH c AS (SELECT TOP (3) * FROM @t ORDER BY NEWID()) UPDATE c SET v = 1
SELECT @@ROWCOUNT, (SELECT COUNT(*) FROM @t WHERE v = 1)
GO
-- MERGE, with a rank too
DECLARE @t TABLE(id int, v int)
DECLARE @s TABLE(id int, v int);
INSERT @t VALUES(1,1),(2,2),(3,3),(3,4); INSERT @s VALUES(2,20),(3,30),(9,90);
WITH c AS (SELECT *, ROW_NUMBER() OVER (PARTITION BY id ORDER BY v) rn FROM @t) MERGE c USING @s s ON c.id = s.id AND c.rn = 1
WHEN MATCHED THEN UPDATE SET v = s.v WHEN NOT MATCHED BY TARGET THEN INSERT (id, v) VALUES (s.id, s.v) WHEN NOT MATCHED BY SOURCE AND c.rn > 1 THEN DELETE OUTPUT $action, deleted.id, deleted.v, inserted.id, inserted.v;
SELECT @@ROWCOUNT
SELECT * FROM @t ORDER BY id
GO
-- a join: the table variable is changed, or the table is
CREATE TABLE cdv_r (id int PRIMARY KEY, v int)
INSERT cdv_r VALUES (1, 100), (2, 200), (3, 300)
GO
DECLARE @t TABLE(id int, v int);
INSERT @t VALUES(1,1),(2,2);
WITH c AS (SELECT t.v, r.v AS rv FROM @t t JOIN cdv_r r ON r.id = t.id WHERE r.id = 2) UPDATE c SET v = rv
SELECT @@ROWCOUNT
SELECT * FROM @t ORDER BY id;
WITH c AS (SELECT r.v, t.v AS tv FROM @t t JOIN cdv_r r ON r.id = t.id) UPDATE c SET v = tv
SELECT @@ROWCOUNT
SELECT * FROM cdv_r ORDER BY id;
WITH c AS (SELECT * FROM cdv_r WHERE id IN (SELECT id FROM @t WHERE v > 2)) DELETE c
SELECT @@ROWCOUNT
SELECT * FROM cdv_r ORDER BY id
GO
-- DELETE of a join is refused, as in SQL Server
DECLARE @t TABLE(id int, v int);
WITH c AS (SELECT r.* FROM cdv_r r JOIN @t t ON r.id = t.id) DELETE c
GO
-- a CTE with the name of its table, with OUTPUT
INSERT cdv_r VALUES (4, 400), (5, 500)
GO
WITH cdv_r AS (SELECT * FROM dbo.cdv_r WHERE id = 4) UPDATE cdv_r SET v = v + 1 OUTPUT deleted.v, inserted.v, inserted.id
GO
WITH cdv_r AS (SELECT TOP (1) * FROM dbo.cdv_r ORDER BY id DESC) DELETE cdv_r OUTPUT deleted.*
GO
-- a temporary table
CREATE TABLE #t (id int, v int)
INSERT #t VALUES(1,1),(2,2),(3,3),(3,4)
GO
WITH c AS (SELECT *, ROW_NUMBER() OVER (PARTITION BY id ORDER BY v) rn FROM #t) DELETE c WHERE rn>1
SELECT @@ROWCOUNT
GO
WITH c AS (SELECT TOP (2) * FROM #t ORDER BY id) UPDATE c SET v = v + 1 OUTPUT inserted.id, deleted.v, inserted.v
GO
WITH c AS (SELECT *, RANK() OVER (ORDER BY id) rk FROM #t) MERGE c USING (VALUES (1), (7)) s(id) ON c.rk = s.id WHEN MATCHED THEN UPDATE SET v = -1 WHEN NOT MATCHED THEN INSERT (id, v) VALUES (s.id, 7);
SELECT * FROM #t ORDER BY id
DROP TABLE #t
GO
-- a trigger and a procedure work on table variables of their own, in a transaction that an error rolls back
CREATE PROCEDURE cdv_p @n int AS
BEGIN
  DECLARE @t TABLE(id int, v int)
  INSERT @t VALUES(1,1),(2,2),(3,3);
  WITH c AS (SELECT *, ROW_NUMBER() OVER (ORDER BY id) rn FROM @t) DELETE c WHERE rn > @n;
  BEGIN TRY
    WITH c AS (SELECT * FROM @t) UPDATE c SET v = v / 0
  END TRY
  BEGIN CATCH
    SELECT ERROR_NUMBER()
  END CATCH;
  WITH c AS (SELECT * FROM @t) UPDATE c SET v = v + 1
  SELECT * FROM @t ORDER BY id
END
GO
EXEC cdv_p 2
EXEC cdv_p 1
GO
-- a function may change its table variables through a CTE, and nothing else
CREATE FUNCTION cdv_f(@n int) RETURNS @r TABLE(id int, v int) AS
BEGIN
  INSERT @r VALUES(1,1),(2,2),(3,3);
  WITH c AS (SELECT *, ROW_NUMBER() OVER (ORDER BY id) rn FROM @r) DELETE c WHERE rn > @n;
  WITH c AS (SELECT * FROM @r) UPDATE c SET v = v + 1;
  WITH c AS (SELECT * FROM @r) MERGE c USING (VALUES (8)) s(id) ON c.id = s.id WHEN NOT MATCHED THEN INSERT (id, v) VALUES (s.id, 8);
  RETURN
END
GO
SELECT * FROM cdv_f(2) ORDER BY id
SELECT * FROM cdv_f(1) ORDER BY id
GO
CREATE FUNCTION cdv_g() RETURNS int AS BEGIN WITH c AS (SELECT * FROM cdv_r) UPDATE c SET v = 0; RETURN 1 END
GO
CREATE FUNCTION cdv_g() RETURNS int AS BEGIN WITH c AS (SELECT * FROM cdv_r) MERGE c USING (VALUES (3)) s(id) ON c.id = s.id WHEN MATCHED THEN DELETE; RETURN 1 END
GO
CREATE FUNCTION cdv_g() RETURNS int AS BEGIN MERGE cdv_r c USING (VALUES (3)) s(id) ON c.id = s.id WHEN MATCHED THEN DELETE; RETURN 1 END
GO
-- what stays refused says what it is about
DECLARE @t TABLE(id int);
WITH c AS (SELECT * FROM (SELECT id FROM @t) x) DELETE c
GO
WITH c AS (SELECT *, ROW_NUMBER() OVER (ORDER BY id) rn FROM cdv_r) MERGE c USING (VALUES (3)) s(id) ON c.id = s.id WHEN MATCHED THEN DELETE;
GO
SELECT * FROM cdv_r
GO
DROP FUNCTION cdv_f
DROP PROCEDURE cdv_p
DROP TABLE cdv_r
GO
