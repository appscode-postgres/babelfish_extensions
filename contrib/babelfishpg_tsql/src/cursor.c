#include "postgres.h"

#include "access/printtup.h"
#include "access/xact.h"
#include "catalog/namespace.h"
#include "catalog/pg_proc.h"
#include "catalog/pg_type.h"
#include "executor/spi.h"
#include "libpq/libpq-be.h"
#include "miscadmin.h"
#include "nodes/nodeFuncs.h"
#include "parser/parse_expr.h"
#include "utils/builtins.h"
#include "utils/lsyscache.h"
#include "utils/memutils.h"
#include "utils/resowner.h"
#include "utils/snapmgr.h"
#include "utils/syscache.h"
#include "utils/tuplestore.h"

#include "pltsql.h"
#include "pltsql-2.h"

extern PLtsql_execstate *get_current_tsql_estate(void);
extern void assign_text_var(PLtsql_execstate *estate, PLtsql_var *var, const char *str);

#define get_eval_mcontext(estate) ((estate)->eval_econtext->ecxt_per_tuple_memory)

/* cursor handle */
const uint32 CURSOR_HANDLE_INVALID = 0xABCDEF0; /* magic number used in T-SQL */
static uint32 current_cursor_handle;
uint32		get_next_cursor_handle(void);

const uint32 CURSOR_PREPARED_HANDLE_START = 1073741824;
const uint32 CURSOR_PREPARED_HANDLE_INVALID = 0xFFFFFFFF;
static int	current_cursor_prepared_handle;
uint32		get_next_cursor_prepared_handle(void);


/* sp_cursor parameter handling */
static lookup_param_hook_type prev_lookup_param_hook;
static List *sp_cursor_params = NIL;
static List *sp_cursor_param_typmods = NIL;

static Node *sp_cursor_find_param(ParseState *pstate, ColumnRef *cref);

void		enable_sp_cursor_find_param_hook(void);
void		disable_sp_cursor_find_param_hook(void);
void		add_sp_cursor_param(char *name, int32 typmod);
void		reset_sp_cursor_params(void);

/* A variable that the query of a cursor uses */
typedef struct CursorParam
{
	char	   *name;
	int			paramid;
	Oid			type;
	int32		typmod;
	Oid			collation;
} CursorParam;

/*
 * What a cursor of the language needs to live on its own.  The variable that
 * belongs to its name is gone when the procedure that declared it has returned,
 * and a GLOBAL cursor, or one that a cursor variable refers to, can still be
 * opened after that.
 */
typedef struct CursorDef
{
	MemoryContext cxt;			/* holds all of this */
	char	   *refname;		/* the name in the DECLARE, or the variable */
	bool		global;			/* can be found by its name everywhere */
	bool		local;			/* can be found by its name in its procedure */
	char	   *query;
	RawParseMode parse_mode;
	char	   *search_path;	/* to look up the tables of the query with */
	ParamListInfo params;		/* the variables have the values they had at
								 * the DECLARE, as in SQL Server */
	int			nvars;
	CursorParam *vars;
	int			ncolumns;
	List	   *temp_rels;		/* temporary tables and table variables */
	bool		check_temp_rels;	/* some of them may be gone */
	bool		reads_inserted; /* or deleted, gone when the trigger ends */
	SPIPlanPtr	plan;			/* made when it is opened by another procedure
								 * than the one that declared it */
	uint64		declared_by;	/* its expression can be used by this one */
	uint64		opened_by;		/* the portal uses the query environment of
								 * this one */
	uint64		owner;			/* if this one fails the cursor goes with it */
	bool		in_transaction; /* opened in the current transaction */
} CursorDef;

/* cursor information hashtab */
typedef struct cursorhashent
{
	char		curname[NAMEDATALEN + 1];
	PLtsql_expr *explicit_expr;
	uint32		cursor_options;
	int16		fetch_status;
	int16		last_operation;
	uint64		row_count;
	int32		cursor_handle;
	bool		api_cursor;		/* only used in cursor_list now. can be
								 * deprecated once we supprot global cursor */
	TupleDesc	tupdesc;
	Tuplestorestate *fetch_buffer;
	char	   *textptr_only_bitmap;
	CursorDef  *def;			/* NULL for an api cursor */
} CursorHashEnt;

static HTAB *CursorHashTable = NULL;

typedef struct CursorPreparedHandleHashEnt
{
	uint32		handle;
	SPIPlanPtr	plan;
	int			cursor_options;
	int32	   *argtypmods;		/* declared typmods of the parameters */
} CursorPreparedHandleHashEnt;

static HTAB *CursorPreparedHandleHashTable = NULL;

static MemoryContext CursorHashtabContext = NULL;

/* the cursors that are not api cursors, the newest last */
static List *language_cursors = NIL;
static uint64 cursor_serial = 0;

/* cursor hashtab operations */
void		pltsql_create_cursor_htab(void);
CursorHashEnt *pltsql_insert_cursor_entry(char *curname, PLtsql_expr *explicit_expr, int cursor_options, int *cursor_handle);
void		pltsql_delete_cursor_entry(char *curname, bool missing_ok);
void		pltsql_get_cursor_definition(char *curname, PLtsql_expr **explicit_expr, int *cursor_options);
void		pltsql_update_cursor_fetch_status(char *curname, int fetch_status);
void		pltsql_update_cursor_row_count(char *curname, int64 row_count);
void		pltsql_update_cursor_last_operation(char *curname, int last_operation);


bool		is_cursor_datatype(Oid oid);
static Oid	tsql_cursor_oid = InvalidOid;
static Oid	lookup_tsql_cursor_oid(void);

/* keep the name of last opened cursor name for @@cursor_rows */
static char last_opened_cursor[NAMEDATALEN + 1];

/* implementation function shared between cursor functions and procedures */
static CursorHashEnt *find_global_cursor(const char *name);
static void destroy_cursor(CursorHashEnt *hentry);
static int	cursor_status_impl(PLtsql_var *var);
static int	cursor_status_impl2(const char *curname);
static int	cursor_rows_impl(const char *curname);
static int	cursor_column_count_impl(const char *curname);

static int	execute_sp_cursoropen_common(int *stmt_handle, int *cursor_handle, const char *stmt, int *pscrollopt, int *pccopt, int *row_count, int nparams, int nBindParams, Oid *boundParamsOidList, Datum *values, const char *nulls, bool prepare, bool save_plan, bool execute);
static void validate_sp_cursor_params(int opttype, int rownum, const char *tablename, List *values);
static int	validate_and_get_sp_cursoropen_params(int scrollopt, int ccopt);
static void validate_and_get_sp_cursorfetch_params(int *fetchtype_in, int *rownum_in, int *nrows_in, int *fetchtype_out, int *rownum_out, int *nrows_out);
static void validate_sp_cursoroption_params(int code, int value);

/* cursor functions and procedures */
PG_FUNCTION_INFO_V1(cursor_rows);
PG_FUNCTION_INFO_V1(cursor_status);
PG_FUNCTION_INFO_V1(cursor_list);

PG_FUNCTION_INFO_V1(init_tsql_cursor_hash_tab);

/* helper function for debugging/testing */
PG_FUNCTION_INFO_V1(pltsql_cursor_show_textptr_only_column_indexes);
PG_FUNCTION_INFO_V1(pltsql_get_last_cursor_handle);
PG_FUNCTION_INFO_V1(pltsql_get_last_stmt_handle);

/* Start of implementation */
uint32
get_next_cursor_handle()
{
	char		curname[NAMEDATALEN];
	uint32		old_handle = current_cursor_handle;

	while (true)
	{
		++current_cursor_handle;
		if (current_cursor_handle == CURSOR_HANDLE_INVALID)
			++current_cursor_handle;
		if (unlikely(current_cursor_handle == old_handle))
			elog(ERROR, "out of sp cursor handles");
		snprintf(curname, NAMEDATALEN, "%u", current_cursor_handle);
		if (hash_search(CursorHashTable, curname, HASH_FIND, NULL) == NULL)
			break;				/* found */
	}
	return current_cursor_handle;
}

uint32
get_next_cursor_prepared_handle()
{
	uint32		old_handle = current_cursor_prepared_handle;

	while (true)
	{
		++current_cursor_prepared_handle;
		if (current_cursor_prepared_handle == CURSOR_PREPARED_HANDLE_INVALID)
			++current_cursor_prepared_handle;
		if (unlikely(current_cursor_prepared_handle == old_handle))
			elog(ERROR, "out of sp cursor prepared handles");
		if (hash_search(CursorPreparedHandleHashTable, &current_cursor_prepared_handle, HASH_FIND, NULL) == NULL)
			break;				/* found */
	}

	return current_cursor_prepared_handle;
}

bool
is_cursor_datatype(Oid oid)
{
	if (oid == REFCURSOROID)
		return true;

	if (tsql_cursor_oid == InvalidOid)
		tsql_cursor_oid = lookup_tsql_cursor_oid();

	return tsql_cursor_oid == oid;
}

static Oid
lookup_tsql_cursor_oid()
{
	Oid			nspoid;
	Oid			typoid;

	nspoid = get_namespace_oid("sys", true);
	if (nspoid == InvalidOid)
		return InvalidOid;

	typoid = GetSysCacheOid2(TYPENAMENSP, Anum_pg_type_oid, CStringGetDatum("cursor"), ObjectIdGetDatum(nspoid));
	return typoid;
}

/*
 * The cursors of the language.
 *
 * DECLARE and SET @v = CURSOR make an entry in the hash table.  Its key is a
 * generated name, which is also the name of the portal when the cursor is open
 * and the value of the variables that refer to it.  Three things can refer to
 * an entry, and when the last of them is gone so is the cursor:
 *
 *	- the name of a LOCAL cursor: the variable (isconst) that the compiler makes
 *	  for each cursor name in a procedure, until DEALLOCATE or the end of the
 *	  procedure,
 *	- the name of a GLOBAL cursor (def->global), until DEALLOCATE, the end of
 *	  the connection, or an error that ends the procedure that declared it or
 *	  one of its callers,
 *	- cursor variables.  These are not counted, there are too many ways to set
 *	  a variable.  They are looked for in the procedures being run.
 */

/* The portal of an open cursor */
Portal
pltsql_find_cursor_portal(const char *curname)
{
	Portal		portal = SPI_cursor_find(curname);

	/* After an error while it was fetching a row it is of no use any more */
	if (portal && portal->status == PORTAL_FAILED)
	{
		if (portal->portalPinned)
			UnpinPortal(portal);
		portal->autoHeld = false;
		SPI_cursor_close(portal);
		return NULL;
	}
	return portal;
}

/*
 * After a savepoint is rolled back because of an error: a cursor that was
 * fetching then is of no use, and as it is still pinned the next COMMIT or
 * ROLLBACK would try to hold it.
 */
void
pltsql_drop_failed_cursors(void)
{
	HASH_SEQ_STATUS hash_seq;
	CursorHashEnt *hentry;

	if (CursorHashTable == NULL)
		return;
	hash_seq_init(&hash_seq, CursorHashTable);
	while ((hentry = hash_seq_search(&hash_seq)) != NULL)
		(void) pltsql_find_cursor_portal(hentry->curname);
}

/*
 * Before the transaction is rolled back because of an error: the open cursors
 * stay.  If the error came from one of them, that one does not.
 */
void
pltsql_hold_cursors_after_error(void)
{
	HASH_SEQ_STATUS hash_seq;
	CursorHashEnt *hentry;

	hash_seq_init(&hash_seq, CursorHashTable);
	while ((hentry = hash_seq_search(&hash_seq)) != NULL)
	{
		Portal		portal = SPI_cursor_find(hentry->curname);

		if (portal && portal->portalPinned && !portal->autoHeld && portal->status != PORTAL_READY)
			UnpinPortal(portal);
	}
	HoldPinnedPortals();
}

/* Find the entry of a cursor.  NULL for a portal made by something else */
static CursorHashEnt *
find_cursor_entry(const char *curname)
{
	CursorHashEnt *hentry = (CursorHashEnt *) hash_search(CursorHashTable, curname, HASH_FIND, NULL);

	return (hentry && hentry->def) ? hentry : NULL;
}

static void
close_cursor_portal(const char *curname)
{
	Portal		portal = pltsql_find_cursor_portal(curname);

	if (portal == NULL)
		return;
	if (portal->portalPinned)
		UnpinPortal(portal);
	SPI_cursor_close(portal);
}

static void
destroy_cursor(CursorHashEnt *hentry)
{
	CursorDef  *def = hentry->def;

	close_cursor_portal(hentry->curname);
	if (def->plan)
		SPI_freeplan(def->plan);
	language_cursors = list_delete_ptr(language_cursors, hentry);
	pltsql_delete_cursor_entry(hentry->curname, false);
	MemoryContextDelete(def->cxt);
}

