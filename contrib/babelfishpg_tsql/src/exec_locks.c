/*-------------------------------------------------------------------------
 *
 * exec_locks.c
 *	  PostgreSQL's locks in the terms of SQL Server, for sys.dm_tran_locks,
 *	  sys.dm_os_waiting_tasks and the waits in sys.dm_exec_requests.
 *
 * PostgreSQL keeps the locks of rows in the rows.  Its lock table shows only
 * that somebody waits: he holds the lock of the tuple, which is his place in
 * the queue, and waits for the transaction that has changed or locked the row.
 * From this we make the two rows that SQL Server would show: the lock that he
 * waits for, and the one that the other has.  The row locks for which nobody
 * waits do not show up.
 *
 *-------------------------------------------------------------------------
 */
#include "postgres.h"

#include "access/genam.h"
#include "access/htup_details.h"
#include "access/table.h"
#include "access/transam.h"
#include "catalog/pg_class.h"
#include "catalog/pg_index.h"
#include "funcapi.h"
#include "miscadmin.h"
#include "storage/lock.h"
#include "utils/acl.h"
#include "utils/builtins.h"
#include "utils/fmgroids.h"
#include "utils/lsyscache.h"
#include "utils/syscache.h"
#include "utils/timestamp.h"
#include "utils/tuplestore.h"

#include "catalog.h"
#include "exec_frame.h"
#include "multidb.h"
#include "session.h"

extern const uint64 PLTSQL_LOCKTAG_OFFSET;	/* pltsql_utils.c */

/* the last field of the tag of an advisory lock */
#define ADVISORY_APPLOCK	2	/* applock.c */
#define ADVISORY_DATABASE	3	/* pltsql_utils.c */
#define ADVISORY_KEY		7	/* table_hints.c */

/* what a process and its parallel workers have of one lock */
typedef struct LockItem
{
	int			pid;
	LOCKTAG		tag;
	int			slot;
	LOCKMASK	held;
	LOCKMODE	wanted;
	TimestampTz wait_start;
} LockItem;

static int
compare_items(const void *a, const void *b)
{
	const LockItem *x = (const LockItem *) a;
	const LockItem *y = (const LockItem *) b;

	if (x->pid != y->pid)
		return x->pid < y->pid ? -1 : 1;
	return memcmp(&x->tag, &y->tag, sizeof(LOCKTAG));
}

/*
 * The modes of tables.  A reader conflicts only with what SQL Server calls a
 * change of the schema, as under its READ_COMMITTED_SNAPSHOT.
 */
static const char *
table_mode(LOCKMASK held)
{
	if (held & LOCKBIT_ON(AccessExclusiveLock))
		return "Sch-M";
	if (held & LOCKBIT_ON(ExclusiveLock))
		return "X";
	if ((held & LOCKBIT_ON(ShareRowExclusiveLock)) ||
		((held & LOCKBIT_ON(ShareLock)) && (held & LOCKBIT_ON(RowExclusiveLock))))
		return "SIX";
	if (held & LOCKBIT_ON(ShareLock))
		return "S";
	if (held & LOCKBIT_ON(ShareUpdateExclusiveLock))
		return "U";
	if (held & (LOCKBIT_ON(RowExclusiveLock) | LOCKBIT_ON(RowShareLock)))
		return "IX";
	return "Sch-S";
}

/* the modes of sp_getapplock: see getPGLockMode() */
static const char *
applock_mode(LOCKMASK held)
{
	if (held & LOCKBIT_ON(ExclusiveLock))
		return "X";
	if (held & LOCKBIT_ON(ShareUpdateExclusiveLock))
		return (held & LOCKBIT_ON(RowExclusiveLock)) ? "UIX" : "U";
	if (held & LOCKBIT_ON(ShareLock))
		return (held & LOCKBIT_ON(RowExclusiveLock)) ? "SIX" : "S";
	if (held & LOCKBIT_ON(RowExclusiveLock))
		return "IX";
	return "IS";
}

/*
 * The table and its database.  Takes no lock: it may be gone, and then the
 * table is not shown.
 */
