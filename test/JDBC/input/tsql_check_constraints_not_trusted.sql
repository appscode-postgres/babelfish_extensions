-- WITH NOCHECK leaves a constraint not trusted until it is validated.
CREATE TABLE nt_p (id int PRIMARY KEY)
CREATE TABLE nt_c (id int, pid int, v int)
INSERT nt_p VALUES (1)
INSERT nt_c VALUES (1, 1, 5), (2, 99, -5)
GO
ALTER TABLE nt_c WITH NOCHECK ADD CONSTRAINT nt_fk FOREIGN KEY (pid) REFERENCES nt_p (id)
GO
ALTER TABLE nt_c WITH NOCHECK ADD CONSTRAINT nt_ck CHECK (v > 0)
GO
ALTER TABLE nt_c ADD CONSTRAINT nt_ck2 CHECK (id > 0)
GO
SELECT name, is_not_trusted FROM sys.check_constraints WHERE parent_object_id = OBJECT_ID(N'nt_c') ORDER BY name
GO
SELECT name, is_not_trusted FROM sys.foreign_keys WHERE parent_object_id = OBJECT_ID(N'nt_c') ORDER BY name
GO
-- validation fails on the rows that break it
ALTER TABLE nt_c WITH CHECK CHECK CONSTRAINT nt_ck
GO
DELETE nt_c WHERE id = 2
GO
ALTER TABLE nt_c WITH CHECK CHECK CONSTRAINT nt_ck
ALTER TABLE nt_c WITH CHECK CHECK CONSTRAINT nt_fk
GO
SELECT name, is_not_trusted FROM sys.check_constraints WHERE parent_object_id = OBJECT_ID(N'nt_c') ORDER BY name
GO
SELECT name, is_not_trusted FROM sys.foreign_keys WHERE parent_object_id = OBJECT_ID(N'nt_c') ORDER BY name
GO
DROP TABLE nt_c
DROP TABLE nt_p
GO
