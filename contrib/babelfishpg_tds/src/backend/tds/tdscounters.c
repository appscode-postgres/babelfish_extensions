/*-------------------------------------------------------------------------
 *
 * tdscounters.c
 *	  Counters of the whole server for the system views, see server_counters.h.
 *
 * SQL Server counts since its start, and a counter never goes back.  What
 * PostgreSQL counts itself is taken from its cumulative statistics, but these
 * survive a restart and somebody can reset them.  So their values at the start
 * are taken off, by a background worker that reads them once, and a reset is
 * noticed by the smaller value, see never_back().
 *
 * PostgreSQL does not know the databases of T-SQL, they are schemas to it.  Each
 * session adds up what it read and wrote, and adds that to the counters of its
 * current database after each batch.  What the background processes write, and
 * sessions on the PostgreSQL port do, is in the statistics of the server only;
 * the views show this rest for master.
 *
 * A session counts into its own cache lines without locked instructions, and into
 * those of the database once per batch.  Nothing here costs a small statement
 * anything that can be measured.
 *
 *-------------------------------------------------------------------------
 */
#include "postgres.h"

#include "access/xact.h"
#include "executor/instrument.h"
#include "miscadmin.h"
#include "pgstat.h"
#include "postmaster/bgworker.h"
#include "postmaster/interrupt.h"
#include "storage/ipc.h"
#include "storage/latch.h"
#include "storage/lock.h"
#include "storage/lwlock.h"
#include "storage/proc.h"
#include "storage/procnumber.h"
#include "storage/shmem.h"
#include "utils/backend_status.h"
#include "utils/guc.h"
#include "utils/memutils.h"
#include "utils/timestamp.h"

#include "src/include/tds_int.h"
#include "src/server_counters.h"

#define TEMPDB_DBID 2

PGDLLEXPORT pg_noreturn void TdsCountersMain(Datum main_arg);

static uint64 server_total(BbfServerTotal which, Oid pg_database);
static uint64 never_back(BbfServerTotal which, uint64 value, BbfGoesBack why);

static BbfCountersApi api = {NULL, NULL, server_total, never_back};

static BufferUsage sent_usage;	/* pgBufferUsage when it was last sent */
static uint64 xacts;			/* transactions that have not been sent yet */
static uint64 write_xacts;
static bool logged_in = false;

static Size
session_entries(void)
{
	return MaxBackends + NUM_AUXILIARY_PROCS;
}

Size
TdsCountersShmemSize(void)
{
	return add_size(offsetof(BbfServerCounters, session),
					mul_size(sizeof(BbfSessionCounters), session_entries()));
}

/* The caller holds AddinShmemInitLock */
void
TdsCountersShmemInit(void)
{
	bool		found;

	api.shared = (BbfServerCounters *) ShmemInitStruct("Babelfish server counters", TdsCountersShmemSize(), &found);
	if (!found)
	{
		BbfServerCounters *shared = api.shared;

		memset(shared, 0, TdsCountersShmemSize());
		SpinLockInit(&shared->mutex);
		for (int i = 0; i < lengthof(shared->tempfile); i++)
			pg_atomic_init_u64(&shared->tempfile[i], 0);
		for (int i = 0; i < BBF_MAX_DB_COUNTERS; i++)
		{
			pg_atomic_init_u32(&shared->db[i].dbid, 0);
			for (int j = 0; j < BBF_DC_COUNT; j++)
				pg_atomic_init_u64(&shared->db[i].c[j], 0);
		}
		for (int i = 0; i < BBF_LW_COUNT; i++)
		{
			pg_atomic_init_u64(&shared->lock_waits[i].waits, 0);
			pg_atomic_init_u64(&shared->lock_waits[i].us, 0);
			pg_atomic_init_u64(&shared->lock_waits[i].max_us, 0);
		}
		shared->scans_tranche = LWLockNewTrancheId();
		LWLockInitialize(&shared->scans_lock, shared->scans_tranche);
		shared->nsessions = (int) session_entries();
		for (int i = 0; i < shared->nsessions; i++)
			for (int j = 0; j < BBF_SC_COUNT; j++)
				pg_atomic_init_u64(&shared->session[i].c[j], 0);
	}
	LWLockRegisterTranche(api.shared->scans_tranche, "BabelfishServerCounters");
	*((BbfCountersApi **) find_rendezvous_variable(BBF_COUNTERS_RENDEZVOUS)) = &api;
}

