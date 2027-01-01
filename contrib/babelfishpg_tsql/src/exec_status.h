/*-------------------------------------------------------------------------
 *
 * exec_status.h
 *	  What each T-SQL session runs: shared between babelfishpg_tds, which
 *	  allocates the shared memory and knows where a request begins and ends,
 *	  and babelfishpg_tsql, which knows the statements and has the functions
 *	  for sys.dm_exec_requests and the other views.
 *
 *-------------------------------------------------------------------------
 */
#ifndef EXEC_STATUS_H
#define EXEC_STATUS_H

#include "datatype/timestamp.h"
#include "port/atomics.h"
#include "storage/lwlock.h"
#include "storage/spin.h"
#include "storage/shmem.h"

/* the kind of request, for sys.dm_exec_input_buffer */
#define BBF_EVENT_NONE		0
#define BBF_EVENT_LANGUAGE	1
#define BBF_EVENT_RPC		2
#define BBF_EVENT_OTHER		3

/* what a handle names */
typedef struct BbfSqlId
{
	uint64		hash[2];		/* a batch: the hash of its text */
	Oid			objid;			/* or a procedure, function or trigger */
	bool		is_trigger;		/* objid is the one of pg_trigger */
	int16		dbid;
} BbfSqlId;

#define BbfSqlIdIsValid(id) ((id)->objid != InvalidOid || (id)->hash[0] != 0 || (id)->hash[1] != 0)

/*
 * One for each backend, at the index MyProcNumber.  Only its backend writes
 * it, with the protocol of PgBackendStatus: st_changecount is odd while it does.
 */
typedef struct BbfExecSlot
{
	int			st_changecount;
	int			pid;			/* 0: not in use */
	bool		running;
	uint8		event;			/* BBF_EVENT_*: of this or the last request */
	uint8		cmd;			/* index into bbf_command_names */
	int			nest_level;
	TimestampTz request_start;	/* of this or the last request */
	TimestampTz request_end;	/* of the last finished request */
	TimestampTz stmt_start_time;

	BbfSqlId	cur;			/* the batch or procedure that runs */
	int			stmt_start;		/* of the statement: bytes of UTF-16 */
	int			stmt_end;		/* -1: to the end */
	BbfSqlId	input;			/* what the client sent */

	/* since the session began; the values at the begin of the request */
	uint64		cpu_us;
	uint64		logical_reads;
	uint64		reads;
	uint64		writes;
	uint64		start_cpu_us;
	uint64		start_logical_reads;
	uint64		start_reads;
	uint64		start_writes;
	uint64		elapsed_us;		/* of the finished requests */

	/* the server's end of the connection, empty for a Unix socket */
	char		local_addr[48];
	int			local_port;

	/* of the last transaction: its name or empty; opened for a statement only */
	char		tran_name[132];
	bool		tran_internal;
} BbfExecSlot;

/* Packets are counted without the protocol: each is one aligned word. */
typedef struct BbfNetCounts
{
	volatile uint64 reads;
	volatile uint64 writes;
	volatile TimestampTz last_read;
	volatile TimestampTz last_write;
} BbfNetCounts;

/*
 * The texts of the batches, each once, found by their hash.  A session pins the
 * texts it runs and the last one it sent; the others stay until the space is
 * needed.  The size is fixed.
 */
#define BBF_TEXT_BLOCK		2048
#define BBF_TEXT_PAYLOAD	(BBF_TEXT_BLOCK - sizeof(int))

typedef struct BbfTextBlock
{
	int			next;			/* -1: the last one */
	char		data[BBF_TEXT_PAYLOAD];
} BbfTextBlock;

typedef struct BbfTextEntry
{
	uint64		hash[2];
	int			next;			/* in the bucket, or in the list of free entries */
	int			first_block;	/* -1: not in use */
	int			nblocks;
	int			len;			/* bytes */
	pg_atomic_uint32 pins;
	pg_atomic_uint32 usage;
} BbfTextEntry;

/*
 * What statements cost, see exec_stats.c.  The times are in microseconds, the
 * rest is pages, and rows.
 */
enum
{
	BBF_STAT_CPU,
	BBF_STAT_ELAPSED,
	BBF_STAT_LOGICAL_READS,
	BBF_STAT_READS,
	BBF_STAT_WRITES,
	BBF_STAT_ROWS,
	BBF_STAT_SPILLS,
	BBF_STAT_COUNT
};

#define BBF_STAT_WHOLE	(-2)	/* start and end: the whole batch or procedure */

typedef struct BbfStatKey
{
	uint64		hash[2];
	Oid			objid;
	uint32		version;		/* of the procedure: xmin of its row */
	int			dbid;
	int			is_trigger;
	int			start;
	int			end;
} BbfStatKey;

typedef struct BbfStatCounter
{
	int64		total;
	int64		last;
	int64		min;
	int64		max;
} BbfStatCounter;

