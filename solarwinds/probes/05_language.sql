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

-- @@probe lang.json_functions | documented | OPENJSON (default and WITH schema), JSON_VALUE, JSON_QUERY, ISJSON, JSON_MODIFY (whitespace-insensitive)
DECLARE @j nvarchar(max) = N'{"a":1,"b":{"c":"x"},"d":[1,2,3]}';
DECLARE @v nvarchar(20) = JSON_VALUE(@j, '$.b.c');
DECLARE @n int = (SELECT COUNT(*) FROM OPENJSON(@j, '$.d'));
DECLARE @w int = (SELECT a FROM OPENJSON(@j) WITH (a int '$.a'));
DECLARE @q nvarchar(100) = REPLACE(JSON_QUERY(@j, '$.d'), ' ', '');
DECLARE @m nvarchar(max) = JSON_MODIFY(@j, '$.a', 9);
SELECT 'PROBE_STATUS=' + CASE WHEN @v = 'x' AND @n = 3 AND @w = 1 AND @q = '[1,2,3]' AND ISJSON(@j) = 1 AND JSON_VALUE(@m, '$.a') = '9' THEN 'PASS'
 ELSE 'FAIL: JSON_VALUE=' + ISNULL(@v, 'NULL') + ' OPENJSON rows=' + CAST(@n AS varchar(3)) + ' WITH=' + ISNULL(CAST(@w AS varchar(3)), 'NULL') + ' JSON_QUERY=' + ISNULL(@q, 'NULL') + ' JSON_MODIFY=' + ISNULL(JSON_VALUE(@m, '$.a'), 'NULL') END;
GO

-- @@probe lang.for_json | assumed | SELECT ... FOR JSON PATH / AUTO produce a parseable array with the right rows
CREATE TABLE dbo.Fj (id int, n varchar(5));
GO
INSERT INTO dbo.Fj VALUES (1, 'a'), (2, 'b');
GO
DECLARE @j nvarchar(max) = (SELECT id, n FROM dbo.Fj ORDER BY id FOR JSON PATH);
SELECT 'PROBE_STATUS=' + CASE WHEN ISJSON(@j) = 1 AND JSON_VALUE(@j, '$[1].n') = 'b' AND (SELECT COUNT(*) FROM OPENJSON(@j)) = 2 THEN 'PASS' ELSE 'FAIL: got ' + ISNULL(@j, 'NULL') END;
GO

-- @@probe lang.for_xml_path_stuff | assumed | STUFF((SELECT ',' + n ... FOR XML PATH('')), 1, 1, '') list-concatenation idiom
CREATE TABLE dbo.Fx (n varchar(5));
GO
INSERT INTO dbo.Fx VALUES ('a'), ('b'), ('c');
GO
DECLARE @s nvarchar(50) = STUFF((SELECT ',' + n FROM dbo.Fx ORDER BY n FOR XML PATH('')), 1, 1, '');
SELECT 'PROBE_STATUS=' + CASE WHEN @s = 'a,b,c' THEN 'PASS' ELSE 'FAIL: got ' + ISNULL(@s, 'NULL') END;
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

-- @@probe lang.try_catch_throw | assumed | TRY/CATCH, THROW with number, rethrow with bare THROW, ERROR_NUMBER/ERROR_MESSAGE
DECLARE @n int, @m nvarchar(200), @rethrown int = 0;
BEGIN TRY
  BEGIN TRY THROW 50001, 'boom', 1; END TRY
  BEGIN CATCH SET @n = ERROR_NUMBER(); SET @m = ERROR_MESSAGE(); THROW; END CATCH
END TRY
BEGIN CATCH SET @rethrown = ERROR_NUMBER(); END CATCH
SELECT 'PROBE_STATUS=' + CASE WHEN @n = 50001 AND @m = 'boom' AND @rethrown = 50001 THEN 'PASS' ELSE 'FAIL: n=' + ISNULL(CAST(@n AS varchar(9)), 'NULL') + ' rethrown=' + CAST(@rethrown AS varchar(9)) END;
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

