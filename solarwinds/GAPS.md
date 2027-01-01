# Babelfish for SolarWinds Platform (Orion): feature gap report

## Status of the solarwinds-integration branch (2027-01-01)

The rest of this file describes the unmodified 6.1 build. This branch adds:

* columnstore syntax backed by row storage (`escape_hatch_index_columnstore`)
* `ALTER DATABASE ... SET` options (`escape_hatch_database_alter_options`) and
  `sp_configure` / `RECONFIGURE` (`escape_hatch_sp_configure`)
* T-SQL loops no longer grow per statement; client timeouts and cancels stop the statement
* nor do loops that catch errors with TRY/CATCH, call `sp_executesql`, `EXEC('...')` or the
  `sp_cursor*` procedures, or return a result set per iteration
* the image reports SQL Server 2022 and turns on the three escape hatches above

Probes: 174 of 354 passed before, 194 now. Of the 348 probes also run on SQL Server 2022
Developer, 150 passed there but not here before; 130 now.

Still open, most relevant first: a failed conversion such as `CONVERT(int, 'abc')` ends the
batch instead of reaching CATCH; three kinds of loop still grow slowly until the batch ends:
`sp_prepexec` with `sp_unprepare` on every iteration (about 1 kB per call), creating a temporary
table on every iteration, and DDL on every iteration (about 2 kB each, with or without
`sp_executesql`); concurrent `CREATE DATABASE`
fails with "tuple concurrently updated"; restoring a whole-database dump fails on the
unmodified build too; SQL CLR, MERGE, WAITFOR, UPDLOCK/READPAST and ordinary ALTER INDEX.

Measured on Babelfish 6.1.0 (engine `BABEL_6_1_STABLE__PG_18_4`, extensions `BABEL_6_1_STABLE`), multi-db mode, `server_collation_name=sql_latin1_general_cp1_ci_as`, built from `solarwinds/Dockerfile`. Client: go-sqlcmd 1.11.0 and Microsoft.Data.SqlClient 5.2.2 on .NET 8.

Nothing here was fixed in the engine. The real Orion schema was not available, so a probe is **documented** only when the SolarWinds 2026.4 documentation states the dependency (three databases, case-insensitive collation, SQL Server 2017 to 2025, SQL CLR procedures, columnstore recommended, Simple recovery, sysadmin-like wizard login, .NET SqlClient). Everything else is **assumed**: a feature an application of this kind plausibly uses. Do not read an assumed FAIL as "Orion breaks".

## Application compatibility notes (Gitea 29, Keycloak 26.8, nopCommerce, solarwinds-apps branch)

What the unmodified applications needed is fixed in the extensions; what is still different from SQL Server:

| Gap | Effect |
|---|---|
| `SERIALIZABLE` maps to PostgreSQL serializable (`isolation_level_serializable = pg_isolation` in entrypoint.sh) | No blocking on range locks. Conflicts fail with 40001, reported as error 1205 (severity 13), at the write or at COMMIT. SQL Server would wait, and only deadlock on a cycle. SSI can also abort transactions SQL Server would have serialized. Clients must retry (EF Core and SqlClient treat 1205 as transient). `REPEATABLE READ` is still rejected. |
| RESETCONSKIPTRAN (pooled connection reused inside a transaction) | Accepted, but only the session properties are reset, not SET options or temp tables. |
| `SqlBulkCopy` with `FIRE_TRIGGERS` | Option is ignored, triggers do not fire for the bulk rows (no message is sent to the client). |
| `SqlBulkCopy` into `#temp` tables | Fails: sp_tablecollations_100 cannot see Babelfish temp tables. |
| Bulk copy destination column whose name contains `]` | Syntax error in INSERT BULK. |
| `ALTER DATABASE ... COLLATE` | Only on a database without objects (as for Gitea); otherwise an error. sys.databases still shows the internal lowercase name, DATABASEPROPERTYEX and SERVERPROPERTY show the SQL Server spelling. |
| `ALTER TABLE ... ADD col ... DEFAULT x` (nullable column, no `WITH VALUES`) | Existing rows get the default, SQL Server leaves them NULL. `WITH VALUES` is accepted and is what PostgreSQL always does. |
| `sys.databases.physical_database_name`, `sys.stats` | physical_database_name is NULL. sys.stats lists only index statistics (no auto or user created statistics). |

## Totals

| Run | PASS | FAIL | IGNORED | total |
|---|---|---|---|---|
| strict (default escape hatches) | 174 | 167 | 13 | 354 |
| hatches set to ignore (`run.sh -H`) | 178 | 162 | 14 | 354 |

IGNORED means the server accepted the statement but the result shows it had no effect. It is not a pass. FAIL includes the exact server error.

Only these probes change status with all escape hatches set to ignore: `db.xdb_insert_select` FAIL to PASS, `db.alter_db_modify_name` PASS to FAIL, `sec.login_check_policy` FAIL to PASS, `sec.login_must_change` FAIL to PASS, `idx.nonclustered_columnstore` FAIL to IGNORED, `lang.select_into_identity` FAIL to PASS, `type.rowversion` FAIL to PASS. So the escape hatches do not close the big gaps.

Run-to-run noise: two probes (`db.xdb_insert_select`, `db.alter_db_modify_name`) differ between the strict and hatch runs because six parallel runners race on CREATE DATABASE (see the concurrent CREATE DATABASE gap). Treat any single FAIL whose error is "tuple concurrently updated" as that gap, not the probed feature; rerun with `-j1`.

## Likely install blockers, in order

| # | Gap | Evidence probe | Why it matters |
|---|---|---|---|
| 1 | @@VERSION, SERVERPROPERTY and SqlConnection.ServerVersion report SQL Server 2014 (12.0.2000.8) | `net.server_version_property` (FAIL) | Installer version gate: SolarWinds supports 2017+ (major 14). Fix is a constant plus every place that branches on version. |
| 2 | sp_configure (clr enabled, show advanced options) | `clr.sp_configure_enable` (FAIL) | Configuration wizard and CLR setup both call it. |
| 3 | CREATE ASSEMBLY, EXTERNAL NAME, CLR UDT and aggregate | `clr.create_assembly` (FAIL) | SolarWinds documents SQL CLR stored procedures. Babelfish has no CLR host; realistic fix is shipping those procedures as T-SQL or PL/pgSQL, not emulating the CLR. |
| 4 | ALTER DATABASE options (RECOVERY, READ_COMMITTED_SNAPSHOT, ALLOW_SNAPSHOT_ISOLATION, COMPATIBILITY_LEVEL, AUTO_*, PAGE_VERIFY, filegroups) | `db.recovery_simple` (FAIL) | Every one is rejected with no escape hatch. Simple recovery model is documented, and RCSI is a typical installer step. Making them accepted no-ops is small. |
| 5 | Columnstore indexes | `idx.clustered_columnstore` (FAIL) | Documented as recommended. With the hatch a nonclustered columnstore becomes a plain index (IGNORED); clustered is not covered. |
| 6 | Partition SWITCH, SPLIT, MERGE, LEFT ranges, TRUNCATE ... PARTITION | `idx.partition_switch` (FAIL) | Partition function and scheme creation works, everything operational does not. |
| 7 | ALTER INDEX REBUILD/REORGANIZE/DISABLE | `idx.online_rebuild` (FAIL) | Maintenance jobs. |
| 8 | MERGE | `lang.merge` (FAIL) | Commonly used for upserts in data stores. Assumed, not documented. |
| 9 | WAITFOR DELAY | `feat.waitfor_delay` (FAIL) | Polling and retry loops. |
| 10 | Collation name: databases report bbf_unicode_cp1_ci_as | `db.create_3_databases` (IGNORED) | Behavior is case-insensitive, but the name differs. Anything that compares collation_name to SQL_Latin1_General_CP1_CI_AS (or DATABASEPROPERTYEX) fails. |
| 11 | Error numbers: lock timeout 33557097 (not 1222), missing object (not 208) | `net.exception_invalid_object` (FAIL) | Client code that branches on SqlException.Number (retry on 1205/1222, existence checks on 208) misbehaves. |
| 12 | Concurrent CREATE DATABASE fails with "tuple concurrently updated" | `conn.concurrent_create_database` (FAIL) | SolarWinds creates three databases; serial is fine, parallel is not. |
| 13 | MARS is not negotiated, TransactionScope (TM requests) unsupported | `net.mars` (FAIL) | Common .NET client features. |
| 14 | Table hints have no effect (NOLOCK, UPDLOCK, READPAST, HOLDLOCK, TABLOCKX) | `hint.updlock_blocks` (IGNORED) | Accepted and ignored: results are correct under PG MVCC for readers, but queue patterns (READPAST) and serialization via UPDLOCK silently change behavior. |
| 15 | DMVs and catalog used for monitoring (sys.dm_os_*, dm_exec_requests, dm_db_partition_stats, master_files, msdb job tables) | `cat.dm_os_wait_stats` (FAIL) | SolarWinds monitors SQL Server itself; assumed to also query these on its own database server. |

