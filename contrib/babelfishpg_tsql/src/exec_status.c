/*-------------------------------------------------------------------------
 *
 * exec_status.c
 *	  What each T-SQL session runs, and the functions under
 *	  sys.dm_exec_requests, sys.dm_exec_sql_text and the like.
 *
 * A session writes the batch or procedure it runs, and the position of the
 * statement, into its slot in shared memory (exec_status.h).  This is a few
 * words for each statement and takes no lock.  Everything else is found out
 * when somebody reads the views.
 *
 *-------------------------------------------------------------------------
 */
#include "postgres.h"

#include <ctype.h>
#include <sys/resource.h>
#include <unistd.h>

#include "access/genam.h"
#include "access/htup_details.h"
#include "access/table.h"
#include "catalog/pg_proc.h"
#include "catalog/pg_trigger.h"
#include "commands/dbcommands.h"
#include "common/hashfn.h"
#include "common/ip.h"
#include "executor/instrument.h"
#include "funcapi.h"
#include "libpq/libpq-be.h"
#include "mb/pg_wchar.h"
#include "miscadmin.h"
#include "storage/ipc.h"
#include "storage/proc.h"
#include "utils/acl.h"
#include "utils/array.h"
#include "utils/backend_status.h"
#include "utils/builtins.h"
#include "utils/fmgroids.h"
#include "utils/fmgrprotos.h"
#include "utils/memutils.h"
#include "utils/syscache.h"
#include "utils/timestamp.h"
#include "utils/tuplestore.h"
#include "utils/uuid.h"
#include "utils/wait_event.h"

#include "catalog.h"
#include "exec_frame.h"
#include "session.h"

/*
 * The names in sys.dm_exec_requests.command.  The index is in shared memory.
 * The first one is for the time in which the batch is parsed.
 */
static const char *const bbf_command_names[] = {
	"", "UNKNOWN TOKEN", "SELECT", "SELECT INTO", "INSERT", "UPDATE", "DELETE", "MERGE", "EXECUTE",
	"CONDITIONAL", "WAITFOR", "PRINT", "RAISERROR", "THROW", "RETURN", "GOTO", "DECLARE", "SET",
	"BEGIN TRANSACTION", "COMMIT TRANSACTION", "ROLLBACK TRANSACTION", "SAVE TRANSACTION",
	"DECLARE CURSOR", "OPEN CURSOR", "FETCH CURSOR", "CLOSE CURSOR", "DEALLOCATE", "BULK INSERT",
	"TRUNCATE TABLE", "CREATE TABLE", "ALTER TABLE", "DROP TABLE", "CREATE INDEX", "ALTER INDEX",
	"DROP INDEX", "CREATE VIEW", "ALTER VIEW", "DROP VIEW", "CREATE PROCEDURE", "ALTER PROCEDURE",
	"DROP PROCEDURE", "CREATE FUNCTION", "ALTER FUNCTION", "DROP FUNCTION", "CREATE TRIGGER",
	"ALTER TRIGGER", "DROP TRIGGER", "ENABLE TRIGGER", "DISABLE TRIGGER", "CREATE SCHEMA", "ALTER SCHEMA",
	"DROP SCHEMA", "CREATE DATABASE", "ALTER DATABASE", "DROP DATABASE", "CREATE TYPE", "DROP TYPE",
	"CREATE SEQUENCE", "ALTER SEQUENCE", "DROP SEQUENCE", "CREATE LOGIN", "ALTER LOGIN", "DROP LOGIN",
	"CREATE USER", "ALTER USER", "DROP USER", "CREATE ROLE", "ALTER ROLE", "DROP ROLE",
	"CREATE SYNONYM", "DROP SYNONYM", "CREATE STATISTICS", "UPDATE STATISTICS", "DROP STATISTICS",
	"CREATE PARTITION", "ALTER PARTITION", "DROP PARTITION", "CREATE FULLTEXT", "ALTER FULLTEXT", "DROP FULLTEXT",
	"ALTER AUTHORIZATION", "ALTER SERVER", "GRANT", "REVOKE", "DENY", "USE", "DBCC", "KILL", "RECONFIGURE",
	"BACKUP DATABASE", "RESTORE DATABASE", "CHECKPOINT", "CREATE", "ALTER", "DROP", "REVERT"
};

#define CMD_PARSING 1

StaticAssertDecl(lengthof(bbf_command_names) < 256, "the command is one byte");

BbfExecSlot *bbf_exec_slot = NULL;

static BbfExecShared *shared = NULL;
static BbfExecFrame *top_frame = NULL;
static int	input_text = -1;	/* the pinned text of the last request */
static bool input_is_set;		/* of this request */

/*
 * Texts above this do not stay pinned in an idle session.  All idle sessions
 * together pin at most half of the store, so that there is room for new texts.
 */
#define MAX_IDLE_TEXT (64 * 1024)
#define MAX_IDLE_BLOCKS Max(1, shared->nblocks / 2 / Max(1, shared->nslots))

BbfExecShared *
bbf_exec_get_shared(void)
{
	if (shared == NULL)
	{
		shared = *(BbfExecShared **) find_rendezvous_variable(BBF_EXEC_RENDEZVOUS);
		/* a babelfishpg_tds of another build, until the server starts again */
		if (shared && shared->slot_size != sizeof(BbfExecSlot) + sizeof(BbfStatEntry))
			shared = NULL;
	}
	return shared;
}

/* ----------
 * The store of texts
 * ----------
 */

static void
hash_text(const char *text, int len, uint64 *hash)
{
	hash[0] = hash_bytes_extended((const unsigned char *) text, len, 0);
	hash[1] = hash_bytes_extended((const unsigned char *) text, len, UINT64CONST(0x9E3779B97F4A7C15));
	if (hash[0] == 0 && hash[1] == 0)
		hash[1] = 1;
}

/* white space and comments */
static const char *
skip_blanks(const char *p)
{
	for (;;)
	{
		if (isspace((unsigned char) *p))
			p++;
		else if (p[0] == '-' && p[1] == '-')
			p += strcspn(p, "\n");
		else if (p[0] == '/' && p[1] == '*')
		{
			int			depth = 0;

			do
			{
				if (p[0] == '/' && p[1] == '*')
				{
					depth++;
					p += 2;
				}
				else if (p[0] == '*' && p[1] == '/')
				{
					depth--;
					p += 2;
				}
				else if (*p)
					p++;
			} while (depth > 0 && *p);
		}
		else
			return p;
	}
}