/* Is there a cursor variable that refers to it, other than in this estate? */
static bool
is_cursor_referenced(const char *curname, PLtsql_execstate *except)
{
	size_t		len = strlen(curname);

	for (PLExecStateCallStack *cur = exec_state_call_stack; cur != NULL; cur = cur->next)
	{
		PLtsql_execstate *estate = cur->estate;

		if (estate == NULL || estate == except)
			continue;
		for (int i = 0; i < estate->ndatums; i++)
		{
			PLtsql_var *var = (PLtsql_var *) estate->datums[i];
			text	   *value;

			if (var == NULL || var->dtype != PLTSQL_DTYPE_VAR || var->isnull || var->isconst ||
				!is_cursor_datatype(var->datatype->typoid))
				continue;
			value = DatumGetTextPP(var->value);
			if (VARSIZE_ANY_EXHDR(value) == len && memcmp(VARDATA_ANY(value), curname, len) == 0)
				return true;
		}
	}
	return false;
}

/*
 * Drop the cursors that nothing refers to.  A variable that gets another value
 * leaves one behind, so this is done before a new one is made: a loop has no
 * more than one of them.
 */
static void
drop_orphaned_cursors(void)
{
	for (int i = list_length(language_cursors) - 1; i >= 0; i--)
	{
		CursorHashEnt *hentry = (CursorHashEnt *) list_nth(language_cursors, i);

		if (!hentry->def->global && !hentry->def->local &&
			!is_cursor_referenced(hentry->curname, NULL))
			destroy_cursor(hentry);
	}
}

/*
 * A cursor goes with the temporary tables that it reads, when they go because
 * the procedure or batch that made them has ended.  Only a STATIC one that is
 * open has its own copy of the rows.
 */
static void
drop_cursors_of_dropped_tables(void)
{
	for (int i = list_length(language_cursors) - 1; i >= 0; i--)
	{
		CursorHashEnt *hentry = (CursorHashEnt *) list_nth(language_cursors, i);
		CursorDef  *def = hentry->def;
		ListCell   *lc;

		if (!def->check_temp_rels)
			continue;
		def->check_temp_rels = false;
		if ((hentry->cursor_options & TSQL_CURSOR_OPT_STATIC) != 0 &&
			pltsql_find_cursor_portal(hentry->curname) != NULL)
			continue;
		foreach(lc, def->temp_rels)
		{
			if (!SearchSysCacheExists1(RELOID, ObjectIdGetDatum(lfirst_oid(lc))))
			{
				destroy_cursor(hentry);
				break;
			}
		}
	}
}

static CursorHashEnt *
find_global_cursor(const char *name)
{
	ListCell   *lc;

	drop_cursors_of_dropped_tables();
	foreach(lc, language_cursors)
	{
		CursorHashEnt *hentry = (CursorHashEnt *) lfirst(lc);

		if (hentry->def->global && pg_strcasecmp(hentry->def->refname, name) == 0)
			return hentry;
	}
	return NULL;
}

/* In a function all cursors are LOCAL */
static bool
only_local_cursors(PLtsql_execstate *estate)
{
	return estate->func->fn_prokind == PROKIND_FUNCTION &&
		estate->func->fn_is_trigger == PLTSQL_NOT_TRIGGER &&
		strcmp(estate->func->fn_signature, "inline_code_block") != 0;
}

/* Does the query read inserted or deleted? */
static bool
reads_transition_table(Node *node, void *context)
{
	if (node == NULL)
		return false;
	if (IsA(node, RangeTblEntry))
		return ((RangeTblEntry *) node)->rtekind == RTE_NAMEDTUPLESTORE;
	if (IsA(node, Query))
		return query_tree_walker((Query *) node, reads_transition_table, context, QTW_EXAMINE_RTES_BEFORE);
	return expression_tree_walker(node, reads_transition_table, context);
}

static void
add_cursor_def(CursorHashEnt *hentry, CursorDef *def)
{
	MemoryContext oldcontext = MemoryContextSwitchTo(CursorHashtabContext);

	hentry->def = def;
	language_cursors = lappend(language_cursors, hentry);
	MemoryContextSetParent(def->cxt, CursorHashtabContext);
	MemoryContextSwitchTo(oldcontext);
}

/* Make a cursor and return its entry, which nothing refers to yet */
static CursorHashEnt *
create_cursor(PLtsql_execstate *estate, const char *refname, PLtsql_expr *expr, int cursor_options)
{
	static uint64 cursor_number = 0;
	CursorHashEnt *hentry;
	CursorDef  *def;
	MemoryContext cxt;
	MemoryContext oldcontext;
	ParamListInfo params;
	char		curname[NAMEDATALEN];
	int			dno = -1;
	ListCell   *lc;

	drop_cursors_of_dropped_tables();
	drop_orphaned_cursors();

	/* This is also where SQL Server finds out that a table does not exist */
	if (expr->plan == NULL)
		exec_prepare_plan(estate, expr, cursor_options, true);
	params = pltsql_setup_param_list(estate, expr);

	/*
	 * A plan kept from an earlier call still names the table variables and
	 * temporary tables of that call.  This analyzes it again if it has to.
	 */
	foreach(lc, SPI_plan_get_plan_sources(expr->plan))
		(void) CachedPlanGetTargetList((CachedPlanSource *) lfirst(lc), NULL);

	cxt = AllocSetContextCreate(CurrentMemoryContext, "PLtsql cursor", ALLOCSET_SMALL_SIZES);
	oldcontext = MemoryContextSwitchTo(cxt);
	def = palloc0(sizeof(CursorDef));
	def->cxt = cxt;
	def->refname = pstrdup(refname);
	def->query = pstrdup(expr->query);
	def->parse_mode = RAW_PARSE_DEFAULT;
	def->search_path = pstrdup(namespace_search_path);
	def->params = copyParamList(params);
	def->vars = palloc0(sizeof(CursorParam) * (bms_num_members(expr->paramnos) + 1));
	while ((dno = bms_next_member(expr->paramnos, dno)) >= 0)
	{
		PLtsql_variable *var = (PLtsql_variable *) estate->datums[dno];
		CursorParam *cp = &def->vars[def->nvars];

		if (var->dtype != PLTSQL_DTYPE_VAR)
			continue;
		cp->name = pstrdup(var->refname);
		cp->paramid = dno + 1;
		pltsql_exec_get_datum_type_info(estate, (PLtsql_datum *) var, &cp->type, &cp->typmod, &cp->collation);
		def->nvars++;
	}
	foreach(lc, SPI_plan_get_plan_sources(expr->plan))
	{
		CachedPlanSource *source = (CachedPlanSource *) lfirst(lc);
		ListCell   *lr;

		if (estate->trigdata != NULL &&
			reads_transition_table((Node *) linitial(source->query_list), NULL))
			def->reads_inserted = true;
		if (source->resultDesc)
			def->ncolumns = source->resultDesc->natts;
		foreach(lr, source->relationOids)
			if (get_rel_persistence(lfirst_oid(lr)) == RELPERSISTENCE_TEMP)
				def->temp_rels = lappend_oid(def->temp_rels, lfirst_oid(lr));
	}
	def->declared_by = def->owner = estate->cursor_owner;

	/* Something readable is in the error messages of the engine */
	snprintf(curname, NAMEDATALEN, "%.*s##sys_gen##" UINT64_FORMAT,
			 pg_mbcliplen(refname, strlen(refname), 30), refname, ++cursor_number);

	MemoryContextSwitchTo(oldcontext);
	add_cursor_def(hentry = pltsql_insert_cursor_entry(curname, expr, cursor_options, NULL), def);

	return hentry;
}

/*
 * A portal that came in the variable and is not from here, like that of
 * sp_cursor_list: now it is a cursor too, which stays open when a statement
 * commits and is gone when nothing refers to it.
 */
static CursorHashEnt *
adopt_portal(PLtsql_execstate *estate, PLtsql_var *var, Portal portal)
{
	MemoryContext cxt = AllocSetContextCreate(CurrentMemoryContext, "PLtsql cursor", ALLOCSET_SMALL_SIZES);
	CursorDef  *def = MemoryContextAllocZero(cxt, sizeof(CursorDef));
	CursorHashEnt *hentry;

	def->cxt = cxt;
	def->refname = MemoryContextStrdup(cxt, var->refname);
	def->owner = def->opened_by = estate->cursor_owner;
	def->ncolumns = portal->tupDesc ? portal->tupDesc->natts : -1;
	hentry = pltsql_insert_cursor_entry(pstrdup(portal->name), NULL, portal->cursorOptions, NULL);
	add_cursor_def(hentry, def);

	/* the query environment was that of the procedure that has returned */
	portal->queryEnv = NULL;
	if (!portal->portalPinned)
		PinPortal(portal);
	return hentry;
}

/* DECLARE name CURSOR FOR ... */
void
pltsql_declare_cursor(PLtsql_execstate *estate, PLtsql_var *var, PLtsql_expr *explicit_expr, int cursor_options)
{
	bool		global = (cursor_options & TSQL_CURSOR_OPT_LOCAL) == 0 &&
		!only_local_cursors(estate);
	CursorHashEnt *hentry;

	if (var->refname[0] == '@')
		global = false;
	if (global ? find_global_cursor(var->refname) != NULL : !var->isnull)
		ereport(ERROR,
				(errcode(ERRCODE_DUPLICATE_CURSOR),
				 errmsg("A cursor with the name '%s' already exists.", var->refname)));

	hentry = create_cursor(estate, var->refname, explicit_expr, cursor_options);
	if (global)
		hentry->def->global = true;
	else
	{
		hentry->def->local = true;
		assign_text_var(estate, var, hentry->curname);
	}
}

/*
 * SET @v = CURSOR FOR ...: source has the query.
 * SET @v = name: a name that does not exist sets it to NULL.
 */
void
pltsql_set_cursor_variable(PLtsql_execstate *estate, PLtsql_var *var, PLtsql_var *source)
{
	char	   *curname;

	if (source->cursor_options & PGTSQL_CURSOR_ANONYMOUS)
		curname = create_cursor(estate, var->refname, source->cursor_explicit_expr,
								source->cursor_options & ~PGTSQL_CURSOR_ANONYMOUS)->curname;
	else
		curname = pltsql_find_cursor(estate, source, false, true);

	if (curname)
		assign_text_var(estate, var, curname);
	else
		assign_simple_var(estate, var, (Datum) 0, true, false);
}

/*
 * The name of the portal for what OPEN, FETCH, CLOSE and DEALLOCATE name: a
 * cursor variable, or a cursor, where a LOCAL one hides a GLOBAL one.  The
 * result is valid until the variable changes or the cursor goes.
 */
char *
pltsql_find_cursor(PLtsql_execstate *estate, PLtsql_var *var, bool global, bool missing_ok)
{
	CursorHashEnt *hentry = NULL;

	if (!var->isnull && !global)
	{
		MemoryContext oldcontext;
		char	   *curname;

		/* Use eval_mcontext for short-lived string */
		oldcontext = MemoryContextSwitchTo(get_eval_mcontext(estate));
		curname = TextDatumGetCString(var->value);
		MemoryContextSwitchTo(oldcontext);
		hentry = find_cursor_entry(curname);
		if (hentry == NULL && IS_TDS_CLIENT())
		{
			Portal		portal = pltsql_find_cursor_portal(curname);

			if (portal)
				hentry = adopt_portal(estate, var, portal);
		}
		return hentry ? hentry->curname : curname;
	}
	if (!var->isconst)
	{
		if (missing_ok)
			return NULL;
		ereport(ERROR,
				(errcode(ERRCODE_NULL_VALUE_NOT_ALLOWED),
				 errmsg("The variable '%s' does not currently have a cursor allocated to it.", var->refname)));
	}

	if (!only_local_cursors(estate))
		hentry = find_global_cursor(var->refname);
	if (hentry)
		return hentry->curname;
	if (!missing_ok)
		ereport(ERROR,
				(errcode(ERRCODE_UNDEFINED_CURSOR),
				 errmsg("A cursor with the name '%s' does not exist.", var->refname)));
	return NULL;
}

/* DEALLOCATE */
void
pltsql_deallocate_cursor(PLtsql_execstate *estate, PLtsql_var *var, bool global)
{
	char	   *curname = pltsql_find_cursor(estate, var, global, false);
	CursorHashEnt *hentry = find_cursor_entry(curname);

	if (hentry && var->isconst)
	{
		if (hentry->def->global)
			hentry->def->global = false;
		else
		{
			hentry->def->local = false;
			assign_simple_var(estate, var, (Datum) 0, true, false);
		}
	}
	else
	{
		/* curname can be a copy of the value or not, but it is not the value */
		assign_simple_var(estate, var, (Datum) 0, true, false);
	}

	if (hentry == NULL)
		close_cursor_portal(curname);
	else if (!hentry->def->global && !hentry->def->local &&
			 !is_cursor_referenced(hentry->curname, NULL))
		destroy_cursor(hentry);
}

