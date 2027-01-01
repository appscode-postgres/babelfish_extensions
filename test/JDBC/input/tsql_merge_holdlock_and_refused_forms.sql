-- MERGE WITH (HOLDLOCK): in an explicit transaction, with XACT_ABORT ON, inside TRY/CATCH; the trigger runs once
-- per statement and OUTPUT returns each row once. Then the forms Babelfish refuses, each with its own error.
CREATE TABLE mh_t (id int PRIMARY KEY, v varchar(10))
CREATE TABLE mh_log (msg varchar(20), n int)
GO
CREATE TRIGGER mh_trg ON mh_t AFTER INSERT, UPDATE, DELETE AS INSERT mh_log SELECT 'fired', (SELECT COUNT(*) FROM inserted) + (SELECT COUNT(*) FROM deleted)
GO
SET XACT_ABORT ON
BEGIN TRANSACTION
BEGIN TRY
    MERGE mh_t WITH (HOLDLOCK) AS t USING (VALUES (1, 'a'), (2, 'b')) AS s (id, v) ON t.id = s.id
    WHEN MATCHED THEN UPDATE SET v = s.v
    WHEN NOT MATCHED THEN INSERT (id, v) VALUES (s.id, s.v)
    OUTPUT $action, inserted.id, inserted.v;
    MERGE mh_t WITH (HOLDLOCK) AS t USING (VALUES (1, 'A'), (3, 'c')) AS s (id, v) ON t.id = s.id
    WHEN MATCHED THEN UPDATE SET v = s.v
    WHEN NOT MATCHED THEN INSERT (id, v) VALUES (s.id, s.v)
    OUTPUT $action, deleted.id, inserted.id, inserted.v;
    COMMIT TRANSACTION
END TRY
BEGIN CATCH
    ROLLBACK TRANSACTION
    SELECT ERROR_NUMBER(), ERROR_MESSAGE()
END CATCH
SELECT id, v FROM mh_t ORDER BY id
SELECT msg, n FROM mh_log ORDER BY n
GO
-- SERIALIZABLE is the same hint
MERGE mh_t WITH (SERIALIZABLE) AS t USING (VALUES (3, 'cc')) AS s (id, v) ON t.id = s.id WHEN MATCHED THEN UPDATE SET v = s.v;
SELECT id, v FROM mh_t ORDER BY id
GO
-- a failing statement in a transaction rolls back and the error reaches the client
BEGIN TRANSACTION
BEGIN TRY
    MERGE mh_t WITH (HOLDLOCK) AS t USING (VALUES (9, 'z')) AS s (id, v) ON t.id = s.id WHEN NOT MATCHED THEN INSERT (id, v) VALUES (s.id, 'too long for the column');
    COMMIT TRANSACTION
END TRY
BEGIN CATCH
    ROLLBACK TRANSACTION
    SELECT 'caught', ERROR_NUMBER()
END CATCH
SELECT COUNT(*) FROM mh_t
GO
-- refused forms
MERGE TOP (50) PERCENT mh_t AS t USING (VALUES (1, 'a')) AS s (id, v) ON t.id = s.id WHEN MATCHED THEN DELETE;
GO
MERGE mh_t AS t USING (VALUES (1, 'a')) AS s (id, v) ON t.id = s.id WHEN MATCHED THEN DELETE
GO
MERGE mh_t AS t USING (VALUES (1, 'a')) AS s (id, v) ON t.id = s.id WHEN MATCHED THEN UPDATE SET v = 'x' WHEN MATCHED THEN DELETE;
GO
MERGE mh_t AS t USING (VALUES (1, 'a'), (1, 'b')) AS s (id, v) ON t.id = s.id WHEN MATCHED THEN UPDATE SET v = s.v;
GO
-- a target with an INSTEAD OF trigger
CREATE VIEW mh_v AS SELECT id, v FROM mh_t
GO
CREATE TRIGGER mh_v_trg ON mh_v INSTEAD OF INSERT AS INSERT mh_t SELECT id, v FROM inserted
GO
MERGE mh_v AS t USING (VALUES (7, 'q')) AS s (id, v) ON t.id = s.id WHEN NOT MATCHED THEN INSERT (id, v) VALUES (s.id, s.v);
GO
DROP TRIGGER mh_v_trg
GO
DROP VIEW mh_v
DROP TABLE mh_log
DROP TABLE mh_t
GO
