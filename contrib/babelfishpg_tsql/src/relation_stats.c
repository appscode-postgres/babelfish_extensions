/*-------------------------------------------------------------------------
 *
 * relation_stats.c
 *	  Row counts and page counts of tables and indexes, for the catalog views
 *	  (sys.partitions, sys.dm_db_partition_stats, sys.sysindexes, ...).
 *
 * SQL Server keeps an exact row count for each partition.  PostgreSQL does not,
 * and pg_class.reltuples, which the views showed, is -1 until the table is
 * analyzed or vacuumed.  The best source that does not read the table is the
 * counter of live rows in the cumulative statistics: each transaction adds the
 * rows that it inserted and takes off those it deleted.  The changes of this
 * session that are not in there yet are kept in memory and are added here, so
 * a session sees its own changes at once, those of an open transaction too.
 *
 * The counter is not right in three cases.
 *
 * A session sends its changes when it is idle and at most once per second, so
 * those of other sessions come late: if a session has just sent something, and
 * then stays idle after the commit, 10 seconds (PGSTAT_IDLE_INTERVAL).
 *
 * It can stay wrong if several sessions change a table at the same time, and by
 * as many rows as they changed, see counter_is_consistent().  A small table is
 * counted then, a large one is checked, see checked_rows().
 *
 * And the statistics are lost in a crash, and with pg_stat_reset(): after that
 * the counter starts at 0 for a table that has rows.  It is right again after
 * the next VACUUM or ANALYZE, also an automatic one.  Until then the rows are
 * estimated from the size of the file, see table_rows().
 *
 * No function here waits for a lock: a monitoring query must not hang because
 * somebody has an uncommitted TRUNCATE or ALTER TABLE.
 *
 *-------------------------------------------------------------------------
 */
#include "postgres.h"

#include <math.h>

#include "access/genam.h"
#include "access/heapam.h"
#include "access/htup_details.h"
#include "access/relation.h"
#include "access/table.h"
#include "access/tableam.h"
#include "access/xact.h"
#include "catalog/index.h"
#include "catalog/pg_class.h"
#include "catalog/pg_index.h"
#include "catalog/pg_inherits.h"
#include "catalog/pg_tablespace_d.h"
#include "fmgr.h"
#include "miscadmin.h"
#include "pgstat.h"
#include "storage/bufmgr.h"
#include "storage/lmgr.h"
#include "storage/proc.h"
#include "storage/smgr.h"
#include "utils/array.h"
#include "utils/builtins.h"
#include "utils/fmgroids.h"
#include "utils/pgstat_internal.h"
#include "utils/relmapper.h"
#include "utils/snapmgr.h"
#include "utils/syscache.h"
#include "utils/timestamp.h"

/*
 * Without usable statistics, a table of at most this many pages is counted, and
 * of a larger one this many pages are looked at.
 */
#define PROBE_PAGES 32

/* If there is no row in those, up to this many pages are searched for the first one. */
#define SEARCH_PAGES 4096

PG_FUNCTION_INFO_V1(babelfish_table_rows);
PG_FUNCTION_INFO_V1(babelfish_partition_pages);

/* kinds of page counts, for babelfish_partition_pages */
#define PAGES_IN_ROW_DATA		1
#define PAGES_IN_ROW_USED		2
#define PAGES_IN_ROW_RESERVED	3
#define PAGES_LOB_USED			4
#define PAGES_LOB_RESERVED		5

/*
 * Number of pages of a relation: the main fork, or all its forks.  The file is
 * looked up without opening the relation, for which a lock would be needed.
 * It can be gone if the relation is dropped in the meantime: 0 pages then.
 */
static int64
relation_pages(HeapTuple classtup, bool all_forks)
{
	Form_pg_class form = (Form_pg_class) GETSTRUCT(classtup);
	RelFileLocator locator;
	ProcNumber	backend = INVALID_PROC_NUMBER;
	SMgrRelation smgr;
	int64		pages = 0;

	if (!RELKIND_HAS_STORAGE(form->relkind))
		return 0;

	locator.spcOid = form->reltablespace ? form->reltablespace : MyDatabaseTableSpace;
	locator.dbOid = (locator.spcOid == GLOBALTABLESPACE_OID) ? InvalidOid : MyDatabaseId;
	locator.relNumber = form->relfilenode ? form->relfilenode : RelationMapOidToFilenumber(form->oid, form->relisshared);
	if (!RelFileNumberIsValid(locator.relNumber))
		return 0;
	if (form->relpersistence == RELPERSISTENCE_TEMP)
		backend = ProcNumberForTempRelations();

	smgr = smgropen(locator, backend);
	for (ForkNumber fork = MAIN_FORKNUM; fork <= (all_forks ? MAX_FORKNUM : MAIN_FORKNUM); fork++)
	{
		if (smgrexists(smgr, fork))
			pages += smgrnblocks(smgr, fork);
	}
	return pages;
}

