/*-------------------------------------------------------------------------
 *
 * server_info.c
 *	  The state of the server, for the system views that monitoring products ask:
 *	  machine, memory, CPU, performance counters, waits, buffers.  See also
 *	  server_stats.c, which has the files and the rules for all functions here.
 *
 * What PostgreSQL does not know is read from /proc and from the cgroup.  If one
 * of them is not there, the value is NULL, and there is no error.
 *
 *-------------------------------------------------------------------------
 */
#include "postgres.h"

#include <ctype.h>
#include <dirent.h>
#include <fcntl.h>
#include <math.h>
#include <sched.h>
#include <sys/stat.h>
#include <unistd.h>

#include "access/genam.h"
#include "access/htup_details.h"
#include "access/table.h"
#include "catalog/pg_class.h"
#include "catalog/pg_tablespace_d.h"
#include "common/file_utils.h"
#include "fmgr.h"
#include "funcapi.h"
#include "miscadmin.h"
#include "pgstat.h"
#include "postmaster/postmaster.h"
#include "storage/buf_internals.h"
#include "storage/fd.h"
#include "storage/pg_shmem.h"
#include "storage/proc.h"
#include "utils/backend_status.h"
#include "utils/builtins.h"
#include "utils/hsearch.h"
#include "utils/timestamp.h"

#include "pltsql.h"
#include "server_stats.h"

PG_FUNCTION_INFO_V1(babelfish_os_info);
PG_FUNCTION_INFO_V1(babelfish_performance_counters);
PG_FUNCTION_INFO_V1(babelfish_database_counters);
PG_FUNCTION_INFO_V1(babelfish_wait_counters);
PG_FUNCTION_INFO_V1(babelfish_waitfor_sleep);
PG_FUNCTION_INFO_V1(babelfish_buffers);
PG_FUNCTION_INFO_V1(babelfish_session_space);

#define CGROUP "/sys/fs/cgroup"

/* A number that the kernel does not tell */
#define UNKNOWN (-1)

/* ---------------------------------------------------------------------
 * /proc and the cgroup
 * ---------------------------------------------------------------------
 */

/* The contents of a small file of the kernel; NULL if it cannot be read */
static char *
read_kernel_file(const char *path, char *buf, size_t size)
{
	int			fd = OpenTransientFile(path, O_RDONLY | PG_BINARY);
	size_t		len = 0;
	ssize_t		n;

	if (fd < 0)
		return NULL;
	while (len < size - 1 && (n = read(fd, buf + len, size - 1 - len)) > 0)
		len += n;
	CloseTransientFile(fd);
	buf[len] = '\0';
	return len > 0 ? buf : NULL;
}

/* The number after a word at the beginning of a line */
static int64
number_after(const char *text, const char *word)
{
	size_t		len = strlen(word);

	for (const char *line = text; line != NULL && *line; line = strchr(line, '\n'), line += (line != NULL))
	{
		if (strncmp(line, word, len) == 0 && (line[len] == ':' || line[len] == ' '))
			return strtoll(line + len + 1, NULL, 10);
	}
	return UNKNOWN;
}

/* A file with one number; "max" is no limit */
static int64
read_number(const char *dir, const char *file)
{
	char		path[MAXPGPATH * 2];
	char		buf[256];

	snprintf(path, sizeof(path), "%s/%s", dir, file);
	if (read_kernel_file(path, buf, sizeof(buf)) == NULL || !isdigit((unsigned char) buf[0]))
		return UNKNOWN;
	return strtoll(buf, NULL, 10);
}

static int64
smaller_limit(int64 a, int64 b)
{
	if (a < 0)
		return b;
	if (b < 0)
		return a;
	return Min(a, b);
}

/*
 * The cgroup of this process for a controller, as a path below the directory that
 * the controller is mounted at.  In a container with a cgroup namespace it is "/".
 * Without one it is the path on the host, which does not exist in the container;
 * the limits are at the top there, and the caller looks at each level.
 */
static bool
own_cgroup(const char *controller, char *path, size_t size)
{
	char		buf[8192];
	char	   *line;
	char	   *save = NULL;

	if (read_kernel_file("/proc/self/cgroup", buf, sizeof(buf)) == NULL)
		return false;
	for (line = strtok_r(buf, "\n", &save); line != NULL; line = strtok_r(NULL, "\n", &save))
	{
		/* number:controller,controller:path, and 0::path for version 2 */
		char	   *names = strchr(line, ':');
		char	   *where = names ? strchr(names + 1, ':') : NULL;

		if (where == NULL)
			continue;
		*where++ = '\0';
		names++;
		if (controller == NULL)
		{
			if (*names != '\0')
				continue;
		}
		else
		{
			bool		found = false;
			char	   *save2 = NULL;

			for (char *name = strtok_r(names, ",", &save2); name != NULL; name = strtok_r(NULL, ",", &save2))
				found |= (strcmp(name, controller) == 0);
			if (!found)
				continue;
		}
		/* something outside of the cgroup namespace: only the top is known */
		strlcpy(path, strstr(where, "..") ? "/" : where, size);
		return true;
	}
	return false;
}

typedef struct CgroupLimits
{
	double		cpus;			/* < 0: no limit */
	int64		memory;			/* bytes, < 0: no limit */
	int64		memory_free;	/* bytes that are left below the limit */
} CgroupLimits;

