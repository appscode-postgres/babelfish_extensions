/*-------------------------------------------------------------------------
 *
 * server_stats.c
 *	  The state of the server, for the system views that monitoring products ask:
 *	  files and space, I/O, memory, CPU, performance counters, waits.
 *
 * The counters come from server_counters.h, the rest is looked up when somebody
 * asks.  Two rules for all functions here:
 *
 * They check the rights themselves, as they can also be called on the PostgreSQL
 * port.  What SQL Server wants VIEW SERVER STATE for needs sysadmin here, or the
 * rights PostgreSQL wants for the same things (pg_monitor).
 *
 * They do not wait for a lock on a user table, and do not fail because a table
 * is dropped or a session ends in the meantime.
 *
 *-------------------------------------------------------------------------
 */
#include "postgres.h"

#include <dirent.h>
#include <sys/stat.h>
#ifndef WIN32
#include <sys/statvfs.h>
#endif
#include <time.h>
#include <unistd.h>

#include "access/genam.h"
#include "access/htup_details.h"
#include "access/table.h"
#include "access/xact.h"
#include "access/xlog.h"
#include "access/xlog_internal.h"
#include "access/xlogarchive.h"
#include "access/xlogrecovery.h"
#include "catalog/namespace.h"
#include "catalog/pg_authid.h"
#include "catalog/pg_class.h"
#include "catalog/pg_namespace.h"
#include "catalog/pg_tablespace_d.h"
#include "common/file_utils.h"
#include "common/relpath.h"
#include "fmgr.h"
#include "funcapi.h"
#include "miscadmin.h"
#include "pgstat.h"
#include "storage/fd.h"
#include "storage/proc.h"
#include "utils/acl.h"
#include "utils/builtins.h"
#include "utils/hsearch.h"
#include "utils/memutils.h"
#include "utils/relmapper.h"
#include "utils/syscache.h"
#include "utils/timestamp.h"

#include "catalog.h"
#include "multidb.h"
#include "pltsql.h"
#include "server_stats.h"

#define MASTER_DBID 1
#define TEMPDB_DBID 2

#define DATA_FILE 1
#define LOG_FILE 2

PG_FUNCTION_INFO_V1(babelfish_has_server_state);
PG_FUNCTION_INFO_V1(babelfish_require_server_state);
PG_FUNCTION_INFO_V1(babelfish_server_state_error);
PG_FUNCTION_INFO_V1(babelfish_file_pages);
PG_FUNCTION_INFO_V1(babelfish_data_directory);
PG_FUNCTION_INFO_V1(babelfish_volume);
PG_FUNCTION_INFO_V1(babelfish_file_io);

/* The counters, NULL if babelfishpg_tds was not loaded at the start */
BbfCountersApi *
bbf_counters(void)
{
	static BbfCountersApi **api = NULL;

	if (api == NULL)
		api = (BbfCountersApi **) find_rendezvous_variable(BBF_COUNTERS_RENDEZVOUS);
	return (*api != NULL && (*api)->shared != NULL) ? *api : NULL;
}

/* ---------------------------------------------------------------------
 * Rights
 * ---------------------------------------------------------------------
 */

/*
 * May the login see the state of the server?  It is the login that counts, and
 * not the owner of a procedure or view that is being executed.
 */
bool
bbf_has_server_state(void)
{
	Oid			login = GetSessionUserId();

	return superuser_arg(login) ||
		has_privs_of_role(login, ROLE_PG_MONITOR) ||
		(OidIsValid(get_sysadmin_oid()) && has_privs_of_role(login, get_sysadmin_oid()));
}

void
bbf_require_server_state(void)
{
	if (!bbf_has_server_state())
		ereport(ERROR,
				(errcode(ERRCODE_INSUFFICIENT_PRIVILEGE),
				 errmsg("VIEW SERVER PERFORMANCE STATE permission was denied on object 'server', database 'master'.")));
}

Datum
babelfish_has_server_state(PG_FUNCTION_ARGS)
{
	PG_RETURN_BOOL(bbf_has_server_state());
}

