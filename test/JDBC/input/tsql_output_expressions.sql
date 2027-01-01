-- OUTPUT with expressions: any of them, and INTO with no column at all, took the server down
CREATE TABLE oe_t (id int PRIMARY KEY, b int, s varchar(10))
CREATE TABLE oe_r (id int, n int, t varchar(5))
CREATE TABLE oe_d (d datetime)
GO
-- shows what an earlier statement has left, and starts again
CREATE PROCEDURE oe_reset AS
BEGIN
    SELECT * FROM oe_t ORDER BY id
    DELETE oe_t
    DELETE oe_r
    INSERT oe_t VALUES (1, 10, 'one'), (2, 3, NULL), (3, 7, 'three')
    INSERT oe_r VALUES (1, 5, 'r1'), (3, 500, 'r3')
END
GO
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a varchar(40), b varchar(40), c varchar(40))
INSERT oe_t OUTPUT 'x' INTO @o (a) VALUES (4, 4, 'four'), (5, 9, NULL)
SELECT * FROM @o ORDER BY a, b
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a varchar(40), b varchar(40), c varchar(40))
UPDATE oe_t SET b = b + 1 OUTPUT 'x' INTO @o (a) WHERE id < 3
SELECT * FROM @o ORDER BY a, b
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a varchar(40), b varchar(40), c varchar(40))
DELETE oe_t OUTPUT 'x' INTO @o (a) WHERE id < 3
SELECT * FROM @o ORDER BY a, b
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a varchar(40), b varchar(40), c varchar(40))
MERGE oe_t t USING (VALUES (1, 50), (8, 80)) s(id, b) ON t.id = s.id WHEN MATCHED THEN UPDATE SET b = s.b WHEN NOT MATCHED THEN INSERT VALUES (s.id, s.b, 'm') OUTPUT 'x' INTO @o (a);
SELECT * FROM @o ORDER BY a, b
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a varchar(40), b varchar(40), c varchar(40))
INSERT oe_t OUTPUT CAST(1 AS varchar(5)), CAST(inserted.id AS varchar(5)) INTO @o (a, b) VALUES (4, 4, 'four'), (5, 9, NULL)
SELECT * FROM @o ORDER BY a, b
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a varchar(40), b varchar(40), c varchar(40))
UPDATE oe_t SET b = b + 1 OUTPUT CAST(1 AS varchar(5)), CAST(deleted.id AS varchar(5)) INTO @o (a, b) WHERE id < 3
SELECT * FROM @o ORDER BY a, b
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a varchar(40), b varchar(40), c varchar(40))
DELETE oe_t OUTPUT CAST(1 AS varchar(5)), CAST(deleted.id AS varchar(5)) INTO @o (a, b) WHERE id < 3
SELECT * FROM @o ORDER BY a, b
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a varchar(40), b varchar(40), c varchar(40))
MERGE oe_t t USING (VALUES (1, 50), (8, 80)) s(id, b) ON t.id = s.id WHEN MATCHED THEN UPDATE SET b = s.b WHEN NOT MATCHED THEN INSERT VALUES (s.id, s.b, 'm') OUTPUT CAST(1 AS varchar(5)), CAST(inserted.id AS varchar(5)) INTO @o (a, b);
SELECT * FROM @o ORDER BY a, b
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a varchar(40), b varchar(40), c varchar(40))
INSERT oe_t OUTPUT NULL, @v, @v + 1 INTO @o (a, b, c) VALUES (4, 4, 'four'), (5, 9, NULL)
SELECT * FROM @o ORDER BY a, b
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a varchar(40), b varchar(40), c varchar(40))
UPDATE oe_t SET b = b + 1 OUTPUT NULL, @v, @v + 1 INTO @o (a, b, c) WHERE id < 3
SELECT * FROM @o ORDER BY a, b
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a varchar(40), b varchar(40), c varchar(40))
DELETE oe_t OUTPUT NULL, @v, @v + 1 INTO @o (a, b, c) WHERE id < 3
SELECT * FROM @o ORDER BY a, b
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a varchar(40), b varchar(40), c varchar(40))
MERGE oe_t t USING (VALUES (1, 50), (8, 80)) s(id, b) ON t.id = s.id WHEN MATCHED THEN UPDATE SET b = s.b WHEN NOT MATCHED THEN INSERT VALUES (s.id, s.b, 'm') OUTPUT NULL, @v, @v + 1 INTO @o (a, b, c);
SELECT * FROM @o ORDER BY a, b
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a varchar(40), b varchar(40), c varchar(40))
INSERT oe_t OUTPUT CASE WHEN inserted.b > 5 THEN 'a' ELSE 'n' END, CASE inserted.b WHEN 3 THEN inserted.s ELSE 'e' END INTO @o (a, b) VALUES (4, 4, 'four'), (5, 9, NULL)
SELECT * FROM @o ORDER BY a, b
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a varchar(40), b varchar(40), c varchar(40))
UPDATE oe_t SET b = b + 1 OUTPUT CASE WHEN deleted.b > 5 THEN 'a' ELSE 'n' END, CASE deleted.b WHEN 3 THEN deleted.s ELSE 'e' END INTO @o (a, b) WHERE id < 3
SELECT * FROM @o ORDER BY a, b
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a varchar(40), b varchar(40), c varchar(40))
DELETE oe_t OUTPUT CASE WHEN deleted.b > 5 THEN 'a' ELSE 'n' END, CASE deleted.b WHEN 3 THEN deleted.s ELSE 'e' END INTO @o (a, b) WHERE id < 3
SELECT * FROM @o ORDER BY a, b
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a varchar(40), b varchar(40), c varchar(40))
MERGE oe_t t USING (VALUES (1, 50), (8, 80)) s(id, b) ON t.id = s.id WHEN MATCHED THEN UPDATE SET b = s.b WHEN NOT MATCHED THEN INSERT VALUES (s.id, s.b, 'm') OUTPUT CASE WHEN inserted.b > 5 THEN 'a' ELSE 'n' END, CASE inserted.b WHEN 3 THEN inserted.s ELSE 'e' END INTO @o (a, b);
SELECT * FROM @o ORDER BY a, b
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a varchar(40), b varchar(40), c varchar(40))
INSERT oe_t OUTPUT 'id' + CAST(inserted.id AS varchar(5)), inserted.s + 'x', N'u' + inserted.s INTO @o (a, b, c) VALUES (4, 4, 'four'), (5, 9, NULL)
SELECT * FROM @o ORDER BY a, b
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a varchar(40), b varchar(40), c varchar(40))
UPDATE oe_t SET b = b + 1 OUTPUT 'id' + CAST(deleted.id AS varchar(5)), deleted.s + 'x', N'u' + deleted.s INTO @o (a, b, c) WHERE id < 3
SELECT * FROM @o ORDER BY a, b
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a varchar(40), b varchar(40), c varchar(40))
DELETE oe_t OUTPUT 'id' + CAST(deleted.id AS varchar(5)), deleted.s + 'x', N'u' + deleted.s INTO @o (a, b, c) WHERE id < 3
SELECT * FROM @o ORDER BY a, b
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a varchar(40), b varchar(40), c varchar(40))
MERGE oe_t t USING (VALUES (1, 50), (8, 80)) s(id, b) ON t.id = s.id WHEN MATCHED THEN UPDATE SET b = s.b WHEN NOT MATCHED THEN INSERT VALUES (s.id, s.b, 'm') OUTPUT 'id' + CAST(inserted.id AS varchar(5)), inserted.s + 'x', N'u' + inserted.s INTO @o (a, b, c);
SELECT * FROM @o ORDER BY a, b
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a varchar(40), b varchar(40), c varchar(40))
INSERT oe_t OUTPUT COALESCE(inserted.s, 'none'), ISNULL(inserted.s, 'none'), NULLIF(inserted.b, 3) INTO @o (a, b, c) VALUES (4, 4, 'four'), (5, 9, NULL)
SELECT * FROM @o ORDER BY a, b
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a varchar(40), b varchar(40), c varchar(40))
UPDATE oe_t SET b = b + 1 OUTPUT COALESCE(deleted.s, 'none'), ISNULL(deleted.s, 'none'), NULLIF(deleted.b, 3) INTO @o (a, b, c) WHERE id < 3
SELECT * FROM @o ORDER BY a, b
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a varchar(40), b varchar(40), c varchar(40))
DELETE oe_t OUTPUT COALESCE(deleted.s, 'none'), ISNULL(deleted.s, 'none'), NULLIF(deleted.b, 3) INTO @o (a, b, c) WHERE id < 3
SELECT * FROM @o ORDER BY a, b
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a varchar(40), b varchar(40), c varchar(40))
MERGE oe_t t USING (VALUES (1, 50), (8, 80)) s(id, b) ON t.id = s.id WHEN MATCHED THEN UPDATE SET b = s.b WHEN NOT MATCHED THEN INSERT VALUES (s.id, s.b, 'm') OUTPUT COALESCE(inserted.s, 'none'), ISNULL(inserted.s, 'none'), NULLIF(inserted.b, 3) INTO @o (a, b, c);
SELECT * FROM @o ORDER BY a, b
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a varchar(40), b varchar(40), c varchar(40))
INSERT oe_t OUTPUT IIF(inserted.s IS NULL, 'null', 'not'), inserted.s COLLATE Latin1_General_CS_AS, LEN(inserted.s) INTO @o (a, b, c) VALUES (4, 4, 'four'), (5, 9, NULL)
SELECT * FROM @o ORDER BY a, b
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a varchar(40), b varchar(40), c varchar(40))
UPDATE oe_t SET b = b + 1 OUTPUT IIF(deleted.s IS NULL, 'null', 'not'), deleted.s COLLATE Latin1_General_CS_AS, LEN(deleted.s) INTO @o (a, b, c) WHERE id < 3
SELECT * FROM @o ORDER BY a, b
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a varchar(40), b varchar(40), c varchar(40))
DELETE oe_t OUTPUT IIF(deleted.s IS NULL, 'null', 'not'), deleted.s COLLATE Latin1_General_CS_AS, LEN(deleted.s) INTO @o (a, b, c) WHERE id < 3
SELECT * FROM @o ORDER BY a, b
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a varchar(40), b varchar(40), c varchar(40))
MERGE oe_t t USING (VALUES (1, 50), (8, 80)) s(id, b) ON t.id = s.id WHEN MATCHED THEN UPDATE SET b = s.b WHEN NOT MATCHED THEN INSERT VALUES (s.id, s.b, 'm') OUTPUT IIF(inserted.s IS NULL, 'null', 'not'), inserted.s COLLATE Latin1_General_CS_AS, LEN(inserted.s) INTO @o (a, b, c);
SELECT * FROM @o ORDER BY a, b
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a varchar(40), b varchar(40), c varchar(40))
INSERT oe_t OUTPUT CONVERT(varchar(5), inserted.b) + '>' + CONVERT(varchar(5), inserted.b * 2), -inserted.b, (inserted.b) INTO @o (a, b, c) VALUES (4, 4, 'four'), (5, 9, NULL)
SELECT * FROM @o ORDER BY a, b
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a varchar(40), b varchar(40), c varchar(40))
UPDATE oe_t SET b = b + 1 OUTPUT CONVERT(varchar(5), deleted.b) + '>' + CONVERT(varchar(5), deleted.b * 2), -deleted.b, (deleted.b) INTO @o (a, b, c) WHERE id < 3
SELECT * FROM @o ORDER BY a, b
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a varchar(40), b varchar(40), c varchar(40))
DELETE oe_t OUTPUT CONVERT(varchar(5), deleted.b) + '>' + CONVERT(varchar(5), deleted.b * 2), -deleted.b, (deleted.b) INTO @o (a, b, c) WHERE id < 3
SELECT * FROM @o ORDER BY a, b
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a varchar(40), b varchar(40), c varchar(40))
MERGE oe_t t USING (VALUES (1, 50), (8, 80)) s(id, b) ON t.id = s.id WHEN MATCHED THEN UPDATE SET b = s.b WHEN NOT MATCHED THEN INSERT VALUES (s.id, s.b, 'm') OUTPUT CONVERT(varchar(5), inserted.b) + '>' + CONVERT(varchar(5), inserted.b * 2), -inserted.b, (inserted.b) INTO @o (a, b, c);
SELECT * FROM @o ORDER BY a, b
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a varchar(40), b varchar(40), c varchar(40))
INSERT oe_t OUTPUT CASE WHEN inserted.s LIKE 't%' AND inserted.b BETWEEN 1 AND 9 OR inserted.id IN (1, 5) THEN 'y' ELSE 'n' END, CONCAT(inserted.id, '-', inserted.s), ABS(CAST(inserted.b AS int) - 5) INTO @o (a, b, c) VALUES (4, 4, 'four'), (5, 9, NULL)
SELECT * FROM @o ORDER BY a, b
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a varchar(40), b varchar(40), c varchar(40))
UPDATE oe_t SET b = b + 1 OUTPUT CASE WHEN deleted.s LIKE 't%' AND deleted.b BETWEEN 1 AND 9 OR deleted.id IN (1, 5) THEN 'y' ELSE 'n' END, CONCAT(deleted.id, '-', deleted.s), ABS(CAST(deleted.b AS int) - 5) INTO @o (a, b, c) WHERE id < 3
SELECT * FROM @o ORDER BY a, b
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a varchar(40), b varchar(40), c varchar(40))
DELETE oe_t OUTPUT CASE WHEN deleted.s LIKE 't%' AND deleted.b BETWEEN 1 AND 9 OR deleted.id IN (1, 5) THEN 'y' ELSE 'n' END, CONCAT(deleted.id, '-', deleted.s), ABS(CAST(deleted.b AS int) - 5) INTO @o (a, b, c) WHERE id < 3
SELECT * FROM @o ORDER BY a, b
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a varchar(40), b varchar(40), c varchar(40))
MERGE oe_t t USING (VALUES (1, 50), (8, 80)) s(id, b) ON t.id = s.id WHEN MATCHED THEN UPDATE SET b = s.b WHEN NOT MATCHED THEN INSERT VALUES (s.id, s.b, 'm') OUTPUT CASE WHEN inserted.s LIKE 't%' AND inserted.b BETWEEN 1 AND 9 OR inserted.id IN (1, 5) THEN 'y' ELSE 'n' END, CONCAT(inserted.id, '-', inserted.s), ABS(CAST(inserted.b AS int) - 5) INTO @o (a, b, c);
SELECT * FROM @o ORDER BY a, b
EXEC oe_reset
GO