/*
 * Called while the library is loaded at the start of the server.
 *
 * Without the time of the reads and writes, the views could only say that the
 * disk needs 0 ms.  PostgreSQL leaves that off because the clock is slow on a few
 * machines.  It is read twice for each page from outside of the shared buffers, and
 * for each write of the WAL, never for a page that is found in memory.  Who has
 * such a machine can switch it off in postgresql.conf, as this is only a default.
 */
void
TdsCountersRegister(void)
{
	BackgroundWorker worker;

	SetConfigOption("track_io_timing", "on", PGC_POSTMASTER, PGC_S_DYNAMIC_DEFAULT);
	SetConfigOption("track_wal_io_timing", "on", PGC_POSTMASTER, PGC_S_DYNAMIC_DEFAULT);

	memset(&worker, 0, sizeof(worker));
	worker.bgw_flags = BGWORKER_SHMEM_ACCESS;
	worker.bgw_start_time = BgWorkerStart_ConsistentState;
	worker.bgw_restart_time = 10;
	strlcpy(worker.bgw_library_name, "babelfishpg_tds", MAXPGPATH);
	strlcpy(worker.bgw_function_name, "TdsCountersMain", BGW_MAXLEN);
	strlcpy(worker.bgw_name, "babelfish server counters", BGW_MAXLEN);
	strlcpy(worker.bgw_type, "babelfish server counters", BGW_MAXLEN);
	RegisterBackgroundWorker(&worker);
}

static void
count_xact(XactEvent event, void *arg)
{
	if (event == XACT_EVENT_PRE_COMMIT)
	{
		if (TransactionIdIsValid(GetTopTransactionIdIfAny()))
			write_xacts++;
	}
	else if (event == XACT_EVENT_COMMIT || event == XACT_EVENT_ABORT)
		xacts++;
}

static void
count_logout(int code, Datum arg)
{
	TdsCountersSend();
	if (logged_in)
		bbf_count(&api, BBF_SC_LOGOUTS, 1);
	logged_in = false;
	api.mine = NULL;
}

/* A session begins to count: after the login */
void
TdsCountersLogin(void)
{
	static bool registered = false;

	if (api.shared == NULL || MyProcNumber < 0 || MyProcNumber >= api.shared->nsessions)
		return;
	api.mine = &api.shared->session[MyProcNumber];
	if (!logged_in)
	{
		logged_in = true;
		sent_usage = pgBufferUsage;
		bbf_count(&api, BBF_SC_LOGINS, 1);
	}
	if (!registered)
	{
		registered = true;
		RegisterXactCallback(count_xact, NULL);
		on_shmem_exit(count_logout, 0);
	}
}

void
TdsCount(int which, uint64 n)
{
	bbf_count(&api, (BbfSessionCounter) which, n);
}

/*
 * The client did not take what was sent, or took its time.
 */
void
TdsCountNetworkWait(uint64 microseconds)
{
	bbf_count(&api, BBF_SC_NETWORK_WAITS, 1);
	bbf_count(&api, BBF_SC_NETWORK_US, microseconds);
	bbf_count_max(&api, BBF_SC_NETWORK_MAX_US, microseconds);
}

/*
 * The counters of a database, NULL if there is no room.  An entry is never given
 * back, so the search ends at the first free one, and nobody has to wait.
 */
static BbfDbCounters *
db_counters(int16 dbid)
{
	static BbfDbCounters *last = NULL;
	static int16 last_dbid = 0;

	if (dbid <= 0)
		return NULL;
	if (last != NULL && last_dbid == dbid)
		return last;
	for (int i = 0; i < BBF_MAX_DB_COUNTERS; i++)
	{
		BbfDbCounters *db = &api.shared->db[(dbid + i) % BBF_MAX_DB_COUNTERS];
		uint32		there = 0;

		if (pg_atomic_read_u32(&db->dbid) == (uint32) dbid ||
			pg_atomic_compare_exchange_u32(&db->dbid, &there, (uint32) dbid) ||
			there == (uint32) dbid)
		{
			last = db;
			last_dbid = dbid;
			return db;
		}
	}
	return NULL;
}