/* One level: the smallest limit of all levels counts */
static void
cgroup_level(const char *dir, bool v2, bool cpu, CgroupLimits *limits)
{
	char		path[MAXPGPATH * 2];
	char		buf[8192];

	if (cpu)
	{
		int64		quota = UNKNOWN;
		int64		period = UNKNOWN;

		if (v2)
		{
			snprintf(path, sizeof(path), "%s/cpu.max", dir);
			if (read_kernel_file(path, buf, sizeof(buf)) != NULL && isdigit((unsigned char) buf[0]))
			{
				char	   *rest;

				quota = strtoll(buf, &rest, 10);
				period = strtoll(rest, NULL, 10);
			}
		}
		else
		{
			quota = read_number(dir, "cpu.cfs_quota_us");
			period = read_number(dir, "cpu.cfs_period_us");
		}
		if (quota > 0 && period > 0)
		{
			double		cpus = (double) quota / (double) period;

			if (limits->cpus < 0 || cpus < limits->cpus)
				limits->cpus = cpus;
		}
	}
	else
	{
		int64		limit = read_number(dir, v2 ? "memory.max" : "memory.limit_in_bytes");
		int64		used = read_number(dir, v2 ? "memory.current" : "memory.usage_in_bytes");

		/* version 1 has a very large number for no limit */
		if (limit <= 0 || limit > INT64CONST(1) << 60)
			return;
		limits->memory = smaller_limit(limits->memory, limit);
		if (used >= 0)
		{
			/* the cache of files counts as used, but is given back at once if somebody needs it */
			snprintf(path, sizeof(path), "%s/memory.stat", dir);
			if (read_kernel_file(path, buf, sizeof(buf)) != NULL)
			{
				int64		active = number_after(buf, v2 ? "active_file" : "total_active_file");
				int64		inactive = number_after(buf, v2 ? "inactive_file" : "total_inactive_file");

				used -= Max(active, 0) + Max(inactive, 0);
			}
			limits->memory_free = smaller_limit(limits->memory_free, Max(limit - used, 0));
		}
	}
}

static void
cgroup_controller(const char *mount, const char *controller, bool cpu, CgroupLimits *limits)
{
	char		path[MAXPGPATH];
	char		dir[MAXPGPATH * 2];

	if (!own_cgroup(controller, path, sizeof(path)))
		strcpy(path, "/");
	for (;;)
	{
		char	   *slash = strrchr(path, '/');

		snprintf(dir, sizeof(dir), "%s%s", mount, strcmp(path, "/") == 0 ? "" : path);
		cgroup_level(dir, controller == NULL, cpu, limits);
		if (slash == NULL || strcmp(path, "/") == 0)
			break;
		slash[slash == path ? 1 : 0] = '\0';
	}
}

static CgroupLimits
cgroup_limits(void)
{
	CgroupLimits limits = {-1, UNKNOWN, UNKNOWN};

	if (access(CGROUP "/cgroup.controllers", F_OK) == 0)
	{
		cgroup_controller(CGROUP, NULL, true, &limits);
		cgroup_controller(CGROUP, NULL, false, &limits);
	}
	else
	{
		cgroup_controller(CGROUP "/cpu", "cpu", true, &limits);
		cgroup_controller(CGROUP "/memory", "memory", false, &limits);
	}
	return limits;
}

static bool
in_container(void)
{
	return access("/.dockerenv", F_OK) == 0 ||
		access("/run/.containerenv", F_OK) == 0 ||
		getenv("KUBERNETES_SERVICE_HOST") != NULL;
}

/* ---------------------------------------------------------------------
 * The processes of the server
 * ---------------------------------------------------------------------
 */

typedef struct Processes
{
	int64		user_ms;
	int64		system_ms;
	int64		major_faults;
	int64		private_kb;
	int			running;		/* on a CPU, or waiting for one */
} Processes;

static bool
add_process(int pid, bool is_postmaster, Processes *sum)
{
	char		path[64];
	char		buf[1024];
	char	   *p;
	char		state;
	unsigned long long majflt,
				cmajflt,
				utime,
				stime;
	long long	cutime,
				cstime;
	long long	resident,
				shared;
	static long ticks = 0;

	if (ticks <= 0)
		ticks = Max(sysconf(_SC_CLK_TCK), 1);

	snprintf(path, sizeof(path), "/proc/%d/stat", pid);
	if (read_kernel_file(path, buf, sizeof(buf)) == NULL)
		return false;
	/* the name of the program is in parentheses and can have any character */
	p = strrchr(buf, ')');
	if (p == NULL ||
		sscanf(p + 1, " %c %*d %*d %*d %*d %*d %*u %*u %*u %llu %llu %llu %llu %lld %lld",
			   &state, &majflt, &cmajflt, &utime, &stime, &cutime, &cstime) != 7)
		return false;
	sum->user_ms += (int64) (utime * 1000 / ticks);
	sum->system_ms += (int64) (stime * 1000 / ticks);
	sum->major_faults += (int64) majflt;
	if (is_postmaster)
	{
		/* those that have ended */
		sum->user_ms += (int64) (cutime * 1000 / ticks);
		sum->system_ms += (int64) (cstime * 1000 / ticks);
		sum->major_faults += (int64) cmajflt;
	}
	if (state == 'R')
		sum->running++;

	snprintf(path, sizeof(path), "/proc/%d/statm", pid);
	if (read_kernel_file(path, buf, sizeof(buf)) != NULL &&
		sscanf(buf, "%*d %lld %lld", &resident, &shared) == 2)
		sum->private_kb += (int64) (Max(resident - shared, 0) * (sysconf(_SC_PAGESIZE) / 1024));
	return true;
}

/* All processes of the server; false if there is no /proc */
static bool
all_processes(Processes *sum)
{
	memset(sum, 0, sizeof(Processes));
	if (!add_process(PostmasterPid, true, sum))
		return false;
	for (uint32 i = 0; i < ProcGlobal->allProcCount; i++)
	{
		int			pid = ((volatile PGPROC *) &ProcGlobal->allProcs[i])->pid;

		/* one that has just ended is counted by the postmaster */
		if (pid != 0)
			(void) add_process(pid, false, sum);
	}
	return true;
}

/* ---------------------------------------------------------------------
 * Memory
 * ---------------------------------------------------------------------
 */

/* The buffers that are in use.  Those that were never used take no memory yet. */
static int64
buffers_in_use(BbfCountersApi *api)
{
	if (api == NULL)
		return NBuffers;
	return Min((int64) api->server_total(BBF_ST_BUFFER_ALLOCS, MyDatabaseId), NBuffers);
}

