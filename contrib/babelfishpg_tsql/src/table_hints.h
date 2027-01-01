/*-------------------------------------------------------------------------
 *
 * table_hints.h
 *	  Table hints that lock, see table_hints.c
 *
 *-------------------------------------------------------------------------
 */
#ifndef TABLE_HINTS_H
#define TABLE_HINTS_H

/* seven bits is what fits: see tsql_mark_table_hints */
#define BBF_HINT_UPDLOCK	0x01
#define BBF_HINT_XLOCK		0x02
#define BBF_HINT_READPAST	0x04
#define BBF_HINT_NOWAIT		0x08
#define BBF_HINT_HOLDLOCK	0x10	/* with READPAST, which cannot be combined with
									 * it: a hint for READ COMMITTED or REPEATABLE
									 * READ is there, no matter what the isolation
									 * level of the session is */
#define BBF_HINT_TABLOCK	0x20	/* a shared lock on the table */
#define BBF_HINT_TABLOCKX	0x40	/* an exclusive lock on the table */

#ifndef __cplusplus
#include "executor/execdesc.h"
#include "nodes/parsenodes.h"
#include "nodes/plannodes.h"

extern void bbf_hints_select(SelectStmt *stmt);
extern void bbf_hints_readpast_only(SelectStmt *stmt);
extern void bbf_hints_read_only(Node *node);
extern void bbf_hints_dml(RangeVar *relation, RangeVar *target, List *from, Node **where);
extern List *bbf_hints_plan(Query *parse, const char *query_string, int cursorOptions, ParamListInfo boundParams);
extern void bbf_hints_finish(PlannedStmt *plan, List *items);
extern void bbf_hints_executor_start(QueryDesc *queryDesc, int eflags);
#endif

#endif							/* TABLE_HINTS_H */
