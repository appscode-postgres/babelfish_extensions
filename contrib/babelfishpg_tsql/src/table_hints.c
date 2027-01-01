/*-------------------------------------------------------------------------
 *
 * table_hints.c
 *	  Table hints that lock: UPDLOCK, XLOCK, READPAST, NOWAIT, HOLDLOCK,
 *	  TABLOCK and TABLOCKX
 *
 * The way of a hint through the system:
 *
 * 1. The T-SQL parser (pass_table_hints in tsqlIface.cpp) checks the hints
 *	  of a table and passes those that have an effect to the backend parser,
 *	  which keeps them in the RangeVar (tsql_mark_table_hints).
 *
 * 2. When the statement is analyzed, a condition bbf_table_hint('table', bits)
 *	  is added to its WHERE clause (bbf_hints_select, bbf_hints_dml). So they
 *	  are stored with a view, and go through the rewriter.
 *
 * 3. The planner hook (bbf_hints_plan) takes the condition out again, and
 *	  - lets the query lock the rows it reads (UPDLOCK, XLOCK), as a SELECT FOR
 *		UPDATE does, with SKIP LOCKED for READPAST and NOWAIT for NOWAIT. This
 *		needs no more privileges than the SELECT. Where PostgreSQL cannot lock
 *		the rows of a query (DISTINCT, GROUP BY, aggregates, window functions),
 *		the table is read through a subquery that locks;
 *	  - adds a test to each row (READPAST without UPDLOCK);
 *	  - adds a list of things to do before the plan runs, as the target list of
 *		a plan node of its own at the end of PlannedStmt.subplans, which is
 *		initialized with the others but never run.
 *	  A hint never makes a query fail that runs without it: where the lock cannot
 *	  be taken, the query runs as if the hint was not there.
 *
 * 4. ExecutorStart (bbf_hints_executor_start) does those things: locks on a
 *	  table, locks on a key (HOLDLOCK), and the rows that an UPDATE or DELETE
 *	  with READPAST or NOWAIT is going to change. The statement then gets a
 *	  snapshot that is taken when the locks are held, so that it sees what the
 *	  session that it waited for has done.
 *
 *-------------------------------------------------------------------------
 */
#include "postgres.h"

#include "access/genam.h"
#include "access/heapam.h"
#include "access/htup_details.h"
#include "access/multixact.h"
#include "access/nbtree.h"
#include "access/table.h"
#include "access/tableam.h"
#include "access/transam.h"
#include "access/xact.h"
#include "access/xlog.h"
#include "catalog/namespace.h"
#include "catalog/pg_am.h"
#include "catalog/pg_collation.h"
#include "catalog/pg_class.h"
#include "catalog/pg_inherits.h"
#include "catalog/pg_operator.h"
#include "catalog/pg_proc.h"
#include "catalog/pg_type.h"
#include "executor/executor.h"
#include "common/hashfn.h"
#include "miscadmin.h"
#include "nodes/makefuncs.h"
#include "nodes/nodeFuncs.h"
#include "optimizer/clauses.h"
#include "optimizer/optimizer.h"
#include "optimizer/planner.h"
#include "parser/parse_func.h"
#include "parser/parse_relation.h"
#include "parser/parser.h"
#include "parser/parsetree.h"
#include "rewrite/rewriteManip.h"
#include "storage/bufmgr.h"
#include "storage/lmgr.h"
#include "storage/lock.h"
#include "storage/proc.h"
#include "storage/procarray.h"
#include "utils/builtins.h"
#include "utils/datum.h"
#include "utils/fmgroids.h"
#include "utils/lsyscache.h"
#include "utils/memutils.h"
#include "utils/rel.h"
#include "utils/relcache.h"
#include "utils/snapmgr.h"
#include "utils/syscache.h"

#include "multidb.h"
#include "pltsql.h"
#include "table_hints.h"
#include "update_set.h"

extern PLtsql_execstate *get_current_tsql_estate(void);

#define HINTS_RESNAME "bbf_hints"

/* what there is to do before the plan runs; the first value of each item */
#define ITEM_ISOLATION	1		/* error 650 */
#define ITEM_TABLE		2		/* relid, lock mode, nowait */
#define ITEM_KEY		3		/* relid, strength, nowait, index, unique, keys, then for each: operator, collation, value */
#define ITEM_ROWS		4		/* the plan that locks the rows an UPDATE or DELETE changes */

PG_FUNCTION_INFO_V1(bbf_table_hint);
PG_FUNCTION_INFO_V1(bbf_row_free);

/*
 * A call of bbf_row_free that the planner hook has made, which passes a row of
 * a heap that the query reads, and not any oid and tid. The parser gives this
 * form only to functions with a syntax of their own, so that no call in a
 * query has it. (The location would not do: it is lost on the way to a
 * parallel worker.)
 */
#define PLANNED_CALL	COERCE_SQL_SYNTAX

/*
 * The mark. It is taken out of every query before it is planned, except for
 * the body of an inline function: the hints have no effect there.
 */
Datum
bbf_table_hint(PG_FUNCTION_ARGS)
{
	PG_RETURN_BOOL(true);
}

/*
 * READPAST without UPDLOCK: is the row free for a reader? A row that another
 * transaction has changed or deleted, or has locked with XLOCK, is not; one
 * that it has locked with UPDLOCK is, as in SQL Server. (A row that another
 * transaction has inserted is not visible in the first place.)
 */
Datum
bbf_row_free(PG_FUNCTION_ARGS)
{
	Oid			relid;
	ItemPointer tid;
	Relation	rel;
	Buffer		buffer;
	Page		page;
	bool		is_free = true;

	if (fcinfo->flinfo->fn_expr == NULL || !IsA(fcinfo->flinfo->fn_expr, FuncExpr) ||
		((FuncExpr *) fcinfo->flinfo->fn_expr)->funcformat != PLANNED_CALL)
		ereport(ERROR,
				(errcode(ERRCODE_INSUFFICIENT_PRIVILEGE),
				 errmsg("bbf_row_free cannot be called directly")));

	/* the null row of an outer join */
	if (PG_ARGISNULL(0) || PG_ARGISNULL(1))
		PG_RETURN_BOOL(true);
	relid = PG_GETARG_OID(0);
	tid = PG_GETARG_ITEMPOINTER(1);

	rel = RelationIdGetRelation(relid);
	if (!RelationIsValid(rel))
		elog(ERROR, "could not open relation with OID %u", relid);

	buffer = ReadBuffer(rel, ItemPointerGetBlockNumber(tid));
	LockBuffer(buffer, BUFFER_LOCK_SHARE);
	page = BufferGetPage(buffer);
	if (ItemPointerGetOffsetNumber(tid) <= PageGetMaxOffsetNumber(page))
	{
		ItemId		lp = PageGetItemId(page, ItemPointerGetOffsetNumber(tid));

		if (ItemIdIsNormal(lp))
		{
			HeapTupleHeader tup = (HeapTupleHeader) PageGetItem(page, lp);
			uint16		infomask = tup->t_infomask;
			uint16		infomask2 = tup->t_infomask2;
			TransactionId xmax = HeapTupleHeaderGetRawXmax(tup);

			LockBuffer(buffer, BUFFER_LOCK_UNLOCK);
			if (infomask & HEAP_XMAX_INVALID)
				 /* free */ ;
			else if (infomask & HEAP_XMAX_IS_MULTI)
			{
				MultiXactMember *members;
				int			n;

				if (!HEAP_LOCKED_UPGRADED(infomask))
				{
					n = GetMultiXactIdMembers(xmax, &members, false, HEAP_XMAX_IS_LOCKED_ONLY(infomask));
					for (int i = 0; i < n; i++)
						if (members[i].status >= MultiXactStatusForUpdate &&
							!TransactionIdIsCurrentTransactionId(members[i].xid) &&
							TransactionIdIsInProgress(members[i].xid))
							is_free = false;
					if (n > 0)
						pfree(members);
				}
			}
			else if (TransactionIdIsValid(xmax) &&
					 (!HEAP_XMAX_IS_LOCKED_ONLY(infomask) ||
					  (HEAP_XMAX_IS_EXCL_LOCKED(infomask) && (infomask2 & HEAP_KEYS_UPDATED))) &&
					 !TransactionIdIsCurrentTransactionId(xmax) &&
					 TransactionIdIsInProgress(xmax))
				is_free = false;
			ReleaseBuffer(buffer);
			RelationClose(rel);
			PG_RETURN_BOOL(is_free);
		}
	}
	UnlockReleaseBuffer(buffer);
	RelationClose(rel);
	PG_RETURN_BOOL(true);
}

static Oid
table_hint_oid(void)
{
	static Oid	cache = InvalidOid;
	static const Oid args[2] = {TEXTOID, INT4OID};

	return bbf_sys_func("bbf_table_hint", 2, args, &cache);
}

static Oid
row_free_oid(void)
{
	static Oid	cache = InvalidOid;
	static const Oid args[2] = {OIDOID, TIDOID};

	return bbf_sys_func("bbf_row_free", 2, args, &cache);
}

static Oid
locked_tids_oid(void)
{
	static Oid	cache = InvalidOid;

	return bbf_sys_func("bbf_locked_tids", 0, NULL, &cache);
}

/* ------------------------------------------------------------------------
 * Analysis: from the RangeVar to the WHERE clause
 * ------------------------------------------------------------------------
 */

/* the hints in a RangeVar, which loses them */
static int
take_hints(RangeVar *rv)
{
	int			bits = 0;

	if (rv != NULL && (((unsigned char) rv->relpersistence) & 0x80))
	{
		bits = ((unsigned char) rv->relpersistence) & 0x7f;
		rv->relpersistence = RELPERSISTENCE_PERMANENT;
	}
	return bits;
}

