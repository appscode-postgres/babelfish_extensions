/*-------------------------------------------------------------------------
 *
 * columnstore.c
 *	  Row storage emulation of SQL Server columnstore indexes.
 *
 * With babelfishpg_tsql.escape_hatch_index_columnstore = ignore, columnstore
 * DDL is accepted and the table stays an ordinary heap.  The index object
 * must exist, so that DROP INDEX, ALTER INDEX, duplicate name checks and
 * sys.indexes work, but it must never reject data which the table accepts:
 * a columnstore index may cover 1024 columns of any size, far beyond the
 * btree limits of 32 columns and about 2700 bytes per entry.
 *
 * So every emulated index is the same thing:
 *
 *		CREATE INDEX name ON t ((1)) WITH (bbf_columnstore = ...) WHERE false
 *
 * The predicate is checked before an index entry is formed, so the index
 * never contains anything and no value of any column is ever looked at.  It
 * is not unique, depends on no column (dropping or altering columns behaves
 * as without the index), cannot serve any query, and does not prevent HOT
 * updates.  The reloption survives dump and restore and is what sys.indexes
 * reports the index type from.
 *
 *-------------------------------------------------------------------------
 */
#include "postgres.h"

#include "access/htup_details.h"
#include "access/reloptions.h"
#include "access/table.h"
#include "access/xact.h"
#include "catalog/dependency.h"
#include "catalog/namespace.h"
#include "catalog/pg_class.h"
#include "catalog/pg_constraint.h"
#include "catalog/pg_index.h"
#include "commands/defrem.h"
#include "commands/tablecmds.h"
#include "nodes/makefuncs.h"
#include "utils/lsyscache.h"
#include "utils/rel.h"
#include "utils/relcache.h"
#include "utils/syscache.h"

#include "columnstore.h"

extern char *construct_unique_index_name(char *index_name, char *relation_name);
extern void report_info_or_warning(int elevel, char *message);

/* value of the bbf_columnstore reloption of an index, or NULL */
static char *
get_columnstore_kind(Oid indexid)
{
	HeapTuple	tuple;
	Datum		datum;
	bool		isnull;
	char	   *result = NULL;

	tuple = SearchSysCache1(RELOID, ObjectIdGetDatum(indexid));
	if (!HeapTupleIsValid(tuple))
		return NULL;

	datum = SysCacheGetAttr(RELOID, tuple, Anum_pg_class_reloptions, &isnull);
	if (!isnull)
	{
		ListCell   *lc;

		foreach(lc, untransformRelOptions(datum))
		{
			DefElem    *def = (DefElem *) lfirst(lc);

			if (strcmp(def->defname, BBF_COLUMNSTORE_RELOPTION) == 0)
				result = defGetString(def);
		}
	}
	ReleaseSysCache(tuple);

	return result;
}

bool
bbf_is_columnstore_index(Oid indexid)
{
	return get_columnstore_kind(indexid) != NULL;
}

/* does the table have a columnstore index, optionally of the given kind? */
static bool
table_has_columnstore_index(Oid relid, const char *kind, Oid ignore_index)
{
	Relation	rel = table_open(relid, AccessShareLock);
	bool		result = false;
	ListCell   *lc;

	foreach(lc, RelationGetIndexList(rel))
	{
		Oid			indexid = lfirst_oid(lc);
		char	   *found;

		if (indexid == ignore_index)
			continue;
		found = get_columnstore_kind(indexid);
		if (found && (!kind || strcmp(found, kind) == 0))
			result = true;
	}
	table_close(rel, AccessShareLock);

	return result;
}

bool
bbf_table_has_columnstore_index(Oid relid)
{
	return table_has_columnstore_index(relid, NULL, InvalidOid);
}

bool
bbf_is_columnstore_request(IndexStmt *stmt)
{
	ListCell   *lc;

	foreach(lc, stmt->options)
	{
		if (strcmp(lfirst_node(DefElem, lc)->defname, BBF_COLUMNSTORE_REQUEST) == 0)
			return true;
	}
	return false;
}

/*
 * Remove the inline indexes of a CREATE TABLE statement (the T-SQL grammar
 * puts IndexStmts into tableElts) and return them, ready to be run once the
 * table exists.  Modifies stmt, so the caller must own a copy.
 */
List *
bbf_extract_inline_indexes(CreateStmt *stmt)
{
	List	   *elements = NIL;
	List	   *indexes = NIL;
	ListCell   *lc;

	foreach(lc, stmt->tableElts)
	{
		Node	   *element = (Node *) lfirst(lc);

		if (IsA(element, IndexStmt))
		{
			IndexStmt  *index = (IndexStmt *) element;

			index->relation = copyObject(stmt->relation);
			indexes = lappend(indexes, index);
		}
		else
			elements = lappend(elements, element);
	}
	stmt->tableElts = elements;

	return indexes;
}