static bool
find_table(Oid *relid, int *dbid, bool tables_only)
{
	HeapTuple	tuple;
	Form_pg_class form;
	char	   *schema;
	bool		result = true;

	tuple = SearchSysCache1(RELOID, ObjectIdGetDatum(*relid));
	if (!HeapTupleIsValid(tuple))
		return !tables_only;
	form = (Form_pg_class) GETSTRUCT(tuple);
	*dbid = 0;
	if (form->relpersistence == RELPERSISTENCE_TEMP)
		*dbid = 2;				/* tempdb */
	else
	{
		schema = get_namespace_name(form->relnamespace);
		if (schema == NULL || is_shared_schema(schema) || *relid < FirstNormalObjectId)
			result = !tables_only;
		else
		{
			HeapTuple	nsptuple = SearchSysCache1(SYSNAMESPACENAME, CStringGetDatum(schema));

			if (HeapTupleIsValid(nsptuple))
			{
				bool		isnull;
				Datum		datum = SysCacheGetAttr(SYSNAMESPACENAME, nsptuple, Anum_namespace_ext_dbid, &isnull);

				if (!isnull)
					*dbid = DatumGetInt16(datum);
				ReleaseSysCache(nsptuple);
			}
		}
	}
	if (tables_only && form->relkind != RELKIND_RELATION && form->relkind != RELKIND_PARTITIONED_TABLE &&
		form->relkind != RELKIND_MATVIEW)
		result = false;
	if (form->relkind == RELKIND_INDEX || form->relkind == RELKIND_PARTITIONED_INDEX)
	{
		HeapTuple	idxtuple = SearchSysCache1(INDEXRELID, ObjectIdGetDatum(*relid));

		if (HeapTupleIsValid(idxtuple))
		{
			*relid = ((Form_pg_index) GETSTRUCT(idxtuple))->indrelid;
			ReleaseSysCache(idxtuple);
		}
	}
	ReleaseSysCache(tuple);
	return result;
}

/* does the table have a clustered index in SQL Server's view? */
static bool
has_row_keys(Oid relid)
{
	Relation	rel = table_open(IndexRelationId, AccessShareLock);
	ScanKeyData key;
	SysScanDesc scan;
	HeapTuple	tuple;
	bool		result = false;

	ScanKeyInit(&key, Anum_pg_index_indrelid, BTEqualStrategyNumber, F_OIDEQ, ObjectIdGetDatum(relid));
	scan = systable_beginscan(rel, IndexIndrelidIndexId, true, NULL, 1, &key);
	while (!result && HeapTupleIsValid(tuple = systable_getnext(scan)))
		result = ((Form_pg_index) GETSTRUCT(tuple))->indisprimary || ((Form_pg_index) GETSTRUCT(tuple))->indisclustered;
	systable_endscan(scan);
	table_close(rel, AccessShareLock);
	return result;
}

static BbfLock *
new_lock(const LockItem *item, bool granted)
{
	BbfLock    *lock = palloc0(sizeof(BbfLock));

	lock->pid = item->pid;
	lock->slot = item->slot;
	lock->granted = granted;
	lock->description = "";
	lock->owner = "TRANSACTION";
	lock->entity = 0;
	lock->wait_ms = granted ? 0 : -1;
	if (!granted && item->wait_start != 0)
		lock->wait_ms = Max(0, (GetCurrentTimestamp() - item->wait_start) / 1000);
	return lock;
}

/* a row: RID in a heap, KEY in a table with a clustered index */
static void
set_row(BbfLock *lock, const LOCKTAG *tag)
{
	Oid			relid = tag->locktag_field2;

	(void) find_table(&relid, &lock->dbid, false);
	lock->entity = relid;
	if (has_row_keys(relid))
	{
		lock->type = "KEY";
		lock->description = psprintf("(%08x%04x)", tag->locktag_field3, tag->locktag_field4);
	}
	else
	{
		lock->type = "RID";
		lock->description = psprintf("1:%u:%u", tag->locktag_field3, tag->locktag_field4);
	}
}