/*
 * Can the text have a password in it?  Such a text must never get into shared
 * memory, where others read it, and neither may its hash, by which a password
 * can be guessed.  SQL Server goes by the statement, but here the text has not
 * been parsed yet.  So this looks for the words wherever they are, and hides a
 * query on a column named password, too.
 */
static bool
text_is_secret(const char *text)
{
	const char *p;

	for (p = text; *p; p++)
	{
		switch (*p)
		{
			case 'p':
			case 'P':
				/* PWDCOMPARE, PWD= in a provider string, ENCRYPTBYPASSPHRASE */
				if (pg_strncasecmp(p, "password", 8) == 0 || pg_strncasecmp(p, "pwd", 3) == 0 ||
					pg_strncasecmp(p, "passphrase", 10) == 0)
					return true;
				break;
			case 's':
			case 'S':
				if (p[1] == 'p' || p[1] == 'P')
				{
					if (pg_strncasecmp(p, "sp_addlogin", 11) == 0 ||
						pg_strncasecmp(p, "sp_addlinked", 12) == 0 ||
						pg_strncasecmp(p, "sp_addapprole", 13) == 0 ||
						pg_strncasecmp(p, "sp_setapprole", 13) == 0)
						return true;
				}
				else if (pg_strncasecmp(p, "secret", 6) == 0)
					return true;
				break;
			case 'o':
			case 'O':
				if (pg_strncasecmp(p, "openrowset", 10) == 0 || pg_strncasecmp(p, "opendatasource", 14) == 0)
					return true;
				break;
			case 'c':
			case 'C':
				/* ENCRYPTION BY, DECRYPTION BY */
				if (p - text >= 2 && pg_strncasecmp(p, "cryption", 8) == 0 &&
					(pg_strncasecmp(p - 2, "en", 2) == 0 || pg_strncasecmp(p - 2, "de", 2) == 0) &&
					pg_strncasecmp(skip_blanks(p + 8), "by", 2) == 0)
					return true;
				break;
			default:
				break;
		}
	}
	return false;
}

static int
find_text(const uint64 *hash)
{
	int			i = shared->buckets[hash[0] % shared->nblocks];

	while (i >= 0 && (shared->entries[i].hash[0] != hash[0] || shared->entries[i].hash[1] != hash[1]))
		i = shared->entries[i].next;
	return i;
}

static void
remove_text(int i)
{
	BbfTextEntry *entry = &shared->entries[i];
	int		   *link = &shared->buckets[entry->hash[0] % shared->nblocks];
	int			block = entry->first_block;

	while (*link != i)
		link = &shared->entries[*link].next;
	*link = entry->next;

	while (block >= 0)
	{
		int			next = shared->blocks[block].next;

		shared->blocks[block].next = shared->free_block;
		shared->free_block = block;
		block = next;
	}
	shared->nfree += entry->nblocks;
	entry->first_block = -1;
	entry->next = shared->free_entry;
	shared->free_entry = i;
}

static void
pin_entry(BbfTextEntry *entry)
{
	pg_atomic_fetch_add_u32(&entry->pins, 1);
	if (pg_atomic_read_u32(&entry->usage) < 5)
		pg_atomic_fetch_add_u32(&entry->usage, 1);
}

/* Find or store the text and pin it.  Returns -1 if there is no room. */
static int
pin_text(const uint64 *hash, const char *text, int len)
{
	int			i;
	int			need;
	int			futile;

	LWLockAcquire(&shared->text_lock, LW_SHARED);
	i = find_text(hash);
	if (i >= 0)
		pin_entry(&shared->entries[i]);
	LWLockRelease(&shared->text_lock);
	if (i >= 0)
		return i;

	/* one text takes at most an eighth of the space, the rest of it is cut */
	if (len > (int) (Min(shared->nblocks / 8, 65536) * BBF_TEXT_PAYLOAD))
		len = pg_mbcliplen(text, len, Min(shared->nblocks / 8, 65536) * BBF_TEXT_PAYLOAD);
	need = Max(1, (len + BBF_TEXT_PAYLOAD - 1) / BBF_TEXT_PAYLOAD);

	LWLockAcquire(&shared->text_lock, LW_EXCLUSIVE);
	i = find_text(hash);
	if (i < 0)
	{
		/*
		 * Make room: the texts that were used least, as in the buffer cache.
		 * After a round in which all were pinned there is none to be had.
		 */
		for (futile = 0; (shared->nfree < need || shared->free_entry < 0) && futile < shared->nblocks; futile++)
		{
			BbfTextEntry *victim = &shared->entries[shared->clock_hand];

			if (victim->first_block >= 0 && pg_atomic_read_u32(&victim->pins) == 0)
			{
				if (pg_atomic_read_u32(&victim->usage) > 0)
					pg_atomic_fetch_sub_u32(&victim->usage, 1);
				else
					remove_text(shared->clock_hand);
				futile = -1;
			}
			shared->clock_hand = (shared->clock_hand + 1) % shared->nblocks;
		}

		if (shared->nfree >= need && shared->free_entry >= 0)
		{
			BbfTextEntry *entry;
			int		   *link;
			int			done = 0;
			int			n;

			i = shared->free_entry;
			entry = &shared->entries[i];
			shared->free_entry = entry->next;
			entry->hash[0] = hash[0];
			entry->hash[1] = hash[1];
			entry->len = len;
			entry->nblocks = need;
			link = &entry->first_block;
			for (n = 0; n < need; n++)
			{
				int			block = shared->free_block;
				int			part = Min(len - done, (int) BBF_TEXT_PAYLOAD);

				if (block >= 0)
					shared->free_block = shared->blocks[block].next;
				else
					block = shared->fresh_block++;
				memcpy(shared->blocks[block].data, text + done, part);
				done += part;
				*link = block;
				link = &shared->blocks[block].next;
			}
			*link = -1;
			shared->nfree -= need;
			pg_atomic_write_u32(&entry->pins, 0);
			pg_atomic_write_u32(&entry->usage, 0);
			entry->next = shared->buckets[hash[0] % shared->nblocks];
			shared->buckets[hash[0] % shared->nblocks] = i;
		}
	}
	if (i >= 0)
		pin_entry(&shared->entries[i]);
	LWLockRelease(&shared->text_lock);
	return i;
}

static void
unpin_text(int i)
{
	if (i >= 0)
		pg_atomic_fetch_sub_u32(&shared->entries[i].pins, 1);
}

