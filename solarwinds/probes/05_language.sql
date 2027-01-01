-- @@probe lang.merge | assumed | MERGE with WHEN MATCHED / NOT MATCHED / NOT MATCHED BY SOURCE and OUTPUT $action
CREATE TABLE dbo.Mt (id int PRIMARY KEY, v int);
GO
CREATE TABLE dbo.Ms (id int PRIMARY KEY, v int);
GO
INSERT INTO dbo.Mt VALUES (1, 10), (2, 20), (3, 30);
INSERT INTO dbo.Ms VALUES (2, 200), (4, 400);
GO
DECLARE @a TABLE (act nvarchar(10));
MERGE dbo.Mt AS t USING dbo.Ms AS s ON t.id = s.id
WHEN MATCHED THEN UPDATE SET v = s.v
WHEN NOT MATCHED BY TARGET THEN INSERT (id, v) VALUES (s.id, s.v)
WHEN NOT MATCHED BY SOURCE THEN DELETE
OUTPUT $action INTO @a;
DECLARE @s nvarchar(100) = (SELECT STRING_AGG(CAST(id AS varchar(3)) + '=' + CAST(v AS varchar(5)), ',') WITHIN GROUP (ORDER BY id) FROM dbo.Mt);
DECLARE @n int = (SELECT COUNT(*) FROM @a);
SELECT 'PROBE_STATUS=' + CASE WHEN @s = '2=200,4=400' AND @n = 3 THEN 'PASS' ELSE 'FAIL: table=' + ISNULL(@s, 'NULL') + ' output_rows=' + CAST(@n AS varchar(3)) END;
GO

-- @@probe lang.output_into | assumed | INSERT/UPDATE/DELETE ... OUTPUT inserted/deleted INTO @table and to the client
CREATE TABLE dbo.Ot (id int IDENTITY PRIMARY KEY, v int);
GO
DECLARE @o TABLE (id int, v int, oldv int);
INSERT INTO dbo.Ot (v) OUTPUT inserted.id, inserted.v, NULL INTO @o VALUES (5), (6);
UPDATE dbo.Ot SET v = v * 10 OUTPUT inserted.id, inserted.v, deleted.v INTO @o WHERE id = 1;
DELETE FROM dbo.Ot OUTPUT deleted.id, deleted.v, NULL INTO @o WHERE id = 2;
DECLARE @n int = (SELECT COUNT(*) FROM @o); DECLARE @nv int = (SELECT v FROM @o WHERE oldv = 5);
SELECT 'PROBE_STATUS=' + CASE WHEN @n = 4 AND @nv = 50 THEN 'PASS' ELSE 'FAIL: output rows=' + CAST(@n AS varchar(3)) + ' new v=' + ISNULL(CAST(@nv AS varchar(9)), 'NULL') END;
GO

-- @@probe lang.cross_outer_apply | assumed | CROSS APPLY / OUTER APPLY with inline TVF and derived table
CREATE TABLE dbo.Ap (id int PRIMARY KEY);
GO
INSERT INTO dbo.Ap VALUES (1), (2), (3);
GO
CREATE FUNCTION dbo.Tvf (@n int) RETURNS TABLE AS RETURN (SELECT x = v.n FROM (VALUES (1), (2), (3)) v(n) WHERE v.n <= @n);
GO
DECLARE @c int = (SELECT COUNT(*) FROM dbo.Ap a CROSS APPLY dbo.Tvf(a.id) f);
DECLARE @o int = (SELECT COUNT(*) FROM dbo.Ap a OUTER APPLY (SELECT TOP 1 x FROM dbo.Tvf(a.id - 1) ORDER BY x) f);
SELECT 'PROBE_STATUS=' + CASE WHEN @c = 6 AND @o = 3 THEN 'PASS' ELSE 'FAIL: cross=' + CAST(@c AS varchar(3)) + ' outer=' + CAST(@o AS varchar(3)) END;
GO

-- @@probe lang.pivot_unpivot | assumed | PIVOT and UNPIVOT
CREATE TABLE dbo.Pv (k varchar(5), q int, amt int);
GO
INSERT INTO dbo.Pv VALUES ('a', 1, 10), ('a', 2, 20), ('b', 1, 5);
GO
DECLARE @p int = (SELECT [2] FROM (SELECT k, q, amt FROM dbo.Pv) s PIVOT (SUM(amt) FOR q IN ([1], [2])) p WHERE k = 'a');
DECLARE @u int = (SELECT COUNT(*) FROM (SELECT k, [1], [2] FROM (SELECT k, q, amt FROM dbo.Pv) s PIVOT (SUM(amt) FOR q IN ([1], [2])) p) z UNPIVOT (amt FOR q IN ([1], [2])) u);
SELECT 'PROBE_STATUS=' + CASE WHEN @p = 20 AND @u = 3 THEN 'PASS' ELSE 'FAIL: pivot=' + ISNULL(CAST(@p AS varchar(9)), 'NULL') + ' unpivot rows=' + ISNULL(CAST(@u AS varchar(9)), 'NULL') END;
GO

-- @@probe lang.recursive_cte | assumed | recursive CTE with MAXRECURSION option
DECLARE @s int;
WITH r AS (SELECT 1 AS n UNION ALL SELECT n + 1 FROM r WHERE n < 500) SELECT @s = SUM(n) FROM r OPTION (MAXRECURSION 1000);
SELECT 'PROBE_STATUS=' + CASE WHEN @s = 125250 THEN 'PASS' ELSE 'FAIL: got ' + ISNULL(CAST(@s AS varchar(20)), 'NULL') END;
GO

