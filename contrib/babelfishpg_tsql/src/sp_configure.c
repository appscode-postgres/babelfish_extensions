/*-------------------------------------------------------------------------
 *
 * sp_configure.c
 *	  sp_configure and RECONFIGURE
 *
 * Server options are kept in sys.babelfish_configurations: "value" is SQL
 * Server's config_value and "value_in_use" its run_value.  None of them
 * changes how PostgreSQL runs.  Tuning options are simply recorded.  Values
 * that would turn on something Babelfish does not have are rejected unless
 * escape_hatch_sp_configure is 'ignore'.
 *
 *-------------------------------------------------------------------------
 */
#include "postgres.h"

#include "access/xact.h"
#include "catalog/pg_authid.h"
#include "catalog/pg_type.h"
#include "executor/spi.h"
#include "fmgr.h"
#include "miscadmin.h"
#include "utils/acl.h"
#include "utils/builtins.h"
#include "utils/formatting.h"

#include "catalog.h"
#include "guc.h"
#include "pltsql.h"
#include "rolecmds.h"
#include "db_options.h"
#include "sp_configure.h"

PG_FUNCTION_INFO_V1(babelfish_sp_configure_name);
PG_FUNCTION_INFO_V1(babelfish_sp_configure_set);

#define CONFIG_USER_CONNECTIONS		103
#define CONFIG_SHOW_ADVANCED		518

typedef enum ConfigKind
{
	CONFIG_TUNING,				/* recorded, no effect */
	CONFIG_FEATURE,				/* only 0 is true of Babelfish */
	CONFIG_KEEP_ON,				/* only 1 is true of Babelfish */
	CONFIG_ANY,					/* any value is true of Babelfish */
	CONFIG_MAX_CONNECTIONS,		/* only the current value is true */
	CONFIG_FIXED				/* cannot be changed */
} ConfigKind;

static const struct
{
	int			id;
	ConfigKind	kind;
}			config_kinds[] =
{
	{CONFIG_SHOW_ADVANCED, CONFIG_ANY},
	{117, CONFIG_ANY},			/* remote access */
	{109, CONFIG_TUNING},		/* fill factor (%) */
	{1538, CONFIG_TUNING},		/* cost threshold for parallelism */
	{1539, CONFIG_TUNING},		/* max degree of parallelism */
	{1543, CONFIG_TUNING},		/* min server memory (MB) */
	{1544, CONFIG_TUNING},		/* max server memory (MB) */
	{1579, CONFIG_TUNING},		/* backup compression default */
	{1581, CONFIG_TUNING},		/* optimize for ad hoc workloads */
	{1562, CONFIG_FEATURE},		/* clr enabled */
	{1576, CONFIG_FEATURE},		/* remote admin connections */
	{16384, CONFIG_FEATURE},	/* Agent XPs */
	{16386, CONFIG_FEATURE},	/* Database Mail XPs */
	{16388, CONFIG_FEATURE},	/* Ole Automation Procedures */
	{16390, CONFIG_FEATURE},	/* xp_cmdshell */
	{16391, CONFIG_FEATURE},	/* Ad Hoc Distributed Queries */
	{16393, CONFIG_FEATURE},	/* contained database authentication */
	{1587, CONFIG_KEEP_ON},		/* clr strict security */
	{CONFIG_USER_CONNECTIONS, CONFIG_MAX_CONNECTIONS},
};

typedef struct ConfigOption
{
	int			id;
	char	   *name;
	int			minimum;
	int			maximum;
	int			value;
	int			value_in_use;
	bool		is_advanced;
} ConfigOption;

static ConfigKind
config_kind(int id)
{
	for (int i = 0; i < lengthof(config_kinds); i++)
		if (config_kinds[i].id == id)
			return config_kinds[i].kind;
	return CONFIG_FIXED;
}

/*
 * Find the one option a name stands for, as sp_configure does: an exact name,
 * or else any part of a name that only one option has.  Advanced options are
 * not there unless 'show advanced options' is in effect.  The result is
 * allocated in the caller's memory context.
 */