static int64
shared_memory_kb(void)
{
	const char *size = GetConfigOption("shared_memory_size", true, false);

	/* in MB */
	return size ? strtoll(size, NULL, 10) * 1024 : (int64) NBuffers * (BLCKSZ / 1024);
}

/*
 * What the server has taken (Total Server Memory), and what it will take if it has
 * enough to do (Target Server Memory): the shared memory has a fixed size, but the
 * buffers only take memory when they are used.  Together with what each process
 * has for itself.  max_server_mb is the option of sp_configure, which nobody
 * enforces here, so the target is never below what is taken.
 */
static void
server_memory(BbfCountersApi *api, const Processes *processes, int32 max_server_mb, int64 *total, int64 *target)
{
	int64		shared = shared_memory_kb();

	*target = shared + processes->private_kb;
	*total = *target - (NBuffers - buffers_in_use(api)) * (BLCKSZ / 1024);
	if (max_server_mb > 0)
		*target = Max(Min(*target, (int64) max_server_mb * 1024), *total);
}

/* Is a session at work, that is, does it execute something? */
static void
count_sessions(int *sessions, int *active)
{
	int			n = pgstat_fetch_stat_numbackends();

	*sessions = *active = 0;
	for (int i = 1; i <= n; i++)
	{
		PgBackendStatus *entry = &pgstat_get_local_beentry_by_index(i)->backendStatus;

		if (entry->st_backendType != B_BACKEND)
			continue;
		(*sessions)++;
		if (entry->st_state == STATE_RUNNING || entry->st_state == STATE_FASTPATH)
			(*active)++;
	}
}

static int
read_topology(int cpu, const char *file)
{
	char		dir[MAXPGPATH];

	snprintf(dir, sizeof(dir), "/sys/devices/system/cpu/cpu%d/topology", cpu);
	return (int) read_number(dir, file);
}

/* The CPUs that the server may use, and how many sockets and cores they are */
static void
cpu_topology(const CgroupLimits *limits, int *cpus, int *sockets, int *cores)
{
	int			usable = 0;
	Bitmapset  *socket_set = NULL;
	Bitmapset  *core_set = NULL;

#ifdef __linux__
	cpu_set_t	set;

	CPU_ZERO(&set);
	if (sched_getaffinity(0, sizeof(set), &set) == 0)
	{
		for (int i = 0; i < CPU_SETSIZE; i++)
		{
			int			socket;
			int			core;

			if (!CPU_ISSET(i, &set))
				continue;
			usable++;
			socket = read_topology(i, "physical_package_id");
			core = read_topology(i, "core_id");
			if (socket >= 0 && socket < 1024 && core >= 0 && core < 65536)
			{
				socket_set = bms_add_member(socket_set, socket);
				core_set = bms_add_member(core_set, socket * 65536 + core);
			}
		}
	}
#endif
	if (usable == 0)
		usable = (int) Max(sysconf(_SC_NPROCESSORS_ONLN), 1);
	*cpus = usable;
	*sockets = Max(bms_num_members(socket_set), 1);
	*cores = bms_num_members(core_set) > 0 ? bms_num_members(core_set) / *sockets : usable;
	if (limits->cpus > 0 && limits->cpus < usable)
	{
		/* 1.5 CPUs need two schedulers */
		*cpus = Max((int) ceil(limits->cpus - 0.01), 1);
		*sockets = 1;
		*cores = Min(*cores, *cpus);
	}
	*cores = Max(*cores, 1);
	bms_free(socket_set);
	bms_free(core_set);
}

/*
 * babelfish_os_info(max_server_memory): one row.  All columns are NULL for a login
 * that may not see the state of the server, and the caller decides what to do.
 */