static Node *
make_hint_mark(const char *name, int bits)
{
	A_Const    *n = makeNode(A_Const);
	A_Const    *b = makeNode(A_Const);
	TypeCast   *tc = makeNode(TypeCast);

	n->val.sval.type = T_String;
	n->val.sval.sval = pstrdup(name);
	n->location = -1;
	tc->arg = (Node *) n;
	tc->typeName = SystemTypeName("text");
	tc->location = -1;
	b->val.ival.type = T_Integer;
	b->val.ival.ival = bits;
	b->location = -1;
	return (Node *) makeFuncCall(list_make2(makeString("sys"), makeString("bbf_table_hint")),
								 list_make2(tc, b), COERCE_EXPLICIT_CALL, -1);
}

static void
collect_from_hints(Node *item, RangeVar *target, List **marks)
{
	if (item == NULL)
		return;
	if (IsA(item, RangeVar))
	{
		RangeVar   *rv = (RangeVar *) item;
		int			bits;

		if (rv == target)
			return;
		bits = take_hints(rv);
		if (bits != 0)
			*marks = lappend(*marks, make_hint_mark(rv->alias ? rv->alias->aliasname : rv->relname, bits));
	}
	else if (IsA(item, JoinExpr))
	{
		collect_from_hints(((JoinExpr *) item)->larg, target, marks);
		collect_from_hints(((JoinExpr *) item)->rarg, target, marks);
	}
	else if (IsA(item, RangeTableSample))
		collect_from_hints(((RangeTableSample *) item)->relation, target, marks);
}

static void
add_marks(Node **where, List *marks)
{
	if (marks == NIL)
		return;
	if (*where)
		marks = lappend(marks, *where);
	*where = list_length(marks) == 1 ? (Node *) linitial(marks) : (Node *) makeBoolExpr(AND_EXPR, marks, -1);
}

void
bbf_hints_select(SelectStmt *stmt)
{
	List	   *marks = NIL;
	ListCell   *lc;

	foreach(lc, stmt->fromClause)
		collect_from_hints((Node *) lfirst(lc), NULL, &marks);

	/* PIVOT builds statements of its own from the parts of this one */
	if (!stmt->isPivot)
		add_marks(&stmt->whereClause, marks);
}

/*
 * TOP (n) PERCENT counts the rows with a copy of the statement, which reads
 * and does not lock: only READPAST matters for the number of rows.
 */
typedef struct HintSave
{
	RangeVar   *rv;
	char		value;
} HintSave;

static void
save_from_hints(Node *item, List **saved)
{
	if (item == NULL)
		return;
	if (IsA(item, RangeVar))
	{
		RangeVar   *rv = (RangeVar *) item;

		if (((unsigned char) rv->relpersistence) & 0x80)
		{
			HintSave   *s = palloc(sizeof(HintSave));
			int			bits = take_hints(rv) & BBF_HINT_READPAST;

			s->rv = rv;
			s->value = (char) (0x80 | bits);
			*saved = lappend(*saved, s);
		}
	}
	else if (IsA(item, JoinExpr))
	{
		save_from_hints(((JoinExpr *) item)->larg, saved);
		save_from_hints(((JoinExpr *) item)->rarg, saved);
	}
	else if (IsA(item, RangeTableSample))
		save_from_hints(((RangeTableSample *) item)->relation, saved);
}

/* the copy for the count gets READPAST only */
void
bbf_hints_readpast_only(SelectStmt *stmt)
{
	List	   *saved = NIL;
	ListCell   *lc;

	foreach(lc, stmt->fromClause)
		save_from_hints((Node *) lfirst(lc), &saved);
	foreach(lc, saved)
	{
		HintSave   *s = (HintSave *) lfirst(lc);

		if (((unsigned char) s->value) & 0x7f)
			s->rv->relpersistence = s->value;
	}
}

static bool
read_only_walker(Node *node, void *context)
{
	if (node == NULL)
		return false;
	if (IsA(node, RangeVar))
	{
		int			bits = take_hints((RangeVar *) node);

		if (bits & BBF_HINT_READPAST)
			((RangeVar *) node)->relpersistence = (char) (0x80 | (bits & (BBF_HINT_READPAST | BBF_HINT_HOLDLOCK)));
		return false;
	}
	return raw_expression_tree_walker(node, read_only_walker, context);
}

/* only READPAST is left of the hints in a query that cannot lock */
void
bbf_hints_read_only(Node *node)
{
	(void) read_only_walker(node, NULL);
}

/* UPDATE and DELETE: target is the table of the FROM clause that is changed, if it is there */
void
bbf_hints_dml(RangeVar *relation, RangeVar *target, List *from, Node **where)
{
	List	   *marks = NIL;
	ListCell   *lc;
	int			bits;

	bits = take_hints(relation);
	if (target != NULL && target != relation)
		bits |= take_hints(target);
	foreach(lc, from)
		collect_from_hints((Node *) lfirst(lc), target, &marks);

	/* the statement locks the rows that it changes anyway */
	bits &= ~(BBF_HINT_UPDLOCK | BBF_HINT_XLOCK);

	/* WHERE CURRENT OF has to stay the whole condition */
	if (*where && IsA(*where, CurrentOfExpr))
		return;
	if (bits != 0)
		marks = lappend(marks, make_hint_mark("", bits));
	add_marks(where, marks);
}

/* ------------------------------------------------------------------------
 * Planning
 * ------------------------------------------------------------------------
 */
typedef struct HintContext
{
	List	   *items;			/* target entries: what to do before the plan runs */
	bool		no_rowlock;		/* rows cannot be locked: a scrollable cursor, a read-only function */
	bool		have_rows;		/* an ITEM_ROWS is there, one is all that there can be */
	const char *query_string;
	ParamListInfo boundParams;
	Query	   *top;
} HintContext;

typedef struct HintMark
{
	char	   *name;
	int			bits;
} HintMark;

static void hints_query(Query *q, int inherited, bool recursive_term, Node *rn_limit, HintContext *cxt);

static bool
has_hint_walker(Node *node, void *context)
{
	if (node == NULL)
		return false;
	if (IsA(node, FuncExpr) && ((FuncExpr *) node)->funcid == *(Oid *) context)
		return true;
	if (IsA(node, Query))
		return query_tree_walker((Query *) node, has_hint_walker, context, 0);
	return expression_tree_walker(node, has_hint_walker, context);
}

/* take the marks out of a condition */
static Node *
take_marks(Node *qual, List **marks)
{
	if (qual == NULL)
		return NULL;
	if (IsA(qual, FuncExpr) && ((FuncExpr *) qual)->funcid == table_hint_oid())
	{
		FuncExpr   *f = (FuncExpr *) qual;
		Node	   *name = eval_const_expressions(NULL, (Node *) linitial(f->args));
		Node	   *bits = eval_const_expressions(NULL, (Node *) lsecond(f->args));

		if (IsA(name, Const) && IsA(bits, Const) && !((Const *) name)->constisnull && !((Const *) bits)->constisnull)
		{
			HintMark   *m = palloc(sizeof(HintMark));

			m->name = TextDatumGetCString(((Const *) name)->constvalue);
			m->bits = DatumGetInt32(((Const *) bits)->constvalue);
			*marks = lappend(*marks, m);
		}
		return NULL;
	}
	if (IsA(qual, BoolExpr) && ((BoolExpr *) qual)->boolop == AND_EXPR)
	{
		BoolExpr   *b = (BoolExpr *) qual;
		List	   *args = NIL;
		ListCell   *lc;

		foreach(lc, b->args)
		{
			Node	   *n = take_marks((Node *) lfirst(lc), marks);

			if (n)
				args = lappend(args, n);
		}
		if (args == NIL)
			return NULL;
		if (list_length(args) == 1)
			return (Node *) linitial(args);
		b->args = args;
	}
	return qual;
}

static Node *
and_quals(Node *a, Node *b)
{
	if (a == NULL)
		return b;
	if (b == NULL)
		return a;
	return (Node *) makeBoolExpr(AND_EXPR, list_make2(a, b), -1);
}

/* tables whose row can be missing in a row of the join */
static void
nullable_rels(Node *jt, bool nullable, Bitmapset **rels)
{
	if (jt == NULL)
		return;
	if (IsA(jt, RangeTblRef))
	{
		if (nullable)
			*rels = bms_add_member(*rels, ((RangeTblRef *) jt)->rtindex);
	}
	else if (IsA(jt, FromExpr))
	{
		ListCell   *lc;

		foreach(lc, ((FromExpr *) jt)->fromlist)
			nullable_rels((Node *) lfirst(lc), nullable, rels);
	}
	else if (IsA(jt, JoinExpr))
	{
		JoinExpr   *j = (JoinExpr *) jt;

		nullable_rels(j->larg, nullable || j->jointype == JOIN_RIGHT || j->jointype == JOIN_FULL, rels);
		nullable_rels(j->rarg, nullable || j->jointype == JOIN_LEFT || j->jointype == JOIN_FULL, rels);
	}
}

static bool
rel_in_jointree(Node *jt, int rti)
{
	if (jt == NULL)
		return false;
	if (IsA(jt, RangeTblRef))
		return ((RangeTblRef *) jt)->rtindex == rti;
	if (IsA(jt, FromExpr))
	{
		ListCell   *lc;

		foreach(lc, ((FromExpr *) jt)->fromlist)
			if (rel_in_jointree((Node *) lfirst(lc), rti))
				return true;
	}
	else if (IsA(jt, JoinExpr))
		return rel_in_jointree(((JoinExpr *) jt)->larg, rti) || rel_in_jointree(((JoinExpr *) jt)->rarg, rti);
	return false;
}