static void
add(pg_atomic_uint64 *to, int64 n)
{
	if (n > 0)
		pg_atomic_fetch_add_u64(to, n);
}

/*
 * After each batch: add what this session did to the counters of its database.
 */
void
TdsCountersSend(void)
{
	BufferUsage *now = &pgBufferUsage;
	BufferUsage *old = &sent_usage;
	BbfDbCounters *db;

	if (api.mine == NULL)
		return;

#define PAGES(field) (now->field - old->field)
#define MICROSECONDS(field) ((int64) (INSTR_TIME_GET_MICROSEC(now->field) - INSTR_TIME_GET_MICROSEC(old->field)))

	db = db_counters(tdsstat_current_database());
	if (db != NULL)
	{
		if (PAGES(shared_blks_read) != 0)
		{
			add(&db->c[BBF_DC_READS], PAGES(shared_blks_read));
			add(&db->c[BBF_DC_READ_US], MICROSECONDS(shared_blk_read_time));
		}
		if (PAGES(shared_blks_written) != 0)
		{
			add(&db->c[BBF_DC_WRITES], PAGES(shared_blks_written));
			add(&db->c[BBF_DC_WRITE_US], MICROSECONDS(shared_blk_write_time));
		}
		add(&db->c[BBF_DC_XACTS], (int64) xacts);
		add(&db->c[BBF_DC_WRITE_XACTS], (int64) write_xacts);
		xacts = write_xacts = 0;
	}

	/* temporary tables and the files of sorts and hashes are tempdb */
	if (PAGES(local_blks_read) != 0 || PAGES(local_blks_written) != 0 ||
		PAGES(temp_blks_read) != 0 || PAGES(temp_blks_written) != 0)
	{
		db = db_counters(TEMPDB_DBID);
		if (db != NULL)
		{
			add(&db->c[BBF_DC_READS], PAGES(local_blks_read) + PAGES(temp_blks_read));
			add(&db->c[BBF_DC_READ_US], MICROSECONDS(local_blk_read_time) + MICROSECONDS(temp_blk_read_time));
			add(&db->c[BBF_DC_WRITES], PAGES(local_blks_written) + PAGES(temp_blks_written));
			add(&db->c[BBF_DC_WRITE_US], MICROSECONDS(local_blk_write_time) + MICROSECONDS(temp_blk_write_time));
			add(&api.shared->tempfile[BBF_DC_READS], PAGES(temp_blks_read));
			add(&api.shared->tempfile[BBF_DC_READ_US], MICROSECONDS(temp_blk_read_time));
			add(&api.shared->tempfile[BBF_DC_WRITES], PAGES(temp_blks_written));
			add(&api.shared->tempfile[BBF_DC_WRITE_US], MICROSECONDS(temp_blk_write_time));
		}
	}
	*old = *now;
}

/*
 * What a counter shows now, if its source says "value".  It must not go back, but
 * a source can.  A sum over things that exist loses the part of those that are
 * gone, so that part is added from then on.  If a part is only late, the last
 * value is shown until it is there.
 */
static uint64
never_back(BbfServerTotal which, uint64 value, BbfGoesBack why)
{
	BbfServerCounters *shared = api.shared;
	int64		result;

	SpinLockAcquire(&shared->mutex);
	if (value < shared->last[which])
	{
		if (why == BBF_BACK_LATE)
			value = shared->last[which];
		else
			shared->offset[which] += shared->last[which] - value;
	}
	shared->last[which] = value;
	result = (int64) value + shared->offset[which];
	SpinLockRelease(&shared->mutex);
	return (uint64) Max(result, 0);
}

