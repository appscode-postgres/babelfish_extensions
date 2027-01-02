#include "access/xact.h"
#include "commands/explain.h"
#include "commands/explain_format.h"
#include "commands/explain_state.h"
#include "tcop/utility.h"

#include "pltsql.h"
#include "pltsql-2.h"
#include "pl_explain.h"
#include "exec_frame.h"
#include "iterative_exec.h"
#include "server_stats.h"
#include "sp_configure.h"
#include "dynastack.h"
#include "table_variable_mvcc.h"

#define ENVCHANGE_ROLLBACKTXN		0x0a

/* To show ANTLR Batch parsing time */
instr_time     antlr_parse_time;

/***************************************************************************************
 *                         Execution Actions
 **************************************************************************************/

static int	exec_stmt_goto(PLtsql_execstate *estate, PLtsql_stmt_goto *stmt);
static int	exec_stmt_set_explain_mode(PLtsql_execstate *estate, PLtsql_stmt_set_explain_mode *stmt);
static int	exec_stmt_restore_ctx_full(PLtsql_execstate *estate, PLtsql_stmt_restore_ctx_full *stmt);
static int	exec_stmt_restore_ctx_partial(PLtsql_execstate *estate, PLtsql_stmt_restore_ctx_partial *stmt);
static int	exec_stmt_raiserror(PLtsql_execstate *estate, PLtsql_stmt_raiserror *stmt);
static int	exec_stmt_throw(PLtsql_execstate *estate, PLtsql_stmt_throw *stmt);
static void restore_ctx_full(PLtsql_execstate *estate);
static ErrorData *restore_ctx_partial1(PLtsql_execstate *estate);
static void restore_ctx_partial2(PLtsql_execstate *estate);
static void set_exec_error_data(char *procedure, int number, int severity, int state, bool rethrow);
static void set_search_path_for_pltsql_stmt(PLtsql_execstate *estate, PLtsql_stmt *stmt);
static void reset_exec_error_data(PLtsql_execstate *estate);
static void assert_equal_estate_err(PLtsql_estate_err *err1, PLtsql_estate_err *err2);
static void read_raiserror_params(PLtsql_execstate *estate, List *params, int paramno,
								  char **msg, int *msg_id, int *severity, int *state);
static int	read_raiserror_params_explain(List *params, int paramno);
static void read_throw_params(PLtsql_execstate *estate, List *params,
							  char **msg, int *err_no, int *state);
static int	read_throw_params_explain(List *params);
static char *get_proc_name(PLtsql_execstate *estate);
static bool is_seterror_on(PLtsql_stmt *stmt);
static void send_env_change_token_on_txn_abort(void);

static void process_antlr_parsing_time(PLtsql_execstate *estate);
static void process_explain(PLtsql_execstate *estate, bool *show_antlr_parsing_time);
static void process_explain_analyze(PLtsql_execstate *estate, bool *show_antlr_parsing_time);

extern PLtsql_estate_err *pltsql_clone_estate_err(PLtsql_estate_err *err);
extern void prepare_format_string(StringInfo buf, char *msg_string, int nargs,
								  Datum *args, Oid *argtypes, bool *argisnull);


static int
exec_stmt_goto(PLtsql_execstate *estate, PLtsql_stmt_goto *stmt)
{
	if (pltsql_explain_only && stmt->cond)
	{
		ereport(ERROR,
				(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
				 errmsg("Showing Estimated Execution Plan for CONDITIONAL GOTO statement is not yet supported")));
	}

	if (stmt->cond)
	{
		/* conditional jump */
		bool		isnull = false;
		bool		value = exec_eval_boolean(estate, stmt->cond, &isnull);

		exec_eval_cleanup(estate);

		/* jump if condition is NULL or false */
		if (isnull || (value == false))
			estate->pc = (stmt->target_pc - 1);
	}
	else						/* unconditional jump */
		estate->pc = (stmt->target_pc - 1);

	return PLTSQL_RC_OK;
}

static int
exec_stmt_set_explain_mode(PLtsql_execstate *estate, PLtsql_stmt_set_explain_mode *stmt)
{
	if (!stmt->is_explain_only ^ stmt->is_explain_analyze)
	{
		ereport(ERROR,
				(errcode(ERRCODE_INTERNAL_ERROR),
				 errmsg("Only EXPLAIN ONLY or EXPLAIN ANALYZE must be TRUE")));
	}

	if (pltsql_explain_only)
	{
		if (stmt->is_explain_only && !stmt->val)
			pltsql_explain_only = false;	/* Turn off EXPLAIN ONLY MODE */
		else
			append_explain_info(NULL, stmt->query);
	}
	else if (stmt->is_explain_only)
	{
		pltsql_explain_only = stmt->val;
	}
	else if (stmt->is_explain_analyze)
	{
		pltsql_explain_analyze = stmt->val;
	}
	return PLTSQL_RC_OK;
}

static int
exec_stmt_raiserror(PLtsql_execstate *estate, PLtsql_stmt_raiserror *stmt)
{
	int			elevel;
	char	   *msg = NULL;
	char	   *proc_name = NULL;
	int			msg_id = 50000;
	int			severity = -1;
	int			state = -1;

	if (pltsql_explain_only)
		return read_raiserror_params_explain(stmt->params, stmt->paramno);

	/* Read parameters of RAISERROR statements */
	read_raiserror_params(estate, stmt->params, stmt->paramno, &msg, &msg_id, &severity, &state);
	if (severity < 0 || severity > 24)
		ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
						errmsg("severity argument of RAISERROR should be in the range of 0 - 24")));

	if (stmt->seterror)
		exec_set_error(estate, msg_id, 0, false /* error_mapping_failed */ );

	/* Simply print out the error message if severity <= 10 */
	if (severity <= 10)
		elevel = INFO;
	/* Severity > 18 need sysadmin role using WITH LOG option */
	else if (severity > 18 && !stmt->log)
		ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
						errmsg("error severity levels greater than 18 require WITH LOG option.")));
	/* Otherwise, report error */
	else
	{
		elevel = ERROR;
		proc_name = get_proc_name(estate);
		/* Update error data info in exec_state_call_stack */
		set_exec_error_data(proc_name, msg_id, severity, state, false /* rethrow */ );
	}
	ereport(elevel, (errcode(ERRCODE_PLTSQL_RAISERROR),
					 errmsg_internal("%s", msg)));

	if (elevel == INFO && *pltsql_protocol_plugin_ptr && (*pltsql_protocol_plugin_ptr)->send_info)
		((*pltsql_protocol_plugin_ptr)->send_info) (0,
													1,
													0,
													msg,
													0);

	exec_eval_cleanup(estate);

	return PLTSQL_RC_OK;
}

static int
exec_stmt_throw(PLtsql_execstate *estate, PLtsql_stmt_throw *stmt)
{
	char	   *msg = NULL;
	char	   *proc_name = NULL;
	int			err_no = -1;
	int			state = -1;

	/* THROW without params is to re-throw */
	if (stmt->params == NIL)
	{
		/* Check if we are inside a CATCH block */
		if (estate->cur_error == NULL || estate->cur_error->error == NULL)
			ereport(ERROR, (errcode(ERRCODE_INTERNAL_ERROR),
							errmsg("THROW without parameters should be executed inside a CATCH block")));

		/*
		 * If only explaining, don't actually perform the throw, just append
		 * query text
		 */
		if (pltsql_explain_only)
		{
			append_explain_info(NULL, "THROW");
			return PLTSQL_RC_OK;
		}
		/* Update error data info in exec_state_call_stack */
		set_exec_error_data(estate->cur_error->procedure,
							estate->cur_error->number,
							estate->cur_error->severity,
							estate->cur_error->state,
							true /* rethrow */ );
		ReThrowError(estate->cur_error->error);
	}
	else
	{
		/* Read parameters of THROW statement */
		if (pltsql_explain_only)
			return read_throw_params_explain(stmt->params);

		read_throw_params(estate, stmt->params, &msg, &err_no, &state);
		/* msg stays in the eval_mcontext: ereport() copies it */
		proc_name = get_proc_name(estate);

		/* Update error data info in exec_state_call_stack */
		set_exec_error_data(proc_name, err_no, 16, state, false /* rethrow */ );
		ereport(ERROR, (errcode(ERRCODE_PLTSQL_THROW),
						errmsg_internal("%s", msg)));
	}

	return PLTSQL_RC_OK;
}

static int
exec_stmt_restore_ctx_full(PLtsql_execstate *estate, PLtsql_stmt_restore_ctx_full *stmt)
{
	estate->err_text = gettext_noop("during statement block exit");
	/* restore error context */
	restore_ctx_full(estate);
	return PLTSQL_RC_OK;
}

static int
exec_stmt_restore_ctx_partial(PLtsql_execstate *estate, PLtsql_stmt_restore_ctx_partial *stmt)
{
	restore_ctx_partial2(estate);
	estate->err_text = NULL;
	return PLTSQL_RC_OK;
}

static void
restore_ctx_full(PLtsql_execstate *estate)
{
	int			i;
	PLtsql_errctx *cur_err_ctx = *(PLtsql_errctx **) vec_at(estate->err_ctx_stack,
															estate->cur_err_ctx_idx);

	MemoryContextSwitchTo(cur_err_ctx->oldcontext);

	/* Assert that the stmt_mcontext stack is unchanged */
	Assert(cur_err_ctx->stmt_mcontext == estate->stmt_mcontext);

	/* PG_TRY_END */
	PG_exception_stack = cur_err_ctx->save_exception_stack;
	error_context_stack = cur_err_ctx->save_context_stack;

	assert_equal_estate_err(cur_err_ctx->save_cur_error, estate->cur_error);
	estate->err_text = NULL;

	vec_pop_back(estate->err_ctx_stack);

	/*
	 * No error happened, so nothing else refers to this context or to the
	 * copy of cur_error taken when the block was entered.  Without this
	 * every TRY block that finished normally left both behind for the rest of
	 * the batch.
	 */
	pfree(cur_err_ctx->save_cur_error);
	pfree(cur_err_ctx);

	/* find next active error context index */
	for (i = (int) (estate->cur_err_ctx_idx) - 1; i >= 0; i--)
	{
		PLtsql_errctx *context = *(PLtsql_errctx **) vec_at(estate->err_ctx_stack, i);

		if (!context->partial_restored)
		{
			/* cur_err_ctx_idx is pointing to this error context */
			estate->cur_err_ctx_idx = i;
			break;
		}
	}
}

static ErrorData *
restore_ctx_partial1(PLtsql_execstate *estate)
{
	ErrorData  *edata;
	PLtsql_errctx *cur_err_ctx = *(PLtsql_errctx **) vec_at(estate->err_ctx_stack,
															estate->cur_err_ctx_idx);

	PG_exception_stack = cur_err_ctx->save_exception_stack;
	error_context_stack = cur_err_ctx->save_context_stack;

	estate->err_text = gettext_noop("during exception cleanup");

	/* Save error info in our stmt_mcontext */
	MemoryContextSwitchTo(cur_err_ctx->stmt_mcontext);
	edata = CopyErrorData();
	FlushErrorState();

	MemoryContextSwitchTo(cur_err_ctx->oldcontext);

	/*
	 * Set up the stmt_mcontext stack as though we had restored our previous
	 * state and then done push_stmt_mcontext().  The push is needed so that
	 * statements in the exception handler won't clobber the error data that's
	 * in our stmt_mcontext.
	 */
	estate->stmt_mcontext_parent = cur_err_ctx->stmt_mcontext;
	estate->stmt_mcontext = NULL;

	/*
	 * Now we can delete any nested stmt_mcontexts that might have been
	 * created as children of ours.  (Note: we do not immediately release any
	 * statement-lifespan data that might have been left behind in
	 * stmt_mcontext itself.  We could attempt that by doing a
	 * MemoryContextReset on it before collecting the error data above, but it
	 * seems too risky to do any significant amount of work before collecting
	 * the error.)
	 */
	MemoryContextDeleteChildren(cur_err_ctx->stmt_mcontext);

	/*
	 * Must clean up the econtext too.  However, any tuple table made in the
	 * subxact will have been thrown away by SPI during subxact abort, so we
	 * don't need to (and mustn't try to) free the eval_tuptable.
	 */
	estate->eval_tuptable = NULL;
	exec_eval_cleanup(estate);

	cur_err_ctx->partial_restored = true;	/* update status */
	return edata;
}