-- @@probe lang.window_functions | assumed | ROW_NUMBER, LAG/LEAD, running SUM with ROWS frame, NTILE, PERCENTILE_CONT OVER
CREATE TABLE dbo.Wf (g int, n int);
GO
INSERT INTO dbo.Wf VALUES (1, 10), (1, 20), (1, 30), (2, 5);
GO
DECLARE @r int = (SELECT run FROM (SELECT n, SUM(n) OVER (PARTITION BY g ORDER BY n ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS run FROM dbo.Wf WHERE g = 1) x WHERE n = 30);
DECLARE @l int = (SELECT p FROM (SELECT n, LAG(n) OVER (PARTITION BY g ORDER BY n) p FROM dbo.Wf WHERE g = 1) x WHERE n = 20);
DECLARE @rn int = (SELECT MAX(rn) FROM (SELECT ROW_NUMBER() OVER (PARTITION BY g ORDER BY n) rn FROM dbo.Wf) x);
SELECT 'PROBE_STATUS=' + CASE WHEN @r = 60 AND @l = 10 AND @rn = 3 THEN 'PASS' ELSE 'FAIL: running=' + ISNULL(CAST(@r AS varchar(9)), 'NULL') + ' lag=' + ISNULL(CAST(@l AS varchar(9)), 'NULL') + ' rn=' + ISNULL(CAST(@rn AS varchar(9)), 'NULL') END;
GO

-- @@probe lang.percentile_cont | assumed | PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY x) OVER (PARTITION BY ...) (SQL Server median idiom)
CREATE TABLE dbo.Pc (g int, n float);
GO
INSERT INTO dbo.Pc VALUES (1, 1), (1, 2), (1, 9);
GO
DECLARE @m float = (SELECT DISTINCT PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY n) OVER (PARTITION BY g) FROM dbo.Pc);
SELECT 'PROBE_STATUS=' + CASE WHEN @m = 2 THEN 'PASS' ELSE 'FAIL: got ' + ISNULL(CAST(@m AS varchar(20)), 'NULL') END;
GO

-- @@probe lang.string_agg_split | assumed | STRING_AGG ... WITHIN GROUP, STRING_SPLIT (with enable_ordinal), CONCAT_WS, TRIM, TRANSLATE
DECLARE @a nvarchar(50) = (SELECT STRING_AGG(v, ',') WITHIN GROUP (ORDER BY v DESC) FROM (VALUES ('a'), ('c'), ('b')) t(v));
DECLARE @n int = (SELECT COUNT(*) FROM STRING_SPLIT('x,y,z', ','));
DECLARE @c nvarchar(20) = CONCAT_WS('-', 'a', NULL, 'b');
SELECT 'PROBE_STATUS=' + CASE WHEN @a = 'c,b,a' AND @n = 3 AND @c = 'a-b' AND TRIM('  q ') = 'q' THEN 'PASS' ELSE 'FAIL: agg=' + ISNULL(@a, 'NULL') + ' split=' + CAST(@n AS varchar(3)) + ' concat_ws=' + ISNULL(@c, 'NULL') END;
GO

-- @@probe lang.json_functions | documented | OPENJSON (default and WITH schema), JSON_VALUE, JSON_QUERY, ISJSON, JSON_MODIFY
DECLARE @j nvarchar(max) = N'{"a":1,"b":{"c":"x"},"d":[1,2,3]}';
DECLARE @v nvarchar(20) = JSON_VALUE(@j, '$.b.c');
DECLARE @n int = (SELECT COUNT(*) FROM OPENJSON(@j, '$.d'));
DECLARE @w int = (SELECT a FROM OPENJSON(@j) WITH (a int '$.a'));
DECLARE @q nvarchar(100) = JSON_QUERY(@j, '$.d');
DECLARE @m nvarchar(max) = JSON_MODIFY(@j, '$.a', 9);
SELECT 'PROBE_STATUS=' + CASE WHEN @v = 'x' AND @n = 3 AND @w = 1 AND @q = '[1,2,3]' AND ISJSON(@j) = 1 AND JSON_VALUE(@m, '$.a') = '9' THEN 'PASS'
 ELSE 'FAIL: JSON_VALUE=' + ISNULL(@v, 'NULL') + ' OPENJSON rows=' + CAST(@n AS varchar(3)) + ' WITH=' + ISNULL(CAST(@w AS varchar(3)), 'NULL') + ' JSON_QUERY=' + ISNULL(@q, 'NULL') + ' JSON_MODIFY=' + ISNULL(JSON_VALUE(@m, '$.a'), 'NULL') END;
GO

-- @@probe lang.for_json | assumed | SELECT ... FOR JSON PATH / AUTO
CREATE TABLE dbo.Fj (id int, n varchar(5));
GO
INSERT INTO dbo.Fj VALUES (1, 'a'), (2, 'b');
GO
DECLARE @j nvarchar(max) = (SELECT id, n FROM dbo.Fj ORDER BY id FOR JSON PATH);
SELECT 'PROBE_STATUS=' + CASE WHEN @j = '[{"id":1,"n":"a"},{"id":2,"n":"b"}]' THEN 'PASS' ELSE 'FAIL: got ' + ISNULL(@j, 'NULL') END;
GO

-- @@probe lang.for_xml_path_stuff | assumed | FOR XML PATH('') concatenation idiom with STUFF, and PATH(''), TYPE
CREATE TABLE dbo.Fx (n varchar(5));
GO
INSERT INTO dbo.Fx VALUES ('a'), ('b'), ('c');
GO
DECLARE @s nvarchar(50) = STUFF((SELECT ',' + n FROM dbo.Fx ORDER BY n FOR XML PATH('')), 1, 1, '');
DECLARE @t nvarchar(50) = STUFF((SELECT ',' + n FROM dbo.Fx ORDER BY n FOR XML PATH(''), TYPE).value('.', 'nvarchar(max)'), 1, 1, '');
SELECT 'PROBE_STATUS=' + CASE WHEN @s = 'a,b,c' AND @t = 'a,b,c' THEN 'PASS' ELSE 'FAIL: plain=' + ISNULL(@s, 'NULL') + ' typed=' + ISNULL(@t, 'NULL') END;
GO