/*
 * The variables of the query of a cursor, when it is parsed again after the
 * procedure that declared it has ended.
 */
static Node *
cursor_def_column_ref(ParseState *pstate, ColumnRef *cref, Node *var)
{
	CursorDef  *def = (CursorDef *) pstate->p_ref_hook_state;
	char	   *name;

	if (var != NULL || list_length(cref->fields) != 1 || !IsA(linitial(cref->fields), String))
		return NULL;
	name = strVal(linitial(cref->fields));
	for (int i = 0; i < def->nvars; i++)
	{
		CursorParam *cp = &def->vars[i];
		Param	   *param;

		if (pg_strcasecmp(cp->name, name) != 0)
			continue;
		param = makeNode(Param);
		param->paramkind = PARAM_EXTERN;
		param->paramid = cp->paramid;
		param->paramtype = cp->type;
		param->paramtypmod = cp->typmod;
		param->paramcollid = cp->collation;
		param->location = cref->location;
		return (Node *) param;
	}
	return NULL;
}

static void
cursor_def_parser_setup(ParseState *pstate, void *arg)
{
	pstate->p_post_columnref_hook = cursor_def_column_ref;
	pstate->p_ref_hook_state = arg;
}

/* OPEN for a cursor with an entry; the caller has checked that it is closed */
Portal
pltsql_open_cursor(PLtsql_execstate *estate, char *curname)
{
	CursorHashEnt *hentry = find_cursor_entry(curname);
	CursorDef  *def;
	Portal		portal = NULL;
	int			guc_nest = 0;

	if (hentry == NULL || hentry->def->query == NULL)	/* not made here */
		ereport(ERROR,
				(errcode(ERRCODE_UNDEFINED_CURSOR),
				 errmsg("Cursor is not open.")));
	def = hentry->def;

	if (def->declared_by == estate->cursor_owner)
	{
		PLtsql_expr *expr = hentry->explicit_expr;

		if (expr->plan == NULL)
			exec_prepare_plan(estate, expr, hentry->cursor_options, true);
		(void) pltsql_setup_param_list(estate, expr);
		portal = SPI_cursor_open_with_paramlist(hentry->curname, expr->plan, def->params,
												estate->readonly_func);
	}
	else
	{
		if (strcmp(def->search_path, namespace_search_path) != 0)
		{
			guc_nest = NewGUCNestLevel();
			(void) set_config_option("search_path", def->search_path, PGC_SUSET, PGC_S_SESSION,
									 GUC_ACTION_SAVE, true, 0, false);
		}
		PG_TRY();
		{
			if (def->plan == NULL)
			{
				SPIPrepareOptions options;
				SPIPlanPtr	plan;

				memset(&options, 0, sizeof(options));
				options.parserSetup = cursor_def_parser_setup;
				options.parserSetupArg = def;
				options.parseMode = def->parse_mode;
				options.cursorOptions = hentry->cursor_options;
				plan = SPI_prepare_extended(def->query, &options);
				if (plan == NULL)
					elog(ERROR, "SPI_prepare_extended failed for \"%s\": %s",
						 def->query, SPI_result_code_string(SPI_result));
				if (SPI_keepplan(plan) != 0)
					elog(ERROR, "SPI_keepplan failed");
				def->plan = plan;
			}
			portal = SPI_cursor_open_with_paramlist(hentry->curname, def->plan, def->params,
													estate->readonly_func);
		}
		PG_FINALLY();
		{
			if (guc_nest > 0)
				AtEOXact_GUC(false, guc_nest);
		}
		PG_END_TRY();
	}

	if (portal == NULL)
		elog(ERROR, "could not open cursor: %s", SPI_result_code_string(SPI_result));
	def->opened_by = estate->cursor_owner;
	def->in_transaction = NestedTranCount > 0;
	return portal;
}

/*
 * The transaction ends.  With CURSOR_CLOSE_ON_COMMIT the cursors that were
 * opened in it are closed, and that goes for ROLLBACK too.
 */
void
pltsql_cursors_at_transaction_end(void)
{
	ListCell   *lc;

	foreach(lc, language_cursors)
	{
		CursorHashEnt *hentry = (CursorHashEnt *) lfirst(lc);

		if (hentry->def->in_transaction && pltsql_cursor_close_on_commit)
			close_cursor_portal(hentry->curname);
		hentry->def->in_transaction = false;
	}
}

void
pltsql_init_cursor_owner(PLtsql_execstate *estate)
{
	estate->cursor_owner = ++cursor_serial;
	estate->callers_fetch_status = fetch_status_var;
}

/* Does the procedure return this cursor in an OUTPUT parameter? */
static bool
is_cursor_returned(PLtsql_execstate *estate, const char *curname)
{
	int			out = estate->func->out_param_varno;
	int			n = 1;
	int		   *varnos = &out;

	if (out < 0 || out >= estate->ndatums)
		return false;
	if (estate->datums[out]->dtype == PLTSQL_DTYPE_ROW)
	{
		n = ((PLtsql_row *) estate->datums[out])->nfields;
		varnos = ((PLtsql_row *) estate->datums[out])->varnos;
	}
	for (int i = 0; i < n; i++)
	{
		PLtsql_var *var;

		if (varnos[i] < 0)
			continue;
		var = (PLtsql_var *) estate->datums[varnos[i]];
		if (var->dtype == PLTSQL_DTYPE_VAR && !var->isnull &&
			is_cursor_datatype(var->datatype->typoid))
		{
			text	   *value = DatumGetTextPP(var->value);

			if (VARSIZE_ANY_EXHDR(value) == strlen(curname) &&
				memcmp(VARDATA_ANY(value), curname, strlen(curname)) == 0)
				return true;
		}
	}
	return false;
}

/*
 * The query of a cursor can run where no T-SQL statement is around it: in the
 * cursor calls of the API, and at the end of a batch that leaves a cursor
 * open.  What the executor holds after an error or a cancel must then be
 * undone here as dispatch_stmt_handle_error() does for a statement.  Without
 * that the next statement found it and ended the session.
 */
typedef struct CursorCall
{
	bool		savepoint;
	MemoryContext cxt;
	ResourceOwner owner;
} CursorCall;

static CursorCall
begin_cursor_call(void)
{
	CursorCall call = {IsTransactionBlockActive(), CurrentMemoryContext, CurrentResourceOwner};

	if (call.savepoint)
	{
		BeginInternalSubTransaction(NULL);
		MemoryContextSwitchTo(call.cxt);
	}
	return call;
}

static void
end_cursor_call(const CursorCall *call, bool failed)
{
	HOLD_INTERRUPTS();
	if (!call->savepoint)
	{
		if (failed)
		{
			pltsql_hold_cursors_after_error();
			AbortCurrentTransaction();
			StartTransactionCommand();
		}
	}
	else
	{
		if (failed)
			RollbackAndReleaseCurrentSubTransaction();
		else
			ReleaseCurrentSubTransaction();
		CurrentResourceOwner = call->owner;
	}
	if (failed)
		pltsql_drop_failed_cursors();
	MemoryContextSwitchTo(call->cxt);
	RESUME_INTERRUPTS();
}

/* Run the queries of the open cursors to the end and keep their rows */
static void
hold_cursors(void)
{
	CursorCall	cursor_call;

	/* without a transaction the error takes everything with it */
	if (!IsTransactionBlockActive())
	{
		HoldPinnedPortals();
		return;
	}

	cursor_call = begin_cursor_call();
	PG_TRY();
	{
		HoldPinnedPortals();
	}
	PG_CATCH();
	{
		end_cursor_call(&cursor_call, true);
		PG_RE_THROW();
	}
	PG_END_TRY();
	end_cursor_call(&cursor_call, false);
}

/*
 * The portal of a cursor that stays open must not need anything of the
 * procedure that opened it, nor of the transaction.
 */
static void
detach_cursor_portal(CursorHashEnt *hentry, bool failed)
{
	Portal		portal = pltsql_find_cursor_portal(hentry->curname);

	if (portal == NULL)
		return;
	if (!portal->autoHeld && portal->holdStore == NULL)
	{
		ResourceOwner owner = portal->resowner;

		if (failed)
		{
			/* no time to run a query, and a later commit does it */
			portal->queryEnv = NULL;
			if (portal->queryDesc)
			{
				portal->queryDesc->queryEnv = NULL;
				if (portal->queryDesc->estate)
					portal->queryDesc->estate->es_queryEnv = NULL;
			}
			return;
		}
		if (!portal->portalPinned)
			PinPortal(portal);
		hold_cursors();

		/*
		 * The portal has given up its resource owner, for the end of the
		 * transaction to delete.  That can be far away: there is no commit
		 * here, and a loop that calls the procedure would collect them.  Do
		 * what PortalDrop() does, the locks go to the transaction.
		 */
		if (owner != NULL && portal->resowner == NULL)
		{
			ResourceOwnerRelease(owner, RESOURCE_RELEASE_BEFORE_LOCKS, true, false);
			ResourceOwnerRelease(owner, RESOURCE_RELEASE_LOCKS, true, false);
			ResourceOwnerRelease(owner, RESOURCE_RELEASE_AFTER_LOCKS, true, false);
			ResourceOwnerDelete(owner);
		}
	}

	/* From here on like a cursor WITH HOLD: an error must not drop it */
	if (portal->autoHeld)
	{
		if (portal->portalPinned)
			UnpinPortal(portal);
		portal->autoHeld = false;
	}
}

/* The procedure, function, trigger or batch ends, with an error or without */
void
pltsql_cleanup_local_cursors(PLtsql_execstate *estate, bool failed)
{
	PLtsql_execstate *caller = NULL;
	uint64		id = estate->cursor_owner;

	/* The FETCH of a function does not show outside */
	if (only_local_cursors(estate))
		fetch_status_var = estate->callers_fetch_status;

	if (language_cursors == NIL)
		return;

	for (PLExecStateCallStack *cur = exec_state_call_stack; cur != NULL; cur = cur->next)
	{
		if (cur->estate == estate)
		{
			caller = cur->next ? cur->next->estate : NULL;
			break;
		}
	}

	for (int i = list_length(language_cursors) - 1; i >= 0; i--)
	{
		CursorHashEnt *hentry = (CursorHashEnt *) list_nth(language_cursors, i);
		CursorDef  *def = hentry->def;

		if (def->declared_by == id)
		{
			/* the name of a LOCAL cursor goes, and the expression */
			def->local = false;
			if (def->reads_inserted &&
				((hentry->cursor_options & TSQL_CURSOR_OPT_STATIC) == 0 ||
				 pltsql_find_cursor_portal(hentry->curname) == NULL))
				def->global = false;
			def->declared_by = 0;
			hentry->explicit_expr = NULL;
		}
		if (def->owner == id)
		{
			if (failed)
				def->global = false;
			def->owner = caller ? caller->cursor_owner : 0;
			if (def->temp_rels != NIL)
				def->check_temp_rels = true;
		}

		if (!def->global && !def->local &&
			!is_cursor_referenced(hentry->curname, estate) &&
			(failed || caller == NULL || !is_cursor_returned(estate, hentry->curname)))
			destroy_cursor(hentry);
		else if (def->opened_by == id || (caller == NULL && !failed))
		{
			detach_cursor_portal(hentry, failed);
			def->opened_by = 0;
		}
	}
}

/* The name that the user knows a cursor by */
char *
pltsql_demangle_curname(char *curname)
{
	CursorHashEnt *hentry = curname ? find_cursor_entry(curname) : NULL;

	return hentry ? hentry->def->refname : curname;
}

/*
 * sp_cursor parameter handling
 *
 * Other than sp_prepare series using inline_handler,
 * sp_cursor series need to exploit lower level SPI routine but its interface doesn't input a hook to handle parameters
 *
 * We will exploit exisiting lookup_param_hook to match parameter name.
 * This hook is already used to sp_cursor series call via TDS RPC (not a procedure call)
 * so sp_cursor behavior will be consistent regardless of whther it is called by EXEC in language side or TDS RPC directly.
 */