-- a function of the time
DECLARE @v int = 5
DECLARE @o TABLE (a int, b int, c varchar(40), d int, e int, f varchar(40))
DELETE oe_t OUTPUT GETDATE() INTO @o (c)
SELECT COUNT(c) FROM @o ORDER BY 1
EXEC oe_reset
GO

-- to the client
DELETE oe_t OUTPUT CAST(deleted.id AS varchar(5)), CASE WHEN deleted.b > 5 THEN 'a' ELSE 'n' END, 'x'
EXEC oe_reset
GO
INSERT oe_t OUTPUT CAST(inserted.id AS varchar(5)), IIF(inserted.s IS NULL, 'null', 'not'), 'x' VALUES (4, 4, 'four'), (5, 5, NULL)
EXEC oe_reset
GO
UPDATE oe_t SET b = b + 1 OUTPUT CAST(deleted.b AS varchar(5)) + '>' + CAST(inserted.b AS varchar(5)), 'x'
EXEC oe_reset
GO

-- both rows
DECLARE @v int = 5
DECLARE @o TABLE (a int, b int, c varchar(40), d int, e int, f varchar(40))
UPDATE oe_t SET b = b + 1, s = 'n' OUTPUT CONVERT(varchar(5), deleted.b) + '>' + CONVERT(varchar(5), inserted.b), LEN(deleted.s) INTO @o (c, a)
SELECT * FROM @o ORDER BY a, b, c
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a int, b int, c varchar(40), d int, e int, f varchar(40))
UPDATE oe_t SET b = b + 1, s = 'n' OUTPUT deleted.*, inserted.* INTO @o
SELECT * FROM @o ORDER BY a, b, c
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a int, b int, c varchar(40), d int, e int, f varchar(40))
UPDATE oe_t SET b = b + 1, s = 'n' OUTPUT inserted.*, CAST(deleted.b AS varchar(5)) + 'x' INTO @o (a, b, c, f)
SELECT * FROM @o ORDER BY a, b, c
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a int, b int, c varchar(40), d int, e int, f varchar(40))
UPDATE oe_t SET b = b + 1 OUTPUT CASE WHEN deleted.b > 5 THEN 1 ELSE 0 END, inserted.* INTO @o (d, a, b, c)
SELECT * FROM @o ORDER BY a, b, c
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a int, b int, c varchar(40), d int, e int, f varchar(40))
UPDATE oe_t SET b = b + 1 OUTPUT deleted.b, inserted.b, deleted.b INTO @o (a, b, d)
SELECT * FROM @o ORDER BY a, b, c
EXEC oe_reset
GO