/* A copy of the text, NULL if it is not there (any more). */
char *
bbf_read_text(const uint64 *hash)
{
	char	   *result = NULL;
	int			i;

	LWLockAcquire(&shared->text_lock, LW_SHARED);
	i = find_text(hash);
	if (i >= 0)
	{
		BbfTextEntry *entry = &shared->entries[i];
		int			block = entry->first_block;
		int			done = 0;

		result = palloc(entry->len + 1);
		while (done < entry->len)
		{
			int			part = Min(entry->len - done, (int) BBF_TEXT_PAYLOAD);

			memcpy(result + done, shared->blocks[block].data, part);
			done += part;
			block = shared->blocks[block].next;
		}
		result[done] = '\0';
	}
	LWLockRelease(&shared->text_lock);
	return result;
}

/* ----------
 * What a session writes
 * ----------
 */

static void
format_address(SockAddr *addr, char *host, int hostlen, char *port, int portlen)
{
	if ((addr->addr.ss_family != AF_INET && addr->addr.ss_family != AF_INET6) ||
		pg_getnameinfo_all(&addr->addr, addr->salen, host, hostlen, port, portlen, NI_NUMERICHOST | NI_NUMERICSERV) != 0)
	{
		host[0] = '\0';
		port[0] = '\0';
	}
}

static uint64
my_cpu_us(void)
{
	struct rusage usage;

	if (getrusage(RUSAGE_SELF, &usage) != 0)
		return bbf_exec_slot->cpu_us;
	return (uint64) (usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) * 1000000 +
		usage.ru_utime.tv_usec + usage.ru_stime.tv_usec;
}

/* the sums since the session began; the caller has begun to write */
static inline void
write_buffer_usage(void)
{
	bbf_exec_slot->logical_reads = pgBufferUsage.shared_blks_hit + pgBufferUsage.shared_blks_read +
		pgBufferUsage.local_blks_hit + pgBufferUsage.local_blks_read;
	bbf_exec_slot->reads = pgBufferUsage.shared_blks_read + pgBufferUsage.local_blks_read;
	bbf_exec_slot->writes = pgBufferUsage.shared_blks_dirtied + pgBufferUsage.local_blks_dirtied;
}

static void
detach_slot(int code, Datum arg)
{
	BbfExecFrame *frame;

	if (bbf_exec_slot == NULL)
		return;
	for (frame = top_frame; frame != NULL; frame = frame->prev)
		unpin_text(frame->text);
	top_frame = NULL;
	unpin_text(input_text);
	input_text = -1;
	PGSTAT_BEGIN_WRITE_ACTIVITY(bbf_exec_slot);
	bbf_exec_slot->pid = 0;
	PGSTAT_END_WRITE_ACTIVITY(bbf_exec_slot);
	bbf_exec_slot = NULL;
}

/* The protocol calls this before it runs what the client has sent. */
void
bbf_exec_request_begin(int event, const char *text, const char *command)
{
	TimestampTz now = GetCurrentTimestamp();
	BbfSqlId	id;
	int			cmd = CMD_PARSING;
	int			i;

	if (bbf_exec_get_shared() == NULL || MyProcNumber < 0 || MyProcNumber >= shared->nslots)
		return;
	if (bbf_exec_slot == NULL)
	{
		BbfExecSlot *slot = &shared->slots[MyProcNumber];

		char		host[NI_MAXHOST] = "";
		char		port[NI_MAXSERV] = "";

		if (MyProcPort)
			format_address(&MyProcPort->laddr, host, sizeof(host), port, sizeof(port));
		PGSTAT_BEGIN_WRITE_ACTIVITY(slot);
		memset((char *) slot + sizeof(int), 0, sizeof(BbfExecSlot) - sizeof(int));
		slot->pid = MyProcPid;
		strlcpy(slot->local_addr, host, sizeof(slot->local_addr));
		slot->local_port = atoi(port);
		PGSTAT_END_WRITE_ACTIVITY(slot);
		bbf_exec_slot = slot;
		on_shmem_exit(detach_slot, (Datum) 0);
	}

	top_frame = NULL;
	memset(&id, 0, sizeof(id));
	input_is_set = false;
	if (text)
	{
		unpin_text(input_text);
		input_text = -1;
		if (!text_is_secret(text))
		{
			int			len = strlen(text);

			hash_text(text, len, id.hash);
			id.dbid = get_cur_db_id();
			input_text = pin_text(id.hash, text, len);
		}
		input_is_set = true;
	}
	if (command)
	{
		for (i = 1; i < lengthof(bbf_command_names); i++)
			if (strcmp(command, bbf_command_names[i]) == 0)
				cmd = i;
	}

	PGSTAT_BEGIN_WRITE_ACTIVITY(bbf_exec_slot);
	bbf_exec_slot->running = true;
	bbf_exec_slot->event = event;
	bbf_exec_slot->cmd = cmd;
	bbf_exec_slot->nest_level = 0;
	bbf_exec_slot->request_start = now;
	bbf_exec_slot->stmt_start_time = now;
	bbf_exec_slot->cur = id;
	bbf_exec_slot->stmt_start = 0;
	bbf_exec_slot->stmt_end = -1;
	if (input_is_set)
		bbf_exec_slot->input = id;
	write_buffer_usage();
	bbf_exec_slot->start_cpu_us = bbf_exec_slot->cpu_us;
	bbf_exec_slot->start_logical_reads = bbf_exec_slot->logical_reads;
	bbf_exec_slot->start_reads = bbf_exec_slot->reads;
	bbf_exec_slot->start_writes = bbf_exec_slot->writes;
	PGSTAT_END_WRITE_ACTIVITY(bbf_exec_slot);
}

/* and this when it is done, whatever the outcome */
void
bbf_exec_request_end(void)
{
	uint64		cpu;
	TimestampTz now;

	if (bbf_exec_slot == NULL || !bbf_exec_slot->running)
		return;
	top_frame = NULL;
	if (input_text >= 0 && (shared->entries[input_text].len > MAX_IDLE_TEXT ||
							shared->entries[input_text].nblocks > MAX_IDLE_BLOCKS))
	{
		unpin_text(input_text);
		input_text = -1;
	}
	cpu = my_cpu_us();
	now = GetCurrentTimestamp();
	bbf_stats_flush(now);
	PGSTAT_BEGIN_WRITE_ACTIVITY(bbf_exec_slot);
	bbf_exec_slot->running = false;
	bbf_exec_slot->request_end = now;
	bbf_exec_slot->elapsed_us += Max(0, now - bbf_exec_slot->request_start);
	bbf_exec_slot->cpu_us = cpu;
	write_buffer_usage();
	PGSTAT_END_WRITE_ACTIVITY(bbf_exec_slot);
}

