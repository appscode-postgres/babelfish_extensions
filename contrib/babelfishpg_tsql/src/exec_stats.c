/*-------------------------------------------------------------------------
 *
 * exec_stats.c
 *	  What the statements, procedures, triggers and batches cost: for
 *	  sys.dm_exec_query_stats, dm_exec_procedure_stats, dm_exec_trigger_stats
 *	  and dm_exec_cached_plans.
 *
 * A session adds up what it runs in a few entries of its own, without a lock.
 * They go into the shared table at the end of a request, when they are full,
 * and once in a second.  The table has a fixed size
 * (babelfishpg_tds.query_stats_max): when it is full, the entries that were
 * used least make room, as plans do in SQL Server's plan cache.
 *
 * The end of a statement is the begin of the next one, so the clock is read
 * once for each, which exec_status.c does anyway.  To ask for the CPU time is a
 * system call: a statement of less than CPU_READ_US is taken to have been on
 * the CPU all the time.  What that adds up to is corrected at the next reading.
 *
 *-------------------------------------------------------------------------
 */
#include "postgres.h"

#include <ctype.h>
#include <time.h>

#include "access/htup_details.h"
#include "access/table.h"
#include "access/genam.h"
#include "catalog/pg_proc.h"
#include "catalog/pg_trigger.h"
#include "common/hashfn.h"
#include "executor/instrument.h"
#include "funcapi.h"
#include "miscadmin.h"
#include "utils/builtins.h"
#include "utils/fmgroids.h"
#include "utils/syscache.h"
#include "utils/timestamp.h"
#include "utils/tuplestore.h"

#include "exec_frame.h"

#define CPU_READ_US		50
#define FLUSH_US		1000000
#define LOCAL_ENTRIES	64
#define MAX_USAGE		5

extern uint64 rowcount_var;		/* pl_exec.c: @@ROWCOUNT */

static BbfStatEntry local_entries[LOCAL_ENTRIES];
static int	nlocal = 0;
static uint32 local_generation = 1;
static TimestampTz last_flush = 0;

static uint64 cpu_value = 0;
static TimestampTz cpu_value_at = 0;

static bool
stats_enabled(void)
{
	BbfExecShared *shared = bbf_exec_get_shared();

	return shared != NULL && shared->nstats > 0;
}

static uint64
read_cpu(TimestampTz now)
{
	TimestampTz passed = now - cpu_value_at;

	if (passed >= 0 && passed < CPU_READ_US)
		cpu_value += passed;
	else
	{
		struct timespec ts;

		if (clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &ts) == 0)
			cpu_value = Max(cpu_value, (uint64) ts.tv_sec * 1000000 + ts.tv_nsec / 1000);
	}
	cpu_value_at = now;
	return cpu_value;
}

static void
measure(BbfMeasure *m, TimestampTz now)
{
	m->time = now;
	m->value[BBF_STAT_CPU] = read_cpu(now);
	m->value[BBF_STAT_ELAPSED] = now;
	m->value[BBF_STAT_LOGICAL_READS] = pgBufferUsage.shared_blks_hit + pgBufferUsage.shared_blks_read +
		pgBufferUsage.local_blks_hit + pgBufferUsage.local_blks_read;
	m->value[BBF_STAT_READS] = pgBufferUsage.shared_blks_read + pgBufferUsage.local_blks_read;
	m->value[BBF_STAT_WRITES] = pgBufferUsage.shared_blks_dirtied + pgBufferUsage.local_blks_dirtied;
	m->value[BBF_STAT_SPILLS] = pgBufferUsage.temp_blks_written;
	m->value[BBF_STAT_ROWS] = 0;
}

/* ----------
 * The shared table
 * ----------
 */

static uint32
key_bucket(BbfExecShared *shared, const BbfStatKey *key)
{
	return hash_bytes((const unsigned char *) key, sizeof(BbfStatKey)) % shared->nstats;
}

static BbfStatEntry *
find_entry(BbfExecShared *shared, const BbfStatKey *key, uint32 bucket)
{
	int			i = shared->stat_buckets[bucket];

	while (i >= 0)
	{
		if (memcmp(&shared->stats[i].key, key, sizeof(BbfStatKey)) == 0)
			return &shared->stats[i];
		i = shared->stats[i].next;
	}
	return NULL;
}

