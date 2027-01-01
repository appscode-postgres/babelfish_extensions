-- A default constraint keeps its name, in the case the script gave it, when the statement that adds it
-- runs again from a cached plan (a procedure called twice), and is dropped by the name in any case.
CREATE TABLE dcc_t1 (a int)
CREATE TABLE dcc_t2 (a int)
GO
CREATE PROCEDURE dcc_p @t sysname AS
BEGIN
    IF @t = 't1'
        ALTER TABLE dcc_t1 ADD b int CONSTRAINT DF_MixedCase_b DEFAULT 5
    ELSE
        ALTER TABLE dcc_t2 ADD b int CONSTRAINT DF_MixedCase_b2 DEFAULT 6
END
GO
EXEC dcc_p 't1'
EXEC dcc_p 't2'
GO
SELECT name FROM sys.default_constraints WHERE parent_object_id IN (OBJECT_ID(N'dcc_t1'), OBJECT_ID(N'dcc_t2')) ORDER BY name
GO
-- the batch again: the same statement text is executed a second time
CREATE TABLE dcc_t3 (a int)
GO
CREATE PROCEDURE dcc_q AS
    ALTER TABLE dcc_t3 ADD c int CONSTRAINT DF_Cached_c DEFAULT 1
GO
EXEC dcc_q
GO
ALTER TABLE dcc_t3 DROP CONSTRAINT df_cached_c
GO
ALTER TABLE dcc_t3 DROP COLUMN c
GO
EXEC dcc_q
GO
SELECT name FROM sys.default_constraints WHERE parent_object_id = OBJECT_ID(N'dcc_t3')
GO
DROP PROCEDURE dcc_q
DROP PROCEDURE dcc_p
DROP TABLE dcc_t3
DROP TABLE dcc_t2
DROP TABLE dcc_t1
GO