static void
restore_ctx_partial2(PLtsql_execstate *estate)
{
	/*
	 * partial1 cleaned all dangling errors, so vec_back is current error
	 * context
	 */
	PLtsql_errctx *cur_err_ctx = *(PLtsql_errctx **) vec_back(estate->err_ctx_stack);

	/*
	 * Restore previous state of cur_error, whether or not we executed a
	 * handler.  This is needed in case an error got thrown from some inner
	 * block's exception handler.
	 */
	*estate->cur_error = *cur_err_ctx->save_cur_error;

	/* Restore stmt_mcontext stack and release the error data */
	pop_stmt_mcontext(estate);
	MemoryContextReset(cur_err_ctx->stmt_mcontext);

	/* end of current error handling */
	vec_pop_back(estate->err_ctx_stack);
	pfree(cur_err_ctx->save_cur_error);
	pfree(cur_err_ctx);
}

/***************************************************************************************
 *                              STATISTICS & TRACING
 **************************************************************************************/

typedef struct
{
	DynaVec    *counts;
	DynaVec    *durations;
	uint64_t	total_duration;
	uint64_t	code_size;
} ExecStat;

static inline bool trace_exec_enabled(uint64_t trace_mode);
static inline bool trace_exec_codes_enabled(uint64_t trace_mode);
static inline bool trace_exec_counts_enabled(uint64_t trace_mode);
static inline bool trace_exec_time_enabled(uint64_t trace_mode);

/* measuring helpers */
static inline void pre_exec_measure(uint64_t trace_mode, ExecStat *stat, struct timeval *stmt_begin, int pc);
static inline void post_exec_measure(uint64_t trace_mode, ExecStat *stat, struct timeval *stmt_end, int pc);
static inline void initialize_trace(uint64_t trace_mode, ExecStat **stat, struct timeval *proc_begin, size_t size);
static inline void finalize_trace(uint64_t trace_mode, ExecCodes *exec_codes, ExecStat *stat, struct timeval *proc_begin);

ExecStat   *create_stat(size_t code_size, uint64_t trace_mode);
void		destroy_stat(ExecStat *stat);

#define TRACE_LOCAL_BUF_SIZE 256
static void get_code_desc(PLtsql_stmt *stmt, const char *namespace, const char *name, StringInfo buf);
static void get_stat_desc(ExecStat *stat, size_t index, StringInfo buf);
static void get_stat_trace(ExecCodes *exec_code, ExecStat *stat, StringInfo buf);

/* describe execution details */
static void desc_stmt_goto(PLtsql_stmt_goto *stmt, char *buf);
static void desc_stmt_save_ctx(PLtsql_stmt_save_ctx *stmt, char *buf);

static inline bool
trace_exec_enabled(uint64_t trace_mode)
{
	return trace_mode > 0;
}

static inline bool
trace_exec_codes_enabled(uint64_t trace_mode)
{
	return trace_mode & TRACE_EXEC_CODES;
}

static inline bool
trace_exec_counts_enabled(uint64_t trace_mode)
{
	return (trace_mode & TRACE_EXEC_COUNTS) == TRACE_EXEC_COUNTS;
}

static inline bool
trace_exec_time_enabled(uint64_t trace_mode)
{
	return (trace_mode & TRACE_EXEC_TIME) == TRACE_EXEC_TIME;
}

static inline void
pre_exec_measure(uint64_t trace_mode, ExecStat *stat, struct timeval *stmt_begin, int pc)
{
	if (trace_exec_counts_enabled(trace_mode))
	{
		size_t	   *cur_cnt = (size_t *) vec_at(stat->counts, pc);

		++(*cur_cnt);
	}
	if (trace_exec_time_enabled(trace_mode))
		gettimeofday(stmt_begin, NULL);
}

static inline void
post_exec_measure(uint64_t trace_mode, ExecStat *stat, struct timeval *stmt_begin, int pc)
{
	if (trace_exec_time_enabled(trace_mode))
	{
		struct timeval stmt_end;
		long		seconds,
					microseconds;
		size_t	   *cur_duration = (size_t *) vec_at(stat->durations, pc);

		gettimeofday(&stmt_end, NULL);
		seconds = stmt_end.tv_sec - stmt_begin->tv_sec;
		microseconds = stmt_end.tv_usec - stmt_begin->tv_usec;
		*(cur_duration) += seconds * 1000 + microseconds / 1000;	/* in ms unit */
	}
}

static inline void
initialize_trace(uint64_t trace_mode, ExecStat **stat, struct timeval *proc_begin, size_t size)
{
	if (trace_exec_enabled(trace_mode))
	{
		*stat = create_stat(size, trace_mode);
		gettimeofday(proc_begin, NULL);
	}
}

static inline void
finalize_trace(uint64_t trace_mode, ExecCodes *exec_codes, ExecStat *stat, struct timeval *proc_begin)
{
	if (trace_exec_enabled(trace_mode))
	{
		long		seconds,
					microseconds;
		StringInfoData buf;
		struct timeval proc_end;

		gettimeofday(&proc_end, NULL);
		seconds = proc_end.tv_sec - proc_begin->tv_sec;
		microseconds = proc_end.tv_usec - proc_begin->tv_usec;

		stat->total_duration = seconds * 1000 + microseconds / 1000;	/* in ms unit  */
		initStringInfo(&buf);
		get_stat_trace(exec_codes, stat, &buf);
		ereport(LOG, (errmsg("Execution Trace: \n%s", buf.data)));
		pfree(buf.data);
		destroy_stat(stat);
	}
}

ExecStat *
create_stat(size_t code_size, uint64_t trace_mode)
{
	static size_t init_val = 0;
	ExecStat   *stat;

	if (!trace_exec_enabled(trace_mode))
		return NULL;

	stat = palloc(sizeof(ExecStat));
	stat->counts = NULL;
	stat->durations = NULL;
	stat->total_duration = 0;
	stat->code_size = code_size;

	if (trace_exec_counts_enabled(trace_mode))
	{
		stat->counts = create_vector3(sizeof(size_t), code_size, &init_val);
	}
	if (trace_exec_time_enabled(trace_mode))
	{
		stat->durations = create_vector3(sizeof(time_t), code_size, &init_val);
	}

	return stat;
}

void
destroy_stat(ExecStat *stat)
{
	if (!stat)
		return;
	if (stat->counts)
		destroy_vector(stat->counts);
	if (stat->durations)
		destroy_vector(stat->durations);
	pfree(stat);
}

static void
desc_stmt_goto(PLtsql_stmt_goto *stmt, char *buf)
{
	if (stmt->cond)
		snprintf(buf, TRACE_LOCAL_BUF_SIZE, "COND GOTO %d", stmt->target_pc);
	else
		snprintf(buf, TRACE_LOCAL_BUF_SIZE, "GOTO %d", stmt->target_pc);
}

static void
desc_stmt_save_ctx(PLtsql_stmt_save_ctx *stmt, char *buf)
{
	snprintf(buf, TRACE_LOCAL_BUF_SIZE, "SAVE CONTEXT, GOTO %d", stmt->target_pc);
}

static void
get_code_desc(PLtsql_stmt *stmt, const char *namespace, const char *name, StringInfo buf)
{
	char		local_buf[TRACE_LOCAL_BUF_SIZE];
	char		detail_buf[TRACE_LOCAL_BUF_SIZE];
	char		line_detail_buf[TRACE_LOCAL_BUF_SIZE];

	if (!namespace && !name)
		snprintf(line_detail_buf, TRACE_LOCAL_BUF_SIZE,
				 "(DO STMT:%d)", stmt->lineno);
	else
		snprintf(line_detail_buf, TRACE_LOCAL_BUF_SIZE,
				 "(%s.%s:%d)", namespace, name, stmt->lineno);

	switch (stmt->cmd_type)
	{
		case PLTSQL_STMT_GOTO:
			desc_stmt_goto((PLtsql_stmt_goto *) stmt, detail_buf);
			snprintf(local_buf, TRACE_LOCAL_BUF_SIZE, "%s %s",
					 detail_buf, line_detail_buf);
			break;
		case PLTSQL_STMT_SAVE_CTX:
			desc_stmt_save_ctx((PLtsql_stmt_save_ctx *) stmt, detail_buf);
			snprintf(local_buf, TRACE_LOCAL_BUF_SIZE, "%s %s",
					 detail_buf, line_detail_buf);
			break;
		default:
			snprintf(local_buf, TRACE_LOCAL_BUF_SIZE, "%s %s",
					 pltsql_stmt_typename(stmt), line_detail_buf);
			break;
	}

	appendStringInfoString(buf, local_buf);
}

static void
get_stat_desc(ExecStat *stat, size_t index, StringInfo buf)
{
	bool		first = true;
	char		local_buf[TRACE_LOCAL_BUF_SIZE];

	if (!stat->counts && !stat->durations)
		return;

	appendStringInfoString(buf, "(");

	/* Count */
	if (stat->counts)
	{
		snprintf(local_buf, TRACE_LOCAL_BUF_SIZE, "C:%3zu", *(size_t *) vec_at(stat->counts, index));
		appendStringInfoString(buf, local_buf);
		first = false;
	}

	/* Duration */
	if (stat->durations)
	{
		if (!first)
			appendStringInfoString(buf, ", ");
		snprintf(local_buf, TRACE_LOCAL_BUF_SIZE, "T:%6zums", *(size_t *) vec_at(stat->durations, index));
		appendStringInfoString(buf, local_buf);
		first = false;
	}
	appendStringInfoString(buf, ")");
}

static void
get_stat_trace(ExecCodes *exec_code, ExecStat *stat, StringInfo buf)
{
	size_t		code_size = vec_size(exec_code->codes);
	size_t		i;
	char		local_buf[TRACE_LOCAL_BUF_SIZE];
	PLtsql_stmt *stmt;

	StringInfoData code_desc,
				stat_desc;

	initStringInfo(&code_desc);
	initStringInfo(&stat_desc);

	/* Header */
	snprintf(local_buf, TRACE_LOCAL_BUF_SIZE,
			 "Execution Summary: %s.%s total execution code size %zu, total execution time %lums\n",
			 exec_code->proc_namespace, exec_code->proc_name,
			 code_size, stat->total_duration);
	appendStringInfoString(buf, local_buf);

	/* Body */
	for (i = 0; i < code_size; i++)
	{
		stmt = *(PLtsql_stmt **) vec_at(exec_code->codes, i);
		resetStringInfo(&code_desc);
		resetStringInfo(&stat_desc);
		get_code_desc(stmt, exec_code->proc_namespace, exec_code->proc_name, &code_desc);
		get_stat_desc(stat, i, &stat_desc);
		snprintf(local_buf, TRACE_LOCAL_BUF_SIZE, "[%3zu] %-69s %s\n", i, code_desc.data, stat_desc.data);
		appendStringInfoString(buf, local_buf);
	}

	pfree(code_desc.data);
	pfree(stat_desc.data);
}