static int64
relation_pages_by_oid(Oid relid, bool all_forks)
{
	HeapTuple	tup = SearchSysCache1(RELOID, ObjectIdGetDatum(relid));
	int64		pages = 0;

	if (HeapTupleIsValid(tup))
	{
		pages = relation_pages(tup, all_forks);
		ReleaseSysCache(tup);
	}
	return pages;
}

/*
 * Have the statistics of the table been complete since it was created?  They
 * have if the last loss of statistics was before that.  The time of a loss in a
 * crash is known from the statistics that are not per object, they begin again
 * at that moment.  A table without a creation date, which was not made with
 * T-SQL, counts as older.
 */
static bool
stats_since_creation(HeapTuple classtup)
{
	PgStat_StatDBEntry *dbentry = pgstat_fetch_stat_dbentry(MyDatabaseId);
	TimestampTz lost = pgstat_fetch_stat_checkpointer()->stat_reset_timestamp;
	bool		isnull;
	Datum		reloptions;
	Datum	   *options;
	int			noptions;
	const char *name = "bbf_rel_create_date=";
	bool		result = false;

	if (dbentry != NULL && dbentry->stat_reset_timestamp > lost)
		lost = dbentry->stat_reset_timestamp;

	reloptions = SysCacheGetAttr(RELOID, classtup, Anum_pg_class_reloptions, &isnull);
	if (isnull)
		return false;
	deconstruct_array_builtin(DatumGetArrayTypeP(reloptions), TEXTOID, &options, NULL, &noptions);
	for (int i = 0; i < noptions; i++)
	{
		char	   *option = TextDatumGetCString(options[i]);

		if (strncmp(option, name, strlen(name)) == 0)
		{
			Datum		created;

			/* written by this server with the time zone that is still set */
			if (DirectInputFunctionCallSafe(timestamptz_in, option + strlen(name), InvalidOid, -1, NULL, &created))
				result = DatumGetTimestampTz(created) > lost;
		}
		pfree(option);
	}
	return result;
}

/*
 * Number of rows on a page that the snapshot sees.
 */
static int
visible_rows(Relation rel, BlockNumber block, Snapshot snapshot)
{
	Buffer		buffer;
	Page		page;
	int			rows = 0;

	CHECK_FOR_INTERRUPTS();
	buffer = ReadBuffer(rel, block);
	LockBuffer(buffer, BUFFER_LOCK_SHARE);
	page = BufferGetPage(buffer);
	if (!PageIsNew(page))
	{
		for (OffsetNumber off = FirstOffsetNumber; off <= PageGetMaxOffsetNumber(page); off++)
		{
			ItemId		item = PageGetItemId(page, off);
			HeapTupleData tuple;

			if (!ItemIdIsNormal(item))
				continue;
			tuple.t_data = (HeapTupleHeader) PageGetItem(page, item);
			tuple.t_len = ItemIdGetLength(item);
			tuple.t_tableOid = RelationGetRelid(rel);
			ItemPointerSet(&tuple.t_self, block, off);
			if (HeapTupleSatisfiesVisibility(rel, &tuple, snapshot, buffer))
				rows++;
		}
	}
	UnlockReleaseBuffer(buffer);
	return rows;
}

/*
 * Look at the table itself.  At most PROBE_PAGES pages are counted, spread over
 * the table, the last one included: what comes after a mass delete is at the end.
 * If they have no row, the table can still have one, so search for it.  Returns
 * -1 if the table is locked against reading.
 */
