/*-------------------------------------------------------------------------
 *
 * server_counters.h
 *	  Counters of the whole server for the system views (sys.dm_io_virtual_file_stats,
 *	  sys.dm_os_performance_counters, sys.dm_os_wait_stats, ...).
 *
 * They live in shared memory that babelfishpg_tds reserves, as that is the
 * library that is loaded at the start.  babelfishpg_tsql finds them through the
 * rendezvous variable BBF_COUNTERS_RENDEZVOUS.  See tdscounters.c.
 *
 *-------------------------------------------------------------------------
 */
#ifndef BBF_SERVER_COUNTERS_H
#define BBF_SERVER_COUNTERS_H

#include "port/atomics.h"
#include "datatype/timestamp.h"
#include "storage/lwlock.h"
#include "storage/spin.h"

#define BBF_COUNTERS_RENDEZVOUS "BabelfishServerCounters"

/* What a session counts.  One array for each ProcNumber, which only its session writes. */
typedef enum BbfSessionCounter
{
	BBF_SC_BATCHES,
	BBF_SC_LOGINS,
	BBF_SC_LOGOUTS,
	BBF_SC_RESETS,
	BBF_SC_ATTENTIONS,
	BBF_SC_COMPILATIONS,
	BBF_SC_LOCK_TIMEOUTS,
	BBF_SC_ERRORS,
	/* waits that the session measures itself: number, microseconds, longest */
	BBF_SC_NETWORK_WAITS,
	BBF_SC_NETWORK_US,
	BBF_SC_NETWORK_MAX_US,
	BBF_SC_WAITFOR_WAITS,
	BBF_SC_WAITFOR_US,
	BBF_SC_WAITFOR_MAX_US,
	BBF_SC_COUNT
} BbfSessionCounter;

typedef struct BbfSessionCounters
{
	pg_attribute_aligned(PG_CACHE_LINE_SIZE) pg_atomic_uint64 c[BBF_SC_COUNT];
} BbfSessionCounters;

/* What is counted for each database: added up by a session, sent once per batch. */
typedef enum BbfDbCounter
{
	BBF_DC_READS,				/* 8 KB pages */
	BBF_DC_READ_US,
	BBF_DC_WRITES,
	BBF_DC_WRITE_US,
	BBF_DC_XACTS,
	BBF_DC_WRITE_XACTS,
	BBF_DC_COUNT
} BbfDbCounter;

typedef struct BbfDbCounters
{
	pg_attribute_aligned(PG_CACHE_LINE_SIZE) pg_atomic_uint32 dbid; /* 0: not in use */
	pg_atomic_uint64 c[BBF_DC_COUNT];
} BbfDbCounters;

/* More databases than this are counted together with master. */
#define BBF_MAX_DB_COUNTERS 1024

/* What PostgreSQL counts for the whole server, see bbf_server_total(). */
typedef enum BbfServerTotal
{
	BBF_ST_READS,				/* 8 KB pages */
	BBF_ST_READ_US,
	BBF_ST_WRITES,
	BBF_ST_WRITE_US,
	BBF_ST_HITS,
	BBF_ST_CHECKPOINT_PAGES,
	BBF_ST_LAZY_WRITES,
	BBF_ST_BUFFER_ALLOCS,
	BBF_ST_WAL_READS,
	BBF_ST_WAL_READ_BYTES,
	BBF_ST_WAL_READ_US,
	BBF_ST_WAL_WRITES,
	BBF_ST_WAL_WRITE_BYTES,
	BBF_ST_WAL_WRITE_US,
	BBF_ST_WAL_FSYNCS,
	BBF_ST_WAL_FSYNC_US,
	BBF_ST_SESSION_READS,		/* number of reads that a session waited for */
	BBF_ST_SESSION_READ_US,
	BBF_ST_SESSION_WAL_FSYNCS,	/* the same for the WAL */
	BBF_ST_SESSION_WAL_FSYNC_US,
	BBF_ST_DEADLOCKS,
	/* from here on not read from the statistics, but made to never go back */
	BBF_ST_STATISTICS,
	BBF_ST_MASTER_READS = BBF_ST_STATISTICS,
	BBF_ST_MASTER_READ_US,
	BBF_ST_MASTER_WRITES,
	BBF_ST_MASTER_WRITE_US,
	BBF_ST_FULL_SCANS,
	BBF_ST_INDEX_SCANS,
	BBF_ST_CPU_USER_MS,
	BBF_ST_CPU_SYSTEM_MS,
	BBF_ST_PAGE_FAULTS,
	BBF_ST_COUNT
} BbfServerTotal;