/***************************************************************************************
 *                                  MAIN EXECUTION
 **************************************************************************************/

static inline int dispatch_stmt(PLtsql_execstate *estate, PLtsql_stmt *stmt);
static PLtsql_errctx *create_error_ctx(PLtsql_execstate *estate, int target_pc);

static inline int
dispatch_stmt(PLtsql_execstate *estate, PLtsql_stmt *stmt)
{
	int			rc = PLTSQL_RC_OK;	/* only used to test return is called */

	/*
	 * Store the Current Line Number of the current query, incase we stumble
	 * upon a runtime error.
	 */
	CurrentLineNumber = stmt->lineno;
	estate->err_stmt = stmt;

	/* reset number of tuple processed in previous command */
	estate->eval_processed = 0;

	set_search_path_for_pltsql_stmt(estate, stmt);

	switch (stmt->cmd_type)
	{
		case PLTSQL_STMT_ASSIGN:
			exec_stmt_assign(estate, (PLtsql_stmt_assign *) stmt);
			break;
		case PLTSQL_STMT_RETURN:
			rc = exec_stmt_return(estate, (PLtsql_stmt_return *) stmt);
			break;
		case PLTSQL_STMT_RETURN_QUERY:
			if (pltsql_explain_only)
			{
				ereport(ERROR,
						(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
						 errmsg("Showing Estimated Execution Plan for RETURN QUERY statment is not yet supported")));
			}
			exec_stmt_return_query(estate, (PLtsql_stmt_return_query *) stmt);
			break;
		case PLTSQL_STMT_EXECSQL:
			exec_stmt_execsql(estate, (PLtsql_stmt_execsql *) stmt);
			break;
		case PLTSQL_STMT_OPEN:
			if (pltsql_explain_only)
			{
				ereport(ERROR,
						(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
						 errmsg("Showing Estimated Execution Plan for OPEN statment is not yet supported")));
			}
			exec_stmt_open(estate, (PLtsql_stmt_open *) stmt);
			break;
		case PLTSQL_STMT_FETCH:
			if (pltsql_explain_only)
			{
				ereport(ERROR,
						(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
						 errmsg("Showing Estimated Execution Plan for FETCH statment is not yet supported")));
			}
			exec_stmt_fetch(estate, (PLtsql_stmt_fetch *) stmt);
			break;
		case PLTSQL_STMT_CLOSE:
			if (pltsql_explain_only)
			{
				ereport(ERROR,
						(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
						 errmsg("Showing Estimated Execution Plan for CLOSE statment is not yet supported")));
			}
			exec_stmt_close(estate, (PLtsql_stmt_close *) stmt);
			break;
		case PLTSQL_STMT_COMMIT:
			if (pltsql_explain_only)
			{
				ereport(ERROR,
						(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
						 errmsg("Showing Estimated Execution Plan for COMMIT statment is not yet supported")));
			}
			exec_stmt_commit(estate, (PLtsql_stmt_commit *) stmt);
			break;
		case PLTSQL_STMT_ROLLBACK:
			if (pltsql_explain_only)
			{
				ereport(ERROR,
						(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
						 errmsg("Showing Estimated Execution Plan for ROLLBACK statment is not yet supported")));
			}
			exec_stmt_rollback(estate, (PLtsql_stmt_rollback *) stmt);
			break;
			/* TSQL-only statement types follow */
		case PLTSQL_STMT_GOTO:
			exec_stmt_goto(estate, (PLtsql_stmt_goto *) stmt);
			break;
		case PLTSQL_STMT_SET_EXPLAIN_MODE:
			exec_stmt_set_explain_mode(estate, (PLtsql_stmt_set_explain_mode *) stmt);
			break;
		case PLTSQL_STMT_PRINT:
			exec_stmt_print(estate, (PLtsql_stmt_print *) stmt);
			break;
		case PLTSQL_STMT_QUERY_SET:
			if (pltsql_explain_only)
			{
				ereport(ERROR,
						(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
						 errmsg("Showing Estimated Execution Plan for QUERY SET statment is not yet supported")));
			}
			exec_stmt_query_set(estate, (PLtsql_stmt_query_set *) stmt);
			break;
		case PLTSQL_STMT_PUSH_RESULT:
			if (pltsql_explain_only)
			{
				ereport(ERROR,
						(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
						 errmsg("Showing Estimated Execution Plan for PUSH RESULT statment is not yet supported")));
			}
			exec_stmt_push_result(estate, (PLtsql_stmt_push_result *) stmt);
			break;
		case PLTSQL_STMT_EXEC:
			exec_stmt_exec(estate, (PLtsql_stmt_exec *) stmt);
			break;
		case PLTSQL_STMT_EXEC_BATCH:
			if (pltsql_explain_only)
			{
				ereport(ERROR,
						(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
						 errmsg("Showing Estimated Execution Plan for EXEC BATCH statment is not yet supported")));
			}
			exec_stmt_exec_batch(estate, (PLtsql_stmt_exec_batch *) stmt);
			break;
		case PLTSQL_STMT_EXEC_SP:
			if (pltsql_explain_only)
			{
				ereport(ERROR,
						(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
						 errmsg("Showing Estimated Execution Plan for EXEC SP statment is not yet supported")));
			}
			exec_stmt_exec_sp(estate, (PLtsql_stmt_exec_sp *) stmt);
			break;
		case PLTSQL_STMT_DECL_TABLE:
			exec_stmt_decl_table(estate, (PLtsql_stmt_decl_table *) stmt);
			break;
		case PLTSQL_STMT_RETURN_TABLE:
			if (pltsql_explain_only)
			{
				ereport(ERROR,
						(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
						 errmsg("Showing Estimated Execution Plan for RETURN TABLE statment is not yet supported")));
			}
			exec_stmt_return_table(estate, (PLtsql_stmt_return_query *) stmt);
			break;
		case PLTSQL_STMT_DEALLOCATE:
			if (pltsql_explain_only)
			{
				ereport(ERROR,
						(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
						 errmsg("Showing Estimated Execution Plan for DEALLOCATE statment is not yet supported")));
			}
			exec_stmt_deallocate(estate, (PLtsql_stmt_deallocate *) stmt);
			break;
		case PLTSQL_STMT_DECL_CURSOR:
			if (pltsql_explain_only)
			{
				ereport(ERROR,
						(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
						 errmsg("Showing Estimated Execution Plan for DECL CURSOR statment is not yet supported")));
			}
			exec_stmt_decl_cursor(estate, (PLtsql_stmt_decl_cursor *) stmt);
			break;
		case PLTSQL_STMT_RAISERROR:
			exec_stmt_raiserror(estate, (PLtsql_stmt_raiserror *) stmt);
			break;
		case PLTSQL_STMT_THROW:
			exec_stmt_throw(estate, (PLtsql_stmt_throw *) stmt);
			break;
		case PLTSQL_STMT_USEDB:
			exec_stmt_usedb(estate, (PLtsql_stmt_usedb *) stmt);
			break;
		case PLTSQL_STMT_GRANTDB:
			if (pltsql_explain_only)
			{
				ereport(ERROR,
						(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
						 errmsg("Showing Estimated Execution Plan for GRANT DB statment is not yet supported")));
			}
			exec_stmt_grantdb(estate, (PLtsql_stmt_grantdb *) stmt);
			break;
		case PLTSQL_STMT_CHANGE_DBOWNER:
			if (pltsql_explain_only)
			{
				ereport(ERROR,
						(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
						 errmsg("Showing Estimated Execution Plan for ALTER AUTHORIZATION statement is not yet supported")));
			}
			exec_stmt_change_dbowner(estate, (PLtsql_stmt_change_dbowner *) stmt);
			break;
		case PLTSQL_STMT_GRANTSCHEMA:
			exec_stmt_grantschema(estate, (PLtsql_stmt_grantschema *) stmt);
			break;
		case PLTSQL_STMT_PARTITION_FUNCTION:
			if (pltsql_explain_only)
			{
				ereport(ERROR,
						(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
						 errmsg("Showing Estimated Execution Plan for PARTITION FUNCTION statment is not yet supported")));
			}
			exec_stmt_partition_function(estate, (PLtsql_stmt_partition_function *) stmt);
			break;
		case PLTSQL_STMT_PARTITION_SCHEME:
			if (pltsql_explain_only)
			{
				ereport(ERROR,
						(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
						 errmsg("Showing Estimated Execution Plan for PARTITION SCHEME statment is not yet supported")));
			}
			exec_stmt_partition_scheme(estate, (PLtsql_stmt_partition_scheme *) stmt);
			break;
		case PLTSQL_STMT_FULLTEXTINDEX:
			if (pltsql_explain_only)
			{
				ereport(ERROR,
						(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
						 errmsg("Showing Estimated Execution Plan for FULLTEXT INDEX statment is not yet supported")));
			}
			exec_stmt_fulltextindex(estate, (PLtsql_stmt_fulltextindex *) stmt);
			break;
		case PLTSQL_STMT_ALTERINDEX:
			if (pltsql_explain_only)
			{
				ereport(ERROR,
						(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
						 errmsg("Showing Estimated Execution Plan for ALTER INDEX statement is not yet supported")));
			}
			exec_stmt_alterindex(estate, (PLtsql_stmt_alterindex *) stmt);
			break;
		case PLTSQL_STMT_INSERT_BULK:
			if (pltsql_explain_only)
			{
				ereport(ERROR,
						(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
						 errmsg("Showing Estimated Execution Plan for INSERT BULK statment is not yet supported")));
			}
			exec_stmt_insert_bulk(estate, (PLtsql_stmt_insert_bulk *) stmt);
			break;
			/* TSQL-only executable node */
		case PLTSQL_STMT_RESTORE_CTX_FULL:
			if (pltsql_explain_only)
			{
				ereport(ERROR,
						(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
						 errmsg("Showing Estimated Execution Plan for RESTORE CTX FULL statment is not yet supported")));
			}
			exec_stmt_restore_ctx_full(estate, (PLtsql_stmt_restore_ctx_full *) stmt);
			break;
		case PLTSQL_STMT_RESTORE_CTX_PARTIAL:
			if (pltsql_explain_only)
			{
				ereport(ERROR,
						(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
						 errmsg("Showing Estimated Execution Plan for RESTORE CTX PARTIAL statment is not yet supported")));
			}
			exec_stmt_restore_ctx_partial(estate, (PLtsql_stmt_restore_ctx_partial *) stmt);
			break;
		case PLTSQL_STMT_DBCC:
			exec_stmt_dbcc(estate, (PLtsql_stmt_dbcc *) stmt);
			break;
		case PLTSQL_STMT_KILL:
			exec_stmt_kill(estate, (PLtsql_stmt_kill *) stmt);
			break;
		case PLTSQL_STMT_ALTER_DB:
			if (pltsql_explain_only)
			{
				ereport(ERROR,
						(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
						 errmsg("Showing Estimated Execution Plan for ALTER DATABASE statement is not yet supported")));
			}
			exec_stmt_alter_db(estate, (PLtsql_stmt_alter_db *) stmt);
			break;
		case PLTSQL_STMT_RECONFIGURE:
			if (!pltsql_explain_only)
				bbf_reconfigure();
			break;
		default:
			ereport(ERROR,
					(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
					 errmsg("Unsupported statement type %d in executor", stmt->cmd_type)));
	}

	return rc;
}