static double
probe_rows(Oid relid)
{
	Relation	rel;
	Snapshot	snapshot;
	int64		rows = 0;
	BlockNumber pages;
	BlockNumber nprobe;

	if (!ActiveSnapshotSet() || !ConditionalLockRelationOid(relid, AccessShareLock))
		return -1;
	rel = try_relation_open(relid, NoLock);
	if (rel == NULL)
	{
		UnlockRelationOid(relid, AccessShareLock);
		return 0;
	}
	if (rel->rd_tableam != GetHeapamTableAmRoutine())
	{
		relation_close(rel, AccessShareLock);
		return -1;
	}

	snapshot = GetActiveSnapshot();
	pages = RelationGetNumberOfBlocks(rel);
	nprobe = Min(pages, PROBE_PAGES);
	for (BlockNumber i = 0; i < nprobe; i++)
		rows += visible_rows(rel, (nprobe > 1) ? (BlockNumber) ((uint64) i * (pages - 1) / (nprobe - 1)) : 0, snapshot);

	if (rows == 0 && pages > nprobe)
	{
		for (BlockNumber block = 0; block < pages && rows == 0; block++)
		{
			/* too much to search: rather a wrong 1 than a wrong 0 */
			if (block >= SEARCH_PAGES || visible_rows(rel, block, snapshot) > 0)
				rows = 1;
		}
		nprobe = pages;
	}
	relation_close(rel, AccessShareLock);

	if (nprobe == pages)
		return rows;
	return (double) rows / nprobe * pages;
}

/*
 * Do the counters of the table agree with each other?  The counter of live rows
 * is not allowed to be negative: if one session inserts a row, and another
 * deletes it and sends that first, 0 - 1 + 1 is 1, and stays so.  An ANALYZE
 * sees committed changes that their session has yet to send, which are added once
 * more afterwards: a load right before it counts twice.  Without such an accident live rows are the inserted minus the
 * deleted ones, and dead rows the updated and deleted ones, or nothing has
 * changed since the last ANALYZE.  A rollback looks like an accident too, as the
 * counters of inserted and deleted rows include what was rolled back.
 */
static bool
counter_is_consistent(PgStat_StatTabEntry *shared)
{
	if (shared->analyze_count + shared->autoanalyze_count > 0)
		return shared->mod_since_analyze == 0;
	return shared->live_tuples == shared->tuples_inserted - shared->tuples_deleted &&
		shared->dead_tuples == shared->tuples_updated + shared->tuples_deleted;
}

/*
 * The number of rows of a table of more than PROBE_PAGES pages whose counter is
 * not consistent.  "inserted" and "deleted" are those since the statistics began.
 *
 * If that was before the table was created, it cannot have more rows than were
 * ever inserted.  This makes the count exact after one or more loads, if nothing
 * was deleted and no load rolled back.
 *
 * For the rest there is a second opinion: the rows per page at the last ANALYZE
 * or VACUUM times the present pages, or the inserted minus the deleted rows if
 * there was none.  If both agree within a tenth, the counter is good enough.  If
 * not, PROBE_PAGES pages of the table tell which of them is nearer.
 *
 * So the error that can remain is about a tenth of the table, as long as one of
 * the two is right and the pages looked at are like the others.  It is larger if
 * neither is right, as with a load counted twice and then many rows deleted that
 * have not been vacuumed: then it is that of the nearer one.  The next ANALYZE
 * ends it.
 */
static int64
checked_rows(Oid relid, HeapTuple classtup, int64 live, int64 inserted, int64 deleted, int64 pages)
{
	Form_pg_class form = (Form_pg_class) GETSTRUCT(classtup);
	double		other;
	double		sample;

	if (live > inserted && inserted > 0 && stats_since_creation(classtup))
		live = inserted;

	if (form->reltuples >= 0 && form->relpages > 0)
		other = (double) form->reltuples / form->relpages * pages;
	else
		other = Max(inserted - deleted, 0);
	if (fabs(live - other) <= Max(live, other) / 10)
		return live;

	sample = probe_rows(relid);
	if (sample == 0)
		return 0;				/* searched, there is none */
	if (sample > 0 && fabs(other - sample) < fabs(live - sample))
		return Max((int64) rint(other), 1);
	return live;
}

/*
 * The number of rows of one table, see the head of the file.
 */
