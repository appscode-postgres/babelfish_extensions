/*-------------------------------------------------------------------------
 *
 * update_set.c
 *	  UPDATE t SET @v = .., c = ..: what the T-SQL parser leaves to the analysis
 *	  of the statement, see rewrite_update_set in tsqlIface.cpp
 *
 *-------------------------------------------------------------------------
 */
#include "postgres.h"

#include "access/relation.h"
#include "catalog/pg_type.h"
#include "nodes/makefuncs.h"
#include "nodes/nodeFuncs.h"
#include "optimizer/optimizer.h"
#include "parser/parse_func.h"
#include "parser/parse_target.h"
#include "parser/parsetree.h"
#include "utils/datum.h"
#include "utils/rel.h"

#include "pltsql.h"

#include "update_set.h"

extern PLtsql_execstate *get_current_tsql_estate(void);

PG_FUNCTION_INFO_V1(bbf_set_value);
PG_FUNCTION_INFO_V1(bbf_assigned);
PG_FUNCTION_INFO_V1(bbf_assigned_value);
PG_FUNCTION_INFO_V1(bbf_variable_now);

/* a function in sys; the caller keeps the OID */
Oid
bbf_sys_func(const char *name, int nargs, const Oid *argtypes, Oid *cache)
{
	if (!OidIsValid(*cache))
		*cache = LookupFuncName(list_make2(makeString("sys"), makeString(pstrdup(name))), nargs, argtypes, true);
	return *cache;
}

Oid
bbf_assign_var_oid(void)
{
	static Oid	cache = InvalidOid;
	static const Oid args[2] = {INT4OID, ANYELEMENTOID};

	return bbf_sys_func("pltsql_assign_var", 2, args, &cache);
}

static Oid
set_value_oid(void)
{
	static Oid	cache = InvalidOid;
	static const Oid args[1] = {ANYELEMENTOID};

	return bbf_sys_func("bbf_set_value", 1, args, &cache);
}

/* taken out of every statement that the T-SQL parser puts it into */
Datum
bbf_set_value(PG_FUNCTION_ARGS)
{
	elog(ERROR, "bbf_set_value cannot be called directly");
	PG_RETURN_NULL();
}

typedef struct SetValueContext
{
	Query	   *query;
	List	   *assignments;	/* the calls of pltsql_assign_var in RETURNING */
	int			nassigned;		/* in SET: how many of them have been done before */
	bool		returning;		/* in RETURNING, and not in SET */
	bool		in_assign;
	bool		in_testexpr;	/* in SET: @v of @v IN (SELECT ...) */
	int			sublevels_up;
} SetValueContext;

static Node *set_values_mutator(Node *node, SetValueContext *cxt);

/*
 * The value of a variable at this moment. The parameters of the statement have
 * the values from before it: see exec_stmt_execsql. These are right in
 * subqueries and in the OUTPUT list, as in SQL Server, but SET @v = @v + c goes
 * on from row to row.
 */
Datum
bbf_variable_now(PG_FUNCTION_ARGS)
{
	PLtsql_execstate *estate = get_current_tsql_estate();
	int			dno = PG_GETARG_INT32(0);
	PLtsql_var *var;

	if (estate == NULL || dno < 0 || dno >= estate->ndatums || estate->datums[dno]->dtype != PLTSQL_DTYPE_VAR)
		elog(ERROR, "bbf_variable_now cannot be called directly");
	var = (PLtsql_var *) estate->datums[dno];
	if (var->datatype->typoid != get_fn_expr_rettype(fcinfo->flinfo))
		elog(ERROR, "unexpected type of variable %s", var->refname);
	if (var->isnull)
		PG_RETURN_NULL();
	PG_RETURN_DATUM(datumCopy(var->value, var->datatype->typbyval, var->datatype->typlen));
}

