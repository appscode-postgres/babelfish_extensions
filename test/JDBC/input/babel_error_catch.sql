-- Errors that SQL Server lets TRY/CATCH handle: which end the batch, which
-- only their statement or scope, and whether the transaction survives.  The
-- behaviour was recorded from SQL Server 2022.
SET NOCOUNT ON
GO

-- invalid XML is rejected
DECLARE @v varchar(20) = '<a><b></a>', @x xml; SET @x = CAST(@v AS xml)
GO
DECLARE @v char(20) = '<a>ok</a>'; SELECT CAST(CAST(@v AS xml) AS varchar(20))
GO
SELECT CAST(CAST('' AS varchar(5)) AS xml), CAST(CAST('a<b/>c' AS nvarchar(20)) AS xml)
GO
CREATE PROCEDURE babel_errcatch_missing AS EXEC no_such_proc_x; SELECT 'rest of procedure ran'
GO
CREATE PROCEDURE babel_errcatch_table AS SELECT * FROM no_such_table_x; SELECT 'rest of procedure ran'
GO
CREATE PROCEDURE babel_errcatch_conv AS DECLARE @v varchar(9)='abc', @z int; SET @z=CAST(@v AS int); SELECT 'rest of procedure ran'
GO
CREATE PROCEDURE babel_errcatch_nested AS CREATE TABLE #n(a int); INSERT #n EXEC('SELECT 1'); SELECT a FROM #n
GO
SET XACT_ABORT OFF
GO
BEGIN TRAN
GO
PRINT '=== 245 conversion to int XACT_ABORT OFF'
GO
DECLARE @v varchar(9)='abc', @z int; SET @z=CAST(@v AS int); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @v varchar(9)='abc', @z int; SET @z=CAST(@v AS int); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT OFF
GO
BEGIN TRAN
GO
PRINT '=== 241 conversion to datetime XACT_ABORT OFF'
GO
DECLARE @v varchar(9)='abc', @d datetime; SET @d=CONVERT(datetime,@v); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @v varchar(9)='abc', @d datetime; SET @d=CONVERT(datetime,@v); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT OFF
GO
BEGIN TRAN
GO
PRINT '=== 8169 conversion to uniqueidentifier XACT_ABORT OFF'
GO
DECLARE @v varchar(9)='abc', @g uniqueidentifier; SET @g=CAST(@v AS uniqueidentifier); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @v varchar(9)='abc', @g uniqueidentifier; SET @g=CAST(@v AS uniqueidentifier); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT OFF
GO
BEGIN TRAN
GO
PRINT '=== 8114 conversion to decimal XACT_ABORT OFF'
GO
DECLARE @v varchar(9)='abc', @n decimal(9,2); SET @n=CAST(@v AS decimal(9,2)); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @v varchar(9)='abc', @n decimal(9,2); SET @n=CAST(@v AS decimal(9,2)); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT OFF
GO
BEGIN TRAN
GO
PRINT '=== 245 conversion to bit XACT_ABORT OFF'
GO
DECLARE @v varchar(9)='abc', @b bit; SET @b=CAST(@v AS bit); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @v varchar(9)='abc', @b bit; SET @b=CAST(@v AS bit); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT OFF
GO
BEGIN TRAN
GO
PRINT '=== 8114 conversion to float XACT_ABORT OFF'
GO
DECLARE @v varchar(9)='abc', @f float; SET @f=CAST(@v AS float); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @v varchar(9)='abc', @f float; SET @f=CAST(@v AS float); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT OFF
GO
BEGIN TRAN
GO
PRINT '=== 248 int overflow XACT_ABORT OFF'
GO
DECLARE @v varchar(20)='99999999999', @z int; SET @z=CAST(@v AS int); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @v varchar(20)='99999999999', @z int; SET @z=CAST(@v AS int); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT OFF
GO
BEGIN TRAN
GO
PRINT '=== 220 tinyint overflow XACT_ABORT OFF'
GO
DECLARE @z int=300, @t tinyint; SET @t=@z; SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @z int=300, @t tinyint; SET @t=@z; END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT OFF
GO
BEGIN TRAN
GO
PRINT '=== 8115 arithmetic overflow XACT_ABORT OFF'
GO
DECLARE @z int=2147483647; SET @z=@z+1; SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @z int=2147483647; SET @z=@z+1; END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT OFF
GO
BEGIN TRAN
GO
PRINT '=== 8134 divide by zero XACT_ABORT OFF'
GO
DECLARE @z int=0; SET @z=1/@z; SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @z int=0; SET @z=1/@z; END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT OFF
GO
BEGIN TRAN
GO
PRINT '=== 2628 truncation XACT_ABORT OFF'
GO
DECLARE @x table(a varchar(2)); INSERT @x VALUES('abcdef'); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @x table(a varchar(2)); INSERT @x VALUES('abcdef'); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT OFF
GO
BEGIN TRAN
GO
PRINT '=== 9400 invalid xml XACT_ABORT OFF'
GO
DECLARE @x xml=CAST(CAST('<a>' AS varchar(9)) AS xml); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @x xml=CAST(CAST('<a>' AS varchar(9)) AS xml); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT OFF
GO
BEGIN TRAN
GO
PRINT '=== 2812 missing procedure XACT_ABORT OFF'
GO
EXEC no_such_proc_x; SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY EXEC no_such_proc_x; END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT OFF
GO
BEGIN TRAN
GO
PRINT '=== 208 missing table, same batch XACT_ABORT OFF'
GO
SELECT * FROM no_such_table_x; SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY SELECT * FROM no_such_table_x; END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT OFF
GO
BEGIN TRAN
GO
PRINT '=== 208 missing table in EXEC XACT_ABORT OFF'
GO
EXEC('SELECT * FROM no_such_table_x; SELECT ''rest of inner batch ran'''); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY EXEC('SELECT * FROM no_such_table_x; SELECT ''rest of inner batch ran'''); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT OFF
GO
BEGIN TRAN
GO
PRINT '=== 207 bad column in EXEC XACT_ABORT OFF'
GO
EXEC('SELECT nocol FROM sys.objects; SELECT ''rest of inner batch ran'''); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY EXEC('SELECT nocol FROM sys.objects; SELECT ''rest of inner batch ran'''); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT OFF
GO
BEGIN TRAN
GO
PRINT '=== 102 syntax error in EXEC XACT_ABORT OFF'
GO
EXEC('SELEC 1 FRM'); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY EXEC('SELEC 1 FRM'); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT OFF
GO
BEGIN TRAN
GO
PRINT '=== 245 inside EXEC XACT_ABORT OFF'
GO
EXEC('DECLARE @v varchar(9)=''abc'', @z int; SET @z=CAST(@v AS int); SELECT ''rest of inner batch ran'''); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY EXEC('DECLARE @v varchar(9)=''abc'', @z int; SET @z=CAST(@v AS int); SELECT ''rest of inner batch ran'''); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT OFF
GO
BEGIN TRAN
GO
PRINT '=== 208 inside sp_executesql XACT_ABORT OFF'
GO
EXEC sp_executesql N'SELECT * FROM no_such_table_x'; SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY EXEC sp_executesql N'SELECT * FROM no_such_table_x'; END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT OFF
GO
BEGIN TRAN
GO
PRINT '=== 2812 inside a procedure XACT_ABORT OFF'
GO
EXEC babel_errcatch_missing; SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY EXEC babel_errcatch_missing; END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT OFF
GO
BEGIN TRAN
GO
PRINT '=== 208 inside a procedure XACT_ABORT OFF'
GO
EXEC babel_errcatch_table; SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY EXEC babel_errcatch_table; END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT OFF
GO
BEGIN TRAN
GO
PRINT '=== 245 inside a procedure XACT_ABORT OFF'
GO
EXEC babel_errcatch_conv; SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY EXEC babel_errcatch_conv; END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT OFF
GO
BEGIN TRAN
GO
PRINT '=== 8164 nested INSERT EXEC XACT_ABORT OFF'
GO
CREATE TABLE #q(a int); INSERT #q EXEC babel_errcatch_nested; SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY CREATE TABLE #q(a int); INSERT #q EXEC babel_errcatch_nested; END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT OFF
GO
BEGIN TRAN
GO
PRINT '=== 3930 error inside INSERT EXEC XACT_ABORT OFF'
GO
CREATE TABLE #r(a int); INSERT #r EXEC('SELECT 1; SELECT 1/0; SELECT 2'); SELECT 'rows', COUNT(*) FROM #r; SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY CREATE TABLE #r(a int); INSERT #r EXEC('SELECT 1; SELECT 1/0; SELECT 2'); SELECT 'rows', COUNT(*) FROM #r; END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT ON
GO
BEGIN TRAN
GO
PRINT '=== 245 conversion to int XACT_ABORT ON'
GO
DECLARE @v varchar(9)='abc', @z int; SET @z=CAST(@v AS int); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @v varchar(9)='abc', @z int; SET @z=CAST(@v AS int); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT ON
GO
BEGIN TRAN
GO
PRINT '=== 241 conversion to datetime XACT_ABORT ON'
GO
DECLARE @v varchar(9)='abc', @d datetime; SET @d=CONVERT(datetime,@v); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @v varchar(9)='abc', @d datetime; SET @d=CONVERT(datetime,@v); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT ON
GO
BEGIN TRAN
GO
PRINT '=== 8169 conversion to uniqueidentifier XACT_ABORT ON'
GO
DECLARE @v varchar(9)='abc', @g uniqueidentifier; SET @g=CAST(@v AS uniqueidentifier); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @v varchar(9)='abc', @g uniqueidentifier; SET @g=CAST(@v AS uniqueidentifier); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT ON
GO
BEGIN TRAN
GO
PRINT '=== 8114 conversion to decimal XACT_ABORT ON'
GO
DECLARE @v varchar(9)='abc', @n decimal(9,2); SET @n=CAST(@v AS decimal(9,2)); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @v varchar(9)='abc', @n decimal(9,2); SET @n=CAST(@v AS decimal(9,2)); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT ON
GO
BEGIN TRAN
GO
PRINT '=== 245 conversion to bit XACT_ABORT ON'
GO
DECLARE @v varchar(9)='abc', @b bit; SET @b=CAST(@v AS bit); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @v varchar(9)='abc', @b bit; SET @b=CAST(@v AS bit); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT ON
GO
BEGIN TRAN
GO
PRINT '=== 8114 conversion to float XACT_ABORT ON'
GO
DECLARE @v varchar(9)='abc', @f float; SET @f=CAST(@v AS float); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @v varchar(9)='abc', @f float; SET @f=CAST(@v AS float); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT ON
GO
BEGIN TRAN
GO
PRINT '=== 248 int overflow XACT_ABORT ON'
GO
DECLARE @v varchar(20)='99999999999', @z int; SET @z=CAST(@v AS int); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @v varchar(20)='99999999999', @z int; SET @z=CAST(@v AS int); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT ON
GO
BEGIN TRAN
GO
PRINT '=== 220 tinyint overflow XACT_ABORT ON'
GO
DECLARE @z int=300, @t tinyint; SET @t=@z; SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @z int=300, @t tinyint; SET @t=@z; END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT ON
GO
BEGIN TRAN
GO
PRINT '=== 8115 arithmetic overflow XACT_ABORT ON'
GO
DECLARE @z int=2147483647; SET @z=@z+1; SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @z int=2147483647; SET @z=@z+1; END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT ON
GO
BEGIN TRAN
GO
PRINT '=== 8134 divide by zero XACT_ABORT ON'
GO
DECLARE @z int=0; SET @z=1/@z; SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @z int=0; SET @z=1/@z; END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT ON
GO
BEGIN TRAN
GO
PRINT '=== 2628 truncation XACT_ABORT ON'
GO
DECLARE @x table(a varchar(2)); INSERT @x VALUES('abcdef'); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @x table(a varchar(2)); INSERT @x VALUES('abcdef'); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT ON
GO
BEGIN TRAN
GO
PRINT '=== 9400 invalid xml XACT_ABORT ON'
GO
DECLARE @x xml=CAST(CAST('<a>' AS varchar(9)) AS xml); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @x xml=CAST(CAST('<a>' AS varchar(9)) AS xml); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT ON
GO
BEGIN TRAN
GO
PRINT '=== 2812 missing procedure XACT_ABORT ON'
GO
EXEC no_such_proc_x; SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY EXEC no_such_proc_x; END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT ON
GO
BEGIN TRAN
GO
PRINT '=== 208 missing table, same batch XACT_ABORT ON'
GO
SELECT * FROM no_such_table_x; SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY SELECT * FROM no_such_table_x; END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT ON
GO
BEGIN TRAN
GO
PRINT '=== 208 missing table in EXEC XACT_ABORT ON'
GO
EXEC('SELECT * FROM no_such_table_x; SELECT ''rest of inner batch ran'''); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY EXEC('SELECT * FROM no_such_table_x; SELECT ''rest of inner batch ran'''); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT ON
GO
BEGIN TRAN
GO
PRINT '=== 207 bad column in EXEC XACT_ABORT ON'
GO
EXEC('SELECT nocol FROM sys.objects; SELECT ''rest of inner batch ran'''); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY EXEC('SELECT nocol FROM sys.objects; SELECT ''rest of inner batch ran'''); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT ON
GO
BEGIN TRAN
GO
PRINT '=== 102 syntax error in EXEC XACT_ABORT ON'
GO
EXEC('SELEC 1 FRM'); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY EXEC('SELEC 1 FRM'); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT ON
GO
BEGIN TRAN
GO
PRINT '=== 245 inside EXEC XACT_ABORT ON'
GO
EXEC('DECLARE @v varchar(9)=''abc'', @z int; SET @z=CAST(@v AS int); SELECT ''rest of inner batch ran'''); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY EXEC('DECLARE @v varchar(9)=''abc'', @z int; SET @z=CAST(@v AS int); SELECT ''rest of inner batch ran'''); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT ON
GO
BEGIN TRAN
GO
PRINT '=== 208 inside sp_executesql XACT_ABORT ON'
GO
EXEC sp_executesql N'SELECT * FROM no_such_table_x'; SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY EXEC sp_executesql N'SELECT * FROM no_such_table_x'; END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT ON
GO
BEGIN TRAN
GO
PRINT '=== 2812 inside a procedure XACT_ABORT ON'
GO
EXEC babel_errcatch_missing; SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY EXEC babel_errcatch_missing; END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT ON
GO
BEGIN TRAN
GO
PRINT '=== 208 inside a procedure XACT_ABORT ON'
GO
EXEC babel_errcatch_table; SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY EXEC babel_errcatch_table; END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT ON
GO
BEGIN TRAN
GO
PRINT '=== 245 inside a procedure XACT_ABORT ON'
GO
EXEC babel_errcatch_conv; SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY EXEC babel_errcatch_conv; END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT ON
GO
BEGIN TRAN
GO
PRINT '=== 8164 nested INSERT EXEC XACT_ABORT ON'
GO
CREATE TABLE #q(a int); INSERT #q EXEC babel_errcatch_nested; SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY CREATE TABLE #q(a int); INSERT #q EXEC babel_errcatch_nested; END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
SET XACT_ABORT ON
GO
BEGIN TRAN
GO
PRINT '=== 3930 error inside INSERT EXEC XACT_ABORT ON'
GO
CREATE TABLE #r(a int); INSERT #r EXEC('SELECT 1; SELECT 1/0; SELECT 2'); SELECT 'rows', COUNT(*) FROM #r; SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
BEGIN TRAN
GO
BEGIN TRY CREATE TABLE #r(a int); INSERT #r EXEC('SELECT 1; SELECT 1/0; SELECT 2'); SELECT 'rows', COUNT(*) FROM #r; END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
SELECT 'after TRY: trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #q; DROP TABLE IF EXISTS #r
GO
DROP PROCEDURE babel_errcatch_missing, babel_errcatch_table, babel_errcatch_conv, babel_errcatch_nested
GO
SET XACT_ABORT OFF
GO