-- other tables, aliases
DECLARE @v int = 5
DECLARE @o TABLE (a int, b int, c varchar(40), d int, e int, f varchar(40))
UPDATE x SET b = x.b + r.n OUTPUT inserted.id, CASE WHEN r.n > 100 THEN r.t ELSE deleted.s END, r.n INTO @o (a, c, b) FROM oe_t x JOIN oe_r r ON r.id = x.id
SELECT * FROM @o ORDER BY a, b, c
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a int, b int, c varchar(40), d int, e int, f varchar(40))
DELETE x OUTPUT deleted.id, CASE WHEN r.n > 100 THEN r.t ELSE deleted.s END, r.n INTO @o (a, c, b) FROM oe_t x JOIN oe_r r ON r.id = x.id
SELECT * FROM @o ORDER BY a, b, c
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a int, b int, c varchar(40), d int, e int, f varchar(40))
DELETE oe_t OUTPUT deleted.id, CAST(r.n AS varchar(9)) INTO @o (a, c) FROM oe_r r WHERE r.id = oe_t.id
SELECT * FROM @o ORDER BY a, b, c
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a int, b int, c varchar(40), d int, e int, f varchar(40))
DELETE x OUTPUT CAST(deleted.id AS varchar(5)) INTO @o (c) FROM oe_t x WHERE x.id < 3
SELECT * FROM @o ORDER BY a, b, c
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a int, b int, c varchar(40), d int, e int, f varchar(40))
DELETE x OUTPUT deleted.id, r.id INTO @o (a, b) FROM oe_t x LEFT JOIN oe_r r ON r.id = x.id
SELECT * FROM @o ORDER BY a, b, c
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a int, b int, c varchar(40), d int, e int, f varchar(40))
INSERT oe_t OUTPUT inserted.*, CAST(inserted.b AS varchar(5)) + '!' INTO @o (a, b, c, f) SELECT id + 10, n, t FROM oe_r
SELECT * FROM @o ORDER BY a, b, c
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a int, b int, c varchar(40), d int, e int, f varchar(40))
INSERT INTO oe_t (s, id) OUTPUT inserted.s, inserted.id, ISNULL(inserted.b, -1) INTO @o (c, a, b) VALUES ('only', 9)
SELECT * FROM @o ORDER BY a, b, c
EXEC oe_reset
GO