/* The value of the statistics of PostgreSQL, and when they were reset to 0 */
static uint64
read_statistics(BbfServerTotal which, Oid pg_database, TimestampTz *reset)
{
	PgStat_IO  *io = NULL;
	int64		n = 0;

	switch (which)
	{
		case BBF_ST_CHECKPOINT_PAGES:
			*reset = pgstat_fetch_stat_checkpointer()->stat_reset_timestamp;
			return pgstat_fetch_stat_checkpointer()->buffers_written;
		case BBF_ST_LAZY_WRITES:
			*reset = pgstat_fetch_stat_bgwriter()->stat_reset_timestamp;
			return pgstat_fetch_stat_bgwriter()->buf_written_clean;
		case BBF_ST_BUFFER_ALLOCS:
			*reset = pgstat_fetch_stat_bgwriter()->stat_reset_timestamp;
			return pgstat_fetch_stat_bgwriter()->buf_alloc;
		case BBF_ST_DEADLOCKS:
			{
				PgStat_StatDBEntry *db = OidIsValid(pg_database) ? pgstat_fetch_stat_dbentry(pg_database) : NULL;

				*reset = db ? db->stat_reset_timestamp : 0;
				return db ? db->deadlocks : 0;
			}
		default:
			io = pgstat_fetch_stat_io();
			*reset = io->stat_reset_timestamp;
			break;
	}

	for (int backend = 0; backend < BACKEND_NUM_TYPES; backend++)
	{
		PgStat_BktypeIO *stats = &io->stats[backend];

		for (int context = 0; context < IOCONTEXT_NUM_TYPES; context++)
		{
			for (int object = IOOBJECT_RELATION; object <= IOOBJECT_TEMP_RELATION; object++)
			{
				switch (which)
				{
					case BBF_ST_READS:
						n += stats->bytes[object][context][IOOP_READ] / BLCKSZ;
						break;
					case BBF_ST_READ_US:
						n += stats->times[object][context][IOOP_READ];
						break;
					case BBF_ST_WRITES:
						n += (stats->bytes[object][context][IOOP_WRITE] + stats->bytes[object][context][IOOP_EXTEND]) / BLCKSZ;
						break;
					case BBF_ST_WRITE_US:
						n += stats->times[object][context][IOOP_WRITE] + stats->times[object][context][IOOP_EXTEND];
						break;
					case BBF_ST_HITS:
						n += stats->counts[object][context][IOOP_HIT];
						break;
					case BBF_ST_SESSION_READS:
						if (backend == B_BACKEND || backend == B_BG_WORKER)
							n += stats->counts[object][context][IOOP_READ];
						break;
					case BBF_ST_SESSION_READ_US:
						if (backend == B_BACKEND || backend == B_BG_WORKER)
							n += stats->times[object][context][IOOP_READ];
						break;
					default:
						break;
				}
			}
			switch (which)
			{
				case BBF_ST_WAL_READS:
					n += stats->counts[IOOBJECT_WAL][context][IOOP_READ];
					break;
				case BBF_ST_WAL_READ_BYTES:
					n += stats->bytes[IOOBJECT_WAL][context][IOOP_READ];
					break;
				case BBF_ST_WAL_READ_US:
					n += stats->times[IOOBJECT_WAL][context][IOOP_READ];
					break;
				case BBF_ST_WAL_WRITES:
					n += stats->counts[IOOBJECT_WAL][context][IOOP_WRITE];
					break;
				case BBF_ST_WAL_WRITE_BYTES:
					n += stats->bytes[IOOBJECT_WAL][context][IOOP_WRITE];
					break;
				case BBF_ST_WAL_WRITE_US:
					n += stats->times[IOOBJECT_WAL][context][IOOP_WRITE];
					break;
				case BBF_ST_WAL_FSYNCS:
					n += stats->counts[IOOBJECT_WAL][context][IOOP_FSYNC];
					break;
				case BBF_ST_WAL_FSYNC_US:
					n += stats->times[IOOBJECT_WAL][context][IOOP_FSYNC];
					break;
				case BBF_ST_SESSION_WAL_FSYNCS:
					if (backend == B_BACKEND)
						n += stats->counts[IOOBJECT_WAL][context][IOOP_FSYNC];
					break;
				case BBF_ST_SESSION_WAL_FSYNC_US:
					if (backend == B_BACKEND)
						n += stats->times[IOOBJECT_WAL][context][IOOP_FSYNC];
					break;
				default:
					break;
			}
		}
	}
	return (uint64) n;
}

/*
 * A counter of the whole server since its start, from the statistics.  Statistics
 * that were reset begin again at 0; what they said before is added from then on.
 * Between two looks at them, somebody else can have looked later, so a value that
 * is smaller than the last one is only a reset if they say so.
 */
