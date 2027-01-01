#!/usr/bin/env bash
# Times the catalog views installers and ORMs query thousands of times
# (sys.indexes, sys.index_columns, sys.stats, sys.partitions, sys.columns,
# sp_statistics, INFORMATION_SCHEMA.COLUMNS, and the two queries that xorm
# (Gitea) runs for each table at every start) on a database with 1200 tables and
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
t "xorm columns" "SELECT @n=COUNT(q.n) FROM (SELECT a.name n, b.name ctype, a.max_length, a.precision, a.scale, a.is_nullable, c.text, ISNULL(p.is_primary_key, 0) pk, a.is_identity, a.collation_name, CAST(ep.value AS nvarchar(max)) comment FROM sys.columns a LEFT JOIN sys.types b ON a.user_type_id=b.user_type_id LEFT JOIN sys.extended_properties ep ON ep.class=1 AND ep.major_id=a.object_id AND ep.minor_id=a.column_id AND ep.name='MS_Description' LEFT JOIN sys.syscomments c ON a.default_object_id=c.id LEFT JOIN (SELECT i.object_id, ic.column_id, i.is_primary_key FROM sys.indexes i LEFT JOIN sys.index_columns ic ON ic.object_id=i.object_id AND ic.index_id=i.index_id WHERE i.is_primary_key=1) p ON p.object_id=a.object_id AND p.column_id=a.column_id WHERE a.object_id=OBJECT_ID('dbo.T1_5')) q;"
t "xorm indexes" "SELECT @n=COUNT(c.name) FROM sys.indexes i JOIN sys.index_columns ic ON i.object_id=ic.object_id AND i.index_id=ic.index_id JOIN sys.columns c ON i.object_id=c.object_id AND ic.column_id=c.column_id WHERE i.type_desc='NONCLUSTERED' AND OBJECT_NAME(i.object_id)='T1_5';"
t "partitions rows, all" "SELECT @n=SUM(rows) FROM sys.partitions;"
t "partitions rows, one" "SELECT @n=SUM(rows) FROM sys.partitions WHERE object_id=OBJECT_ID('dbo.T1_5');"
t "sysindexes rowcnt, all" "SELECT @n=SUM(rowcnt) FROM sys.sysindexes;"
t "partition_stats, one" "SELECT @n=SUM(row_count+used_page_count) FROM sys.dm_db_partition_stats WHERE object_id=OBJECT_ID('dbo.T1_5');"
t "partition_stats rows, all" "SELECT @n=SUM(row_count) FROM sys.dm_db_partition_stats;"
t "partition_stats all columns" "SELECT @n=COUNT(*) FROM (SELECT DISTINCT * FROM sys.dm_db_partition_stats) q;"
t "sizes of all tables" "SELECT @n=COUNT(q.k) FROM (SELECT o.name, SUM(s.reserved_page_count)*8 k, SUM(CASE WHEN s.index_id<2 THEN s.row_count END) r FROM sys.objects o JOIN sys.dm_db_partition_stats s ON s.object_id=o.object_id GROUP BY o.name) q;"