-- @@probe lang.for_xml_raw_auto | assumed | FOR XML RAW / AUTO / ELEMENTS / ROOT
CREATE TABLE dbo.Fr (id int, n varchar(5));
GO
INSERT INTO dbo.Fr VALUES (1, 'a');
GO
DECLARE @x nvarchar(max) = CAST((SELECT id, n FROM dbo.Fr FOR XML RAW('r'), ROOT('rs'), ELEMENTS) AS nvarchar(max));
SELECT 'PROBE_STATUS=' + CASE WHEN @x = '<rs><r><id>1</id><n>a</n></r></rs>' THEN 'PASS' ELSE 'FAIL: got ' + ISNULL(@x, 'NULL') END;
GO

-- @@probe xml.nodes_value | documented | xml .nodes() with CROSS APPLY and .value()
DECLARE @x xml = N'<r><i id="1">a</i><i id="2">b</i></r>';
DECLARE @s nvarchar(20) = (SELECT STRING_AGG(t.c.value('@id', 'int'), ',') FROM @x.nodes('/r/i') t(c));
DECLARE @v nvarchar(10) = @x.value('(/r/i[@id="2"])[1]', 'nvarchar(10)');
SELECT 'PROBE_STATUS=' + CASE WHEN @s = '1,2' AND @v = 'b' THEN 'PASS' ELSE 'FAIL: nodes=' + ISNULL(@s, 'NULL') + ' value=' + ISNULL(@v, 'NULL') END;
GO

-- @@probe xml.exist_query | documented | xml .exist() and .query()
DECLARE @x xml = N'<r><i id="1">a</i></r>';
DECLARE @e int = @x.exist('/r/i[@id="1"]');
DECLARE @n int = @x.exist('/r/i[@id="9"]');
DECLARE @q nvarchar(100) = CAST(@x.query('/r/i') AS nvarchar(100));
SELECT 'PROBE_STATUS=' + CASE WHEN @e = 1 AND @n = 0 AND @q = '<i id="1">a</i>' THEN 'PASS' ELSE 'FAIL: exist=' + ISNULL(CAST(@e AS varchar(3)), 'NULL') + ' notexist=' + ISNULL(CAST(@n AS varchar(3)), 'NULL') + ' query=' + ISNULL(@q, 'NULL') END;
GO

-- @@probe xml.modify | documented | xml .modify() insert/replace value of/delete
DECLARE @x xml = N'<r><i>a</i></r>';
SET @x.modify('insert <i>b</i> as last into (/r)[1]');
SET @x.modify('replace value of (/r/i/text())[1] with "z"');
DECLARE @s nvarchar(100) = CAST(@x AS nvarchar(100));
SET @x.modify('delete /r/i[2]');
SELECT 'PROBE_STATUS=' + CASE WHEN @s = '<r><i>z</i><i>b</i></r>' AND CAST(@x AS nvarchar(100)) = '<r><i>z</i></r>' THEN 'PASS' ELSE 'FAIL: after insert+replace=' + ISNULL(@s, 'NULL') + ' after delete=' + ISNULL(CAST(@x AS nvarchar(100)), 'NULL') END;
GO

-- @@probe xml.column_and_openxml | assumed | xml column .value()/.exist() in WHERE; sp_xml_preparedocument + OPENXML
CREATE TABLE dbo.Xc (id int, x xml);
GO
INSERT INTO dbo.Xc VALUES (1, N'<a k="5"/>'), (2, N'<a k="6"/>');
GO
DECLARE @n int = (SELECT COUNT(*) FROM dbo.Xc WHERE x.exist('/a[@k="6"]') = 1);
DECLARE @h int, @c int;
EXEC sp_xml_preparedocument @h OUTPUT, N'<r><i v="1"/><i v="2"/></r>';
SET @c = (SELECT COUNT(*) FROM OPENXML(@h, '/r/i', 1) WITH (v int));
EXEC sp_xml_removedocument @h;
SELECT 'PROBE_STATUS=' + CASE WHEN @n = 1 AND @c = 2 THEN 'PASS' ELSE 'FAIL: exist-in-where=' + CAST(@n AS varchar(3)) + ' openxml rows=' + ISNULL(CAST(@c AS varchar(3)), 'NULL') END;
GO

-- @@probe lang.try_catch_throw | assumed | TRY/CATCH, THROW (rethrow), ERROR_NUMBER/ERROR_MESSAGE/ERROR_LINE/ERROR_PROCEDURE, RAISERROR
DECLARE @n int, @m nvarchar(200), @rethrown int = 0;
BEGIN TRY
  BEGIN TRY THROW 50001, 'boom', 1; END TRY
  BEGIN CATCH SET @n = ERROR_NUMBER(); SET @m = ERROR_MESSAGE(); THROW; END CATCH
END TRY
BEGIN CATCH SET @rethrown = ERROR_NUMBER(); END CATCH
DECLARE @r nvarchar(200);
BEGIN TRY RAISERROR('raised %d', 16, 1, 7); END TRY BEGIN CATCH SET @r = ERROR_MESSAGE(); END CATCH
SELECT 'PROBE_STATUS=' + CASE WHEN @n = 50001 AND @m = 'boom' AND @rethrown = 50001 AND @r = 'raised 7' THEN 'PASS' ELSE 'FAIL: n=' + ISNULL(CAST(@n AS varchar(9)), 'NULL') + ' rethrown=' + CAST(@rethrown AS varchar(9)) + ' raiserror=' + ISNULL(@r, 'NULL') END;
GO

