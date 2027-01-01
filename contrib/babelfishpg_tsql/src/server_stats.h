/*-------------------------------------------------------------------------
 *
 * server_stats.h
 *	  What server_stats.c and server_info.c share.
 *
 *-------------------------------------------------------------------------
 */
#ifndef BBF_SERVER_STATS_H
#define BBF_SERVER_STATS_H

#include "server_counters.h"

/* The counters, NULL if babelfishpg_tds was not loaded at the start */
extern BbfCountersApi *bbf_counters(void);

/* May the login see the state of the server?  The second one raises the error of SQL Server. */
extern bool bbf_has_server_state(void);
extern void bbf_require_server_state(void);

/* The database (sys.databases.database_id) of a schema; the hash table is a cache for the caller */
extern HTAB *bbf_schema_db_cache(MemoryContext context);
extern int16 bbf_schema_db(HTAB *cache, Oid nspid);

#endif							/* BBF_SERVER_STATS_H */
