-- @@ROWCOUNT (and the DONE count) after INSERT, UPDATE, DELETE and MERGE with an OUTPUT clause that sends
-- the rows to the client is the number of rows sent.
CREATE TABLE ror_t (id int PRIMARY KEY, v int)
GO
INSERT ror_t OUTPUT inserted.id VALUES (1, 10), (2, 20), (3, 30)
SELECT @@ROWCOUNT AS after_insert
GO
UPDATE ror_t SET v = v + 1 OUTPUT inserted.id, inserted.v WHERE id < 3
SELECT @@ROWCOUNT AS after_update
GO
MERGE ror_t AS t USING (VALUES (1, 100), (9, 900)) AS s(id, v) ON t.id = s.id
WHEN MATCHED THEN UPDATE SET v = s.v
WHEN NOT MATCHED THEN INSERT (id, v) VALUES (s.id, s.v)
OUTPUT $action, inserted.id;
SELECT @@ROWCOUNT AS after_merge
GO
DELETE ror_t OUTPUT deleted.id WHERE id > 2
SELECT @@ROWCOUNT AS after_delete
GO
-- no row: zero
DELETE ror_t OUTPUT deleted.id WHERE id > 100
SELECT @@ROWCOUNT AS after_empty
GO
-- inside a procedure
CREATE PROCEDURE ror_p AS
BEGIN
    UPDATE ror_t SET v = v OUTPUT inserted.id
    SELECT @@ROWCOUNT AS in_proc
END
GO
EXEC ror_p
GO
DROP PROCEDURE ror_p
DROP TABLE ror_t
GO