/* put a condition on a table at the place where the table is in the join */
static Node *
filter_rel(Node *jt, int rti, Node *qual)
{
	if (jt == NULL)
		return NULL;
	if (IsA(jt, RangeTblRef))
	{
		if (((RangeTblRef *) jt)->rtindex == rti)
			return (Node *) makeFromExpr(list_make1(jt), qual);
	}
	else if (IsA(jt, FromExpr))
	{
		FromExpr   *f = (FromExpr *) jt;
		ListCell   *lc;

		foreach(lc, f->fromlist)
		{
			Node	   *n = (Node *) lfirst(lc);

			if (IsA(n, RangeTblRef) && ((RangeTblRef *) n)->rtindex == rti)
				f->quals = and_quals(f->quals, qual);
			else
				lfirst(lc) = filter_rel(n, rti, qual);
		}
	}
	else if (IsA(jt, JoinExpr))
	{
		((JoinExpr *) jt)->larg = filter_rel(((JoinExpr *) jt)->larg, rti, qual);
		((JoinExpr *) jt)->rarg = filter_rel(((JoinExpr *) jt)->rarg, rti, qual);
	}
	return jt;
}

/* READPAST for a table whose rows are not locked */
static void
add_row_free(Query *q, int rti)
{
	List	   *args;

	if (!OidIsValid(row_free_oid()))
		return;
	args = list_make2(makeVar(rti, TableOidAttributeNumber, OIDOID, -1, InvalidOid, 0),
					  makeVar(rti, SelfItemPointerAttributeNumber, TIDOID, -1, InvalidOid, 0));
	q->jointree = (FromExpr *) filter_rel((Node *) q->jointree, rti,
										  (Node *) makeFuncExpr(row_free_oid(), BOOLOID, args, InvalidOid, InvalidOid, PLANNED_CALL));
}

/*
 * A table with rows that other sessions can lock. Table variables and
 * temporary tables are private, system views and catalogs are not locked, and
 * another access method than heap need not know row locks.
 */
static bool
is_lockable(RangeTblEntry *rte)
{
	HeapTuple	tp;
	Form_pg_class c;
	Oid			nsp;
	bool		ok;

	if (rte->rtekind != RTE_RELATION || rte->relid < FirstNormalObjectId)
		return false;
	tp = SearchSysCache1(RELOID, ObjectIdGetDatum(rte->relid));
	if (!HeapTupleIsValid(tp))
		return false;
	c = (Form_pg_class) GETSTRUCT(tp);
	ok = (c->relkind == RELKIND_PARTITIONED_TABLE ||
		  (c->relkind == RELKIND_RELATION && c->relam == HEAP_TABLE_AM_OID)) &&
		c->relpersistence != RELPERSISTENCE_TEMP;
	nsp = c->relnamespace;
	ReleaseSysCache(tp);
	if (ok)
	{
		char	   *name = get_namespace_name(nsp);

		ok = name != NULL && !is_shared_schema(name);
	}
	return ok;
}

static Const *
int_const(int32 v)
{
	return makeConst(INT4OID, -1, InvalidOid, sizeof(int32), Int32GetDatum(v), false, true);
}

static void
add_item(HintContext *cxt, Expr *e)
{
	cxt->items = lappend(cxt->items,
						 makeTargetEntry(e, list_length(cxt->items) + 1,
										 cxt->items == NIL ? pstrdup(HINTS_RESNAME) : NULL, false));
}

static void
add_item_int(HintContext *cxt, int32 v)
{
	add_item(cxt, (Expr *) int_const(v));
}

static void
add_item_table(HintContext *cxt, Oid relid, LOCKMODE mode, bool nowait)
{
	add_item_int(cxt, ITEM_TABLE);
	add_item_int(cxt, (int32) relid);
	add_item_int(cxt, mode);
	add_item_int(cxt, nowait);
}

/* ------ HOLDLOCK: the key that is read ------ */

typedef struct KeyQual
{
	AttrNumber	attno;
	Oid			opno;			/* column = value */
	Oid			collation;
	Expr	   *value;
	bool		plain;			/* the column itself, and not a cast of it */
} KeyQual;

/* any column of this or an outer query, or a subquery */
static bool
not_constant_walker(Node *node, void *context)
{
	if (node == NULL)
		return false;
	if (IsA(node, Var) || IsA(node, SubLink) || IsA(node, Aggref) || IsA(node, GroupingFunc) ||
		IsA(node, WindowFunc) || IsA(node, CurrentOfExpr) || IsA(node, PlaceHolderVar) ||
		IsA(node, Query) || IsA(node, SetToDefault) || IsA(node, CaseTestExpr))
		return true;
	if (IsA(node, Param) && ((Param *) node)->paramkind != PARAM_EXTERN)
		return true;
	return expression_tree_walker(node, not_constant_walker, context);
}

static Var *
column_of(Node *n, int rti, bool *plain)
{
	*plain = true;
	for (;;)
	{
		if (n == NULL)
			return NULL;
		if (IsA(n, Var))
			break;
		if (IsA(n, RelabelType))
			n = (Node *) ((RelabelType *) n)->arg;
		else if (IsA(n, FuncExpr) && ((FuncExpr *) n)->funcformat != COERCE_EXPLICIT_CALL && ((FuncExpr *) n)->args != NIL)
		{
			/* an implicit cast of the column: good for the name of the key, not for the index */
			*plain = false;
			n = (Node *) linitial(((FuncExpr *) n)->args);
		}
		else
			return NULL;
	}
	if (((Var *) n)->varno != rti || ((Var *) n)->varlevelsup != 0 || ((Var *) n)->varattno <= 0)
		return NULL;
	return (Var *) n;
}

static void
key_quals(Node *qual, int rti, List **keys)
{
	OpExpr	   *op;
	Node	   *l;
	Node	   *r;
	Var		   *var;
	bool		plain;
	Oid			opno;
	RegProcedure lhash;
	RegProcedure rhash;
	KeyQual    *k;

	if (qual == NULL)
		return;
	if (IsA(qual, BoolExpr) && ((BoolExpr *) qual)->boolop == AND_EXPR)
	{
		ListCell   *lc;

		foreach(lc, ((BoolExpr *) qual)->args)
			key_quals((Node *) lfirst(lc), rti, keys);
		return;
	}
	if (!IsA(qual, OpExpr) || list_length(((OpExpr *) qual)->args) != 2)
		return;
	op = (OpExpr *) qual;
	l = (Node *) linitial(op->args);
	r = (Node *) lsecond(op->args);
	opno = op->opno;
	var = column_of(l, rti, &plain);
	if (var == NULL)
	{
		Node	   *t = l;

		var = column_of(r, rti, &plain);
		l = r;
		r = t;
		opno = get_commutator(opno);
	}
	if (var == NULL || !OidIsValid(opno) || not_constant_walker(r, NULL) || contain_volatile_functions(r))
		return;
	if (!get_op_hash_functions(opno, &lhash, &rhash))
		return;
	k = palloc(sizeof(KeyQual));
	k->attno = var->varattno;
	k->opno = opno;
	k->collation = op->inputcollid;
	k->value = (Expr *) eval_const_expressions(NULL, copyObject(r));
	k->plain = plain;
	fix_opfuncids((Node *) k->value);
	*keys = lappend(*keys, k);
}

static KeyQual *
find_key(List *keys, AttrNumber attno)
{
	ListCell   *lc;

	foreach(lc, keys)
		if (((KeyQual *) lfirst(lc))->attno == attno)
			return (KeyQual *) lfirst(lc);
	return NULL;
}

/* the conditions that hold for every row that the query reads from the table */
static void
jointree_key_quals(Node *jt, int rti, List **keys)
{
	if (jt == NULL)
		return;
	if (IsA(jt, FromExpr))
	{
		ListCell   *lc;

		key_quals(((FromExpr *) jt)->quals, rti, keys);
		foreach(lc, ((FromExpr *) jt)->fromlist)
			jointree_key_quals((Node *) lfirst(lc), rti, keys);
	}
	else if (IsA(jt, JoinExpr) && ((JoinExpr *) jt)->jointype == JOIN_INNER)
	{
		key_quals(((JoinExpr *) jt)->quals, rti, keys);
		jointree_key_quals(((JoinExpr *) jt)->larg, rti, keys);
		jointree_key_quals(((JoinExpr *) jt)->rarg, rti, keys);
	}
}

/*
 * HOLDLOCK with UPDLOCK or XLOCK, and on the target of an UPDATE or DELETE. SQL
 * Server locks the range of keys that the statement reads, so that no row can
 * appear in it until the transaction ends. There is no such lock in
 * PostgreSQL. What is done instead holds among the statements that have these
 * hints: an advisory lock on the name of the key. The name is that of an index
 * and the values of its leading columns that the statement compares with "=".
 * Statements that name fewer columns of the same index wait for those that
 * name more, and the other way around. If no index can be used that way, it is
 * the whole table, which is also what SQL Server locks when it has to scan it.
 */