## Build and run findings (not probes)

| Finding | Where | Size |
|---|---|---|
| babelfishpg_tds does not compile with `--with-openssl` against PG 18: pg_config.h no longer defines HAVE_BIO_METH_NEW and HAVE_OPENSSL_INIT_SSL. Image works around it with `make COPT="-DHAVE_BIO_METH_NEW -DHAVE_OPENSSL_INIT_SSL"`. | babelfishpg_tds/src/backend/tds/tds-secure-openssl.c:100,604; tdssecure.c:284 | S |
| The TDS listener rejects SCRAM logins ("unsupported TDS authentication"), so the image uses `password_encryption=md5` and pg_hba `md5`. PG 18 deprecates md5 (warning on use). | babelfishpg_tds/src/backend/tds/tdslogin.c (~L1848, uaSCRAM) | M |
| g++ 13 with the tsql Makefile `-Werror` fails on ANTLR 4.13.2 `ParseTree.h` (-Woverloaded-virtual). Image passes `CXX="g++ -Wno-error=overloaded-virtual"`. | babelfishpg_tsql/Makefile | S |
| The tsql objects do not depend on the generated ANTLR headers, so a clean build fails on missing `TSqlLexer.h` unless `antlr/libantlr_tsql.a` is built first. | babelfishpg_tsql/Makefile | S |
| `CREATE USER ... WITH CREATEROLE` (no SUPERUSER) as the Babelfish admin makes CREATE USER and role membership fail with "permission denied to revoke role <db>_guest". The entrypoint creates the admin as SUPERUSER, like upstream INSTALLING.md. | babelfishpg_tsql/src/rolecmds.c:1375-1393 and postgresql_modified_for_babelfish/src/backend/commands/user.c:2144 | M |
| FORMAT() needs a generated OS locale (`en_US.UTF-8`); without it: "invalid value for parameter lc_numeric". Image runs locale-gen. | image only | S |
| Message typo "PARTIION FUNCTION with LEFT option" in the unsupported-feature text. | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L1091 | S |

## All probes that did not pass

Size: S = hours (constant, missing function, accept-as-no-op), M = days, L = weeks, XL = a subsystem. These are gut estimates from reading the rejection site, not commitments.