/* the frame that runs, or that runs again */
static void
write_frame(BbfExecFrame *frame, int nest_change)
{
	PGSTAT_BEGIN_WRITE_ACTIVITY(bbf_exec_slot);
	bbf_exec_slot->cur = frame->id;
	bbf_exec_slot->stmt_start = frame->stmt.start;
	bbf_exec_slot->stmt_end = frame->stmt.end;
	bbf_exec_slot->cmd = frame->stmt.cmd;
	bbf_exec_slot->nest_level += nest_change;
	write_buffer_usage();
	PGSTAT_END_WRITE_ACTIVITY(bbf_exec_slot);
}

/* A batch, procedure, trigger or function begins.  Must not fail. */
void
bbf_exec_push(BbfExecFrame *frame, PLtsql_execstate *estate)
{
	PLtsql_function *func = estate->func;

	memset(frame, 0, sizeof(BbfExecFrame));
	frame->prev = top_frame;
	frame->text = -1;
	frame->stmt.end = -1;
	frame->stmt.cmd = CMD_PARSING;

	if (func->fn_oid != InvalidOid)
	{
		frame->id.objid = func->fn_oid;
		frame->id.dbid = func->fn_dbid;
		if (estate->trigdata)
		{
			frame->id.objid = estate->trigdata->tg_trigger->tgoid;
			frame->id.is_trigger = true;
		}
	}
	else if (func->source_text && !func->source_secret)
	{
		frame->id.hash[0] = func->source_hash[0];
		frame->id.hash[1] = func->source_hash[1];
		frame->id.dbid = get_cur_db_id();
		frame->text = pin_text(func->source_hash, func->source_text, strlen(func->source_text));
	}
	top_frame = frame;
	bbf_stats_push(frame, func);

	/* an RPC: what it runs is what the client has sent */
	if (!input_is_set && (BbfSqlIdIsValid(&frame->id) || func->source_secret))
	{
		unpin_text(input_text);
		input_text = -1;
		if (frame->text >= 0)
		{
			pin_entry(&shared->entries[frame->text]);
			input_text = frame->text;
		}
		PGSTAT_BEGIN_WRITE_ACTIVITY(bbf_exec_slot);
		bbf_exec_slot->input = frame->id;
		PGSTAT_END_WRITE_ACTIVITY(bbf_exec_slot);
		input_is_set = true;
	}
	write_frame(frame, frame->prev ? 1 : 0);
}

void
bbf_exec_pop(BbfExecFrame *frame, bool error)
{
	/* a request that ended has cleared it */
	if (top_frame != frame)
		return;
	bbf_stats_pop(frame, error);
	top_frame = frame->prev;
	unpin_text(frame->text);
	if (top_frame)
		write_frame(top_frame, -1);
}

/* A statement begins. */
void
bbf_exec_set_stmt(BbfExecFrame *frame, BbfStmtInfo *stmt)
{
	TimestampTz now = GetCurrentTimestamp();

	bbf_stats_stmt(frame, stmt, now);
	frame->stmt = *stmt;
	PGSTAT_BEGIN_WRITE_ACTIVITY(bbf_exec_slot);
	bbf_exec_slot->stmt_start = stmt->start;
	bbf_exec_slot->stmt_end = stmt->end;
	bbf_exec_slot->cmd = stmt->cmd;
	bbf_exec_slot->stmt_start_time = now;
	write_buffer_usage();
	PGSTAT_END_WRITE_ACTIVITY(bbf_exec_slot);
}

/* ----------
 * The positions of the statements
 *
 * The translation from the ANTLR tree notes them (tsqlIface.cpp), and codegen
 * takes them for its list of statements right after that.
 * ----------
 */

typedef struct StmtPosition
{
	PLtsql_stmt *stmt;
	PLtsql_stmt *alias_of;
	BbfStmtInfo info;
} StmtPosition;

static StmtPosition *positions = NULL;
static int	npositions = 0;
static int	max_positions = 0;

static StmtPosition *
add_position(PLtsql_stmt *stmt)
{
	if (npositions == max_positions)
	{
		int			n = Max(64, max_positions * 2);

		if (positions)
			positions = repalloc_huge(positions, n * sizeof(StmtPosition));
		else
			positions = MemoryContextAlloc(TopMemoryContext, n * sizeof(StmtPosition));
		max_positions = n;
	}
	memset(&positions[npositions], 0, sizeof(StmtPosition));
	positions[npositions].stmt = stmt;
	return &positions[npositions++];
}

void
bbf_stmt_positions_reset(void)
{
	npositions = 0;
	if (max_positions > 4096)
	{
		pfree(positions);
		positions = NULL;
		max_positions = 0;
	}
}

/* names: the possible names of the command, the best one first, NULL at the end */
void
bbf_stmt_position_note(PLtsql_stmt *stmt, int start, int end, bool query, const char **names)
{
	StmtPosition *pos = add_position(stmt);
	int			i;

	pos->info.counted = query;

	pos->info.start = start;
	pos->info.end = end;
	pos->info.cmd = CMD_PARSING;
	for (; *names; names++)
		for (i = 1; i < lengthof(bbf_command_names); i++)
			if (strcmp(*names, bbf_command_names[i]) == 0)
			{
				pos->info.cmd = i;
				/* SELECT to MERGE, and the cursors */
				if ((i >= 2 && i <= 7) || strcmp(*names, "BULK INSERT") == 0 ||
					strcmp(*names, "OPEN CURSOR") == 0 || strcmp(*names, "FETCH CURSOR") == 0)
					pos->info.counted = true;
				return;
			}
}

/* codegen made stmt for the condition of an IF or WHILE */
void
bbf_stmt_positions_alias(PLtsql_stmt *stmt, PLtsql_stmt *original)
{
	add_position(stmt)->alias_of = original;
}

static int
compare_positions(const void *a, const void *b)
{
	uintptr_t	x = (uintptr_t) ((const StmtPosition *) a)->stmt;
	uintptr_t	y = (uintptr_t) ((const StmtPosition *) b)->stmt;

	return x < y ? -1 : (x > y ? 1 : 0);
}

