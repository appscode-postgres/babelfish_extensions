-- More errors: number, severity, state, whether the batch goes on, whether TRY catches
-- them and the state of the transaction; compared with SQL Server 2022.
SET NOCOUNT ON
GO
SET XACT_ABORT OFF
GO
PRINT '=== abc to tinyint'
GO
BEGIN TRAN
GO
DECLARE @v varchar(30)='abc', @x tinyint; SET @x=CAST(@v AS tinyint); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @v varchar(30)='abc', @x tinyint; SET @x=CAST(@v AS tinyint); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
SET XACT_ABORT OFF
GO
PRINT '=== abc to smallint'
GO
BEGIN TRAN
GO
DECLARE @v varchar(30)='abc', @x smallint; SET @x=CAST(@v AS smallint); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @v varchar(30)='abc', @x smallint; SET @x=CAST(@v AS smallint); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
SET XACT_ABORT OFF
GO
PRINT '=== abc to bigint'
GO
BEGIN TRAN
GO
DECLARE @v varchar(30)='abc', @x bigint; SET @x=CAST(@v AS bigint); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @v varchar(30)='abc', @x bigint; SET @x=CAST(@v AS bigint); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
SET XACT_ABORT OFF
GO
PRINT '=== abc to real'
GO
BEGIN TRAN
GO
DECLARE @v varchar(30)='abc', @x real; SET @x=CAST(@v AS real); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @v varchar(30)='abc', @x real; SET @x=CAST(@v AS real); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
SET XACT_ABORT OFF
GO
PRINT '=== abc to date'
GO
BEGIN TRAN
GO
DECLARE @v varchar(30)='abc', @x date; SET @x=CAST(@v AS date); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @v varchar(30)='abc', @x date; SET @x=CAST(@v AS date); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
SET XACT_ABORT OFF
GO
PRINT '=== abc to time'
GO
BEGIN TRAN
GO
DECLARE @v varchar(30)='abc', @x time; SET @x=CAST(@v AS time); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @v varchar(30)='abc', @x time; SET @x=CAST(@v AS time); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
SET XACT_ABORT OFF
GO
PRINT '=== abc to smalldatetime'
GO
BEGIN TRAN
GO
DECLARE @v varchar(30)='abc', @x smalldatetime; SET @x=CAST(@v AS smalldatetime); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @v varchar(30)='abc', @x smalldatetime; SET @x=CAST(@v AS smalldatetime); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
SET XACT_ABORT OFF
GO
PRINT '=== abc to datetimeoffset'
GO
BEGIN TRAN
GO
DECLARE @v varchar(30)='abc', @x datetimeoffset; SET @x=CAST(@v AS datetimeoffset); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @v varchar(30)='abc', @x datetimeoffset; SET @x=CAST(@v AS datetimeoffset); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
SET XACT_ABORT OFF
GO
PRINT '=== abc to money'
GO
BEGIN TRAN
GO
DECLARE @v varchar(30)='abc', @x money; SET @x=CAST(@v AS money); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @v varchar(30)='abc', @x money; SET @x=CAST(@v AS money); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
SET XACT_ABORT OFF
GO
PRINT '=== 70000 to smallint'
GO
BEGIN TRAN
GO
DECLARE @v varchar(30)='70000', @x smallint; SET @x=CAST(@v AS smallint); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @v varchar(30)='70000', @x smallint; SET @x=CAST(@v AS smallint); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
SET XACT_ABORT OFF
GO
PRINT '=== 99999999999999999999 to bigint'
GO
BEGIN TRAN
GO
DECLARE @v varchar(30)='99999999999999999999', @x bigint; SET @x=CAST(@v AS bigint); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @v varchar(30)='99999999999999999999', @x bigint; SET @x=CAST(@v AS bigint); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
SET XACT_ABORT OFF
GO
PRINT '=== 123456 to numeric(5,2)'
GO
BEGIN TRAN
GO
DECLARE @v varchar(30)='123456', @x numeric(5,2); SET @x=CAST(@v AS numeric(5,2)); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @v varchar(30)='123456', @x numeric(5,2); SET @x=CAST(@v AS numeric(5,2)); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
SET XACT_ABORT OFF
GO
PRINT '=== 2025-13-45 to datetime'
GO
BEGIN TRAN
GO
DECLARE @v varchar(30)='2025-13-45', @x datetime; SET @x=CAST(@v AS datetime); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @v varchar(30)='2025-13-45', @x datetime; SET @x=CAST(@v AS datetime); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
SET XACT_ABORT OFF
GO
PRINT '=== 2025-02-30 to date'
GO
BEGIN TRAN
GO
DECLARE @v varchar(30)='2025-02-30', @x date; SET @x=CAST(@v AS date); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @v varchar(30)='2025-02-30', @x date; SET @x=CAST(@v AS date); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
SET XACT_ABORT OFF
GO
PRINT '=== 2025-13-45 to datetime2'
GO
BEGIN TRAN
GO
DECLARE @v varchar(30)='2025-13-45', @x datetime2; SET @x=CAST(@v AS datetime2); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @v varchar(30)='2025-13-45', @x datetime2; SET @x=CAST(@v AS datetime2); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
SET XACT_ABORT OFF
GO
PRINT '=== nvarchar to int'
GO
BEGIN TRAN
GO
DECLARE @v nvarchar(9)=N'abc', @z int; SET @z=@v; SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
BEGIN TRAN
GO
BEGIN TRY DECLARE @v nvarchar(9)=N'abc', @z int; SET @z=@v; END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
SET XACT_ABORT OFF
GO
PRINT '=== conversion in WHERE'
GO
BEGIN TRAN
GO
CREATE TABLE #w(a varchar(9)); INSERT #w VALUES('abc'); SELECT COUNT(*) FROM #w WHERE a=1; SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
BEGIN TRAN
GO
BEGIN TRY CREATE TABLE #w(a varchar(9)); INSERT #w VALUES('abc'); SELECT COUNT(*) FROM #w WHERE a=1; END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
SET XACT_ABORT OFF
GO
PRINT '=== truncation in UPDATE'
GO
BEGIN TRAN
GO
CREATE TABLE #w(a varchar(2)); INSERT #w VALUES('a'); UPDATE #w SET a='abc'; SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
BEGIN TRAN
GO
BEGIN TRY CREATE TABLE #w(a varchar(2)); INSERT #w VALUES('a'); UPDATE #w SET a='abc'; END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
SET XACT_ABORT OFF
GO
PRINT '=== undeclared variable in EXEC'
GO
BEGIN TRAN
GO
EXEC('SELECT @nope'); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
BEGIN TRAN
GO
BEGIN TRY EXEC('SELECT @nope'); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
SET XACT_ABORT OFF
GO
PRINT '=== unknown function in EXEC'
GO
BEGIN TRAN
GO
EXEC('SELECT dbo.no_such_fn(1)'); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
BEGIN TRAN
GO
BEGIN TRY EXEC('SELECT dbo.no_such_fn(1)'); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
SET XACT_ABORT OFF
GO
PRINT '=== unclosed quote in EXEC'
GO
BEGIN TRAN
GO
EXEC('SELECT ''abc'); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
BEGIN TRAN
GO
BEGIN TRY EXEC('SELECT ''abc'); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
SET XACT_ABORT OFF
GO
PRINT '=== insert unknown column'
GO
BEGIN TRAN
GO
CREATE TABLE #w(a int); EXEC('INSERT #w(nocol) VALUES(1)'); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
BEGIN TRAN
GO
BEGIN TRY CREATE TABLE #w(a int); EXEC('INSERT #w(nocol) VALUES(1)'); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
SET XACT_ABORT OFF
GO
PRINT '=== alias bad column in EXEC'
GO
BEGIN TRAN
GO
EXEC('SELECT o.nocol FROM sys.objects o'); SELECT 'batch went on'
GO
SELECT 'trancount='+CAST(@@TRANCOUNT AS varchar(9)); IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
BEGIN TRAN
GO
BEGIN TRY EXEC('SELECT o.nocol FROM sys.objects o'); END TRY BEGIN CATCH SELECT 'caught '+CAST(ERROR_NUMBER() AS varchar(9))+' sev '+CAST(ERROR_SEVERITY() AS varchar(9))+' state '+CAST(ERROR_STATE() AS varchar(9))+' xact_state='+CAST(XACT_STATE() AS varchar(9)) END CATCH
GO
IF @@TRANCOUNT>0 ROLLBACK
GO
DROP TABLE IF EXISTS #w
GO
SET XACT_ABORT OFF
GO
PRINT '=== UPDATE and varbinary, in a table'
GO
CREATE TABLE babel_errcatch_bin(b varbinary(2), d datetime)
GO
INSERT babel_errcatch_bin VALUES(0x010203, NULL); SELECT 'batch went on'
GO
INSERT babel_errcatch_bin(d) VALUES('1700-01-01'); SELECT 'batch went on'
GO
SELECT COUNT(*) FROM babel_errcatch_bin
GO
DROP TABLE babel_errcatch_bin
GO
