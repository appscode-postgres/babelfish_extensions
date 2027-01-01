-- A temporary table made in EXEC of a string goes away with the string.
EXEC('CREATE TABLE #t(a int); INSERT #t VALUES (1); SELECT a FROM #t')
GO
EXEC('CREATE TABLE #t(a int)'); SELECT * FROM #t
GO
EXEC('SELECT 1 AS a INTO #t'); SELECT * FROM #t
GO
BEGIN TRY
	EXEC('CREATE TABLE #t(a int)');
	SELECT * FROM #t;
END TRY
BEGIN CATCH
	SELECT ERROR_MESSAGE()
END CATCH
GO

-- the caller's is visible, and a same-named one inside does not replace it
CREATE TABLE #t(a int); INSERT #t VALUES (1);
EXEC('INSERT #t VALUES (2)');
EXEC('CREATE TABLE #t(a int); INSERT #t VALUES (100); SELECT a FROM #t');
SELECT a FROM #t ORDER BY a
GO

-- a loop that creates it every time, also when the string fails
DECLARE @i int = 0;
WHILE @i < 3
BEGIN
	SET @i += 1;
	EXEC('CREATE TABLE #loop(a int); INSERT #loop VALUES (1)');
	BEGIN TRY EXEC('CREATE TABLE #loop(a int); SELECT 1/0') END TRY BEGIN CATCH SELECT ERROR_NUMBER() END CATCH;
END
GO

-- under INSERT ... EXEC, and inside a transaction
CREATE TABLE #dst(a int);
BEGIN TRAN
INSERT #dst EXEC('CREATE TABLE #u(a int); INSERT #u VALUES (5); SELECT a FROM #u');
INSERT #dst EXEC('CREATE TABLE #u(a int); INSERT #u VALUES (6); SELECT a FROM #u');
COMMIT
SELECT a FROM #dst ORDER BY a;
SELECT a FROM #u
GO
