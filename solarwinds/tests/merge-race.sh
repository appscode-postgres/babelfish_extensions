#!/bin/bash
# Concurrent change of a row that a MERGE, or an UPDATE or DELETE of a common table
# expression, waits for (READ COMMITTED). Session A changes a row and holds it for
# 2.5 seconds, session B runs the statement on the same row meanwhile, A commits.
# The statement has to act on the committed row, as SQL Server does.
#
#   S="sqlcmd -S host,1433 -U user -P password -C -W -s| -h -1" bash merge-race.sh > out; diff out merge-race.expected
#
# (S is a command line that is split on spaces: no spaces in the password)
set -u
$S -Q "DROP DATABASE IF EXISTS mrace" >/dev/null
$S -Q "CREATE DATABASE mrace" >/dev/null; S="$S -d mrace"
$S -Q "SET NOCOUNT ON; CREATE TABLE dbo.t(pk int IDENTITY, id int, v int, grp int); CREATE TABLE dbo.p(id int PRIMARY KEY, v int)" >/dev/null
one() { # name, A's statement, B's statement
$S -Q "SET NOCOUNT ON; TRUNCATE TABLE dbo.t; TRUNCATE TABLE dbo.p; INSERT dbo.t(id,v,grp) VALUES(1,10,1),(2,20,1),(3,30,2); INSERT dbo.p VALUES(1,10),(2,20),(3,30)"
$S -Q "SET NOCOUNT ON; BEGIN TRAN; $2; DECLARE @i int=0, @e datetime2=DATEADD(ms,2500,SYSDATETIME()); WHILE SYSDATETIME()<@e SET @i=@i+1; COMMIT" & sleep 1
echo "$1: B: $($S -t 20 -Q "SET NOCOUNT ON; $3 SELECT 'rows', @@ROWCOUNT" 2>&1 | grep -v '^$' | cut -c1-150 | tr '\n' ';')"; wait
echo "   t: $($S -Q "SET NOCOUNT ON; SELECT id,v,grp FROM dbo.t ORDER BY id,v" | grep -v '^$' | tr '\n' ' ')  p: $($S -Q "SET NOCOUNT ON; SELECT * FROM dbo.p ORDER BY id" | grep -v '^$' | tr '\n' ' ')"; }
CTE="WITH c AS (SELECT id, v, grp FROM dbo.t WHERE grp=1) MERGE c USING (VALUES(1,100),(9,900)) s(id,v) ON c.id=s.id WHEN MATCHED THEN UPDATE SET v=c.v+s.v WHEN NOT MATCHED THEN INSERT(id,v,grp) VALUES(s.id,s.v,1)"
PL="MERGE dbo.p AS c USING (VALUES(1,100),(9,900)) s(id,v) ON c.id=s.id WHEN MATCHED THEN UPDATE SET v=c.v+s.v WHEN NOT MATCHED THEN INSERT(id,v) VALUES(s.id,s.v)"
one "plain MERGE, A updated v" "UPDATE dbo.p SET v=v+1 WHERE id=1" "$PL;"
one "plain MERGE, A deleted" "DELETE dbo.p WHERE id=1" "$PL;"
one "CTE MERGE, A updated v" "UPDATE dbo.t SET v=v+1 WHERE id=1" "$CTE;"
one "CTE MERGE, A deleted" "DELETE dbo.t WHERE id=1" "$CTE;"
one "CTE MERGE, A moved row out" "UPDATE dbo.t SET grp=5 WHERE id=1" "$CTE;"
one "CTE MERGE + delete by source, A updated v" "UPDATE dbo.t SET v=v+1 WHERE id=1" "$CTE WHEN NOT MATCHED BY SOURCE THEN DELETE;"
one "CTE UPDATE, A updated v" "UPDATE dbo.t SET v=v+1 WHERE id=1" "WITH c AS (SELECT id,v FROM dbo.t WHERE grp=1) UPDATE c SET v=v+100 WHERE id=1;"
one "MERGE TOP, A updated v" "UPDATE dbo.p SET v=v+1 WHERE id=1" "MERGE TOP (1) dbo.p AS c USING (VALUES(1,100)) s(id,v) ON c.id=s.id WHEN MATCHED THEN UPDATE SET v=c.v+s.v;"
one "CTE UPDATE compound, A updated v" "UPDATE dbo.t SET v=v+1 WHERE id=1" "WITH c AS (SELECT id,v FROM dbo.t WHERE grp=1) UPDATE c SET v+=100 WHERE id=1;"
one "CTE DELETE, A updated v" "UPDATE dbo.t SET v=v+1 WHERE id=1" "WITH c AS (SELECT id,v FROM dbo.t WHERE grp=1) DELETE c WHERE id=1 AND v>=10;"
one "CTE UPDATE, A deleted" "DELETE dbo.t WHERE id=1" "WITH c AS (SELECT id,v FROM dbo.t WHERE grp=1) UPDATE c SET v=v+100 WHERE id=1;"
one "CTE MERGE TOP, A updated v" "UPDATE dbo.t SET v=v+1 WHERE id=1" "WITH c AS (SELECT id, v, grp FROM dbo.t WHERE grp=1) MERGE TOP (1) c USING (VALUES(1,100)) s(id,v) ON c.id=s.id WHEN MATCHED THEN UPDATE SET v=c.v+s.v;"
one "CTE MERGE HOLDLOCK, A updated v" "UPDATE dbo.t SET v=v+1 WHERE id=1" "WITH c AS (SELECT id, v, grp FROM dbo.t WHERE grp=1) MERGE c WITH (HOLDLOCK) USING (VALUES(1,100),(9,900)) s(id,v) ON c.id=s.id WHEN MATCHED THEN UPDATE SET v=c.v+s.v WHEN NOT MATCHED THEN INSERT(id,v,grp) VALUES(s.id,s.v,1);"
one "CTE UPDATE OUTPUT, A updated v" "UPDATE dbo.t SET v=v+1 WHERE id=1" "WITH c AS (SELECT id,v FROM dbo.t WHERE grp=1) UPDATE c SET v=v+100 OUTPUT deleted.v, inserted.v WHERE id=1;"
one "composable MERGE into a CTE, A updated v" "UPDATE dbo.t SET v=v+1 WHERE id=1" "INSERT INTO dbo.p(id,v) SELECT x.id, x.v FROM (WITH c AS (SELECT id,v,grp FROM dbo.t WHERE grp=1) MERGE c USING (VALUES(1,100),(9,900)) s(id,v) ON c.id=s.id WHEN MATCHED THEN UPDATE SET v=c.v+s.v WHEN NOT MATCHED THEN INSERT(id,v,grp) VALUES(s.id,s.v,1) OUTPUT inserted.id, inserted.v) AS x(id,v) WHERE x.id>1;"
one "UPDATE of a CTE, OUTPUT INTO, A updated v" "UPDATE dbo.t SET v=v+1 WHERE id=1" "DECLARE @o TABLE(id int, v int); WITH c AS (SELECT id,v FROM dbo.t WHERE grp=1) UPDATE c SET v=v+100 OUTPUT inserted.id, inserted.v INTO @o WHERE id=1; INSERT dbo.p SELECT id+100, v FROM @o;"
# a foreign key is checked with what is committed when the check runs: session A adds a child row while B waits for the parent
fk() { # name, B's statement
$S -Q "SET NOCOUNT ON; DROP TABLE IF EXISTS dbo.chi; DROP TABLE IF EXISTS dbo.par; CREATE TABLE dbo.par(id int PRIMARY KEY, v int); CREATE TABLE dbo.chi(id int, pid int REFERENCES dbo.par(id)); INSERT dbo.par VALUES(1,0),(2,0)"
$S -Q "SET NOCOUNT ON; BEGIN TRAN; INSERT dbo.chi VALUES(1,1); DECLARE @i int=0, @e datetime2=DATEADD(ms,2500,SYSDATETIME()); WHILE SYSDATETIME()<@e SET @i=@i+1; COMMIT" & sleep 1
echo "$1: B: $($S -t 20 -Q "SET NOCOUNT ON; BEGIN TRY $2 SELECT 'rows', @@ROWCOUNT END TRY BEGIN CATCH SELECT 'error', ERROR_NUMBER() END CATCH" 2>&1 | grep -v '^$' | cut -c1-150 | tr '\n' ';')"; wait
echo "   parents|children without a parent: $($S -Q "SET NOCOUNT ON; SELECT (SELECT COUNT(*) FROM dbo.par), (SELECT COUNT(*) FROM dbo.chi c WHERE NOT EXISTS (SELECT 1 FROM dbo.par p WHERE p.id=c.pid))" | grep -v '^$')"; }
fk "CTE DELETE of a parent, A added a child" "WITH c AS (SELECT id FROM dbo.par WHERE id=1) DELETE c;"
fk "CTE DELETE TOP of a parent, A added a child" "WITH c AS (SELECT TOP (1) id FROM dbo.par ORDER BY id) DELETE c;"
fk "MERGE into a CTE deletes a parent, A added a child" "WITH c AS (SELECT id FROM dbo.par) MERGE c USING (VALUES(1)) s(id) ON c.id=s.id WHEN MATCHED THEN DELETE;"
$S -Q "DROP DATABASE mrace" >/dev/null
