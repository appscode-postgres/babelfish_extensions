/*-------------------------------------------------------------------------
 *
 * exec_frame.h
 *	  The batch, procedure, trigger or function that runs, and its statement,
 *	  for the views on running work (exec_status.c).
 *
 *-------------------------------------------------------------------------
 */
#ifndef EXEC_FRAME_H
#define EXEC_FRAME_H

#include "pltsql.h"
#include "exec_status.h"

/* of a statement in ExecCodes */
typedef struct BbfStmtInfo
{
	int			start;			/* bytes of UTF-16 from the begin of the source */
	int			end;			/* of the last character */
	uint8		cmd;			/* index into bbf_command_names, 0: made by codegen */
} BbfStmtInfo;

/* one for each running exec_stmt_iterative(), on its stack */
typedef struct BbfExecFrame
{
	struct BbfExecFrame *prev;
	BbfSqlId	id;
	int			text;			/* pinned text, -1: none */
	BbfStmtInfo stmt;			/* the running one */
} BbfExecFrame;

/* NULL if this is not a T-SQL session */
extern BbfExecSlot *bbf_exec_slot;

extern void bbf_exec_push(BbfExecFrame *frame, PLtsql_execstate *estate);
extern void bbf_exec_pop(BbfExecFrame *frame);
extern void bbf_exec_set_stmt(BbfExecFrame *frame, const BbfStmtInfo *stmt);

extern void bbf_exec_set_source(PLtsql_function *func, const char *source, InlineCodeBlockArgs *args);
extern void bbf_stmt_positions_reset(void);
extern void bbf_stmt_position_note(PLtsql_stmt *stmt, int start, int end, const char **names);
extern void bbf_stmt_positions_alias(PLtsql_stmt *stmt, PLtsql_stmt *original);
extern BbfStmtInfo *bbf_stmt_positions_get(PLtsql_stmt **stmts, int n, int shift);

extern void bbf_exec_request_begin(int event, const char *text, const char *command);
extern void bbf_exec_request_end(void);

#endif							/* EXEC_FRAME_H */