static void
add_item_key(HintContext *cxt, Query *q, int rti, int bits)
{
	RangeTblEntry *rte = rt_fetch(rti, q->rtable);
	List	   *keys = NIL;
	List	   *best = NIL;
	Oid			best_index = InvalidOid;
	bool		best_unique = false;
	Relation	rel;
	ListCell   *lc;

	jointree_key_quals((Node *) q->jointree, rti, &keys);

	rel = table_open(rte->relid, AccessShareLock);
	if (keys != NIL)
	{
		foreach(lc, RelationGetIndexList(rel))
		{
			Relation	idx = index_open(lfirst_oid(lc), AccessShareLock);
			Form_pg_index form = idx->rd_index;
			List	   *cols = NIL;
			bool		unique = form->indisunique;

			if (form->indisvalid && idx->rd_rel->relam == BTREE_AM_OID &&
				RelationGetIndexPredicate(idx) == NIL && RelationGetIndexExpressions(idx) == NIL)
			{
				for (int i = 0; i < form->indnkeyatts; i++)
				{
					KeyQual    *k = find_key(keys, form->indkey.values[i]);

					if (k == NULL)
						break;
					cols = lappend(cols, k);
					if (!k->plain || get_op_opfamily_strategy(k->opno, idx->rd_opfamily[i]) != BTEqualStrategyNumber ||
						(OidIsValid(idx->rd_indcollation[i]) && idx->rd_indcollation[i] != k->collation))
						unique = false;
				}
				if (list_length(cols) != form->indnkeyatts)
					unique = false;
				/* a unique key that is complete wins, then the longest */
				if (cols != NIL &&
					((unique && !best_unique) ||
					 (unique == best_unique && list_length(cols) > list_length(best))))
				{
					best = cols;
					best_index = RelationGetRelid(idx);
					best_unique = unique;
				}
			}
			index_close(idx, NoLock);
		}
	}
	table_close(rel, NoLock);

	add_item_int(cxt, ITEM_KEY);
	add_item_int(cxt, (int32) rte->relid);
	add_item_int(cxt, (bits & BBF_HINT_XLOCK) ? LockTupleExclusive : LockTupleNoKeyExclusive);
	add_item_int(cxt, (bits & BBF_HINT_NOWAIT) != 0);
	add_item_int(cxt, (int32) best_index);
	add_item_int(cxt, best_unique && is_lockable(rte) && get_rel_relkind(rte->relid) == RELKIND_RELATION);
	add_item_int(cxt, list_length(best));
	foreach(lc, best)
	{
		KeyQual    *k = (KeyQual *) lfirst(lc);

		add_item_int(cxt, (int32) k->opno);
		add_item_int(cxt, (int32) k->collation);
		add_item(cxt, k->value);
	}
}

/* ------ UPDLOCK, XLOCK: the rows that are read ------ */

/* only the plain SELECT: see CheckSelectLocking */
static bool
can_lock_rows(Query *q)
{
	return q->commandType == CMD_SELECT && !q->setOperations && !q->distinctClause && !q->groupClause &&
		!q->groupingSets && !q->havingQual && !q->hasAggs && !q->hasWindowFuncs && !q->hasTargetSRFs;
}

static LockWaitPolicy
wait_policy(int bits)
{
	return (bits & BBF_HINT_READPAST) ? LockWaitSkip : (bits & BBF_HINT_NOWAIT) ? LockWaitError : LockWaitBlock;
}

static void
add_row_mark(Query *q, int rti, LockClauseStrength strength, LockWaitPolicy policy)
{
	RangeTblEntry *rte = rt_fetch(rti, q->rtable);
	RowMarkClause *rc = get_parse_rowmark(q, rti);

	if (rc != NULL)
	{
		rc->strength = Max(rc->strength, strength);
		rc->waitPolicy = Max(rc->waitPolicy, policy);
		return;
	}
	/* the lock that an UPDATE takes: one that waits for a shared lock on the table (TABLOCK, HOLDLOCK) */
	if (rte->rellockmode < RowExclusiveLock)
	{
		rte->rellockmode = RowExclusiveLock;
		LockRelationOid(rte->relid, RowExclusiveLock);
	}
	rc = makeNode(RowMarkClause);
	rc->rti = rti;
	rc->strength = strength;
	rc->waitPolicy = policy;
	rc->pushedDown = false;
	q->rowMarks = lappend(q->rowMarks, rc);
	q->hasForUpdate = true;
}

typedef struct VarUseContext
{
	int			varno;
	int			sublevels_up;
} VarUseContext;

static bool
uses_system_column_walker(Node *node, VarUseContext *cxt)
{
	if (node == NULL)
		return false;
	if (IsA(node, Var))
		return ((Var *) node)->varno == cxt->varno && ((Var *) node)->varlevelsup == cxt->sublevels_up &&
			((Var *) node)->varattno <= 0;
	if (IsA(node, Query))
	{
		bool		result;

		cxt->sublevels_up++;
		result = query_tree_walker((Query *) node, uses_system_column_walker, cxt, 0);
		cxt->sublevels_up--;
		return result;
	}
	return expression_tree_walker(node, uses_system_column_walker, cxt);
}

typedef struct SysVarContext
{
	int			varno;
	int			sublevels_up;
	int			ctid;			/* the columns that they become */
	int			tableoid;
} SysVarContext;

static bool
system_vars_walker(Node *node, SysVarContext *cxt)
{
	if (node == NULL)
		return false;
	if (IsA(node, Var))
	{
		Var		   *var = (Var *) node;

		if (var->varno != cxt->varno || var->varlevelsup != cxt->sublevels_up || var->varattno > 0)
			return false;
		if (var->varattno == SelfItemPointerAttributeNumber)
			var->varattno = cxt->ctid;
		else if (var->varattno == TableOidAttributeNumber)
			var->varattno = cxt->tableoid;
		var->varattnosyn = 0;
		var->varnosyn = 0;
		return false;
	}
	if (IsA(node, Query))
	{
		cxt->sublevels_up++;
		(void) query_tree_walker((Query *) node, system_vars_walker, cxt, 0);
		cxt->sublevels_up--;
		return false;
	}
	return expression_tree_walker(node, system_vars_walker, cxt);
}

static bool
other_system_column_walker(Node *node, VarUseContext *cxt)
{
	if (node == NULL)
		return false;
	if (IsA(node, Var))
		return ((Var *) node)->varno == cxt->varno && ((Var *) node)->varlevelsup == cxt->sublevels_up &&
			((Var *) node)->varattno <= 0 && ((Var *) node)->varattno != SelfItemPointerAttributeNumber &&
			((Var *) node)->varattno != TableOidAttributeNumber;
	if (IsA(node, Query))
	{
		bool		result;

		cxt->sublevels_up++;
		result = query_tree_walker((Query *) node, other_system_column_walker, cxt, 0);
		cxt->sublevels_up--;
		return result;
	}
	return expression_tree_walker(node, other_system_column_walker, cxt);
}

/*
 * The query around a ROW_NUMBER() that asks for the first rows only, WHERE rn <=
 * n: the n, as the value of a LIMIT. The rows after them must not be locked,
 * or the next session would find nothing that is left for it.
 */
static Node *
row_number_limit(Query *q, int rti, Query *sub)
{
	List	   *quals;
	ListCell   *lc;
	WindowClause *wc;

	if (!sub->hasWindowFuncs || list_length(sub->windowClause) != 1 || sub->hasAggs || sub->groupClause ||
		sub->distinctClause || sub->setOperations || sub->limitCount || sub->limitOffset || sub->hasTargetSRFs)
		return NULL;
	wc = (WindowClause *) linitial(sub->windowClause);
	if (wc->partitionClause != NIL || q->jointree == NULL)
		return NULL;

	quals = make_ands_implicit((Expr *) q->jointree->quals);
	foreach(lc, quals)
	{
		OpExpr	   *op = (OpExpr *) lfirst(lc);
		Node	   *l;
		Node	   *r;
		Oid			opno;
		TargetEntry *tle;
		MinMaxExpr *mm;
		int			strategy = 0;
		ListCell   *lc2;
		int			nwindow = 0;

		if (!IsA(op, OpExpr) || list_length(op->args) != 2)
			continue;
		l = (Node *) linitial(op->args);
		r = (Node *) lsecond(op->args);
		opno = op->opno;
		if (!IsA(l, Var))
		{
			Node	   *t = l;

			l = r;
			r = t;
			opno = get_commutator(opno);
		}
		if (!IsA(l, Var) || ((Var *) l)->varno != rti || ((Var *) l)->varlevelsup != 0 || ((Var *) l)->varattno <= 0 ||
			!OidIsValid(opno) || not_constant_walker(r, NULL) || contain_volatile_functions(r))
			continue;
		tle = get_tle_by_resno(sub->targetList, ((Var *) l)->varattno);
		if (tle == NULL || !IsA(tle->expr, WindowFunc) || ((WindowFunc *) tle->expr)->winfnoid != F_ROW_NUMBER)
			continue;
		foreach(lc2, sub->targetList)
			if (contain_window_function((Node *) ((TargetEntry *) lfirst(lc2))->expr))
				nwindow++;
		if (nwindow != 1)
			return NULL;

		foreach_ptr(OpIndexInterpretation, oi, get_op_index_interpretation(opno))
			if (strategy == 0)
				strategy = oi->cmptype;
		if (strategy != COMPARE_EQ && strategy != COMPARE_LE && strategy != COMPARE_LT)
			continue;

		r = copyObject(r);
		if (exprType(r) == INT4OID)
			r = (Node *) makeFuncExpr(F_INT8_INT4, INT8OID, list_make1(r), InvalidOid, InvalidOid, COERCE_IMPLICIT_CAST);
		else if (exprType(r) == INT2OID)
			r = (Node *) makeFuncExpr(F_INT8_INT2, INT8OID, list_make1(r), InvalidOid, InvalidOid, COERCE_IMPLICIT_CAST);
		else if (exprType(r) != INT8OID)
			continue;
		if (strategy == COMPARE_LT)
			r = (Node *) makeFuncExpr(F_INT8MI, INT8OID,
									  list_make2(r, makeConst(INT8OID, -1, InvalidOid, sizeof(int64), Int64GetDatum(1), false, true)),
									  InvalidOid, InvalidOid, COERCE_EXPLICIT_CALL);

		/* no LIMIT below 0, and NULL is none at all */
		mm = makeNode(MinMaxExpr);
		mm->minmaxtype = INT8OID;
		mm->op = IS_GREATEST;
		mm->args = list_make2(r, makeConst(INT8OID, -1, InvalidOid, sizeof(int64), Int64GetDatum(0), false, true));
		mm->location = -1;
		return (Node *) mm;
	}
	return NULL;
}