Node *
sp_cursor_find_param(ParseState *pstate, ColumnRef *cref)
{
	ParamRef   *pref;
	char	   *colname;
	ListCell   *cell;
	int			i = 1;
	int			param_no = 0;
	Node	   *result;

	if (prev_lookup_param_hook)
	{
		Node	   *found = (*prev_lookup_param_hook) (pstate, cref);

		if (found)
			return found;
	}

	if (list_length(cref->fields) != 1)
		return NULL;

	if (sp_cursor_params == NIL)
		return NULL;

	colname = strVal(linitial(cref->fields));
	foreach(cell, sp_cursor_params)
	{
		const char *param_name = lfirst(cell);

		if (pg_strcasecmp(colname, param_name) == 0)
		{
			param_no = i;
			break;
		}
		++i;
	}

	if (param_no == 0)
		return NULL;			/* not found */

	pref = makeNode(ParamRef);
	pref->number = param_no;
	pref->location = cref->location;

	/*
	 * The core parser knows nothing about Params.  If a hook is supplied,
	 * call it.  If not, or if the hook returns NULL, throw a generic error.
	 */
	if (pstate->p_paramref_hook != NULL)
		result = pstate->p_paramref_hook(pstate, pref);

	else
		result = NULL;

	if (result == NULL)
		ereport(ERROR,
				(errcode(ERRCODE_UNDEFINED_PARAMETER),
				 errmsg("there is no parameter $%d", pref->number),
				 parser_errposition(pstate, pref->location)));

	/* a char(n) column cannot be described to the client without its length */
	if (IsA(result, Param) && param_no <= list_length(sp_cursor_param_typmods))
		((Param *) result)->paramtypmod = list_nth_int(sp_cursor_param_typmods, param_no - 1);

	return result;
}

void
enable_sp_cursor_find_param_hook()
{
	prev_lookup_param_hook = lookup_param_hook;
	lookup_param_hook = sp_cursor_find_param;
}

void
disable_sp_cursor_find_param_hook()
{
	lookup_param_hook = prev_lookup_param_hook;
	prev_lookup_param_hook = NULL;
}

void
add_sp_cursor_param(char *name, int32 typmod)
{
	sp_cursor_params = lappend(sp_cursor_params, name);
	sp_cursor_param_typmods = lappend_int(sp_cursor_param_typmods, typmod);
}

void
reset_sp_cursor_params()
{
	sp_cursor_params = NIL;
	sp_cursor_param_typmods = NIL;
}

void
pltsql_create_cursor_htab()
{
	HASHCTL		ctl;

	if (CursorHashtabContext == NULL)	/* intialize memory context */
	{
		CursorHashtabContext = AllocSetContextCreateInternal(NULL, "PLtsql Cursor hashtab Memory Context", ALLOCSET_DEFAULT_SIZES);
	}

	/* CursorHashTable */
	MemSet(&ctl, 0, sizeof(ctl));
	ctl.keysize = NAMEDATALEN;
	ctl.entrysize = sizeof(CursorHashEnt);
	ctl.hcxt = CursorHashtabContext;

	CursorHashTable = hash_create("T-SQL cursor information", 16 /* PORTALS_PER_USER */ , &ctl, HASH_ELEM | HASH_STRINGS | HASH_CONTEXT);

	current_cursor_handle = CURSOR_HANDLE_INVALID;

	/* CursorPreparedHandleHashTable */
	MemSet(&ctl, 0, sizeof(ctl));
	ctl.keysize = sizeof(uint32);
	ctl.entrysize = sizeof(CursorPreparedHandleHashEnt);
	ctl.hcxt = CursorHashtabContext;

	CursorPreparedHandleHashTable = hash_create("T-SQL cursor prepared handle", 16 /* PORTALS_PER_USER */ , &ctl, HASH_ELEM | HASH_BLOBS | HASH_CONTEXT);

	current_cursor_prepared_handle = CURSOR_PREPARED_HANDLE_START;
}

CursorHashEnt *
pltsql_insert_cursor_entry(char *curname, PLtsql_expr *explicit_expr, int cursor_options, int *cursor_handle)
{
	CursorHashEnt *hentry;
	bool		found;

	hentry = (CursorHashEnt *) hash_search(CursorHashTable, curname, HASH_ENTER, &found);
	if (found)
		elog(ERROR, "duplicate cursor name");

	hentry->explicit_expr = explicit_expr;
	hentry->cursor_options = cursor_options;
	hentry->fetch_status = -9;
	hentry->row_count = 0;
	hentry->last_operation = 0;
	if (cursor_handle)			/* use given cursor_handle. mostly api cursor */
		hentry->cursor_handle = *cursor_handle;
	else						/* assign a new cursor handle. mostly language
								 * cursor */
		hentry->cursor_handle = get_next_cursor_handle();
	hentry->api_cursor = false;
	hentry->tupdesc = NULL;
	hentry->fetch_buffer = NULL;
	hentry->textptr_only_bitmap = NULL;
	hentry->def = NULL;

	return hentry;
}

void
pltsql_delete_cursor_entry(char *curname, bool missing_ok)
{
	CursorHashEnt *hentry;

	hentry = (CursorHashEnt *) hash_search(CursorHashTable, curname, HASH_FIND, NULL);
	if (hentry && hentry->tupdesc)
	{
		FreeTupleDesc(hentry->tupdesc);
		hentry->tupdesc = NULL;
	}

	if (hentry && hentry->fetch_buffer)
	{
		tuplestore_end(hentry->fetch_buffer);
		hentry->fetch_buffer = NULL;
	}

	if (hentry && hentry->textptr_only_bitmap)
	{
		pfree(hentry->textptr_only_bitmap);
		hentry->textptr_only_bitmap = NULL;
	}

	hentry = (CursorHashEnt *) hash_search(CursorHashTable, curname, HASH_REMOVE, NULL);
	if (!missing_ok && hentry == NULL)
		elog(WARNING, "trying to delete cursor name that does not exist");
}

void
pltsql_get_cursor_definition(char *curname, PLtsql_expr **explicit_expr, int *cursor_options)
{
	CursorHashEnt *hentry;

	hentry = (CursorHashEnt *) hash_search(CursorHashTable, curname, HASH_FIND, NULL);
	if (hentry)
	{
		*explicit_expr = hentry->explicit_expr;
		*cursor_options = hentry->cursor_options;
	}
	else
	{
		*explicit_expr = NULL;
		*cursor_options = 0;
	}
}

void
pltsql_update_cursor_fetch_status(char *curname, int fetch_status)
{
	CursorHashEnt *hentry;

	hentry = (CursorHashEnt *) hash_search(CursorHashTable, curname, HASH_FIND, NULL);
	if (hentry)
		hentry->fetch_status = fetch_status;
}

void
pltsql_update_cursor_row_count(char *curname, int64 row_count)
{
	CursorHashEnt *hentry;

	hentry = (CursorHashEnt *) hash_search(CursorHashTable, curname, HASH_FIND, NULL);
	if (hentry)
		hentry->row_count = row_count;
}

void
pltsql_update_cursor_last_operation(char *curname, int last_operation)
{
	CursorHashEnt *hentry;

	hentry = (CursorHashEnt *) hash_search(CursorHashTable, curname, HASH_FIND, NULL);
	if (hentry)
		hentry->last_operation = last_operation;

	/* keep the last opened cursor for @@cursor_rows */
	if (last_operation == 1)	/* open */
	{
		last_opened_cursor[0] = '\0';
		strncat(last_opened_cursor, curname, NAMEDATALEN);
	}
}

/* @@cursor_rows returns cursor_rows of 'last opened' cursor. */
Datum
cursor_rows(PG_FUNCTION_ARGS)
{
	if (strlen(last_opened_cursor) == 0)
		PG_RETURN_INT32(0);

	PG_RETURN_INT32(cursor_rows_impl(last_opened_cursor));
}

Datum
cursor_status(PG_FUNCTION_ARGS)
{
	PLtsql_execstate *estate;
	char	   *curtype;
	char	   *refname;
	int			i;

	/* get current tsql estate */
	estate = get_current_tsql_estate();
	if (estate == NULL)
		ereport(ERROR,
				(errcode(ERRCODE_INTERNAL_ERROR),
				 errmsg("cursor_status() cannot access execution state")));

	curtype = text_to_cstring(PG_GETARG_TEXT_PP(0));
	refname = text_to_cstring(PG_GETARG_TEXT_PP(1));

	if (strcasecmp(curtype, "global") == 0)
	{
		CursorHashEnt *hentry = find_global_cursor(refname);

		PG_RETURN_INT32(hentry ? cursor_status_impl2(hentry->curname) : -3);
	}

	if ((strcasecmp(curtype, "local") != 0) && (strcasecmp(curtype, "variable") != 0))
		ereport(ERROR,
				(errcode(ERRCODE_INVALID_PARAMETER_VALUE),
				 errmsg("cursor_status() has an invalid parameter for cursor_source")));

	/* scan all the variables in top estate */
	for (i = 0; i < estate->ndatums; i++)
	{
		if (estate->datums[i]->dtype == PLTSQL_DTYPE_VAR)
		{
			PLtsql_var *var = (PLtsql_var *) estate->datums[i];

			if (is_cursor_datatype(var->datatype->typoid) && strcasecmp(var->refname, refname) == 0)
			{
				/* ignore cursor not matching with cursor source */
				if ((strcasecmp(curtype, "local") == 0) && (!var->isconst || var->isnull))
					continue;
				if ((strcasecmp(curtype, "variable") == 0) && var->isconst)
					continue;

				PG_RETURN_INT32(cursor_status_impl(var));
			}
		}
	}

	/* cannot find corresponding cursor */
	PG_RETURN_INT32(-3);
}

static int
cursor_status_impl(PLtsql_var *var)
{
	char	   *curname;

	if (var->isnull)
	{
		return -2;
	}

	curname = TextDatumGetCString(var->value);
	return cursor_status_impl2(curname);
}

static int
cursor_status_impl2(const char *curname)
{
	CursorHashEnt *hentry;
	Portal		portal;

	hentry = (CursorHashEnt *) hash_search(CursorHashTable, curname, HASH_FIND, NULL);
	if (hentry == NULL)
		ereport(ERROR,
				(errcode(ERRCODE_INTERNAL_ERROR),
				 errmsg("cursor_status() cannot find cursor entry")));

	portal = pltsql_find_cursor_portal(curname);
	if (portal == NULL)
	{
		/* cursor is not opened or already closed */
		return -1;
	}
	else
	{
		/*
		 * Note: For STATIC and KEYSET CURSOR, TSQL CURSOR_STATUS() can return
		 * 0 if result set is empty even though cursor is not fetched yet. It
		 * is thought that it's because T-SQL store the result set (full or
		 * key only) to temporary storage when cursor is opened. PG doesn't
		 * behave like that for INSENSTIVE (=STATIC) cursor (maybe by virtue
		 * of its MVCC) Hence, always return 1 here for now. It will be
		 * discussed further with DBE, and documented if needed.
		 */
		return 1;
	}
}

static int
cursor_rows_impl(const char *curname)
{
	Portal		portal;

	portal = pltsql_find_cursor_portal(curname);
	if (portal == NULL)
	{
		/* cursor is not opened or already closed */
		return 0;
	}
	else
	{
		/*
		 * Note: PG cursor is INSENSITIVE (=STATIC) cursor but its
		 * implemenation doesn't store the result into temporary storage other
		 * than T-SQL does. We don't know the # of rows. So return -1 here as
		 * same as DYNAMIC cursor does.
		 */
		return -1;
	}
}

static int
cursor_column_count_impl(const char *curname)
{
	Portal		portal;

	portal = pltsql_find_cursor_portal(curname);
	if (portal == NULL || portal->tupDesc == NULL)
	{
		/* cursor is not opened or already closed */
		return -1;
	}
	else
	{
		return portal->tupDesc->natts;
	}
}

static void
put_cursor_row(Tuplestorestate *tupstore, TupleDesc tupdesc, CursorHashEnt *hentry,
			   const char *reference_name, int cursor_source)
{
	Datum		values[15];
	bool		nulls[15];

	MemSet(nulls, 0, sizeof(nulls));
	values[0] = CStringGetTextDatum(reference_name);
	values[1] = CStringGetTextDatum(hentry->def->refname);
	values[2] = hentry->def->global ? 2 : 1;
	values[3] = cursor_status_impl2(hentry->curname);
	values[4] = 1;				/* model: always STATIC for now */
	values[5] = 1;				/* concurreny: always READ_ONLY for now */
	values[6] = (hentry->cursor_options & CURSOR_OPT_NO_SCROLL) ? 0 : 1;
	values[7] = (pltsql_find_cursor_portal(hentry->curname) == NULL) ? 0 : 1; /* open status */
	values[8] = cursor_rows_impl(hentry->curname);
	values[9] = hentry->fetch_status;
	values[10] = hentry->def->ncolumns;
	values[11] = hentry->row_count;
	values[12] = hentry->last_operation;
	values[13] = hentry->cursor_handle; /* cursor handle */
	values[14] = cursor_source;

	tuplestore_putvalues(tupstore, tupdesc, values, nulls);
}