static int64
table_rows(Oid relid, HeapTuple classtup)
{
	Form_pg_class form = (Form_pg_class) GETSTRUCT(classtup);
	PgStat_StatTabEntry *shared;
	PgStat_EntryRef *pending;
	PgStat_StatTabEntry *to_free;
	int			save_consistency = pgstat_fetch_consistency;
	int64		live = 0;
	int64		inserted = 0;
	int64		deleted = 0;
	bool		complete = false;
	bool		consistent = true;
	int64		pages;
	double		rows;

	/*
	 * What other sessions have sent, as of now: by default the first answer is
	 * kept until the end of the transaction.
	 */
	pgstat_fetch_consistency = PGSTAT_FETCH_CONSISTENCY_NONE;
	shared = pgstat_fetch_stat_tabentry_ext(form->relisshared, relid);
	pgstat_fetch_consistency = save_consistency;
	to_free = shared;
	if (shared != NULL)
	{
		live = shared->live_tuples;
		inserted = shared->tuples_inserted;
		deleted = shared->tuples_deleted;
		consistent = counter_is_consistent(shared);
		/* each of these has set the counter to what it found in the table */
		complete = (shared->vacuum_count + shared->autovacuum_count + shared->analyze_count + shared->autoanalyze_count) > 0;
	}

	/* what this session has not sent yet */
	pending = pgstat_fetch_pending_entry(PGSTAT_KIND_RELATION, form->relisshared ? InvalidOid : MyDatabaseId, relid);
	if (pending != NULL && pending->pending != NULL)
	{
		PgStat_TableStatus *status = (PgStat_TableStatus *) pending->pending;
		List	   *levels = NIL;
		ListCell   *lc;

		if (status->counts.truncdropped)
		{
			live = 0;
			complete = true;
		}
		live += status->counts.delta_live_tuples;
		inserted += status->counts.tuples_inserted;
		deleted += status->counts.tuples_deleted;

		/* and the open transaction, from the outside in: a TRUNCATE takes off all that was before */
		for (PgStat_TableXactStatus *trans = status->trans; trans != NULL; trans = trans->upper)
			levels = lcons(trans, levels);
		foreach(lc, levels)
		{
			PgStat_TableXactStatus *trans = (PgStat_TableXactStatus *) lfirst(lc);

			if (trans->truncdropped)
			{
				live = 0;
				complete = true;
			}
			live += trans->tuples_inserted - trans->tuples_deleted;
			inserted += trans->tuples_inserted;
			deleted += trans->tuples_deleted;
		}
		list_free(levels);
	}
	if (to_free != NULL)
		pfree(to_free);

	complete = complete || stats_since_creation(classtup);
	if (live > 0 && complete && consistent)
		return live;

	/* A table without pages is empty, whatever the counter says. */
	pages = relation_pages(classtup, false);
	if (pages == 0)
		return 0;

	if (live > 0 && complete && pages > PROBE_PAGES)
		return checked_rows(relid, classtup, live, inserted, deleted, pages);

	/*
	 * The statistics were lost or are not right, or they say that the table is
	 * empty, which may only mean that another session has not sent its rows yet.
	 * Look at the table: a small one is counted, of a large one a few pages are.
	 */
	rows = probe_rows(relid);

	/*
	 * For a large table, the rows per page at the last VACUUM or ANALYZE, which
	 * pg_class keeps through a crash, times the present number of pages is the
	 * better estimate (the planner does it like this), unless many rows were
	 * deleted or changed since then.  It is also what there is for a table that
	 * is locked.
	 */
	if (!complete && form->reltuples > 0 && form->relpages > 0 && (rows < 0 || pages > PROBE_PAGES))
	{
		double		analyzed = (double) form->reltuples / form->relpages * pages;

		if (rows < 0 || (analyzed < 2 * rows && rows < 2 * analyzed))
			rows = analyzed;
	}
	if (rows < 0)
		rows = Max(live, 0);

	return (int64) rint(rows);
}

/*
 * babelfish_table_rows(oid): number of rows of a table, the sum of its
 * partitions if it has any.  NULL if there is no such table.
 */
Datum
babelfish_table_rows(PG_FUNCTION_ARGS)
{
	Oid			relid = PG_GETARG_OID(0);
	HeapTuple	tup;
	char		relkind;
	int64		rows = 0;
	struct
	{
		Oid			relid;
		LocalTransactionId lxid;
		CommandId	cid;
		int64		rows;
	}		   *last = fcinfo->flinfo->fn_extra;

	/*
	 * The views show the count of the table for each of its indexes, one after
	 * the other.  Kept for this command only: an expression in a procedure is
	 * set up once for the whole transaction.
	 */
	if (last != NULL && last->relid == relid &&
		last->lxid == MyProc->vxid.lxid && last->cid == GetCurrentCommandId(false))
		PG_RETURN_INT64(last->rows);

	tup = SearchSysCache1(RELOID, ObjectIdGetDatum(relid));
	if (!HeapTupleIsValid(tup))
		PG_RETURN_NULL();
	relkind = ((Form_pg_class) GETSTRUCT(tup))->relkind;

	if (relkind == RELKIND_PARTITIONED_TABLE)
	{
		List	   *children = find_all_inheritors(relid, NoLock, NULL);
		ListCell   *lc;

		foreach(lc, children)
		{
			HeapTuple	child = SearchSysCache1(RELOID, ObjectIdGetDatum(lfirst_oid(lc)));

			if (!HeapTupleIsValid(child))
				continue;
			if (((Form_pg_class) GETSTRUCT(child))->relkind == RELKIND_RELATION)
				rows += table_rows(lfirst_oid(lc), child);
			ReleaseSysCache(child);
		}
		list_free(children);
	}
	else if (relkind == RELKIND_RELATION || relkind == RELKIND_MATVIEW)
		rows = table_rows(relid, tup);
	else
	{
		ReleaseSysCache(tup);
		PG_RETURN_NULL();
	}

	ReleaseSysCache(tup);
	if (last == NULL)
		last = fcinfo->flinfo->fn_extra = MemoryContextAlloc(fcinfo->flinfo->fn_mcxt, sizeof(*last));
	last->relid = relid;
	last->lxid = MyProc->vxid.lxid;
	last->cid = GetCurrentCommandId(false);
	last->rows = rows;
	PG_RETURN_INT64(rows);
}

