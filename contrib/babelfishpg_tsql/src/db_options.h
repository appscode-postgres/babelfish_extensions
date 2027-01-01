#ifndef BBF_DB_OPTIONS_H
#define BBF_DB_OPTIONS_H

/*
 * ALTER DATABASE ... SET options.
 *
 * Values are integers.  Booleans are 0/1.  recovery_model and page_verify use
 * the numbers of sys.databases.  The same keys are used in the "properties"
 * column of sys.babelfish_sysdatabases, for the options that are recorded.
 */
#define BBF_RECOVERY_FULL			1
#define BBF_RECOVERY_BULK_LOGGED	2
#define BBF_RECOVERY_SIMPLE			3

#define BBF_PAGE_VERIFY_NONE		0
#define BBF_PAGE_VERIFY_TORN_PAGE	1
#define BBF_PAGE_VERIFY_CHECKSUM	2

#ifdef __cplusplus
extern "C" {
#endif

/* true if PostgreSQL already behaves the way the requested value describes */
extern bool bbf_db_option_is_truthful(const char *key, int value);

/* validate and apply the options of one ALTER DATABASE statement */
extern void bbf_alter_database_set(const char *dbname, List *options);
extern void bbf_alter_database_collate(const char *dbname, const char *collation);

/* recorded value of an option, or defval if it was never set */
extern int	bbf_server_compatibility_level(void);
extern int	bbf_get_db_option(const char *dbname, const char *key, int defval);

/* Send an informational message to the client, as PRINT does */
extern void bbf_send_info(int number, const char *message);

#ifdef __cplusplus
}
#endif

#endif
