# @@probe sec.login_connect_db_owner | documented | config wizard flow: create login, make it owner of a new database, connect AS that login, create and read objects
q "IF EXISTS (SELECT 1 FROM sys.server_principals WHERE name='swp_app') DROP LOGIN swp_app" >/dev/null
o=$(q "CREATE LOGIN swp_app WITH PASSWORD='Swp-app-Passw0rd!1'; CREATE DATABASE swp_appdb COLLATE SQL_Latin1_General_CP1_CI_AS; ALTER AUTHORIZATION ON DATABASE::swp_appdb TO swp_app;") || { emit FAIL "$(err1 "$o")"; q "DROP DATABASE IF EXISTS swp_appdb; DROP LOGIN swp_app" >/dev/null; return 0; }
o=$(QDB=swp_appdb qa swp_app 'Swp-app-Passw0rd!1' "CREATE TABLE T (id int PRIMARY KEY, v varchar(10)); INSERT INTO T VALUES (1,'a'); SELECT USER_NAME() + '|' + SCHEMA_NAME() + '|' + CAST(IS_MEMBER('db_owner') AS varchar(2)) + '|' + CAST((SELECT COUNT(*) FROM T) AS varchar(3))")
if [ "$(last "$o")" = "dbo|dbo|1|1" ]; then emit PASS; else emit FAIL "connect/create as new login: ${o//$'\n'/ }"; fi
q "DROP DATABASE swp_appdb; DROP LOGIN swp_app" >/dev/null
# @@probe sec.login_wrong_password | documented | wrong password is rejected with a "Login failed for user" error (clients branch on Msg 18456)
o=$(qa babelfish_admin 'definitely-wrong' "SELECT 1")
if grep -qi "login failed" <<<"$o"; then emit PASS "rejected (the error number is checked by the .NET probe net.login_failed_number)"; else emit FAIL "unexpected: ${o//$'\n'/ }"; fi
# @@probe sec.limited_login_no_access | assumed | a login with a user but no grants cannot read another user's table (permission enforced over TDS)
q "DROP USER IF EXISTS swp_lowu; IF EXISTS (SELECT 1 FROM sys.server_principals WHERE name='swp_low') DROP LOGIN swp_low" >/dev/null
o=$(q "CREATE LOGIN swp_low WITH PASSWORD='Swp-low-Passw0rd!1'; CREATE USER swp_lowu FOR LOGIN swp_low; CREATE TABLE dbo.Secret (a int); INSERT INTO dbo.Secret VALUES (1);") || { emit FAIL "setup: $(err1 "$o")"; q "DROP LOGIN swp_low" >/dev/null; return 0; }
o=$(qa swp_low 'Swp-low-Passw0rd!1' "SELECT COUNT(*) FROM dbo.Secret")
if grep -qi "permission" <<<"$o"; then emit PASS; else emit FAIL "no permission error, got: ${o//$'\n'/ }"; fi
q "DROP USER swp_lowu; DROP LOGIN swp_low" >/dev/null
# @@probe tds.encrypted_login | documented | sqlcmd -N (Encrypt=true, trust cert) connects and sys.dm_exec_connections.encrypt_option = TRUE
o=$("$SQLCMD" -S "$BF_HOST,$BF_PORT" -U "$BF_USER" -P "$BF_PASSWORD" -N -C -b -h -1 -W -d "$DB" -Q "SET NOCOUNT ON; SELECT CAST(encrypt_option AS varchar(10)) FROM sys.dm_exec_connections WHERE session_id = @@SPID" 2>&1)
if [ "$(last "$o")" = TRUE ]; then emit PASS; else emit FAIL "${o//$'\n'/ }"; fi
# @@probe iso.read_committed_nonrepeatable | assumed | default READ COMMITTED: a second read inside a transaction sees a concurrent commit (non-repeatable read)
q "CREATE TABLE dbo.I (id int PRIMARY KEY, v int); INSERT INTO dbo.I VALUES (1, 1);" >/dev/null
hold "BEGIN TRAN; SELECT v FROM dbo.I WHERE id = 1;" 3 "SELECT v FROM dbo.I WHERE id = 1; COMMIT;" "$PW/a.out"; sleep 1
q "UPDATE dbo.I SET v = 2 WHERE id = 1" >/dev/null; wait
r=$(grep -E '^[0-9]+$' "$PW/a.out" | tr '\n' ',')
if [ "$r" = "1,2," ]; then emit PASS; else emit FAIL "reads=$r (expected 1,2,) $(err1 "$(cat "$PW/a.out")")"; fi
# @@probe iso.rcsi_reader_not_blocked | assumed | a reader is not blocked by an uncommitted writer and sees the old row (READ_COMMITTED_SNAPSHOT behavior; SQL Server without RCSI blocks)
q "CREATE TABLE dbo.R (id int PRIMARY KEY, v int); INSERT INTO dbo.R VALUES (1, 1);" >/dev/null
hold "BEGIN TRAN; UPDATE dbo.R SET v = 2 WHERE id = 1;" 3 "ROLLBACK" "$PW/a.out"; sleep 1
t0=$(date +%s%N); o=$(q "SET LOCK_TIMEOUT 2000; SELECT v FROM dbo.R WHERE id = 1"); t1=$(date +%s%N); wait
ms=$(( (t1-t0)/1000000 ))
if [ "$(last "$o")" = 1 ] && [ $ms -lt 1500 ]; then emit PASS "read old row in ${ms} ms"; else emit FAIL "blocked or wrong value (${ms} ms): ${o//$'\n'/ }"; fi
# @@probe iso.snapshot_isolation | documented | SET TRANSACTION ISOLATION LEVEL SNAPSHOT: second read keeps the old value after a concurrent commit
q "CREATE TABLE dbo.S (id int PRIMARY KEY, v int); INSERT INTO dbo.S VALUES (1, 1);" >/dev/null
hold "SET TRANSACTION ISOLATION LEVEL SNAPSHOT; BEGIN TRAN; SELECT v FROM dbo.S WHERE id = 1;" 3 "SELECT v FROM dbo.S WHERE id = 1; COMMIT;" "$PW/a.out"; sleep 1
q "UPDATE dbo.S SET v = 2 WHERE id = 1" >/dev/null; wait
r=$(grep -E '^[0-9]+$' "$PW/a.out" | tr '\n' ',')
if [ "$r" = "1,1," ]; then emit PASS; elif grep -q '^Msg' "$PW/a.out"; then emit FAIL "$(err1 "$(cat "$PW/a.out")")"; else emit FAIL "reads=$r (expected 1,1,)"; fi
# @@probe iso.repeatable_read_blocks_writer | assumed | REPEATABLE READ holds read locks: a concurrent UPDATE of a row already read must wait (SQL Server); PG snapshot semantics let it through
q "CREATE TABLE dbo.RR (id int PRIMARY KEY, v int); INSERT INTO dbo.RR VALUES (1, 1);" >/dev/null
hold "SET TRANSACTION ISOLATION LEVEL REPEATABLE READ; BEGIN TRAN; SELECT v FROM dbo.RR WHERE id = 1;" 3 "COMMIT" "$PW/a.out"; sleep 1
o=$(q "SET LOCK_TIMEOUT 1000; UPDATE dbo.RR SET v = 2 WHERE id = 1"); wait
if [ "$(errnum "$o")" = 1222 ]; then emit PASS "writer blocked"; elif grep -q '^Msg' <<<"$o"; then emit FAIL "$(err1 "$o")"; else emit IGNORED "UPDATE was not blocked by a REPEATABLE READ reader"; fi
# @@probe hint.nolock_dirty_read | documented | WITH (NOLOCK) returns uncommitted data (SQL Server dirty read); hint accepted but ignored shows committed data
q "CREATE TABLE dbo.N (id int PRIMARY KEY, v int); INSERT INTO dbo.N VALUES (1, 1);" >/dev/null
hold "BEGIN TRAN; UPDATE dbo.N SET v = 2 WHERE id = 1;" 3 "ROLLBACK" "$PW/a.out"; sleep 1
o=$(q "SELECT v FROM dbo.N WITH (NOLOCK) WHERE id = 1"); wait
v=$(last "$o")
if [ "$v" = 2 ]; then emit PASS; elif [ "$v" = 1 ]; then emit IGNORED "NOLOCK accepted; returned the committed value 1 (no dirty read), never blocks"; else emit FAIL "${o//$'\n'/ }"; fi
# @@probe hint.updlock_blocks | documented | SELECT ... WITH (UPDLOCK) holds an update lock: a second UPDLOCK reader on the same row must wait (lock timeout 1222)
q "CREATE TABLE dbo.U (id int PRIMARY KEY, v int); INSERT INTO dbo.U VALUES (1, 1);" >/dev/null
hold "BEGIN TRAN; SELECT v FROM dbo.U WITH (UPDLOCK) WHERE id = 1;" 3 "COMMIT" "$PW/a.out"; sleep 1
o=$(q "SET LOCK_TIMEOUT 1000; SELECT v FROM dbo.U WITH (UPDLOCK) WHERE id = 1"); wait
if [ "$(errnum "$o")" = 1222 ]; then emit PASS "second UPDLOCK timed out"; elif grep -q '^Msg' <<<"$o"; then emit FAIL "$(err1 "$o")"; else emit IGNORED "second UPDLOCK was not blocked (hint has no locking effect)"; fi
# @@probe hint.readpast | documented | WITH (READPAST) skips rows locked by another transaction instead of waiting
q "CREATE TABLE dbo.Q (id int PRIMARY KEY, v int); INSERT INTO dbo.Q VALUES (1, 0), (2, 0), (3, 0);" >/dev/null
hold "BEGIN TRAN; UPDATE dbo.Q SET v = 1 WHERE id = 1;" 3 "COMMIT" "$PW/a.out"; sleep 1
o=$(q "SET LOCK_TIMEOUT 1000; SELECT COUNT(*) FROM dbo.Q WITH (READPAST)"); wait
v=$(last "$o")
if [ "$v" = 2 ]; then emit PASS; elif [ "$v" = 3 ]; then emit IGNORED "READPAST accepted; returned all 3 rows including the locked one"; else emit FAIL "${o//$'\n'/ }"; fi
# @@probe hint.readpast_queue | assumed | work-queue pattern: UPDATE TOP (1) t WITH (UPDLOCK, READPAST, ROWLOCK) ... OUTPUT claims distinct rows for two concurrent workers
q "CREATE TABLE dbo.W (id int PRIMARY KEY, st int DEFAULT 0); INSERT INTO dbo.W (id) VALUES (1), (2);" >/dev/null
claim="BEGIN TRAN; UPDATE TOP (1) dbo.W WITH (UPDLOCK, READPAST, ROWLOCK) SET st = 1 OUTPUT inserted.id WHERE st = 0;"
hold "$claim" 3 "COMMIT" "$PW/a.out"; sleep 1; hold "$claim" 1 "COMMIT" "$PW/b.out"; wait
a=$(grep -E '^[0-9]+$' "$PW/a.out" | head -1); b=$(grep -E '^[0-9]+$' "$PW/b.out" | head -1)
if [ -n "$a" ] && [ -n "$b" ] && [ "$a" != "$b" ]; then emit PASS "workers claimed $a and $b"; elif grep -q '^Msg' "$PW/a.out" "$PW/b.out"; then emit FAIL "$(err1 "$(cat "$PW/a.out" "$PW/b.out")")"; else emit FAIL "workers claimed '$a' and '$b'"; fi
# @@probe hint.holdlock_blocks_writer | assumed | SELECT WITH (HOLDLOCK) inside a transaction blocks a concurrent UPDATE of the same row
q "CREATE TABLE dbo.H (id int PRIMARY KEY, v int); INSERT INTO dbo.H VALUES (1, 1);" >/dev/null
hold "BEGIN TRAN; SELECT v FROM dbo.H WITH (HOLDLOCK) WHERE id = 1;" 3 "COMMIT" "$PW/a.out"; sleep 1
o=$(q "SET LOCK_TIMEOUT 1000; UPDATE dbo.H SET v = 2 WHERE id = 1"); wait
if [ "$(errnum "$o")" = 1222 ]; then emit PASS "writer blocked"; elif grep -q '^Msg' <<<"$o"; then emit FAIL "$(err1 "$o")"; else emit IGNORED "UPDATE not blocked by HOLDLOCK reader"; fi
# @@probe hint.tablockx_blocks_reader | assumed | WITH (TABLOCKX) in a transaction blocks readers of the table
q "CREATE TABLE dbo.X (id int PRIMARY KEY, v int); INSERT INTO dbo.X VALUES (1, 1);" >/dev/null
hold "BEGIN TRAN; SELECT v FROM dbo.X WITH (TABLOCKX);" 3 "COMMIT" "$PW/a.out"; sleep 1
o=$(q "SET LOCK_TIMEOUT 1000; SELECT v FROM dbo.X"); wait
if [ "$(errnum "$o")" = 1222 ]; then emit PASS "reader blocked"; elif grep -q '^Msg' <<<"$o"; then emit FAIL "$(err1 "$o")"; else emit IGNORED "reader not blocked by TABLOCKX"; fi
# @@probe lock.writer_blocks_writer | documented | second UPDATE of an uncommitted row waits, and SET LOCK_TIMEOUT yields Msg 1222 (SqlException.Number 1222)
q "CREATE TABLE dbo.L (id int PRIMARY KEY, v int); INSERT INTO dbo.L VALUES (1, 1);" >/dev/null
hold "BEGIN TRAN; UPDATE dbo.L SET v = 2 WHERE id = 1;" 3 "ROLLBACK" "$PW/a.out"; sleep 1
o=$(q "SET LOCK_TIMEOUT 1000; UPDATE dbo.L SET v = 3 WHERE id = 1"); wait
n=$(errnum "$o")
if [ "$n" = 1222 ]; then emit PASS; elif [ -n "$n" ]; then emit FAIL "waited and timed out, but the error is Msg $n instead of 1222 (SqlException.Number): $(err1 "$o")"; else emit FAIL "not blocked: ${o//$'\n'/ }"; fi
# @@probe lock.lock_timeout_setting | assumed | SET LOCK_TIMEOUT n is honored by @@LOCK_TIMEOUT and ends a wait after about n ms
q "CREATE TABLE dbo.LT (id int PRIMARY KEY, v int); INSERT INTO dbo.LT VALUES (1, 1);" >/dev/null
hold "BEGIN TRAN; UPDATE dbo.LT SET v = 2 WHERE id = 1;" 4 "ROLLBACK" "$PW/a.out"; sleep 1
t0=$(date +%s%N); o=$(q "SET LOCK_TIMEOUT 1500; UPDATE dbo.LT SET v = 3 WHERE id = 1"); t1=$(date +%s%N); wait
ms=$(( (t1-t0)/1000000 ))
if grep -qi "lock timeout\|Msg 1222" <<<"$o" && [ $ms -ge 1200 ] && [ $ms -le 2600 ]; then emit PASS "timed out after ${ms} ms"; else emit FAIL "after ${ms} ms: ${o//$'\n'/ }"; fi
# @@probe lock.deadlock_victim_1205 | assumed | two sessions updating rows in opposite order: one is chosen as victim with Msg 1205
q "CREATE TABLE dbo.D (id int PRIMARY KEY, v int); INSERT INTO dbo.D VALUES (1, 0), (2, 0);" >/dev/null
hold "BEGIN TRAN; UPDATE dbo.D SET v = 1 WHERE id = 1;" 2 "BEGIN TRY UPDATE dbo.D SET v = 1 WHERE id = 2; COMMIT; SELECT 'ok'; END TRY BEGIN CATCH SELECT 'err' + CAST(ERROR_NUMBER() AS varchar(10)); IF @@TRANCOUNT > 0 ROLLBACK; END CATCH" "$PW/a.out"
hold "BEGIN TRAN; UPDATE dbo.D SET v = 2 WHERE id = 2;" 2 "BEGIN TRY UPDATE dbo.D SET v = 2 WHERE id = 1; COMMIT; SELECT 'ok'; END TRY BEGIN CATCH SELECT 'err' + CAST(ERROR_NUMBER() AS varchar(10)); IF @@TRANCOUNT > 0 ROLLBACK; END CATCH" "$PW/b.out"; wait
r="$(cat "$PW/a.out" "$PW/b.out" | grep -E '^(ok|err)' | tr '\n' ' ')"
if grep -q err1205 <<<"$r"; then emit PASS "$r"; else emit FAIL "results: $r (expected one err1205) $(err1 "$(cat "$PW/a.out" "$PW/b.out")")"; fi
# @@probe conn.concurrent_create_database | assumed | four sessions run CREATE DATABASE at the same moment; all must succeed (catalog updates are serialized in SQL Server)
for i in 1 2 3 4; do ( q "CREATE DATABASE swp_cc$i COLLATE SQL_Latin1_General_CP1_CI_AS" > "$PW/cc$i.out" 2>&1 ) & done; wait
ok=0; msg=""; for i in 1 2 3 4; do if grep -q '^Msg' "$PW/cc$i.out"; then msg="$(err1 "$(cat "$PW/cc$i.out")")"; else ok=$((ok+1)); fi; done
for i in 1 2 3 4; do q "DROP DATABASE IF EXISTS swp_cc$i" >/dev/null; done
if [ $ok = 4 ]; then emit PASS; else emit FAIL "$ok of 4 succeeded: $msg"; fi
# @@probe conn.many_connections | assumed | 40 parallel connections (pool growth) each run a query within 20 s
one() { q "SELECT 1" | grep -c '^1$'; }
n=$(for i in $(seq 40); do ( one ) & done | awk '{s+=$1} END{print s+0}')
if [ "$n" = 40 ]; then emit PASS; else emit FAIL "$n of 40 connections completed"; fi
