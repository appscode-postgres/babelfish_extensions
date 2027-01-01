/*-------------------------------------------------------------------------
 *
 * db_options.c
 *	  ALTER DATABASE ... SET for Babelfish logical databases
 *
 * None of these options changes how PostgreSQL runs.  An option is accepted
 * in strict mode only if PostgreSQL already behaves as the value says.
 * Record-only values need escape_hatch_database_alter_options = ignore (the
 * unsupported feature handler enforces this) and produce a message.  The
 * recorded value is what sys.databases and DATABASEPROPERTYEX report.
 *
 *-------------------------------------------------------------------------
 */
#include "postgres.h"

#include "access/htup_details.h"
#include "access/table.h"
#include "access/xact.h"
#include "access/xlog.h"
#include "catalog/indexing.h"
#include "catalog/namespace.h"
#include "executor/spi.h"
#include "nodes/makefuncs.h"
#include "fmgr.h"
#include "miscadmin.h"
#include "nodes/parsenodes.h"
#include "nodes/value.h"
#include "utils/acl.h"
#include "utils/builtins.h"
#include "utils/formatting.h"
#include "utils/guc.h"
#include "utils/jsonb.h"
#include "utils/numeric.h"
#include "utils/rel.h"
#include "utils/syscache.h"

#include "babelfish_version.h"
#include "catalog.h"
#include "collation.h"
#include "db_options.h"
#include "dbcmds.h"
#include "pltsql.h"
#include "session.h"

static bool
guc_is_on(const char *name)
{
	const char *value = GetConfigOption(name, true, false);

	return value != NULL && strcmp(value, "on") == 0;
}

bool
bbf_db_option_is_truthful(const char *key, int value)
{
	if (strcmp(key, "online") == 0 ||
		strcmp(key, "multi_user") == 0 ||
		strcmp(key, "read_write") == 0)
		return true;

	/* PostgreSQL readers never block writers, and snapshots always work */
	if (strcmp(key, "read_committed_snapshot") == 0 ||
		strcmp(key, "allow_snapshot_isolation") == 0)
		return value == 1;

	if (strcmp(key, "auto_close") == 0 ||
		strcmp(key, "auto_shrink") == 0 ||
		strcmp(key, "parameterization_forced") == 0 ||
		strcmp(key, "query_store") == 0)
		return value == 0;

	/* autovacuum creates and refreshes statistics in the background */
	if (strcmp(key, "auto_create_statistics") == 0 ||
		strcmp(key, "auto_update_statistics") == 0 ||
		strcmp(key, "auto_update_statistics_async") == 0)
		return value == 1 && guc_is_on("autovacuum") && guc_is_on("track_counts");

	if (strcmp(key, "page_verify") == 0)
		return (value == BBF_PAGE_VERIFY_CHECKSUM && DataChecksumsEnabled()) ||
			(value == BBF_PAGE_VERIFY_TORN_PAGE &&
			 (DataChecksumsEnabled() || guc_is_on("full_page_writes")));

	return false;
}

/*
 * Fetch the sysdatabases row of a database.  Returns NULL if there is no such
 * database.  The result is a syscache reference.
 */
static HeapTuple
search_database(const char *dbname)
{
	HeapTuple	tuple;

	tuple = SearchSysCache1(SYSDATABASENAME, CStringGetTextDatum(dbname));

	return HeapTupleIsValid(tuple) ? tuple : NULL;
}

static Jsonb *
properties_of(HeapTuple tuple, TupleDesc desc)
{
	bool		isnull;
	Datum		datum;
	char	   *str = NULL;

	datum = heap_getattr(tuple, Anum_sysdatabases_properties, desc, &isnull);
	if (!isnull)
		str = TextDatumGetCString(datum);
	if (str == NULL || str[0] == '\0')
		str = "{}";

	return DatumGetJsonbP(DirectFunctionCall1(jsonb_in, CStringGetDatum(str)));
}

int
bbf_get_db_option(const char *dbname, const char *key, int defval)
{
	Relation	rel;
	HeapTuple	tuple;
	JsonbValue	found;
	Jsonb	   *properties;
	int			result = defval;

	rel = table_open(sysdatabases_oid, AccessShareLock);
	tuple = search_database(dbname);
	if (tuple != NULL)
	{
		properties = properties_of(tuple, RelationGetDescr(rel));
		if (JB_ROOT_IS_OBJECT(properties) &&
			getKeyJsonValueFromContainer(&properties->root, key, strlen(key), &found) != NULL &&
			found.type == jbvNumeric)
			result = DatumGetInt32(DirectFunctionCall1(numeric_int4,
													   NumericGetDatum(found.val.numeric)));
		ReleaseSysCache(tuple);
	}
	table_close(rel, AccessShareLock);

	return result;
}

