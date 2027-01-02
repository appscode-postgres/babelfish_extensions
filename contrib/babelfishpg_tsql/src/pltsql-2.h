#ifndef PLTSQL_2_H
#define PLTSQL_2_H
#include "pg_config_manual.h"

/*
 * PRINT statement
 */
typedef struct
{
	PLtsql_stmt_type cmd_type;
	int			lineno;
	char	   *label;
	List	   *exprs;
} PLtsql_stmt_print;

/*
 * KILL statement
 */
typedef struct
{
	PLtsql_stmt_type cmd_type;
	int			lineno;
	char	   *label;
	int	    spid;
} PLtsql_stmt_kill;

/*
 * init statement
 */
typedef struct
{
	PLtsql_stmt_type cmd_type;
	int			lineno;
	char	   *label;
	List	   *inits;
} PLtsql_stmt_init;

/*
 * BEGIN TRY...END TRY  BEGIN CATCH...END CATCH block
 */
typedef struct PLtsql_stmt_try_catch
{
	PLtsql_stmt_type cmd_type;
	int			lineno;
	char	   *label;
	PLtsql_stmt *body;			/* List of statements */
	PLtsql_stmt *handler;
} PLtsql_stmt_try_catch;

/*
 * SELECT-SET statement (this represents a SELECT
 * statement that assignes variables to a set of
 * target variables, such as:
 *    SELECT @balance = cust_balance FROM customer ...
 */
typedef struct PLtsql_stmt_query_set
{
	PLtsql_stmt_type cmd_type;
	int			lineno;
	unsigned int stmtid;
	PLtsql_expr *sqlstmt;
	PLtsql_variable *target;	/* INTO target (record or row) */
} PLtsql_stmt_query_set;

typedef struct PLtsql_stmt_push_result
{
	PLtsql_stmt_type cmd_type;
	int			lineno;
	char	   *label;
	PLtsql_expr *query;
} PLtsql_stmt_push_result;

/*
 * EXEC statement
 */
typedef struct PLtsql_stmt_exec
{
	PLtsql_stmt_type cmd_type;
	int			lineno;
	PLtsql_expr *expr;
	bool		is_call;
	PLtsql_variable *target;
	int			return_code_dno;
	int			paramno;
	List	   *params;

	/* indicates whether we're executing a scalar UDF using EXEC keyword */
	bool		is_scalar_func;
	bool		is_cross_db;	/* cross database reference */
	char	   *db_name;
	char	   *proc_name;
	char	   *schema_name;
		
	bool		exec_with_recompile; /* forced recompile through EXECUTE */	

	/*
	 * EXEC @name: exec_sp_name_dno is the variable, else -1, and exec_sp the
	 * call to make if @name turns out to be sp_executesql.
	 */
	PLtsql_stmt *exec_sp;
	int			exec_sp_name_dno;
} PLtsql_stmt_exec;

typedef struct
{
	const char *name;
	PLtsql_expr *expr;
	char		mode;
	int			varno;			/* dno of the output variable */
} tsql_exec_param;

/*
 * T-SQL provides variadic system procedures which are used for RPC.
 * We cannot use "CREATE PROCEUDRE" to define those procedures since they can be variadic.
 * PLtsql_stmt_exec_sp is a general stmt wrapper to call those procedures.
 * TODO: integrate with other system procedures such as sp_executesql
 */
typedef enum PLtsql_exec_sp_type_code
{
	PLTSQL_EXEC_SP_CURSOR,
	PLTSQL_EXEC_SP_CURSOROPEN,
	PLTSQL_EXEC_SP_CURSORPREPARE,
	PLTSQL_EXEC_SP_CURSOREXECUTE,
	PLTSQL_EXEC_SP_CURSORPREPEXEC,
	PLTSQL_EXEC_SP_CURSORUNPREPARE,
	PLTSQL_EXEC_SP_CURSORFETCH,
	PLTSQL_EXEC_SP_CURSOROPTION,
	PLTSQL_EXEC_SP_CURSORCLOSE,
	PLTSQL_EXEC_SP_EXECUTESQL,
	PLTSQL_EXEC_SP_EXECUTE,
	PLTSQL_EXEC_SP_PREPEXEC
} PLtsql_sp_type_code;