-- TOP, WITH
DECLARE @v int = 5
DECLARE @o TABLE (a int, b int, c varchar(40), d int, e int, f varchar(40))
INSERT TOP (1) oe_t OUTPUT 'x' INTO @o (c) SELECT id + 10, n, t FROM oe_r WHERE id = 1
SELECT * FROM @o ORDER BY a, b, c
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a int, b int, c varchar(40), d int, e int, f varchar(40))
UPDATE TOP (2) oe_t SET b = 0 OUTPUT 'x' INTO @o (c) WHERE id < 3
SELECT * FROM @o ORDER BY a, b, c
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a int, b int, c varchar(40), d int, e int, f varchar(40))
DELETE TOP (2) oe_t OUTPUT 'x' INTO @o (c) WHERE id < 3
SELECT * FROM @o ORDER BY a, b, c
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a int, b int, c varchar(40), d int, e int, f varchar(40))
;WITH c AS (SELECT * FROM oe_t WHERE id < 3) UPDATE c SET b = b + 1 OUTPUT CAST(inserted.b AS varchar(5)) INTO @o (c)
SELECT * FROM @o ORDER BY a, b, c
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a int, b int, c varchar(40), d int, e int, f varchar(40))
;WITH c AS (SELECT * FROM oe_t WHERE id < 3) DELETE c OUTPUT CAST(deleted.b AS varchar(5)) + 'z' INTO @o (c)
SELECT * FROM @o ORDER BY a, b, c
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a int, b int, c varchar(40), d int, e int, f varchar(40))
;WITH c AS (SELECT * FROM oe_r) INSERT oe_t OUTPUT CAST(inserted.b AS varchar(5)) INTO @o (c) SELECT id + 20, n, t FROM c
SELECT * FROM @o ORDER BY a, b, c
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a int, b int, c varchar(40), d int, e int, f varchar(40))
;WITH c AS (SELECT * FROM oe_r) DELETE oe_t OUTPUT 'x' INTO @o (c) FROM c WHERE c.id = oe_t.id
SELECT * FROM @o ORDER BY a, b, c
EXEC oe_reset
GO

