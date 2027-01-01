#!/bin/bash
# Parallel sessions (W) run a statement N times each. Every lost update, duplicate row or job that two
# workers were handed shows in the totals, and each case prints PASS or FAIL. READ COMMITTED.
#
#   S="sqlcmd -S host,1433 -U user -P password -C -W -s| -h -1" N=40 REPEAT=5 bash merge-stress.sh
#
# (S is split on spaces: no spaces in the password.) The exit status is the number of failed cases.
set -u
W=${W:-8}; N=${N:-40}; REPEAT=${REPEAT:-1}; FAILED=0; J=$((W*N/2))
$S -Q "DROP DATABASE IF EXISTS mstress" >/dev/null
$S -Q "CREATE DATABASE mstress" >/dev/null; S="$S -d mstress"
q() { $S -Q "SET NOCOUNT ON; $1" | grep -v '^$' | tr '\n' ' ' | sed 's/ *$//'; }

# run NAME STATEMENT SETUP CHECK EXPECTED: the statement runs N times in each of W sessions
run() {
  local name=$1 stmt=$2 setup=$3 check=$4 want=$5 w
  q "$setup" >/dev/null
  for w in $(seq $W); do
    $S -t 120 -Q "SET NOCOUNT ON; DECLARE @i int=0, @e int=0, @x int, @w int=$w; DECLARE @t TABLE(id int);
      WHILE @i<$N BEGIN SET @i+=1; BEGIN TRY $stmt END TRY BEGIN CATCH IF XACT_STATE()<>0 ROLLBACK; SET @e+=1; SET @x=ERROR_NUMBER() END CATCH END;
      IF @e>0 SELECT 'errors', @e, 'last', @x" 2>&1 | grep -v '^$' | sort | uniq -c | head -3 | tr '\n' ';' &
  done > /dev/null; wait
  local got; got=$(q "$check" | tr '|' ' ')
  if [ "$got" = "$want" ]; then echo "PASS $name: $got"; else echo "FAIL $name: got '$got' want '$want'"; FAILED=$((FAILED+1)); fi
}

T=$((W*N))
QSETUP() { echo "IF OBJECT_ID('dbo.$1') IS NOT NULL DROP TABLE dbo.$1; CREATE TABLE dbo.$1(id int IDENTITY PRIMARY KEY, done int DEFAULT 0, t int DEFAULT 0); IF OBJECT_ID('dbo.taken_$1') IS NOT NULL DROP TABLE dbo.taken_$1; CREATE TABLE dbo.taken_$1(id int, w int); DECLARE @i int=0; WHILE @i<$2 BEGIN INSERT dbo.$1 DEFAULT VALUES; SET @i+=1 END"; }
QCHECK() { echo "SELECT (SELECT SUM(done) FROM dbo.$1), (SELECT COUNT(*) FROM dbo.$1 WHERE t>1), (SELECT COUNT(*) FROM dbo.taken_$1), (SELECT COUNT(DISTINCT id) FROM dbo.taken_$1)"; }

for rep in $(seq $REPEAT); do
echo "--- round $rep: $W sessions x $N statements, $J jobs"
run "CTE UPDATE v=v+1" "WITH c AS (SELECT id,v FROM dbo.cnt WHERE grp=1 AND id=1) UPDATE c SET v=v+1;" \
  "IF OBJECT_ID('dbo.cnt') IS NOT NULL DROP TABLE dbo.cnt; CREATE TABLE dbo.cnt(id int, v int, grp int); INSERT dbo.cnt VALUES(1,0,1),(2,0,1)" "SELECT v FROM dbo.cnt WHERE id=1" "$T"
run "CTE UPDATE v+=1 (compound)" "WITH c AS (SELECT id,v FROM dbo.cnt WHERE grp=1 AND id=2) UPDATE c SET v+=1;" \
  "UPDATE dbo.cnt SET v=0" "SELECT v FROM dbo.cnt WHERE id=2" "$T"
run "CTE with the name of its table" "WITH cnt AS (SELECT id,v FROM dbo.cnt WHERE grp=1 AND id=1) UPDATE cnt SET v=v+1;" \
  "UPDATE dbo.cnt SET v=0" "SELECT v FROM dbo.cnt WHERE id=1" "$T"
run "MERGE into CTE" "WITH c AS (SELECT id,v,grp FROM dbo.m WHERE grp=1) MERGE c USING (VALUES(1)) s(id) ON c.id=s.id WHEN MATCHED THEN UPDATE SET v=c.v+1 WHEN NOT MATCHED THEN INSERT(id,v,grp) VALUES(s.id,1,1);" \
  "IF OBJECT_ID('dbo.m') IS NOT NULL DROP TABLE dbo.m; CREATE TABLE dbo.m(id int, v int, grp int); CREATE INDEX mi ON dbo.m(id); INSERT dbo.m VALUES(1,0,1)" "SELECT COUNT(*), SUM(v) FROM dbo.m" "1 $T"