static uint64
server_total(BbfServerTotal which, Oid pg_database)
{
	BbfServerCounters *shared = api.shared;
	int			save_consistency = pgstat_fetch_consistency;
	TimestampTz reset = 0;
	uint64		value;
	int64		result;

	Assert(which < BBF_ST_STATISTICS);

	/* as of now, and not as of the first look in this transaction */
	pgstat_fetch_consistency = PGSTAT_FETCH_CONSISTENCY_NONE;
	value = read_statistics(which, pg_database, &reset);
	pgstat_fetch_consistency = save_consistency;

	SpinLockAcquire(&shared->mutex);
	if (reset > shared->reset[which])
	{
		shared->offset[which] += shared->last[which];
		shared->last[which] = value;
		shared->reset[which] = reset;
	}
	else if (reset == shared->reset[which] && value > shared->last[which])
		shared->last[which] = value;
	result = (int64) shared->last[which] + shared->offset[which];
	SpinLockRelease(&shared->mutex);
	return (uint64) Max(result, 0);
}

/* ---------------------------------------------------------------------
 * The background worker
 *
 * It reads the statistics at the start, writes down every 10 seconds what the
 * buffers did, and looks for sessions that wait for a lock.  PostgreSQL has no
 * counter for those waits, and no hook either, so somebody has to look.
 * ---------------------------------------------------------------------
 */

/* Time between two looks: while T-SQL sessions are at work, and when nobody is */
#define LOOK_MS 10
#define IDLE_LOOK_MS 200

typedef struct SeenWait
{
	uint64		start;			/* PGPROC.waitStart, 0: none */
	BbfLockWait type;
} SeenWait;

/*
 * The name that SQL Server has for a wait.  A session that waits for a row waits
 * for the transaction that changed it here; SQL Server calls that an update lock.
 */
static BbfLockWait
lock_wait_type(LOCKMODE mode, LockTagType tag)
{
	switch (tag)
	{
		case LOCKTAG_TRANSACTION:
		case LOCKTAG_SPECULATIVE_TOKEN:
		case LOCKTAG_TUPLE:
			return BBF_LW_U;
		case LOCKTAG_VIRTUALTRANSACTION:
			return BBF_LW_SCH_M;
		case LOCKTAG_ADVISORY:
		case LOCKTAG_USERLOCK:
			return mode == ShareLock ? BBF_LW_S : BBF_LW_X;
		default:
			break;
	}
	switch (mode)
	{
		case AccessShareLock:
			return BBF_LW_SCH_S;
		case RowShareLock:
		case RowExclusiveLock:
			return BBF_LW_IX;
		case ShareLock:
			return BBF_LW_S;
		case ShareRowExclusiveLock:
			return BBF_LW_SIX;
		case ExclusiveLock:
			return BBF_LW_X;
		default:
			return BBF_LW_SCH_M;
	}
}

/*
 * Look at all processes once.  The time since the last look is added for each one
 * that waits, so the sum is right on average, also for waits that are shorter than
 * that.  A wait is counted when it is seen for the first time, so a short one can
 * be missed.
 *
 * No lock is taken.  The fields can change while they are read, so the start of
 * the wait is read again at the end.  The LOCK it points to is in shared memory
 * that is never given back, and at worst describes another lock.
 */
static bool
look_for_lock_waits(SeenWait *seen, uint64 elapsed_us)
{
	bool		found = false;

	for (uint32 i = 0; i < ProcGlobal->allProcCount; i++)
	{
		volatile PGPROC *proc = &ProcGlobal->allProcs[i];
		BbfLockWaitCounter *counter;
		uint64		start;
		TimestampTz now;
		uint64		us;

		if (proc->pid == 0 || proc->waitStatus != PROC_WAIT_STATUS_WAITING)
		{
			seen[i].start = 0;
			continue;
		}
		start = pg_atomic_read_u64((pg_atomic_uint64 *) &proc->waitStart);
		if (start == 0)
			continue;			/* it begins just now */
		if (start != seen[i].start)
		{
			LOCKMODE	mode = proc->waitLockMode;
			LOCK	   *lock = proc->waitLock;
			LockTagType tag;

			if (lock == NULL)
				continue;
			tag = (LockTagType) lock->tag.locktag_type;
			pg_read_barrier();
			if (pg_atomic_read_u64((pg_atomic_uint64 *) &proc->waitStart) != start)
				continue;
			/* the extension of a file is not a lock for SQL Server */
			if (tag == LOCKTAG_RELATION_EXTEND || tag == LOCKTAG_PAGE || tag == LOCKTAG_DATABASE_FROZEN_IDS)
				continue;
			seen[i].start = start;
			seen[i].type = lock_wait_type(mode, tag);
			pg_atomic_fetch_add_u64(&api.shared->lock_waits[seen[i].type].waits, 1);
		}
		found = true;
		counter = &api.shared->lock_waits[seen[i].type];
		pg_atomic_fetch_add_u64(&counter->us, (int64) elapsed_us);
		now = GetCurrentTimestamp();
		us = now > (TimestampTz) start ? (uint64) (now - (TimestampTz) start) : 0;
		if (us > pg_atomic_read_u64(&counter->max_us))
			pg_atomic_write_u64(&counter->max_us, us);
	}
	return found;
}

