-- WHEN NOT MATCHED BY SOURCE makes MERGE a full join; a condition of ON that reads one side only
-- (such as "t.GroupId = @Id") must not break it, for any type and any kind of source.
CREATE TABLE mnb_t(cid uniqueidentifier, gid uniqueidentifier, ro bit)
CREATE TABLE mnb_s(id uniqueidentifier, ro bit)
GO
DECLARE @g uniqueidentifier = '00000000-0000-4000-8000-0000000000aa'
DECLARE @o uniqueidentifier = '00000000-0000-4000-8000-0000000000bb'
INSERT mnb_t VALUES ('00000000-0000-4000-8000-000000000001', @g, 0), ('00000000-0000-4000-8000-000000000002', @g, 0), ('00000000-0000-4000-8000-000000000003', @o, 0)
INSERT mnb_s VALUES ('00000000-0000-4000-8000-000000000002', 1), ('00000000-0000-4000-8000-000000000004', 0)
MERGE mnb_t AS t USING mnb_s AS s ON t.cid = s.id AND t.gid = @g
WHEN NOT MATCHED BY TARGET THEN INSERT (cid, gid, ro) VALUES (s.id, @g, s.ro)
WHEN MATCHED AND t.ro <> s.ro THEN UPDATE SET t.ro = s.ro
WHEN NOT MATCHED BY SOURCE AND t.gid = @g THEN DELETE
OUTPUT $action, inserted.cid, deleted.cid;
SELECT cid, gid, ro FROM mnb_t ORDER BY cid, gid
GO
-- a table variable as the source
DELETE mnb_t
DECLARE @g uniqueidentifier = '00000000-0000-4000-8000-0000000000aa'
INSERT mnb_t VALUES ('00000000-0000-4000-8000-000000000001', @g, 0), ('00000000-0000-4000-8000-000000000002', @g, 0)
DECLARE @src TABLE (id uniqueidentifier, ro bit)
INSERT @src VALUES ('00000000-0000-4000-8000-000000000002', 1), ('00000000-0000-4000-8000-000000000004', 0)
MERGE mnb_t AS t USING @src AS s ON t.cid = s.id AND t.gid = @g
WHEN NOT MATCHED BY SOURCE AND t.gid = @g THEN DELETE;
SELECT cid FROM mnb_t ORDER BY cid
GO
-- integer keys, a condition on the source side
CREATE TABLE mnb_i(id int, v int)
INSERT mnb_i VALUES (1, 1), (2, 2), (3, 3)
DECLARE @src TABLE (id int, v int)
INSERT @src VALUES (2, 20), (4, 40)
MERGE mnb_i AS t USING @src AS s ON t.id = s.id AND s.v > 0
WHEN MATCHED THEN UPDATE SET t.v = s.v
WHEN NOT MATCHED BY SOURCE AND t.id > 1 THEN DELETE;
SELECT id, v FROM mnb_i ORDER BY id
GO
DROP TABLE mnb_i, mnb_t, mnb_s
GO