/* Waits for locks, by the name of SQL Server; the background worker looks for them */
typedef enum BbfLockWait
{
	BBF_LW_SCH_S,
	BBF_LW_SCH_M,
	BBF_LW_S,
	BBF_LW_U,
	BBF_LW_X,
	BBF_LW_IX,
	BBF_LW_SIX,
	BBF_LW_COUNT
} BbfLockWait;

typedef struct BbfLockWaitCounter
{
	pg_atomic_uint64 waits;
	pg_atomic_uint64 us;
	pg_atomic_uint64 max_us;
} BbfLockWaitCounter;

/* What the buffers did, now and then: for the page life expectancy and the hit ratio */
#define BBF_HISTORY 361
#define BBF_HISTORY_SECONDS 10

typedef struct BbfBufferHistory
{
	TimestampTz time;
	uint64		allocs;
	uint64		hits;
	uint64		reads;
} BbfBufferHistory;

typedef struct BbfServerCounters
{
	slock_t		mutex;			/* for last, offset and the history */
	int			nhistory;		/* number of entries ever written */
	BbfBufferHistory history[BBF_HISTORY];
	BbfLockWaitCounter lock_waits[BBF_LW_COUNT];
	uint64		last[BBF_ST_COUNT]; /* the value of the source when it was last read */
	int64		offset[BBF_ST_COUNT];	/* what has to be added to it */
	TimestampTz reset[BBF_ST_STATISTICS];	/* when the statistics were reset */
	int			scans_tranche;
	LWLock		scans_lock;		/* one session at a time adds up BBF_ST_FULL_SCANS */

	/* temporary files: those are not in the statistics of PostgreSQL */
	pg_atomic_uint64 tempfile[BBF_DC_WRITE_US + 1];

	int			nsessions;		/* entries of session[] */
	BbfDbCounters db[BBF_MAX_DB_COUNTERS];
	BbfSessionCounters session[FLEXIBLE_ARRAY_MEMBER];
} BbfServerCounters;

/* Why a source can say less than before, see never_back() in tdscounters.c */
typedef enum BbfGoesBack
{
	BBF_BACK_GONE,				/* a part of the sum is gone, the rest goes on */
	BBF_BACK_LATE				/* a part of it is late, it will come */
} BbfGoesBack;

/* What the rendezvous variable points to */
typedef struct BbfCountersApi
{
	BbfServerCounters *shared;
	BbfSessionCounters *mine;	/* NULL if this is not a TDS session */
	uint64		(*server_total) (BbfServerTotal which, Oid pg_database);
	uint64		(*never_back) (BbfServerTotal which, uint64 value, BbfGoesBack why);
} BbfCountersApi;

/* Count something in this session.  Nobody else writes here, so no locked instruction is needed. */
static inline void
bbf_count(BbfCountersApi *api, BbfSessionCounter which, uint64 n)
{
	if (api != NULL && api->mine != NULL)
		pg_atomic_write_u64(&api->mine->c[which], pg_atomic_read_u64(&api->mine->c[which]) + n);
}

static inline void
bbf_count_max(BbfCountersApi *api, BbfSessionCounter which, uint64 n)
{
	if (api != NULL && api->mine != NULL && n > pg_atomic_read_u64(&api->mine->c[which]))
		pg_atomic_write_u64(&api->mine->c[which], n);
}

/* The sum over all sessions, those that have ended included; for a maximum the largest. */
static inline uint64
bbf_session_total(BbfCountersApi *api, BbfSessionCounter which)
{
	uint64		total = 0;

	for (int i = 0; i < api->shared->nsessions; i++)
	{
		uint64		n = pg_atomic_read_u64(&api->shared->session[i].c[which]);

		if (which == BBF_SC_NETWORK_MAX_US || which == BBF_SC_WAITFOR_MAX_US)
			total = Max(total, n);
		else
			total += n;
	}
	return total;
}

#endif							/* BBF_SERVER_COUNTERS_H */