/*
 * The rows of a query with DISTINCT, GROUP BY, an aggregate or a window
 * function cannot be locked, those of a subquery in its FROM clause can. Its
 * only table is replaced by (SELECT <all columns> FROM table WHERE .. FOR UPDATE).
 * The WHERE clause goes with it: a row that it refuses is not to be locked.
 */
static bool
lock_in_subquery(Query *q, int rti, LockClauseStrength strength, LockWaitPolicy policy, Node *rn_limit)
{
	RangeTblEntry *rte = rt_fetch(rti, q->rtable);
	RangeTblEntry *inner;
	RangeTblRef *rtr;
	Query	   *sub;
	Relation	rel;
	TupleDesc	desc;
	VarUseContext vc;
	SysVarContext sc;
	Node	   *quals;

	vc.varno = rti;
	vc.sublevels_up = 0;
	if (rti != 1 || rte->tablesample || list_length(q->jointree->fromlist) != 1 ||
		!IsA(linitial(q->jointree->fromlist), RangeTblRef) ||
		query_tree_walker(q, other_system_column_walker, &vc, 0))
		return false;

	sub = makeNode(Query);
	sub->commandType = CMD_SELECT;
	sub->querySource = QSRC_ORIGINAL;
	sub->canSetTag = true;
	inner = copyObject(rte);
	inner->lateral = false;
	inner->inFromCl = true;
	sub->rtable = list_make1(inner);
	if (rte->perminfoindex != 0)
	{
		sub->rteperminfos = list_make1(copyObject(getRTEPermissionInfo(q->rteperminfos, rte)));
		inner->perminfoindex = 1;
	}
	rtr = makeNode(RangeTblRef);
	rtr->rtindex = 1;

	/* the table is number 1 there as well; what is outside of the query is one level further away */
	quals = q->jointree->quals;
	q->jointree->quals = NULL;
	IncrementVarSublevelsUp(quals, 1, 1);
	sub->hasSubLinks = checkExprHasSubLink(quals);
	sub->jointree = makeFromExpr(list_make1(rtr), quals);

	rel = table_open(rte->relid, NoLock);
	desc = RelationGetDescr(rel);
	for (int i = 0; i < desc->natts; i++)
	{
		Form_pg_attribute att = TupleDescAttr(desc, i);
		Expr	   *e;

		if (att->attisdropped)
			e = (Expr *) makeNullConst(INT4OID, -1, InvalidOid);
		else
			e = (Expr *) makeVar(1, i + 1, att->atttypid, att->atttypmod, att->attcollation, 0);
		sub->targetList = lappend(sub->targetList, makeTargetEntry(e, i + 1, pstrdup(NameStr(att->attname)), false));
	}
	sc.ctid = desc->natts + 1;
	sc.tableoid = desc->natts + 2;
	table_close(rel, NoLock);
	sub->targetList = lappend(sub->targetList,
							  makeTargetEntry((Expr *) makeVar(1, SelfItemPointerAttributeNumber, TIDOID, -1, InvalidOid, 0),
											  sc.ctid, "bbf_ctid", false));
	sub->targetList = lappend(sub->targetList,
							  makeTargetEntry((Expr *) makeVar(1, TableOidAttributeNumber, OIDOID, -1, InvalidOid, 0),
											  sc.tableoid, "bbf_tableoid", false));

	if (rn_limit != NULL)
	{
		/* in the order of the window, and no more than that */
		WindowClause *wc = (WindowClause *) linitial(q->windowClause);

		foreach_node(SortGroupClause, sgc, wc->orderClause)
		{
			TargetEntry *tle = makeTargetEntry((Expr *) copyObject(get_sortgroupclause_expr(sgc, q->targetList)),
											   list_length(sub->targetList) + 1, NULL, true);

			IncrementVarSublevelsUp((Node *) tle->expr, 1, 1);
			sub->hasSubLinks |= checkExprHasSubLink((Node *) tle->expr);
			tle->ressortgroupref = sgc->tleSortGroupRef;
			sub->targetList = lappend(sub->targetList, tle);
			sub->sortClause = lappend(sub->sortClause, copyObject(sgc));
		}
		sub->limitCount = rn_limit;
		sub->limitOption = LIMIT_OPTION_COUNT;
	}
	add_row_mark(sub, 1, strength, policy);

	sc.varno = rti;
	sc.sublevels_up = 0;
	(void) query_tree_walker(q, system_vars_walker, &sc, 0);

	rte->rtekind = RTE_SUBQUERY;
	rte->subquery = sub;
	rte->security_barrier = false;
	rte->securityQuals = NIL;
	rte->relid = InvalidOid;
	rte->relkind = 0;
	rte->rellockmode = 0;
	rte->perminfoindex = 0;
	rte->inh = false;
	rte->eref = copyObject(rte->eref);
	while (list_length(rte->eref->colnames) < sc.tableoid)
		rte->eref->colnames = lappend(rte->eref->colnames, makeString("bbf_sys"));
	return true;
}

/* ------ SELECT @v = col ... with locked rows ------ */

typedef struct LiftContext
{
	List	   *inner;			/* target list of the inner query */
	int			sublevels_up;
	bool		collect;
} LiftContext;

static Node *
lift_vars_mutator(Node *node, LiftContext *cxt)
{
	if (node == NULL)
		return NULL;
	if (IsA(node, Var) && ((Var *) node)->varlevelsup == cxt->sublevels_up)
	{
		Var		   *var = copyObject((Var *) node);
		TargetEntry *tle = NULL;
		ListCell   *lc;

		var->varlevelsup = 0;
		foreach(lc, cxt->inner)
			if (equal(((TargetEntry *) lfirst(lc))->expr, var))
				tle = (TargetEntry *) lfirst(lc);
		if (tle == NULL)
		{
			tle = makeTargetEntry((Expr *) var, list_length(cxt->inner) + 1, psprintf("c%d", list_length(cxt->inner) + 1), false);
			cxt->inner = lappend(cxt->inner, tle);
		}
		return (Node *) makeVar(1, tle->resno, var->vartype, var->vartypmod, var->varcollid, cxt->sublevels_up);
	}
	if (IsA(node, Query))
	{
		Query	   *result;

		cxt->sublevels_up++;
		result = query_tree_mutator((Query *) node, lift_vars_mutator, cxt, 0);
		cxt->sublevels_up--;
		return (Node *) result;
	}
	return expression_tree_mutator(node, lift_vars_mutator, cxt);
}

static bool
has_assign_walker(Node *node, void *context)
{
	if (node == NULL)
		return false;
	if (IsA(node, FuncExpr) && ((FuncExpr *) node)->funcid == bbf_assign_var_oid())
		return true;
	return expression_tree_walker(node, has_assign_walker, context);
}

/* may the assignments of the query be taken out of it? */
static bool
can_lift_assign(Query *q, HintContext *cxt)
{
	VarUseContext vc;
	ListCell   *lc;

	if (q != cxt->top || (q->cteList != NIL && q->hasSubLinks))
		return false;
	foreach(lc, q->targetList)
	{
		TargetEntry *tle = (TargetEntry *) lfirst(lc);

		if (tle->ressortgroupref != 0 && has_assign_walker((Node *) tle->expr, NULL))
			return false;
	}
	vc.sublevels_up = 0;
	for (vc.varno = 1; vc.varno <= list_length(q->rtable); vc.varno++)
		if (uses_system_column_walker((Node *) q->targetList, &vc))
			return false;
	return true;
}

/*
 * SELECT @v = c FROM t WITH (UPDLOCK, READPAST): the assignment is a function
 * in the target list, which runs for a row before the row is locked. A row that
 * is skipped then, or that has changed, would leave its value in the variable.
 * The query becomes SELECT @v = c FROM (SELECT c FROM t .. FOR UPDATE).
 */
static void
lift_assign(Query *q)
{
	Query	   *inner = makeNode(Query);
	List	   *tlist = NIL;
	List	   *old = q->targetList;
	LiftContext lift;
	RangeTblEntry *rte;
	RangeTblRef *rtr;
	List	   *names = NIL;
	ListCell   *lc;

	memcpy(inner, q, sizeof(Query));
	lift.inner = NIL;
	lift.sublevels_up = 0;
	foreach(lc, old)
	{
		TargetEntry *tle = (TargetEntry *) lfirst(lc);

		if (tle->resjunk)
			continue;
		tle = flatCopyTargetEntry(tle);
		tle->expr = (Expr *) lift_vars_mutator((Node *) tle->expr, &lift);
		tle->ressortgroupref = 0;
		tlist = lappend(tlist, tle);
	}
	if (lift.inner == NIL)
		lift.inner = list_make1(makeTargetEntry((Expr *) int_const(1), 1, "c1", false));
	foreach(lc, lift.inner)
		names = lappend(names, makeString(pstrdup(((TargetEntry *) lfirst(lc))->resname)));
	foreach(lc, old)
	{
		TargetEntry *tle = (TargetEntry *) lfirst(lc);

		if (tle->ressortgroupref != 0)
		{
			tle = flatCopyTargetEntry(tle);
			tle->resjunk = true;
			tle->resno = list_length(lift.inner) + 1;
			lift.inner = lappend(lift.inner, tle);
		}
	}
	inner->targetList = lift.inner;

	rte = makeNode(RangeTblEntry);
	rte->rtekind = RTE_SUBQUERY;
	rte->subquery = inner;
	rte->alias = makeAlias("bbf_lk", NIL);
	rte->eref = makeAlias("bbf_lk", names);
	rte->inFromCl = true;
	rtr = makeNode(RangeTblRef);
	rtr->rtindex = 1;

	q->targetList = tlist;
	q->rtable = list_make1(rte);
	q->rteperminfos = NIL;
	q->jointree = makeFromExpr(list_make1(rtr), NULL);
	q->sortClause = NIL;
	q->limitCount = NULL;
	q->limitOffset = NULL;
	q->limitOption = LIMIT_OPTION_COUNT;
	q->rowMarks = NIL;
	q->hasForUpdate = false;
	q->cteList = NIL;
	q->hasRecursive = false;
	q->hasModifyingCTE = false;
	q->windowClause = NIL;
}