typedef struct BbfStatEntry
{
	BbfStatKey	key;
	int			next;			/* in the bucket */
	int			usage;
	slock_t		mutex;			/* for what follows, and usage */
	int64		calls;
	TimestampTz created;
	TimestampTz last_start;
	BbfStatCounter counter[BBF_STAT_COUNT];
} BbfStatEntry;

typedef struct BbfExecShared
{
	Size		slot_size;		/* both libraries must come from one build */
	int			nslots;
	int			nblocks;		/* and as many entries and buckets */
	LWLock		text_lock;
	int			free_block;		/* the list of blocks that were used before */
	int			fresh_block;	/* from here on no block was ever used */
	int			nfree;
	int			free_entry;
	int			clock_hand;
	BbfExecSlot *slots;
	BbfNetCounts *net;
	int		   *buckets;
	BbfTextEntry *entries;
	BbfTextBlock *blocks;

	int			nstats;			/* and as many buckets; 0: switched off */
	LWLock		stat_lock;
	int			stat_fresh;		/* from here on no entry was ever used */
	int			stat_hand;
	int		   *stat_buckets;
	BbfStatEntry *stats;
} BbfExecShared;

#define BBF_EXEC_RENDEZVOUS "BbfExecShared"

static inline Size
bbf_exec_shmem_size(int nslots, int nblocks, int nstats)
{
	Size		size = MAXALIGN(sizeof(BbfExecShared));

	size = add_size(size, MAXALIGN(mul_size(nslots, sizeof(BbfExecSlot))));
	size = add_size(size, MAXALIGN(mul_size(nslots, sizeof(BbfNetCounts))));
	size = add_size(size, MAXALIGN(mul_size(nblocks, sizeof(int))));
	size = add_size(size, MAXALIGN(mul_size(nblocks, sizeof(BbfTextEntry))));
	size = add_size(size, MAXALIGN(mul_size(nstats, sizeof(int))));
	size = add_size(size, MAXALIGN(mul_size(nstats, sizeof(BbfStatEntry))));
	size = add_size(size, MAXALIGN(mul_size(nblocks, sizeof(BbfTextBlock))));
	return size;
}

/* in the postmaster; the caller holds AddinShmemInitLock */
static inline BbfExecShared *
bbf_exec_shmem_init(int nslots, int nblocks, int nstats)
{
	bool		found;
	char	   *ptr = ShmemInitStruct("Babelfish execution status", bbf_exec_shmem_size(nslots, nblocks, nstats), &found);
	BbfExecShared *shared = (BbfExecShared *) ptr;
	int			i;

	if (found)
		return shared;

	/* the blocks stay as they are, so that unused ones take no memory */
	memset(ptr, 0, bbf_exec_shmem_size(nslots, 0, 0));
	shared->slot_size = sizeof(BbfExecSlot) + sizeof(BbfStatEntry);
	shared->nslots = nslots;
	shared->nblocks = nblocks;
	LWLockInitialize(&shared->text_lock, LWLockNewTrancheId());
	shared->nstats = nstats;
	LWLockInitialize(&shared->stat_lock, LWLockNewTrancheId());
	ptr += MAXALIGN(sizeof(BbfExecShared));
	shared->slots = (BbfExecSlot *) ptr;
	ptr += MAXALIGN(nslots * sizeof(BbfExecSlot));
	shared->net = (BbfNetCounts *) ptr;
	ptr += MAXALIGN(nslots * sizeof(BbfNetCounts));
	shared->buckets = (int *) ptr;
	ptr += MAXALIGN(nblocks * sizeof(int));
	shared->entries = (BbfTextEntry *) ptr;
	ptr += MAXALIGN(nblocks * sizeof(BbfTextEntry));
	shared->stat_buckets = (int *) ptr;
	ptr += MAXALIGN(nstats * sizeof(int));
	shared->stats = (BbfStatEntry *) ptr;
	ptr += MAXALIGN(nstats * sizeof(BbfStatEntry));
	shared->blocks = (BbfTextBlock *) ptr;

	for (i = 0; i < nblocks; i++)
	{
		BbfTextEntry *entry = &shared->entries[i];

		shared->buckets[i] = -1;
		memset(entry, 0, sizeof(BbfTextEntry));
		entry->next = i + 1 < nblocks ? i + 1 : -1;
		entry->first_block = -1;
		pg_atomic_init_u32(&entry->pins, 0);
		pg_atomic_init_u32(&entry->usage, 0);
	}

	for (i = 0; i < nstats; i++)
		shared->stat_buckets[i] = -1;

	shared->free_block = -1;
	shared->fresh_block = 0;
	shared->nfree = nblocks;
	shared->free_entry = 0;
	return shared;
}

#endif							/* EXEC_STATUS_H */