static Node *
variable_now(Param *param)
{
	static Oid	cache = InvalidOid;
	static const Oid argtypes[2] = {INT4OID, ANYELEMENTOID};
	Node	   *now;

	now = (Node *) makeFuncExpr(bbf_sys_func("bbf_variable_now", 2, argtypes, &cache), param->paramtype,
								list_make2(makeConst(INT4OID, -1, InvalidOid, sizeof(int32), Int32GetDatum(param->paramid - 1), false, true),
										   makeNullConst(param->paramtype, param->paramtypmod, param->paramcollid)),
								param->paramcollid, param->paramcollid, COERCE_EXPLICIT_CALL);
	return param->paramtypmod < 0 ? now :
		(Node *) makeRelabelType((Expr *) now, param->paramtype, param->paramtypmod, param->paramcollid, COERCE_IMPLICIT_CAST);
}

static bool
is_call_of(Node *node, Oid funcid)
{
	return node != NULL && IsA(node, FuncExpr) && ((FuncExpr *) node)->funcid == funcid;
}

/* the new value of a column that the SET clause sets: see bbf_set_value */
static Var *
marked_column(FuncExpr *marker)
{
	Node	   *arg = (Node *) linitial(marker->args);

	while (IsA(arg, RelabelType))
		arg = (Node *) ((RelabelType *) arg)->arg;
	if (!IsA(arg, Var))
		elog(ERROR, "unexpected argument of bbf_set_value");
	return (Var *) arg;
}

static bool
find_marker_walker(Node *node, Var **column)
{
	if (node == NULL)
		return false;
	if (is_call_of(node, set_value_oid()))
	{
		*column = marked_column((FuncExpr *) node);
		return true;
	}
	return expression_tree_walker(node, find_marker_walker, column);
}

/*
 * An expression of the SET clause, or of an assignment, as it is for the SET
 * clause when the first n assignments have been done. It is for the outermost
 * level, as is the place where it goes: a variable in a subquery has its value
 * from before the statement.
 */
static Node *
value_for_set(Node *expr, int n, SetValueContext *cxt)
{
	SetValueContext inner = *cxt;
	Node	   *value;

	inner.nassigned = n;
	value = set_values_mutator(expr, &inner);
	if (contain_volatile_functions(value))
		ereport(ERROR,
				(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
				 errmsg("A variable that the SET clause assigns the value of a function like NEWID to cannot be used again in the same SET clause in Babelfish.")));
	return value;
}