Datum
babelfish_os_info(PG_FUNCTION_ARGS)
{
	enum
	{
		OS_CPUS,
		OS_SOCKETS,
		OS_CORES,
		OS_TOTAL_KB,
		OS_AVAILABLE_KB,
		OS_SWAP_KB,
		OS_SWAP_FREE_KB,
		OS_CACHE_KB,
		OS_COMMITTED_KB,
		OS_TARGET_KB,
		OS_BUFFERS_KB,
		OS_USER_MS,
		OS_SYSTEM_MS,
		OS_FAULTS,
		OS_RUNNING,
		OS_SESSIONS,
		OS_ACTIVE,
		OS_CONTAINER,
		OS_UPTIME_MS,
		OS_PID,
		OS_COUNT
	};
	int64		v[OS_COUNT];
	Datum		values[OS_COUNT];
	bool		nulls[OS_COUNT];
	TupleDesc	tupdesc;

	if (get_call_result_type(fcinfo, NULL, &tupdesc) != TYPEFUNC_COMPOSITE)
		elog(ERROR, "return type must be a row type");
	for (int i = 0; i < OS_COUNT; i++)
		v[i] = UNKNOWN;

	if (bbf_has_server_state())
	{
		BbfCountersApi *api = bbf_counters();
		CgroupLimits limits = cgroup_limits();
		Processes	processes;
		char		buf[8192];
		int			cpus,
					sockets,
					cores,
					sessions,
					active;

		cpu_topology(&limits, &cpus, &sockets, &cores);
		v[OS_CPUS] = cpus;
		v[OS_SOCKETS] = sockets;
		v[OS_CORES] = cores;

		if (read_kernel_file("/proc/meminfo", buf, sizeof(buf)) != NULL)
		{
			v[OS_TOTAL_KB] = number_after(buf, "MemTotal");
			v[OS_AVAILABLE_KB] = number_after(buf, "MemAvailable");
			v[OS_SWAP_KB] = number_after(buf, "SwapTotal");
			v[OS_SWAP_FREE_KB] = number_after(buf, "SwapFree");
			v[OS_CACHE_KB] = number_after(buf, "Cached");
		}
		if (limits.memory > 0 && (v[OS_TOTAL_KB] < 0 || limits.memory / 1024 < v[OS_TOTAL_KB]))
		{
			/* the swap and the cache are those of the host, and not of the container */
			v[OS_TOTAL_KB] = limits.memory / 1024;
			v[OS_SWAP_KB] = v[OS_SWAP_FREE_KB] = 0;
			v[OS_CACHE_KB] = UNKNOWN;
		}
		if (limits.memory_free >= 0)
			v[OS_AVAILABLE_KB] = smaller_limit(v[OS_AVAILABLE_KB], limits.memory_free / 1024);

		if (all_processes(&processes))
		{
			server_memory(api, &processes, PG_ARGISNULL(0) ? 0 : PG_GETARG_INT32(0),
						  &v[OS_COMMITTED_KB], &v[OS_TARGET_KB]);
			/* a process that has just ended can be missing until the postmaster knows */
			v[OS_USER_MS] = processes.user_ms;
			v[OS_SYSTEM_MS] = processes.system_ms;
			v[OS_FAULTS] = processes.major_faults;
			if (api != NULL)
			{
				v[OS_USER_MS] = api->never_back(BBF_ST_CPU_USER_MS, processes.user_ms, BBF_BACK_LATE);
				v[OS_SYSTEM_MS] = api->never_back(BBF_ST_CPU_SYSTEM_MS, processes.system_ms, BBF_BACK_LATE);
				v[OS_FAULTS] = api->never_back(BBF_ST_PAGE_FAULTS, processes.major_faults, BBF_BACK_LATE);
			}
			v[OS_RUNNING] = processes.running;
		}
		v[OS_BUFFERS_KB] = buffers_in_use(api) * (BLCKSZ / 1024);
		count_sessions(&sessions, &active);
		v[OS_SESSIONS] = sessions;
		v[OS_ACTIVE] = active;
		v[OS_CONTAINER] = in_container() ? 1 : 0;
		if (read_kernel_file("/proc/uptime", buf, sizeof(buf)) != NULL)
			v[OS_UPTIME_MS] = (int64) (strtod(buf, NULL) * 1000.0);
		v[OS_PID] = PostmasterPid;
	}

	for (int i = 0; i < OS_COUNT; i++)
	{
		values[i] = Int64GetDatum(v[i]);
		nulls[i] = v[i] < 0;
	}
	PG_RETURN_DATUM(HeapTupleGetDatum(heap_form_tuple(BlessTupleDesc(tupdesc), values, nulls)));
}

/* ---------------------------------------------------------------------
 * Performance counters
 * ---------------------------------------------------------------------
 */

/* cntr_type: tools compute from it */
#define VALUE_NOW		65792		/* the value is the answer */
#define PER_SECOND		272696576	/* a sum since the start, in spite of the name */
#define RATIO			537003264	/* divided by the base */
#define AVERAGE			1073874176	/* difference by the difference of the base */
#define BASE			1073939712

static void
put_counter(ReturnSetInfo *rsinfo, const char *object, const char *counter, const char *instance, int64 value, int32 type)
{
	Datum		values[5];
	bool		nulls[5] = {0};

	values[0] = CStringGetTextDatum(object);
	values[1] = CStringGetTextDatum(counter);
	values[2] = CStringGetTextDatum(instance);
	values[3] = Int64GetDatum(value);
	values[4] = Int32GetDatum(type);
	tuplestore_putvalues(rsinfo->setResult, rsinfo->setDesc, values, nulls);
}

/*
 * What the buffers did lately.
 *
 * Page life expectancy is how long a page stays in memory if nobody asks for it.
 * That is the time in which as many buffers were filled again as there are.  If
 * this did not happen in the last hour, it is computed from how many were; no page
 * is older than the server, so the time since the start is the limit.
 *
 * The hit ratio is that of the last minute, as the one since the start would not
 * move any more after a few days.
 */
static void
buffer_history(BbfCountersApi *api, int64 *life, int64 *hits, int64 *lookups)
{
	static BbfBufferHistory history[BBF_HISTORY];
	TimestampTz now = GetCurrentTimestamp();
	int64		uptime = Max((now - PgStartTime) / USECS_PER_SEC, 0);
	uint64		allocs = api->server_total(BBF_ST_BUFFER_ALLOCS, MyDatabaseId);
	uint64		hits_now = api->server_total(BBF_ST_HITS, MyDatabaseId);
	uint64		reads_now = api->server_total(BBF_ST_READS, MyDatabaseId);
	uint64		since_allocs = 0;
	TimestampTz since = PgStartTime;
	bool		found_life = false;
	bool		found_ratio = false;
	int			n;

	SpinLockAcquire(&api->shared->mutex);
	n = api->shared->nhistory;
	memcpy(history, api->shared->history, sizeof(history));
	SpinLockRelease(&api->shared->mutex);

	*life = uptime;
	*hits = hits_now;
	*lookups = hits_now + reads_now;
	for (int i = n - 1; i >= 0 && i >= n - BBF_HISTORY; i--)
	{
		BbfBufferHistory *then = &history[i % BBF_HISTORY];

		if (!found_ratio && now - then->time >= 60 * USECS_PER_SEC)
		{
			found_ratio = true;
			if (hits_now + reads_now > then->hits + then->reads)
			{
				*hits = hits_now - Min(then->hits, hits_now);
				*lookups = *hits + (reads_now - Min(then->reads, reads_now));
			}
		}
		if (!found_life && allocs >= then->allocs + NBuffers)
		{
			found_life = true;
			*life = Max((now - then->time) / USECS_PER_SEC, 1);
		}
		since = then->time;
		since_allocs = then->allocs;
		if (found_life && found_ratio)
			break;
	}
	/* the buffers that were empty at the start cost nobody its place */
	if (!found_life && allocs > since_allocs && allocs > NBuffers)
		*life = Min(uptime, (int64) ((double) ((now - since) / USECS_PER_SEC) * NBuffers / (double) (allocs - since_allocs)));
	if (*lookups == 0)
		*hits = *lookups = 1;	/* nobody has asked for a page yet: no base of 0 */
}