/* For views that have no function of their own: true, or the error of SQL Server. */
Datum
babelfish_require_server_state(PG_FUNCTION_ARGS)
{
	bbf_require_server_state();
	PG_RETURN_BOOL(true);
}

/*
 * The errors of SQL Server that the functions and procedures in SQL raise; the
 * numbers are in error_mapping.txt.
 */
Datum
babelfish_server_state_error(PG_FUNCTION_ARGS)
{
	int32		number = PG_GETARG_INT32(0);
	char	   *arg = text_to_cstring(PG_GETARG_TEXT_PP(1));

	switch (number)
	{
		case 297:
			ereport(ERROR,
					(errcode(ERRCODE_INSUFFICIENT_PRIVILEGE),
					 errmsg("The user does not have permission to perform this action.")));
			break;
		case 2521:
			ereport(ERROR,
					(errcode(ERRCODE_UNDEFINED_DATABASE),
					 errmsg("Could not find database ID %s. The database ID either does not exist, or the database was dropped before a statement tried to use it. Verify if the database ID exists by querying the sys.databases catalog view.", arg)));
			break;
		case 2561:
			ereport(ERROR,
					(errcode(ERRCODE_INVALID_PARAMETER_VALUE),
					 errmsg("Parameter %s is incorrect for this statement.", arg)));
			break;
		case 2573:
			ereport(ERROR,
					(errcode(ERRCODE_UNDEFINED_OBJECT),
					 errmsg("Could not find table or object ID %s. Check system catalog.", arg)));
			break;
		case 2591:
			ereport(ERROR,
					(errcode(ERRCODE_UNDEFINED_OBJECT),
					 errmsg("Cannot find a row in the system catalog with the index ID %s.", arg)));
			break;
		case 15325:
			ereport(ERROR,
					(errcode(ERRCODE_UNDEFINED_OBJECT),
					 errmsg("The current database does not contain a file named '%s'.", arg)));
			break;
		default:
			elog(ERROR, "unrecognized error number: %d", number);
	}
	PG_RETURN_INT32(number);
}

/* ---------------------------------------------------------------------
 * Files and space
 *
 * A database is a set of schemas here, all in one PostgreSQL database.  Its data
 * file is the sum of the files of its tables and indexes.  tempdb is what is in
 * the temporary files.  The log is the WAL, one for all databases.
 * ---------------------------------------------------------------------
 */

typedef struct DbPages
{
	int32		dbid;			/* hash key */
	int64		size;
	int64		used;			/* without free space map and visibility map */
	int64		internal;		/* tempdb: files of sorts and hashes */
} DbPages;

typedef struct SchemaDb
{
	Oid			nspid;			/* hash key */
	int16		dbid;			/* 0 if it does not belong to a database */
} SchemaDb;

typedef struct ToastedTable
{
	Oid			relid;			/* hash key */
	int16		dbid;
	bool		has_toast;		/* is there anything in its TOAST table? */
} ToastedTable;

/*
 * Bytes of one fork of a relation.  The files are looked at, and not the relation
 * opened, for which a lock would be needed.  They can be gone in the meantime.
 */
static int64
fork_bytes(Oid spcid, RelFileNumber number, ForkNumber fork)
{
	RelPathStr	path = GetRelationPath(MyDatabaseId, spcid, number, INVALID_PROC_NUMBER, fork);
	int64		bytes = 0;

	for (int segment = 0;; segment++)
	{
		char		name[MAXPGPATH];
		struct stat st;

		if (segment == 0)
			strlcpy(name, path.str, sizeof(name));
		else
			snprintf(name, sizeof(name), "%s.%d", path.str, segment);
		if (stat(name, &st) < 0)
			break;
		bytes += st.st_size;
		if (st.st_size < (off_t) RELSEG_SIZE * BLCKSZ)
			break;
	}
	return bytes;
}

