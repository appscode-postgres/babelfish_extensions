#include <memory>
#include <algorithm>
#include <set>
#include <functional>
#include <iostream>
#include <strstream>
#include <string>
#include <string_view>
#include <unordered_map>

#pragma GCC diagnostic ignored "-Wattributes"

#include "antlr4-runtime.h" // antlr4-cpp-runtime
#include "tree/ParseTreeWalker.h" // antlr4-cpp-runtime
#include "tree/ParseTreeProperty.h" // antlr4-cpp-runtime
#include "support/Utf8.h"

#include "../antlr/antlr4cpp_generated_src/TSqlLexer/TSqlLexer.h"
#include "../antlr/antlr4cpp_generated_src/TSqlParser/TSqlParser.h"
#include "../antlr/antlr4cpp_generated_src/TSqlParser/TSqlParserBaseListener.h"
#include "tsqlIface.hpp"

#define LOOP_JOIN_HINT 0
#define HASH_JOIN_HINT 1
#define MERGE_JOIN_HINT 2
#define LOOP_QUERY_HINT 3
#define HASH_QUERY_HINT 4
#define MERGE_QUERY_HINT 5
#define JOIN_HINTS_INFO_VECTOR_SIZE 6

#define RAISE_ERROR_PARAMS_LIMIT 20
#define PUBLIC_ROLE_NAME "public"


#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wregister"
extern "C" {
#if 0
#include "tsqlNodes.h"
#else
#include "table_hints.h"
#include "pltsql.h"
#include "pltsql-2.h"
#include "pl_explain.h"
#include "session.h"
#include "multidb.h"

#include "catalog/namespace.h"
#include "catalog/pg_proc.h"
#include "nodes/makefuncs.h"
#include "parser/parse_coerce.h"
#include "parser/scansup.h"
#include "utils/builtins.h"
#include "utils/lsyscache.h"

#include "guc.h"

#endif

#ifdef LOG // maybe already defined in elog.h, which is conflicted with grammar token LOG
#undef LOG
#endif
}
#pragma GCC diagnostic pop

using namespace std;
using namespace antlr4;
using namespace tree;

extern "C"
{
	ANTLR_result antlr_parser_cpp(const char *sourceText);

	void report_antlr_error(ANTLR_result result);

	extern PLtsql_type *parse_datatype(const char *string, int location);
	extern bool is_tsql_text_ntext_or_image_datatype(Oid oid);

	extern int CurrentLineNumber;

	extern int pltsql_curr_compile_body_position;
	extern int pltsql_curr_compile_body_lineno;

	extern bool pltsql_dump_antlr_query_graph;
	extern bool pltsql_enable_antlr_detailed_log;
	extern bool pltsql_enable_sll_parse_mode;

	extern bool pltsql_enable_tsql_information_schema;

	extern char *column_names_to_be_delimited[];
	extern char *pg_reserved_keywords_to_be_delimited[];

	extern size_t get_num_column_names_to_be_delimited();
	extern size_t get_num_pg_reserved_keywords_to_be_delimited();
	extern char * construct_unique_index_name(char *index_name, char *relation_name);
	extern bool enable_hint_mapping;
	extern bool check_fulltext_exist(const char *schema_name, const char *table_name, const List *column_name);

	extern int escape_hatch_showplan_all;

	/* To store the time spent in ANTLR parsing for the current batch */
	extern instr_time antlr_parse_time;

	extern bool is_classic_catalog(const char *name);

	/* exec_status.c */
	extern void bbf_stmt_positions_reset(void);
	extern void bbf_stmt_position_note(PLtsql_stmt *stmt, int start, int end, bool query, const char **names);
}

static void toDotRecursive(ParseTree *t, const std::vector<std::string> &ruleNames, const std::string &sourceText);
class tsqlBuilder;
class PLtsql_expr_query_mutator;
class tsqlSelectStatementMutator;

// helper template function to get certain token from given context.
// use template here because there is no mid-level base class for similar contexts.
template <class T>
using GetTokenFunc = std::function <antlr4::tree::TerminalNode * (T)>;
template <class T>
using GetCtxFunc = std::function <ParserRuleContext * (T)>;

void handleBatchLevelStatement(TSqlParser::Batch_level_statementContext *ctx, tsqlSelectStatementMutator *ssm, const char *originalQuery);
bool handleITVFBody(TSqlParser::Func_body_return_select_bodyContext *body);

PLtsql_stmt_block *makeEmptyBlockStmt(int lineno);

PLtsql_stmt *makeCfl(TSqlParser::Cfl_statementContext *ctx, tsqlBuilder &builder);
PLtsql_stmt *makeSQL(ParserRuleContext *ctx);
std::vector<PLtsql_stmt *> makeAnother(TSqlParser::Another_statementContext *ctx, tsqlBuilder &builder);
PLtsql_stmt *makeExecBodyBatch(TSqlParser::Execute_body_batchContext *ctx);
PLtsql_stmt *makeExecuteProcedure(ParserRuleContext *ctx, std::string call_type);
PLtsql_stmt *makeInsertBulkStatement(TSqlParser::Dml_statementContext *ctx);
PLtsql_stmt *makeDbccCheckidentStatement(TSqlParser::Dbcc_statementContext *ctx);
PLtsql_stmt *makeDbccOpentranStatement(TSqlParser::Dbcc_statementContext *ctx);
extern bool is_dbcc_sqlperf_logspace(TSqlParser::Dbcc_statementContext *ctx);
PLtsql_stmt *makeDbccLogspaceStatement(TSqlParser::Dbcc_statementContext *ctx);
PLtsql_stmt *makeSetExplainModeStatement(TSqlParser::Set_statementContext *ctx, bool is_explain_only);
PLtsql_expr *makeTsqlExpr(const std::string &fragment, bool addSelect);
PLtsql_expr *makeTsqlExpr(ParserRuleContext *ctx, bool addSelect);
PLtsql_stmt	*makeCreateFulltextIndexStmt(TSqlParser::Create_fulltext_indexContext *ctx);
PLtsql_stmt	*makeCreatePartitionFunction(TSqlParser::Create_partition_functionContext *ctx);
PLtsql_stmt	*makeDropPartitionFunction(TSqlParser::Drop_partition_functionContext *ctx);
PLtsql_stmt	*makeCreatePartitionScheme(TSqlParser::Create_partition_schemeContext *ctx);
PLtsql_stmt	*makeDropPartitionScheme(TSqlParser::Drop_partition_schemeContext *ctx);
PLtsql_stmt	*makeDropFulltextIndexStmt(TSqlParser::Drop_fulltext_indexContext *ctx);
PLtsql_stmt	*makeAlterIndexStmt(TSqlParser::Alter_indexContext *ctx);
extern bool is_emulated_columnstore_alter_index(TSqlParser::Alter_indexContext *ctx);
std::tuple<std::string, std::string, std::string> getDatabaseSchemaAndTableName(TSqlParser::Table_nameContext* tctx);
void * makeBlockStmt(ParserRuleContext *ctx, tsqlBuilder &builder);
void replaceTokenStringFromQuery(PLtsql_expr* expr, TerminalNode* tokenNode, const char* repl, ParserRuleContext *baseCtx);
void replaceCtxStringFromQuery(PLtsql_expr* expr, ParserRuleContext *ctx, const char *repl, ParserRuleContext *baseCtx);
void removeTokenStringFromQuery(PLtsql_expr* expr, TerminalNode* tokenNode, ParserRuleContext *baseCtx);
void removeCtxStringFromQuery(PLtsql_expr* expr, ParserRuleContext *ctx, ParserRuleContext *baseCtx);
static void merge_replace(size_t start, size_t stop, antlr4::Token *anyTok, const std::string &repl);
static void merge_insert_at(size_t pos, const std::string &text, ParserRuleContext *ctx);
void extractQueryHintsFromOptionClause(TSqlParser::Option_clauseContext *octx);
void extractTableHints(TSqlParser::With_table_hintsContext *tctx, std::string table_name);
std::string extractTableName(TSqlParser::Ddl_objectContext *ctx, TSqlParser::Table_source_itemContext *tctx);
std::string extractSchemaName(TSqlParser::Ddl_objectContext *ctx, TSqlParser::Table_source_itemContext *tctx);
void extractTableHint(TSqlParser::Table_hintContext *table_hint, std::string table_name);
void extractJoinHint(TSqlParser::Join_hintContext *join_hint, std::string table_name1, std::string table_names);
void extractJoinHintFromOption(TSqlParser::OptionContext *option);
std::string extractIndexValues(std::vector<TSqlParser::Index_valueContext *> index_valuesCtx, std::string table_name);

static void *makeBatch(TSqlParser::Tsql_fileContext *ctx, tsqlBuilder &builder);

static void process_execsql_destination(TSqlParser::Dml_statementContext *ctx, PLtsql_stmt_execsql *stmt);
static void process_execsql_cte_dml(ParserRuleContext *dml, PLtsql_stmt_execsql *stmt, ParserRuleContext *baseCtx);
static void process_execsql_merge(TSqlParser::Merge_statementContext *mctx, PLtsql_stmt_execsql *stmt, ParserRuleContext *baseCtx, bool nested = false);
/*
 * The CTE that the UPDATE, DELETE or MERGE being translated changes is one over
 * a table variable: a function may do that.
 */
static bool cte_target_is_tabvar = false;
static TSqlParser::Table_source_item_dmlContext *composable_dml_of_insert(TSqlParser::Insert_statementContext *ictx);
static TSqlParser::Insert_statementContext *composable_insert_of(TSqlParser::Table_sourcesContext *ts);
static void process_execsql_composable_dml(TSqlParser::Insert_statementContext *ictx, PLtsql_stmt_execsql *stmt, ParserRuleContext *baseCtx);
static void process_execsql_remove_unsupported_tokens(TSqlParser::Dml_statementContext *ctx, PLtsql_expr_query_mutator *exprMutator);
static bool post_process_create_table(TSqlParser::Create_tableContext *ctx, PLtsql_stmt_execsql *stmt, TSqlParser::Ddl_statementContext *baseCtx);
static bool post_process_alter_table(TSqlParser::Alter_tableContext *ctx, PLtsql_stmt_execsql *stmt, TSqlParser::Ddl_statementContext *baseCtx);
static bool post_process_create_index(TSqlParser::Create_indexContext *ctx, PLtsql_stmt_execsql *stmt, TSqlParser::Ddl_statementContext *baseCtx);
static bool post_process_create_database(TSqlParser::Create_databaseContext *ctx, PLtsql_stmt_execsql *stmt, TSqlParser::Ddl_statementContext *baseCtx);
static bool post_process_create_type(TSqlParser::Create_typeContext *ctx, PLtsql_stmt_execsql *stmt, TSqlParser::Ddl_statementContext *baseCtx);
static void post_process_table_source(TSqlParser::Table_source_itemContext *ctx, PLtsql_expr *expr, ParserRuleContext *baseCtx, List *column_name = NULL, bool is_freetext_predicate = false, bool keep_hints = true);

/* what the table is that a table hint is given for */
typedef enum
{
	HINTS_SOURCE,				/* a table that is read */
	HINTS_CHANGED,				/* the target of an UPDATE or DELETE */
	HINTS_INSERT,				/* the target of an INSERT */
	HINTS_MERGE					/* the target of a MERGE */
} HintsOf;
static bool hints_in_module_body = false;
static int table_hint_bits(TSqlParser::With_table_hintsContext *w, HintsOf of);
static void pass_table_hints(TSqlParser::With_table_hintsContext *w, int bits);
static void set_table_lock(ParserRuleContext *dml, PLtsql_stmt_execsql *stmt);
static std::vector<TSqlParser::With_table_hintsContext *> hints_of_item(TSqlParser::Table_source_itemContext *item);
static TSqlParser::Table_source_itemContext *target_item(TSqlParser::Ddl_objectContext *ddl, TSqlParser::Table_sourcesContext *from);
static bool merge_cte_is_target(TSqlParser::With_expressionContext *we, TSqlParser::Ddl_objectContext *ddl);
static std::string merge_id_text(TSqlParser::IdContext *id);
static std::string merge_lc(const std::string &s);
static std::string merge_render_sql(ParserRuleContext *c);
static void merge_replace(size_t start, size_t stop, antlr4::Token *anyTok, const std::string &repl);
static void post_process_declare_cursor_statement(PLtsql_stmt_decl_cursor *stmt, TSqlParser::Declare_cursorContext *ctx, tsqlBuilder &builder);
static void post_process_declare_table_statement(PLtsql_stmt_decl_table *stmt, TSqlParser::Table_type_definitionContext *ctx);
static bool check_freetext_predicate(TSqlParser::Search_conditionContext *ctx, List **column_name);
static PLtsql_var *lookup_cursor_variable(const char *varname);
static PLtsql_var *build_cursor_variable(const char *curname, int lineno);
static PLtsql_var *lookup_cursor_by_name(const std::string &name, int lineno);
static PLtsql_var *lookup_cursor(TSqlParser::Cursor_nameContext *ctx, int lineno, bool declare);
static int read_extended_cursor_option(TSqlParser::Declare_cursor_optionsContext *ctx, int current_cursor_option);
static PLtsql_stmt *makeDeclTableStmt(PLtsql_variable *var, PLtsql_type *type, int lineno);
static void *makeReturnQueryStmt(TSqlParser::Select_statement_standaloneContext *ctx, bool itvf);
static PLtsql_stmt *makeSpExecutesqlAlternative(TSqlParser::Execute_bodyContext *body, int lineno, int *name_dno, bool insert = false);
static PLtsql_stmt *makeExecBatch(TSqlParser::Execute_bodyContext *body, int lineno, ParseTree *fragment);
static PLtsql_stmt *makeSpStatement(const std::string& sp_name, TSqlParser::Execute_statement_argContext *sp_args, int lineno, int return_code_dno);
static void makeSpParams(TSqlParser::Execute_statement_argContext *ctx, std::vector<tsql_exec_param *> &params);
static tsql_exec_param *makeSpParam(TSqlParser::Execute_statement_arg_namedContext *ctx);
static tsql_exec_param *makeSpParam(TSqlParser::Execute_statement_arg_unnamedContext *ctx);
static int getVarno(tree::TerminalNode *localID);
static int check_assignable(tree::TerminalNode *localID);
static void check_dup_declare(const char *name);
static bool is_sp_proc(const std::string& func_proc_name);
static bool string_matches(const char *str, const char *pattern);
static void check_param_type(tsql_exec_param *param, bool is_output, Oid typoid, const char *param_str);
static PLtsql_expr *getNthParamExpr(std::vector<tsql_exec_param *> &params, size_t n);
static const char* rewrite_assign_operator(tree::TerminalNode *aop);
TSqlParser::Query_specificationContext *get_query_specification(TSqlParser::Select_statementContext *sctx);
static bool is_top_level_query_specification(TSqlParser::Query_specificationContext *ctx);
static bool is_quotation_needed_for_column_alias(TSqlParser::Column_aliasContext *ctx);
static bool is_compiling_create_function();
static void process_query_specification(TSqlParser::Query_specificationContext *qctx, PLtsql_expr_query_mutator *mutator, bool process_local_id_assignment);
static void process_select_statement(TSqlParser::Select_statementContext *selectCtx, PLtsql_expr_query_mutator *mutator);
static void process_select_statement_standalone(TSqlParser::Select_statement_standaloneContext *standaloneCtx, PLtsql_expr_query_mutator *mutator, tsqlBuilder &builder);
template <class T> static std::string rewrite_object_name_with_omitted_db_and_schema_name(T ctx, GetCtxFunc<T> getDatabase, GetCtxFunc<T> getSchema, GetCtxFunc<T> getObject);
template <class T> static std::string rewrite_information_schema_to_information_schema_tsql(T ctx, GetCtxFunc<T> getSchema);
template <class T> static std::string rewrite_column_name_with_omitted_schema_name(T ctx, GetCtxFunc<T> getSchema, GetCtxFunc<T> getTableName);
template <class T> static void rewrite_geospatial_query_helper(T ctx, TSqlParser::Method_callContext *method, size_t geospatial_start_index);
template <class T> static void rewrite_geospatial_col_ref_query_helper(T ctx, TSqlParser::Method_callContext *method, size_t geospatial_start_index);
template <class T> static void rewrite_geospatial_func_ref_no_arg_query_helper(T ctx, TSqlParser::Method_callContext *method, size_t geospatial_start_index);
template <class T> static void rewrite_dot_func_ref_args_query_helper(T ctx, TSqlParser::Method_callContext *method, size_t start_index, size_t arg_list_start_index, size_t arg_list_stop_index);
template <class T> static void rewrite_function_call_dot_func_ref_args(T ctx);
template <class T> static void rewrite_function_call_geospatial_func_ref_no_arg(T ctx);
static void handleGeospatialFunctionsInFunctionCall(TSqlParser::Function_callContext *ctx);
static void handleXMLFunctionsInFunctionCall(TSqlParser::Function_callContext *ctx);
static void handleClrUdtFuncCall(TSqlParser::Clr_udt_func_callContext *ctx);
static void handleFullColumnNameCtx(TSqlParser::Full_column_nameContext *ctx);
template <class T> static void handleLocalIdQuotingFuncRefNoArg(T ctx, size_t geospatial_start_index, int &offset1, std::string &expr, std::vector<size_t> keysToRemove);
static bool does_object_name_need_delimiter(TSqlParser::IdContext *id);
static std::string delimit_identifier(TSqlParser::IdContext *id);
static bool does_msg_exceeds_params_limit(const std::string& msg);
static std::string getIDName(TerminalNode *dq, TerminalNode *sb, TerminalNode *id);
static ANTLR_result antlr_parse_query(const char *sourceText, bool useSSLParsing);
std::string rewriteDoubleQuotedString(const std::string strDoubleQuoted);
std::string escapeDoubleQuotes(const std::string strWithDoubleQuote);
static bool in_execute_body_batch = false;	
static bool in_execute_body_batch_parameter = false;	
static const std::string fragment_SELECT_prefix = "SELECT "; // fragment prefix for expressions
static const std::string fragment_EXEC_prefix   = "EXEC ";   // fragment prefix for execute_body_batch
static PLtsql_stmt *makeChangeDbOwnerStatement(TSqlParser::Alter_authorizationContext *ctx);
static PLtsql_stmt *makeAlterDatabaseStatement(TSqlParser::Alter_databaseContext *ctx);
extern bool getDatabaseOption(TSqlParser::Database_optionspecContext *ctx, const char **key, int *value);
static void handleFloatWithoutExponent(TSqlParser::ConstantContext *ctx); 
static void handleTableConstraintWithoutComma(TSqlParser::Column_def_table_constraintsContext *ctx);
static void handleBitNotOperator(TSqlParser::Unary_op_exprContext *ctx);
static void handleBitOperators(TSqlParser::Plus_minus_bit_exprContext *ctx);
static void handleModuloOperator(TSqlParser::Mult_div_percent_exprContext *ctx);
static void handleAtAtVarInPredicate(TSqlParser::PredicateContext *ctx);
static void handleOrderByOffsetFetch(TSqlParser::Order_by_clauseContext *ctx);
static void rewrite_string_agg_query(TSqlParser::STRING_AGGContext *ctx);
static bool setSysSchema = false;
static void rewrite_function_trim_to_sys_trim(TSqlParser::TRIMContext *ctx);
static bool isAtAtUserVarName(const std::string name);
static bool isDelimitedAtAtUserVarName(const std::string name);
static void handleLocal_id(TSqlParser::Local_idContext *ctx, bool inSqlObject);
static std::string delimitIfAtAtUserVarName(const std::string name);	
static void CheckDeclareAtAtGlobalVarName(const std::string name, int lineNr);
static antlr4::tree::TerminalNode *getTokenFromFunctionOption(TSqlParser::Function_optionContext* o);

/*
 * Structure / Utility function for general purpose of query string modification
 *
 * The difficulty of query string modification is that, upper-level general grammar (i.e. dml_clause, ddl_clause, ...)
 * actually creates PLtsql_stmt but logic of query modification is available in low-level fine-grained grammar (i.e. full_object_name, select_list, ...)
 * We can't modify the query string in enter/exit function of low-level grammar because it may append query string in middle of query
 * so it may lead to inconsistency between query string and token index information obtained from ANTLR parser.
 * (i.e. if we rewrite "SELECT 'a'=1 from T" to "SELECT 1 as 'a' FROM T", T appears poisition 22 after rewriting but ANTLR token still keeps position 19)
 *
 * To resolve this issue, each low-level grammar just register rewritten-query-fragement to a map (rewritten_query_fragment)
 * and all the rewriting will be done by upper-level grammar rule at once by using PLtsql_expr_query_mutator
 *
 * Here is general code snippet (but different patterns in specific query statement like itvf, batch-level statement)
 *
 * void enterUpperLevelGrammar() { // DML, DDL, ...
 *   ...
 *   clear_rewritten_query_fragment(); // clean-up before collecting rewriting information
 * }
 *
 * void exitLowLevelGrammar() { // fine-grained grammar needs actual rewirting
 *   ...
 *   // register rewritten query
 *   rewritten_query_fragment.emplace(std::make_pair(original_string_position, std::make_pair(original_string, rewritten_string));
 * }
 *
 * void exitUpperLevelGrammar() {
 *   ...
 *   PLtsql_expr* expr = ...; acutal payload query string for PLtsql_stmt;
 *   PLtsql_expr_query_mutator mutator(expr, ctx);
 *
 *   add_rewritten_query_fragment_to_mutator(&mutator); // move information of rewritten_query_fragment to mutator.
 *
 *   mutator.run(); // expr->query will be rewitten here
 *   clear_rewritten_query_fragment();
 * }
 */

// general-purpose map to store query fragement which needs to be rewritten
// intentionally use std::map to access positions by sorted order.
// global object is enough because no nesting is expected.
static std::map<size_t, pair<std::string, std::string>> rewritten_query_fragment;

// Keeping positions of local_ids to quote them.
// local_id can be rewritten in different ways in some cases (itvf), don't use rewritten_query_fragment.
// TODO: incorporate local_id_positions with rewritten_query_fragment
static std::map<size_t, std::string> local_id_positions;
	
// For user-defined variables like @@var or @var# in the RETURN clause of an ITVF
static std::map<size_t, std::string> local_id_positions_atatuservar;

// should be called before visiting subclause to make PLtsql_stmt.
static void clear_rewritten_query_fragment();

// add information of rewritten_query_fragment information to mutator
static void add_rewritten_query_fragment_to_mutator(PLtsql_expr_query_mutator *mutator);

static std::unordered_map<std::string, std::string> alias_to_table_mapping;
static std::unordered_map<std::string, std::string> table_to_alias_mapping;
static std::vector<std::string> query_hints;
static std::vector<bool> join_hints_info(JOIN_HINTS_INFO_VECTOR_SIZE, false);
static bool isJoinHintInOptionClause = false;
static std::string table_names;
static int num_of_tables = 0;
static std::string leading_hint;

static void add_query_hints(PLtsql_expr_query_mutator *mutator, int contextOffset);
static void clear_query_hints();
static void clear_tables_info();

static std::string validate_and_stringify_hints();
static int find_hint_offset(const char * queryTxt);

static bool pltsql_parseonly = false;
bool has_identity_function = false;

static void
breakHere()
{

}

std::string
getFullText(ParserRuleContext *context, misc::Interval range)
{
	if (context == nullptr)
		return" ";

	return context->start->getInputStream()->getText(range);
}

std::string
getFullText(ParserRuleContext *context)
{
	if (context == nullptr)
		return "";
  
	if (context->start == nullptr || context->stop == nullptr || context->start->getStartIndex() < 0 || context->stop->getStopIndex() < 0)
		return context->getText();

	return getFullText(context, misc::Interval(context->start->getStartIndex(), context->stop->getStopIndex()));
}

template <class T>
std::string
getFullText(std::vector<T*> const &contexts)
{
	auto beg = contexts[0];
	auto end = contexts[contexts.size() - 1];

	misc::Interval textRange(beg->start->getStartIndex(), end->stop->getStopIndex());

	return getFullText(contexts[0], textRange);
}

std::string
getFullText(TerminalNode *node)
{
	return node->getText();
}

std::string
getFullText(Token* token)
{
	return token->getText();
}

std::string
stripQuoteFromId(TSqlParser::IdContext *ctx)
{
	if (ctx->DOUBLE_QUOTE_ID())
	{
		std::string val = getFullText(ctx->DOUBLE_QUOTE_ID());
		Assert(val.length() >= 2);
		return val.substr(1, val.length()-2);
	}
	else if (ctx->SQUARE_BRACKET_ID())
	{
		std::string val = getFullText(ctx->SQUARE_BRACKET_ID());
		Assert(val.length() >= 2);
		return val.substr(1, val.length()-2);
	}
	else
	{
		/*
		 * Bracketed names that equal a spatial property or a keyword ([M],
		 * [Z], [Lat], [Long], [PRIMARY]...) are lexed as tokens of their own,
		 * not as SQUARE_BRACKET_ID. Without this a column called [m] was
		 * looked up as "[m]" by INSERT BULK.
		 */
		std::string val = getFullText(ctx);
		if (val.length() >= 2 && val.front() == '[' && val.back() == ']')
			return val.substr(1, val.length()-2);
		return val;
	}
}

std::string
stripQuoteFromId(std::string s)
{
	if (!s.empty() && s.front() == '[')
	{
		Assert(s.back() == ']');
		return s.substr(1,s.length()-2);
	}
	else if (!s.empty() && s.front() == '"')
	{
		Assert(s.back() == '"');
		return s.substr(1,s.length()-2);
	}
	return s;
}

static int
get_curr_compile_body_lineno_adjustment()
{
	if (!pltsql_curr_compile || pltsql_curr_compile->fn_oid == InvalidOid) /* not in a func/proc body */
		return 0;
	if (pltsql_curr_compile_body_lineno == 0) /* not set */
		return 0;
	return pltsql_curr_compile_body_lineno - 1; /* minus 1 for correct adjustment */
}

int getLineNo(ParserRuleContext *ctx)
{
	if (!ctx)
		return 0;

	/*
	 * in T-SQL, line number is relative to batch start of CREATE FUNCTION/PROCEDURE/...
	 * if we're running in CREATE FUNCTION/PROCEDURE/..., add a offset lineno.
	 */
	int lineno_offset = get_curr_compile_body_lineno_adjustment();
	Token *startToken = ctx->getStart();
	if (!startToken)
		return 0;
	return startToken->getLine() + lineno_offset;
}

int getLineNo(TerminalNode* node)
{
	if (!node)
		return 0;

	/*
	 * in T-SQL, line number is relative to batch start of CREATE FUNCTION/PROCEDURE/...
	 * if we're running in CREATE FUNCTION/PROCEDURE/..., add a offset lineno.
	 */
	int lineno_offset = get_curr_compile_body_lineno_adjustment();
	Token *symbol = node->getSymbol();
	if (!symbol)
		return 0;
	return symbol->getLine() + lineno_offset;
}

static int
get_curr_compile_body_position_adjustment()
{
	if (!pltsql_curr_compile || pltsql_curr_compile->fn_oid == InvalidOid) /* not in a func/proc body */
		return 0;
	if (pltsql_curr_compile_body_position == 0) /* not set */
		return 0;
	return pltsql_curr_compile_body_position - 1; /* minus 1 for correct adjustment */
}

int getPosition(ParserRuleContext *ctx)
{
	if (!ctx)
		return 0;

	/* if we're running in CREATE FUNCTION/PROCEDURE/..., add a offset position. */
	int position_offset = get_curr_compile_body_position_adjustment();
	Token *startToken = ctx->getStart();
	if (!startToken)
		return 0;
	return startToken->getStartIndex() + position_offset;
}

int getPosition(TerminalNode* node)
{
	if (!node)
		return 0;

	/* if we're running in CREATE FUNCTION/PROCEDURE/..., add a offset position. */
	int position_offset = get_curr_compile_body_position_adjustment();
	Token *symbol = node->getSymbol();
	if (!symbol)
		return 0;
	return symbol->getStartIndex() + position_offset;
}

std::pair<int,int> getLineAndPos(ParserRuleContext *ctx)
{
	return std::make_pair(getLineNo(ctx), getPosition(ctx));
}

std::pair<int,int> getLineAndPos(TerminalNode *node)
{
	return std::make_pair(getLineNo(node), getPosition(node));
}

static ParseTreeProperty<PLtsql_stmt *> fragments;

// Keeps track of location of expressions being rewritten into a fragment 'SELECT <expr>'
static std::map<ParseTree *,  std::pair<int, std::pair<int, int>>> selectFragmentOffsets;
	
// Record the offsets for a 'SELECT <expr>' fragment
void
recordSelectFragmentOffsets(ParseTree *ctx, int ixStart, int ixEnd, int ixShift)
{
	Assert(ctx);	
	selectFragmentOffsets.emplace(std::make_pair(ctx, std::make_pair(ixStart, std::make_pair(ixEnd, ixShift))));		
}	

void 
recordSelectFragmentOffsets(ParseTree *ctx, ParserRuleContext *expr)
{
	Assert(ctx);
	Assert(expr);
	recordSelectFragmentOffsets(ctx, expr->getStart()->getStartIndex(), expr->getStop()->getStopIndex(), 0);		
}

static bool
containsRule(ParseTree *node, size_t rule)
{
	auto		ctx = dynamic_cast<ParserRuleContext *>(node);

	if (!ctx)
		return false;
	if (ctx->getRuleIndex() == rule)
		return true;
	for (ParseTree *child : ctx->children)
		if (containsRule(child, rule))
			return true;
	return false;
}

static bool
selectsInto(ParseTree *node)
{
	if (auto qs = dynamic_cast<TSqlParser::Query_specificationContext *>(node))
		return qs->into != nullptr;
	for (ParseTree *child : node->children)
		if (!dynamic_cast<TSqlParser::SubqueryContext *>(child) && selectsInto(child))
			return true;
	return false;
}

/* the last token, without the semicolon */
static Token *
lastToken(ParseTree *node)
{
	if (auto leaf = dynamic_cast<tree::TerminalNode *>(node))
		return leaf->getSymbol()->getType() == TSqlParser::SEMI ? nullptr : leaf->getSymbol();
	for (auto child = node->children.rbegin(); child != node->children.rend(); ++child)
		if (Token *token = lastToken(*child))
			return token;
	return nullptr;
}

/* the first tokens of the statement, in upper case */
static void
firstWords(ParseTree *node, std::vector<std::string> &words)
{
	if (words.size() >= 6)
		return;
	if (auto leaf = dynamic_cast<tree::TerminalNode *>(node))
	{
		std::string word = leaf->getText();

		for (char &c : word)
			c = pg_toupper((unsigned char) c);
		words.push_back(word == "PROC" ? "PROCEDURE" : word == "TRAN" ? "TRANSACTION" : word);
		return;
	}
	for (ParseTree *child : node->children)
		firstWords(child, words);
}

/*
 * Note where the statement stands in the source, and the name that SQL Server
 * has for it in sys.dm_exec_requests.
 */
static void
noteStatementPosition(ParseTree *node, PLtsql_stmt *fragment)
{
	auto		ctx = dynamic_cast<ParserRuleContext *>(node);
	std::string command;
	std::vector<std::string> words;
	std::vector<std::string> names;
	std::vector<const char *> pointers;
	bool		query = false;
	size_t		start;
	size_t		stop;

	if (!ctx || !ctx->getStart() || !lastToken(ctx))
		return;
	start = ctx->getStart()->getStartIndex();
	stop = lastToken(ctx)->getStopIndex();

	/* of these only the condition runs as the statement */
	auto		inner = ctx;

	for (;;)
	{
		if (auto stmt = dynamic_cast<TSqlParser::If_statementContext *>(inner))
		{
			stop = lastToken(stmt->search_condition())->getStopIndex();
			query = containsRule(stmt->search_condition(), TSqlParser::RuleSubquery);
			command = "CONDITIONAL";
		}
		else if (auto stmt = dynamic_cast<TSqlParser::While_statementContext *>(inner))
		{
			stop = lastToken(stmt->search_condition())->getStopIndex();
			query = containsRule(stmt->search_condition(), TSqlParser::RuleSubquery);
			command = "CONDITIONAL";
		}
		else if (dynamic_cast<TSqlParser::Select_statement_standaloneContext *>(inner))
			command = selectsInto(inner) ? "SELECT INTO" : "SELECT";
		else if (dynamic_cast<TSqlParser::Insert_statementContext *>(inner))
			command = "INSERT";
		else if (dynamic_cast<TSqlParser::Update_statementContext *>(inner))
			command = "UPDATE";
		else if (dynamic_cast<TSqlParser::Delete_statementContext *>(inner))
			command = "DELETE";
		else if (dynamic_cast<TSqlParser::Merge_statementContext *>(inner))
			command = "MERGE";
		else if (dynamic_cast<TSqlParser::Execute_statementContext *>(inner) ||
				 dynamic_cast<TSqlParser::Execute_body_batchContext *>(inner))
			command = "EXECUTE";
		else if (dynamic_cast<TSqlParser::Set_statementContext *>(inner) ||
				 dynamic_cast<TSqlParser::Declare_statementContext *>(inner) ||
				 dynamic_cast<TSqlParser::Return_statementContext *>(inner))
			command = containsRule(inner, TSqlParser::RuleSubquery) ? "SELECT" : "";
		else if (inner->children.size() >= 1 && dynamic_cast<ParserRuleContext *>(inner->children[0]) &&
				 (inner->children.size() == 1 ||
				  (inner->children.size() == 2 && dynamic_cast<tree::TerminalNode *>(inner->children[1]))))
		{
			inner = dynamic_cast<ParserRuleContext *>(inner->children[0]);
			continue;
		}
		break;
	}

	if (!command.empty())
		names.push_back(command);
	else
	{
		firstWords(ctx, words);
		if (words.empty())
			return;
		if (words[0] == "COMMIT" || words[0] == "ROLLBACK" || words[0] == "SAVE" ||
			(words[0] == "BEGIN" && words.size() > 1 && words[1] == "DISTRIBUTED"))
			names.push_back(words[0] + " TRANSACTION");
		if (words[0] == "OPEN" || words[0] == "FETCH" || words[0] == "CLOSE")
			names.push_back(words[0] + " CURSOR");
		/* CREATE OR ALTER PROCEDURE, CREATE UNIQUE INDEX, DECLARE c CURSOR */
		for (size_t i = 1; i < words.size(); i++)
			names.push_back(words[0] + " " + words[i]);
		names.push_back(words[0]);
	}
	for (const std::string &name : names)
		pointers.push_back(name.c_str());
	pointers.push_back(nullptr);

	/* two bytes for each character, as SUBSTRING counts them: see exec_status.c */
	bbf_stmt_position_note(fragment, (int) start * 2, (int) stop * 2, query, pointers.data());
}

void
attachPLtsql_fragment(ParseTree *node, PLtsql_stmt *fragment)
{
	if (fragment)
	{
		noteStatementPosition(node, fragment);
		if (pltsql_enable_antlr_detailed_log)
		{
			const char *tsqlDesc = pltsql_stmt_typename(fragment);
			std::cout << "    attachPLtsql_fragment(" << (void *) node << ", " << fragment << "[" << tsqlDesc << "])" << std::endl;
		}
		fragments.put(node, fragment);
	}
	else
	{
		if (pltsql_enable_antlr_detailed_log)
			std::cout << "    attachPLtsql_fragment(" << (void *) node << ", " << fragment << "<NULL>)" << std::endl;
	}
}

PLtsql_stmt *
getPLtsql_fragment(ParseTree *node)
{
	if (pltsql_enable_antlr_detailed_log)
		std::cout << "getPLtsql_fragment(" << (void *) node << ") returns " << fragments.get(node) << std::endl;
	return fragments.get(node);
}

static List *rootInitializers = NIL;

FormattedMessage
format_errmsg(const char *fmt, const char *arg0)
{
	FormattedMessage fm;
	fm.fmt = fmt;

	MemoryContext oldContext = MemoryContextSwitchTo(CurTransactionContext);
	fm.args.push_back(pstrdup(arg0));
	MemoryContextSwitchTo(oldContext);

	return fm;
}

FormattedMessage
format_errmsg(const char *fmt, int64_t arg0)
{
	FormattedMessage fm;
	fm.fmt = fmt;
	fm.args.push_back(reinterpret_cast<void*>(arg0));
	return fm;
}

template <typename... Types>
FormattedMessage
format_errmsg(const char *fmt, const char *arg1, Types... args)
{
	FormattedMessage fm = format_errmsg(fmt, args...);
	fm.args.insert(fm.args.begin(), pstrdup(arg1)); // push_front
	return fm;
}

template <typename... Types>
FormattedMessage
format_errmsg(const char *fmt, int64_t arg1, Types... args)
{
	FormattedMessage fm = format_errmsg(fmt, args...);
	fm.args.insert(fm.args.begin(), reinterpret_cast<void*>(arg1)); // push_front
	return fm;
}

// currently, format_errmsg with more than 1 args is not used in this file but tsqlUnsupportedHandler uses it.
// use explicit instantiation here to make compiler forcefully create that template functions.
template
FormattedMessage
format_errmsg(const char *fmt, const char *arg1, const char *arg2);

inline std::u32string utf8_to_utf32(const char* s)
{
	return antlrcpp::Utf8::lenientDecode(std::string_view(s, strlen(s)));
}

class MyInputStream : public ANTLRInputStream
{
public:
    MyInputStream(const char *src)
	: ANTLRInputStream((string)src)
    {

    }
    
		void setText(size_t pos, const char *newText)
		{
			std::u32string	newText32 = utf8_to_utf32(newText);

			_data.replace(pos, newText32.size(), newText32);
		}
};

class PLtsql_expr_query_mutator
{
public:
	PLtsql_expr_query_mutator(PLtsql_expr *expr, ParserRuleContext* baseCtx);

	void add(int antlr_pos, std::string orig_text, std::string repl_text);
	void markSelectFragment(ParserRuleContext *ctx);

	void run();

	PLtsql_expr *expr;
	ParserRuleContext* ctx;

public:
	/* Apply the rewrites before antlr_pos to the text up to there, plus tail. */
	PLtsql_expr *rewrittenHead(size_t antlr_pos, const char *tail);

protected:
	// intentionally use std::map to iterate it via sorted order.
	std::map<int, std::pair<std::string, std::string>> m; // pos -> (orig_text, repl_text)
		
	int base_idx;		
		
	// Indicate the fragment being processed is an expression that was prefixed with 'SELECT ', 
	// so that offsets can be adjusted when doing the rewriting
	bool isSelectFragment = false;
	int idxStart = 0;
	int idxEnd = 0;
	int idxStartShift = 0;
};

PLtsql_expr_query_mutator::PLtsql_expr_query_mutator(PLtsql_expr *e, ParserRuleContext* baseCtx)
	: expr(e)
	, ctx(baseCtx)
	, base_idx(-1)
{
	if (!e)
		throw PGErrorWrapperException(ERROR, ERRCODE_INTERNAL_ERROR, "can't mutate an internal query. NULL expression", getLineAndPos(baseCtx));

	size_t base_index = baseCtx->getStart()->getStartIndex();
			
	if (base_index == INVALID_INDEX)
		throw PGErrorWrapperException(ERROR, ERRCODE_INTERNAL_ERROR, "can't mutate an internal query. base index is invalid", getLineAndPos(baseCtx));
	base_idx = base_index;
	isSelectFragment = false;
}

void PLtsql_expr_query_mutator::markSelectFragment(ParserRuleContext *ctx)	
{
	Assert(ctx);
	Assert(selectFragmentOffsets.count(ctx) > 0);

	auto p = selectFragmentOffsets.at(ctx);
	
	isSelectFragment = true;
	idxStart = p.first;
	idxEnd = p.second.first;
	idxStartShift = p.second.second;
}

void PLtsql_expr_query_mutator::add(int antlr_pos, std::string orig_text, std::string repl_text)
{
	int offset = antlr_pos - base_idx;
	
	if (isSelectFragment) 
	{
		// For SELECT fragments, only apply the item when antlr_pos is between idxStart and idxEnd:
		// when there are multiple expressions per statement (only for DECLARE), the rewrites must be 
		// applied to the correct expression
		if ((antlr_pos < idxStart) || (antlr_pos > idxEnd)) 
		{
			return;
		}

		// Adjust offset to reflect the fact that the expression in the fragment is now prefixed with only 'SELECT '
		offset = antlr_pos - idxStart;
			
		// Adjust offset once more if the expression was shifted left (for a compound SET @v operator)
		if (idxStartShift > 0) 
		{
			offset = offset + idxStartShift;
		}					
	}	
						
	if (!orig_text.empty() && (orig_text.front() == '"') && (orig_text.back() == '"') && !repl_text.empty() && (repl_text.front() == '\'') && (repl_text.back() == '\'')) 
	{
		// Do not validate the positions of strings as these are not replaced by their positions
	}
	else {
		/* validation check */
		if (offset < 0)
			throw PGErrorWrapperException(ERROR, ERRCODE_INTERNAL_ERROR, "can't mutate an internal query. offset value is negative", 0, 0);
		if (offset > (int)strlen(expr->query))
			throw PGErrorWrapperException(ERROR, ERRCODE_INTERNAL_ERROR, "can't mutate an internal query. offset value is too large", 0, 0);
	}

	/*
	 * Two insertions at one place both happen, in the order they came in: the
	 * closing quote of an alias and what a rewrite puts after the select list
	 * (the ctid column of a CTE that ends in "rn" without AS) must not drop one another.
	 * The same text again is the same rewrite, done for the statement and for its part
	 * (NULLS NOT DISTINCT of a UNIQUE constraint in the table of a function).
	 */
	auto		have = m.find(offset);

	if (have != m.end() && have->second.first.empty() && orig_text.empty())
	{
		if (have->second.second != repl_text)
			have->second.second += repl_text;
		return;
	}
	m.emplace(std::make_pair(offset, std::make_pair(orig_text, repl_text)));
}

PLtsql_expr *PLtsql_expr_query_mutator::rewrittenHead(size_t antlr_pos, const char *tail)
{
	int			cut = (int) antlr_pos - base_idx;
	std::u32string head = utf8_to_utf32(expr->query).substr(0, cut);
	std::string text = antlrcpp::Utf8::lenientEncode(std::u32string_view(head)) + tail;
	PLtsql_expr *result = makeTsqlExpr(text, false);
	PLtsql_expr_query_mutator head_mutator(result, ctx);

	for (const auto &entry : m)
	{
		if (entry.first < cut)
			head_mutator.m.insert(entry);
	}
	head_mutator.run();

	return result;
}

void PLtsql_expr_query_mutator::run()
{
	/*
	 * ANTLR parser converts all input to std::u32string (utf-32 string) internally and runs the lexer/parser on that.
	 * This indicates that Token position is based on character position not a byte offset.
	 * To rewrite query based on token position, we have to convert a query string to std::u32string first
	 * so that offset should indicate a correct position to be replaced.
	 */
	if (m.size() == 0) return;  // nothing to do
		
	std::u32string query = utf8_to_utf32(expr->query);
	std::u32string rewritten_query;
			
	size_t cursor = 0; // cursor to expr->query where next copy should start
	for (const auto &entry : m)
	{		
		size_t offset = entry.first;
		const std::u32string& orig_text = utf8_to_utf32(entry.second.first.c_str());
		const std::u32string& repl_text = utf8_to_utf32(entry.second.second.c_str());
		if (isSelectFragment) offset += fragment_SELECT_prefix.length(); // because this is an expression prefixed with 'SELECT '
					
		if (orig_text.length() == 0 || orig_text.c_str(), query.substr(offset, orig_text.length()) == orig_text) // local_id maybe already deleted in some cases such as select-assignment. check here if it still exists)
		{
			/* detect multiple mutations on the same position */
			if (offset < cursor)
			{
				throw PGErrorWrapperException(ERROR, ERRCODE_INTERNAL_ERROR, 
					"Can't mutate an internal query: detected multiple mutations on the same position", 0, 0);
			}
			if (offset - cursor > 0) // if offset==cursor, no need to copy
				rewritten_query += query.substr(cursor, offset - cursor); // copy substring of expr->query. ranged [cursor, offset)
			rewritten_query += repl_text;
			cursor = offset + orig_text.length();
		}
	}
	if (cursor < strlen(expr->query))
		rewritten_query += query.substr(cursor); // copy remaining expr->query
		
	// update query string
	std::string new_query = antlrcpp::Utf8::lenientEncode(std::u32string_view(rewritten_query));
	expr->query = pstrdup(new_query.c_str());
}

static void
clear_rewritten_query_fragment()
{
	rewritten_query_fragment.clear();
	local_id_positions.clear();
}

static void
add_rewritten_query_fragment_to_mutator(PLtsql_expr_query_mutator *mutator)
{
	Assert(mutator);
	for (auto &entry : rewritten_query_fragment)
		mutator->add(entry.first, entry.second.first, entry.second.second);
}

static void
add_query_hints(PLtsql_expr_query_mutator *mutator, int contextOffset)
{
	std::string hint = validate_and_stringify_hints();
	int baseOffset = mutator->ctx->start->getStartIndex();
	int queryOffset = contextOffset - baseOffset;
	int initialTokenOffset = find_hint_offset(&mutator->expr->query[queryOffset]);
	mutator->add(contextOffset + initialTokenOffset, "", hint);
}

static std::string
validate_and_stringify_hints()
{
	ParserRuleContext* ctx = nullptr;
	// If a query has both join hint and query hint which is a join hint, it should have all the join hints as the query hints as well
	if (isJoinHintInOptionClause && ((join_hints_info[LOOP_JOIN_HINT] && !join_hints_info[LOOP_QUERY_HINT]) || (join_hints_info[HASH_JOIN_HINT] && !join_hints_info[HASH_QUERY_HINT]) || (join_hints_info[MERGE_JOIN_HINT] && !join_hints_info[MERGE_QUERY_HINT])))
	{
		clear_query_hints();
		clear_tables_info();
		throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "Conflicting JOIN optimizer hints specified", getLineAndPos(ctx));
	}
	std::string hint =  "/*+ ";
	for (auto q_hint: query_hints)
	{
		hint += q_hint;
		hint += " ";
	}
	if (!leading_hint.empty())
		hint += leading_hint;
	hint += "*/";
	transform(hint.begin(), hint.end(), hint.begin(), ::tolower);

	return hint;
}

static int
find_hint_offset(const char *query)
{
	std::string queryString(query);
	size_t spaceIdx = queryString.find_first_of(" \t\n\v\f\r");
	size_t commentStartIdx = queryString.find("/*");

	//if there is no space and no comment default to beginning of statement
	if (commentStartIdx == std::string::npos && spaceIdx == std::string::npos)
		return 0;

	//if no comment return spaceIdx
	if (commentStartIdx == std::string::npos && spaceIdx < INT_MAX)
		return static_cast<int>(spaceIdx);

	//if no space return comment
	if (spaceIdx == std::string::npos && commentStartIdx < INT_MAX)
		return static_cast<int>(commentStartIdx);

	//if both comments and space return the index of the smaller.
	if (commentStartIdx != std::string::npos && spaceIdx != std::string::npos) {
		size_t smallest = min(spaceIdx, commentStartIdx);
		if (smallest < INT_MAX)
			return static_cast<int>(smallest);
	}
	return 0;
}

static void
clear_query_hints()
{
	query_hints.clear();
	leading_hint.clear();
	for (size_t i=0; i<JOIN_HINTS_INFO_VECTOR_SIZE; i++)
		join_hints_info[i] = false;
	isJoinHintInOptionClause = false;
}

static void
clear_tables_info()
{
	table_names.clear();
	alias_to_table_mapping.clear();
	table_to_alias_mapping.clear();
	num_of_tables = 0;
}

/*
 * NOTE: Currently there exist several similar mutator for historical reasons.
 * tsqlMutator is the first invented one, which modifies input stream directly.
 * However it has a limiation that rewritten fragment string should be shorter than
 * original string.
 * tsqlBuilder's main role is to create PLtsql_stmt_*. But, many query rewriting
 * logic was also added here because it already had a listner implementation.
 * To overcomse the limitation of tsqlBuilder, query fragment rewriting was invented
 * (please see the comment on rewritten_query_fragment).
 * tsqlSelectMuator was introduced to cover corner cases such as CREATE-VIEW and DECLARE-CURSOR
 * which need to deal with inner SELECT statement.
 * tsqlCommonMutator was added to cover a rewriting logic which needs to be applied in
 * batch-level statement and normal statement.
 *
 * TODO:
 * The plan is to incorporate all rewriting logics to tsqlCommonMutator. Other
 * mutators will be deprecated and existing query rewriting logics in tsqlBuilder
 * will be also moved. tsqlBuilder will focus on create Pltsql_stmt_* only.
 */

////////////////////////////////////////////////////////////////////////////////
// tsql Common Mutator
////////////////////////////////////////////////////////////////////////////////
class tsqlCommonMutator : public TSqlParserBaseListener
{
	/* see comment above. */
public:
	explicit tsqlCommonMutator() = default;
	bool in_create_or_alter_function = false;
	bool in_create_or_alter_procedure = false;
	bool in_create_or_alter_trigger = false;

	void enterCreate_or_alter_function(TSqlParser::Create_or_alter_functionContext *ctx) override {
		in_create_or_alter_function = true;
	}

	void exitCreate_or_alter_function(TSqlParser::Create_or_alter_functionContext *ctx) override {
		in_create_or_alter_function = false;
	}

	void enterCreate_or_alter_procedure(TSqlParser::Create_or_alter_procedureContext *ctx) override {
		in_create_or_alter_procedure = true;
	}

	void exitCreate_or_alter_procedure(TSqlParser::Create_or_alter_procedureContext *ctx) override {
		in_create_or_alter_procedure = false;
	}

	void enterCreate_or_alter_trigger(TSqlParser::Create_or_alter_triggerContext *ctx) override {
		in_create_or_alter_trigger = true;
	}

	void exitCreate_or_alter_trigger(TSqlParser::Create_or_alter_triggerContext *ctx) override {
		in_create_or_alter_trigger = false;
	}

	void enterTransaction_statement(TSqlParser::Transaction_statementContext *ctx) override {
		if (in_create_or_alter_function && ctx->COMMIT()){
			throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "Invalid use of a side-effecting operator 'COMMIT TRANSACTION' within a function.", 0, 0);
		}
		if (in_create_or_alter_function && ctx->ROLLBACK()){
			throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "Invalid use of a side-effecting operator 'ROLLBACK TRANSACTION' within a function.", 0, 0);
		}
		if (in_create_or_alter_function && ctx->SAVE()){
			throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "Invalid use of a side-effecting operator 'SAVEPOINT' within a function.", 0, 0);
		}
	}

	void enterPrint_statement(TSqlParser::Print_statementContext *ctx) override { 
		if (in_create_or_alter_function && ctx->PRINT()){
			throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "Invalid use of a side-effecting operator 'PRINT' within a function.", 0, 0);
		}
	}
	void enterRaiseerror_statement(TSqlParser::Raiseerror_statementContext * ctx) override { 
		if (in_create_or_alter_function && ctx->RAISERROR()){
			throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "Invalid use of a side-effecting operator 'RAISERROR' within a function.", 0, 0);
		}
	}

	void enterExecute_statement(TSqlParser::Execute_statementContext *ctx) override {
		if (in_create_or_alter_function && (ctx->EXEC() || ctx->EXECUTE())){
			TSqlParser::Execute_bodyContext *body = ctx->execute_body();
			if (body->LR_BRACKET())
			{
				std::vector<TSqlParser::Execute_var_stringContext *> exec_strings = body->execute_var_string();
				if (!exec_strings.empty())
				{
					throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "Invalid use of a side-effecting operator 'EXECUTE STRING' within a function.", 0, 0);
				}
				
			}
		}
	}

	void enterWaitfor_statement(TSqlParser::Waitfor_statementContext *ctx) override {
		if (in_create_or_alter_function && ctx->WAITFOR()){
			throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "Invalid use of a side-effecting operator 'WAITFOR' within a function.", 0, 0);
		}
	 }
	 
	void enterWaitfor_receive_statement(TSqlParser::Waitfor_receive_statementContext * ctx) override { 
		if (in_create_or_alter_function && ctx->WAITFOR()){
			throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "Invalid use of a side-effecting operator 'WAITFOR' within a function.", 0, 0);
		}
	}

	void enterKill_statement(TSqlParser::Kill_statementContext *ctx) override {
		if (in_create_or_alter_function){
			throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "Invalid use of a side-effecting operator 'KILL' within a function.", 0, 0);
		}
	}

	void enterCreate_partition_function(TSqlParser::Create_partition_functionContext *ctx) override {
		if (in_create_or_alter_function){
			throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "Invalid use of a side-effecting operator 'CREATE PARTITION FUNCTION' within a function.", 0, 0);
		}
	}

	void enterDrop_partition_function(TSqlParser::Drop_partition_functionContext *ctx) override {
		if (in_create_or_alter_function){
			throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "Invalid use of a side-effecting operator 'DROP PARTITION FUNCTION' within a function.", 0, 0);
		}
	}

	void enterCreate_partition_scheme(TSqlParser::Create_partition_schemeContext *ctx) override {
		if (in_create_or_alter_function){
			throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "Invalid use of a side-effecting operator 'CREATE PARTITION SCHEME' within a function.", 0, 0);
		}
	}

	void enterDrop_partition_scheme(TSqlParser::Drop_partition_schemeContext *ctx) override {
		if (in_create_or_alter_function){
			throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "Invalid use of a side-effecting operator 'DROP PARTITION SCHEME' within a function.", 0, 0);
		}
	}

	/* Column Name */
	void exitSimple_column_name(TSqlParser::Simple_column_nameContext *ctx) override
	{
		if (does_object_name_need_delimiter(ctx->id()))
			rewritten_query_fragment.emplace(std::make_pair(ctx->id()->start->getStartIndex(), std::make_pair(::getFullText(ctx->id()), delimit_identifier(ctx->id()))));
	}

	void exitInsert_column_id(TSqlParser::Insert_column_idContext *ctx) override
	{
		// qualifier and DOT is totally ignored
		for (auto dot : ctx->DOT())
			rewritten_query_fragment.emplace(std::make_pair(dot->getSymbol()->getStartIndex(), std::make_pair(::getFullText(dot), ""))); // remove dot
		for (auto ign : ctx->ignore)
			rewritten_query_fragment.emplace(std::make_pair(ign->start->getStartIndex(), std::make_pair(::getFullText(ign), ""))); // remove ignore

		// qualified identifier doesn't need delimiter
		if (ctx->DOT().empty() && does_object_name_need_delimiter(ctx->id().back()))
			rewritten_query_fragment.emplace(std::make_pair(ctx->id().back()->start->getStartIndex(), std::make_pair(::getFullText(ctx->id().back()), delimit_identifier(ctx->id().back()))));
	}

	void exitFunction_call(TSqlParser::Function_callContext *ctx) override
	{
		handleGeospatialFunctionsInFunctionCall(ctx);
		handleXMLFunctionsInFunctionCall(ctx);

		if (ctx->func_proc_name_server_database_schema())
		{
			auto fpnsds = ctx->func_proc_name_server_database_schema();

			if (fpnsds->DOT().empty() && fpnsds->id().back()->keyword()) /* built-in functions */
			{
				auto id = fpnsds->id().back();

				if (id->keyword()->NULLIF()) /* NULLIF */
				{
					if (ctx->function_arg_list() && !ctx->function_arg_list()->expression().empty())
					{
						auto first_arg = ctx->function_arg_list()->expression().front();
						if (dynamic_cast<TSqlParser::Constant_exprContext*>(first_arg) && static_cast<TSqlParser::Constant_exprContext*>(first_arg)->constant()->NULL_P())
							throw PGErrorWrapperException(ERROR, ERRCODE_INVALID_PARAMETER_VALUE, "The first argument to NULLIF cannot be a constant NULL.", getLineAndPos(first_arg));
					}
				}
				if (id->keyword()->CHECKSUM())
				{
					if (ctx->function_arg_list() && !ctx->function_arg_list()->expression().empty())
					{
						for (auto arg: ctx->function_arg_list()->expression())
						{
							if (dynamic_cast<TSqlParser::Constant_exprContext*>(arg) && static_cast<TSqlParser:: Constant_exprContext*>(arg)->constant()->NULL_P())
								throw PGErrorWrapperException(ERROR, ERRCODE_INVALID_PARAMETER_VALUE, "Argument NULL is invalid for CHECKSUM().", getLineAndPos(arg));
						}
					}
				}
				if (id->keyword()->TRIM())
				{
					size_t startPosition = id->keyword()->start->getStartIndex();
					rewritten_query_fragment.emplace(std::make_pair(startPosition, std::make_pair("", "sys.")));
				}
			}

			if (ctx->func_proc_name_server_database_schema()->procedure)
			{
				std::string proc_name = stripQuoteFromId(ctx->func_proc_name_server_database_schema()->procedure);
				if (pg_strcasecmp(proc_name.c_str(), "identity") == 0) 
				{
					has_identity_function = true;
				}
				
				if (pg_strcasecmp(proc_name.c_str(), "identity_into_bigint") == 0)
				{
					throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, 
						format_errmsg("function %s does not exist", proc_name.c_str()), getLineAndPos(ctx));
				}
			}
		}
	}

	void exitTRIM(TSqlParser::TRIMContext *ctx) override
	{
		rewrite_function_trim_to_sys_trim(ctx);
	}

	void exitXml_func_arg(TSqlParser::Xml_func_argContext *ctx) override
	{
		if (ctx->EXIST() || ctx->VALUE())
		{
			size_t startPosition = ctx->start->getStartIndex();
			rewritten_query_fragment.emplace(std::make_pair(startPosition, std::make_pair("", "bbf_xml")));
		}
	}

	void exitDatatype_coloncolon_methods(TSqlParser::Datatype_coloncolon_methodsContext *ctx) override
	{
		std::string typeStr = ::getFullText(ctx->data_type());
		PLtsql_type *type = parse_datatype(typeStr.c_str(), 0);
		
		if (is_tsql_geometry_or_geography_datatype(type->typoid))
		{
			/* 
			 * Rewrite the Static methods of geometry and geography as follows 
			 * ([sys.]geometry::method / [sys.]geography::method )-> geometry__method / geography__method
			 */
			if (ctx->datatype_static_method())
			{
				std::string ctx_str = ::getFullText(ctx);
				std::string original_exp = ctx_str.substr(0, ctx->datatype_static_method()->stop->getStopIndex() - ctx->start->getStartIndex() + 1);
				std::string rewritten_exp = std::string(type->typname) + "__" + ::getFullText(ctx->datatype_static_method());

				rewritten_query_fragment.emplace(std::make_pair(ctx->start->getStartIndex(), std::make_pair(original_exp, rewritten_exp)));	
			}
			else
			{
				if (ctx->datatype_field_or_method()->method)
				{
					TSqlParser::IdContext *method = ctx->datatype_field_or_method()->method;
					std::string methodNameStr;
					
					methodNameStr = stripQuoteFromId(method);
					throw PGErrorWrapperException(ERROR, ERRCODE_UNDEFINED_OBJECT, format_errmsg("Could not find method '%s' for type %s.", methodNameStr.c_str(), typeStr.c_str()), getLineAndPos(ctx));
				}
				else if (ctx->datatype_field_or_method()->field)
				{
					TSqlParser::IdContext *field = ctx->datatype_field_or_method()->field;
					std::string fieldNameStr;

					fieldNameStr = stripQuoteFromId(field);
					throw PGErrorWrapperException(ERROR, ERRCODE_UNDEFINED_OBJECT, format_errmsg("Could not find property or field '%s' for type %s.", fieldNameStr.c_str(), typeStr.c_str()), getLineAndPos(ctx));
				}
			}
		}
		else
		{
			// if type is not a datatype which support static methods/fields throw error
			throw PGErrorWrapperException(ERROR, ERRCODE_DATATYPE_MISMATCH, format_errmsg("Cannot call methods on %s.", typeStr.c_str()), getLineAndPos(ctx->data_type()));
		}

	}

	/* We are adding handling for CLR_UDT Types in:
	 * tsqlCommonMutator: for cases CREATE/ALTER View, Procedure, Function
	 */
	void exitClr_udt_func_call(TSqlParser::Clr_udt_func_callContext *ctx) override
	{
		handleClrUdtFuncCall(ctx);
	}

	void exitFull_column_name(TSqlParser::Full_column_nameContext *ctx) override
	{
		handleFullColumnNameCtx(ctx);
	}

	/* Object Name */

	void exitFull_object_name(TSqlParser::Full_object_nameContext *ctx) override
	{
		if (ctx->DOT().size() >= 3 && ctx->server) /* server.db.schema.objname */
		{
			TSqlParser::IdContext *obj_server = ctx->server;
			TSqlParser::IdContext *obj_database = ctx->database;
			TSqlParser::IdContext *obj_schema = ctx->schema;
			TSqlParser::IdContext *obj_name = ctx->object_name;

			std::string full_object_name = ::getFullText(ctx);
			std::string server_name_str;

			if (obj_server->keyword())
				server_name_str = getFullText(obj_server->keyword());
			else
				server_name_str = getIDName(obj_server->DOUBLE_QUOTE_ID(), obj_server->SQUARE_BRACKET_ID(), obj_server->ID());
				
			std::string quoted_server_str = std::string("'") + server_name_str + std::string("'");

			std::string three_part_name = ::getFullText(obj_database) + std::string(".") + ::getFullText(obj_schema) + std::string(".") + ::getFullText(obj_name);

			/*
			 * When we come across a four-part object name, we will replace it with OPENQUERY(). Currently,
			 * we only support four-part object names in read-only context. So, a call like:
			 *
			 *	SELECT col_a, col_b FROM server_name.db_name.schema_name.obj_name
			 *
			 * will be re-written as:
			 *
			 *	SELECT col_a, col_b FROM openquery_internal('server_name', 'SELECT * FROM db_name.schema_name.obj_name')
			 */
			std::string str = std::string("openquery_internal(") + quoted_server_str + std::string(", 'SELECT * FROM ") + three_part_name + std::string("')");

			rewritten_query_fragment.emplace(std::make_pair(obj_server->start->getStartIndex(), std::make_pair(::getFullText(ctx), str)));
		}
		else
		{
			GetCtxFunc<TSqlParser::Full_object_nameContext *> getDatabase = [](TSqlParser::Full_object_nameContext *o) { return o->database; };
			GetCtxFunc<TSqlParser::Full_object_nameContext *> getSchema = [](TSqlParser::Full_object_nameContext *o) { return o->schema; };
			GetCtxFunc<TSqlParser::Full_object_nameContext *> getObject = [](TSqlParser::Full_object_nameContext *o) { return o->object_name; };
			std::string rewritten_name = rewrite_object_name_with_omitted_db_and_schema_name(ctx, getDatabase, getSchema, getObject);
			std::string rewritten_schema_name = rewrite_information_schema_to_information_schema_tsql(ctx, getSchema);
			if (!rewritten_name.empty())
				rewritten_query_fragment.emplace(std::make_pair(ctx->start->getStartIndex(), std::make_pair(::getFullText(ctx), rewritten_name)));
			if (pltsql_enable_tsql_information_schema && !rewritten_schema_name.empty())
				rewritten_query_fragment.emplace(std::make_pair(ctx->schema->start->getStartIndex(), std::make_pair(::getFullText(ctx->schema), rewritten_schema_name)));

			// qualified identifier doesn't need delimiter
			if (ctx->DOT().empty() && does_object_name_need_delimiter(ctx->object_name))
				rewritten_query_fragment.emplace(std::make_pair(ctx->object_name->start->getStartIndex(), std::make_pair(::getFullText(ctx->object_name), delimit_identifier(ctx->object_name))));
		}
	}

	void exitTable_name(TSqlParser::Table_nameContext *ctx) override
	{
		GetCtxFunc<TSqlParser::Table_nameContext *> getDatabase = [](TSqlParser::Table_nameContext *o) { return o->database; };
		GetCtxFunc<TSqlParser::Table_nameContext *> getSchema = [](TSqlParser::Table_nameContext *o) { return o->schema; };
		GetCtxFunc<TSqlParser::Table_nameContext *> getObject = [](TSqlParser::Table_nameContext *o) { return o->table; };
		std::string rewritten_name = rewrite_object_name_with_omitted_db_and_schema_name(ctx, getDatabase, getSchema, getObject);
		std::string rewritten_schema_name = rewrite_information_schema_to_information_schema_tsql(ctx, getSchema);
		if (!rewritten_name.empty())
			rewritten_query_fragment.emplace(std::make_pair(ctx->start->getStartIndex(), std::make_pair(::getFullText(ctx), rewritten_name)));
		if (pltsql_enable_tsql_information_schema && !rewritten_schema_name.empty())
			rewritten_query_fragment.emplace(std::make_pair(ctx->schema->start->getStartIndex(), std::make_pair(::getFullText(ctx->schema), rewritten_schema_name)));

		// qualified identifier doesn't need delimiter
		if (ctx->DOT().empty() && does_object_name_need_delimiter(ctx->table))
			rewritten_query_fragment.emplace(std::make_pair(ctx->table->start->getStartIndex(), std::make_pair(::getFullText(ctx->table), delimit_identifier(ctx->table))));
	}

	void exitTable_alias(TSqlParser::Table_aliasContext *ctx) override
	{
		if (does_object_name_need_delimiter(ctx->id()))
			rewritten_query_fragment.emplace(std::make_pair(ctx->id()->start->getStartIndex(), std::make_pair(::getFullText(ctx->id()), delimit_identifier(ctx->id()))));
	}

	void exitSimple_name(TSqlParser::Simple_nameContext *ctx) override
	{
		GetCtxFunc<TSqlParser::Simple_nameContext *> getDatabase = [](TSqlParser::Simple_nameContext *o) { return nullptr; }; // can't exist
		GetCtxFunc<TSqlParser::Simple_nameContext *> getSchema = [](TSqlParser::Simple_nameContext *o) { return o->schema; };
		GetCtxFunc<TSqlParser::Simple_nameContext *> getObject = [](TSqlParser::Simple_nameContext *o) { return o->name; };
		std::string rewritten_name = rewrite_object_name_with_omitted_db_and_schema_name(ctx, getDatabase, getSchema, getObject);
		std::string rewritten_schema_name = rewrite_information_schema_to_information_schema_tsql(ctx, getSchema);
		if (!rewritten_name.empty())
			rewritten_query_fragment.emplace(std::make_pair(ctx->start->getStartIndex(), std::make_pair(::getFullText(ctx), rewritten_name)));
		if (pltsql_enable_tsql_information_schema && !rewritten_schema_name.empty())
			rewritten_query_fragment.emplace(std::make_pair(ctx->schema->start->getStartIndex(), std::make_pair(::getFullText(ctx->schema), rewritten_schema_name)));

		// qualified identifier doesn't need delimiter
		if (ctx->DOT().empty() && does_object_name_need_delimiter(ctx->name))
			rewritten_query_fragment.emplace(std::make_pair(ctx->name->start->getStartIndex(), std::make_pair(::getFullText(ctx->name), delimit_identifier(ctx->name))));
	}

	void exitFunc_proc_name_schema(TSqlParser::Func_proc_name_schemaContext *ctx) override
	{
		GetCtxFunc<TSqlParser::Func_proc_name_schemaContext *> getDatabase = [](TSqlParser::Func_proc_name_schemaContext *o) { return nullptr; }; // can't exist
		GetCtxFunc<TSqlParser::Func_proc_name_schemaContext *> getSchema = [](TSqlParser::Func_proc_name_schemaContext *o) { return o->schema; };
		GetCtxFunc<TSqlParser::Func_proc_name_schemaContext *> getObject = [](TSqlParser::Func_proc_name_schemaContext *o) { return o->procedure; };
		std::string rewritten_schema_name = rewrite_information_schema_to_information_schema_tsql(ctx, getSchema);
		std::string rewritten_name = rewrite_object_name_with_omitted_db_and_schema_name(ctx, getDatabase, getSchema, getObject);
		if (!rewritten_name.empty())
			rewritten_query_fragment.emplace(std::make_pair(ctx->start->getStartIndex(), std::make_pair(::getFullText(ctx), rewritten_name)));
		if (pltsql_enable_tsql_information_schema && !rewritten_schema_name.empty())
			rewritten_query_fragment.emplace(std::make_pair(ctx->schema->start->getStartIndex(), std::make_pair(::getFullText(ctx->schema), rewritten_schema_name)));

		// don't need to call does_object_name_need_delimiter() because problematic keywords are already allowed as function name
	}

	void exitFunc_proc_name_database_schema(TSqlParser::Func_proc_name_database_schemaContext *ctx) override
	{
		GetCtxFunc<TSqlParser::Func_proc_name_database_schemaContext *> getDatabase = [](TSqlParser::Func_proc_name_database_schemaContext *o) { return o->database; };
		GetCtxFunc<TSqlParser::Func_proc_name_database_schemaContext *> getSchema = [](TSqlParser::Func_proc_name_database_schemaContext *o) { return o->schema; };
		GetCtxFunc<TSqlParser::Func_proc_name_database_schemaContext *> getObject = [](TSqlParser::Func_proc_name_database_schemaContext *o) { return o->procedure; };
		std::string rewritten_name = rewrite_object_name_with_omitted_db_and_schema_name(ctx, getDatabase, getSchema, getObject);
		std::string rewritten_schema_name = rewrite_information_schema_to_information_schema_tsql(ctx, getSchema);
		if (!rewritten_name.empty())
			rewritten_query_fragment.emplace(std::make_pair(ctx->start->getStartIndex(), std::make_pair(::getFullText(ctx), rewritten_name)));
		if (pltsql_enable_tsql_information_schema && !rewritten_schema_name.empty())
			rewritten_query_fragment.emplace(std::make_pair(ctx->schema->start->getStartIndex(), std::make_pair(::getFullText(ctx->schema), rewritten_schema_name)));

		// don't need to call does_object_name_need_delimiter() because problematic keywords are already allowed as function name
	}

	void enterExecute_body_batch(TSqlParser::Execute_body_batchContext *ctx) override
	{
		in_execute_body_batch = true;		
	}
		
	void exitExecute_body_batch(TSqlParser::Execute_body_batchContext *ctx) override
	{
		in_execute_body_batch = false;	
	}

	void exitFunc_proc_name_server_database_schema(TSqlParser::Func_proc_name_server_database_schemaContext *ctx) override
	{
		GetCtxFunc<TSqlParser::Func_proc_name_server_database_schemaContext *> getDatabase = [](TSqlParser::Func_proc_name_server_database_schemaContext *o) { return o->database; };
		GetCtxFunc<TSqlParser::Func_proc_name_server_database_schemaContext *> getSchema = [](TSqlParser::Func_proc_name_server_database_schemaContext *o) { return o->schema; };
		GetCtxFunc<TSqlParser::Func_proc_name_server_database_schemaContext *> getObject = [](TSqlParser::Func_proc_name_server_database_schemaContext *o) { return o->procedure; };
		std::string rewritten_name = rewrite_object_name_with_omitted_db_and_schema_name(ctx, getDatabase, getSchema, getObject);
		std::string rewritten_schema_name = rewrite_information_schema_to_information_schema_tsql(ctx, getSchema);
		if (!rewritten_name.empty())
		{
			int EXEC_prepend_length = (in_execute_body_batch) ? fragment_EXEC_prefix.length() : 0;  // add length of prefix prepended internally for execute_body_batch 
			rewritten_query_fragment.emplace(std::make_pair(ctx->start->getStartIndex()+EXEC_prepend_length, std::make_pair(::getFullText(ctx), rewritten_name)));
		}
		if (pltsql_enable_tsql_information_schema && !rewritten_schema_name.empty())
		{
			rewritten_query_fragment.emplace(std::make_pair(ctx->schema->start->getStartIndex(), std::make_pair(::getFullText(ctx->schema), rewritten_schema_name)));
		}
		
		// don't need to call does_object_name_need_delimiter() because problematic keywords are already allowed as function name
	}

	void exitGrant_statement(TSqlParser::Grant_statementContext* ctx) override
	{
		if (ctx->permissions())
		{
			const auto &permissions = ctx->permissions()->permission();
			for (const auto perm : permissions)
			{
				const auto exec = perm->single_permission()->EXEC();
				if (exec)
					rewritten_query_fragment.emplace(std::make_pair(exec->getSymbol()->getStartIndex(),
													 std::make_pair(::getFullText(exec), "EXECUTE")));
			}
		}
	}

	void exitRevoke_statement(TSqlParser::Revoke_statementContext* ctx) override
	{
		if (ctx->permissions())
		{
			const auto &permissions = ctx->permissions()->permission();
			for (const auto perm : permissions)
			{
				const auto exec = perm->single_permission()->EXEC();
				if (exec)
					rewritten_query_fragment.emplace(std::make_pair(exec->getSymbol()->getStartIndex(),
													 std::make_pair(::getFullText(exec), "EXECUTE")));
			}
		}
	}

	void exitOpen_xml(TSqlParser::Open_xmlContext *ctx) override
	{
		if(ctx->table_name())
		{
			rewritten_query_fragment.emplace(std::make_pair(ctx->table_name()->start->getStartIndex(),
											 std::make_pair("", "TABLE ")));

		}
	}

	void exitOpen_query(TSqlParser::Open_queryContext *ctx) override
	{
		TSqlParser::IdContext *linked_srv = ctx->linked_server;

		/* 
		 * The calling syntax for T-SQL OPENQUERY is OPENQUERY(linked_server, 'query')
		 * which means that linked_server is passed as an identifier (without quotes)
		 * 
		 * Since we have implemented OPENQUERY as a PG function, the linked_server gets
		 * interpreted as a column. To fix this, we enclose the linked_server in single
		 * quotes, so that the function now gets called as openquery_internal('linked_server', 'query')
		 */
		if (linked_srv)
		{
			std::string linked_srv_name;

			if (linked_srv->keyword())
				linked_srv_name = getFullText(linked_srv->keyword());
			else
				linked_srv_name = getIDName(linked_srv->DOUBLE_QUOTE_ID(), linked_srv->SQUARE_BRACKET_ID(), linked_srv->ID());
				
			std::string str = std::string("'") + linked_srv_name + std::string("'");

			rewritten_query_fragment.emplace(std::make_pair(ctx->OPENQUERY()->getSymbol()->getStartIndex(), std::make_pair(::getFullText(ctx->OPENQUERY()), "openquery_internal")));
			rewritten_query_fragment.emplace(std::make_pair(linked_srv->start->getStartIndex(), std::make_pair(linked_srv_name, str)));
		}	
	}
	
	void exitSTRING_AGG(TSqlParser::STRING_AGGContext *ctx) override
	{
		/* 
		 * For User Defined Function/Procedure/Trigger the language of the body of Function/Procedure/Trigger is set as 'pltsql' 
		 * hence we cannot rewrite the STRING_AGG query into PG syntax during creation of this objects, 
		 * hence skipped the rewriting of STRING_AGG query for Function/Procedure/Trigger. 
		 * Also, Function's/Procedure's/Trigger's body gets compiled during its execution so the rewriting of
		 * STRING_AGG query will happen during execution.
		 */
		if (!(in_create_or_alter_function || in_create_or_alter_procedure || in_create_or_alter_trigger))
			rewrite_string_agg_query(ctx);
	}

	/*
	 * The $PARTITION function handling is implemented in the
	 * tsqlCommonMutator to support its usage not only from direct calls
	 * but also within Views, Procedures, and Functions.
	 */
	void exitPartition_function_call(TSqlParser::Partition_function_callContext *ctx) override
	{
		/*
		 * Re-write db_name.$PARTITION.partition_func_name(exp)
		 * to sys.search_partition(partition_func_name, exp, db_name)
		 * where db_name is optional.
		 */

		/* Replace "$PARTITION" with "sys.search_partition(partition_func_name, ".*/
		rewritten_query_fragment.emplace(std::make_pair(ctx->DOLLAR_PARTITION()->getSymbol()->getStartIndex(),
					std::make_pair(::getFullText(ctx->DOLLAR_PARTITION()),  "sys.search_partition('" + stripQuoteFromId(ctx->func_name) + "', ")));
		
		/* Remove dot after the $PARTITION, partition function name and "(" from query. */
		rewritten_query_fragment.emplace(std::make_pair(ctx->DOT().back()->getSymbol()->getStartIndex(), std::make_pair(::getFullText(ctx->DOT().back()), "")));
		rewritten_query_fragment.emplace(std::make_pair(ctx->id().back()->start->getStartIndex(), std::make_pair(::getFullText(ctx->id().back()), "")));
		rewritten_query_fragment.emplace(std::make_pair(ctx->LR_BRACKET()->getSymbol()->getStartIndex(), std::make_pair(::getFullText(ctx->LR_BRACKET()),"")));
		
		/* Re-write db_name only if exits in the query. */
		if (ctx->db_name)
		{
			/* Replace the ")" with the ", db_name) ". */
			rewritten_query_fragment.emplace(std::make_pair(ctx->RR_BRACKET()->getSymbol()->getStartIndex(), std::make_pair(::getFullText(ctx->RR_BRACKET()), ", '" + stripQuoteFromId(ctx->db_name) + "')")));
			/* Remove db_name and dot after that from query. */
			rewritten_query_fragment.emplace(std::make_pair(ctx->id().front()->start->getStartIndex(), std::make_pair(::getFullText(ctx->id().front()), "")));
			rewritten_query_fragment.emplace(std::make_pair(ctx->DOT().front()->getSymbol()->getStartIndex(), std::make_pair(::getFullText(ctx->DOT().front()), "")));
		}
	}
};

////////////////////////////////////////////////////////////////////////////////
// tsql Select Statement Mutator
////////////////////////////////////////////////////////////////////////////////
class tsqlSelectStatementMutator : public TSqlParserBaseListener
{
	/*
	 * For some cases, e.g., batch level statement, declare statement, etc, we cannot rely only on tsqlBuilder.
	 * However, we need to mutate select statements regardless of having tsqlBuilder.
	 * This mutator should be used for the case where tsqlBuilder::exitSelect_statement() cannot be called.
	 */
public:
	PLtsql_expr_query_mutator *mutator;
	bool in_create_or_alter_view = false;
public:
	tsqlSelectStatementMutator() { hints_in_module_body = false; }
	~tsqlSelectStatementMutator() { hints_in_module_body = false; }

	/* the body of a procedure, function or trigger comes back to this parser as it is stored: see pass_table_hints */
	void enterCreate_or_alter_procedure(TSqlParser::Create_or_alter_procedureContext *ctx) override { hints_in_module_body = true; }
	void enterCreate_or_alter_function(TSqlParser::Create_or_alter_functionContext *ctx) override { hints_in_module_body = true; }
	void enterCreate_or_alter_trigger(TSqlParser::Create_or_alter_triggerContext *ctx) override { hints_in_module_body = true; }

	/* Corner case check. If a view is created on a temporary table, we should throw an exception.
	 * Here we are setting up flags for later check.
	 */ 
	void enterCreate_or_alter_view(TSqlParser::Create_or_alter_viewContext *ctx)
	{
		in_create_or_alter_view = true;
	}
	
	void exitCreate_or_alter_view(TSqlParser::Create_or_alter_viewContext *ctx)
	{
		in_create_or_alter_view = false;
	}

	void exitSelect_statement(TSqlParser::Select_statementContext *ctx) override
	{
		if (mutator)
			process_select_statement(ctx, mutator);
	}

	void exitQuery_specification(TSqlParser::Query_specificationContext *ctx) override
	{
		if (mutator)
			process_query_specification(ctx, mutator, false);
	}

	void exitTable_source_item(TSqlParser::Table_source_itemContext *ctx) override 
	{
		std::string table_name = extractTableName(nullptr, ctx);

		if (in_create_or_alter_view && !table_name.empty() && table_name.at(0)=='#')
		{	
			in_create_or_alter_view = false;
			throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "Views or functions are not allowed on temporary tables. Table names that begin with '#' denote temporary tables.", 0, 0);
		}
	}

	void exitDml_statement(TSqlParser::Dml_statementContext *ctx) override
	{
		process_execsql_remove_unsupported_tokens(ctx, mutator);
		if (mutator && query_hints.size() && enable_hint_mapping)
		{
			add_query_hints(mutator, ctx->start->getStartIndex());
			clear_query_hints();
		}
		if (table_names.size())
			clear_tables_info();
	}
};

////////////////////////////////////////////////////////////////////////////////
// tsqlBuilder
////////////////////////////////////////////////////////////////////////////////

/*
 * In order to exploit common rewriting logic in tsqlCommonMutator and
 * existing logic in tsqlBuilder, inherit TSqlCommonMutator, all rewriting
 * logic will run in one walker.
 * This will be refactored later. Please see the comment on TSqlCommonMutator
 * for details.
 * */
class tsqlBuilder : public tsqlCommonMutator
{
public:
	std::unique_ptr<tree::ParseTreeProperty<void *>> code;
	const std::vector<std::string> &ruleNames;
	TSqlParser::Tsql_fileContext *root;

    int nodeID = 0;
    tree::ParseTree *parser;
    MyInputStream &stream;

	const std::vector<int> double_quota_places;
	int parameterIndex = 0;

	bool is_cross_db = false;
	std::string schema_name;
	std::string db_name;
	bool in_func_body_return_select_body = false;	
	
	// We keep a stack of the containers that are active during a traversal.
	// A container will correspond to a block or a batch - these are containers
	// because they contain a list of the PLtsql_stmt structures.

	// When we walk the parse tree, we  push an entry onto the containers
	// stack each time we enter a block (or a batch).  We pop the top of
	// the stack when we leave (exit) a block or batch.

	// When we enter a cfl_stmt, a ddl_statement, a dml_statement, or
	// any other statement, we create a PLtsql_stmt structure and add
	// that to the list at the top of the container stack.

	// Since we don't have an otherwise convenient way to amend the
	// the ParserRuleContext class, we will use the 'bodies' hash -
	// the key to the hash is the address of the container and the
	// payload is a pointer to the List of members of tha container.
	

	std::vector<ParserRuleContext *> containers;
	std::unordered_map<ParserRuleContext  *, List *> bodies;
	std::unique_ptr<PLtsql_expr_query_mutator> statementMutator;
	
    tsqlBuilder(tree::ParseTree *p, const std::vector<std::string> &rules, MyInputStream &s, 
	std::vector<int> &quota_places)
		: code(std::make_unique<tree::ParseTreeProperty<void *>>()),
		  ruleNames(rules),
		  root(nullptr),
		  parser(p),
		  stream(s),
		  double_quota_places(quota_places)
    {
		rootInitializers = NIL;
		statementMutator = nullptr;
    }

	~tsqlBuilder()
	{
		//		ListCell *s;
		
		//		foreach(s, rootInitializers)
		//		{
			//PLtsql_stmt *stmt = (PLtsql_stmt *) lfirst(s);

		//		}
	}
	
	std::string
	getNodeDesc(ParseTree *t)
	{
		std::string result = Trees::getNodeText(t, this->ruleNames);

		return result;
	}
	
	ParserRuleContext *
	peekContainer()
	{
		return containers.back();
	}
	
	void
	pushContainer(ParserRuleContext *container)
	{
		if (pltsql_enable_antlr_detailed_log)
			std::cout << "    pushing container " << (void *) container << std::endl;

		containers.push_back(container);
		setCode(container, NIL);
	}

	ParserRuleContext *
	popContainer(ParserRuleContext *container)
	{
		auto result = containers.back();

		if (pltsql_enable_antlr_detailed_log)
			std::cout << " popping container " << (void *) result << std::endl;

		containers.pop_back();
		
		// NOTE: if the caller provided a container, we want
		//       to verify that the pointer we just popped
		//		 is the same.
		
		return result;
	}
	
    void
    setCode(tree::ParseTree *node, List *newList)
    {
		code->put(node, (void *) newList);
    }

    List *
    getCode(tree::ParseTree *node)
    {
		return (List *) (code->get(node));
    }

	// Tree listener overrides
	
	void enterEveryRule(ParserRuleContext *ctx) override
	{
		std::string desc{getNodeDesc(ctx)};

		if (pltsql_enable_antlr_detailed_log)
			std::cout << "+entering (tsqlBuilder)" << (void *) ctx << "[" << desc << "]" << std::endl;
	}

	void exitEveryRule(ParserRuleContext *ctx) override
	{
		std::string desc{getNodeDesc(ctx)};

		if (pltsql_enable_antlr_detailed_log)
			std::cout << "-leaving (tsqlBuilder)" << (void *) ctx << "[" << desc << "]" << std::endl;
	}

	void graft(PLtsql_stmt *stmt, ParserRuleContext *container)
	{
		if (stmt)
		{
			List *siblings = getCode(container);

			if (pltsql_enable_antlr_detailed_log)
				std::cout << "    grafting stmt (" << (void *) stmt << ") to list for container(" << (void *) container << ")" << std::endl;
			
			setCode(container, lappend(siblings, stmt));
		}
		else
		{
			if (pltsql_enable_antlr_detailed_log)
				std::cout << "    grafting stmt (" << (void *) stmt << ") to list for container(" << (void *) container << ")" << std::endl;
		}
	}

	// stmt is meaningless. change it to NOP
	void make_nop(PLtsql_stmt *stmt, ParserRuleContext *container)
	{
		List *siblings = getCode(container);

		if (pltsql_enable_antlr_detailed_log)
			std::cout << "    remove stmt (" << (void *) stmt << ") from list for container(" << (void *) container << ")" << std::endl;
		setCode(container, list_delete_ptr(siblings, stmt));
	}

	//////////////////////////////////////////////////////////////////////////////
	// Container statement management
	//////////////////////////////////////////////////////////////////////////////

	void enterTsql_file(TSqlParser::Tsql_fileContext *ctx) override
    {
		// The root of the parse tree is typically a batch - we
		// will store the root here (in 'root').
		//
		// A batch is also a container (the highest container in
		// the tree) so we call pushContainer() to push this
		// node onto the container stack.

		// Since this is the root of the parse tree, we expect
		// 'root' to be null on entry, if it's not null, that
		// implies that we are re-using a tsqlBuilder instead
		// creating a new one.
		
		Assert(root == nullptr);

		root = ctx;
		
		pushContainer(ctx);
    }

    void exitTsql_file(TSqlParser::Tsql_fileContext *ctx) override
    {
		// We are finished walking the parse tree (the root of the
		// parse tree is typically a batch node). We give the PLtsql_stmt
		// tree to the caller by setting pltsql_parse_result, just like
		// the (obsolete) bison parser.
		pltsql_parse_result = (PLtsql_stmt_block *) makeBatch(ctx, *this);

		// Reset 'root' to indicate that we no longer have a PLtsql_stmt tree.
		root = nullptr;
		
		// A batch is a container so we pop it off the container
		// stack.
		popContainer(ctx);
    }

  	void enterBlock_statement(TSqlParser::Block_statementContext *ctx) override
	{
		// A (BEGIN/END) block is a container so push this node to the
		// top of the container stack. As we continue to walk the ANTLR
		// parse tree and create new PLtsql_stmt nodes, we graft those
		// new nodes to the most-recently seen container node (that is,
	    // the container on top of the container stack).
		pushContainer(ctx);
	}

	void exitBlock_statement(TSqlParser::Block_statementContext *ctx) override
	{
		// We've now processed all of the descendant ANTLR parse tree nodes
		// that belong to this block (which is a container). As we walked
		// through the descendant nodes, we created a List of PLtsql_stmt
		// nodes that should be controlled by this BEGIN/END block.  We
		// can find that list by calling getCode(ctx).
		//
		// Now add these children to the PLtsql_stmt_block (which we
		// store in our parse tree parent node).  We can find that PLtsql_stmt_block
		// by calling getPLtsql_fragment()	   
		PLtsql_stmt_block *block = (PLtsql_stmt_block *) getPLtsql_fragment(ctx->parent);

		if (block)
			block->body = getCode(ctx);

		// And finally, pop this parse tree node from the container stack
		popContainer(ctx);
	}	

	void enterWhile_statement(TSqlParser::While_statementContext *ctx) override
    {
 		// A WHILE statement is a container - it stores the statements in the
		// body of the loop
		//
		// See enterBlock_statement() for a more complete description.
		pushContainer(ctx);
    }

    void exitWhile_statement(TSqlParser::While_statementContext *ctx) override
    {
		// See exitBlock_statement() for a more complete description.
		PLtsql_stmt_while *fragment = (PLtsql_stmt_while *) getPLtsql_fragment(ctx->parent);

		fragment->body = getCode(ctx);

		popContainer(ctx);
	}

	void enterIf_statement(TSqlParser::If_statementContext *ctx) override
	{
 		// An IF statement is a container - it stores the statements in the
		// then_body of the loop
		//
		// FIXME: how do we handle the else_body?
		// FIXME: how do we handle the remaining ELSIF nodes?
		//
		// See enterBlock_statement() for a more complete description.
		pushContainer(ctx);
	}

	void exitIf_statement(TSqlParser::If_statementContext *ctx) override
	{
		// See exitBlock_statement() for a more complete description.
		PLtsql_stmt_if *fragment = (PLtsql_stmt_if *) getPLtsql_fragment(ctx->parent);
		List *code = getCode(ctx);

		if (!code) // defensive code
			throw PGErrorWrapperException(ERROR, ERRCODE_INTERNAL_ERROR, "IF-block is empty. It might be an internal bug due to unsupported statements.", getLineAndPos(ctx));

		fragment->then_body = (PLtsql_stmt *) linitial(code);

		if (list_length(code) >  1)
			fragment->else_body = (PLtsql_stmt *) lsecond(code);
		
		popContainer(ctx);
	}

	void enterTry_catch_statement(TSqlParser::Try_catch_statementContext *ctx) override
	{
		pushContainer(ctx);
	}

	void exitTry_catch_statement(TSqlParser::Try_catch_statementContext *ctx) override
	{
		PLtsql_stmt_try_catch *fragment = (PLtsql_stmt_try_catch *) getPLtsql_fragment(ctx->parent);
		List *code = getCode(ctx);

		if (!code) // defensive code
			throw PGErrorWrapperException(ERROR, ERRCODE_INTERNAL_ERROR, "TRY-block is empty. It might be an internal bug due to unsupported statements.", getLineAndPos(ctx));

		fragment->body = (PLtsql_stmt *) linitial(code);

		if (list_length(code) > 1)
			fragment->handler = (PLtsql_stmt *) lsecond(code);
		else
			fragment->handler = (PLtsql_stmt *) makeEmptyBlockStmt(getLineNo(ctx->catch_block()));

		popContainer(ctx);

	}

	void enterTry_block(TSqlParser::Try_blockContext *ctx) override
	{
		pushContainer(ctx);
	}

	void exitTry_block(TSqlParser::Try_blockContext *ctx) override
	{
		PLtsql_stmt_block *result = (PLtsql_stmt_block *) makeBlockStmt(ctx, *this);
		result->body = getCode(ctx);
		popContainer(ctx);
		graft((PLtsql_stmt *) result, peekContainer());
	}

	void enterCatch_block(TSqlParser::Catch_blockContext *ctx) override
	{
		pushContainer(ctx);
	}

	void exitCatch_block(TSqlParser::Catch_blockContext *ctx) override
	{
		PLtsql_stmt_block *result = (PLtsql_stmt_block *) makeBlockStmt(ctx, *this);
		result->body = getCode(ctx);
		popContainer(ctx);
		graft((PLtsql_stmt *) result, peekContainer());
	}
	
	void enterCreate_or_alter_procedure(TSqlParser::Create_or_alter_procedureContext *ctx) override
	{
		pushContainer(ctx);
	}

	void exitCreate_or_alter_procedure(TSqlParser::Create_or_alter_procedureContext *ctx) override
	{
		// just throw away all PLtsql_stmt in the container.
		// procedure body is a sequence of sql_clauses. In create-procedure, we don't need to generate PLtsql_stmt.
		//
		// TODO: Ideally, we may stop visiting or disable vistior logic inside the procedure body. It will save the resoruce.

		popContainer(ctx);
	}

	void enterCreate_or_alter_function(TSqlParser::Create_or_alter_functionContext *ctx) override
	{
		pushContainer(ctx);
	}

	void exitCreate_or_alter_function(TSqlParser::Create_or_alter_functionContext *ctx) override
	{
		// just throw away all PLtsql_stmts in the container. Please see the comment in exitCreate_or_alter_procedure()
		popContainer(ctx);
	}

	void enterCreate_or_alter_trigger(TSqlParser::Create_or_alter_triggerContext *ctx) override
	{
		pushContainer(ctx);
	}

	void exitCreate_or_alter_trigger(TSqlParser::Create_or_alter_triggerContext *ctx) override
	{
		// just throw away all PLtsql_stmts in the container. Please see the comment in exitCreate_or_alter_procedure()
		popContainer(ctx);
	}

	void exitAlter_table(TSqlParser::Alter_tableContext *ctx) override
	{
		if (ctx->TRIGGER() && ctx->id().size() > 1)	/* condition to filter alter table statements which contains TRIGGER keyword and multiple trigger names */
		{
			/*
			 * When we come across a alter table query which enable/disable trigger with multiple trigger name, 
			 * we will replace it with list of alter table statements, a statement for each trigger.
			 * As Postgres only support enabling/disabling of only one trigger using alter table syntax, so a call like:
			 * 
			 * 	ALTER TABLE Employees { ENABLE | DISABLE } TRIGGER trigger_a, trigger_b
			 *	GO
			 * 
			 * will be re-written as:
			 * 
			 * 	ALTER TABLE Employees { ENABLE | DISABLE } TRIGGER trigger_a; 
			 *  ALTER TABLE Employees { ENABLE | DISABLE } TRIGGER trigger_b;
			 */

			std::vector<TSqlParser::IdContext *> list_id = ctx->id();
			TSqlParser::Table_nameContext *table_name = ctx->tabname;

			std::string str = std::string("");
			std::string action_type;
			if (ctx->ENABLE() != nullptr)
			{
				action_type = std::string(" ENABLE");
			}
			else
			{
				action_type = std::string(" DISABLE");
			}

			for (TSqlParser::IdContext *id : list_id) {
				str += std::string("ALTER TABLE ") + ::getFullText(table_name) + action_type + std::string(" TRIGGER ") + ::getFullText(id) + "; ";
			}

			rewritten_query_fragment.emplace(std::make_pair(ctx->start->getStartIndex(), std::make_pair(::getFullText(ctx), str)));
		}
		else if(ctx->TRIGGER() && ctx->ALL())
		{
			rewritten_query_fragment.emplace(std::make_pair(ctx->ALL()->getSymbol()->getStartIndex(),std::make_pair(::getFullText(ctx->ALL()), "USER")));
		}
	}

	void exitEnable_trigger(TSqlParser::Enable_triggerContext *ctx) override
	{
		if(ctx->SERVER() || ctx->DATABASE())
		{
			throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "'DDL trigger' is not currently supported in Babelfish.", 0, 0);
		}
	}

	void exitDisable_trigger(TSqlParser::Disable_triggerContext *ctx) override
	{
		if(ctx->SERVER() || ctx->DATABASE())
		{
			throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "'DDL trigger' is not currently supported in Babelfish.", 0, 0);
		}
	}
	
	//////////////////////////////////////////////////////////////////////////////
	// Non-container statement management
	//////////////////////////////////////////////////////////////////////////////

	void enterTable_source_item_dml(TSqlParser::Table_source_item_dmlContext *ctx) override
	{
		/* a nested INSERT, UPDATE, DELETE or MERGE is only the immediate source of the rows of an INSERT ... SELECT */
		auto ts = dynamic_cast<TSqlParser::Table_sourcesContext *>(ctx->parent);

		if (!ts || !composable_insert_of(ts))
			throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR,
										  "A nested INSERT, UPDATE, DELETE, or MERGE statement is not allowed in a SELECT statement that is not the immediate source of rows for an INSERT statement.",
										  getLineAndPos(ctx));
	}

   	void enterDml_statement(TSqlParser::Dml_statementContext *ctx) override
	{
		// We ran into a DML clause while walking down the ANTLR parse
		// tree - we create a PLtsql_stmt_execsql statement to handle
		// this clause and graft it into the list of PLtsql_stmts kept
		// in the top-most container.
		//
		// execsql statements are used to handle non-control-of-flow
		// statements (aka SQL statements) - we just make a copy of
		// the string that makes up the statement, store that string
		// inside of the PLtsql_stmt_execsql, and send that string
		// to the main SQL parser when we execute the statement.

        if (ctx->bulk_insert_statement())
        {
            graft(makeInsertBulkStatement(ctx), peekContainer());
        }
        else
        {
            graft(makeSQL(ctx), peekContainer());
        }

		is_cross_db = false;
		// prepare rewriting
		clear_rewritten_query_fragment();
		PLtsql_stmt_execsql *stmt = (PLtsql_stmt_execsql *) getPLtsql_fragment(ctx);
		Assert(stmt);
		statementMutator = std::make_unique<PLtsql_expr_query_mutator>(stmt->sqlstmt, ctx);
	}

	void exitDml_statement(TSqlParser::Dml_statementContext *ctx) override
	{
        if (ctx->bulk_insert_statement())
        {
            clear_rewritten_query_fragment();
            return;
        }
		PLtsql_stmt_execsql *stmt = (PLtsql_stmt_execsql *) getPLtsql_fragment(ctx);
		Assert(stmt);
		Assert(stmt->sqlstmt = statementMutator->expr);
		try
		{
			process_execsql_destination(ctx, stmt);
		}
		catch (PGErrorWrapperException &e)
		{
			clear_rewritten_query_fragment();
			throw;
		}

		process_execsql_remove_unsupported_tokens(ctx, statementMutator.get());

		if (ctx->insert_statement())
			set_table_lock(ctx->insert_statement(), stmt);
		else if (ctx->update_statement())
			set_table_lock(ctx->update_statement(), stmt);
		else if (ctx->delete_statement())
			set_table_lock(ctx->delete_statement(), stmt);
		else if (ctx->merge_statement())
			set_table_lock(ctx->merge_statement(), stmt);

		cte_target_is_tabvar = false;
		if (ctx->merge_statement())
			process_execsql_merge(ctx->merge_statement(), stmt, ctx);

		if (ctx->update_statement())
			process_execsql_cte_dml(ctx->update_statement(), stmt, ctx);
		if (ctx->delete_statement())
			process_execsql_cte_dml(ctx->delete_statement(), stmt, ctx);

		if (ctx->insert_statement() && composable_dml_of_insert(ctx->insert_statement()))
			process_execsql_composable_dml(ctx->insert_statement(), stmt, ctx);

		// record whether the stmt is an INSERT-EXEC stmt
		stmt->insert_exec =
			ctx->insert_statement() &&
			ctx->insert_statement()->insert_statement_value() &&
			ctx->insert_statement()->insert_statement_value()->execute_statement();

		if (stmt->insert_exec)
		{
			TSqlParser::Func_proc_name_server_database_schemaContext *ctx_name = nullptr;
			TSqlParser::Execute_bodyContext *body = nullptr;

			TSqlParser::Execute_statementContext *ctxES = ctx->insert_statement()->insert_statement_value()->execute_statement();
			body = ctxES->execute_body();
			Assert(body);
			
			ctx_name       = body->func_proc_name_server_database_schema();
			if (ctx_name) 
			{				
				if (ctx_name->database)
				{
					db_name = stripQuoteFromId(ctx_name->database);
					is_cross_db = true;
				}
				if (ctx_name->schema)
					schema_name = stripQuoteFromId(ctx_name->schema);
			}
		}

		// record whether stmt is cross-db
		if (is_cross_db)
		{
			stmt->is_cross_db = true;
			is_cross_db = false;
		}

		if (!schema_name.empty())
			stmt->schema_name = pstrdup(downcase_truncate_identifier(schema_name.c_str(), schema_name.length(), true));
		// record db name for the cross db query
		if (!db_name.empty())
			stmt->db_name = pstrdup(downcase_truncate_identifier(db_name.c_str(), db_name.length(), true));

		if (is_compiling_create_function())
		{
			/* select without destination should be blocked. We can use already information about desitnation, which is already processed. */
			if (ctx->select_statement_standalone() && stmt->need_to_push_result)
				throw PGErrorWrapperException(ERROR, ERRCODE_INVALID_FUNCTION_DEFINITION, "SELECT statement returning result to a client cannot be used in a function", getLineAndPos(ctx->select_statement_standalone()));

			/* T-SQL doesn't allow side-effecting operations in CREATE FUNCTION */
			if (ctx->insert_statement())
			{
				auto ddl_object = ctx->insert_statement()->ddl_object();
				if (stmt->insert_exec && ddl_object && !ddl_object->local_id()) /* insert into non-local object */
				{
					throw PGErrorWrapperException(ERROR, ERRCODE_INVALID_FUNCTION_DEFINITION, "'INSERT EXEC' cannot be used within a function", getLineAndPos(ddl_object));
				}
				else if (ddl_object && !ddl_object->local_id()) /* insert into non-local object */
				{					
					if (ddl_object && ddl_object->full_object_name() && isDelimitedAtAtUserVarName(getFullText(ddl_object->full_object_name()) ))
					{
						/* This is a table variable name enclosed in delimiters, which is OK */
					}
					else 
						throw PGErrorWrapperException(ERROR, ERRCODE_INVALID_FUNCTION_DEFINITION, "'INSERT' cannot be used within a function", getLineAndPos(ddl_object));					
				}
			}
			else if (ctx->update_statement() || ctx->delete_statement())
			{
				std::string dmlType = "";
				TSqlParser::Ddl_objectContext *ddl_object = nullptr;
				TSqlParser::Table_sourcesContext * table_sources = nullptr;
				std::pair<int,int> line_and_pos;

				if (ctx->update_statement())
				{
					ddl_object = ctx->update_statement()->ddl_object();
					table_sources = ctx->update_statement()->table_sources();
					dmlType = "UPDATE";
				}
				else
				{
					ddl_object = ctx->delete_statement()->delete_statement_from()->ddl_object();
					table_sources = ctx->delete_statement()->table_sources();
					dmlType = "DELETE";
				}

				bool dmlTargetAllowed = cte_target_is_tabvar;
				if (ddl_object && ddl_object->local_id())
				{
					// DML target is a table variable
					dmlTargetAllowed = true;
				}
				else if (ddl_object && !ddl_object->local_id())
				{
					if (ddl_object && ddl_object->full_object_name() && isDelimitedAtAtUserVarName(getFullText(ddl_object->full_object_name()) ))
					{
						/* DML target is a table variable name enclosed in delimiters, which is OK */
						dmlTargetAllowed = true;
					}
					else 
					{	
						if (ddl_object && ddl_object->full_object_name())
						{
							/* DML target can be an alias: verify that the alias is for a table variable */
							line_and_pos = getLineAndPos(ddl_object);
							if (table_sources)
							{
								line_and_pos = getLineAndPos(ddl_object->full_object_name());
								std::string dmlTarget = getFullText(ddl_object->full_object_name());
								dmlTargetAllowed = dmlTargetIsTabvar(table_sources->table_source_item(), dmlTarget);
							}
						}
					}
				}
				if (!dmlTargetAllowed)
					throw PGErrorWrapperException(ERROR, ERRCODE_INVALID_FUNCTION_DEFINITION, format_errmsg("'%s' cannot be used within a function", dmlType.c_str()), line_and_pos);
			}
			else if (ctx->merge_statement())
			{
				auto		merge = ctx->merge_statement();

				if (!merge->ddl_object()->local_id() && !cte_target_is_tabvar &&
					!(merge->ddl_object()->full_object_name() && isDelimitedAtAtUserVarName(getFullText(merge->ddl_object()->full_object_name()))))
					throw PGErrorWrapperException(ERROR, ERRCODE_INVALID_FUNCTION_DEFINITION, "'MERGE' cannot be used within a function", getLineAndPos(merge->ddl_object()));
				if (merge->output_clause() && !merge->output_clause()->LOCAL_ID())
					throw PGErrorWrapperException(ERROR, ERRCODE_INVALID_FUNCTION_DEFINITION, "Invalid use of a side-effecting operator 'MERGE' within a function.", getLineAndPos(merge->output_clause()));
			}

			/*
			 * Reject if OUTPUT clause is missing INTO (returning to client) or OUTPUT INTO non local object
			 */

			if (ctx->insert_statement() && ctx->insert_statement()->output_clause() && (!ctx->insert_statement()->output_clause()->INTO() || !ctx->insert_statement()->output_clause()->LOCAL_ID()))
			{
				throw PGErrorWrapperException(ERROR, ERRCODE_INVALID_FUNCTION_DEFINITION, "Invalid use of a side-effecting operator 'INSERT' within a function.", getLineAndPos(ctx->insert_statement()->output_clause()));
			}
			else if (ctx->update_statement() && ctx->update_statement()->output_clause() && (!ctx->update_statement()->output_clause()->INTO() || !ctx->update_statement()->output_clause()->LOCAL_ID()))
			{
				throw PGErrorWrapperException(ERROR, ERRCODE_INVALID_FUNCTION_DEFINITION, "Invalid use of a side-effecting operator 'UPDATE' within a function.", getLineAndPos(ctx->update_statement()->output_clause()));
			}
			else if (ctx->delete_statement() && ctx->delete_statement()->output_clause() && (!ctx->delete_statement()->output_clause()->INTO() || !ctx->delete_statement()->output_clause()->LOCAL_ID()))
			{
				throw PGErrorWrapperException(ERROR, ERRCODE_INVALID_FUNCTION_DEFINITION, "Invalid use of a side-effecting operator 'DELETE' within a function.", getLineAndPos(ctx->delete_statement()->output_clause()));
			}
		}

		/* we must add previous rewrite at first. */
		add_rewritten_query_fragment_to_mutator(statementMutator.get());

		/*
		 * INSERT ... EXEC @rc = name and EXEC @name: the backend parser knows
		 * neither.  The executor sets @rc, and replaces the mark by the name.
		 */
		if (stmt->insert_exec)
		{
			auto	   *body = ctx->insert_statement()->insert_statement_value()->execute_statement()->execute_body();

			stmt->return_code_dno = -1;
			stmt->exec_sp_name_dno = -1;
			if (body->return_status)
			{
				stmt->return_code_dno = getVarno(body->LOCAL_ID()[0]);
				statementMutator->add(body->return_status->getStartIndex(), body->return_status->getText(), "");
				statementMutator->add(body->EQUAL()->getSymbol()->getStartIndex(), "=", "");
			}
			if (body->proc_var)
				statementMutator->add(body->proc_var->getStartIndex(), body->proc_var->getText(), INSERT_EXEC_NAME_MARK);
		}

		// post-processing of execsql stmt query
		for (auto &entry : local_id_positions)
		{
			// Adding quote to tsql local_id (starting with '@') because backend parser is expecting that.
			std::string quoted_local_id = std::string("\"") + entry.second + "\"";
			statementMutator->add(entry.first, entry.second, quoted_local_id);
		}

		/* Add query hints */
		if (query_hints.size() && enable_hint_mapping)
		{
			add_query_hints(statementMutator.get(), ctx->start->getStartIndex());
			clear_query_hints();
		}

		/*
		 * INSERT ... EXEC sp_executesql: sp_executesql is not a procedure, so
		 * the INSERT reads from an EXEC of a string, and the executor hands
		 * it the sp_executesql call.  The same for INSERT ... EXEC (@string),
		 * as the backend parser knows a literal only.  This must precede run().
		 */
		PLtsql_expr *insert_query = nullptr;

		if (stmt->insert_exec)
		{
			auto	   *es = ctx->insert_statement()->insert_statement_value()->execute_statement();

			/* there is no plan to recompile; the other options are an error in SQL Server too */
			for (auto *opt : es->execute_body()->execute_option())
			{
				if (!opt->RECOMPILE())
				{
					auto		at = getLineAndPos(opt);

					throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, format_errmsg("syntax error near %s at line %lu and character position %lu", ("'" + getFullText(opt->SETS()) + "'").c_str(), (int64_t) at.first, (int64_t) at.second), at);
				}
				statementMutator->add(opt->getStart()->getStartIndex(), getFullText(opt), "");
			}
			for (auto *comma : es->execute_body()->COMMA())
				statementMutator->add(comma->getSymbol()->getStartIndex(), ",", "");
			if (es->execute_body()->WITH())
				statementMutator->add(es->execute_body()->WITH()->getSymbol()->getStartIndex(), getFullText(es->execute_body()->WITH()), "");

			if (ctx->insert_statement()->TOP())
				throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "TOP in an INSERT ... EXEC statement is not currently supported in Babelfish", getLineAndPos(ctx->insert_statement()->TOP()));

			if (es->execute_body()->LR_BRACKET())
			{
				stmt->exec_sp = makeExecBatch(es->execute_body(), getLineNo(ctx), es);

				PLtsql_expr_query_mutator mutator(((PLtsql_stmt_exec_batch *) stmt->exec_sp)->expr, es);
				mutator.markSelectFragment(es);
				add_rewritten_query_fragment_to_mutator(&mutator);
				mutator.run();
			}
			else
				stmt->exec_sp = makeSpExecutesqlAlternative(es->execute_body(), getLineNo(ctx), &stmt->exec_sp_name_dno, true);
			if (stmt->exec_sp)
				insert_query = statementMutator->rewrittenHead(es->getStart()->getStartIndex(), "EXEC('')");
		}

		statementMutator->run();

		if (insert_query)
		{
			PLtsql_stmt_execsql *insert = (PLtsql_stmt_execsql *) palloc(sizeof(PLtsql_stmt_execsql));

			/* the text before the rewrites is of no use as it stands */
			if (stmt->exec_sp_name_dno < 0)
				stmt->sqlstmt = insert_query;
			memcpy(insert, stmt, sizeof(PLtsql_stmt_execsql));
			insert->sqlstmt = insert_query;
			insert->exec_sp = NULL;
			insert->exec_sp_insert = NULL;
			insert->exec_sp_name_dno = -1;
			insert->return_code_dno = -1;
			stmt->exec_sp_insert = insert;
		}

		statementMutator = nullptr;
		clear_rewritten_query_fragment();
		clear_tables_info();
	}

	bool dmlTargetIsTabvar(std::vector<TSqlParser::Table_source_itemContext *> table_source_item, std::string dmlTarget)
	{
		// Potential optimization: as soon as we find the alias matching the DML target, and it's not a table variable, 
		// we can stop searching through the rest of the table_source_items. 
		// But some quick testing did not show a measurable difference so this may not be worth doing.
		
		// Search through table_source_item, including nested ones, to find the alias and whether it is for a table variable
		for (size_t i=0; i<table_source_item.size(); ++i)
		{
			// First recurse deep until the lowest level of nested table_source_item, if any
			if (table_source_item[i]->table_source_item().size() > 0)
			{
				if (dmlTargetIsTabvar(table_source_item[i]->table_source_item(), dmlTarget))
					return true;
			}

			// At this point, there is no deeper nested table_source_item so we can look for the alias

			// Find alias matching the DML target
			if (table_source_item[i]->as_table_alias().size() == 0)
				continue;  // No alias found in this table_source_item

			std::string alias = getFullText(table_source_item[i]->as_table_alias()[0]->table_alias());
			if (pg_strcasecmp(alias.c_str(), dmlTarget.c_str()) != 0)
				continue;  // This alias is not matching the DML target

			if (table_source_item[i]->local_id())
			{
				// Table variable name, with alias matching the DML target
				return true;
			}

			if (isDelimitedAtAtUserVarName(getFullText(table_source_item[i]->full_object_name())))
			{
				// Delimited table variable name, with alias matching the DML target
				return true;
			}
		}

		// We did not find the target alias, or it was not a table variable
		return false;
	}

	void exitSelect_statement(TSqlParser::Select_statementContext *selectCtx) override
	{
		if (statementMutator)
			process_select_statement(selectCtx, statementMutator.get());
	}

	void enterBatch_level_statement(TSqlParser::Batch_level_statementContext *ctx) override
	{
		// See the comments in enterDml_statement() for an explanation of this code
		graft(makeSQL(ctx), peekContainer());
	}
	
	void enterDdl_statement(TSqlParser::Ddl_statementContext *ctx) override
	{
		// See the comments in enterDml_statement() for an explanation of this code
		PLtsql_stmt *stmt;
		if (ctx->alter_authorization())
		{
			stmt = makeChangeDbOwnerStatement(ctx->alter_authorization());
		}
		else if (ctx->alter_database())
		{
			stmt = makeAlterDatabaseStatement(ctx->alter_database());
		}
		else if (ctx->create_fulltext_index())
		{
			stmt = makeCreateFulltextIndexStmt(ctx->create_fulltext_index());
		}
		else if (ctx->drop_fulltext_index())
		{
			stmt = makeDropFulltextIndexStmt(ctx->drop_fulltext_index());
		}
		else if (ctx->alter_index() && is_emulated_columnstore_alter_index(ctx->alter_index()))
		{
			stmt = makeAlterIndexStmt(ctx->alter_index());
		}
		else if (ctx->create_partition_function())
		{
			stmt = makeCreatePartitionFunction(ctx->create_partition_function());
		}
		else if (ctx->drop_partition_function())
		{
			stmt = makeDropPartitionFunction(ctx->drop_partition_function());
		}
		else if (ctx->create_partition_scheme())
		{
			stmt = makeCreatePartitionScheme(ctx->create_partition_scheme());
		}
		else if (ctx->drop_partition_scheme())
		{
			stmt = makeDropPartitionScheme(ctx->drop_partition_scheme());
		}
		else
		{
			stmt = makeSQL(ctx);
		}
		graft(stmt, peekContainer());
		clear_rewritten_query_fragment();
	}

	void exitDdl_statement(TSqlParser::Ddl_statementContext *ctx) override
	{
		if (ctx->alter_authorization()) 
		{
			// Exit in case of Change DB owner
			return;
		}
		if (ctx->alter_database())
		{
			return;
		}
		if (ctx->create_fulltext_index())
		{
			clear_rewritten_query_fragment();
			return;
		}
		if (ctx->drop_fulltext_index())
		{
			clear_rewritten_query_fragment();
			return;
		}
		if (ctx->alter_index() && is_emulated_columnstore_alter_index(ctx->alter_index()))
		{
			clear_rewritten_query_fragment();
			return;
		}
		if (ctx->create_partition_function() || ctx->drop_partition_function()
			 || ctx->create_partition_scheme() || ctx->drop_partition_scheme())
		{
			return;
		}
		PLtsql_stmt_execsql *stmt = (PLtsql_stmt_execsql *) getPLtsql_fragment(ctx);
		Assert(stmt);
		// record that the stmt is ddl
	 	stmt->is_ddl = true;

		if (is_compiling_create_function())
		{
			/* T-SQL doesn't allow side-effecting operations in CREATE FUNCTION */
			throw PGErrorWrapperException(ERROR, ERRCODE_INVALID_FUNCTION_DEFINITION, "DDL cannot be used within a function", getLineAndPos(ctx));
		}


		bool nop = false;
		if (ctx->create_table())
			nop = post_process_create_table(ctx->create_table(), stmt, ctx);
		else if (ctx->alter_table())
			nop = post_process_alter_table(ctx->alter_table(), stmt, ctx);
		else if (ctx->create_index())
			nop = post_process_create_index(ctx->create_index(), stmt, ctx);
		else if (ctx->create_database())
			nop = post_process_create_database(ctx->create_database(), stmt, ctx);
		else if (ctx->create_type())
			nop = post_process_create_type(ctx->create_type(), stmt, ctx);
		else if (ctx->alter_fulltext_index())
		{
			ereport(WARNING,
					(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
					 errmsg("ALTER FULLTEXT INDEX statement will be ignored.")));
			nop = true;
		}

		if (nop)
		{
			make_nop((PLtsql_stmt *) stmt, peekContainer());
			return;
		}
		else
		{
			// post-processing of execsql stmt query
			PLtsql_expr_query_mutator mutator(stmt->sqlstmt, ctx);
			add_rewritten_query_fragment_to_mutator(&mutator);
			mutator.run();
		}
		clear_rewritten_query_fragment();
	}

    void exitCfl_statement(TSqlParser::Cfl_statementContext *ctx) override
    {
		PLtsql_expr *expr = nullptr;
		if (ctx->print_statement())
		{
			PLtsql_stmt_print *stmt = (PLtsql_stmt_print *) getPLtsql_fragment(ctx);
			expr = (PLtsql_expr *) linitial(stmt->exprs);
		}
		else if (ctx->raiseerror_statement() && 
			     ctx->raiseerror_statement()->raiseerror_msg() && 
			       (ctx->raiseerror_statement()->raiseerror_msg()->char_string() || 
			        ctx->raiseerror_statement()->raiseerror_msg()->local_id()
			       )
			    )			
		{
			PLtsql_stmt_raiserror *stmt = (PLtsql_stmt_raiserror *) getPLtsql_fragment(ctx);
			expr = (PLtsql_expr *) linitial(stmt->params);
		}
		else if (ctx->return_statement())
		{
			if (pltsql_curr_compile && pltsql_curr_compile->fn_prokind != PROKIND_PROCEDURE)
			{
				PLtsql_stmt_return *stmt = (PLtsql_stmt_return *) getPLtsql_fragment(ctx);
				expr = (PLtsql_expr *) stmt->expr;
			}
		}
		if (expr) 
		{
			PLtsql_expr_query_mutator mutator(expr, ctx);
			mutator.markSelectFragment(ctx);
			add_rewritten_query_fragment_to_mutator(&mutator);
			mutator.run();

			// remove the offsets for processed fragments
			selectFragmentOffsets.clear();
					
			clear_rewritten_query_fragment();
		}
	}
	
	void exitSecurity_statement(TSqlParser::Security_statementContext *ctx) override
	{
		if (ctx->grant_statement())
		{
			auto grant = ctx->grant_statement();
			if (!grant->permission_object() && grant->permissions())
			{
				for (auto perm : grant->permissions()->permission())
				{
					auto single_perm = perm->single_permission();
					if (single_perm->CONNECT())
					{
						clear_rewritten_query_fragment();
						return;
					}
				}
			}
			else if (grant->ON() && grant->permission_object() && grant->permission_object()->permission_object_type() && grant->permission_object()->permission_object_type()->SCHEMA())
			{
				if (grant->principals() && grant->permissions())
				{
					for (auto perm: grant->permissions()->permission())
					{
						auto single_perm = perm->single_permission();
						if (single_perm->CONNECT())
						{
							throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, format_errmsg("Incorrect syntax near '%s'.", ::getFullText(single_perm->CONNECT()).c_str()),  getLineAndPos(single_perm));
						}
						if (single_perm->EXECUTE()
							|| single_perm->EXEC()
							|| single_perm->SELECT()
							|| single_perm->INSERT()
							|| single_perm->UPDATE()
							|| single_perm->DELETE()
							|| single_perm->REFERENCES())
						{
							return;
						}
					}
				}
			}
		}
		else if (ctx->revoke_statement())
		{
			auto revoke = ctx->revoke_statement();
			if (!revoke->permission_object() && revoke->permissions())
			{
				for (auto perm : revoke->permissions()->permission())
				{
					auto single_perm = perm->single_permission();
					if (single_perm->CONNECT())
					{
						clear_rewritten_query_fragment();
						return;
					}
				}
			}

			else if (revoke->ON() && revoke->permission_object() && revoke->permission_object()->permission_object_type() && revoke->permission_object()->permission_object_type()->SCHEMA())
			{
				if (revoke->principals() && revoke->permissions())
				{
					for (auto perm: revoke->permissions()->permission())
					{
						auto single_perm = perm->single_permission();
						if (single_perm->CONNECT())
						{
							throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, format_errmsg("Incorrect syntax near '%s'.", ::getFullText(single_perm->CONNECT()).c_str()),  getLineAndPos(single_perm));
						}
						if (single_perm->EXECUTE()
							|| single_perm->EXEC()
							|| single_perm->SELECT()
							|| single_perm->INSERT()
							|| single_perm->UPDATE()
							|| single_perm->DELETE()
							|| single_perm->REFERENCES())
						{
							return;
						}
					}
				}
			}
		}

		PLtsql_stmt_execsql *stmt = (PLtsql_stmt_execsql *) getPLtsql_fragment(ctx);
		Assert(stmt);

		PLtsql_expr_query_mutator mutator(stmt->sqlstmt, ctx);
		add_rewritten_query_fragment_to_mutator(&mutator);
		mutator.run();
		clear_rewritten_query_fragment();
	}

	void enterAnother_statement(TSqlParser::Another_statementContext *ctx) override
	{
		// We've encountered an "another_statement" while descending the ANTLR
		// parse tree. "another_statement" is a grammar rule that matches DECLARE,
		// EXECUTE, cursor-related statements, conversation statements, and several
		// others (basically, statements that don't belong in some other category).
		//
		// Most of these statements will end up as PLtsql_stmt_execsql statements,
		// but a few (such as DECLARE and SET) require special handling.
		//
		// Please note that one "another_statement" may return a list of PLtsql_stmt
		// in case of DECLARE multiple variable with initializers at a time.
		std::vector<PLtsql_stmt *> result = makeAnother(ctx, *this);
		for (PLtsql_stmt *stmt : result)
			graft(stmt, peekContainer());

		clear_rewritten_query_fragment();
	}
	
	void exitWaitfor_statement(TSqlParser::Waitfor_statementContext *ctx) override
	{
		/* rewritten into CALL sys.bbf_waitfor(..), see makeWaitForStmt */
		PLtsql_stmt_execsql *stmt = (PLtsql_stmt_execsql *) getPLtsql_fragment(ctx);

		if (!stmt)
			return;

		std::string kind = ctx->DELAY() ? "DELAY" : "TIME";

		merge_replace(ctx->WAITFOR()->getSymbol()->getStartIndex(),
					  (ctx->DELAY() ? ctx->DELAY() : ctx->TIME())->getSymbol()->getStopIndex(),
					  ctx->WAITFOR()->getSymbol(), "CALL sys.bbf_waitfor('" + kind + "', ");
		merge_insert_at(ctx->expression()->getStop()->getStopIndex() + 1, ")", ctx);

		PLtsql_expr_query_mutator mutator(stmt->sqlstmt, ctx);
		add_rewritten_query_fragment_to_mutator(&mutator);
		mutator.run();
		clear_rewritten_query_fragment();
	}

	void exitAnother_statement(TSqlParser::Another_statementContext *ctx) override
	{	
		// currently, declare_cursor only need rewriting because it contains select statement
		if (ctx->cursor_statement() && ctx->cursor_statement()->declare_cursor())
		{
			PLtsql_stmt_decl_cursor *decl_cursor_stmt = (PLtsql_stmt_decl_cursor *) getPLtsql_fragment(ctx);
			post_process_declare_cursor_statement(decl_cursor_stmt, ctx->cursor_statement()->declare_cursor(), *this);
		}

		// Declare table type statement might need rewriting in column definition list.
		else if (ctx->declare_statement() && ctx->declare_statement()->table_type_definition())
		{
			PLtsql_stmt_decl_table *decl_table_stmt = (PLtsql_stmt_decl_table *) getPLtsql_fragment(ctx);
			post_process_declare_table_statement(decl_table_stmt, ctx->declare_statement()->table_type_definition());
		}

		else if (ctx->execute_statement())
		{
			PLtsql_stmt_exec *stmt = (PLtsql_stmt_exec *) getPLtsql_fragment(ctx);
			if (stmt->cmd_type == PLTSQL_STMT_EXEC)
			{
				PLtsql_expr_query_mutator mutator(stmt->expr, ctx);
				add_rewritten_query_fragment_to_mutator(&mutator); // move information of rewritten_query_fragment to mutator.
				mutator.run(); // expr->query will be rewitten here
			}
			else if (stmt->cmd_type == PLTSQL_STMT_EXEC_BATCH)
			{
				PLtsql_stmt_exec_batch *stmtExec = (PLtsql_stmt_exec_batch *) getPLtsql_fragment(ctx);
				PLtsql_expr_query_mutator mutator(stmtExec->expr, ctx);
				mutator.markSelectFragment(ctx);
				add_rewritten_query_fragment_to_mutator(&mutator);
				mutator.run();
			}
		}

		else if (ctx->set_statement() && ctx->set_statement()->expression())
		{
			// There should always be offsets for SET expressions
			Assert(selectFragmentOffsets.find(ctx->set_statement()) != selectFragmentOffsets.end());			
															
			PLtsql_stmt_assign *stmt = (PLtsql_stmt_assign *) getPLtsql_fragment(ctx->set_statement());
			PLtsql_expr_query_mutator mutator(stmt->expr, ctx->set_statement());
			mutator.markSelectFragment(ctx->set_statement());
			add_rewritten_query_fragment_to_mutator(&mutator); 
			mutator.run();
		}
		else if (ctx->set_statement() && 
			     ctx->set_statement()->set_special() && 
			     ctx->set_statement()->set_special()->constant_LOCAL_ID() && 
			     ctx->set_statement()->set_special()->constant_LOCAL_ID()->local_id())
		{
			PLtsql_stmt_execsql *stmt = (PLtsql_stmt_execsql *) getPLtsql_fragment(ctx->set_statement());	
			PLtsql_expr_query_mutator mutator(stmt->sqlstmt, ctx->set_statement());
			add_rewritten_query_fragment_to_mutator(&mutator); 
			mutator.run();
		}
				
		else if (ctx->declare_statement()) 
		{			
			if (ctx->declare_statement()->declare_local().size() > 0) 
			{
				// For each assignment to a @variable, a fragment was created (via makeInitializer).
				// There can be multiple declarations and assignments in a single DECLARE, and these are processed below.
				int i = 0;
				for (TSqlParser::Declare_localContext *d : ctx->declare_statement()->declare_local() ) 
				{
					i++;
					if (d->expression())
					{  
						ParserRuleContext *ctx_fragment = (ParserRuleContext *) ctx;			
						if (selectFragmentOffsets.find(d->expression()) != selectFragmentOffsets.end()) 
						{ 
							ctx_fragment = d->expression();
						}
								
						PLtsql_stmt_assign *stmt = (PLtsql_stmt_assign *) getPLtsql_fragment(ctx_fragment);
						PLtsql_expr_query_mutator mutator(stmt->expr, ctx_fragment);
						mutator.markSelectFragment(ctx_fragment);
						add_rewritten_query_fragment_to_mutator(&mutator);
						mutator.run(); 
					}
				}				
			}
		}
		else if (ctx->transaction_statement())
		{
			PLtsql_stmt_execsql *stmt = (PLtsql_stmt_execsql *) getPLtsql_fragment(ctx);
			PLtsql_expr_query_mutator mutator(stmt->sqlstmt, ctx);
			add_rewritten_query_fragment_to_mutator(&mutator);
			mutator.run();
		}

		// remove the offsets for processed fragments
		selectFragmentOffsets.clear();

		clear_rewritten_query_fragment();
	}

	// NB: similar code is in tsqlMutator
	void exitExecute_var_string(TSqlParser::Execute_var_stringContext *ctx) override
	{
		/* EXEC ('...' + @n) concatenates strings, so a number or date is made one; the operator + would add */
		auto	   *body = dynamic_cast<TSqlParser::Execute_bodyContext *>(ctx->parent);

		if (!ctx->local_id() || !body || body->execute_var_string().size() < 2)
			return;

		std::string name = ::getFullText(ctx);
		const char *lookup = downcase_truncate_identifier(name.c_str(), name.length(), true);
		PLtsql_nsitem *nse = pltsql_ns_lookup(pltsql_ns_top(), false, lookup, nullptr, nullptr, nullptr);

		if (!nse || nse->itemtype != PLTSQL_NSTYPE_VAR)
			return;

		PLtsql_var *var = (PLtsql_var *) pltsql_Datums[nse->itemno];

		if (var->dtype != PLTSQL_DTYPE_VAR)
			return;

		char		category = TypeCategory(getBaseType(var->datatype->typoid));

		/* NULL adds nothing */
		if (category == TYPCATEGORY_NUMERIC || category == TYPCATEGORY_DATETIME)
			rewritten_query_fragment.emplace(std::make_pair(ctx->start->getStartIndex(), std::make_pair(name, "COALESCE(CAST(" + name + " AS varchar(60)), '')")));
		else if (category == TYPCATEGORY_STRING)
			rewritten_query_fragment.emplace(std::make_pair(ctx->start->getStartIndex(), std::make_pair(name, "COALESCE(" + name + ", '')")));
	}

	void exitChar_string(TSqlParser::Char_stringContext *ctx) override
	{
		std::string str = getFullText(ctx);			

		if (str.front() == 'N')
		{
			// Temporarily remove the leading 'N' only locally here, to make the assertion on str.front() easy (below)
			str.erase(0, 1);	
		}

		if (str.front() == '"')
		{	
			Assert(str.back() == '"');
			
			// Change double-quoted string to single-quoted string:
			str = rewriteDoubleQuotedString(str);	
			size_t startPosition = ctx->start->getStartIndex();
			if (in_execute_body_batch_parameter) startPosition += fragment_EXEC_prefix.length(); // add length of prefix prepended internally for execute_body_batch  
			rewritten_query_fragment.emplace(std::make_pair(startPosition, std::make_pair(::getFullText(ctx), str)));
		}
		else
		{
			// This is a single-quoted string, no further action needed
			Assert(str.front() == '\'');
			Assert(str.back() == '\'');		    						
		}
	}

	void enterExecute_parameter(TSqlParser::Execute_parameterContext *ctx) override
	{
		if (in_execute_body_batch) in_execute_body_batch_parameter = true;
	}

	void exitExecute_parameter(TSqlParser::Execute_parameterContext *ctx) override
	{
		if (ctx->id())
		{
			// A stored procedure parameter which is parsed as a column name (= identifier)
			// is either an unquoted string, a double-quoted string, or a bracketed string.
			// For a procedure call parameter, a double-quoted string is interpreted 
			// as a string even with QUOTED_IDENTIFIER=ON.			
			std::string str = getFullText(ctx->id());
			size_t startPosition = ctx->id()->start->getStartIndex();		
			if (in_execute_body_batch_parameter) startPosition += fragment_EXEC_prefix.length(); // add length of prefix prepended internally for execute_body_batch			

			if (str.front() == '"')
			{
				Assert(str.back() == '"');
								
				// Change double-quoted string to single-quoted string
				str = rewriteDoubleQuotedString(str);		    	  	
				rewritten_query_fragment.emplace(std::make_pair(startPosition, std::make_pair(getFullText(ctx->id()), str)));										
			}		
			else if (str.front() == '\'')
			{
				// This is a single-quoted string, no further action needed	
				Assert(str.back() == '\'');		    						
			}
			else if (str.front() == '[') 
			{
				// When it's a bracketed identifier, remove the delimiters as T-SQL treats it as a string								
				Assert(str.back() == ']');

				// Temporarily turn this into a double-quoted string so that we can handle embedded quotes.
				// Since embedded double quotes inside a bracketed identifier are not escaped (as they would be in a 
				// double-quoted string), escape them first. We cannot just call rewriteDoubeQuotedString() since if we'd
				// have two adjacent double quotes, i.e. [a""b], this would then become [a"b] so we'd lose one quote.
				str = escapeDoubleQuotes(str);
				str = '"' + str.substr(1,str.length()-2) + '"';
				str = rewriteDoubleQuotedString(str);	
				rewritten_query_fragment.emplace(std::make_pair(startPosition, std::make_pair(getFullText(ctx->id()), str)));					
			}
			else 
			{
				// This is an unquoted string parameter which has been parsed as an identifier(column name).
				// Put quotes around it: even though it is an identifier in the ANTLR parse tree, it will be 
				// parsed as a string by the backend parser
				str = "'" + str + "'";
				rewritten_query_fragment.emplace(std::make_pair(startPosition, std::make_pair(getFullText(ctx->id()), str)));
			}
		}		
		if (in_execute_body_batch_parameter) in_execute_body_batch_parameter = false;
	}

    void enterCfl_statement(TSqlParser::Cfl_statementContext *ctx) override
    {
		// We ran into a control-of-flow (CFL) statement while descending the
		// ANTLR parse tree. CFL statements are things like BREAK, GOTO, IF,
		// WHILE, and others.
		//
		// In general, each CFL statement requires custom handling.  So we call
		// makeCfl() to create the appropriate PLtsql_stmt and then graft that
		// into the topmost container.
		graft(makeCfl(ctx, *this), peekContainer());

		clear_rewritten_query_fragment();
	}

	void enterDbcc_statement(TSqlParser::Dbcc_statementContext *ctx) override
	{
		if (ctx->CHECKIDENT())
        		graft(makeDbccCheckidentStatement(ctx), peekContainer());
		else if (ctx->dbcc_command() && ctx->dbcc_command()->OPENTRAN())
			graft(makeDbccOpentranStatement(ctx), peekContainer());
		else if (is_dbcc_sqlperf_logspace(ctx))
			graft(makeDbccLogspaceStatement(ctx), peekContainer());

		clear_rewritten_query_fragment();
	}

	void exitDbcc_statement(TSqlParser::Dbcc_statementContext *ctx) override
	{
		// TO-DO
	}

	void exitExecute_statement_arg_named(TSqlParser::Execute_statement_arg_namedContext *ctx) override
	{
		// Look for named arguments with an @@variable with no preceding whitespace, i.e. 'exec myproc @p=@@spid'
		Assert(ctx->EQUAL());
		Assert(ctx->execute_parameter());
		size_t startPosition = ctx->execute_parameter()->start->getStartIndex();
		if ((startPosition - ctx->EQUAL()->getSymbol()->getStopIndex()) == 1)
		{
			std::string var = getFullText(ctx->execute_parameter());
				
			// The subsequent expression must be a variable starting with '@@'
			if (var.front() == '@') 
			{
				if (var.at(1) == '@') 
				{
					// Insert a space before the variable name
					if (in_execute_body_batch) startPosition += fragment_EXEC_prefix.length(); // add length of prefix prepended internally for execute_body_batch
					rewritten_query_fragment.emplace(std::make_pair(startPosition, std::make_pair(var, " "+var)));
				}
			}
		}
	}

	void exitOrder_by_clause(TSqlParser::Order_by_clauseContext *ctx) override
	{
		handleOrderByOffsetFetch(ctx);
	}

	void exitTRIM(TSqlParser::TRIMContext *ctx) override
	{
		rewrite_function_trim_to_sys_trim(ctx);
	}
  
	// NB: the following are copied in tsqlMutator
	void exitColumn_def_table_constraints(TSqlParser::Column_def_table_constraintsContext *ctx)
	{
		handleTableConstraintWithoutComma(ctx);
	}
	void exitConstant(TSqlParser::ConstantContext *ctx) override
	{	
		// Check for floating-point number without exponent
		handleFloatWithoutExponent(ctx);
	}
	void exitPredicate(TSqlParser::PredicateContext *ctx) override
	{
		// Check for comparison operators directly followed by an '@@' variable, like =@@
		handleAtAtVarInPredicate(ctx);
	}	
	void exitUnary_op_expr(TSqlParser::Unary_op_exprContext *ctx) override
	{
		handleBitNotOperator(ctx);
	}		
	void exitPlus_minus_bit_expr(TSqlParser::Plus_minus_bit_exprContext *ctx) override
	{
		handleBitOperators(ctx);
	}
	void exitMult_div_percent_expr(TSqlParser::Mult_div_percent_exprContext *ctx) override
	{
		handleModuloOperator(ctx);
	}

	//////////////////////////////////////////////////////////////////////////////
	// Special handling of non-statement context
	//////////////////////////////////////////////////////////////////////////////
	void enterLocal_id(TSqlParser::Local_idContext *ctx) override
	{
		std::string local_id_str = getFullText(ctx);
		if (local_id_str.length() > 2 && local_id_str[0] == '@' && local_id_str[1] == '@')
		{
			// Starting with '@@': this is a T-SQL global variable; these are handled separately
			return;
		}

		// Keep start position of the <local_id> to add quotes around the vriable name later
		if (ctx->start)
		{
			local_id_positions.emplace(std::make_pair(ctx->start->getStartIndex(), local_id_str));
		}
	}

	void exitLocal_id(TSqlParser::Local_idContext *ctx) override
	{
		handleLocal_id(ctx, in_create_or_alter_procedure || in_create_or_alter_trigger);
	}
	
	void exitFull_object_name(TSqlParser::Full_object_nameContext *ctx) override
	{
		if (ctx && (ctx->DOT().size() <= 2) && ctx->schema)
		{
			schema_name = stripQuoteFromId(ctx->schema);
		}

		// The flag setSysSchema is used exclusively in case of rewriting a cross-DB catalog reference
		// that uses 'dbo' as schema: this puts 'sys' in tsqlBuilder::schema_name, which ends up
		// in (PLtsql_stmt_execsql *stmt)->schema_name; this is required for correct resolution
		// of the catalog reference at run time.
		setSysSchema = false;
		tsqlCommonMutator::exitFull_object_name(ctx);
		// When server is specified, the query is handed off to openquery_internal()
		if (ctx && (!ctx->server))
		{
			// 3 dots: cover the leading-dot case '.dbname.schema.object'
			if (ctx && (ctx->DOT().size() <= 3) && ctx->database)
			{
				db_name = stripQuoteFromId(ctx->database);

				if (!string_matches(db_name.c_str(), get_cur_db_name()))
					is_cross_db = true;

				if (setSysSchema)
					schema_name = "sys";
			}
		}
	}

	void exitTable_name(TSqlParser::Table_nameContext *ctx) override
	{
		tsqlCommonMutator::exitTable_name(ctx);
		if (ctx && ctx->database)
		{
			db_name = stripQuoteFromId(ctx->database);

			if (!string_matches(db_name.c_str(), get_cur_db_name()))
				is_cross_db = true;
		}
	}

	void exitFull_column_name(TSqlParser::Full_column_nameContext *ctx) override
	{
		handleFullColumnNameCtx(ctx);

		if (in_func_body_return_select_body) 
		{
			if (ctx->DOT().empty())
			{
				std::string local_id_str = getFullText(ctx);
				if (isDelimitedAtAtUserVarName(local_id_str)) {
					// We're in the RETURN clause of an ITVF, and any variables names @@var or @var# will be delimited at this point.
					// Downstream these need to be temporarily replaced with CAST(NULL as <type>), and to make that work we need
					// to record their positions here. 
					local_id_positions_atatuservar.emplace(std::make_pair(ctx->start->getStartIndex(), local_id_str));
				}
			}
		}
	}

	/* We are adding handling for CLR_UDT Types in:
	 * tsqlBuilder: for cases other than inside CREATE/ALTER View, Procedure, Function
	 */
	void exitClr_udt_func_call(TSqlParser::Clr_udt_func_callContext *ctx) override
	{
		handleClrUdtFuncCall(ctx);
	}

	//////////////////////////////////////////////////////////////////////////////
	// function/procedure call analysis
	//////////////////////////////////////////////////////////////////////////////

	void exitFunction_call(TSqlParser::Function_callContext *ctx) override
	{
		if (ctx->NEXT() && ctx->full_object_name())
		{
			TSqlParser::Full_object_nameContext *fctx = (TSqlParser::Full_object_nameContext *) ctx->full_object_name();
			std::string seq_name = ::getFullText(fctx);
			std::string nextval_string = "nextval('" + seq_name + "')";
			if (fctx->schema)
			{
				TSqlParser::IdContext *dctx = fctx->database;
				TSqlParser::IdContext *sctx = fctx->schema;
				TSqlParser::IdContext *octx = fctx->object_name;
				char *database;
				char *schema;

				if(dctx)
					database = pstrdup(stripQuoteFromId(dctx).c_str());
				else
					database = get_cur_db_name();

				schema = get_physical_schema_name(database, stripQuoteFromId(sctx).c_str());

				if(strcmp(schema, "") == 0)
					nextval_string = "nextval('" + ::stripQuoteFromId(octx) + "')";
				else
					// Need to directly use the backend schema name since nextval is a postgres function
					nextval_string = "nextval('" + std::string(schema) + '.' + ::stripQuoteFromId(octx) + "')";

				pfree(database);
			}

			rewritten_query_fragment.emplace(std::make_pair(ctx->NEXT()->getSymbol()->getStartIndex(), std::make_pair(::getFullText(ctx->NEXT()), "")));
			rewritten_query_fragment.emplace(std::make_pair(ctx->VALUE()->getSymbol()->getStartIndex(), std::make_pair(::getFullText(ctx->VALUE()), "")));
			rewritten_query_fragment.emplace(std::make_pair(ctx->FOR()->getSymbol()->getStartIndex(), std::make_pair(::getFullText(ctx->FOR()), "")));
			rewritten_query_fragment.emplace(std::make_pair(ctx->full_object_name()->start->getStartIndex(), std::make_pair(::getFullText(ctx->full_object_name()), nextval_string)));
		}
		if (ctx->analytic_windowed_function())
		{
			auto actx = ctx->analytic_windowed_function();
			Assert(actx);

			if (actx->PERCENTILE_CONT() || actx->PERCENTILE_DISC())
			{
				if (actx->over_clause())
				{
					std::string funcName = actx->PERCENTILE_CONT() ? ::getFullText(actx->PERCENTILE_CONT()) : ::getFullText(actx->PERCENTILE_DISC());

					if (actx->over_clause()->row_or_range_clause())
						throw PGErrorWrapperException(ERROR, ERRCODE_INVALID_PARAMETER_VALUE, format_errmsg("%s cannot have a window frame", funcName.c_str()), getLineAndPos(actx->over_clause()->row_or_range_clause()));
					else if (actx->over_clause()->order_by_clause())
						throw PGErrorWrapperException(ERROR, ERRCODE_INVALID_PARAMETER_VALUE, format_errmsg("%s cannot have ORDER BY in OVER clause", funcName.c_str()), getLineAndPos(actx->over_clause()->order_by_clause()));
				}
			}
		}

		if (ctx->built_in_functions())
		{
			auto bctx = ctx->built_in_functions();

			/* Re-write system_user to sys.system_user(). */
			if (bctx->bif_no_brackets && bctx->SYSTEM_USER())
				rewritten_query_fragment.emplace(std::make_pair(bctx->bif_no_brackets->getStartIndex(), std::make_pair(::getFullText(bctx->SYSTEM_USER()), "sys.system_user()")));

			/* Re-write session_user to sys.session_user(). */
			if (bctx->bif_no_brackets && bctx->SESSION_USER())
				rewritten_query_fragment.emplace(std::make_pair(bctx->bif_no_brackets->getStartIndex(), std::make_pair(::getFullText(bctx->SESSION_USER()), "sys.session_user()")));
		}

		tsqlCommonMutator::exitFunction_call(ctx);
	}

	//////////////////////////////////////////////////////////////////////////////
	// statement analysis
	//////////////////////////////////////////////////////////////////////////////

	void enterQuery_specification(TSqlParser::Query_specificationContext *ctx) override
	{
		has_identity_function = false;
	}

	void exitOrder_by_expression(TSqlParser::Order_by_expressionContext *ctx) override
	{
		/*
		 * If there are multiple Order by clauses then we do not need to append
		 * NULLS LAST since cummulative order bys do not choose an index scan.
		 */
		if (!(ctx->parent && ((TSqlParser::Order_by_clauseContext *)ctx->parent)->order_bys.size() == 1))
			return;
		/*
		 * If the order by clause expression has a vector operator then we need to append
		 * NULLS LAST as the sort option such that vector index types can be chosen. This
		 * is done because the TSQL ordering is NULLS FIRST but for PG it's the opposite
		 * and the order does not matter for bit indexes.
		 */
		if (statementMutator && ctx->expression() && ((TSqlParser::Vector_exprContext *) ctx->expression())->vector_operator())
		{
			PLtsql_expr_query_mutator *mutator = statementMutator.get();
			if (ctx->ASC())
			{
				mutator->add(ctx->ASC()->getSymbol()->getStopIndex()+1, "", " NULLS LAST");
			}
			else if (ctx->DESC())
			{
				mutator->add(ctx->DESC()->getSymbol()->getStopIndex()+1, "", " NULLS LAST");
			}
			else
			{
				mutator->add(ctx->expression()->stop->getStopIndex()+1, "", " NULLS LAST");
			}
		}
	}

	void exitQuery_specification(TSqlParser::Query_specificationContext *ctx) override
	{
		// if select doesnt contains into but it contains identity we should throw error
		if(has_identity_function && !ctx->INTO()){
			throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, "The IDENTITY function can only be used when the SELECT statement has an INTO clause.", getLineAndPos(ctx));
		}
		has_identity_function = false;
		if (statementMutator)
			process_query_specification(ctx, statementMutator.get(), true);
	}

	void exitDrop_relational_or_xml_or_spatial_index(TSqlParser::Drop_relational_or_xml_or_spatial_indexContext *ctx) override
	{
		/* 
		 * Rewrite 'DROP INDEX index_name ON schema.table' as 'DROP INDEX index_name ON table SCHEMA schema'
		 * Note that using a 3-part or 4-part table name is not currently supported and has already been intercepted at this point.
		 */
		Assert(ctx->full_object_name());
		if (ctx->full_object_name()->schema)
		{
			std::string str = getFullText(ctx->full_object_name());				
			size_t startPosition = ctx->full_object_name()->start->getStartIndex();
			std::string tbName = getFullText(ctx->full_object_name()->object_name);	
			std::string schemaName = " SCHEMA " +getFullText(ctx->full_object_name()->schema);	
			rewritten_query_fragment.emplace(std::make_pair(startPosition, std::make_pair(str, tbName+schemaName)));		
		}
	}

	void exitDrop_backward_compatible_index(TSqlParser::Drop_backward_compatible_indexContext *ctx) override
	{
		/*
		 * Rewrite 'DROP INDEX [schema.]table.index_name' as 'DROP INDEX index_name ON table [ SCHEMA schema ]'
		 */
		std::string str = getFullText(ctx);
		size_t startPosition = ctx->start->getStartIndex();
		std::string ixName = getFullText(ctx->index_name);
		std::string tbName = getFullText(ctx->table_or_view_name);
		std::string schemaName = "";
		if (ctx->owner_name) {
			schemaName = " SCHEMA " +getFullText(ctx->owner_name);
		}
		rewritten_query_fragment.emplace(std::make_pair(startPosition, std::make_pair(str, ixName+" ON "+tbName+schemaName)));
	}

	//////////////////////////////////////////////////////////////////////////////
	// Special handling of ITVF
	//////////////////////////////////////////////////////////////////////////////
	void enterFunc_body_return_select_body(TSqlParser::Func_body_return_select_bodyContext *ctx) override
	{
		// prepare rewriting
		clear_rewritten_query_fragment();
		local_id_positions_atatuservar.clear();
		in_func_body_return_select_body = true;
	}

	void exitFunc_body_return_select_body(TSqlParser::Func_body_return_select_bodyContext *ctx) override
	{
		handleITVFBody(ctx);
		clear_rewritten_query_fragment();
		local_id_positions_atatuservar.clear();
		in_func_body_return_select_body = false;
	}

	void enterExecute_body_batch(TSqlParser::Execute_body_batchContext *ctx) override
	{
		in_execute_body_batch = true;
		PLtsql_stmt *stmt = makeExecBodyBatch(ctx);
		attachPLtsql_fragment(ctx, stmt);
		graft(stmt, peekContainer());
		clear_rewritten_query_fragment();
	}
		
	void exitExecute_body_batch(TSqlParser::Execute_body_batchContext *ctx) override
	{
		in_execute_body_batch = false;
		PLtsql_stmt_exec *stmt = (PLtsql_stmt_exec *) getPLtsql_fragment(ctx);
		PLtsql_expr_query_mutator mutator(stmt->expr, ctx);
		add_rewritten_query_fragment_to_mutator(&mutator); 
		mutator.run();
		clear_rewritten_query_fragment();
	}

	PLtsql_expr *rewrite_if_condition(TSqlParser::Search_conditionContext *ctx, PLtsql_expr *expr)
	{
		if (!expr)
			expr = makeTsqlExpr(ctx, false);
		if (statementMutator)
		{
			add_rewritten_query_fragment_to_mutator(statementMutator.get());
			statementMutator->run();
			statementMutator = nullptr;
		}
		else
		{
			PLtsql_expr_query_mutator mutator(expr, ctx);
			add_rewritten_query_fragment_to_mutator(&mutator);
			mutator.run();
		}
		clear_rewritten_query_fragment();

		/* Now we can prepend SELECT to rewritten search_condition */
		expr->query = pstrdup((std::string("SELECT ") + std::string(expr->query)).c_str());
		return expr;
	}

	void enterSearch_condition(TSqlParser::Search_conditionContext *ctx) override
	{
		if (((TSqlParser::Cfl_statementContext *) ctx->parent->parent)->if_statement())
		{
			PLtsql_stmt_if *fragment = (PLtsql_stmt_if *) getPLtsql_fragment(ctx->parent->parent);
			fragment->cond = makeTsqlExpr(ctx, false);
			clear_rewritten_query_fragment();
			statementMutator = std::make_unique<PLtsql_expr_query_mutator>(fragment->cond, ctx);
		}
	}

	void exitSearch_condition(TSqlParser::Search_conditionContext *ctx) override
	{
		if (!ctx->parent || !ctx->parent->parent)
			return;

		if (((TSqlParser::Cfl_statementContext *) ctx->parent->parent)->if_statement())
		{
			PLtsql_stmt_if *fragment = (PLtsql_stmt_if *) getPLtsql_fragment(ctx->parent->parent);
			fragment->cond = rewrite_if_condition(ctx, fragment->cond);
		}
		else if (((TSqlParser::Cfl_statementContext *) ctx->parent->parent)->while_statement())
		{
			PLtsql_stmt_while *fragment = (PLtsql_stmt_while *) getPLtsql_fragment(ctx->parent->parent);
			fragment->cond = rewrite_if_condition(ctx, fragment->cond);
		}
	}
};

////////////////////////////////////////////////////////////////////////////////
// tsqlMutator
//
//  This listener class can mutate the parse tree (or input stream) before
//  the tsqlBuilder gets a chance to traverse the tree.  We use this class
//  to, for example, change the name of a function that appears in the given
//  source code.


class tsqlMutator : public TSqlParserBaseListener
{
public:		
	const std::vector<std::string> &ruleNames;
	MyInputStream &stream;
	bool in_procedure_parameter = false;
	bool in_procedure_parameter_id = false;
	bool in_func_body_return_select_body = false;
	bool in_create_or_alter_procedure = false;
	bool in_create_or_alter_trigger = false;

	std::vector<int> double_quota_places;

    explicit tsqlMutator(const std::vector<std::string> &rules, MyInputStream &s)
        : ruleNames(rules), stream(s)
    {
    }

private:
    void handleCharNcharTypeRename(const std::string &procNameStr, TSqlParser::IdContext *proc, 
				TSqlParser::IdContext *schema)
    {

	int startIndex = proc->start->getStartIndex();
	std::string alias;
	std::string formattedName;

	if (pg_strcasecmp(procNameStr.c_str(), "char") == 0)
		alias = "cht_";
	else if (pg_strcasecmp(procNameStr.c_str(), "nchar") == 0)
		alias = "ncht_";

	if(schema && pg_strcasecmp(stripQuoteFromId(schema).c_str(), "sys") != 0)
		return;

	if (proc->DOUBLE_QUOTE_ID())
		formattedName = "\"" + alias + "\"";
	else if (proc->SQUARE_BRACKET_ID())
		formattedName = "[" + alias + "]";
	else
		formattedName = alias;

	stream.setText(startIndex, formattedName.c_str());
    }

public:
    void enterFunc_proc_name_schema(TSqlParser::Func_proc_name_schemaContext *ctx) override
    {	
	// We are looking at a function name; it may be a function call, or a
	// DROP function statement, or some other reference.
	//
	// If the function is named "char", change it to " chr" since 
	// "char" is a data type name in PostgreSQL

	TSqlParser::IdContext *proc = ctx->procedure;
	TSqlParser::IdContext *schema = ctx->schema;

	//  According to the grammar, an id can be any of the following:
	//
    //  id
	//	: ID
	//	| DOUBLE_QUOTE_ID
	//	| SQUARE_BRACKET_ID
	//	| keyword
	//	| id colon_colon id
	//
	//  We only translate CHAR to CHR for ID, DOUBLE_QUOTE_ID, or SQUARE_BRACKET_ID
	//  tokens.  CHAR is not a keyword so we just ignore that token type.  The last
	//  rule (id colon_colon id) looks like it might be a call to a type method; we
	//  ignore those as well.
	
	if (proc->keyword())
	    return;
	
	std::string procNameStr = getIDName(proc->DOUBLE_QUOTE_ID(), proc->SQUARE_BRACKET_ID(), proc->ID());

	if (pg_strcasecmp(procNameStr.c_str(), "char") == 0 || pg_strcasecmp(procNameStr.c_str(), "nchar") == 0)
	{
		handleCharNcharTypeRename(procNameStr, proc, schema);
	}
    }	
    
	std::string
	getNodeDesc(ParseTree *t)
	{
		std::string result = Trees::getNodeText(t, this->ruleNames);
		return result;
	}

	void enterCreate_or_alter_procedure(TSqlParser::Create_or_alter_procedureContext *ctx) override {
		in_create_or_alter_procedure = true;
	}

	void exitCreate_or_alter_procedure(TSqlParser::Create_or_alter_procedureContext *ctx) override {
		in_create_or_alter_procedure = false;
	}
	
	void enterCreate_or_alter_trigger(TSqlParser::Create_or_alter_triggerContext *ctx) override {
		in_create_or_alter_trigger = true;
	}

	void exitCreate_or_alter_trigger(TSqlParser::Create_or_alter_triggerContext *ctx) override {
		in_create_or_alter_trigger = false;
	}

	void enterComparison_operator(TSqlParser::Comparison_operatorContext *ctx) override
	{
		// Handle multiple cases:
		// - 2-char comparison operators containing whitespace, i.e. '! =', '< >', etc.
		// - operators !< and !> (which may also contains whitespace), convert to >= and <= 
		std::string str = getFullText(ctx);
		std::string operator_final = "";			
		int fill = 0;

		if (str.length() > 2)
		{
			// This operator contains whitespace, remove it	        
			for(size_t i = 0; i < str.length(); i++) 
			{
			    if (!isspace(str[i])) 
			    	operator_final += str[i];
			}	   
			fill = str.length() - operator_final.length();			
		}

		// Handle !> and !< operators by converting to <= and >=
		if      (pg_strncasecmp(str.c_str(),            "!<", 2) == 0) operator_final = ">=";
		else if (pg_strncasecmp(operator_final.c_str(), "!<", 2) == 0) operator_final = ">=";
		else if (pg_strncasecmp(str.c_str(),            "!>", 2) == 0) operator_final = "<=";
		else if (pg_strncasecmp(operator_final.c_str(), "!>", 2) == 0) operator_final = "<=";
						
		// Fill with spaces until original length 
		operator_final.append(fill, ' ');  
			
		if (operator_final.length() > 0)
		{
			stream.setText(ctx->start->getStartIndex(), operator_final.c_str());
		}
	}

	// Tree listener overrides		
	void enterEveryRule(ParserRuleContext *ctx) override
	{
		std::string desc{getNodeDesc(ctx)};

		if (pltsql_enable_antlr_detailed_log)
			std::cout << "+entering (tsqlMutator)" << (void *) ctx << "[" << desc << "]" << std::endl;
	}

	void exitEveryRule(ParserRuleContext *ctx) override
	{
		std::string desc{getNodeDesc(ctx)};

		if (pltsql_enable_antlr_detailed_log)
			std::cout << "-leaving (tsqlMutator)" << (void *) ctx << "[" << desc << "]" << std::endl;
	}

	void enterFunc_body_return_select_body(TSqlParser::Func_body_return_select_bodyContext *ctx) override
	{
		in_func_body_return_select_body = true;
	}
	
	void exitFunc_body_return_select_body(TSqlParser::Func_body_return_select_bodyContext *ctx) override
	{
		in_func_body_return_select_body = false;
	}

  void enterFunc_proc_name_server_database_schema(TSqlParser::Func_proc_name_server_database_schemaContext *ctx) override
  {
	// We are looking at a function name; it may be a function call, or a
	// DROP function statement, or some other reference.
	//
	// If the function is named "char", change it to " chr" since 
	// "char" is a data type name in PostgreSQL

	TSqlParser::IdContext *proc = ctx->procedure;
	TSqlParser::IdContext *schema = ctx->schema;
	
	// if the func name contains colon_colon, it must begin with it. see grammar
    if (ctx->colon_colon())
    {
        // Treat ::func() as func()
        stream.setText(ctx->start->getStartIndex(), "  ");
    }

	// See the commment in enterFunc_proc_name_schema() for an explanation of this code
	
	if (proc->keyword())
	    return;
	
	std::string procNameStr = getIDName(proc->DOUBLE_QUOTE_ID(), proc->SQUARE_BRACKET_ID(), proc->ID());

	if (pg_strcasecmp(procNameStr.c_str(), "char") == 0 || pg_strcasecmp(procNameStr.c_str(), "nchar") == 0)
	{
		handleCharNcharTypeRename(procNameStr, proc, schema);
	}
    }

    // When a user exports an MSSQL application using a tool such as SSMS,
    // all type names are delimited by square brackets ([INT]). That forces
    // Postgres to compare the type name in a case-sensitive manner. Since
    // we don't have a type named INT (or Int, or iNT, ...), we throw a
    // "type name unknown" error when trying to use those delimited identifier.
    //
    // We know that no standard type names require delimited identifiers so
    // we strip off the delimiters here. This transforms [INT] to INT, which
    // is no longer delimited and will perform as a case-insensitive identifier.

    void enterData_type(TSqlParser::Data_typeContext *ctx) override
    {
	TSqlParser::Simple_nameContext *nameContext;

	// Make sure that we only adjust type names that match
	// the ext_type and unscaled_type parser rules
	
	if (ctx->ext_type)
	    nameContext = ctx->ext_type;
	else if (ctx->unscaled_type)
	    nameContext = ctx->unscaled_type;
	else
	    return;

	TSqlParser::IdContext *name = nameContext->name;

	if (name)
	{
	    tree::TerminalNode *terminal;

	    // And then remove the delimiters for double-quoted
	    // and square-bracketed names
	    
	    if (name->DOUBLE_QUOTE_ID())
		terminal = name->DOUBLE_QUOTE_ID();
	    else if (name->SQUARE_BRACKET_ID())
		terminal = name->SQUARE_BRACKET_ID();
	    else
		return;
	    
	    std::string str = terminal->getSymbol()->getText();

	    Assert(str.front() == '[' || str.front() == '"');
	    Assert(str.back() == ']' || str.back() == '"');
	    
	    str.front() = ' ';
	    str.back() = ' ';

	    stream.setText(name->start->getStartIndex(), str.c_str());
	}
    }

	void exitFunction_call(TSqlParser::Function_callContext *ctx) override
	{
		if (ctx->func_proc_name_server_database_schema())
		{
			auto fpnsds = ctx->func_proc_name_server_database_schema();

			if (fpnsds->DOT().empty() && fpnsds->id().back()->keyword()) /* built-in functions */
			{
				auto id = fpnsds->id().back();

				if (id->keyword()->SUBSTRING()) /* SUBSTRING */
				{
					if (ctx->function_arg_list() && !ctx->function_arg_list()->expression().empty())
					{
						auto first_arg = ctx->function_arg_list()->expression().front();
						if (dynamic_cast<TSqlParser::Constant_exprContext*>(first_arg) && static_cast<TSqlParser::Constant_exprContext*>(first_arg)->constant()->NULL_P())
							ereport(ERROR, (errcode(ERRCODE_SUBSTRING_ERROR), errmsg("Argument data type NULL is invalid for argument 1 of substring function")));
					}
				}
			}
		}
	}	

	void enterProcedure_param(TSqlParser::Procedure_paramContext *ctx) override
	{
		if (ctx->expression()) {
			in_procedure_parameter = true;
		}

		CheckDeclareAtAtGlobalVarName(getFullText(ctx->local_id()), getLineNo(ctx));
	}

	void enterFull_column_name(TSqlParser::Full_column_nameContext *ctx) override
	{
		if (in_procedure_parameter) {
			in_procedure_parameter_id = true;
		}
	}

	void exitLocal_id(TSqlParser::Local_idContext *ctx) override
	{
		handleLocal_id(ctx, in_create_or_alter_procedure || in_create_or_alter_trigger);
	}

	void exitFunc_body_returns_scalar(TSqlParser::Func_body_returns_scalarContext *ctx) override
	{
		// If no AS keyword is specified, insert it prior to the BEGIN keyword.
		// This only applies to scalar functions; for other function types, the optional AS keyword 
		// is already supported.
		// Formally, this fix is required only for all Babelfish-defined function result datatypes such as
		// TINYINT, but for simplicity it's done for all data types.
		if (!ctx->AS() && ctx->BEGIN())
		{	
			std::string b = getFullText(ctx->BEGIN());
			size_t startPosition = ctx->BEGIN()->getSymbol()->getStartIndex();
			rewritten_query_fragment.emplace(std::make_pair(startPosition, std::make_pair(b, "AS "+b)));	
		}
	}

	void exitProcedure_param(TSqlParser::Procedure_paramContext *ctx) override
	{
		in_procedure_parameter = false;
		in_procedure_parameter_id = false;

		// Look for parameter defaults that use an @@variable with no preceding whitespace
		if (ctx->EQUAL())
		{
			// The '=' char must be followed immediately by the variable without any character in between
			Assert(ctx->expression());			
			size_t startPosition = ctx->expression()->start->getStartIndex();
			if ((startPosition - ctx->EQUAL()->getSymbol()->getStopIndex()) == 1)
			{
				std::string var = getFullText(ctx->expression());
				// The subsequent default expression must be a variable starting with '@@'
				if (var.front() == '@') 
				{
					if (var.at(1) == '@') 
					{
						// Insert a space before the default variable name
						rewritten_query_fragment.emplace(std::make_pair(startPosition, std::make_pair(var, " "+var)));
					}
				}
			}
		}
	}

	void exitId(TSqlParser::IdContext *ctx) override
	{
		if (in_procedure_parameter_id)
		{
			// This is a string parameter default which has been parsed as an identifier.
			// Put quotes around it: even though it is an identifier in the ANTLR parse tree, it will then be 
			// parsed as a string by the backend parser
			std::string str = getFullText(ctx);
				
			// When it's a bracketed identifier, remove the delimiters as T-SQL treats it as a string
			// When it's a quoted identifier, T-SQL also treats it as a string independent of the QUOTED_IDENTIFIER setting
			// (as we get here, it means QUOTED_IDENTIFIER=ON)
			// When it none of the above, it is an unquoted string 
			if (str.front() == '[') {
				Assert(str.back() == ']');

				// Temporarily turn this into a double-quoted string so that we can handle embedded quotes.
				// Since embedded double quotes inside a bracketed identifier are not escaped (as they would be in a 
				// double-quoted string), escape them first. We cannot just call rewriteDoubeQuotedString() since if we'd
				// have two adjacent double quotes, i.e. [a""b], this would then become [a"b] so we'd lose one quote.
				str = escapeDoubleQuotes(str);
				str = '"' + str.substr(1,str.length()-2) + '"';
				str = rewriteDoubleQuotedString(str);
			}
			else if (str.front() == '"') {
				Assert(str.back() == '"');
				str = rewriteDoubleQuotedString(str);
			}
			else {
				// Unquoted string, add quotes: there cannot be any quotes in the string otherwise it would 
				// not have been parsed as an identifier
				str = "'" + str + "'";
			}

			rewritten_query_fragment.emplace(std::make_pair(ctx->start->getStartIndex(), std::make_pair(getFullText(ctx), str)));
		}
	}

	void enterChar_string(TSqlParser::Char_stringContext *ctx) override
	{
		std::string str = getFullText(ctx);
		if ((str.front() == '"') && (str.back() == '"') && (str.length() == 2))
		{
			// This means we have a double-quoted empty, zero-length string. The PG equivalent is a zero-length 
			// single-quoted string.
			// Whenever we reference a double-quoted empty string inside the body of a T-SQL procedure, function or trigger,
			// this is passed onto the PG backend where PG interprets double-quoted items as delimited identifiers. 
			// However those cannot be zero-length, so an error is then raised.
			// By changing any double-quoted empty string to a single-quoted empty string we address this use case here.
			// This also addresses any references outside those objects; those would otherwise have been rewritten as a
			// single-quoted string by rewriteDoubleQuotedString() in the exitChar_string() functions, but doing it 
			// here preempts that and removes potential complexity from the rewriting in the mutator. 
			stream.setText(ctx->start->getStartIndex(), "''");	
		}		
	}
	
	// NB: similar code is in tsqlBuilder
	void exitChar_string(TSqlParser::Char_stringContext *ctx) override
	{
		if (in_procedure_parameter)
		{
			std::string str = getFullText(ctx);
			if (str.front() == 'N')
			{
				// This is only to make the assertion on str.front() easy (below)
				str.erase(0, 1);	
			}
						
			if (str.front() == '\'') 
			{
				// This is a single-quoted string used as parameter default: no further action needed
				Assert(str.back() == '\'');
			}
			else
			{
				// This is a double-quoted string used as parameter default.
				// (as we get here, it means QUOTED_IDENTIFIER=OFF)	
				
				Assert(str.front() == '"');
				Assert(str.back() == '"');
				
				// Change to PG-compatible single-quoted string
				str = rewriteDoubleQuotedString(str);
				rewritten_query_fragment.emplace(std::make_pair(ctx->start->getStartIndex(), std::make_pair(getFullText(ctx), str)));
			}
		}
	}

	// NB: the following are copied in tsqlBuilder
	void exitColumn_def_table_constraints(TSqlParser::Column_def_table_constraintsContext *ctx)
	{
		handleTableConstraintWithoutComma(ctx);
  }
	void exitConstant(TSqlParser::ConstantContext *ctx) override
	{
		// Check for floating-point number without exponent
		handleFloatWithoutExponent(ctx);
	}
	void exitPredicate(TSqlParser::PredicateContext *ctx) override
	{
		// Check for comparison operators directly followed by an '@@' variable, like =@@
		handleAtAtVarInPredicate(ctx);
	}	

	void exitPlus_minus_bit_expr(TSqlParser::Plus_minus_bit_exprContext *ctx) override
	{
		handleBitOperators(ctx);
	}
	void exitMult_div_percent_expr(TSqlParser::Mult_div_percent_exprContext *ctx) override
	{
		handleModuloOperator(ctx);
	}
	
	void enterUnary_op_expr(TSqlParser::Unary_op_exprContext *ctx) override
	{
		/* 
		 * The T-SQL grammar allows an arbitrary number of unary '+' operators to precede an expression, 
		 * but PG only supports that for numeric expressions. For string expressions, such a '+' will raise an error in PG.
		 * In SQL this shows as redundant operators, for example for concatenation: SELECT 'a' ++ 'b'. Expressions
		 * such as +++(+++@v)) are also valid syntax according to the T-SQL grammar even though they look unusual.
		 * Here we remove such unary '+' operators, which are redundant anyway. 
		 * However we do not touch numeric constants (e.g. +123) since the '+', although still redundant, may
		 * have been included for code clarity (e.g. +123 as opposed to -123).
		 */
		std::string op = getFullText(ctx->op);	
		if (op.front() == '+') {	
			auto rhsctx = ctx->expression();
			while (true) {						
				std::string rhs = getFullText(rhsctx);
				if (
					(rhs.front() == '\'') ||    // single-quoted strings
					(rhs.front() == '"')  ||    // both double-quoted strings and double-quoted identifiers
					(rhs.front() == '@')  ||    // variables
					(rhs.front() == '(')  ||    // bracketed expressions			
					(rhs.front() == '[')  ||    // bracket-delimited identifiers
					(rhs.front() == '_')  ||    // identifiers starting with an underscore
					std::isalpha(rhs.front())   // identifiers as well as the N'...' string notation
				   ) {
					stream.setText(ctx->op->getStartIndex(), " ");	
					break;
				}
				if (rhs.front() == '+')  {
					if (dynamic_cast<TSqlParser::Unary_op_exprContext *>(rhsctx)) {
						TSqlParser::Unary_op_exprContext *uctx = static_cast<TSqlParser::Unary_op_exprContext *>(rhsctx);
						op = getFullText(uctx->op);	
						if (op.front() == '+') {
							rhsctx = uctx->expression();	
							continue;
						}
					}
				}	
				break; 
			}
		}
		return;
	}
	void exitUnary_op_expr(TSqlParser::Unary_op_exprContext *ctx) override
	{
		handleBitNotOperator(ctx);
	}

	void enterDeclare_local(TSqlParser::Declare_localContext * ctx) override {
		CheckDeclareAtAtGlobalVarName(getFullText(ctx->LOCAL_ID()), getLineNo(ctx));
	}

	void enterDeclare_statement(TSqlParser::Declare_statementContext * ctx) override {
		if (ctx->local_id()) {
			CheckDeclareAtAtGlobalVarName(getFullText(ctx->local_id()), getLineNo(ctx));
		}
	}

	void enterFunc_body_returns_table(TSqlParser::Func_body_returns_tableContext * ctx) override {
		CheckDeclareAtAtGlobalVarName(getFullText(ctx->local_id()), getLineNo(ctx));
	}

	void enterExecute_statement_arg_named(TSqlParser::Execute_statement_arg_namedContext * ctx) override {
		CheckDeclareAtAtGlobalVarName(getFullText(ctx->local_id()), getLineNo(ctx));
	}
};

////////////////////////////////////////////////////////////////////////////////
// Error listener
////////////////////////////////////////////////////////////////////////////////

class MyParserErrorListener: public antlr4::BaseErrorListener
{
	virtual void syntaxError(antlr4::Recognizer *recognizer, antlr4::Token *offendingSymbol, size_t line, size_t charPositionInLine, const std::string &msg, std::exception_ptr e) override
	{
		/*
		 * ErrorData->cursorpos indicates character position from the beginning of query.
		 * This a character position not a byte-offset meaning multi-byte character is counted as 1.
		 * antlr4::Token::startIndex() returns the similar thing but it does not count '\n'. add (line#-1) here to adjust the index accordingly.
		 *
		 * TODO: from the connection of Windows, the query string may contain '\r'. We need more investigation here.
		 */
		int errorpos = offendingSymbol->getStartIndex() + line - 1;
		std::string token = offendingSymbol->getText();

		/* A quote is a token of its own only when nothing closes it. */
		if (token == "'" || token == "\"")
		{
			antlr4::CharStream *input = offendingSymbol->getInputStream();
			std::string rest;

			if (input && offendingSymbol->getStopIndex() + 1 < input->size())
				rest = input->getText(misc::Interval(offendingSymbol->getStopIndex() + 1, input->size() - 1));
			throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, format_errmsg("Unclosed quotation mark after the character string '%s'.", rest.c_str()), line, errorpos);
		}

		throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, format_errmsg("syntax error near %s at line %lu and character position %lu", recognizer->getTokenErrorDisplay(offendingSymbol).c_str(), line, charPositionInLine), line, errorpos);
	}
};

/*
 * handle_local_ids_for_expression - removes all the local_ids from local_id_positions of given expression.
 * This is useful in case of local_id assignement as part of select elements for which we don't want to quote local_id.
 */
static void
handle_local_ids_for_expression(TSqlParser::ExpressionContext *ectx)
{
	std::vector<size_t> keysToRemove;
	for(auto &it : local_id_positions)
	{
		if (it.first >= ectx->start->getStartIndex() && it.first <= ectx->stop->getStopIndex())
		{
			keysToRemove.push_back(it.first);
		}
	}
	for (const auto &key : keysToRemove) local_id_positions.erase(key);
	keysToRemove.clear();
}

/*
 * add_rewritten_query_fragment_for_select_expression - should be called from the context of
 * variable assignment expression. It will add all the already re-written query fragments to
 * expression().
 */
static void
add_rewritten_query_fragment_for_select_expression(PLtsql_expr_query_mutator *mutator)
{
	std::vector<size_t> keysToRemove;
	Assert(mutator);
	TSqlParser::ExpressionContext *ectx = (TSqlParser::ExpressionContext *) mutator->ctx;
	for (auto &entry : rewritten_query_fragment)
	{
		if (entry.first >= ectx->start->getStartIndex() && entry.first <= ectx->stop->getStopIndex())
		{
			mutator->add(entry.first, entry.second.first, entry.second.second);
			keysToRemove.push_back(entry.first);
		}
	}
	for (const auto &key : keysToRemove) rewritten_query_fragment.erase(key);
	keysToRemove.clear();
}

/*
 * rewrite_assignment_expression - This will re-write assignment expression by adding already re-written fragments to it.
 * It also add appropriate cast around expression needed by sys.pltsql_assign_var to assign value to var.
 */
static char *
variable_type_text(PLtsql_var *var)
{
	char *type_str = tsql_format_type_extended(var->datatype->typoid, var->datatype->atttypmod, FORMAT_TYPE_TYPEMOD_GIVEN);

	Assert(type_str);
	/*
	 * Extra handling for type - If var->datatype->atttypmod = -1 and if "max" typmod is allowed for type (e.g., varchar, varbinary etc)
	 * then append explicit (max). Check implementation of parse_datatype and tsql_format_type_extended for more details.
	 */
	if (var->datatype->atttypmod == -1 && is_tsql_datatype_with_max_scale_expr_allowed(var->datatype->typoid))
	{
		char *tmp = psprintf("%s(max)", type_str);
		pfree(type_str);
		type_str = tmp;
	}
	return type_str;
}

/* with an operation "@var" <op>, the type is that of its result: @i *= 1.5 is not @i * 2 */
static char *
rewrite_assignment_expression(PLtsql_var *var, TSqlParser::ExpressionContext *ectx, const std::string &operation = "")
{
	PLtsql_expr *elem_expr = makeTsqlExpr(ectx, false);
	PLtsql_expr_query_mutator expr_mutator(elem_expr, ectx);
	add_rewritten_query_fragment_for_select_expression(&expr_mutator);
	expr_mutator.run();

	if (!operation.empty())
		return psprintf("cast((%s (%s)) as %s)", operation.c_str(), elem_expr->query, variable_type_text(var));
	return psprintf("cast((%s) as %s)", elem_expr->query, variable_type_text(var));
}

/*
 * Necessary checks and mutations for query_specification.
 * @process_local_id_assignment indicates whether local_id assignement should be re-written or not. Passed false when we are handling
 * statement like create or alter function.
 */
static void process_query_specification(
	TSqlParser::Query_specificationContext *qctx,
	PLtsql_expr_query_mutator *mutator,
	bool process_local_id_assignment)
{
	Assert(qctx->select_list());
	std::vector<TSqlParser::Select_list_elemContext *> select_elems = qctx->select_list()->select_list_elem();
	for (size_t i=0; i<select_elems.size(); ++i)
	{
		TSqlParser::Select_list_elemContext *elem = select_elems[i];

		if (elem->EQUAL() || elem->assignment_operator())
		{
			/* check if assignment is used in top-level select */
			if (!is_top_level_query_specification(qctx))
				throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, "variable assignment can be used only in top-level SELECT", getLineAndPos(elem));

			/* check if assignment is involved with sql_union */
			auto pctx = qctx->parent;
			while (pctx)
			{
				if (dynamic_cast<TSqlParser::Query_expressionContext *>(pctx))
				{
					TSqlParser::Query_expressionContext *qectx = static_cast<TSqlParser::Query_expressionContext *>(pctx);
					if (!qectx->sql_union().empty())
						throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, "variable assignment cannot be used with UNION, EXCEPT or INTERSECT", getLineAndPos(elem));
				}
				else if (dynamic_cast<TSqlParser::Sql_unionContext *>(pctx))
				{
					throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, "variable assignment cannot be used in UNION, EXCEPT or INTERSECT", getLineAndPos(elem));
				}

				else
					break; /* no interest */

				pctx = pctx->parent;
			}
		}
	}

	bool is_freetext_predicate = false;
	List *column_name = NIL;
	if(qctx->where)
		is_freetext_predicate = check_freetext_predicate(qctx->where, &column_name);

	PLtsql_expr *expr = mutator->expr;
	ParserRuleContext* baseCtx = mutator->ctx;

	/* remove unsupported_tokens */
	if (qctx->table_sources())
	{
		for (auto tctx : qctx->table_sources()->table_source_item()) // from-clause (to remove hints)
			post_process_table_source(tctx, expr, baseCtx, column_name, is_freetext_predicate);
	}

	/* handle special alias syntax and quote alias */
	for (size_t i=0; i<select_elems.size(); ++i)
	{
		TSqlParser::Select_list_elemContext *elem = select_elems[i];
		if (elem->expression_elem() && elem->expression_elem()->EQUAL())
		{
			/* rewrite "SELECT COL=expr" to "SELECT expr as "COL"" */
			auto expr_elem = elem->expression_elem();

			/* 1. remove "COL=" */
			std::string orig_text = ::getFullText(expr_elem->column_alias());
			mutator->add(expr_elem->column_alias()->start->getStartIndex(), orig_text, "");

			orig_text = ::getFullText(elem->expression_elem()->EQUAL());
			mutator->add(elem->expression_elem()->EQUAL()->getSymbol()->getStartIndex(), orig_text, "");

			/* 2. append "AS COL" to the end of expr */
			std::string repl_text(" AS ");
			if (is_quotation_needed_for_column_alias(expr_elem->column_alias()))
				repl_text += "\"" + ::getFullText(expr_elem->column_alias()) + "\"";
			else
				repl_text += ::getFullText(expr_elem->column_alias());
			mutator->add(expr_elem->expression()->stop->getStopIndex()+1, "", repl_text);
		}
		else if (elem->expression_elem() && elem->expression_elem()->as_column_alias())
		{
			/* if AS is missing, add it. */
			auto column_alias_as = elem->expression_elem()->as_column_alias();
			if (!column_alias_as->AS())
			{
				if (is_quotation_needed_for_column_alias(column_alias_as->column_alias()))
				{
					mutator->add(column_alias_as->start->getStartIndex(), "", " AS \"");
					mutator->add(column_alias_as->stop->getStopIndex() + 1, "", "\"");
				}
				else
					mutator->add(column_alias_as->start->getStartIndex(), "", " AS ");
			}
		}
		else if(process_local_id_assignment && elem->LOCAL_ID() && elem->EQUAL())
		{
			const char *var_str = downcase_truncate_identifier(::getFullText(elem->LOCAL_ID()).c_str(),  ::getFullText(elem->LOCAL_ID()).length(), true);
			PLtsql_nsitem *nse = pltsql_ns_lookup(pltsql_ns_top(), false, var_str, nullptr, nullptr, nullptr);
			char *repl_text = NULL;

			Assert(elem->expression());
			if (!nse)
				throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, format_errmsg("\"%s\" is not a known variable", ::getFullText(elem->LOCAL_ID()).c_str()), getLineAndPos(elem));

			/* Rewrite @var = expr to @var=sys.pltsql_assign_var(dno, cast((expr) as type)) */
			repl_text = psprintf("sys.pltsql_assign_var(%d, %s)",
									nse->itemno,
									rewrite_assignment_expression((PLtsql_var *) pltsql_Datums[nse->itemno],
																	elem->expression()));

			handle_local_ids_for_expression(elem->expression());
			mutator->add(elem->expression()->start->getStartIndex(), ::getFullText(elem->expression()), std::string(repl_text));
		}
		else if(process_local_id_assignment && elem->LOCAL_ID() && elem->assignment_operator())
		{
			const char *var_str = downcase_truncate_identifier(::getFullText(elem->LOCAL_ID()).c_str(), ::getFullText(elem->LOCAL_ID()).length(), true);
			PLtsql_nsitem *nse = pltsql_ns_lookup(pltsql_ns_top(), false, var_str, nullptr, nullptr, nullptr);
			char *repl_text = NULL;
			tree::TerminalNode *anode = nullptr;

			if (elem->assignment_operator())
			{
				if (elem->assignment_operator()->PLUS_ASSIGN())
					anode = elem->assignment_operator()->PLUS_ASSIGN();
				else if (elem->assignment_operator()->MINUS_ASSIGN())
					anode = elem->assignment_operator()->MINUS_ASSIGN();
				else if (elem->assignment_operator()->MULT_ASSIGN())
					anode = elem->assignment_operator()->MULT_ASSIGN();
				else if (elem->assignment_operator()->DIV_ASSIGN())
					anode = elem->assignment_operator()->DIV_ASSIGN();
				else if (elem->assignment_operator()->MOD_ASSIGN())
					anode = elem->assignment_operator()->MOD_ASSIGN();
				else if (elem->assignment_operator()->AND_ASSIGN())
					anode = elem->assignment_operator()->AND_ASSIGN();
				else if (elem->assignment_operator()->XOR_ASSIGN())
					anode = elem->assignment_operator()->XOR_ASSIGN();
				else if (elem->assignment_operator()->OR_ASSIGN())
					anode = elem->assignment_operator()->OR_ASSIGN();
				else
					Assert(0);
			}

			Assert(elem->expression());
			if (!nse)
				throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR,
												format_errmsg("\"%s\" is not a known variable",
												::getFullText(elem->LOCAL_ID()).c_str()), getLineAndPos(elem));

			/* 
			 * Rewrite @var += expr to @var += sys.pltsql_assign_var(dno, cast(("@var" + (expr)) as type)).
			 * Note that we only update expr with sys.pltsql_assign_var(dno, "@var" + (expr) here and
			 * additional handling of assignment opetator will be done in process_execsql_destination_select
			 * when we create target row.
			 */
			repl_text = psprintf("sys.pltsql_assign_var(%d, %s)",
									nse->itemno,
									rewrite_assignment_expression((PLtsql_var *) pltsql_Datums[nse->itemno],
																	elem->expression(),
																	delimitIfAtAtUserVarName(::getFullText(elem->LOCAL_ID())) + " " + rewrite_assign_operator(anode)));

			handle_local_ids_for_expression(elem->expression());
			mutator->add(elem->expression()->start->getStartIndex(), ::getFullText(elem->expression()), std::string(repl_text));
		}
	}
}

/*
 * Necessary mutations for select_statement_standalone which cannot be covered by tsqlBuilder
 */
static void process_select_statement_standalone(
	TSqlParser::Select_statement_standaloneContext *standaloneCtx,
	PLtsql_expr_query_mutator *mutator, tsqlBuilder &builder)
{
	Assert(mutator);
	auto ssm = std::make_unique<tsqlSelectStatementMutator>();
	ssm->mutator = mutator;
	antlr4::tree::ParseTreeWalker walker;
	walker.walk(ssm.get(), standaloneCtx);
}

/*
 * Necessary mutations for select_statement
 */
static void process_select_statement(
	TSqlParser::Select_statementContext *selectCtx,
	PLtsql_expr_query_mutator *mutator)
{
	/* remove unsupported_tokens */
	if (selectCtx->for_clause()) 
	{
		Assert(selectCtx->for_clause()->XML() || selectCtx->for_clause()->JSON());
		if (selectCtx->for_clause()->XML()) // FOR XML
		{
			Assert(selectCtx->for_clause()->RAW() || selectCtx->for_clause()->PATH());
		}
		else // for JSON
		{
			Assert(selectCtx->for_clause()->PATH() || selectCtx->for_clause()->AUTO());
		}
	}

	Assert(mutator);
	PLtsql_expr *expr = mutator->expr;
	ParserRuleContext* baseCtx = mutator->ctx;
	for (auto octx : selectCtx->option_clause()) // query hint
	{
		extractQueryHintsFromOptionClause(octx);
		removeCtxStringFromQuery(expr, octx, baseCtx);
	}
}

////////////////////////////////////////////////////////////////////////////////
// Entry point for ANTLR parser
////////////////////////////////////////////////////////////////////////////////
ANTLR_result
antlr_parser_cpp(const char *sourceText)
{
	ANTLR_result result = {
		false,	/* success */
		false,	/* parseTreeCreated */
		0,	/* errpos */
		0,	/* errcod */
		NULL,	/* errfmt */
		0,	/* n_errargs */
		{}	/* errargs */
	};
	instr_time	parseStart;
	instr_time	parseEnd;
	INSTR_TIME_SET_CURRENT(parseStart);
	INSTR_TIME_SET_ZERO(antlr_parse_time);

	// special handling for empty sourceText
	if (strlen(sourceText) == 0)
	{
		pltsql_parse_result = makeEmptyBlockStmt(0);
		result.success = true;
		result.parseTreeCreated = false;
		result.errpos = 0;
		result.errcod = 0;
		result.errfmt = NULL;
		result.n_errargs = 0;

		return result;
	}

	if (pltsql_enable_antlr_detailed_log)
	{
		std::string sep(120, '=');

		std::cout << sep << std::endl;
		std::cout << sourceText << std::endl;
		std::cout << sep << std::endl;
	}

	result = antlr_parse_query(sourceText, pltsql_enable_sll_parse_mode);

	/* 
	 * Only try to reparse if creation of the parse tree failed.  If parse tree is created, parsing mode will make no difference
	 * Generally the mutator steps are non-reentrant, if parsetree is created and mutators are run, subsequent parsing may produce
	 * incorrect error messages
	*/
	if (!result.success && !result.parseTreeCreated && pltsql_enable_sll_parse_mode)
	{
		elog(DEBUG1, "Query failed using SLL parser mode, retrying with LL parser mode query_text: %s", sourceText);
		result = antlr_parse_query(sourceText, false);
		if (result.parseTreeCreated)
			elog(WARNING, "Query parsing failed using SLL parser mode but succeeded with LL mode: %s", sourceText);
	}
	INSTR_TIME_SET_CURRENT(parseEnd);
	INSTR_TIME_SUBTRACT(parseEnd, parseStart);
	elog(DEBUG1, "ANTLR Query Parse Time for query: %s | %f ms", sourceText, 1000.0 * INSTR_TIME_GET_DOUBLE(parseEnd));

	/* And store time spent in ANTLR parsing so that we can emit it for EXPLAIN info if required */
	antlr_parse_time = parseEnd;

	return result;
}

ANTLR_result
antlr_parse_query(const char *sourceText, bool useSLLParsing) {
	ANTLR_result result = {
		false,	/* success */
		false,	/* parseTreeCreated */
		0,	/* errpos */
		0,	/* errcod */
		NULL,	/* errfmt */
		0,	/* n_errargs */
		{}	/* errargs */
	};
	MyInputStream sourceStream(sourceText);

	TSqlLexer lexer(&sourceStream);
	CommonTokenStream tokens(&lexer);

	MyParserErrorListener errorListner;

	TSqlParser parser(&tokens);
	volatile bool parseTreeCreated = false;

	if (useSLLParsing)
		parser.getInterpreter<atn::ParserATNSimulator>()->setPredictionMode(atn::PredictionMode::SLL);
	parser.removeErrorListeners();
	parser.addErrorListener(&errorListner);

	/* initialize line number. Correspoding to location_lineno_init() in non-antlr path */
	CurrentLineNumber = 1;

	bbf_stmt_positions_reset();

	/* a statement that was refused half way through its translation leaves its rewrites behind */
	clear_rewritten_query_fragment();

	try
	{
		// TSqlParser::Tsql_fileContext *tree = parser.tsql_file();
		tree::ParseTree *tree = nullptr;

		/*
		 * The semantic of "RETURN SELECT ..." depends on whether it is used in Inlined Table Value Function or not.
		 * In ITVF, they should be interpeted as return a result tuple of SELECT statement.
		 * but in the other case (i.e. procedure or SQL batch), it should be interpreted as two separate statements like "RETURN; SELECT ..."
		 *
		 * Currently, we have only proc_body in input so accessing pltsql_curr_compile to check this is a body of ITVF or not.
		 * If it is ITVF, we parsed it with func_body_return_select_body grammar.
		 */
		if (pltsql_curr_compile && pltsql_curr_compile->is_itvf) /* special path to itvf */
			tree = parser.func_body_return_select_body();
		else /* normal path */
			tree = parser.tsql_file();
		parseTreeCreated = true;
		if (pltsql_enable_antlr_detailed_log)
			std::cout << tree->toStringTree(&parser, true) << std::endl;

		/* visit all the node and publish instrumentation for unsupported feature */
		std::unique_ptr<TsqlUnsupportedFeatureHandler> unsupportedFeatureHandler = TsqlUnsupportedFeatureHandler::create();
		unsupportedFeatureHandler->setPublishInstr(true);
		unsupportedFeatureHandler->visit(tree);

		if (unsupportedFeatureHandler->hasUnsupportedFeature())
		{
			/* revisit the parsed tree and throw an error when we meet the first unsupported feature */
			unsupportedFeatureHandler->setPublishInstr(false);
			unsupportedFeatureHandler->setThrowError(true);
			unsupportedFeatureHandler->visit(tree);
		}

		std::unique_ptr<tsqlMutator> mutator = std::make_unique<tsqlMutator>(parser.getRuleNames(), sourceStream);
		antlr4::tree::ParseTreeWalker firstPass;
		firstPass.walk(mutator.get(), tree);
		// for batch-level statement (i.e. create procedure), we don't need to create actual PLtsql_stmt* by tsqlBuilder.
		// We can just relay the query string to backend parser via one PLtsql_stmt_execsql.
		TSqlParser::Tsql_fileContext *tsql_file = dynamic_cast<TSqlParser::Tsql_fileContext *>(tree);
		if (tsql_file && tsql_file->batch_level_statement())
		{
			/* By tsql grammar, batch-level statement can exist in tsql_file only
			 * and there should be exactly one batch_level_statement there
			 */
			auto ssm = std::make_unique<tsqlSelectStatementMutator>();
			handleBatchLevelStatement(tsql_file->batch_level_statement(), ssm.get(), sourceText);
			if (pltsql_parse_result)
			{
				ListCell   *lc;

				foreach(lc, pltsql_parse_result->body)
					noteStatementPosition(tsql_file->batch_level_statement(), (PLtsql_stmt *) lfirst(lc));
			}

			/* If PARSEONLY is enabled, replace with empty statement */
			if (pltsql_parseonly)
				pltsql_parse_result = makeEmptyBlockStmt(0);

			result.success = true;
			return result;
		}
		else
		{
			if (pltsql_curr_compile && pltsql_curr_compile->fn_oid == InvalidOid) /* new batch */
			{
				pltsql_curr_compile_body_position = 0;
				pltsql_curr_compile_body_lineno = 0;
			}
		}

		std::unique_ptr<tsqlBuilder> builder = std::make_unique<tsqlBuilder>(tree, parser.getRuleNames(), 
			sourceStream, mutator.get()->double_quota_places);
		antlr4::tree::ParseTreeWalker secondPass;
		secondPass.walk(builder.get(), tree);

		if (pltsql_dump_antlr_query_graph)
			toDotRecursive(tree, parser.getRuleNames(), sourceText);

		if (pltsql_parseonly)
			pltsql_parse_result = makeEmptyBlockStmt(0);

		result.parseTreeCreated = parseTreeCreated;
		result.success = true;

		return result;
	}
	catch (PGErrorWrapperException &e)
	{
		result.success = false;
		result.parseTreeCreated = parseTreeCreated;
		result.errcod = e.get_errcode();
		result.errpos = e.get_errpos();
		result.errfmt = e.get_errmsg();
		result.n_errargs = (e.get_errargs().size() < 5) ? e.get_errargs().size() : 5;
		for (size_t i=0; i<e.get_errargs().size(); ++i)
			result.errargs[i] = e.get_errargs()[i];

		CurrentLineNumber = e.get_errorline();

		return result; /* to avoid compiler warning. should not reach */
	}
	catch (std::exception &e) /* not to cause a crash just in case */
	{
		result.success = false;
		result.parseTreeCreated = parseTreeCreated;
		result.errcod = ERRCODE_SYNTAX_ERROR;
		result.errpos = 0;
		result.errfmt = pstrdup(e.what());
		result.n_errargs = 0;

		return result;
	}
	catch (...) /* not to cause a crash just in case. consume all exception before C-layer */
	{
		result.success = false;
		result.parseTreeCreated = parseTreeCreated;
		result.errcod = ERRCODE_SYNTAX_ERROR;
		result.errpos = 0;
		result.errfmt = "unknown error";
		result.n_errargs = 0;

		return result;
	}
}

extern "C"
{
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wformat-security"

void report_antlr_error(ANTLR_result r)
{
	Assert(r.n_errargs <= 5);
	switch (r.n_errargs)
	{
		case 0:
			ereport(ERROR, (errcode(r.errcod), errmsg(r.errfmt), errposition(r.errpos)));
			break;
		case 1:
			ereport(ERROR, (errcode(r.errcod), errmsg(r.errfmt, r.errargs[0]), errposition(r.errpos)));
			break;
		case 2:
			ereport(ERROR, (errcode(r.errcod), errmsg(r.errfmt, r.errargs[0], r.errargs[1]), errposition(r.errpos)));
			break;
		case 3:
			ereport(ERROR, (errcode(r.errcod), errmsg(r.errfmt, r.errargs[0], r.errargs[1], r.errargs[2]), errposition(r.errpos)));
			break;
		case 4:
			ereport(ERROR, (errcode(r.errcod), errmsg(r.errfmt, r.errargs[0], r.errargs[1], r.errargs[2], r.errargs[3]), errposition(r.errpos)));
			break;
		case 5:
			ereport(ERROR, (errcode(r.errcod), errmsg(r.errfmt, r.errargs[0], r.errargs[1], r.errargs[2], r.errargs[3], r.errargs[4]), errposition(r.errpos)));
			break;
		default:
			break;
	}
}

#pragma GCC diagnostic pop
} // extern "C"

template <class T>
bool
removeTokenFromOptionList(PLtsql_expr *expr, std::vector<T>& options, std::vector<antlr4::tree::TerminalNode *>& commas, antlr4::ParserRuleContext *ctx, GetTokenFunc<T> getTokenFunc)
{
	Assert(options.size() -1 == commas.size());

	bool all_removed = true;
	bool comma_carry_over = false;

	for (size_t i=0; i<options.size(); ++i)
	{
		if (getTokenFunc(options[i]))
		{
			removeCtxStringFromQuery(expr, options[i], ctx);

			// Concetually we have to remove any nearest COMMA.
			// But code is little bit dirty to handle some corner cases (the first few elems are removed or the last few elems are removed)
			if ((i==0 || comma_carry_over) && i<commas.size())
			{
				/* we have to remove next COMMA because it is the first elem or the prev COMMA is already removed */
				removeTokenStringFromQuery(expr, commas[i], ctx); // remove COMMA as well
				comma_carry_over = true;
			}
			else if (i-1<commas.size())
			{
				/* remove prev COMMA by default */
				removeTokenStringFromQuery(expr, commas[i-1], ctx);
			}
		}
		else
		{
			all_removed = false; /* there is a token not removed. don't remove WITH */
			comma_carry_over = false;
		}
	}

	return all_removed;
}

void
rewriteBatchLevelStatement(
	TSqlParser::Batch_level_statementContext *ctx, tsqlSelectStatementMutator *ssm, PLtsql_expr *expr)
{
	// rewrite batch-level stmt query
	PLtsql_expr_query_mutator mutator(expr, ctx);
	/* cppcheck-suppress autoVariables */
	ssm->mutator = &mutator;

	/*
	 * remove unnecessary create-options such as SCHEMABINDING, EXECUTE_AS_CALLER.
	 * basically, we check SCHEMABINDING,EXECUTE_AS_CALLER is specified of each kind of statement
	 * each code is very similar the grammar can be little bit different
	 * so handle them by one by one
	 */
	if (ctx->create_or_alter_function())
	{
		if (ctx->create_or_alter_function()->func_body_returns_select()) /* CREATE FUNCTION ... RETURNS TABLE RETURN SELECT ... */
		{
			auto cctx = ctx->create_or_alter_function()->func_body_returns_select();
			if (cctx->WITH())
			{
				auto options = cctx->function_option();
				auto commas = cctx->COMMA();
				GetTokenFunc<TSqlParser::Function_optionContext*> getToken = getTokenFromFunctionOption;
				bool all_removed = removeTokenFromOptionList(expr, options, commas, ctx, getToken);
				if (all_removed)
					removeTokenStringFromQuery(expr, cctx->WITH(), ctx);
			}
		}
		else if (ctx->create_or_alter_function()->func_body_returns_table()) /* CREATE FUNCTION ... RETURNS TABLE(COLUMN_DEFINITION) AS BEGIN ... END */
		{
			auto cctx = ctx->create_or_alter_function()->func_body_returns_table();
			if (cctx->WITH())
			{
				auto options = cctx->function_option();
				auto commas = cctx->COMMA();
				GetTokenFunc<TSqlParser::Function_optionContext*> getToken = getTokenFromFunctionOption;
				bool all_removed = removeTokenFromOptionList(expr, options, commas, ctx, getToken);
				if (all_removed)
					removeTokenStringFromQuery(expr, cctx->WITH(), ctx);
			}

			if (cctx->table_type_definition() && cctx->table_type_definition()->column_def_table_constraints())
			{
				for (auto cdtctx : cctx->table_type_definition()->column_def_table_constraints()->column_def_table_constraint())
				{
					if (cdtctx->table_constraint() && cdtctx->table_constraint()->UNIQUE())
						rewritten_query_fragment.emplace(std::make_pair(cdtctx->table_constraint()->UNIQUE()->getSymbol()->getStopIndex()+1 , std::make_pair("", " NULLS NOT DISTINCT")));

					if (cdtctx->column_definition() && !cdtctx->column_definition()->column_constraint().empty())
					{
						for (auto actx: cdtctx->column_definition()->column_constraint())
						{
							if (actx->UNIQUE())
								rewritten_query_fragment.emplace(std::make_pair(actx->UNIQUE()->getSymbol()->getStopIndex()+1 , std::make_pair("", " NULLS NOT DISTINCT")));
						}
					}

				}
			}
		}
		else if (ctx->create_or_alter_function()->func_body_returns_scalar()) /* CREATE FUNCTON ... RETURNS INT RETURN ... */
		{
			auto cctx = ctx->create_or_alter_function()->func_body_returns_scalar();
			if (cctx->WITH())
			{
				auto options = cctx->function_option();
				auto commas = cctx->COMMA();
				GetTokenFunc<TSqlParser::Function_optionContext*> getToken = getTokenFromFunctionOption;
				bool all_removed = removeTokenFromOptionList(expr, options, commas, ctx, getToken);
				if (all_removed)
					removeTokenStringFromQuery(expr, cctx->WITH(), ctx);
			}
		}
		else if (ctx->create_or_alter_function()->func_body_returns_table_clr())
		{
			auto cctx = ctx->create_or_alter_function()->func_body_returns_table_clr();
			if (cctx->WITH())
			{
				auto options = cctx->function_option();
				auto commas = cctx->COMMA();
				GetTokenFunc<TSqlParser::Function_optionContext*> getToken = getTokenFromFunctionOption;
				bool all_removed = removeTokenFromOptionList(expr, options, commas, ctx, getToken);
				if (all_removed)
					removeTokenStringFromQuery(expr, cctx->WITH(), ctx);
			}
		}
		else
			Assert(0);

		for (auto param : ctx->create_or_alter_function()->procedure_param())
			if (param->VARYING())
				throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, "Cannot use the VARYING option in a CREATE FUNCTION statement.", getLineAndPos(param->VARYING()));
	}
	else if (ctx->create_or_alter_procedure())
	{
		auto cctx = ctx->create_or_alter_procedure();
		if (cctx->WITH())
		{
			size_t num_commas_in_procedure_param = cctx->COMMA().size();
			auto options = cctx->procedure_option();
			/* COMMA is shared between procedure-param and WITH-clause. calculate the number of COMMA so that it can be removed properly */
			num_commas_in_procedure_param -= (cctx->procedure_option().size() - 1);
			auto commas = cctx->COMMA();
			std::vector<antlr4::tree::TerminalNode *> commas_in_with_clause;
			commas_in_with_clause.insert(commas_in_with_clause.begin(), commas.begin() + num_commas_in_procedure_param, commas.end());
			GetTokenFunc<TSqlParser::Procedure_optionContext*> getToken = [](TSqlParser::Procedure_optionContext* o) {
				if (o->execute_as_clause())
					return o->execute_as_clause()->CALLER();
				return o->SCHEMABINDING();
			};
			bool all_removed = removeTokenFromOptionList(expr, options, commas_in_with_clause, ctx, getToken);
			if (all_removed)
				removeTokenStringFromQuery(expr, cctx->WITH(), ctx);
		}

		for (auto param : ctx->create_or_alter_procedure()->procedure_param())
			if (param->VARYING())
					removeTokenStringFromQuery(expr, param->VARYING(), ctx);
	}
	else if (ctx->create_or_alter_trigger() && ctx->create_or_alter_trigger()->create_or_alter_dml_trigger())
	{
		auto cctx = ctx->create_or_alter_trigger()->create_or_alter_dml_trigger();
		/* DML trigger can have two WITH. one for trigger options and the other for WITH APPEND */
		if (cctx->WITH().size() > 1 || (cctx->WITH().size() == 1 && !cctx->APPEND()))
		{
			size_t num_commas_in_dml_trigger_operation = cctx->COMMA().size();
			auto options = cctx->trigger_option();
			/* COMMA is shared between dml_trigger_operation and WITH-clause. calculate the number of COMMA so that it can be removed properly */
			num_commas_in_dml_trigger_operation -= (cctx->trigger_option().size() - 1);
			auto commas = cctx->COMMA();
			std::vector<antlr4::tree::TerminalNode *> commas_in_with_clause;
			commas_in_with_clause.insert(commas_in_with_clause.begin(), commas.begin() , commas.end() - num_commas_in_dml_trigger_operation);
			GetTokenFunc<TSqlParser::Trigger_optionContext*> getToken = [](TSqlParser::Trigger_optionContext* o) {
				if (o->execute_as_clause())
					return o->execute_as_clause()->CALLER();
				return o->SCHEMABINDING();
			};
			bool all_removed = removeTokenFromOptionList(expr, options, commas_in_with_clause, ctx, getToken);
			if (all_removed)
				removeTokenStringFromQuery(expr, cctx->WITH(0), ctx);
		}
	}
	else if (ctx->create_or_alter_trigger() && ctx->create_or_alter_trigger()->create_or_alter_ddl_trigger())
	{
		auto cctx = ctx->create_or_alter_trigger()->create_or_alter_ddl_trigger();
		if (cctx->WITH())
		{
			size_t num_commas_in_ddl_trigger_operaion = cctx->COMMA().size();
			auto options = cctx->trigger_option();
			/* COMMA is shared between ddl_trigger_operation and WITH-clause. calculate the number of COMMA so that it can be removed properly */
			num_commas_in_ddl_trigger_operaion -= (cctx->trigger_option().size() - 1);
			auto commas = cctx->COMMA();
			std::vector<antlr4::tree::TerminalNode *> commas_in_with_clause;
			commas_in_with_clause.insert(commas_in_with_clause.begin(), commas.begin() , commas.end() - num_commas_in_ddl_trigger_operaion);
			GetTokenFunc<TSqlParser::Trigger_optionContext*> getToken = [](TSqlParser::Trigger_optionContext* o) {
				if (o->execute_as_clause())
					return o->execute_as_clause()->CALLER();
				return o->SCHEMABINDING();
			};
			bool all_removed = removeTokenFromOptionList(expr, options, commas_in_with_clause, ctx, getToken);
			if (all_removed)
				removeTokenStringFromQuery(expr, cctx->WITH(), ctx);
		}
	}
	else if (ctx->create_or_alter_view())
	{
		auto cctx = ctx->create_or_alter_view();
		/* view can have two WITH. one for view attribute and the other for WITH CHECK OPTION */
		if (cctx->WITH().size() > 1 || (cctx->WITH().size() == 1 && !cctx->CHECK()))
		{
			auto options = cctx->view_attribute();
			auto commas = cctx->COMMA();
			GetTokenFunc<TSqlParser::View_attributeContext*> getToken = [](TSqlParser::View_attributeContext* o) { return o->SCHEMABINDING(); };
			bool all_removed = removeTokenFromOptionList(expr, options, commas, ctx, getToken);
			if (all_removed)
				removeTokenStringFromQuery(expr, cctx->WITH(0), ctx);
		}
	}

	/* for_replication */
	if (ctx->create_or_alter_procedure())
		if (ctx->create_or_alter_procedure()->for_replication())
			removeCtxStringFromQuery(expr, ctx->create_or_alter_procedure()->for_replication(), ctx);
	if (ctx->create_or_alter_trigger() && ctx->create_or_alter_trigger()->create_or_alter_dml_trigger())
		if (ctx->create_or_alter_trigger()->create_or_alter_dml_trigger()->for_replication())
			removeCtxStringFromQuery(expr, ctx->create_or_alter_trigger()->create_or_alter_dml_trigger()->for_replication(), ctx);

	// Run common mutator
	tsqlCommonMutator cm;
	antlr4::tree::ParseTreeWalker cmwalker;
	cmwalker.walk(&cm, ctx);
	add_rewritten_query_fragment_to_mutator(&mutator);

	// Run select statement mutator
	antlr4::tree::ParseTreeWalker walker;
	walker.walk(ssm, ctx);
	add_rewritten_query_fragment_to_mutator(&mutator);

	mutator.run();
	ssm->mutator = nullptr;
	clear_rewritten_query_fragment();
}

static Token *
get_start_token_of_batch_level_stmt_body(TSqlParser::Batch_level_statementContext *ctx)
{
	if (ctx->create_or_alter_function())
	{
		auto fctx = ctx->create_or_alter_function();
		if (fctx->func_body_returns_select())
			return fctx->func_body_returns_select()->func_body_return_select_body()->getStart();
		else if (fctx->func_body_returns_table() && !fctx->func_body_returns_table()->sql_clauses().empty())
			return fctx->func_body_returns_table()->sql_clauses()[0]->getStart();
		else if (fctx->func_body_returns_scalar() && !fctx->func_body_returns_scalar()->sql_clauses().empty())
			return fctx->func_body_returns_scalar()->sql_clauses()[0]->getStart();
	}
	else if (ctx->create_or_alter_procedure())
	{
		auto pctx = ctx->create_or_alter_procedure();
		if (!pctx->sql_clauses().empty())
			return pctx->sql_clauses()[0]->getStart();
	}
	else if (ctx->create_or_alter_trigger() && ctx->create_or_alter_trigger()->create_or_alter_dml_trigger())
	{
		auto tctx = ctx->create_or_alter_trigger()->create_or_alter_dml_trigger();
		if (!tctx->sql_clauses().empty())
			return tctx->sql_clauses()[0]->getStart();
	}
	else if (ctx->create_or_alter_trigger() && ctx->create_or_alter_trigger()->create_or_alter_ddl_trigger())
	{
		auto tctx = ctx->create_or_alter_trigger()->create_or_alter_ddl_trigger();
		if (!tctx->sql_clauses().empty())
			return tctx->sql_clauses()[0]->getStart();
	}
	else if (ctx->create_or_alter_view())
	{
		auto vctx = ctx->create_or_alter_view();
		return vctx->select_statement_standalone()->getStart();
	}

	return nullptr;
}

char*
storeOriginalQueryForBatchLevelStatement(TSqlParser::Batch_level_statementContext *ctx, const char *originalQuery)
{
	int startIndex = -1;
	int endIndex = -1;
	int alterIndex = -1;
	std::string originalQueryCopy = originalQuery;

	if ((ctx->create_or_alter_procedure() && ctx->create_or_alter_procedure()->ALTER()))
	{
		startIndex = ctx->create_or_alter_procedure()->ALTER()->getSymbol()->getStartIndex();
		endIndex = startIndex + 5;
		/* CREATE OR ALTER: the whole of "CREATE OR ALTER" becomes CREATE */
		if (ctx->create_or_alter_procedure()->CREATE())
			startIndex = ctx->create_or_alter_procedure()->CREATE()->getSymbol()->getStartIndex();
		originalQueryCopy.replace(startIndex, endIndex - startIndex, "CREATE");
		return pstrdup(originalQueryCopy.c_str());
	}
	else if (ctx->create_or_alter_function() && ctx->create_or_alter_function()->ALTER())
	{
		startIndex = ctx->create_or_alter_function()->ALTER()->getSymbol()->getStartIndex();
		endIndex = startIndex + 5;
		/* CREATE OR ALTER: the whole of "CREATE OR ALTER" becomes CREATE */
		if (ctx->create_or_alter_function()->CREATE())
			startIndex = ctx->create_or_alter_function()->CREATE()->getSymbol()->getStartIndex();
		originalQueryCopy.replace(startIndex, endIndex - startIndex, "CREATE");
		return pstrdup(originalQueryCopy.c_str());
	}
	/* Replace ALTER VIEW definitions with CREATE VIEW */
	else if (ctx->create_or_alter_view() && ctx->create_or_alter_view()->ALTER())
	{
		startIndex = ctx->create_or_alter_view()->ALTER()->getSymbol()->getStartIndex();
		endIndex = startIndex + 5;
		/* if the statement is "ALTER VIEW" */
		if (!ctx->create_or_alter_view()->CREATE())
		{
			originalQueryCopy.replace(startIndex, endIndex - startIndex, "CREATE");
		}
		/* if the statement is "CREATE OR ALTER VIEW" */
		else
		{
			startIndex = ctx->create_or_alter_view()->CREATE()->getSymbol()->getStartIndex();
			alterIndex = ctx->create_or_alter_view()->ALTER()->getSymbol()->getStartIndex();
			endIndex = alterIndex + 5;
			originalQueryCopy.replace(startIndex, endIndex - startIndex, "CREATE");
		}
		return pstrdup(originalQueryCopy.c_str());
	}
	else
		return pstrdup(originalQueryCopy.c_str());
}

void
handleBatchLevelStatement(TSqlParser::Batch_level_statementContext *ctx, tsqlSelectStatementMutator *ssm, const char *originalQuery)
{
	// batch-level statment can be inputted in SQL batch only (by inline_handler) or has empty body. getLineNo() will not be affected by uninitialized pltsql_curr_compile_body_lineno.
	Assert(pltsql_curr_compile->fn_oid == InvalidOid || ctx->SEMI());

	PLtsql_stmt_block *result = (PLtsql_stmt_block *) palloc0(sizeof(*result));
	result->cmd_type = PLTSQL_STMT_BLOCK;
	result->lineno = getLineNo(ctx);
	result->label = NULL;
	result->body = NIL;
	result->n_initvars = 0;
	result->initvarnos = nullptr;
	result->exceptions = nullptr;

	PLtsql_stmt_init *init = (PLtsql_stmt_init *) palloc0(sizeof(*init));
	init->cmd_type = PLTSQL_STMT_INIT;
	init->lineno = getLineNo(ctx);
	init->label = NULL;
	init->inits = rootInitializers;

	result->body = list_make1(init);
	// create PLtsql_stmt_execsql to wrap all query string
	PLtsql_stmt_execsql *execsql = (PLtsql_stmt_execsql *) makeSQL(ctx);
	execsql->original_query = storeOriginalQueryForBatchLevelStatement(ctx, originalQuery);

	rewriteBatchLevelStatement(ctx, ssm, execsql->sqlstmt);
	result->body = lappend(result->body, execsql);

	// check if it is a CREATE VIEW statement
	if (ctx->create_or_alter_view())
	{
		execsql->is_create_view = true;
		// Check if the view has SCHEMABINDING
		if (ctx->create_or_alter_view()->WITH().size() > 0)
		{
			auto options = ctx->create_or_alter_view()->view_attribute();
			for (auto option : options)
			{
				if (option->SCHEMABINDING())
				{
					execsql->is_schemabinding = true;
					break;
				}
			}
		}
		if (ctx->create_or_alter_view()->simple_name() && ctx->create_or_alter_view()->simple_name()->schema)
		{
			std::string schema_name = stripQuoteFromId(ctx->create_or_alter_view()->simple_name()->schema);
			if (!schema_name.empty())
				execsql->schema_name = pstrdup(downcase_truncate_identifier(schema_name.c_str(), schema_name.length(), true));
		}
	}

	Token* start_body_token = get_start_token_of_batch_level_stmt_body(ctx);

	pltsql_curr_compile_body_position = (start_body_token ? start_body_token->getStartIndex() : 0);
	pltsql_curr_compile_body_lineno = (start_body_token ? start_body_token->getLine() : 0);
	pltsql_parse_result = result;
}

bool
handleITVFBody(TSqlParser::Func_body_return_select_bodyContext *ctx)
{
	PLtsql_stmt_block *result = (PLtsql_stmt_block *) palloc0(sizeof(*result));
	result->cmd_type = PLTSQL_STMT_BLOCK;
	result->lineno = getLineNo(ctx);
	result->label = NULL;
	result->body = NIL;
	result->n_initvars = 0;
	result->initvarnos = nullptr;
	result->exceptions = nullptr;
	result->body = list_make1(makeReturnQueryStmt(ctx->select_statement_standalone(), true/*itvf*/));

	pltsql_parse_result = result;

	return true;
}

////////////////////////////////////////////////////////////////////////////////
// Diagrammer for PLtsql_stmt-based parse tree
////////////////////////////////////////////////////////////////////////////////

class tsqlGrapher
{
public:
	tsqlGrapher(const char *fileName)
		: out{fileName},
		  nodeID{1},
		  separator{""}
	{
	}
	
	int graphBlock(PLtsql_stmt_block *stmt, int parent, const char *parentField);
	int graphWhile(PLtsql_stmt_while *stmt, int parent, const char *parentField);
	int graphIf(PLtsql_stmt_if *stmt, int parent, const char *parentField);
	int graphGoto(PLtsql_stmt_goto *stmt, int parent, const char *parentField);
	int graphStmt(PLtsql_stmt *stmt, int parent, const char *parentField);
	int graphOther(PLtsql_stmt *stmt, int parent, const char *parentField);
	int graphPrint(PLtsql_stmt_print *stmt, int parent, const char *parentField);
	void graphLink(int from, int to, const char *fromField, const char *toField, int linkNo = -1);
	void graphStmtBeg(void *stmtPtr, int nodeID, const char *verb);
	void graphStmtEnd(int from, int to, const char *fromField, const char *toField);
	void graphAddField(const char *field, const std::string &payload);

	std::string quote(const std::string &src, const char *justify = "\\n");

	std::ofstream	out;
	

private:

	int				nodeID;
	const char *	separator;
	
};

extern "C"
{
	void toDotTSql(PLtsql_stmt *tree, const char *source, const char *fileName)
	{
		if (!pltsql_dump_antlr_query_graph)
			return;

		tsqlGrapher grapher(fileName);

		grapher.out << "digraph parsetree {" << std::endl;
		grapher.out << "   node [shape=record, fontname=\"Courier New\"];" << std::endl;
		grapher.out << "   graph [ " << std::endl;
		grapher.out << "     fontname = \"Courier New\"" << std::endl;
		grapher.out << "     label = \"" << grapher.quote(source, "\\l") << "\"" << std::endl;
		grapher.out << "   ];" << std::endl;

		grapher.graphStmt(tree, 0, nullptr);

		grapher.out << "}" << std::endl;
	}
}

void
tsqlGrapher::graphStmtBeg(void *stmtPtr, int nodeID, const char *verb)
{
	PLtsql_stmt *stmt = (PLtsql_stmt *) stmtPtr;

	out << "  node_" << nodeID << " ";
	out << "  [label = \"<f0> " << nodeID << "| <f1> " << (verb ? verb : pltsql_stmt_typename(stmt)) << "|{";

	// out << " [label = \"<next>|line:" << stmt->lineno << " " << "|" << (verb ? verb : pltsql_stmt_typename(stmt)) << "|{";

	separator = "";
}

int
tsqlGrapher::graphStmt(PLtsql_stmt *stmt, int parent, const char *parentField)
{

	if (stmt == 0)
		return 0;
	
	switch (stmt->cmd_type)
	{
		case PLTSQL_STMT_IF:
			return graphIf((PLtsql_stmt_if *) stmt, parent, parentField);
			
		case PLTSQL_STMT_BLOCK:
			return graphBlock((PLtsql_stmt_block *) stmt, parent, parentField);

		case PLTSQL_STMT_WHILE:
			return graphWhile((PLtsql_stmt_while *) stmt, parent, parentField);

		case PLTSQL_STMT_GOTO:
			return graphGoto((PLtsql_stmt_goto *) stmt, parent, parentField);

		case PLTSQL_STMT_PRINT:
			return graphPrint((PLtsql_stmt_print *) stmt, parent, parentField);
			
		default:
			return graphOther(stmt, parent, parentField);
	}
}

int
tsqlGrapher::graphWhile(PLtsql_stmt_while *stmt, int parent, const char *parentField)
{
	int myNodeID = ++nodeID;

	std::string cond{quote(stmt->cond->query)};

	this->graphStmtBeg(stmt, myNodeID, nullptr);
	this->graphAddField("cond", cond);
	this->graphAddField("body", "body");
	this->graphStmtEnd(parent, myNodeID, parentField, nullptr);

	ListCell *s;
	
	foreach(s, stmt->body)
	{
		nodeID = graphStmt((PLtsql_stmt *) lfirst(s), nodeID, nullptr);
	}

	return myNodeID;
}

int tsqlGrapher::graphGoto(PLtsql_stmt_goto *stmt, int parent, const char *parentField)
{
	int myNodeID = ++nodeID;

	this->graphStmtBeg(stmt, myNodeID, nullptr);
	this->graphAddField("targetLabel", std::string(stmt->target_label));
	this->graphStmtEnd(parent, myNodeID, parentField, nullptr);

	return myNodeID;
}

int tsqlGrapher::graphPrint(PLtsql_stmt_print *stmt, int parent, const char *parentField)
{
	int myNodeID = ++nodeID;
	PLtsql_expr *expr = (PLtsql_expr *) linitial(stmt->exprs);
	std::string predicate{quote(expr->query)};

	graphStmtBeg(stmt, myNodeID, nullptr);
	graphAddField("expr", std::string(quote(expr->query)));
	graphStmtEnd(parent, myNodeID, parentField, nullptr);

	return myNodeID;
}

int
tsqlGrapher::graphIf(PLtsql_stmt_if *stmt, int parent, const char *parentField)
{
	int myNodeID = ++nodeID;

	std::string predicate{quote(stmt->cond->query)};

	this->graphStmtBeg(stmt, myNodeID, nullptr);
	this->graphAddField("predicate", predicate);
	this->graphAddField("then_body", "true");
	this->graphAddField("else_body", "false");
	this->graphStmtEnd(parent, myNodeID, parentField, nullptr);

	graphStmt((PLtsql_stmt *) stmt->then_body, myNodeID, "then_body");
	graphStmt((PLtsql_stmt *) stmt->else_body, myNodeID, "else_body");

	return myNodeID;
}

int
tsqlGrapher::graphOther(PLtsql_stmt *stmt, int parent, const char *parentField)
{
	int myNodeID = ++nodeID;

	graphStmtBeg(stmt, myNodeID, nullptr);
	graphStmtEnd(parent, myNodeID, parentField, nullptr);

	return myNodeID;
}

void
tsqlGrapher::graphStmtEnd(int from, int to, const char *fromField, const char *toField)
{
	out << "}\"];" << std::endl;

	graphLink(from, to, fromField, toField);
}

void
tsqlGrapher::graphAddField(const char *field, const std::string &payload)
{
	out << separator;

	if (field)
		out << "<" << field << ">";
							   
	out << payload;

    separator = "|";
}

int
tsqlGrapher::graphBlock(PLtsql_stmt_block *stmt, int parent, const char *parentField)
{
	int myNodeID = ++nodeID;

	if (stmt->exceptions)
	{
		this->graphStmtBeg(stmt, myNodeID, "try/catch");
		this->graphAddField("body", "try");
		this->graphAddField("handler", "catch");
		this->graphStmtEnd(parent, myNodeID, parentField, nullptr);
	}
	else
	{
		this->graphStmtBeg(stmt, myNodeID, "block");
		this->graphAddField("body", "body");
		this->graphStmtEnd(parent, myNodeID, parentField, nullptr);
	}

	//int			 node	= myNodeID;
	const char	*fieldName = "body";

	ListCell	*s;
	
	foreach(s, stmt->body)
	{
		//node = graphStmt((PLtsql_stmt *) lfirst(s), myNodeID, fieldName);
		graphStmt((PLtsql_stmt *) lfirst(s), myNodeID, fieldName);
	}
	
#if 0
	foreach(s, stmt->exceptions->action)
	{
		node = graphStmt((PLtsql_stmt *) lfirst(s), nodeID, fieldName);
		fieldName = ":next";
	}
#endif
	return myNodeID;
}

void
tsqlGrapher::graphLink(int from, int to, const char *fromField, const char *toField, int linkNo)
{
	if (from == 0 || to == 0)
		return;

	out << "    node_" << from;
	if (fromField)
		out << ":" << fromField;

	out << " -> ";

	out << "node_" << to;
	if(toField)
		out << ":" << toField;

	if (linkNo != -1)
		out << " [label=" << linkNo << "]";
	
	out << ";" << std::endl;
}

std::string
tsqlGrapher::quote(const std::string &src, const char *justify)
{
	std::string dst;
	
	for (auto i : src)
	{
		switch (i)
		{
			case '<':
			case '>':
			case '\"':
			case '\\':
			case '|':
			case '\'':
				dst += '\\';
				dst += i;
				break;

			case '\n':
				dst += justify;
				break;

			default:
				dst += i;
				break;
		}
	}

	return dst;
}

////////////////////////////////////////////////////////////////////////////////
// Diagrammer for ANTLR-generated parse tree
////////////////////////////////////////////////////////////////////////////////

class grapher
{
	
public:
	grapher(const char *fileName, const std::vector<std::string> &ruleNames)
		: out(fileName),
		  nodeID(1),
		  ruleNames(ruleNames)
	{
	}

	std::ofstream					 out;
	int								 nodeID;
	const std::vector<std::string>	&ruleNames;	

	void toDotAddNode(ParseTree *t, int parentNodeId);

	std::string quote(const std::string &src);
	
private:

};

void
grapher::toDotAddNode(ParseTree *t, int parentNodeId)
{
	int myNodeID = this->nodeID++;

    std::string nodeDesc = this->quote(antlrcpp::escapeWhitespace(Trees::getNodeText(t, this->ruleNames), false));
	PLtsql_stmt *fragment = getPLtsql_fragment(t);
	std::string fragmentDesc;
	
	if (fragment == nullptr)
		fragmentDesc = "";
	else
		fragmentDesc = std::string("| <f3> ") + pltsql_stmt_typename(fragment);
																					
	out << "  node_" << myNodeID << " ";
	out << "  [label = \"" << "{<f0> " << myNodeID << "| <f1> " << nodeDesc << "| <f2> " << (void *) t << fragmentDesc << "} \"];" << std::endl;

    if (parentNodeId)
		out << "node_" << parentNodeId << " -> node_" << myNodeID << ";" << std::endl;
							  
	for (size_t c = 0; c < t->children.size(); c++)
		toDotAddNode(t->children[c], myNodeID);

}

std::string
grapher::quote(const std::string &src)
{
	std::string dst;
	
	for (auto i : src)
	{
		switch (i)
		{
			case '<':
			case '>':
			case '\"':
			case '\\':
			case '|':
			case '\'':
				dst += '\\';
				dst += i;
				break;

			case '\n':
				dst += "\\n";
				break;

			default:
				dst += i;
				break;
		}
	}

	return dst;
}

static void
toDotRecursive(ParseTree *t, const std::vector<std::string> &ruleNames, const std::string &sourceText)
{
	grapher ctx("/tmp/antlr.dot", ruleNames);

	ctx.out << "digraph parsetree {" << std::endl;
	ctx.out << "   node [shape=record, fontname=\"Courier New\"];" << std::endl;
	ctx.out << "   graph [ " << std::endl;
	ctx.out << "     fontname = \"Courier New\"" << std::endl;
	ctx.out << "     label = \"" << ctx.quote(sourceText) << "\"" << std::endl;
	ctx.out << "   ];" << std::endl;
	
	ctx.toDotAddNode(t, 0);

	ctx.out << "}" << std::endl;
}

////////////////////////////////////////////////////////////////////////////////
// Node construction code
////////////////////////////////////////////////////////////////////////////////

PLtsql_stmt *
makeExecSql(ParserRuleContext *ctx)
{
	PLtsql_stmt_execsql *stmt = (PLtsql_stmt_execsql *) palloc0(sizeof(*stmt));

	stmt->cmd_type = PLTSQL_STMT_EXECSQL;
	stmt->lineno = getLineNo(ctx);
	stmt->sqlstmt = makeTsqlExpr(ctx, false);
	stmt->into = false;
	stmt->strict = false;
	stmt->target = NULL;
	stmt->need_to_push_result = false;
	stmt->is_tsql_select_assign_stmt = false;
	stmt->insert_exec = false;

	return (PLtsql_stmt *) stmt;
}

PLtsql_expr *
makeTsqlExpr(const std::string &fragment, bool addSelect)
{
    PLtsql_expr *result = (PLtsql_expr *) palloc0(sizeof(*result));

	if (addSelect)
		result->query = pstrdup((fragment_SELECT_prefix + delimitIfAtAtUserVarName(fragment)).c_str());
	else
		result->query = pstrdup(delimitIfAtAtUserVarName(fragment).c_str());		

	result->plan     = NULL;
	result->paramnos = NULL;
	result->rwparam  = -1;
	result->ns	     = pltsql_ns_top();

	return result;
}

PLtsql_expr *
makeTsqlExpr(ParserRuleContext *ctx, bool addSelect)
{
	return makeTsqlExpr(::getFullText(ctx), addSelect);
}

// Helper function to remove/replace token from the query string in PLtsql_expr.
// Please make sure to pass correct baseCtx which generates PLtsql_expr
// because we'll figure out internal indices to be replaced based on relative indices
// Also, we support in-place replacement only. 'repl' string should not be longer than original one
void replaceTokenStringFromQuery(PLtsql_expr* expr, Token* startToken, Token* endToken, const char *repl, ParserRuleContext *baseCtx)
{
	size_t startIdx = startToken->getStartIndex();
	if (startIdx == INVALID_INDEX)
		throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, "can't generate an internal query", getLineAndPos(baseCtx));

	size_t endIdx = endToken->getStopIndex();
	if (endIdx == INVALID_INDEX)
		throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, "can't generate an internal query", getLineAndPos(baseCtx));

	size_t baseIdx = baseCtx->getStart()->getStartIndex();
	if (baseIdx == INVALID_INDEX)
		throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, "can't generate an internal query", getLineAndPos(baseCtx));

	// repl string is too long. we cannot replace with it in place.
	if (repl && strlen(repl) > endIdx - startIdx + 1)
		throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, "can't generate an internal query", getLineAndPos(baseCtx));

	Assert(expr->query);

	/* store and rewrite instead of in-place rewrite */
	rewritten_query_fragment.emplace(std::make_pair(startIdx, std::make_pair(startToken->getInputStream()->getText(misc::Interval(startIdx, endIdx)), repl ? std::string(repl) : std::string(endIdx - startIdx + 1, ' '))));
}

void replaceTokenStringFromQuery(PLtsql_expr* expr, TerminalNode* tokenNode, const char * repl, ParserRuleContext *baseCtx)
{
	replaceTokenStringFromQuery(expr, tokenNode->getSymbol(), tokenNode->getSymbol(), repl, baseCtx);
}

void replaceCtxStringFromQuery(PLtsql_expr* expr, ParserRuleContext *ctx, const char *repl, ParserRuleContext *baseCtx)
{
	replaceTokenStringFromQuery(expr, ctx->getStart(), ctx->getStop(), repl, baseCtx);
}

void removeTokenStringFromQuery(PLtsql_expr* expr, TerminalNode* tokenNode, ParserRuleContext *baseCtx)
{
	replaceTokenStringFromQuery(expr, tokenNode->getSymbol(), tokenNode->getSymbol(), NULL, baseCtx);
}

void removeCtxStringFromQuery(PLtsql_expr* expr, ParserRuleContext *ctx, ParserRuleContext *baseCtx)
{
	replaceTokenStringFromQuery(expr, ctx->getStart(), ctx->getStop(), NULL, baseCtx);
}

void extractQueryHintsFromOptionClause(TSqlParser::Option_clauseContext *octx)
{
	if (!enable_hint_mapping)
		return; // do nothing

	for (auto option: octx->option())
	{
		if (option->TABLE())
		{
			std::string table_name = ::getFullText(option->table_name()->table);
			if (!table_name.empty())
			{
				for (auto table_hint: option->table_hint())
				{
					extractTableHint(table_hint, table_name);
				}
			}
		}
		else if (option->JOIN())
			extractJoinHintFromOption(option);
		else if (option->FORCE() && option->ORDER())
			query_hints.push_back("Set(join_collapse_limit 1)");
		else if (option->MAXDOP() && option->DECIMAL())
		{
			std::string value = ::getFullText(option->DECIMAL());
			if (!value.empty())
			{
				/* 
				 * The MAXDOP hint should be handled specially the hint value is 0
				 * This is because in T-SQL, setting MAXDOP to 0 allows SQL Server to use all the available processors up to 64 processors
 				 * However, if we set the GUC max_parallel_workers_per_gather to 0, it disables parallelism in P-SQL
 				 * Thus, we need to set the GUC value to 64 instead.
 				 */
				if (stoi(value) == 0)
					value = "64";
				query_hints.push_back("Set(max_parallel_workers_per_gather " + value + ")");
			}
		}
	}

	if (isJoinHintInOptionClause)
	{
		if (!join_hints_info[LOOP_QUERY_HINT])
			query_hints.push_back("Set(enable_nestloop off)");
		if (!join_hints_info[HASH_QUERY_HINT])
			query_hints.push_back("Set(enable_hashjoin off)");
		if (!join_hints_info[MERGE_QUERY_HINT])
			query_hints.push_back("Set(enable_mergejoin off)");
	}
}

void extractTableHints(TSqlParser::With_table_hintsContext *tctx, std::string table_name)
{
	if (enable_hint_mapping && !table_name.empty())
	{
		for (auto table_hint: tctx->table_hint())
			extractTableHint(table_hint, table_name);
	}
}

std::string extractSchemaName(TSqlParser::Ddl_objectContext *dctx, TSqlParser::Table_source_itemContext *tctx)
{
	std::string schema_name = "";
	if (dctx == nullptr)
	{
		if (tctx && tctx->full_object_name() && tctx->full_object_name()->schema)
			schema_name = stripQuoteFromId(tctx->full_object_name()->schema);
	}
	else
	{
		if (dctx->full_object_name() && dctx->full_object_name()->schema)
			schema_name = stripQuoteFromId(dctx->full_object_name()->schema);
	}
	return schema_name;
}

std::string extractTableName(TSqlParser::Ddl_objectContext *dctx, TSqlParser::Table_source_itemContext *tctx)
{
	std::string table_name;
	if (dctx == nullptr && tctx != nullptr)
	{
		if (tctx->full_object_name())
			table_name = stripQuoteFromId(tctx->full_object_name()->object_name);
		else if (tctx->local_id())
			table_name = ::getFullText(tctx->local_id());
	}
	else if(dctx != nullptr)
	{
		if (dctx->full_object_name())
			table_name = stripQuoteFromId(dctx->full_object_name()->object_name);
		else if (dctx->local_id())
			table_name = ::getFullText(dctx->local_id());
	}
	return table_name;
}

void extractTableHint(TSqlParser::Table_hintContext *table_hint, std::string table_name)
{
	if (table_hint->INDEX())
	{
		std::string index_values = extractIndexValues(table_hint->index_value(), table_name);
		if (!index_values.empty())
			query_hints.push_back("IndexScan(" + table_name + " " + index_values + ")");
	}
}

void extractJoinHint(TSqlParser::Join_hintContext *join_hint, std::string table_names)
{
	if (join_hint->LOOP())
	{
		join_hints_info[LOOP_JOIN_HINT] = true;
		query_hints.push_back("NestLoop(" + table_names + ")");
	}
	else if (join_hint->HASH())
	{
		join_hints_info[HASH_JOIN_HINT] = true;
		query_hints.push_back("HashJoin(" + table_names + ")");
	}
	else if (join_hint->MERGE())
	{
		join_hints_info[MERGE_JOIN_HINT] = true;
		query_hints.push_back("MergeJoin(" + table_names + ")");
	}
}

void extractJoinHintFromOption(TSqlParser::OptionContext *option) {
	isJoinHintInOptionClause = true;
	if (option->LOOP())
		join_hints_info[LOOP_QUERY_HINT] = true;
	else if (option->HASH())
		join_hints_info[HASH_QUERY_HINT] = true;
	else if (option->MERGE())
		join_hints_info[MERGE_QUERY_HINT] = true;
}

std::string extractIndexValues(std::vector<TSqlParser::Index_valueContext *> index_valuesCtx, std::string table_name)
{
	if (alias_to_table_mapping.find(table_name) != alias_to_table_mapping.end())
		table_name = alias_to_table_mapping[table_name];

	//lowercase table names and later index names since they are lowercase in pg when hashed
	transform(table_name.begin(), table_name.end(), table_name.begin(), ::tolower);

	std::string index_values;
	for (auto ictx: index_valuesCtx)
	{
		if (ictx->id())
		{
			if (index_values.size())
				index_values += " ";
			std::string indexName = ::getFullText(ictx->id());

			transform(indexName.begin(), indexName.end(), indexName.begin(), ::tolower);
			char * index_value = construct_unique_index_name(const_cast <char *>(indexName.c_str()), const_cast <char *>(table_name.c_str()));
			index_values += std::string(index_value);
		}
	}
	return index_values;
}


#if 0
static void *
makeBatch(TSqlParser::Block_statementContext *ctx, tsqlBuilder &tsql)
{
	breakHere();
	
	PLtsql_stmt_block *result = (PLtsql_stmt_block *) palloc0(sizeof(*result));

	result->cmd_type = PLTSQL_STMT_BLOCK;
	result->lineno = getLineNo(ctx);
	result->label = NULL;
	result->body = NIL;

	PLtsql_stmt_init *init = (PLtsql_stmt_init *) palloc0(sizeof(*init));

	init->cmd_type = PLTSQL_STMT_INIT;
	init->lineno = getLineNo(ctx);
	init->label = NULL;
	init->inits = rootInitializers;

	result->body = list_make1(init);

	for (auto clause : ctx->sql_clauses())
	{
		void *ptr = (void *) getPLtsql_fragment(clause->cfl_statement());
		
		result->body = lappend(result->body, ptr);
	}

	result->n_initvars = 0;
	result->initvarnos = nullptr;
	result->exceptions = nullptr;

	attachPLtsql_fragment(ctx, (PLtsql_stmt *) result);
	
	return result;
}
#endif

static void *
makeBatch(TSqlParser::Tsql_fileContext *ctx, tsqlBuilder &builder)
{
	breakHere();
	
	PLtsql_stmt_block *result = (PLtsql_stmt_block *) palloc0(sizeof(*result));

	result->cmd_type = PLTSQL_STMT_BLOCK;
	result->lineno = getLineNo(ctx);
	result->label = NULL;
	result->body = NIL;

    PLtsql_stmt_init *init = (PLtsql_stmt_init *) palloc0(sizeof(*init));

	init->cmd_type = PLTSQL_STMT_INIT;
	init->lineno = getLineNo(ctx);
	init->label = NULL;
	init->inits = rootInitializers;

	result->body = list_make1(init);

	List *code = builder.getCode(ctx);
	ListCell *s;

	foreach(s, code)
	{
		result->body = lappend(result->body, lfirst(s));
	}
#if 0	
	for (auto x : ctx->children)
	{
		void *ptr = (void *) x;
		PLtsql_stmt *stmt = getPLtsql_fragment(x);
		
		ptr = nullptr;
	}
	
	for (auto clause : ctx->sql_clauses())
	{
		PLtsql_stmt *ptr = getPLtsql_fragment(clause->cfl_statement());

		if (ptr)
			result->body = lappend(result->body, (void *) ptr);
	}
#endif
	
	result->n_initvars = 0;
	result->initvarnos = nullptr;
	result->exceptions = nullptr;

	attachPLtsql_fragment(ctx, (PLtsql_stmt *) result);
	
	return result;
}

void *
makeBlockStmt(ParserRuleContext *ctx, tsqlBuilder &builder)
{
	PLtsql_stmt_block *result = (PLtsql_stmt_block *) palloc0(sizeof(*result));

	result->cmd_type = PLTSQL_STMT_BLOCK;
	result->lineno = getLineNo(ctx);
	result->label = NULL;
	result->body = NIL;
	result->n_initvars = 0;
	result->initvarnos = nullptr;
	result->exceptions = nullptr;

	return result;
}

PLtsql_stmt_block *
makeEmptyBlockStmt(int lineno)
{
	PLtsql_stmt_block *result = (PLtsql_stmt_block *) palloc0(sizeof(*result));

	result->cmd_type = PLTSQL_STMT_BLOCK;
	result->lineno = lineno;
	result->label = NULL;
	result->body = NIL;
	result->n_initvars = 0;
	result->initvarnos = nullptr;
	result->exceptions = nullptr;

	return result;
}

PLtsql_stmt *
makeBreakStmt(TSqlParser::Break_statementContext *ctx)
{
	PLtsql_stmt_exit	*result;

	result = (PLtsql_stmt_exit *) palloc0(sizeof(*result));
	
	result->cmd_type = PLTSQL_STMT_EXIT;
	result->is_exit  = true;
	result->lineno = getLineNo(ctx);
	result->label	 = NULL;
	result->cond	 = NULL;

	return (PLtsql_stmt *) result;
}

void *
makeContinueStmt(TSqlParser::Continue_statementContext *ctx)
{
	PLtsql_stmt_exit	*result;

	result = (PLtsql_stmt_exit *) palloc0(sizeof(*result));
	
	result->cmd_type = PLTSQL_STMT_EXIT;
	result->is_exit  = false;
	result->lineno = getLineNo(ctx);
	result->label	 = NULL;
	result->cond	 = NULL;

	return (PLtsql_stmt *) result;

}

PLtsql_stmt *
makeGotoStmt(TSqlParser::Goto_statementContext *ctx)
{
	// The grammar uses a single rule (goto_statement) to parse a
	// GOTO statement and to parse a label.
	//
	// If we have a GOTO statement, ctx->GOTO() will return non-null
	// If we are parsing a label, ctx->GOTO() will return null
	//
	// In either case, ctx->id() will return the name of the label

	if (ctx->GOTO() == nullptr)
	{
		// This is a statement label
		PLtsql_stmt_label *result = (PLtsql_stmt_label *) palloc0(sizeof(*result));

		result->cmd_type = PLTSQL_STMT_LABEL;
		result->lineno = getLineNo(ctx);
		std::string label_str = ::getFullText(ctx->id());
		result->label = pstrdup(downcase_truncate_identifier(label_str.c_str(), label_str.length(), true));

		return (PLtsql_stmt *) result;
	}
	else
	{
		// This is a GOTO statement
		PLtsql_stmt_goto *result = (PLtsql_stmt_goto *) palloc0(sizeof(*result));
	
		result->cmd_type = PLTSQL_STMT_GOTO;
		result->lineno = getLineNo(ctx);
		result->cond = NULL;
		result->target_pc = -1;
		std::string label_str = ::getFullText(ctx->id());
		result->target_label = pstrdup(downcase_truncate_identifier(label_str.c_str(), label_str.length(), true));
	
		return (PLtsql_stmt *) result;
	}
}

void *
makeIfStmt(TSqlParser::If_statementContext *ctx)
{
	// IF search_condition sql_clauses (ELSE sql_clauses)? ';'?
	
	PLtsql_stmt_if	*result = (PLtsql_stmt_if *) palloc0(sizeof(*result));

	result->cmd_type = PLTSQL_STMT_IF;
	result->lineno = getLineNo(ctx);

	/*
	 * Note that 
	 * 1/ We fill in result->cond during exitIf_statement so that search_condition would have
	 *    been rewritten at that point. 
	 * 2/ We record the then_body and the else_body in exitIf_statement().
	 */

	return result;
}

void *
makeReturnStmt(TSqlParser::Return_statementContext *ctx)
{
	PLtsql_stmt_return *result = (PLtsql_stmt_return *) palloc0(sizeof(*result));

	result->cmd_type = PLTSQL_STMT_RETURN;
	result->lineno = getLineNo(ctx);
	result->retvarno = -1;
	if (ctx->expression())
	{
		if (pltsql_curr_compile && pltsql_curr_compile->fn_prokind == PROKIND_PROCEDURE)
		{
			// create "CAST(%s AS INT)" expression to force int used for return-datatype. PG Optimizer can remove casting if unnecessary.
			std::string expr = std::string("CAST( ") + ::getFullText(ctx->expression()) + " AS INT)";
			result->expr = makeTsqlExpr(expr, true);
		}
		else 
		{
			result->expr = makeTsqlExpr(ctx->expression(), true);
			recordSelectFragmentOffsets(ctx->parent, ctx->expression());	
		}
	}
	else
		result->expr = NULL;

	if (pltsql_curr_compile->fn_prokind == PROKIND_PROCEDURE)
	{
		/*
		 * If we have any OUT parameters, remember which variable
		 * will hold the output tuple.
		 */
		if (pltsql_curr_compile->out_param_varno >= 0)
			result->retvarno = pltsql_curr_compile->out_param_varno;
	}

	return result;
}

void *
makeReturnQueryStmt(TSqlParser::Select_statement_standaloneContext *ctx, bool itvf)
{
	PLtsql_stmt_return_query *result = (PLtsql_stmt_return_query *) palloc0(sizeof(*result));

	result->cmd_type = PLTSQL_STMT_RETURN_QUERY;
	result->lineno =getLineNo(ctx);

	auto *expr = makeTsqlExpr(ctx, false);
	PLtsql_expr_query_mutator mutator(expr, ctx);
	add_rewritten_query_fragment_to_mutator(&mutator);
	mutator.run();
	result->query = expr;
	if (itvf)
	{
		auto *itvf_expr = makeTsqlExpr(ctx, false);
		PLtsql_expr_query_mutator itvf_mutator(itvf_expr, ctx);

		/*
		 * For inline table-valued function, we need to save another version of the query
		 * statement that we can call SPI_prepare to generate a plan, in order to figure
		 * out the column definition list. So, we replace all variable references by
		 * "CAST(NULL AS <type>)" in order to get the correct columnn list from
		 * planning.
		 */
		size_t base_index = ctx->getStart()->getStartIndex();
		if (base_index == INVALID_INDEX)
			throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, "can't generate an internal query", getLineAndPos(ctx));

		/* we must add previous rewrite at first. */
		add_rewritten_query_fragment_to_mutator(&itvf_mutator);

		std::u32string query = utf8_to_utf32(itvf_expr->query);
			
		/* 
		 * Add the positions of @@var / @var# names to make the logic below work
		 * for getting the column list.
		 */
		for (const auto &entryA : local_id_positions_atatuservar)
		{
			std::string varName = delimitIfAtAtUserVarName(entryA.second);
			local_id_positions.emplace(std::make_pair(entryA.first, varName));	
		}
					
		for (const auto &entry : local_id_positions)
		{
			const std::string& local_id = entry.second;
			std::string local_id_lookup = local_id;				
			if (isDelimitedAtAtUserVarName(local_id)) local_id_lookup = local_id.substr(1,local_id.length()-2);				
			const std::u32string& local_id_u32 = utf8_to_utf32(local_id.c_str());
			size_t offset = entry.first - base_index;
			if (query.substr(offset, local_id_u32.length()) == local_id_u32) // local_id maybe already deleted in some cases such as select-assignment. check here if it still exists)
			{
				int dno;
				PLtsql_nsitem *nse = pltsql_ns_lookup(pltsql_ns_top(), false, local_id_lookup.c_str(), nullptr, nullptr, nullptr);
				if (nse)
					dno = nse->itemno;
				else
					throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, format_errmsg("\"%s\" is not a known variable", local_id_lookup.c_str()), getLineAndPos(ctx));

				PLtsql_var *var = (PLtsql_var *) pltsql_Datums[dno];
				std::string repl_text = std::string("CAST(NULL AS ") + std::string(var->datatype->typname) + std::string(")");
				itvf_mutator.add(entry.first, entry.second, repl_text);
			}
		}
		itvf_mutator.run();
		result->query->itvf_query = itvf_expr->query;
	}
	return result;
}

void *
makeThrowStmt(TSqlParser::Throw_statementContext *ctx)
{
	PLtsql_stmt_throw *result = (PLtsql_stmt_throw *) palloc0(sizeof(*result));

	result->cmd_type = PLTSQL_STMT_THROW;
	result->lineno = getLineNo(ctx);
	result->params = NIL;

	if (ctx->throw_error_number())
	{
		result->params = lappend(result->params, makeTsqlExpr(ctx->throw_error_number(), true));
		result->params = lappend(result->params, makeTsqlExpr(ctx->throw_message(), true));
		result->params = lappend(result->params, makeTsqlExpr(ctx->throw_state(), true));
	}
	
	return result;
}

void *
makeTryCatchStmt(TSqlParser::Try_catch_statementContext *ctx)
{
	PLtsql_stmt_try_catch *result = (PLtsql_stmt_try_catch *) palloc0(sizeof(*result));

	result->cmd_type = PLTSQL_STMT_TRY_CATCH;
	result->lineno = getLineNo(ctx);

	// Note that we record the then_body and the else_body
	// in exitIf_statement()

	return result;
}

/*
 * WAITFOR DELAY 'hh:mm:ss[.mmm]' | WAITFOR TIME '..' becomes
 *   CALL sys.bbf_waitfor('DELAY' | 'TIME', <expression>)
 * which sleeps in slices that a cancel or a timeout can interrupt.
 */
void *
makeWaitForStmt(TSqlParser::Waitfor_statementContext *ctx)
{
	PLtsql_stmt *stmt = makeExecSql(ctx);

	/* the text is rewritten in exitWaitfor_statement */
	attachPLtsql_fragment(ctx, stmt);
	return stmt;
}

void *
makeWhileStmt(TSqlParser::While_statementContext *ctx)
{
	PLtsql_stmt_while *result = (PLtsql_stmt_while *) palloc0(sizeof(*result));
	result->cmd_type = PLTSQL_STMT_WHILE;

	/* We will populate result->cond during exitSearch_condition() */

	return result;
}

void *
makePrintStmt(TSqlParser::Print_statementContext *ctx)
{
	PLtsql_stmt_print *result = (PLtsql_stmt_print *) palloc0(sizeof(*result));

	result->cmd_type = PLTSQL_STMT_PRINT;
	result->exprs = list_make1(makeTsqlExpr(ctx->expression(), true));
	recordSelectFragmentOffsets(ctx->parent, ctx->expression());

	return result;
}

void *
makeRaiseErrorStmt(TSqlParser::Raiseerror_statementContext *ctx)
{
	PLtsql_stmt_raiserror *result = (PLtsql_stmt_raiserror *) palloc0(sizeof(*result));

	result->cmd_type = PLTSQL_STMT_RAISERROR;
	result->lineno   = getLineNo(ctx);
	result->params   = NIL;
	result->paramno  = 3;
	result->log      = false;
	result->nowait   = false;
	result->seterror = false;

	// msg, severity, state
	result->params = lappend(result->params, makeTsqlExpr(delimitIfAtAtUserVarName(ctx->msg->getText()), true));
	recordSelectFragmentOffsets(ctx->parent, ctx->raiseerror_msg());
		
	result->params = lappend(result->params, makeTsqlExpr(ctx->severity, true));
	result->params = lappend(result->params, makeTsqlExpr(ctx->state, true));
	
	// additional arguments
	if (ctx->argument.size() > 20)
		throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, "Too many substitution parameters for RAISERROR. Cannot exceed 20 substitution parameters.", getLineAndPos(ctx));
	
	if(does_msg_exceeds_params_limit(ctx->msg->getText()))
	{
		throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, "Message text expects more than the maximum number of arguments (20).", getLineAndPos(ctx));
	}

	for (auto arg : ctx->argument)
	{
		result->params = lappend(result->params, makeTsqlExpr(arg->getText(), true));
		result->paramno++;
	}

	// WITH ...
	if (ctx->WITH())
	{
		for (auto raiseerror_option : ctx->raiseerror_option())
		{
			if (pg_strcasecmp(raiseerror_option->getText().c_str(), "LOG") == 0)
			{
				result->log = true;
				ereport(NOTICE,
						(errcode(ERRCODE_FEATURE_NOT_SUPPORTED),
						 errmsg("The LOG option is currently ignored.")));
			}
			else if (pg_strcasecmp(raiseerror_option->getText().c_str(), "NOWAIT") == 0)
				result->nowait = true;
			else if (pg_strcasecmp(raiseerror_option->getText().c_str(), "SETERROR") == 0)
				result->seterror = true;
			else
				Assert(0);
		}
	}

	return result;
}

PLtsql_stmt *
makeInitializer(int varno, int lineno, TSqlParser::ExpressionContext *val)
{
	PLtsql_stmt_assign *result = (PLtsql_stmt_assign *) palloc0(sizeof(*result));

	result->cmd_type = PLTSQL_STMT_ASSIGN;
	result->lineno   = lineno;
	result->varno    = varno;
	result->expr     = makeTsqlExpr(val, true);

	// We've created an assignment statement out of the
	// initializer.  Now we want to attach that to the
	// initializer list for the function/procedure/batch.
	//
	// Note that for TSQL, we don't attach this initializer
	// the nearest enclosing block - variables are scoped
	// to the function/procedure/batch.

	return (PLtsql_stmt *) result;
}

std::vector<PLtsql_stmt *>
makeDeclareStmt(TSqlParser::Declare_statementContext *ctx, std::map<PLtsql_stmt *, ParseTree *> *declare_local_expr)
{
	std::vector<PLtsql_stmt *> result;

	// NOTE: This function returns nullptr if no initializer.
	//       otherwise, it will return assign_stmt for each
	//       declared variables as a vector.
	//
	//       Please note that we should keep the order of
	//       statement because initializer can be a function or
	//       global variable so they can be affected by
	//       preceeding statements. That's the reason why
	//       we don't use rootInitializer any more.

	if (ctx->local_id() && ctx->table_type_definition())
	{
		std::string nameStr = getFullText(ctx->local_id());
		std::string typeStr = getFullText(ctx->table_type_definition());
		const char *name = downcase_truncate_identifier(nameStr.c_str(), nameStr.length(), true);
		check_dup_declare(name);
		PLtsql_type *type = parse_datatype(typeStr.c_str(), 0);

		PLtsql_variable *var = pltsql_build_variable(name, 0, type, true);

		result.push_back(makeDeclTableStmt(var, type, getLineNo(ctx)));
	}
	else
	{
		for (TSqlParser::Declare_localContext *local : ctx->loc)
		{
			// FIXME: handle collation associated with data type

			std::string nameStr = getFullText(local->LOCAL_ID());
			const char *name = downcase_truncate_identifier(nameStr.c_str(), nameStr.length(), true);
			check_dup_declare(name);

			PLtsql_variable *var = nullptr;

			if (local->data_type()->CURSOR())
			{
				// cursor datatype needs a special build process
				var = (PLtsql_variable *) build_cursor_variable(name, getLineNo(local));
			}
			else
			{
				std::string typeStr = ::getFullText(local->data_type());
				PLtsql_type *type = parse_datatype(typeStr.c_str(), 0);  // FIXME: the second arg should be 'location'
				
				if (is_tsql_text_ntext_or_image_datatype(type->typoid))
				{
					throw PGErrorWrapperException(ERROR, ERRCODE_DATATYPE_MISMATCH, "The text, ntext, and image data types are invalid for local variables.", getLineAndPos(local->data_type()));
				}

				var = pltsql_build_variable(name, 0, type, true);

				if (var->dtype == PLTSQL_DTYPE_TBL)
					result.push_back(makeDeclTableStmt(var, type, getLineNo(ctx)));
				else if (local->expression()) 
				{
					PLtsql_stmt *e = makeInitializer(var->dno, getLineNo(ctx), local->expression());
					result.push_back(e);
					
					// DECLARE is different from other stmts under Another_statement, in that multiple fragments may be created.
					// By associating these with the expression() node, they can be stored without issues (otherwise, exitAnother_statement 
					// would use the context of the Another_statement rule for all fragments and all but the last would be lost).
					(*declare_local_expr).emplace(std::make_pair(e, local->expression()));
					
					// Each variable assignment in DECLARE becomes a fragment, for which rewriting may be required. Since all rewrite actions
					// will be accumulated by the time the rewriting happens (in exitAnother_statement), we need to keep track of where 
					// the assignment is located (start-end of range) so that we can apply the rewrites correctly.
					recordSelectFragmentOffsets(local->expression(), local->expression());
				}
			}
		}
	}

	return result;
}

static PLtsql_stmt *
makeDeclTableStmt(PLtsql_variable *var, PLtsql_type *type, int lineno)
{
	Assert(var->dtype == PLTSQL_DTYPE_TBL);

	PLtsql_stmt_decl_table *result = (PLtsql_stmt_decl_table *) palloc0(sizeof(*result));
	result->cmd_type = PLTSQL_STMT_DECL_TABLE;
	result->lineno = lineno;
	result->dno = var->dno;
	result->tbltypname = NULL;
	result->coldef = NULL;

	if (type->origtypname && type->origtypname->names)
		result->tbltypname = pstrdup(NameListToQuotedString(type->origtypname->names));

	if (type->coldef)
		result->coldef = pstrdup(type->coldef);

	return (PLtsql_stmt *) result;
}

// The following node types contain a vector of statements
//
//	* Tsql_fileContext
//	* Block_statementContext
//  * If_statementContext
//	* Try_catch_statementContext
//	Create_or_alter_procedureContext
/// Create_or_alter_triggerContext
//  Create_or_alter_dml_triggerContext
//  Create_or_alter_ddl_triggerContext
//	Func_body_returns_tableContext
//	Func_body_returns_scalarContext


PLtsql_stmt *
makeCfl(TSqlParser::Cfl_statementContext *ctx, tsqlBuilder &builder)
{
	void *result = nullptr;
	
	if (ctx->block_statement())
		result = makeBlockStmt(ctx->block_statement(), builder);
	else if (ctx->break_statement())
		result = makeBreakStmt(ctx->break_statement());
	else if (ctx->continue_statement())
		result = makeContinueStmt(ctx->continue_statement());
	else if (ctx->goto_statement())
		result = makeGotoStmt(ctx->goto_statement());
	else if (ctx->if_statement())
		result = makeIfStmt(ctx->if_statement());
	else if (ctx->return_statement())
		result = makeReturnStmt(ctx->return_statement());
	else if (ctx->throw_statement())
		result = makeThrowStmt(ctx->throw_statement());
	else if (ctx->try_catch_statement())
		result = makeTryCatchStmt(ctx->try_catch_statement());
	else if (ctx->waitfor_statement())
		result = makeWaitForStmt(ctx->waitfor_statement());
	else if (ctx->while_statement())
		result = makeWhileStmt(ctx->while_statement());
	else if (ctx->print_statement())
		result = makePrintStmt(ctx->print_statement());
	else if (ctx->raiseerror_statement())
		result = makeRaiseErrorStmt(ctx->raiseerror_statement());

	attachPLtsql_fragment(ctx, (PLtsql_stmt *) result);
	
	return (PLtsql_stmt *) result;
}

PLtsql_stmt *
makeSQL(ParserRuleContext *ctx)
{
	PLtsql_stmt *result;
	result = makeExecSql(ctx);

	attachPLtsql_fragment(ctx, result);
	
	return result;
}

static bool is_valid_set_option(std::string val)
{
	/* ON/OFF option and other special options (i.e. TRANSACTION ISOLATION LEVEL) are not included in this function because they are handled by grammar */
	return (pg_strcasecmp("DATEFIRST", val.c_str()) == 0) ||
		(pg_strcasecmp("DATEFORMAT", val.c_str()) == 0) ||
		(pg_strcasecmp("DEADLOCK_PRIORITY", val.c_str()) == 0) ||
		(pg_strcasecmp("LOCK_TIMEOUT", val.c_str()) == 0) ||
		(pg_strcasecmp("CONTEXT_INFO", val.c_str()) == 0) ||
		(pg_strcasecmp("LANGUAGE", val.c_str()) == 0) ||
		(pg_strcasecmp("QUERY_GOVERNOR_COST_LIMIT", val.c_str()) == 0);
}

static PLtsql_var * build_babelfish_guc_variable(TSqlParser::Special_variableContext *guc_ctx)
{
	PLtsql_var *var;
	int type;
	std::string command = ::getFullText(guc_ctx);
	std::transform(command.begin(), command.end(), command.begin(), ::tolower);

	if (guc_ctx->ROWCOUNT() || guc_ctx->DATEFIRST())
		type = INT4OID;
	else 
		type = TEXTOID;

	var = (PLtsql_var *) pltsql_build_variable(command.c_str(), 
						  0, 
						  pltsql_build_datatype(type, -1, InvalidOid, NULL), 
						  false);
	var->is_babelfish_guc = true;
	return var;
}

PLtsql_stmt *
makeSetStatement(TSqlParser::Set_statementContext *ctx, tsqlBuilder &builder)
{

	auto *expr = ctx->expression();
	auto *localID = ctx->LOCAL_ID();
	
	if (expr && localID)
	{
		auto targetText = ::getFullText(localID);
		int dno = check_assignable(localID);

		PLwdatum wdatum;
		PLword word;

		char *target = pstrdup(targetText.c_str());
		pltsql_parse_word(target, target, &wdatum, &word);
		PLtsql_stmt_assign *result =  (PLtsql_stmt_assign *) makeInitializer(dno, getLineNo(ctx), expr);	

		/* SET @v = cursor: which one that is, and if there is one, is known at run time */
		PLtsql_datum *target_datum = pltsql_Datums[dno];
		if (target_datum->dtype == PLTSQL_DTYPE_VAR &&
			is_cursor_datatype(((PLtsql_var *) target_datum)->datatype->typoid) &&
			!ctx->assignment_operator())
		{
			auto *name = dynamic_cast<TSqlParser::Full_col_name_exprContext *>(expr);
			if (name && name->full_column_name()->DOT().empty() && name->full_column_name()->column_name)
			{
				result->is_cursor = true;
				result->cursor_dno = lookup_cursor_by_name(stripQuoteFromId(name->full_column_name()->column_name), getLineNo(ctx))->dno;
			}
		}
		
		int posStart = expr->getStart()->getStartIndex();
		int posEnd   = expr->getStop()->getStopIndex() ;
		int posBracket = 0; // assigned below

		if (ctx->assignment_operator())
		{
			tree::TerminalNode *anode = nullptr;
			if (ctx->assignment_operator()->PLUS_ASSIGN())
				anode = ctx->assignment_operator()->PLUS_ASSIGN();
			else if (ctx->assignment_operator()->MINUS_ASSIGN())
				anode = ctx->assignment_operator()->MINUS_ASSIGN();
			else if (ctx->assignment_operator()->MULT_ASSIGN())
				anode = ctx->assignment_operator()->MULT_ASSIGN();
			else if (ctx->assignment_operator()->DIV_ASSIGN())
				anode = ctx->assignment_operator()->DIV_ASSIGN();
			else if (ctx->assignment_operator()->MOD_ASSIGN())
				anode = ctx->assignment_operator()->MOD_ASSIGN();
			else if (ctx->assignment_operator()->AND_ASSIGN())
				anode = ctx->assignment_operator()->AND_ASSIGN();
			else if (ctx->assignment_operator()->XOR_ASSIGN())
				anode = ctx->assignment_operator()->XOR_ASSIGN();
			else if (ctx->assignment_operator()->OR_ASSIGN())
				anode = ctx->assignment_operator()->OR_ASSIGN();
			else
				Assert(0);

			/*
			 * Now replace the query (new->expr->query) with a new
			 * form that eliminates the complex assignment operator.
			 *
			 * In other words, change the query from:
			 *    SET @var ^= 5 - 1
			 * to
			 *    SET @var = "@var" ^ (5 -1)
			 */
						 
			StringInfoData new_query;
			initStringInfo(&new_query);			
			appendStringInfo(&new_query, "SELECT \"%s\" %s (%s)", 
			                 target, 
			                 rewrite_assign_operator(anode), 
			                 result->expr->query + strlen("SELECT "));  // Pointer arithmetic: skip over the string  
			                                                            // preceding the expression, prior to the rewrite
			result->expr->query = new_query.data;
			
			// Record how many chars are added prior to the expression
			// "SELECT " : preceding chars before this reformatting the expression
			// +1 : the opening bracket
			posBracket = strcspn(new_query.data, "(") - strlen("SELECT ") + 1;
			                                                                 		
		}

		// Each variable assignment becomes a fragment, for which rewriting may be required. We need to keep track of where 
		// the assignment is located (start-end of range) so that we can apply the rewrites correctly
		recordSelectFragmentOffsets(ctx, posStart, posEnd, posBracket);
			
		return (PLtsql_stmt *) result;
	}
	else if (ctx->CURSOR())
	{
		PLtsql_stmt_assign *result = (PLtsql_stmt_assign *) palloc0(sizeof(*result));
		result->cmd_type = PLTSQL_STMT_ASSIGN;
		result->lineno = getLineNo(ctx);

		auto targetText = ::getFullText(localID);
		result->varno = lookup_cursor_variable(targetText.c_str())->dno;

		/* Generate cursor name based on pointer of PLtsql_stmt_assign since it is unique until procedure is dropped */
		StringInfoData ds;
		initStringInfo(&ds);
		appendStringInfo(&ds, "%s##sys_gen##%p", targetText.c_str(), (void *) result);
		PLtsql_var *curvar = build_cursor_variable(ds.data, getLineNo(ctx));

		int cursor_option = 0;
		for (auto pctx : ctx->declare_cursor_options())
		{
			if (pctx->GLOBAL())
				throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, "Incorrect syntax near 'GLOBAL'.", getLineAndPos(pctx->GLOBAL()));
			cursor_option = read_extended_cursor_option(pctx, cursor_option);
		}

		TSqlParser::Select_statement_standaloneContext *sctx = ctx->select_statement_standalone();
		Assert(sctx);

		auto expr = makeTsqlExpr(sctx, false);

		PLtsql_expr_query_mutator mutator(expr, sctx);
		process_select_statement_standalone(sctx, &mutator, builder);
		add_rewritten_query_fragment_to_mutator(&mutator);
		mutator.run();

		curvar->cursor_explicit_expr = expr;
		curvar->cursor_explicit_argrow = -1;
		curvar->cursor_options = CURSOR_OPT_FAST_PLAN | cursor_option | PGTSQL_CURSOR_ANONYMOUS;
		curvar->isconst = true;

		resetStringInfo(&ds);
		appendStringInfo(&ds, "\"%s\"", curvar->refname);
		PLtsql_expr *new_curvar_expr = makeTsqlExpr(ds.data, true);
		new_curvar_expr->query = pstrdup(curvar->default_val->query);
		new_curvar_expr->ns = pltsql_ns_top();

		result->expr = new_curvar_expr;
		result->is_cursor = true;
		result->cursor_dno = curvar->dno;

		return (PLtsql_stmt *) result;
	}
	else if (ctx->set_special())
	{
		// Relaying set statement to main parser by default.
		// Please note that, internally backend parser adds a prefix "babelfish_pgsql.".
		// If the invalid set-option is used, as it is a qualifed SET-option, SET statement will not fail and add a placeholder variable. (please see find_option())
		TSqlParser::Set_specialContext *set_special_ctx = static_cast<TSqlParser::Set_specialContext*> (ctx->set_special());

		if (set_special_ctx->set_on_off_option().size() > 1)
		{
			PLtsql_stmt_execsql *stmt = (PLtsql_stmt_execsql *) palloc0(sizeof(PLtsql_stmt_execsql));
			std::string query;
			for (auto option : set_special_ctx->set_on_off_option())
			{
				query += "SET ";
				query += getFullText(option);
				query += " ";
				query += getFullText(set_special_ctx->on_off());
				query += "; ";

				if (option->PARSEONLY())
				{
					if (pg_strcasecmp("on", getFullText(set_special_ctx->on_off()).c_str()) == 0)
					{
						pltsql_parseonly = true;
					}
					else if (pg_strcasecmp("off", getFullText(set_special_ctx->on_off()).c_str()) == 0)
					{
						pltsql_parseonly = false;
					}
				}
			}

			if (query.empty())
				return nullptr;

			stmt->cmd_type = PLTSQL_STMT_EXECSQL;
			stmt->lineno = getLineNo(ctx);
			stmt->sqlstmt = makeTsqlExpr(query, false);
			stmt->into = false;
			stmt->strict = false;
			stmt->target = NULL;
			stmt->need_to_push_result = false;
			stmt->is_tsql_select_assign_stmt = false;
			stmt->insert_exec = false;

			attachPLtsql_fragment(ctx, (PLtsql_stmt *) stmt);
			return (PLtsql_stmt *) stmt;
		}
		else if (set_special_ctx->set_on_off_option().size() == 1)
		{
			auto option = set_special_ctx->set_on_off_option().front();
			if (option->BABELFISH_SHOWPLAN_ALL() || (option->SHOWPLAN_ALL() && escape_hatch_showplan_all == EH_IGNORE))
				return makeSetExplainModeStatement(ctx, true);
			// PARSEONLY is handled at parse time.
			if (option->PARSEONLY())
			{
				if (pg_strcasecmp("on", getFullText(set_special_ctx->on_off()).c_str()) == 0)
				{
					pltsql_parseonly = true;
				}
				else if (pg_strcasecmp("off", getFullText(set_special_ctx->on_off()).c_str()) == 0)
				{
					pltsql_parseonly = false;
				}
			}

			return makeSQL(ctx);
		}
		else if (!set_special_ctx->id().empty())
		{
			// invalid SET-option will be ignored in backend. We have to figure out it is a valid SET-option or not here.
			// we don't have a detaield grammar for valid set option. check it with string comparison.
			std::string val = getFullText(set_special_ctx->id().front());
			if (!is_valid_set_option(val))
			{
				throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, format_errmsg("unrecognized configuration parameter: %s", val.c_str()), getLineAndPos(set_special_ctx->id().front()));
			}
			if (pg_strcasecmp("CONTEXT_INFO", val.c_str()) == 0)
			{
				std::string param = getFullText(set_special_ctx->constant_LOCAL_ID());
				if (pg_strncasecmp(param.c_str(), "NULL", 4) == 0 || param.length() == 0 || (pg_strncasecmp(param.c_str(), "0x", 2) == 0 && param.length() - 2 > 256))
					throw PGErrorWrapperException(ERROR, ERRCODE_INVALID_PARAMETER_VALUE, "SET CONTEXT_INFO option requires varbinary (128) NOT NULL parameter.", getLineAndPos(set_special_ctx->constant_LOCAL_ID()));

				PLtsql_stmt_execsql *stmt = (PLtsql_stmt_execsql *) palloc0(sizeof(PLtsql_stmt_execsql));
				std::string query;
				query += "CALL sys.bbf_set_context_info(convert(varbinary(128), ";
				query += param;
				query += "));";

				stmt->cmd_type = PLTSQL_STMT_EXECSQL;
				stmt->lineno = getLineNo(ctx);
				stmt->sqlstmt = makeTsqlExpr(query, false);
				stmt->into = false;
				stmt->strict = false;
				stmt->target = NULL;
				stmt->need_to_push_result = false;
				stmt->is_tsql_select_assign_stmt = false;
				stmt->insert_exec = false;

				attachPLtsql_fragment(ctx, (PLtsql_stmt *) stmt);
				return (PLtsql_stmt *) stmt;
			}
			else
			{
				// We add a check for DATEFIRST to only accept valid input
				if (pg_strcasecmp("DATEFIRST", val.c_str()) == 0)
				{
					if(ctx->set_special()->constant_LOCAL_ID() && ctx->set_special()->constant_LOCAL_ID()->constant())
					{
						std::string datefirst_value = ::getFullText(ctx->set_special()->constant_LOCAL_ID()->constant());
						char *datefirst_val = pstrdup(datefirst_value.c_str());
						
						// Non integral values and strings are not a valid input
						if (strchr(datefirst_val, '.') || strchr(datefirst_val, '\''))
						{
							ereport(ERROR,
								(errcode(ERRCODE_INVALID_PARAMETER_VALUE),
									errmsg("SET DATEFIRST option requires integer parameter.")));
						}
								
						pfree(datefirst_val);
					}
					else
					{
						ereport(ERROR,
							(errcode(ERRCODE_INVALID_PARAMETER_VALUE),
								errmsg("SET DATEFIRST option requires integer parameter.")));
					}
				}
				// We get here for other SET options that do not fall under set_on_off_option or special_variable, like DATEFORMAT
				return makeSQL(ctx);
			}
		}
		else if (set_special_ctx->OFFSETS())
			return nullptr;
		else if (set_special_ctx->STATISTICS())
		{
			for (auto kw : set_special_ctx->set_statistics_keyword())
			{
				if (kw->PROFILE() && escape_hatch_showplan_all == EH_IGNORE)
					return makeSetExplainModeStatement(ctx, false);
			}
			return nullptr;
		}
		else if (set_special_ctx->BABELFISH_STATISTICS() && set_special_ctx->PROFILE())
			return makeSetExplainModeStatement(ctx, false);
		else if(set_special_ctx->ISOLATION())
		{
			PLtsql_stmt_execsql *stmt = (PLtsql_stmt_execsql *) makeSQL(ctx);
			stmt->is_set_tran_isolation = true;
			return (PLtsql_stmt *) stmt;
		}			
		else if(set_special_ctx->special_variable())
		{
			TSqlParser::Special_variableContext *guc_ctx = static_cast<TSqlParser::Special_variableContext*> (set_special_ctx->special_variable());
			/* build expression with the input variable */
			PLtsql_expr* input_expr = makeTsqlExpr(delimitIfAtAtUserVarName(getFullText(set_special_ctx->LOCAL_ID())), true);
			/* build target variable for this GUC, so that in backend we can identify that target is GUC */
			PLtsql_var *target_var = build_babelfish_guc_variable(guc_ctx);
			/* assign expression to target */
			PLtsql_stmt_assign *result = (PLtsql_stmt_assign *) palloc0(sizeof(*result));
			result->cmd_type = PLTSQL_STMT_ASSIGN;
			result->lineno   = getLineNo(ctx);
			result->varno    = target_var->dno;
			result->expr     = input_expr;
			return (PLtsql_stmt *) result;
		}
		else
		{
			return makeSQL(ctx);
		}
	}
	else
		return nullptr;
}

PLtsql_stmt *
makeSetExplainModeStatement(TSqlParser::Set_statementContext *ctx, bool is_explain_only)
{
	TSqlParser::Set_specialContext *set_special_ctx;
	PLtsql_stmt_set_explain_mode *stmt;
	std::string on_off;
	size_t len;

	set_special_ctx = static_cast<TSqlParser::Set_specialContext*> (ctx->set_special());
	if (!set_special_ctx)
		return nullptr;

	stmt = (PLtsql_stmt_set_explain_mode *) palloc0(sizeof(PLtsql_stmt_set_explain_mode));
	on_off = getFullText(set_special_ctx->on_off());
	len = on_off.length();

	stmt->cmd_type = PLTSQL_STMT_SET_EXPLAIN_MODE;
	stmt->lineno = getLineNo(ctx);
	stmt->query = pstrdup(getFullText(ctx).c_str());
	if (is_explain_only)
	{
		stmt->is_explain_only = true;
		stmt->is_explain_analyze = false;
	}
	else
	{
		stmt->is_explain_only = false;
		stmt->is_explain_analyze = true;
	}

	if (pg_strncasecmp(on_off.c_str(), "on", len) == 0)
		stmt->val = true;
	else if (pg_strncasecmp(on_off.c_str(), "off", len) == 0)
		stmt->val = false;
	else
		return nullptr;

	attachPLtsql_fragment(ctx, (PLtsql_stmt *) stmt);
	return (PLtsql_stmt *) stmt;
}

PLtsql_stmt *
makeInsertBulkStatement(TSqlParser::Dml_statementContext *ctx)
{
	PLtsql_stmt_insert_bulk *stmt = (PLtsql_stmt_insert_bulk *) palloc0(sizeof(*stmt));
	TSqlParser::Bulk_insert_statementContext *bulk_ctx = ctx->bulk_insert_statement();
	std::vector<TSqlParser::Insert_bulk_column_definitionContext *> column_list = bulk_ctx->insert_bulk_column_definition();
	std::vector<TSqlParser::Bulk_insert_optionContext *> option_list = bulk_ctx->bulk_insert_option();

	std::string table_name;
	std::string schema_name;
	std::string db_name;
	stmt->column_refs = NIL;

	if (!bulk_ctx)
	{
		return nullptr;
	}

	stmt->cmd_type = PLTSQL_STMT_INSERT_BULK;
	if (bulk_ctx->ddl_object())
	{
		if (bulk_ctx->ddl_object()->local_id())
		{
			table_name = ::getFullText(bulk_ctx->ddl_object()->local_id()).c_str();
		}
		else if (bulk_ctx->ddl_object()->full_object_name())
		{
			if (bulk_ctx->ddl_object()->full_object_name()->object_name)
				table_name = stripQuoteFromId(bulk_ctx->ddl_object()->full_object_name()->object_name);
			if (bulk_ctx->ddl_object()->full_object_name()->schema)
				schema_name = stripQuoteFromId(bulk_ctx->ddl_object()->full_object_name()->schema);
			if (bulk_ctx->ddl_object()->full_object_name()->database)
				db_name = stripQuoteFromId(bulk_ctx->ddl_object()->full_object_name()->database);
		}
		if (!table_name.empty())
		{
			stmt->table_name = pstrdup(downcase_truncate_identifier(table_name.c_str(), table_name.length(), true));
		}
		if (!schema_name.empty())
		{
			stmt->schema_name = pstrdup(downcase_truncate_identifier(schema_name.c_str(), schema_name.length(), true));
		}
		if (!db_name.empty())
		{
			stmt->db_name = pstrdup(downcase_truncate_identifier(db_name.c_str(), db_name.length(), true));
		}

		/* create a list of columns to insert into */
		if (!column_list.empty())
		{
			for (size_t i = 0; i < column_list.size(); i++)
			{
				std::string column_refs;
				column_refs = ::stripQuoteFromId(column_list[i]->simple_column_name()->id());
				if (!column_refs.empty())
					stmt->column_refs = lappend(stmt->column_refs , pstrdup(downcase_truncate_identifier(column_refs.c_str(), column_refs.length(), true)));
			}
		}

		if (!option_list.empty())
		{
			for (size_t i = 0; i < option_list.size(); i++)
			{
				if (option_list[i]->ORDER())
					throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "insert bulk option order is not yet supported in babelfish", getLineAndPos(bulk_ctx->WITH()));

				else if (pg_strcasecmp("ROWS_PER_BATCH", ::getFullText(option_list[i]->id()).c_str()) == 0)
				{
					if (option_list[i]->expression())
						stmt->rows_per_batch = pstrdup(::getFullText(option_list[i]->expression()).c_str());
					else
						throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, format_errmsg("incorrect syntax near %s",
													::getFullText(option_list[i]->id()).c_str()),
													getLineAndPos(option_list[i]->expression()));
				}
				else if (pg_strcasecmp("KILOBYTES_PER_BATCH", ::getFullText(option_list[i]->id()).c_str()) == 0)
				{
					if (option_list[i]->expression())
						stmt->kilobytes_per_batch = pstrdup(::getFullText(option_list[i]->expression()).c_str());
					else
						throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, format_errmsg("incorrect syntax near %s",
													::getFullText(option_list[i]->id()).c_str()),
													getLineAndPos(option_list[i]->expression()));
				}
				else if (pg_strcasecmp("KEEP_NULLS", ::getFullText(option_list[i]->id()).c_str()) == 0)
					stmt->keep_nulls = true;

				else if (pg_strcasecmp("CHECK_CONSTRAINTS", ::getFullText(option_list[i]->id()).c_str()) == 0)
				{
					stmt->check_constraints = true;
				}
				else if (pg_strcasecmp("FIRE_TRIGGERS", ::getFullText(option_list[i]->id()).c_str()) == 0)
				{
					/* Throw Unsupported error only when escape hatch is set to strict. */
					if (escape_hatch_insert_bulk_options == EH_STRICT)
						throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "insert bulk option fire_triggers is not yet supported in babelfish", getLineAndPos(bulk_ctx->WITH()));
				}
				else if (pg_strcasecmp("TABLOCK", ::getFullText(option_list[i]->id()).c_str()) == 0)
				{
					/* Throw Unsupported error only when escape hatch is set to strict. */
					if (escape_hatch_insert_bulk_options == EH_STRICT)
						throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "insert bulk option tablock is not yet supported in babelfish", getLineAndPos(bulk_ctx->WITH()));
				}
				else
					throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, format_errmsg("invalid insert bulk option %s", ::getFullText(option_list[i]->id()).c_str()), getLineAndPos(bulk_ctx->WITH()));
			}
		}
	}
	attachPLtsql_fragment(ctx, (PLtsql_stmt *) stmt);
	return (PLtsql_stmt *) stmt;
}

static void
throwSyntaxErrorNear(tree::TerminalNode *node)
{
	auto		at = getLineAndPos(node);

	throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, format_errmsg("syntax error near %s at line %lu and character position %lu", ("'" + getFullText(node) + "'").c_str(), (int64_t) at.first, (int64_t) at.second), at);
}

/* the value of a string literal: without N and quotes, and with doubled quotes as one */
static std::string
stringLiteralValue(const std::string &literal)
{
	size_t		open = literal.find_first_of("'\"");
	std::string value;

	Assert(open != std::string::npos && literal.length() >= open + 2);
	for (size_t i = open + 1; i < literal.length() - 1; i++)
	{
		value += literal[i];
		if (literal[i] == literal[open])
			i++;
	}
	return value;
}

/*
 * EXEC (string + string ...).  The offsets in the text that rewrites need are
 * recorded for fragment.
 */
static PLtsql_stmt *
makeExecBatch(TSqlParser::Execute_bodyContext *body, int lineno, ParseTree *fragment)
{
	PLtsql_stmt_exec_batch *result = (PLtsql_stmt_exec_batch *) palloc0(sizeof(*result));
	std::vector<TSqlParser::Execute_var_stringContext *> strings = body->execute_var_string();
	Token	   *first = strings.front()->getStart();
	Token	   *last = strings.back()->getStop();

	result->cmd_type = PLTSQL_STMT_EXEC_BATCH;
	result->lineno = lineno;
	result->expr = makeTsqlExpr(first->getInputStream()->getText(misc::Interval(first->getStartIndex(), last->getStopIndex())), true);
	recordSelectFragmentOffsets(fragment, first->getStartIndex(), last->getStopIndex(), 0);

	/* AS and AT are judged when the statement runs, see check_exec_batch_context() */
	if (auto *as = body->execute_as_option())
	{
		std::string name = stringLiteralValue(getFullText(as->char_string()));

		if (name.empty())
			throwSyntaxErrorNear(as->LOGIN() ? as->LOGIN() : as->USER());
		(as->LOGIN() ? result->as_login : result->as_user) = pstrdup(name.c_str());
	}
	if (auto *at = body->execute_at_option())
	{
		result->at_server = pstrdup(stripQuoteFromId(at->id()).c_str());
		result->at_data_source = at->DATA_SOURCE() != nullptr;
	}
	else if (!body->execute_at_argument().empty())
		throwSyntaxErrorNear(body->RR_BRACKET());
	for (auto *arg : body->execute_at_argument())
	{
		if (arg->LOCAL_ID())
			getVarno(arg->LOCAL_ID());	/* an error if it is not declared */
	}

	return (PLtsql_stmt *) result;
}

PLtsql_stmt *
makeExecuteStatement(TSqlParser::Execute_statementContext *ctx)
{
	TSqlParser::Execute_bodyContext *body = ctx->execute_body();
	Assert(body);

	if (body->LR_BRACKET()) /* execute a character string */
	{
		return makeExecBatch(body, getLineNo(ctx), ctx->parent);
	}
	else /* execute a stored procedure or function */
	{
		return makeExecuteProcedure(ctx, "execute_statement");
	}
}

PLtsql_stmt *
makeDeclareCursorStatement(TSqlParser::Declare_cursorContext *ctx)
{
	Assert(ctx->cursor_name());
	/* Duplicate declarations use the same variable, and the executor finds them */
	PLtsql_var *curvar = lookup_cursor(ctx->cursor_name(), getLineNo(ctx), true);

	int cursor_option = 0;
	for (auto pctx : ctx->declare_cursor_options())
			cursor_option = read_extended_cursor_option(pctx, cursor_option);

	if (ctx->INSENSITIVE())
		cursor_option |= TSQL_CURSOR_OPT_STATIC;

	/* ANSI grammar */
	if (ctx->SCROLL())
	{
		if (!ctx->declare_cursor_options().empty())
			throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "mixture of ISO syntax and T-SQL extended syntax", getLineAndPos(ctx->SCROLL()));
		else
			cursor_option |= CURSOR_OPT_SCROLL;
	}

	if (ctx->READ() && ctx->ONLY())
	{
		if (cursor_option & TSQL_CURSOR_OPT_READ_ONLY)
			throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "both READ_ONLY and FOR READ ONLY cannot be specified on a cursor declaration", getLineAndPos(ctx->READ()));

		// note: SCROLL_LOCKS and OPTIMISTIC is not supported. so unsupported-feature error should be thrown already.
		if (cursor_option & TSQL_CURSOR_OPT_SCROLL_LOCKS)
			throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "both SCROLL_LOCKS and FOR READ ONLY cannot be specified on a cursor declaration", getLineAndPos(ctx->READ()));
		if (cursor_option & TSQL_CURSOR_OPT_OPTIMISTIC)
			throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "both OPTIMISTIC and FOR READ ONLY cannot be specified on a cursor declaration", getLineAndPos(ctx->READ()));
	}

	/*
	 * Other than pl/pgsql, T-SQL can distinguish a constant cursor (DECLARE CURSOR FOR QUERY)
	 * from a cursor variable (DECLARE @curvar CURSOR; SET @curvar = CURSOR FOR query).
	 * if query is given at declaration, mark it as constant.
	 * It is not assignable and it will affect cursor system function such as CURSOR_STATUS
	 */
	TSqlParser::Select_statement_standaloneContext *sctx = ctx->select_statement_standalone();
	if (sctx)
	{
		auto expr = makeTsqlExpr(sctx, false);
		curvar->cursor_explicit_expr = expr;
		curvar->cursor_explicit_argrow = -1;
		curvar->isconst = true;
	}

	PLtsql_stmt_decl_cursor *result = (PLtsql_stmt_decl_cursor *) palloc0(sizeof(PLtsql_stmt_decl_cursor));
	result->cmd_type = PLTSQL_STMT_DECL_CURSOR;
	result->lineno = getLineNo(ctx);
	result->curvar = curvar->dno;
	result->cursor_explicit_expr = curvar->cursor_explicit_expr;
	result->cursor_options = CURSOR_OPT_FAST_PLAN | cursor_option;

	return (PLtsql_stmt *) result;
}

PLtsql_stmt *
makeOpenCursorStatement(TSqlParser::Cursor_statementContext *ctx)
{
	Assert(ctx->OPEN());

	PLtsql_stmt_open *result = (PLtsql_stmt_open *) palloc0(sizeof(PLtsql_stmt_open));
	result->cmd_type = PLTSQL_STMT_OPEN;
	result->lineno = getLineNo(ctx);
	result->curvar = -1;
	result->cursor_options = CURSOR_OPT_FAST_PLAN;

	result->curvar = lookup_cursor(ctx->cursor_name(), getLineNo(ctx), false)->dno;
	result->global = ctx->GLOBAL() != nullptr;

	return (PLtsql_stmt *) result;
}

PLtsql_stmt *
makeFetchCursorStatement(TSqlParser::Fetch_cursorContext *ctx)
{
	PLtsql_stmt_fetch *result = (PLtsql_stmt_fetch *) palloc(sizeof(PLtsql_stmt_fetch));
	result->cmd_type = PLTSQL_STMT_FETCH;
	result->lineno = getLineNo(ctx);
	result->target = NULL;
	result->is_move = false;
	/* set direction defaults: */
	result->direction = FETCH_FORWARD;
	result->how_many = 1;
	result->expr = NULL;
	result->returns_multiple_rows = false;

	/* cursor_name */
	result->curvar = lookup_cursor(ctx->cursor_name(), getLineNo(ctx), false)->dno;
	result->global = ctx->GLOBAL() != nullptr;

	/* FETCH CURSOR without destination should be blocked inside a function. */

	if (is_compiling_create_function() && !ctx->INTO())
	{
		throw PGErrorWrapperException(ERROR, ERRCODE_INVALID_FUNCTION_DEFINITION, "SELECT statements included within a function cannot return data to a client.", getLineAndPos(ctx));
	}
	/* fetch option */
	if (ctx->NEXT()) {
		result->direction = FETCH_FORWARD;
	} else if (ctx->PRIOR()) {
		result->direction = FETCH_BACKWARD;
	} else if (ctx->FIRST()) {
		result->direction = FETCH_ABSOLUTE;
	} else if (ctx->LAST()) {
		result->direction = FETCH_ABSOLUTE;
		result->how_many = -1;
	} else if (ctx->ABSOLUTE()) {
		result->direction = FETCH_ABSOLUTE;
		result->expr = makeTsqlExpr(ctx->expression(), true);
	} else if (ctx->RELATIVE()) {
		result->direction = FETCH_RELATIVE;
		result->expr = makeTsqlExpr(ctx->expression(), true);
	} else {
		/* use default */
	}


	/* target handling: we'll do similar thing with read_into_scalar_list() */

	auto localIDs = ctx->LOCAL_ID();
	if (localIDs.empty()) /* no target */
		return (PLtsql_stmt *) result;

	if (localIDs.size() > 1024)
		throw PGErrorWrapperException(ERROR, ERRCODE_PROGRAM_LIMIT_EXCEEDED, "too many INTO variables specified", getLineAndPos(ctx->LOCAL_ID()[0]));

	PLtsql_row *row = (PLtsql_row *) palloc(sizeof(PLtsql_row));
	row->dtype = PLTSQL_DTYPE_ROW;
	row->refname = pstrdup("*internal*");
	row->lineno = getLineNo(ctx);
	row->rowtupdesc = NULL;
	row->nfields = localIDs.size();
	row->fieldnames = (char **) palloc(sizeof(char *) * row->nfields);
	row->varnos = (int *) palloc(sizeof(int) * row->nfields);

	for (size_t i=0; i<localIDs.size(); ++i)
	{
		std::string targetText = getFullText(localIDs[i]);
		const char *nameLookup = downcase_truncate_identifier(targetText.c_str(), targetText.length(), true);
		PLtsql_nsitem *nse = pltsql_ns_lookup(pltsql_ns_top(), false, nameLookup, nullptr, nullptr, nullptr);
		if (nse)
		{
			if (nse->itemtype == PLTSQL_NSTYPE_REC ||
			    nse->itemtype == PLTSQL_NSTYPE_TBL)
			{
				throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "FETCH into non-scalar type is not supported yet", getLineAndPos(localIDs[i]));
			}
			else if (nse->itemtype == PLTSQL_NSTYPE_VAR)
			{
				PLtsql_var *var = (PLtsql_var *) pltsql_Datums[nse->itemno];
				if (is_tsql_text_ntext_or_image_datatype(var->datatype->typoid))
					throw PGErrorWrapperException(ERROR, ERRCODE_DATATYPE_MISMATCH, "Cannot fetch into text, ntext, and image variables.", getLineAndPos(localIDs[i]));
			}
			/* please refer to read_into_scalar_list */
			row->fieldnames[i] = pstrdup(targetText.c_str());
			row->varnos[i] = nse->itemno;
		}
		else
			throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, format_errmsg("\"%s\" is not a known variable", targetText.c_str()), getLineAndPos(localIDs[i]));
	}

	pltsql_adddatum((PLtsql_datum *)row);
	result->target = (PLtsql_variable *) row;

	return (PLtsql_stmt *) result;
}

PLtsql_stmt *
makeCloseCursorStatement(TSqlParser::Cursor_statementContext *ctx)
{
	Assert(ctx->CLOSE());

	PLtsql_stmt_close *result = (PLtsql_stmt_close *) palloc0(sizeof(PLtsql_stmt_close));
	result->cmd_type = PLTSQL_STMT_CLOSE;
	result->lineno = getLineNo(ctx);
	result->curvar = -1;

	result->curvar = lookup_cursor(ctx->cursor_name(), getLineNo(ctx), false)->dno;
	result->global = ctx->GLOBAL() != nullptr;

	return (PLtsql_stmt *) result;
}

PLtsql_stmt *
makeDeallocateCursorStatement(TSqlParser::Cursor_statementContext *ctx)
{
	PLtsql_stmt_deallocate *result = (PLtsql_stmt_deallocate *) palloc0(sizeof(PLtsql_stmt_deallocate));
	result->cmd_type = PLTSQL_STMT_DEALLOCATE;
	result->lineno = getLineNo(ctx);;
	result->curvar = -1;

	result->curvar = lookup_cursor(ctx->cursor_name(), getLineNo(ctx), false)->dno;
	result->global = ctx->GLOBAL() != nullptr;

	return (PLtsql_stmt *) result;
}

PLtsql_stmt *
makeCursorStatement(TSqlParser::Cursor_statementContext *ctx)
{
	if (ctx->declare_cursor())
		return makeDeclareCursorStatement(ctx->declare_cursor());
	else if (ctx->OPEN())
		return makeOpenCursorStatement(ctx);
	else if (ctx->fetch_cursor())
		return makeFetchCursorStatement(ctx->fetch_cursor());
	else if (ctx->CLOSE())
		return makeCloseCursorStatement(ctx);
	else if (ctx->DEALLOCATE())
		return makeDeallocateCursorStatement(ctx);
	else
		Assert(0);
	return nullptr; /* not reachable. to bypass compilation warning */
}

PLtsql_stmt *
makeUseStatement(TSqlParser::Use_statementContext *ctx)
{
	PLtsql_stmt_usedb *result = (PLtsql_stmt_usedb *) palloc0(sizeof(PLtsql_stmt_usedb));
	result->cmd_type = PLTSQL_STMT_USEDB;
	result->lineno = getLineNo(ctx);

	Assert(ctx->id());
	std::string id_str = ::getFullText(ctx->id());
	if (ctx->id()->SQUARE_BRACKET_ID() || ctx->id()->DOUBLE_QUOTE_ID())
	{
		// remove [] or "" from the identifier
		id_str.erase(id_str.begin());
		id_str.erase(id_str.end() -1);
	}

	result->db_name = pstrdup(downcase_truncate_identifier(id_str.c_str(), id_str.length(), true));
	return (PLtsql_stmt *) result;
}

PLtsql_stmt *
makeKillStatement(TSqlParser::Kill_statementContext *ctx)
{
	PLtsql_stmt_kill *result = (PLtsql_stmt_kill *) palloc0(sizeof(*result));

	result->cmd_type = PLTSQL_STMT_KILL;
	result->lineno = getLineNo(ctx);

	/* 
	 * Only supporting numeric argument for the spid,
	 * other flavours of KILL are intercepted in the parser.
	 */
	if (ctx->kill_process()) {
		char *strtol_endptr;
		std::string spidStr = ::getFullText(ctx->kill_process());
		result->spid = (int) strtol(spidStr.c_str(), &strtol_endptr, 10);
	}

	return (PLtsql_stmt *) result;
}

PLtsql_stmt *
makeGrantdbStatement(TSqlParser::Security_statementContext *ctx)
{
	if (ctx->grant_statement())
	{
		auto grant = ctx->grant_statement();
		if (!grant->permission_object() && grant->permissions())
		{
			for (auto perm : grant->permissions()->permission())
			{
				auto single_perm = perm->single_permission();
				if (single_perm->CONNECT())
				{
					PLtsql_stmt_grantdb *result = (PLtsql_stmt_grantdb *) palloc0(sizeof(PLtsql_stmt_grantdb));
					result->cmd_type = PLTSQL_STMT_GRANTDB;
					result->lineno = getLineNo(grant);
					result->is_grant = true;
					List *grantee_list = NIL;
					for (auto prin : grant->principals()->principal_id())
					{
						if (prin->id())
						{
							std::string id_str = ::getFullText(prin->id());
							char *grantee_name = pstrdup(downcase_truncate_identifier(id_str.c_str(), id_str.length(), true));
							grantee_list = lappend(grantee_list, grantee_name);
						}
						if (prin->PUBLIC())
						{
							char *grantee_name = pstrdup(PUBLIC_ROLE_NAME);
							grantee_list = lappend(grantee_list, grantee_name);
						}
					}
					result->grantees = grantee_list;
					return (PLtsql_stmt *) result;
				}
			}
		}
		else if (grant->ON() && grant->permission_object() && grant->permission_object()->permission_object_type() && grant->permission_object()->permission_object_type()->SCHEMA())
		{
			if (grant->principals() && grant->permissions())
			{
				PLtsql_stmt_grantschema *result = (PLtsql_stmt_grantschema *) palloc0(sizeof(PLtsql_stmt_grantschema));
				result->cmd_type = PLTSQL_STMT_GRANTSCHEMA;
				result->lineno = getLineNo(grant);
				result->is_grant = true;
				std::string schema_name;
				if (grant->permission_object()->full_object_name()->object_name)
				{
					schema_name = stripQuoteFromId(grant->permission_object()->full_object_name()->object_name);
					if (string_matches(schema_name.c_str(), "information_schema"))
						schema_name = "information_schema_tsql";
					result->schema_name = pstrdup(downcase_truncate_identifier(schema_name.c_str(), schema_name.length(), true));
				}
				List *grantee_list = NIL;
				for (auto prin : grant->principals()->principal_id())
				{
					if (prin->id())
					{
						std::string id_str = stripQuoteFromId(prin->id());
						char *grantee_name = pstrdup(downcase_truncate_identifier(id_str.c_str(), id_str.length(), true));
						grantee_list = lappend(grantee_list, grantee_name);
					}
					if (prin->PUBLIC())
					{
						char *grantee_name = pstrdup(PUBLIC_ROLE_NAME);
						grantee_list = lappend(grantee_list, grantee_name);
					}
				}
				int privileges = 0;
				for (auto perm: grant->permissions()->permission())
				{
					auto single_perm = perm->single_permission();
					if (single_perm->EXECUTE())
						privileges |= ACL_EXECUTE;
					if (single_perm->EXEC())
						privileges |= ACL_EXECUTE;
					if (single_perm->SELECT())
						privileges |= ACL_SELECT;
					if (single_perm->INSERT())
						privileges |= ACL_INSERT;
					if (single_perm->UPDATE())
						privileges |= ACL_UPDATE;
					if (single_perm->DELETE())
						privileges |= ACL_DELETE;
					if (single_perm->REFERENCES())
						privileges |= ACL_REFERENCES;
				}
				result->privileges = privileges;
				if (grant->WITH())
					result->with_grant_option = true;
				result->grantees = grantee_list;
				return (PLtsql_stmt *) result;
			}
		}
	}

	else if (ctx->revoke_statement())
	{
		auto revoke = ctx->revoke_statement();
		if (!revoke->permission_object() && revoke->permissions())
		{
			for (auto perm : revoke->permissions()->permission())
			{
				auto single_perm = perm->single_permission();
				if (single_perm->CONNECT())
				{
					PLtsql_stmt_grantdb *result = (PLtsql_stmt_grantdb *) palloc0(sizeof(PLtsql_stmt_grantdb));
					result->cmd_type = PLTSQL_STMT_GRANTDB;
					result->lineno = getLineNo(revoke);
					result->is_grant = false;
					List *grantee_list = NIL;

					for (auto prin : revoke->principals()->principal_id())
					{
						if (prin->id())
						{
							std::string id_str = ::getFullText(prin->id());
							char *grantee_name = pstrdup(downcase_truncate_identifier(id_str.c_str(), id_str.length(), true));
							grantee_list = lappend(grantee_list, grantee_name);
						}
						if (prin->PUBLIC())
						{
							char *grantee_name = pstrdup(PUBLIC_ROLE_NAME);
							grantee_list = lappend(grantee_list, grantee_name);
						}
					}
					result->grantees = grantee_list;
					return (PLtsql_stmt *) result;
				}
			}
		}

		else if (revoke->ON() && revoke->permission_object() && revoke->permission_object()->permission_object_type() && revoke->permission_object()->permission_object_type()->SCHEMA())
		{
			if (revoke->principals() && revoke->permissions())
			{
				PLtsql_stmt_grantschema *result = (PLtsql_stmt_grantschema *) palloc0(sizeof(PLtsql_stmt_grantschema));
				result->cmd_type = PLTSQL_STMT_GRANTSCHEMA;
				result->lineno = getLineNo(revoke);
				result->is_grant = false;
				std::string schema_name;
				if (revoke->permission_object()->full_object_name()->object_name)
				{
					schema_name = stripQuoteFromId(revoke->permission_object()->full_object_name()->object_name);
					result->schema_name = pstrdup(downcase_truncate_identifier(schema_name.c_str(), schema_name.length(), true));
				}
				List *grantee_list = NIL;
				for (auto prin : revoke->principals()->principal_id())
				{
					if (prin->id())
					{
						std::string id_str = stripQuoteFromId(prin->id());
						char *grantee_name = pstrdup(downcase_truncate_identifier(id_str.c_str(), id_str.length(), true));
						grantee_list = lappend(grantee_list, grantee_name);
					}
					if (prin->PUBLIC())
					{
						char *grantee_name = pstrdup(PUBLIC_ROLE_NAME);
						grantee_list = lappend(grantee_list, grantee_name);
					}
				}
				int privileges = 0;
				for (auto perm: revoke->permissions()->permission())
				{
					auto single_perm = perm->single_permission();
					if (single_perm->EXECUTE())
						privileges |= ACL_EXECUTE;
					if (single_perm->EXEC())
						privileges |= ACL_EXECUTE;
					if (single_perm->SELECT())
						privileges |= ACL_SELECT;
					if (single_perm->INSERT())
						privileges |= ACL_INSERT;
					if (single_perm->UPDATE())
						privileges |= ACL_UPDATE;
					if (single_perm->DELETE())
						privileges |= ACL_DELETE;
					if (single_perm->REFERENCES())
						privileges |= ACL_REFERENCES;
				}
				result->privileges = privileges;
				result->grantees = grantee_list;
				return (PLtsql_stmt *) result;
			}
		}
	}

	PLtsql_stmt *result;
	result = makeExecSql(ctx);
	attachPLtsql_fragment(ctx, result);
	return result;
}

PLtsql_stmt *
makeTransactionStatement(TSqlParser::Transaction_statementContext *ctx)
{
	PLtsql_stmt *result;

	result = makeExecSql(ctx);

	PLtsql_stmt_execsql *stmt = (PLtsql_stmt_execsql *) result;

	stmt->txn_data = (PLtsql_txn_data *) palloc0(sizeof(PLtsql_txn_data));
	auto *localID = ctx->local_id();
	if (localID)
	{
		stmt->txn_data->txn_name_expr = makeTsqlExpr(::getFullText(localID), true);
	}
	else if(ctx->id())
	{
		std::string name = stripQuoteFromId(ctx->id());
		stmt->txn_data->txn_name = pstrdup(name.c_str());
	}

	return result;
}

std::vector<PLtsql_stmt *>
makeAnother(TSqlParser::Another_statementContext *ctx, tsqlBuilder &builder)
{
	std::vector<PLtsql_stmt *> result;
	std::map<PLtsql_stmt *, ParseTree *> declare_local_expr;

	if (ctx->declare_statement())
	{
		std::vector<PLtsql_stmt *> decl_result = makeDeclareStmt(ctx->declare_statement(), &declare_local_expr);
		result.insert(result.end(), decl_result.begin(), decl_result.end());
	}
	else if (ctx->set_statement())
		result.push_back(makeSetStatement(ctx->set_statement(), builder));
	else if (ctx->execute_statement())
		result.push_back(makeExecuteStatement(ctx->execute_statement()));
	else if (ctx->cursor_statement())
		result.push_back(makeCursorStatement(ctx->cursor_statement()));
	else if (ctx->security_statement() && (ctx->security_statement()->grant_statement() || ctx->security_statement()->revoke_statement()))
		result.push_back(makeGrantdbStatement(ctx->security_statement()));
	else if (ctx->security_statement())
		result.push_back(makeSQL(ctx->security_statement())); /* relaying security statement to main parser */
	else if (ctx->transaction_statement())
		result.push_back(makeTransactionStatement(ctx->transaction_statement())); /* relaying transaction statement to main parser */
	else if (ctx->use_statement())
		result.push_back(makeUseStatement(ctx->use_statement()));
	else if (ctx->kill_statement())
		result.push_back(makeKillStatement(ctx->kill_statement()));
	else if (ctx->reconfigure_statement())
	{
		PLtsql_stmt_reconfigure *stmt = (PLtsql_stmt_reconfigure *) palloc0(sizeof(*stmt));

		stmt->cmd_type = PLTSQL_STMT_RECONFIGURE;
		stmt->lineno = getLineNo(ctx->reconfigure_statement());
		result.push_back((PLtsql_stmt *) stmt);
	}

	// FIXME: handle remaining statement types

	for (PLtsql_stmt *stmt : result) 
	{
		// Associate each fragment with a tree node
		if (!declare_local_expr.empty() && declare_local_expr.find(stmt) != declare_local_expr.end()) 
		{
			attachPLtsql_fragment(declare_local_expr.at(stmt), stmt);	
		}
		else if (ctx->set_statement()) 
		{
			attachPLtsql_fragment(ctx->set_statement(), stmt);	
		}
		else 
		{
			attachPLtsql_fragment(ctx, stmt);
		}
	}

	return result;
}
	
// For stored procedure calls without EXECUTE keyword, with the procedure name as first thing in the batch:
PLtsql_stmt *
makeExecBodyBatch(TSqlParser::Execute_body_batchContext *ctx)
{
	return makeExecuteProcedure(ctx, "execute_body_batch");
}

// For stored procedure calls, or functions called with EXECUTE:
PLtsql_stmt *
makeExecuteProcedure(ParserRuleContext *ctx, std::string call_type) 
{	
	Assert(string_matches(call_type.c_str(), "execute_statement") || string_matches(call_type.c_str(), "execute_body_batch"));
	Assert(ctx);	
	
	TSqlParser::Func_proc_name_server_database_schemaContext *ctx_name = nullptr;
	TSqlParser::Execute_statement_argContext *func_proc_args = nullptr;
	TSqlParser::Execute_bodyContext *body = nullptr;
		
	std::string schema_name;
	std::string proc_name;
	std::string db_name;
	std::string name;		
	int lineno = getLineNo(ctx);
	int return_code_dno = -1;	
	std::string execKeywd = "EXEC"; // DO NOT CHANGE!
	int name_length = 0;
		
	// Use a boolean for convenience
	bool execute_statement = string_matches(call_type.c_str(), "execute_statement") ? true : false;
		
	size_t startPos = ctx->start->getStartIndex(); // start position of statement
	size_t namePos = -1;   // start position of procedure name
	size_t argPos = -1;	// start position of first argument	
	
	bool exec_with_recompile = false;  // indicates if WITH RECOMPILE was specified
	std::vector<TSqlParser::Execute_optionContext *> exec_options;	

	// Set up calltype-dependent values
	if (execute_statement) 
	{
		/* Executes a procedure with EXEC[UTE] keyword */
		TSqlParser::Execute_statementContext *ctxES = (TSqlParser::Execute_statementContext *) ctx;
			
		if (ctxES->EXECUTE()) execKeywd = "EXEC   ";  // same length as EXECUTE. DO NOT CHANGE!						
		body = ctxES->execute_body();
		Assert(body);
		
		ctx_name       = body->func_proc_name_server_database_schema();
		func_proc_args = body->execute_statement_arg();
		exec_options   = body->execute_option();		
	}
	else // execute_body_batch
	{
		/* Executes a procedure as first statement in the batch, without EXEC[UTE] keyword */
		TSqlParser::Execute_body_batchContext *ctxEBB = (TSqlParser::Execute_body_batchContext *) ctx;
		ctx_name       = ctxEBB->func_proc_name_server_database_schema();		
		func_proc_args = ctxEBB->execute_statement_arg();
		exec_options   = ctxEBB->execute_option();
		Assert(ctx_name);
	}

	for (TSqlParser::Execute_optionContext *opt : exec_options)
	{
		if (opt->RECOMPILE())
		{
			/* RECOMPILE option was specified; not processing any other options for now */
			exec_with_recompile = true;
			break;
		}
	}
	
	if (ctx_name) 
	{
		// Get the name of procedure being executed, and split up in parts
		name = ::getFullText(ctx_name);
		name_length = ctx_name->stop->getStopIndex() - ctx_name->start->getStartIndex() + 1;
		Assert(!name.empty());
		
		// Original position of the name
		namePos = ctx_name->start->getStartIndex();		
		
		if (ctx_name->database)
		{
			db_name = stripQuoteFromId(ctx_name->database);
		}

		if (ctx_name->schema)
		{
			schema_name = stripQuoteFromId(ctx_name->schema);
		}
		
		if (ctx_name->procedure)
		{
			proc_name = stripQuoteFromId(ctx_name->procedure);
		}
		
		// Note: previous code performed rewriting here for procedure names with leading dots (EXEC ..proc1)
		// This is now performed in exitFunc_proc_name_server_database_schema() which is called via the mutator (previously, it wasn't).

		if ((!proc_name.empty() && pg_strncasecmp(proc_name.c_str(), "sp_", 3) == 0) &&
			(schema_name.empty() || pg_strcasecmp(schema_name.c_str(), "dbo") == 0))
		{
			/*
			 * For sp_ prefixed procedures remove database and schema portion if schema name is empty or dbo
			 * We do this because db.dbo.sp_proc should be searched in sys and master.dbo schema as well
			 */
			name.replace(name.begin(), name.end(), proc_name);
			name_length = proc_name.length();
		}
		else if (is_sp_proc(proc_name) && !schema_name.empty() && pg_strcasecmp(schema_name.c_str(), "sys") == 0)
		{
			/*
			 * These sys.sp_procs do not actually exists in sys schema
			 * We handle them as different statement in iterative executor
			 * so only keep the proc name and discard everything else
			 */
			name.replace(name.begin(), name.end(), proc_name);
			name_length = proc_name.length();
		}
	}	
			
	if (!ctx_name && execute_statement) 
	{
		// LOCAL_ID can be placed on return_status and/or proc_var. choose the corresponding index, depending on whether return_status exists or not
		Assert(body->proc_var);
		name = ::getFullText(body->return_status ? body->LOCAL_ID()[1] : body->LOCAL_ID()[0]);
		Assert(!name.empty());	
		
		namePos = body->proc_var->getStartIndex();		
	}

	if (execute_statement) 
	{
		// Check for return status variable: EXEC @var = proc
		auto *localID = body->return_status ? body->LOCAL_ID()[0] : nullptr;
		if (localID)
		{
			return_code_dno = getVarno(localID);	
		}
	}
			
	if (is_sp_proc(name))
	{
		// If this is one of the special stored procs, exit here
		PLtsql_stmt *sp = makeSpStatement(name, func_proc_args, lineno, return_code_dno);

		if (!db_name.empty())
			((PLtsql_stmt_exec_sp *) sp)->db_name = pstrdup(downcase_truncate_identifier(db_name.c_str(), db_name.length(), true));
		return sp;
	}
	
	// Build the statement
	PLtsql_stmt_exec *result = (PLtsql_stmt_exec *) palloc0(sizeof(*result));
	result->cmd_type = PLTSQL_STMT_EXEC;
	result->lineno = lineno;
	result->is_call = true;
	result->return_code_dno = return_code_dno;
	result->paramno = 0;
	result->params = NIL;
	result->exec_with_recompile = exec_with_recompile;	

	/* EXEC @name may name sp_executesql, which is not a procedure */
	result->exec_sp_name_dno = -1;
	if (execute_statement && body->proc_var)
		result->exec_sp = makeSpExecutesqlAlternative(body, lineno, &result->exec_sp_name_dno);

	// Handle name parts
	if (!proc_name.empty())
	{
		result->proc_name = pstrdup(downcase_truncate_identifier(proc_name.c_str(), proc_name.length(), true));
	}
	else
		result->proc_name = pstrdup("");
	if (!schema_name.empty())
	{
		result->schema_name = pstrdup(downcase_truncate_identifier(schema_name.c_str(), schema_name.length(), true));
	}
	if (!db_name.empty())
 	{
		result->db_name = pstrdup(downcase_truncate_identifier(db_name.c_str(), db_name.length(), true));
 	}

	// Handle arguments
	if (func_proc_args)
	{
		argPos = func_proc_args->start->getStartIndex();
		std::vector<tsql_exec_param *> params;
		makeSpParams(func_proc_args, params);
		for (size_t i = 0; i < params.size(); i++) 
		{
			result->params = lappend(result->params, params[i]);
			result->paramno++;
		}
	}

	// For execute_body_batch, there was no EXEC[UTE] keyword, so 'EXEC ' will be prepended; 
	// must account for the resulting offset
	if (!execute_statement) 
	{
		namePos += fragment_EXEC_prefix.length();
		argPos  += fragment_EXEC_prefix.length();
	}
	
	// If there is a comment preceding the statement, startPos will be > 0
	namePos -= startPos;
	Assert(namePos >= 0);

	// Build the statement text
	std::stringstream ss;	
	if (execute_statement) 
	{
		// In order for rewriting of the arguments to work correctly, they should be at the same position as in the original
		// SQL text. 
		ss << execKeywd;
	}
	else 
	{
		// For proc execution without EXECUTE, prepend 'EXEC '
		ss << fragment_EXEC_prefix;
	}
	int ssPos = ss.str().length();
	
	// Because whitespace and comments will be ignored by the logic below, spaces are added as needed 
	// to keep the tokens at the same offsets as originally; this is required for rewriting	
	int spacesNeeded = (namePos - ssPos);	
	
	ss << std::string(spacesNeeded, ' ');
	ssPos += spacesNeeded;
			
	ss << name;
	ssPos += name_length;
	
	if (func_proc_args) 
	{
		argPos -= startPos;
		spacesNeeded = (argPos - ssPos);
		Assert(spacesNeeded >= 0);
		
		ss << std::string(spacesNeeded, ' ');
		ssPos += spacesNeeded;
		
		ss << ::getFullText(func_proc_args);		
	}
	
	if (exec_with_recompile)
	{
		/* 
		 * When displaying the query plan, indicate that EXECUTE ... WITH RECOMPILE was specified.
		 * This may be relevant for understanding the plan.
		 */
		ss << " /* EXECUTE WITH RECOMPILE */";
	}
		
	std::string expr_query = ss.str();
	result->expr = makeTsqlExpr(expr_query, false);

	return (PLtsql_stmt *) result;
}

/* DBCC OPENTRAN [(database)] [WITH TABLERESULTS, NO_INFOMSGS]: a call of a procedure */
PLtsql_stmt *
makeDbccOpentranStatement(TSqlParser::Dbcc_statementContext *ctx)
{
	std::string database = "0";
	bool table = false;
	bool quiet = false;

	if (ctx->expression_list())
	{
		if (ctx->expression_list()->expression().size() != 1)
			throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR,
				"Incorrect number of parameters specified for this DBCC statement.", getLineAndPos(ctx));
		database = ::getFullText(ctx->expression_list());
		if (database[0] == '@' || database.find('(') != std::string::npos)
			throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED,
				"DBCC OPENTRAN with a variable or an expression for the database is not currently supported in Babelfish", getLineAndPos(ctx));
		if (database.size() > 2 && (database[0] == 'N' || database[0] == 'n') && database[1] == '\'')
			database = database.substr(1);
		if (database.size() >= 2 && (database[0] == '\'' || database[0] == '"' || database[0] == '['))
			database = database.substr(1, database.size() - 2);
	}
	if (ctx->dbcc_options())
	{
		for (auto option : ctx->dbcc_options()->ID())
		{
			std::string name = option->getText();

			if (pg_strcasecmp(name.c_str(), "TABLERESULTS") == 0)
				table = true;
			else if (pg_strcasecmp(name.c_str(), "NO_INFOMSGS") == 0)
				quiet = true;
			else
				throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR,
					format_errmsg("'%s' is not a recognized option.", name.c_str()), getLineAndPos(ctx->dbcc_options()));
		}
	}

	std::string literal = "'";
	for (char c : database)
	{
		literal += c;
		if (c == '\'')
			literal += c;
	}
	literal += "'";

	PLtsql_stmt_exec *result = (PLtsql_stmt_exec *) palloc0(sizeof(*result));
	result->cmd_type = PLTSQL_STMT_EXEC;
	result->lineno = getLineNo(ctx);
	result->is_call = true;
	result->return_code_dno = -1;
	result->exec_sp_name_dno = -1;
	result->schema_name = pstrdup("sys");
	result->proc_name = pstrdup("babelfish_dbcc_opentran");
	for (const std::string& arg : {literal, std::string(table ? "1" : "0"), std::string(quiet ? "1" : "0")})
	{
		tsql_exec_param *p = (tsql_exec_param *) palloc0(sizeof(*p));

		p->varno = -1;
		p->mode = FUNC_PARAM_IN;
		p->expr = makeTsqlExpr(arg, true);
		result->params = lappend(result->params, p);
		result->paramno++;
	}
	result->expr = makeTsqlExpr("EXEC sys.babelfish_dbcc_opentran " + literal + (table ? ", 1" : ", 0") + (quiet ? ", 1" : ", 0"), false);
	return (PLtsql_stmt *) result;
}

/* DBCC SQLPERF(LOGSPACE) [WITH NO_INFOMSGS], the only form of SQLPERF that is supported */
bool
is_dbcc_sqlperf_logspace(TSqlParser::Dbcc_statementContext *ctx)
{
	return ctx->dbcc_command() && ctx->dbcc_command()->SQLPERF() && ctx->expression_list() &&
		pg_strcasecmp(::getFullText(ctx->expression_list()).c_str(), "LOGSPACE") == 0 &&
		(!ctx->dbcc_options() || pg_strcasecmp(::getFullText(ctx->dbcc_options()).c_str(), "NO_INFOMSGS") == 0);
}

/* It returns rows, also into INSERT ... EXEC, so it is executed as a procedure */
PLtsql_stmt*
makeDbccLogspaceStatement(TSqlParser::Dbcc_statementContext *ctx)
{
	PLtsql_stmt_exec *stmt = (PLtsql_stmt_exec *) palloc0(sizeof(*stmt));
	const char *proc_name = ctx->dbcc_options() ? "sp_babelfish_logspace" : "sp_babelfish_logspace_with_message";

	stmt->cmd_type = PLTSQL_STMT_EXEC;
	stmt->lineno = getLineNo(ctx);
	stmt->is_call = true;
	stmt->return_code_dno = -1;
	stmt->exec_sp_name_dno = -1;
	stmt->schema_name = pstrdup("sys");
	stmt->proc_name = pstrdup(proc_name);
	stmt->expr = makeTsqlExpr(std::string("EXEC sys.") + proc_name, false);
	return (PLtsql_stmt *) stmt;
}

PLtsql_stmt*
makeDbccCheckidentStatement(TSqlParser::Dbcc_statementContext *ctx)
{
	PLtsql_stmt_dbcc *stmt = (PLtsql_stmt_dbcc *) palloc0(sizeof(*stmt));

	std::string	new_reseed_value;
	std::string	input_str;
	int	i;
	char	*db_name = NULL;
	char	*schema_name = NULL;
	char	*table_name = NULL;
	char	*input_str_to_split;
	char	**splited_object_name;
	bool	is_reseed = true;
	bool	no_infomsgs = false;

	stmt->cmd_type = PLTSQL_STMT_DBCC;
	stmt->dbcc_stmt_type = PLTSQL_DBCC_CHECKIDENT;

	/* 
	 * FIXME: the table name and new value arguments can be local variables. The grammar supports this but 
	 * the processing below does not yet. These cases are currently caught in TsqlUnsupportedFeatureHandler 
	 * and a polite error message is raised. Consequently, we should never get here for those cases, and
	 * for clarity, the two Assert(0) statements are marking those locations which we should never arrive at. 
	 */
	if (ctx->dbcc_table_name())
	{
		if (ctx->dbcc_table_name()->table)
		{
			input_str = stripQuoteFromId(ctx->dbcc_table_name()->table);
		}
		else if (ctx->dbcc_table_name()->char_string())
		{
			input_str = ctx->dbcc_table_name()->char_string()->STRING()->getSymbol()->getText();
			if (input_str.length() <= 2)
				throw PGErrorWrapperException(ERROR, ERRCODE_INVALID_PARAMETER_VALUE,
					       	"Parameter 1 is incorrect for this DBCC statement",
					       	getLineAndPos(ctx->dbcc_table_name()));
			input_str = input_str.substr(1, input_str.length()-2);
		}
		else if (ctx->dbcc_table_name()->local_id())
		{
			// This is already caught in TsqlUnsupportedFeatureHandler, so we should not get here
			Assert(0);
		}

		if (ctx->RESEED())
		{
			if (ctx->checkident_new_value())
			{
				if (ctx->checkident_new_value()->local_id())
				{
					// This is already caught in TsqlUnsupportedFeatureHandler, so we should not get here
					Assert(0);
				}

				if (ctx->MINUS())
					stmt->dbcc_stmt_data.dbcc_checkident.new_reseed_value = pstrdup((ctx->checkident_new_value()->getText().insert(0,"-")).c_str());
				else
					stmt->dbcc_stmt_data.dbcc_checkident.new_reseed_value = pstrdup((ctx->checkident_new_value()->getText()).c_str());
			}
		}
		else if (ctx->NORESEED())
		{
			is_reseed = false;
		}

		if(ctx->dbcc_options())
		{
			if (pg_strcasecmp(::getFullText(ctx->dbcc_options()).c_str(), "NO_INFOMSGS") == 0)
			{
				no_infomsgs = true;
			}
			else
			{
				throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR,
					format_errmsg("\'%s\' is not a recognized option",
						::getFullText(ctx->dbcc_options()).c_str()),
							getLineAndPos(ctx->dbcc_options()));
			}
		}
	}

	input_str_to_split = pstrdup(input_str.c_str());

	/* strip trailing whitespace from input string */
	i = strlen(input_str_to_split);
	while (i > 0 && isspace((unsigned char) input_str_to_split[i - 1]))
		input_str_to_split[--i] = '\0';

	splited_object_name = split_object_name(input_str_to_split);
	db_name = !strcmp(splited_object_name[1], "")? NULL : splited_object_name[1];
	schema_name = !strcmp(splited_object_name[2], "")? NULL : splited_object_name[2];
	table_name = !strcmp(splited_object_name[3], "")? NULL : splited_object_name[3];

	if(db_name)
	{
		stmt->dbcc_stmt_data.dbcc_checkident.db_name = pstrdup(downcase_truncate_identifier(db_name, strlen(db_name), true));
		pfree(db_name);
	}
	if(schema_name)
	{
		stmt->dbcc_stmt_data.dbcc_checkident.schema_name = pstrdup(downcase_truncate_identifier(schema_name, strlen(schema_name), true));
		pfree(schema_name);
	}
	if(table_name)
	{
		stmt->dbcc_stmt_data.dbcc_checkident.table_name = pstrdup(downcase_truncate_identifier(table_name, strlen(table_name), true));
		pfree(table_name);
	}
	stmt->dbcc_stmt_data.dbcc_checkident.is_reseed = is_reseed;
	stmt->dbcc_stmt_data.dbcc_checkident.no_infomsgs = no_infomsgs;

	pfree(splited_object_name);
	pfree(input_str_to_split);
	
	attachPLtsql_fragment(ctx, (PLtsql_stmt *) stmt);
	return (PLtsql_stmt *) stmt;
}

// helper function to create target row
PLtsql_row *
create_select_target_row(const char *refname, size_t nfields, int lineno)
{
	/* prepare target if it is not ready */
	PLtsql_row *target = (PLtsql_row *) palloc0(sizeof(*target));
	target->dtype = PLTSQL_DTYPE_ROW;
	target->refname = (char *) refname;
	target->lineno = lineno;
	target->rowtupdesc = NULL;
	target->nfields = nfields;
	target->fieldnames = (char **) palloc(sizeof(char *) * target->nfields);
	target->varnos = (int *) palloc(sizeof(int) * target->nfields);
	return target;
}

// Add target column to target row for assignment
void add_assignment_target_field(PLtsql_row *target, antlr4::tree::TerminalNode *localId, size_t idx, bool is_select = true)
{
	std::string targetText = getFullText(localId);
	const char *nameLookup = downcase_truncate_identifier(targetText.c_str(), targetText.length(), true);
	PLtsql_nsitem *nse = pltsql_ns_lookup(pltsql_ns_top(), false, nameLookup, nullptr, nullptr, nullptr);
	if (!nse)
		throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, format_errmsg("\"%s\" is not a known variable", targetText.c_str()), getLineAndPos(localId));

	target->varnos[idx] = nse->itemno;
	if (nse->itemno >= 0 && nse->itemno < pltsql_nDatums)
	{
		PLtsql_var *var = (PLtsql_var *) pltsql_Datums[nse->itemno];
		target->fieldnames[idx] = var->refname;
	}
	else
		target->fieldnames[idx] = NULL;

	// DECLARE @v=0; SELECT @v+=1, @v+=2;
	// In tsql, @v will have 3 because @v+=1 and @v+=2 is executed sequentially. We cannot support this case.
	for (size_t i=0; i<idx; ++i)
		if (is_select && target->varnos[i] == nse->itemno)
			throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, format_errmsg("Babelfish does not support assignment to the same variable in SELECT. variable name: \"%s\"", targetText.c_str()), getLineAndPos(localId));
}

void process_execsql_destination_select(TSqlParser::Select_statement_standaloneContext* ctx, PLtsql_stmt_execsql *stmt)
{
	TSqlParser::Query_specificationContext *qctx = get_query_specification(ctx->select_statement());
	Assert(qctx);

	/* check select stmt has INTO-clause */
	if (qctx->INTO()) {
		// FIXME: we need a special handling for INTO-clause.
		return;
	}

	/* check select elem has assingment */
	PLtsql_row *target = NULL;

	Assert(qctx->select_list());
	std::vector<TSqlParser::Select_list_elemContext *> select_elems = qctx->select_list()->select_list_elem();
	for (size_t i=0; i<select_elems.size(); ++i)
	{
		TSqlParser::Select_list_elemContext *elem = select_elems[i];

		if (elem->EQUAL() || elem->assignment_operator())
		{
			if (i>0 && !target) /* one of preceeding elems doesn't have destination */
				throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, "A SELECT statement that assigns a value to a variable must not be combined with data-retrieval operations", getLineAndPos(elem));

			if (!target)
				target = create_select_target_row("(select target)", select_elems.size(), getLineNo(elem));

			add_assignment_target_field(target, elem->LOCAL_ID(), i);

			if (elem->EQUAL())
			{
				/*
				 * In PG main parser, @a=expr will be treated as a boolean expression to compare @a and expr. This is different T-SQL expected.
				 * We have re-written it as @a = sys.pltsql_assign_var(dno, expr) (check process_query_specification) so that appropriate result 
				 * of expr is assigned to destination var dynamically and now we just need to remove '@a=' from the query string so that main parser 
				 * will return the expected result.
				 */
				removeTokenStringFromQuery(stmt->sqlstmt, elem->LOCAL_ID(), ctx);
				removeTokenStringFromQuery(stmt->sqlstmt, elem->EQUAL(), ctx);
			}
			else
			{
				Assert(elem->assignment_operator());

				/* 
				 * select with assignment_operator must be re-written already, check process_query_specification.
				 * For example,  @var += expr is already re-written to @var += sys.pltsql_assign_var(dno, "@var" + (expr))
				 * Now, We'll rewrite the query similar with EQUAL() but we need to remove '@var +=' from query string.
				 */
				removeTokenStringFromQuery(stmt->sqlstmt, elem->LOCAL_ID(), ctx);
				removeCtxStringFromQuery(stmt->sqlstmt, elem->assignment_operator(), ctx);
			}
		}
		else
		{
			if (target) /* one of preceeding elems has a destination */
				throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, "A SELECT statement that assigns a value to a variable must not be combined with data-retrieval operations", getLineAndPos(elem));
		}
	}

	if (target)
	{
		pltsql_adddatum((PLtsql_datum *) target);

		stmt->target = (PLtsql_variable *)target;
		stmt->is_tsql_select_assign_stmt = true;
	}
	else
	{
		TSqlParser::For_clauseContext *fctx = ctx->select_statement()->for_clause();
		bool		xml_type = false;

		stmt->need_to_push_result = true;
		if (fctx)
		{
			for (auto *directive : fctx->xml_common_directives())
				xml_type = xml_type || directive->TYPE();
		}
		/* with TYPE the result is a column like any other, also for INSERT ... EXEC */
		if (fctx && fctx->XML() && !xml_type)
			stmt->for_clause = "FOR XML";
		else if (fctx && fctx->JSON())
			stmt->for_clause = "FOR JSON";
	}
}

/* the operator of an assignment_operator, or null */
static tree::TerminalNode *
assign_operator_token(TSqlParser::Assignment_operatorContext *ao)
{
	if (!ao) return nullptr;
	if (ao->PLUS_ASSIGN()) return ao->PLUS_ASSIGN();
	if (ao->MINUS_ASSIGN()) return ao->MINUS_ASSIGN();
	if (ao->MULT_ASSIGN()) return ao->MULT_ASSIGN();
	if (ao->DIV_ASSIGN()) return ao->DIV_ASSIGN();
	if (ao->MOD_ASSIGN()) return ao->MOD_ASSIGN();
	if (ao->AND_ASSIGN()) return ao->AND_ASSIGN();
	if (ao->XOR_ASSIGN()) return ao->XOR_ASSIGN();
	if (ao->OR_ASSIGN()) return ao->OR_ASSIGN();
	return nullptr;
}

/* a form that is not supported: the error comes when the statement runs, so that the procedure can be created */
static void
refuse_at_run_time(PLtsql_stmt_execsql *stmt, const char *message)
{
	if (!stmt->refused)
		stmt->refused = pstrdup(message);
}

/* does an expression, without blanks, have a CAST? One that is only a string has not, whatever the string is. */
static bool
has_own_cast(const std::string &expr)
{
	std::string lower = expr;
	size_t		start = lower.find_first_not_of('(');

	std::transform(lower.begin(), lower.end(), lower.begin(), [] (unsigned char c) { return std::tolower(c); });
	if (start != std::string::npos && lower[start] == 'n' && start + 1 < lower.size() && lower[start + 1] == '\'')
		++start;
	if (start != std::string::npos && (lower[start] == '\'' || lower[start] == '"'))
	{
		size_t		end = start + 1;

		/* the end of the string: a doubled quote is part of it */
		while (end < lower.size() && (lower[end] != lower[start] || (end + 1 < lower.size() && lower[end + 1] == lower[start])))
			end += lower[end] == lower[start] ? 2 : 1;
		if (end >= lower.size() || lower.find_first_not_of(')', end + 1) == std::string::npos)
			return false;
	}
	return lower.find("cast") != std::string::npos || lower.find("convert") != std::string::npos || lower.find("parse") != std::string::npos;
}

/*
 * The SET clause of an UPDATE with variables or compound assignments:
 *
 *	c += e			c = t.c + (e)
 *	@v = e			RETURNING sys.pltsql_assign_var(@v, e)
 *	@v += e			RETURNING sys.pltsql_assign_var(@v, "@v" + (e))
 *	@v = c = e		c = e and RETURNING sys.pltsql_assign_var(@v, <new value of c>)
 *
 * With an OUTPUT clause the assignments are at the front of its list, and the
 * analysis takes them out of it: see bbf_update_set_values.
 *
 * For each row SQL Server does all that assigns to a variable first, from the
 * left to the right, @v = c = e included. The other columns are computed after
 * that, wherever they are in the clause, with the last value of each variable:
 * in b = @v, @v = a the column b gets a. All columns that are read have the
 * values before the update. Here a column is computed before RETURNING is, so
 * the analysis puts the value of @v there in its place, and makes the columns
 * in RETURNING the old ones, except for those marked with sys.bbf_set_value:
 * see bbf_update_set_values in update_set.c.
 *
 * read_as is what a column of the target is qualified with where it is read,
 * and new_as where the new value is meant. base_column gives the name of the
 * column to set, and prepares an expression.
 */
static void
rewrite_update_set(TSqlParser::Update_statementContext *uctx, PLtsql_stmt_execsql *stmt,
				   const std::string &read_as, const std::string &new_as,
				   std::function<std::string(TSqlParser::Full_column_nameContext *)> base_column,
				   std::function<void(TSqlParser::ExpressionContext *)> prepare)
{
	std::vector<TSqlParser::Update_elemContext *> elems = uctx->update_elem();
	std::vector<std::string> set_items(elems.size());
	std::string set_list;
	std::string returning;
	PLtsql_row *target = nullptr;
	size_t		nvars = 0;
	size_t		nret = 0;
	bool		compound = false;

	for (auto elem : elems)
	{
		if (elem->LOCAL_ID())
			++nvars;
		if (elem->assignment_operator())
			compound = true;
	}
	if (nvars == 0 && !compound && !prepare)
		return;
	if (nvars > 0)
		target = create_select_target_row("(select target)", nvars, getLineNo(uctx->SET()));
	if (prepare)
		for (auto elem : elems)
			if (elem->expression() && (!elem->full_column_name() || elem->full_column_name()->column_name))
				prepare(elem->expression());

	for (size_t i = 0; i < elems.size(); ++i)
	{
		auto		elem = elems[i];
		auto		col = elem->full_column_name();
		auto		ex = elem->expression();
		tree::TerminalNode *aop = assign_operator_token(elem->assignment_operator());

		if (!ex || (col && !col->column_name))
		{
			/* column.method(...) */
			set_items[i] = merge_render_sql(elem);
			continue;
		}

		std::string text = merge_render_sql(ex);

		if (col)
		{
			std::string column = base_column(col);

			set_items[i] = column + " = ";
			if (aop)
				set_items[i] += (read_as.empty() ? "" : read_as + ".") + merge_id_text(col->column_name) + " " + rewrite_assign_operator(aop) + " (" + text + ")";
			else
				set_items[i] += text;
			text = "sys.bbf_set_value(" + (new_as.empty() ? "" : new_as + ".") + column + ")";
		}
		if (!elem->LOCAL_ID())
			continue;

		std::string name = ::getFullText(elem->LOCAL_ID());

		add_assignment_target_field(target, elem->LOCAL_ID(), nret, false);
		/* SQL Server does not go from the left to the right here: @v keeps the value of the first one */
		if (col && std::find(target->varnos, target->varnos + nret, target->varnos[nret]) != target->varnos + nret)
			refuse_at_run_time(stmt, "An assignment to a variable and a column in the SET clause of UPDATE is not supported in Babelfish after another assignment to the same variable.");
		if (target->varnos[nret] < 0 || target->varnos[nret] >= pltsql_nDatums)
			throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, format_errmsg("\"%s\" is not a known variable", name.c_str()), getLineAndPos(elem));
		if (!col && aop)
			text = "\"" + name + "\" " + rewrite_assign_operator(aop) + " (" + text + ")";

		PLtsql_var *var = (PLtsql_var *) pltsql_Datums[target->varnos[nret]];
		std::string type = variable_type_text(var);

		/*
		 * A string that is too long is an error here, and is not cut: see
		 * strict_length. A CAST in the expression must not be taken for ours.
		 */
		if (var->datatype->atttypmod >= 0 && (type.find("char") != std::string::npos || type.find("binary") != std::string::npos) &&
			has_own_cast(ex->getText()))
			text = "sys.bbf_assigned_value(" + text + ")";
		returning += (nret ? ", " : "") + std::string("sys.pltsql_assign_var(") + std::to_string(target->varnos[nret]) +
			", cast((" + text + ") as " + type + "))";
		++nret;
	}

	for (auto &item : set_items)
		if (!item.empty())
			set_list += (set_list.empty() ? "" : ", ") + item;
	/* only variables: see tsql_set_list */
	if (set_list.empty())
		set_list = "bbf_no_column = 0";
	merge_replace(elems.front()->getStart()->getStartIndex(), elems.back()->getStop()->getStopIndex(), elems.front()->getStart(), set_list);

	stmt->sets_variables = target != nullptr;
	if (target && uctx->output_clause())
		merge_insert_at(uctx->output_clause()->OUTPUT()->getSymbol()->getStopIndex() + 1, " " + returning + ",", uctx);
	else if (target)
	{
		/* a semicolon would come before RETURNING */
		if (uctx->SEMI())
			removeTokenStringFromQuery(stmt->sqlstmt, uctx->SEMI(), uctx);

		pltsql_adddatum((PLtsql_datum *) target);
		stmt->target = (PLtsql_variable *) target;
		stmt->is_tsql_select_assign_stmt = true;
		stmt->sqlstmt->query = psprintf("%s RETURNING %s", stmt->sqlstmt->query, returning.c_str());
	}
}

void process_execsql_destination_update(TSqlParser::Update_statementContext *uctx, PLtsql_stmt_execsql *stmt)
{
	auto		ddl = uctx->ddl_object();

	/* UPDATE of a common table expression: process_execsql_cte_dml */
	if (!ddl || merge_cte_is_target(uctx->with_expression(), ddl))
		return;

	/* what the table is called in the statement */
	std::string name;
	auto		item = target_item(ddl, uctx->table_sources());

	if (item && !item->as_table_alias().empty() && item->as_table_alias(0)->table_alias())
		name = merge_id_text(item->as_table_alias(0)->table_alias()->id());
	else if (ddl->full_object_name())
		name = merge_id_text(ddl->full_object_name()->object_name);
	/* a table variable has another name for the backend: its columns go without a qualifier */

	rewrite_update_set(uctx, stmt, name, name,
					   [] (TSqlParser::Full_column_nameContext *col) { return merge_id_text(col->column_name); }, nullptr);
}

void process_execsql_destination(TSqlParser::Dml_statementContext *ctx, PLtsql_stmt_execsql *stmt)
{
	Assert(ctx);
	Assert(stmt);

	if (ctx->select_statement_standalone())
	{
		process_execsql_destination_select(ctx->select_statement_standalone(), stmt);
	}
	else if (ctx->update_statement())
	{
		process_execsql_destination_update(ctx->update_statement(), stmt);
	}
}


/*
 * MERGE.  T-SQL MERGE is translated, by rewriting the statement text, to the
 * native PostgreSQL MERGE that the backend grammar accepts (MergeStmt):
 *
 *   MERGE [TOP (n)] [INTO] tgt [WITH (hints)] [[AS] a] USING src ON cond
 *     WHEN [NOT] MATCHED [BY TARGET|SOURCE] [AND c] THEN UPDATE SET .. | DELETE | INSERT ..
 *     [OUTPUT ..] [OPTION (..)] ;
 *
 * becomes
 *
 *   MERGE INTO tgt [a] USING src ON cond WHEN .. THEN ..
 *     RETURNING WITH (OLD AS deleted, NEW AS inserted) ..
 *
 * What changes: INTO is added, table and query hints are removed (HOLDLOCK and
 * SERIALIZABLE are remembered in stmt->is_merge_holdlock), the SET targets lose
 * their qualifier (PostgreSQL wants bare column names), compound assignments
 * (col += x) become col = tgt.col + (x), OUTPUT becomes RETURNING with
 * deleted/inserted bound to OLD/NEW, $action becomes merge_action(), and
 * OUTPUT ... INTO becomes a data-modifying CTE that feeds an INSERT.
 *
 * Every rewrite is registered in rewritten_query_fragment, which is applied
 * together with the rewrites of the low-level rules (names, local ids).  The
 * fragments must not overlap, so the ones that a removal covers are dropped.
 */
static void
merge_erase_fragments(size_t start, size_t stop)
{
	rewritten_query_fragment.erase(rewritten_query_fragment.lower_bound(start), rewritten_query_fragment.upper_bound(stop));
	local_id_positions.erase(local_id_positions.lower_bound(start), local_id_positions.upper_bound(stop));
}

static void
merge_replace(size_t start, size_t stop, antlr4::Token *anyTok, const std::string &repl)
{
	std::string orig = anyTok->getInputStream()->getText(misc::Interval(start, stop));

	merge_erase_fragments(start, stop);
	rewritten_query_fragment.emplace(std::make_pair(start, std::make_pair(orig, repl)));
}

static void
merge_replace_tok(tree::TerminalNode *t, const std::string &repl)
{
	merge_replace(t->getSymbol()->getStartIndex(), t->getSymbol()->getStopIndex(), t->getSymbol(), repl);
}

static void
merge_insert_at(size_t pos, const std::string &text, ParserRuleContext *ctx)
{
	auto		have = rewritten_query_fragment.find(pos);

	/* two insertions at one place (the end of SET v += 1 and what follows it) go in the order they were made */
	if (have != rewritten_query_fragment.end() && have->second.first.empty())
	{
		have->second.second += text;
		return;
	}
	/* in front of a token that is replaced or removed */
	if (have != rewritten_query_fragment.end())
	{
		have->second.second = text + have->second.second;
		return;
	}
	if (!rewritten_query_fragment.emplace(std::make_pair(pos, std::make_pair(std::string(""), text))).second)
		throw PGErrorWrapperException(ERROR, ERRCODE_INTERNAL_ERROR, "can't rewrite the MERGE statement: overlapping rewrites", getLineAndPos(ctx));
}

/*
 * Like merge_insert_at, but where another rewrite already starts at pos the
 * text goes in front of what that rewrite puts there.
 */
static void
merge_prepend_at(size_t pos, const std::string &text)
{
	auto		it = rewritten_query_fragment.find(pos);

	if (it == rewritten_query_fragment.end())
		rewritten_query_fragment.emplace(std::make_pair(pos, std::make_pair(std::string(""), text)));
	else if (!it->second.second.empty() && it->second.second[0] == ',')
		/* a comma that another rewrite puts between two items goes first */
		it->second.second = "," + text + it->second.second.substr(1);
	else
		it->second.second = text + it->second.second;
}

/*
 * MERGE into a common table expression:  WITH t AS (SELECT ..) MERGE t USING ..
 *
 * PostgreSQL cannot merge into a CTE, and moving the CTE's filter into the ON
 * condition is wrong: a row outside the filter would not be "matched" (so a
 * source row for it would be inserted again) but it would count as "not matched
 * by source" and be deleted or updated. The rows of the CTE are the target, and
 * only they. So the matching is done by hand, in a derived table that is the
 * PostgreSQL source of a MERGE on the underlying table, identified by ctid:
 *
 *   MERGE INTO base AS bbf_b
 *   USING (SELECT t.bbf_ctid AS bbf_ctid, t.c AS bbf_t__c, ..., s.*
 *            FROM t FULL JOIN (SELECT TRUE AS bbf_s_present, s.* FROM <source>) AS s ON <on>) AS s
 *      ON bbf_b.ctid = s.bbf_ctid
 *    WHEN MATCHED AND s.bbf_s_present AND (..)            -- WHEN MATCHED
 *    WHEN MATCHED AND NOT s.bbf_s_present AND (..)        -- WHEN NOT MATCHED BY SOURCE
 *    WHEN NOT MATCHED AND (..)                            -- WHEN NOT MATCHED [BY TARGET]
 *
 * t is the CTE with one more column, bbf_ctid, added to it (and to the CTEs it
 * reads from) that carries the ctid of the row of the table that is changed.
 * A row of the base table that is not in t is in no row of the derived table,
 * so no clause can touch it. Columns of t used after the ON condition are
 * carried by the derived table, and the names of columns of the target that
 * are written or returned are mapped to the column of the base table.
 * A MERGE that matches a row of t with two source rows gives two derived rows
 * with the same ctid, which PostgreSQL reports as error 8672 as it does for a
 * table.
 */
struct MergeCteLeaf
{
	std::string name_lc;		/* table or CTE name without the qualifiers */
	std::string alias_lc;		/* alias, or empty */
	std::string qual;			/* how to qualify a column of it in text written here */
	std::string name_text;		/* its name, without the qualifiers, in SQL text */
	TSqlParser::Full_object_nameContext *obj;	/* null for a table variable */
	TSqlParser::Table_source_itemContext *item;	/* the table in the FROM clause */
	bool		is_cte;
};

struct MergeCteCol
{
	std::string name_lc;
	bool		plain;			/* a column of one of the leaves and not an expression */
	std::string q_lc;			/* qualifier used for it in the select list, or empty */
	TSqlParser::IdContext *src;	/* the column it is */
	std::string src_lc;
};

struct MergeCteModel
{
	std::string name_lc;
	TSqlParser::Common_table_expressionContext *cte;
	TSqlParser::Query_specificationContext *qs;
	std::vector<MergeCteLeaf> leaves;
	std::vector<MergeCteCol> cols;
	std::vector<std::string> star_q;	/* qualifier of each * in the list, empty for a bare one */
	bool		ctid_added;
	bool		has_rank;		/* ROW_NUMBER, RANK ... in the select list */
};

struct MergeCteRes
{
	MergeCteModel *m;			/* model of the table that the column is a column of */
	int			leaf;			/* ... and its leaf */
	std::string col_text;		/* name of the column there, in SQL text */
	bool		plain;
	std::vector<std::pair<MergeCteModel *, int> > path;	/* models from the target CTE down, and the leaf used in each */
};

static std::string
merge_lc(const std::string &s)
{
	std::string r = s;

	std::transform(r.begin(), r.end(), r.begin(), ::tolower);
	return r;
}

static std::string
merge_id_text(TSqlParser::IdContext *id)
{
	return does_object_name_need_delimiter(id) ? delimit_identifier(id) : ::getFullText(id);
}

static std::string
merge_id_lc(TSqlParser::IdContext *id)
{
	return merge_lc(stripQuoteFromId(id));
}

/* the text of a region with the rewrites of the low-level rules applied */
static std::string
merge_render(ParserRuleContext *c)
{
	size_t		start = c->getStart()->getStartIndex();
	size_t		stop = c->getStop()->getStopIndex();
	antlr4::CharStream *in = c->getStart()->getInputStream();
	std::string out;
	size_t		cur = start;

	for (auto it = rewritten_query_fragment.lower_bound(start); it != rewritten_query_fragment.end() && it->first <= stop; ++it)
	{
		if (it->first < cur)
			continue;
		if (it->first > cur)
			out += in->getText(misc::Interval(cur, it->first - 1));
		out += it->second.second;
		cur = it->first + it->second.first.length();
	}
	if (cur <= stop)
		out += in->getText(misc::Interval(cur, stop));
	return out;
}

/*
 * merge_render, and the variables of the region come out as the backend parser
 * takes them (in double quotes): the text is run as a statement of its own.
 */
static std::string
merge_render_sql(ParserRuleContext *c)
{
	size_t		start = c->getStart()->getStartIndex();
	size_t		stop = c->getStop()->getStopIndex();
	antlr4::CharStream *in = c->getStart()->getInputStream();
	/* position -> (length of the original text, the text in its place) */
	std::map<size_t, std::pair<size_t, std::string> > ev;
	std::string out;
	size_t		cur = start;

	for (auto it = local_id_positions.lower_bound(start); it != local_id_positions.end() && it->first <= stop; ++it)
		ev[it->first] = std::make_pair(it->second.length(), "\"" + it->second + "\"");
	for (auto it = rewritten_query_fragment.lower_bound(start); it != rewritten_query_fragment.end() && it->first <= stop; ++it)
	{
		auto have = ev.find(it->first);

		/* an insertion in front of a variable keeps the variable */
		if (have != ev.end() && it->second.first.empty())
			have->second.second = it->second.second + have->second.second;
		else
			ev[it->first] = std::make_pair(it->second.first.length(), it->second.second);
	}
	for (auto &e : ev)
	{
		if (e.first < cur)
			continue;
		if (e.first > cur)
			out += in->getText(misc::Interval(cur, e.first - 1));
		out += e.second.second;
		cur = e.first + e.second.first;
	}
	if (cur <= stop)
		out += in->getText(misc::Interval(cur, stop));
	return out;
}

template <typename T>
static void
merge_collect(tree::ParseTree *t, std::vector<T *> &out)
{
	if (!t)
		return;
	if (T *x = dynamic_cast<T *>(t))
		out.push_back(x);
	for (auto c : t->children)
		merge_collect(c, out);
}

static void
merge_cte_leaves(TSqlParser::Table_source_itemContext *item, MergeCteModel &m, std::map<std::string, MergeCteModel *> &ctes)
{
	if (!item->table_source_item().empty())
	{
		for (auto sub : item->table_source_item())
			merge_cte_leaves(sub, m, ctes);
		return;
	}
	if ((!item->full_object_name() && !item->local_id()) || item->PIVOT() || item->UNPIVOT() || item->for_system_time())
		throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED,
									  "UPDATE, DELETE and MERGE of a common table expression whose FROM clause has anything but tables, table variables and common table expressions are not supported in Babelfish.",
									  getLineAndPos(item));

	MergeCteLeaf leaf;
	auto fo = item->full_object_name();

	leaf.obj = fo;
	leaf.item = item;
	if (fo)
	{
		leaf.name_lc = merge_id_lc(fo->object_name);
		leaf.name_text = merge_id_text(fo->object_name);
	}
	else
	{
		/* a table variable: the backend parser takes it in double quotes */
		leaf.name_lc = merge_lc(::getFullText(item->local_id()));
		leaf.name_text = "\"" + ::getFullText(item->local_id()) + "\"";
	}
	leaf.is_cte = (fo && !fo->schema && ctes.count(leaf.name_lc));
	if (!item->as_table_alias().empty())
	{
		auto id = item->as_table_alias(0)->table_alias()->id();

		leaf.alias_lc = merge_id_lc(id);
		leaf.qual = merge_id_text(id);
	}
	else
		leaf.qual = leaf.name_text;
	m.leaves.push_back(leaf);
}

/* the table, for the text of a statement */
static std::string
merge_leaf_table(const MergeCteLeaf &leaf)
{
	return leaf.obj ? merge_render(leaf.obj) : leaf.name_text;
}

/*
 * A table variable or a temporary table: no other session can change its rows,
 * so there is nothing to lock, and the CTE is evaluated only once.
 */
static bool
merge_leaf_is_private(const MergeCteLeaf &leaf)
{
	return !leaf.obj || (leaf.name_lc.length() > 1 && leaf.name_lc[0] == '#' && leaf.name_lc[1] != '#');
}

static MergeCteModel *
merge_cte_analyze(const std::string &name_lc, std::map<std::string, MergeCteModel *> &ctes, std::map<std::string, TSqlParser::Common_table_expressionContext *> &defs, int depth)
{
	auto found = ctes.find(name_lc);

	if (found != ctes.end() && found->second)
		return found->second;
	if (depth > 16)
		throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "Common table expressions are nested too deep to be changed.", 0, 0);

	auto cte = defs.at(name_lc);
	MergeCteModel *m = new MergeCteModel();

	m->name_lc = name_lc;
	m->cte = cte;
	m->ctid_added = false;
	m->has_rank = false;
	ctes[name_lc] = m;

	auto sel = cte->cte_query;
	auto qe = sel ? sel->query_expression() : nullptr;

	if (!qe || !qe->query_specification() || !qe->sql_union().empty())
		throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED,
									  "Cannot update the view or function because it contains a UNION operator or is not a simple SELECT.", getLineAndPos(cte));
	m->qs = qe->query_specification();

	auto qs = m->qs;
	std::vector<TSqlParser::Aggregate_windowed_functionContext *> aggs;
	std::vector<TSqlParser::Ranking_windowed_functionContext *> ranks;
	std::vector<TSqlParser::Analytic_windowed_functionContext *> analytics;

	merge_collect(qs->columns, aggs);
	merge_collect(qs->columns, ranks);
	merge_collect(qs->columns, analytics);
	if (!qs->group_by_item().empty() || qs->having || qs->DISTINCT() || !aggs.empty() || !analytics.empty() || qs->GROUP())
	{
		/* error 4403 */
		throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED,
									  "Cannot update the view or function because it contains aggregates, or a DISTINCT or GROUP BY clause, or PIVOT or UNPIVOT operator.", getLineAndPos(cte));
	}
	m->has_rank = !ranks.empty();
	if (qs->into)
		throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, "A common table expression cannot have an INTO clause.", getLineAndPos(cte));
	if (!qs->from)
		throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "Cannot update a common table expression that has no FROM clause.", getLineAndPos(cte));
	if (qs->from->table_source_item().size() != 1)
		throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "UPDATE, DELETE and MERGE of a common table expression with a comma join are not supported in Babelfish.", getLineAndPos(qs->from));

	merge_cte_leaves(qs->from->table_source_item(0), *m, ctes);
	for (size_t i = 0; i < m->leaves.size(); i++)
		if (m->leaves[i].is_cte)
			merge_cte_analyze(m->leaves[i].name_lc, ctes, defs, depth + 1);

	/* the columns of the CTE */
	for (auto el : qs->columns->selectElement)
	{
		if (el->asterisk())
		{
			auto tn = el->asterisk()->table_name();

			m->star_q.push_back(tn ? merge_id_lc(tn->table) : std::string());
			continue;
		}
		auto ee = el->expression_elem();

		if (!ee || el->LOCAL_ID())
			throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "A variable assignment in a common table expression that is the target of UPDATE, DELETE or MERGE is not supported.", getLineAndPos(el));

		MergeCteCol col;
		TSqlParser::ExpressionContext *ex = ee->expressionAs ? ee->expressionAs : ee->leftAssignment;
		std::vector<TSqlParser::Full_column_nameContext *> fcs;

		col.plain = false;
		col.src = nullptr;
		merge_collect(ex, fcs);
		if (fcs.size() == 1 && ::getFullText(fcs[0]) == ::getFullText(ex) && fcs[0]->column_name && !fcs[0]->schema && !fcs[0]->server)
		{
			col.plain = true;
			col.src = fcs[0]->column_name;
			col.src_lc = merge_id_lc(fcs[0]->column_name);
			col.q_lc = fcs[0]->tablename ? merge_id_lc(fcs[0]->tablename) : std::string();
		}
		if (ee->leftAlias)
			col.name_lc = merge_lc(stripQuoteFromId(::getFullText(ee->leftAlias)));
		else if (ee->as_column_alias())
			col.name_lc = merge_lc(stripQuoteFromId(::getFullText(ee->as_column_alias()->column_alias())));
		else if (col.plain)
			col.name_lc = col.src_lc;
		m->cols.push_back(col);
	}

	/* WITH t(a, b) AS (...) renames the columns by position */
	if (cte->columns)
	{
		auto names = cte->columns->col;

		if (!m->star_q.empty() || names.size() != m->cols.size())
			throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED,
										  "UPDATE, DELETE and MERGE of a common table expression with a column list and a * in its query are not supported in Babelfish.", getLineAndPos(cte));
		for (size_t i = 0; i < names.size(); i++)
			m->cols[i].name_lc = merge_id_lc(names[i]->id());
	}
	return m;
}

/* Find the column of a table that a column of a CTE is, following CTEs that read other CTEs. */
static bool
merge_cte_resolve(MergeCteModel *m, const std::string &col_lc, TSqlParser::IdContext *col_id, std::map<std::string, MergeCteModel *> &ctes, MergeCteRes &out, std::vector<std::pair<MergeCteModel *, int> > path)
{
	const MergeCteCol *c = nullptr;

	for (auto &x : m->cols)
		if (x.name_lc == col_lc)
			c = &x;

	int			leaf = -1;
	std::string next_lc;
	TSqlParser::IdContext *next_id = col_id;

	if (c)
	{
		if (!c->plain)
		{
			out.m = m;
			out.plain = false;
			return true;
		}
		next_lc = c->src_lc;
		next_id = c->src;
		if (c->q_lc.empty())
		{
			if (m->leaves.size() != 1)
				throw PGErrorWrapperException(ERROR, ERRCODE_AMBIGUOUS_COLUMN, format_errmsg("Ambiguous column name '%s'.", col_lc.c_str()), 0, 0);
			leaf = 0;
		}
		else
			for (size_t i = 0; i < m->leaves.size(); i++)
				if (m->leaves[i].alias_lc == c->q_lc || (m->leaves[i].alias_lc.empty() && m->leaves[i].name_lc == c->q_lc))
					leaf = (int) i;
	}
	else
	{
		/* a column that comes from a * */
		if (m->star_q.empty())
			throw PGErrorWrapperException(ERROR, ERRCODE_UNDEFINED_COLUMN, format_errmsg("Invalid column name '%s'.", col_lc.c_str()), 0, 0);
		next_lc = col_lc;
		for (auto &q : m->star_q)
		{
			if (q.empty())
			{
				if (m->leaves.size() != 1)
					throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED,
												  format_errmsg("UPDATE, DELETE and MERGE of a common table expression that selects * from several tables cannot tell which table column '%s' belongs to. List the columns.", col_lc.c_str()), 0, 0);
				leaf = 0;
			}
			else
				for (size_t i = 0; i < m->leaves.size(); i++)
					if (m->leaves[i].alias_lc == q || (m->leaves[i].alias_lc.empty() && m->leaves[i].name_lc == q))
						leaf = (int) i;
			if (leaf >= 0 && m->star_q.size() > 1)
				throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED,
											  format_errmsg("UPDATE, DELETE and MERGE of a common table expression with several * in its query cannot tell which table column '%s' belongs to. List the columns.", col_lc.c_str()), 0, 0);
		}
	}
	if (leaf < 0)
		throw PGErrorWrapperException(ERROR, ERRCODE_UNDEFINED_COLUMN, format_errmsg("Invalid column name '%s'.", col_lc.c_str()), 0, 0);

	path.push_back(std::make_pair(m, leaf));
	if (m->leaves[leaf].is_cte)
		return merge_cte_resolve(ctes.at(m->leaves[leaf].name_lc), next_lc, next_id, ctes, out, path);

	out.m = m;
	out.leaf = leaf;
	out.plain = true;
	out.col_text = next_id ? merge_id_text(next_id) : std::string();
	out.path = path;
	return true;
}

/*
 * WHEN NOT MATCHED BY SOURCE makes the join of the MERGE a FULL JOIN, and
 * PostgreSQL wants every condition of a FULL JOIN to be merge joinable: a
 * condition that reads only one side (T-SQL scripts write "AND Target.GroupId
 * = @Id" all the time) is an error there. Such a condition is turned into a
 * comparison of two sides that means the same:
 *
 *   (Target.GroupId = @Id) = (Source::text IS NOT NULL)
 *
 * The row value of the other side is never NULL (its text is not), so the
 * right side is true for every pair of rows that the join looks at, and the
 * condition keeps its meaning (a NULL result stays a non-match). This is
 * done only where the condition is a plain conjunct that names its columns
 * with a table or alias; anything else is left as it is.
 */
static void
merge_collect_qualifiers(tree::ParseTree *node, std::set<std::string> &quals, bool &unknown)
{
	if (auto fc = dynamic_cast<TSqlParser::Full_column_nameContext *>(node))
	{
		if (fc->tablename && !fc->table && !fc->geospatial_col())
			quals.insert(merge_id_lc(fc->tablename));
		else
			unknown = true;
		return;
	}
	if (dynamic_cast<TSqlParser::SubqueryContext *>(node) || dynamic_cast<TSqlParser::Select_statementContext *>(node))
	{
		unknown = true;
		return;
	}
	for (auto child : node->children)
		merge_collect_qualifiers(child, quals, unknown);
}

static void
merge_fix_full_join_condition(TSqlParser::Merge_statementContext *mctx, const std::string &tgt_lc, const std::string &tgt_text,
							  const std::string &src_lc, const std::string &src_text)
{
	bool		by_source = false;
	auto		sc = mctx->search_condition();
	std::vector<TSqlParser::Predicate_brContext *> conjuncts;

	for (auto wm : mctx->when_matches())
		if (wm->NOT() && wm->SOURCE())
			by_source = true;
	if (!by_source || tgt_lc.empty() || src_lc.empty() || tgt_lc == src_lc)
		return;

	/* a top-level OR makes the whole condition one unit */
	for (auto child : sc->children)
	{
		auto term = dynamic_cast<tree::TerminalNode *>(child);

		if (term && term->getSymbol()->getType() == TSqlParser::OR)
			return;
	}

	for (auto pred : sc->pred)
		conjuncts.push_back(pred);

	for (auto pred : conjuncts)
	{
		std::set<std::string> quals;
		bool		unknown = false;

		merge_collect_qualifiers(pred, quals, unknown);
		if (unknown || quals.size() > 1)
			continue;

		if (quals.empty() || *quals.begin() == tgt_lc)
		{
			merge_insert_at(pred->getStart()->getStartIndex(), "((", pred);
			merge_insert_at(pred->getStop()->getStopIndex() + 1, ") = (" + src_text + "::text" + " IS NOT NULL))", pred);
		}
		else if (*quals.begin() == src_lc)
		{
			merge_insert_at(pred->getStart()->getStartIndex(), "((", pred);
			merge_insert_at(pred->getStop()->getStopIndex() + 1, ") = (" + tgt_text + "::text IS NOT NULL))", pred);
		}
	}
}

/* everything process_execsql_merge needs to know about a CTE target */
struct MergeCteTarget
{
	std::map<std::string, MergeCteModel *> ctes;
	std::map<std::string, TSqlParser::Common_table_expressionContext *> defs;
	MergeCteModel *top;
	std::string tq;				/* qualifier of the target in the statement, as written */
	std::string tq_lc;
	std::string sq;				/* qualifier of the source */
	std::string sq_lc;
	MergeCteRes base;			/* the table that is changed, and the path of CTEs to it */
	bool		have_base;
	std::set<std::string> cols_used;	/* columns of the target read after the ON condition, lower case */
	std::map<std::string, TSqlParser::IdContext *> col_ids;

	/* the models are ours, also when an error is thrown half way through the translation */
	~MergeCteTarget()
	{
		for (auto &e : ctes)
			delete e.second;
	}
};

static std::string
merge_src_qualifier(TSqlParser::Table_source_itemContext *item, std::string &lc_out)
{
	TSqlParser::IdContext *id = nullptr;

	if (!item->as_table_alias().empty())
		id = item->as_table_alias(0)->table_alias()->id();
	else if (item->full_object_name())
		id = item->full_object_name()->object_name;
	if (id)
	{
		lc_out = merge_id_lc(id);
		return merge_id_text(id);
	}
	if (item->local_id())
	{
		lc_out = merge_lc(::getFullText(item->local_id()));
		return std::string("\"") + ::getFullText(item->local_id()) + "\"";
	}
	throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, "Every table source of a MERGE into a common table expression must have an alias.", getLineAndPos(item));
}

static void
merge_cte_note_base(MergeCteTarget &ct, MergeCteRes &r, ParserRuleContext *where)
{
	if (!r.plain)
		throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED,
									  "Update or insert of view or function failed because it contains a derived or constant field.", getLineAndPos(where));
	if (ct.have_base)
	{
		if (ct.base.m != r.m || ct.base.leaf != r.leaf)
			throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED,
										  "View or function is not updatable because the modification affects multiple base tables.", getLineAndPos(where));
		return;
	}
	ct.base = r;
	ct.have_base = true;
}

static const char *const merge_cte_unqualified_msg =
	"A column of the target or the source of a MERGE into a common table expression must be qualified with the name or alias of its table in the WHEN and OUTPUT clauses.";

/*
 * References in the WHEN conditions, the SET expressions and the OUTPUT list:
 * a column of the target becomes a column of the derived table, a column of
 * the source is left alone, inserted.c and deleted.c name the base table's
 * column.
 */
static void
merge_cte_rewrite_refs(MergeCteTarget &ct, tree::ParseTree *part, bool output_list)
{
	std::vector<TSqlParser::Full_column_nameContext *> fcs;

	merge_collect(part, fcs);
	for (auto fc : fcs)
	{
		if (fc->column_name && !fc->tablename)
		{
			/* a column of the query that a subquery has of its own is not ours to bind */
			bool		in_subquery = false;

			for (tree::ParseTree *a = fc->parent; a && a != part; a = a->parent)
				if (dynamic_cast<TSqlParser::Select_statementContext *>(a) || dynamic_cast<TSqlParser::SubqueryContext *>(a))
					in_subquery = true;
			if (in_subquery)
				continue;
		}
		if (!fc->column_name || !fc->tablename)
			throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, merge_cte_unqualified_msg, getLineAndPos(fc));
		if (fc->schema || fc->server)
			throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "A column with a schema qualifier is not supported in a MERGE into a common table expression.", getLineAndPos(fc));

		std::string q = merge_id_lc(fc->tablename);
		std::string c = merge_id_lc(fc->column_name);

		if (q == ct.tq_lc)
		{
			ct.cols_used.insert(c);
			ct.col_ids[c] = fc->column_name;
			merge_replace(fc->getStart()->getStartIndex(), fc->getStop()->getStopIndex(), fc->getStart(),
						  ct.sq + ".\"bbf_t__" + c + "\"");
		}
		else if (output_list && (q == "inserted" || q == "deleted"))
		{
			MergeCteRes r;

			merge_cte_resolve(ct.top, c, fc->column_name, ct.ctes, r, std::vector<std::pair<MergeCteModel *, int> >());
			if (!r.plain)
				throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED,
											  "A column of a common table expression that is an expression cannot be referenced through inserted or deleted in the OUTPUT clause of MERGE.", getLineAndPos(fc));
			merge_replace(fc->column_name->getStart()->getStartIndex(), fc->column_name->getStop()->getStopIndex(), fc->column_name->getStart(), r.col_text);
		}
		else if (q == ct.sq_lc)
		{
			/* a column of the source: the derived table has the same name and the same columns */
		}
		else
			throw PGErrorWrapperException(ERROR, ERRCODE_UNDEFINED_COLUMN,
										  format_errmsg("The multi-part identifier \"%s\" could not be bound.", ::getFullText(fc).c_str()), getLineAndPos(fc));
	}
}

static std::unique_ptr<MergeCteTarget>
merge_cte_begin_dml(TSqlParser::With_expressionContext *we, TSqlParser::Ddl_objectContext *ddl, TSqlParser::IdContext *tid)
{
	std::unique_ptr<MergeCteTarget> ct(new MergeCteTarget());

	ct->have_base = false;
	for (auto c : we->ctes)
	{
		ct->defs[merge_id_lc(c->expression_name)] = c;
		ct->ctes[merge_id_lc(c->expression_name)] = nullptr;
	}
	ct->tq = merge_id_text(tid);
	ct->tq_lc = merge_id_lc(tid);
	ct->top = merge_cte_analyze(merge_id_lc(ddl->full_object_name()->object_name), ct->ctes, ct->defs, 0);
	return ct;
}

static std::unique_ptr<MergeCteTarget>
merge_cte_begin(TSqlParser::Merge_statementContext *mctx)
{
	auto ddl = mctx->ddl_object();
	TSqlParser::IdContext *tid = mctx->as_table_alias() ? mctx->as_table_alias()->table_alias()->id() : ddl->full_object_name()->object_name;
	std::unique_ptr<MergeCteTarget> ct = merge_cte_begin_dml(mctx->with_expression(), ddl, tid);

	if (!mctx->table_sources() || mctx->table_sources()->table_source_item().size() != 1)
		throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, "A MERGE statement takes exactly one table source in USING.", getLineAndPos(mctx));
	ct->sq = merge_src_qualifier(mctx->table_sources()->table_source_item(0), ct->sq_lc);
	return ct;
}

/* Column of the base table that a column of the target CTE is, for SET and INSERT. */
static std::string
merge_cte_base_column(MergeCteTarget &ct, const std::string &name_lc, TSqlParser::IdContext *id, ParserRuleContext *where)
{
	MergeCteRes r;

	merge_cte_resolve(ct.top, name_lc, id, ct.ctes, r, std::vector<std::pair<MergeCteModel *, int> >());
	merge_cte_note_base(ct, r, where);
	return r.col_text;
}

/* inserted.c, deleted.c, inserted.*, and the target's own columns in the OUTPUT list */
static void
merge_cte_rewrite_output_col(MergeCteTarget &ct, TSqlParser::Output_dml_list_elemContext *el)
{
	auto oc = el->output_column_name();
	bool		ins_del = oc->DELETED() || oc->INSERTED();
	std::string q = ins_del ? std::string(oc->INSERTED() ? "inserted" : "deleted") : std::string();
	size_t		start = oc->getStart()->getStartIndex();
	size_t		stop = oc->getStop()->getStopIndex();

	if (!ins_del)
	{
		auto tn = oc->table_name();

		if (tn->database || tn->schema)
			throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "A column with a schema qualifier is not supported in a MERGE into a common table expression.", getLineAndPos(oc));
		q = merge_id_lc(tn->table);
		if (q == ct.sq_lc)
			return;				/* a column of the source */
		if (q != ct.tq_lc)
			throw PGErrorWrapperException(ERROR, ERRCODE_UNDEFINED_COLUMN,
										  format_errmsg("The multi-part identifier \"%s\" could not be bound.", ::getFullText(oc).c_str()), getLineAndPos(oc));
		if (oc->STAR())
			throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "target.* in the OUTPUT clause of a MERGE into a common table expression is not supported in Babelfish.", getLineAndPos(oc));

		/* a column of the target as it was matched: carried by the derived table */
		std::string c = merge_id_lc(oc->id());
		std::string alias = el->as_column_alias() ? std::string() : " AS " + merge_id_text(oc->id());

		ct.cols_used.insert(c);
		ct.col_ids[c] = oc->id();
		merge_replace(start, stop, oc->getStart(), ct.sq + ".\"bbf_t__" + c + "\"" + alias);
		return;
	}

	if (oc->STAR())
	{
		if (ct.top->star_q.empty())
		{
			std::string list;

			for (auto &c : ct.top->cols)
			{
				MergeCteRes r;

				if (c.name_lc.empty())
					throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "A column of a common table expression without a name cannot be returned by OUTPUT.", getLineAndPos(oc));
				merge_cte_resolve(ct.top, c.name_lc, c.src, ct.ctes, r, std::vector<std::pair<MergeCteModel *, int> >());
				if (!r.plain)
					throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED,
												  "inserted.* or deleted.* in the OUTPUT clause of a MERGE into a common table expression with a computed column is not supported in Babelfish.", getLineAndPos(oc));
				list += std::string(list.empty() ? "" : ", ") + q + "." + r.col_text + " AS \"" + c.name_lc + "\"";
			}
			merge_replace(start, stop, oc->getStart(), list);
			return;
		}

		/* SELECT * FROM one table: the columns of the table, in its order */
		bool		single = ct.top->cols.empty() && ct.top->star_q.size() == 1;

		for (MergeCteModel *m = ct.top; single;)
		{
			if (m->leaves.size() != 1)
				single = false;
			else if (!m->leaves[0].is_cte)
				break;
			else
				m = ct.ctes.at(m->leaves[0].name_lc);
			if (single && (!m->cols.empty() || m->star_q.size() != 1))
				single = false;
		}
		if (!single)
			throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED,
										  "inserted.* or deleted.* in the OUTPUT clause of a MERGE into a common table expression that is not a plain SELECT * from one table is not supported in Babelfish. List the columns.", getLineAndPos(oc));
		return;
	}

	MergeCteRes r;

	merge_cte_resolve(ct.top, merge_id_lc(oc->id()), oc->id(), ct.ctes, r, std::vector<std::pair<MergeCteModel *, int> >());
	if (!r.plain)
		throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED,
									  "A column of a common table expression that is an expression cannot be referenced through inserted or deleted in the OUTPUT clause of MERGE.", getLineAndPos(oc));

	std::string text = q + "." + r.col_text;

	/* the result column is named after the column of the CTE */
	if (!el->as_column_alias())
		text += " AS " + merge_id_text(oc->id());
	merge_replace(start, stop, oc->getStart(), text);
}

/*
 * The end of the translation: the table that is changed, the column that
 * carries its ctid through the CTEs, the derived table that matches the
 * target rows with the source rows, and the target of the PostgreSQL MERGE.
 */
static void
merge_cte_prepare(MergeCteTarget &ct, TSqlParser::Ddl_objectContext *ddl, ParserRuleContext *baseCtx)
{
	if (!ct.have_base)
	{
		/* nothing named a column (DELETE, or INSERT without a column list): the only table that there can be */
		MergeCteModel *m = ct.top;
		std::vector<std::pair<MergeCteModel *, int> > path;

		for (;;)
		{
			if (m->leaves.size() != 1)
				throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED,
											  "View or function is not updatable because the modification affects multiple base tables.", getLineAndPos(ddl));
			path.push_back(std::make_pair(m, 0));
			if (!m->leaves[0].is_cte)
				break;
			m = ct.ctes.at(m->leaves[0].name_lc);
		}
		ct.base.m = m;
		ct.base.leaf = 0;
		ct.base.path = path;
		ct.have_base = true;
	}

	/* the ctid of the row of the base table goes through every CTE on the way */
	for (auto &hop : ct.base.path)
	{
		MergeCteModel *m = hop.first;
		MergeCteLeaf &leaf = m->leaves[hop.second];

		if (m->ctid_added)
			continue;
		m->ctid_added = true;

		/* a * over a CTE that carries bbf_ctid carries it on */
		if (leaf.is_cte)
		{
			bool		star = false;

			for (auto &q : m->star_q)
				if (q.empty() || q == leaf.alias_lc || (leaf.alias_lc.empty() && q == leaf.name_lc))
					star = true;
			if (star)
				continue;
		}
		merge_insert_at(m->qs->columns->getStop()->getStopIndex() + 1,
						", " + leaf.qual + (leaf.is_cte ? ".bbf_ctid" : ".ctid") + " AS bbf_ctid", baseCtx);
	}
}

/*
 * Does a function that gives another value each time it is called (NEWID,
 * RAND, NEXT VALUE FOR) occur in the parse tree? A function call is looked for
 * in the tree, and not a word in the text: a column called "brand", "operand"
 * or "random", or a string literal, is no function.
 */
static bool
merge_has_volatile(tree::ParseTree *t)
{
	std::vector<TSqlParser::Function_callContext *> fcs;

	merge_collect(t, fcs);
	for (auto f : fcs)
	{
		if (f->NEXT())
			return true;
		if (f->func_proc_name_server_database_schema() && f->func_proc_name_server_database_schema()->procedure)
		{
			std::string n = merge_id_lc(f->func_proc_name_server_database_schema()->procedure);

			if (n == "newid" || n == "newsequentialid" || n == "rand" || n == "crypt_gen_random")
				return true;
		}
	}
	return false;
}

/*
 * Can the rows of a query depend on the order in which a scan returns them:
 * TOP, OFFSET and ranking functions, at any depth? The scan of a table that is
 * bigger than a quarter of shared_buffers starts where another scan is
 * (synchronize_seqscans), so that order is not the same each time.
 */
static bool
merge_has_order_dependence(tree::ParseTree *t)
{
	std::vector<TSqlParser::Top_clauseContext *> tops;
	std::vector<TSqlParser::Order_by_clauseContext *> orders;
	std::vector<TSqlParser::Ranking_windowed_functionContext *> ranks;

	merge_collect(t, tops);
	merge_collect(t, orders);
	merge_collect(t, ranks);
	for (auto o : orders)
		if (o->OFFSET())
			return true;
	return !tops.empty() || !ranks.empty();
}

/*
 * The statements that lock the rows before MERGE, UPDATE and DELETE run (see
 * exec_lock_rows_first). The count query returns the ctids of the rows that
 * the statement is going to change. The lock query locks them: those that the
 * same condition finds (lock_expr), or, if limited, exactly those that the
 * count query returned (lock_set_expr); the statement is then limited to them
 * as well, and the set is evaluated once.
 */
static void
merge_set_lock(PLtsql_stmt_execsql *stmt, const std::string &with, const std::string &base, const std::string &sub, bool limited)
{
	stmt->lock_expr = makeTsqlExpr(with + " SELECT bbf_lk.ctid FROM " + base + " AS bbf_lk WHERE bbf_lk.ctid IN (" + sub + ") ORDER BY bbf_lk.ctid FOR UPDATE OF bbf_lk", false);
	stmt->count_expr = makeTsqlExpr(with + " SELECT DISTINCT bbf_k.bbf_ctid FROM (" + sub + ") AS bbf_k", false);
	if (limited)
		stmt->lock_set_expr = makeTsqlExpr("SELECT bbf_lk.ctid FROM " + base + " AS bbf_lk WHERE bbf_lk.ctid = ANY (sys.bbf_locked_tids()) ORDER BY bbf_lk.ctid FOR UPDATE OF bbf_lk", false);
}

/* How the statement is limited to the rows that were locked */
typedef enum
{
	/*
	 * The base table of the CTE is read through "ctid = ANY (locked ctids)".
	 * TOP (n) over those rows, n or fewer, gives them all, and the WHERE
	 * clauses have done their work when the rows were chosen: they are made
	 * true, so that none of them (NEWID, GETDATE, a TOP in a subquery) can
	 * give another answer now.
	 */
	MERGE_LIMIT_BASE,

	/*
	 * A ranking function: the rank of a row depends on the rows around it, so
	 * the CTE has to read them all. It returns each row once whatever the
	 * ranks are, and the condition on the locked ctids takes the place of the
	 * WHERE clause of the statement.
	 */
	MERGE_LIMIT_RANK,

	/*
	 * A join (a row may be joined more than once), TOP PERCENT, OFFSET, a TOP
	 * on top of a rank: the CTE is evaluated again, with the same snapshot and
	 * with scans that do not synchronize, and the statement fails if it does
	 * not find all of the rows that were locked.
	 */
	MERGE_LIMIT_CHECK
} MergeLimit;

/* after merge_cte_prepare, which finds the path to the base table */
static MergeLimit
merge_cte_limit_kind(MergeCteTarget &ct)
{
	bool		rank = false;
	bool		top = false;

	for (auto &hop : ct.base.path)
	{
		MergeCteModel *m = hop.first;
		std::vector<TSqlParser::Order_by_clauseContext *> orders;
		bool		offset = false;

		merge_collect(m->cte->cte_query, orders);
		for (auto o : orders)
			if (o->OFFSET())
				offset = true;
		if (m->leaves.size() != 1 || offset || (m->qs->top && m->qs->top->top_percent()))
			return MERGE_LIMIT_CHECK;
		if (m->qs->top)
			top = true;
		if (m->has_rank)
			rank = true;
	}
	if (!rank)
		return MERGE_LIMIT_BASE;
	return (top || ct.base.path.size() > 1) ? MERGE_LIMIT_CHECK : MERGE_LIMIT_RANK;
}

/*
 * MERGE_LIMIT_BASE. To be called when the text of the lock queries has been
 * rendered: the limit belongs to the statement only.
 */
static void
merge_cte_limit_base(MergeCteTarget &ct, ParserRuleContext *baseCtx, bool direct = false)
{
	for (size_t i = 0; i < ct.base.path.size(); i++)
	{
		MergeCteModel *m = ct.base.path[i].first;
		auto		qs = m->qs;
		std::string cond;

		if (i + 1 == ct.base.path.size())
			cond = m->leaves[ct.base.path[i].second].qual + ".ctid = ANY (sys.bbf_locked_tids())";
		/*
		 * READPAST in a CTE that joins: the other tables are read again, and
		 * the WHERE clause is still needed to choose the rows of them. TOP (n)
		 * PERCENT has done its work, and is not to be taken of the rest.
		 */
		if (direct && qs->top && qs->top->top_percent())
			merge_replace(qs->top->getStart()->getStartIndex(), qs->top->getStop()->getStopIndex(), qs->top->getStart(), " ");
		if (direct && qs->where && m->leaves.size() > 1)
		{
			merge_replace_tok(qs->WHERE(), "WHERE (");
			merge_insert_at(qs->where->getStop()->getStopIndex() + 1, ")" + (cond.empty() ? cond : " AND " + cond), baseCtx);
		}
		else if (qs->where)
		{
			merge_replace_tok(qs->WHERE(), "WHERE ((");
			merge_insert_at(qs->where->getStop()->getStopIndex() + 1, ") OR 1=1)" + (cond.empty() ? cond : " AND " + cond), baseCtx);
		}
		else if (!cond.empty())
			merge_insert_at(qs->from->getStop()->getStopIndex() + 1, " WHERE " + cond + " ", baseCtx);
	}
}

static void
merge_cte_finish(TSqlParser::Merge_statementContext *mctx, MergeCteTarget &ct, ParserRuleContext *baseCtx, PLtsql_stmt_execsql *stmt)
{
	auto ddl = mctx->ddl_object();

	merge_cte_prepare(ct, ddl, baseCtx);

	/* the columns of the target that the WHEN and OUTPUT clauses read */
	std::string tcols;

	for (auto &c : ct.cols_used)
		tcols += ct.tq + "." + merge_id_text(ct.col_ids.at(c)) + " AS \"bbf_t__" + c + "\", ";

	auto items = mctx->table_sources()->table_source_item();
	const MergeCteLeaf &leaf = ct.base.m->leaves[ct.base.leaf];
	std::string base = merge_leaf_table(leaf);
	std::string cte_name = merge_id_text(ddl->full_object_name()->object_name);

	/*
	 * The rows of the table that the statement is going to change are locked by
	 * a statement of their own before it runs (see MERGE_LOCK in pl_exec.c): the
	 * row that a session waited for has a new ctid by the time it is free, and
	 * a join on the ctid then finds nothing. The statement that runs after the
	 * lock has a snapshot in which the change of the other session is seen.
	 */
	cte_target_is_tabvar = !leaf.obj;
	if (!merge_leaf_is_private(leaf))
	{
		bool		by_source = false;

		for (auto &e : ct.ctes)
			if (e.second && e.second->has_rank)
				throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED,
											  "MERGE into a common table expression with a ranking function (ROW_NUMBER, RANK) is not supported in Babelfish. UPDATE and DELETE of it are.", getLineAndPos(e.second->cte));

		for (auto wm : mctx->when_matches())
			if (wm->NOT() && wm->SOURCE())
				by_source = true;

		/*
		 * The source and the ON condition are evaluated again by the statement.
		 * It is limited to the locked rows when they give the same rows then:
		 * a source row whose match was not locked would be inserted.
		 */
		bool		cte_volatile = merge_has_volatile(mctx->with_expression());
		bool		cte_order = merge_has_order_dependence(mctx->with_expression());
		bool		src_volatile = merge_has_volatile(mctx->table_sources()) || merge_has_volatile(mctx->search_condition());
		bool		src_order = merge_has_order_dependence(mctx->table_sources()) || merge_has_order_dependence(mctx->search_condition());
		bool		limited = (cte_volatile || cte_order) && !src_volatile && !src_order && merge_cte_limit_kind(ct) == MERGE_LIMIT_BASE;

		merge_set_lock(stmt, mctx->with_expression() ? merge_render_sql(mctx->with_expression()) : std::string(), base,
					   "SELECT " + ct.tq + ".bbf_ctid FROM " + cte_name + " AS " + ct.tq + (by_source ? " LEFT JOIN" : " JOIN") +
					   " ( SELECT TRUE AS bbf_s_present, " + ct.sq + ".* FROM " + merge_render_sql(mctx->table_sources()) +
					   " ) AS " + ct.sq + " ON " + merge_render_sql(mctx->search_condition()),
					   limited);
		if (limited)
			merge_cte_limit_base(ct, baseCtx);
		else
		{
			stmt->lock_volatile = cte_volatile || src_volatile;
			stmt->lock_det = cte_order || src_order;
		}
	}

	merge_replace_tok(mctx->USING(),
					  "USING ( SELECT " + ct.tq + ".bbf_ctid AS bbf_ctid, " + tcols + ct.sq + ".* FROM " + cte_name + " AS " + ct.tq +
					  " FULL JOIN ( SELECT TRUE AS bbf_s_present, " + ct.sq + ".* FROM");
	merge_insert_at(mctx->table_sources()->getStop()->getStopIndex() + 1, " ) AS " + ct.sq, baseCtx);
	/* rows to insert first, the others in the order of the table: the order that the OUTPUT rows come in */
	merge_insert_at(mctx->search_condition()->getStop()->getStopIndex() + 1,
					" ORDER BY (" + ct.tq + ".bbf_ctid IS NOT NULL), " + ct.tq + ".bbf_ctid ) AS " + ct.sq + " ON bbf_b.ctid = " + ct.sq + ".bbf_ctid", baseCtx);

	/* the target: the table that is changed, as bbf_b */
	if (mctx->as_table_alias())
	{
		merge_replace(ddl->getStart()->getStartIndex(), ddl->getStop()->getStopIndex(), ddl->getStart(), base);
		auto id = mctx->as_table_alias()->table_alias()->id();
		merge_replace(id->getStart()->getStartIndex(), id->getStop()->getStopIndex(), id->getStart(), "bbf_b");
	}
	else
		merge_replace(ddl->getStart()->getStartIndex(), ddl->getStop()->getStopIndex(), ddl->getStart(), base + " AS bbf_b");
}

/*
 * UPDATE and DELETE of a common table expression:
 *
 *   WITH c AS (SELECT TOP (10) * FROM t WHERE ..) UPDATE c SET a = f(a) OUTPUT inserted.id WHERE ..
 *
 * is run as an UPDATE of t that joins the CTE, which carries the ctid of the
 * row of t (see the comment at MergeCteTarget):
 *
 *   WITH c AS (SELECT TOP (10) *, t.ctid AS bbf_ctid FROM t WHERE ..)
 *   UPDATE t AS bbf_b SET a = f(c.a) OUTPUT inserted.id FROM c WHERE bbf_b.ctid = c.bbf_ctid AND (..)
 *
 * The columns of the CTE in the SET expressions, the OUTPUT list and the WHERE
 * condition are qualified with the name of the CTE, as both the table and the
 * CTE have a column of that name. Only the forms without a FROM clause are
 * done: with one, a column without a qualifier could be of any table in it.
 */
static void
merge_cte_dml_refs(MergeCteTarget &ct, tree::ParseTree *part, bool output_list)
{
	std::vector<TSqlParser::Full_column_nameContext *> fcs;

	merge_collect(part, fcs);
	for (auto fc : fcs)
	{
		if (!fc->column_name)
			continue;
		if (fc->tablename)
		{
			std::string q = merge_id_lc(fc->tablename);

			if (q == ct.tq_lc || (output_list && (q == "inserted" || q == "deleted")))
				continue;
			throw PGErrorWrapperException(ERROR, ERRCODE_UNDEFINED_COLUMN,
										  format_errmsg("The multi-part identifier \"%s\" could not be bound.", ::getFullText(fc).c_str()), getLineAndPos(fc));
		}

		/* a column of a subquery's own query is not ours to bind */
		bool		in_subquery = false;

		for (tree::ParseTree *a = fc->parent; a && a != part; a = a->parent)
			if (dynamic_cast<TSqlParser::Select_statementContext *>(a) || dynamic_cast<TSqlParser::SubqueryContext *>(a))
				in_subquery = true;
		if (in_subquery)
			continue;

		merge_replace(fc->getStart()->getStartIndex(), fc->getStop()->getStopIndex(), fc->getStart(),
					  ct.tq + "." + merge_id_text(fc->column_name));
	}
}

static void
merge_cte_dml_output(MergeCteTarget &ct, TSqlParser::Output_clauseContext *oc)
{
	for (auto el : oc->output_dml_list_elem())
	{
		auto col = el->output_column_name();

		if (col && (col->INSERTED() || col->DELETED()))
			merge_cte_rewrite_output_col(ct, el);
		else if (el->expression())
			merge_cte_dml_refs(ct, el->expression(), true);
		else
			throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "Only inserted and deleted columns are supported in the OUTPUT clause of an UPDATE or DELETE of a common table expression.", getLineAndPos(el));
	}
}

/* Is the name of the target that of a CTE of the statement? */
static bool
merge_cte_is_target(TSqlParser::With_expressionContext *we, TSqlParser::Ddl_objectContext *ddl)
{
	if (!we || !ddl || !ddl->full_object_name() || ddl->full_object_name()->schema)
		return false;

	std::string tn = merge_id_lc(ddl->full_object_name()->object_name);

	for (auto cte : we->ctes)
		if (merge_id_lc(cte->expression_name) == tn)
			return true;
	return false;
}

static void
process_execsql_cte_dml(ParserRuleContext *dml, PLtsql_stmt_execsql *stmt, ParserRuleContext *baseCtx)
{
	auto upd = dynamic_cast<TSqlParser::Update_statementContext *>(dml);
	auto del = dynamic_cast<TSqlParser::Delete_statementContext *>(dml);
	TSqlParser::With_expressionContext *we = upd ? upd->with_expression() : del->with_expression();
	TSqlParser::Ddl_objectContext *ddl = upd ? upd->ddl_object() : del->delete_statement_from()->ddl_object();
	const char *verb = upd ? "UPDATE" : "DELETE";

	if (!merge_cte_is_target(we, ddl))
		return;

	if ((upd ? upd->TOP() != nullptr : del->TOP() != nullptr) ||
		(upd ? upd->FROM() != nullptr : del->FROM().size() > 1) ||
		(upd ? upd->CURRENT() != nullptr : del->CURRENT() != nullptr))
		throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED,
									  format_errmsg("%s of a common table expression with TOP, a FROM clause or WHERE CURRENT OF is not supported in Babelfish. Put the TOP and the joins in the common table expression.", verb), getLineAndPos(dml));

	std::unique_ptr<MergeCteTarget> ct_owner = merge_cte_begin_dml(we, ddl, ddl->full_object_name()->object_name);
	MergeCteTarget *ct = ct_owner.get();

	TSqlParser::Output_clauseContext *oc = upd ? upd->output_clause() : del->output_clause();
	TSqlParser::Search_conditionContext *where = upd ? upd->search_condition() : del->search_condition();
	tree::TerminalNode *where_tok = upd ? upd->WHERE() : del->WHERE();
	ParserRuleContext *last = oc;
	ParserRuleContext *hints = upd ? (ParserRuleContext *) upd->with_table_hints() : (ParserRuleContext *) del->with_table_hints();

	if (upd)
	{
		for (auto e : upd->update_elem())
			if (!e->expression() || (e->full_column_name() && !e->full_column_name()->column_name))
				throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "Only assignments to columns of the common table expression are supported in its UPDATE.", getLineAndPos(e));

		rewrite_update_set(upd, stmt, ct->tq, "bbf_b",
						   [&ct] (TSqlParser::Full_column_nameContext *col) { return merge_cte_base_column(*ct, merge_id_lc(col->column_name), col->column_name, col); },
						   [&ct] (TSqlParser::ExpressionContext *ex) { merge_cte_dml_refs(*ct, ex, false); });
		if (!last || upd->update_elem().back()->getStop()->getStopIndex() > last->getStop()->getStopIndex())
			last = upd->update_elem().back();
	}
	if (oc)
	{
		if (oc->output_clause())
			throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "An OUTPUT clause together with an OUTPUT INTO clause is not supported here in Babelfish.", getLineAndPos(oc->output_clause()));
		merge_cte_dml_output(*ct, oc);
	}
	if (hints && (!last || hints->getStop()->getStopIndex() > last->getStop()->getStopIndex()))
		last = hints;
	if (!last)
		last = ddl;

	merge_cte_prepare(*ct, ddl, baseCtx);

	const MergeCteLeaf &leaf = ct->base.m->leaves[ct->base.leaf];
	bool		is_private = merge_leaf_is_private(leaf);
	std::string base = merge_leaf_table(leaf);

	cte_target_is_tabvar = !leaf.obj;
	/* an alias of its own: the CTE can have the name of the table, and a table variable has another name inside */
	std::string tref = "bbf_b";
	std::string join = tref + ".ctid = " + ct->tq + ".bbf_ctid AND sys.bbf_tid_current(" + tref + ".ctid, " + ct->tq + ".bbf_ctid)";
	MergeLimit	limit = merge_cte_limit_kind(*ct);

	/* the hints of the table that is changed, which can be on each step of the way to it */
	int			hint_bits = 0;

	if (upd ? upd->with_table_hints() : del->with_table_hints())
		hint_bits = table_hint_bits(upd ? upd->with_table_hints() : del->with_table_hints(), HINTS_CHANGED);
	if (hints)
		merge_replace(hints->getStart()->getStartIndex(), hints->getStop()->getStopIndex(), hints->getStart(), " ");
	for (auto &hop : ct->base.path)
		for (auto h : hints_of_item(hop.first->leaves[hop.second].item))
		{
			if (h->sample_clause())
				continue;
			hint_bits |= table_hint_bits(h, HINTS_SOURCE);
			for (auto t : h->table_hint())
				if (t->NOWAIT())
					hint_bits |= BBF_HINT_NOWAIT;
			pass_table_hints(h, 0);
		}

	/* READPAST and NOWAIT: the query that chooses the rows locks them */
	bool		direct = !is_private && (hint_bits & (BBF_HINT_READPAST | BBF_HINT_NOWAIT)) != 0;
	bool		has_rank = false;

	if (direct)
	{
		for (auto &hop : ct->base.path)
			if (hop.first->has_rank)
				has_rank = true;
		limit = has_rank ? MERGE_LIMIT_RANK : MERGE_LIMIT_BASE;
	}
	bool		is_volatile = false;	/* something the limit cannot make up for */
	bool		order = merge_has_order_dependence(we) || merge_has_order_dependence(where);

	if (is_private)
		limit = MERGE_LIMIT_CHECK;	/* the CTE chooses the rows, while the statement runs */
	else if (limit == MERGE_LIMIT_RANK)
		is_volatile = merge_has_volatile(ct->base.m->qs->where);
	else if (limit == MERGE_LIMIT_CHECK)
		is_volatile = merge_has_volatile(we) || merge_has_volatile(where);
	if (limit != MERGE_LIMIT_BASE && !is_volatile && !is_private)
	{
		join += " AND sys.bbf_tid_locked(" + ct->tq + ".bbf_ctid)";
		stmt->lock_det = order;
	}
	stmt->lock_volatile = is_volatile;
	if (direct)
	{
		is_volatile = false;
		stmt->lock_volatile = false;
	}
	stmt->lock_check_count = !is_volatile && !is_private && !direct;

	/* the WHERE clause has chosen the rows, see MergeLimit */
	bool		where_done = !is_volatile && limit != MERGE_LIMIT_CHECK;

	merge_replace(ddl->getStart()->getStartIndex(), ddl->getStop()->getStopIndex(), ddl->getStart(), base + " AS bbf_b");

	/* the CTE as the only table of the FROM clause, and the join with the table */
	if (where)
	{
		merge_insert_at(last->getStop()->getStopIndex() + 1, " FROM " + ct->tq + " ", baseCtx);
		merge_cte_dml_refs(*ct, where, false);
		merge_replace_tok(where_tok, "WHERE " + join + (where_done ? " AND ((" : " AND ("));
		merge_insert_at(where->getStop()->getStopIndex() + 1, where_done ? ") OR 1=1)" : ")", baseCtx);
	}
	else
		merge_insert_at(last->getStop()->getStopIndex() + 1, " FROM " + ct->tq + " WHERE " + join + " ", baseCtx);

	if (is_private)
		return;

	if (direct)
	{
		auto		saved = rewritten_query_fragment;
		int			bits = (hint_bits & (BBF_HINT_READPAST | BBF_HINT_NOWAIT | BBF_HINT_HOLDLOCK)) | (upd ? BBF_HINT_UPDLOCK : BBF_HINT_XLOCK);

		merge_insert_at(leaf.item->getStop()->getStopIndex() + 1, " WITH (bbf_h" + std::to_string(bits) + ") ", baseCtx);
		stmt->lock_expr = makeTsqlExpr(merge_render_sql(we) + " SELECT bbf_ctid FROM " + ct->tq + (where ? " WHERE " + merge_render_sql(where) : std::string()), false);
		stmt->count_expr = stmt->lock_expr;
		stmt->lock_direct = true;
		rewritten_query_fragment = saved;
		if (limit == MERGE_LIMIT_BASE)
			merge_cte_limit_base(*ct, baseCtx, true);
		return;
	}

	/* the rows are locked first: see merge_cte_finish */
	merge_set_lock(stmt, merge_render_sql(we), base,
				   "SELECT bbf_ctid FROM " + ct->tq + (where ? " WHERE " + merge_render_sql(where) : std::string()),
				   !is_volatile);
	if (limit == MERGE_LIMIT_BASE)
		merge_cte_limit_base(*ct, baseCtx);
}

/*
 * MERGE TOP (n) PERCENT: n percent of the rows for which the statement has an
 * action, rounded up. This is the query that counts them, in the text of the
 * conditions as they are before the MERGE is rewritten.
 */
static std::string
merge_percent_count(TSqlParser::Merge_statementContext *mctx)
{
	std::string target = merge_render_sql(mctx->ddl_object()) + (mctx->as_table_alias() ? " " + merge_render_sql(mctx->as_table_alias()) : std::string());
	std::string source = merge_render_sql(mctx->table_sources());
	std::string on = merge_render_sql(mctx->search_condition());
	std::string matched, by_target, by_source;
	std::string count;

	for (auto wm : mctx->when_matches())
	{
		std::string &conds = wm->merge_not_matched() ? by_target : wm->NOT() ? by_source : matched;

		conds += (conds.empty() ? "(" : " OR (") + (wm->search_condition() ? merge_render_sql(wm->search_condition()) : std::string("1=1")) + ")";
	}
	if (!matched.empty())
		count += " + (SELECT COUNT_BIG(*) FROM " + target + " INNER JOIN " + source + " ON " + on + " WHERE " + matched + ")";
	if (!by_target.empty())
		count += " + (SELECT COUNT_BIG(*) FROM " + source + " WHERE NOT EXISTS (SELECT 1 FROM " + target + " WHERE " + on + ") AND (" + by_target + "))";
	if (!by_source.empty())
		count += " + (SELECT COUNT_BIG(*) FROM " + target + " WHERE NOT EXISTS (SELECT 1 FROM " + source + " WHERE " + on + ") AND (" + by_source + "))";
	return count.substr(3);
}

static void
process_execsql_merge(TSqlParser::Merge_statementContext *mctx, PLtsql_stmt_execsql *stmt, ParserRuleContext *baseCtx, bool nested)
{
	PLtsql_expr *sqlstmt = stmt->sqlstmt;
	std::string target_qualifier;	/* what a column of the target is qualified with */
	std::string target_alias;		/* alias if given, lower-cased, unquoted */
	std::string target_name;		/* unqualified table name, lower-cased, unquoted */
	bool		output_to_table = false;
	TSqlParser::Output_clauseContext *oc = mctx->output_clause();
	std::unique_ptr<MergeCteTarget> ct_owner;
	MergeCteTarget *ct = nullptr;	/* the target is a common table expression */
	std::string percent_count;		/* TOP (n) PERCENT: the query that counts the rows */

	/* Error 10713: a MERGE must end with a semicolon (a bracket inside INSERT ... SELECT FROM (MERGE ...)) */
	if (!mctx->final_char && !nested)
		throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, "A MERGE statement must be terminated by a semi-colon (;).", getLineAndPos(mctx));


	/* the target */
	{
		auto ddl = mctx->ddl_object();

		if (mctx->as_table_alias())
		{
			auto ta = mctx->as_table_alias()->table_alias();

			target_alias = stripQuoteFromId(ta->id());
			target_qualifier = ::getFullText(ta->id());
			if (ta->with_table_hints())
			{
				for (auto h : ta->with_table_hints()->table_hint())
					if (h->HOLDLOCK() || h->SERIALIZABLE())
						stmt->is_merge_holdlock = true;
				merge_erase_fragments(ta->with_table_hints()->getStart()->getStartIndex(), ta->with_table_hints()->getStop()->getStopIndex());
				removeCtxStringFromQuery(sqlstmt, ta->with_table_hints(), baseCtx);
			}
		}
		if (ddl->local_id())
		{
			target_name = ::getFullText(ddl->local_id());
			if (target_qualifier.empty())
				target_qualifier = "\"" + target_name + "\"";
		}
		else if (ddl->full_object_name())
		{
			target_name = stripQuoteFromId(ddl->full_object_name()->object_name);
			if (target_qualifier.empty())
				target_qualifier = ::getFullText(ddl->full_object_name()->object_name);
		}
		std::transform(target_name.begin(), target_name.end(), target_name.begin(), ::tolower);
		std::transform(target_alias.begin(), target_alias.end(), target_alias.begin(), ::tolower);

		/* WITH cte AS (...) MERGE cte ...: see the comment at MergeCteTarget */
		if (mctx->with_expression() && ddl->full_object_name() && !ddl->full_object_name()->schema)
		{
			std::string tn = merge_id_lc(ddl->full_object_name()->object_name);

			for (auto cte : mctx->with_expression()->ctes)
				if (merge_id_lc(cte->expression_name) == tn)
				{
					ct_owner = merge_cte_begin(mctx);
					ct = ct_owner.get();
				}
		}

		if (mctx->with_table_hints())
		{
			auto wh = mctx->with_table_hints();

			if (wh->sample_clause())
				throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, "A TABLESAMPLE clause is not allowed on the target of a MERGE.", getLineAndPos(wh));
			(void) table_hint_bits(wh, HINTS_MERGE);
			for (auto h : wh->table_hint())
				if (h->HOLDLOCK() || h->SERIALIZABLE())
					stmt->is_merge_holdlock = true;
			if (ddl->full_object_name())
				extractTableHints(wh, extractTableName(ddl, nullptr));
			merge_erase_fragments(wh->getStart()->getStartIndex(), wh->getStop()->getStopIndex());
			removeCtxStringFromQuery(sqlstmt, wh, baseCtx);
		}
	}

	/* the source: one table source, whose hints go away */
	if (mctx->table_sources())
	{
		auto items = mctx->table_sources()->table_source_item();

		if (items.size() > 1)
			throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, "Incorrect syntax near ','. A MERGE statement takes exactly one table source in USING.", getLineAndPos(items[1]));
		for (auto tctx : items)
			post_process_table_source(tctx, sqlstmt, baseCtx, NULL, false, false);
	}

	/* before it is rewritten */
	std::string on_text = merge_render_sql(mctx->search_condition());

	if (mctx->PERCENT())
	{
		if (ct || nested)
			throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "MERGE TOP (n) PERCENT into a common table expression or in the FROM clause of an INSERT is not supported in Babelfish.", getLineAndPos(mctx->PERCENT()));
		percent_count = merge_percent_count(mctx);
	}

	/* the conditions of the FULL JOIN that WHEN NOT MATCHED BY SOURCE needs */
	if (!ct && mctx->table_sources() && mctx->table_sources()->table_source_item().size() == 1)
	{
		auto item = mctx->table_sources()->table_source_item()[0];
		std::string src_lc, src_text;
		bool		src_is_tablevar = item->local_id() != nullptr;

		if (!item->as_table_alias().empty() && item->as_table_alias()[0]->table_alias())
		{
			auto alias = item->as_table_alias()[0]->table_alias()->id();

			src_lc = merge_id_lc(alias);
			src_text = ::getFullText(alias);
		}
		else if (item->full_object_name() && item->full_object_name()->object_name)
		{
			src_lc = merge_id_lc(item->full_object_name()->object_name);
			src_text = ::getFullText(item->full_object_name()->object_name);
		}
		merge_fix_full_join_condition(mctx, target_alias.empty() ? target_name : target_alias, target_qualifier, src_lc, src_text);

		/*
		 * A table variable as the source of a MERGE that has WHEN NOT
		 * MATCHED BY SOURCE fails in the executor ("unsupported byval length"),
		 * a query over it does not.
		 */
		if (src_is_tablevar && !item->as_table_alias().empty())
		{
			bool		by_source = false;

			for (auto wm : mctx->when_matches())
				if (wm->NOT() && wm->SOURCE())
					by_source = true;
			if (by_source)
				merge_replace(item->local_id()->getStart()->getStartIndex(), item->local_id()->getStop()->getStopIndex(),
							  item->local_id()->getStart(), "(SELECT * FROM " + merge_render(item->local_id()) + ")");
		}
	}

	/* WHEN clauses */
	for (auto wm : mctx->when_matches())
	{
		auto mm = wm->merge_matched();
		bool		guard_wrapped = false;

		if (ct)
		{
			bool		matched = !wm->NOT();
			bool		by_source = wm->NOT() && wm->SOURCE();
			auto		cond = wm->search_condition();

			if (cond)
				merge_cte_rewrite_refs(*ct, cond, false);

			/*
			 * The derived table has a row for every row of the CTE, with or
			 * without a source row: the flag says which.
			 */
			if (matched)
				merge_replace_tok(wm->MATCHED(), "MATCHED AND " + ct->sq + ".bbf_s_present IS NOT NULL");
			else if (by_source)
				merge_replace(wm->NOT()->getSymbol()->getStartIndex(), wm->SOURCE()->getSymbol()->getStopIndex(), wm->NOT()->getSymbol(),
							  "MATCHED AND " + ct->sq + ".bbf_s_present IS NULL");
			if (cond && (matched || by_source))
			{
				merge_replace_tok(wm->AND(), "AND (");
				merge_insert_at(cond->getStop()->getStopIndex() + 1, ")", wm);
			}
			else if (!matched && !by_source)
			{
				/*
				 * A row of the CTE that the join with the table did not find is
				 * not a row without a target: it changed after it was read. That
				 * is an error, and never an insert of a second row.
				 */
				if (cond)
				{
					merge_replace_tok(wm->AND(), "AND (");
					merge_insert_at(cond->getStop()->getStopIndex() + 1, ")", wm);
					guard_wrapped = true;
				}
				merge_insert_at(wm->THEN()->getSymbol()->getStartIndex(), " AND sys.bbf_merge_source_only(" + ct->sq + ".bbf_ctid) ", wm);
			}

			if (wm->merge_not_matched())
			{
				auto mnm = wm->merge_not_matched();

				if (mnm->column_name_list())
				{
					for (auto sc : mnm->column_name_list()->col)
						merge_replace(sc->getStart()->getStartIndex(), sc->getStop()->getStopIndex(), sc->getStart(), merge_cte_base_column(*ct, merge_id_lc(sc->id()), sc->id(), sc));
				}
				else if (mnm->INSERT() && ct->top->star_q.empty())
				{
					/* INSERT VALUES (..) gives a value to each column of the CTE: name them */
					std::string list;

					for (auto &c : ct->top->cols)
					{
						if (c.name_lc.empty())
							throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "Update or insert of view or function failed because it contains a derived or constant field.", getLineAndPos(mnm));
						list += std::string(list.empty() ? "" : ", ") + merge_cte_base_column(*ct, c.name_lc, c.src, mnm);
					}
					merge_replace_tok(mnm->INSERT(), "INSERT (" + list + ")");
				}
			}
		}

		if (mctx->TOP() && !nested)
		{
			auto		cond = wm->search_condition();
			bool		wrapped = ct && cond && !wm->merge_not_matched();

			if (cond && !wrapped && !guard_wrapped)
			{
				merge_replace_tok(wm->AND(), "AND (");
				merge_insert_at(cond->getStop()->getStopIndex() + 1, ")", wm);
			}
			merge_insert_at(wm->THEN()->getSymbol()->getStartIndex(), std::string(" AND sys.bbf_merge_top_take((SELECT bbf_top.t FROM bbf_top)) "), wm);
		}

		if (!mm || mm->DELETE())
			continue;

		for (auto e : mm->update_elem_merge())
		{
			TSqlParser::Full_column_nameContext *col = e->full_column_name();

			if (e->LOCAL_ID())
			{
				refuse_at_run_time(stmt, "An assignment to a variable in the UPDATE action of MERGE is not supported in Babelfish.");
				return;
			}
			if (!col || !e->expression())
				throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "Only assignments to columns of the target are supported in the UPDATE action of MERGE.", getLineAndPos(e));
			std::string cte_col_text;		/* the column of the table that the SET changes, for a CTE target */
			if (!col->column_name)
				throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "Assignments to a column of a spatial or user-defined type member are not supported in the UPDATE action of MERGE.", getLineAndPos(e));

			/* a qualifier of the SET target must name the target table, or its alias if it has one */
			if (col->tablename)
			{
				std::string q = stripQuoteFromId(col->tablename);

				std::transform(q.begin(), q.end(), q.begin(), ::tolower);
				if (!(target_alias.empty() ? q == target_name : q == target_alias) || col->server || col->schema)
					throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR,
												  format_errmsg("The column reference \"%s\" is not allowed because it refers to a base table that is not being modified in this statement.", ::getFullText(col).c_str()),
												  getLineAndPos(col));
				/* PostgreSQL takes a bare column name here */
				if (!ct)
					merge_replace(col->getStart()->getStartIndex(), col->column_name->getStart()->getStartIndex() - 1, col->getStart(), "");
			}
			if (ct)
			{
				/* the column of the CTE is a column of the table by another name, or not a column at all */
				cte_col_text = merge_cte_base_column(*ct, merge_id_lc(col->column_name), col->column_name, col);
				merge_replace(col->getStart()->getStartIndex(), col->getStop()->getStopIndex(), col->getStart(), cte_col_text);
				merge_cte_rewrite_refs(*ct, e->expression(), false);
			}

			if (e->assignment_operator())
			{
				/* col op= expr  ->  col = tgt.col op (expr) */
				auto ao = e->assignment_operator();
				tree::TerminalNode *anode = nullptr;

				if (ao->PLUS_ASSIGN()) anode = ao->PLUS_ASSIGN();
				else if (ao->MINUS_ASSIGN()) anode = ao->MINUS_ASSIGN();
				else if (ao->MULT_ASSIGN()) anode = ao->MULT_ASSIGN();
				else if (ao->DIV_ASSIGN()) anode = ao->DIV_ASSIGN();
				else if (ao->MOD_ASSIGN()) anode = ao->MOD_ASSIGN();
				else if (ao->AND_ASSIGN()) anode = ao->AND_ASSIGN();
				else if (ao->XOR_ASSIGN()) anode = ao->XOR_ASSIGN();
				else if (ao->OR_ASSIGN()) anode = ao->OR_ASSIGN();
				else
					throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, "Unsupported assignment operator in MERGE.", getLineAndPos(e));

				merge_replace_tok(anode, std::string("= ") + (ct ? std::string("bbf_b") : target_qualifier) + "." + (ct ? cte_col_text : ::getFullText(col->column_name)) + " " + rewrite_assign_operator(anode) + " (");
				merge_insert_at(e->expression()->getStop()->getStopIndex() + 1, ")", e);
			}
		}
	}

	/* OUTPUT, and OUTPUT ... INTO */
	if (oc)
	{
		if (oc->output_clause())
			throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "A MERGE statement with both OUTPUT and OUTPUT INTO clauses is not supported in Babelfish.", getLineAndPos(oc->output_clause()));

		output_to_table = oc->INTO() != nullptr;
		merge_replace_tok(oc->OUTPUT(), "RETURNING WITH (OLD AS deleted, NEW AS inserted)");

		for (auto el : oc->output_dml_list_elem())
		{
			if (ct && el->output_column_name() && !el->output_column_name()->DOLLAR_ACTION())
				merge_cte_rewrite_output_col(*ct, el);
			else if (ct && el->expression())
				merge_cte_rewrite_refs(*ct, el->expression(), true);

			if (el->output_column_name() && el->output_column_name()->DOLLAR_ACTION())
			{
				/* merge_action() is text: T-SQL says nvarchar(10), and the column is named $action */
				merge_replace_tok(el->output_column_name()->DOLLAR_ACTION(),
								  std::string("CAST(merge_action() AS sys.nvarchar(10))") + (el->as_column_alias() ? "" : " AS \"$action\""));
			}
		}

		if (output_to_table)
		{
			/*
			 * WITH bbf_merge_out AS (MERGE ... RETURNING ..) INSERT INTO t [(cols)] SELECT * FROM bbf_merge_out
			 * The CTE is hoisted in front of the statement, which has a WITH clause of its own at times.
			 */
			if (oc->LOCAL_ID())
				local_id_positions.emplace(std::make_pair(oc->LOCAL_ID()->getSymbol()->getStartIndex(), ::getFullText(oc->LOCAL_ID())));
			merge_replace_tok(oc->INTO(), ") INSERT INTO");
			merge_insert_at(oc->getStop()->getStopIndex() + 1, " SELECT * FROM bbf_merge_out", oc);
		}
		/* OUTPUT to the client: RETURNING rows are sent by exec_run_dml_with_output, as for UPDATE ... OUTPUT */
	}

	if (ct)
		merge_cte_finish(mctx, *ct, baseCtx, stmt);
	else if (mctx->TOP() && !nested && mctx->ddl_object()->full_object_name())
	{
		/*
		 * The TOP counter takes a slot for the row each time the WHEN conditions
		 * are evaluated, and a row that was changed by a session that the
		 * statement waited for is evaluated twice. The rows that match are locked
		 * first, so that the statement has the final row to start with.
		 */
		std::string with = mctx->with_expression() ? merge_render_sql(mctx->with_expression()) : std::string();
		std::string from = merge_render_sql(mctx->ddl_object()) + (mctx->as_table_alias() ? " " + merge_render_sql(mctx->as_table_alias()) : std::string()) +
			" WHERE EXISTS (SELECT 1 FROM " + merge_render_sql(mctx->table_sources()) + " WHERE " + on_text + ")";
		stmt->lock_expr = makeTsqlExpr(with + " SELECT " + target_qualifier + ".ctid FROM " + from + " ORDER BY " + target_qualifier + ".ctid FOR UPDATE OF " + target_qualifier, false);
		stmt->count_expr = makeTsqlExpr(with + " SELECT " + target_qualifier + ".ctid FROM " + from, false);
		stmt->lock_volatile = merge_has_volatile(mctx->with_expression()) || merge_has_volatile(mctx->table_sources()) || merge_has_volatile(mctx->search_condition());
		stmt->lock_det = merge_has_order_dependence(mctx->with_expression()) || merge_has_order_dependence(mctx->table_sources()) || merge_has_order_dependence(mctx->search_condition());
	}

	/* the head: MERGE [TOP] [INTO] */
	{
		std::string head = "MERGE";

		if (output_to_table)
			head = std::string(mctx->with_expression() ? ", " : "WITH ") + "bbf_merge_out AS ( MERGE";
		if (!mctx->INTO())
			head += " INTO";
		if (mctx->TOP())
		{
			/*
			 * TOP (n): at most n rows are inserted, updated or deleted in all. The
			 * original "(n)" stays where it is (so that a variable in it is still
			 * found) and becomes the argument of a function that is run once, in a
			 * materialized CTE. Every WHEN condition ends with a call that counts.
			 */
			tree::ParseTree *close = nullptr;

			for (size_t i = 0; i + 1 < mctx->children.size(); i++)
				if (mctx->children[i] == mctx->expression())
					close = mctx->children[i + 1];
			if (!close || nested)
				throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "MERGE TOP (n) is not supported in this place in Babelfish.", getLineAndPos(mctx->TOP()));
			merge_replace_tok(mctx->TOP(), "");
			head = std::string(mctx->with_expression() ? ", " : "WITH ") + "bbf_top AS MATERIALIZED ( SELECT sys.bbf_merge_top_begin" + (mctx->PERCENT() ? "_percent" : "");
			/* the text up to the closing bracket is the argument list; what follows is the MERGE itself */
			merge_replace_tok(mctx->MERGE(), head);
			std::string rest = output_to_table ? " , bbf_merge_out AS ( MERGE" : " MERGE";

			if (!mctx->INTO())
				rest += " INTO";
			if (mctx->PERCENT())
			{
				merge_insert_at(dynamic_cast<TerminalNode *>(close)->getSymbol()->getStartIndex(), ", " + percent_count, baseCtx);
				merge_replace_tok(mctx->PERCENT(), " AS t )" + rest);
			}
			else
				merge_insert_at(dynamic_cast<TerminalNode *>(close)->getSymbol()->getStopIndex() + 1, " AS t )" + rest, baseCtx);
		}
		else if (head != "MERGE")
			merge_replace_tok(mctx->MERGE(), head);
	}

	if (mctx->option_clause())
	{
		merge_erase_fragments(mctx->option_clause()->getStart()->getStartIndex(), mctx->option_clause()->getStop()->getStopIndex());
		removeCtxStringFromQuery(sqlstmt, mctx->option_clause(), baseCtx);
		extractQueryHintsFromOptionClause(mctx->option_clause());
	}
}

/*
 * Composable DML: INSERT ... SELECT ... FROM (<DML> OUTPUT ...) AS x [(cols)] [WHERE ..].
 *
 * The backend parser takes the nested statement after a marker token
 * (bbf_cte_dml) and turns it into a data-modifying CTE of the INSERT, which
 * is what makes the two statements one atomic command that reads each output
 * row once. The nested statement is otherwise passed on as T-SQL text: UPDATE,
 * DELETE and INSERT with OUTPUT are parsed by the backend, and a MERGE is
 * translated by process_execsql_merge().
 */
static TSqlParser::Insert_statementContext *
composable_insert_of(TSqlParser::Table_sourcesContext *ts)
{
	auto qs = dynamic_cast<TSqlParser::Query_specificationContext *>(ts->parent);
	if (!qs)
		return nullptr;
	auto qe = dynamic_cast<TSqlParser::Query_expressionContext *>(qs->parent);
	if (!qe || !qe->sql_union().empty() || qe->query_specification() != qs)
		return nullptr;
	auto sel = dynamic_cast<TSqlParser::Select_statementContext *>(qe->parent);
	if (!sel)
		return nullptr;
	auto dt = dynamic_cast<TSqlParser::Derived_tableContext *>(sel->parent);
	if (!dt)
		return nullptr;
	auto isv = dynamic_cast<TSqlParser::Insert_statement_valueContext *>(dt->parent);
	if (!isv)
		return nullptr;
	return dynamic_cast<TSqlParser::Insert_statementContext *>(isv->parent);
}

static TSqlParser::Table_source_item_dmlContext *
composable_dml_of_insert(TSqlParser::Insert_statementContext *ictx)
{
	if (!ictx->insert_statement_value() || !ictx->insert_statement_value()->derived_table())
		return nullptr;
	auto sel = ictx->insert_statement_value()->derived_table()->select_statement();
	if (!sel || !sel->query_expression() || !sel->query_expression()->query_specification())
		return nullptr;
	auto ts = sel->query_expression()->query_specification()->table_sources();
	return ts ? ts->table_source_item_dml() : nullptr;
}

static void
process_execsql_composable_dml(TSqlParser::Insert_statementContext *ictx, PLtsql_stmt_execsql *stmt, ParserRuleContext *baseCtx)
{
	auto dml = composable_dml_of_insert(ictx);
	auto ts = ictx->insert_statement_value()->derived_table()->select_statement()->query_expression()->query_specification()->table_sources();
	TSqlParser::Output_clauseContext *oc = nullptr;

	if (ts->table_source_dml_more() || !ts->table_source_item().empty())
		throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, "A nested INSERT, UPDATE, DELETE, or MERGE statement is not allowed on either side of a JOIN or APPLY operator.", ts->table_source_dml_more() ? getLineAndPos(ts->table_source_dml_more()) : getLineAndPos(ts->table_source_item(0)));

	if (is_compiling_create_function())
		throw PGErrorWrapperException(ERROR, ERRCODE_INVALID_FUNCTION_DEFINITION, "Invalid use of a side-effecting operator within a function.", getLineAndPos(dml));

	if (dml->merge_statement())
		oc = dml->merge_statement()->output_clause();
	else if (dml->update_statement())
		oc = dml->update_statement()->output_clause();
	else if (dml->delete_statement())
		oc = dml->delete_statement()->output_clause();
	else if (dml->insert_statement())
		oc = dml->insert_statement()->output_clause();

	if (!oc)
		throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, "A nested INSERT, UPDATE, DELETE, or MERGE statement must have an OUTPUT clause.", getLineAndPos(dml));
	if (oc->INTO())
		throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, "A nested INSERT, UPDATE, DELETE, or MERGE statement cannot have an OUTPUT INTO clause.", getLineAndPos(oc));

	if (ictx->with_expression() && (dml->update_statement() || dml->delete_statement()))
	{
		auto ddl = dml->update_statement() ? dml->update_statement()->ddl_object() : dml->delete_statement()->delete_statement_from()->ddl_object();

		if (merge_cte_is_target(ictx->with_expression(), ddl))
			throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED,
										  "UPDATE or DELETE of a common table expression as the nested statement of INSERT ... SELECT FROM (...) is not supported in Babelfish. Use OUTPUT INTO, or a MERGE into the common table expression.", getLineAndPos(dml));
	}

	if (dml->merge_statement())
		process_execsql_merge(dml->merge_statement(), stmt, baseCtx, true);

	/* the marker goes in front of the opening bracket of the FROM item */
	merge_insert_at(ts->LR_BRACKET()->getSymbol()->getStartIndex(), "bbf_cte_dml ", ts);
	stmt->is_composable_dml = true;
}

static bool check_freetext_predicate(TSqlParser::Search_conditionContext *ctx, List **column_name)
{
	if (ctx && ctx->predicate_br().size() > 0)
	{
		for (auto pred : ctx->predicate_br())
		{
			if (pred && pred->predicate() && pred->predicate()->freetext_predicate())
			{
				if(pred->predicate()->freetext_predicate()->full_column_name().size() > 0)
				{
					for(auto col : pred->predicate()->freetext_predicate()->full_column_name())
					{
						if(col && col->column_name)
						{
							std::string str = ::getFullText(col->column_name);
							if(str[0] == '"')
							{
								str = stripQuoteFromId(str);
								ereport(ERROR,
									(errcode(ERRCODE_INVALID_OBJECT_DEFINITION),
										errmsg("Incorrect syntax near \'%s\'.",
											str.c_str())));
							}
							char *c_string  = pstrdup(str.c_str());
							*column_name = lappend(*column_name, c_string);
						}
					}
				}
				return true;
			}
			if (pred && pred->search_condition()) 
			{
				if (check_freetext_predicate(pred->search_condition(), column_name))
				return true;
			}
		}
    	}
   	 return false;
}

/*
 * The hints of a table, as a set of BBF_HINT_...; those that change nothing in
 * Babelfish (NOLOCK, ROWLOCK, INDEX ...) are not in it.
 *
 * TABLOCK alone is a shared lock that is gone when the statement ends, and a
 * reader waits for nobody here, so that NOWAIT without UPDLOCK has nothing to
 * do either.
 */
static int
table_hint_bits(TSqlParser::With_table_hintsContext *w, HintsOf of)
{
	bool		readuncommitted = false, holdlock = false, readcommitted = false, repeatableread = false;
	bool		rowlock = false, paglock = false, tablock = false, tablockx = false;
	bool		updlock = false, xlock = false, readpast = false, nowait = false;
	int			bits = 0;

	if (!w || w->sample_clause())
		return 0;
	for (auto h : w->table_hint())
	{
		if (h->NOLOCK() || h->READUNCOMMITTED()) readuncommitted = true;
		else if (h->HOLDLOCK() || h->SERIALIZABLE()) holdlock = true;
		else if (h->READCOMMITTED() || h->READCOMMITTEDLOCK()) readcommitted = true;
		else if (h->REPEATABLEREAD()) repeatableread = true;
		else if (h->ROWLOCK()) rowlock = true;
		else if (h->PAGLOCK()) paglock = true;
		else if (h->TABLOCK()) tablock = true;
		else if (h->TABLOCKX()) tablockx = true;
		else if (h->UPDLOCK()) updlock = true;
		else if (h->XLOCK()) xlock = true;
		else if (h->READPAST()) readpast = true;
		else if (h->NOWAIT()) nowait = true;
	}

	if (readuncommitted && of != HINTS_SOURCE)
		throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, "The NOLOCK and READUNCOMMITTED lock hints are not allowed for target tables of INSERT, UPDATE, DELETE or MERGE statements.", getLineAndPos(w));
	if (readpast && of == HINTS_INSERT)
		throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, "The READPAST lock hint is only allowed on target tables of UPDATE and DELETE and on tables specified in an explicit FROM clause.", getLineAndPos(w));
	if (readuncommitted + holdlock + readcommitted + repeatableread > 1 ||
		rowlock + paglock + tablock + tablockx > 1 ||
		(updlock && xlock) ||
		(readuncommitted && (updlock || xlock || rowlock || paglock || tablock || tablockx)))
		throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, "Conflicting locking hints specified.", getLineAndPos(w));
	if (readpast && (readuncommitted || holdlock))
		throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "You can only specify the READPAST lock in the READ COMMITTED or REPEATABLE READ isolation levels.", getLineAndPos(w));

	if (readpast)
	{
		bits |= BBF_HINT_READPAST;
		if (readcommitted || repeatableread)
			bits |= BBF_HINT_HOLDLOCK;	/* the isolation level of the session does not matter */
	}
	if (of == HINTS_SOURCE)
	{
		if (tablockx || (tablock && (updlock || xlock)))
			bits |= BBF_HINT_TABLOCKX;
		else if (tablock && holdlock)
			bits |= BBF_HINT_TABLOCK;
		else if (updlock || xlock)
		{
			bits |= updlock ? BBF_HINT_UPDLOCK : BBF_HINT_XLOCK;
			if (holdlock)
				bits |= BBF_HINT_HOLDLOCK;
		}
		if (nowait && (bits & ~(BBF_HINT_READPAST | BBF_HINT_HOLDLOCK)))
			bits |= BBF_HINT_NOWAIT;
	}
	else
	{
		if (tablock || tablockx)
			bits |= BBF_HINT_TABLOCKX;
		if (holdlock)
			bits |= BBF_HINT_HOLDLOCK;
		if (nowait)
			bits |= BBF_HINT_NOWAIT;
	}
	return bits;
}

/*
 * Replace the hints by those that the backend parser has to know: see
 * table_hints.c. Not in the body of a procedure that is being created. The
 * hints are still needed there when the body is compiled, except for those on
 * an index: they are in the comment for pg_hint_plan already, and would get
 * into it once more.
 */
static void
pass_table_hints(TSqlParser::With_table_hintsContext *w, int bits)
{
	if (hints_in_module_body)
	{
		std::string others;
		bool		has_index = false;

		for (auto h : w->table_hint())
			if (h->INDEX())
				has_index = true;
			else
				others += (others.empty() ? "" : ", ") + ::getFullText(h);
		if (has_index)
			merge_replace(w->getStart()->getStartIndex(), w->getStop()->getStopIndex(), w->getStart(),
						  others.empty() ? std::string(" ") : " WITH (" + others + ") ");
		return;
	}
	merge_replace(w->getStart()->getStartIndex(), w->getStop()->getStopIndex(), w->getStart(),
				  bits ? " WITH (bbf_h" + std::to_string(bits) + ") " : std::string(" "));
}

/* all hints of a table in a FROM clause: they can be written in two places */
static std::vector<TSqlParser::With_table_hintsContext *>
hints_of_item(TSqlParser::Table_source_itemContext *item)
{
	std::vector<TSqlParser::With_table_hintsContext *> all = item->with_table_hints();

	for (auto a : item->as_table_alias())
		if (a->table_alias() && a->table_alias()->with_table_hints())
			all.push_back(a->table_alias()->with_table_hints());
	return all;
}

/* the table of a FROM clause that an UPDATE or DELETE names as its target, or null */
static TSqlParser::Table_source_itemContext *
find_target_item(std::vector<TSqlParser::Table_source_itemContext *> items, const std::string &name_lc, bool by_alias)
{
	for (auto item : items)
	{
		if (!item->table_source_item().empty())
		{
			auto found = find_target_item(item->table_source_item(), name_lc, by_alias);

			if (found)
				return found;
			continue;
		}
		if (!item->full_object_name() && !item->local_id())
			continue;
		if (by_alias)
		{
			if (!item->as_table_alias().empty() && item->as_table_alias(0)->table_alias() &&
				merge_id_lc(item->as_table_alias(0)->table_alias()->id()) == name_lc)
				return item;
		}
		else if ((item->full_object_name() && merge_id_lc(item->full_object_name()->object_name) == name_lc) ||
				 (item->local_id() && merge_lc(::getFullText(item->local_id())) == name_lc))
			return item;
	}
	return nullptr;
}

static TSqlParser::Table_source_itemContext *
target_item(TSqlParser::Ddl_objectContext *ddl, TSqlParser::Table_sourcesContext *from)
{
	if (!ddl || !from)
		return nullptr;

	std::string name = ddl->full_object_name() ? merge_id_lc(ddl->full_object_name()->object_name) : merge_lc(::getFullText(ddl->local_id()));
	TSqlParser::Table_source_itemContext *item = nullptr;

	if (!ddl->full_object_name() || !ddl->full_object_name()->schema)
		item = find_target_item(from->table_source_item(), name, true);
	return item ? item : find_target_item(from->table_source_item(), name, false);
}

/*
 * TABLOCK and TABLOCKX on the table that a statement changes: an exclusive lock
 * on the table, as in SQL Server. It is taken by a statement of its own, before
 * this one is even parsed: two sessions that both had the lock that goes with
 * an UPDATE would wait for each other.
 */
static void
set_table_lock(ParserRuleContext *dml, PLtsql_stmt_execsql *stmt)
{
	auto ins = dynamic_cast<TSqlParser::Insert_statementContext *>(dml);
	auto upd = dynamic_cast<TSqlParser::Update_statementContext *>(dml);
	auto del = dynamic_cast<TSqlParser::Delete_statementContext *>(dml);
	auto mrg = dynamic_cast<TSqlParser::Merge_statementContext *>(dml);
	TSqlParser::Ddl_objectContext *ddl = nullptr;
	TSqlParser::Table_sourcesContext *from = nullptr;
	TSqlParser::With_expressionContext *we = nullptr;
	int			bits = 0;

	if (ins)
	{
		ddl = ins->ddl_object();
		we = ins->with_expression();
		bits = table_hint_bits(ins->with_table_hints(), HINTS_INSERT);
	}
	else if (upd)
	{
		ddl = upd->ddl_object();
		from = upd->table_sources();
		we = upd->with_expression();
		bits = table_hint_bits(upd->with_table_hints(), HINTS_CHANGED);
	}
	else if (del)
	{
		auto f = del->delete_statement_from();

		ddl = f->ddl_object();
		from = del->table_sources();
		we = del->with_expression();
		bits = table_hint_bits(del->with_table_hints(), HINTS_CHANGED);
	}
	else if (mrg)
	{
		ddl = mrg->ddl_object();
		we = mrg->with_expression();
		bits = table_hint_bits(mrg->with_table_hints(), HINTS_MERGE);
	}
	if (!ddl || !ddl->full_object_name())
		return;

	auto obj = ddl->full_object_name();
	auto item = target_item(ddl, from);

	if (item)
	{
		for (auto h : hints_of_item(item))
			for (auto t : h->table_hint())
				if (t->TABLOCK() || t->TABLOCKX())
					bits |= BBF_HINT_TABLOCKX;
		obj = item->full_object_name();
	}
	if (!(bits & BBF_HINT_TABLOCKX) || !obj)
		return;

	std::string name = merge_id_lc(obj->object_name);

	/* a table of the session only, or not a table */
	if (name.empty() || name[0] == '@' || (name[0] == '#' && name.substr(0, 2) != "##"))
		return;
	if (we && !obj->schema)
		for (auto cte : we->ctes)
			if (merge_id_lc(cte->expression_name) == name)
				return;
	stmt->tablock_expr = makeTsqlExpr("SELECT 1 FROM " + merge_render(obj) + " WITH (bbf_h" +
									  std::to_string(bits & (BBF_HINT_TABLOCKX | BBF_HINT_NOWAIT)) + ") WHERE 1=0", false);
}

static void post_process_table_source(TSqlParser::Table_source_itemContext *ctx, PLtsql_expr *expr, ParserRuleContext *baseCtx, List *column_name, bool is_freetext_predicate, bool keep_hints)
{
	for (auto cctx : ctx->table_source_item())
		post_process_table_source(cctx, expr, baseCtx, column_name, is_freetext_predicate, keep_hints);

	std::string table_name = extractTableName(nullptr, ctx);

	for (auto wctx : ctx->with_table_hints())
	{
		if (!wctx->sample_clause())
			extractTableHints(wctx, table_name);
		if (wctx->sample_clause())
			removeCtxStringFromQuery(expr, wctx, baseCtx);
		else
		{
			int			bits = table_hint_bits(wctx, HINTS_SOURCE);

			pass_table_hints(wctx, keep_hints ? bits : 0);
		}
	}

	for (auto actx : ctx->as_table_alias())
	{
		std::string alias_name = ::getFullText(actx->table_alias()->id());
		if (!table_name.empty() && !alias_name.empty())
		{
			alias_to_table_mapping[alias_name] = table_name;
			table_to_alias_mapping[table_name] = alias_name;
		}
		if (actx->table_alias()->with_table_hints())
		{
			if (!actx->table_alias()->with_table_hints()->sample_clause())
				extractTableHints(actx->table_alias()->with_table_hints(), alias_name);
			if (actx->table_alias()->with_table_hints()->sample_clause())
				removeCtxStringFromQuery(expr, actx->table_alias()->with_table_hints(), baseCtx);
			else
			{
				int			bits = table_hint_bits(actx->table_alias()->with_table_hints(), HINTS_SOURCE);

				pass_table_hints(actx->table_alias()->with_table_hints(), keep_hints ? bits : 0);
			}
		}
	}

	if (!table_name.empty())
	{
		if (table_to_alias_mapping.find(table_name) != table_to_alias_mapping.end())
			table_name = table_to_alias_mapping[table_name];
		num_of_tables++;
		if (!table_names.empty())
			table_names += " ";
		table_names += table_name;
	}

	if (ctx->join_hint())
	{
		if (enable_hint_mapping && num_of_tables > 1)
		{
			leading_hint = "Leading(" + table_names + ")";
			extractJoinHint(ctx->join_hint(), table_names);
		}
		removeCtxStringFromQuery(expr, ctx->join_hint(), baseCtx);
	}
	
	/* check for freetext predicate CONTAINS() */
	if (is_freetext_predicate)
	{
		std::string schema_name = extractSchemaName(nullptr, ctx);
		
		/* Use the alias name if available, otherwise use the original table name */
		if (alias_to_table_mapping.find(table_name) != alias_to_table_mapping.end())
			table_name = alias_to_table_mapping[table_name];
		
		const char *t_name = downcase_truncate_identifier(table_name.c_str(), table_name.length(), true);
		const char *s_name = downcase_truncate_identifier(schema_name.c_str(), schema_name.length(), true);
		
		/* Check if full-text index exists for the table, if not throw an error */
		if (!check_fulltext_exist(const_cast<char *>(s_name), const_cast<char *>(t_name), const_cast<List *>(column_name)))
			throw PGErrorWrapperException(ERROR, ERRCODE_RAISE_EXCEPTION, format_errmsg("Cannot use a CONTAINS or FREETEXT predicate on table or indexed view '%s' because it is not full-text indexed.", table_name.c_str()), getLineAndPos(ctx));
	}
}

void process_execsql_remove_unsupported_tokens(TSqlParser::Dml_statementContext *ctx, PLtsql_expr_query_mutator *exprMutator)
{
	PLtsql_expr * sqlstmt = exprMutator->expr;
	if (ctx->insert_statement())
	{
		auto ictx = ctx->insert_statement();
		if (ictx->with_table_hints() && ictx->with_table_hints()->WITH()) // table hints
		{
			if (!ictx->with_table_hints()->sample_clause() && ictx->ddl_object())
			{
				std::string table_name = extractTableName(ictx->ddl_object(), nullptr);
				extractTableHints(ictx->with_table_hints(), table_name);
			}
			(void) table_hint_bits(ictx->with_table_hints(), HINTS_INSERT);
			removeCtxStringFromQuery(sqlstmt, ictx->with_table_hints(), exprMutator->ctx);
		}
		if (ictx->option_clause()) // query hints
		{
			removeCtxStringFromQuery(sqlstmt, ictx->option_clause(), exprMutator->ctx);
			extractQueryHintsFromOptionClause(ictx->option_clause());
		}
	}
	else if (ctx->update_statement())
	{
		auto uctx = ctx->update_statement();
		if (uctx->table_sources())
			for (auto tctx : uctx->table_sources()->table_source_item()) // from-clause (to remove hints)
				post_process_table_source(tctx, sqlstmt, exprMutator->ctx);
		if (uctx->with_table_hints()) // table hints
		{
			if (!uctx->with_table_hints()->sample_clause() && uctx->ddl_object())
			{
				std::string table_name = extractTableName(uctx->ddl_object(), nullptr);
				extractTableHints(uctx->with_table_hints(), table_name);
			}
			if (uctx->with_table_hints()->sample_clause())
				removeCtxStringFromQuery(sqlstmt, uctx->with_table_hints(), exprMutator->ctx);
			else
				pass_table_hints(uctx->with_table_hints(), table_hint_bits(uctx->with_table_hints(), HINTS_CHANGED) & ~BBF_HINT_TABLOCKX);
		}
		if (uctx->option_clause()) // query hints
		{
			removeCtxStringFromQuery(sqlstmt, uctx->option_clause(), exprMutator->ctx);
			extractQueryHintsFromOptionClause(uctx->option_clause());
		}
	}
	else if (ctx->delete_statement())
	{
		auto dctx = ctx->delete_statement();
		if (dctx->table_sources())
		{
			for (auto tctx : dctx->table_sources()->table_source_item()) // from-clause (to remove hints)
				post_process_table_source(tctx, sqlstmt, exprMutator->ctx);
		}
		if (dctx->delete_statement_from()->table_alias() && dctx->delete_statement_from()->table_alias()->with_table_hints())
		{
			if (!dctx->delete_statement_from()->table_alias()->with_table_hints()->sample_clause()) 
			{
				std::string table_name = ::getFullText(dctx->delete_statement_from()->table_alias()->id());
				extractTableHints(dctx->delete_statement_from()->table_alias()->with_table_hints(), table_name);
			}
			if (dctx->delete_statement_from()->table_alias()->with_table_hints()->sample_clause())
				removeCtxStringFromQuery(sqlstmt, dctx->delete_statement_from()->table_alias()->with_table_hints(), exprMutator->ctx);
			else
				pass_table_hints(dctx->delete_statement_from()->table_alias()->with_table_hints(),
								 table_hint_bits(dctx->delete_statement_from()->table_alias()->with_table_hints(), HINTS_CHANGED) & ~BBF_HINT_TABLOCKX);
		}
		if (dctx->with_table_hints()) // table hints
		{
			if (!dctx->with_table_hints()->sample_clause() && dctx->delete_statement_from()->ddl_object()) 
			{
				std::string table_name = extractTableName(dctx->delete_statement_from()->ddl_object(), nullptr);
				extractTableHints(dctx->with_table_hints(), table_name);
			}
			if (dctx->with_table_hints()->sample_clause())
				removeCtxStringFromQuery(sqlstmt, dctx->with_table_hints(), exprMutator->ctx);
			else
				pass_table_hints(dctx->with_table_hints(), table_hint_bits(dctx->with_table_hints(), HINTS_CHANGED) & ~BBF_HINT_TABLOCKX);
		}
		if (dctx->option_clause()) // query hints
		{
			removeCtxStringFromQuery(sqlstmt, dctx->option_clause(), exprMutator->ctx);
			extractQueryHintsFromOptionClause(dctx->option_clause());
		}
	}
}

/*
 * CLUSTERED and NONCLUSTERED are not known to the backend grammar, but which
 * index is the clustered one decides the index ids sys.indexes reports
 * (a heap has no clustered row, the primary key is clustered unless the
 * statement says otherwise).  Pass the keyword on as a storage parameter of the
 * index, bbf_clustered=1|0, which lands in pg_class.reloptions.
 */
static std::string
clustering_option(TSqlParser::ClusteredContext *cctx)
{
	if (cctx == NULL)
		return "";
	if (cctx->CLUSTERED())
		return "WITH (bbf_clustered = 1)";
	if (cctx->NONCLUSTERED())
		return "WITH (bbf_clustered = 0)";
	return "";
}

/*
 * Add text right after a token of the statement.  Other rewrites may already
 * sit on that token (an identifier that gets quoted) and a range that is removed
 * may start right behind it, so the text is appended to the rewrite of the
 * token itself.
 */
static void
append_after_token(antlr4::Token *tok, const std::string &text)
{
	size_t		key = tok->getStartIndex();
	auto		it = rewritten_query_fragment.find(key);

	if (it != rewritten_query_fragment.end())
		it->second.second += text;
	else
		rewritten_query_fragment.emplace(std::make_pair(key, std::make_pair(tok->getText(), tok->getText() + text)));
}

static void
post_process_column_constraint(TSqlParser::Column_constraintContext *ctx, PLtsql_stmt_execsql *stmt, TSqlParser::Ddl_statementContext *baseCtx)
{
	if (ctx->UNIQUE())
		rewritten_query_fragment.emplace(std::make_pair(ctx->UNIQUE()->getSymbol()->getStopIndex()+1 , std::make_pair("", " NULLS NOT DISTINCT")));
	if (ctx && ctx->clustered() && (ctx->clustered()->CLUSTERED() || ctx->clustered()->NONCLUSTERED()))
	{
		/* PRIMARY KEY CLUSTERED becomes PRIMARY KEY WITH (bbf_clustered = 1), in place */
		TerminalNode *kw = ctx->clustered()->CLUSTERED() ? ctx->clustered()->CLUSTERED() : ctx->clustered()->NONCLUSTERED();

		rewritten_query_fragment.emplace(std::make_pair(kw->getSymbol()->getStartIndex(),
			std::make_pair(kw->getText(), clustering_option(ctx->clustered()))));
	}
	if (ctx->with_index_options())
		removeCtxStringFromQuery(stmt->sqlstmt, ctx->with_index_options(), baseCtx);

	if (ctx && ctx->for_replication())
		removeCtxStringFromQuery(stmt->sqlstmt, ctx->for_replication(), baseCtx);

	/*
	 * WITH VALUES: the backend grammar does not know it.  ADD COLUMN ... DEFAULT
	 * x leaves the existing rows NULL on SQL Server unless WITH VALUES (or
	 * NOT NULL) is given, so the backend needs to be told.  Pass it as a check
	 * constraint of a reserved name, which ProcessUtility takes out again.
	 */
	if (ctx && ctx->VALUES())
	{
		if (ctx->WITH())
			rewritten_query_fragment.emplace(std::make_pair(ctx->WITH()->getSymbol()->getStartIndex(),
				std::make_pair(ctx->WITH()->getText(), "CONSTRAINT bbf_with_values CHECK (true)")));
		removeTokenStringFromQuery(stmt->sqlstmt, ctx->VALUES(), baseCtx);
	}
}

/*
 * Clauses of a columnstore index which have no meaning for the row storage
 * emulation: ORDER (...) and the filter predicate.
 */
template <class T>
static void
remove_columnstore_clauses(T ctx, PLtsql_stmt_execsql *stmt, TSqlParser::Ddl_statementContext *baseCtx)
{
	if (ctx->columnstore_order())
		removeCtxStringFromQuery(stmt->sqlstmt, ctx->columnstore_order(), baseCtx);
	if (ctx->WHERE())
	{
		removeTokenStringFromQuery(stmt->sqlstmt, ctx->WHERE(), baseCtx);
		removeCtxStringFromQuery(stmt->sqlstmt, ctx->search_condition(), baseCtx);
	}
}

static void
post_process_inline_index(TSqlParser::Inline_indexContext *ctx, PLtsql_stmt_execsql *stmt, TSqlParser::Ddl_statementContext *baseCtx)
{
	if (ctx->ON())
	{
		removeTokenStringFromQuery(stmt->sqlstmt, ctx->ON(), baseCtx);
		removeCtxStringFromQuery(stmt->sqlstmt, ctx->storage_partition_clause()[0], baseCtx);
	}

	if (ctx->FILESTREAM_ON())
	{
		removeTokenStringFromQuery(stmt->sqlstmt, ctx->FILESTREAM_ON(), baseCtx);
		size_t idx = ctx->ON() ? 1 : 0; // if ON() exists, the second storage_partition_clause belongs to filestream
		removeCtxStringFromQuery(stmt->sqlstmt, ctx->storage_partition_clause()[idx], baseCtx);
	}

	if (ctx->COLUMNSTORE())
	{
		/*
		 * Emulated columnstore index (the unsupported feature handler has
		 * already let it through).  Turn "INDEX name [CLUSTERED|NONCLUSTERED]
		 * COLUMNSTORE [(cols)]" into the table element the backend grammar
		 * understands: "CONSTRAINT name {CLUSTERED|NONCLUSTERED} COLUMNSTORE
		 * [(cols)]".  pl_handler creates the index after the table.
		 */
		bool		need_comma = true;
		auto		parent = static_cast<ParserRuleContext *>(ctx->parent);

		for (size_t i = 1; i < parent->children.size(); i++)
		{
			auto		prev = dynamic_cast<antlr4::tree::TerminalNode *>(parent->children[i - 1]);

			if (parent->children[i] == ctx && prev && prev->getSymbol()->getType() == TSqlParser::COMMA)
				need_comma = false;
		}
		rewritten_query_fragment.emplace(std::make_pair(ctx->INDEX()->getSymbol()->getStartIndex(),
			std::make_pair(ctx->INDEX()->getText(), need_comma ? ",CONSTRAINT" : "CONSTRAINT")));
		if (!ctx->clustered())
			rewritten_query_fragment.emplace(std::make_pair(ctx->COLUMNSTORE()->getSymbol()->getStartIndex(),
				std::make_pair(ctx->COLUMNSTORE()->getText(), "NONCLUSTERED COLUMNSTORE")));
		remove_columnstore_clauses(ctx, stmt, baseCtx);
	}
	else
	{
		if (ctx->clustered() && ctx->clustered()->CLUSTERED())
			removeTokenStringFromQuery(stmt->sqlstmt, ctx->clustered()->CLUSTERED(), baseCtx);
		if (ctx->clustered() && ctx->clustered()->NONCLUSTERED())
			removeTokenStringFromQuery(stmt->sqlstmt, ctx->clustered()->NONCLUSTERED(), baseCtx);
	}
	if (ctx->with_index_options())
		removeCtxStringFromQuery(stmt->sqlstmt, ctx->with_index_options(), baseCtx);
}

static void
post_process_special_column_option(TSqlParser::Special_column_optionContext *ctx, PLtsql_stmt_execsql *stmt, TSqlParser::Ddl_statementContext *baseCtx)
{
	if (ctx->for_replication())
		removeCtxStringFromQuery(stmt->sqlstmt, ctx->for_replication(), baseCtx);
	if (ctx->SPARSE())
		removeTokenStringFromQuery(stmt->sqlstmt, ctx->SPARSE(), baseCtx);
	if (ctx->FILESTREAM())
		removeTokenStringFromQuery(stmt->sqlstmt, ctx->FILESTREAM(), baseCtx);
	if (ctx->ROWGUIDCOL())
		removeTokenStringFromQuery(stmt->sqlstmt, ctx->ROWGUIDCOL(), baseCtx);
}

static void
post_process_column_definition(TSqlParser::Column_definitionContext *ctx, PLtsql_stmt_execsql *stmt, TSqlParser::Ddl_statementContext *baseCtx)
{
	/*
	 * T-SQL allows TIMESTAMP datatype without column name in create/alter table/type
	 * statement and internally assumes "timestamp" as column name. So here if
	 * we find TIMESTAMP token then we will prepend "timestamp" as a column name
	 * in the column definition.
	 */
	if (ctx->TIMESTAMP())
		rewritten_query_fragment.emplace(std::make_pair(ctx->TIMESTAMP()->getSymbol()->getStartIndex(), std::make_pair(::getFullText(ctx->TIMESTAMP()), "timestamp " + ::getFullText(ctx->TIMESTAMP()))));

 	/*
	* PG doesn't allow for TIME/DATETIME2/DATETIMEOFFSET to be declared with precision 7, but this is permitted in TSQL.
	* In order to get around this, remove the scale factor so that the typmod is set to -1 (default). Luckily,
	* in TSQL the default scale is also 7, so we can re-add the decimal digits to meet the scale factor on the return side.
	*/
	if (pg_strncasecmp(::getFullText(ctx->data_type()).c_str(), "TIME(7)", 7) == 0)
		rewritten_query_fragment.emplace(std::make_pair(ctx->data_type()->start->getStartIndex(), std::make_pair(::getFullText(ctx->data_type()), "TIME")));
	if (pg_strncasecmp(::getFullText(ctx->data_type()).c_str(), "DATETIME2(7)", 12) == 0)
		rewritten_query_fragment.emplace(std::make_pair(ctx->data_type()->start->getStartIndex(), std::make_pair(::getFullText(ctx->data_type()), "DATETIME2")));
	if (pg_strncasecmp(::getFullText(ctx->data_type()).c_str(), "DATETIMEOFFSET(7)", 17) == 0)
		rewritten_query_fragment.emplace(std::make_pair(ctx->data_type()->start->getStartIndex(), std::make_pair(::getFullText(ctx->data_type()), "DATETIMEOFFSET")));
	 
	if (ctx->inline_index())
		post_process_inline_index(ctx->inline_index(), stmt, baseCtx);

	for (auto cctx : ctx->column_constraint())
		post_process_column_constraint(cctx, stmt, baseCtx);

	for (auto sctx : ctx->special_column_option())
		post_process_special_column_option(sctx, stmt, baseCtx);

	if (ctx->for_replication())
		removeCtxStringFromQuery(stmt->sqlstmt, ctx->for_replication(), baseCtx);

	if (ctx->ROWGUIDCOL())
		removeTokenStringFromQuery(stmt->sqlstmt, ctx->ROWGUIDCOL(), baseCtx);
}

static void
post_process_table_constraint(TSqlParser::Table_constraintContext *ctx, PLtsql_stmt_execsql *stmt, TSqlParser::Ddl_statementContext *baseCtx)
{
	if (ctx->UNIQUE())
		rewritten_query_fragment.emplace(std::make_pair(ctx->UNIQUE()->getSymbol()->getStopIndex()+1 , std::make_pair("", " NULLS NOT DISTINCT")));
	if (ctx->clustered() && (ctx->clustered()->CLUSTERED() || ctx->clustered()->NONCLUSTERED()))
	{
		/* the backend wants the storage parameters after the column list */
		if (ctx->clustered()->CLUSTERED())
			removeTokenStringFromQuery(stmt->sqlstmt, ctx->clustered()->CLUSTERED(), baseCtx);
		if (ctx->clustered()->NONCLUSTERED())
			removeTokenStringFromQuery(stmt->sqlstmt, ctx->clustered()->NONCLUSTERED(), baseCtx);
		if (!ctx->RR_BRACKET().empty())
			append_after_token(ctx->RR_BRACKET(0)->getSymbol(), " " + clustering_option(ctx->clustered()));
	}
	if (ctx->with_index_options())
		removeCtxStringFromQuery(stmt->sqlstmt, ctx->with_index_options(), baseCtx);

	for (auto frctx : ctx->for_replication())
		removeCtxStringFromQuery(stmt->sqlstmt, frctx, baseCtx);

	if (ctx->ON())
	{
		Assert(ctx->storage_partition_clause());
		removeTokenStringFromQuery(stmt->sqlstmt, ctx->ON(), baseCtx);
		removeCtxStringFromQuery(stmt->sqlstmt, ctx->storage_partition_clause(), baseCtx);
	}
}

static bool
post_process_create_table(TSqlParser::Create_tableContext *ctx, PLtsql_stmt_execsql *stmt, TSqlParser::Ddl_statementContext *baseCtx)
{
	/*
	 * visit subclauses and remove unsupported options by backend (assuming corresponding error is already thrown for bbf unsupported error.
	 * we need to handle following keyword options in CREATE-TABLE
	 *  1. filegroup, partitioning scheme, filestream (ON/TEXTIMAGE_ON/FILESTREAM_ON clause)
	 *  2. CLUSTERED/NONCLUSTERED index
	 */

	if (ctx->column_def_table_constraints())
	{
		for (auto cdtctx : ctx->column_def_table_constraints()->column_def_table_constraint())
		{
			if (cdtctx->column_definition())
				post_process_column_definition(cdtctx->column_definition(), stmt, baseCtx);

			if (cdtctx->table_constraint())
				post_process_table_constraint(cdtctx->table_constraint(), stmt, baseCtx);
		}
	}

	// remove storage_partition from query string
	for (auto cctx : ctx->create_table_options())
	{
		if (cctx->ON())
		{
			Assert(cctx->storage_partition_clause());
			/* remove storage_partition_clause only if it's not partitioning clause */
			if (cctx->storage_partition_clause()->id().size() != 2)
			{
				removeTokenStringFromQuery(stmt->sqlstmt, cctx->ON(), baseCtx);
				removeCtxStringFromQuery(stmt->sqlstmt, cctx->storage_partition_clause(), baseCtx);
			}
		}
		else if (cctx->TEXTIMAGE_ON())
		{
			Assert(cctx->storage_partition_clause());
			removeTokenStringFromQuery(stmt->sqlstmt, cctx->TEXTIMAGE_ON(), baseCtx);
			removeCtxStringFromQuery(stmt->sqlstmt, cctx->storage_partition_clause(), baseCtx);
		}
		else if (cctx->FILESTREAM_ON())
		{
			Assert(cctx->storage_partition_clause());
			removeTokenStringFromQuery(stmt->sqlstmt, cctx->FILESTREAM_ON(), baseCtx);
			removeCtxStringFromQuery(stmt->sqlstmt, cctx->storage_partition_clause(), baseCtx);
		}
	}

	// visit options in column definition
	for (auto cdctx : ctx->column_definition())
		post_process_column_definition(cdctx, stmt, baseCtx);

	// viist options in index specification
	for (auto ictx : ctx->inline_index())
	{
		post_process_inline_index(ictx, stmt, baseCtx);
	}

	for (auto ictx : ctx->table_constraint())
	{
		post_process_table_constraint(ictx, stmt, baseCtx);
	}
	return false;
}

static bool
post_process_alter_table(TSqlParser::Alter_tableContext *ctx, PLtsql_stmt_execsql *stmt, TSqlParser::Ddl_statementContext *baseCtx)
{
	if (ctx->column_def_table_constraints())
	{
		for (auto cdtctx : ctx->column_def_table_constraints()->column_def_table_constraint())
		{
			if (cdtctx->column_definition())
				post_process_column_definition(cdtctx->column_definition(), stmt, baseCtx);

			if (cdtctx->table_constraint())
				post_process_table_constraint(cdtctx->table_constraint(), stmt, baseCtx);
		}
	}

	// visit options in column definition
	if (ctx->column_definition())
		post_process_column_definition(ctx->column_definition(), stmt, baseCtx);

	if (ctx->special_column_option())
		post_process_special_column_option(ctx->special_column_option(), stmt, baseCtx);

	if (ctx->FILESTREAM_ON())
	{
		return true; // not an effective stmt. make this stmt NOP
	}

	/*
	 * DROP name (without COLUMN or CONSTRAINT) drops a constraint in T-SQL,
	 * and Babelfish has always let it drop a column as well: PostgreSQL would
	 * read the name as a column only. The statement becomes DROP CONSTRAINT
	 * name CASCADE. T-SQL has no CASCADE, so that marks the form for
	 * bbf_map_default_constraint_drops, which looks at the table: a constraint
	 * of that name is dropped, else a column of that name.
	 */
	if (ctx->DROP() && !ctx->alter_table_drop().empty())
	{
		bool		first = true;

		for (auto dctx : ctx->alter_table_drop())
		{
			if (dctx->alter_table_drop_constraint_id())
			{
				auto idctx = dctx->alter_table_drop_constraint_id();

				merge_prepend_at(dctx->getStart()->getStartIndex(), first ? "CONSTRAINT " : "DROP CONSTRAINT ");
				merge_insert_at(idctx->id()->getStop()->getStopIndex() + 1, " CASCADE", dctx);
			}
			first = false;
		}
	}

	if (ctx->ADD())
	{
		/*
		 * ADD c1 int, c2 int, CONSTRAINT k ... is one ADD for all the items in
		 * T-SQL. PostgreSQL wants one ADD for each.
		 */
		if (ctx->column_def_table_constraints())
		{
			bool		first = true;

			for (auto cdtctx : ctx->column_def_table_constraints()->column_def_table_constraint())
			{
				if (!first && (cdtctx->column_definition() || cdtctx->table_constraint()))
					merge_prepend_at(cdtctx->getStart()->getStartIndex(), "ADD ");
				first = false;
			}
		}

		if (ctx->WITH())
		{
			Assert(ctx->CHECK().size() == 1 || ctx->NOCHECK().size() == 1);
			removeTokenStringFromQuery(stmt->sqlstmt, ctx->WITH(), baseCtx);
			for (auto node : ctx->CHECK())
				removeTokenStringFromQuery(stmt->sqlstmt, node, baseCtx);
			for (auto node : ctx->NOCHECK())
				removeTokenStringFromQuery(stmt->sqlstmt, node, baseCtx);

			/*
			 * WITH NOCHECK ADD leaves the rows that exist alone but enforces
			 * the constraint from now on (the constraint is "not trusted").
			 * That is what NOT VALID does for CHECK and FOREIGN KEY
			 * constraints; the other kinds (PRIMARY KEY, UNIQUE, DEFAULT)
			 * have no such state in SQL Server either and are added as usual.
			 */
			if (ctx->NOCHECK().size() == 1 && ctx->column_def_table_constraints())
			{
				for (auto cdtctx : ctx->column_def_table_constraints()->column_def_table_constraint())
				{
					auto tc = cdtctx->table_constraint();

					if (tc && (tc->CHECK() || tc->FOREIGN()))
						merge_insert_at(tc->getStop()->getStopIndex() + 1, " NOT VALID", ctx);
				}
			}
		}
	}

	if (ctx->CONSTRAINT())
	{
		/* the verb is the last CHECK or NOCHECK token: WITH CHECK CHECK CONSTRAINT has two */
		antlr4::Token *verb = nullptr;
		bool		is_nocheck = false;

		for (auto n : ctx->CHECK())
			if (!verb || n->getSymbol()->getStartIndex() > verb->getStartIndex())
				verb = n->getSymbol(), is_nocheck = false;
		for (auto n : ctx->NOCHECK())
			if (!verb || n->getSymbol()->getStartIndex() > verb->getStartIndex())
				verb = n->getSymbol(), is_nocheck = true;

		/*
		 * NOCHECK CONSTRAINT would have to switch enforcement off, which has
		 * no equivalent; the escape hatch decides (see the unsupported
		 * feature handler), and with "ignore" it is a no-op.
		 */
		if (is_nocheck)
			return true;

		/*
		 * CHECK CONSTRAINT without WITH CHECK switches enforcement back on
		 * without looking at existing rows. Enforcement is never off here, so
		 * it is a no-op (a constraint added NOT VALID stays not trusted, as
		 * on SQL Server). WITH CHECK CHECK CONSTRAINT also validates the rows.
		 */
		if (!ctx->WITH())
			return true;

		if (ctx->ALL())
			throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED,
										  "ALTER TABLE WITH CHECK CHECK CONSTRAINT ALL is not currently supported in Babelfish. Name the constraints instead.",
										  getLineAndPos(ctx->ALL()));

		std::string repl;

		for (auto cid : ctx->id())
			repl += std::string(repl.empty() ? "" : ", ") + "VALIDATE CONSTRAINT " + ::getFullText(cid);

		size_t		start = ctx->WITH()->getSymbol()->getStartIndex();
		size_t		stop = ctx->id().back()->getStop()->getStopIndex();

		merge_replace(start, stop, ctx->WITH()->getSymbol(), repl);
		return false;
	}

	return false;
}

std::tuple<std::string, std::string, std::string> 
getDatabaseSchemaAndTableName(TSqlParser::Table_nameContext* tctx)
{
	std::string table_name = "";
	std::string schema_name = "";
	std::string db_name = "";

	if (tctx->database)
		db_name = stripQuoteFromId(tctx->database);
	if (tctx->schema)
		schema_name = stripQuoteFromId(tctx->schema);
	if (tctx->table)
		table_name = stripQuoteFromId(tctx->table);

	return std::make_tuple(downcase_truncate_identifier(db_name.c_str(), db_name.length(), true),
	                        downcase_truncate_identifier(schema_name.c_str(), schema_name.length(), true),
	                        downcase_truncate_identifier(table_name.c_str(), table_name.length(), true));
}

PLtsql_stmt *
makeCreatePartitionFunction(TSqlParser::Create_partition_functionContext *ctx)
{
	PLtsql_stmt_partition_function *stmt = (PLtsql_stmt_partition_function *) palloc(sizeof(PLtsql_stmt_partition_function));
	std::string typeStr = ::getFullText(ctx->data_type());
	PLtsql_type *type = parse_datatype(typeStr.c_str(), 0);
	
	if (ctx->collation())
		stmt->collation = pstrdup(getFullText(ctx->collation()->id()).c_str());
	else
		stmt->collation = NULL;
	stmt->function_name = pstrdup(stripQuoteFromId(ctx->id()).c_str());
	stmt->datatype = type;
	stmt->lineno = getLineNo(ctx);
	stmt->cmd_type = PLTSQL_STMT_PARTITION_FUNCTION;
	stmt->is_create = true;
	/* TODO: Support LEFT boundary option with partition function */
	stmt->is_right = true; 

	List *arg_list = NIL;
	if (ctx->expression_list())
	{
		for (auto expr : ctx->expression_list()->exp)
		{
			arg_list = lappend(arg_list, makeTsqlExpr(expr, true));
		}
		
	}
	stmt->args = arg_list;

	attachPLtsql_fragment(ctx, (PLtsql_stmt *) stmt);
return (PLtsql_stmt *) stmt;
}

PLtsql_stmt *
makeDropPartitionFunction(TSqlParser::Drop_partition_functionContext *ctx)
{
	PLtsql_stmt_partition_function *stmt = (PLtsql_stmt_partition_function *) palloc(sizeof(PLtsql_stmt_partition_function));
	stmt->function_name = pstrdup(stripQuoteFromId(ctx->id()).c_str());
	stmt->lineno = getLineNo(ctx);
	stmt->cmd_type = PLTSQL_STMT_PARTITION_FUNCTION;
	stmt->is_create = false;

	attachPLtsql_fragment(ctx, (PLtsql_stmt *) stmt);
	return (PLtsql_stmt *) stmt;
}

PLtsql_stmt *
makeCreatePartitionScheme(TSqlParser::Create_partition_schemeContext *ctx)
{
	PLtsql_stmt_partition_scheme *stmt = (PLtsql_stmt_partition_scheme *) palloc(sizeof(PLtsql_stmt_partition_scheme));
	stmt->scheme_name = pstrdup(stripQuoteFromId(ctx->id()[0]).c_str());
	stmt->function_name = pstrdup(stripQuoteFromId(ctx->id()[1]).c_str());
	stmt->is_create = true;
	stmt->lineno = getLineNo(ctx);
	stmt->cmd_type = PLTSQL_STMT_PARTITION_SCHEME;

	if (ctx->ALL())
		stmt->filegroups = -1;
	else
		stmt->filegroups = ctx->filegroup_type().size();

	attachPLtsql_fragment(ctx, (PLtsql_stmt *) stmt);
	return (PLtsql_stmt *) stmt;
}

PLtsql_stmt *
makeDropPartitionScheme(TSqlParser::Drop_partition_schemeContext *ctx)
{
	PLtsql_stmt_partition_scheme *stmt = (PLtsql_stmt_partition_scheme *) palloc(sizeof(PLtsql_stmt_partition_scheme));
	stmt->is_create = false;
	stmt->scheme_name = pstrdup(stripQuoteFromId(ctx->id()).c_str());
	stmt->lineno = getLineNo(ctx);
	stmt->cmd_type = PLTSQL_STMT_PARTITION_SCHEME;

	attachPLtsql_fragment(ctx, (PLtsql_stmt *) stmt);
	return (PLtsql_stmt *) stmt;
}

PLtsql_stmt *
makeCreateFulltextIndexStmt(TSqlParser::Create_fulltext_indexContext *ctx)
{
	PLtsql_stmt_fulltextindex *stmt = (PLtsql_stmt_fulltextindex *) palloc0(sizeof(PLtsql_stmt_fulltextindex));
	stmt->cmd_type = PLTSQL_STMT_FULLTEXTINDEX;
	stmt->lineno = getLineNo(ctx);
	stmt->is_create = true;

	if (ctx->table_name())
	{
		auto table_info = getDatabaseSchemaAndTableName(ctx->table_name());
		stmt->db_name = pstrdup(get<0>(table_info).c_str());
		stmt->schema_name = pstrdup(get<1>(table_info).c_str());
		stmt->table_name = pstrdup(get<2>(table_info).c_str());
	}
	List *column_name_list = NIL;
	if (ctx->fulltext_index_column().size() > 0)
	{
		for (auto column : ctx->fulltext_index_column())
		{
			if (column->TYPE() && column->COLUMN())
				throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "'TYPE COLUMN' option is not currently supported in Babelfish", getLineAndPos(column->TYPE()));
			else if (column->LANGUAGE())
				throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "'LANGUAGE' option is not currently supported in Babelfish", getLineAndPos(column->LANGUAGE()));
			else if (column->STATISTICAL_SEMANTICS())
				throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "'STATISTICAL_SEMANTICS' option is not currently supported in Babelfish", getLineAndPos(column->STATISTICAL_SEMANTICS()));
			else
			{
				std::string column_name_str = ::getFullText(column->full_column_name());
				char *column_name = pstrdup(downcase_truncate_identifier(column_name_str.c_str(), column_name_str.length(), true));
				column_name_list = lappend(column_name_list, column_name);
			}
		}
		stmt->column_name = column_name_list;
	}
	if (ctx->catalog_filegroup_option())
		throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "'CATALOG FILEGROUP OPTION' is not currently supported in Babelfish", getLineAndPos(ctx));
	if (ctx->fulltext_with_option().size() > 0)
		throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "'WITH OPTION' is not currently supported in Babelfish", getLineAndPos(ctx));
	if (ctx->id())
	{
		std::string index_name = ::getFullText(ctx->id());
		stmt->index_name = pstrdup(downcase_truncate_identifier(index_name.c_str(), index_name.length(), true));
	}
	attachPLtsql_fragment(ctx, (PLtsql_stmt *) stmt);
	return (PLtsql_stmt *) stmt;
}

PLtsql_stmt *
makeDropFulltextIndexStmt(TSqlParser::Drop_fulltext_indexContext *ctx)
{
	PLtsql_stmt_fulltextindex *stmt = (PLtsql_stmt_fulltextindex *) palloc0(sizeof(PLtsql_stmt_fulltextindex));
	stmt->cmd_type = PLTSQL_STMT_FULLTEXTINDEX;
	stmt->lineno = getLineNo(ctx);
	stmt->is_create = false;

	if (ctx->table_name())
	{
		auto table_info = getDatabaseSchemaAndTableName(ctx->table_name());
		stmt->db_name = pstrdup(get<0>(table_info).c_str());
		stmt->schema_name = pstrdup(get<1>(table_info).c_str());
		stmt->table_name = pstrdup(get<2>(table_info).c_str());
	}
	attachPLtsql_fragment(ctx, (PLtsql_stmt *) stmt);
	return (PLtsql_stmt *) stmt;
}

PLtsql_stmt *
makeAlterIndexStmt(TSqlParser::Alter_indexContext *ctx)
{
	PLtsql_stmt_alterindex *stmt = (PLtsql_stmt_alterindex *) palloc0(sizeof(PLtsql_stmt_alterindex));
	auto		table_info = getDatabaseSchemaAndTableName(ctx->table_name());
	std::string table_name = std::get<2>(table_info);

	stmt->cmd_type = PLTSQL_STMT_ALTERINDEX;
	stmt->lineno = getLineNo(ctx);
	stmt->db_name = pstrdup(std::get<0>(table_info).c_str());
	stmt->schema_name = pstrdup(std::get<1>(table_info).c_str());
	stmt->table_name = pstrdup(downcase_truncate_identifier(table_name.c_str(), table_name.length(), true));
	if (ctx->id())
	{
		std::string index_name = stripQuoteFromId(ctx->id());

		stmt->index_name = pstrdup(downcase_truncate_identifier(index_name.c_str(), index_name.length(), true));
	}
	attachPLtsql_fragment(ctx, (PLtsql_stmt *) stmt);
	return (PLtsql_stmt *) stmt;
}

static bool
post_process_create_index(TSqlParser::Create_indexContext *ctx, PLtsql_stmt_execsql *stmt, TSqlParser::Ddl_statementContext *baseCtx)
{
	if (ctx->COLUMNSTORE())
	{
		/*
		 * Keep [CLUSTERED|NONCLUSTERED] COLUMNSTORE for the backend grammar,
		 * and drop everything it does not need.  DROP_EXISTING=ON is the only
		 * option with an effect.
		 */
		bool		drop_existing = false;

		remove_columnstore_clauses(ctx, stmt, baseCtx);
		if (ctx->ON().size() > 1)	/* ON filegroup | partition_scheme(column) */
		{
			removeTokenStringFromQuery(stmt->sqlstmt, ctx->ON(1), baseCtx);
			removeCtxStringFromQuery(stmt->sqlstmt, ctx->storage_partition_clause(), baseCtx);
		}
		if (ctx->with_index_options())
		{
			if (ctx->with_index_options()->index_option_list())
			{
				for (auto option : ctx->with_index_options()->index_option_list()->index_option())
				{
					if (!option->id().empty() && option->on_off() && option->on_off()->ON() &&
						pg_strcasecmp(::getFullText(option->id()[0]).c_str(), "drop_existing") == 0)
						drop_existing = true;
				}
			}
			removeCtxStringFromQuery(stmt->sqlstmt, ctx->with_index_options(), baseCtx);
		}
		if (drop_existing)
		{
			/* goes right after the column list, or the table name if none */
			size_t		pos = ctx->RR_BRACKET().empty() ?
				ctx->table_name()->getStop()->getStopIndex() :
				ctx->RR_BRACKET(0)->getSymbol()->getStopIndex();

			rewritten_query_fragment.emplace(std::make_pair(pos + 1,
				std::make_pair("", " WITH (bbf_columnstore_drop_existing = 1)")));
		}
		return false;
	}

	if (ctx->clustered() && ctx->clustered()->CLUSTERED())
		removeTokenStringFromQuery(stmt->sqlstmt, ctx->clustered()->CLUSTERED(), baseCtx);
	if (ctx->clustered() && ctx->clustered()->NONCLUSTERED())
		removeTokenStringFromQuery(stmt->sqlstmt, ctx->clustered()->NONCLUSTERED(), baseCtx);
	if (ctx->clustered() && !ctx->vector_index_method() && !ctx->RR_BRACKET().empty() &&
		(ctx->clustered()->CLUSTERED() || ctx->clustered()->NONCLUSTERED()))
	{
		/* the backend grammar wants the storage parameters after the WHERE of a filtered index */
		antlr4::Token *last = ctx->where ? ctx->where->getStop() : ctx->RR_BRACKET().back()->getSymbol();

		append_after_token(last, " " + clustering_option(ctx->clustered()));
	}
	if (ctx->with_index_options() && !ctx->vector_index_method()) /* Vector indexes can have With clause. */
	{
		bool		drop_existing = false;

		if (ctx->with_index_options()->index_option_list())
		{
			for (auto option : ctx->with_index_options()->index_option_list()->index_option())
			{
				if (!option->id().empty() && option->on_off() && option->on_off()->ON() &&
					pg_strcasecmp(::getFullText(option->id()[0]).c_str(), "drop_existing") == 0)
					drop_existing = true;
			}
		}
		removeCtxStringFromQuery(stmt->sqlstmt, ctx->with_index_options(), baseCtx);

		/*
		 * DROP_EXISTING = ON replaces the index of that name. The backend
		 * does the dropping, in the same statement as the creation.
		 */
		if (drop_existing && !ctx->RR_BRACKET().empty())
		{
			/* the options go after the WHERE of a filtered index, see tsql_IndexStmt */
			antlr4::Token *last = ctx->where ? ctx->where->getStop() : ctx->RR_BRACKET().back()->getSymbol();

			/* one list of options: the clustering option, which append_after_token put there, is part of it */
			std::string	option = clustering_option(ctx->clustered());
			auto		have = rewritten_query_fragment.find(last->getStartIndex());
			size_t		at = option.empty() || have == rewritten_query_fragment.end() ? std::string::npos : have->second.second.rfind(option);

			if (at != std::string::npos)
				have->second.second.insert(at + option.size() - 1, ", bbf_columnstore_drop_existing = 1");
			else
				merge_prepend_at(last->getStopIndex() + 1, " WITH (bbf_columnstore_drop_existing = 1)");
		}
	}

	return false;
}

static antlr4::tree::TerminalNode *
getCreateDatabaseOptionTobeRemoved(TSqlParser::Create_database_optionContext* o)
{
	// remove token needs to be removed
	if (o->FILESTREAM())
		return o->FILESTREAM();
	if (o->DEFAULT_LANGUAGE())
		return o->DEFAULT_LANGUAGE();
	if (o->DEFAULT_FULLTEXT_LANGUAGE())
		return o->DEFAULT_FULLTEXT_LANGUAGE();
	if (o->DB_CHAINING())
		return o->DB_CHAINING();
	if (o->TRUSTWORTHY())
		return o->TRUSTWORTHY();
	if (o->CATALOG_COLLATION())
		return o->CATALOG_COLLATION();
	if (o->PERSISTENT_LOG_BUFFER())
		return o->PERSISTENT_LOG_BUFFER();
	return nullptr;
}

static bool
post_process_create_database(TSqlParser::Create_databaseContext *ctx, PLtsql_stmt_execsql *stmt, TSqlParser::Ddl_statementContext *baseCtx)
{
	if (ctx->CONTAINMENT())
	{
		removeTokenStringFromQuery(stmt->sqlstmt, ctx->CONTAINMENT(), baseCtx);
		removeTokenStringFromQuery(stmt->sqlstmt, ctx->EQUAL(), baseCtx);
		if (ctx->NONE())
			removeTokenStringFromQuery(stmt->sqlstmt, ctx->NONE(), baseCtx);
		if (ctx->PARTIAL())
			removeTokenStringFromQuery(stmt->sqlstmt, ctx->PARTIAL(), baseCtx);
	}

	size_t num_commas_in_on_clause = ctx->COMMA().size();

	if (ctx->WITH())
	{
		/* COMMA is shared between ON-clause and WITH-clause. calculate the number of COMMA so that it can be removed properly */
		num_commas_in_on_clause -= (ctx->create_database_option().size() - 1);

		auto options = ctx->create_database_option();
		auto commas = ctx->COMMA();
		std::vector<antlr4::tree::TerminalNode *> commas_in_with_clause;
		commas_in_with_clause.insert(commas_in_with_clause.begin(), commas.begin() + num_commas_in_on_clause, commas.end());

		GetTokenFunc<TSqlParser::Create_database_optionContext*> getToken = getCreateDatabaseOptionTobeRemoved;
		bool all_removed = removeTokenFromOptionList(stmt->sqlstmt, options, commas_in_with_clause, ctx, getToken);
		if (all_removed)
			removeTokenStringFromQuery(stmt->sqlstmt, ctx->WITH(), ctx);
	}

	if (!ctx->ON().empty())
	{
		auto specs = ctx->database_file_spec();
		for (auto sctx : specs)
			removeCtxStringFromQuery(stmt->sqlstmt, sctx, ctx);

		for (size_t i=0; i<num_commas_in_on_clause; ++i)
			removeTokenStringFromQuery(stmt->sqlstmt, ctx->COMMA()[i], ctx);

		for (size_t i=0; i<ctx->ON().size(); ++i)
			removeTokenStringFromQuery(stmt->sqlstmt, ctx->ON()[i], ctx);

		if (ctx->PRIMARY())
			removeTokenStringFromQuery(stmt->sqlstmt, ctx->PRIMARY(), ctx);
		if (ctx->LOG())
			removeTokenStringFromQuery(stmt->sqlstmt, ctx->LOG(), ctx);
	}

	return false;
}

static bool
post_process_create_type(TSqlParser::Create_typeContext *ctx, PLtsql_stmt_execsql *stmt, TSqlParser::Ddl_statementContext *baseCtx)
{
	if (ctx->column_def_table_constraints())
	{
		for (auto cdtctx : ctx->column_def_table_constraints()->column_def_table_constraint())
		{
			if (cdtctx->column_definition())
				post_process_column_definition(cdtctx->column_definition(), stmt, baseCtx);

			if (cdtctx->table_constraint())
				post_process_table_constraint(cdtctx->table_constraint(), stmt, baseCtx);
		}
	}

	return false;
}

static void
post_process_declare_table_statement(PLtsql_stmt_decl_table *stmt, TSqlParser::Table_type_definitionContext *ctx)
{
	if (ctx->column_def_table_constraints())
	{
		for (auto cdtctx : ctx->column_def_table_constraints()->column_def_table_constraint())
		{
			/*
			 * T-SQL allows TIMESTAMP datatype without column name in declare table type
			 * statement and internally assumes "timestamp" as column name. So here if
			 * we find TIMESTAMP token then we will prepend "timestamp" as a column name
			 * in the column definition.
			 */
			if (cdtctx->column_definition() && cdtctx->column_definition()->TIMESTAMP())
			{
				auto tctx = cdtctx->column_definition()->TIMESTAMP();
				std::string rewritten_text = "timestamp " + ::getFullText(tctx);
				rewritten_query_fragment.emplace(std::make_pair(tctx->getSymbol()->getStartIndex(), std::make_pair(::getFullText(tctx), rewritten_text)));
			}

			if (cdtctx->table_constraint() && cdtctx->table_constraint()->UNIQUE())
				rewritten_query_fragment.emplace(std::make_pair(cdtctx->table_constraint()->UNIQUE()->getSymbol()->getStopIndex()+1 , std::make_pair("", " NULLS NOT DISTINCT")));

			if (cdtctx->column_definition() && !cdtctx->column_definition()->column_constraint().empty())
			{
				for (auto actx: cdtctx->column_definition()->column_constraint())
				{
					if (actx->UNIQUE())
						rewritten_query_fragment.emplace(std::make_pair(actx->UNIQUE()->getSymbol()->getStopIndex()+1 , std::make_pair("", " NULLS NOT DISTINCT")));
				}
			}

		}

		/*
		 * Need to run the mutator to perform rewriting not only when items were added above,
		 * but also if rewrite items were added earlier - for example, in exitColumn_def_table_constraints()
		 * in case a table constraint was specified without a separator comma.
		 */
		if (rewritten_query_fragment.size() > 0)
		{
			PLtsql_expr *expr = makeTsqlExpr(ctx, false);
			PLtsql_expr_query_mutator mutator(expr, ctx);
			add_rewritten_query_fragment_to_mutator(&mutator);
			mutator.run();
			char *rewritten_query = expr->query;
			
			// Save the rewritten column definition list
			stmt->coldef = pstrdup(&rewritten_query[5]);
		}
	}
}

static void
post_process_declare_cursor_statement(PLtsql_stmt_decl_cursor *stmt, TSqlParser::Declare_cursorContext *ctx, tsqlBuilder &builder)
{
	if (stmt->cursor_explicit_expr)
	{
		PLtsql_expr *expr = stmt->cursor_explicit_expr;

		auto sctx = ctx->select_statement_standalone();
		Assert(sctx);

		PLtsql_expr_query_mutator mutator(expr, sctx);
		process_select_statement_standalone(sctx, &mutator, builder);
		add_rewritten_query_fragment_to_mutator(&mutator);
		mutator.run();
	}
}

static PLtsql_var *
lookup_cursor_variable(const char *varname)
{
	const char *varnameLookup = downcase_truncate_identifier(varname, strlen(varname), true);
	PLtsql_nsitem *nse = pltsql_ns_lookup(pltsql_ns_top(), false, varnameLookup, nullptr, nullptr, nullptr);
	if (!nse)
		throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, format_errmsg("\"%s\" is not a known variable", varname), 0, 0);

	PLtsql_datum* datum = pltsql_Datums[nse->itemno];
	if (datum->dtype != PLTSQL_DTYPE_VAR)
		throw PGErrorWrapperException(ERROR, ERRCODE_DATATYPE_MISMATCH, "cursor variable must be a simple variable", 0, 0);

	PLtsql_var *var = (PLtsql_var *) datum;
	if (!is_cursor_datatype(var->datatype->typoid))
		throw PGErrorWrapperException(ERROR, ERRCODE_DATATYPE_MISMATCH, format_errmsg("variable \"%s\" must be of type cursor or refcursor", var->refname), 0, 0);

	return var;
}

/*
 * The variable for the name of a cursor in this procedure.  The cursor can be
 * one that is declared elsewhere, so there does not have to be a DECLARE: the
 * executor looks for the cursor.  The variable is for a LOCAL one.
 */
static PLtsql_var *
lookup_cursor_by_name(const std::string &name, int lineno)
{
	PLtsql_nsitem *nse = pltsql_ns_lookup(pltsql_ns_top(), false, name.c_str(), nullptr, nullptr, nullptr);

	if (nse && nse->itemtype == PLTSQL_NSTYPE_VAR)
	{
		PLtsql_var *var = (PLtsql_var *) pltsql_Datums[nse->itemno];
		if (var->dtype == PLTSQL_DTYPE_VAR && is_cursor_datatype(var->datatype->typoid))
			return var;
	}

	PLtsql_var *curvar = build_cursor_variable(name.c_str(), lineno);
	curvar->isconst = true;
	curvar->cursor_explicit_argrow = -1;
	return curvar;
}

static PLtsql_var *
lookup_cursor(TSqlParser::Cursor_nameContext *ctx, int lineno, bool declare)
{
	if (ctx->id())
		return lookup_cursor_by_name(stripQuoteFromId(ctx->id()), lineno);

	std::string name = ::getFullText(ctx);
	if (declare && !pltsql_ns_lookup(pltsql_ns_top(), false, name.c_str(), nullptr, nullptr, nullptr))
		return build_cursor_variable(name.c_str(), lineno);
	return lookup_cursor_variable(name.c_str());
}

static PLtsql_var *
build_cursor_variable(const char *curname, int lineno)
{
	PLtsql_var *curvar = (PLtsql_var *) pltsql_build_variable(pstrdup(curname), lineno,
		pltsql_build_datatype(REFCURSOROID, -1, InvalidOid, NULL), true);

	StringInfoData ds;
	initStringInfo(&ds);
	char		*cp1;
	PLtsql_expr *curname_def = (PLtsql_expr *) palloc0(sizeof(PLtsql_expr));
	appendStringInfo(&ds, "SELECT ");
	cp1 = curvar->refname;
	/*
	 * Don't trust standard_conforming_strings here;
	 * it might change before we use the string.
	 */
	if (strchr(cp1, '\\') != NULL)
		appendStringInfo(&ds, "%c", ESCAPE_STRING_SYNTAX);
	appendStringInfo(&ds, "%c", '\'');
	while (*cp1)
	{
		if (SQL_STR_DOUBLE(*cp1, true))
			appendStringInfo(&ds, "%c", *cp1);
		appendStringInfo(&ds, "%c", *cp1++);
	}
	appendStringInfo(&ds, "'::pg_catalog.refcursor");
	curname_def->query = pstrdup(ds.data);

	curvar->default_val = curname_def;

	return curvar;
}

static int
read_extended_cursor_option(TSqlParser::Declare_cursor_optionsContext *ctx, int option)
{
	if (ctx->GLOBAL())
		option |= TSQL_CURSOR_OPT_GLOBAL;
	if (ctx->LOCAL())
		option |= TSQL_CURSOR_OPT_LOCAL;
	/* in a function there are only LOCAL cursors */
	if ((option & TSQL_CURSOR_OPT_GLOBAL) != 0 &&
		((option & TSQL_CURSOR_OPT_LOCAL) != 0 || is_compiling_create_function()))
		throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, "Conflicting cursor options LOCAL and GLOBAL.", getLineAndPos(ctx));

	if (ctx->FORWARD_ONLY())
	{
		if ((option & TSQL_CURSOR_OPT_SCROLL) != 0)
			throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, "cannot specify both FORWARD_ONLY and SCROLL", getLineAndPos(ctx->FORWARD_ONLY()));
		option |= (CURSOR_OPT_NO_SCROLL | TSQL_CURSOR_OPT_FORWARD_ONLY);
	}
	if (ctx->SCROLL())
	{
		if ((option & TSQL_CURSOR_OPT_FORWARD_ONLY) != 0)
			throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, "cannot specify both FORWARD_ONLY and SCROLL", getLineAndPos(ctx->SCROLL()));
		option |= (CURSOR_OPT_SCROLL | TSQL_CURSOR_OPT_SCROLL);
	}

	if (ctx->STATIC())
		option |= TSQL_CURSOR_OPT_STATIC;
	if (ctx->KEYSET())
		throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "KEYSET CURSOR is not supported", getLineAndPos(ctx->KEYSET()));
	if (ctx->DYNAMIC())
		throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "DYNAMIC CURSOR is not supported", getLineAndPos(ctx->DYNAMIC()));
	if (ctx->FAST_FORWARD())
	{
		if ((option & TSQL_CURSOR_OPT_SCROLL) != 0)
			throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, "cannot specify both FAST_FORWARD and SCROLL", getLineAndPos(ctx->FAST_FORWARD()));

		/* FAST_FORWARD specifies FORWARD_ONLY and READ_ONLY) */
		option |= (CURSOR_OPT_NO_SCROLL | TSQL_CURSOR_OPT_FORWARD_ONLY | TSQL_CURSOR_OPT_READ_ONLY);
	}

	if (ctx->READ_ONLY())
	{
		/*
		 * TODO:
		 * All the PG cursor is updatable. As READ_ONLY is one of commonly used options,
		 * let babelfish allow and ignore it. We may need to throw an error if the update/delete
		 * statement is running with 'where current of' clause.
		 */
		option |= TSQL_CURSOR_OPT_READ_ONLY;
	}
	if (ctx->SCROLL_LOCKS())
		throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "SCROLL LOCKS is not supported", getLineAndPos(ctx->SCROLL_LOCKS()));
	if (ctx->OPTIMISTIC())
		throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "OPTIMISTIC is not supported", getLineAndPos(ctx->OPTIMISTIC()));

	return option;
}

/*
 * For an EXEC that is, or may turn out to be, a call of sp_executesql: the
 * statement making that call, else nullptr.  name_dno is set to the variable
 * holding the procedure name in EXEC @name, else -1.
 */
static PLtsql_stmt *
makeSpExecutesqlAlternative(TSqlParser::Execute_bodyContext *body, int lineno, int *name_dno, bool insert)
{
	std::string called = "sp_executesql";
	int			return_code_dno = -1;
	auto	   *name = body->func_proc_name_server_database_schema();

	*name_dno = -1;
	if (body->proc_var)
		*name_dno = getVarno(body->return_status ? body->LOCAL_ID()[1] : body->LOCAL_ID()[0]);

	if (!body->execute_statement_arg())
		return nullptr;

	if (name)
	{
		std::string proc = name->procedure ? stripQuoteFromId(name->procedure) : "";
		std::string schema = name->schema ? stripQuoteFromId(name->schema) : "";

		/* an INSERT can read from these as well */
		for (const char *other : {"sp_execute", "sp_prepexec"})
		{
			if (insert && string_matches(proc.c_str(), other))
				called = other;
		}

		if (!string_matches(proc.c_str(), called.c_str()) ||
			!(schema.empty() || string_matches(schema.c_str(), "sys") || string_matches(schema.c_str(), "dbo")))
			return nullptr;
	}
	else if (!body->proc_var)
		return nullptr;

	if (body->return_status)
		return_code_dno = getVarno(body->LOCAL_ID()[0]);

	PLtsql_stmt *sp = makeSpStatement(called, body->execute_statement_arg(), lineno, return_code_dno);

	if (name && name->database)
	{
		std::string db = stripQuoteFromId(name->database);

		((PLtsql_stmt_exec_sp *) sp)->db_name = pstrdup(downcase_truncate_identifier(db.c_str(), db.length(), true));
	}
	return sp;
}

static PLtsql_stmt *
makeSpStatement(const std::string& name_str, TSqlParser::Execute_statement_argContext *sp_args, int lineno, int return_code_dno)
{
	Assert(!name_str.empty());

	if (!sp_args)
		throw PGErrorWrapperException(ERROR, ERRCODE_INVALID_PARAMETER_VALUE, format_errmsg("%s procedure was called with an incorrect number of parameters", name_str.c_str()), getLineAndPos(sp_args));

	std::vector<tsql_exec_param *> params;

	PLtsql_stmt_exec_sp *result = (PLtsql_stmt_exec_sp *) palloc0(sizeof(*result));
	result->cmd_type = PLTSQL_STMT_EXEC_SP;
	result->lineno = lineno;
	result->return_code_dno = return_code_dno;
	result->paramno = 0;
	result->params = NIL;

	makeSpParams(sp_args, params);
	size_t paramno = params.size();

	if (string_matches(name_str.c_str(), "sp_cursor"))
	{
		result->sp_type_code = PLTSQL_EXEC_SP_CURSOR;
		if (paramno < 4)
			throw PGErrorWrapperException(ERROR, ERRCODE_INVALID_PARAMETER_VALUE, format_errmsg("%s procedure was called with an incorrect number of parameters", name_str.c_str()), getLineAndPos(sp_args));

		result->handle = getNthParamExpr(params, 1);
		result->opt1 = getNthParamExpr(params, 2);
		result->opt2 = getNthParamExpr(params, 3);
		result->opt3 = getNthParamExpr(params, 4);

		for (size_t i = 4; i < paramno; i++)
		{
			result->params = lappend(result->params, params[i]);
			result->paramno++;
		}
	}
	else if (string_matches(name_str.c_str(), "sp_cursorclose"))
	{
		result->sp_type_code = PLTSQL_EXEC_SP_CURSORCLOSE;
		if (paramno != 1)
			throw PGErrorWrapperException(ERROR, ERRCODE_INVALID_PARAMETER_VALUE, format_errmsg("%s procedure was called with an incorrect number of parameters", name_str.c_str()), getLineAndPos(sp_args));

		result->handle = getNthParamExpr(params, 1);
	}
	else if (string_matches(name_str.c_str(), "sp_cursorexecute"))
	{
		result->sp_type_code = PLTSQL_EXEC_SP_CURSOREXECUTE;
		if (paramno < 2)
			throw PGErrorWrapperException(ERROR, ERRCODE_INVALID_PARAMETER_VALUE, format_errmsg("%s procedure was called with an incorrect number of parameters", name_str.c_str()), getLineAndPos(sp_args));

		result->handle = getNthParamExpr(params, 1);
		check_param_type(params[1], true, INT4OID, "cursor");
		result->cursor_handleno = params[1]->varno;
		result->opt1 = getNthParamExpr(params, 3);
		result->opt2 = getNthParamExpr(params, 4);
		result->opt3 = getNthParamExpr(params, 5);
		for (size_t i = 5; i < paramno; i++)
		{
			result->params = lappend(result->params, params[i]);
			result->paramno++;
		}
	}
	else if (string_matches(name_str.c_str(), "sp_cursorfetch"))
	{
		result->sp_type_code = PLTSQL_EXEC_SP_CURSORFETCH;
		if (paramno < 1 || paramno > 4)
			throw PGErrorWrapperException(ERROR, ERRCODE_INVALID_PARAMETER_VALUE, format_errmsg("%s procedure was called with an incorrect number of parameters", name_str.c_str()), getLineAndPos(sp_args));

		result->handle = getNthParamExpr(params, 1);
		result->opt1 = getNthParamExpr(params, 2);
		result->opt2 = getNthParamExpr(params, 3);
		result->opt3 = getNthParamExpr(params, 4);
	}
	else if (string_matches(name_str.c_str(), "sp_cursoropen"))
	{
		result->sp_type_code = PLTSQL_EXEC_SP_CURSOROPEN;
		if (paramno < 2)
			throw PGErrorWrapperException(ERROR, ERRCODE_INVALID_PARAMETER_VALUE, format_errmsg("%s procedure was called with an incorrect number of parameters", name_str.c_str()), getLineAndPos(sp_args));

		check_param_type(params[0], true, INT4OID, "cursor");
		result->cursor_handleno = params[0]->varno;
		result->query = getNthParamExpr(params, 2);
		result->opt1 = getNthParamExpr(params, 3);
		result->opt2 = getNthParamExpr(params, 4);
		result->opt3 = getNthParamExpr(params, 5);
		result->param_def = getNthParamExpr(params, 6);
		for (size_t i = 6; i < paramno; i++)
		{
			result->params = lappend(result->params, params[i]);
			result->paramno++;
		}
	}
	else if (string_matches(name_str.c_str(), "sp_cursoroption"))
	{
		result->sp_type_code = PLTSQL_EXEC_SP_CURSOROPTION;
		if (paramno != 3)
			throw PGErrorWrapperException(ERROR, ERRCODE_INVALID_PARAMETER_VALUE, format_errmsg("%s procedure was called with an incorrect number of parameters", name_str.c_str()), getLineAndPos(sp_args));

		result->handle = getNthParamExpr(params, 1);
		result->opt1 = getNthParamExpr(params, 2);
		result->opt2 = getNthParamExpr(params, 3);
	}
	else if (string_matches(name_str.c_str(), "sp_cursorprepare"))
	{
		result->sp_type_code = PLTSQL_EXEC_SP_CURSORPREPARE;
		if (paramno < 4 || paramno > 6)
			throw PGErrorWrapperException(ERROR, ERRCODE_INVALID_PARAMETER_VALUE, format_errmsg("%s procedure was called with an incorrect number of parameters", name_str.c_str()), getLineAndPos(sp_args));

		check_param_type(params[0], true, INT4OID, "prepared_handle");
		result->prepared_handleno = params[0]->varno;
		result->param_def = getNthParamExpr(params, 2);
		result->query = getNthParamExpr(params, 3);
		result->opt3 = getNthParamExpr(params, 4);
		result->opt1 = getNthParamExpr(params, 5);
		result->opt2 = getNthParamExpr(params, 6);
	}
	else if (string_matches(name_str.c_str(), "sp_cursorprepexec"))
	{
		result->sp_type_code = PLTSQL_EXEC_SP_CURSORPREPEXEC;
		if (paramno < 5)
			throw PGErrorWrapperException(ERROR, ERRCODE_INVALID_PARAMETER_VALUE, format_errmsg("%s procedure was called with an incorrect number of parameters", name_str.c_str()), getLineAndPos(sp_args));

		check_param_type(params[0], true, INT4OID, "prepared_handle");
		result->prepared_handleno = params[0]->varno;
		check_param_type(params[1], true, INT4OID, "cursor");
		result->cursor_handleno = params[1]->varno;
		result->param_def = getNthParamExpr(params, 3);
		result->query = getNthParamExpr(params, 4);
		result->opt1 = getNthParamExpr(params, 5);
		result->opt2 = getNthParamExpr(params, 6);
		result->opt3 = getNthParamExpr(params, 7);
		for (size_t i = 7; i < paramno; i++)
		{
			result->params = lappend(result->params, params[i]);
			result->paramno++;
		}
	}
	else if (string_matches(name_str.c_str(), "sp_cursorunprepare"))
	{
		result->sp_type_code = PLTSQL_EXEC_SP_CURSORUNPREPARE;
		if (paramno != 1)
			throw PGErrorWrapperException(ERROR, ERRCODE_INVALID_PARAMETER_VALUE, format_errmsg("%s procedure was called with an incorrect number of parameters", name_str.c_str()), getLineAndPos(sp_args));

		result->handle = getNthParamExpr(params, 1);
	}
	else if (string_matches(name_str.c_str(), "sp_execute"))
	{
		result->sp_type_code = PLTSQL_EXEC_SP_EXECUTE;
		if (paramno < 1)
			throw PGErrorWrapperException(ERROR, ERRCODE_INVALID_PARAMETER_VALUE, format_errmsg("%s procedure was called with an incorrect number of parameters", name_str.c_str()), getLineAndPos(sp_args));

		result->handle = getNthParamExpr(params, 1);

		for (size_t i = 1; i < paramno; i++)
		{
			result->params = lappend(result->params, params[i]);
			result->paramno++;
		}
	}
	else if (string_matches(name_str.c_str(), "sp_executesql"))
	{
		result->sp_type_code = PLTSQL_EXEC_SP_EXECUTESQL;
		if (paramno < 1)
			throw PGErrorWrapperException(ERROR, ERRCODE_INVALID_PARAMETER_VALUE, format_errmsg("%s procedure was called with an incorrect number of parameters", name_str.c_str()), getLineAndPos(sp_args));

		result->query = getNthParamExpr(params, 1);
		result->param_def = getNthParamExpr(params, 2);

		for (size_t i = 2; i < paramno; i++)
		{
			result->params = lappend(result->params, params[i]);
			result->paramno++;
		}
	}
	else if (string_matches(name_str.c_str(), "sp_prepexec"))
	{
		result->sp_type_code = PLTSQL_EXEC_SP_PREPEXEC;
		if (paramno < 3)
			throw PGErrorWrapperException(ERROR, ERRCODE_INVALID_PARAMETER_VALUE, format_errmsg("%s procedure was called with an incorrect number of parameters", name_str.c_str()), getLineAndPos(sp_args));

		check_param_type(params[0], true, INT4OID, "prepared_handle");
		result->prepared_handleno = params[0]->varno;
		result->param_def = getNthParamExpr(params, 2);
		result->query = getNthParamExpr(params, 3);

		for (size_t i = 3; i < paramno; i++)
		{
			result->params = lappend(result->params, params[i]);
			result->paramno++;
		}
	}
	else
		Assert(0);

	return (PLtsql_stmt *) result;
}

static void
makeSpParams(TSqlParser::Execute_statement_argContext *ctx, std::vector<tsql_exec_param *> &params)
{
	tsql_exec_param *p;
	if (ctx->execute_statement_arg_unnamed())
	{
		p = makeSpParam(ctx->execute_statement_arg_unnamed());
		params.push_back(p);
		if (ctx->execute_statement_arg())
			makeSpParams(ctx->execute_statement_arg(), params);
	}
	else
	{
		for (auto arg : ctx->execute_statement_arg_named())
		{
			p = makeSpParam(arg);
			params.push_back(p);
		}
	}
}

static tsql_exec_param *
makeSpParam(TSqlParser::Execute_statement_arg_namedContext *ctx)
{
	TSqlParser::Execute_parameterContext *exec_param = ctx->execute_parameter();
	Assert(exec_param && ctx->local_id());

	tsql_exec_param *p = (tsql_exec_param *) palloc0(sizeof(*p));
	std::string targetText = ::getFullText(ctx->local_id());
	p->name = pstrdup(targetText.c_str());
	p->varno = -1;
	p->mode = FUNC_PARAM_IN;

	if (exec_param->local_id() && (exec_param->OUTPUT() || exec_param->OUT()))
	{
		auto *localID = exec_param->local_id()->LOCAL_ID();
		p->varno = getVarno(localID);
		p->expr = makeTsqlExpr(::getFullText(localID), true);
		p->mode = FUNC_PARAM_INOUT;
	}
	else
	{
		p->expr = makeTsqlExpr(exec_param, true);
	}

	return p;
}

static tsql_exec_param *
makeSpParam(TSqlParser::Execute_statement_arg_unnamedContext *ctx)
{
	TSqlParser::Execute_parameterContext *exec_param = ctx->execute_parameter();
	Assert(exec_param);

	tsql_exec_param *p = (tsql_exec_param *) palloc0(sizeof(*p));
	p->name = NULL;
	p->varno = -1;
	p->mode = FUNC_PARAM_IN;

	if (exec_param->local_id() && (exec_param->OUTPUT() || exec_param->OUT()))
	{
		auto *localID = exec_param->local_id()->LOCAL_ID();
		p->varno = getVarno(localID);
		p->expr = makeTsqlExpr(::getFullText(localID), true);
		p->mode = FUNC_PARAM_INOUT;
	}
	else
	{
		p->expr = makeTsqlExpr(exec_param, true);
	}

	return p;
}

static int
getVarno(tree::TerminalNode *localID)
{
	int dno = -1;
	std::string targetText = getFullText(localID);
	const char *nameLookup = downcase_truncate_identifier(targetText.c_str(), targetText.length(), true);
	PLtsql_nsitem *nse = pltsql_ns_lookup(pltsql_ns_top(), false, nameLookup, nullptr, nullptr, nullptr);

	if (nse)
		dno = nse->itemno;
	else
		throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, format_errmsg("\"%s\" is not a known variable", targetText.c_str()), getLineAndPos(localID));

	return dno;
}

static int
check_assignable(tree::TerminalNode *localID)
{
	int dno = getVarno(localID);

	PLtsql_datum *datum = pltsql_Datums[dno];
	// FIXME: may need to check other datum types
	if (datum->dtype == PLTSQL_DTYPE_TBL)
		throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, format_errmsg("unrecognized dtype: %d", datum->dtype), getLineAndPos(localID));
	return dno;
}

static void
check_dup_declare(const char *name)
{
	if (pltsql_ns_lookup(pltsql_ns_top(), true, name, NULL, NULL, NULL) != NULL) 
		throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, "duplicate declaration", 0, 0);
}

static bool
is_sp_proc(const std::string& func_proc_name)
{
	const char *name_str = func_proc_name.c_str();
	return string_matches(name_str, "sp_cursor") ||
		string_matches(name_str, "sp_cursoropen") ||
		string_matches(name_str, "sp_cursorprepare") ||
		string_matches(name_str, "sp_cursorexecute") ||
		string_matches(name_str, "sp_cursorprepexec") ||
		string_matches(name_str, "sp_cursorunprepare") ||
		string_matches(name_str, "sp_cursorfetch") ||
		string_matches(name_str, "sp_cursoroption") ||
		string_matches(name_str, "sp_cursorclose") ||
		string_matches(name_str, "sp_executesql") ||
		string_matches(name_str, "sp_execute") ||
		string_matches(name_str, "sp_prepexec");
}

static bool
string_matches(const char *str, const char *pattern)
{
	if (pg_strcasecmp(str, pattern) == 0)
		return true;
	else
		return false;
}

static void
check_param_type(tsql_exec_param *param, bool is_output, Oid typoid, const char *param_str)
{
	if (is_output && param->mode != FUNC_PARAM_INOUT)
		throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, format_errmsg("%s param is not specified as OUTPUT", param_str), 0, 0);
	PLtsql_datum *datum = pltsql_Datums[param->varno];
	if (typoid != InvalidOid && datum->dtype != PLTSQL_DTYPE_VAR)
		throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, format_errmsg("invalid %s param", param_str), 0, 0);
	PLtsql_var *var = (PLtsql_var *) datum;
	if (typoid != InvalidOid && var->datatype->typoid != typoid)
		throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, format_errmsg("invalid %s param datatype", param_str), 0, 0);
}

static PLtsql_expr*
getNthParamExpr(std::vector<tsql_exec_param *> &params, size_t n)
{
	if (n <= params.size())
		return params[n - 1]->expr;
	else
		return NULL;
}

static const char*
rewrite_assign_operator(tree::TerminalNode *aop)
{
	/* rewrite assign-operator to normal operator. simply remove '='. */
	std::string aop_str = ::getFullText(aop);
	Assert(aop_str.length() == 2);
	Assert(aop_str[1] == '=');

	switch (aop_str[0])
	{
		case '+': return "+";   /* addition */
		case '-': return "-";   /* subtraction */
		case '/': return "/";   /* division */
		case '*': return "*";   /* multiplication */
		case '%': return "%";   /* modulus */
		case '|': return "|";   /* bitwise OR */
		case '&': return "&";   /* bitwise AND */
		case '^': return "^";   /* bitwise XOR - we don't need to replace with PG '#' since we override it to XOR in tsql-dialect is ON */
		default: Assert(0);
	}
	return NULL; /* to avoid compiler warning */
}

TSqlParser::Query_specificationContext *
get_query_specification(TSqlParser::Select_statementContext* sctx)
{
	Assert(sctx);
	Assert(sctx->query_expression());
	TSqlParser::Query_expressionContext *qectx = sctx->query_expression();
	TSqlParser::Query_specificationContext *qctx = qectx->query_specification();
	while (!qctx)
	{
		/* query expression should be surrounded by bracket */
		Assert(qectx->LR_BRACKET());
		qectx = qectx->query_expression();
		Assert(qectx);

		if (qectx->query_specification())
			qctx = qectx->query_specification();
	}
	return qctx;
}

bool
is_top_level_query_specification(TSqlParser::Query_specificationContext *ctx)
{
	/*
	 * In ANTLR T-SQL grammar, top-level SELECT statement is represented as select_statement_standalone.
	 * subquery, derived table, CTE can contain query specification via SELECT statement but it is just a select_statement not via select_statement_standalone.
	 * To figure out the query-specification is corresponding to top-level SELECT statement,
	 * iterate its ancestors and check if encountering subquery, derived_table or common_table_expression.
	 * if it is query specification in top-level statement, it will never meet those grammar element.
	 */
	Assert(ctx);

	auto pctx = ctx->parent;
	while (pctx)
	{
		if (dynamic_cast<TSqlParser::Derived_tableContext *>(pctx) ||
		    dynamic_cast<TSqlParser::SubqueryContext *>(pctx) ||
		    dynamic_cast<TSqlParser::Common_table_expressionContext *>(pctx) ||
		    dynamic_cast<TSqlParser::Declare_xmlnamespaces_statementContext *>(pctx)) // not supported in BBF. excluding it from top-level select statement just in case.
			return false;

		pctx = pctx->parent;
	}
	return true;
}

static bool
is_quotation_needed_for_column_alias(TSqlParser::Column_aliasContext *ctx)
{
	if (ctx->id())
	{
		if (ctx->id()->DOUBLE_QUOTE_ID())
			return false;
		else if (ctx->id()->SQUARE_BRACKET_ID())
			return false;
		return true;
	}
	else // string literal
		return false;
}

static bool
is_compiling_create_function()
{
	if (!pltsql_curr_compile)
		return false;
	if (pltsql_curr_compile->fn_oid == InvalidOid)
		return false;
	if (pltsql_curr_compile->fn_prokind != PROKIND_FUNCTION)
		return false;
	if (pltsql_curr_compile->fn_is_trigger != PLTSQL_NOT_TRIGGER) /* except trigger */
		return false;
	return true;
}

/* if no rewriting necessary, return empty string */
template<class T>
std::string
rewrite_information_schema_to_information_schema_tsql(T ctx, GetCtxFunc<T> getSchema)
{
	auto schema = getSchema(ctx);
	if (!schema)
		return "";
	else if (string_matches(stripQuoteFromId(ctx->schema).c_str(), "information_schema"))
		return "information_schema_tsql";
	else
		return "";
}

/* if no rewriting necessary, return empty string */
template<class T>
std::string
rewrite_object_name_with_omitted_db_and_schema_name(T ctx, GetCtxFunc<T> getDatabase, GetCtxFunc<T> getSchema, GetCtxFunc<T> getObject)
{
	auto schema = getSchema(ctx);
	std::string objName = "";
	bool schema_is_dbo_or_sys = false;
	bool catalog_need_sys_schema = false;
	bool must_rewrite = false; // Handles case of .dbname..sometable for a non-catalog table

	if (getObject != nullptr)
	{
		std::string objNameStripped = "";
		std::string schemaNameStripped = "";
		size_t schemaNameLen;
		objName = ::getFullText(getObject(ctx));
		objNameStripped = stripQuoteFromId(objName);
		schemaNameStripped = stripQuoteFromId(::getFullText(schema));	
		schemaNameLen = schemaNameStripped.length();		
		schema_is_dbo_or_sys = ((schemaNameLen == 3) && (pg_strncasecmp(schemaNameStripped.c_str(), "dbo", schemaNameLen) == 0)) ||
		                       ((schemaNameLen == 3) && (pg_strncasecmp(schemaNameStripped.c_str(), "sys", schemaNameLen) == 0)) ||
		                       (!schema);
		bool classic_catalog = is_classic_catalog(objNameStripped.c_str());

		// Only need to rewrite with 'sys' schema when it's a classic-style catalog AND is currently
		// using 'dbo' schema.
		// Some cases with 'sys' schema also need to be rewritten (eg. '.master.sys.syslogins')
		catalog_need_sys_schema = classic_catalog && schema_is_dbo_or_sys;

		// Pass the flag to set the 'sys' schema in the final PLtsql_stmt_execsql struct
		if (catalog_need_sys_schema)
			setSysSchema = true;
	}

	if (ctx->DOT().size() == 1)
	{
		// dbo.object -> sys.object for classic catalogs
		// .object -> sys.object for classic catalogs
		if (catalog_need_sys_schema)
			return "sys." + objName;

		// .object -> object : executing user's default schema will be applied at run time
		else if (!schema)
			return objName;
		else
			// no rewrite needed
			return "";
	}
	if (ctx->DOT().size() >= 2)
	{
		std::string name = ::getFullText(ctx);
		if (ctx->DOT().size() == 3)
		{
			// We can assume servername is null (because tsqlCommonMutator::exitFull_object_name handles that case)
			// so we can remove the first leading dot. The remaining name should be handled the same way as with two dots.
			name = name.substr(1);
			must_rewrite = true;  // Make sure to rewrite because we stripped off the initial dot
		}

		auto database = getDatabase(ctx);

		// ..object -> object
		if (!database && !schema)
			// ..object -> object : executing user's default schema will be applied at run time
			return name.substr(2);

		// db..object -> db.dbo.object --> though this should really use the defualt schema instead of dbo
		// db..object -> db.sys.object for classic catalogs
		else if (database && !schema)
		{
			// To be fixed: for non-catalogs, this needs to use the executing user's default schema, which may not be 'dbo' (can be determined only at execution time)
			return ::getFullText(database) + "." + (catalog_need_sys_schema ? "sys" : "dbo") + "." +  objName;
		}

		// .schema.object -> schema.object
		else if (!database && schema)
		{
			// .dbo.object -> sys.object for classic catalogs
			if (catalog_need_sys_schema)
				return "sys." + objName;
			else
				// remove the leading dot
				return name.substr(1);
		}

		// database.dbo.object -> database.sys.object for classic catalogs
		else if (database && catalog_need_sys_schema)
		{
			return ::getFullText(database) + ".sys." + objName;
		}
		else if (must_rewrite)
			return name;
		else
			// no rewrite needed
			return "";
	}

	// no rewrite needed
	return "";
}

/* if no rewriting necessary, return empty string */
template<class T>
std::string
rewrite_column_name_with_omitted_schema_name(T ctx, GetCtxFunc<T> getSchema, GetCtxFunc<T> getTableName)
{
	// Other than object name, the following cases are not valid.
	// 1) .column
	// 1) ..column
	// 2) schema..column
	// Let them as it is so that backend parser will throw a syntax error

	if (ctx->DOT().size() >= 2)
	{
		std::string name = ::getFullText(ctx);
		if (ctx->DOT().size() == 3)
		{
			// we can assume servername is null because unsupported-feature error should be thrown
			// so we can remove the first leading dot. the remaining name should be handled with the same with two dots case
			name = name.substr(1);
		}

		auto schema = getSchema(ctx);
		auto tablename = getTableName(ctx);

		if (!schema && tablename)
			return name.substr(1);
	}
	return "";
}

/*
 * In this function we Rewrite the Query for STRING_AGG function as follows
 * Query: STRING_AGG '(' expr=expression ',' separator=expression ')' WITHIN GROUP '(' order_by_clause ')'
 * will be rewritten to 
 * Query: sys.STRING_AGG '(' expr=expression ',' separator=expression order_by_clause ')'
 */
static void
rewrite_string_agg_query(TSqlParser::STRING_AGGContext *ctx)
{
	if (ctx->WITHIN() && ctx->order_by_clause())
	{
		/* remove block (RR_BRACKET WITHIN GROUP LR_BRACKET) */
		rewritten_query_fragment.emplace(std::make_pair(ctx->RR_BRACKET()[0]->getSymbol()->getStartIndex(), std::make_pair(::getFullText(ctx->RR_BRACKET()[0]), "")));
		rewritten_query_fragment.emplace(std::make_pair(ctx->WITHIN()->getSymbol()->getStartIndex(), std::make_pair(::getFullText(ctx->WITHIN()), "")));
		rewritten_query_fragment.emplace(std::make_pair(ctx->GROUP()->getSymbol()->getStartIndex(), std::make_pair(::getFullText(ctx->GROUP()), "")));
		rewritten_query_fragment.emplace(std::make_pair(ctx->LR_BRACKET()[1]->getSymbol()->getStartIndex(), std::make_pair(::getFullText(ctx->LR_BRACKET()[1]), "")));
	}
	
	if (ctx->STRING_AGG())
	{
		size_t startPosition = ctx->STRING_AGG()->getSymbol()->getStartIndex();
		rewritten_query_fragment.emplace(std::make_pair(startPosition, std::make_pair("", "sys.")));
	}
}

/*
 * In this function we Rewrite the Query for Trim function as follows
 * TRIM '(' expression from expression ')' -> sys.TRIM '(' expression , expression ')'
 */
static void
rewrite_function_trim_to_sys_trim(TSqlParser::TRIMContext *ctx)
{
	if (ctx->trim_from())
	{	
		rewritten_query_fragment.emplace(std::make_pair(ctx->trim_from()->start->getStartIndex(), std::make_pair(::getFullText(ctx->trim_from()), " , ")));
	}
	rewritten_query_fragment.emplace(std::make_pair(ctx->TRIM()->getSymbol()->getStartIndex(), std::make_pair(::getFullText(ctx->TRIM()), "sys.trim")));
}

/*
 * Helper function to extract the typename from the second argument of XML VALUE function
 * and validate it. If the type is invalid, we throw an error.
 * If valid, we return the typename string without quotes.
 */
static std::string
extract_xml_value_typearg(TSqlParser::ExpressionContext *expression)
{
	std::string arg_str = ::getFullText(expression);
	std::string typename_arg;
	PLtsql_type *type;

	typename_arg = arg_str.substr(1, arg_str.size() - 2);
	type = parse_datatype(typename_arg.c_str(), 0);

	if (is_xml_value_typearg_valid(type->typoid))
	{
		throw PGErrorWrapperException(ERROR, ERRCODE_DATATYPE_MISMATCH, format_errmsg("The data type '%s' used in the VALUE method is invalid.", typename_arg.c_str()), getLineAndPos(expression));
	}

	return typename_arg;
}

/*
 * In this helper function we Rewrite the Query for XML and Geospatial Handling
 * For Func_Ref Functions with args (such as EXIST(arg), STDistance(arg)) : ColRef.Func_name(arg_list)  ->  Func_name(arg_list, ColRef)
 * 
 * Exception: For XML Value function rewriting will happen as follows
 *   ColRef.VALUE(xpath, 'typename')  -> convert(typename, bbf_xmlvalue(xpath, 'typename', ColRef))
 */
template<class T>
void
rewrite_dot_func_ref_args_query_helper(T ctx, TSqlParser::Method_callContext *method, size_t start_index, size_t arg_list_start_index, size_t arg_list_stop_index)
{
	std::vector<size_t> keysToRemove;
	std::string ctx_str = ::getFullText(ctx);
	ctx_str = ctx_str.substr(0, method->stop->getStopIndex() - ctx->start->getStartIndex() + 1);
	int func_call_len = (int)start_index - ctx->start->getStartIndex();
	int method_len = (int)method->stop->getStopIndex() - method->start->getStartIndex();
	std::string expr = "";
	int index = 0;
	int offset1 = 0;
	int offset2 = 0;
	std::vector<std::pair<int, int>> arg_offset_list;
	int local_id_end_offset = 0;
	std::string typename_arg;

	/*
	 * Extract typename from second argument of VALUE function which is 'typename',
	 * and also update the local_id_end_offset accordingly for VALUE function.
	 */
	if (method->xml_methods() && method->xml_methods()->xml_func_arg()->VALUE())
	{
		typename_arg = extract_xml_value_typearg(method->xml_methods()->expression_list()->expression()[1]);

		/*
		 * local_id_end_offset is going to increase by 5 (length of string 'cast(')
		 */
		local_id_end_offset += 5;
	}

	/* writing the previously rewritten XML and/or Geospatial context */
	for (auto &entry : rewritten_query_fragment)
	{
		if(entry.first >= ctx->start->getStartIndex() && entry.first <= method->stop->getStopIndex())
		{
			expr += ctx_str.substr(index, (int)entry.first - ctx->start->getStartIndex() - index) + entry.second.second;
			index = (int)entry.first - ctx->start->getStartIndex() + entry.second.first.size();
			keysToRemove.push_back(entry.first);
			if(entry.first <= start_index) offset1 += (int)entry.second.second.size() - entry.second.first.size();
			else if(entry.first > start_index && entry.first <= method->stop->getStopIndex())
			{
				offset2 += (int)entry.second.second.size() - entry.second.first.size();
				/* storing these values in a list so that we could correctly calculate the offset for local_id argument rewrites */
				arg_offset_list.push_back(std::make_pair((int)entry.first, (int)entry.second.second.size() - entry.second.first.size()));
			}
		}
	}
	for (const auto &key : keysToRemove) rewritten_query_fragment.erase(key);
	keysToRemove.clear();
	expr += ctx_str.substr(index);
	
	/* quoting local_id here so as to remove possibility of multiple rewrites in a single context */
	for (auto &entry : local_id_positions)
	{
		if(entry.first >= ctx->start->getStartIndex() && entry.first <= start_index)
		{
			/* Here we are quoting local_id which are before the function name */
			int local_index = (int)entry.first - ctx->start->getStartIndex() + offset1;
			if(expr.substr(local_index, entry.second.size()) ==  entry.second)
			{
				keysToRemove.push_back(entry.first);
				expr = expr.substr(0, local_index) + "\"" + entry.second + "\"" + expr.substr(local_index + entry.second.size());
				offset1 += 2;
			}
		}
		else if(entry.first >= arg_list_start_index && entry.first <= arg_list_stop_index)
		{
			/* Here we are quoting local_id which are within the argument list of the function */
			int local_index = (int)entry.first - ctx->start->getStartIndex() + offset1 + local_id_end_offset;
			for (size_t i = 0; i < arg_offset_list.size(); i++)
			{
				if((size_t)arg_offset_list[i].first < entry.first) local_index += arg_offset_list[i].second;
			}
			if(expr.substr(local_index, entry.second.size()) ==  entry.second)
			{
				keysToRemove.push_back(entry.first);
				expr = expr.substr(0, local_index) + "\"" + entry.second + "\"" + expr.substr(local_index + entry.second.size());
				offset2 += 2;
				local_id_end_offset += 2;
			}
		}
	}
	for (const auto &key : keysToRemove) local_id_positions.erase(key);
	keysToRemove.clear();
	std::string rewritten_exp = expr.substr((int)method->start->getStartIndex() - ctx->start->getStartIndex() + offset1, method_len + offset2) + "," + expr.substr(0, func_call_len + offset1 + 1) + ")";

	if (method->xml_methods() && method->xml_methods()->xml_func_arg()->VALUE())
	{
		rewritten_exp = "cast(" + rewritten_exp + " as " + typename_arg + ")";
	}
	rewritten_query_fragment.emplace(std::make_pair(ctx->start->getStartIndex(), std::make_pair(ctx_str.c_str(), rewritten_exp.c_str())));
}

///////////////////////////////////////////////////////////////////////////////
// Spatial Query Helper
////////////////////////////////////////////////////////////////////////////////

/*
 * In this helper function we Rewrite the Query for Geospatial Handling
 * For Col_Ref Functions (such as STX, STY, Lat, Long) : ColRef.Func_name  ->  (ColRef).Func_name
 */
template<class T>
void
rewrite_geospatial_col_ref_query_helper(T ctx, TSqlParser::Method_callContext *method, size_t geospatial_start_index)
{
	std::vector<size_t> keysToRemove;
	std::string ctx_str = ::getFullText(ctx);
	ctx_str = ctx_str.substr(0, method->stop->getStopIndex() - ctx->start->getStartIndex() + 1);
	int func_call_len = (int)geospatial_start_index - ctx->start->getStartIndex();
	int method_len = (int)method->stop->getStopIndex() - method->start->getStartIndex();
	std::string expr = "";
	int index = 0;
	int offset1 = 0;
	
	/* writing the previously rewritten Geospatial context */
	for (auto &entry : rewritten_query_fragment)
	{
		if(entry.first >= ctx->start->getStartIndex() && entry.first <= method->stop->getStopIndex())
		{
			expr += ctx_str.substr(index, (int)entry.first - ctx->start->getStartIndex() - index) + entry.second.second;
			index = (int)entry.first - ctx->start->getStartIndex() + entry.second.first.size();
			keysToRemove.push_back(entry.first);
			if(entry.first <= geospatial_start_index) offset1 += (int)entry.second.second.size() - entry.second.first.size();
		}
	}
	for (const auto &key : keysToRemove) rewritten_query_fragment.erase(key);
	keysToRemove.clear();
	expr += ctx_str.substr(index);
	
	handleLocalIdQuotingFuncRefNoArg(ctx, geospatial_start_index, offset1, expr, keysToRemove);

	std::string rewritten_exp = "(" + expr.substr(0, func_call_len + offset1 + 1) + ")." + expr.substr((int)method->start->getStartIndex() - ctx->start->getStartIndex() + offset1, method_len + 1);
	rewritten_query_fragment.emplace(std::make_pair(ctx->start->getStartIndex(), std::make_pair(ctx_str.c_str(), rewritten_exp.c_str())));
}

/*
 * In this helper function we Rewrite the Query for Geospatial Handling
 * For Func_Ref Functions with no args (such as STAsText(), STAsBinary()) : ColRef.Func_name()  ->  Func_name(ColRef)
 */
template<class T>
void
rewrite_geospatial_func_ref_no_arg_query_helper(T ctx, TSqlParser::Method_callContext *method, size_t geospatial_start_index)
{
	std::vector<size_t> keysToRemove;
	std::string ctx_str = ::getFullText(ctx);
	ctx_str = ctx_str.substr(0, method->stop->getStopIndex() - ctx->start->getStartIndex() + 1);
	int func_call_len = (int)geospatial_start_index - ctx->start->getStartIndex();
	int method_len = (int)method->stop->getStopIndex() - method->start->getStartIndex();
	std::string expr = "";
	int index = 0;
	int offset1 = 0;
	
	/* writing the previously rewritten Geospatial context */
	for (auto &entry : rewritten_query_fragment)
	{
		if(entry.first >= ctx->start->getStartIndex() && entry.first <= method->stop->getStopIndex())
		{
			expr += ctx_str.substr(index, (int)entry.first - ctx->start->getStartIndex() - index) + entry.second.second;
			index = (int)entry.first - ctx->start->getStartIndex() + entry.second.first.size();
			keysToRemove.push_back(entry.first);
			if(entry.first <= geospatial_start_index) offset1 += (int)entry.second.second.size() - entry.second.first.size();
		}
	}
	for (const auto &key : keysToRemove) rewritten_query_fragment.erase(key);
	keysToRemove.clear();
	expr += ctx_str.substr(index);
	
	handleLocalIdQuotingFuncRefNoArg(ctx, geospatial_start_index, offset1, expr, keysToRemove);
	
	std::string rewritten_exp = expr.substr((int)method->start->getStartIndex() - ctx->start->getStartIndex() + offset1, method_len) + expr.substr(0, func_call_len + offset1 + 1) + ")";
	rewritten_query_fragment.emplace(std::make_pair(ctx->start->getStartIndex(), std::make_pair(ctx_str.c_str(), rewritten_exp.c_str())));
}

/*
 * In this helper function we Rewrite the Query for Geospatial Handling
 * For Col_Ref Functions (such as STX, STY, Lat, Long) : ColRef.Func_name  ->  (ColRef).Func_name
 * For Func_Ref Functions (such as STAsText, STAsBinary, STDistance) : ColRef.Func_name (arg_list)  ->  Func_name (arg_list, ColRef)
 */
template<class T>
void
rewrite_geospatial_query_helper(T ctx, TSqlParser::Method_callContext *method, size_t geospatial_start_index)
{	
	/* Check whether it is a Col_Ref Function or a Func_Ref Function */
	if(method->spatial_methods()->geospatial_col() && !method->spatial_methods()->LR_BRACKET() ) 
		rewrite_geospatial_col_ref_query_helper(ctx, method, geospatial_start_index);
	else if(method->spatial_methods()->geospatial_func_no_arg() && !method->spatial_methods()->expression_list() ) 
		rewrite_geospatial_func_ref_no_arg_query_helper(ctx, method, geospatial_start_index);
	else if(method->spatial_methods()->geospatial_func_arg() && method->spatial_methods()->expression_list() ) 
		rewrite_dot_func_ref_args_query_helper(ctx, method, geospatial_start_index, method->spatial_methods()->expression_list()->start->getStartIndex(), method->spatial_methods()->expression_list()->stop->getStopIndex());
}

///////////////////////////////////////////////////////////////////////////////
// End of Spatial Query Helper
////////////////////////////////////////////////////////////////////////////////

///////////////////////////////////////////////////////////////////////////////
// Spatial Query Helper for Function Calls
////////////////////////////////////////////////////////////////////////////////

/*
 * In this helper function we Rewrite the Query for Geospatial Handling
 * This implementation is different for Function_Call Rule
 * For Func_Ref Functions with no args (such as STAsText(), STAsBinary()) : ColRef.Func_name()  ->  Func_name(ColRef)
 */
template<class T>
void
rewrite_function_call_geospatial_func_ref_no_arg(T ctx)
{
	std::vector<size_t> keysToRemove;
	std::string func_ctx = ::getFullText(ctx);

	std::string arg_ctx = "";
	int index = (int) ctx->spatial_proc_name_server_database_schema()->stop->getStopIndex() - ctx->spatial_proc_name_server_database_schema()->start->getStartIndex() + 1; 
	int length = (int) ctx->stop->getStopIndex() - ctx->spatial_proc_name_server_database_schema()->stop->getStopIndex() - 1; 
	
	/* rewriting the query as: table.col.STAsText() -> STAsText(table.col) */
	if (ctx->spatial_proc_name_server_database_schema()->table) arg_ctx += stripQuoteFromId(ctx->spatial_proc_name_server_database_schema()->table) + ".";
	arg_ctx += stripQuoteFromId(ctx->spatial_proc_name_server_database_schema()->column);
	std::string rewritten_func = ::getFullText(ctx->spatial_proc_name_server_database_schema()->geospatial_func_no_arg()) + func_ctx.substr(index, length) + arg_ctx + ")";
	rewritten_query_fragment.emplace(std::make_pair(ctx->spatial_proc_name_server_database_schema()->start->getStartIndex(), std::make_pair(::getFullText(ctx), rewritten_func.c_str())));
}

///////////////////////////////////////////////////////////////////////////////
// End of Spatial Query Helper for Function Calls 
////////////////////////////////////////////////////////////////////////////////

/*
 * In this helper function we rewrite the Query for Dot Function Handling
 * This implementation is different for Function_Call Rule
 * For Func_Ref Functions with args (such as EXIST(arg), STDistance(arg)) : ColRef.Func_name(arg_list)  ->  Func_name(arg_list, ColRef)
 *
 * Exception: For XML Value function rewriting will happen as follows
 *   ColRef.VALUE(xpath, 'typename')  -> convert(typename, bbf_xmlvalue(xpath, 'typename', ColRef))
 */
template<class T>
void
rewrite_function_call_dot_func_ref_args(T ctx)
{
	std::vector<size_t> keysToRemove;
	std::string func_ctx = ::getFullText(ctx);
	size_t col_stop_index, func_start_index, arg_list_start_index, arg_list_stop_index;

	if (ctx->spatial_proc_name_server_database_schema())
	{
		col_stop_index = ctx->spatial_proc_name_server_database_schema()->column->stop->getStopIndex();
		func_start_index = ctx->spatial_proc_name_server_database_schema()->geospatial_func_arg()->start->getStartIndex();
		arg_list_start_index = ctx->function_arg_list()->start->getStartIndex();
		arg_list_stop_index = ctx->function_arg_list()->stop->getStopIndex();
	}
	else if (ctx->xml_proc_name_table_column())
	{
		col_stop_index = ctx->xml_proc_name_table_column()->column->stop->getStopIndex();
		func_start_index = ctx->xml_proc_name_table_column()->xml_func_arg()->start->getStartIndex();
		arg_list_start_index = ctx->expression_list()->start->getStartIndex();
		arg_list_stop_index = ctx->expression_list()->stop->getStopIndex();
	}
	else
	{
		/* rewrite only in case of xml and spatial function */
		return;
	}

	int col_len = (int)col_stop_index - ctx->start->getStartIndex();
	int method_len = (int)ctx->stop->getStopIndex() - func_start_index;
	std::string expr = "";
	int index = 0;
	int offset1 = 0;
	int offset2 = 0;
	std::vector<std::pair<int, int>> arg_offset_list;
	int local_id_end_offset = 0;
	std::string typename_arg = "";

	/*
	 * Extract typename from second argument of VALUE function which is 'typename',
	 * and also update the local_id_end_offset accordingly for VALUE function.
	 */
	if (ctx->xml_proc_name_table_column() &&  ctx->xml_proc_name_table_column()->xml_func_arg()->VALUE())
	{
		typename_arg = extract_xml_value_typearg(ctx->expression_list()->expression()[1]);

		/*
		 * local_id_end_offset is going to increase by 5 (length of string 'cast(')
		 */
		local_id_end_offset += 5;
	}

	/* writing the previously rewritten Dot Function context */
	for (auto &entry : rewritten_query_fragment)
	{
		if(entry.first >= ctx->start->getStartIndex() && entry.first <= ctx->stop->getStopIndex())
		{
			expr += func_ctx.substr(index, (int)entry.first - ctx->start->getStartIndex() - index) + entry.second.second;
			index = (int)entry.first - ctx->start->getStartIndex() + entry.second.first.size();
			keysToRemove.push_back(entry.first);
			if(entry.first <= col_stop_index) offset1 += (int)entry.second.second.size() - entry.second.first.size();
			else
			{
				offset2 += (int)entry.second.second.size() - entry.second.first.size();
				/* storing these values in a list so that we could correctly calculate the offset for local_id argument rewrites */
				arg_offset_list.push_back(std::make_pair((int)entry.first, (int)entry.second.second.size() - entry.second.first.size()));
			}
		}
	}
	for (const auto &key : keysToRemove) rewritten_query_fragment.erase(key);
	keysToRemove.clear();
	expr += func_ctx.substr(index);
	
	/* quoting local_id here so as to remove possibility of multiple rewrites in a single context */
	for (auto &entry : local_id_positions)
	{
		if(entry.first >= arg_list_start_index && entry.first <= arg_list_stop_index)
		{
			/* Here we are quoting local_id which are within the argument list of the function */
			int local_index = (int)entry.first - ctx->start->getStartIndex() + offset1 + local_id_end_offset;
			for (size_t i = 0; i < arg_offset_list.size(); i++)
			{
				if((size_t)arg_offset_list[i].first < entry.first) local_index += arg_offset_list[i].second;
			}
			if(expr.substr(local_index, entry.second.size()) ==  entry.second)
			{
				keysToRemove.push_back(entry.first);
				expr = expr.substr(0, local_index) + "\"" + entry.second + "\"" + expr.substr(local_index + entry.second.size());
				offset2 += 2;
				local_id_end_offset += 2;
			}
		}
	}
	for (const auto &key : keysToRemove) local_id_positions.erase(key);
	keysToRemove.clear();

	/*
	 * Rewriting the query as: table.col.Func_name(arg) -> Func_name(arg, table.col)
	 */
	std::string rewritten_func = expr.substr((int)func_start_index - ctx->start->getStartIndex() + offset1, method_len + offset2) + "," + expr.substr(0, col_len + offset1 + 1) + ")";
	
	if (ctx->xml_proc_name_table_column() &&  ctx->xml_proc_name_table_column()->xml_func_arg()->VALUE())
	{
		rewritten_func = "cast(" + rewritten_func + " as " + typename_arg + ")";
	}
	rewritten_query_fragment.emplace(std::make_pair(ctx->start->getStartIndex(), std::make_pair(::getFullText(ctx), rewritten_func.c_str())));
}

template <class T>
static void 
handleLocalIdQuotingFuncRefNoArg(T ctx, size_t geospatial_start_index, int &offset1, std::string &expr, std::vector<size_t> keysToRemove)
{
	/* quoting local_id here so as to remove possibility of multiple rewrites in a single context */
	for (auto &entry : local_id_positions)
	{
		if(entry.first >= ctx->start->getStartIndex() && entry.first <= geospatial_start_index)
		{
			/* Here we are quoting local_id which are before the function name */
			int local_index = (int)entry.first - ctx->start->getStartIndex() + offset1;
			if(expr.substr(local_index, entry.second.size()) ==  entry.second)
			{
				keysToRemove.push_back(entry.first);
				expr = expr.substr(0, local_index) + "\"" + entry.second + "\"" + expr.substr(local_index + entry.second.size());
				offset1 += 2;
			}
		}
	}
	for (const auto &key : keysToRemove) local_id_positions.erase(key);
	keysToRemove.clear();
}

static void
handleGeospatialFunctionsInFunctionCall(TSqlParser::Function_callContext *ctx)
{
	/* Handles rewrite of geospatial function calls */
	if (ctx->spatial_proc_name_server_database_schema())
	{
		if (ctx->spatial_proc_name_server_database_schema()->schema) throw PGErrorWrapperException(ERROR, ERRCODE_FEATURE_NOT_SUPPORTED, "Remote procedure/function reference with 4-part object name is not currently supported in Babelfish", getLineAndPos(ctx));

		/* This if-elseIf clause rewrites the query in case of geospatial function calls */
		if (ctx->spatial_proc_name_server_database_schema()->geospatial_func_arg() && ctx->function_arg_list())
			rewrite_function_call_dot_func_ref_args(ctx);
		else if (ctx->spatial_proc_name_server_database_schema()->geospatial_func_no_arg() && !ctx->function_arg_list())
			rewrite_function_call_geospatial_func_ref_no_arg(ctx);
	}
}

static void
validateXMLFunctionArgs(TSqlParser::Xml_func_argContext *xml_func, TSqlParser::Expression_listContext *expr_list)
{
	/* XML EXIST function requires only 1 argument */
	if (xml_func->EXIST() && (expr_list == NULL || expr_list->expression().size() != 1))
		throw PGErrorWrapperException(ERROR, ERRCODE_UNDEFINED_FUNCTION, "The exist function requires 1 argument(s).", getLineAndPos(xml_func));

	/* XML VALUE function requires only 2 argument */
	if (xml_func->VALUE() && (expr_list == NULL || expr_list->expression().size() != 2))
		throw PGErrorWrapperException(ERROR, ERRCODE_UNDEFINED_FUNCTION, "The value function requires 2 argument(s).", getLineAndPos(xml_func));

	/* Only String Literal is allowed as agument for XML Functions */
	if (expr_list)
	{
		std::vector<TSqlParser::ExpressionContext *> expression_list = expr_list->expression();
		for (size_t i = 0; i < expression_list.size(); ++i)
		{
			TSqlParser::ExpressionContext *expr = expression_list[i];
			if (!(dynamic_cast<TSqlParser::Constant_exprContext*>(expr) && static_cast<TSqlParser::Constant_exprContext*>(expr)->constant()->char_string()))
				throw PGErrorWrapperException(ERROR, 
						ERRCODE_INVALID_PARAMETER_VALUE, 
						format_errmsg("The argument %d of the XML data type method \"%s\" must be a string literal.", 
										(i+1), ::getFullText(xml_func).c_str()), 
						getLineAndPos(expr));
		}
	}
}

static void
handleXMLFunctionsInFunctionCall(TSqlParser::Function_callContext *ctx)
{
	/* Handles rewrite of xml function calls */
	if (ctx->xml_proc_name_table_column())
	{
		/* validate the xml method arguments before rewriting */
		validateXMLFunctionArgs(ctx->xml_proc_name_table_column()->xml_func_arg(), ctx->expression_list());

		rewrite_function_call_dot_func_ref_args(ctx);
	}
}

static void 
handleClrUdtFuncCall(TSqlParser::Clr_udt_func_callContext *ctx)
{
	/* checking if CLR_UDT types */
	if(ctx != NULL && !ctx->DOT().empty())
	{
		std::vector<TSqlParser::Method_callContext *> method_calls = ctx->method_call();
		for (size_t i = 0; i < method_calls.size(); ++i)
		{
			TSqlParser::Method_callContext *method = method_calls[i];
			size_t ind = -1;
			if (i == 0)
			{
				if(ctx->local_id()) ind = ctx->local_id()->stop->getStopIndex();
				else if(ctx->subquery()) ind = ctx->subquery()->stop->getStopIndex();
				else if(ctx->function_call()) ind = ctx->function_call()->stop->getStopIndex();
				else if(ctx->RR_BRACKET()) ind = ctx->RR_BRACKET()->getSymbol()->getStopIndex();
				else if(ctx->datatype_coloncolon_methods()) ind = ctx->datatype_coloncolon_methods()->stop->getStopIndex();
			}
			else ind = method_calls[i-1]->stop->getStopIndex();

			/* rewriting the query in case of geospatial function calls */
			if (method->spatial_methods())
			{
				rewrite_geospatial_query_helper(ctx, method, ind);
			}

			/* rewriting the query in case of xml function calls */
			if (method->xml_methods())
			{
				/* validate the xml method arguments before rewriting */
				validateXMLFunctionArgs(method->xml_methods()->xml_func_arg(), method->xml_methods()->expression_list());

				size_t expr_list_start_index = method->xml_methods()->expression_list()->start->getStartIndex();
				size_t expr_list_stop_index = method->xml_methods()->expression_list()->stop->getStopIndex();
				rewrite_dot_func_ref_args_query_helper(ctx, method, ind, expr_list_start_index, expr_list_stop_index);
			}
		}
	}
}

static void
handleFullColumnNameCtx(TSqlParser::Full_column_nameContext *ctx)
{
	GetCtxFunc<TSqlParser::Full_column_nameContext *> getSchema = [](TSqlParser::Full_column_nameContext *o) { return o->schema; };
	GetCtxFunc<TSqlParser::Full_column_nameContext *> getTablename = [](TSqlParser::Full_column_nameContext *o) { return o->tablename; };
	
	std::string func_name;
	/* Handles rewrite of geospatial query */
	if(ctx->column_name) func_name = stripQuoteFromId(ctx->column_name);
	else if (ctx->geospatial_col())
	{
		/* Throwing error similar to TSQL as we do not allow 4-Part name for geospatial function calls */
		if(ctx->schema) throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, format_errmsg("The multi-part identifier \"%s\" could not be bound.", ::getFullText(ctx).c_str()), getLineAndPos(ctx));
		
		/* Rewriting the query as: table.col.STX -> (table.col).STX */
		std::string ctx_str = ::getFullText(ctx);
		std::string rewritten_func_name = "(" + ctx_str.substr(0, ctx->column->stop->getStopIndex() - ctx->start->getStartIndex() + 1) + ")." + ctx_str.substr(ctx->geospatial_col()->start->getStartIndex() - ctx->start->getStartIndex());
		rewritten_query_fragment.emplace(std::make_pair(ctx->start->getStartIndex(), std::make_pair(ctx_str, rewritten_func_name.c_str())));
	}
	
	std::string rewritten_name = rewrite_column_name_with_omitted_schema_name(ctx, getSchema, getTablename);
	std::string rewritten_schema_name = rewrite_information_schema_to_information_schema_tsql(ctx, getSchema);
	if (!rewritten_name.empty())
		rewritten_query_fragment.emplace(std::make_pair(ctx->start->getStartIndex(), std::make_pair(::getFullText(ctx), rewritten_name)));
	if (pltsql_enable_tsql_information_schema && !rewritten_schema_name.empty())
		rewritten_query_fragment.emplace(std::make_pair(ctx->schema->start->getStartIndex(), std::make_pair(::getFullText(ctx->schema), rewritten_schema_name)));

	if (does_object_name_need_delimiter(ctx->tablename))
		rewritten_query_fragment.emplace(std::make_pair(ctx->tablename->start->getStartIndex(), std::make_pair(::getFullText(ctx->tablename), delimit_identifier(ctx->tablename))));

	// qualified identifier doesn't need delimiter
	if (ctx->DOT().empty() && does_object_name_need_delimiter(ctx->column_name))
		rewritten_query_fragment.emplace(std::make_pair(ctx->column_name->start->getStartIndex(), std::make_pair(::getFullText(ctx->column_name), delimit_identifier(ctx->column_name))));
}

static bool
does_object_name_need_delimiter(TSqlParser::IdContext *id)
{
	if (!id)
		return false;

	if (!id->ID() && !id->keyword())
		return false; // already delimited

	std::string id_str = ::getFullText(id);
	for (size_t i=0; i<get_num_column_names_to_be_delimited(); ++i)
	{
		const char *keyword = column_names_to_be_delimited[i];
		if (pg_strcasecmp(keyword, id_str.c_str()) == 0)
			return true;
	}
	for (size_t i=0; i<get_num_pg_reserved_keywords_to_be_delimited(); ++i)
	{
		const char *keyword = pg_reserved_keywords_to_be_delimited[i];
		if (pg_strcasecmp(keyword, id_str.c_str()) == 0)
			return true;
	}
	return false;
}

static std::string
delimit_identifier(TSqlParser::IdContext *id)
{
	return std::string("[") + ::getFullText(id) + "]";
}

/**
 * Checks if the number of format specifiers in the message
 * is exceeding the limit i.e 20
 * The logic to check number of format specifier is based on 
 * the prepare_format_string function in string.c file
 **/
static bool 
does_msg_exceeds_params_limit(const std::string& msg)
{
	//end is at msg.length() - 1 since we dont count '%' as a param if it is the last character
	int paramCount = 0, end = msg.length() - 1, idx = 0;
	
	while(idx < end)
	{
		if(msg[idx++] == '%'){
			paramCount++;
		}
	}

	return paramCount > RAISE_ERROR_PARAMS_LIMIT;
}

// getIDName() - returns the name found in one of the given TerminalNodes
//
//	We expect one non-null pointer and two null pointers.  The first (dq)
//  will be non-null if we are working with a DOUBLE_QUOTE_ID() - we
//  strip off the double-quotes and return the result.  The second (sb)
//  will be non-null if we are working with a SQUARE_BRACKET_ID() - we
//  strip off the square brackets and return the result.  The last (id)
//  will be non-null if we are working on an ID() - we just return the
//  name itself.
static std::string
getIDName(TerminalNode *dq, TerminalNode *sb, TerminalNode *id)
{
	Assert(dq || sb || id);

	if (dq)
	{
		std::string name{dq->getSymbol()->getText()};
		Assert(name.front() == '"');
		Assert(name.back() == '"');

		name = name.substr(1, name.size() - 2);

		return name;
	}
	else if (sb)
	{
		std::string name{sb->getSymbol()->getText()};
		Assert(name.front() == '[');
		Assert(name.back() == ']');

		name = name.substr(1, name.size() - 2);

		return name;
	}
	else
	{
		return std::string(id->getSymbol()->getText());
	}
}

// rewriteDoubleQuotedString() - change double-quoted string to single-quoted
// A double-quoted string must be changed to a single-quoted string
// since PG accepts only single quotes as string delimiters. This requires:
// - change the enclosing quotes to single quotes
// - escape any single quotes in the string by doubling them
// - unescape any double quotes
std::string 
rewriteDoubleQuotedString(const std::string strDoubleQuoted)
{
	std::string str = strDoubleQuoted;

	Assert(str.front() == '"');
	Assert(str.back() == '"');

	// For any embedded single-quotes, these must be escaped by doubling them
	for (size_t i = str.find("\'", 1);  // start at pos 1: char 0 has the enclosing quote
		i != std::string::npos;   
		i = str.find("\'", i + 2) )
	{
		str.replace(i, 1, "''");	    // Change single quote to 2 single-quotes					
	}

	// Now change the enclosing quotes, i.e. from "foo" to 'foo'
	// Must do this after embedded single-quote handling above
	str.front() = '\'';
	str.back() = '\'';

	// For any embedded double-quotes, these must be un-escaped by removing one of the two
	for (size_t i = str.find("\"\"", 1);  // Start at pos 1: char 0 has the enclosing quote
		i != std::string::npos; 
		i = str.find("\"\"", i + 1) )
	{
		str.replace(i, 2, "\"");	     // Remove one of the double quotes
	}

	return str;
}

// Escape double quotes by doubling them
std::string 
escapeDoubleQuotes(const std::string strWithDoubleQuote)
{
	std::string quote = "\"";
	std::string str = strWithDoubleQuote;

	// If the string contains embedded quotes, these must be escaped by doubling them
	for (size_t i = str.find(quote, 1);  // Start at pos 1: char 0 has the enclosing delimiter
		i != std::string::npos;   
		i = str.find(quote, i + 2) )
	{
		str.replace(i, 1, quote+quote);	 // Change quote to 2 quotes					
	}

	return str;
}

PLtsql_stmt *
makeChangeDbOwnerStatement(TSqlParser::Alter_authorizationContext *ctx)
{
	PLtsql_stmt_change_dbowner *result = (PLtsql_stmt_change_dbowner *) palloc0(sizeof(*result));

	result->cmd_type = PLTSQL_STMT_CHANGE_DBOWNER;
	result->lineno = getLineNo(ctx);
	
	// 'table' represents the actual database name in the grammar
	std::string db_name_str = stripQuoteFromId(ctx->entity_name()->table);
	result->db_name = pstrdup(downcase_truncate_identifier(db_name_str.c_str(), db_name_str.length(), true));
	
	// Login name for the new owner
	std::string new_owner_name_str = stripQuoteFromId(ctx->authorization_grantee()->id());
	result->new_owner_name = pstrdup(downcase_truncate_identifier(new_owner_name_str.c_str(), new_owner_name_str.length(), true));

	return (PLtsql_stmt *) result;
}

static PLtsql_stmt *
makeAlterDatabaseStatement(TSqlParser::Alter_databaseContext *ctx)
{
	PLtsql_stmt_alter_db *result = (PLtsql_stmt_alter_db *) palloc0(sizeof(*result));

	result->cmd_type = PLTSQL_STMT_ALTER_DB;
	result->lineno = getLineNo(ctx);

	/* old_db_name stays NULL for ALTER DATABASE CURRENT */
	if (ctx->database)
	{
		std::string old_db_name_str = stripQuoteFromId(ctx->database);

		result->old_db_name = pstrdup(downcase_truncate_identifier(old_db_name_str.c_str(), old_db_name_str.length(), true));
	}

	if (ctx->new_name)
	{
		std::string new_old_name_str = stripQuoteFromId(ctx->new_name);

		result->new_db_name = pstrdup(downcase_truncate_identifier(new_old_name_str.c_str(), new_old_name_str.length(), true));
	}
	else if (ctx->collation())
	{
		std::string collation_str = stripQuoteFromId(ctx->collation()->id());

		result->collation = pstrdup(collation_str.c_str());
	}

	for (auto option : ctx->database_optionspec())
	{
		const char *key = NULL;
		int			value = 0;

		/* the unsupported feature handler has rejected anything else */
		if (getDatabaseOption(option, &key, &value))
			result->options = lappend(result->options,
									  makeDefElem(pstrdup(key), (Node *) makeInteger(value), -1));
	}

	return (PLtsql_stmt *) result;
}

// Look for '<number>E' : T-SQL allows the exponent to be omitted (defaults to 0), but PG raises an error 
// The REAL token is generated by the lexer; check the actual string to see if this is REAL notation	
// Notes: 
//  * the mantissa may also start with a '.', i.e. '.5e'
//  * the exponent may just be a + or - sign (means '0'; 1e+ ==> 1e0 )
void
handleFloatWithoutExponent(TSqlParser::ConstantContext *ctx) 
{
	std::string str = getFullText(ctx);

	// Check for case where exponent is only a sign: 2E+ , 2E-
	if ((str.back() == '+') || (str.back() == '-'))
	{
		// remove terminating sign	
		str.pop_back();

		if ((str.back() == 'E') || (str.back() == 'e'))
		{
			// ends in 'E+' or 'E-', continue below
		}
		else 
		{
			// Whatever it is, it's not the notation we're looking for 
			return;
		}
	}

	if ((str.back() == 'E') || (str.back() == 'e'))
	{
		// remove terminating E
		str.pop_back();

		if ((str.front() == '+') || (str.front() == '-'))
		{
			 // remove leading sign
			 str.erase(0,1);
		}

		// Now check if this is a valid number. Note that it may start or end with '.' 
		// but in both cases it must have at least one digit as well.  
		size_t dot = str.find(".");
		if (dot != std::string::npos)
		{
			 // remove the dot
			 str.erase(dot,1);
		}
    
		// What we have left now should be all digits
		bool is_number = true;
		if (str.length() == 0) 
		{
			is_number = false;
		}
		else
    	{
			for(size_t i = 0; i < str.length(); i++) 
			{
			    if (!isdigit(str[i])) 
			    {
			    	is_number = false;
			    	break;
			    }
			}
		}
	
		if (is_number)
		{
			// Rewrite the exponent by adding a '0'
			std::string str1 = getFullText(ctx);
			size_t startPosition = ctx->start->getStartIndex();
			if (in_execute_body_batch_parameter) startPosition += fragment_EXEC_prefix.length(); // add length of prefix prepended internally for execute_body_batch
			rewritten_query_fragment.emplace(std::make_pair(startPosition, std::make_pair(str1, str1+"0")));
		}
	}
	return;
}

static void 
handleTableConstraintWithoutComma(TSqlParser::Column_def_table_constraintsContext *ctx)
{
	/*
	 * It is not documented but it seems T-SQL allows that column-definition is followed by table-constraint without COMMA.
	 * PG backend parser will throw a syntax error when this kind of query is inputted.
	 * It is not easy to add a rule accepting this syntax to backend parser because of many shift/reduce conflicts.
	 * To handle this case, add a compensation COMMA between column-definition and table-constraint here.
	 *
	 * This handling should be only applied to table-constraint following column-definition. Other cases (such as two column definitions without comma) should still throw a syntax error.
	 */
	ParseTree* prev_child = nullptr;
	for (ParseTree* child : ctx->children)
	{
		TSqlParser::Column_def_table_constraintContext* cdtctx = dynamic_cast<TSqlParser::Column_def_table_constraintContext*>(child);
		if (cdtctx && cdtctx->table_constraint())
		{
			TSqlParser::Column_def_table_constraintContext* prev_cdtctx = (prev_child ? dynamic_cast<TSqlParser::Column_def_table_constraintContext*>(prev_child) : nullptr);
			if (prev_cdtctx && prev_cdtctx->column_definition())
			{
				rewritten_query_fragment.emplace(std::make_pair(cdtctx->start->getStartIndex(), std::make_pair("", ","))); // add comma
			}
		}
		prev_child = child;
	}
	return;
}

static void
handleBitNotOperator(TSqlParser::Unary_op_exprContext *ctx)
{
	// For the bit negation unary operator ('~') always add a space ahead of it as there may be a '+' or '-' preceding it (but we cannot immediately tell from
	// the current context). Also add a space behind it, depending on whether specific characters follow directly without an intervening space.
	if (ctx->BIT_NOT())
	{
		std::string op   = getFullText(ctx->BIT_NOT()); // this is a bit redundant since it can only be '~', but keeping the same style as other rewrites
		std::string expr = getFullText(ctx->expression());
		std::string endSpace = "";
		if ((expr.front() == '+') || (expr.front() == '-') || (expr.front() == '@')) endSpace = " ";
		size_t startPosition = ctx->BIT_NOT()->getSymbol()->getStartIndex();
		rewritten_query_fragment.emplace(std::make_pair(startPosition, std::make_pair(op, " "+op+endSpace)));
	}
	return;
}

static void
handleBitOperators(TSqlParser::Plus_minus_bit_exprContext *ctx)
{
	// For the bit operators AND, OR , XOR ('&', '|', '^') add a space behind it, depending on whether specific characters follow directly without an intervening space.
	if (ctx->BIT_AND() || ctx->BIT_OR() || ctx->BIT_XOR())
	{
		Assert(ctx->expression(1));
		std::string expr = getFullText(ctx->expression(1));
		if ((expr.front() = '+') || (expr.front() = '-') || (expr.front() = '@')) 
		{
			std::string op = getFullText(ctx->op);
			size_t startPosition = ctx->op->getStartIndex();
			rewritten_query_fragment.emplace(std::make_pair(startPosition, std::make_pair(op, op+" ")));
		}
	}
	return;
}

static void
handleModuloOperator(TSqlParser::Mult_div_percent_exprContext *ctx)
{
	// For the modulo operator ('%') add a space behind it, depending on whether specific characters follow directly without an intervening space.
	if (ctx->PERCENT_SIGN())
	{
		Assert(ctx->expression(1));	
		std::string expr = getFullText(ctx->expression(1));
		if ((expr.front() == '+') || (expr.front() == '-') || (expr.front() == '@')) 
		{
			std::string op = getFullText(ctx->PERCENT_SIGN()); // this is a bit redundant since it can only be '%', but keeping the same style as other rewrites
			size_t startPosition = ctx->PERCENT_SIGN()->getSymbol()->getStartIndex();
			rewritten_query_fragment.emplace(std::make_pair(startPosition, std::make_pair(op, op+" ")));
		}
	}
	return;
}

void handleAtAtVarInPredicate(TSqlParser::PredicateContext *ctx)
{
	// For comparison operators directly followed by an '@@' variable, insert a space 
	// to avoid these being parsed incorrectly by PG; this applies to these following 
	// character sequences: =@@, >@@, <@@ as well as !=@ (single-@ variable)
	// Note: this issue does occur for assignments like 'SET @v=@@spid' or column aliases like 'SELECT a=@@spid'
	// Note: parameter defaults and named parameters are handled separately

	if ((ctx->comparison_operator()) && (ctx->expression().size() > 1))
	{
		std::string op = getFullText(ctx->comparison_operator());		
		if ((op.back() == '=') || 
		    (op.back() == '>') || 
		    (op.back() == '<'))
		{
			// The operator must be followed immediately by the variable without any character in between
			Assert(ctx->expression(1));
			size_t startPosition = ctx->expression(1)->start->getStartIndex();
			if ((startPosition - ctx->comparison_operator()->stop->getStopIndex()) == 1)
			{
				std::string var = getFullText(ctx->expression(1));
				// The subsequent expression must be a variable starting with '@@'
				if (var.front() == '@') 
				{
					if ((var.at(1) == '@') || (pg_strncasecmp(op.c_str(), "!=", 2) == 0))
					{
						// Insert a space before the variable name
						rewritten_query_fragment.emplace(std::make_pair(startPosition, std::make_pair(var, " "+var)));
					}
				}
			}
		}
	}
	return;
}

static void
handleOrderByOffsetFetch(TSqlParser::Order_by_clauseContext *ctx)
{
	// Add brackets around the expressions for OFFSET..ROWS and FETCH..ROWS
	
	if (ctx->offset_exp) 
	{
		// Do not rewrite the entire expression since that will break the logic in the mutator when there is something inside the
		// expression that also needs rewriting (like a local variable @p which needs to be rewritten as "@p").
		// Instead, insert an opening and closing bracket in the right places.
		// Also, do not add a rewrite at the start position of the expression since there may be an '@' for a local var
		// at that position and the rewrite to double-quote the variable will be lost as a result.
		rewritten_query_fragment.emplace(std::make_pair((ctx->offset_exp->start->getStartIndex() - 1), std::make_pair("", " (")));
		rewritten_query_fragment.emplace(std::make_pair((ctx->offset_exp->stop->getStopIndex() + 1), std::make_pair("", ") ")));
	}
	
	if (ctx->fetch_exp) 
	{
		// See comment for offset_exp above.
		rewritten_query_fragment.emplace(std::make_pair((ctx->fetch_exp->start->getStartIndex() - 1), std::make_pair("", " (")));
		rewritten_query_fragment.emplace(std::make_pair((ctx->fetch_exp->stop->getStopIndex() + 1), std::make_pair("", ") ")));
	}

	return;
}

// Determine if a variable name contains a hash or starts with @@: these need special handling 
// since the PG backend isn't able to process these names otherwise.
// For predefined global @@variables, these should not be delimited as the backend handles these already.
static bool 
isAtAtUserVarName(const std::string name)
{
	if (name.length() >= 3)
	{
		if (name.front() == '@')
		{
			if (
				(name.find_first_of("#") != std::string::npos) ||
				(name[1] == '@')
			   )
			   {
					if (name.find_first_not_of("@#$_0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ") == std::string::npos)
					{
						if (!is_tsql_atatglobalvar(name.c_str()))
						{
				 		  	return true;
				 		}
					}
			}
		}
	}
	return false;
}

// Check for same variable name as above, but delimited
static bool 
isDelimitedAtAtUserVarName(const std::string name)
{
	// Check for delimiters. Both square brackets and double quotes are used as delimiters for variable names.
	if (((name.front() == '[') && (name.back() == ']')) || ((name.front() == '"') && (name.back() == '"')))
	{
		if (isAtAtUserVarName(name.substr(1,name.length()-2)))
   		{
 		  	return true;
		}
	}
	return false;
}

// Set up rewrites for variables names containing a hash or starting with @@
static void
handleLocal_id(TSqlParser::Local_idContext *ctx, bool inSqlObject)
{
	std::string local_id = ::getFullText(ctx);
	
	// Don't do anything for a predefined T-SQL global @@variable
	if (!isAtAtUserVarName(local_id))
	{
		return;
	}

	// When this is for a table variable declaration, do not add delimiters at this point since internally the nestlevel will be attached first
	Assert(ctx->parent);	
	auto parentCtx = ctx->parent;
	if (dynamic_cast<TSqlParser::Declare_statementContext *>(parentCtx))
	{
		TSqlParser::Declare_statementContext *declareCtx = static_cast<TSqlParser::Declare_statementContext *>(parentCtx);
		if (declareCtx->table_type_definition() != nullptr)
		{
			return;
		}
	}

	// For some cases, an @@var or @var# name should not be delimited when it is referenced inside a procedure or trigger, 
	// as it will be delimited once the body is executed.
	if (inSqlObject)
	{
		if (dynamic_cast<TSqlParser::Execute_statement_arg_namedContext *>(parentCtx))
		{
			return;
		}
		if (dynamic_cast<TSqlParser::Execute_parameterContext *>(parentCtx))
		{
			return;
		}
		if (dynamic_cast<TSqlParser::Execute_var_stringContext *>(parentCtx))
		{
			return;
		}
		if (dynamic_cast<TSqlParser::Raiseerror_msgContext *>(parentCtx))
		{
			return;
		}
		if (dynamic_cast<TSqlParser::Transaction_statementContext *>(parentCtx))
		{
			return;
		}
		if (dynamic_cast<TSqlParser::Constant_LOCAL_IDContext *>(parentCtx))
		{
			Assert(parentCtx->parent);
			if (dynamic_cast<TSqlParser::Raiseerror_statementContext *>(parentCtx->parent))
			{
				return;
			}
		}
	}

	// Delimit a variable by rewriting. 
	// Using double quotes causes SELECT @@V to generate '@@V' as the result, so using square brackets instead.
	rewritten_query_fragment.emplace(std::make_pair(ctx->start->getStartIndex(), std::make_pair(local_id, "[" + local_id + "]")));
}

// Delimit a variable name directly (rather than by rewriting) 
static std::string 
delimitIfAtAtUserVarName(const std::string name)
{
	std::string str = name;
	if (isAtAtUserVarName(name))
	{
		str = "[" + str + "]";
	}
	return str;
}

// Intercept declarations of reserved names for @@ global variables
static void
CheckDeclareAtAtGlobalVarName(const std::string name, int lineNr)
{
	// @@PGERROR is a special case since that would be valid outside the Babelfish context
	if (pg_strcasecmp(name.c_str(), "@@PGERROR") == 0)
	{
		throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, format_errmsg("Incorrect syntax near '%s': this is a reserved variable name in Babelfish.", name.c_str()), lineNr, 0);
	}

	if (is_tsql_atatglobalvar(name.c_str()))
	{
		throw PGErrorWrapperException(ERROR, ERRCODE_SYNTAX_ERROR, format_errmsg("Incorrect syntax near '%s'.", name.c_str()), lineNr, 0);
	}
}

/*
 * Retrieves the token from a Function_optionContext.
 * Note: All function options (EXECUTE AS, INLINE, SCHEMABINDING) are currently ignored during parsing time.
 * This function is used to identify which option is present for potential future implementation.
 *
 * @param o The Function_optionContext to examine
 * @return The corresponding terminal node, or nullptr if no valid option is found
 */
static antlr4::tree::TerminalNode *
getTokenFromFunctionOption(TSqlParser::Function_optionContext* o) {
	if (o->execute_as_clause())
		return o->execute_as_clause()->CALLER();
	if (o->inline_clause())
		return o->inline_clause()->INLINE();
	if (o->SCHEMABINDING())
		return o->SCHEMABINDING();
	return nullptr;
}