static PLtsql_errctx *
create_error_ctx(PLtsql_execstate *estate, int target_pc)
{
	PLtsql_errctx *context = palloc(sizeof(PLtsql_errctx));

	context->save_exception_stack = PG_exception_stack;
	context->save_context_stack = error_context_stack;
	context->target_pc = target_pc;

	context->oldcontext = CurrentMemoryContext;
	context->oldowner = CurrentResourceOwner;
	context->old_eval_econtext = estate->eval_econtext;

	context->save_cur_error = pltsql_clone_estate_err(estate->cur_error);

	/*
	 * We will need a stmt_mcontext to hold the error data if an error occurs.
	 * It seems best to force it to exist before entering the subtransaction,
	 * so that we reduce the risk of out-of-memory during error recovery, and
	 * because this greatly simplifies restoring the stmt_mcontext stack to
	 * the correct state after an error.  We can ameliorate the cost of this
	 * by allowing the called statements to use this mcontext too; so we don't
	 * push it down here.
	 */
	context->stmt_mcontext = get_stmt_mcontext(estate);

	context->partial_restored = false;

	return context;
}

/*
 * If current statement is part of try/catch block
 * at current or any higher batch level, it does
 * not consider PG_TRY/PG_CATCH in code or C based
 * procedures/functions
 */
static
bool
is_part_of_pltsql_trycatch_block(PLtsql_execstate *estate)
{
	PLExecStateCallStack *cur;

	Assert(estate == exec_state_call_stack->estate);
	cur = exec_state_call_stack;
	while (cur != NULL)
	{
		/* There is at-least one try block active for sure */
		if (vec_size(cur->estate->err_ctx_stack) > 1)
			return true;
		/* Either try or catch block is active */
		if (vec_size(cur->estate->err_ctx_stack) == 1)
		{
			PLtsql_errctx *err_ctx = *(PLtsql_errctx **) vec_at(cur->estate->err_ctx_stack, 0);

			/* Make sure that we are not inside the catch block */
			if (!err_ctx->partial_restored)
				return true;
		}
		cur = cur->next;
	}
	return false;
}

/*
 * If current statement is part of trigger execution
 * at current or any higher batch level
 */
static
bool
is_part_of_pltsql_trigger(PLtsql_execstate *estate)
{
	PLExecStateCallStack *cur;

	Assert(estate == exec_state_call_stack->estate);
	cur = exec_state_call_stack;
	while (cur != NULL)
	{
		if (cur->estate->trigdata != NULL || cur->estate->evtrigdata != NULL)
			return true;
		cur = cur->next;
	}
	return false;
}

/* Control command like GOTO, RETURN */
static
bool
is_control_command(PLtsql_stmt *stmt)
{
	switch (stmt->cmd_type)
	{
		case PLTSQL_STMT_GOTO:
		case PLTSQL_STMT_RETURN:
		case PLTSQL_STMT_RESTORE_CTX_FULL:
		case PLTSQL_STMT_RESTORE_CTX_PARTIAL:
			return true;
		default:
			return false;
	}
}

static
bool
is_start_implicit_txn_command(PLtsql_stmt *stmt)
{
	switch (stmt->cmd_type)
	{
		case PLTSQL_STMT_DECL_CURSOR:
		case PLTSQL_STMT_OPEN:
		case PLTSQL_STMT_FETCH:
		case PLTSQL_STMT_EXECSQL:
		case PLTSQL_STMT_QUERY_SET:
		case PLTSQL_STMT_RETURN_QUERY:
		case PLTSQL_STMT_PUSH_RESULT:
			return true;
		default:
			return false;
	}
}

static
bool
is_insert_exec(PLtsql_stmt *stmt)
{
	return stmt->cmd_type == PLTSQL_STMT_EXECSQL && ((PLtsql_stmt_execsql *) stmt)->insert_exec;
}

/* Batch commands like EXEC, SP_EXECUTESQL */
static
bool
is_batch_command(PLtsql_stmt *stmt)
{
	switch (stmt->cmd_type)
	{
		case PLTSQL_STMT_EXEC:
		case PLTSQL_STMT_EXEC_BATCH:
		case PLTSQL_STMT_EXEC_SP:
			return true;
		default:
			return is_insert_exec(stmt);
	}
}

static
bool
is_set_tran_isolation(PLtsql_stmt *stmt)
{
	if(stmt->cmd_type == PLTSQL_STMT_EXECSQL)
	{
		PLtsql_stmt_execsql	*execsql = (PLtsql_stmt_execsql *) stmt;
		return execsql->is_set_tran_isolation;
	}
	return false;
}

/*
 * Set when the string of an EXEC or sp_executesql does not compile.  The batch
 * that raised the error is then the string, which has no state yet, and not
 * the one that runs the EXEC.
 */
bool		pltsql_string_not_compiled = false;

/* the innermost T-SQL statement has judged the cancel by its XACT_ABORT */
static bool pltsql_cancel_decided = false;

static
void
record_error_state(PLtsql_execstate *estate)
{
	static PLtsql_execstate string_estate;
	bool		in_string = pltsql_string_not_compiled;

	pltsql_string_not_compiled = false;
	if (exec_state_call_stack->error_data.error_estate == NULL)
	{
		exec_state_call_stack->error_data.error_estate = in_string ? &string_estate : estate;
		if (pltsql_xact_abort)
			exec_state_call_stack->error_data.xact_abort_on = true;
		if (geterrcode() == ERRCODE_QUERY_CANCELED)
			pltsql_cancel_decided = true;
		if (estate->trigdata != NULL || estate->evtrigdata != NULL)
			exec_state_call_stack->error_data.trigger_error = true;
		exec_state_call_stack->error_data.error_procedure = get_proc_name(estate);
	}
}

/*
 * Only the batch where error is raised first time is considered
 * as its error scope. Any parent batch is outer scope and errors work
 * like statement terminating errors
 */
static
bool
is_error_raising_batch(PLtsql_execstate *estate)
{
	if (exec_state_call_stack->error_data.error_estate == estate)
		return true;
	return false;
}

static
bool
is_xact_abort_on_error(PLtsql_execstate *estate)
{
	if (exec_state_call_stack->error_data.xact_abort_on)
		return true;
	return false;
}

/*
 * For Unmapped PostgreSQL errors: ERRCODE_UNDEFINED_COLUMN and ERRCODE_UNDEFINED_TABLE, 
 * we will allow it to go to CATCH block of a TRY CATCH STATEMENT, 
 * if error is raised from lower level of execution and CATCH block is not part of trigger.
 */
static
bool
ignore_catch_block_for_unmapped_error(PLtsql_execstate *estate)
{
	if (last_error_mapping_failed)
	{
		if (!is_part_of_pltsql_trigger(estate) && !is_error_raising_batch(estate) && (latest_pg_error_code == ERRCODE_UNDEFINED_TABLE || latest_pg_error_code == ERRCODE_UNDEFINED_COLUMN))
			return false;
		else
			return true;
	}

	return false;
}

/* Cases where transaction is no longer committable */
static
bool
abort_transaction(PLtsql_execstate *estate, ErrorData *edata, uint8_t override_flag)
{
	/*
	 * A client attention (or any query cancel) ends the batch but, as in SQL
	 * Server, leaves an open transaction open unless XACT_ABORT is ON.
	 */
	if (edata->sqlerrcode == ERRCODE_QUERY_CANCELED)
		return is_xact_abort_on_error(estate);

	/* Batch aborting errors which also terminate the transaction */
	if (is_batch_txn_aborting_error(edata->sqlerrcode, override_flag))
		return true;

	/*
	 * If error is raised inside trigger execution then default behaviour is
	 * to rollback the transaction.
	 */
	if (is_part_of_pltsql_trigger(estate) || exec_state_call_stack->error_data.trigger_error)
		return true;

	/* Transaction count mismatch error inside try catch block */
	if (edata->sqlerrcode == ERRCODE_T_R_INTEGRITY_CONSTRAINT_VIOLATION &&
		is_part_of_pltsql_trycatch_block(estate))
		return true;

	if (is_xact_abort_on_error(estate))
	{
		if (is_part_of_pltsql_trycatch_block(estate))
			return true;
		if (!ignore_xact_abort_error(edata->sqlerrcode, override_flag))
			return true;
	}

	return false;
}

/* If error only terminates current batch */
static
bool
abort_only_current_batch(PLtsql_execstate *estate, ErrorData *edata, uint8_t override_flag)
{
	if (is_current_batch_aborting_error(edata->sqlerrcode, override_flag) &&
		is_error_raising_batch(estate))
		return true;
	return false;
}

/* Cases where execution needs to terminate */
static
bool
abort_execution(PLtsql_execstate *estate, ErrorData *edata, bool *terminate_batch, uint8_t override_flag)
{
	/*
	 * A query cancel always terminates the whole batch and is never handed to
	 * a CATCH block: TRY/CATCH must not swallow the client's attention.
	 */
	if (edata->sqlerrcode == ERRCODE_QUERY_CANCELED)
	{
		*terminate_batch = true;
		return true;
	}

	/* Exclude ignorable errors */
	if (!is_ignorable_error(edata->sqlerrcode, override_flag))
		return true;

	/* Current batch aborting errors */
	if (abort_only_current_batch(estate, edata, override_flag))
	{
		*terminate_batch = true;
		return true;
	}

	/* If any error inside trigger execution. */
	if (is_part_of_pltsql_trigger(estate) || exec_state_call_stack->error_data.trigger_error)
		return true;

	if (exec_state_call_stack->error_data.rethrow_error)
		return true;

	/* Any error inside try catch block */
	if (is_part_of_pltsql_trycatch_block(estate))
		return true;

	if (is_xact_abort_on_error(estate) &&
		!ignore_xact_abort_error(edata->sqlerrcode, override_flag))
		return true;

	return false;
}

/*
 * Free the result of CopyErrorData().  FreeErrorData() leaves the copies of
 * filename, funcname, domain, context_domain and message_id behind, which in
 * the batch-lifetime context adds up over a loop that raises errors.
 */
void
free_copied_error_data(ErrorData *edata)
{
	if (edata->filename)
		pfree((char *) edata->filename);
	if (edata->funcname)
		pfree((char *) edata->funcname);
	if (edata->domain)
		pfree((char *) edata->domain);
	if (edata->context_domain)
		pfree((char *) edata->context_domain);
	if (edata->message_id)
		pfree((char *) edata->message_id);
	FreeErrorData(edata);
}

/*
 * Release what a failed statement left in the SPI execution context.
 *
 * SPI resets that context at the end of every call, and the engine resets it
 * when a subtransaction aborts, but not when the whole transaction does, which
 * is what happens to an error when no transaction block is open.  The failed
 * call's memory, for one thing the EState and ExprContext (8 kB each) that
 * evaluate_expr() abandons when constant folding raises, then piles up until
 * some later SPI call succeeds, which in a loop of caught errors may never
 * happen.  SPI has no function for this, so run an empty query: it parses to
 * nothing and resets the context on the way out.
 *
 * Call it only after the error state has been flushed and the error data
 * copied; none of the callers' data lives in the SPI execution context.
 */
static
void
reset_spi_exec_context(void)
{
	if (!IsAbortedTransactionBlockState())
		(void) SPI_execute("", false, 0);
}

/*
 * Handle errors based on error code and various other constructs
 * like transactions, try/catch, xact_abort
 */
