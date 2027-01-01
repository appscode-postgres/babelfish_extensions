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
# two CREATE DATABASE at a time can refuse one another: try again, and do not run without the database
for i in 1 2 3 4 5 6 7 8 9 10; do
  out=$($S -Q "CREATE DATABASE mstress" 2>&1); [ "$($S -d mstress -Q "SET NOCOUNT ON; SELECT 1" 2>&1 | grep -v '^$')" = 1 ] && break
  [ $i = 10 ] && { echo "FAIL setup: $out"; exit 1; }; sleep 1
done; S="$S -d mstress"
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
run "OUTPUT deleted is the row before" "DELETE @t; WITH c AS (SELECT id,v FROM dbo.cnt WHERE grp=1 AND id=2) UPDATE c SET v=v+1 OUTPUT inserted.v-deleted.v INTO @t; UPDATE t SET v=t.v+1 OUTPUT inserted.v-deleted.v INTO @t FROM dbo.cnt t JOIN (VALUES(2)) s(x) ON s.x=t.id; INSERT dbo.diffs SELECT id FROM @t;" \
  "UPDATE dbo.cnt SET v=0; DROP TABLE IF EXISTS dbo.diffs; CREATE TABLE dbo.diffs(d int)" "SELECT (SELECT v FROM dbo.cnt WHERE id=2), (SELECT COUNT(*) FROM dbo.diffs WHERE d=1)" "$((2*T)) $((2*T))"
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
# a column called brand, a string literal with "rand" in it: no function call, the protection stays on (a text search for "rand" switched it off)
QSETUPB() { echo "IF OBJECT_ID('dbo.$1') IS NOT NULL DROP TABLE dbo.$1; CREATE TABLE dbo.$1(id int IDENTITY PRIMARY KEY, done int DEFAULT 0, t int DEFAULT 0, brand varchar(20) DEFAULT 'operand', random int DEFAULT 0); IF OBJECT_ID('dbo.taken_$1') IS NOT NULL DROP TABLE dbo.taken_$1; CREATE TABLE dbo.taken_$1(id int, w int); DECLARE @i int=0; WHILE @i<$2 BEGIN INSERT dbo.$1 DEFAULT VALUES; SET @i+=1 END"; }
run "queue with a column called brand" "DELETE @t; WITH c AS (SELECT TOP (1) * FROM dbo.q8 WHERE done=0 AND brand<>'rand' AND random>=0 ORDER BY id) UPDATE c SET done=1, t=t+1 OUTPUT inserted.id INTO @t; INSERT dbo.taken_q8 SELECT id,@w FROM @t;" \
  "$(QSETUPB q8 $J)" "$(QCHECK q8)" "$J 0 $J $J"
# TOP without ORDER BY: the set is the rows a scan meets first
run "queue UPDATE TOP (1) without ORDER BY" "DELETE @t; WITH c AS (SELECT TOP (1) * FROM dbo.q9 WHERE done=0) UPDATE c SET done=1, t=t+1 OUTPUT inserted.id INTO @t; INSERT dbo.taken_q9 SELECT id,@w FROM @t;" \
  "$(QSETUP q9 $J)" "$(QCHECK q9)" "$J 0 $J $J"
run "queue DELETE TOP (5) without ORDER BY" "DELETE @t; WITH c AS (SELECT TOP (5) * FROM dbo.q10) DELETE c OUTPUT deleted.id INTO @t; INSERT dbo.taken_q10 SELECT id,@w FROM @t;" \
  "$(QSETUP q10 $J)" "SELECT (SELECT COUNT(*) FROM dbo.q10), 0, (SELECT COUNT(*) FROM dbo.taken_q10), (SELECT COUNT(DISTINCT id) FROM dbo.taken_q10)" "0 0 $J $J"

# the set is chosen once, by a function that gives another row each time as well
run "queue TOP (1) ORDER BY NEWID()" "DELETE @t; WITH c AS (SELECT TOP (1) * FROM dbo.q11 WHERE done=0 ORDER BY NEWID()) UPDATE c SET done=1, t=t+1 OUTPUT inserted.id INTO @t; INSERT dbo.taken_q11 SELECT id,@w FROM @t;" \
  "$(QSETUP q11 $J)" "$(QCHECK q11)" "$J 0 $J $J"
# a T-SQL function in the CTE runs statements of its own while the rows are chosen and locked
run "queue with a function in the CTE" "DELETE @t; WITH c AS (SELECT TOP (1) * FROM dbo.q12 WHERE dbo.f_open(done)=1 ORDER BY id) UPDATE c SET done=1, t=t+1 OUTPUT inserted.id INTO @t; INSERT dbo.taken_q12 SELECT id,@w FROM @t;" \
  "DROP FUNCTION IF EXISTS dbo.f_open; EXEC('CREATE FUNCTION dbo.f_open(@d int) RETURNS int AS BEGIN DECLARE @r int; SELECT @r=COUNT(*) FROM dbo.one WHERE @d=0; RETURN @r END'); $(QSETUP q12 $J); IF OBJECT_ID('dbo.one') IS NULL BEGIN CREATE TABLE dbo.one(x int); INSERT dbo.one VALUES(1) END" "$(QCHECK q12)" "$J 0 $J $J"