/* Bytes in the files of a directory whose names begin with a prefix; 0 if there is no directory. */
static int64
directory_bytes(const char *path, const char *prefix, bool (*accept) (const char *name))
{
	DIR		   *dir = AllocateDir(path);
	struct dirent *entry;
	int64		bytes = 0;

	if (dir == NULL)
		return 0;
	while ((entry = ReadDirExtended(dir, path, LOG)) != NULL)
	{
		char		name[MAXPGPATH * 2];
		struct stat st;

		if (entry->d_name[0] == '.' || strncmp(entry->d_name, prefix, strlen(prefix)) != 0)
			continue;
		if (accept != NULL && !accept(entry->d_name))
			continue;
		snprintf(name, sizeof(name), "%s/%s", path, entry->d_name);
		if (stat(name, &st) < 0)
			continue;
		if (S_ISDIR(st.st_mode))
			bytes += directory_bytes(name, "", NULL);	/* a shared file set */
		else
			bytes += st.st_size;
	}
	FreeDir(dir);
	return bytes;
}

/* t<number of the session>_<number of the file>, see GetRelationPath */
static bool
is_temp_relation_file(const char *name)
{
	const char *p = name + 1;

	if (*p < '0' || *p > '9')
		return false;
	while (*p >= '0' && *p <= '9')
		p++;
	return *p == '_';
}

static bool
is_wal_file(const char *name)
{
	return IsXLogFileName(name) || IsPartialXLogFileName(name);
}

HTAB *
bbf_schema_db_cache(MemoryContext context)
{
	HASHCTL		ctl = {0};

	ctl.keysize = sizeof(Oid);
	ctl.entrysize = sizeof(SchemaDb);
	ctl.hcxt = context;
	return hash_create("schemas", 64, &ctl, HASH_ELEM | HASH_BLOBS | HASH_CONTEXT);
}

/* The database that a schema belongs to */
int16
bbf_schema_db(HTAB *schemas, Oid nspid)
{
	bool		found;
	SchemaDb   *entry = (SchemaDb *) hash_search(schemas, &nspid, HASH_ENTER, &found);

	if (!found)
	{
		HeapTuple	nsp = SearchSysCache1(NAMESPACEOID, ObjectIdGetDatum(nspid));

		entry->dbid = 0;
		if (HeapTupleIsValid(nsp))
		{
			NameData	name = ((Form_pg_namespace) GETSTRUCT(nsp))->nspname;
			HeapTuple	ext;

			ReleaseSysCache(nsp);
			ext = SearchSysCache1(SYSNAMESPACENAME, NameGetDatum(&name));
			if (HeapTupleIsValid(ext))
			{
				bool		isnull;
				Datum		dbid = SysCacheGetAttr(SYSNAMESPACENAME, ext, Anum_namespace_ext_dbid, &isnull);

				if (!isnull)
					entry->dbid = DatumGetInt16(dbid);
				ReleaseSysCache(ext);
			}
		}
	}
	return entry->dbid;
}

typedef struct ToastFile
{
	Oid			tableid;
	Oid			spcid;
	RelFileNumber number;
	bool		is_index;
} ToastFile;

static void
add_relation(HTAB *dbs, int16 dbid, Oid spcid, RelFileNumber number)
{
	int32		key = dbid;
	bool		found;
	DbPages    *db;
	int64		used;
	int64		size;

	if (dbid <= 0)
		return;
	db = (DbPages *) hash_search(dbs, &key, HASH_ENTER, &found);
	if (!found)
		db->size = db->used = db->internal = 0;

	used = fork_bytes(spcid, number, MAIN_FORKNUM);
	size = used;
	for (ForkNumber fork = MAIN_FORKNUM + 1; fork <= MAX_FORKNUM; fork++)
		size += fork_bytes(spcid, number, fork);
	db->used += used / BLCKSZ;
	db->size += size / BLCKSZ;
}

/*
 * The pages of all databases, in one pass over pg_class.
 */
