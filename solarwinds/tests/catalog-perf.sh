#!/usr/bin/env bash
# Times the catalog views installers and ORMs query thousands of times
# (sys.indexes, sys.index_columns, sys.stats, sys.partitions, sys.columns,
# sp_statistics, INFORMATION_SCHEMA.COLUMNS) on a database with 1200 tables and
# 3600 indexes. Run it against two images and compare the lines: none may be
# slower than the base by more than noise.
#
#   catalog-perf.sh HOST PASSWORD [ITERATIONS]   (SQLCMD=path/to/sqlcmd)
#
# The first run on a server creates database cat1 (it is kept for the next run).
set -u
HOST=$1; PW=$2; N=${3:-20}; SQLCMD=${SQLCMD:-sqlcmd}
S="$SQLCMD -S $HOST,1433 -U babelfish_admin -P $PW -C -h -1 -W -s |"
if [ "$($S -Q "SET NOCOUNT ON; SELECT COUNT(*) FROM sys.databases WHERE name = 'cat1'" | tr -d ' ')" = "0" ]; then
  $S -Q "CREATE DATABASE cat1" >/dev/null
  for p in 1 2 3; do
    $S -d cat1 -t 120 -Q "SET NOCOUNT ON; DECLARE @i int=0, @q nvarchar(900); WHILE @i<400 BEGIN SET @i+=1; SET @q=CONCAT('CREATE TABLE dbo.T$p','_',@i,'(Id int NOT NULL CONSTRAINT PK_T$p','_',@i,' PRIMARY KEY, A int DEFAULT 1, B varchar(20), C datetime); CREATE INDEX IX_A ON dbo.T$p','_',@i,'(A); CREATE INDEX IX_B ON dbo.T$p','_',@i,'(B,C)'); EXEC(@q) END" >/dev/null &
  done
  wait
fi
S="$S -d cat1"
t() { local a; a=$(date +%s%N); $S -Q "SET NOCOUNT ON; DECLARE @i int=0, @n int; WHILE @i<$N BEGIN SET @i+=1; $2 END" >/dev/null 2>&1; printf '%-28s %6s ms/iter\n' "$1" $(( ($(date +%s%N)-a)/1000000/N )); }
t "indexes all" "SELECT @n=COUNT(*) FROM sys.indexes;"
t "indexes one" "SELECT @n=COUNT(*) FROM sys.indexes WHERE object_id=OBJECT_ID('dbo.T1_5');"
t "indexes name+obj" "SELECT @n=COUNT(*) FROM sys.indexes WHERE name='IX_A' AND object_id=OBJECT_ID('dbo.T1_5');"
t "indexes join index_columns" "SELECT @n=COUNT(*) FROM sys.indexes i JOIN sys.index_columns c ON c.object_id=i.object_id AND c.index_id=i.index_id JOIN sys.tables t ON t.object_id=i.object_id;"
t "index_columns one" "SELECT @n=COUNT(*) FROM sys.index_columns WHERE object_id=OBJECT_ID('dbo.T1_5');"
t "stats one" "SELECT @n=COUNT(*) FROM sys.stats WHERE object_id=OBJECT_ID('dbo.T1_5');"
t "partitions all" "SELECT @n=COUNT(*) FROM sys.partitions;"
t "partitions one" "SELECT @n=COUNT(*) FROM sys.partitions WHERE object_id=OBJECT_ID('dbo.T1_5');"
t "sp_statistics" "EXEC sp_statistics 'T1_5';"
t "columns one" "SELECT @n=COUNT(*) FROM sys.columns WHERE object_id=OBJECT_ID('dbo.T1_5');"
t "columns all" "SELECT @n=COUNT(*) FROM sys.columns;"
t "INFORMATION_SCHEMA.COLUMNS" "SELECT @n=COUNT(*) FROM INFORMATION_SCHEMA.COLUMNS;"