static Node *
set_values_mutator(Node *node, SetValueContext *cxt)
{
	if (node == NULL)
		return NULL;
	if (IsA(node, Var))
	{
		Var		   *var = (Var *) copyObject(node);

		if (cxt->returning && cxt->in_assign && var->varno == cxt->query->resultRelation &&
			var->varlevelsup == cxt->sublevels_up && var->varreturningtype == VAR_RETURNING_DEFAULT)
			var->varreturningtype = VAR_RETURNING_OLD;
		return (Node *) var;
	}
	if (IsA(node, Param) && ((Param *) node)->paramkind == PARAM_EXTERN &&
		cxt->sublevels_up == 0 && (!cxt->returning || cxt->in_assign))
	{
		/*
		 * A variable, outside of subqueries. In SET: the last assignment to it
		 * that has been done for this row; otherwise what it is now.
		 */
		Param	   *param = (Param *) node;
		bool		is_set = false;

		for (int i = list_length(cxt->assignments) - 1; i >= 0; i--)
		{
			FuncExpr   *assign = (FuncExpr *) list_nth(cxt->assignments, i);

			if (DatumGetInt32(castNode(Const, linitial(assign->args))->constvalue) != param->paramid - 1)
				continue;
			if (!cxt->returning && !cxt->in_testexpr && i < cxt->nassigned)
				return value_for_set((Node *) lsecond(assign->args), i, cxt);
			is_set = true;
		}
		return is_set ? variable_now(param) : (Node *) copyObject(node);
	}
	if (is_call_of(node, bbf_assign_var_oid()))
	{
		bool		save = cxt->in_assign;
		Node	   *result;

		cxt->in_assign = true;
		result = expression_tree_mutator(node, set_values_mutator, cxt);
		cxt->in_assign = save;
		return result;
	}
	if (IsA(node, SubLink))
	{
		/* SET c = CASE WHEN @v IN (SELECT ...): here @v still has its value from the row before */
		SubLink    *sub = (SubLink *) node;
		SubLink    *result = makeNode(SubLink);
		bool		save = cxt->in_testexpr;

		memcpy(result, sub, sizeof(SubLink));
		cxt->in_testexpr = true;
		result->testexpr = set_values_mutator(sub->testexpr, cxt);
		cxt->in_testexpr = save;
		result->subselect = set_values_mutator(sub->subselect, cxt);
		return (Node *) result;
	}
	if (is_call_of(node, set_value_oid()))
	{
		TargetEntry *tle;
		Var		   *column = marked_column((FuncExpr *) node);

		if (cxt->returning)
			return (Node *) copyObject(linitial(((FuncExpr *) node)->args));

		/* in the SET clause: what the column is set to */
		tle = get_tle_by_resno(cxt->query->targetList, column->varattno);
		if (tle == NULL || tle->resjunk)
			elog(ERROR, "column %d is not set", column->varattno);
		return value_for_set((Node *) tle->expr, cxt->nassigned, cxt);
	}
	if (IsA(node, Query))
	{
		Query	   *result;

		cxt->sublevels_up++;
		result = query_tree_mutator((Query *) node, set_values_mutator, cxt, 0);
		cxt->sublevels_up--;
		return (Node *) result;
	}
	return expression_tree_mutator(node, set_values_mutator, cxt);
}

/* ------------------------------------------------------------------------
 * UPDATE t SET @v = .. OUTPUT ..
 *
 * The assignments come as the first entries of the OUTPUT list. They must not
 * be columns of the result, but have to be done for each row, before the rest
 * of the list is computed. So they go into the first column that is a real one:
 * CASE WHEN bbf_assigned(<assignments>) THEN <column> ELSE <column> END
 * A variable in the list itself has its value from before the statement.
 * ------------------------------------------------------------------------
 */

/* the arguments have been evaluated, and that is all there is to do */
Datum
bbf_assigned(PG_FUNCTION_ARGS)
{
	PG_RETURN_BOOL(true);
}

static bool
is_raw_assignment(ResTarget *res)
{
	return IsA(res->val, FuncCall) &&
		strcmp(strVal(llast(((FuncCall *) res->val)->funcname)), "pltsql_assign_var") == 0;
}

/* take the assignments out of a list of ResTargets that is not analyzed yet */
static List *
bbf_take_assignments(List **targets)
{
	List	   *assignments = NIL;
	List	   *rest = NIL;

	foreach_node(ResTarget, res, *targets)
	{
		if (is_raw_assignment(res))
			assignments = lappend(assignments, res);
		else
			rest = lappend(rest, res);
	}
	if (assignments != NIL)
		*targets = rest;
	return assignments;
}

/*
 * For an UPDATE in a common table expression, before the analysis: the query
 * around it may take all of its columns with a *.
 */