static StmtPosition *
find_position(PLtsql_stmt *stmt)
{
	StmtPosition key;

	key.stmt = stmt;
	return bsearch(&key, positions, npositions, sizeof(StmtPosition), compare_positions);
}

/* in the current memory context */
BbfStmtInfo *
bbf_stmt_positions_get(PLtsql_stmt **stmts, int n, int shift)
{
	BbfStmtInfo *result = palloc0(Max(n, 1) * sizeof(BbfStmtInfo));
	int			i;

	if (npositions == 0)
		return result;
	qsort(positions, npositions, sizeof(StmtPosition), compare_positions);
	for (i = 0; i < n; i++)
	{
		StmtPosition *pos = find_position(stmts[i]);

		if (pos && pos->alias_of)
			pos = find_position(pos->alias_of);
		if (pos && pos->info.cmd)
		{
			result[i] = pos->info;
			result[i].start += shift;
			result[i].end += shift;
		}
	}
	return result;
}

/*
 * Positions in a text are given in bytes of UTF-16.  But SUBSTRING and LEN of
 * this server count a character outside of the basic plane as one, and the
 * usual SUBSTRING(text, offset / 2 + 1, ...) has to work: so each has two bytes.
 */
static int
utf16_bytes(const char *s, int len)
{
	return pg_mbstrlen_with_len(s, len) * 2;
}

/*
 * The text of a batch, as SQL Server shows it: the declaration of the parameters
 * stands before it in parentheses.
 */
void
bbf_exec_set_source(PLtsql_function *func, const char *source, InlineCodeBlockArgs *args)
{
	if (args && args->param_text && args->param_text[0])
	{
		func->source_text = psprintf("(%s)%s", args->param_text, source);
		func->source_shift = utf16_bytes(args->param_text, strlen(args->param_text)) + 4;
	}
	else
		func->source_text = pstrdup(source);
	func->source_secret = text_is_secret(func->source_text);
	if (!func->source_secret)
		hash_text(func->source_text, strlen(func->source_text), func->source_hash);
}

/* ----------
 * What the views read
 * ----------
 */

/* SQL Server's sql_handle: a batch has 2 and the hash, a module 3 and its ids */
#define HANDLE_LEN 44

Datum
bbf_make_handle(const BbfSqlId *id, bool *isnull)
{
	bytea	   *result;
	unsigned char *p;
	int			i;

	*isnull = !BbfSqlIdIsValid(id);
	if (*isnull)
		return (Datum) 0;
	result = palloc0(VARHDRSZ + HANDLE_LEN);
	SET_VARSIZE(result, VARHDRSZ + HANDLE_LEN);
	p = (unsigned char *) VARDATA(result);
	if (id->objid != InvalidOid)
	{
		p[0] = 3;
		p[2] = id->dbid & 0xFF;
		p[3] = (id->dbid >> 8) & 0xFF;
		for (i = 0; i < 4; i++)
			p[4 + i] = (id->objid >> (8 * i)) & 0xFF;
		p[8] = id->is_trigger ? 1 : 0;
	}
	else
	{
		p[0] = 2;
		for (i = 0; i < 16; i++)
			p[4 + i] = (id->hash[i / 8] >> (8 * (i % 8))) & 0xFF;
	}
	return PointerGetDatum(result);
}

/* Shorter handles are taken, too: sysprocesses.sql_handle has 20 bytes. */
bool
bbf_parse_handle(bytea *handle, BbfSqlId *id)
{
	const unsigned char *p = (const unsigned char *) VARDATA_ANY(handle);
	int			len = VARSIZE_ANY_EXHDR(handle);
	int			i;
	int			kind;

	memset(id, 0, sizeof(BbfSqlId));
	if (len < 20 || len > 64 || p[1] != 0)
		return false;
	/* a plan handle has the same content: see sys.babelfish_plan_handle */
	kind = p[0] == 5 ? 3 : p[0] == 6 ? 2 : p[0];
	if (kind != 2 && kind != 3)
		return false;
	id->dbid = p[2] | (p[3] << 8);
	if (kind == 3)
	{
		for (i = 0; i < 4; i++)
			id->objid |= (Oid) p[4 + i] << (8 * i);
		id->is_trigger = p[8] == 1;
	}
	else
	{
		for (i = 0; i < 16; i++)
			id->hash[i / 8] |= (uint64) p[4 + i] << (8 * (i % 8));
	}
	return true;
}

/* the byte at which an offset in UTF-16 is */
int
bbf_utf16_to_byte(const char *s, int offset)
{
	const char *p = s;

	for (; *p && offset > 0; offset -= 2)
		p += pg_mblen(p);
	return p - s;
}

/*
 * The body that is stored in pg_proc is the end of the CREATE statement, but
 * some things in it are rewritten, like =@@SPID to = @@SPID.  Go through both
 * from the end, and find in the statement the places that are at pos[] in the
 * body.  False if they do not fit together.
 */
#define RESYNC_MATCH	8
#define RESYNC_MAX		256

static bool
align_body(const char *body, const char *definition, int *pos, int npos)
{
	int			i = strlen(body);
	int			j = strlen(definition);
	int			budget = 200;
	int			n;
	int		   *result = palloc(npos * sizeof(int));

	for (n = 0; n < npos; n++)
		result[n] = -1;
	while (i > 0 && isspace((unsigned char) body[i - 1]))
		i--;
	while (j > 0 && isspace((unsigned char) definition[j - 1]))
		j--;
	for (;;)
	{
		for (n = 0; n < npos; n++)
			if (result[n] < 0 && pos[n] >= i)
				result[n] = Min(j + (pos[n] - i), (int) strlen(definition));
		if (i == 0)
			break;
		if (j == 0)
			return false;
		if (body[i - 1] == definition[j - 1])
		{
			i--;
			j--;
		}
		else if (isspace((unsigned char) body[i - 1]))
			i--;
		else if (isspace((unsigned char) definition[j - 1]))
			j--;
		else
		{
			/* something was rewritten: where do both go on alike? */
			int			sum;
			int			di = 0;
			bool		found = false;

			if (--budget < 0)
				return false;
			for (sum = 1; sum <= RESYNC_MAX && !found; sum++)
				for (di = 0; di <= sum; di++)
				{
					int			x = i - di;
					int			y = j - (sum - di);
					int			len = Min(RESYNC_MATCH, x);

					if (x >= 0 && y >= len && memcmp(body + x - len, definition + y - len, len) == 0)
					{
						found = true;
						break;
					}
				}
			if (!found)
				return false;
			sum--;				/* the loop has gone on */
			i -= di;
			j -= sum - di;
		}
	}
	memcpy(pos, result, npos * sizeof(int));
	pfree(result);
	return true;
}

