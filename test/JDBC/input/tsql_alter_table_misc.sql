-- ALTER TABLE DROP <name> without a keyword drops a constraint; ADD with several items;
-- CREATE INDEX ... WITH (DROP_EXISTING = ON); index names longer than 63 bytes.
CREATE TABLE atm_p (id int PRIMARY KEY)
CREATE TABLE atm_c (id int PRIMARY KEY, pid int, CONSTRAINT FK_atm_c_p FOREIGN KEY (pid) REFERENCES atm_p (id), CONSTRAINT CK_atm_c_id CHECK (id > 0))
GO
SELECT LOWER(name) FROM sys.foreign_keys WHERE parent_object_id = OBJECT_ID(N'atm_c')
GO
ALTER TABLE atm_c DROP FK_atm_c_p
GO
SELECT LOWER(name) FROM sys.foreign_keys WHERE parent_object_id = OBJECT_ID(N'atm_c')
GO
ALTER TABLE atm_c DROP CK_atm_c_id
GO
INSERT atm_c VALUES (-1, 5)
SELECT id, pid FROM atm_c
GO
-- the same form drops a column when no constraint has that name
ALTER TABLE atm_c ADD z int NULL
GO
ALTER TABLE atm_c DROP z
GO
SELECT COUNT(*) FROM sys.columns WHERE object_id = OBJECT_ID(N'atm_c') AND name = N'z'
GO
-- a name that is neither
ALTER TABLE atm_c DROP no_such_thing
GO
-- several added items in one statement
ALTER TABLE atm_c ADD x int NULL, y varchar(10) NOT NULL DEFAULT 'yy', CONSTRAINT UQ_atm_c_x UNIQUE (x)
GO
SELECT id, pid, x, y FROM atm_c
GO
-- DROP_EXISTING replaces an index of that name
CREATE INDEX IX_atm_c_pid ON atm_c (pid)
GO
CREATE INDEX IX_atm_c_pid ON atm_c (pid, x) WITH (DROP_EXISTING = ON)
GO
SELECT LOWER(i.name), COUNT(*) AS key_columns FROM sys.indexes i INNER JOIN sys.index_columns ic ON ic.object_id = i.object_id AND ic.index_id = i.index_id WHERE i.object_id = OBJECT_ID(N'atm_c') AND i.name = N'IX_atm_c_pid' GROUP BY i.name
GO
-- without an index of that name, the index is simply created
CREATE INDEX IX_atm_c_nothere ON atm_c (y) WITH (DROP_EXISTING = ON)
GO
-- a name longer than 63 bytes is reported in full
CREATE INDEX IX_atm_c_an_index_name_that_is_much_longer_than_sixty_three_bytes_in_total ON atm_c (y)
GO
SELECT LOWER(name) FROM sys.indexes WHERE object_id = OBJECT_ID(N'atm_c') AND name = N'IX_atm_c_an_index_name_that_is_much_longer_than_sixty_three_bytes_in_total'
GO
DROP INDEX IX_atm_c_an_index_name_that_is_much_longer_than_sixty_three_bytes_in_total ON atm_c
GO
DROP TABLE atm_c, atm_p
GO