static
void
handle_error(PLtsql_execstate *estate,
			 PLtsql_stmt *stmt,
			 ErrorData *edata,
			 SimpleEcontextStackEntry *volatile topEntry,
			 bool *terminate_batch,
			 bool ro_func)
{
	/* Determine if we want to override the transactional behaviour. */
	uint8_t		override_flag = override_txn_behaviour(stmt);

	/*
	 * The cancel error has no T-SQL mapping, and an unmapped error would roll
	 * the transaction back and skip the rules for cancels above.
	 */
	bool		is_cancel = (edata->sqlerrcode == ERRCODE_QUERY_CANCELED);

	record_error_state(estate);
	/* Mark transaction for termination */
	if (IsTransactionBlockActive() && ((last_error_mapping_failed && !is_cancel) || abort_transaction(estate, edata, override_flag)))
	{
		HOLD_INTERRUPTS();
		elog(DEBUG1, "TSQL TXN Mark transaction for rollback error mapping failed : %d", last_error_mapping_failed);
		RESUME_INTERRUPTS();
		/* the client is told once, not by every caller the error passes */
		if (!AbortCurTransaction)
			send_env_change_token_on_txn_abort();
		AbortCurTransaction = true;
	}

	/* Recreate evaluation context in case needed */
	if (estate->use_shared_simple_eval_state && simple_econtext_stack == NULL)
		estate->simple_eval_estate = NULL;
	if (simple_econtext_stack == NULL || topEntry != simple_econtext_stack)
		pltsql_create_econtext(estate);

	/* In case of errors which terminate execution, let outer layer handle it */
	if ((last_error_mapping_failed && !is_cancel) || abort_execution(estate, edata, terminate_batch, override_flag) || ro_func)
	{
		HOLD_INTERRUPTS();
		elog(DEBUG1, "TSQL TXN Stop execution error mapping failed : %d current batch status : %d read only function : %d", last_error_mapping_failed, *terminate_batch, ro_func);
		RESUME_INTERRUPTS();
		free_copied_error_data(edata);
		PG_RE_THROW();
	}

	/* Report error but let execution continue */
	EmitErrorReport();
	FlushErrorState();

	free_copied_error_data(edata);

	reset_spi_exec_context();
}

/*
 * To support undo in case of errors, dispatch statements inside
 * internal savepiont wrapper.
 */
static
int
dispatch_stmt_handle_error(PLtsql_execstate *estate,
						   PLtsql_stmt *stmt,
						   bool *terminate_batch,
						   int active_non_tsql_procs,
						   int active_sys_functions)
{
	int			rc = PLTSQL_RC_OK;
	volatile bool internal_sp_started;
	volatile int before_lxid = MyProc->vxid.lxid;
	volatile int before_subtxn_id = 0;
	MemoryContext cur_ctxt = CurrentMemoryContext;
	ResourceOwner oldowner = CurrentResourceOwner;
	SimpleEcontextStackEntry *volatile topEntry = simple_econtext_stack;
	bool		support_tsql_trans = pltsql_support_tsql_transactions();
	uint32		before_tran_count = NestedTranCount;
	bool		ro_func = (estate->func->fn_prokind == PROKIND_FUNCTION) &&
	(estate->func->fn_is_trigger == PLTSQL_NOT_TRIGGER) &&
	(strcmp(estate->func->fn_signature, "inline_code_block") != 0);

	PG_TRY();
	{
		/*
		 * If no transaction is running, start implicit transaction for
		 * qualified commands when implicit_transactions config option is on
		 */
		if (support_tsql_trans &&
			pltsql_implicit_transactions &&
			!IsTransactionBlockActive() &&
			is_start_implicit_txn_command(stmt))
		{
			elog(DEBUG2, "TSQL TXN Start implicit transaction");
			estate->impl_txn_type = PLTSQL_IMPL_TRAN_START;
			pltsql_start_txn(false);
		}
		else
			estate->impl_txn_type = PLTSQL_IMPL_TRAN_OFF;

		estate->tsql_trigger_flags = 0;

		/*
		 * Start an internal savepoint if transaction block is active to
		 * handle undo of failed command We do not start savepoint for batch
		 * commands as error handling must be taken care of at statement
		 * level. An INSERT ... EXEC needs one though: it is a query that is
		 * being executed while the procedure runs, and if that fails its rows
		 * and everything the executor holds must go. For statements inside an
		 * RO functions we do not start savepoints and let the caller be
		 * responsible for handling the error.
		 */
		if (!ro_func && !pltsql_disable_internal_savepoint && (!is_batch_command(stmt) || is_insert_exec(stmt)) && IsTransactionBlockActive() && !is_set_tran_isolation(stmt))
		{
			elog(DEBUG5, "TSQL TXN Start internal savepoint");
			BeginInternalSubTransaction(NULL);
			internal_sp_started = true;
			before_subtxn_id = GetCurrentSubTransactionId();
			MemoryContextSwitchTo(cur_ctxt);
		}
		else
			internal_sp_started = false;

		/*
		 * Statements that never call into the executor (a WHILE loop over
		 * SET, GOTO, IF) pass through no other interrupt check, so a client
		 * attention, a cancel or a lost client would not be seen until the
		 * batch ended.  This is inside the PG_TRY on purpose: the cancel is
		 * then handled like an error raised by the statement itself, which
		 * rolls back the statement's savepoint and leaves TRY/CATCH and the
		 * transaction rules to handle_error().
		 */
		CHECK_FOR_INTERRUPTS();

		rc = dispatch_stmt(estate, stmt);

		/* Restore PG proc and sys function counts */
		pltsql_non_tsql_proc_entry_count = active_non_tsql_procs;
		pltsql_sys_func_entry_count = active_sys_functions;

		/* Release internal savepoint if it is current active savepoint */
		if (internal_sp_started &&
			before_lxid == MyProc->vxid.lxid &&
			before_subtxn_id == GetCurrentSubTransactionId())
		{
			elog(DEBUG5, "TSQL TXN Release internal savepoint");
			ReleaseCurrentSubTransaction();
			MemoryContextSwitchTo(cur_ctxt);
			CurrentResourceOwner = oldowner;
		}

		estate->impl_txn_type = PLTSQL_IMPL_TRAN_OFF;

		/*
		 * Handle transaction count mismatch for batch execution if
		 * implicit_transaction config is off
		 */
		topEntry = simple_econtext_stack;
		if (!pltsql_implicit_transactions &&
			is_batch_command(stmt) &&
			!is_part_of_pltsql_trigger(estate) &&
			before_tran_count != NestedTranCount)
			ereport(ERROR,
					(errcode(ERRCODE_T_R_INTEGRITY_CONSTRAINT_VIOLATION),
					 errmsg("Transaction count after execution indicates a mismatch number of BEGIN and COMMIT statements. Previous count %u current count %u", before_tran_count, NestedTranCount)));
	}
	PG_CATCH();
	{
		ErrorData  *edata;
		int			last_error;
		bool		error_mapped;

		pltsql_reset_statement_flags();
		pltsql_forget_updated_columns();

		/*
		 * The procedure that was cancelled, WAITFOR for one, is left now.  The
		 * cancel belongs to this T-SQL statement and follows the rules for
		 * T-SQL, as if the statement itself had been running.
		 */
		if (geterrcode() == ERRCODE_QUERY_CANCELED)
		{
			pltsql_non_tsql_proc_entry_count = active_non_tsql_procs;
			pltsql_sys_func_entry_count = active_sys_functions;
		}

		support_tsql_trans = pltsql_support_tsql_transactions();

		/* Close trigger nesting in engine */
		if (estate->tsql_trigger_flags & TSQL_TRIGGER_STARTED)
			pltsql_end_composite_triggers(estate, true);

		/* Add current xid to a list of failed xids. */
		if (TransactionIdIsValid(GetCurrentTransactionIdIfAny()))
			add_failed_transaction(GetCurrentTransactionIdIfAny());

		/*
		 * Non TDS clients will just throw the error in all cases
		 */
		if (!support_tsql_trans && !pltsql_sys_function_pop())
		{
			if (internal_sp_started)
			{
				HOLD_INTERRUPTS();
				elog(DEBUG1, "TSQL TXN PG semantics : Rollback internal savepoint");
				RollbackAndReleaseCurrentSubTransaction();
				MemoryContextSwitchTo(cur_ctxt);
				RESUME_INTERRUPTS();
				CurrentResourceOwner = oldowner;
			}
			else if (!IsTransactionBlockActive())
			{
				if (is_part_of_pltsql_trycatch_block(estate))
				{
					HOLD_INTERRUPTS();
					elog(DEBUG1, "TSQL TXN PG semantics : Rollback current transaction");
					pltsql_hold_cursors_after_error();
					AbortCurrentTransaction();
					StartTransactionCommand();
					MemoryContextSwitchTo(cur_ctxt);
					RESUME_INTERRUPTS();
				}
			}
			else
			{
				HOLD_INTERRUPTS();
				elog(DEBUG1, "TSQL TXN PG semantics : Mark transaction for rollback");
				RESUME_INTERRUPTS();
				AbortCurTransaction = true;
			}
			/* Recreate evaluation context in case needed */
			if (estate->use_shared_simple_eval_state && simple_econtext_stack == NULL)
				estate->simple_eval_estate = NULL;
			if (simple_econtext_stack == NULL || topEntry != simple_econtext_stack)
				pltsql_create_econtext(estate);
			PG_RE_THROW();
		}

		MemoryContextSwitchTo(cur_ctxt);

		/* In case of RO functions we want the caller to handle errors. */
		if (ro_func)
		{
			if (IsInParallelMode())
			{
				/*
				 * If this xact has started any unfinished parallel operation, clean up
				 * its workers and exit parallel mode.  Don't warn about leaked resources.
				 */
				AtEOXact_Parallel(false);
				ExitParallelMode();
			}
			/* Cleanup SPI connections if they exist. */
			AtEOXact_SPI(false);
			PG_RE_THROW();
		}

		edata = CopyErrorData();
		error_mapped = get_tsql_error_code(edata, &last_error);
		exec_set_error(estate, last_error, edata->sqlerrcode, !error_mapped);
		if (internal_sp_started &&
			before_lxid == MyProc->vxid.lxid &&
			before_subtxn_id == GetCurrentSubTransactionId())
		{
			HOLD_INTERRUPTS();
			elog(DEBUG1, "TSQL TXN TSQL semantics : Rollback internal savepoint");
			/* Rollback internal savepoint if it is current savepoint */
			RollbackAndReleaseCurrentSubTransaction();
			pltsql_drop_failed_cursors();
			MemoryContextSwitchTo(cur_ctxt);
			RESUME_INTERRUPTS();
			CurrentResourceOwner = oldowner;
		}
		else if (!IsTransactionBlockActive())
		{
			/*
			 * In case of no transaction, rollback the whole transaction to
			 * match auto commit behavior
			 */
			HOLD_INTERRUPTS();
			elog(DEBUG1, "TSQL TXN TSQL semantics : Rollback current transaction");
			/* Hold portals to make sure that cursors work */
			pltsql_hold_cursors_after_error();
			AbortCurrentTransaction();
			StartTransactionCommand();
			MemoryContextSwitchTo(cur_ctxt);
			RESUME_INTERRUPTS();
		}
		else if (estate->tsql_trigger_flags & TSQL_TRAN_STARTED)
		{
			/*
			 * Trigger must run inside an explicit transaction In case of
			 * error, rollback the transaction
			 */
			HOLD_INTERRUPTS();
			elog(DEBUG1, "TSQL TXN TSQL semantics : Rollback internal transaction");
			pltsql_hold_cursors_after_error();
			pltsql_rollback_txn();
			estate->tsql_trigger_flags &= ~TSQL_TRAN_STARTED;
			MemoryContextSwitchTo(cur_ctxt);
			RESUME_INTERRUPTS();
		}


		/*
		 * If we started an implicit transaction in the iterative executor but
		 * we encounter an error before we prepare the plan, we rollback the
		 * transaction to align with the default autocommit behaviour
		 *
		 * TODO: Test this
		 *
		 */
		if (pltsql_implicit_transactions &&
			IsTransactionBlockActive() && (estate->impl_txn_type == PLTSQL_IMPL_TRAN_START))
		{
			HOLD_INTERRUPTS();
			elog(DEBUG1, "TSQL TXN TSQL semantics : Rollback implicit transaction");
			pltsql_rollback_txn();
			MemoryContextSwitchTo(cur_ctxt);
			RESUME_INTERRUPTS();
		}

		estate->impl_txn_type = PLTSQL_IMPL_TRAN_OFF;

		handle_error(estate, stmt, edata, topEntry, terminate_batch, ro_func);

		rc = PLTSQL_RC_OK;
	}
	PG_END_TRY();
	return rc;
}