/* ------ UPDATE and DELETE with READPAST or NOWAIT ------ */

static bool
outer_reference_walker(Node *node, int *sublevels_up)
{
	if (node == NULL)
		return false;
	if (IsA(node, Var))
		return ((Var *) node)->varlevelsup > *sublevels_up;
	if (IsA(node, CurrentOfExpr))
		return true;
	if (IsA(node, RangeTblEntry))
	{
		RangeTblEntry *rte = (RangeTblEntry *) node;

		return rte->rtekind == RTE_CTE && rte->ctelevelsup > *sublevels_up;
	}
	if (IsA(node, Query))
	{
		bool		result;

		(*sublevels_up)++;
		result = query_tree_walker((Query *) node, outer_reference_walker, sublevels_up, QTW_EXAMINE_RTES_BEFORE);
		(*sublevels_up)--;
		return result;
	}
	return expression_tree_walker(node, outer_reference_walker, sublevels_up);
}

/*
 * The rows are chosen and locked by a query of their own, SELECT ctid ... FOR
 * UPDATE SKIP LOCKED, with the FROM, WHERE and TOP of the statement. It runs
 * before the statement, which then changes those rows.
 */
static void
add_item_rows(HintContext *cxt, Query *q, int bits)
{
	RangeTblEntry *rte = rt_fetch(q->resultRelation, q->rtable);
	Query	   *lq;
	PlannedStmt *pstmt;
	Var		   *ctid;
	FuncExpr   *tids;
	ScalarArrayOpExpr *cond;
	Bitmapset  *nullable = NULL;
	int			level = 0;

	if (cxt->have_rows || cxt->no_rowlock || (q->commandType != CMD_UPDATE && q->commandType != CMD_DELETE) ||
		!is_lockable(rte) || get_rel_relkind(rte->relid) != RELKIND_RELATION || has_subclass(rte->relid) ||
		q->hasModifyingCTE || !OidIsValid(locked_tids_oid()))
		return;
	nullable_rels((Node *) q->jointree, false, &nullable);
	if (bms_is_member(q->resultRelation, nullable) ||
		query_tree_walker(q, outer_reference_walker, &level, QTW_EXAMINE_RTES_BEFORE))
		return;

	ctid = makeVar(q->resultRelation, SelfItemPointerAttributeNumber, TIDOID, -1, InvalidOid, 0);

	lq = copyObject(q);
	lq->commandType = CMD_SELECT;
	lq->canSetTag = true;
	lq->resultRelation = 0;
	lq->returningList = NIL;
	lq->withCheckOptions = NIL;
	lq->targetList = list_make1(makeTargetEntry((Expr *) copyObject(ctid), 1, pstrdup("ctid"), false));
	if (!rel_in_jointree((Node *) lq->jointree, q->resultRelation))
	{
		RangeTblRef *rtr = makeNode(RangeTblRef);

		rtr->rtindex = q->resultRelation;
		lq->jointree->fromlist = lappend(lq->jointree->fromlist, rtr);
	}
	add_row_mark(lq, q->resultRelation, q->commandType == CMD_DELETE ? LCS_FORUPDATE : LCS_FORNOKEYUPDATE, wait_policy(bits));
	pstmt = standard_planner(lq, cxt->query_string, 0, cxt->boundParams);

	add_item_int(cxt, ITEM_ROWS);
	add_item(cxt, (Expr *) makeConst(TEXTOID, -1, DEFAULT_COLLATION_OID, -1,
									 CStringGetTextDatum(nodeToString(pstmt)), false, false));
	cxt->have_rows = true;

	tids = makeFuncExpr(locked_tids_oid(), TIDARRAYOID, NIL, InvalidOid, InvalidOid, COERCE_EXPLICIT_CALL);
	cond = makeNode(ScalarArrayOpExpr);
	cond->opno = TIDEqualOperator;
	cond->opfuncid = F_TIDEQ;
	cond->useOr = true;
	cond->args = list_make2(ctid, tids);
	cond->location = -1;

	/*
	 * The conditions have chosen the rows. They are not tested again if all
	 * they do is that: NEWID() would choose others. A join needs them.
	 */
	if (list_length(q->jointree->fromlist) == 1 && IsA(linitial(q->jointree->fromlist), RangeTblRef) &&
		((RangeTblRef *) linitial(q->jointree->fromlist))->rtindex == q->resultRelation)
		q->jointree->quals = (Node *) cond;
	else
		q->jointree->quals = and_quals((Node *) cond, q->jointree->quals);
	q->limitCount = NULL;
}

/* ------ a query ------ */

/*
 * DELETE FROM t WHERE id IN (SELECT TOP (5) id FROM t WITH (UPDLOCK, READPAST)
 * ORDER BY id): the plan can run the subquery again for each row of t, and each
 * run would lock the next five rows. It becomes a CTE, which runs once.
 */
static Query *
evaluate_once(Query *sub)
{
	Query	   *q;
	CommonTableExpr *cte;
	RangeTblEntry *rte;
	RangeTblRef *rtr;
	ListCell   *lc;
	int			level = 0;
	int			n = 0;

	if (sub->rowMarks == NIL || sub->limitCount == NULL ||
		query_tree_walker(sub, outer_reference_walker, &level, QTW_EXAMINE_RTES_BEFORE))
		return sub;

	cte = makeNode(CommonTableExpr);
	cte->ctename = "bbf_lk";
	cte->ctematerialized = CTEMaterializeAlways;
	cte->ctequery = (Node *) sub;
	cte->cterefcount = 1;
	rte = makeNode(RangeTblEntry);
	rte->rtekind = RTE_CTE;
	rte->ctename = "bbf_lk";
	rte->inFromCl = true;
	q = makeNode(Query);
	q->commandType = CMD_SELECT;
	q->querySource = QSRC_ORIGINAL;
	q->canSetTag = true;
	foreach(lc, sub->targetList)
	{
		TargetEntry *tle = (TargetEntry *) lfirst(lc);
		Oid			type = exprType((Node *) tle->expr);
		int32		typmod = exprTypmod((Node *) tle->expr);
		Oid			coll = exprCollation((Node *) tle->expr);
		char	   *name = tle->resname ? pstrdup(tle->resname) : "c";

		if (tle->resjunk)
			continue;
		n++;
		cte->ctecolnames = lappend(cte->ctecolnames, makeString(name));
		cte->ctecoltypes = lappend_oid(cte->ctecoltypes, type);
		cte->ctecoltypmods = lappend_int(cte->ctecoltypmods, typmod);
		cte->ctecolcollations = lappend_oid(cte->ctecolcollations, coll);
		q->targetList = lappend(q->targetList, makeTargetEntry((Expr *) makeVar(1, n, type, typmod, coll, 0), n, name, false));
	}
	rte->coltypes = list_copy(cte->ctecoltypes);
	rte->coltypmods = list_copy(cte->ctecoltypmods);
	rte->colcollations = list_copy(cte->ctecolcollations);
	rte->eref = makeAlias("bbf_lk", copyObject(cte->ctecolnames));
	rtr = makeNode(RangeTblRef);
	rtr->rtindex = 1;
	q->cteList = list_make1(cte);
	q->rtable = list_make1(rte);
	q->jointree = makeFromExpr(list_make1(rtr), NULL);
	return q;
}

static bool
hints_expr_walker(Node *node, HintContext *cxt)
{
	if (node == NULL)
		return false;
	if (IsA(node, SubLink))
	{
		SubLink    *s = (SubLink *) node;

		(void) hints_expr_walker(s->testexpr, cxt);
		if (IsA(s->subselect, Query))
		{
			hints_query((Query *) s->subselect, 0, false, NULL, cxt);
			s->subselect = (Node *) evaluate_once((Query *) s->subselect);
		}
		return false;
	}
	if (IsA(node, Query))
		return false;
	return expression_tree_walker(node, hints_expr_walker, cxt);
}