/* what the lock is about, apart from the mode; false if it is not shown */
static bool
set_resource(BbfLock *lock, const LOCKTAG *tag, LOCKMASK mode)
{
	Oid			relid = tag->locktag_field2;

	switch ((LockTagType) tag->locktag_type)
	{
		case LOCKTAG_RELATION:
			if (!find_table(&relid, &lock->dbid, lock->granted))
				return false;
			lock->type = "OBJECT";
			lock->entity = relid;
			lock->mode = table_mode(mode);
			return true;

		case LOCKTAG_RELATION_EXTEND:
		case LOCKTAG_PAGE:
			if (lock->granted)
				return false;
			(void) find_table(&relid, &lock->dbid, false);
			lock->type = "PAGE";
			lock->entity = relid;
			lock->description = psprintf("1:%u", tag->locktag_field3);
			lock->mode = "X";
			return true;

		case LOCKTAG_TUPLE:
			/* to have it without waiting for a transaction is a moment only */
			if (lock->granted)
				return false;
			set_row(lock, tag);
			lock->mode = (mode & (LOCKBIT_ON(AccessShareLock) | LOCKBIT_ON(RowShareLock))) ? "S" : "X";
			return true;

		case LOCKTAG_TRANSACTION:
		case LOCKTAG_VIRTUALTRANSACTION:
		case LOCKTAG_SPECULATIVE_TOKEN:
		case LOCKTAG_APPLY_TRANSACTION:
			/* everybody has his own; a wait for a row is in bbf_collect_locks */
			if (lock->granted)
				return false;
			lock->type = "XACT";
			lock->description = psprintf("%u", tag->locktag_type == LOCKTAG_VIRTUALTRANSACTION ?
										 tag->locktag_field2 : tag->locktag_field1);
			lock->mode = "S";
			return true;

		case LOCKTAG_ADVISORY:
			{
				int64		key = ((int64) tag->locktag_field2 << 32) | tag->locktag_field3;

				if (tag->locktag_field4 == ADVISORY_KEY)
				{
					/* a value of a key that HOLDLOCK and MERGE keep others from inserting */
					if (!find_table(&relid, &lock->dbid, false))
						return false;
					lock->type = "KEY";
					lock->entity = relid;
					lock->description = tag->locktag_field3 == 0 ? "(ffffffffffff)" :
						psprintf("(%08x%04x)", tag->locktag_field3, tag->locktag_field2 & 0xFFFF);
					lock->mode = (mode & LOCKBIT_ON(ExclusiveLock)) ? "RangeS-U" : "RangeS-S";
				}
				else if (tag->locktag_field4 == ADVISORY_DATABASE)
				{
					lock->type = "DATABASE";
					lock->dbid = (int) (key - (int64) PLTSQL_LOCKTAG_OFFSET);
					lock->mode = (mode & LOCKBIT_ON(ExclusiveLock)) ? "X" : "S";
					lock->owner = "SHARED_TRANSACTION_WORKSPACE";
				}
				else
				{
					char		name[257];

					lock->type = "APPLICATION";
					if (tag->locktag_field4 != ADVISORY_APPLOCK || !applock_resource_name(key, name, sizeof(name)))
						name[0] = '\0';
					name[pg_mbcharcliplen(name, strlen(name), 32)] = '\0';
					lock->description = psprintf("0:[%s]:(%08x)", name, tag->locktag_field3);
					lock->mode = applock_mode(mode);
				}
				return true;
			}

		case LOCKTAG_OBJECT:
		case LOCKTAG_DATABASE_FROZEN_IDS:
		case LOCKTAG_USERLOCK:
			if (lock->granted)
				return false;
			lock->type = "METADATA";
			lock->description = psprintf("class_id = %u, object_id = %u", tag->locktag_field2, tag->locktag_field3);
			lock->mode = table_mode(mode);
			return true;
	}
	return false;
}

/*
 * The locks of all processes, or of one with pid.  Takes the locks of the
 * lock table for the time of a copy, like pg_locks.
 */