static HTAB *
all_database_pages(MemoryContext context)
{
	HASHCTL		ctl = {0};
	HTAB	   *dbs;
	HTAB	   *schemas;
	HTAB	   *tables;
	Relation	rel;
	SysScanDesc scan;
	HeapTuple	tup;
	List	   *toast = NIL;
	ListCell   *lc;
	int32		tempdb = TEMPDB_DBID;
	bool		found;
	DbPages    *db;
	char		path[MAXPGPATH];
	int64		bytes;
	int64		internal;

	ctl.keysize = sizeof(int32);
	ctl.entrysize = sizeof(DbPages);
	ctl.hcxt = context;
	dbs = hash_create("pages of databases", 32, &ctl, HASH_ELEM | HASH_BLOBS | HASH_CONTEXT);
	schemas = bbf_schema_db_cache(CurrentMemoryContext);
	ctl.keysize = sizeof(Oid);
	ctl.entrysize = sizeof(ToastedTable);
	ctl.hcxt = CurrentMemoryContext;
	tables = hash_create("tables with a TOAST table", 1024, &ctl, HASH_ELEM | HASH_BLOBS | HASH_CONTEXT);

	rel = table_open(RelationRelationId, AccessShareLock);
	scan = systable_beginscan(rel, InvalidOid, false, NULL, 0, NULL);
	while (HeapTupleIsValid(tup = systable_getnext(scan)))
	{
		Form_pg_class form = (Form_pg_class) GETSTRUCT(tup);
		Oid			spcid = OidIsValid(form->reltablespace) ? form->reltablespace : MyDatabaseTableSpace;

		CHECK_FOR_INTERRUPTS();
		if (!RELKIND_HAS_STORAGE(form->relkind) || form->relisshared || !RelFileNumberIsValid(form->relfilenode) ||
			form->relpersistence == RELPERSISTENCE_TEMP)
			continue;

		if (form->relnamespace == PG_TOAST_NAMESPACE)
		{
			/* pg_toast_<oid of the table>, its index pg_toast_<oid>_index */
			unsigned int tableid;

			if (sscanf(NameStr(form->relname), "pg_toast_%u", &tableid) == 1)
			{
				ToastFile  *file = (ToastFile *) palloc(sizeof(ToastFile));

				file->tableid = tableid;
				file->spcid = spcid;
				file->number = form->relfilenode;
				file->is_index = (form->relkind == RELKIND_INDEX);
				toast = lappend(toast, file);
			}
			continue;
		}

		{
			int16		dbid = bbf_schema_db(schemas, form->relnamespace);

			add_relation(dbs, dbid, spcid, form->relfilenode);
			if (OidIsValid(form->reltoastrelid) && dbid > 0)
			{
				ToastedTable *entry = (ToastedTable *) hash_search(tables, &form->oid, HASH_ENTER, &found);

				entry->dbid = dbid;
				entry->has_toast = false;
			}
		}
	}
	systable_endscan(scan);
	table_close(rel, AccessShareLock);

	/*
	 * A TOAST table without any pages has an index of one page.  sp_spaceused and
	 * sys.allocation_units say that such a table has no LOB data, so that page is
	 * not counted here either.
	 */
	for (int pass = 0; pass < 2; pass++)
	{
		foreach(lc, toast)
		{
			ToastFile  *file = (ToastFile *) lfirst(lc);
			ToastedTable *entry;

			if (file->is_index != (pass == 1))
				continue;
			entry = (ToastedTable *) hash_search(tables, &file->tableid, HASH_FIND, NULL);
			if (entry == NULL)
				continue;
			if (!file->is_index)
				entry->has_toast = (fork_bytes(file->spcid, file->number, MAIN_FORKNUM) > 0);
			if (entry->has_toast)
				add_relation(dbs, entry->dbid, file->spcid, file->number);
		}
	}

	/* tempdb: the temporary tables and the files of sorts and hashes of all sessions */
	db = (DbPages *) hash_search(dbs, &tempdb, HASH_ENTER, &found);
	if (!found)
		db->size = db->used = db->internal = 0;
	bytes = directory_bytes(DatabasePath, "t", is_temp_relation_file);
	snprintf(path, sizeof(path), "base/%s", PG_TEMP_FILES_DIR);
	internal = directory_bytes(path, "", NULL);
	db->internal = internal / BLCKSZ;
	db->size += (bytes + internal) / BLCKSZ;
	db->used += (bytes + internal) / BLCKSZ;

	hash_destroy(schemas);
	hash_destroy(tables);
	list_free_deep(toast);
	return dbs;
}

/*
 * The same for a caller that asks for each database: the last answer is used
 * again in the same command, if it is not older than a moment.  In a procedure
 * that waits for something in a loop, the command can be the same for a long time.
 */
