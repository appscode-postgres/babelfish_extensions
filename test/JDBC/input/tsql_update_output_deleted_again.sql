-- OUTPUT deleted is the row before the UPDATE each time the statement runs, also when its plan is made again
CREATE TABLE uod_t (id int, v int, w varchar(10))
CREATE TABLE uod_s (sid int, add_v int)
CREATE TABLE uod_log (what varchar(30), d int, i int)
INSERT uod_t VALUES (1, 0, 'a'), (2, 0, 'b'), (3, 0, 'c')
INSERT uod_s VALUES (1, 10), (2, 20)
GO
DECLARE @n int = 0
DECLARE @o TABLE (d int, i int)
WHILE @n < 4
BEGIN
  SET @n += 1
  UPDATE uod_t SET v = @n OUTPUT deleted.v, inserted.v INTO @o WHERE id = 1
  UPDATE t SET v = t.v + 1 OUTPUT deleted.v, inserted.v INTO @o FROM uod_s s JOIN uod_t t ON s.sid = t.id WHERE t.id = 2;
  WITH c AS (SELECT * FROM uod_t WHERE id = 3) UPDATE c SET v = v + 1 OUTPUT deleted.v, inserted.v INTO @o
END
SELECT d, i, COUNT(*) FROM @o GROUP BY d, i ORDER BY d, i
GO
CREATE PROCEDURE uod_p @n int AS
  UPDATE uod_t SET v = @n OUTPUT deleted.v, inserted.v INTO uod_log (d, i) WHERE id = 1
  UPDATE uod_t SET v = @n OUTPUT deleted.v, inserted.v WHERE id = 2
GO
EXEC uod_p 10
GO
ALTER TABLE uod_t ADD z int DEFAULT 7
GO
EXEC uod_p 20
GO
EXEC uod_p 30
GO
SELECT d, i FROM uod_log ORDER BY i
GO
-- the SET list reads the column that OUTPUT shows
UPDATE uod_t SET v = v + 1 OUTPUT deleted.v, inserted.v WHERE id = 1
GO
-- expressions, all columns, a column of the other table, TOP
UPDATE uod_t SET v = v + 1 OUTPUT deleted.v * 100 AS old100, inserted.v - deleted.v AS diff, COALESCE(deleted.w, 'x') WHERE id = 1
GO
UPDATE t SET v = s.add_v OUTPUT deleted.*, inserted.v, s.sid FROM uod_s s JOIN uod_t t ON s.sid = t.id WHERE s.sid = 2
GO
UPDATE t SET v = ISNULL(s.add_v, -1) OUTPUT deleted.id, deleted.v, inserted.v FROM uod_t t LEFT JOIN uod_s s ON s.sid = t.id WHERE t.id = 3
GO
UPDATE TOP (1) uod_t SET v = v + 1 OUTPUT deleted.v, inserted.v WHERE id = 3
GO
UPDATE t SET v = 5 OUTPUT inserted.v FROM dbo.uod_t t WHERE t.id = 3
GO
-- a view
CREATE VIEW uod_v AS SELECT id AS vid, v AS vv FROM uod_t WHERE id < 3
GO
UPDATE uod_v SET vv = vv + 1 OUTPUT deleted.vv, inserted.vv WHERE vid = 1
GO
-- a trigger that changes the table again, and reads inserted and deleted itself
CREATE TRIGGER uod_tr ON uod_s AFTER UPDATE AS
  UPDATE t SET v = i.add_v OUTPUT deleted.v, inserted.v INTO uod_log (d, i) FROM uod_t t JOIN inserted i ON i.sid = t.id JOIN deleted d ON d.sid = i.sid WHERE d.add_v <> i.add_v
GO
TRUNCATE TABLE uod_log
UPDATE uod_s SET add_v = add_v + 1
SELECT d, i FROM uod_log ORDER BY i
GO
UPDATE uod_s SET add_v = add_v + 1
SELECT d, i FROM uod_log ORDER BY i
GO
DROP TRIGGER uod_tr
DROP VIEW uod_v
DROP PROCEDURE uod_p
DROP TABLE uod_t
DROP TABLE uod_s
DROP TABLE uod_log
GO