/* takes the entry that the clock hand finds unused; the lock is exclusive */
static int
free_entry(BbfExecShared *shared)
{
	int			tries;

	if (shared->stat_fresh < shared->nstats)
		return shared->stat_fresh++;
	for (tries = 0; tries < shared->nstats * (MAX_USAGE + 1); tries++)
	{
		int			i = shared->stat_hand;
		BbfStatEntry *entry = &shared->stats[i];

		shared->stat_hand = (i + 1) % shared->nstats;
		if (entry->usage > 0)
			entry->usage--;
		else
		{
			int		   *link = &shared->stat_buckets[key_bucket(shared, &entry->key)];

			while (*link != i)
				link = &shared->stats[*link].next;
			*link = entry->next;
			return i;
		}
	}
	return -1;
}

static void
merge_entry(BbfStatEntry *to, const BbfStatEntry *from)
{
	int			i;

	for (i = 0; i < BBF_STAT_COUNT; i++)
	{
		BbfStatCounter *t = &to->counter[i];
		const BbfStatCounter *f = &from->counter[i];

		t->min = to->calls == 0 ? f->min : Min(t->min, f->min);
		t->max = Max(t->max, f->max);
		t->total += f->total;
		if (from->last_start >= to->last_start)
			t->last = f->last;
	}
	to->calls += from->calls;
	to->last_start = Max(to->last_start, from->last_start);
}

void
bbf_stats_flush(TimestampTz now)
{
	BbfExecShared *shared = bbf_exec_get_shared();
	int			n;

	last_flush = now;
	if (nlocal == 0)
		return;
	LWLockAcquire(&shared->stat_lock, LW_SHARED);
	for (n = 0; n < nlocal; n++)
	{
		BbfStatEntry *from = &local_entries[n];
		uint32		bucket = key_bucket(shared, &from->key);
		BbfStatEntry *to;

		if (from->calls == 0)
			continue;
		to = find_entry(shared, &from->key, bucket);
		if (to == NULL)
		{
			int			i;

			LWLockRelease(&shared->stat_lock);
			LWLockAcquire(&shared->stat_lock, LW_EXCLUSIVE);
			to = find_entry(shared, &from->key, bucket);
			if (to == NULL && (i = free_entry(shared)) >= 0)
			{
				to = &shared->stats[i];
				memset(to, 0, sizeof(BbfStatEntry));
				SpinLockInit(&to->mutex);
				to->key = from->key;
				to->created = from->created;
				to->next = shared->stat_buckets[bucket];
				shared->stat_buckets[bucket] = i;
			}
		}
		if (to)
		{
			SpinLockAcquire(&to->mutex);
			merge_entry(to, from);
			if (to->usage < MAX_USAGE)
				to->usage++;
			SpinLockRelease(&to->mutex);
		}
	}
	LWLockRelease(&shared->stat_lock);
	nlocal = 0;
	local_generation++;
}

/* ----------
 * What runs
 * ----------
 */

static void
add(BbfExecFrame *frame, const BbfMeasure *begin, TimestampTz now, int start, int end,
	int *local, uint32 *generation)
{
	BbfStatEntry *entry;
	BbfMeasure	finish;
	int			i;

	measure(&finish, now);
	finish.value[BBF_STAT_ROWS] = start >= 0 ? rowcount_var : 0;

	entry = *generation == local_generation ? &local_entries[*local] : NULL;
	if (entry == NULL || entry->key.dbid != frame->id.dbid || entry->key.objid != frame->id.objid ||
		entry->key.hash[0] != frame->id.hash[0])
	{
		if (nlocal == LOCAL_ENTRIES)
			bbf_stats_flush(now);
		entry = &local_entries[nlocal];
		memset(entry, 0, sizeof(BbfStatEntry));
		entry->key.hash[0] = frame->id.hash[0];
		entry->key.hash[1] = frame->id.hash[1];
		entry->key.objid = frame->id.objid;
		entry->key.dbid = frame->id.dbid;
		entry->key.is_trigger = frame->id.is_trigger;
		entry->key.version = frame->version;
		entry->key.start = start;
		entry->key.end = end;
		entry->created = begin->time;
		*local = nlocal++;
		*generation = local_generation;
	}

	for (i = 0; i < BBF_STAT_COUNT; i++)
	{
		BbfStatCounter *c = &entry->counter[i];
		int64		value = Max(0, (int64) (finish.value[i] - begin->value[i]));

		c->total += value;
		c->last = value;
		c->min = entry->calls == 0 ? value : Min(c->min, value);
		c->max = Max(c->max, value);
	}
	entry->calls++;
	entry->last_start = begin->time;
	if (now - last_flush > FLUSH_US)
		bbf_stats_flush(now);
}