/* Find all available cursors */
Datum
cursor_list(PG_FUNCTION_ARGS)
{
	ReturnSetInfo *rsinfo = (ReturnSetInfo *) fcinfo->resultinfo;
	TupleDesc	tupdesc;
	Tuplestorestate *tupstore;
	MemoryContext per_query_ctx;
	MemoryContext oldcontext;
	CursorHashEnt *hentry;
	HASH_SEQ_STATUS hash_seq;
	PLtsql_execstate *estate;
	int			cursor_scope_required;
	ListCell   *lc;
	int			i;

	cursor_scope_required = PG_GETARG_INT32(0);
	if (cursor_scope_required < 1 || cursor_scope_required > 3)
		ereport(ERROR,
				(errcode(ERRCODE_INVALID_PARAMETER_VALUE),
				 errmsg("invalid cursor_scope: %d", cursor_scope_required)));

	/* check to see if caller supports us returning a tuplestore */
	if (rsinfo == NULL || !IsA(rsinfo, ReturnSetInfo))
		ereport(ERROR,
				(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
				 errmsg("set-valued function called in context that cannot accept a set")));
	if (!(rsinfo->allowedModes & SFRM_Materialize))
		ereport(ERROR,
				(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
				 errmsg("materialize mode required, but it is not " \
						"allowed in this context")));

	/* need to build tuplestore in query context */
	per_query_ctx = rsinfo->econtext->ecxt_per_query_memory;
	oldcontext = MemoryContextSwitchTo(per_query_ctx);

	/*
	 * build tupdesc for result tuples. This must match the definition of the
	 * sys.babelfish_cursor_list in sys_function_helpers.sql
	 */
	tupdesc = CreateTemplateTupleDesc(15);
	TupleDescInitEntry(tupdesc, (AttrNumber) 1, "reference_name",
					   TEXTOID, -1, 0);
	TupleDescInitEntry(tupdesc, (AttrNumber) 2, "cursor_name",
					   TEXTOID, -1, 0);
	TupleDescInitEntry(tupdesc, (AttrNumber) 3, "cursor_scope",
					   INT2OID, -1, 0);
	TupleDescInitEntry(tupdesc, (AttrNumber) 4, "status",
					   INT2OID, -1, 0);
	TupleDescInitEntry(tupdesc, (AttrNumber) 5, "model",
					   INT2OID, -1, 0);
	TupleDescInitEntry(tupdesc, (AttrNumber) 6, "concurrency",
					   INT2OID, -1, 0);
	TupleDescInitEntry(tupdesc, (AttrNumber) 7, "scrollable",
					   INT2OID, -1, 0);
	TupleDescInitEntry(tupdesc, (AttrNumber) 8, "open_status",
					   INT2OID, -1, 0);
	TupleDescInitEntry(tupdesc, (AttrNumber) 9, "cursor_rows",
					   INT8OID, -1, 0);
	TupleDescInitEntry(tupdesc, (AttrNumber) 10, "fetch_status",
					   INT2OID, -1, 0);
	TupleDescInitEntry(tupdesc, (AttrNumber) 11, "column_count",
					   INT2OID, -1, 0);
	TupleDescInitEntry(tupdesc, (AttrNumber) 12, "row_count",
					   INT8OID, -1, 0);
	TupleDescInitEntry(tupdesc, (AttrNumber) 13, "last_operation",
					   INT2OID, -1, 0);
	TupleDescInitEntry(tupdesc, (AttrNumber) 14, "cursor_handle",
					   INT4OID, -1, 0);

	/*
	 * Hidden attributes used in sp_describe_cursor. Will not be projected to
	 * user.
	 */
	TupleDescInitEntry(tupdesc, (AttrNumber) 15, "cursor_source",
					   INT2OID, -1, 0);

	/*
	 * We put all the tuples into a tuplestore in one scan of the hashtable.
	 * This avoids any issue of the hashtable possibly changing between calls.
	 */
	tupstore =
		tuplestore_begin_heap(rsinfo->allowedModes & SFRM_Materialize_Random,
							  false, 1024);

	/* generate junk in short-term context */
	MemoryContextSwitchTo(oldcontext);

	estate = get_current_tsql_estate();
	if (estate == NULL)
		ereport(ERROR,
				(errcode(ERRCODE_INTERNAL_ERROR),
				 errmsg("cursor_list() cannot access execution state")));

	/* the global cursors by their names */
	foreach(lc, language_cursors)
	{
		hentry = (CursorHashEnt *) lfirst(lc);
		if (hentry->def->global && (cursor_scope_required & 2) != 0)
			put_cursor_row(tupstore, tupdesc, hentry, hentry->def->refname, 2);
	}

	/* scan all the variables in top estate */
	for (i = 0; i < estate->ndatums; i++)
	{
		if (estate->datums[i]->dtype == PLTSQL_DTYPE_VAR)
		{
			PLtsql_var *var = (PLtsql_var *) estate->datums[i];

			if (is_cursor_datatype(var->datatype->typoid) && !var->isnull)
			{
				char	   *curname = TextDatumGetCString(var->value);

				hentry = (CursorHashEnt *) hash_search(CursorHashTable, curname, HASH_FIND, NULL);

				if (hentry == NULL || hentry->def == NULL)	/* This can happen for PG
															 * internal cursor. skip it */
					continue;

				if (((hentry->def->global ? 2 : 1) & cursor_scope_required) != 0)
					put_cursor_row(tupstore, tupdesc, hentry, var->refname, var->isconst ? 1 : 3);
			}
		}
	}

	/* scan all hash entries to find api cursors */
	hash_seq_init(&hash_seq, CursorHashTable);

	while ((hentry = hash_seq_search(&hash_seq)) != NULL)
	{
		Datum		values[15];
		bool		nulls[15];
		int			cursor_scope;

		MemSet(nulls, 0, sizeof(nulls));

		cursor_scope = 2;		/* cursor_scope: always GLOBAL for api cursor */

		if (!(cursor_scope & cursor_scope_required))
			continue;

		if (!hentry->api_cursor)
			continue;

		values[0] = CStringGetTextDatum("NULL");	/* reference name */
		values[1] = CStringGetTextDatum("NULL");	/* cursor name. TODO:
													 * handle renaming via
													 * sp_cursoroption */
		values[2] = cursor_scope;
		values[3] = cursor_status_impl2(hentry->curname);
		values[4] = 1;			/* model: always STATIC for now */
		values[5] = 1;			/* concurreny: always READ_ONLY for now */
		values[6] = (hentry->cursor_options & CURSOR_OPT_NO_SCROLL) ? 0 : 1;
		values[7] = (pltsql_find_cursor_portal(hentry->curname) == NULL) ? 0 : 1; /* open status */
		values[8] = cursor_rows_impl(hentry->curname);
		values[9] = hentry->fetch_status;
		values[10] = cursor_column_count_impl(hentry->curname);
		values[11] = hentry->row_count;
		values[12] = hentry->last_operation;
		values[13] = hentry->cursor_handle; /* cursor handle */
		values[14] = cursor_scope;	/* cursor source */

		tuplestore_putvalues(tupstore, tupdesc, values, nulls);
	}

	/* clean up and return the tuplestore */
	tuplestore_donestoring(tupstore);

	rsinfo->returnMode = SFRM_Materialize;
	rsinfo->setResult = tupstore;
	rsinfo->setDesc = tupdesc;

	return (Datum) 0;
}

Datum
init_tsql_cursor_hash_tab(PG_FUNCTION_ARGS)
{
	/* Skip to set up if already created */
	if (CursorHashTable != NULL)
		PG_RETURN_INT32(0);

	pltsql_create_cursor_htab();

	last_opened_cursor[0] = 0;

	PG_RETURN_INT32(0);
}

#define SP_CURSOR_OPTTYPE_UPDATE      0x0001
#define SP_CURSOR_OPTTYPE_DELETE      0x0002
#define SP_CURSOR_OPTTYPE_INSERT      0x0004
#define SP_CURSOR_OPTTYPE_REFRESH     0x0008
#define SP_CURSOR_OPTTYPE_LOCK        0x10
#define SP_CURSOR_OPTTYPE_SETPOSITION 0x20
#define SP_CURSOR_OPTTYPE_ABSOLUTE    0x40

#define SP_CURSOR_SCROLLOPT_KEYSET                  0x0001
#define SP_CURSOR_SCROLLOPT_DYNAMIC                 0x0002
#define SP_CURSOR_SCROLLOPT_FORWARD_ONLY            0x0004
#define SP_CURSOR_SCROLLOPT_STATIC                  0x0008
#define SP_CURSOR_SCROLLOPT_FAST_FORWARD            0x10
#define SP_CURSOR_SCROLLOPT_PARAMETERIZED_STMT      0x1000
#define SP_CURSOR_SCROLLOPT_AUTO_FETCH              0x2000
#define SP_CURSOR_SCROLLOPT_AUTO_CLOSE              0x4000
#define SP_CURSOR_SCROLLOPT_CHECK_ACCEPTED_TYPES    0x8000
#define SP_CURSOR_SCROLLOPT_KEYSET_ACCEPTABLE       0x10000
#define SP_CURSOR_SCROLLOPT_DYNAMIC_ACCEPTABLE      0x20000
#define SP_CURSOR_SCROLLOPT_FORWARD_ONLY_ACCEPTABLE 0x40000
#define SP_CURSOR_SCROLLOPT_STATIC_ACCEPTABLE       0x80000
#define SP_CURSOR_SCROLLOPT_FAST_FORWARD_ACCEPTABLE 0x100000

#define SP_CURSOR_CCOPT_READ_ONLY               0x0001
#define SP_CURSOR_CCOPT_SCROLL_LOCKS            0x0002	/* previously known as
														 * LOCKCC */
#define SP_CURSOR_CCOPT_OPTIMISTIC1             0x0004	/* previously known as
														 * OPTCC */
#define SP_CURSOR_CCOPT_OPTIMISTIC2             0x0008	/* previously known as
														 * OPTCCVAL */
#define SP_CURSOR_CCOPT_ALLOW_DIRECT            0x2000
#define SP_CURSOR_CCOPT_UPDT_IN_PLACE           0x4000
#define SP_CURSOR_CCOPT_CHECK_ACCEPTED_OPTS     0x8000
#define SP_CURSOR_CCOPT_READ_ONLY_ACCEPTABLE    0x10000
#define SP_CURSOR_CCOPT_SCROLL_LOCKS_ACCEPTABLE 0x20000
#define SP_CURSOR_CCOPT_OPTIMISTIC_ACCEPTABLE   0x40000
#define SP_CURSOR_CCOPT_OPTIMISITC_ACCEPTABLE   0x80000

#define SP_CURSOR_FETCH_FIRST          0x0001
#define SP_CURSOR_FETCH_NEXT           0x0002
#define SP_CURSOR_FETCH_PREV           0x0004
#define SP_CURSOR_FETCH_LAST           0x0008
#define SP_CURSOR_FETCH_ABSOLUTE       0x10
#define SP_CURSOR_FETCH_RELATIVE       0x20
#define SP_CURSOR_FETCH_REFRESH        0x80
#define SP_CURSOR_FETCH_INFO           0x100
#define SP_CURSOR_FETCH_PREV_NOADJUST  0x200
#define SP_CURSOR_FETCH_SKIP_UPDT_CNCY 0x400

#define SP_CURSOR_OPTION_CODE_TEXTPTR_ONLY 0x1
#define SP_CURSOR_OPTION_CODE_CURSOR_NAME  0x2
#define SP_CURSOR_OPTION_CODE_TEXTDATA     0x3
#define SP_CURSOR_OPTION_CODE_SCROLLOPT    0x4
#define SP_CURSOR_OPTION_CODE_CCOPT        0x5
#define SP_CURSOR_OPTION_CODE_ROWCOUNT     0x6


int
execute_sp_cursor(int cursor_handle, int opttype, int rownum, const char *tablename, List *values)
{
	int			rc;
	char		curname[NAMEDATALEN];
	CursorHashEnt *hentry;
	Portal		portal;
	DestReceiver *receiver;
	TupleTableSlot *slot;
	MemoryContext savedPortalCxt;

	/*
	 * Connect to SPI manager. should be handled in the same way with
	 * pltsql_inline_handler()
	 */
	savedPortalCxt = PortalContext;
	if (PortalContext == NULL)
		PortalContext = MessageContext;
	if ((rc = SPI_connect()) != SPI_OK_CONNECT)
		elog(ERROR, "SPI_connect failed: %s", SPI_result_code_string(rc));
	PortalContext = savedPortalCxt;

	validate_sp_cursor_params(opttype, rownum, tablename, values);

	snprintf(curname, NAMEDATALEN, "%d", cursor_handle);
	hentry = (CursorHashEnt *) hash_search(CursorHashTable, curname, HASH_FIND, NULL);
	if (hentry == NULL)
		elog(ERROR, "cursor \"%s\" does not exist", curname);

	if (opttype & SP_CURSOR_OPTTYPE_REFRESH)
	{
		if (hentry->fetch_buffer == NULL)
			elog(ERROR, "cursor \"%s\" has no fetch buffer", curname);

		portal = pltsql_find_cursor_portal(hentry->curname);

		receiver = pltsql_result_receiver(portal);

		tuplestore_rescan(hentry->fetch_buffer);
		slot = MakeSingleTupleTableSlot(hentry->tupdesc, &TTSOpsMinimalTuple);
		receiver->rStartup(receiver, (int) CMD_SELECT, hentry->tupdesc);
		while (tuplestore_gettupleslot(hentry->fetch_buffer, true, false, slot))
			receiver->receiveSlot(slot, receiver);
		receiver->rShutdown(receiver);
		receiver->rDestroy(receiver);
	}

	if ((rc = SPI_finish()) != SPI_OK_FINISH)
		elog(ERROR, "SPI_finish failed: %s", SPI_result_code_string(rc));

	return 0;
}