-- variables that the UPDATE sets
DECLARE @v int = 5
DECLARE @o TABLE (a int, b int, c varchar(40), d int, e int, f varchar(40))
UPDATE oe_t SET @v = b, b = b + 1 OUTPUT @v, CAST(deleted.b AS varchar(5)) INTO @o (a, c)
SELECT @v
SELECT * FROM @o ORDER BY a, b, c
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a int, b int, c varchar(40), d int, e int, f varchar(40))
UPDATE oe_t SET @v = @v + b, b = @v OUTPUT 'x' INTO @o (c)
SELECT @v
SELECT * FROM @o ORDER BY a, b, c
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a int, b int, c varchar(40), d int, e int, f varchar(40))
UPDATE oe_t SET @v = b = b + 1 OUTPUT inserted.*, deleted.* INTO @o
SELECT @v
SELECT * FROM @o ORDER BY a, b, c
EXEC oe_reset
GO

-- the types of the target, no row, not valid
DECLARE @v int = 5
DECLARE @o TABLE (a int, b int, c varchar(40), d int, e int, f varchar(40))
DELETE oe_t OUTPUT NULL, 7.9 INTO @o (a, b)
SELECT * FROM @o ORDER BY a, b, c
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a int, b int, c varchar(40), d int, e int, f varchar(40))
DELETE oe_t OUTPUT '12' INTO @o (a)
SELECT * FROM @o ORDER BY a, b, c
EXEC oe_reset
GO
DECLARE @v int = 5
DECLARE @o TABLE (a int, b int, c varchar(40), d int, e int, f varchar(40))
UPDATE oe_t SET b = b + 1 OUTPUT 'x' INTO @o (c) WHERE id = 99
SELECT * FROM @o ORDER BY a, b, c
EXEC oe_reset
GO
DELETE oe_t OUTPUT '2020-01-02' INTO oe_d
SELECT * FROM oe_d
GO
EXEC oe_reset
GO
DELETE oe_t OUTPUT 'toolongforit' INTO oe_r (t)
GO
EXEC oe_reset
GO
INSERT oe_t OUTPUT deleted.id INTO oe_r (id) VALUES (4, 4, 'four')
GO
EXEC oe_reset
GO
DELETE oe_t OUTPUT CAST(inserted.id AS varchar(5)) INTO oe_r (t)
GO
EXEC oe_reset
GO