/* a batch, procedure, trigger or function begins */
void
bbf_stats_push(BbfExecFrame *frame, PLtsql_function *func)
{
	frame->func = func;
	frame->version = func->fn_oid != InvalidOid ? func->fn_xmin : 0;
	frame->counted = false;
	/* a function runs for each row: its statements count, and not its calls */
	frame->whole = stats_enabled() &&
		(func->fn_oid == InvalidOid || frame->id.is_trigger || func->fn_prokind == PROKIND_PROCEDURE) &&
		BbfSqlIdIsValid(&frame->id);
	if (frame->whole)
		measure(&frame->begin, GetCurrentTimestamp());
}

/* its next statement begins; info is NULL at the end */
void
bbf_stats_stmt(BbfExecFrame *frame, BbfStmtInfo *info, TimestampTz now)
{
	if (frame->counted)
		add(frame, &frame->stmt_begin, now, frame->info->start, frame->info->end,
			&frame->info->local, &frame->info->generation);
	frame->counted = info != NULL && info->counted && stats_enabled() && BbfSqlIdIsValid(&frame->id);
	if (frame->counted)
	{
		frame->info = info;
		measure(&frame->stmt_begin, now);
	}
}

/* it ends; what an error ended does not count, as in SQL Server */
void
bbf_stats_pop(BbfExecFrame *frame, bool error)
{
	TimestampTz now;

	if (error || !(frame->counted || frame->whole))
		return;
	now = GetCurrentTimestamp();
	bbf_stats_stmt(frame, NULL, now);
	if (frame->whole)
		add(frame, &frame->begin, now, BBF_STAT_WHOLE, BBF_STAT_WHOLE,
			&frame->func->stat_local, &frame->func->stat_generation);
}

/* ----------
 * What the views show
 * ----------
 */

/*
 * SQL Server's query_hash is the same for statements that differ only in their
 * constants.  Ours is a hash of the statement without constants, comments and
 * white space, in lower case.
 */
static uint64
query_hash(const char *text, int start, int end)
{
	const char *p = text + bbf_utf16_to_byte(text, start);
	const char *stop = end < 0 ? text + strlen(text) : text + bbf_utf16_to_byte(text, end + 2);
	char	   *out = palloc(2 * (stop - p) + 2);
	int			n = 0;
	uint64		result;

	while (p < stop)
	{
		if (isspace((unsigned char) *p))
			p++;
		else if (p[0] == '-' && p[1] == '-')
			while (p < stop && *p != '\n')
				p++;
		else if (p[0] == '/' && p[1] == '*')
		{
			for (p += 2; p < stop && !(p[0] == '*' && p[1] == '/');)
				p++;
			p += 2;
		}
		else if (*p == '\'')
		{
			for (p++; p < stop && (*p != '\'' || p[1] == '\''); p++)
				if (*p == '\'')
					p++;
			p++;
			if (n >= 2 && out[n - 2] == 'n' && out[n - 1] == ' ' && (n == 2 || out[n - 3] == ' '))
				n -= 2;
			out[n++] = '?';
			out[n++] = ' ';
		}
		else if (isdigit((unsigned char) *p))
		{
			while (p < stop && (isalnum((unsigned char) *p) || *p == '.'))
				p++;
			out[n++] = '?';
			out[n++] = ' ';
		}
		else if (isalpha((unsigned char) *p) || *p == '_' || *p == '@' || *p == '#' || IS_HIGHBIT_SET(*p))
		{
			while (p < stop && (isalnum((unsigned char) *p) || strchr("_@#$", *p) || IS_HIGHBIT_SET(*p)) && *p)
				out[n++] = pg_ascii_tolower((unsigned char) *p++);
			out[n++] = ' ';
		}
		else
			out[n++] = *p++;
	}
	result = hash_bytes_extended((const unsigned char *) out, n, 0);
	pfree(out);
	return result;
}