/*
 * Like SQL Server, do not tell apart a database that does not exist from one
 * the login may not alter.  Only the database owner and sysadmin may.
 */
static void
check_can_alter_database(const char *dbname)
{
	Oid			login = GetSessionUserId();

	if (DbidIsValid(get_db_id(dbname)) &&
		(has_privs_of_role(login, get_sysadmin_oid()) ||
		 strncmp(GetUserNameFromId(login, false), get_owner_of_db(dbname), NAMEDATALEN) == 0))
		return;

	ereport(ERROR,
			(errcode(ERRCODE_UNDEFINED_DATABASE),
			 errmsg("User does not have permission to alter database '%s', the database does not exist, or the database is not in a state that allows access checks.",
					dbname)));
}

/*
 * Compatibility level of a database created now.  SQL Server gives a new
 * database the level of the server (model database), so a server that reports
 * SQL Server 2022 must not report 120 for its new databases: drivers such as
 * mssql-jdbc in Keycloak refuse to start against "12.0".  The upstream
 * default (product_version 'default', 12.x) stores nothing, which
 * sys.databases reports as 120.
 */
int
bbf_server_compatibility_level(void)
{
	const char *version = GetConfigOption("babelfishpg_tds.product_version", true, false);
	int			major;

	if (version == NULL || pg_strcasecmp(version, "default") == 0)
		return 0;
	major = atoi(version);

	return major > 12 ? major * 10 : 0;
}

static void
check_compatibility_level(int level)
{
	const char *version = GetConfigOption("babelfishpg_tds.product_version", true, false);
	int			major;
	StringInfoData valid;

	if (version == NULL || pg_strcasecmp(version, "default") == 0)
		version = BABEL_COMPATIBILITY_VERSION;
	major = atoi(version);

	/* SQL Server accepts 100 up to the level of its own version */
	if (level % 10 == 0 && level >= 100 && level <= major * 10)
		return;

	initStringInfo(&valid);
	for (int l = 100; l <= major * 10; l += 10)
		appendStringInfo(&valid, "%s%d",
						 l == 100 ? "" : (l + 10 > major * 10 ? ", or " : ", "), l);

	ereport(ERROR,
			(errcode(ERRCODE_INVALID_PARAMETER_VALUE),
			 errmsg("Valid values of the database compatibility level are %s.",
					valid.data)));
}

/*
 * ereport(INFO) reaches PostgreSQL clients only, TDS clients need an info
 * token of their own.
 */
void
bbf_send_info(int number, const char *message)
{
	ereport(INFO, (errmsg_internal("%s", message)));

	if (*pltsql_protocol_plugin_ptr && (*pltsql_protocol_plugin_ptr)->send_info)
		((*pltsql_protocol_plugin_ptr)->send_info) (number, 1, 0, (char *) message, 0);
}

/* Tell the caller what a value that PostgreSQL does not act on means */
static void
report_record_only(const char *dbname, const char *key, int value)
{
	if (strcmp(key, "recovery_model") == 0)
		bbf_send_info(0,
					  psprintf("The recovery model of database '%s' is recorded as %s. PostgreSQL WAL settings are unchanged.",
							  dbname,
							  value == BBF_RECOVERY_SIMPLE ? "SIMPLE" :
							  value == BBF_RECOVERY_BULK_LOGGED ? "BULK_LOGGED" : "FULL"));
	else if (strcmp(key, "read_committed_snapshot") == 0)
		bbf_send_info(0,
					  "READ_COMMITTED_SNAPSHOT cannot be turned off in Babelfish. Row versioning stays on and sys.databases continues to report it as ON.");
	else if (strcmp(key, "allow_snapshot_isolation") == 0)
		bbf_send_info(0,
					  "ALLOW_SNAPSHOT_ISOLATION cannot be turned off in Babelfish. Snapshot isolation stays available and sys.databases continues to report it as ON.");
	else if (strcmp(key, "query_store") == 0)
		bbf_send_info(0,
					  "Query Store is not available in Babelfish. The option is ignored and is_query_store_on stays 0.");
	else if (strcmp(key, "compatibility_level") == 0)
		bbf_send_info(0,
					  psprintf("The compatibility level of database '%s' is recorded as %d. Babelfish behavior does not change.",
							  dbname, value));
	else
		bbf_send_info(0,
					  psprintf("The database option %s is only recorded in Babelfish and has no effect.",
							  asc_toupper(key, strlen(key))));
}