void
bbf_fold_assignments(ReturningClause *returning, Relation target)
{
	List	   *assignments;
	List	   *args = NIL;
	ResTarget  *first;
	CaseExpr   *c;
	CaseWhen   *w;

	if (returning == NULL)
		return;
	assignments = bbf_take_assignments(&returning->exprs);
	if (assignments == NIL)
		return;
	if (returning->exprs == NIL)
	{
		returning->exprs = assignments;
		return;
	}

	first = linitial_node(ResTarget, returning->exprs);
	if (IsA(first->val, ColumnRef) && IsA(llast(((ColumnRef *) first->val)->fields), A_Star))
	{
		List	   *columns = NIL;

		for (int i = 0; i < RelationGetNumberOfAttributes(target); i++)
		{
			Form_pg_attribute att = TupleDescAttr(RelationGetDescr(target), i);
			ResTarget  *res;
			ColumnRef  *ref;

			if (att->attisdropped)
				continue;
			res = copyObject(first);
			ref = (ColumnRef *) res->val;
			llast(ref->fields) = makeString(pstrdup(NameStr(att->attname)));
			res->name = pstrdup(NameStr(att->attname));
			columns = lappend(columns, res);
		}
		returning->exprs = list_concat(columns, list_delete_first(returning->exprs));
		first = linitial_node(ResTarget, returning->exprs);
	}

	foreach_node(ResTarget, res, assignments)
		args = lappend(args, res->val);
	w = makeNode(CaseWhen);
	w->expr = (Expr *) makeFuncCall(list_make2(makeString("sys"), makeString("bbf_assigned")), args, COERCE_EXPLICIT_CALL, -1);
	w->result = (Expr *) first->val;
	w->location = -1;
	c = makeNode(CaseExpr);
	c->args = list_make1(w);
	c->defresult = copyObject((Expr *) first->val);
	c->location = -1;
	if (first->name == NULL)
		first->name = FigureColname(first->val);
	first->val = (Node *) c;
}

/* the same after the analysis, where the columns of the result keep what the client is told about them */
static void
fold_analyzed_assignments(Query *query)
{
	static Oid	cache = InvalidOid;
	static const Oid argtypes[1] = {ANYOID};
	List	   *args = NIL;
	List	   *rest = NIL;
	TargetEntry *first;
	CaseExpr   *c;
	CaseWhen   *w;

	foreach_node(TargetEntry, tle, query->returningList)
	{
		if (IsA(tle->expr, FuncExpr) && ((FuncExpr *) tle->expr)->funcid == bbf_assign_var_oid())
			args = lappend(args, tle->expr);
		else
			rest = lappend(rest, tle);
	}
	if (args == NIL || rest == NIL)
		return;

	first = linitial_node(TargetEntry, rest);
	w = makeNode(CaseWhen);
	w->expr = (Expr *) makeFuncExpr(bbf_sys_func("bbf_assigned", 1, argtypes, &cache), BOOLOID, args, InvalidOid, InvalidOid, COERCE_EXPLICIT_CALL);
	w->result = first->expr;
	w->location = -1;
	c = makeNode(CaseExpr);
	c->casetype = exprType((Node *) first->expr);
	c->casecollid = exprCollation((Node *) first->expr);
	c->args = list_make1(w);
	c->defresult = copyObject(first->expr);
	c->location = -1;
	first->expr = (Expr *) c;

	query->returningList = rest;
	foreach_node(TargetEntry, tle, rest)
		tle->resno = foreach_current_index(tle) + 1;
}

static bool
collect_assignments_walker(Node *node, List **assignments)
{
	if (node == NULL)
		return false;
	if (is_call_of(node, bbf_assign_var_oid()))
	{
		*assignments = lappend(*assignments, node);
		return false;
	}
	return expression_tree_walker(node, collect_assignments_walker, assignments);
}

static Oid
assigned_value_oid(void)
{
	static Oid	cache = InvalidOid;
	static const Oid args[1] = {ANYELEMENTOID};

	return bbf_sys_func("bbf_assigned_value", 1, args, &cache);
}

/* taken out of every statement that the T-SQL parser puts it into */
Datum
bbf_assigned_value(PG_FUNCTION_ARGS)
{
	elog(ERROR, "bbf_assigned_value cannot be called directly");
	PG_RETURN_NULL();
}

static Node *
strip_assigned_value(Node *node, void *context)
{
	if (node == NULL)
		return NULL;
	if (is_call_of(node, assigned_value_oid()))
		return (Node *) linitial(((FuncExpr *) node)->args);
	return expression_tree_mutator(node, strip_assigned_value, context);
}