run "MERGE into a CTE with the name of its table" "WITH m AS (SELECT id,v,grp FROM dbo.m WHERE grp=1) MERGE m USING (VALUES(1)) s(id) ON m.id=s.id WHEN MATCHED THEN UPDATE SET v=m.v+1 WHEN NOT MATCHED THEN INSERT(id,v,grp) VALUES(s.id,1,1);" \
  "UPDATE dbo.m SET v=0" "SELECT COUNT(*), SUM(v) FROM dbo.m" "1 $T"
run "MERGE TOP (1)" "MERGE TOP (1) dbo.p AS t USING (VALUES(1)) s(id) ON t.id=s.id WHEN MATCHED THEN UPDATE SET v=t.v+1;" \
  "IF OBJECT_ID('dbo.p') IS NOT NULL DROP TABLE dbo.p; CREATE TABLE dbo.p(id int PRIMARY KEY, v int); INSERT dbo.p VALUES(1,0)" "SELECT v FROM dbo.p" "$T"
run "MERGE HOLDLOCK upsert" "MERGE dbo.h WITH (HOLDLOCK) AS t USING (VALUES(@i%5)) s(id) ON t.id=s.id WHEN MATCHED THEN UPDATE SET v=t.v+1 WHEN NOT MATCHED THEN INSERT VALUES(s.id,1);" \
  "IF OBJECT_ID('dbo.h') IS NOT NULL DROP TABLE dbo.h; CREATE TABLE dbo.h(id int PRIMARY KEY, v int)" "SELECT COUNT(*), SUM(v) FROM dbo.h" "5 $T"
# queues: the same job must never go to two workers. Result: jobs done, jobs taken twice, rows handed out, distinct rows handed out
run "queue UPDATE TOP (1)" "DELETE @t; WITH c AS (SELECT TOP (1) * FROM dbo.q1 WHERE done=0 ORDER BY id) UPDATE c SET done=1, t=t+1 OUTPUT inserted.id INTO @t; INSERT dbo.taken_q1 SELECT id,@w FROM @t;" \
  "$(QSETUP q1 $J)" "$(QCHECK q1)" "$J 0 $J $J"
run "queue UPDATE TOP (5)" "DELETE @t; WITH c AS (SELECT TOP (5) * FROM dbo.q2 WHERE done=0 ORDER BY id) UPDATE c SET done=1, t=t+1 OUTPUT inserted.id INTO @t; INSERT dbo.taken_q2 SELECT id,@w FROM @t;" \
  "$(QSETUP q2 $J)" "$(QCHECK q2)" "$J 0 $J $J"
run "queue DELETE TOP (1) of a CTE" "DELETE @t; WITH c AS (SELECT TOP (1) * FROM dbo.q3 ORDER BY id) DELETE c OUTPUT deleted.id INTO @t; INSERT dbo.taken_q3 SELECT id,@w FROM @t;" \
  "$(QSETUP q3 $J)" "SELECT (SELECT COUNT(*) FROM dbo.q3), 0, (SELECT COUNT(*) FROM dbo.taken_q3), (SELECT COUNT(DISTINCT id) FROM dbo.taken_q3)" "0 0 $J $J"
run "queue DELETE TOP (5) of a CTE" "DELETE @t; WITH c AS (SELECT TOP (5) * FROM dbo.q4 ORDER BY id) DELETE c OUTPUT deleted.id INTO @t; INSERT dbo.taken_q4 SELECT id,@w FROM @t;" \
  "$(QSETUP q4 $J)" "SELECT (SELECT COUNT(*) FROM dbo.q4), 0, (SELECT COUNT(*) FROM dbo.taken_q4), (SELECT COUNT(DISTINCT id) FROM dbo.taken_q4)" "0 0 $J $J"
run "queue with ROWLOCK, UPDLOCK, READPAST" "DELETE @t; WITH c AS (SELECT TOP (1) * FROM dbo.q5 WITH (ROWLOCK, UPDLOCK, READPAST) WHERE done=0 ORDER BY id) UPDATE c SET done=1, t=t+1 OUTPUT inserted.id INTO @t; INSERT dbo.taken_q5 SELECT id,@w FROM @t;" \
  "$(QSETUP q5 $J)" "$(QCHECK q5)" "$J 0 $J $J"
run "queue in an explicit transaction" "DELETE @t; BEGIN TRAN; WITH c AS (SELECT TOP (1) * FROM dbo.q6 WHERE done=0 ORDER BY id) UPDATE c SET done=1, t=t+1 OUTPUT inserted.id INTO @t; INSERT dbo.taken_q6 SELECT id,@w FROM @t; COMMIT;" \
  "$(QSETUP q6 $J)" "$(QCHECK q6)" "$J 0 $J $J"
run "queue MERGE TOP (1) into a CTE" "DELETE @t; WITH c AS (SELECT TOP (1) * FROM dbo.q7 WHERE done=0 ORDER BY id) MERGE c USING (VALUES(1)) s(x) ON 1=1 WHEN MATCHED THEN UPDATE SET done=1, t=c.t+1 OUTPUT inserted.id INTO @t; INSERT dbo.taken_q7 SELECT id,@w FROM @t;" \
  "$(QSETUP q7 $J)" "$(QCHECK q7)" "$J 0 $J $J"
done
$S -Q "DROP DATABASE IF EXISTS mstress" >/dev/null 2>&1
echo "failed cases: $FAILED"
exit $FAILED