/* the function that a trigger runs */
Oid
bbf_trigger_function(Oid trigger)
{
	Relation	rel = table_open(TriggerRelationId, AccessShareLock);
	ScanKeyData key;
	SysScanDesc scan;
	HeapTuple	tup;
	Oid			result;

	ScanKeyInit(&key, Anum_pg_trigger_oid, BTEqualStrategyNumber, F_OIDEQ, ObjectIdGetDatum(trigger));
	scan = systable_beginscan(rel, TriggerOidIndexId, true, NULL, 1, &key);
	tup = systable_getnext(scan);
	result = HeapTupleIsValid(tup) ? ((Form_pg_trigger) GETSTRUCT(tup))->tgfoid : InvalidOid;
	systable_endscan(scan);
	table_close(rel, AccessShareLock);
	return result;
}

/*
 * The text of a module, NULL if it is gone: the CREATE statement as the client
 * sent it.  start and end, of a statement in the body, become those in this
 * text (bytes of UTF-16).
 */
char *
bbf_module_text(Oid objid, bool is_trigger, int *pos, int npos)
{
	HeapTuple	proctup;
	HeapTuple	exttup;
	Datum		datum;
	bool		isnull;
	char	   *body;
	char	   *definition = NULL;

	if (is_trigger)
		objid = bbf_trigger_function(objid);

	proctup = SearchSysCache1(PROCOID, ObjectIdGetDatum(objid));
	if (!HeapTupleIsValid(proctup))
		return NULL;
	datum = SysCacheGetAttr(PROCOID, proctup, Anum_pg_proc_prosrc, &isnull);
	body = isnull ? pstrdup("") : TextDatumGetCString(datum);

	exttup = get_bbf_function_tuple_from_proctuple(proctup);
	if (HeapTupleIsValid(exttup))
	{
		datum = SysCacheGetAttr(PROCNAMENSPSIGNATURE, exttup, Anum_bbf_function_ext_definition, &isnull);
		if (!isnull)
			definition = TextDatumGetCString(datum);
		heap_freetuple(exttup);
	}
	ReleaseSysCache(proctup);

	if (definition)
	{
		int		   *bytes = palloc((npos + 1) * sizeof(int));
		int			i;

		for (i = 0; i < npos; i++)
			bytes[i] = pos[i] >= 0 ? bbf_utf16_to_byte(body, pos[i]) : 0;
		if (align_body(body, definition, bytes, npos))
		{
			for (i = 0; i < npos; i++)
				if (pos[i] >= 0)
					pos[i] = utf16_bytes(definition, bytes[i]);
			return definition;
		}
	}
	return body;
}

bool
bbf_is_sysadmin(void)
{
	return has_privs_of_role(GetSessionUserId(), get_role_oid("sysadmin", false));
}

/* A copy of the slot, false if it is not in use. */
static bool
read_slot(int i, BbfExecSlot *result)
{
	BbfExecSlot *slot = &shared->slots[i];

	for (;;)
	{
		int			before;
		int			after;

		pgstat_begin_read_activity(slot, before);
		memcpy(result, slot, sizeof(BbfExecSlot));
		pgstat_end_read_activity(slot, after);
		if (pgstat_read_activity_complete(before, after))
			break;
		CHECK_FOR_INTERRUPTS();
	}
	return result->pid > 0;
}

/* A transaction begins; its name is for sys.dm_tran_active_transactions. */
void
bbf_exec_set_tran_name(const char *name, bool internal)
{
	if (bbf_exec_slot == NULL ||
		(name == NULL && bbf_exec_slot->tran_name[0] == '\0' && bbf_exec_slot->tran_internal == internal))
		return;
	PGSTAT_BEGIN_WRITE_ACTIVITY(bbf_exec_slot);
	strlcpy(bbf_exec_slot->tran_name, name ? name : "", sizeof(bbf_exec_slot->tran_name));
	bbf_exec_slot->tran_internal = internal;
	PGSTAT_END_WRITE_ACTIVITY(bbf_exec_slot);
}

/* What a session runs, for the mode of a lock. */
bool
bbf_exec_slot_command(int slot, int pid, const char **command)
{
	BbfExecSlot copy;

	if (bbf_exec_get_shared() == NULL || slot < 0 || slot >= shared->nslots || !read_slot(slot, &copy) ||
		copy.pid != pid || !copy.running)
		return false;
	*command = bbf_command_names[copy.cmd];
	return true;
}

/* The CPU time of another process, 0 if the system does not tell. */
static uint64
process_cpu_us(int pid)
{
	char		path[64];
	char		line[1024];
	FILE	   *file;
	char	   *p;
	unsigned long utime;
	unsigned long stime;
	long		ticks = sysconf(_SC_CLK_TCK);
	size_t		n;

	snprintf(path, sizeof(path), "/proc/%d/stat", pid);
	file = fopen(path, "r");
	if (file == NULL)
		return 0;
	n = fread(line, 1, sizeof(line) - 1, file);
	fclose(file);
	line[n] = '\0';
	p = strrchr(line, ')');
	if (p == NULL || ticks <= 0 ||
		sscanf(p + 1, " %*c %*d %*d %*d %*d %*d %*u %*u %*u %*u %*u %lu %lu", &utime, &stime) != 2)
		return 0;
	return ((uint64) utime + stime) * 1000000 / ticks;
}

/* an id for the connection: the same one as long as it lives */
static Datum
make_connection_id(int pid, TimestampTz start)
{
	pg_uuid_t  *id = palloc(sizeof(pg_uuid_t));
	uint64		hash[2];

	hash[0] = hash_bytes_extended((unsigned char *) &start, sizeof(start), pid);
	hash[1] = hash_bytes_extended((unsigned char *) &start, sizeof(start), hash[0]);
	memcpy(id->data, hash, UUID_LEN);
	return UUIDPGetDatum(id);
}

/* of the T-SQL sessions that the caller may see */
#define EXEC_STATUS_COLS 52