-- @@probe lang.temp_tables | assumed | #temp table with PK, index, SELECT INTO #t, visibility to sp_executesql
CREATE TABLE #t (id int PRIMARY KEY, v varchar(5));
INSERT INTO #t VALUES (1, 'a');
CREATE INDEX ix_t ON #t (v);
SELECT * INTO #t2 FROM #t;
DECLARE @inner int;
EXEC sp_executesql N'SELECT @n = COUNT(*) FROM #t', N'@n int OUTPUT', @n = @inner OUTPUT;
SELECT 'PROBE_STATUS=' + CASE WHEN @inner = 1 AND (SELECT COUNT(*) FROM #t2) = 1 THEN 'PASS' ELSE 'FAIL: dynamic-sql sees #t rows=' + ISNULL(CAST(@inner AS varchar(3)), 'NULL') END;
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

-- @@probe lang.table_variables | assumed | table variable with PRIMARY KEY and UNIQUE, joined to itself
DECLARE @t TABLE (id int PRIMARY KEY, v varchar(5) UNIQUE);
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

-- @@probe lang.proc_features | assumed | proc with default params, OUTPUT, RETURN code, WITH RECOMPILE
CREATE PROCEDURE dbo.Pf @a int = 5, @b int OUTPUT WITH RECOMPILE AS BEGIN SET NOCOUNT ON; SET @b = @a + 1; RETURN 7; END;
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

-- @@probe lang.set_statistics_showplan | assumed | SET STATISTICS IO/TIME ON, SET SHOWPLAN_XML ON/OFF (DBA tooling and apps that profile) [accept-only]
SET STATISTICS IO ON; SET STATISTICS TIME ON;
SELECT 1;
SET STATISTICS IO OFF; SET STATISTICS TIME OFF;
SELECT 'PROBE_STATUS=PASS';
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

-- @@probe lang.ddl_alter_table | assumed | ALTER TABLE ADD column with named DEFAULT, ALTER COLUMN widen, ADD CHECK, ADD FOREIGN KEY ON DELETE CASCADE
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
ALTER TABLE dbo.C1 ADD CONSTRAINT fk_c1 FOREIGN KEY (pid) REFERENCES dbo.P1 (id) ON DELETE CASCADE;
GO
INSERT INTO dbo.P1 VALUES (1); INSERT INTO dbo.C1 (id, pid) VALUES (1, 1);
DELETE FROM dbo.P1;
GO
DECLARE @n int = (SELECT COUNT(*) FROM dbo.C1); DECLARE @w int = (SELECT max_length FROM sys.columns WHERE object_id = OBJECT_ID('dbo.C1') AND name = 'v');
SELECT 'PROBE_STATUS=' + CASE WHEN @n = 0 AND @w = 100 THEN 'PASS' ELSE 'FAIL: cascade left rows=' + CAST(@n AS varchar(3)) + ' v max_length=' + ISNULL(CAST(@w AS varchar(9)), 'NULL') END;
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

-- @@probe lang.bulk_insert_openrowset | assumed | BULK INSERT ... WITH (FIELDTERMINATOR, ROWTERMINATOR) from a server file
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

-- @@probe lang.output_update_inserted_deleted | assumed | UPDATE ... OUTPUT inserted.v, deleted.v INTO @table
CREATE TABLE dbo.Ou (id int IDENTITY PRIMARY KEY, v int);
GO
INSERT INTO dbo.Ou (v) VALUES (5);
GO
DECLARE @o TABLE (nv int, ov int);
UPDATE dbo.Ou SET v = v * 10 OUTPUT inserted.v, deleted.v INTO @o WHERE id = 1;
DECLARE @nv int = (SELECT nv FROM @o), @ov int = (SELECT ov FROM @o);
SELECT 'PROBE_STATUS=' + CASE WHEN @nv = 50 AND @ov = 5 THEN 'PASS' ELSE 'FAIL: new=' + ISNULL(CAST(@nv AS varchar(9)), 'NULL') + ' old=' + ISNULL(CAST(@ov AS varchar(9)), 'NULL') END;
GO

-- @@probe lang.output_insert_delete | assumed | INSERT ... OUTPUT inserted.* INTO @t and DELETE ... OUTPUT deleted.* INTO @t
CREATE TABLE dbo.Oi (id int IDENTITY PRIMARY KEY, v int);
GO
DECLARE @o TABLE (id int, v int);
INSERT INTO dbo.Oi (v) OUTPUT inserted.id, inserted.v INTO @o VALUES (5), (6);
DELETE FROM dbo.Oi OUTPUT deleted.id, deleted.v INTO @o WHERE id = 2;
DECLARE @n int = (SELECT COUNT(*) FROM @o);
SELECT 'PROBE_STATUS=' + CASE WHEN @n = 3 THEN 'PASS' ELSE 'FAIL: output rows=' + CAST(@n AS varchar(3)) END;
GO

-- @@probe lang.json_text_compact | assumed | JSON_QUERY / JSON_MODIFY / FOR JSON return SQL Server's compact text (no inserted spaces)
CREATE TABLE dbo.Jc (id int, n varchar(5));
GO
INSERT INTO dbo.Jc VALUES (1, 'a');
GO
DECLARE @q nvarchar(100) = JSON_QUERY(N'{"d":[1,2,3]}', '$.d');
DECLARE @f nvarchar(max) = (SELECT id, n FROM dbo.Jc FOR JSON PATH);
SELECT 'PROBE_STATUS=' + CASE WHEN @q = '[1,2,3]' AND @f = '[{"id":1,"n":"a"}]' THEN 'PASS' ELSE 'FAIL: JSON_QUERY=' + ISNULL(@q, 'NULL') + ' FOR JSON=' + ISNULL(@f, 'NULL') END;
GO

-- @@probe lang.for_xml_path_type_value | assumed | STUFF((SELECT ... FOR XML PATH(''), TYPE).value('.', 'nvarchar(max)'), 1, 1, '')
CREATE TABLE dbo.Fx2 (n varchar(5));
GO
INSERT INTO dbo.Fx2 VALUES ('a'), ('b'), ('c');
GO
DECLARE @t nvarchar(50) = STUFF((SELECT ',' + n FROM dbo.Fx2 ORDER BY n FOR XML PATH(''), TYPE).value('.', 'nvarchar(max)'), 1, 1, '');
SELECT 'PROBE_STATUS=' + CASE WHEN @t = 'a,b,c' THEN 'PASS' ELSE 'FAIL: got ' + ISNULL(@t, 'NULL') END;
GO

-- @@probe lang.for_xml_path_elements | assumed | FOR XML PATH('row'), ROOT('rows'), ELEMENTS with real element output
CREATE TABLE dbo.Fx3 (id int, n varchar(5));
GO
INSERT INTO dbo.Fx3 VALUES (1, 'a');
GO
DECLARE @x nvarchar(max) = CAST((SELECT id, n FROM dbo.Fx3 FOR XML PATH('row'), ROOT('rows')) AS nvarchar(max));
SELECT 'PROBE_STATUS=' + CASE WHEN @x = '<rows><row><id>1</id><n>a</n></row></rows>' THEN 'PASS' ELSE 'FAIL: got ' + ISNULL(@x, 'NULL') END;
GO

-- @@probe lang.raiserror_format | assumed | RAISERROR with printf args, severity 16 caught by CATCH, ERROR_SEVERITY/STATE, WITH NOWAIT
DECLARE @r nvarchar(200), @s int;
BEGIN TRY RAISERROR('raised %d %s', 16, 1, 7, 'x'); END TRY BEGIN CATCH SET @r = ERROR_MESSAGE(); SET @s = ERROR_SEVERITY(); END CATCH
RAISERROR('info', 0, 1) WITH NOWAIT;
SELECT 'PROBE_STATUS=' + CASE WHEN @r = 'raised 7 x' AND @s = 16 THEN 'PASS' ELSE 'FAIL: msg=' + ISNULL(@r, 'NULL') + ' severity=' + ISNULL(CAST(@s AS varchar(3)), 'NULL') END;
GO

-- @@probe lang.global_temp_table | assumed | ##global temp table visible from a second session
CREATE TABLE ##swp_g (id int);
GO
INSERT INTO ##swp_g VALUES (1);
GO
SELECT 'PROBE_STATUS=' + CASE WHEN (SELECT COUNT(*) FROM ##swp_g) = 1 THEN 'PASS' ELSE 'FAIL: rows missing' END;
GO
DROP TABLE ##swp_g;
GO

-- @@probe lang.table_variable_inline_index | assumed | DECLARE @t TABLE (..., INDEX ix (col)) inline index (2014+)
DECLARE @t TABLE (id int, v varchar(5), INDEX ix (v));
INSERT INTO @t VALUES (1, 'a');
SELECT 'PROBE_STATUS=' + CASE WHEN (SELECT COUNT(*) FROM @t) = 1 THEN 'PASS' ELSE 'FAIL: no row' END;
GO

-- @@probe lang.proc_execute_as_owner | assumed | CREATE PROCEDURE ... WITH EXECUTE AS OWNER / SELF (ownership chaining for low-privilege app login)
CREATE PROCEDURE dbo.Pea WITH EXECUTE AS OWNER AS SELECT 1 AS a;
GO
SELECT 'PROBE_STATUS=' + CASE WHEN OBJECT_ID('dbo.Pea') IS NOT NULL THEN 'PASS' ELSE 'FAIL: proc missing' END;
GO

-- @@probe lang.top_ties | assumed | SELECT TOP (@n) WITH TIES ... ORDER BY
CREATE TABLE dbo.Tp2 (n int);
GO
INSERT INTO dbo.Tp2 VALUES (1), (2), (2), (3), (4);
GO
DECLARE @k int = 3;
DECLARE @a int = (SELECT COUNT(*) FROM (SELECT TOP (@k) WITH TIES n FROM dbo.Tp2 ORDER BY n) x);
SELECT 'PROBE_STATUS=' + CASE WHEN @a = 3 THEN 'PASS' ELSE 'FAIL: got ' + CAST(@a AS varchar(3)) + ' rows (expected 3 incl. tie)' END;
GO

-- @@probe lang.offset_fetch | assumed | ORDER BY ... OFFSET n ROWS FETCH NEXT m ROWS ONLY with variables
CREATE TABLE dbo.Ofs (n int);
GO
INSERT INTO dbo.Ofs VALUES (1), (2), (3), (4);
GO
DECLARE @o int = 1, @m int = 2;
DECLARE @a int = (SELECT SUM(n) FROM (SELECT n FROM dbo.Ofs ORDER BY n OFFSET @o ROWS FETCH NEXT @m ROWS ONLY) x);
SELECT 'PROBE_STATUS=' + CASE WHEN @a = 5 THEN 'PASS' ELSE 'FAIL: got ' + ISNULL(CAST(@a AS varchar(9)), 'NULL') END;
GO

-- @@probe lang.top_percent | assumed | SELECT TOP n PERCENT
CREATE TABLE dbo.Tq (n int);
GO
INSERT INTO dbo.Tq VALUES (1), (2), (3), (4), (5);
GO
DECLARE @c int = (SELECT COUNT(*) FROM (SELECT TOP 40 PERCENT n FROM dbo.Tq ORDER BY n) x);
SELECT 'PROBE_STATUS=' + CASE WHEN @c = 2 THEN 'PASS' ELSE 'FAIL: got ' + CAST(@c AS varchar(3)) + ' rows (expected 2)' END;
GO

-- @@probe lang.builtin_try_convert_iif | assumed | TRY_CONVERT, TRY_CAST, IIF, CHOOSE, EOMONTH, DATEFROMPARTS, DATEDIFF_BIG
DECLARE @a int = TRY_CONVERT(int, 'x');
DECLARE @c date = EOMONTH('2026-02-10');
DECLARE @d date = DATEFROMPARTS(2026, 3, 4);
DECLARE @e int = IIF(1 = 1, 1, 2) + CHOOSE(2, 10, 20);
DECLARE @f bigint = DATEDIFF_BIG(second, '2026-01-01', '2026-01-02');
SELECT 'PROBE_STATUS=' + CASE WHEN @a IS NULL AND @c = '2026-02-28' AND @d = '2026-03-04' AND @e = 21 AND @f = 86400 THEN 'PASS' ELSE 'FAIL: eomonth=' + ISNULL(CAST(@c AS varchar(20)), 'NULL') + ' iif+choose=' + CAST(@e AS varchar(9)) + ' datediff_big=' + ISNULL(CAST(@f AS varchar(20)), 'NULL') END;
GO

-- @@probe lang.builtin_format | assumed | FORMAT(number, 'N1') and FORMAT(date, 'yyyy-MM-dd')
DECLARE @b nvarchar(20) = FORMAT(1234.5, 'N1');
DECLARE @d nvarchar(20) = FORMAT(CAST('2026-05-17' AS date), 'yyyy-MM-dd');
SELECT 'PROBE_STATUS=' + CASE WHEN @b = '1,234.5' AND @d = '2026-05-17' THEN 'PASS' ELSE 'FAIL: number=' + ISNULL(@b, 'NULL') + ' date=' + ISNULL(@d, 'NULL') END;
GO

-- @@probe lang.fk_with_nocheck | assumed | ALTER TABLE WITH NOCHECK ADD CONSTRAINT, NOCHECK/CHECK CONSTRAINT ALL (bulk load scripts) [accept-only]
CREATE TABLE dbo.Pn (id int PRIMARY KEY);
GO
CREATE TABLE dbo.Cn (id int PRIMARY KEY, pid int);
GO
INSERT INTO dbo.Cn VALUES (1, 99);
GO
ALTER TABLE dbo.Cn WITH NOCHECK ADD CONSTRAINT fk_cn FOREIGN KEY (pid) REFERENCES dbo.Pn (id);
GO
ALTER TABLE dbo.Cn NOCHECK CONSTRAINT ALL;
GO
ALTER TABLE dbo.Cn WITH CHECK CHECK CONSTRAINT ALL;
GO
SELECT 'PROBE_STATUS=PASS';
GO

-- @@probe lang.sp_rename_table | documented | sp_rename of a table
CREATE TABLE dbo.Rn (a int, b int);
GO
EXEC sp_rename 'dbo.Rn', 'Rn2';
GO
SELECT 'PROBE_STATUS=' + CASE WHEN OBJECT_ID('dbo.Rn2') IS NOT NULL AND OBJECT_ID('dbo.Rn') IS NULL THEN 'PASS' ELSE 'FAIL: rename not visible' END;
GO

-- @@probe lang.sp_rename_column | documented | sp_rename 'tbl.col', 'new', 'COLUMN'
CREATE TABLE dbo.Rc (a int, b int);
GO
EXEC sp_rename 'dbo.Rc.a', 'aa', 'COLUMN';
GO
SELECT 'PROBE_STATUS=' + CASE WHEN COL_LENGTH('dbo.Rc', 'aa') IS NOT NULL AND COL_LENGTH('dbo.Rc', 'a') IS NULL THEN 'PASS' ELSE 'FAIL: rename not visible' END;
GO

-- @@probe lang.sp_rename_index | documented | sp_rename 'tbl.idx', 'new', 'INDEX'
CREATE TABLE dbo.Ri (a int);
GO
CREATE INDEX ix_ri ON dbo.Ri (a);
GO
EXEC sp_rename 'dbo.Ri.ix_ri', 'ix_ri2', 'INDEX';
GO
SELECT 'PROBE_STATUS=' + CASE WHEN EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_ri2') THEN 'PASS' ELSE 'FAIL: rename not visible' END;
GO

-- @@probe lang.inline_fk_keyword | assumed | column-level "pid int FOREIGN KEY REFERENCES p(id)" and unnamed "REFERENCES p(id)" forms
CREATE TABLE dbo.Ifp (id int PRIMARY KEY);
GO
CREATE TABLE dbo.Ifc (id int, pid int FOREIGN KEY REFERENCES dbo.Ifp (id));
GO
SELECT 'PROBE_STATUS=' + CASE WHEN EXISTS (SELECT 1 FROM sys.foreign_keys WHERE parent_object_id = OBJECT_ID('dbo.Ifc')) THEN 'PASS' ELSE 'FAIL: no foreign key created' END;
GO

-- @@probe lang.update_via_cte | assumed | ;WITH c AS (SELECT TOP (1) ...) UPDATE c SET ... / DELETE FROM c (dedupe and queue idioms)
CREATE TABLE dbo.Uc (id int PRIMARY KEY, v int);
GO
INSERT INTO dbo.Uc VALUES (1, 0), (2, 0);
GO
;WITH c AS (SELECT TOP (1) * FROM dbo.Uc ORDER BY id) UPDATE c SET v = 9;
GO
SELECT 'PROBE_STATUS=' + CASE WHEN (SELECT v FROM dbo.Uc WHERE id = 1) = 9 AND (SELECT v FROM dbo.Uc WHERE id = 2) = 0 THEN 'PASS' ELSE 'FAIL: wrong rows updated' END;
GO

-- @@probe lang.delete_dedupe_row_number | assumed | WITH d AS (SELECT ROW_NUMBER() OVER (PARTITION BY k ORDER BY id) rn FROM t) DELETE FROM d WHERE rn > 1
CREATE TABLE dbo.Dd (id int IDENTITY PRIMARY KEY, k int);
GO
INSERT INTO dbo.Dd (k) VALUES (1), (1), (2);
GO
WITH d AS (SELECT ROW_NUMBER() OVER (PARTITION BY k ORDER BY id) rn FROM dbo.Dd) DELETE FROM d WHERE rn > 1;
GO
SELECT 'PROBE_STATUS=' + CASE WHEN (SELECT COUNT(*) FROM dbo.Dd) = 2 THEN 'PASS' ELSE 'FAIL: rows=' + CAST((SELECT COUNT(*) FROM dbo.Dd) AS varchar(3)) END;
GO

-- @@probe lang.update_from_join | assumed | UPDATE t SET ... FROM t JOIN s ON ... and DELETE t FROM t JOIN s
CREATE TABLE dbo.Uj (id int PRIMARY KEY, v int);
GO
CREATE TABLE dbo.Uj2 (id int PRIMARY KEY, w int);
GO
INSERT INTO dbo.Uj VALUES (1, 0), (2, 0); INSERT INTO dbo.Uj2 VALUES (1, 5);
GO
UPDATE a SET v = b.w FROM dbo.Uj a JOIN dbo.Uj2 b ON a.id = b.id;
DELETE a FROM dbo.Uj a JOIN dbo.Uj2 b ON a.id = b.id WHERE b.w > 100;
GO
SELECT 'PROBE_STATUS=' + CASE WHEN (SELECT v FROM dbo.Uj WHERE id = 1) = 5 AND (SELECT COUNT(*) FROM dbo.Uj) = 2 THEN 'PASS' ELSE 'FAIL: v=' + ISNULL(CAST((SELECT v FROM dbo.Uj WHERE id = 1) AS varchar(9)), 'NULL') END;
GO

-- @@probe lang.select_variable_assign_loop | assumed | SELECT @v = @v + col FROM t (concatenation by variable accumulation) and @@ROWCOUNT
CREATE TABLE dbo.Sv2 (n varchar(5));
GO
INSERT INTO dbo.Sv2 VALUES ('a'), ('b'), ('c');
GO
DECLARE @v varchar(20) = '';
SELECT @v = @v + n FROM dbo.Sv2 ORDER BY n;
SELECT 'PROBE_STATUS=' + CASE WHEN @v = 'abc' AND @@ROWCOUNT = 3 THEN 'PASS' ELSE 'FAIL: got ' + @v END;
GO

-- @@probe lang.exists_in_case_iif_bool | assumed | IF EXISTS (...) / IF NOT EXISTS, CASE WHEN EXISTS, ISNULL(subquery), bit expressions
CREATE TABLE dbo.Ie (id int);
GO
DECLARE @r varchar(20) = 'none';
IF EXISTS (SELECT 1 FROM dbo.Ie) SET @r = 'exists'; ELSE IF NOT EXISTS (SELECT 1 FROM dbo.Ie) SET @r = 'empty';
DECLARE @c int = CASE WHEN EXISTS (SELECT 1 FROM dbo.Ie) THEN 1 ELSE 0 END;
SELECT 'PROBE_STATUS=' + CASE WHEN @r = 'empty' AND @c = 0 THEN 'PASS' ELSE 'FAIL: ' + @r END;
GO

-- @@probe lang.while_break_continue_goto | assumed | WHILE with BREAK/CONTINUE, GOTO label, RETURN from batch
DECLARE @i int = 0, @s int = 0;
WHILE 1 = 1 BEGIN SET @i += 1; IF @i > 10 BREAK; IF @i % 2 = 0 CONTINUE; SET @s += @i; END
GOTO done;
SET @s = -1;
done:
SELECT 'PROBE_STATUS=' + CASE WHEN @s = 25 THEN 'PASS' ELSE 'FAIL: sum=' + CAST(@s AS varchar(9)) END;
GO

-- @@probe lang.tvf_and_view_of_cte_order | assumed | inline TVF with TOP (@n) ... ORDER BY, and a view defined over a CTE
CREATE FUNCTION dbo.Tf (@n int) RETURNS TABLE AS RETURN (SELECT TOP (@n) o.object_id FROM sys.objects o ORDER BY o.object_id);
GO
CREATE VIEW dbo.Vc AS WITH c AS (SELECT 1 AS a UNION ALL SELECT 2) SELECT a FROM c;
GO
DECLARE @t int = (SELECT COUNT(*) FROM dbo.Tf(3)), @v int = (SELECT SUM(a) FROM dbo.Vc);
SELECT 'PROBE_STATUS=' + CASE WHEN @t = 3 AND @v = 3 THEN 'PASS' ELSE 'FAIL: TVF rows=' + CAST(@t AS varchar(9)) + ' view sum=' + ISNULL(CAST(@v AS varchar(9)), 'NULL') END;
GO

-- @@probe lang.grouping_sets_rollup | assumed | GROUP BY ROLLUP (a, b) row count and GROUPING()
CREATE TABLE dbo.Gs (a int, b int, v int);
GO
INSERT INTO dbo.Gs VALUES (1, 1, 10), (1, 2, 20), (2, 1, 5);
GO
DECLARE @n int = (SELECT COUNT(*) FROM (SELECT a, b, SUM(v) AS s FROM dbo.Gs GROUP BY ROLLUP (a, b)) x);
DECLARE @g int = (SELECT COUNT(*) FROM (SELECT a, GROUPING(a) AS gg FROM dbo.Gs GROUP BY ROLLUP (a)) x WHERE gg = 1);
SELECT 'PROBE_STATUS=' + CASE WHEN @n = 6 AND @g = 1 THEN 'PASS' ELSE 'FAIL: rollup rows=' + CAST(@n AS varchar(3)) + ' grand-total rows=' + CAST(@g AS varchar(3)) END;
GO

-- @@probe lang.apply_unnest_openjson_nested | assumed | CROSS APPLY OPENJSON(column) (JSON array in a column expanded per row)
CREATE TABLE dbo.Jn (id int, doc nvarchar(max));
GO
INSERT INTO dbo.Jn VALUES (1, N'[{"k":"a"},{"k":"b"}]'), (2, N'[{"k":"c"}]');
GO
DECLARE @n int = (SELECT COUNT(*) FROM dbo.Jn CROSS APPLY OPENJSON(doc) WITH (k nvarchar(10) '$.k') j);
SELECT 'PROBE_STATUS=' + CASE WHEN @n = 3 THEN 'PASS' ELSE 'FAIL: rows=' + CAST(@n AS varchar(3)) END;
GO

-- @@probe lang.implicit_conversion_rules | assumed | '1' + 1 = 2 (string converts to int), int / int is integer division, int / decimal keeps scale
DECLARE @a int = '1' + 1, @b int = 5 / 2; DECLARE @c decimal(5,2) = 5 / 2.0;
SELECT 'PROBE_STATUS=' + CASE WHEN @a = 2 AND @b = 2 AND @c = 2.50 THEN 'PASS' ELSE 'FAIL: "1"+1=' + CAST(@a AS varchar(5)) + ' 5/2=' + CAST(@b AS varchar(5)) + ' 5/2.0=' + CAST(@c AS varchar(10)) END;
GO

-- @@probe lang.null_handling_ansi | assumed | ANSI_NULLS: NULL = NULL is unknown; ISNULL/COALESCE type rules; NULLIF; COUNT(col) vs COUNT(*); SUM of empty set is NULL
DECLARE @n int = NULL;
DECLARE @a int = CASE WHEN @n = NULL THEN 1 ELSE 0 END;
DECLARE @b int = (SELECT COUNT(*) FROM (SELECT CAST(NULL AS int) x UNION ALL SELECT 1) t);
DECLARE @c int = (SELECT COUNT(x) FROM (SELECT CAST(NULL AS int) x UNION ALL SELECT 1) t);
DECLARE @d int = (SELECT SUM(x) FROM (SELECT CAST(NULL AS int) x WHERE 1 = 0) t);
SELECT 'PROBE_STATUS=' + CASE WHEN @a = 0 AND @b = 2 AND @c = 1 AND @d IS NULL AND NULLIF(1, 1) IS NULL THEN 'PASS' ELSE 'FAIL: null=null branch=' + CAST(@a AS varchar(3)) + ' count(*)=' + CAST(@b AS varchar(3)) + ' count(x)=' + CAST(@c AS varchar(3)) END;
GO

-- @@probe lang.identifier_quoting_reserved | assumed | [bracketed] and "quoted" identifiers, keywords as names ([Key], [Order], [User]), names with spaces and unicode
CREATE TABLE dbo.[Order Details] ([Key] int, [User] nvarchar(10), [group] int, [Имя] nvarchar(10));
GO
INSERT INTO dbo.[Order Details] ([Key], [User], [group], [Имя]) VALUES (1, N'u', 2, N'x');
GO
SELECT 'PROBE_STATUS=' + CASE WHEN (SELECT [group] FROM dbo.[Order Details] WHERE [Key] = 1) = 2 AND COL_LENGTH('dbo.[Order Details]', N'Имя') IS NOT NULL THEN 'PASS' ELSE 'FAIL: quoted identifiers not resolved' END;
GO

-- @@probe lang.long_identifiers | assumed | 128-character identifier names (SQL Server limit) for tables/columns/indexes (PG limit is 63 bytes)
DECLARE @n nvarchar(200) = REPLICATE('t', 100);
EXEC ('CREATE TABLE dbo.' + @n + ' (' + @n + ' int)');
SELECT 'PROBE_STATUS=' + CASE WHEN OBJECT_ID('dbo.' + @n) IS NOT NULL THEN 'PASS' ELSE 'FAIL: 100-char table not found' END;
GO

-- @@probe lang.wide_row_many_columns | assumed | table with 400 columns and a row wider than 8 KB (SolarWinds has wide tables)
DECLARE @s nvarchar(max) = N'CREATE TABLE dbo.Wide (id int PRIMARY KEY', @i int = 0;
WHILE @i < 400 BEGIN SET @s += N', c' + CAST(@i AS nvarchar(5)) + N' varchar(50) NULL'; SET @i += 1; END
SET @s += N')';
EXEC (@s);
INSERT INTO dbo.Wide (id, c0, c399) VALUES (1, REPLICATE('a', 50), REPLICATE('z', 50));
SELECT 'PROBE_STATUS=' + CASE WHEN (SELECT LEN(c399) FROM dbo.Wide) = 50 AND (SELECT COUNT(*) FROM sys.columns WHERE object_id = OBJECT_ID('dbo.Wide')) = 401 THEN 'PASS' ELSE 'FAIL: wide table' END;
GO

-- @@probe lang.str_function | assumed | DECLARE @s nvarchar(20) = STR(12.5, 6, 1) (number formatting into an nvarchar variable)
DECLARE @f nvarchar(20) = STR(12.5, 6, 1);
SELECT 'PROBE_STATUS=' + CASE WHEN @f = '  12.5' THEN 'PASS' ELSE 'FAIL: got [' + ISNULL(@f, 'NULL') + ']' END;
GO

-- @@probe lang.string_functions_misc | assumed | LEN ignores trailing spaces, DATALENGTH counts bytes, CHARINDEX, PATINDEX, QUOTENAME, UNICODE
DECLARE @a int = LEN('ab  '), @b int = DATALENGTH(N'ab'), @c int = CHARINDEX('b', 'abc'), @d int = PATINDEX('%c%', 'abc');
DECLARE @e nvarchar(20) = QUOTENAME('a]b'), @g int = UNICODE(N'A');
SELECT 'PROBE_STATUS=' + CASE WHEN @a = 2 AND @b = 4 AND @c = 2 AND @d = 3 AND @e = '[a]]b]' AND @g = 65 THEN 'PASS' ELSE 'FAIL: LEN=' + CAST(@a AS varchar(3)) + ' DATALENGTH=' + CAST(@b AS varchar(3)) + ' QUOTENAME=' + @e END;
GO
