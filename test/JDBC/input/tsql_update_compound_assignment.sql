-- UPDATE t SET c += x and the other compound operators; variables in the SET clause.
CREATE TABLE uc_t (id int PRIMARY KEY, i int, ti tinyint, d decimal(5,2), f float, v varchar(5), vb varbinary(4), b bit, j int)
INSERT uc_t VALUES (1, 7, 250, 10.50, 1.5, 'abc', 0x01, 1, 0), (2, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL)
GO
BEGIN TRAN
UPDATE uc_t SET i += 3
SELECT @@ROWCOUNT
SELECT i FROM uc_t ORDER BY id
UPDATE uc_t SET i -= 2 - 1
UPDATE uc_t SET i *= 2 + 3
SELECT i FROM uc_t ORDER BY id
UPDATE uc_t SET i /= 2
UPDATE uc_t SET i %= 15
SELECT i FROM uc_t ORDER BY id
UPDATE uc_t SET i &= 6
UPDATE uc_t SET i |= 8
UPDATE uc_t SET i ^= 5
SELECT i FROM uc_t ORDER BY id
ROLLBACK
GO
-- the type of the operation, and then that of the column
BEGIN TRAN
UPDATE uc_t SET i += 1.9, d += 1.234, f /= 3, v += 'd', b += 1 WHERE id = 1
SELECT i, d, f, v, b FROM uc_t WHERE id = 1
UPDATE uc_t SET i /= 2.0, d -= 0.005, v += NULL, f = i WHERE id = 1
SELECT i, d, f, v FROM uc_t WHERE id = 1
ROLLBACK
GO
UPDATE uc_t SET ti += 10
GO
UPDATE uc_t SET d *= 100
GO
UPDATE uc_t SET v += 'def'
GO
UPDATE uc_t SET i /= 0
GO
UPDATE uc_t SET i += 'x'
GO
UPDATE uc_t SET i += 1, i += 2
GO
SELECT id, i, ti, d, f, v, b FROM uc_t ORDER BY id
GO

-- names, joins, OUTPUT, a common table expression, a table variable
BEGIN TRAN
UPDATE uc_t SET uc_t.i += 1, dbo.uc_t.j -= 1 WHERE id = 1
UPDATE a SET a.i += b.id, j |= 6 FROM uc_t a JOIN uc_t b ON b.id = a.id + 1
UPDATE uc_t SET i += (SELECT COUNT(*) FROM uc_t) OUTPUT deleted.i, inserted.i, inserted.j WHERE id = 1
DECLARE @o TABLE (a int, s varchar(9))
UPDATE uc_t SET i *= 2, v += 'z' OUTPUT inserted.i, inserted.v INTO @o WHERE id = 1
SELECT * FROM @o
UPDATE @o SET a %= 7, s += s
SELECT * FROM @o
;WITH c AS (SELECT TOP (1) id, i AS n FROM uc_t ORDER BY id) UPDATE c SET n -= 4 OUTPUT inserted.n
MERGE uc_t t USING (SELECT 1 id, 4 x) s ON t.id = s.id WHEN MATCHED THEN UPDATE SET i += s.x, v += 'y';
SELECT i, j, v FROM uc_t WHERE id = 1
ROLLBACK
GO

-- @v = column = expression: the value that is stored
DECLARE @i int, @d decimal(9,4), @s varchar(10)
BEGIN TRAN
UPDATE uc_t SET @i = i += 1, @d = d += 1.005, @s = v += 'x' WHERE id = 1
SELECT @i, @d, @s
UPDATE uc_t SET @d = i *= 1.3 WHERE id = 1
SELECT @d, i FROM uc_t WHERE id = 1
ROLLBACK
GO
-- @v = expression: the values before the update
DECLARE @i int = 5, @k int = 1
BEGIN TRAN
UPDATE uc_t SET @i = i, i += 1 WHERE id = 1
SELECT @i, i FROM uc_t WHERE id = 1
UPDATE uc_t SET i += 1, @i = i WHERE id = 1
SELECT @i, i FROM uc_t WHERE id = 1
-- the assignments to variables come first, from the left to the right, and then the columns
SET @i = 5
UPDATE uc_t SET @i += i, i += @i, @k = @i * 2, j = @k WHERE id = 1
SELECT @i, @k, i, j FROM uc_t WHERE id = 1
UPDATE uc_t SET @i = i += 1, j = @i WHERE id = 1
SELECT @i, j FROM uc_t WHERE id = 1
UPDATE uc_t SET @i = (SELECT MAX(x.i) FROM uc_t x WHERE x.id <= uc_t.id), i = 0 WHERE id = 1
SELECT @i, i FROM uc_t WHERE id = 1
ROLLBACK
GO
-- a running total
DECLARE @r int = 0, @s int = 3
DECLARE @t TABLE (n int, total int)
INSERT @t VALUES (1, 0), (2, 0), (3, 0)
UPDATE @t SET @r = total = @r + n
SELECT @r
SELECT * FROM @t ORDER BY n
SELECT @s *= 1.5
SELECT @s
GO
DECLARE @i int, @k int
BEGIN TRAN
;WITH c AS (SELECT TOP (1) id, i AS n, j FROM uc_t ORDER BY id) UPDATE c SET @i = n += 3, @k = n, j = @k;
SELECT @i, @k
SELECT i, j FROM uc_t WHERE id = 1
ROLLBACK
GO