typedef struct PLtsql_stmt_exec_sp
{
	PLtsql_stmt_type cmd_type;
	int			lineno;

	PLtsql_sp_type_code sp_type_code;
	char	   *db_name;		/* EXEC db..sp_executesql, or NULL */
	int			prepared_handleno;
	int			cursor_handleno;
	int			return_code_dno;

	PLtsql_expr *handle;

	PLtsql_expr *query;			/* stmt */
	int			paramno;
	PLtsql_expr *param_def;
	List	   *params;

	PLtsql_expr *opt1;
	PLtsql_expr *opt2;
	PLtsql_expr *opt3;
	List	   *stropt;
} PLtsql_stmt_exec_sp;

/*
 * DECLARE table variable statement
 */
typedef struct PLtsql_stmt_decl_table
{
	PLtsql_stmt_type cmd_type;
	int			lineno;
	int			dno;			/* dno of the table variable */
	/* One and only one of the remaining two fields should be used */
	char	   *tbltypname;		/* name of the table type */
	char	   *coldef;			/* column definition list */
} PLtsql_stmt_decl_table;

typedef struct PLtsql_stmt_exec_batch
{
	PLtsql_stmt_type cmd_type;
	int			lineno;
	PLtsql_expr *expr;
	char	   *as_user;		/* AS USER = 'name' */
	char	   *as_login;		/* AS LOGIN = 'name' */
	char	   *at_server;		/* AT name */
	bool		at_data_source; /* the name is that of a data source */
} PLtsql_stmt_exec_batch;

typedef struct PLtsql_stmt_raiserror
{
	PLtsql_stmt_type cmd_type;
	int			lineno;
	List	   *params;
	int			paramno;
	bool		log;
	bool		nowait;
	bool		seterror;
} PLtsql_stmt_raiserror;

typedef struct PLtsql_stmt_throw
{
	PLtsql_stmt_type cmd_type;
	int			lineno;
	List	   *params;
} PLtsql_stmt_throw;

/*
 * TSQL string format GUC
 */
#define TSQL_MAX_MESSAGE_LEN		2047

/*
 * TSQL extended cursor options
 * Note: low bits are already used for PG. (see CURSOR_OPT in parsenodes.h)
 */
#define TSQL_CURSOR_OPT_GLOBAL       (1<<16)
#define TSQL_CURSOR_OPT_LOCAL        (1<<17)
#define TSQL_CURSOR_OPT_FORWARD_ONLY (1<<18)
#define TSQL_CURSOR_OPT_SCROLL       (1<<19)
#define TSQL_CURSOR_OPT_STATIC       (1<<20)
#define TSQL_CURSOR_OPT_KEYSET       (1<<21)
#define TSQL_CURSOR_OPT_DYNAMIC      (1<<22)
#define TSQL_CURSOR_OPT_READ_ONLY    (1<<23)
#define TSQL_CURSOR_OPT_SCROLL_LOCKS (1<<24)
#define TSQL_CURSOR_OPT_OPTIMISTIC   (1<<25)
#define TSQL_CURSOR_OPT_TYPE_WARNING (1<<26)
#define TSQL_CURSOR_OPT_AUTO_CLOSE   (1<<27)	/* only used in API cursor */

/*
 * Speical flag to indicate the cursor is made anonymously via 'SET @cur = CURSOR FOR ...'.
 * babelfishpg_tsql executor internally creates constant cursor and it will be assigned to refcursor
 * but it should be invisible to user through sp_cursor_list.
 */
#define PGTSQL_CURSOR_ANONYMOUS      (1u<<31)

/*
 * DEALLOCATE curvar
 */
typedef struct PLtsql_stmt_deallocate
{
	PLtsql_stmt_type cmd_type;
	int			lineno;
	int			curvar;
	bool		global;			/* DEALLOCATE GLOBAL */
} PLtsql_stmt_deallocate;