-- a procedure that runs more than once
CREATE PROCEDURE oe_p @k int AS
BEGIN
    DECLARE @o TABLE (a varchar(40))
    UPDATE oe_t SET b = b + 1 OUTPUT CAST(deleted.b AS varchar(5)) + '/' + CAST(@k AS varchar(5)) INTO @o
    DELETE oe_t OUTPUT 'd' INTO @o WHERE id = @k
    SELECT * FROM @o ORDER BY a
END
GO
EXEC oe_p 1
EXEC oe_p 2
EXEC oe_p 3
EXEC oe_p 4
EXEC oe_reset
GO

-- a trigger, with such statements in it
CREATE TRIGGER oe_tr ON oe_t AFTER INSERT, UPDATE, DELETE AS
BEGIN
    DECLARE @z TABLE (a varchar(40), b varchar(40))
    UPDATE x SET n = x.n + 1 OUTPUT CAST(inserted.n AS varchar(5)), CAST(i.b AS varchar(5)) INTO @z FROM oe_r x JOIN inserted i ON i.id = x.id
    DELETE oe_r OUTPUT CAST(deleted.n AS varchar(5)), 'gone' INTO @z WHERE id IN (SELECT id FROM deleted) AND NOT EXISTS (SELECT * FROM inserted)
    SELECT 'trigger', * FROM @z ORDER BY a
END
GO
DECLARE @o TABLE (c varchar(40))
UPDATE oe_t SET b = b + 1 OUTPUT CAST(inserted.b AS varchar(5)) INTO @o (c)
SELECT * FROM @o ORDER BY c
GO
DECLARE @o TABLE (c varchar(40))
DELETE oe_t OUTPUT 'x' INTO @o (c) WHERE id = 1
SELECT * FROM @o ORDER BY c
GO
DECLARE @o TABLE (c varchar(40))
INSERT oe_t OUTPUT CASE WHEN inserted.b > 5 THEN 'a' ELSE 'n' END INTO @o (c) VALUES (7, 7, '7')
SELECT * FROM @o ORDER BY c
GO
DROP TRIGGER oe_tr
GO
DROP PROCEDURE oe_p, oe_reset
DROP TABLE oe_t, oe_r, oe_d
GO