| Feature | Basis | Strict | Hatch | Exact error or observation | Rejected at (paths under `contrib/` unless qualified) | Size |
|---|---|---|---|---|---|---|
| `db.create_3_databases` | documented | IGNORED | IGNORED | databases created, sys.databases.collation_name reports bbf_unicode_cp1_ci_as instead of SQL_Latin1_General_CP1_CI_AS | babelfishpg_tsql/sql/sys_views.sql (sys.databases), babelfishpg_common collation table; name is bbf_unicode_cp1_ci_as | M |
| `db.collation_property` | documented | IGNORED | IGNORED | DATABASEPROPERTYEX Collation=bbf_unicode_cp1_ci_as SERVERPROPERTY Collation=sql_latin1_general_cp1_ci_as (name differs from the SQL Server name, behavior is CI_AS) | babelfishpg_tsql/sql/sys_views.sql (sys.databases), babelfishpg_common collation table; name is bbf_unicode_cp1_ci_as | M |
| `db.xdb_insert_select` | assumed | FAIL | PASS | Line 1 tuple concurrently updated | postgresql_modified_for_babelfish/src/backend/access/heap/heapam.c:3225 (heap_update) hit via babelfishpg_tsql/src/dbcmds.c:56 create_bbf_db_internal, catalog row updates race | M |
| `db.recovery_simple` | documented | FAIL | FAIL | Line 1 'ALTER DATABASE' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp visitAlter_database (~L891) | M |
| `db.recovery_full_bulk` | assumed | FAIL | FAIL | Line 1 'ALTER DATABASE' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp visitAlter_database (~L891) | M |
| `db.read_committed_snapshot` | documented | FAIL | FAIL | Line 1 'ALTER DATABASE' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp visitAlter_database (~L891) | M |
| `db.allow_snapshot_isolation` | documented | FAIL | FAIL | Line 1 'ALTER DATABASE' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp visitAlter_database (~L891) | M |
| `db.compatibility_level` | documented | FAIL | FAIL | Line 1 'ALTER DATABASE' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp visitAlter_database (~L891) | M |
| `db.auto_create_stats` | assumed | FAIL | FAIL | Line 1 'ALTER DATABASE' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp visitAlter_database (~L891) | M |
| `db.auto_update_stats` | assumed | FAIL | FAIL | Line 1 'ALTER DATABASE' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp visitAlter_database (~L891) | M |
| `db.auto_shrink_close` | assumed | FAIL | FAIL | Line 1 'ALTER DATABASE' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp visitAlter_database (~L891) | M |
| `db.set_misc_options` | assumed | FAIL | FAIL | Line 1 'ALTER DATABASE' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp visitAlter_database (~L891) | M |
| `db.modify_file_filegroup` | assumed | FAIL | FAIL | Line 1 'ALTER DATABASE' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp visitAlter_database (~L891) | M |
| `db.alter_db_modify_name` | assumed | PASS | FAIL |  | postgresql_modified_for_babelfish/src/backend/access/heap/heapam.c:3225 (heap_update) hit via babelfishpg_tsql/src/dbcmds.c:56 create_bbf_db_internal, catalog row updates race | M |
| `db.single_user_offline` | assumed | FAIL | FAIL | Line 1 'ALTER DATABASE' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp visitAlter_database (~L891) | M |
| `db.xdb_ddl_three_part` | assumed | FAIL | FAIL | Line 1 tuple concurrently updated | babelfishpg_tsql/src/dbcmds.c, pltsql_utils.c (per-db schema owner checks) | M |
| `sec.grant_deny` | assumed | FAIL | FAIL | Line 1 'EXECUTE AS' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L327,L379 (EXECUTE AS) | L |
| `sec.deny_effective` | assumed | FAIL | FAIL | Line 2 'DENY' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L1380 (DENY) | L |
| `sec.execute_as_login` | assumed | FAIL | FAIL | Line 2 'EXECUTE AS' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L327,L379 (EXECUTE AS) | L |
| `sec.fn_my_permissions` | assumed | FAIL | FAIL | Line 1 function sys.fn_my_permissions(unknown, unknown) does not exist | no function defined in babelfishpg_tsql/sql/sys_functions.sql | S |
| `sec.grant_server_perm` | assumed | FAIL | FAIL | Line 1 'GRANT Database' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L1753 (GRANT/REVOKE server scope) | M |
| `sec.master_key_cert` | assumed | FAIL | FAIL | Line 1 'CREATE MASTER KEY ENCRYPTION BY PASSWORD =' is not currently supported in Babelfish | babelfishpg_tsql/antlr/TSqlParser.g4 L1152 create_master_key; handled as unsupported | L |
| `sec.login_check_policy` | assumed | FAIL | PASS | Line 1 'CHECK_POLICY' is not currently supported in Babelfish. please use babelfishpg_tsql.escape_hatch_login_misc_options to ignore | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L952 (login options); hatch escape_hatch_login_misc_options / _password_must_change ignores them | S |
| `sec.login_must_change` | assumed | FAIL | PASS | Line 1 'MUST_CHANGE' is not currently supported in Babelfish. please use babelfishpg_tsql.escape_hatch_login_password_must_change to ignore | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L952 (login options); hatch escape_hatch_login_misc_options / _password_must_change ignores them | S |
| `sec.crypt_gen_random` | assumed | FAIL | FAIL | Line 1 function crypt_gen_random(integer) does not exist | no function defined in babelfishpg_tsql/sql/sys_functions.sql | S |
| `clr.sp_configure_enable` | documented | FAIL | FAIL | Line 1 'sp_configure' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L1597-1640 unsupported_sp_procedures ("sp_configure") | M |
| `clr.sp_configure_strict` | assumed | FAIL | FAIL | Line 1 'sp_configure' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L1597-1640 unsupported_sp_procedures ("sp_configure") | M |
| `clr.create_assembly` | documented | FAIL | FAIL | Line 1 'CREATE ASSEMBLY' is not currently supported in Babelfish | babelfishpg_tsql/antlr/TSqlParser.g4 L454 create_assembly; babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp | XL |
| `clr.create_proc_external_name` | documented | FAIL | FAIL | Line 1 'EXTERNAL NAME' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L321-341 (EXTERNAL NAME / CLR) | XL |
| `clr.create_function_external` | assumed | FAIL | FAIL | Line 1 'EXTERNAL NAME' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L321-341 (EXTERNAL NAME / CLR) | XL |
| `clr.create_aggregate_udt` | assumed | FAIL | FAIL | Line 1 syntax error near 'EXTERNAL' at line 1 and character position 24 | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L321-341 (EXTERNAL NAME / CLR) | XL |
| `cfg.sp_configure_common` | assumed | FAIL | FAIL | Line 1 'sp_configure' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L1597-1640 unsupported_sp_procedures ("sp_configure") | M |
| `cfg.sp_configure_list` | assumed | FAIL | FAIL | Line 1 'sp_configure' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L1597-1640 unsupported_sp_procedures ("sp_configure") | M |
| `idx.clustered_columnstore` | documented | FAIL | FAIL | Line 1 'COLUMNSTORE' is not currently supported in Babelfish. please use babelfishpg_tsql.escape_hatch_index_columnstore to ignore | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L800 (COLUMNSTORE); hatch escape_hatch_index_columnstore makes it a plain btree | XL |
| `idx.clustered_columnstore_dml` | documented | FAIL | FAIL | Line 1 'COLUMNSTORE' is not currently supported in Babelfish. please use babelfishpg_tsql.escape_hatch_index_columnstore to ignore | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L800 (COLUMNSTORE); hatch escape_hatch_index_columnstore makes it a plain btree | XL |
| `idx.nonclustered_columnstore` | documented | FAIL | IGNORED | Line 1 'COLUMNSTORE' is not currently supported in Babelfish. please use babelfishpg_tsql.escape_hatch_index_columnstore to ignore | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L800 (COLUMNSTORE); hatch escape_hatch_index_columnstore makes it a plain btree | XL |
| `idx.columnstore_archive` | assumed | FAIL | FAIL | Line 1 'COLUMNSTORE' is not currently supported in Babelfish. please use babelfishpg_tsql.escape_hatch_index_columnstore to ignore | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L800 (COLUMNSTORE); hatch escape_hatch_index_columnstore makes it a plain btree | XL |
| `idx.partition_switch` | documented | FAIL | FAIL | Line 1 'SWITCH' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L779 (ALTER TABLE SWITCH) | XL |
| `idx.partition_truncate` | documented | FAIL | FAIL | Line 1 syntax error at or near "WITH" | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L1091 (LEFT); babelfishpg_tsql/antlr/TSqlParser.g4 L1162,L1171 (ALTER PARTITION FUNCTION/SCHEME) | L |
| `idx.partition_split_merge` | documented | FAIL | FAIL | Line 1 'ALTER PARTITION FUNCTION' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L1091 (LEFT); babelfishpg_tsql/antlr/TSqlParser.g4 L1162,L1171 (ALTER PARTITION FUNCTION/SCHEME) | L |
| `idx.indexed_view` | documented | FAIL | FAIL | Msg 10610, Level 16, State 1, Server BABELFISH, Line 1 cannot create index on relation "ivv" | postgresql_modified_for_babelfish/src/backend/commands/indexcmds.c (cannot create index on relation); babelfishpg_tsql/src/tsqlIface.cpp | XL |
| `idx.data_compression` | assumed | IGNORED | IGNORED | accepted, data_compression_desc=NONE | babelfishpg_tsql/sql/sys_views.sql (sys.indexes has_filter, data_compression, fill_factor, type_desc are constants) | S |
| `idx.online_rebuild` | assumed | FAIL | FAIL | Line 1 'ALTER INDEX' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp visitAlter_index (~L833); babelfishpg_tsql/src/pltsql_utils.c:1906 | M |
| `idx.alter_index_set` | assumed | FAIL | FAIL | Line 1 'ALTER INDEX' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp visitAlter_index (~L833); babelfishpg_tsql/src/pltsql_utils.c:1906 | M |
| `idx.drop_existing_online` | assumed | FAIL | FAIL | Msg 2714, Level 16, State 1, Server BABELFISH, Line 1 relation "ix_dede7323a9213855d73ffb4c67d3a878e132" already exists | babelfishpg_tsql/src/tsqlIface.cpp (DROP_EXISTING ignored, index name generated) | S |
| `idx.pk_nonclustered_clustered_sep` | assumed | IGNORED | IGNORED | pk=NONCLUSTERED cx=NONCLUSTERED | babelfishpg_tsql/sql/sys_views.sql (sys.indexes has_filter, data_compression, fill_factor, type_desc are constants) | S |
| `idx.xml_spatial_index` | assumed | FAIL | FAIL | Line 1 'CREATE PRIMARY XML INDEX' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp (CREATE PRIMARY XML INDEX) | L |
| `idx.partition_range_left` | assumed | FAIL | FAIL | Line 1 'PARTIION FUNCTION with LEFT option' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L1091 (LEFT); babelfishpg_tsql/antlr/TSqlParser.g4 L1162,L1171 (ALTER PARTITION FUNCTION/SCHEME) | L |
| `idx.partition_next_used` | assumed | FAIL | FAIL | Line 1 'ALTER PARTITION SCHEME' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L1091 (LEFT); babelfishpg_tsql/antlr/TSqlParser.g4 L1162,L1171 (ALTER PARTITION FUNCTION/SCHEME) | L |
| `idx.filtered_catalog` | documented | FAIL | FAIL | has_filter=0 filter_definition=NULL | babelfishpg_tsql/sql/sys_views.sql (sys.indexes has_filter, data_compression, fill_factor, type_desc are constants) | S |
| `idx.options_fillfactor` | assumed | IGNORED | IGNORED | accepted, fill_factor=0 | babelfishpg_tsql/sql/sys_views.sql (sys.indexes has_filter, data_compression, fill_factor, type_desc are constants) | S |
| `idx.ignore_dup_key` | assumed | FAIL | FAIL | Line 1 'IGNORE_DUP_KEY' is not currently supported in Babelfish. please use babelfishpg_tsql.escape_hatch_ignore_dup_key to ignore | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L642-646 (IGNORE_DUP_KEY) | M |
| `idx.reorganize` | assumed | FAIL | FAIL | Line 1 'ALTER INDEX' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp visitAlter_index (~L833); babelfishpg_tsql/src/pltsql_utils.c:1906 | M |
| `idx.disable_index` | assumed | FAIL | FAIL | Line 1 'ALTER INDEX' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp visitAlter_index (~L833); babelfishpg_tsql/src/pltsql_utils.c:1906 | M |
| `lang.merge` | assumed | FAIL | FAIL | Line 2 'MERGE' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L133 visitMerge_statement | XL |
| `lang.percentile_cont` | assumed | FAIL | FAIL | Line 1 OVER is not supported for ordered-set aggregate percentile_cont | babelfishpg_tsql/src/tsqlIface.cpp (PG has no OVER for ordered-set aggregates) | L |
| `xml.nodes_value` | documented | FAIL | FAIL | Line 2 'XML NODES' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L208-210, L1524 (XML NODES/QUERY/MODIFY) | L |
| `xml.exist_query` | documented | FAIL | FAIL | Line 4 'XML QUERY' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L208-210, L1524 (XML NODES/QUERY/MODIFY) | L |
| `xml.modify` | documented | FAIL | FAIL | Line 2 'XML MODIFY' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L208-210, L1524 (XML NODES/QUERY/MODIFY) | L |
| `lang.cursor_update_where_current` | assumed | FAIL | FAIL | Line 4 'CURRENT OF' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L1208 (CURRENT OF) | M |
| `lang.select_into_identity` | assumed | FAIL | PASS | Line 1 To use IDENTITY(), set 'babelfishpg_tsql.escape_hatch_identity_function' to 'ignore' | babelfishpg_tsql/src/guc.c escape_hatch_identity_function / escape_hatch_rowversion (default strict) | S |
| `lang.bulk_insert_openrowset` | assumed | FAIL | FAIL | Line 1 invalid insert bulk option FIELDTERMINATOR | babelfishpg_tsql/src/tsqlIface.cpp:6296 (BULK INSERT option list) | M |
| `lang.linked_server_openquery` | assumed | FAIL | FAIL | Line 1 foreign-data wrapper "tds_fdw" does not exist | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L186 (rowset function); tds_fdw extension not built in | XL |
| `lang.ddl_trigger_logon` | assumed | FAIL | FAIL | Line 1 'DDL trigger' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L397,L458 (DDL trigger) | L |
| `lang.output_update_inserted_deleted` | assumed | FAIL | FAIL | Line 2 column reference "v" is ambiguous | babelfishpg_tsql/src/tsqlIface.cpp and gram-tsql-*.y (see the error text; each is a parser or function gap) | M |
| `lang.json_text_compact` | assumed | FAIL | FAIL | JSON_QUERY=[1, 2, 3] FOR JSON=[{"id": 1, "n": "a"}] | babelfishpg_tsql/src/tsqlIface.cpp and gram-tsql-*.y (see the error text; each is a parser or function gap) | M |
| `lang.for_xml_path_type_value` | assumed | FAIL | FAIL | Line 1 could not parse XML document | postgresql_modified_for_babelfish/src/backend/utils/adt/xml.c:4425 (xmlparse of empty-tag FOR XML PATH('') result); babelfishpg_tsql/src/tsqlIface.cpp | M |
| `lang.global_temp_table` | assumed | FAIL | FAIL | Line 1 'GLOBAL TEMPORARY TABLE' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L714 (##table) | M |
| `lang.table_variable_inline_index` | assumed | FAIL | FAIL | Line 1 'INLINE INDEX' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L623,L735 (inline INDEX) | M |
| `lang.proc_execute_as_owner` | assumed | FAIL | FAIL | Line 1 'EXECUTE AS SELF\|OWNER\|<user>\|<login>' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L327,L379 (EXECUTE AS) | L |
| `lang.top_ties` | assumed | FAIL | FAIL | Line 2 Target list missing from TOP clause | babelfishpg_tsql/src/backend_parser/gram-tsql-rule.y:1541,1568 (TOP (n) WITH TIES with a variable) | S |
| `lang.fk_with_nocheck` | assumed | FAIL | FAIL | Line 1 'ALTER TABLE WITH [NO]CHECK ADD' is not currently supported in Babelfish. please use babelfishpg_tsql.escape_hatch_nocheck_add_constraint to ignore | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L771 (WITH [NO]CHECK ADD); guc.c:1521 | S |
| `lang.sp_rename_table` | documented | FAIL | FAIL | Line 6 Please provide @objtype that is supported in Babelfish | babelfishpg_tsql/src/tsqlIface.cpp and gram-tsql-*.y (see the error text; each is a parser or function gap) | M |
| `lang.inline_fk_keyword` | assumed | FAIL | FAIL | Line 1 syntax error at or near "FOREIGN" | babelfishpg_tsql/src/tsqlIface.cpp and gram-tsql-*.y (see the error text; each is a parser or function gap) | M |
| `lang.update_via_cte` | assumed | FAIL | FAIL | Line 1 relation "c" does not exist | babelfishpg_tsql/src/tsqlIface.cpp and gram-tsql-*.y (see the error text; each is a parser or function gap) | M |
| `lang.delete_dedupe_row_number` | assumed | FAIL | FAIL | Line 1 relation "d" does not exist | babelfishpg_tsql/src/tsqlIface.cpp and gram-tsql-*.y (see the error text; each is a parser or function gap) | M |
| `lang.tvf_and_view_of_cte_order` | assumed | FAIL | FAIL | TVF rows=2 view sum=3 | babelfishpg_tsql/src/tsqlIface.cpp and gram-tsql-*.y (see the error text; each is a parser or function gap) | M |
| `lang.str_function` | assumed | FAIL | FAIL | Line 1 invalid Unicode code point 0x0 | babelfishpg_tsql/src/tsqlIface.cpp and gram-tsql-*.y (see the error text; each is a parser or function gap) | M |
| `lang.string_functions_misc` | assumed | FAIL | FAIL | LEN=2 DATALENGTH=2 QUOTENAME=[a]]b] | babelfishpg_tsql/src/tsqlIface.cpp and gram-tsql-*.y (see the error text; each is a parser or function gap) | M |
| `type.rowversion` | assumed | FAIL | PASS | Line 1 To use the ROWVERSION datatype, set 'babelfishpg_tsql.escape_hatch_rowversion' to 'ignore' | babelfishpg_tsql/src/guc.c escape_hatch_identity_function / escape_hatch_rowversion (default strict) | S |
| `type.rowversion_timestamp_alias` | assumed | FAIL | FAIL | Line 1 To use the TIMESTAMP datatype, set 'babelfishpg_tsql.escape_hatch_rowversion' to 'ignore' | babelfishpg_tsql/src/guc.c escape_hatch_identity_function / escape_hatch_rowversion (default strict) | S |
| `type.sequence_range_over` | assumed | FAIL | FAIL | Msg 11717, Level 15, State 1, Server BABELFISH, Line 1 syntax error near 'OVER' at line 1 and character position 77 | babelfishpg_tsql/antlr/TSqlParser.g4 (NEXT VALUE FOR ... OVER) | S |
| `type.identity_bigint_not_for_replication` | assumed | FAIL | FAIL | Line 1 'NOT FOR REPLICATION' is not currently supported in Babelfish. please use babelfishpg_tsql.escape_hatch_for_replication to ignore | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L541 (NOT FOR REPLICATION) | S |
| `type.hierarchyid` | assumed | FAIL | FAIL | Line 1 'HIERARCHYID datatype' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L1560-1563 (datatype) | XL |
| `type.synonym` | assumed | FAIL | FAIL | Line 1 'CREATE SYNONYM' is not currently supported in Babelfish | babelfishpg_tsql/antlr/TSqlParser.g4 L1491 create_synonym | L |
| `type.synonym_cross_db` | assumed | FAIL | FAIL | Line 1 'CREATE SYNONYM' is not currently supported in Babelfish | babelfishpg_tsql/antlr/TSqlParser.g4 L1491 create_synonym | L |
| `type.geography_geometry` | assumed | FAIL | FAIL | Line 1 'GEOGRAPHY datatype' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L1560-1563 (datatype) | XL |
| `type.xml_schema_collection` | assumed | FAIL | FAIL | Line 1 'CREATE XML SCHEMA COLLECTION' is not currently supported in Babelfish | babelfishpg_tsql/antlr/TSqlParser.g4 L1593 | L |
| `type.temporal_table` | assumed | FAIL | FAIL | Line 1 'PERIOD FOR SYSTEM_TIME' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L706 (PERIOD FOR SYSTEM_TIME) | XL |
| `obj.sp_msforeachtable` | assumed | FAIL | FAIL | Line 1 procedure sp_msforeachtable(unknown) does not exist | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L1597 unsupported_sp_procedures | M |
| `obj.applock` | documented | FAIL | FAIL | getapplock=0 mode=Exclusive release=-999 (expected 0, Exclusive, 0) | babelfishpg_tsql/src/applock.c (release return code) | S |
| `obj.update_statistics` | documented | FAIL | FAIL | Line 1 'UPDATE STATISTICS' is not currently supported in Babelfish | babelfishpg_tsql/antlr/TSqlParser.g4 L2062,L2068 (CREATE/UPDATE STATISTICS) | M |
| `type.datetime2_precision7` | assumed | FAIL | FAIL | datetime2(7)=2026-01-01 00:00:00.123457 datetimeoffset(7)=2026-01-01 00:00:00.123457 +00:00 time(7)=24:00:00 | babelfishpg_common/src/datetime2.c, datetimeoffset.c, time.c (microsecond storage, PG timestamp) | L |
| `type.computed_persisted_cast` | assumed | FAIL | FAIL | Line 1 generation expression is not immutable | postgresql_modified_for_babelfish/src/backend/catalog/heap.c:3505 (generated column must be immutable; CAST(int AS varchar) is stable in the type system) | M |
| `obj.sp_refreshview` | assumed | FAIL | FAIL | Line 1 'sp_refreshview' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L1597 unsupported_sp_procedures | M |
| `obj.create_or_alter` | assumed | FAIL | FAIL | Line 1 syntax error at or near "PROCEDURE" | babelfishpg_tsql/antlr/TSqlParser.g4 L45-46 (only FUNCTION and PROCEDURE exist; statement form fails in this build) | S |
| `obj.sp_help` | assumed | FAIL | FAIL | Line 1 'sp_help' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L1597 unsupported_sp_procedures | M |
| `obj.sp_helptext` | assumed | FAIL | FAIL | Line 1 'sp_helptext' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L1597 unsupported_sp_procedures | M |
| `obj.sp_helpindex` | assumed | FAIL | FAIL | Line 1 'sp_helpindex' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L1597 unsupported_sp_procedures | M |
| `obj.sp_spaceused` | assumed | FAIL | FAIL | Line 1 'sp_spaceused' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L1597 unsupported_sp_procedures | M |
| `obj.create_statistics` | assumed | FAIL | FAIL | Line 1 'CREATE STATISTICS' is not currently supported in Babelfish | babelfishpg_tsql/antlr/TSqlParser.g4 L2062,L2068 (CREATE/UPDATE STATISTICS) | M |
| `obj.stats_date` | assumed | FAIL | FAIL | Line 1 function stats_date(integer, integer) does not exist | babelfishpg_tsql/antlr/TSqlParser.g4 L2062,L2068 (CREATE/UPDATE STATISTICS) | M |
| `type.convert_binary_style` | assumed | FAIL | FAIL | style 1= | babelfishpg_common/src/datetime2.c, datetimeoffset.c, time.c (microsecond storage, PG timestamp) | L |
| `feat.change_tracking_db` | assumed | FAIL | FAIL | Line 1 syntax error near 'CHANGE_RETENTION' at line 1 and character position 50 | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L777 (CHANGE_TRACKING) | XL |
| `feat.change_tracking_table` | assumed | FAIL | FAIL | Line 1 'CHANGE_TRACKING' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L777 (CHANGE_TRACKING) | XL |
| `feat.cdc` | assumed | FAIL | FAIL | Line 1 procedure sys.sp_cdc_enable_db() does not exist | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L777 (CHANGE_TRACKING) | XL |
| `feat.service_broker` | assumed | FAIL | FAIL | Line 1 'CREATE MESSAGE' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L145-149 (CREATE MESSAGE/CONTRACT/QUEUE) | XL |
| `feat.broker_send_receive` | assumed | FAIL | FAIL | Line 1 'CREATE MESSAGE' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L145-149 (CREATE MESSAGE/CONTRACT/QUEUE) | XL |
| `feat.fulltext_catalog_index` | assumed | FAIL | FAIL | Line 1 'CREATE FULLTEXT CATALOG' is not currently supported in Babelfish | babelfishpg_tsql/antlr/TSqlParser.g4 L1041; babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L192,L895 | XL |
| `feat.fulltext_contains` | assumed | FAIL | FAIL | Line 1 'CONTAINS/FREETEXT predicate' is not currently supported in Babelfish. please use babelfishpg_tsql.escape_hatch_fulltext to ignore | babelfishpg_tsql/antlr/TSqlParser.g4 L1041; babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L192,L895 | XL |
| `feat.memory_optimized_table` | assumed | IGNORED | IGNORED | table created, is_memory_optimized is not 1 | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L321 (NATIVE_COMPILATION); MEMORY_OPTIMIZED is accepted and ignored | XL |
| `feat.natively_compiled_proc` | assumed | FAIL | FAIL | Line 1 'NATIVE_COMPILATION' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L321 (NATIVE_COMPILATION); MEMORY_OPTIMIZED is accepted and ignored | XL |
| `feat.backup_database` | assumed | FAIL | FAIL | Line 1 'BACKUP' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L156 visitBackup_statement | XL |
| `feat.backup_log` | assumed | FAIL | FAIL | Line 1 'BACKUP' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L156 visitBackup_statement | XL |
| `feat.restore_database` | assumed | FAIL | FAIL | Line 1 syntax error near 'HEADERONLY' at line 1 and character position 8 | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L156 visitBackup_statement | XL |
| `feat.agent_jobs_tables` | assumed | FAIL | FAIL | Line 1 relation "msdb_dbo.sysjobs" does not exist | no msdb.dbo.sysjobs or sp_add_job in babelfishpg_tsql/sql; SQL Agent does not exist | XL |
| `feat.agent_add_job` | assumed | FAIL | FAIL | Line 1 procedure sp_add_job(@job_name => nvarchar) does not exist | no msdb.dbo.sysjobs or sp_add_job in babelfishpg_tsql/sql; SQL Agent does not exist | XL |
| `feat.agent_service_running` | assumed | FAIL | FAIL | Line 1 relation "sys.dm_server_services" does not exist | no msdb.dbo.sysjobs or sp_add_job in babelfishpg_tsql/sql; SQL Agent does not exist | XL |
| `feat.xp_cmdshell` | assumed | FAIL | FAIL | Line 1 procedure xp_cmdshell(unknown) does not exist | no extended procedure implementations in babelfishpg_tsql/sql | S |
| `feat.xp_msver` | assumed | FAIL | FAIL | Line 1 procedure xp_msver() does not exist | no extended procedure implementations in babelfishpg_tsql/sql | S |
| `feat.xp_fixeddrives_dirtree` | assumed | FAIL | FAIL | Line 1 procedure master_dbo.xp_fixeddrives() does not exist | no extended procedure implementations in babelfishpg_tsql/sql | S |
| `feat.trace_flags_dbcc_traceon` | assumed | FAIL | FAIL | Line 1 DBCC TRACEON is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L1326 visitDbcc_statement | M |
| `feat.resource_governor` | assumed | FAIL | FAIL | Line 1 'CREATE RESOURCE POOL' is not currently supported in Babelfish | babelfishpg_tsql/antlr/TSqlParser.g4 L1202 create_resource_pool | XL |
| `feat.query_store` | assumed | FAIL | FAIL | Line 1 'ALTER DATABASE' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp visitAlter_database (~L891) | M |
| `feat.sequence_of_sp_who` | assumed | FAIL | FAIL | Line 1 procedure sp_who2() does not exist | no extended procedure implementations in babelfishpg_tsql/sql | S |
| `feat.waitfor_delay` | assumed | FAIL | FAIL | Line 2 'WAITFOR' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L137 visitWaitfor_statement; babelfishpg_tsql/src/tsqlIface.cpp:926 | M |
| `feat.openrowset_openquery` | assumed | FAIL | FAIL | Line 1 'rowset function' is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L186 (rowset function); tds_fdw extension not built in | XL |
| `feat.dbcc_checkdb` | assumed | FAIL | FAIL | Line 1 DBCC CHECKDB is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L1326 visitDbcc_statement | M |
| `feat.dbcc_shrinkfile` | assumed | FAIL | FAIL | Line 1 DBCC SHRINKDATABASE is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L1326 visitDbcc_statement | M |
| `feat.dbcc_sqlperf_logspace` | assumed | FAIL | FAIL | Line 1 DBCC SQLPERF is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L1326 visitDbcc_statement | M |
| `feat.dbcc_freeproccache` | assumed | FAIL | FAIL | Line 1 DBCC FREEPROCCACHE is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L1326 visitDbcc_statement | M |
| `feat.dbcc_opentran_inputbuffer` | assumed | FAIL | FAIL | Line 1 DBCC OPENTRAN is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L1326 visitDbcc_statement | M |
| `feat.dbcc_show_statistics` | assumed | FAIL | FAIL | Line 1 DBCC SHOW_STATISTICS is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L1326 visitDbcc_statement | M |
| `feat.dbcc_useroptions_tracestatus` | assumed | FAIL | FAIL | Line 1 DBCC USEROPTIONS is not currently supported in Babelfish | babelfishpg_tsql/src/tsqlUnsupportedFeatureHandler.cpp L1326 visitDbcc_statement | M |
| `cat.serverproperty_version` | documented | FAIL | FAIL | ProductMajorVersion=12 ProductVersion=12.0.2000.8 (needs >= 14 for SQL Server 2017 or later) | babelfishpg_tsql/src/babelfish_version.h:13-14 (BABEL_COMPATIBILITY_VERSION "12.0.2000.8") | M |
| `cat.version_string` | documented | FAIL | FAIL | @@VERSION starts "Babelfish for PostgreSQL with SQL Server Compatibility - 12." | babelfishpg_tsql/src/babelfish_version.h:13-14 (BABEL_COMPATIBILITY_VERSION "12.0.2000.8") | M |
| `cat.sys_master_files` | documented | FAIL | FAIL | sys.master_files rows=0 sys.database_files rows=0 (expected a data and a log file) | babelfishpg_tsql/sql/sys_views.sql:2974 (master_files), :3690 (dm_os_sys_info) return empty or zero rows | M |
| `cat.dm_db_partition_stats` | documented | FAIL | FAIL | Line 1 relation "sys.dm_db_partition_stats" does not exist | missing view or function under babelfishpg_tsql/sql/sys_views.sql (only dm_exec_sessions and a few others exist) | M |
| `cat.dm_db_partition_stats_pages` | assumed | FAIL | FAIL | Line 1 relation "sys.dm_db_partition_stats" does not exist | missing view or function under babelfishpg_tsql/sql/sys_views.sql (only dm_exec_sessions and a few others exist) | M |
| `cat.dm_exec_requests` | documented | FAIL | FAIL | Line 1 relation "sys.dm_exec_requests" does not exist | missing view or function under babelfishpg_tsql/sql/sys_views.sql (only dm_exec_sessions and a few others exist) | M |
| `cat.dm_exec_sql_text` | assumed | FAIL | FAIL | Line 1 relation "sys.dm_exec_requests" does not exist | missing view or function under babelfishpg_tsql/sql/sys_views.sql (only dm_exec_sessions and a few others exist) | M |
| `cat.dm_exec_query_stats` | assumed | FAIL | FAIL | Line 1 relation "sys.dm_exec_query_stats" does not exist | missing view or function under babelfishpg_tsql/sql/sys_views.sql (only dm_exec_sessions and a few others exist) | M |
| `cat.dm_os_sys_info` | documented | FAIL | FAIL | cpu_count=0 physical_memory_kb=0 | babelfishpg_tsql/sql/sys_views.sql:2974 (master_files), :3690 (dm_os_sys_info) return empty or zero rows | M |
| `cat.dm_os_wait_stats` | documented | FAIL | FAIL | Line 1 relation "sys.dm_os_wait_stats" does not exist | missing view or function under babelfishpg_tsql/sql/sys_views.sql (only dm_exec_sessions and a few others exist) | M |
| `cat.dm_os_performance_counters` | documented | FAIL | FAIL | Line 1 relation "sys.dm_os_performance_counters" does not exist | missing view or function under babelfishpg_tsql/sql/sys_views.sql (only dm_exec_sessions and a few others exist) | M |
| `cat.dm_os_sys_memory` | documented | FAIL | FAIL | Line 1 relation "sys.dm_os_sys_memory" does not exist | missing view or function under babelfishpg_tsql/sql/sys_views.sql (only dm_exec_sessions and a few others exist) | M |
| `cat.dm_os_process_memory` | documented | FAIL | FAIL | Line 1 relation "sys.dm_os_process_memory" does not exist | missing view or function under babelfishpg_tsql/sql/sys_views.sql (only dm_exec_sessions and a few others exist) | M |
| `cat.dm_os_schedulers` | documented | FAIL | FAIL | Line 1 relation "sys.dm_os_schedulers" does not exist | missing view or function under babelfishpg_tsql/sql/sys_views.sql (only dm_exec_sessions and a few others exist) | M |
| `cat.dm_db_index_physical_stats` | assumed | FAIL | FAIL | Line 1 function sys.dm_db_index_physical_stats(smallint, integer, unknown, unknown, unknown) does not exist | missing view or function under babelfishpg_tsql/sql/sys_views.sql (only dm_exec_sessions and a few others exist) | M |
| `cat.dm_db_index_usage_missing` | assumed | FAIL | FAIL | Line 1 relation "sys.dm_db_index_usage_stats" does not exist | missing view or function under babelfishpg_tsql/sql/sys_views.sql (only dm_exec_sessions and a few others exist) | M |
| `cat.dm_tran_locks` | assumed | FAIL | FAIL | Line 2 relation "sys.dm_tran_locks" does not exist | missing view or function under babelfishpg_tsql/sql/sys_views.sql (only dm_exec_sessions and a few others exist) | M |
| `cat.dm_io_virtual_file_stats` | assumed | FAIL | FAIL | Line 1 function sys.dm_io_virtual_file_stats(unknown, unknown) does not exist | missing view or function under babelfishpg_tsql/sql/sys_views.sql (only dm_exec_sessions and a few others exist) | M |
| `cat.dm_tran_active_transactions` | assumed | FAIL | FAIL | Line 1 relation "sys.dm_tran_active_transactions" does not exist | missing view or function under babelfishpg_tsql/sql/sys_views.sql (only dm_exec_sessions and a few others exist) | M |
| `cat.dm_exec_plan_attributes` | assumed | FAIL | FAIL | Line 1 relation "sys.dm_exec_cached_plans" does not exist | missing view or function under babelfishpg_tsql/sql/sys_views.sql (only dm_exec_sessions and a few others exist) | M |
| `cat.dm_server_registry_services` | assumed | FAIL | FAIL | Line 1 relation "sys.dm_server_services" does not exist | missing view or function under babelfishpg_tsql/sql/sys_views.sql (only dm_exec_sessions and a few others exist) | M |
| `cat.sp_server_info_linked` | assumed | FAIL | FAIL | Line 1 'sp_server_info' is not currently supported in Babelfish | missing view or function under babelfishpg_tsql/sql/sys_views.sql (only dm_exec_sessions and a few others exist) | M |
| `cat.sp_who_sp_lock` | assumed | FAIL | FAIL | Line 1 procedure sp_lock() does not exist | missing view or function under babelfishpg_tsql/sql/sys_views.sql (only dm_exec_sessions and a few others exist) | M |
| `cat.fn_helpcollations` | assumed | FAIL | FAIL | fn_helpcollations rows=0 CodePage=1252 | babelfishpg_tsql/sql/sys_views.sql (sys.databases), babelfishpg_common collation table; name is bbf_unicode_cp1_ci_as | M |
| `cat.pk_is_clustered_in_catalog` | assumed | FAIL | FAIL | PK type_desc=NONCLUSTERED heap rows=1 | babelfishpg_tsql/sql/sys_views.sql (sys.indexes type_desc, HEAP row) | S |
| `iso.repeatable_read_blocks_writer` | assumed | IGNORED | IGNORED | UPDATE was not blocked by a REPEATABLE READ reader | babelfishpg_tsql/src/guc.c:1290,1552 escape_hatch_table_hints (EH_IGNORE by default); PG MVCC has no dirty read, and no row-lock hints | L |
| `hint.nolock_dirty_read` | documented | IGNORED | IGNORED | NOLOCK accepted; returned the committed value 1 (no dirty read), never blocks | babelfishpg_tsql/src/guc.c:1290,1552 escape_hatch_table_hints (EH_IGNORE by default); PG MVCC has no dirty read, and no row-lock hints | L |
| `hint.updlock_blocks` | documented | IGNORED | IGNORED | second UPDLOCK was not blocked (hint has no locking effect) | babelfishpg_tsql/src/guc.c:1290,1552 escape_hatch_table_hints (EH_IGNORE by default); PG MVCC has no dirty read, and no row-lock hints | L |
| `hint.readpast` | documented | IGNORED | IGNORED | READPAST accepted; returned all 3 rows including the locked one | babelfishpg_tsql/src/guc.c:1290,1552 escape_hatch_table_hints (EH_IGNORE by default); PG MVCC has no dirty read, and no row-lock hints | L |
| `hint.readpast_queue` | assumed | FAIL | FAIL | workers claimed '1' and '' | babelfishpg_tsql/src/guc.c:1290,1552 escape_hatch_table_hints (EH_IGNORE by default); PG MVCC has no dirty read, and no row-lock hints | L |
| `hint.holdlock_blocks_writer` | assumed | IGNORED | IGNORED | UPDATE not blocked by HOLDLOCK reader | babelfishpg_tsql/src/guc.c:1290,1552 escape_hatch_table_hints (EH_IGNORE by default); PG MVCC has no dirty read, and no row-lock hints | L |
| `hint.tablockx_blocks_reader` | assumed | IGNORED | IGNORED | reader not blocked by TABLOCKX | babelfishpg_tsql/src/guc.c:1290,1552 escape_hatch_table_hints (EH_IGNORE by default); PG MVCC has no dirty read, and no row-lock hints | L |
| `lock.writer_blocks_writer` | documented | FAIL | FAIL | waited and timed out, but the error is Msg 33557097 instead of 1222 (SqlException.Number): Line 1 canceling statement due to lock timeout | babelfishpg_tds/src/backend/tds/err_handler.c and babelfishpg_tsql/src/plerrcodes.h (55P03 mapped to 33557097, not 1222) | S |
| `conn.concurrent_create_database` | assumed | FAIL | FAIL | 3 of 4 succeeded: Line 1 tuple concurrently updated | postgresql_modified_for_babelfish/src/backend/access/heap/heapam.c:3225 (heap_update) hit via babelfishpg_tsql/src/dbcmds.c:56 create_bbf_db_internal, catalog row updates race | M |
| `net.connect_strict_tls` | assumed | FAIL | FAIL | SqlException 0: Snix_PreLoginBeforeSuccessfulWrite (provider: SSL Provider, error: 31 - Encryption(ssl/tls) handshake failed) <- Received an unexpected EOF or 0 bytes from the transport stream. | babelfishpg_tds/src/backend/tds/tds-secure-openssl.c:100,604 and tdssecure.c:284 (TDS-wrapped TLS only; Encrypt=Strict/TDS 8.0 is not spoken) | L |
| `net.server_version_property` | documented | FAIL | FAIL | SqlConnection.ServerVersion=12.00.2000; SolarWinds supports SQL Server 2017+ (major 14) | babelfishpg_tsql/src/babelfish_version.h:13-14 | M |
| `net.mars` | assumed | FAIL | FAIL | InvalidOperationException: There is already an open DataReader associated with this Connection which must be closed first. | babelfishpg_tds/src/backend/tds/tdslogin.c:277,571 (TDS_PRELOGIN_MARS not negotiated; TDS batch pipeline is single-active-result) | XL |
| `net.isolation_repeatableread` | assumed | FAIL | FAIL | SqlException 33557097: Isolation level 'REPEATABLE READ' is not currently supported in Babelfish. Set 'babelfishpg_tsql.isolation_level_repeatable_read' config option to 'pg_isolation' to get PG repeatable read isolation | babelfishpg_tsql/src/backend_parser/gram-tsql-rule.y:4977,4999 (REPEATABLE READ / SERIALIZABLE, needs isolation GUC) | S |
| `net.isolation_serializable` | assumed | FAIL | FAIL | SqlException 33557097: Isolation level 'SERIALIZABLE' is not currently supported in Babelfish. Set 'babelfishpg_tsql.isolation_level_serializable' config option to 'pg_isolation' to get PG serializable isolation level. | babelfishpg_tsql/src/backend_parser/gram-tsql-rule.y:4977,4999 (REPEATABLE READ / SERIALIZABLE, needs isolation GUC) | S |
| `net.getschema_indexes` | assumed | FAIL | FAIL | InvalidOperationException: Unable to build the 'Indexes' collection because execution of the SQL query failed. See the inner exception for details. <- SqlException 33557097: procedure sys.sp_indexes_managed("varchar", "v | babelfishpg_tsql/sql (sp_indexes_managed, sp_indexcolumns_managed and information_schema_tsql.parameters missing) | S |
| `net.getschema_indexcolumns` | assumed | FAIL | FAIL | InvalidOperationException: Unable to build the 'IndexColumns' collection because execution of the SQL query failed. See the inner exception for details. <- SqlException 33557097: procedure sys.sp_indexcolumns_managed("va | babelfishpg_tsql/sql (sp_indexes_managed, sp_indexcolumns_managed and information_schema_tsql.parameters missing) | S |
| `net.getschema_procedureparameters` | assumed | FAIL | FAIL | InvalidOperationException: Unable to build the 'ProcedureParameters' collection because execution of the SQL query failed. See the inner exception for details. <- SqlException 33557097: relation "information_schema_tsql. | babelfishpg_tsql/sql (sp_indexes_managed, sp_indexcolumns_managed and information_schema_tsql.parameters missing) | S |
| `net.command_timeout` | assumed | FAIL | FAIL | SqlException -2 after 6001 ms: Execution Timeout Expired.  The timeout period elapsed prior to completion of the operation or the server is not responding. | babelfishpg_tds/src/backend/tds/err_handler.c (Postgres SQLSTATE to T-SQL error number map lacks 207/208/2812 and attention handling) | M |
| `net.exception_invalid_object` | assumed | FAIL | FAIL | SqlException.Number got [33557097,33557097,33557097,8134,515] expected [208,207,2812,8134,515] | babelfishpg_tds/src/backend/tds/err_handler.c (Postgres SQLSTATE to T-SQL error number map lacks 207/208/2812 and attention handling) | M |
| `net.transactionscope_local` | assumed | FAIL | FAIL | SqlException 33557097: Transaction management request 0 not supported | babelfishpg_tds/src/backend/tds/tdsxact.c:297 (TM request not supported) | M |
| `net.dataadapter_commandbuilder` | assumed | FAIL | FAIL | InvalidOperationException: Dynamic SQL generation is not supported against a SelectCommand that does not return any base table information. | depends on the GetSchema and base table metadata (column source table) in TDS COLMETADATA; babelfishpg_tds/src/backend/tds/tdsresponse.c | M |
| `net.server_collation_via_connection` | assumed | IGNORED | IGNORED | server=sql_latin1_general_cp1_ci_as database=bbf_unicode_cp1_ci_as | babelfishpg_tsql/sql/sys_views.sql (sys.databases), babelfishpg_common collation table; name is bbf_unicode_cp1_ci_as | M |

## Probes that pass (strict run)

`db.default_collation_ci`, `db.create_with_files`, `db.xdb_select_join`, `db.xdb_exec_proc`, `db.xdb_transaction`, `db.alter_db_modify_name`, `db.state_and_online`, `db.property_functions`, `sec.create_login`, `sec.create_login_default_db`, `sec.create_user_schema`, `sec.alter_role_db_owner`, `sec.sp_addrolemember`, `sec.alter_server_role`, `sec.server_role_dbcreator`, `sec.is_srvrolemember_self`, `sec.has_perms_by_name`, `sec.alter_login`, `sec.alter_authorization_db`, `sec.encryptbykey_hash`, `sec.schema_create_owner`, `clr.sys_assemblies_view`, `idx.partition_function_scheme`, `idx.filtered`, `idx.filtered_unique`, `idx.include_columns`, `idx.noexpand_hint`, `idx.table_on_primary`, `idx.unique_constraint_nulls`, `lang.cross_outer_apply`, `lang.pivot_unpivot`, `lang.recursive_cte`, `lang.window_functions`, `lang.string_agg_split`, `lang.json_functions`, `lang.for_json`, `lang.for_xml_path_stuff`, `lang.for_xml_raw_auto`, `xml.column_and_openxml`, `lang.try_catch_throw`, `lang.error_in_proc_catch`, `lang.nested_tran_savepoint`, `lang.named_transaction_rollback`, `lang.cursors`, `lang.temp_tables`, `lang.temp_table_in_proc`, `lang.table_variables`, `lang.tvp_proc`, `lang.tvp_via_sp_executesql`, `lang.proc_features`, `lang.udf_inline_multi_scalar`, `lang.dynamic_sql`, `lang.exec_insert_proc_resultset`, `lang.set_options`, `lang.set_statistics_showplan`, `lang.builtin_functions`, `lang.datetime_functions`, `lang.at_time_zone`, `lang.string_collation_sorting`, `lang.collate_clause`, `lang.ddl_alter_table`, `lang.go_batch_count`, `lang.output_insert_delete`, `lang.for_xml_path_elements`, `lang.raiserror_format`, `lang.offset_fetch`, `lang.top_percent`, `lang.builtin_try_convert_iif`, `lang.builtin_format`, `lang.sp_rename_column`, `lang.sp_rename_index`, `lang.update_from_join`, `lang.select_variable_assign_loop`, `lang.exists_in_case_iif_bool`, `lang.while_break_continue_goto`, `lang.grouping_sets_rollup`, `lang.apply_unnest_openjson_nested`, `lang.implicit_conversion_rules`, `lang.null_handling_ansi`, `lang.identifier_quoting_reserved`, `lang.long_identifiers`, `lang.wide_row_many_columns`, `type.sequence`, `type.identity_insert`, `type.sql_variant`, `type.datetimeoffset`, `type.datetime2_time_date`, `type.uniqueidentifier`, `type.money_decimal`, `type.legacy_lob`, `type.computed_persisted`, `type.alias_type`, `type.ledger_json_type`, `obj.trigger_after`, `obj.trigger_multirow`, `obj.trigger_instead_of_table`, `obj.trigger_instead_of_view`, `obj.trigger_update_function`, `obj.trigger_recursion_off`, `obj.extended_properties`, `obj.view_check_option`, `obj.drop_if_exists`, `obj.sp_columns_tables`, `obj.default_calls_udf`, `obj.sp_updatestats`, `type.convert_string_to_binary_style`, `feat.checkpoint`, `feat.xp_instance_regread`, `feat.serverproperty_instancedefaultdatapath`, `feat.print_and_messages`, `feat.dbcc_checkident_norseed`, `feat.nvarchar_max_param`, `cat.serverproperty_edition`, `cat.serverproperty_misc`, `cat.sys_databases_columns`, `cat.dm_exec_sessions`, `cat.dm_exec_connections`, `cat.dm_hadr_ag`, `cat.sys_objects_family`, `cat.sys_sql_modules_definition`, `cat.information_schema`, `cat.sys_sysobjects_legacy`, `cat.function_object_id`, `cat.session_context_functions`, `cat.sp_databases_helpdb`, `cat.sp_executesql_sysprocs_sproc_columns`, `cat.master_sysdatabases_syslogins`, `cat.sys_time_zone_info`, `sec.login_connect_db_owner`, `sec.login_wrong_password`, `sec.limited_login_no_access`, `tds.encrypted_login`, `iso.read_committed_nonrepeatable`, `iso.rcsi_reader_not_blocked`, `iso.snapshot_isolation`, `lock.lock_timeout_setting`, `lock.deadlock_victim_1205`, `conn.many_connections`, `net.connect_encrypted`, `net.connect_plain`, `net.login_failed_number`, `net.pooling_reset`, `net.pool_many`, `net.sqlbulkcopy`, `net.sqlbulkcopy_options`, `net.tvp_parameter`, `net.tvp_adhoc_text`, `net.isolation_readuncommitted`, `net.isolation_readcommitted`, `net.isolation_snapshot`, `net.getschema_tables`, `net.getschema_columns`, `net.getschema_procedures`, `net.getschema_views`, `net.getschema_foreignkeys`, `net.getschema_datatypes`, `net.getschema_databases`, `net.getschema_users`, `net.getschema_columns_restricted`, `net.multiple_result_sets`, `net.multiple_result_sets_proc`, `net.output_param_return_value`, `net.parameter_types`, `net.datetime_roundtrip_legacy`, `net.cancel_running_command`, `net.exception_duplicate_key`, `net.exception_fk_and_deadlock_classes`, `net.throw_and_raiserror_number`, `net.info_message_print`, `net.schema_only_and_keyinfo`, `net.async_read`, `net.streaming_large_value`, `net.application_name_and_workstation`, `net.multisubnet_readonly_intent`

Caveat: a PASS means the probed behavior matched on this build, including the result check. Probes tagged accept-only in their description only prove the statement is accepted.

## Reproduce

```
solarwinds/build.sh
docker run -d --name babelfish-sw-pg -p 127.0.0.1:11433:1433 -p 127.0.0.1:15433:5432 \
  -e BABELFISH_PASSWORD=... -v babelfish-sw-data:/var/lib/babelfish babelfish-sw:dev
BF_PASSWORD=... solarwinds/probes/run.sh        # strict
BF_PASSWORD=... solarwinds/probes/run.sh -H     # escape hatches set to ignore, restored afterwards
```