/*
 * (re)DECLARE cur CURSOR ...
 */
typedef struct PLtsql_stmt_decl_cursor
{
	PLtsql_stmt_type cmd_type;
	int			lineno;
	int			curvar;
	PLtsql_expr *cursor_explicit_expr;
	int			cursor_options;
} PLtsql_stmt_decl_cursor;

extern bool is_cursor_datatype(Oid oid);

/* cursor.c */
extern void pltsql_declare_cursor(PLtsql_execstate *estate, PLtsql_var *var, PLtsql_expr *explicit_expr, int cursor_options);
extern void pltsql_set_cursor_variable(PLtsql_execstate *estate, PLtsql_var *var, PLtsql_var *source);
extern char *pltsql_find_cursor(PLtsql_execstate *estate, PLtsql_var *var, bool global, bool missing_ok);
extern Portal pltsql_open_cursor(PLtsql_execstate *estate, char *curname);
extern Portal pltsql_find_cursor_portal(const char *curname);
extern void pltsql_hold_cursors_after_error(void);
extern void pltsql_drop_failed_cursors(void);
extern void pltsql_deallocate_cursor(PLtsql_execstate *estate, PLtsql_var *var, bool global);
extern void pltsql_init_cursor_owner(PLtsql_execstate *estate);
extern void pltsql_cleanup_local_cursors(PLtsql_execstate *estate, bool failed);
extern void pltsql_cursors_at_transaction_end(void);
extern char *pltsql_demangle_curname(char *curname);

/* pl_exec.c, for cursor.c */
extern ParamListInfo pltsql_setup_param_list(PLtsql_execstate *estate, PLtsql_expr *expr);
extern void exec_prepare_plan(PLtsql_execstate *estate, PLtsql_expr *expr, int cursorOptions, bool keepplan);
extern void assign_simple_var(PLtsql_execstate *estate, PLtsql_var *var, Datum newvalue, bool isnull, bool freeable);

/*
 * GOTO statement
 */
typedef struct PLtsql_stmt_goto
{
	PLtsql_stmt_type cmd_type;
	int			lineno;
	char	   *label;
	PLtsql_expr *cond;			/* conditional GOTO */
	int32_t		target_pc;
	char	   *target_label;
} PLtsql_stmt_goto;

/*
 *  Label
 */
#define INTERNAL_LABEL_FORMAT "LABEL-0x%lX"
typedef struct PLtsql_stmt_label
{
	PLtsql_stmt_type cmd_type;
	int			lineno;
	char	   *label;
} PLtsql_stmt_label;

/*
 *   Use DB statement
 */
typedef struct PLtsql_stmt_usedb
{
	PLtsql_stmt_type cmd_type;
	int			lineno;
	char	   *db_name;
} PLtsql_stmt_usedb;

/*
 *   Save error handling context
 */
typedef struct PLtsql_stmt_save_ctx
{
	PLtsql_stmt_type cmd_type;
	int			lineno;
	int32_t		target_pc;
	char	   *target_label;
} PLtsql_stmt_save_ctx;

/*
 *   Delete exception handling context
 */
typedef struct PLtsql_stmt_restore_ctx_full
{
	PLtsql_stmt_type cmd_type;
	int			lineno;
} PLtsql_stmt_restore_ctx_full;

/*
 *  Post-exception handling block
 */
typedef struct PLtsql_stmt_restore_ctx_partial
{
	PLtsql_stmt_type cmd_type;
	int			lineno;
} PLtsql_stmt_restore_ctx_partial;

extern char *yytext;

/*
 * FIXME: implement pltsql_scanner_lineno() in a better way */
#define pltsql_scanner_lineno pltsql_latest_lineno

extern void pltsql_convert_ident(const char *s, char **output, int numidents);
extern PLtsql_expr *pltsql_read_expression(int until, const char *expected);
extern RangeVar *pltsqlMakeRangeVarFromName(const char *identifier_val);

#endif