/*
 * UPDATE t SET @v = 'too long' is an error in SQL Server, and not cut as by SET
 * and SELECT. What is assigned is a CAST to the type of the variable. Make that
 * the conversion that a column gets. The CAST is left out if the expression has
 * that type and length already; bbf_assigned_value prevents it where the
 * expression has a CAST of its own, which has to cut.
 */
static Node *
strict_length(Node *value)
{
	FuncExpr   *cast = (FuncExpr *) value;
	Const	   *is_explicit;

	if (IsA(value, FuncExpr) && cast->funcformat == COERCE_EXPLICIT_CAST && list_length(cast->args) == 3 && IsA(lthird(cast->args), Const))
	{
		is_explicit = (Const *) lthird(cast->args);
		if (is_explicit->consttype == BOOLOID)
			is_explicit->constvalue = BoolGetDatum(false);
	}
	return strip_assigned_value(value, NULL);
}

/*
 * An UPDATE that sets only variables writes its rows again as they are. SQL
 * Server does not, and its triggers find nothing in inserted and deleted.
 */
static void
check_no_column_update(Query *query)
{
	Relation	rel = relation_open(rt_fetch(query->resultRelation, query->rtable)->relid, NoLock);
	TriggerDesc *triggers = rel->trigdesc;

	if (triggers && (triggers->trig_update_before_row || triggers->trig_update_after_row || triggers->trig_update_instead_row ||
					 triggers->trig_update_before_statement || triggers->trig_update_after_statement || triggers->trig_update_instead_statement))
		ereport(ERROR,
				(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
				 errmsg("An UPDATE that sets only variables is not supported in Babelfish for a table with an UPDATE trigger.")));
	relation_close(rel, NoLock);
}

/*
 * The second half of rewrite_update_set in tsqlIface.cpp, when the columns and
 * their types are known. RETURNING gives the values after the update; the
 * columns in SET @v = <expression> are those before it.
 */
void
bbf_update_set_values(Query *query)
{
	SetValueContext cxt;
	List	   *targets = NIL;

	/* OUTPUT INTO */
	foreach_node(CommonTableExpr, cte, query->cteList)
		if (IsA(cte->ctequery, Query))
			bbf_update_set_values((Query *) cte->ctequery);

	if (query->commandType != CMD_UPDATE || query->returningList == NIL)
		return;
	cxt.query = query;
	cxt.assignments = NIL;
	cxt.sublevels_up = 0;
	cxt.in_assign = false;
	cxt.in_testexpr = false;
	(void) collect_assignments_walker((Node *) query->returningList, &cxt.assignments);
	if (cxt.assignments == NIL)
		return;
	foreach_node(FuncExpr, assign, cxt.assignments)
		lsecond(assign->args) = strict_length(lsecond(assign->args));
	if (query->targetList == NIL)
		check_no_column_update(query);

	cxt.returning = false;
	foreach_node(TargetEntry, tle, query->targetList)
	{
		TargetEntry *set = flatCopyTargetEntry(tle);

		/* a column is set after all assignments, but c in @v = c = e in its turn */
		cxt.nassigned = list_length(cxt.assignments);
		foreach_node(FuncExpr, assign, cxt.assignments)
		{
			Var		   *column = NULL;

			if (find_marker_walker((Node *) assign, &column) && column->varattno == tle->resno)
				cxt.nassigned = foreach_current_index(assign);
		}
		set->expr = (Expr *) set_values_mutator((Node *) tle->expr, &cxt);
		targets = lappend(targets, set);
	}

	cxt.returning = true;
	query->returningList = (List *) expression_tree_mutator((Node *) query->returningList, set_values_mutator, &cxt);
	query->targetList = targets;

	if (query->canSetTag)
		fold_analyzed_assignments(query);
}