# the CTE is evaluated again by the statement: OFFSET, TOP PERCENT, a join
run "queue with OFFSET 0 FETCH NEXT 2" "DELETE @t; WITH c AS (SELECT * FROM dbo.q13 WHERE done=0 ORDER BY id OFFSET 0 ROWS FETCH NEXT 2 ROWS ONLY) UPDATE c SET done=1, t=t+1 OUTPUT inserted.id INTO @t; INSERT dbo.taken_q13 SELECT id,@w FROM @t;" \
  "$(QSETUP q13 $J)" "$(QCHECK q13)" "$J 0 $J $J"
run "queue TOP (10) PERCENT" "DELETE @t; WITH c AS (SELECT TOP (10) PERCENT * FROM dbo.q14 WHERE done=0 ORDER BY id) UPDATE c SET done=1, t=t+1 OUTPUT inserted.id INTO @t; INSERT dbo.taken_q14 SELECT id,@w FROM @t;" \
  "$(QSETUP q14 $J)" "$(QCHECK q14)" "$J 0 $J $J"
run "queue TOP (2) with a join" "DELETE @t; WITH c AS (SELECT TOP (2) a.id, a.done, a.t FROM dbo.q15 a JOIN dbo.q15 b ON b.id=a.id WHERE a.done=0 ORDER BY a.id) UPDATE c SET done=1, t=t+1 OUTPUT inserted.id INTO @t; INSERT dbo.taken_q15 SELECT id,@w FROM @t;" \
  "$(QSETUP q15 $J)" "$(QCHECK q15)" "$J 0 $J $J"

# a table that is bigger than a quarter of shared_buffers: a scan of it starts where another scan is. Batches of 1000 from 3 sessions: all rows go, none twice
big() {
  local rows=${BIGROWS:-150000} w t0 t1 got
  q "IF OBJECT_ID('dbo.big') IS NOT NULL DROP TABLE dbo.big; CREATE TABLE dbo.big(id int NOT NULL, ts datetime, brand int, pad char(400)); INSERT dbo.big SELECT TOP ($rows) ROW_NUMBER() OVER (ORDER BY (SELECT 1)), '2020-01-01', 0, 'x' FROM (SELECT TOP (1000) 1 x FROM sys.all_columns) a CROSS JOIN (SELECT TOP (1000) 1 x FROM sys.all_columns) b; IF OBJECT_ID('dbo.gone') IS NOT NULL DROP TABLE dbo.gone; CREATE TABLE dbo.gone(w int, n int)" >/dev/null
  t0=$(date +%s.%N)
  for w in 1 2 3; do
    $S -t 300 -Q "SET NOCOUNT ON; DECLARE @n int=0, @r int=1; SET LOCK_TIMEOUT 60000; WHILE @r>0 BEGIN; WITH c AS (SELECT TOP (1000) * FROM dbo.big WHERE ts<'2021-01-01') DELETE c; SET @r=@@ROWCOUNT; SET @n+=@r END; INSERT dbo.gone VALUES($w,@n)" 2>&1 | grep -v '^$' | head -2 &
  done > /dev/null; wait
  t1=$(date +%s.%N)
  got=$(q "SELECT (SELECT COUNT(*) FROM dbo.big), (SELECT SUM(n) FROM dbo.gone)" | tr '|' ' ')
  if [ "$got" = "0 $rows" ]; then echo "PASS big table, batches of TOP (1000) from 3 sessions: $got ($(echo "$t1 - $t0" | bc) s)"; else echo "FAIL big table batches: got '$got' want '0 $rows'"; FAILED=$((FAILED+1)); fi
  # the usual "delete duplicates": ROW_NUMBER with ties, 3 sessions at once
  q "IF OBJECT_ID('dbo.dup') IS NOT NULL DROP TABLE dbo.dup; CREATE TABLE dbo.dup(id int, k int, pad char(300)); INSERT dbo.dup SELECT TOP ($rows) ROW_NUMBER() OVER (ORDER BY (SELECT 1)), 0, 'x' FROM (SELECT TOP (1000) 1 x FROM sys.all_columns) a CROSS JOIN (SELECT TOP (1000) 1 x FROM sys.all_columns) b; UPDATE dbo.dup SET k = id % 50000; IF OBJECT_ID('dbo.gone2') IS NOT NULL DROP TABLE dbo.gone2; CREATE TABLE dbo.gone2(n int)" >/dev/null
  for w in 1 2 3; do
    $S -t 300 -Q "SET NOCOUNT ON; WITH c AS (SELECT k, ROW_NUMBER() OVER (PARTITION BY k ORDER BY (SELECT NULL)) rn FROM dbo.dup) DELETE FROM c WHERE rn > 1; INSERT dbo.gone2 VALUES(@@ROWCOUNT)" 2>&1 | grep -v '^$' | head -2 &
  done > /dev/null; wait
  got=$(q "SELECT (SELECT COUNT(*) FROM dbo.dup), (SELECT COUNT(DISTINCT k) FROM dbo.dup), (SELECT SUM(n) FROM dbo.gone2)" | tr '|' ' ')
  if [ "$got" = "50000 50000 $((rows-50000))" ]; then echo "PASS delete duplicates (ROW_NUMBER with ties) from 3 sessions: $got"; else echo "FAIL delete duplicates: got '$got' want '50000 50000 $((rows-50000))'"; FAILED=$((FAILED+1)); fi
}
big
done
$S -Q "DROP DATABASE IF EXISTS mstress" >/dev/null 2>&1
echo "failed cases: $FAILED"
exit $FAILED