int
execute_sp_cursoropen(int *cursor_handle, const char *stmt, int *pscrollopt, int *pccopt, int *row_count, int nparams, int nBindParams, Oid *boundParamsOidList, Datum *values, const char *nulls)
{
	return execute_sp_cursoropen_common(NULL, cursor_handle, stmt, pscrollopt, pccopt, row_count, nparams, nBindParams, boundParamsOidList, values, nulls, true /* prepare */ , false /* save_plan */ , true /* execute */ );
}

/* old interface to be compatabile with TDS */
int
execute_sp_cursoropen_old(int *cursor_handle, const char *stmt, int *pscrollopt, int *pccopt, int *row_count, int nparams, Datum *values, const char *nulls)
{
	return execute_sp_cursoropen_common(NULL, cursor_handle, stmt, pscrollopt, pccopt, row_count, nparams, 0, NULL, values, nulls, true /* prepare */ , false /* save_plan */ , true /* execute */ );
}

int
execute_sp_cursorprepare(int *stmt_handle, const char *stmt, int options, int *pscrollopt, int *pccopt, int nBindParams, Oid *boundParamsOidList)
{
	/* TODO: options handling */
	return execute_sp_cursoropen_common(stmt_handle, NULL, stmt, pscrollopt, pccopt, NULL, 0, nBindParams, boundParamsOidList, NULL, NULL, true /* prepare */ , true /* save_plan */ , false /* execute */ );
}

int
execute_sp_cursorexecute(int stmt_handle, int *cursor_handle, int *pscrollopt, int *pccopt, int *rowcount, int nparams, Datum *values, const char *nulls)
{
	return execute_sp_cursoropen_common(&stmt_handle, cursor_handle, NULL, pscrollopt, pccopt, rowcount, nparams, 0, NULL, values, nulls, false /* prepare */ , false /* save_plan */ , true /* execute */ );
}

int
execute_sp_cursorprepexec(int *stmt_handle, int *cursor_handle, const char *stmt, int options, int *pscrollopt, int *pccopt, int *row_count, int nparams, int nBindParams, Oid *boundParamsOidList, Datum *values, const char *nulls)
{
	return execute_sp_cursoropen_common(stmt_handle, cursor_handle, stmt, pscrollopt, pccopt, row_count, nparams, nBindParams, boundParamsOidList, values, nulls, true /* prepare */ , true /* save_plan */ , true /* execute */ );
}

int
execute_sp_cursorunprepare(int stmt_handle)
{
	int			rc;
	MemoryContext savedPortalCxt;
	CursorPreparedHandleHashEnt *phentry;
	bool		found;

	/*
	 * Connect to SPI manager. should be handled in the same way with
	 * pltsql_inline_handler()
	 */
	savedPortalCxt = PortalContext;
	if (PortalContext == NULL)
		PortalContext = MessageContext;
	if ((rc = SPI_connect()) != SPI_OK_CONNECT)
		elog(ERROR, "SPI_connect failed: %s", SPI_result_code_string(rc));
	PortalContext = savedPortalCxt;

	phentry = (CursorPreparedHandleHashEnt *) hash_search(CursorPreparedHandleHashTable, &stmt_handle, HASH_FIND, NULL);
	if (phentry == NULL)
		elog(ERROR, "can't find prepared handle: %u", stmt_handle);

	if (phentry->plan)
	{
		SPI_freeplan(phentry->plan);
		phentry->plan = NULL;
	}

	if (phentry->argtypmods)
		pfree(phentry->argtypmods);

	hash_search(CursorPreparedHandleHashTable, &stmt_handle, HASH_REMOVE, &found);
	Assert(found);

	if ((rc = SPI_finish()) != SPI_OK_FINISH)
		elog(ERROR, "SPI_finish failed: %s", SPI_result_code_string(rc));

	return 0;
}

int
execute_sp_cursorfetch(int cursor_handle, int *pfetchtype, int *prownum, int *pnrows)
{
	int			rc;
	char		curname[NAMEDATALEN];
	CursorHashEnt *hentry;
	Portal		portal;
	int			fetchtype;
	int			rownum;
	int			nrows;
	DestReceiver *receiver;
	TupleTableSlot *slot;
	int			rno;
	MemoryContext oldcontext;
	MemoryContext savedPortalCxt;

	/*
	 * Connect to SPI manager. should be handled in the same way with
	 * pltsql_inline_handler()
	 */
	savedPortalCxt = PortalContext;
	if (PortalContext == NULL)
		PortalContext = MessageContext;
	if ((rc = SPI_connect()) != SPI_OK_CONNECT)
		elog(ERROR, "SPI_connect failed: %s", SPI_result_code_string(rc));
	PortalContext = savedPortalCxt;

	/* find cursor entry, validate input options and open portal */
	snprintf(curname, NAMEDATALEN, "%d", cursor_handle);
	hentry = (CursorHashEnt *) hash_search(CursorHashTable, curname, HASH_FIND, NULL);
	if (hentry == NULL)
		elog(ERROR, "cursor \"%s\" does not exist", curname);

	validate_and_get_sp_cursorfetch_params(pfetchtype, prownum, pnrows, &fetchtype, &rownum, &nrows);

	/* prepare fetch buffer if not exists */
	if (hentry->fetch_buffer == NULL)
	{
		oldcontext = MemoryContextSwitchTo(CursorHashtabContext);
		hentry->fetch_buffer = tuplestore_begin_heap(true, true, 1024);
		MemoryContextSwitchTo(oldcontext);
	}

	/* actual fetch */
	portal = pltsql_find_cursor_portal(hentry->curname);
	if (portal == NULL)
		elog(ERROR, "portal \"%s\" does not exist", hentry->curname);

	switch (fetchtype)
	{
		case SP_CURSOR_FETCH_FIRST:
			/* rewind to start */
			SPI_scroll_cursor_move(portal, FETCH_ABSOLUTE, 0);
			/* if needed, return some rows */
			if (nrows > 0)
				SPI_scroll_cursor_fetch_dest(portal, FETCH_FORWARD, nrows, CreateDestReceiver(DestSPI));
			break;
		case SP_CURSOR_FETCH_NEXT:
			Assert(nrows > 0);
			/* fetch in forward direction */
			SPI_scroll_cursor_fetch_dest(portal, FETCH_FORWARD, nrows, CreateDestReceiver(DestSPI));
			break;
		case SP_CURSOR_FETCH_PREV:
			Assert(nrows > 0);
			/* fetch in backward direction */
			SPI_scroll_cursor_fetch_dest(portal, FETCH_BACKWARD, nrows, CreateDestReceiver(DestSPI));
			break;
		case SP_CURSOR_FETCH_LAST:
			/* advance to end, back up abs(nrows)-1 rows */
			SPI_scroll_cursor_move(portal, FETCH_ABSOLUTE, -nrows - 1);
			/* if needed, return some rows */
			if (nrows > 0)
				SPI_scroll_cursor_fetch_dest(portal, FETCH_FORWARD, nrows, CreateDestReceiver(DestSPI));
			break;
		case SP_CURSOR_FETCH_ABSOLUTE:
			/* rewind to start, advance count-1 rows */
			SPI_scroll_cursor_move(portal, FETCH_ABSOLUTE, rownum - 1);
			Assert(nrows > 0);
			/* fetch in forward direction */
			SPI_scroll_cursor_fetch_dest(portal, FETCH_FORWARD, nrows, CreateDestReceiver(DestSPI));
			break;
		case SP_CURSOR_FETCH_RELATIVE:
		case SP_CURSOR_FETCH_REFRESH:
		case SP_CURSOR_FETCH_INFO:
		case SP_CURSOR_FETCH_PREV_NOADJUST:
		case SP_CURSOR_FETCH_SKIP_UPDT_CNCY:
		default:
			Assert(0);
	}

	if (SPI_result != 0)
		elog(ERROR, "error in SPI_scroll_cursor_fetch: %d", SPI_result);

	/*
	 * In case of FETCH_FIRST/FETCH_LAST with 0 nrows, we just moved cursor
	 * and no actual fetch is called. SPI_tuptable can be NULL. skip storing
	 * the result
	 */
	if (SPI_tuptable)
	{
		/* store result in fetch buffer */
		tuplestore_clear(hentry->fetch_buffer);

		oldcontext = MemoryContextSwitchTo(CursorHashtabContext);
		for (rno = 0; rno < SPI_processed; ++rno)
			tuplestore_puttuple(hentry->fetch_buffer, SPI_tuptable->vals[rno]);
		MemoryContextSwitchTo(oldcontext);

		tuplestore_rescan(hentry->fetch_buffer);

		/* send the result */
		receiver = pltsql_result_receiver(portal);

		slot = MakeSingleTupleTableSlot(hentry->tupdesc, &TTSOpsMinimalTuple);
		receiver->rStartup(receiver, (int) CMD_SELECT, hentry->tupdesc);
		while (tuplestore_gettupleslot(hentry->fetch_buffer, true, false, slot))
			receiver->receiveSlot(slot, receiver);
		receiver->rShutdown(receiver);
		receiver->rDestroy(receiver);
	}

	/* update cursor status */
	pltsql_update_cursor_fetch_status(curname, SPI_processed == 0 ? -1 : 0);
	pltsql_update_cursor_row_count(curname, SPI_processed);
	pltsql_update_cursor_last_operation(curname, 2);

	/* If AUTO_CLOSE is set and we fetched all the result, close the cursor */
	if ((hentry->cursor_options & TSQL_CURSOR_OPT_AUTO_CLOSE) &&
		portal->atEnd)
	{
		execute_sp_cursorclose(cursor_handle);
	}

	if ((rc = SPI_finish()) != SPI_OK_FINISH)
		elog(ERROR, "SPI_finish failed: %s", SPI_result_code_string(rc));

	return 0;
}

/* the struct is not changed after PG_TRY(), so it need not be volatile */
#define API_CURSOR_CALL(function_call) \
	CursorCall	cursor_call = begin_cursor_call(); \
	volatile int rc = 0; \
	PG_TRY(); \
	{ \
		rc = function_call; \
	} \
	PG_CATCH(); \
	{ \
		end_cursor_call(&cursor_call, true); \
		PG_RE_THROW(); \
	} \
	PG_END_TRY(); \
	end_cursor_call(&cursor_call, false); \
	return rc

int
api_sp_cursoropen(int *cursor_handle, const char *stmt, int *pscrollopt, int *pccopt, int *row_count, int nparams, Datum *values, const char *nulls)
{
	API_CURSOR_CALL(execute_sp_cursoropen_old(cursor_handle, stmt, pscrollopt, pccopt, row_count, nparams, values, nulls));
}

int
api_sp_cursorexecute(int stmt_handle, int *cursor_handle, int *pscrollopt, int *pccopt, int *rowcount, int nparams, Datum *values, const char *nulls)
{
	API_CURSOR_CALL(execute_sp_cursorexecute(stmt_handle, cursor_handle, pscrollopt, pccopt, rowcount, nparams, values, nulls));
}

int
api_sp_cursorprepexec(int *stmt_handle, int *cursor_handle, const char *stmt, int options, int *pscrollopt, int *pccopt, int *row_count, int nparams, int nBindParams, Oid *boundParamsOidList, Datum *values, const char *nulls)
{
	API_CURSOR_CALL(execute_sp_cursorprepexec(stmt_handle, cursor_handle, stmt, options, pscrollopt, pccopt, row_count, nparams, nBindParams, boundParamsOidList, values, nulls));
}

int
api_sp_cursorfetch(int cursor_handle, int *pfetchtype, int *prownum, int *pnrows)
{
	API_CURSOR_CALL(execute_sp_cursorfetch(cursor_handle, pfetchtype, prownum, pnrows));
}

#define BITMAPSIZE(natts) (((natts-1)/8)+1)