/*
 * The scans of all tables and indexes.  Their statistics go away with them, and a
 * sum must not get smaller, see never_back().  One session at a time adds them up;
 * the others show the last sum, and do not wait.
 */
static void
count_scans(BbfCountersApi *api, int64 *full, int64 *by_index)
{
	int			save_consistency = pgstat_fetch_consistency;
	Relation	rel;
	SysScanDesc scan;
	HeapTuple	tup;
	uint64		n[2] = {0, 0};

	if (!LWLockConditionalAcquire(&api->shared->scans_lock, LW_EXCLUSIVE))
	{
		*full = api->never_back(BBF_ST_FULL_SCANS, 0, BBF_BACK_LATE);
		*by_index = api->never_back(BBF_ST_INDEX_SCANS, 0, BBF_BACK_LATE);
		return;
	}
	pgstat_fetch_consistency = PGSTAT_FETCH_CONSISTENCY_NONE;
	rel = table_open(RelationRelationId, AccessShareLock);
	scan = systable_beginscan(rel, InvalidOid, false, NULL, 0, NULL);
	while (HeapTupleIsValid(tup = systable_getnext(scan)))
	{
		Form_pg_class form = (Form_pg_class) GETSTRUCT(tup);
		PgStat_StatTabEntry *entry;

		if (form->relkind != RELKIND_RELATION && form->relkind != RELKIND_MATVIEW && form->relkind != RELKIND_INDEX)
			continue;
		entry = pgstat_fetch_stat_tabentry_ext(form->relisshared, form->oid);
		if (entry != NULL)
		{
			n[form->relkind == RELKIND_INDEX ? 1 : 0] += entry->numscans;
			pfree(entry);
		}
	}
	systable_endscan(scan);
	table_close(rel, AccessShareLock);
	pgstat_fetch_consistency = save_consistency;
	*full = api->never_back(BBF_ST_FULL_SCANS, n[0], BBF_BACK_GONE);
	*by_index = api->never_back(BBF_ST_INDEX_SCANS, n[1], BBF_BACK_GONE);
	LWLockRelease(&api->shared->scans_lock);
}

static int
count_blocked(void)
{
	int			blocked = 0;

	for (uint32 i = 0; i < ProcGlobal->allProcCount; i++)
	{
		volatile PGPROC *proc = &ProcGlobal->allProcs[i];

		if (proc->pid != 0 && proc->isRegularBackend && proc->waitStatus == PROC_WAIT_STATUS_WAITING)
			blocked++;
	}
	return blocked;
}

/*
 * babelfish_performance_counters(max_server_memory, scans): the counters that are
 * not those of a database.  The sum over all tables is only made if scans is true.
 */