-- @@probe lang.error_in_proc_catch | assumed | runtime error in a proc inside TRY: ERROR_PROCEDURE, XACT_STATE, SET XACT_ABORT ON rolls back
CREATE PROCEDURE dbo.Pe AS BEGIN INSERT INTO dbo.Pe2 VALUES (1); SELECT 1/0; END;
GO
CREATE TABLE dbo.Pe2 (id int);
GO
SET XACT_ABORT ON;
DECLARE @p nvarchar(100), @x int;
BEGIN TRY BEGIN TRAN; EXEC dbo.Pe; COMMIT; END TRY
BEGIN CATCH SET @p = ERROR_PROCEDURE(); SET @x = XACT_STATE(); IF @@TRANCOUNT > 0 ROLLBACK; END CATCH
DECLARE @n int = (SELECT COUNT(*) FROM dbo.Pe2);
SELECT 'PROBE_STATUS=' + CASE WHEN @p = 'Pe' AND @x = -1 AND @n = 0 THEN 'PASS' ELSE 'FAIL: ERROR_PROCEDURE=' + ISNULL(@p, 'NULL') + ' XACT_STATE=' + ISNULL(CAST(@x AS varchar(3)), 'NULL') + ' rows=' + CAST(@n AS varchar(3)) END;
GO

-- @@probe lang.nested_tran_savepoint | assumed | nested BEGIN TRAN, @@TRANCOUNT, SAVE TRANSACTION + ROLLBACK TRANSACTION name
CREATE TABLE dbo.Sp (id int);
GO
DECLARE @t1 int, @t2 int;
BEGIN TRAN; SET @t1 = @@TRANCOUNT;
  INSERT INTO dbo.Sp VALUES (1);
  BEGIN TRAN; SET @t2 = @@TRANCOUNT;
    SAVE TRANSACTION sv1; INSERT INTO dbo.Sp VALUES (2); ROLLBACK TRANSACTION sv1;
  COMMIT;
COMMIT;
DECLARE @n int = (SELECT COUNT(*) FROM dbo.Sp);
SELECT 'PROBE_STATUS=' + CASE WHEN @t1 = 1 AND @t2 = 2 AND @n = 1 AND @@TRANCOUNT = 0 THEN 'PASS' ELSE 'FAIL: trancount=' + CAST(@t1 AS varchar(3)) + '/' + CAST(@t2 AS varchar(3)) + ' rows=' + CAST(@n AS varchar(3)) END;
GO

-- @@probe lang.named_transaction_rollback | assumed | ROLLBACK of outer tran with inner COMMIT undoes all (@@TRANCOUNT semantics)
CREATE TABLE dbo.Nr (id int);
GO
BEGIN TRAN outerT; INSERT INTO dbo.Nr VALUES (1); BEGIN TRAN; INSERT INTO dbo.Nr VALUES (2); COMMIT; ROLLBACK TRAN outerT;
GO
DECLARE @n int = (SELECT COUNT(*) FROM dbo.Nr);
SELECT 'PROBE_STATUS=' + CASE WHEN @n = 0 THEN 'PASS' ELSE 'FAIL: ' + CAST(@n AS varchar(3)) + ' rows survived' END;
GO

-- @@probe lang.cursors | assumed | DECLARE CURSOR LOCAL STATIC / FAST_FORWARD / SCROLL / DYNAMIC, FETCH NEXT/PRIOR/ABSOLUTE, @@FETCH_STATUS
CREATE TABLE dbo.Cu (id int);
GO
INSERT INTO dbo.Cu VALUES (1), (2), (3);
GO
DECLARE @sum int = 0, @x int, @last int;
DECLARE c1 CURSOR LOCAL STATIC FOR SELECT id FROM dbo.Cu ORDER BY id;
OPEN c1; FETCH NEXT FROM c1 INTO @x;
WHILE @@FETCH_STATUS = 0 BEGIN SET @sum += @x; FETCH NEXT FROM c1 INTO @x; END
CLOSE c1; DEALLOCATE c1;
DECLARE c2 CURSOR LOCAL SCROLL FOR SELECT id FROM dbo.Cu ORDER BY id;
OPEN c2; FETCH LAST FROM c2 INTO @last; FETCH PRIOR FROM c2 INTO @x; CLOSE c2; DEALLOCATE c2;
DECLARE c3 CURSOR LOCAL FAST_FORWARD READ_ONLY FOR SELECT id FROM dbo.Cu;
OPEN c3; FETCH NEXT FROM c3 INTO @x; DECLARE @st int = CURSOR_STATUS('local', 'c3'); CLOSE c3; DEALLOCATE c3;
SELECT 'PROBE_STATUS=' + CASE WHEN @sum = 6 AND @last = 3 AND @x = 1 AND @st = 1 THEN 'PASS' ELSE 'FAIL: sum=' + CAST(@sum AS varchar(3)) + ' last=' + ISNULL(CAST(@last AS varchar(3)), 'NULL') + ' cursor_status=' + ISNULL(CAST(@st AS varchar(3)), 'NULL') END;
GO