static Datum
query_hash_datum(uint64 hash)
{
	bytea	   *result = palloc(VARHDRSZ + 8);
	int			i;

	SET_VARSIZE(result, VARHDRSZ + 8);
	for (i = 0; i < 8; i++)
		VARDATA(result)[i] = (hash >> (56 - 8 * i)) & 0xFF;
	return PointerGetDatum(result);
}

/* of a statement by its handle and offsets, for sys.dm_exec_requests */
PG_FUNCTION_INFO_V1(bbf_query_hash);
Datum
bbf_query_hash(PG_FUNCTION_ARGS)
{
	BbfSqlId	id;
	char	   *text;

	if (bbf_exec_get_shared() == NULL || !bbf_parse_handle(PG_GETARG_BYTEA_PP(0), &id) || !bbf_may_read_text(&id))
		PG_RETURN_NULL();
	text = id.objid != InvalidOid ? bbf_module_text(id.objid, id.is_trigger, NULL, 0) : bbf_read_text(id.hash);
	if (text == NULL)
		PG_RETURN_NULL();
	PG_RETURN_DATUM(query_hash_datum(query_hash(text, Max(0, PG_GETARG_INT32(1)), PG_GETARG_INT32(2))));
}

static int
compare_entries(const void *a, const void *b)
{
	return memcmp(&((const BbfStatEntry *) a)->key, &((const BbfStatEntry *) b)->key, sizeof(BbfStatKey));
}

/* does the procedure still exist as it was when it ran? */
static bool
same_version(const BbfStatKey *key)
{
	Oid			funcid = key->is_trigger ? bbf_trigger_function(key->objid) : key->objid;
	HeapTuple	tuple = SearchSysCache1(PROCOID, ObjectIdGetDatum(funcid));
	bool		result;

	if (!HeapTupleIsValid(tuple))
		return false;
	result = HeapTupleHeaderGetRawXmin(tuple->t_data) == key->version;
	ReleaseSysCache(tuple);
	return result;
}

/*
 * The statements, or the batches, procedures and triggers.  For a sysadmin
 * only: what is added up here is not from the own session alone.
 */
#define QUERY_STATS_COLS (12 + 4 * BBF_STAT_COUNT)

