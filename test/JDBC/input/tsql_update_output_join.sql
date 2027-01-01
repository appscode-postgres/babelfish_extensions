-- UPDATE ... OUTPUT over a join: the SET list reads the joined table, and deleted/inserted work.
CREATE TABLE uoj_t(id int PRIMARY KEY, st int, k varchar(20))
CREATE TABLE uoj_u(id int, k varchar(20))
INSERT uoj_t VALUES (1, 1, 'a'), (2, 1, 'b'), (3, 1, 'c')
INSERT uoj_u VALUES (1, 'n1'), (2, 'n2')
GO
UPDATE x SET st = 5, k = u.k OUTPUT inserted.id, inserted.st FROM uoj_t x INNER JOIN uoj_u u ON u.id = x.id
GO
UPDATE x SET st = 7, k = u.k + 'x' OUTPUT deleted.id, deleted.st, deleted.k, inserted.st, inserted.k FROM uoj_t x INNER JOIN uoj_u u ON u.id = x.id
GO
DECLARE @ids TABLE (id int, oldk varchar(20), newk varchar(20))
UPDATE x SET st = 8, k = u.k OUTPUT inserted.id, deleted.k, inserted.k INTO @ids FROM uoj_t x, uoj_u u WHERE u.id = x.id AND x.st = 7
SELECT id, oldk, newk FROM @ids ORDER BY id
GO
UPDATE TOP (1) x SET st = 9 OUTPUT inserted.id FROM uoj_t x INNER JOIN uoj_u u ON u.id = x.id WHERE x.st = 8 AND u.id = 1
GO
UPDATE x SET st = 6 OUTPUT deleted.st, inserted.st FROM uoj_t x WHERE x.id = 3
GO
-- the procedure form Bitwarden uses: a table variable joined to the target
CREATE PROCEDURE uoj_p @j nvarchar(max) AS
BEGIN
    DECLARE @u TABLE (id int, k varchar(20))
    INSERT @u SELECT id, k FROM OPENJSON(@j) WITH (id int '$.id', k varchar(20) '$.k')
    DECLARE @done TABLE (id int)
    UPDATE OU SET OU.st = 2, OU.k = U.k OUTPUT inserted.id INTO @done FROM uoj_t OU INNER JOIN @u U ON U.id = OU.id WHERE OU.st = 9
    SELECT id FROM @done ORDER BY id
END
GO
EXEC uoj_p N'[{"id":1,"k":"z1"},{"id":2,"k":"z2"}]'
SELECT id, st, k FROM uoj_t ORDER BY id
GO
DROP PROCEDURE uoj_p
DROP TABLE uoj_t, uoj_u
GO