static ConfigOption *
find_option(const char *name)
{
	const char *query =
		"SELECT configuration_id, CAST(name AS pg_catalog.text), "
		"CAST(minimum AS pg_catalog.int4), CAST(maximum AS pg_catalog.int4), "
		"CAST(value AS pg_catalog.int4), CAST(value_in_use AS pg_catalog.int4), "
		"CAST(is_advanced AS pg_catalog.int4) FROM sys.configurations";
	ConfigOption *result = (ConfigOption *) palloc0(sizeof(ConfigOption));
	MemoryContext caller = CurrentMemoryContext;
	char	   *wanted;
	int			len;
	bool		show_advanced = false;
	int			matches = 0;
	int			found = -1;

	wanted = asc_tolower(name, strlen(name));
	len = strlen(wanted);
	while (len > 0 && wanted[len - 1] == ' ')
		wanted[--len] = '\0';

	if (SPI_connect() != SPI_OK_CONNECT)
		elog(ERROR, "SPI_connect failed");
	if (SPI_execute(query, true, 0) != SPI_OK_SELECT)
		elog(ERROR, "could not read sys.configurations");

#define COLUMN(row, col, isnull) \
	SPI_getbinval(SPI_tuptable->vals[row], SPI_tuptable->tupdesc, col, isnull)

	for (int i = 0; i < SPI_processed; i++)
	{
		bool		isnull;

		if (DatumGetInt32(COLUMN(i, 1, &isnull)) == CONFIG_SHOW_ADVANCED)
			show_advanced = DatumGetInt32(COLUMN(i, 6, &isnull)) == 1;
	}

	for (int i = 0; len > 0 && i < SPI_processed; i++)
	{
		bool		isnull;
		char	   *candidate;

		if (!show_advanced && DatumGetInt32(COLUMN(i, 7, &isnull)) == 1)
			continue;

		candidate = TextDatumGetCString(COLUMN(i, 2, &isnull));
		candidate = asc_tolower(candidate, strlen(candidate));
		if (strcmp(candidate, wanted) == 0)
		{
			matches = 1;
			found = i;
			break;
		}
		if (strstr(candidate, wanted) != NULL)
		{
			matches++;
			found = i;
		}
	}

	if (matches == 0)
		ereport(ERROR,
				(errcode(ERRCODE_UNDEFINED_OBJECT),
				 errmsg("The configuration option '%s' does not exist, or it may be an advanced option.",
						name)));
	if (matches > 1)
		ereport(ERROR,
				(errcode(ERRCODE_AMBIGUOUS_PARAMETER),
				 errmsg("The configuration option '%s' is not unique.", name)));

	{
		bool		isnull;

		result->id = DatumGetInt32(COLUMN(found, 1, &isnull));
		result->name = MemoryContextStrdup(caller,
										   TextDatumGetCString(COLUMN(found, 2, &isnull)));
		result->minimum = DatumGetInt32(COLUMN(found, 3, &isnull));
		result->maximum = DatumGetInt32(COLUMN(found, 4, &isnull));
		result->value = DatumGetInt32(COLUMN(found, 5, &isnull));
		result->value_in_use = DatumGetInt32(COLUMN(found, 6, &isnull));
		result->is_advanced = DatumGetInt32(COLUMN(found, 7, &isnull)) == 1;
	}
#undef COLUMN

	SPI_finish();
	return result;
}

/* Run one statement on the catalog, which only the system may write */
static void
update_configurations(const char *query, int nargs, Datum *args)
{
	Oid			types[2] = {INT4OID, INT4OID};
	Oid			save_userid;
	int			save_sec_context;

	GetUserIdAndSecContext(&save_userid, &save_sec_context);
	PG_TRY();
	{
		SetUserIdAndSecContext(BOOTSTRAP_SUPERUSERID,
							   save_sec_context | SECURITY_LOCAL_USERID_CHANGE);
		if (SPI_connect() != SPI_OK_CONNECT)
			elog(ERROR, "SPI_connect failed");
		if (SPI_execute_with_args(query, nargs, types, args, NULL, false, 0) != SPI_OK_UPDATE)
			elog(ERROR, "could not update sys.babelfish_configurations");
		SPI_finish();
	}
	PG_FINALLY();
	{
		SetUserIdAndSecContext(save_userid, save_sec_context);
	}
	PG_END_TRY();
}

Datum
babelfish_sp_configure_name(PG_FUNCTION_ARGS)
{
	ConfigOption *option;

	if (PG_ARGISNULL(0))
		PG_RETURN_NULL();

	option = find_option(text_to_cstring(PG_GETARG_TEXT_PP(0)));

	PG_RETURN_TEXT_P(cstring_to_text(option->name));
}