List *
bbf_collect_locks(int pid, bool waiting_only)
{
	LockData   *data = GetLockStatusData();
	LockItem   *items = palloc0((data->nelements + 1) * sizeof(LockItem));
	int			nitems = 0;
	List	   *result = NIL;
	int			i;
	int			j;

	for (i = 0; i < data->nelements; i++)
	{
		LockInstanceData *instance = &data->locks[i];
		LOCKTAG    *tag = &instance->locktag;
		LockItem   *item = &items[nitems++];

		/* the other databases of this server have nothing to do with T-SQL */
		if (tag->locktag_type != LOCKTAG_TRANSACTION && tag->locktag_type != LOCKTAG_VIRTUALTRANSACTION &&
			tag->locktag_type != LOCKTAG_SPECULATIVE_TOKEN && tag->locktag_field1 != MyDatabaseId)
		{
			nitems--;
			continue;
		}
		item->pid = instance->leaderPid;
		item->tag = *tag;
		item->slot = instance->pid == 0 ? -1 : instance->vxid.procNumber;
		item->held = instance->holdMask;
		item->wanted = instance->waitLockMode;
		item->wait_start = instance->waitStart;
	}
	if (nitems > 1)
		qsort(items, nitems, sizeof(LockItem), compare_items);

	/* the fast path has its own entry, and so have parallel workers */
	for (i = 1, j = 0; i < nitems; i++)
	{
		if (compare_items(&items[i], &items[j]) == 0)
		{
			items[j].held |= items[i].held;
			if (items[i].wanted != NoLock)
			{
				items[j].wanted = items[i].wanted;
				items[j].wait_start = items[i].wait_start;
			}
		}
		else
			items[++j] = items[i];
	}
	nitems = Min(nitems, j + 1);

	for (i = 0; i < nitems; i++)
	{
		LockItem   *item = &items[i];
		BbfLock    *lock;

		CHECK_FOR_INTERRUPTS();
		if (item->held != 0 && !waiting_only && (pid == 0 || item->pid == pid))
		{
			lock = new_lock(item, true);
			if (set_resource(lock, &item->tag, item->held))
				result = lappend(result, lock);
		}
		if (item->wanted == NoLock)
			continue;

		if (item->tag.locktag_type == LOCKTAG_TRANSACTION || item->tag.locktag_type == LOCKTAG_SPECULATIVE_TOKEN)
		{
			LockItem   *holder = NULL;
			LockItem   *tuple = NULL;

			for (j = 0; j < nitems; j++)
			{
				if (items[j].pid == item->pid && items[j].tag.locktag_type == LOCKTAG_TUPLE && items[j].held != 0)
					tuple = &items[j];
				if (items[j].held != 0 && items[j].tag.locktag_type == LOCKTAG_TRANSACTION &&
					items[j].tag.locktag_field1 == item->tag.locktag_field1)
					holder = &items[j];
			}
			if (pid == 0 || item->pid == pid)
			{
				const char *command = NULL;

				lock = new_lock(item, false);
				if (tuple)
				{
					set_row(lock, &tuple->tag);
					lock->mode = (tuple->held & (LOCKBIT_ON(AccessShareLock) | LOCKBIT_ON(RowShareLock))) ? "S" :
						bbf_exec_slot_command(item->slot, item->pid, &command) && strncmp(command, "SELECT", 6) == 0 ? "U" : "X";
				}
				else
					(void) set_resource(lock, &item->tag, LOCKBIT_ON(item->wanted));
				result = lappend(result, lock);
			}
			if (holder && !waiting_only && (pid == 0 || holder->pid == pid))
			{
				ListCell   *lc;
				bool		found = false;

				lock = new_lock(holder, true);
				if (tuple)
					set_row(lock, &tuple->tag);
				else
				{
					lock->granted = false;
					(void) set_resource(lock, &item->tag, 0);
					lock->granted = true;
				}
				lock->mode = "X";
				/* several may wait for the same row */
				foreach(lc, result)
				{
					BbfLock    *other = (BbfLock *) lfirst(lc);

					if (other->pid == lock->pid && other->granted && other->entity == lock->entity &&
						strcmp(other->type, lock->type) == 0 && strcmp(other->description, lock->description) == 0)
						found = true;
				}
				if (!found)
					result = lappend(result, lock);
			}
		}
		else if (pid == 0 || item->pid == pid)
		{
			const char *command = NULL;

			lock = new_lock(item, false);
			if (set_resource(lock, &item->tag, LOCKBIT_ON(item->wanted)))
			{
				if (item->tag.locktag_type == LOCKTAG_TUPLE && lock->mode[0] == 'X' &&
					bbf_exec_slot_command(item->slot, item->pid, &command) && strncmp(command, "SELECT", 6) == 0)
					lock->mode = "U";
				result = lappend(result, lock);
			}
		}
	}
	return result;
}

/* A caller who is not a sysadmin gets the locks of the own session only. */
PG_FUNCTION_INFO_V1(bbf_exec_locks);
Datum
bbf_exec_locks(PG_FUNCTION_ARGS)
{
	ReturnSetInfo *rsinfo = (ReturnSetInfo *) fcinfo->resultinfo;
	bool		all = has_privs_of_role(GetSessionUserId(), get_role_oid("sysadmin", false));
	ListCell   *lc;

	InitMaterializedSRF(fcinfo, 0);
	foreach(lc, bbf_collect_locks(all ? 0 : MyProcPid, false))
	{
		BbfLock    *lock = (BbfLock *) lfirst(lc);
		Datum		values[9];
		bool		nulls[9];

		memset(nulls, 0, sizeof(nulls));
		values[0] = Int32GetDatum(lock->pid == 0 ? -2 : lock->pid);
		values[1] = CStringGetTextDatum(lock->type);
		nulls[2] = lock->dbid == 0;
		values[2] = Int32GetDatum(lock->dbid);
		values[3] = CStringGetTextDatum(lock->description);
		values[4] = Int64GetDatum(lock->entity);
		values[5] = CStringGetTextDatum(lock->mode);
		values[6] = BoolGetDatum(lock->granted);
		values[7] = CStringGetTextDatum(lock->owner);
		values[8] = Int64GetDatum(Max(0, lock->wait_ms));
		tuplestore_putvalues(rsinfo->setResult, rsinfo->setDesc, values, nulls);
	}
	return (Datum) 0;
}