bool
is_recursive_trigger(PLtsql_execstate *estate)
{
	if (estate == NULL)
		return false;
	return is_part_of_pltsql_trigger(estate);
}

#define INITIAL_ERR_STACK_SIZE 8
int
exec_stmt_iterative(PLtsql_execstate *estate, ExecCodes *exec_codes, ExecConfig_t *config)
{
	size_t	   *pc = &(estate->pc);
	size_t		size;
	int			rc = PLTSQL_RC_OK;
	ExecStat   *stat = NULL;
	struct timeval proc_begin,
				stmt_begin;
	PLtsql_stmt *stmt = NULL;
	bool		terminate_batch = false;
	int			active_non_tsql_procs = pltsql_non_tsql_proc_entry_count;
	int			active_sys_functions = pltsql_sys_func_entry_count;
	bool		show_antlr_parsing_time = false;
	BbfExecFrame frame;

	if (!exec_codes)
		ereport(ERROR, (errcode(ERRCODE_INTERNAL_ERROR), errmsg("Empty execution code")));


	size = vec_size(exec_codes->codes);
	initialize_trace(config->trace_mode, &stat, &proc_begin, size);

	/* Guard against stack overflow due to complex, recursive statements */
	check_stack_depth();

	/* execution starts from here */

	/* initialize error context and stacks */
	estate->err_ctx_stack = create_vector2(sizeof(PLtsql_errctx *), INITIAL_ERR_STACK_SIZE);

	/* let other sessions see what runs, see exec_status.c */
	if (bbf_exec_slot)
		bbf_exec_push(&frame, estate);

	PG_TRY();
	{

		for (*pc = 0; *pc < size; (*pc)++)
		{
			int			cur_pc = *pc;

			stmt = *(PLtsql_stmt **) vec_at(exec_codes->codes, cur_pc);

			pre_exec_measure(config->trace_mode, stat, &stmt_begin, cur_pc);

			reset_exec_error_data(estate);

			/* Set the current Statement Start time at satement level and not at batch. */
			SetCurrentStatementStartTimestamp();

			/* what codegen has made belongs to the statement before */
			if (bbf_exec_slot && exec_codes->stmt_info && exec_codes->stmt_info[cur_pc].cmd)
				bbf_exec_set_stmt(&frame, &exec_codes->stmt_info[cur_pc]);

			/*
			 * Let the protocol plugin know that we are about to execute this
			 * statement
			 */
			if (*pltsql_protocol_plugin_ptr && (*pltsql_protocol_plugin_ptr)->stmt_beg)
				((*pltsql_protocol_plugin_ptr)->stmt_beg) (estate, stmt);

			/* single statement execution starts from here */

			if (stmt->cmd_type == PLTSQL_STMT_SAVE_CTX)
			{
				/*
				 * This stmt is handled by executor's main loop, because
				 * sigsetjmp MUST be called in uppper stack without a function
				 * return
				 */
				PLtsql_stmt_save_ctx *save_err = (PLtsql_stmt_save_ctx *) stmt;
				PLtsql_errctx *cur_err_ctx = create_error_ctx(estate, save_err->target_pc);

				estate->err_text = gettext_noop("during statement block entry");

				/* Want to run statements inside function's memory context */
				MemoryContextSwitchTo(cur_err_ctx->oldcontext);

				if (sigsetjmp(cur_err_ctx->local_sigjmp_buf, 0) == 0)
				{
					PG_exception_stack = &cur_err_ctx->local_sigjmp_buf;

					estate->err_text = NULL;

					/* preserve context */
					vec_push_back(estate->err_ctx_stack, &cur_err_ctx);
					estate->cur_err_ctx_idx = vec_size(estate->err_ctx_stack) - 1;
				}
				else
				{
					int			err_handler_pc;
					int			i;
					PLtsql_errctx *cur_err_ctx1 = *(PLtsql_errctx **) vec_at(estate->err_ctx_stack,
																			estate->cur_err_ctx_idx);

					/* restore error context */
					err_handler_pc = cur_err_ctx1->target_pc;

					/* Cleanup dangling errors */
					for (i = (int) vec_size(estate->err_ctx_stack) - 1; i > (int) estate->cur_err_ctx_idx; i--)
						restore_ctx_partial2(estate);

					/*
					 * partial1 is called here to avoid adding a new node to
					 * the exec code Also set up cur_error so the error data
					 * is accessible inside the CATCH block.
					 */
					estate->cur_error->error = restore_ctx_partial1(estate);
					estate->cur_error->procedure = exec_state_call_stack->error_data.error_procedure;
					estate->cur_error->number = exec_state_call_stack->error_data.error_number;
					estate->cur_error->severity = exec_state_call_stack->error_data.error_severity;
					estate->cur_error->state = exec_state_call_stack->error_data.error_state;

					/* one that TRY has caught; the others are counted when they are sent */
					bbf_count(bbf_counters(), BBF_SC_ERRORS, 1);
					if (estate->cur_error->error->sqlerrcode == ERRCODE_LOCK_NOT_AVAILABLE)
						bbf_count(bbf_counters(), BBF_SC_LOCK_TIMEOUTS, 1);

					reset_spi_exec_context();

					/* Goto error handling blocks */
					*pc = err_handler_pc - 1;	/* same as how goto handles PC */

					/* find new active index */
					for (i = (int) (estate->cur_err_ctx_idx) - 1; i >= 0; i--)
					{
						PLtsql_errctx *err_ctx = *(PLtsql_errctx **) vec_at(estate->err_ctx_stack, i);

						if (!err_ctx->partial_restored)
						{
							estate->cur_err_ctx_idx = i;
							break;	/* cur_err_ctx_idx is pointing to this
									 * error context */
						}
					}
					if (ignore_catch_block_for_unmapped_error(estate) || terminate_batch)
					{
						elog(DEBUG1, "TSQL TXN Ignore catch block error mapping failed : %d", last_error_mapping_failed);
						ReThrowError(estate->cur_error->error);
					}

					/* Restore PG proc and sys function counts */
					pltsql_non_tsql_proc_entry_count = active_non_tsql_procs;
					pltsql_sys_func_entry_count = active_sys_functions;
				}
			}
			else if (stmt->cmd_type == PLTSQL_STMT_RESTORE_CTX_FULL ||
					 stmt->cmd_type == PLTSQL_STMT_RESTORE_CTX_PARTIAL)
			{
				/* Restore context cannot run inside TRY/CATCH block */
				dispatch_stmt(estate, stmt);
			}
			else				/* normal execution */
			{
				int			cur_rc;

				cur_rc = dispatch_stmt_handle_error(estate, stmt, &terminate_batch, active_non_tsql_procs, active_sys_functions);
				if (cur_rc == PLTSQL_RC_RETURN)
					rc = cur_rc;
			}

			/* single statement execution ends here */
			post_exec_measure(config->trace_mode, stat, &stmt_begin, cur_pc);

			/*
			 * We do not want to reset error code when executing control
			 * commands like RETURN, GOTO, CTX RESTORE etc. Batch commands
			 * will also not reset the error code for underlying statements.
			 * We check error_state to make sure that we do not reset error
			 * right after setting it. Also, we'll skip the reset if the
			 * SETERROR option is specified in RAISERROR stmt.
			 */
			if (!is_seterror_on(stmt) &&
				!is_control_command(stmt) &&
				!is_batch_command(stmt) &&
				exec_state_call_stack->error_data.error_estate == NULL)
				exec_set_error(estate, 0, 0, false /* error_mapping_failed */ );

			/*
			 * Let the protocol plugin know that we have finished executing
			 * this statement
			 */
			if (*pltsql_protocol_plugin_ptr && (*pltsql_protocol_plugin_ptr)->stmt_end)
				((*pltsql_protocol_plugin_ptr)->stmt_end) (estate, stmt);

			process_explain_analyze(estate, &show_antlr_parsing_time);
		}
		process_explain(estate, &show_antlr_parsing_time);
		if (show_antlr_parsing_time)
			process_antlr_parsing_time(estate);
	}
	PG_CATCH();
	{
		/*
		 * Let the protocol plugin know that there is an exception while
		 * executing this statement. N.B. We can reach here for three error
		 * cases: 1. error that should terminate the entire batch 2. error
		 * that cannot be ignored inside the current exec_stmt_execsql 3.
		 * non-trivial server errors 4. there is a try-catch in the path It
		 * seems in all of the cases apart from 4, we terminate the entire
		 * batch of execution.  So, let the protocol layer know that we're
		 * terminating this batch and it should not send any done token from
		 * this level.
		 */
		if (*pltsql_protocol_plugin_ptr && (*pltsql_protocol_plugin_ptr)->stmt_exception)
			((*pltsql_protocol_plugin_ptr)->stmt_exception) (estate, stmt,
															 (terminate_batch ||
															  !is_part_of_pltsql_trycatch_block(estate)));

		destroy_vector(estate->err_ctx_stack);
		/* execution ends here */
		finalize_trace(config->trace_mode, exec_codes, stat, &proc_begin);
		if (bbf_exec_slot)
			bbf_exec_pop(&frame, true);
		PG_RE_THROW();
	}
	PG_END_TRY();
	{
		reset_exec_error_data(estate);
		destroy_vector(estate->err_ctx_stack);
		/* execution ends here */
		finalize_trace(config->trace_mode, exec_codes, stat, &proc_begin);
		if (bbf_exec_slot)
			bbf_exec_pop(&frame, false);
	}

	return rc;
}

/***************************************************************************************
 *                         Execution Code Cleanup
 **************************************************************************************/

void
free_exec_codes(ExecCodes *exec_codes)
{
	if (!exec_codes)
		return;

	destroy_vector(exec_codes->codes);
	if (exec_codes->proc_namespace)
		pfree(exec_codes->proc_namespace);
	if (exec_codes->proc_name)
		pfree(exec_codes->proc_name);
	pfree(exec_codes);
}

/***************************************************************************************
 *                         Helper Functions
 **************************************************************************************/