-- with a trigger
CREATE TRIGGER uc_tr ON uc_t AFTER UPDATE AS
BEGIN
    DECLARE @n int
    SELECT @n = COUNT(*) FROM inserted i JOIN deleted d ON i.id = d.id AND i.i = d.i + 1
    UPDATE uc_t SET j += @n
END
GO
DECLARE @i int
BEGIN TRAN
UPDATE uc_t SET @i = i += 1 WHERE id = 1
SELECT @i, i, j FROM uc_t WHERE id = 1
ROLLBACK
GO
DROP TRIGGER uc_tr
GO
CREATE PROCEDURE uc_p @by int, @now int OUTPUT AS UPDATE uc_t SET @now = i += @by WHERE id = 1
GO
DECLARE @n int
BEGIN TRAN
EXEC uc_p 2, @n OUTPUT
EXEC uc_p 3, @n OUTPUT
SELECT @n
ROLLBACK
GO

-- the order of the SET clause
CREATE TABLE uc_z (id int PRIMARY KEY, a int, b int, c int)
GO
CREATE PROCEDURE uc_r AS
BEGIN
    SELECT * FROM uc_z ORDER BY id
    TRUNCATE TABLE uc_z
    INSERT uc_z VALUES (1, 10, 0, 0), (2, 20, 0, 0), (3, 30, 0, 0)
END
GO
EXEC uc_r
GO
DECLARE @v int = 100
UPDATE uc_z SET b = @v, @v = a
SELECT @v
EXEC uc_r
GO
DECLARE @v int = 100
UPDATE uc_z SET b = @v, @v = a = a + 1, c = @v
EXEC uc_r
GO
DECLARE @v int = 100
UPDATE uc_z SET b = @v, @v += a
EXEC uc_r
GO
DECLARE @v int = 100
UPDATE uc_z SET @v = a + 1, @v = @v + 1000, b = @v
SELECT @v
EXEC uc_r
GO
DECLARE @v int = 100, @w int = 7
UPDATE uc_z SET @w = @v, @v = a, b = @w, c = @v
SELECT @v, @w
EXEC uc_r
GO
DECLARE @v int = 100, @w int = 7
UPDATE uc_z SET @w = a + @v, b = @w, @v = @w, c = @v
EXEC uc_r
GO
DECLARE @v int = 100
UPDATE uc_z SET b = @v, @v = a = @v + 1, c = @v
EXEC uc_r
GO
DECLARE @v int = 100
UPDATE uc_z SET @v = a = @v + 1, @v = @v * 2, b = @v
SELECT @v
EXEC uc_r
GO
-- in a subquery, a variable has its value from before the statement
DECLARE @v int = 100
UPDATE uc_z SET b = (SELECT @v), c = (SELECT MAX(x.a) FROM uc_z x WHERE x.a <= @v), @v = a
SELECT @v
EXEC uc_r
GO
DECLARE @v int = 100
;WITH q AS (SELECT TOP (2) id, a AS n, b, c FROM uc_z ORDER BY id) UPDATE q SET b = @v, @v = n = n + 1, c = @v
EXEC uc_r
GO

-- with OUTPUT; a variable in its list has its value from before the statement, too
DECLARE @v int = 100
UPDATE uc_z SET @v += a, a = a * 2, b = @v OUTPUT inserted.a, deleted.a, inserted.b, @v WHERE id < 3
SELECT @@ROWCOUNT
SELECT @v
EXEC uc_r
GO
DECLARE @v int = 100
UPDATE uc_z SET @v = a = @v + 5 OUTPUT inserted.* WHERE id < 3
SELECT @v
EXEC uc_r
GO
DECLARE @v int = 100
DECLARE @o TABLE (x int, y int, z int)
UPDATE uc_z SET @v = a = @v + 1 OUTPUT inserted.a, deleted.a, @v INTO @o
SELECT @v
SELECT * FROM @o ORDER BY x
EXEC uc_r
GO
DECLARE @v int = 100
DECLARE @o TABLE (id int, a int, b int, c int)
UPDATE uc_z SET @v = @v + a, b = @v OUTPUT inserted.* INTO @o
SELECT * FROM @o ORDER BY id
EXEC uc_r
GO
DECLARE @v int = 100
;WITH q AS (SELECT TOP (2) * FROM uc_z ORDER BY id) UPDATE q SET @v = a = a + 5, b = @v OUTPUT inserted.a, deleted.a
SELECT @v
EXEC uc_r
GO
CREATE PROCEDURE uc_o AS
BEGIN
    DECLARE @v int = 1
    UPDATE uc_z SET @v = a = @v + a OUTPUT inserted.id, inserted.a