/*
 * babelfish_partition_pages(partition_id, index_id, kind): pages of a row of
 * sys.partitions.  Its partition_id is the oid of the table for a heap and that
 * of the index for an index.  The rows of a clustered index are in the table,
 * so index 1 has the pages of both.
 *
 * Used are the pages of the main fork, reserved those of the free space map and
 * the visibility map as well.  LOB pages are those of the TOAST table and its
 * index; PostgreSQL has no row overflow data apart from that.
 */
Datum
babelfish_partition_pages(PG_FUNCTION_ARGS)
{
	Oid			relid = (Oid) PG_GETARG_INT64(0);
	int32		index_id = PG_GETARG_INT32(1);
	int32		kind = PG_GETARG_INT32(2);
	bool		reserved = (kind == PAGES_IN_ROW_RESERVED || kind == PAGES_LOB_RESERVED);
	HeapTuple	tup = SearchSysCache1(RELOID, ObjectIdGetDatum(relid));
	Form_pg_class form;
	Oid			heapid = InvalidOid;
	Oid			toastid = InvalidOid;
	int64		pages = 0;

	if (!HeapTupleIsValid(tup))
		PG_RETURN_NULL();
	form = (Form_pg_class) GETSTRUCT(tup);

	if (form->relkind == RELKIND_INDEX || form->relkind == RELKIND_PARTITIONED_INDEX)
	{
		if (index_id == 1)
			heapid = IndexGetRelation(relid, true);
	}
	else
		heapid = relid;

	switch (kind)
	{
		case PAGES_IN_ROW_DATA:
			pages = relation_pages_by_oid(OidIsValid(heapid) ? heapid : relid, false);
			break;

		case PAGES_IN_ROW_USED:
		case PAGES_IN_ROW_RESERVED:
			pages = relation_pages(tup, reserved);
			if (OidIsValid(heapid) && heapid != relid)
				pages += relation_pages_by_oid(heapid, reserved);
			break;

		case PAGES_LOB_USED:
		case PAGES_LOB_RESERVED:
			if (OidIsValid(heapid))
			{
				HeapTuple	heaptup = SearchSysCache1(RELOID, ObjectIdGetDatum(heapid));

				if (HeapTupleIsValid(heaptup))
				{
					toastid = ((Form_pg_class) GETSTRUCT(heaptup))->reltoastrelid;
					ReleaseSysCache(heaptup);
				}
			}
			if (OidIsValid(toastid) && (pages = relation_pages_by_oid(toastid, reserved)) > 0)
			{
				Relation	pg_index = table_open(IndexRelationId, AccessShareLock);
				ScanKeyData key;
				SysScanDesc scan;
				HeapTuple	idxtup;

				ScanKeyInit(&key, Anum_pg_index_indrelid, BTEqualStrategyNumber, F_OIDEQ, ObjectIdGetDatum(toastid));
				scan = systable_beginscan(pg_index, IndexIndrelidIndexId, true, NULL, 1, &key);
				while (HeapTupleIsValid(idxtup = systable_getnext(scan)))
					pages += relation_pages_by_oid(((Form_pg_index) GETSTRUCT(idxtup))->indexrelid, reserved);
				systable_endscan(scan);
				table_close(pg_index, AccessShareLock);
			}
			break;

		default:
			elog(ERROR, "unrecognized kind of page count: %d", kind);
	}

	ReleaseSysCache(tup);
	PG_RETURN_INT64(pages);
}