static void
hints_query(Query *q, int inherited, bool recursive_term, Node *rn_limit, HintContext *cxt)
{
	List	   *marks = NIL;
	ListCell   *lc;
	int			nrel = list_length(q->rtable);
	int		   *bits;
	int			i;
	int			nrels = 0;
	bool		locked = false;
	Bitmapset  *nullable = NULL;

	if (q->commandType == CMD_UTILITY)
		return;

	bits = (int *) palloc0((nrel + 1) * sizeof(int));
	if (q->jointree)
		q->jointree->quals = take_marks(q->jointree->quals, &marks);

	foreach(lc, marks)
	{
		HintMark   *m = (HintMark *) lfirst(lc);

		if (m->name[0] == '\0')
		{
			if (q->resultRelation > 0)
				bits[q->resultRelation] |= m->bits;
			continue;
		}
		for (i = 1; i <= nrel; i++)
		{
			RangeTblEntry *rte = rt_fetch(i, q->rtable);

			if ((rte->inFromCl || i == q->resultRelation) && rte->eref && strcmp(rte->eref->aliasname, m->name) == 0 &&
				(rte->rtekind == RTE_RELATION || rte->rtekind == RTE_SUBQUERY || rte->rtekind == RTE_CTE))
				bits[i] |= i == q->resultRelation ? m->bits & ~(BBF_HINT_UPDLOCK | BBF_HINT_XLOCK) : m->bits;
		}
	}
	for (i = 1; i <= nrel; i++)
	{
		RangeTblEntry *rte = rt_fetch(i, q->rtable);

		if (inherited && i != q->resultRelation)
			bits[i] |= inherited;
		if (rte->rtekind != RTE_JOIN && rte->rtekind != RTE_RESULT && rte->rtekind != RTE_GROUP)
			nrels++;
	}

	/* the parts of the query; the hints of a view or a CTE are those of its tables */
	for (i = 1; i <= nrel; i++)
	{
		RangeTblEntry *rte = rt_fetch(i, q->rtable);

		if (rte->rtekind == RTE_SUBQUERY && rte->subquery)
			hints_query(rte->subquery, bits[i], recursive_term, row_number_limit(q, i, rte->subquery), cxt);
	}
	foreach(lc, q->cteList)
	{
		CommonTableExpr *cte = (CommonTableExpr *) lfirst(lc);
		int			b = 0;
		Node	   *limit = NULL;

		if (!IsA(cte->ctequery, Query))
			continue;
		for (i = 1; i <= nrel; i++)
		{
			RangeTblEntry *rte = rt_fetch(i, q->rtable);

			if (rte->rtekind == RTE_CTE && rte->ctelevelsup == 0 && strcmp(rte->ctename, cte->ctename) == 0)
			{
				b |= bits[i];
				if (cte->cterefcount == 1)
					limit = row_number_limit(q, i, (Query *) cte->ctequery);
			}
		}
		hints_query((Query *) cte->ctequery, b, recursive_term || cte->cterecursive, limit, cxt);
	}
	if (q->hasSubLinks)
		(void) query_tree_walker(q, hints_expr_walker, cxt, QTW_IGNORE_RT_SUBQUERIES | QTW_IGNORE_CTE_SUBQUERIES);

	nullable_rels((Node *) q->jointree, false, &nullable);
	for (i = 1; i <= nrel; i++)
	{
		RangeTblEntry *rte = rt_fetch(i, q->rtable);
		int			b = bits[i];
		bool		update = (b & (BBF_HINT_UPDLOCK | BBF_HINT_XLOCK)) != 0;
		LockClauseStrength strength = (b & BBF_HINT_XLOCK) ? LCS_FORUPDATE : LCS_FORNOKEYUPDATE;

		if (b == 0 || i == q->resultRelation || rte->rtekind != RTE_RELATION || !rel_in_jointree((Node *) q->jointree, i))
			continue;
		if ((b & BBF_HINT_READPAST) && !(b & BBF_HINT_HOLDLOCK))
			add_item_int(cxt, ITEM_ISOLATION);
		if (!is_lockable(rte))
			continue;
		if (b & (BBF_HINT_TABLOCK | BBF_HINT_TABLOCKX))
		{
			if (!cxt->no_rowlock)
				add_item_table(cxt, rte->relid, (b & BBF_HINT_TABLOCKX) ? ExclusiveLock : ShareLock, (b & BBF_HINT_NOWAIT) != 0);
			if (b & BBF_HINT_READPAST)
				add_row_free(q, i);
			continue;
		}
		if ((b & BBF_HINT_HOLDLOCK) && update && !(b & BBF_HINT_READPAST) && !cxt->no_rowlock)
			add_item_key(cxt, q, i, b);
		if (update && !cxt->no_rowlock && !recursive_term && q->commandType == CMD_SELECT &&
			!bms_is_member(i, nullable))
		{
			if (can_lock_rows(q))
			{
				if (!has_assign_walker((Node *) q->targetList, NULL) || can_lift_assign(q, cxt))
				{
					add_row_mark(q, i, strength, wait_policy(b));
					locked = true;
					continue;
				}
			}
			else if (nrels == 1 && !q->setOperations && lock_in_subquery(q, i, strength, wait_policy(b), rn_limit))
				continue;
		}
		if (b & BBF_HINT_READPAST)
			add_row_free(q, i);
	}

	/* the table that is changed comes last: the query that locks its rows is a copy of this one */
	if (q->resultRelation > 0 && bits[q->resultRelation] != 0 &&
		rt_fetch(q->resultRelation, q->rtable)->rtekind == RTE_RELATION)
	{
		int			b = bits[q->resultRelation];

		if ((b & BBF_HINT_HOLDLOCK) && !(b & BBF_HINT_READPAST) && !cxt->no_rowlock &&
			is_lockable(rt_fetch(q->resultRelation, q->rtable)))
			add_item_key(cxt, q, q->resultRelation, b);
		if (b & (BBF_HINT_READPAST | BBF_HINT_NOWAIT))
			add_item_rows(cxt, q, b);
	}

	if (locked && has_assign_walker((Node *) q->targetList, NULL))
		lift_assign(q);
}

/*
 * To be called before the query is planned. Returns what bbf_hints_finish has
 * to put into the plan.
 */
List *
bbf_hints_plan(Query *parse, const char *query_string, int cursorOptions, ParamListInfo boundParams)
{
	HintContext cxt;
	Oid			funcid;
	PLtsql_execstate *estate;

	if (parse->commandType == CMD_UTILITY)
		return NIL;
	funcid = table_hint_oid();
	if (!OidIsValid(funcid) || !query_tree_walker(parse, has_hint_walker, &funcid, 0))
		return NIL;

	memset(&cxt, 0, sizeof(cxt));
	estate = get_current_tsql_estate();
	cxt.no_rowlock = (cursorOptions & (CURSOR_OPT_SCROLL | CURSOR_OPT_HOLD)) != 0 ||
		XactReadOnly || RecoveryInProgress() || (estate != NULL && estate->readonly_func);
	cxt.query_string = query_string;
	cxt.boundParams = boundParams;
	cxt.top = parse;
	hints_query(parse, 0, false, NULL, &cxt);
	return cxt.items;
}

void
bbf_hints_finish(PlannedStmt *plan, List *items)
{
	Result	   *node;

	if (items == NIL)
		return;
	node = makeNode(Result);
	node->plan.targetlist = items;
	node->plan.parallel_safe = false;
	plan->subplans = lappend(plan->subplans, node);
}

/* ------------------------------------------------------------------------
 * Execution
 * ------------------------------------------------------------------------
 */

/* LOCKTAG_ADVISORY: 1 and 2 are those of PostgreSQL, and of sp_getapplock */
#define KEY_LOCK_CLASS	7

static void
lock_error(Oid relid)
{
	char	   *name = get_rel_name(relid);

	ereport(ERROR,
			(errcode(ERRCODE_LOCK_NOT_AVAILABLE),
			 errmsg("could not obtain lock on relation \"%s\"", name ? name : "?")));
}

static void
take_key_lock(Oid relid, uint32 key, LOCKMODE mode, bool nowait)
{
	LOCKTAG		tag;

	SET_LOCKTAG_ADVISORY(tag, MyDatabaseId, relid, key, KEY_LOCK_CLASS);
	if (LockAcquire(&tag, mode, false, nowait) == LOCKACQUIRE_NOT_AVAIL)
		lock_error(relid);
}

/*
 * The row of a unique key, if there is one: locked, and then nothing more is
 * needed, because a row that is locked cannot go away. It also keeps a session
 * that has changed the row itself from waiting for the key lock of another
 * one, which waits for the row: a deadlock that SQL Server does not have.
 */
static bool
lock_existing_row(Oid relid, Oid indexid, int nkeys, Oid *ops, Oid *collations, Datum *values,
				  LockTupleMode mode, bool nowait)
{
	Relation	rel = table_open(relid, RowShareLock);
	Relation	idx = index_open(indexid, AccessShareLock);
	ScanKeyData *keys = palloc(nkeys * sizeof(ScanKeyData));
	TupleTableSlot *slot = table_slot_create(rel, NULL);
	bool		found = false;
	bool		again = true;

	for (int i = 0; i < nkeys; i++)
	{
		Oid			left,
					right;

		op_input_types(ops[i], &left, &right);
		ScanKeyEntryInitialize(&keys[i], 0, i + 1, BTEqualStrategyNumber, right, collations[i], get_opcode(ops[i]), values[i]);
	}
	while (again)
	{
		Snapshot	snapshot = RegisterSnapshot(GetLatestSnapshot());
		IndexScanDesc scan = index_beginscan(rel, idx, snapshot, NULL, nkeys, 0);

		CHECK_FOR_INTERRUPTS();
		again = false;
		index_rescan(scan, keys, nkeys, NULL, 0);
		if (index_getnext_slot(scan, ForwardScanDirection, slot))
		{
			TM_FailureData tmfd;
			ItemPointerData tid = slot->tts_tid;
			TM_Result	res = table_tuple_lock(rel, &tid, snapshot, slot, GetCurrentCommandId(false), mode,
											   nowait ? LockWaitError : LockWaitBlock, 0, &tmfd);

			if (res == TM_Ok || res == TM_SelfModified)
				found = true;
			else
				again = true;	/* it has changed, or is gone */
		}
		index_endscan(scan);
		UnregisterSnapshot(snapshot);
		ExecClearTuple(slot);
	}
	ExecDropSingleTupleTableSlot(slot);
	index_close(idx, NoLock);
	table_close(rel, NoLock);
	return found;
}

/*
 * The locks on keys are in the lock table that all sessions share. A
 * transaction that has many of them takes one lock for the table instead, as
 * SQL Server does: when it gets that without waiting, and at last with waiting.
 */
#define ESCALATE_FROM	500
#define ESCALATE_EVERY	100
#define ESCALATE_MUST	4000