/* DROP_EXISTING = ON: drop the index of the same name, if there is one */
Oid
bbf_find_existing_index(IndexStmt *stmt, Oid relid, bool columnstore)
{
	char	   *name = construct_unique_index_name(stmt->idxname, stmt->relation->relname);
	Oid			indexid = get_relname_relid(name, get_rel_namespace(relid));
	HeapTuple	tuple;
	bool		on_this_table;

	/* the index of a PRIMARY KEY or UNIQUE constraint keeps its plain name */
	if (!OidIsValid(indexid))
		indexid = get_relname_relid(stmt->idxname, get_rel_namespace(relid));
	if (!OidIsValid(indexid))
		return InvalidOid;

	tuple = SearchSysCache1(INDEXRELID, ObjectIdGetDatum(indexid));
	if (!HeapTupleIsValid(tuple))
		return InvalidOid;
	on_this_table = ((Form_pg_index) GETSTRUCT(tuple))->indrelid == relid;
	ReleaseSysCache(tuple);
	if (!on_this_table)
		return InvalidOid;

	/* replacing it would silently lose the uniqueness */
	if (OidIsValid(get_index_constraint(indexid)))
		ereport(ERROR,
				(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
				 errmsg(columnstore ? "index \"%s\" enforces a constraint and cannot be replaced by a columnstore index"
						: "index \"%s\" enforces a constraint and cannot be replaced",
						stmt->idxname)));

	return indexid;
}

/*
 * Validate a columnstore index request and turn it into the empty index
 * described at the top of this file.  Modifies stmt, so the caller must own
 * a copy.
 */
void
bbf_prepare_columnstore_index(IndexStmt *stmt)
{
	char	   *kind = NULL;
	bool		drop_existing = false;
	bool		clustered;
	Oid			relid;
	Oid			existing = InvalidOid;
	List	   *options = NIL;
	List	   *columns = NIL;
	IndexElem  *key;
	A_Const    *one;
	A_Const    *never;
	ListCell   *lc;

	foreach(lc, stmt->options)
	{
		DefElem    *def = lfirst_node(DefElem, lc);

		if (strcmp(def->defname, BBF_COLUMNSTORE_REQUEST) == 0)
			kind = defGetString(def);
		else if (strcmp(def->defname, BBF_COLUMNSTORE_DROP_EXISTING) == 0)
			drop_existing = true;
		else
			options = lappend(options, def);
	}
	Assert(kind);
	clustered = strcmp(kind, "clustered") == 0;

	if (!clustered && stmt->indexParams == NIL)
		ereport(ERROR,
				(errcode(ERRCODE_SYNTAX_ERROR),
				 errmsg("a nonclustered columnstore index requires a column list")));

	/* same lock and permission check as CREATE INDEX, before anything else */
	relid = RangeVarGetRelidExtended(stmt->relation,
									 drop_existing ? AccessExclusiveLock : ShareLock,
									 0, RangeVarCallbackOwnsRelation, NULL);

	foreach(lc, stmt->indexParams)
	{
		IndexElem  *elem = lfirst_node(IndexElem, lc);
		ListCell   *prev;

		if (!elem->name || get_attnum(relid, elem->name) == InvalidAttrNumber)
			ereport(ERROR,
					(errcode(ERRCODE_UNDEFINED_COLUMN),
					 errmsg("column \"%s\" does not exist",
							elem->name ? elem->name : "(expression)")));
		foreach(prev, columns)
		{
			if (strcmp((char *) lfirst(prev), elem->name) == 0)
				ereport(ERROR,
						(errcode(ERRCODE_DUPLICATE_COLUMN),
						 errmsg("column \"%s\" is listed more than once in the columnstore index",
								elem->name)));
		}
		columns = lappend(columns, elem->name);
	}

	if (drop_existing)
		existing = bbf_find_existing_index(stmt, relid, true);

	if (clustered && table_has_columnstore_index(relid, "clustered", existing))
		ereport(ERROR,
				(errcode(ERRCODE_DUPLICATE_OBJECT),
				 errmsg("cannot create more than one clustered columnstore index on table \"%s\"",
						stmt->relation->relname)));

	if (OidIsValid(existing))
	{
		ObjectAddress address;

		ObjectAddressSet(address, RelationRelationId, existing);
		performDeletion(&address, DROP_RESTRICT, 0);
		CommandCounterIncrement();
	}

	one = makeNode(A_Const);
	one->val.ival.type = T_Integer;
	one->val.ival.ival = 1;
	one->location = -1;

	never = makeNode(A_Const);
	never->val.boolval.type = T_Boolean;
	never->val.boolval.boolval = false;
	never->location = -1;

	key = makeNode(IndexElem);
	key->expr = (Node *) one;
	key->ordering = SORTBY_DEFAULT;
	key->nulls_ordering = SORTBY_NULLS_DEFAULT;

	stmt->indexParams = list_make1(key);
	stmt->indexIncludingParams = NIL;
	stmt->whereClause = (Node *) never;
	stmt->unique = false;
	stmt->nulls_not_distinct = false;
	stmt->options = lappend(options,
							makeDefElem(BBF_COLUMNSTORE_RELOPTION,
										(Node *) makeString(kind), -1));

	/* a plain NOTICE would not reach TDS clients */
	report_info_or_warning(NOTICE,
						   psprintf("COLUMNSTORE index \"%s\" is emulated by row storage in Babelfish",
									stmt->idxname ? stmt->idxname : ""));
}