static bool
is_recorded(const char *key)
{
	return strcmp(key, "online") != 0 &&
		strcmp(key, "multi_user") != 0 &&
		strcmp(key, "read_write") != 0 &&
		strcmp(key, "read_committed_snapshot") != 0 &&
		strcmp(key, "allow_snapshot_isolation") != 0 &&
		strcmp(key, "query_store") != 0;
}

/* Store the options, replacing earlier values of the same ones */
static void
record_options(const char *dbname, List *options)
{
	Relation	rel;
	HeapTuple	cached;
	HeapTuple	tuple;
	Jsonb	   *old;
	JsonbParseState *state = NULL;
	JsonbIterator *it;
	JsonbIteratorToken token;
	JsonbValue	v;
	JsonbValue *result;
	Jsonb	   *merged;
	bool		skip = false;
	ListCell   *lc;
	Datum		values[SYSDATABASES_NUM_COLS] = {0};
	bool		nulls[SYSDATABASES_NUM_COLS] = {0};
	bool		replaces[SYSDATABASES_NUM_COLS] = {0};

	rel = table_open(sysdatabases_oid, RowExclusiveLock);
	cached = search_database(dbname);
	if (cached == NULL)
		elog(ERROR, "database \"%s\" does not exist", dbname);

	old = properties_of(cached, RelationGetDescr(rel));

	/* copy the keys that are not being set, then add the new values */
	pushJsonbValue(&state, WJB_BEGIN_OBJECT, NULL);
	it = JsonbIteratorInit(&old->root);
	while ((token = JsonbIteratorNext(&it, &v, true)) != WJB_DONE)
	{
		if (token == WJB_KEY)
		{
			skip = false;
			foreach(lc, options)
			{
				const char *key = ((DefElem *) lfirst(lc))->defname;

				if (v.val.string.len == strlen(key) &&
					memcmp(v.val.string.val, key, v.val.string.len) == 0)
					skip = true;
			}
			if (!skip)
				pushJsonbValue(&state, token, &v);
		}
		else if (token == WJB_VALUE && !skip)
			pushJsonbValue(&state, token, &v);
	}

	foreach(lc, options)
	{
		DefElem    *option = (DefElem *) lfirst(lc);
		int			value = intVal(option->arg);
		ListCell   *later;
		bool		superseded = false;

		/* the last of repeated options wins */
		for_each_cell(later, options, lnext(options, lc))
			if (strcmp(((DefElem *) lfirst(later))->defname, option->defname) == 0)
				superseded = true;

		if (superseded || !is_recorded(option->defname))
			continue;

		/* ON (INCREMENTAL = ON) is passed as 2, only ON is recorded */
		if (strcmp(option->defname, "auto_create_statistics") == 0 && value > 1)
			value = 1;

		v.type = jbvString;
		v.val.string.val = option->defname;
		v.val.string.len = strlen(option->defname);
		pushJsonbValue(&state, WJB_KEY, &v);

		v.type = jbvNumeric;
		v.val.numeric = int64_to_numeric(value);
		pushJsonbValue(&state, WJB_VALUE, &v);
	}
	result = pushJsonbValue(&state, WJB_END_OBJECT, NULL);
	merged = JsonbValueToJsonb(result);

	values[Anum_sysdatabases_properties - 1] =
		CStringGetTextDatum(JsonbToCString(NULL, &merged->root, VARSIZE(merged)));
	replaces[Anum_sysdatabases_properties - 1] = true;
	tuple = heap_modify_tuple(cached, RelationGetDescr(rel), values, nulls, replaces);
	CatalogTupleUpdate(rel, &tuple->t_self, tuple);

	heap_freetuple(tuple);
	ReleaseSysCache(cached);
	table_close(rel, RowExclusiveLock);

	CommandCounterIncrement();
}

void
bbf_alter_database_set(const char *dbname, List *options)
{
	bool		record = false;
	ListCell   *lc;

	check_can_alter_database(dbname);

	/* validate every option before changing anything */
	foreach(lc, options)
	{
		DefElem    *option = (DefElem *) lfirst(lc);
		int			value = intVal(option->arg);

		if (strcmp(option->defname, "compatibility_level") == 0)
			check_compatibility_level(value);
		else if (strcmp(option->defname, "page_verify") == 0 &&
				 value == BBF_PAGE_VERIFY_CHECKSUM && !DataChecksumsEnabled())
			ereport(ERROR,
					(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
					 errmsg("PAGE_VERIFY CHECKSUM cannot be set because data checksums are not enabled in this PostgreSQL cluster.")));
	}

	foreach(lc, options)
	{
		DefElem    *option = (DefElem *) lfirst(lc);
		const char *key = option->defname;
		int			value = intVal(option->arg);

		if (!bbf_db_option_is_truthful(key, value))
			report_record_only(dbname, key, value);
		record |= is_recorded(key);
	}

	if (record)
		record_options(dbname, options);
}