static bool
escalate_key_lock(Oid relid, bool nowait)
{
	static LocalTransactionId xact = InvalidLocalTransactionId;
	static int	nlocks = 0;
	LOCKTAG		tag;

	SET_LOCKTAG_ADVISORY(tag, MyDatabaseId, relid, 0, KEY_LOCK_CLASS);
	if (xact != MyProc->vxid.lxid)
	{
		xact = MyProc->vxid.lxid;
		nlocks = 0;
	}
	if (++nlocks < ESCALATE_FROM)
		return false;
	if (LockHeldByMe(&tag, ExclusiveLock, false))
		return true;
	if (nlocks % ESCALATE_EVERY != 0 && nlocks < ESCALATE_MUST)
		return false;
	return LockAcquire(&tag, ExclusiveLock, false, nlocks < ESCALATE_MUST || nowait) != LOCKACQUIRE_NOT_AVAIL;
}

/* a statement with HOLDLOCK: see add_item_key */
static void
take_key_locks(Oid relid, LockTupleMode mode, bool nowait, Oid indexid, bool unique, int nkeys,
			   Oid *ops, Oid *collations, Datum *values, bool *nulls)
{
	uint32		hash = 0;

	for (int i = 0; i < nkeys; i++)
		if (nulls[i])
			return;				/* nothing is equal to NULL: no row, no key */

	if (unique && !IsolationUsesXactSnapshot() &&
		lock_existing_row(relid, indexid, nkeys, ops, collations, values, mode, nowait))
		return;

	if (nkeys == 0)
	{
		take_key_lock(relid, 0, ExclusiveLock, nowait);
		return;
	}
	if (escalate_key_lock(relid, nowait))
		return;
	take_key_lock(relid, 0, ShareLock, nowait);
	hash = hash_combine(0, murmurhash32(indexid));
	for (int i = 0; i < nkeys; i++)
	{
		RegProcedure lhash,
					rhash;

		if (!get_op_hash_functions(ops[i], &lhash, &rhash))
			elog(ERROR, "could not find hash function for operator %u", ops[i]);
		hash = hash_combine(hash, DatumGetUInt32(OidFunctionCall1Coll(rhash, collations[i], values[i])));
		if (hash == 0)
			hash = 1;
		take_key_lock(relid, hash, i == nkeys - 1 ? ExclusiveLock : ShareLock, nowait);
	}
}

static int
tid_cmp(const void *a, const void *b)
{
	return ItemPointerCompare((ItemPointer) a, (ItemPointer) b);
}

typedef struct TidReceiver
{
	DestReceiver pub;
	BbfLockedSet *set;
	int			size;
} TidReceiver;

static bool
tid_receive(TupleTableSlot *slot, DestReceiver *self)
{
	TidReceiver *r = (TidReceiver *) self;
	bool		isnull;
	Datum		d = slot_getattr(slot, 1, &isnull);

	if (isnull)
		return true;
	if (r->set->n >= r->size)
	{
		r->size *= 2;
		r->set->tids = repalloc(r->set->tids, r->size * sizeof(ItemPointerData));
	}
	r->set->tids[r->set->n++] = *DatumGetItemPointer(d);
	return true;
}

static void
tid_startup(DestReceiver *self, int operation, TupleDesc typeinfo)
{
}

static void
tid_shutdown(DestReceiver *self)
{
}

/*
 * Lock the rows that the statement is going to change: see add_item_rows. They
 * become the locked set of the statement, which exec_stmt_execsql frees.
 */
static void
lock_statement_rows(QueryDesc *queryDesc, const char *plan)
{
	PlannedStmt *pstmt = (PlannedStmt *) stringToNode(plan);
	TidReceiver dest;
	QueryDesc  *qd;
	MemoryContext oldcontext;

	memset(&dest, 0, sizeof(dest));
	dest.pub.receiveSlot = tid_receive;
	dest.pub.rStartup = tid_startup;
	dest.pub.rShutdown = tid_shutdown;
	dest.pub.rDestroy = tid_shutdown;
	dest.pub.mydest = DestNone;
	dest.size = 8;
	oldcontext = MemoryContextSwitchTo(TopMemoryContext);
	dest.set = (BbfLockedSet *) palloc0(sizeof(BbfLockedSet));
	dest.set->tids = (ItemPointerData *) palloc(dest.size * sizeof(ItemPointerData));
	MemoryContextSwitchTo(oldcontext);
	bbf_locked_set = dest.set;

	qd = CreateQueryDesc(pstmt, queryDesc->sourceText, GetActiveSnapshot(), InvalidSnapshot, (DestReceiver *) &dest,
						 queryDesc->params, queryDesc->queryEnv, 0);
	ExecutorStart(qd, 0);
	ExecutorRun(qd, ForwardScanDirection, 0);
	ExecutorFinish(qd);
	ExecutorEnd(qd);
	FreeQueryDesc(qd);

	qsort(dest.set->tids, dest.set->n, sizeof(ItemPointerData), tid_cmp);
}

/* the statement goes on with a snapshot that sees what was committed while it waited */
static void
renew_snapshot(QueryDesc *queryDesc)
{
	Snapshot	snapshot;
	bool		active;

	if (IsolationUsesXactSnapshot())
		return;
	active = ActiveSnapshotSet() && GetActiveSnapshot() == queryDesc->snapshot;
	snapshot = RegisterSnapshot(GetTransactionSnapshot());
	if (active)
	{
		PopActiveSnapshot();
		PushActiveSnapshot(snapshot);
	}
	UnregisterSnapshot(queryDesc->snapshot);
	queryDesc->snapshot = snapshot;
}

void
bbf_hints_executor_start(QueryDesc *queryDesc, int eflags)
{
	PlannedStmt *pstmt = queryDesc->plannedstmt;
	Plan	   *last;
	List	   *items;
	ExprContext *econtext;
	MemoryContext cxt;
	MemoryContext oldcontext;
	Datum	   *values;
	bool	   *nulls;
	int			n;
	int			i = 0;
	bool		waited = false;
	char	   *rows_plan = NULL;
	ListCell   *lc;

	if (pstmt == NULL || pstmt->subplans == NIL || (eflags & EXEC_FLAG_EXPLAIN_ONLY))
		return;
	last = (Plan *) llast(pstmt->subplans);
	if (last == NULL || !IsA(last, Result) || last->targetlist == NIL)
		return;
	items = last->targetlist;
	if (((TargetEntry *) linitial(items))->resname == NULL ||
		strcmp(((TargetEntry *) linitial(items))->resname, HINTS_RESNAME) != 0)
		return;

	/* without the privileges for the statement there are no locks */
	(void) ExecCheckPermissions(pstmt->rtable, pstmt->permInfos, true);

	cxt = AllocSetContextCreate(CurrentMemoryContext, "table hints", ALLOCSET_SMALL_SIZES);
	oldcontext = MemoryContextSwitchTo(cxt);
	n = list_length(items);
	values = (Datum *) palloc(n * sizeof(Datum));
	nulls = (bool *) palloc(n * sizeof(bool));
	econtext = CreateStandaloneExprContext();
	econtext->ecxt_param_list_info = queryDesc->params;
	foreach(lc, items)
	{
		Expr	   *e = ((TargetEntry *) lfirst(lc))->expr;

		if (IsA(e, Const))
		{
			values[i] = ((Const *) e)->constvalue;
			nulls[i] = ((Const *) e)->constisnull;
		}
		else
			values[i] = ExecEvalExpr(ExecInitExprWithParams(e, queryDesc->params), econtext, &nulls[i]);
		i++;
	}

	for (i = 0; i < n;)
	{
		switch (DatumGetInt32(values[i]))
		{
			case ITEM_ISOLATION:
				if (XactIsoLevel == XACT_SERIALIZABLE || XactIsoLevel == XACT_READ_UNCOMMITTED)
					ereport(ERROR,
							(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
							 errmsg("You can only specify the READPAST lock in the READ COMMITTED or REPEATABLE READ isolation levels.")));
				i++;
				break;
			case ITEM_TABLE:
				{
					Oid			relid = (Oid) DatumGetInt32(values[i + 1]);

					if (!DatumGetInt32(values[i + 3]))
						LockRelationOid(relid, DatumGetInt32(values[i + 2]));
					else if (!ConditionalLockRelationOid(relid, DatumGetInt32(values[i + 2])))
						lock_error(relid);
					waited = true;
					i += 4;
					break;
				}
			case ITEM_KEY:
				{
					int			nkeys = DatumGetInt32(values[i + 6]);
					Oid			ops[INDEX_MAX_KEYS];
					Oid			collations[INDEX_MAX_KEYS];
					Datum		keys[INDEX_MAX_KEYS];
					bool		knulls[INDEX_MAX_KEYS];

					for (int k = 0; k < nkeys; k++)
					{
						ops[k] = (Oid) DatumGetInt32(values[i + 7 + 3 * k]);
						collations[k] = (Oid) DatumGetInt32(values[i + 8 + 3 * k]);
						keys[k] = values[i + 9 + 3 * k];
						knulls[k] = nulls[i + 9 + 3 * k];
					}
					take_key_locks((Oid) DatumGetInt32(values[i + 1]), (LockTupleMode) DatumGetInt32(values[i + 2]),
								   DatumGetInt32(values[i + 3]) != 0, (Oid) DatumGetInt32(values[i + 4]),
								   DatumGetInt32(values[i + 5]) != 0, nkeys, ops, collations, keys, knulls);
					waited = true;
					i += 7 + 3 * nkeys;
					break;
				}
			case ITEM_ROWS:
				rows_plan = TextDatumGetCString(values[i + 1]);
				i += 2;
				break;
			default:
				elog(ERROR, "unrecognized table hint item %d", DatumGetInt32(values[i]));
		}
	}
	if (waited)
		renew_snapshot(queryDesc);
	if (rows_plan != NULL)
	{
		lock_statement_rows(queryDesc, rows_plan);
		renew_snapshot(queryDesc);
	}
	FreeExprContext(econtext, true);
	MemoryContextSwitchTo(oldcontext);
	MemoryContextDelete(cxt);
}