PG_FUNCTION_INFO_V1(bbf_query_stats);
Datum
bbf_query_stats(PG_FUNCTION_ARGS)
{
	bool		whole = PG_GETARG_BOOL(0);
	ReturnSetInfo *rsinfo = (ReturnSetInfo *) fcinfo->resultinfo;
	BbfExecShared *shared = bbf_exec_get_shared();
	BbfStatEntry *entries;
	MemoryContext work;
	MemoryContext old;
	int			n = 0;
	int			i;
	int			j;

	InitMaterializedSRF(fcinfo, 0);
	if (!stats_enabled() || !bbf_is_sysadmin())
		return (Datum) 0;
	bbf_stats_flush(GetCurrentTimestamp());

	entries = palloc_extended((Size) shared->nstats * sizeof(BbfStatEntry), MCXT_ALLOC_HUGE);
	LWLockAcquire(&shared->stat_lock, LW_SHARED);
	for (i = 0; i < shared->stat_fresh; i++)
	{
		BbfStatEntry *entry = &shared->stats[i];

		if ((entry->key.start == BBF_STAT_WHOLE) != whole)
			continue;
		SpinLockAcquire(&entry->mutex);
		entries[n++] = *entry;
		SpinLockRelease(&entry->mutex);
	}
	LWLockRelease(&shared->stat_lock);
	qsort(entries, n, sizeof(BbfStatEntry), compare_entries);

	work = AllocSetContextCreate(CurrentMemoryContext, "query stats", ALLOCSET_DEFAULT_SIZES);
	for (i = 0; i < n; i = j)
	{
		BbfStatKey *key = &entries[i].key;
		BbfSqlId	id;
		char	   *text;
		int		   *pos;
		int			k;
		Datum		handle;
		bool		no_handle;

		CHECK_FOR_INTERRUPTS();
		/* all statements of one text */
		for (j = i + 1; j < n; j++)
			if (memcmp(&entries[j].key, key, offsetof(BbfStatKey, start)) != 0)
				break;

		MemoryContextReset(work);
		old = MemoryContextSwitchTo(work);
		memset(&id, 0, sizeof(id));
		id.hash[0] = key->hash[0];
		id.hash[1] = key->hash[1];
		id.objid = key->objid;
		id.is_trigger = key->is_trigger;
		id.dbid = key->dbid;
		pos = palloc(2 * (j - i) * sizeof(int));
		for (k = i; k < j; k++)
		{
			pos[2 * (k - i)] = whole ? 0 : entries[k].key.start;
			pos[2 * (k - i) + 1] = whole ? -1 : entries[k].key.end;
		}
		/* a text that had to make room, a procedure that was changed or dropped */
		if (id.objid == InvalidOid)
			text = bbf_read_text(id.hash);
		else
			text = same_version(key) ? bbf_module_text(id.objid, id.is_trigger, pos, 2 * (j - i)) : NULL;
		if (text == NULL)
		{
			MemoryContextSwitchTo(old);
			continue;
		}
		handle = bbf_make_handle(&id, &no_handle);
		for (k = i; k < j; k++)
		{
			BbfStatEntry *entry = &entries[k];
			Datum		values[QUERY_STATS_COLS];
			bool		nulls[QUERY_STATS_COLS];
			int			c = 0;
			int			s;

			memset(nulls, 0, sizeof(nulls));
			values[c++] = handle;
			values[c++] = Int32GetDatum(id.dbid);
			values[c++] = Int32GetDatum((int32) id.objid);
			values[c++] = BoolGetDatum(id.is_trigger);
			values[c++] = Int32GetDatum(pos[2 * (k - i)]);
			values[c++] = Int32GetDatum(pos[2 * (k - i) + 1]);
			values[c++] = TimestampTzGetDatum(entry->created);
			values[c++] = TimestampTzGetDatum(entry->last_start);
			values[c++] = Int64GetDatum(entry->calls);
			nulls[c] = whole;
			values[c++] = whole ? (Datum) 0 : query_hash_datum(query_hash(text, pos[2 * (k - i)], pos[2 * (k - i) + 1]));
			values[c++] = Int32GetDatum(strlen(text));
			values[c++] = BoolGetDatum(id.objid == InvalidOid && strncmp(text, "(@", 2) == 0);
			for (s = 0; s < BBF_STAT_COUNT; s++)
			{
				values[c++] = Int64GetDatum(entry->counter[s].total);
				values[c++] = Int64GetDatum(entry->counter[s].last);
				values[c++] = Int64GetDatum(entry->counter[s].min);
				values[c++] = Int64GetDatum(entry->counter[s].max);
			}
			Assert(c == QUERY_STATS_COLS);
			tuplestore_putvalues(rsinfo->setResult, rsinfo->setDesc, values, nulls);
		}
		MemoryContextSwitchTo(old);
	}
	MemoryContextDelete(work);
	return (Datum) 0;
}

/* The object of a handle; the error for a wrong one has the name of the function. */
PG_FUNCTION_INFO_V1(bbf_handle_object);
Datum
bbf_handle_object(PG_FUNCTION_ARGS)
{
	BbfSqlId	id;
	Datum		values[3];
	bool		nulls[3];
	TupleDesc	tupdesc;

	if (get_call_result_type(fcinfo, NULL, &tupdesc) != TYPEFUNC_COMPOSITE)
		elog(ERROR, "return type must be a row type");
	if (!bbf_parse_handle(PG_GETARG_BYTEA_PP(0), &id))
		ereport(ERROR,
				(errcode(ERRCODE_INVALID_PARAMETER_VALUE),
				 errmsg("The handle that was passed to %s was invalid.", text_to_cstring(PG_GETARG_TEXT_PP(1)))));
	nulls[0] = id.dbid == 0;
	nulls[1] = id.objid == InvalidOid;
	values[0] = Int32GetDatum(id.dbid);
	values[1] = Int32GetDatum((int32) id.objid);
	values[2] = bbf_make_handle(&id, &nulls[2]);
	PG_RETURN_DATUM(HeapTupleGetDatum(heap_form_tuple(BlessTupleDesc(tupdesc), values, nulls)));
}