static void
write_history(void)
{
	BbfServerCounters *shared = api.shared;
	BbfBufferHistory entry;

	entry.time = GetCurrentTimestamp();
	entry.allocs = server_total(BBF_ST_BUFFER_ALLOCS, InvalidOid);
	entry.hits = server_total(BBF_ST_HITS, InvalidOid);
	entry.reads = server_total(BBF_ST_READS, InvalidOid);
	SpinLockAcquire(&shared->mutex);
	shared->history[shared->nhistory % BBF_HISTORY] = entry;
	shared->nhistory++;
	SpinLockRelease(&shared->mutex);
}

void
TdsCountersMain(Datum main_arg)
{
	SeenWait   *seen = palloc0(sizeof(SeenWait) * ProcGlobal->allProcCount);
	instr_time	last_look;
	TimestampTz next_history = 0;
	uint64		last_batches = 0;
	int			idle_looks = 0;

	pqsignal(SIGHUP, SignalHandlerForConfigReload);
	pqsignal(SIGTERM, SignalHandlerForShutdownRequest);
	BackgroundWorkerUnblockSignals();

	/*
	 * SQL Server begins at 0 with each start: take off what there is now.  The
	 * deadlocks are those of a database, which this process has none of; they go
	 * on from before the start.
	 */
	pgstat_fetch_consistency = PGSTAT_FETCH_CONSISTENCY_NONE;
	for (int which = 0; which < BBF_ST_STATISTICS; which++)
	{
		TimestampTz reset = 0;
		uint64		value = read_statistics((BbfServerTotal) which, InvalidOid, &reset);

		SpinLockAcquire(&api.shared->mutex);
		if (which != BBF_ST_DEADLOCKS && api.shared->last[which] == 0 && api.shared->offset[which] == 0)
		{
			api.shared->last[which] = value;
			api.shared->offset[which] = -(int64) value;
			api.shared->reset[which] = reset;
		}
		SpinLockRelease(&api.shared->mutex);
	}

	INSTR_TIME_SET_CURRENT(last_look);
	while (!ShutdownRequestPending)
	{
		instr_time	now;
		instr_time	elapsed;
		uint64		batches;

		INSTR_TIME_SET_CURRENT(now);
		elapsed = now;
		INSTR_TIME_SUBTRACT(elapsed, last_look);
		last_look = now;

		/* nobody new can wait if no T-SQL session has done anything for a second */
		batches = bbf_session_total(&api, BBF_SC_BATCHES);
		if (look_for_lock_waits(seen, INSTR_TIME_GET_MICROSEC(elapsed)) || batches != last_batches)
			idle_looks = 0;
		else if (idle_looks < 1000 / LOOK_MS)
			idle_looks++;
		last_batches = batches;

		if (GetCurrentTimestamp() >= next_history)
		{
			write_history();
			next_history = TimestampTzPlusSeconds(GetCurrentTimestamp(), BBF_HISTORY_SECONDS);
		}

		(void) WaitLatch(MyLatch, WL_LATCH_SET | WL_TIMEOUT | WL_EXIT_ON_PM_DEATH,
						 idle_looks < 1000 / LOOK_MS ? LOOK_MS : IDLE_LOOK_MS, PG_WAIT_EXTENSION);
		ResetLatch(MyLatch);
		CHECK_FOR_INTERRUPTS();
		if (ConfigReloadPending)
		{
			ConfigReloadPending = false;
			ProcessConfigFile(PGC_SIGHUP);
		}
	}
	proc_exit(1);
}
