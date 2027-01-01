-- constraint indexes and CREATE INDEX keep the case of the name they were given
CREATE TABLE apps_nc_old (Id int NOT NULL CONSTRAINT PK_Apps_Old PRIMARY KEY, Val int CONSTRAINT UQ_Apps_Val UNIQUE, Txt varchar(10))
GO
CREATE INDEX IX_Apps_Mixed ON apps_nc_old (Val, Txt)
GO
CREATE /* index foo */ INDEX /* c */ IX_Apps_Comment ON apps_nc_old (Txt)
GO
-- a name longer than 63 bytes is reported in full
CREATE INDEX [IX Apps A Very Long Index Name That Goes Past The Limit Of Sixty Three Bytes] ON apps_nc_old (Txt, Val)
GO
ALTER TABLE apps_nc_old ADD CONSTRAINT UQ_Apps_Added UNIQUE (Txt)
GO
SELECT name, index_id, type_desc, is_primary_key, is_unique_constraint FROM sys.indexes WHERE object_id = OBJECT_ID('apps_nc_old') ORDER BY index_id
GO
SELECT name, stats_id FROM sys.stats WHERE object_id = OBJECT_ID('apps_nc_old') ORDER BY stats_id
GO
CREATE TABLE #apps_st (tqual sysname NULL, towner sysname NULL, tname sysname NULL, nunq smallint NULL, iqual sysname NULL, iname sysname NULL, typ smallint NULL, seq smallint NULL, cn sysname NULL, co char(1) NULL, card int NULL, pg int NULL, fc varchar(128) NULL)
GO
INSERT INTO #apps_st EXEC sp_statistics 'apps_nc_old'
GO
SELECT DISTINCT iname FROM #apps_st WHERE iname IS NOT NULL ORDER BY 1
GO
DROP TABLE #apps_st
GO
EXEC sp_rename 'apps_nc_old', 'apps_nc_new'
GO
SELECT name FROM sys.indexes WHERE object_id = OBJECT_ID('apps_nc_new') AND name IS NOT NULL ORDER BY index_id
GO
DROP TABLE apps_nc_new
GO