static DbPages *
database_pages(int32 dbid)
{
	static MemoryContext context = NULL;
	static HTAB *dbs = NULL;
	static LocalTransactionId lxid = InvalidLocalTransactionId;
	static CommandId cid;
	static TimestampTz asked;

	if (dbs == NULL || lxid != MyProc->vxid.lxid || cid != GetCurrentCommandId(false) ||
		TimestampDifferenceExceeds(asked, GetCurrentTimestamp(), 100))
	{
		dbs = NULL;
		if (context == NULL)
			context = AllocSetContextCreate(TopMemoryContext, "pages of databases", ALLOCSET_SMALL_SIZES);
		else
			MemoryContextReset(context);
		dbs = all_database_pages(context);
		lxid = MyProc->vxid.lxid;
		cid = GetCurrentCommandId(false);
		asked = GetCurrentTimestamp();
	}
	return (DbPages *) hash_search(dbs, &dbid, HASH_FIND, NULL);
}

/*
 * The first byte of the WAL that a checkpoint could not remove: the one that a
 * replication slot still needs, or that has not been archived.  If nothing holds
 * it back, that is the current end of the WAL.
 */
static XLogRecPtr
wal_held_from(XLogRecPtr end)
{
	XLogRecPtr	from = end;
	XLogRecPtr	slots = XLogGetReplicationSlotMinimumLSN();

	if (XLogRecPtrIsValid(slots) && slots < from)
		from = slots;

	if (XLogArchivingActive() && !RecoveryInProgress())
	{
		int			save_consistency = pgstat_fetch_consistency;
		PgStat_ArchiverStats *archiver;
		XLogSegNo	current;
		XLogSegNo	archived = 0;

		pgstat_fetch_consistency = PGSTAT_FETCH_CONSISTENCY_NONE;
		archiver = pgstat_fetch_stat_archiver();
		pgstat_fetch_consistency = save_consistency;

		XLByteToSeg(end, current, wal_segment_size);
		if (IsXLogFileName(archiver->last_archived_wal))
		{
			TimeLineID	tli;

			XLogFromFileName(archiver->last_archived_wal, &tli, &archived, wal_segment_size);
		}
		else if (archiver->failed_count == 0)
			archived = current;	/* nothing to archive yet */

		/* the current segment is never archived before it is full */
		if (archived + 1 < current)
		{
			XLogRecPtr	first;

			XLogSegNoOffsetToRecPtr(archived + 1, 0, wal_segment_size, first);
			if (first < from)
				from = first;
		}
	}
	return from;
}

/*
 * babelfish_file_pages(database_id, file_id, kind): 8 KB pages of a file.
 * kind 1 is its size, 2 the used part, 3 the part of tempdb that is used by sorts
 * and hashes.
 *
 * The size of the log is that of all files of the WAL.  Used is what cannot be
 * given back: on SQL Server the log fills up if nobody truncates it, here if a
 * replication slot or the archive holds it back.  Everything else is removed or
 * used again at the next checkpoint, and is not something that runs full.
 *
 * NULL if there is no such file, and for the log if the login may not see it.
 */
Datum
babelfish_file_pages(PG_FUNCTION_ARGS)
{
	int32		dbid;
	int32		file;
	int32		kind;

	if (PG_ARGISNULL(0) || PG_ARGISNULL(1) || PG_ARGISNULL(2))
		PG_RETURN_NULL();
	dbid = PG_GETARG_INT32(0);
	file = PG_GETARG_INT32(1);
	kind = PG_GETARG_INT32(2);

	if (file == DATA_FILE)
	{
		DbPages    *db = database_pages(dbid);

		switch (kind)
		{
			case 1:
				/* never 0: everybody divides by it */
				PG_RETURN_INT64(db ? Min(Max(db->size, 1), PG_INT32_MAX) : 1);
			case 2:
				PG_RETURN_INT64(db ? Min(db->used, PG_INT32_MAX) : 0);
			case 3:
				PG_RETURN_INT64(db ? db->internal : 0);
		}
	}
	else if (file == LOG_FILE)
	{
		int64		size;
		int64		used;
		XLogRecPtr	end;

		if (!bbf_has_server_state())
			PG_RETURN_NULL();
		size = Max(directory_bytes(XLOGDIR, "", is_wal_file) / BLCKSZ, 1);
		if (kind == 1)
			PG_RETURN_INT64(size);
		end = RecoveryInProgress() ? GetXLogReplayRecPtr(NULL) : GetXLogInsertRecPtr();
		/* the page that is being written is always in use */
		used = (int64) ((end - wal_held_from(end)) / BLCKSZ) + 1;
		if (kind == 2)
			PG_RETURN_INT64(Min(used, size));
	}
	PG_RETURN_NULL();
}