static void
process_antlr_parsing_time(PLtsql_execstate *estate)
{
	TupleDesc		tupdesc;
	DestReceiver	*receiver;
	Portal			portal;
	TupOutputState	*tstate;
	ExplainState 	*es;

	if (!estate)
		return;

	if (!pltsql_explain_analyze && !pltsql_explain_only)
		return;

	es = NewExplainState();
	/*
	 * Format would always be TEXT if it is EXPLAIN ONLY mode. Obey setting of pltsql_explain_format otherwise.
	 */
	es->format = is_explain_analyze_mode() ? pltsql_explain_format : EXPLAIN_FORMAT_TEXT;
	ExplainBeginOutput(es);
	ExplainPropertyFloat("Babelfish T-SQL Batch Parsing Time", "ms", 1000.0 * INSTR_TIME_GET_DOUBLE(antlr_parse_time), 3, es);
	ExplainEndOutput(es);

	/*
	 * Let the protocol plugin know that we are about to start execution
	 */
	if (*pltsql_protocol_plugin_ptr && (*pltsql_protocol_plugin_ptr)->stmt_beg)
		((*pltsql_protocol_plugin_ptr)->stmt_beg) (estate, NULL);

	tupdesc = CreateTemplateTupleDesc(1);
	TupleDescInitEntry(tupdesc, (AttrNumber) 1, NULL, es->format == EXPLAIN_FORMAT_XML ? XMLOID : TEXTOID, -1, 0);

	receiver = CreateDestReceiver(DestRemote);
	portal = CreateNewPortal();
	SetRemoteDestReceiverParams(receiver, portal);

	tstate = begin_tup_output_tupdesc(receiver, tupdesc, &TTSOpsVirtual);

	if (pltsql_explain_format == EXPLAIN_FORMAT_TEXT)
		do_text_output_multiline(tstate, es->str->data);
	else
		do_text_output_oneline(tstate, es->str->data);
	end_tup_output(tstate);

	receiver->rDestroy(receiver);
	SPI_cursor_close(portal);

	/* Let the protocol plugin know that we have finished execution */
	if (*pltsql_protocol_plugin_ptr && (*pltsql_protocol_plugin_ptr)->stmt_end)
		((*pltsql_protocol_plugin_ptr)->stmt_end) (estate, NULL);

	/*
	 * We need to manually send DONE token because there is no associated stmt
	 */
	if (*pltsql_protocol_plugin_ptr && (*pltsql_protocol_plugin_ptr)->send_done)
		((*pltsql_protocol_plugin_ptr)->send_done) (
													0xFD /* TDS_TOKEN_DONE */ ,
													0x00 /* TDS_DONE_FINAL */ ,
													0xF7 /* TDS_CMD_INFO */ ,
													0	/* nprocessed */
		);

	/* And free the resources allocated to explain state */
	pfree(es->str->data);
	pfree(es->str);
	pfree(es);

	return ;
}

static
void
process_explain(PLtsql_execstate *estate, bool *show_antlr_parsing_time)
{
	ExplainInfo *einfo;
	TupleDesc	tupdesc;
	DestReceiver *receiver;
	Portal		portal;
	TupOutputState *tstate;
	ListCell   *lc;
	StringInfoData planstr;

	if (!estate || !estate->explain_infos || estate->explain_infos->length == 0)
		return;
	if (!pltsql_explain_only)
		return;

	/*
	 * Set show_antlr_parsing_time to indicate showing ANTLR Batch Parsing time for given batch.
	 * This is particulary useful in order to avoid showing unnecessary ANTLR parsing time when
	 * batch only contains statement like SET BABELFISH_STATISTICS PROFILE ON or
	 * set BABELFISH_SHOWPLAN_ALL on.
	 * We should set show_antlr_parsing_time to true if babelfishpg_tsql.explain_summary is enabled.
	 */
	*show_antlr_parsing_time = pltsql_explain_summary;

	/* Let the protocol plugin know that we are about to start execution */
	if (*pltsql_protocol_plugin_ptr && (*pltsql_protocol_plugin_ptr)->stmt_beg)
		((*pltsql_protocol_plugin_ptr)->stmt_beg) (estate, NULL);

	/*
	 * If use_db changed db during the query, return it back to the starting
	 * database
	 */
	if (estate->explain_infos)
	{
		einfo = (ExplainInfo *) llast(estate->explain_infos);
		if (einfo->initial_database)
		{
			PLtsql_stmt_usedb *initial_db = palloc0(sizeof(PLtsql_stmt_usedb));

			initial_db->db_name = (char *) einfo->initial_database;
			exec_stmt_usedb_explain(estate, initial_db, true);
		}
	}
	/* Concat all explain_infos */
	initStringInfo(&planstr);
	foreach(lc, estate->explain_infos)
	{
		einfo = (ExplainInfo *) lfirst(lc);
		appendStringInfoString(&planstr, einfo->data);
		appendStringInfoString(&planstr, "\n");
	}

	tupdesc = CreateTemplateTupleDesc(1);
	TupleDescInitEntry(tupdesc, (AttrNumber) 1, "QUERY PLAN", TEXTOID, -1, 0);

	receiver = CreateDestReceiver(DestRemote);
	portal = CreateNewPortal();
	SetRemoteDestReceiverParams(receiver, portal);

	tstate = begin_tup_output_tupdesc(receiver, tupdesc, &TTSOpsVirtual);
	do_text_output_multiline(tstate, planstr.data);
	end_tup_output(tstate);

	receiver->rDestroy(receiver);
	SPI_cursor_close(portal);

	/* Let the protocol plugin know that we have finished execution */
	if (*pltsql_protocol_plugin_ptr && (*pltsql_protocol_plugin_ptr)->stmt_end)
		((*pltsql_protocol_plugin_ptr)->stmt_end) (estate, NULL);

	/* We need to manually send DONE token because the current stmt is NULL */
	if (*pltsql_protocol_plugin_ptr && (*pltsql_protocol_plugin_ptr)->send_done)
		((*pltsql_protocol_plugin_ptr)->send_done) (
													0xFD /* TDS_TOKEN_DONE */ ,
													0x00 /* TDS_DONE_FINAL */ ,
													0xF7 /* TDS_CMD_INFO */ ,
													0	/* nprocessed */
			);
}

static
void
process_explain_analyze(PLtsql_execstate *estate, bool *show_antlr_parsing_time)
{
	if (!estate || !estate->explain_infos || estate->explain_infos->length == 0)
		return;
	if (!is_explain_analyze_mode())
		return;

	/* Send query plans to a client */
	PG_TRY();
	{
		Oid			restype;
		TupleDesc	tupdesc;
		DestReceiver *receiver;
		Portal		portal;
		TupOutputState *tstate;
		ExplainInfo *einfo;
		ListCell   *lc;

		foreach(lc, estate->explain_infos)
		{
			/*
			 * Set show_antlr_parsing_time to indicate showing ANTLR Batch Parsing time for given batch.
			 * This is particulary useful in order to avoid showing unnecessary ANTLR parsing time when
			 * batch only contains statement like SET BABELFISH_STATISTICS PROFILE ON or
			 * set BABELFISH_SHOWPLAN_ALL on.
			 * We should set show_antlr_parsing_time to true if babelfishpg_tsql.explain_summary is enabled.
			 */
			*show_antlr_parsing_time = pltsql_explain_summary;

			/*
			 * Let the protocol plugin know that we are about to start
			 * execution
			 */
			if (*pltsql_protocol_plugin_ptr && (*pltsql_protocol_plugin_ptr)->stmt_beg)
				((*pltsql_protocol_plugin_ptr)->stmt_beg) (estate, NULL);

			if (pltsql_explain_format == EXPLAIN_FORMAT_XML)
				restype = XMLOID;
			else
				restype = TEXTOID;

			tupdesc = CreateTemplateTupleDesc(1);
			TupleDescInitEntry(tupdesc, (AttrNumber) 1, "QUERY PLAN", restype, -1, 0);

			receiver = CreateDestReceiver(DestRemote);
			portal = CreateNewPortal();
			SetRemoteDestReceiverParams(receiver, portal);

			tstate = begin_tup_output_tupdesc(receiver, tupdesc, &TTSOpsVirtual);
			einfo = (ExplainInfo *) lfirst(lc);
			if (pltsql_explain_format == EXPLAIN_FORMAT_TEXT)
				do_text_output_multiline(tstate, einfo->data);
			else
				do_text_output_oneline(tstate, einfo->data);
			end_tup_output(tstate);

			receiver->rDestroy(receiver);
			SPI_cursor_close(portal);

			/* Let the protocol plugin know that we have finished execution */
			if (*pltsql_protocol_plugin_ptr && (*pltsql_protocol_plugin_ptr)->stmt_end)
				((*pltsql_protocol_plugin_ptr)->stmt_end) (estate, NULL);

			/*
			 * We need to manually send DONE token because there is no
			 * associated stmt
			 */
			if (*pltsql_protocol_plugin_ptr && (*pltsql_protocol_plugin_ptr)->send_done)
				((*pltsql_protocol_plugin_ptr)->send_done) (
															0xFD /* TDS_TOKEN_DONE */ ,
															0x00 /* TDS_DONE_FINAL */ ,
															0xF7 /* TDS_CMD_INFO */ ,
															0	/* nprocessed */
					);
		}
	}
	PG_FINALLY();
	{
		/*
		 * Because this function is called at the end of each top level
		 * statement, we need to clear it so that the next top level
		 * statements can use it for their query plans.
		 */
		estate->explain_infos = NIL;
	}
	PG_END_TRY();
}

static
void
set_exec_error_data(char *procedure, int number, int severity, int state, bool rethrow)
{
	exec_state_call_stack->error_data.rethrow_error = rethrow;
	exec_state_call_stack->error_data.error_procedure = procedure;
	exec_state_call_stack->error_data.error_number = number;
	exec_state_call_stack->error_data.error_severity = severity;
	exec_state_call_stack->error_data.error_state = state;
}

static
void
reset_exec_error_data(PLtsql_execstate *estate)
{
	exec_state_call_stack->error_data.xact_abort_on = false;
	exec_state_call_stack->error_data.rethrow_error = false;
	if (estate->trigdata == NULL && estate->evtrigdata == NULL)
		exec_state_call_stack->error_data.trigger_error = false;
	exec_state_call_stack->error_data.error_estate = NULL;
	exec_state_call_stack->error_data.error_procedure = NULL;
	exec_state_call_stack->error_data.error_number = -1;
	exec_state_call_stack->error_data.error_severity = -1;
	exec_state_call_stack->error_data.error_state = -1;
}