/*
 * A database that holds no object (the sysdatabases view that every new
 * database gets does not count) has nothing that depends on its collation,
 * so SQL Server lets it change (Gitea relies on this for its empty database).
 */
static bool
database_is_empty(const char *dbname)
{
	bool		empty;
	int			dbid = get_db_id(dbname);
	char	   *query;

	query = psprintf("SELECT 1 FROM sys.babelfish_namespace_ext e "
					 "JOIN pg_catalog.pg_namespace n ON n.nspname = e.nspname "
					 "WHERE e.dbid = %d AND (EXISTS (SELECT 1 FROM pg_catalog.pg_class c "
					 "WHERE c.relnamespace = n.oid AND c.relkind IN ('r','p','v','m','f','S','c') "
					 "AND NOT (c.relkind = 'v' AND c.relname = 'sysdatabases')) "
					 "OR EXISTS (SELECT 1 FROM pg_catalog.pg_proc p WHERE p.pronamespace = n.oid) "
					 "OR EXISTS (SELECT 1 FROM pg_catalog.pg_type t WHERE t.typnamespace = n.oid "
					 "AND t.typtype = 'd')) LIMIT 1", dbid);

	if (SPI_connect() != SPI_OK_CONNECT)
		elog(ERROR, "SPI_connect failed");
	if (SPI_execute(query, true, 1) != SPI_OK_SELECT)
		elog(ERROR, "could not look for the objects of database \"%s\"", dbname);
	empty = (SPI_processed == 0);
	SPI_finish();
	pfree(query);

	return empty;
}

/*
 * ALTER DATABASE ... COLLATE.  The collation the database already has is a
 * no-op.  Any other collation is recorded only when the database holds no
 * object; otherwise it would leave columns and indexes behind that were built
 * with the old one, which Babelfish cannot rebuild.
 */
void
bbf_alter_database_collate(const char *dbname, const char *collation)
{
	Relation	rel;
	HeapTuple	tuple;
	HeapTuple	newtuple;
	bool		isnull;
	Datum		current;
	const char *requested;
	Datum		values[SYSDATABASES_NUM_COLS] = {0};
	bool		nulls[SYSDATABASES_NUM_COLS] = {0};
	bool		replaces[SYSDATABASES_NUM_COLS] = {0};
	NameData	newname;
	bool		same;

	check_can_alter_database(dbname);

	requested = tsql_translate_tsql_collation_to_bbf_collation(collation);
	if (requested == NULL ||
		!OidIsValid(get_collation_oid(list_make2(makeString("sys"), makeString(pstrdup(requested))), true)))
		ereport(ERROR,
				(errcode(ERRCODE_UNDEFINED_OBJECT),
				 errmsg("Invalid collation '%s'.", collation)));

	rel = table_open(sysdatabases_oid, RowExclusiveLock);
	tuple = search_database(dbname);
	current = heap_getattr(tuple, Anum_sysdatabases_default_collation,
						   RelationGetDescr(rel), &isnull);
	same = !isnull && pg_strcasecmp(requested, NameStr(*DatumGetName(current))) == 0;

	if (!same)
	{
		if (!database_is_empty(dbname))
			ereport(ERROR,
					(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
					 errmsg("Changing the collation of database '%s' is not currently supported in Babelfish once the database contains objects.",
							dbname)));

		namestrcpy(&newname, requested);
		values[Anum_sysdatabases_default_collation - 1] = NameGetDatum(&newname);
		replaces[Anum_sysdatabases_default_collation - 1] = true;
		newtuple = heap_modify_tuple(tuple, RelationGetDescr(rel), values, nulls, replaces);
		CatalogTupleUpdate(rel, &newtuple->t_self, newtuple);
		heap_freetuple(newtuple);
	}

	ReleaseSysCache(tuple);
	table_close(rel, RowExclusiveLock);

	if (!same)
	{
		CommandCounterIncrement();
		if (pg_strcasecmp(dbname, get_cur_db_name()) == 0)
			set_db_collation_internal(dbname);
	}
}