Datum
babelfish_performance_counters(PG_FUNCTION_ARGS)
{
	ReturnSetInfo *rsinfo = (ReturnSetInfo *) fcinfo->resultinfo;
	BbfCountersApi *api = bbf_counters();
	Processes	processes;
	int64		logins,
				logouts,
				life,
				hits,
				lookups,
				waits = 0,
				wait_ms = 0,
				fsyncs,
				fsync_ms,
				timeouts,
				connections;

	bbf_require_server_state();
	InitMaterializedSRF(fcinfo, 0);
	if (api == NULL)
		PG_RETURN_NULL();

#define SESSIONS(which) ((int64) bbf_session_total(api, which))
#define SERVER(which) ((int64) api->server_total(which, MyDatabaseId))

	/* first the end, as somebody can come in between */
	logouts = SESSIONS(BBF_SC_LOGOUTS);
	logins = SESSIONS(BBF_SC_LOGINS);
	connections = Max(logins - logouts, 0);
	put_counter(rsinfo, "SQLServer:General Statistics", "User Connections", "", connections, VALUE_NOW);
	put_counter(rsinfo, "SQLServer:General Statistics", "Logical Connections", "", connections, VALUE_NOW);
	put_counter(rsinfo, "SQLServer:General Statistics", "Logins/sec", "", logins, PER_SECOND);
	put_counter(rsinfo, "SQLServer:General Statistics", "Logouts/sec", "", logouts, PER_SECOND);
	put_counter(rsinfo, "SQLServer:General Statistics", "Connection Reset/sec", "", SESSIONS(BBF_SC_RESETS), PER_SECOND);
	put_counter(rsinfo, "SQLServer:General Statistics", "Processes blocked", "", count_blocked(), VALUE_NOW);

	put_counter(rsinfo, "SQLServer:SQL Statistics", "Batch Requests/sec", "", SESSIONS(BBF_SC_BATCHES), PER_SECOND);
	put_counter(rsinfo, "SQLServer:SQL Statistics", "SQL Compilations/sec", "", SESSIONS(BBF_SC_COMPILATIONS), PER_SECOND);
	put_counter(rsinfo, "SQLServer:SQL Statistics", "SQL Attention rate", "", SESSIONS(BBF_SC_ATTENTIONS), PER_SECOND);
	put_counter(rsinfo, "SQLServer:SQL Errors", "Errors/sec", "_Total", SESSIONS(BBF_SC_ERRORS), PER_SECOND);

	buffer_history(api, &life, &hits, &lookups);
	put_counter(rsinfo, "SQLServer:Buffer Manager", "Buffer cache hit ratio", "", hits, RATIO);
	put_counter(rsinfo, "SQLServer:Buffer Manager", "Buffer cache hit ratio base", "", lookups, BASE);
	put_counter(rsinfo, "SQLServer:Buffer Manager", "Page lookups/sec", "", SERVER(BBF_ST_HITS) + SERVER(BBF_ST_READS), PER_SECOND);
	put_counter(rsinfo, "SQLServer:Buffer Manager", "Page life expectancy", "", life, VALUE_NOW);
	put_counter(rsinfo, "SQLServer:Buffer Node", "Page life expectancy", "000", life, VALUE_NOW);
	put_counter(rsinfo, "SQLServer:Buffer Manager", "Page reads/sec", "", SERVER(BBF_ST_READS), PER_SECOND);
	put_counter(rsinfo, "SQLServer:Buffer Manager", "Page writes/sec", "", SERVER(BBF_ST_WRITES), PER_SECOND);
	put_counter(rsinfo, "SQLServer:Buffer Manager", "Checkpoint pages/sec", "", SERVER(BBF_ST_CHECKPOINT_PAGES), PER_SECOND);
	put_counter(rsinfo, "SQLServer:Buffer Manager", "Lazy writes/sec", "", SERVER(BBF_ST_LAZY_WRITES), PER_SECOND);
	put_counter(rsinfo, "SQLServer:Buffer Manager", "Database pages", "", buffers_in_use(api), VALUE_NOW);
	put_counter(rsinfo, "SQLServer:Buffer Manager", "Target pages", "", NBuffers, VALUE_NOW);

	for (int i = 0; i < BBF_LW_COUNT; i++)
	{
		waits += pg_atomic_read_u64(&api->shared->lock_waits[i].waits);
		wait_ms += pg_atomic_read_u64(&api->shared->lock_waits[i].us) / 1000;
	}
	timeouts = SESSIONS(BBF_SC_LOCK_TIMEOUTS);
	put_counter(rsinfo, "SQLServer:Locks", "Lock Waits/sec", "_Total", waits, PER_SECOND);
	put_counter(rsinfo, "SQLServer:Locks", "Lock Wait Time (ms)", "_Total", wait_ms, PER_SECOND);
	put_counter(rsinfo, "SQLServer:Locks", "Average Wait Time (ms)", "_Total", wait_ms, AVERAGE);
	put_counter(rsinfo, "SQLServer:Locks", "Average Wait Time Base", "_Total", waits, BASE);
	put_counter(rsinfo, "SQLServer:Locks", "Lock Timeouts/sec", "_Total", timeouts, PER_SECOND);
	put_counter(rsinfo, "SQLServer:Locks", "Number of Deadlocks/sec", "_Total", SERVER(BBF_ST_DEADLOCKS), PER_SECOND);

	if (all_processes(&processes))
	{
		int64		total,
					target;

		server_memory(api, &processes, PG_ARGISNULL(0) ? 0 : PG_GETARG_INT32(0), &total, &target);
		put_counter(rsinfo, "SQLServer:Memory Manager", "Total Server Memory (KB)", "", total, VALUE_NOW);
		put_counter(rsinfo, "SQLServer:Memory Manager", "Target Server Memory (KB)", "", target, VALUE_NOW);
	}
	put_counter(rsinfo, "SQLServer:Memory Manager", "Database Cache Memory (KB)", "", buffers_in_use(api) * (BLCKSZ / 1024), VALUE_NOW);
	/* PostgreSQL never lets a query wait for memory */
	put_counter(rsinfo, "SQLServer:Memory Manager", "Memory Grants Pending", "", 0, VALUE_NOW);

	/* there is one WAL: these exist for all databases together only */
	fsyncs = SERVER(BBF_ST_WAL_FSYNCS);
	fsync_ms = SERVER(BBF_ST_WAL_FSYNC_US) / 1000;
	put_counter(rsinfo, "SQLServer:Databases", "Log Flushes/sec", "_Total", fsyncs, PER_SECOND);
	put_counter(rsinfo, "SQLServer:Databases", "Log Bytes Flushed/sec", "_Total", SERVER(BBF_ST_WAL_WRITE_BYTES), PER_SECOND);
	put_counter(rsinfo, "SQLServer:Databases", "Log Flush Waits/sec", "_Total", SERVER(BBF_ST_SESSION_WAL_FSYNCS), PER_SECOND);
	put_counter(rsinfo, "SQLServer:Databases", "Log Flush Wait Time", "_Total", SERVER(BBF_ST_SESSION_WAL_FSYNC_US) / 1000, PER_SECOND);
	put_counter(rsinfo, "SQLServer:Databases", "Log Flush Write Time (ms)", "_Total", SERVER(BBF_ST_WAL_WRITE_US) / 1000 + fsync_ms, PER_SECOND);

	if (!PG_ARGISNULL(1) && PG_GETARG_BOOL(1))
	{
		int64		full,
					by_index;

		count_scans(api, &full, &by_index);
		put_counter(rsinfo, "SQLServer:Access Methods", "Full Scans/sec", "", full, PER_SECOND);
		put_counter(rsinfo, "SQLServer:Access Methods", "Index Searches/sec", "", by_index, PER_SECOND);
	}
	PG_RETURN_NULL();
}

/* What is counted for each database: one row for each that has done something */
Datum
babelfish_database_counters(PG_FUNCTION_ARGS)
{
	ReturnSetInfo *rsinfo = (ReturnSetInfo *) fcinfo->resultinfo;
	BbfCountersApi *api = bbf_counters();

	bbf_require_server_state();
	InitMaterializedSRF(fcinfo, 0);
	if (api == NULL)
		PG_RETURN_NULL();
	for (int i = 0; i < BBF_MAX_DB_COUNTERS; i++)
	{
		BbfDbCounters *db = &api->shared->db[i];
		Datum		values[3];
		bool		nulls[3] = {0};

		if (pg_atomic_read_u32(&db->dbid) == 0)
			continue;
		values[0] = Int32GetDatum((int32) pg_atomic_read_u32(&db->dbid));
		values[1] = Int64GetDatum(pg_atomic_read_u64(&db->c[BBF_DC_XACTS]));
		values[2] = Int64GetDatum(pg_atomic_read_u64(&db->c[BBF_DC_WRITE_XACTS]));
		tuplestore_putvalues(rsinfo->setResult, rsinfo->setDesc, values, nulls);
	}
	PG_RETURN_NULL();
}

/* ---------------------------------------------------------------------
 * Waits
 * ---------------------------------------------------------------------
 */