static
void
assert_equal_estate_err(PLtsql_estate_err *err1, PLtsql_estate_err *err2)
{
	Assert(err1->error == err2->error &&
		   err1->procedure == err2->procedure &&
		   err1->number == err2->number &&
		   err1->severity == err2->severity &&
		   err1->state == err2->state);
}
static
int
read_raiserror_params_explain(List *params, int paramno)
{
	PLtsql_expr *expr_temp;
	StringInfoData query_string;
	const char *param_text;

	if (!pltsql_explain_only)
		return PLTSQL_RC_OK;

	initStringInfo(&query_string);
	appendStringInfo(&query_string, "RAISERROR (");
	for (int i = 0; i < paramno; i++)
	{
		expr_temp = (PLtsql_expr *) list_nth(params, i);
		param_text = strip_select_from_expr(expr_temp);
		appendStringInfoString(&query_string, param_text);

		/* no comma on final item */
		if (i < paramno - 1)
			appendStringInfo(&query_string, ",");
	}
	appendStringInfo(&query_string, ")");
	append_explain_info(NULL, query_string.data);
	return PLTSQL_RC_OK;
}
static void
read_raiserror_params(PLtsql_execstate *estate, List *params, int paramno,
					  char **msg, int *msg_id, int *severity, int *state)
{
	PLtsql_expr *expr;
	Datum		val;
	bool		isnull = true;
	Oid			restype;
	int32		restypmod;

	Datum	   *args;
	Oid		   *argtypes;
	bool	   *argisnull;
	StringInfoData buf;
	MemoryContext oldcontext;
	char		numbuf[64];

	Assert(paramno <= 23);

	/*
	 * Everything built here only has to live until the caller has raised the
	 * message, which copies it.  Use the eval_mcontext so that it is released
	 * by the next exec_eval_cleanup(), even when ereport() does not return.
	 */

	/* msg_id or msg_str */
	expr = (PLtsql_expr *) list_nth(params, 0);
	val = exec_eval_expr(estate, expr, &isnull, &restype, &restypmod);
	if (isnull)
		ereport(ERROR, (errcode(ERRCODE_NULL_VALUE_NOT_ALLOWED),
						errmsg("msg_id/msg_str argument of RAISERROR is null")));

	/* Check if the input type is convertible to INT */
	if (TypeCategory(restype) == TYPCATEGORY_NUMERIC)
	{
		*msg_id = DatumGetInt32(exec_cast_value(estate, val, &isnull,
												restype, restypmod,
												INT4OID, -1));
		if (*msg_id < 50000)
			ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
							errmsg("msg_id argument of RAISERROR should be no less than 50000")));
		snprintf(numbuf, sizeof(numbuf), "No. %d in sys.messages", *msg_id);
		*msg = MemoryContextStrdup(get_eval_mcontext(estate), numbuf);
	}
	/* If not convertible to INT, try convert to string */
	else
	{
		*msg = convert_value_to_string(estate, val, restype);
		*msg_id = 50000;
	}

	/* severity */
	expr = (PLtsql_expr *) list_nth(params, 1);
	*severity = exec_eval_int(estate, expr, &isnull);
	if (isnull)
		ereport(ERROR, (errcode(ERRCODE_NULL_VALUE_NOT_ALLOWED),
						errmsg("severity argument of RAISERROR is null")));

	/* state */
	expr = (PLtsql_expr *) list_nth(params, 2);
	*state = exec_eval_int(estate, expr, &isnull);
	if (isnull)
		ereport(ERROR, (errcode(ERRCODE_NULL_VALUE_NOT_ALLOWED),
						errmsg("state argument of RAISERROR is null")));

	/* substitution arguments */
	args = (Datum *) eval_mcontext_alloc(estate, sizeof(Datum) * (paramno - 3));
	argtypes = (Oid *) eval_mcontext_alloc(estate, sizeof(Oid) * (paramno - 3));
	argisnull = (bool *) eval_mcontext_alloc(estate, sizeof(bool) * (paramno - 3));

	for (int i = 0; i < paramno - 3; i++)
	{
		expr = (PLtsql_expr *) list_nth(params, i + 3);
		val = exec_eval_expr(estate, expr, &isnull, &restype, &restypmod);
		args[i] = val;
		argtypes[i] = restype;
		argisnull[i] = isnull;
	}

	oldcontext = MemoryContextSwitchTo(get_eval_mcontext(estate));
	initStringInfo(&buf);
	prepare_format_string(&buf, *msg, paramno - 3, args, argtypes, argisnull);
	*msg = buf.data;
	MemoryContextSwitchTo(oldcontext);
}

static int
read_throw_params_explain(List *params)
{
	PLtsql_expr *expr_temp;
	StringInfoData query_text;
	const char *param_text;

	if (!pltsql_explain_only)
		return PLTSQL_RC_OK;

	initStringInfo(&query_text);
	appendStringInfo(&query_text, "THROW ");

	for (int i = 0; i < 3; ++i)
	{
		expr_temp = (PLtsql_expr *) list_nth(params, i);
		param_text = strip_select_from_expr(expr_temp);
		appendStringInfoString(&query_text, param_text);
		if (i < 2)
			appendStringInfoString(&query_text, ", ");
	}
	append_explain_info(NULL, query_text.data);
	return PLTSQL_RC_OK;
}

static void
read_throw_params(PLtsql_execstate *estate, List *params,
				  char **msg, int *err_no, int *state)
{
	PLtsql_expr *expr;
	Datum		val;
	bool		isnull = true;
	Oid			restype;
	int32		restypmod;

	/* error number */
	expr = (PLtsql_expr *) list_nth(params, 0);
	*err_no = exec_eval_int(estate, expr, &isnull);
	if (isnull)
		ereport(ERROR, (errcode(ERRCODE_NULL_VALUE_NOT_ALLOWED),
						errmsg("err_no argument of THROW is null")));
	if (*err_no < 50000)
		ereport(ERROR, (errcode(ERRCODE_INVALID_PARAMETER_VALUE),
						errmsg("err_no argument of THROW should be no less than 50000")));

	expr = (PLtsql_expr *) list_nth(params, 1);
	val = exec_eval_expr(estate, expr, &isnull, &restype, &restypmod);
	if (isnull)
		ereport(ERROR, (errcode(ERRCODE_NULL_VALUE_NOT_ALLOWED),
						errmsg("message argument of THROW is null")));
	*msg = convert_value_to_string(estate, val, restype);

	/* state */
	expr = (PLtsql_expr *) list_nth(params, 2);
	*state = exec_eval_int(estate, expr, &isnull);
	if (isnull)
		ereport(ERROR, (errcode(ERRCODE_NULL_VALUE_NOT_ALLOWED),
						errmsg("state argument of THROW is null")));
}

/*
 * Name of the procedure being executed, for ERROR_PROCEDURE().
 *
 * The pointer is handed from the statement that raises to
 * exec_state_call_stack, to the callers' stack entries, to cur_error of
 * whichever frame catches, to save_cur_error of nested TRY blocks and back
 * again on THROW.  No memory context or owner fits all of those: freeing a
 * copy when an inner TRY block ended left the outer CATCH block reading freed
 * memory, and not freeing it leaked one copy per error.  So each distinct name
 * is kept once for the session and never freed.
 */
static char *
get_proc_name(PLtsql_execstate *estate)
{
	static List *names = NIL;
	const char *name;
	char	   *result;
	ListCell   *lc;
	MemoryContext oldcontext;

	if (!estate || !estate->func || !estate->func->exec_codes ||
		!estate->func->exec_codes->proc_name)
		return NULL;
	name = estate->func->exec_codes->proc_name;

	foreach(lc, names)
	{
		if (strcmp((char *) lfirst(lc), name) == 0)
			return (char *) lfirst(lc);
	}

	oldcontext = MemoryContextSwitchTo(TopMemoryContext);
	result = pstrdup(name);
	names = lappend(names, result);
	MemoryContextSwitchTo(oldcontext);

	return result;
}

static bool
is_seterror_on(PLtsql_stmt *stmt)
{
	if (stmt->cmd_type != PLTSQL_STMT_RAISERROR)
		return false;
	if (!((PLtsql_stmt_raiserror *) stmt)->seterror)
		return false;
	return true;
}

/*
 * A cancel that no T-SQL statement has seen, for example one of a fetch from
 * a cursor of the API or of a bulk load: XACT_ABORT decides here whether the
 * open transaction goes, as handle_error() does for a statement.
 */
void
pltsql_cancel_outside_statement(void)
{
	if (!pltsql_cancel_decided && pltsql_xact_abort && IsTransactionBlockActive())
	{
		send_env_change_token_on_txn_abort();
		pltsql_rollback_txn();
	}
	pltsql_cancel_decided = false;
}

static
void
send_env_change_token_on_txn_abort(void)
{
	uint64_t	txnId = (uint64_t) MyProc->vxid.lxid;

	if (*pltsql_protocol_plugin_ptr && (*pltsql_protocol_plugin_ptr)->send_env_change_binary)
		((*pltsql_protocol_plugin_ptr)->send_env_change_binary) (ENVCHANGE_ROLLBACKTXN, NULL, 0, &txnId, sizeof(uint64_t));
}

/*
 * We will keep verifying the search path is correct
 * before executing any pltsql statement
 */
static void
set_search_path_for_pltsql_stmt(PLtsql_execstate *estate, PLtsql_stmt *stmt)
{
	char		*cur_dbname;
	char 		*new_search_path = NULL;
	char 		*pltsql_func_search_path = NULL;
	const char 	*current_db_search_path;

	Assert(stmt != NULL);

	if (!IS_TDS_CONN() || IsInParallelMode() || stmt->cmd_type == PLTSQL_STMT_USEDB)
		return;

	cur_dbname = get_cur_db_name();
	current_db_search_path = get_current_db_search_path();
	pltsql_func_search_path = estate->func->fn_search_path;

	if (stmt->cmd_type == PLTSQL_STMT_EXECSQL)
	{
		PLtsql_stmt_execsql *execsqlstmt = (PLtsql_stmt_execsql *)stmt;

		if (execsqlstmt->is_create_view && execsqlstmt->schema_name != NULL && strcmp(execsqlstmt->schema_name, "sys") != 0
			&& strcmp(execsqlstmt->schema_name, "pg_catalog") != 0)
		{
			char *physical_schema = get_physical_schema_name(cur_dbname, execsqlstmt->schema_name);
			char *dbo_schema = get_dbo_schema_name(cur_dbname);

			new_search_path = psprintf(PLTSQL_SEARCH_PATH_BUFFER, quote_identifier(physical_schema), quote_identifier(dbo_schema));

			pfree(physical_schema);
			pfree(dbo_schema);
		}
		else if (execsqlstmt->is_ddl)
		{
			new_search_path = pstrdup(current_db_search_path);
		}
	}
	else if (stmt->cmd_type == PLTSQL_STMT_EXEC)
	{
		PLtsql_stmt_exec *execstmt = (PLtsql_stmt_exec *)stmt;

		if (strncmp(execstmt->proc_name, "sp_", 3) == 0 &&
			(execstmt->schema_name == NULL || strcmp(execstmt->schema_name, "dbo") == 0))
		{
			/* handled in exec_stmt_exec() */
		}
		else if (execstmt->db_name != NULL && strcmp(execstmt->db_name, cur_dbname) != 0 &&
				execstmt->schema_name != NULL && strcmp(execstmt->schema_name, "sys") == 0)
		{
			/* handled in exec_stmt_exec() */
		}
		else
		{
			new_search_path = pstrdup(current_db_search_path);
		}
	}

	if (new_search_path == NULL)
	{
		if (pltsql_func_search_path)
			new_search_path = pstrdup(pltsql_func_search_path);
		else if (current_db_search_path)
			new_search_path = pstrdup(current_db_search_path);
	}

	PG_TRY();
	{
		pltsql_check_search_path = false;

		if (new_search_path && strcmp(new_search_path, namespace_search_path) != 0)
			SetConfigOption("search_path", new_search_path,
							PGC_SUSET, PGC_S_SESSION);
	}
	PG_FINALLY();
	{
		pltsql_check_search_path = true;
		pfree(cur_dbname);

		/*
		 * new_search_path is a copy made above, whether or not it differed
		 * from the current search_path.  It used to be freed only when
		 * SetConfigOption() ran, so the usual case (no change) leaked one
		 * copy per statement into the calling context, which is the
		 * function-lifetime SPI Proc context: a WHILE loop grew by ~200 bytes
		 * per iteration until the batch ended.
		 */
		if (new_search_path)
			pfree(new_search_path);
	}
	PG_END_TRY();
}