/*
 * The directory of a file, without the last slash.  A login that may not see it
 * gets "." instead.
 */
Datum
babelfish_data_directory(PG_FUNCTION_ARGS)
{
	int32		file = PG_GETARG_INT32(0);

	if (!bbf_has_server_state())
		PG_RETURN_TEXT_P(cstring_to_text("."));
	PG_RETURN_TEXT_P(cstring_to_text(psprintf("%s/%s", DataDir, file == LOG_FILE ? XLOGDIR : DatabasePath)));
}

/*
 * babelfish_volume(file_id): the file system that has the directory of the file.
 */
Datum
babelfish_volume(PG_FUNCTION_ARGS)
{
	int32		file = PG_GETARG_INT32(0);
	TupleDesc	tupdesc;
	Datum		values[3];
	bool		nulls[3] = {true, true, true};

	bbf_require_server_state();
	if (get_call_result_type(fcinfo, NULL, &tupdesc) != TYPEFUNC_COMPOSITE)
		elog(ERROR, "return type must be a row type");

#ifndef WIN32
	{
		const char *directory = (file == LOG_FILE) ? XLOGDIR : DatabasePath;
		struct statvfs fs;
		struct stat st;
		char	   *mount = realpath(directory, NULL);

		if (statvfs(directory, &fs) == 0)
		{
			values[1] = Int64GetDatum((int64) fs.f_blocks * (int64) fs.f_frsize);
			/* what an ordinary user can still write, without the part reserved for root */
			values[2] = Int64GetDatum((int64) fs.f_bavail * (int64) fs.f_frsize);
			nulls[1] = nulls[2] = false;
		}

		/* the mount point is the last directory upwards that is on the same device */
		if (mount != NULL && stat(directory, &st) == 0)
		{
			for (;;)
			{
				char	   *parent = pstrdup(mount);
				struct stat parent_st;
				char	   *slash = strrchr(parent, '/');

				if (slash == NULL || mount[1] == '\0')
					break;
				slash[slash == parent ? 1 : 0] = '\0';
				if (stat(parent, &parent_st) < 0 || parent_st.st_dev != st.st_dev)
					break;
				strcpy(mount, parent);	/* it is shorter */
			}
			values[0] = CStringGetTextDatum(mount);
			nulls[0] = false;
		}
		free(mount);
	}
#endif
	PG_RETURN_DATUM(HeapTupleGetDatum(heap_form_tuple(BlessTupleDesc(tupdesc), values, nulls)));
}

/*
 * babelfish_file_io(): what was read from and written to each file, one row for
 * each database that has done something, and the log.
 *
 * The reads and writes of the sessions are counted for their current database.
 * What is left of those of the whole server belongs to no database: what the
 * background processes write, and the sessions on the PostgreSQL port.  It is
 * shown for master, and so is all I/O of the WAL.  So the sum over all files is
 * what the server did, and no number is shown twice.
 */