int
execute_sp_cursoroption(int cursor_handle, int code, int value)
{
	int			rc;
	char		curname[NAMEDATALEN];
	CursorHashEnt *hentry;
	Portal		portal;
	MemoryContext oldcontext;
	MemoryContext savedPortalCxt;

	/*
	 * Connect to SPI manager. should be handled in the same way with
	 * pltsql_inline_handler()
	 */
	savedPortalCxt = PortalContext;
	if (PortalContext == NULL)
		PortalContext = MessageContext;
	if ((rc = SPI_connect()) != SPI_OK_CONNECT)
		elog(ERROR, "SPI_connect failed: %s", SPI_result_code_string(rc));
	PortalContext = savedPortalCxt;

	validate_sp_cursoroption_params(code, value);

	snprintf(curname, NAMEDATALEN, "%d", cursor_handle);
	hentry = (CursorHashEnt *) hash_search(CursorHashTable, curname, HASH_FIND, NULL);
	if (hentry == NULL)
		elog(ERROR, "cursor \"%s\" does not exist", curname);

	portal = pltsql_find_cursor_portal(hentry->curname);
	if (portal == NULL)
		elog(ERROR, "portal \"%s\" does not exist", hentry->curname);
	if (portal->tupDesc == NULL)
		elog(ERROR, "portal \"%s\" does not have tupeDesc", hentry->curname);

	switch (code)
	{
		case SP_CURSOR_OPTION_CODE_TEXTPTR_ONLY:
			{
				if (hentry->textptr_only_bitmap == NULL)
				{
					oldcontext = MemoryContextSwitchTo(CursorHashtabContext);
					hentry->textptr_only_bitmap = (char *) palloc0(BITMAPSIZE(portal->tupDesc->natts));
					MemoryContextSwitchTo(oldcontext);
				}

				if (value == 0) /* ALL */
				{
					memset(hentry->textptr_only_bitmap, 0xff, BITMAPSIZE(portal->tupDesc->natts));
				}
				else if (value > 0 && value <= portal->tupDesc->natts)
				{
					int			idx = value - 1;

					hentry->textptr_only_bitmap[idx / 8] |= (0x1 << (idx & 7));
				}
				else
					elog(ERROR, "cursoroption value %d is out of range", value);
				break;
			}
		case SP_CURSOR_OPTION_CODE_TEXTDATA:
			{
				if (hentry->textptr_only_bitmap == NULL)
				{
					oldcontext = MemoryContextSwitchTo(CursorHashtabContext);
					hentry->textptr_only_bitmap = (char *) palloc0(BITMAPSIZE(portal->tupDesc->natts));
					MemoryContextSwitchTo(oldcontext);
				}

				if (value == 0) /* ALL */
				{
					memset(hentry->textptr_only_bitmap, 0x00, BITMAPSIZE(portal->tupDesc->natts));
				}
				else if (value > 0 && value <= portal->tupDesc->natts)
				{
					int			idx = value - 1;

					hentry->textptr_only_bitmap[idx / 8] &= ~(0x1 << (idx & 7));
				}
				else
					elog(ERROR, "cursoroption value %d is out of range", value);
				break;
			}
		default:
			Assert(0);
	}

	if ((rc = SPI_finish()) != SPI_OK_FINISH)
		elog(ERROR, "SPI_finish failed: %s", SPI_result_code_string(rc));

	return 0;
}

int
execute_sp_cursoroption2(int cursor_handle, int code, const char *value)
{
	/* TODO: handled along with updable cursor */
	return 0;
}

int
execute_sp_cursorclose(int cursor_handle)
{
	int			rc;
	char		curname[NAMEDATALEN];
	CursorHashEnt *hentry;
	Portal		portal;
	MemoryContext savedPortalCxt;

	/*
	 * Connect to SPI manager. should be handled in the same way with
	 * pltsql_inline_handler()
	 */
	savedPortalCxt = PortalContext;
	if (PortalContext == NULL)
		PortalContext = MessageContext;
	if ((rc = SPI_connect()) != SPI_OK_CONNECT)
		elog(ERROR, "SPI_connect failed: %s", SPI_result_code_string(rc));
	PortalContext = savedPortalCxt;

	snprintf(curname, NAMEDATALEN, "%d", cursor_handle);
	hentry = (CursorHashEnt *) hash_search(CursorHashTable, curname, HASH_FIND, NULL);
	if (hentry == NULL)
		elog(ERROR, "cursor \"%s\" does not exist", curname);

	portal = pltsql_find_cursor_portal(hentry->curname);
	if (portal == NULL)
		elog(ERROR, "portal \"%s\" does not exist", hentry->curname);

	if (IS_TDS_CLIENT() && portal->portalPinned)

		UnpinPortal(portal);

	SPI_cursor_close(portal);

	pltsql_update_cursor_row_count(curname, 0);
	pltsql_update_cursor_last_operation(curname, 6);

	pltsql_delete_cursor_entry(curname, false);

	if ((rc = SPI_finish()) != SPI_OK_FINISH)
		elog(ERROR, "SPI_finish failed: %s", SPI_result_code_string(rc));

	return 0;
}

/*
 * sp_cursoropen: prepare + execute
 * sp_cursorprepare: prepare + save_plan
 * sp_cursorexecute: execute
 * sp_cursorprepexec: prepare + save_plan + exectue
 */
static int
execute_sp_cursoropen_common(int *stmt_handle, int *cursor_handle, const char *stmt, int *pscrollopt, int *pccopt, int *row_count, int nparams, int nBindParams, Oid *boundParamsOidList, Datum *values, const char *nulls, bool prepare, bool save_plan, bool execute)
{
	int			rc;
	int			scrollopt;
	int			ccopt;
	int			cursor_options;
	bool		found;
	SPIPlanPtr	plan;
	CursorPreparedHandleHashEnt *phentry;
	CursorHashEnt *hentry;
	Portal		portal;
	MemoryContext oldcontext;
	MemoryContext savedPortalCxt;
	PLtsql_stmt_execsql *parse_result;
	PLtsql_function *func;
	char *stmt_copy;
	char *tsql_stmt = NULL; /* Use this for potentially modified statement */

	/*
	 * Connect to SPI manager. should be handled in the same way with
	 * pltsql_inline_handler()
	 */
	savedPortalCxt = PortalContext;
	if (PortalContext == NULL)
		PortalContext = MessageContext;
	if ((rc = SPI_connect()) != SPI_OK_CONNECT)
		elog(ERROR, "SPI_connect failed: %s", SPI_result_code_string(rc));
	PortalContext = savedPortalCxt;

	/* cursor options */
	scrollopt = (pscrollopt ? *pscrollopt : 0);
	ccopt = (pccopt ? *pccopt : 0);
	cursor_options = validate_and_get_sp_cursoropen_params(scrollopt, ccopt);

	if (prepare)
	{
		/*
		 * This entire block is to parse the statement by antlr and use the statement for
		 * cursor execution. This is necessary in some use case, for example when we have
		 * PostgreSQL reversed keywords in query which is valid in TSQL.
		 * Antlr parser will add the quotes at necessary places in query so that Postgres engine
		 * can resolve this query correctly.
		 */
		if (stmt)
		{
			/* Copy the original statement, because we don't want to use the resultant query in every case. */
			stmt_copy = pstrdup(stmt);
			/* Send to antlr parser */
			func = pltsql_compile_inline(stmt_copy, NULL);

			/*
			 * Check the node list of type PLtsql_stmt_type. Cursor only support single statement.
			 * If there are more than 1 statement we will through the error. func->action-body
			 * returned by pltsql_compile_inline generally contains two default nodes, PLTSQL_STMT_INIT being first
			 * and PLTSQL_STMT_RETURN being last. In case of empty statement only PLTSQL_STMT_RETURN node will be present.
			 * So total number of nodes should be 3 for valid cursor execution. Actual query statement will be at second 
			 * position of type PLTSQL_STMT_EXECSQL.
			 *
			 * This is defensive code, where we only assign the tsql_stmt variable to parsed query,
			 * if the cmd_type is PLTSQL_STMT_EXECSQL. There might be other types of cmd_type like
			 * PLTSQL_STMT_EXECSQL (for procedures), for them we will keep the old behavior.
			 * list length should be checked first before trying to deference second node from the list.
			 * FIXME:We are handling only PLtsql_stmt_execsql type statement, but TSQL support procedure with
			 * single statement. We also need to explore all other statement types for completion. 
			 */
			if(list_length(func->action->body) == 3 &&
				((PLtsql_stmt *) lsecond(func->action->body))->cmd_type == PLTSQL_STMT_EXECSQL)
			{
				parse_result = (PLtsql_stmt_execsql *) lsecond(func->action->body);
				tsql_stmt = pstrdup(parse_result->sqlstmt->query);
			}

			/*Free up function memory as this is not needed anymore */
			pltsql_free_function_memory(func);
		}

		/* prepare plan and insert a cursor entry */
		plan = SPI_prepare_cursor(tsql_stmt?tsql_stmt:stmt, nBindParams, boundParamsOidList, cursor_options);
		if (plan == NULL)
			return 1;			/* procedure failed */
		/* Free memory if tsql_stmt is not null */
		if (tsql_stmt)
			pfree((void *)tsql_stmt);

		if (save_plan)
		{
			*stmt_handle = get_next_cursor_prepared_handle();
			phentry = (CursorPreparedHandleHashEnt *) hash_search(CursorPreparedHandleHashTable, stmt_handle, HASH_ENTER, &found);
			Assert(!found);		/* already checked in
								 * get_next_cursor_prepared_handle() */

			phentry->handle = *stmt_handle;
			phentry->plan = plan;
			phentry->cursor_options = cursor_options;
			phentry->argtypmods = NULL;

			SPI_keepplan(plan);
		}
	}
	else						/* !prepare */
	{
		phentry = (CursorPreparedHandleHashEnt *) hash_search(CursorPreparedHandleHashTable, stmt_handle, HASH_FIND, NULL);
		if (phentry == NULL)
			elog(ERROR, "can't find stmt_handle: %u", *stmt_handle);
		if (phentry->plan == NULL)
			elog(ERROR, "can't find prepared plan for %u", *stmt_handle);

		plan = phentry->plan;
		cursor_options = phentry->cursor_options;
	}

	Assert(plan);

	if (execute)
	{
		bool		read_only;
		char		curname[NAMEDATALEN];
		bool		snapshot_pushed = false;

		if (SPI_getargcount(plan) != nparams)
			ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
							errmsg("the numeber of arguments in plan mismatches with inputs")));

		read_only = (cursor_options & TSQL_CURSOR_OPT_READ_ONLY);

		*cursor_handle = get_next_cursor_handle();

		if (cursor_handle != NULL)
			snprintf(curname, NAMEDATALEN, "%d", *cursor_handle);

		/* add new cursor entry */
		hentry = pltsql_insert_cursor_entry(curname, NULL, cursor_options, cursor_handle);
		hentry->api_cursor = true;

		/* open cursor */
		PG_TRY();
		{
			if (read_only && !ActiveSnapshotSet())
			{
				/*
				 * Other than SPI_execute, SPI_cursor_open expects there is
				 * already an active snapshot in read-only mode. If
				 * sp_cursoropen is used in SQL batch, there maybe no active
				 * snapshot because we don't use normal PG path.
				 */
				PushActiveSnapshot(GetTransactionSnapshot());
				snapshot_pushed = true;
			}

			portal = SPI_cursor_open(hentry->curname, plan, values, nulls, read_only);
			if (portal == NULL)
				elog(ERROR, "could not open cursor: %s", SPI_result_code_string(SPI_result));

			oldcontext = MemoryContextSwitchTo(CursorHashtabContext);
			hentry->tupdesc = CreateTupleDescCopy(portal->tupDesc);
			MemoryContextSwitchTo(oldcontext);

			/*
			 * row_count can be ignored if AUTO_FETCH is not specified.
			 * Currently we don't support AUTO_FETCH so we do not need to
			 * handle row_count
			 */
			Assert(row_count == NULL || (scrollopt & SP_CURSOR_SCROLLOPT_AUTO_FETCH) == 0);
		}
		PG_CATCH();
		{
			pltsql_delete_cursor_entry(hentry->curname, true);
			if (snapshot_pushed)
				PopActiveSnapshot();
			if (!save_plan)
				SPI_freeplan(plan);

			PG_RE_THROW();
		}
		PG_END_TRY();

		pltsql_update_cursor_fetch_status(hentry->curname, 0);
		pltsql_update_cursor_last_operation(hentry->curname, 1);
		if (snapshot_pushed)
			PopActiveSnapshot();
	}

	if (prepare && !save_plan)
		SPI_freeplan(plan);

	if ((rc = SPI_finish()) != SPI_OK_FINISH)
		elog(ERROR, "SPI_finish failed: %s", SPI_result_code_string(rc));

	return 0;
	/* success */
}