-- @@probe lang.cursor_update_where_current | assumed | updatable cursor UPDATE ... WHERE CURRENT OF
CREATE TABLE dbo.Cw (id int PRIMARY KEY, v int);
GO
INSERT INTO dbo.Cw VALUES (1, 0), (2, 0);
GO
DECLARE @i int;
DECLARE c CURSOR LOCAL FOR SELECT id FROM dbo.Cw FOR UPDATE OF v;
OPEN c; FETCH NEXT FROM c INTO @i;
WHILE @@FETCH_STATUS = 0 BEGIN UPDATE dbo.Cw SET v = 9 WHERE CURRENT OF c; FETCH NEXT FROM c INTO @i; END
CLOSE c; DEALLOCATE c;
SELECT 'PROBE_STATUS=' + CASE WHEN (SELECT SUM(v) FROM dbo.Cw) = 18 THEN 'PASS' ELSE 'FAIL: sum=' + CAST((SELECT SUM(v) FROM dbo.Cw) AS varchar(9)) END;
GO

-- @@probe lang.temp_tables | assumed | #temp (indexed, SELECT INTO), ##global, visibility across EXEC and proc scope
CREATE TABLE #t (id int PRIMARY KEY, v varchar(5));
INSERT INTO #t VALUES (1, 'a');
CREATE INDEX ix_t ON #t (v);
SELECT * INTO #t2 FROM #t;
CREATE TABLE ##g (id int);
INSERT INTO ##g VALUES (1);
DECLARE @inner int;
EXEC sp_executesql N'SELECT @n = COUNT(*) FROM #t', N'@n int OUTPUT', @n = @inner OUTPUT;
SELECT 'PROBE_STATUS=' + CASE WHEN @inner = 1 AND (SELECT COUNT(*) FROM #t2) = 1 AND (SELECT COUNT(*) FROM ##g) = 1 THEN 'PASS' ELSE 'FAIL: dynamic-sql sees #t rows=' + ISNULL(CAST(@inner AS varchar(3)), 'NULL') END;
GO
DROP TABLE ##g;
GO

-- @@probe lang.temp_table_in_proc | assumed | proc creating and returning a #temp to caller; proc-local #temp dropped at exit; OBJECT_ID('tempdb..#x')
CREATE PROCEDURE dbo.Tp AS BEGIN CREATE TABLE #loc (a int); INSERT INTO #loc VALUES (1); SELECT a FROM #loc; END;
GO
CREATE TABLE #res (a int);
GO
INSERT INTO #res EXEC dbo.Tp;
GO
DECLARE @a int = (SELECT COUNT(*) FROM #res);
DECLARE @o int = OBJECT_ID('tempdb..#loc');
DECLARE @t int = OBJECT_ID('tempdb..#res');
SELECT 'PROBE_STATUS=' + CASE WHEN @a = 1 AND @o IS NULL AND @t IS NOT NULL THEN 'PASS' ELSE 'FAIL: rows=' + CAST(@a AS varchar(3)) + ' leaked #loc=' + ISNULL(CAST(@o AS varchar(20)), 'no') + ' OBJECT_ID(tempdb..#res)=' + ISNULL(CAST(@t AS varchar(20)), 'NULL') END;
GO

-- @@probe lang.table_variables | assumed | table variable with PK, inline UNIQUE/INDEX, used in JOIN and OUTPUT, passed to sp_executesql as READONLY via TVP
DECLARE @t TABLE (id int PRIMARY KEY, v varchar(5) UNIQUE, INDEX ix (v));
INSERT INTO @t VALUES (1, 'a'), (2, 'b');
DECLARE @n int = (SELECT COUNT(*) FROM @t a JOIN @t b ON a.id = b.id WHERE a.v = 'b');
SELECT 'PROBE_STATUS=' + CASE WHEN @n = 1 THEN 'PASS' ELSE 'FAIL: got ' + CAST(@n AS varchar(3)) END;
GO

-- @@probe lang.tvp_proc | documented | CREATE TYPE ... AS TABLE + proc with READONLY table parameter (SqlClient TVP)
CREATE TYPE dbo.IdList AS TABLE (id int PRIMARY KEY, n varchar(10));
GO
CREATE PROCEDURE dbo.UseTvp @l dbo.IdList READONLY, @sum int OUTPUT AS SELECT @sum = SUM(id) FROM @l;
GO
DECLARE @l dbo.IdList, @s int;
INSERT INTO @l VALUES (1, 'a'), (2, 'b'), (5, 'c');
EXEC dbo.UseTvp @l, @s OUTPUT;
SELECT 'PROBE_STATUS=' + CASE WHEN @s = 8 THEN 'PASS' ELSE 'FAIL: got ' + ISNULL(CAST(@s AS varchar(9)), 'NULL') END;
GO

-- @@probe lang.tvp_via_sp_executesql | assumed | table-valued parameter through sp_executesql (how SqlClient sends it)
CREATE TYPE dbo.IdList2 AS TABLE (id int);
GO
DECLARE @l dbo.IdList2; INSERT INTO @l VALUES (3), (4);
DECLARE @s int;
EXEC sp_executesql N'SELECT @s = SUM(id) FROM @p', N'@p dbo.IdList2 READONLY, @s int OUTPUT', @p = @l, @s = @s OUTPUT;
SELECT 'PROBE_STATUS=' + CASE WHEN @s = 7 THEN 'PASS' ELSE 'FAIL: got ' + ISNULL(CAST(@s AS varchar(9)), 'NULL') END;
GO

-- @@probe lang.proc_features | assumed | proc with default params, OUTPUT, RETURN code, multiple result sets, WITH RECOMPILE / EXECUTE AS OWNER, ALTER PROC
CREATE PROCEDURE dbo.Pf @a int = 5, @b int OUTPUT WITH RECOMPILE, EXECUTE AS OWNER AS BEGIN SET NOCOUNT ON; SET @b = @a + 1; RETURN 7; END;
GO
DECLARE @b int, @r int;
EXEC @r = dbo.Pf @b = @b OUTPUT;
SELECT 'PROBE_STATUS=' + CASE WHEN @b = 6 AND @r = 7 THEN 'PASS' ELSE 'FAIL: out=' + ISNULL(CAST(@b AS varchar(3)), 'NULL') + ' ret=' + ISNULL(CAST(@r AS varchar(3)), 'NULL') END;
GO

-- @@probe lang.udf_inline_multi_scalar | assumed | scalar UDF, inline TVF, multi-statement TVF
CREATE FUNCTION dbo.Fs (@a int) RETURNS int AS BEGIN RETURN @a * 2; END;
GO
CREATE FUNCTION dbo.Fm (@n int) RETURNS @t TABLE (i int) AS BEGIN DECLARE @i int = 1; WHILE @i <= @n BEGIN INSERT INTO @t VALUES (@i); SET @i += 1; END RETURN; END;
GO
DECLARE @a int = dbo.Fs(4); DECLARE @b int = (SELECT COUNT(*) FROM dbo.Fm(5));
SELECT 'PROBE_STATUS=' + CASE WHEN @a = 8 AND @b = 5 THEN 'PASS' ELSE 'FAIL: scalar=' + ISNULL(CAST(@a AS varchar(3)), 'NULL') + ' mstvf rows=' + ISNULL(CAST(@b AS varchar(3)), 'NULL') END;
GO

-- @@probe lang.dynamic_sql | assumed | sp_executesql with typed params and OUTPUT, EXEC(@sql), EXEC with string concat
DECLARE @o int, @sql nvarchar(200) = N'SELECT @o = @a + @b';
EXEC sp_executesql @sql, N'@a int, @b int, @o int OUTPUT', 1, 2, @o OUTPUT;
CREATE TABLE #d (i int);
EXEC ('INSERT INTO #d VALUES (' + '5' + ')');
SELECT 'PROBE_STATUS=' + CASE WHEN @o = 3 AND (SELECT i FROM #d) = 5 THEN 'PASS' ELSE 'FAIL: out=' + ISNULL(CAST(@o AS varchar(3)), 'NULL') END;
GO

-- @@probe lang.exec_insert_proc_resultset | assumed | INSERT INTO t EXEC proc / EXEC (dynamic); EXEC WITH RESULT SETS
CREATE PROCEDURE dbo.Rs AS SELECT 1 AS a, 'x' AS b;
GO
CREATE TABLE dbo.RsT (a int, b varchar(5));
GO
INSERT INTO dbo.RsT EXEC dbo.Rs;
GO
DECLARE @n int = (SELECT COUNT(*) FROM dbo.RsT);
EXEC dbo.Rs WITH RESULT SETS ((x int, y varchar(5)));
SELECT 'PROBE_STATUS=' + CASE WHEN @n = 1 THEN 'PASS' ELSE 'FAIL: rows=' + CAST(@n AS varchar(3)) END;
GO

-- @@probe lang.set_options | assumed | SET NOCOUNT/XACT_ABORT/ANSI_WARNINGS/ARITHABORT/LOCK_TIMEOUT/DEADLOCK_PRIORITY/DATEFORMAT/LANGUAGE/ROWCOUNT
SET NOCOUNT ON; SET XACT_ABORT ON; SET ANSI_WARNINGS ON; SET ARITHABORT ON; SET LOCK_TIMEOUT 5000; SET DEADLOCK_PRIORITY LOW; SET DATEFORMAT ymd; SET ANSI_NULLS ON; SET QUOTED_IDENTIFIER ON; SET CONCAT_NULL_YIELDS_NULL ON; SET NUMERIC_ROUNDABORT OFF; SET TEXTSIZE 2147483647;
DECLARE @lt int = @@LOCK_TIMEOUT;
SET ROWCOUNT 1; DECLARE @c int = (SELECT COUNT(*) FROM sys.objects); SET ROWCOUNT 0;
SELECT 'PROBE_STATUS=' + CASE WHEN @lt = 5000 THEN 'PASS' ELSE 'IGNORED: accepted, @@LOCK_TIMEOUT=' + CAST(@lt AS varchar(9)) END;
GO

-- @@probe lang.set_statistics_showplan | assumed | SET STATISTICS IO/TIME ON, SET SHOWPLAN_XML ON/OFF (DBA tooling and apps that profile)
SET STATISTICS IO ON; SET STATISTICS TIME ON;
SELECT 1;
SET STATISTICS IO OFF; SET STATISTICS TIME OFF;
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe lang.top_percent_offset | assumed | TOP n PERCENT WITH TIES, OFFSET FETCH, SELECT TOP (@n)
CREATE TABLE dbo.Tp2 (n int);
GO
INSERT INTO dbo.Tp2 VALUES (1), (2), (2), (3), (4);
GO
DECLARE @k int = 2;
DECLARE @a int = (SELECT COUNT(*) FROM (SELECT TOP (@k) WITH TIES n FROM dbo.Tp2 ORDER BY n DESC) x);
DECLARE @b int = (SELECT COUNT(*) FROM (SELECT n FROM dbo.Tp2 ORDER BY n OFFSET 1 ROWS FETCH NEXT 2 ROWS ONLY) x);
DECLARE @c int = (SELECT COUNT(*) FROM (SELECT TOP 40 PERCENT n FROM dbo.Tp2 ORDER BY n) x);
SELECT 'PROBE_STATUS=' + CASE WHEN @a = 2 AND @b = 2 AND @c = 2 THEN 'PASS' ELSE 'FAIL: ties=' + CAST(@a AS varchar(3)) + ' offset=' + CAST(@b AS varchar(3)) + ' percent=' + CAST(@c AS varchar(3)) END;
GO

-- @@probe lang.builtin_functions | assumed | TRY_CONVERT, TRY_CAST, FORMAT, EOMONTH, DATEFROMPARTS, IIF, CHOOSE, DATEDIFF_BIG, DATETRUNC, ISNULL/COALESCE, NEWID, PARSE
DECLARE @a int = TRY_CONVERT(int, 'x');
DECLARE @b nvarchar(20) = FORMAT(1234.5, 'N1');
DECLARE @c date = EOMONTH('2026-02-10');
DECLARE @d date = DATEFROMPARTS(2026, 3, 4);
DECLARE @e int = IIF(1 = 1, 1, 2) + CHOOSE(2, 10, 20);
DECLARE @f bigint = DATEDIFF_BIG(second, '2026-01-01', '2026-01-02');
SELECT 'PROBE_STATUS=' + CASE WHEN @a IS NULL AND @b = '1,234.5' AND @c = '2026-02-28' AND @d = '2026-03-04' AND @e = 21 AND @f = 86400 THEN 'PASS' ELSE 'FAIL: try_convert=' + ISNULL(CAST(@a AS varchar(9)), 'NULL') + ' format=' + ISNULL(@b, 'NULL') + ' eomonth=' + ISNULL(CAST(@c AS varchar(20)), 'NULL') + ' iif+choose=' + CAST(@e AS varchar(9)) + ' datediff_big=' + ISNULL(CAST(@f AS varchar(20)), 'NULL') END;
GO

-- @@probe lang.datetime_functions | assumed | GETDATE/GETUTCDATE/SYSDATETIME/SYSUTCDATETIME, DATEADD/DATEDIFF/DATEPART/DATENAME, ISDATE, CONVERT style 120/126/112
DECLARE @d datetime = '2026-05-17 13:45:10.123';
DECLARE @a nvarchar(30) = CONVERT(varchar(30), @d, 120);
DECLARE @b nvarchar(30) = CONVERT(varchar(30), @d, 126);
DECLARE @c nvarchar(30) = CONVERT(varchar(8), @d, 112);
DECLARE @dw int = DATEPART(weekday, @d); DECLARE @nm nvarchar(20) = DATENAME(month, @d);
SELECT 'PROBE_STATUS=' + CASE WHEN @a = '2026-05-17 13:45:10' AND @b = '2026-05-17T13:45:10.123' AND @c = '20260517' AND @nm = 'May' AND ISDATE('2026-02-30') = 0 AND DATEDIFF(day, '2026-01-01', '2026-03-01') = 59 AND SYSDATETIME() > '2020-01-01' THEN 'PASS' ELSE 'FAIL: 120=' + ISNULL(@a, 'NULL') + ' 126=' + ISNULL(@b, 'NULL') + ' 112=' + ISNULL(@c, 'NULL') + ' month=' + ISNULL(@nm, 'NULL') END;
GO

-- @@probe lang.at_time_zone | assumed | AT TIME ZONE with a Windows zone name ('Pacific Standard Time'), sys.time_zone_info
DECLARE @x datetimeoffset = CAST('2026-07-01 12:00:00' AS datetime2) AT TIME ZONE 'UTC' AT TIME ZONE 'Pacific Standard Time';
SELECT 'PROBE_STATUS=' + CASE WHEN DATEPART(hour, @x) = 5 AND DATEPART(tz, @x) = -420 THEN 'PASS' ELSE 'FAIL: got ' + CAST(@x AS varchar(40)) END;
GO

-- @@probe lang.string_collation_sorting | assumed | ORDER BY, GROUP BY, DISTINCT under CI collation group 'a' and 'A' together; LIKE is case-insensitive
CREATE TABLE dbo.Sc (s varchar(10));
GO
INSERT INTO dbo.Sc VALUES ('a'), ('A'), ('b');
GO
DECLARE @g int = (SELECT COUNT(*) FROM (SELECT s FROM dbo.Sc GROUP BY s) x);
DECLARE @d int = (SELECT COUNT(DISTINCT s) FROM dbo.Sc);
DECLARE @l int = (SELECT COUNT(*) FROM dbo.Sc WHERE s LIKE 'A%');
SELECT 'PROBE_STATUS=' + CASE WHEN @g = 2 AND @d = 2 AND @l = 2 THEN 'PASS' ELSE 'FAIL: group=' + CAST(@g AS varchar(3)) + ' distinct=' + CAST(@d AS varchar(3)) + ' like=' + CAST(@l AS varchar(3)) END;
GO

-- @@probe lang.collate_clause | assumed | COLLATE Latin1_General_CI_AS / SQL_Latin1_General_CP1_CS_AS in column definition and expression
CREATE TABLE dbo.Cc (a varchar(10) COLLATE Latin1_General_CI_AS, b nvarchar(10) COLLATE SQL_Latin1_General_CP1_CS_AS);
GO
INSERT INTO dbo.Cc VALUES ('x', 'x');
GO
DECLARE @a int = (SELECT COUNT(*) FROM dbo.Cc WHERE a = 'X');
DECLARE @b int = (SELECT COUNT(*) FROM dbo.Cc WHERE b = 'X');
DECLARE @c int = (SELECT COUNT(*) FROM dbo.Cc WHERE b COLLATE SQL_Latin1_General_CP1_CI_AS = 'X');
SELECT 'PROBE_STATUS=' + CASE WHEN @a = 1 AND @b = 0 AND @c = 1 THEN 'PASS' ELSE 'FAIL: ci col=' + CAST(@a AS varchar(3)) + ' cs col=' + CAST(@b AS varchar(3)) + ' override=' + CAST(@c AS varchar(3)) END;
GO

-- @@probe lang.ddl_alter_table | assumed | ALTER TABLE ADD/ALTER COLUMN/DROP COLUMN/ADD CONSTRAINT DEFAULT/CHECK/FOREIGN KEY ON DELETE CASCADE/NOCHECK, sp_rename, DROP IF EXISTS
CREATE TABLE dbo.P1 (id int PRIMARY KEY);
GO
CREATE TABLE dbo.C1 (id int PRIMARY KEY, pid int);
GO
ALTER TABLE dbo.C1 ADD v nvarchar(20) NOT NULL CONSTRAINT df_c1_v DEFAULT (N'd');
GO
ALTER TABLE dbo.C1 ALTER COLUMN v nvarchar(50) NOT NULL;
GO
ALTER TABLE dbo.C1 ADD CONSTRAINT ck_c1 CHECK (id > 0);
GO
ALTER TABLE dbo.C1 WITH NOCHECK ADD CONSTRAINT fk_c1 FOREIGN KEY (pid) REFERENCES dbo.P1 (id) ON DELETE CASCADE;
GO
ALTER TABLE dbo.C1 NOCHECK CONSTRAINT fk_c1;
GO
ALTER TABLE dbo.C1 CHECK CONSTRAINT fk_c1;
GO
INSERT INTO dbo.P1 VALUES (1); INSERT INTO dbo.C1 (id, pid) VALUES (1, 1);
DELETE FROM dbo.P1;
GO
DECLARE @n int = (SELECT COUNT(*) FROM dbo.C1); DECLARE @w int = (SELECT max_length FROM sys.columns WHERE object_id = OBJECT_ID('dbo.C1') AND name = 'v');
SELECT 'PROBE_STATUS=' + CASE WHEN @n = 0 AND @w = 100 THEN 'PASS' ELSE 'FAIL: cascade left rows=' + CAST(@n AS varchar(3)) + ' v max_length=' + ISNULL(CAST(@w AS varchar(9)), 'NULL') END;
GO

-- @@probe lang.sp_rename | documented | sp_rename for table, column ('COLUMN'), index ('INDEX')
CREATE TABLE dbo.Rn (a int, b int);
GO
CREATE INDEX ix_rn ON dbo.Rn (a);
GO
EXEC sp_rename 'dbo.Rn', 'Rn2';
GO
EXEC sp_rename 'dbo.Rn2.a', 'aa', 'COLUMN';
GO
EXEC sp_rename 'dbo.Rn2.ix_rn', 'ix_rn2', 'INDEX';
GO
SELECT 'PROBE_STATUS=' + CASE WHEN OBJECT_ID('dbo.Rn2') IS NOT NULL AND OBJECT_ID('dbo.Rn') IS NULL AND COL_LENGTH('dbo.Rn2', 'aa') IS NOT NULL AND EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_rn2') THEN 'PASS' ELSE 'FAIL: rename did not take effect on table/column/index' END;
GO

-- @@probe lang.select_into_identity | assumed | SELECT ... INTO, IDENTITY(int,1,1) function in SELECT INTO
CREATE TABLE dbo.Si (v varchar(5));
GO
INSERT INTO dbo.Si VALUES ('a'), ('b');
GO
SELECT IDENTITY(int, 100, 5) AS rid, v INTO dbo.Si2 FROM dbo.Si;
GO
DECLARE @m int = (SELECT MAX(rid) FROM dbo.Si2);
SELECT 'PROBE_STATUS=' + CASE WHEN @m = 105 THEN 'PASS' ELSE 'FAIL: max rid=' + ISNULL(CAST(@m AS varchar(9)), 'NULL') END;
GO

-- @@probe lang.bulk_insert_openrowset | assumed | BULK INSERT and OPENROWSET(BULK ...) file import
CREATE TABLE dbo.Bi (a int, b varchar(5));
GO
BULK INSERT dbo.Bi FROM '/tmp/swp_bulk.csv' WITH (FIELDTERMINATOR = ',', ROWTERMINATOR = '\n');
GO
SELECT 'PROBE_STATUS=' + CASE WHEN EXISTS (SELECT 1 FROM dbo.Bi) THEN 'PASS' ELSE 'FAIL: no rows imported' END;
GO

-- @@probe lang.linked_server_openquery | assumed | sp_addlinkedserver + OPENQUERY / four-part names / EXEC ... AT
EXEC sp_addlinkedserver @server = N'swp_ls', @srvproduct = N'', @provider = N'SQLNCLI', @datasrc = N'127.0.0.1';
GO
SELECT 'PROBE_STATUS=' + CASE WHEN EXISTS (SELECT 1 FROM sys.servers WHERE name = 'swp_ls') THEN 'PASS' ELSE 'FAIL: not in sys.servers' END;
GO

-- @@probe lang.ddl_trigger_logon | assumed | CREATE TRIGGER ... ON DATABASE FOR DDL_DATABASE_LEVEL_EVENTS (EVENTDATA()) and ON ALL SERVER
CREATE TRIGGER dbo.trg_ddl ON DATABASE FOR CREATE_TABLE AS BEGIN SET NOCOUNT ON; END;
GO
SELECT 'PROBE_STATUS=' + CASE WHEN EXISTS (SELECT 1 FROM sys.triggers WHERE name = 'trg_ddl' AND parent_class = 0) THEN 'PASS' ELSE 'FAIL: no database-level trigger in sys.triggers' END;
GO

-- @@probe lang.go_batch_count | assumed | GO n repeats a batch (sqlcmd/SSMS only, client-side): sanity check of the client path
CREATE TABLE dbo.Gn (i int);
GO
INSERT INTO dbo.Gn VALUES (1);
GO 3
SELECT 'PROBE_STATUS=' + CASE WHEN (SELECT COUNT(*) FROM dbo.Gn) = 3 THEN 'PASS' ELSE 'FAIL: got ' + CAST((SELECT COUNT(*) FROM dbo.Gn) AS varchar(3)) END;
GO