Datum
babelfish_sp_configure_set(PG_FUNCTION_ARGS)
{
	ConfigOption *option;
	const char *name;
	int			value;
	ConfigKind	kind;
	bool		truthful;
	Datum		args[2];

	if (PG_ARGISNULL(0) || PG_ARGISNULL(1))
		ereport(ERROR,
				(errcode(ERRCODE_UNDEFINED_OBJECT),
				 errmsg("The configuration option '%s' does not exist, or it may be an advanced option.",
						"(null)")));
	name = text_to_cstring(PG_GETARG_TEXT_PP(0));
	value = PG_GETARG_INT32(1);

	if (!has_privs_of_role(GetSessionUserId(), get_sysadmin_oid()))
		ereport(ERROR,
				(errcode(ERRCODE_INSUFFICIENT_PRIVILEGE),
				 errmsg("User does not have permission to perform this action.")));

	if (IsTransactionBlockActive())
		ereport(ERROR,
				(errcode(ERRCODE_ACTIVE_SQL_TRANSACTION),
				 errmsg("The procedure 'sys.sp_configure' cannot be executed within a transaction.")));

	option = find_option(name);

	if (value < option->minimum || value > option->maximum)
		ereport(ERROR,
				(errcode(ERRCODE_INVALID_PARAMETER_VALUE),
				 errmsg("'%d' is not a valid value for configuration option '%s'.",
						value, option->name)));

	kind = config_kind(option->id);
	switch (kind)
	{
		case CONFIG_ANY:
		case CONFIG_TUNING:
			truthful = true;
			break;
		case CONFIG_FEATURE:
			truthful = value == 0;
			break;
		case CONFIG_KEEP_ON:
			truthful = value == 1;
			break;
		case CONFIG_MAX_CONNECTIONS:
			truthful = value == option->value_in_use;
			break;
		default:
			/* setting the value that is in effect changes nothing */
			if (value != option->value_in_use)
				ereport(ERROR,
						(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
						 errmsg("Changing configuration option '%s' is not currently supported in Babelfish.",
								option->name)));
			truthful = true;
			break;
	}

	if (!truthful && escape_hatch_sp_configure != EH_IGNORE)
		ereport(ERROR,
				(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
				 errmsg("Configuration option '%s' cannot be set to %d because Babelfish does not provide that behavior. Set babelfishpg_tsql.escape_hatch_sp_configure to 'ignore' to record the value.",
						option->name, value)));

	if (kind != CONFIG_FIXED)
	{
		args[0] = Int32GetDatum(value);
		args[1] = Int32GetDatum(option->id);
		update_configurations("UPDATE sys.babelfish_configurations SET value = CAST($1 AS sys.sql_variant) WHERE configuration_id = $2",
							  2, args);
	}

	bbf_send_info(15457,
				  psprintf("Configuration option '%s' changed from %d to %d. Run the RECONFIGURE statement to install.",
						  option->name, option->value, value));
	if (!truthful)
		bbf_send_info(0,
					  psprintf("The feature controlled by configuration option '%s' is not available in Babelfish. The value is only recorded.",
							  option->name));
	else if (kind == CONFIG_TUNING)
		bbf_send_info(0,
					  psprintf("Configuration option '%s' is only recorded in Babelfish and has no effect.",
							  option->name));

	PG_RETURN_INT32(0);
}

/*
 * RECONFIGURE: config_value becomes run_value.  'user connections' is left
 * out, its run_value always is PostgreSQL's max_connections.
 */
void
bbf_reconfigure(void)
{
	Datum		args[1];

	if (!has_privs_of_role(GetSessionUserId(), get_sysadmin_oid()))
		ereport(ERROR,
				(errcode(ERRCODE_INSUFFICIENT_PRIVILEGE),
				 errmsg("You do not have permission to run the RECONFIGURE statement.")));

	if (IsTransactionBlockActive())
		ereport(ERROR,
				(errcode(ERRCODE_ACTIVE_SQL_TRANSACTION),
				 errmsg("CONFIG statement cannot be used inside a user transaction.")));

	args[0] = Int32GetDatum(CONFIG_USER_CONNECTIONS);
	update_configurations("UPDATE sys.babelfish_configurations SET value_in_use = value WHERE configuration_id <> $1",
						  1, args);
}
