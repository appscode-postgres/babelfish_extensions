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
	bool		counted;		/* reads or changes data: see exec_stats.c */
	int			local;			/* its entry there */
	uint32		generation;
} BbfStmtInfo;

typedef struct BbfMeasure
{
	TimestampTz time;
	uint64		value[BBF_STAT_COUNT];
} BbfMeasure;

/* one for each running exec_stmt_iterative(), on its stack */
typedef struct BbfExecFrame
{
	struct BbfExecFrame *prev;
	BbfSqlId	id;
	int			text;			/* pinned text, -1: none */
	BbfStmtInfo stmt;			/* the running one */

	/* for exec_stats.c */
	PLtsql_function *func;
	uint32		version;
	bool		whole;			/* counts as a whole */
	bool		counted;		/* and its statement */
	BbfStmtInfo *info;
	BbfMeasure	begin;
	BbfMeasure	stmt_begin;
} BbfExecFrame;

/* NULL if this is not a T-SQL session */
extern BbfExecSlot *bbf_exec_slot;

extern void bbf_exec_push(BbfExecFrame *frame, PLtsql_execstate *estate);
extern void bbf_exec_pop(BbfExecFrame *frame, bool error);
extern void bbf_exec_set_stmt(BbfExecFrame *frame, BbfStmtInfo *stmt);

extern void bbf_exec_set_source(PLtsql_function *func, const char *source, InlineCodeBlockArgs *args);
extern void bbf_stmt_positions_reset(void);
extern void bbf_stmt_position_note(PLtsql_stmt *stmt, int start, int end, bool query, const char **names);
extern void bbf_stmt_positions_alias(PLtsql_stmt *stmt, PLtsql_stmt *original);
extern BbfStmtInfo *bbf_stmt_positions_get(PLtsql_stmt **stmts, int n, int shift);

extern void bbf_exec_request_begin(int event, const char *text, const char *command);
extern void bbf_exec_request_end(void);

extern void bbf_stats_push(BbfExecFrame *frame, PLtsql_function *func);
extern void bbf_stats_stmt(BbfExecFrame *frame, BbfStmtInfo *info, TimestampTz now);
extern void bbf_stats_pop(BbfExecFrame *frame, bool error);
extern void bbf_stats_flush(TimestampTz now);

extern BbfExecShared *bbf_exec_get_shared(void);
extern char *bbf_read_text(const uint64 *hash);
extern Datum bbf_make_handle(const BbfSqlId *id, bool *isnull);
extern bool bbf_parse_handle(bytea *handle, BbfSqlId *id);
extern int	bbf_utf16_to_byte(const char *text, int pos);
extern Oid	bbf_trigger_function(Oid trigger);
extern char *bbf_module_text(Oid objid, bool is_trigger, int *pos, int npos);
extern bool bbf_is_sysadmin(void);
extern bool bbf_may_read_text(const BbfSqlId *id);

/* a lock in SQL Server's terms, see exec_locks.c */
typedef struct BbfLock
{
	int			pid;			/* 0: a prepared transaction */
	int			slot;			/* of the session, -1: none */
	const char *type;			/* as in sys.dm_tran_locks.resource_type */
	int			dbid;			/* 0: the database of the session */
	char	   *description;
	int64		entity;			/* resource_associated_entity_id */
	const char *mode;
	const char *owner;
	bool		granted;
	int64		wait_ms;		/* -1: not known yet */
} BbfLock;

extern List *bbf_collect_locks(int pid, bool waiting_only);
extern void bbf_exec_set_tran_name(const char *name, bool internal);
extern bool bbf_exec_slot_command(int slot, int pid, const char **command);
extern bool applock_resource_name(int64 key, char *name, int size);

#endif							/* EXEC_FRAME_H */
