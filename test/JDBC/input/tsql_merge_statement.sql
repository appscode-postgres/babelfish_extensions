SET NOCOUNT ON
GO
CREATE TABLE tgt(id int PRIMARY KEY, v nvarchar(20), n int NULL, c AS n*2)
CREATE TABLE src(id int, v nvarchar(20), n int NULL)
CREATE TABLE logt(act nvarchar(10), oldid int, newid int, oldv nvarchar(20), newv nvarchar(20))
GO
CREATE PROCEDURE rst AS BEGIN DELETE tgt; DELETE src; DELETE logt; INSERT tgt(id,v,n) VALUES(1,'a',1),(2,'b',2),(3,'c',NULL); INSERT src VALUES(2,'B',20),(3,'C',30),(4,'D',40),(NULL,'N',0) END
GO
CREATE PROCEDURE show @t varchar(60) AS SELECT @t AS t, id, v, n, c FROM tgt ORDER BY id
GO
EXEC rst; MERGE INTO tgt AS t USING src AS s ON t.id=s.id WHEN MATCHED THEN UPDATE SET t.v=s.v, n=s.n WHEN NOT MATCHED BY TARGET AND s.id IS NOT NULL THEN INSERT(id,v,n) VALUES(s.id,s.v,s.n) WHEN NOT MATCHED BY SOURCE THEN DELETE; SELECT '01 rowcount',@@ROWCOUNT; EXEC show '01 all three'
GO
EXEC rst; MERGE tgt t USING src s ON t.id=s.id WHEN MATCHED AND s.n>25 THEN DELETE WHEN MATCHED THEN UPDATE SET v=s.v; SELECT '02 rowcount',@@ROWCOUNT; EXEC show '02 no INTO/AS, two matched'
GO
EXEC rst; MERGE tgt AS t USING (VALUES(1,N'x'),(9,N'y')) AS s(id,v) ON t.id=s.id WHEN MATCHED THEN UPDATE SET v=s.v WHEN NOT MATCHED THEN INSERT(id,v) VALUES(s.id,s.v) OUTPUT $action, deleted.id, inserted.id, deleted.v, inserted.v; 
GO
EXEC rst; MERGE tgt AS t USING src AS s ON t.id=s.id WHEN MATCHED THEN UPDATE SET v=s.v WHEN NOT MATCHED BY SOURCE THEN DELETE OUTPUT $action, deleted.id, inserted.id, deleted.v, inserted.v INTO logt; SELECT '04 log',* FROM logt ORDER BY oldid
GO
EXEC rst; DECLARE @o TABLE(a nvarchar(10), i int, srcv nvarchar(20)); MERGE tgt AS t USING src AS s ON t.id=s.id AND s.id>2 WHEN MATCHED THEN UPDATE SET n=t.n+s.n OUTPUT $action, inserted.id, s.v INTO @o; SELECT '05 table var',* FROM @o; EXEC show '05 null arithmetic'
GO
EXEC rst; WITH x AS (SELECT id,v FROM src WHERE id=4) MERGE tgt WITH (HOLDLOCK) AS t USING x ON t.id=x.id WHEN NOT MATCHED THEN INSERT(id,v) VALUES(x.id,x.v); EXEC show '06 CTE source, HOLDLOCK'
GO
EXEC rst; WITH y AS (SELECT * FROM tgt WHERE id<=2) MERGE y AS t USING src s ON t.id=s.id WHEN NOT MATCHED BY SOURCE THEN DELETE WHEN MATCHED THEN UPDATE SET v='cte'; EXEC show '07 CTE target'
GO
EXEC rst; INSERT src VALUES(2,'dup',5); BEGIN TRY MERGE tgt t USING src s ON t.id=s.id WHEN MATCHED THEN UPDATE SET v=s.v; END TRY BEGIN CATCH SELECT '08 error',ERROR_NUMBER() END CATCH; EXEC show '08 duplicate source'
GO
EXEC rst; DECLARE @id int=5,@v nvarchar(20)=N'p'; MERGE tgt t USING (SELECT @id AS id,@v AS v) s ON t.id=s.id WHEN MATCHED THEN UPDATE SET v=s.v WHEN NOT MATCHED THEN INSERT VALUES(s.id,s.v,DEFAULT); EXEC show '09 variables, INSERT VALUES DEFAULT'
GO
EXEC rst; MERGE TOP (1) tgt t USING (SELECT 1 id) s ON t.id=s.id WHEN MATCHED THEN DELETE; SELECT '10 top',COUNT(*) FROM tgt
GO
EXEC rst; MERGE tgt t USING src s ON t.id=s.id WHEN MATCHED THEN UPDATE SET n+=s.n, v=UPPER(t.v)+ISNULL(s.v,'') ; EXEC show '11 compound assignment'
GO
CREATE TRIGGER trg ON tgt AFTER INSERT,UPDATE,DELETE AS BEGIN SET NOCOUNT ON; INSERT logt(act,oldid,newid) SELECT 'trg',(SELECT COUNT(*) FROM deleted),(SELECT COUNT(*) FROM inserted) END
GO
EXEC rst; DELETE logt; MERGE tgt t USING src s ON t.id=s.id WHEN MATCHED THEN UPDATE SET v=s.v WHEN NOT MATCHED AND s.id IS NOT NULL THEN INSERT(id,v) VALUES(s.id,s.v) WHEN NOT MATCHED BY SOURCE THEN DELETE; SELECT '12 trigger',act,oldid,newid FROM logt ORDER BY 3,4
GO
DROP TRIGGER trg
GO
CREATE TABLE idt(k int IDENTITY(10,1) PRIMARY KEY, id int, v nvarchar(20)); 
GO
EXEC rst; DECLARE @m TABLE(k int, id int); MERGE idt USING src s ON 1=0 WHEN NOT MATCHED THEN INSERT(id,v) VALUES(s.id,s.v) OUTPUT inserted.k, s.id INTO @m; SELECT '13 identity map',COUNT(*),MIN(k),MAX(k) FROM @m; SELECT '13 scope_identity',SCOPE_IDENTITY()
GO
CREATE PROCEDURE up @id int,@v nvarchar(20) AS BEGIN SET NOCOUNT ON; MERGE INTO dbo.tgt AS [t] USING (SELECT @id) AS s(id) ON [t].[id]=s.id WHEN MATCHED THEN UPDATE SET [v]=@v WHEN NOT MATCHED THEN INSERT([id],[v]) VALUES(@id,@v) OUTPUT $action,inserted.*; END
GO
EXEC rst; EXEC up 1,N'proc'; EXEC up 7,N'proc'
GO
EXEC rst; BEGIN TRY MERGE tgt t USING (SELECT 8 id) s ON t.id=s.id WHEN NOT MATCHED THEN INSERT(id,v) VALUES(1,'pk'); END TRY BEGIN CATCH SELECT '15 pk error',ERROR_NUMBER() END CATCH
GO
EXEC rst; MERGE tgt t USING src s ON t.id=s.id WHEN MATCHED THEN UPDATE SET v=s.v OPTION (RECOMPILE); SELECT '16 option',@@ROWCOUNT
GO
EXEC rst; MERGE tgt t USING src s ON t.id=s.id WHEN MATCHED THEN UPDATE SET v=s.v
GO
CREATE VIEW vt AS SELECT id,v FROM tgt
GO
EXEC rst; MERGE vt t USING src s ON t.id=s.id WHEN MATCHED THEN UPDATE SET v='view'; EXEC show '18 view target'
GO
CREATE TABLE #tt(id int, v nvarchar(20)); EXEC rst; MERGE #tt t USING tgt s ON t.id=s.id WHEN NOT MATCHED THEN INSERT(id,v) VALUES(s.id,s.v); SELECT '19 temp',COUNT(*) FROM #tt
GO
EXEC rst; INSERT logt(act,oldid) SELECT a,i FROM (MERGE tgt t USING src s ON t.id=s.id WHEN MATCHED THEN UPDATE SET v=s.v OUTPUT $action,inserted.id) AS m(a,i); SELECT '20 insert from merge',act,oldid FROM logt ORDER BY oldid
GO
DROP PROCEDURE up; DROP PROCEDURE rst; DROP PROCEDURE show; DROP VIEW vt; DROP TABLE tgt,src,logt,idt
GO