static int
validate_and_get_sp_cursoropen_params(int scrollopt, int ccopt)
{
	int			curoptions = 0;

	/*
	 * As of now, only READ ONLY cursors are supported.  Scroll locks,
	 * optimistic and update-in-place cursors are not yet supported.
	 */
	if ((ccopt & SP_CURSOR_CCOPT_READ_ONLY) == 0)
	{
		/* check the accepted options */
		if (!(ccopt & SP_CURSOR_CCOPT_CHECK_ACCEPTED_OPTS))
			elog(ERROR, "only READ ONLY cursors are supported");

		if ((ccopt & SP_CURSOR_CCOPT_READ_ONLY) == 0)
			elog(ERROR, "only READ ONLY cursors are supported");
	}

	curoptions |= TSQL_CURSOR_OPT_READ_ONLY;

	/*
	 * Also, allow-direct cursors are not supported, but we'll allow it to be
	 * executed as normal cursor.  So, clear the flag unconditionally so that
	 * we can send the correct scrollopt OUT parameter value.
	 */
	scrollopt &= ~SP_CURSOR_CCOPT_ALLOW_DIRECT;

	if (scrollopt & SP_CURSOR_SCROLLOPT_AUTO_CLOSE)
	{
		if ((scrollopt & ~SP_CURSOR_SCROLLOPT_AUTO_CLOSE & ~SP_CURSOR_SCROLLOPT_FAST_FORWARD & ~SP_CURSOR_SCROLLOPT_FORWARD_ONLY) != 0)
			elog(ERROR, "cursor auto-close cannot be used with other SCROLLOPT options except FAST_FORWARD and FORWARD_ONLY");
	}

	if (scrollopt & SP_CURSOR_SCROLLOPT_AUTO_FETCH)
		elog(ERROR, "cursor auto-fetch is not yet implemented.");

	/* TODO: cursor sensitivity option handling */

	/*
	 * We're always going to fetch in binary format. Also, cursor opened via
	 * sp_cursoropen is global. We will set OPT_HOLD to make the portal
	 * accessible even if transaction is committed. Portal should be released
	 * via sp_cursorclose()
	 */
	curoptions = CURSOR_OPT_BINARY | CURSOR_OPT_HOLD;

	if (scrollopt & SP_CURSOR_SCROLLOPT_FORWARD_ONLY)
	{
		curoptions |= CURSOR_OPT_NO_SCROLL;
	}
	else if ((ccopt & SP_CURSOR_SCROLLOPT_CHECK_ACCEPTED_TYPES) &&
			 (ccopt & SP_CURSOR_SCROLLOPT_FORWARD_ONLY_ACCEPTABLE))
	{
		curoptions |= CURSOR_OPT_NO_SCROLL;
	}
	else
	{
		curoptions |= CURSOR_OPT_SCROLL;
	}

	if (scrollopt & SP_CURSOR_SCROLLOPT_AUTO_CLOSE)
	{
		curoptions |= TSQL_CURSOR_OPT_AUTO_CLOSE;
	}

	return curoptions;
}

static void
validate_sp_cursor_params(int opttype, int rownum, const char *tablename, List *values)
{
	if (opttype & SP_CURSOR_OPTTYPE_UPDATE)
		elog(ERROR, "sp_cursor UPDATE is not yet implmeneted.");

	if (opttype & SP_CURSOR_OPTTYPE_DELETE)
		elog(ERROR, "sp_cursor DELETE is not yet implmeneted.");

	if (opttype & SP_CURSOR_OPTTYPE_INSERT)
		elog(ERROR, "sp_cursor INSERT is not yet implmeneted.");

	if (opttype & SP_CURSOR_OPTTYPE_LOCK)
		elog(ERROR, "sp_cursor LOCK is not yet implmeneted.");

	if (opttype & SP_CURSOR_OPTTYPE_ABSOLUTE)
		elog(ERROR, "sp_cursor ABSOLUTE is not yet implmeneted.");
}

static void
validate_and_get_sp_cursorfetch_params(int *fetchtype_in, int *rownum_in, int *nrows_in, int *fetchtype_out, int *rownum_out, int *nrows_out)
{
	/* fetchtype */
	if (fetchtype_in != NULL)
	{
		switch (*fetchtype_in)
		{
			case SP_CURSOR_FETCH_FIRST:
			case SP_CURSOR_FETCH_NEXT:
			case SP_CURSOR_FETCH_PREV:
			case SP_CURSOR_FETCH_LAST:
			case SP_CURSOR_FETCH_ABSOLUTE:
				break;

				/*
				 * The following cursor options are not supported in postgres.
				 * Although postgres supports the relative cursor fetch
				 * option, but the behaviour in TDS protocol is very different
				 * from postgres.
				 */
			case SP_CURSOR_FETCH_RELATIVE:
			case SP_CURSOR_FETCH_REFRESH:
			case SP_CURSOR_FETCH_INFO:
			case SP_CURSOR_FETCH_PREV_NOADJUST:
			case SP_CURSOR_FETCH_SKIP_UPDT_CNCY:
				elog(ERROR, "cursor fetch type %X not supported", *fetchtype_in);
				elog(ERROR, "invalid cursor fetch type %X", *fetchtype_in);
				break;
			default:
				elog(ERROR, "invalid cursor fetch type %X", *fetchtype_in);
		}

		*fetchtype_out = *fetchtype_in;
	}
	else
	{
		*fetchtype_out = SP_CURSOR_FETCH_NEXT;
	}

	/* rownum */
	if (rownum_in != NULL)
	{
		/*
		 * Rownum is used to specify the row position for the ABSOLUTE and
		 * INFO fetchtype.  And, it serves as the row offset for the fetchtype
		 * bit value RELATIVE.  It is ignored for all other values.
		 */
		if (*fetchtype_in != SP_CURSOR_FETCH_ABSOLUTE &&
			*fetchtype_in != SP_CURSOR_FETCH_RELATIVE &&
			*fetchtype_in != SP_CURSOR_FETCH_INFO)
			*rownum_out = -1;
		else
			*rownum_out = *rownum_in;
	}
	else
	{
		*rownum_out = -1;
	}

	/* nrows */
	if (nrows_in != NULL)
	{
		/*
		 * For the fetchtype values of NEXT, PREV, ABSOLUTE, RELATIVE, and
		 * PREV_NOADJUST, an nrow value of 0 is not valid.
		 */
		if (*nrows_in == 0)
		{
			if (*fetchtype_in == SP_CURSOR_FETCH_NEXT ||
				*fetchtype_in == SP_CURSOR_FETCH_PREV ||
				*fetchtype_in == SP_CURSOR_FETCH_ABSOLUTE ||
				*fetchtype_in == SP_CURSOR_FETCH_RELATIVE ||
				*fetchtype_in == SP_CURSOR_FETCH_PREV_NOADJUST)
				elog(ERROR, "invalid nrow value 0 for cursor type %X", *fetchtype_in);
		}

		*nrows_out = *nrows_in;
	}
	else
	{
		/* If nrows is not specified, the default value is 20 rows. */
		*nrows_out = 20;
	}
}

static void
validate_sp_cursoroption_params(int code, int value)
{
	if ((code == SP_CURSOR_OPTION_CODE_SCROLLOPT) ||
		(code == SP_CURSOR_OPTION_CODE_CCOPT) ||
		(code == SP_CURSOR_OPTION_CODE_ROWCOUNT))
		elog(ERROR, "cursoroption code %X not supported", code);
}

Datum
pltsql_cursor_show_textptr_only_column_indexes(PG_FUNCTION_ARGS)
{
	uint32		cursor_handle;
	char		curname[NAMEDATALEN];
	CursorHashEnt *hentry;
	Portal		portal;
	StringInfoData buffer;
	int			i,
				j,
				k;

	cursor_handle = PG_GETARG_INT32(0);
	snprintf(curname, NAMEDATALEN, "%u", cursor_handle);

	hentry = (CursorHashEnt *) hash_search(CursorHashTable, curname, HASH_FIND, NULL);
	if (hentry == NULL)
	{
		elog(ERROR, "cursor_handle %u does not exist", cursor_handle);
	}

	if (hentry->textptr_only_bitmap == NULL)
	{
		PG_RETURN_TEXT_P(cstring_to_text(""));
	}

	portal = pltsql_find_cursor_portal(hentry->curname);
	if (portal == NULL)
		elog(ERROR, "portal \"%s\" does not exist", hentry->curname);
	if (portal->tupDesc == NULL)
		elog(ERROR, "portal \"%s\" does not have tupeDesc", hentry->curname);

	k = 1;
	initStringInfo(&buffer);
	for (i = 0; i < BITMAPSIZE(portal->tupDesc->natts); ++i)
	{
		for (j = 0; j < 8; ++j, k++)
		{
			if (hentry->textptr_only_bitmap[i] & (0x1 << j))
			{
				if (buffer.len == 0)
					appendStringInfo(&buffer, "%d", k);
				else
					appendStringInfo(&buffer, ", %d", k);
			}

			if (k >= portal->tupDesc->natts)
				break;
		}
	}

	PG_RETURN_TEXT_P(cstring_to_text(buffer.data));
}

Datum
pltsql_get_last_cursor_handle(PG_FUNCTION_ARGS)
{
	return current_cursor_handle;
}

Datum
pltsql_get_last_stmt_handle(PG_FUNCTION_ARGS)
{
	return current_cursor_prepared_handle;
}

/*
 * reset_cached_cursor:
 *		Cleans up all the stale cursor states and resets the cursor handles.
 *		This function should be called when a connection is cancelled or terminated.
 */
void
reset_cached_cursor(void)
{
	HASH_SEQ_STATUS hash_seq;
	CursorHashEnt *hentry;
	CursorPreparedHandleHashEnt *phentry;

	while (language_cursors != NIL)
		destroy_cursor((CursorHashEnt *) llast(language_cursors));

	/* Iterate through the CursorHashTable and clean up each cursor. */
	hash_seq_init(&hash_seq, CursorHashTable);
	while ((hentry = (CursorHashEnt *) hash_seq_search(&hash_seq)) != NULL)
	{
		/* Clean up the cursor data. */
		if (hentry && hentry->tupdesc)
		{
			FreeTupleDesc(hentry->tupdesc);
			hentry->tupdesc = NULL;
		}
		if (hentry && hentry->fetch_buffer)
		{
			tuplestore_end(hentry->fetch_buffer);
			hentry->fetch_buffer = NULL;
		}
		if (hentry && hentry->textptr_only_bitmap)
		{
			pfree(hentry->textptr_only_bitmap);
			hentry->textptr_only_bitmap = NULL;
		}
	}

	/* Iterate through the CursorPreparedHandleHashTable and clean up each prepared cursor. */
	hash_seq_init(&hash_seq, CursorPreparedHandleHashTable);
	while ((phentry = (CursorPreparedHandleHashEnt *) hash_seq_search(&hash_seq)) != NULL)
	{
		if (phentry && phentry->plan)
		{
			SPI_freeplan(phentry->plan);
			phentry->plan = NULL;
		}
	}

	hash_destroy(CursorHashTable);
	hash_destroy(CursorPreparedHandleHashTable);
	CursorHashTable = NULL;
	CursorPreparedHandleHashTable = NULL;

	/* Re-create the cursor-related data structures. */
	pltsql_create_cursor_htab();
	/* Reset cursor handles. */
	current_cursor_handle = CURSOR_HANDLE_INVALID;
	current_cursor_prepared_handle = CURSOR_PREPARED_HANDLE_START;

	/* Reset sp_cursor_params. */
	reset_sp_cursor_params();
}

/*
 * The plan of a prepared cursor knows the types of its parameters but not
 * their lengths, precisions and scales.  sp_cursorexecute needs both to
 * convert the values it is given.
 */
void
pltsql_set_cursor_param_typmods(int handle, int nargs, const int32 *argtypmods)
{
	CursorPreparedHandleHashEnt *phentry;

	phentry = (CursorPreparedHandleHashEnt *) hash_search(CursorPreparedHandleHashTable, &handle, HASH_FIND, NULL);
	if (phentry == NULL || nargs <= 0)
		return;

	phentry->argtypmods = MemoryContextAlloc(CursorHashtabContext, nargs * sizeof(int32));
	memcpy(phentry->argtypmods, argtypmods, nargs * sizeof(int32));
}

/* Returns the number of parameters whose types are known */
int
pltsql_get_cursor_param_types(int handle, Oid **argtypes, int32 **argtypmods)
{
	CursorPreparedHandleHashEnt *phentry;
	int			nargs;

	phentry = (CursorPreparedHandleHashEnt *) hash_search(CursorPreparedHandleHashTable, &handle, HASH_FIND, NULL);
	if (phentry == NULL || phentry->plan == NULL)
		return 0;				/* sp_cursorexecute reports this */

	nargs = SPI_getargcount(phentry->plan);
	*argtypes = palloc(nargs * sizeof(Oid));
	*argtypmods = palloc(nargs * sizeof(int32));
	for (int i = 0; i < nargs; i++)
	{
		(*argtypes)[i] = SPI_getargtypeid(phentry->plan, i);
		(*argtypmods)[i] = phentry->argtypmods ? phentry->argtypmods[i] : -1;
	}
	return nargs;
}