PG_FUNCTION_INFO_V1(bbf_exec_status);
Datum
bbf_exec_status(PG_FUNCTION_ARGS)
{
	ReturnSetInfo *rsinfo = (ReturnSetInfo *) fcinfo->resultinfo;
	bool		all = bbf_is_sysadmin();
	TimestampTz now = GetCurrentTimestamp();
	List	   *locks = NIL;
	bool		locks_read = false;
	int			i;

	InitMaterializedSRF(fcinfo, 0);
	if (bbf_exec_get_shared() == NULL)
		return (Datum) 0;

	/* as of now, and not as of the begin of the transaction */
	pgstat_clear_backend_activity_snapshot();

	for (i = 0; i < shared->nslots; i++)
	{
		BbfExecSlot slot;
		PgBackendStatus *beentry;
		PGPROC	   *proc;
		Datum		values[EXEC_STATUS_COLS];
		bool		nulls[EXEC_STATUS_COLS];
		const char *wait_type = NULL;
		const char *wait_event = NULL;
		uint64		cpu;
		int64		elapsed = 0;
		int64		wait_ms = 0;
		int64		xact = 0;
		TransactionId xmin;
		BbfLock    *wait_lock = NULL;
		int			blocker = 0;
		char		host[NI_MAXHOST];
		char		port[NI_MAXSERV];
		char	   *login;
		int			n = 0;

		/* the slot of an idle session that has not run anything yet is empty */
		if (shared->slots[i].pid == 0 || (!all && i != MyProcNumber))
			continue;
		if (!read_slot(i, &slot))
			continue;
		beentry = pgstat_get_beentry_by_proc_number(i);
		if (beentry == NULL || beentry->st_procpid != slot.pid)
			continue;

		cpu = slot.cpu_us;
		proc = GetPGProcByNumber(i);
		xact = (volatile LocalTransactionId) proc->vxid.lxid;
		if (xact != 0)
			xact |= (int64) (i + 1) << 32;
		if (slot.running)
		{
			uint32		wait_info;

			elapsed = Max(0, now - slot.request_start);
			wait_info = *(volatile uint32 *) &proc->wait_event_info;
			if (proc->pid != slot.pid)
				continue;
			wait_type = pgstat_get_wait_event_type(wait_info);
			wait_event = pgstat_get_wait_event(wait_info);
			cpu = Max(cpu, slot.pid == MyProcPid ? my_cpu_us() : process_cpu_us(slot.pid));

			if (wait_type && (wait_info & 0xFF000000) == PG_WAIT_LOCK)
			{
				ArrayType  *pids = DatumGetArrayTypeP(DirectFunctionCall1(pg_blocking_pids, Int32GetDatum(slot.pid)));

				ListCell   *lc;

				if (!locks_read)
				{
					locks = bbf_collect_locks(all ? 0 : MyProcPid, true);
					locks_read = true;
				}
				foreach(lc, locks)
					if (((BbfLock *) lfirst(lc))->pid == slot.pid)
						wait_lock = (BbfLock *) lfirst(lc);
				if (wait_lock)
					wait_ms = Max(0, wait_lock->wait_ms);

				/* a prepared transaction has no process: SQL Server's -2 */
				if (ArrayGetNItems(ARR_NDIM(pids), ARR_DIMS(pids)) > 0)
					blocker = ((int32 *) ARR_DATA_PTR(pids))[0];
				if (blocker == 0 && ArrayGetNItems(ARR_NDIM(pids), ARR_DIMS(pids)) > 0)
					blocker = -2;
			}
			else if (wait_info == WAIT_EVENT_PG_SLEEP)
				wait_ms = Max(0, (now - slot.stmt_start_time) / 1000);
			if (slot.cur.objid != InvalidOid)
			{
				int			pos[2] = {slot.stmt_start, slot.stmt_end};
				char	   *text = bbf_module_text(slot.cur.objid, slot.cur.is_trigger, pos, 2);

				slot.stmt_start = pos[0];
				slot.stmt_end = pos[1];

				if (text)
					pfree(text);
			}
		}
		login = GetUserNameFromId(beentry->st_userid, true);

		memset(nulls, 0, sizeof(nulls));
		values[n++] = Int32GetDatum(slot.pid);
		values[n++] = BoolGetDatum(slot.running);
		values[n++] = Int32GetDatum(slot.event);
		values[n++] = CStringGetTextDatum(bbf_command_names[slot.cmd]);
		values[n++] = Int32GetDatum(slot.nest_level);
		values[n++] = TimestampTzGetDatum(slot.request_start);
		nulls[n] = slot.request_end == 0;
		values[n++] = TimestampTzGetDatum(slot.request_end);
		values[n++] = Int64GetDatum(elapsed / 1000);
		values[n++] = Int64GetDatum(wait_ms);
		values[n] = bbf_make_handle(&slot.cur, &nulls[n]);
		n++;
		values[n++] = Int32GetDatum(slot.stmt_start);
		values[n++] = Int32GetDatum(slot.stmt_end);
		values[n] = bbf_make_handle(&slot.input, &nulls[n]);
		n++;
		values[n++] = Int64GetDatum(cpu / 1000);
		values[n++] = Int64GetDatum(slot.reads);
		values[n++] = Int64GetDatum(slot.writes);
		values[n++] = Int64GetDatum(slot.logical_reads);
		values[n++] = Int64GetDatum((cpu - Min(cpu, slot.start_cpu_us)) / 1000);
		values[n++] = Int64GetDatum(slot.reads - slot.start_reads);
		values[n++] = Int64GetDatum(slot.writes - slot.start_writes);
		values[n++] = Int64GetDatum(slot.logical_reads - slot.start_logical_reads);
		nulls[n] = wait_type == NULL;
		values[n++] = wait_type ? CStringGetTextDatum(wait_type) : (Datum) 0;
		nulls[n] = wait_event == NULL;
		values[n++] = wait_event ? CStringGetTextDatum(wait_event) : (Datum) 0;
		values[n++] = Int32GetDatum(blocker);
		nulls[n] = beentry->st_xact_start_timestamp == 0;
		values[n++] = TimestampTzGetDatum(beentry->st_xact_start_timestamp);
		values[n++] = Int32GetDatum(slot.cur.dbid);
		values[n++] = TimestampTzGetDatum(beentry->st_proc_start_timestamp);
		nulls[n] = login == NULL;
		values[n++] = login ? CStringGetTextDatum(login) : (Datum) 0;
		values[n++] = Int64GetDatum(shared->net[i].reads);
		values[n++] = Int64GetDatum(shared->net[i].writes);
		nulls[n] = shared->net[i].last_read == 0;
		values[n++] = TimestampTzGetDatum(shared->net[i].last_read);
		nulls[n] = shared->net[i].last_write == 0;
		values[n++] = TimestampTzGetDatum(shared->net[i].last_write);
		format_address(&beentry->st_clientaddr, host, sizeof(host), port, sizeof(port));
		nulls[n] = host[0] == '\0';
		values[n++] = CStringGetTextDatum(host);
		nulls[n] = port[0] == '\0';
		values[n++] = Int32GetDatum(atoi(port));
		values[n++] = Int32GetDatum(i);
		values[n++] = TimestampTzGetDatum(slot.stmt_start_time);
		values[n++] = ObjectIdGetDatum(slot.cur.objid);
		values[n++] = BoolGetDatum(slot.pid == MyProcPid);
		values[n++] = Int64GetDatum((slot.elapsed_us + elapsed) / 1000);
		nulls[n] = slot.local_addr[0] == '\0';
		values[n++] = CStringGetTextDatum(slot.local_addr);
		nulls[n] = slot.local_port == 0;
		values[n++] = Int32GetDatum(slot.local_port);
		values[n++] = Int64GetDatum(xact);
		values[n++] = make_connection_id(slot.pid, beentry->st_proc_start_timestamp);
		nulls[n] = nulls[n + 1] = nulls[n + 2] = nulls[n + 3] = nulls[n + 4] = wait_lock == NULL;
		if (wait_lock)
		{
			values[n] = CStringGetTextDatum(wait_lock->type);
			nulls[n + 1] = wait_lock->dbid == 0;
			values[n + 1] = Int32GetDatum(wait_lock->dbid);
			values[n + 2] = Int64GetDatum(wait_lock->entity);
			values[n + 3] = CStringGetTextDatum(wait_lock->description);
			values[n + 4] = CStringGetTextDatum(wait_lock->mode);
		}
		n += 5;
		values[n++] = BoolGetDatum(TransactionIdIsValid(*(volatile TransactionId *) &proc->xid));
		xmin = *(volatile TransactionId *) &proc->xmin;
		nulls[n] = !TransactionIdIsValid(xmin);
		values[n++] = Int64GetDatum((int64) xmin);
		nulls[n] = slot.tran_name[0] == '\0';
		values[n++] = CStringGetTextDatum(slot.tran_name);
		values[n++] = BoolGetDatum(slot.tran_internal);
		Assert(n == EXEC_STATUS_COLS);
		tuplestore_putvalues(rsinfo->setResult, rsinfo->setDesc, values, nulls);
	}
	return (Datum) 0;
}

