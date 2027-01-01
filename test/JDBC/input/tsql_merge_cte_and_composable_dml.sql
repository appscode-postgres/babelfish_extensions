SET NOCOUNT ON
GO
CREATE TABLE tgt(id int PRIMARY KEY, grp int NOT NULL DEFAULT 1, v nvarchar(20), n int NULL)
CREATE TABLE src(id int, v nvarchar(20), n int NULL)
CREATE TABLE hist(act nvarchar(10), id int, v nvarchar(20), at int DEFAULT 99)
CREATE TABLE other(id int PRIMARY KEY, label nvarchar(20))
GO
CREATE PROCEDURE rst AS BEGIN DELETE hist; DELETE tgt; DELETE src; DELETE other; INSERT tgt VALUES(1,1,'a',1),(2,1,'b',2),(3,2,'c',3),(4,2,'d',NULL); INSERT src VALUES(2,'B',20),(3,'C',30),(5,'E',50); INSERT other VALUES(1,'one'),(2,'two') END
GO
CREATE PROCEDURE show @t varchar(60) AS SELECT @t AS t, id, grp, v, n FROM tgt ORDER BY id
GO
EXEC rst; WITH t AS (SELECT * FROM tgt WHERE grp=1) MERGE t USING src s ON t.id=s.id WHEN MATCHED THEN UPDATE SET v=s.v WHEN NOT MATCHED BY SOURCE THEN DELETE; SELECT 'C1 rowcount',@@ROWCOUNT; EXEC show 'C1 filter limits matches and deletes'
GO
EXEC rst; BEGIN TRY WITH t AS (SELECT * FROM tgt WHERE grp=1) MERGE t USING src s ON t.id=s.id WHEN NOT MATCHED THEN INSERT(id,v,n) VALUES(s.id,s.v,s.n); END TRY BEGIN CATCH SELECT 'C2 error',ERROR_NUMBER() END CATCH; EXEC show 'C2 row outside filter is inserted again'
GO
EXEC rst; WITH t AS (SELECT * FROM tgt WHERE grp=2) MERGE t USING (SELECT * FROM src WHERE id<>2) s ON t.id=s.id WHEN MATCHED THEN UPDATE SET v=s.v,n+=s.n WHEN NOT MATCHED THEN INSERT(id,grp,v) VALUES(s.id,2,s.v) WHEN NOT MATCHED BY SOURCE THEN UPDATE SET v='gone' OUTPUT $action,inserted.id,deleted.v,inserted.v; EXEC show 'C3 all clauses with OUTPUT'
GO
EXEC rst; WITH t(k,txt) AS (SELECT id,v FROM tgt WHERE grp=1) MERGE t USING src s ON t.k=s.id WHEN MATCHED THEN UPDATE SET txt=s.v WHEN NOT MATCHED AND s.id=5 THEN INSERT(k,txt) VALUES(s.id,s.v); EXEC show 'C4 renamed columns'
GO
EXEC rst; WITH s AS (SELECT id,v FROM src), t AS (SELECT id,v,grp FROM tgt WHERE grp=1) MERGE t USING s ON t.id=s.id WHEN MATCHED THEN DELETE; EXEC show 'C5 CTE source and CTE target'
GO
EXEC rst; WITH a AS (SELECT * FROM tgt WHERE n IS NOT NULL), t AS (SELECT * FROM a WHERE grp=2) MERGE t USING src s ON t.id=s.id WHEN NOT MATCHED BY SOURCE THEN DELETE WHEN MATCHED THEN UPDATE SET v='nested'; EXEC show 'C6 CTE on CTE'
GO
EXEC rst; WITH t AS (SELECT g.id,g.v,o.label FROM tgt g JOIN other o ON o.id=g.id) MERGE t USING src s ON t.id=s.id WHEN MATCHED THEN UPDATE SET v=s.v+t.label; EXEC show 'C7 join in CTE target, one table updated'
GO
EXEC rst; BEGIN TRY EXEC('WITH t AS (SELECT grp,COUNT(*) c FROM tgt GROUP BY grp) MERGE t USING src s ON t.grp=s.id WHEN MATCHED THEN DELETE;') END TRY BEGIN CATCH SELECT 'C8 aggregate CTE error',ERROR_NUMBER() END CATCH
GO
EXEC rst; WITH t AS (SELECT TOP (1) * FROM tgt ORDER BY id DESC) MERGE t USING (SELECT 0 id) s ON t.id=s.id WHEN NOT MATCHED BY SOURCE THEN DELETE; EXEC show 'C9 TOP in CTE target'
GO
EXEC rst; WITH t AS (SELECT id,v,n*2 AS dbl FROM tgt) MERGE t USING src s ON t.id=s.id WHEN MATCHED AND t.dbl>4 THEN UPDATE SET v='dbl'; EXEC show 'C10 expression column read'
GO
EXEC rst; INSERT INTO hist(act,id,v) SELECT act,id,v FROM (MERGE tgt t USING src s ON t.id=s.id WHEN MATCHED THEN UPDATE SET v=s.v WHEN NOT MATCHED THEN INSERT(id,v) VALUES(s.id,s.v) OUTPUT $action,inserted.id,deleted.v) AS m(act,id,v); SELECT 'D1 rowcount',@@ROWCOUNT; SELECT 'D1',* FROM hist ORDER BY id; EXEC show 'D1 target'
GO
EXEC rst; INSERT INTO hist(act,id,v) SELECT act,id,v FROM (MERGE tgt t USING src s ON t.id=s.id WHEN MATCHED THEN UPDATE SET v=s.v WHEN NOT MATCHED BY SOURCE THEN DELETE OUTPUT $action act,ISNULL(inserted.id,deleted.id) id,deleted.v) AS m WHERE m.act='DELETE'; SELECT 'D2 where',* FROM hist ORDER BY id; EXEC show 'D2 all changes still applied'
GO
EXEC rst; INSERT hist(act,id,v) SELECT 'upd',id,v FROM (UPDATE tgt SET v=v+'!' OUTPUT inserted.id,inserted.v WHERE grp=1) u; SELECT 'D3 update',* FROM hist ORDER BY id
GO
EXEC rst; INSERT hist(act,id,v) SELECT 'del',id,v FROM (DELETE FROM tgt OUTPUT deleted.id,deleted.v WHERE grp=2) d WHERE id>3; SELECT 'D4 delete',* FROM hist ORDER BY id; EXEC show 'D4 target'
GO
EXEC rst; INSERT hist(act,id,v) SELECT 'ins',id,v FROM (INSERT tgt(id,v) OUTPUT inserted.id,inserted.v SELECT id+10,v FROM src) i; SELECT 'D5 insert',* FROM hist ORDER BY id
GO
EXEC rst; INSERT hist(act,id,v) OUTPUT inserted.act,inserted.id SELECT act,id,'o' FROM (MERGE tgt t USING src s ON t.id=s.id WHEN MATCHED THEN DELETE OUTPUT $action,deleted.id) m(act,id); SELECT 'D6 outer OUTPUT',COUNT(*) FROM hist
GO
EXEC rst; DECLARE @h TABLE(a nvarchar(10),i int); INSERT @h SELECT a,i FROM (MERGE tgt t USING src s ON t.id=s.id WHEN MATCHED THEN UPDATE SET n=0 OUTPUT $action,inserted.id) m(a,i); SELECT 'D7 table variable',* FROM @h ORDER BY i
GO
EXEC rst; WITH s AS (SELECT * FROM src WHERE id<5) INSERT hist(act,id) SELECT a,i FROM (MERGE tgt t USING s ON t.id=s.id WHEN MATCHED THEN UPDATE SET n=0 OUTPUT $action,inserted.id) m(a,i); SELECT 'D8 with CTE',act,id FROM hist ORDER BY id
GO
EXEC rst; BEGIN TRY EXEC('SELECT * FROM (MERGE tgt t USING src s ON t.id=s.id WHEN MATCHED THEN DELETE OUTPUT deleted.id) m;') END TRY BEGIN CATCH SELECT 'D9 outside INSERT, error',ERROR_NUMBER() END CATCH; EXEC show 'D9 unchanged'
GO
EXEC rst; BEGIN TRY EXEC('INSERT hist(act,id) SELECT m.a,m.i FROM (MERGE tgt t USING src s ON t.id=s.id WHEN MATCHED THEN DELETE OUTPUT $action,deleted.id) m(a,i) JOIN other o ON o.id=m.i;') END TRY BEGIN CATCH SELECT 'D10 join, error',ERROR_NUMBER() END CATCH
GO
EXEC rst; BEGIN TRY EXEC('INSERT hist(act,id) SELECT m.a,m.i FROM (MERGE tgt t USING src s ON t.id=s.id WHEN MATCHED THEN DELETE OUTPUT $action,deleted.id) m(a,i) LEFT JOIN other o ON o.id=m.i JOIN other p ON p.id=m.i CROSS JOIN src;') END TRY BEGIN CATCH SELECT 'D10 three joins, error',ERROR_NUMBER() END CATCH
GO
EXEC rst; BEGIN TRY EXEC('INSERT hist(act,id) SELECT m.a,m.i FROM (MERGE tgt t USING src s ON t.id=s.id WHEN MATCHED THEN DELETE OUTPUT $action,deleted.id) m(a,i) CROSS APPLY (SELECT 1 x) o LEFT JOIN other p ON p.id=m.i;') END TRY BEGIN CATCH SELECT 'D10 apply, error',ERROR_NUMBER() END CATCH
GO
EXEC rst; BEGIN TRY EXEC('INSERT hist(act,id) SELECT m.a,m.i FROM (MERGE tgt t USING src s ON t.id=s.id WHEN MATCHED THEN DELETE OUTPUT $action,deleted.id) m(a,i) , other o;') END TRY BEGIN CATCH SELECT 'D10 comma, error',ERROR_NUMBER() END CATCH
GO
CREATE TRIGGER ht ON hist AFTER INSERT AS RETURN
GO
EXEC rst; BEGIN TRY EXEC('INSERT hist(act,id) SELECT a,i FROM (MERGE tgt t USING src s ON t.id=s.id WHEN MATCHED THEN DELETE OUTPUT $action,deleted.id) m(a,i);') END TRY BEGIN CATCH SELECT 'D11 trigger on INSERT target, error',ERROR_NUMBER() END CATCH
GO
DROP TRIGGER ht
GO
ALTER TABLE hist ADD CONSTRAINT ck CHECK(id<>3)
GO
EXEC rst; BEGIN TRY INSERT hist(act,id) SELECT a,i FROM (MERGE tgt t USING src s ON t.id=s.id WHEN MATCHED THEN DELETE OUTPUT $action,deleted.id) m(a,i); END TRY BEGIN CATCH SELECT 'D12 failing INSERT, error',ERROR_NUMBER() END CATCH; EXEC show 'D12 both undone'
GO
DROP PROCEDURE rst; DROP PROCEDURE show; DROP TABLE tgt,src,hist,other
GO
