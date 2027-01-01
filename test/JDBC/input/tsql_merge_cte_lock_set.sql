-- TOP in a CTE that is the target of UPDATE, DELETE or MERGE gives the rows that a scan meets first. The rows are
-- chosen once, locked, and the statement changes exactly those. A ranking function in the CTE (delete duplicates)
-- works the same; NEWID and a column called brand, random, or a string with rand in it, are told apart.
CREATE TABLE ls_t (id int PRIMARY KEY, k int, v int, brand varchar(10), random int)
INSERT ls_t SELECT n, n % 4, 0, 'operand', 0 FROM (VALUES (1),(2),(3),(4),(5),(6),(7),(8),(9),(10),(11),(12)) x(n)
GO
WITH c AS (SELECT TOP (3) * FROM ls_t WHERE v = 0) UPDATE c SET v = 1
SELECT @@ROWCOUNT
SELECT COUNT(*) FROM ls_t WHERE v = 1
GO
DECLARE @t TABLE (id int)
WITH c AS (SELECT TOP (5) * FROM ls_t WHERE v = 0) DELETE c OUTPUT deleted.id INTO @t
SELECT COUNT(*), COUNT(DISTINCT id) FROM @t
SELECT COUNT(*) FROM ls_t
SELECT COUNT(*) FROM ls_t t JOIN (SELECT 1 x) y ON 1 = 1 WHERE t.id IN (SELECT id FROM ls_t)
GO
WITH c AS (SELECT TOP (50) PERCENT * FROM ls_t) UPDATE c SET v = 2
SELECT @@ROWCOUNT
SELECT v, COUNT(*) FROM ls_t GROUP BY v ORDER BY v
GO
-- a column called brand and one called random, a string with rand in it: no function call
WITH c AS (SELECT TOP (1) * FROM ls_t WHERE brand <> 'rand' AND random >= 0 ORDER BY id) UPDATE c SET v = 7
SELECT @@ROWCOUNT
SELECT id, v FROM ls_t WHERE v = 7
GO
-- a function that gives another row each time: the rows are chosen once
WITH c AS (SELECT TOP (2) * FROM ls_t ORDER BY NEWID()) UPDATE c SET v = v + 10
SELECT @@ROWCOUNT
SELECT COUNT(*) FROM ls_t WHERE v >= 10
UPDATE ls_t SET v = 0
GO
WITH c AS (SELECT TOP (2) * FROM ls_t WHERE v < 10 ORDER BY id) MERGE c USING (VALUES (1)) s(x) ON 1 = 1 WHEN MATCHED THEN UPDATE SET v = 50 OUTPUT inserted.id, inserted.v;
GO
-- delete duplicates: ROW_NUMBER with ties
CREATE TABLE ls_d (id int, k int)
INSERT ls_d SELECT n, n % 3 FROM (VALUES (1),(2),(3),(4),(5),(6),(7),(8),(9),(10)) x(n)
GO
WITH c AS (SELECT k, ROW_NUMBER() OVER (PARTITION BY k ORDER BY (SELECT NULL)) rn FROM ls_d) DELETE FROM c WHERE rn > 1
SELECT @@ROWCOUNT
SELECT COUNT(*), COUNT(DISTINCT k) FROM ls_d
GO
-- the rank is no column of the table
WITH c AS (SELECT k, ROW_NUMBER() OVER (PARTITION BY k ORDER BY id) AS rn FROM ls_d) UPDATE c SET rn = 1
GO
WITH c AS (SELECT id, k, ROW_NUMBER() OVER (PARTITION BY k ORDER BY id) rn FROM ls_d) UPDATE c SET k = k + 100 WHERE rn = 1
SELECT @@ROWCOUNT
SELECT COUNT(*), SUM(CASE WHEN k >= 100 THEN 1 ELSE 0 END) FROM ls_d
GO
-- MERGE into a CTE with a ranking function is not supported
WITH c AS (SELECT id, k, ROW_NUMBER() OVER (PARTITION BY k ORDER BY id) rn FROM ls_d) MERGE c USING (VALUES (1)) s(x) ON c.id = s.x WHEN MATCHED THEN DELETE;
GO
-- the rows come from OFFSET, a TOP in a subquery, a join, a CTE on a CTE
CREATE TABLE ls_e (id int PRIMARY KEY, k int, v int)
INSERT ls_e SELECT n, n % 3, 0 FROM (VALUES (1),(2),(3),(4),(5),(6),(7),(8),(9),(10),(11),(12)) x(n)
GO
WITH c AS (SELECT * FROM ls_e ORDER BY id OFFSET 4 ROWS FETCH NEXT 3 ROWS ONLY) UPDATE c SET v = 1
SELECT @@ROWCOUNT
SELECT id FROM ls_e WHERE v = 1 ORDER BY id
GO
WITH c AS (SELECT * FROM ls_e WHERE id IN (SELECT TOP (2) id FROM ls_e ORDER BY id DESC) OR id = 1) UPDATE c SET v = 2
SELECT @@ROWCOUNT
SELECT id FROM ls_e WHERE v = 2 ORDER BY id
GO
WITH c AS (SELECT a.id, a.v, b.k AS bk FROM ls_e a JOIN ls_t b ON b.id = a.id) UPDATE c SET v = bk + 10
SELECT CASE WHEN @@ROWCOUNT = (SELECT COUNT(*) FROM ls_t) THEN 'all' ELSE 'some' END
GO
DECLARE @n int = 4, @k int = 1
WITH a AS (SELECT TOP (@n) id, k, v FROM ls_e WHERE @k = k OR k = 2 ORDER BY id), b AS (SELECT id, v FROM a WHERE k = @k) UPDATE b SET v = 30 WHERE @k < id
SELECT @@ROWCOUNT
SELECT id FROM ls_e WHERE v = 30 ORDER BY id
GO
WITH c AS (SELECT v, RANK() OVER (ORDER BY k) r FROM ls_e) UPDATE c SET v = r + 100 WHERE r > 1
SELECT @@ROWCOUNT
SELECT v, COUNT(*) FROM ls_e WHERE v > 100 GROUP BY v ORDER BY v
GO
WITH c AS (SELECT TOP (2) * FROM ls_e ORDER BY id) MERGE c USING (VALUES (1), (2), (50)) s(id) ON c.id = s.id WHEN MATCHED THEN UPDATE SET v = 200 WHEN NOT MATCHED THEN INSERT (id, v) VALUES (s.id, 200) WHEN NOT MATCHED BY SOURCE THEN DELETE;
SELECT @@ROWCOUNT
SELECT id FROM ls_e WHERE v = 200 ORDER BY id
SELECT COUNT(*) FROM ls_e
GO
DROP TABLE ls_e
DROP TABLE ls_t
DROP TABLE ls_d
GO