Datum
babelfish_file_io(PG_FUNCTION_ARGS)
{
	ReturnSetInfo *rsinfo = (ReturnSetInfo *) fcinfo->resultinfo;
	BbfCountersApi *api = bbf_counters();
	uint64		sum[BBF_DC_WRITE_US + 1] = {0};
	Datum		values[8];
	bool		nulls[8] = {0};

	bbf_require_server_state();
	InitMaterializedSRF(fcinfo, 0);
	if (api == NULL)
		PG_RETURN_NULL();

	values[1] = Int32GetDatum(DATA_FILE);
	for (int i = 0; i < BBF_MAX_DB_COUNTERS; i++)
	{
		BbfDbCounters *db = &api->shared->db[i];
		int32		dbid = (int32) pg_atomic_read_u32(&db->dbid);
		uint64		n[BBF_DC_WRITE_US + 1];

		if (dbid == 0)
			continue;
		for (int j = 0; j <= BBF_DC_WRITE_US; j++)
		{
			n[j] = pg_atomic_read_u64(&db->c[j]);
			/* those of master are added to the rest anyway */
			if (dbid != MASTER_DBID)
				sum[j] += n[j];
		}
		if (dbid == MASTER_DBID)
			continue;
		values[0] = Int32GetDatum(dbid);
		values[2] = Int64GetDatum(n[BBF_DC_READS]);
		values[3] = Int64GetDatum(n[BBF_DC_READS] * BLCKSZ);
		values[4] = Int64GetDatum(n[BBF_DC_READ_US] / 1000);
		values[5] = Int64GetDatum(n[BBF_DC_WRITES]);
		values[6] = Int64GetDatum(n[BBF_DC_WRITES] * BLCKSZ);
		values[7] = Int64GetDatum(n[BBF_DC_WRITE_US] / 1000);
		tuplestore_putvalues(rsinfo->setResult, rsinfo->setDesc, values, nulls);
	}

	{
		static const BbfServerTotal source[] = {BBF_ST_READS, BBF_ST_READ_US, BBF_ST_WRITES, BBF_ST_WRITE_US};
		static const BbfServerTotal rest[] = {BBF_ST_MASTER_READS, BBF_ST_MASTER_READ_US, BBF_ST_MASTER_WRITES, BBF_ST_MASTER_WRITE_US};
		uint64		n[BBF_DC_WRITE_US + 1];

		for (int j = 0; j <= BBF_DC_WRITE_US; j++)
		{
			uint64		total = api->server_total(source[j], MyDatabaseId) + pg_atomic_read_u64(&api->shared->tempfile[j]);

			/*
			 * A session adds to its database at the end of a batch, and sends
			 * its statistics a little later.  So the rest can be too small for
			 * a moment; the last value is shown then.
			 */
			n[j] = api->never_back(rest[j], total > sum[j] ? total - sum[j] : 0, BBF_BACK_LATE);
		}
		values[0] = Int32GetDatum(MASTER_DBID);
		values[2] = Int64GetDatum(n[BBF_DC_READS]);
		values[3] = Int64GetDatum(n[BBF_DC_READS] * BLCKSZ);
		values[4] = Int64GetDatum(n[BBF_DC_READ_US] / 1000);
		values[5] = Int64GetDatum(n[BBF_DC_WRITES]);
		values[6] = Int64GetDatum(n[BBF_DC_WRITES] * BLCKSZ);
		values[7] = Int64GetDatum(n[BBF_DC_WRITE_US] / 1000);
		tuplestore_putvalues(rsinfo->setResult, rsinfo->setDesc, values, nulls);
	}

	/* the log: a write is only done when it is on the disk, so the fsync counts as part of it */
	values[1] = Int32GetDatum(LOG_FILE);
	values[2] = Int64GetDatum(api->server_total(BBF_ST_WAL_READS, MyDatabaseId));
	values[3] = Int64GetDatum(api->server_total(BBF_ST_WAL_READ_BYTES, MyDatabaseId));
	values[4] = Int64GetDatum(api->server_total(BBF_ST_WAL_READ_US, MyDatabaseId) / 1000);
	values[5] = Int64GetDatum(api->server_total(BBF_ST_WAL_WRITES, MyDatabaseId));
	values[6] = Int64GetDatum(api->server_total(BBF_ST_WAL_WRITE_BYTES, MyDatabaseId));
	values[7] = Int64GetDatum((api->server_total(BBF_ST_WAL_WRITE_US, MyDatabaseId) +
							   api->server_total(BBF_ST_WAL_FSYNC_US, MyDatabaseId)) / 1000);
	tuplestore_putvalues(rsinfo->setResult, rsinfo->setDesc, values, nulls);
	PG_RETURN_NULL();
}