END
GO
DECLARE @o TABLE (id int, a int)
INSERT @o EXEC uc_o
SELECT * FROM @o ORDER BY id
EXEC uc_o
EXEC uc_r
GO
DECLARE @v int = 1
EXEC sp_executesql N'UPDATE uc_z SET @o += a, b = @o OUTPUT inserted.b', N'@o int OUTPUT', @v OUTPUT
SELECT @v
GO
EXEC uc_r
GO

-- before IN (SELECT ...) it has the value from the row before
DECLARE @v int = 100
UPDATE uc_z SET b = CASE WHEN @v IN (SELECT x.a FROM uc_z x) THEN 1 ELSE 0 END, @v = a
EXEC uc_r
GO

-- only variables: no column is changed
DECLARE @v int = 0
UPDATE uc_z SET @v = @v + a
SELECT @@ROWCOUNT
SELECT @v
EXEC uc_r
GO
DECLARE @v int = 0, @w int = 1
UPDATE uc_z SET @v = a, @w += @v OUTPUT inserted.id, @v WHERE id < 3
SELECT @v, @w
GO
DECLARE @v int = 0
DECLARE @o TABLE (id int)
UPDATE uc_z SET @v += a OUTPUT deleted.id INTO @o
SELECT @v
SELECT * FROM @o ORDER BY id
GO
DECLARE @v int = 0
;WITH q AS (SELECT * FROM uc_z WHERE id > 1) UPDATE q SET @v = @v + a
SELECT @v
EXEC uc_r
GO
CREATE TRIGGER uc_zt ON uc_z AFTER UPDATE AS SELECT COUNT(*) FROM inserted
GO
DECLARE @v int = 0
UPDATE uc_z SET @v = @v + a
GO
DROP TRIGGER uc_zt
GO

-- a string that is too long for the variable
DECLARE @s varchar(3)
UPDATE uc_z SET @s = 'abcdef', b = 1
GO
DECLARE @s varchar(3) = 'ab'
UPDATE uc_z SET @s += 'cd', b = 1
GO
DECLARE @s varchar(3)
UPDATE uc_z SET @s = CAST('abcdef' AS varchar(5))
GO
DECLARE @s varchar(3)
UPDATE uc_z SET @s = 'it''s cast('
GO
DECLARE @s varchar(3)
UPDATE uc_z SET @s = CAST('abcdef' AS varchar(3)), b = LEN(@s)
SELECT @s
UPDATE uc_z SET @s = 'abc   '
SELECT @s
SELECT @s = 'uvwxyz'
SELECT @s
EXEC uc_r
GO

-- not supported: the procedure can be created, and what comes before runs
CREATE PROCEDURE uc_n1 AS
BEGIN
    DECLARE @g varchar(40)
    SELECT 1
    UPDATE uc_t SET @g = NEWID(), v = LEFT(@g, 5)
END
GO
EXEC uc_n1
GO
CREATE PROCEDURE uc_n2 @do int AS
BEGIN
    DECLARE @i int
    SELECT 2
    IF @do = 1
        MERGE uc_t t USING (SELECT 1 id) s ON t.id = s.id WHEN MATCHED THEN UPDATE SET @i = i, i += 1;
    SELECT 3
END
GO
EXEC uc_n2 0
GO
EXEC uc_n2 1
GO
CREATE PROCEDURE uc_n3 AS
BEGIN
    DECLARE @v int = 100
    SELECT 4
    UPDATE uc_z SET @v = a, @v = b = 5, c = @v
END
GO
EXEC uc_n3
GO
SELECT * FROM uc_z ORDER BY id
GO
DROP PROCEDURE uc_n1, uc_n2, uc_n3, uc_o, uc_r
DROP TABLE uc_z
GO
SELECT id, i, j, v FROM uc_t ORDER BY id
GO
DROP PROCEDURE uc_p
DROP TABLE uc_t
GO