static void
put_wait(ReturnSetInfo *rsinfo, const char *name, const char *event_type, const char *event, uint64 waits, uint64 us, uint64 max_us)
{
	Datum		values[6];
	bool		nulls[6] = {0};

	nulls[0] = (name == NULL);
	nulls[1] = nulls[2] = (name != NULL);
	if (name)
		values[0] = CStringGetTextDatum(name);
	else
	{
		values[1] = CStringGetTextDatum(event_type);
		values[2] = CStringGetTextDatum(event);
	}
	values[3] = Int64GetDatum(waits);
	values[4] = Int64GetDatum(us / 1000);
	values[5] = Int64GetDatum(max_us / 1000);
	tuplestore_putvalues(rsinfo->setResult, rsinfo->setDesc, values, nulls);
}

/*
 * The waits since the start, as far as somebody has counted them: the sessions
 * themselves (network, WAITFOR), the background worker (locks), the statistics of
 * PostgreSQL (pages that had to be read, the fsync of the WAL).
 *
 * The name is either that of SQL Server, or the event for sys.babelfish_wait_type().
 */
Datum
babelfish_wait_counters(PG_FUNCTION_ARGS)
{
	static const char *const lock_names[BBF_LW_COUNT] = {
		[BBF_LW_SCH_S] = "LCK_M_SCH_S",
		[BBF_LW_SCH_M] = "LCK_M_SCH_M",
		[BBF_LW_S] = "LCK_M_S",
		[BBF_LW_U] = "LCK_M_U",
		[BBF_LW_X] = "LCK_M_X",
		[BBF_LW_IX] = "LCK_M_IX",
		[BBF_LW_SIX] = "LCK_M_SIX",
	};
	ReturnSetInfo *rsinfo = (ReturnSetInfo *) fcinfo->resultinfo;
	BbfCountersApi *api = bbf_counters();

	bbf_require_server_state();
	InitMaterializedSRF(fcinfo, 0);
	if (api == NULL)
		PG_RETURN_NULL();

	for (int i = 0; i < BBF_LW_COUNT; i++)
	{
		BbfLockWaitCounter *counter = &api->shared->lock_waits[i];

		put_wait(rsinfo, lock_names[i], NULL, NULL,
				 pg_atomic_read_u64(&counter->waits), pg_atomic_read_u64(&counter->us), pg_atomic_read_u64(&counter->max_us));
	}
	put_wait(rsinfo, NULL, "Timeout", "PgSleep",
			 SESSIONS(BBF_SC_WAITFOR_WAITS), SESSIONS(BBF_SC_WAITFOR_US), SESSIONS(BBF_SC_WAITFOR_MAX_US));
	put_wait(rsinfo, NULL, "Client", "ClientWrite",
			 SESSIONS(BBF_SC_NETWORK_WAITS), SESSIONS(BBF_SC_NETWORK_US), SESSIONS(BBF_SC_NETWORK_MAX_US));
	put_wait(rsinfo, NULL, "IO", "DataFileRead",
			 SERVER(BBF_ST_SESSION_READS), SERVER(BBF_ST_SESSION_READ_US), 0);
	put_wait(rsinfo, NULL, "IO", "WalSync",
			 SERVER(BBF_ST_SESSION_WAL_FSYNCS), SERVER(BBF_ST_SESSION_WAL_FSYNC_US), 0);
	PG_RETURN_NULL();
}

/*
 * pg_sleep for WAITFOR, which sleeps in slices: the first one begins a new wait.
 */
Datum
babelfish_waitfor_sleep(PG_FUNCTION_ARGS)
{
	static uint64 slept = 0;
	BbfCountersApi *api = bbf_counters();
	instr_time	start;

	if (PG_GETARG_BOOL(1))
	{
		slept = 0;
		bbf_count(api, BBF_SC_WAITFOR_WAITS, 1);
	}
	INSTR_TIME_SET_CURRENT(start);
	PG_TRY();
	{
		DirectFunctionCall1(pg_sleep, PG_GETARG_DATUM(0));
	}
	PG_FINALLY();
	{
		instr_time	elapsed;

		INSTR_TIME_SET_CURRENT(elapsed);
		INSTR_TIME_SUBTRACT(elapsed, start);
		slept += INSTR_TIME_GET_MICROSEC(elapsed);
		bbf_count(api, BBF_SC_WAITFOR_US, INSTR_TIME_GET_MICROSEC(elapsed));
		bbf_count_max(api, BBF_SC_WAITFOR_MAX_US, slept);
	}
	PG_END_TRY();
	PG_RETURN_BOOL(true);
}

/* ---------------------------------------------------------------------
 * Buffers and tempdb
 * ---------------------------------------------------------------------
 */

typedef struct FileOwner
{
	RelFileLocator locator;		/* hash key */
	int32		dbid;
	Oid			relid;
	char		relkind;
} FileOwner;

/*
 * One row for each page of a database that is in the shared buffers.  It looks at
 * the header of each buffer, and not at the page.
 */