/* may the caller read the text of this handle? */
bool
bbf_may_read_text(const BbfSqlId *id)
{
	BbfExecSlot slot;

	if (bbf_is_sysadmin())
		return true;
	/* what its own session runs, or ran last */
	return MyProcNumber >= 0 && MyProcNumber < shared->nslots && read_slot(MyProcNumber, &slot) &&
		slot.pid == MyProcPid &&
		((slot.cur.objid == id->objid && slot.cur.is_trigger == id->is_trigger &&
		  slot.cur.hash[0] == id->hash[0] && slot.cur.hash[1] == id->hash[1]) ||
		 (slot.input.objid == id->objid && slot.input.is_trigger == id->is_trigger &&
		  slot.input.hash[0] == id->hash[0] && slot.input.hash[1] == id->hash[1]));
}

/* sys.dm_exec_sql_text: dbid, objectid, text, or no row */
PG_FUNCTION_INFO_V1(bbf_sql_text);
Datum
bbf_sql_text(PG_FUNCTION_ARGS)
{
	ReturnSetInfo *rsinfo = (ReturnSetInfo *) fcinfo->resultinfo;
	BbfSqlId	id;
	Datum		values[3];
	bool		nulls[3] = {false, false, false};
	char	   *text;

	InitMaterializedSRF(fcinfo, 0);
	if (PG_ARGISNULL(0))
		return (Datum) 0;
	if (!bbf_parse_handle(PG_GETARG_BYTEA_PP(0), &id))
		ereport(ERROR,
				(errcode(ERRCODE_INVALID_PARAMETER_VALUE),
				 errmsg("The handle that was passed to %s was invalid.", "dm_exec_sql_text")));
	if (bbf_exec_get_shared() == NULL || !bbf_may_read_text(&id))
		return (Datum) 0;

	if (id.objid != InvalidOid)
		text = bbf_module_text(id.objid, id.is_trigger, NULL, 0);
	else
		text = bbf_read_text(id.hash);
	if (text == NULL)
		return (Datum) 0;
	nulls[0] = nulls[1] = id.objid == InvalidOid;
	values[0] = Int32GetDatum(id.dbid);
	values[1] = Int32GetDatum((int32) id.objid);
	values[2] = CStringGetTextDatum(text);
	tuplestore_putvalues(rsinfo->setResult, rsinfo->setDesc, values, nulls);
	return (Datum) 0;
}

/*
 * DBCC OPENTRAN: the database that it is about.  Takes the name or the number,
 * 0 and '' being the current one.
 */
PG_FUNCTION_INFO_V1(bbf_dbcc_opentran_db);
Datum
bbf_dbcc_opentran_db(PG_FUNCTION_ARGS)
{
	char	   *name = text_to_cstring(PG_GETARG_TEXT_PP(0));
	char	   *end;
	long		id = strtol(name, &end, 10);

	if (*end == '\0')
	{
		char	   *by_id;

		if (id == 0)
			id = get_cur_db_id();
		by_id = id > 0 && id <= PG_INT16_MAX ? get_db_name((int16) id) : NULL;
		if (by_id)
			name = by_id;
		else
			id = 0;
	}
	else
		id = get_db_id(name);
	if (!DbidIsValid((int16) id))
		ereport(ERROR,
				(errcode(ERRCODE_UNDEFINED_DATABASE),
				 errmsg("Could not find database '%s'. The database either does not exist, or was dropped before a statement tried to use it. Verify if the database exists by querying the sys.databases catalog view.", name)));
	if (!bbf_is_sysadmin())
		ereport(ERROR,
				(errcode(ERRCODE_INSUFFICIENT_PRIVILEGE),
				 errmsg("User '%s' does not have permission to run DBCC %s for database '%s'.",
						GetUserNameFromId(GetSessionUserId(), false), "opentran", name)));
	PG_RETURN_INT32((int32) id);
}