Datum
babelfish_buffers(PG_FUNCTION_ARGS)
{
	ReturnSetInfo *rsinfo = (ReturnSetInfo *) fcinfo->resultinfo;
	HASHCTL		ctl = {0};
	HTAB	   *files;
	HTAB	   *schemas;
	Relation	rel;
	SysScanDesc scan;
	HeapTuple	tup;

	bbf_require_server_state();
	InitMaterializedSRF(fcinfo, 0);

	schemas = bbf_schema_db_cache(CurrentMemoryContext);
	ctl.keysize = sizeof(RelFileLocator);
	ctl.entrysize = sizeof(FileOwner);
	ctl.hcxt = CurrentMemoryContext;
	files = hash_create("files", 1024, &ctl, HASH_ELEM | HASH_BLOBS | HASH_CONTEXT);

	rel = table_open(RelationRelationId, AccessShareLock);
	scan = systable_beginscan(rel, InvalidOid, false, NULL, 0, NULL);
	while (HeapTupleIsValid(tup = systable_getnext(scan)))
	{
		Form_pg_class form = (Form_pg_class) GETSTRUCT(tup);
		RelFileLocator locator;
		FileOwner  *owner;
		int16		dbid;
		bool		found;

		if (!RELKIND_HAS_STORAGE(form->relkind) || form->relisshared || !RelFileNumberIsValid(form->relfilenode))
			continue;
		dbid = bbf_schema_db(schemas, form->relnamespace);
		if (dbid <= 0)
			continue;
		memset(&locator, 0, sizeof(locator));
		locator.spcOid = OidIsValid(form->reltablespace) ? form->reltablespace : MyDatabaseTableSpace;
		locator.dbOid = MyDatabaseId;
		locator.relNumber = form->relfilenode;
		owner = (FileOwner *) hash_search(files, &locator, HASH_ENTER, &found);
		owner->dbid = dbid;
		owner->relid = form->oid;
		owner->relkind = form->relkind;
	}
	systable_endscan(scan);
	table_close(rel, AccessShareLock);

	for (int i = 0; i < NBuffers; i++)
	{
		BufferDesc *buffer = GetBufferDescriptor(i);
		BufferTag	tag;
		uint32		state;
		RelFileLocator locator;
		FileOwner  *owner;
		Datum		values[6];
		bool		nulls[6] = {0};

		CHECK_FOR_INTERRUPTS();
		if (!(pg_atomic_read_u32(&buffer->state) & BM_TAG_VALID))
			continue;
		state = LockBufHdr(buffer);
		tag = buffer->tag;
		UnlockBufHdr(buffer, state);
		if (!(state & BM_TAG_VALID) || tag.dbOid != MyDatabaseId)
			continue;

		memset(&locator, 0, sizeof(locator));
		locator = BufTagGetRelFileLocator(&tag);
		owner = (FileOwner *) hash_search(files, &locator, HASH_FIND, NULL);
		if (owner == NULL)
			continue;
		values[0] = Int32GetDatum(owner->dbid);
		values[1] = Int64GetDatum((int64) tag.blockNum);
		values[2] = Int64GetDatum((int64) owner->relid);
		values[3] = BoolGetDatum(owner->relkind == RELKIND_INDEX);
		values[4] = BoolGetDatum(BufTagGetForkNum(&tag) == MAIN_FORKNUM);
		values[5] = BoolGetDatum((state & BM_DIRTY) != 0);
		tuplestore_putvalues(rsinfo->setResult, rsinfo->setDesc, values, nulls);
	}
	hash_destroy(files);
	hash_destroy(schemas);
	PG_RETURN_NULL();
}

typedef struct SessionSpace
{
	int32		pid;			/* hash key */
	int64		tables;
	int64		sorts;
} SessionSpace;

static void
add_session_space(HTAB *sessions, int pid, int64 tables, int64 sorts)
{
	bool		found;
	SessionSpace *entry = (SessionSpace *) hash_search(sessions, &pid, HASH_ENTER, &found);

	if (!found)
		entry->tables = entry->sorts = 0;
	entry->tables += tables;
	entry->sorts += sorts;
}

/*
 * The space in tempdb that each session has now: its temporary tables, and the
 * files of its sorts and hashes.  A login that may not see the state of the server
 * gets its own session only.
 */
Datum
babelfish_session_space(PG_FUNCTION_ARGS)
{
	ReturnSetInfo *rsinfo = (ReturnSetInfo *) fcinfo->resultinfo;
	HASHCTL		ctl = {0};
	HTAB	   *sessions;
	HASH_SEQ_STATUS status;
	SessionSpace *entry;
	bool		all = bbf_has_server_state();
	char		temp[MAXPGPATH];

	InitMaterializedSRF(fcinfo, 0);
	ctl.keysize = sizeof(int32);
	ctl.entrysize = sizeof(SessionSpace);
	ctl.hcxt = CurrentMemoryContext;
	sessions = hash_create("space of sessions", 64, &ctl, HASH_ELEM | HASH_BLOBS | HASH_CONTEXT);

	snprintf(temp, sizeof(temp), "base/%s", PG_TEMP_FILES_DIR);
	for (int which = 0; which < 2; which++)
	{
		const char *path = (which == 0) ? DatabasePath : temp;
		DIR		   *dir = AllocateDir(path);
		struct dirent *de;

		if (dir == NULL)
			continue;
		while ((de = ReadDirExtended(dir, path, LOG)) != NULL)
		{
			char		name[MAXPGPATH * 2];
			struct stat st;
			int			number;
			int			file;
			int			pid;

			if (which == 0)
			{
				/* t<number of the session>_<number of the file> */
				if (sscanf(de->d_name, "t%d_%d", &number, &file) != 2 ||
					number < 0 || number >= (int) ProcGlobal->allProcCount)
					continue;
				pid = ((volatile PGPROC *) &ProcGlobal->allProcs[number])->pid;
			}
			else if (sscanf(de->d_name, PG_TEMP_FILE_PREFIX "%d.%d", &pid, &file) != 2)
				continue;
			if (pid == 0 || (!all && pid != MyProcPid))
				continue;
			snprintf(name, sizeof(name), "%s/%s", path, de->d_name);
			if (stat(name, &st) < 0 || !S_ISREG(st.st_mode))
				continue;
			add_session_space(sessions, pid,
							  which == 0 ? st.st_size / BLCKSZ : 0,
							  which == 1 ? (st.st_size + BLCKSZ - 1) / BLCKSZ : 0);
		}
		FreeDir(dir);
	}

	hash_seq_init(&status, sessions);
	while ((entry = (SessionSpace *) hash_seq_search(&status)) != NULL)
	{
		Datum		values[3];
		bool		nulls[3] = {0};

		values[0] = Int32GetDatum(entry->pid);
		values[1] = Int64GetDatum(entry->tables);
		values[2] = Int64GetDatum(entry->sorts);
		tuplestore_putvalues(rsinfo->setResult, rsinfo->setDesc, values, nulls);
	}
	hash_destroy(sessions);
	PG_RETURN_NULL();
}
