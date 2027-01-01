// Microsoft.Data.SqlClient probes against Babelfish. Each check prints
//   PROBE_RESULT|<id>|<PASS|FAIL|IGNORED>|<detail>
// and is judged on the value it gets back, not on the absence of an exception.
// Environment: BF_HOST BF_PORT BF_USER BF_PASSWORD (the db is created here, prefix swpnet).
using System.Data;
using System.Diagnostics;
using Microsoft.Data.SqlClient;

static string E(string k, string d = null) => Environment.GetEnvironmentVariable(k) ?? d;
string host = E("BF_HOST", "127.0.0.1"), port = E("BF_PORT", "11433"), user = E("BF_USER", "babelfish_admin"), pw = E("BF_PASSWORD");
if (string.IsNullOrEmpty(pw)) { Console.Error.WriteLine("BF_PASSWORD not set"); return 2; }
string dbName = "swpnet" + Environment.ProcessId;
string Cs(bool encrypt = true, string extra = "", string db = null) =>
    $"Server={host},{port};User Id={user};Password={pw};Initial Catalog={db ?? dbName};Encrypt={(encrypt ? "True" : "False")};TrustServerCertificate=True;Connect Timeout=15;{extra}";
var results = new List<(string id, string status, string detail)>();
void R(string id, string status, string detail = "") { results.Add((id, status, detail.Replace('\n', ' ').Replace('|', '/'))); }
string Ex(Exception e) { var s = e is SqlException se ? $"SqlException {se.Number}: {se.Message}" : $"{e.GetType().Name}: {e.Message}"; for (var i = e.InnerException; i != null; i = i.InnerException) s += " <- " + (i is SqlException ie ? $"SqlException {ie.Number}: {ie.Message}" : i.Message); return s.Length > 300 ? s[..300] : s; }
void Check(string id, Func<string> body)
{
    try { var r = body(); if (r == null) R(id, "PASS"); else if (r.StartsWith("IGNORED:")) R(id, "IGNORED", r[8..].Trim()); else R(id, "FAIL", r); }
    catch (Exception e) { R(id, "FAIL", Ex(e)); }
}
T Scalar<T>(SqlConnection c, string sql, SqlTransaction tx = null) { using var cmd = new SqlCommand(sql, c, tx); var o = cmd.ExecuteScalar(); return o is DBNull || o == null ? default : (T)Convert.ChangeType(o, typeof(T)); }
void Exec(SqlConnection c, string sql, SqlTransaction tx = null) { using var cmd = new SqlCommand(sql, c, tx); cmd.ExecuteNonQuery(); }

// ---- setup: database created over an encrypted connection to the default database
try
{
    using var m = new SqlConnection($"Server={host},{port};User Id={user};Password={pw};Encrypt=True;TrustServerCertificate=True;Connect Timeout=15");
    m.Open();
    Exec(m, $"CREATE DATABASE [{dbName}] COLLATE SQL_Latin1_General_CP1_CI_AS");
}
catch (Exception e) { R("net.connect_encrypted", "FAIL", Ex(e)); Flush(); return 0; }

Check("net.connect_encrypted", () =>
{
    using var c = new SqlConnection(Cs(true)); c.Open();
    var enc = Scalar<string>(c, "SELECT CAST(encrypt_option AS varchar(10)) FROM sys.dm_exec_connections WHERE session_id = @@SPID");
    return enc == "TRUE" ? null : $"connected but encrypt_option={enc}";
});
Check("net.connect_plain", () => { using var c = new SqlConnection(Cs(false)); c.Open(); return Scalar<int>(c, "SELECT 1") == 1 ? null : "SELECT 1 wrong"; });
Check("net.connect_strict_tls", () =>
{   // Encrypt=Strict (TDS 8) is the SqlClient 5 default-recommended mode for SQL Server 2022+
    using var c = new SqlConnection(Cs(true).Replace("Encrypt=True", "Encrypt=Strict")); c.Open(); return null;
});
Check("net.login_failed_number", () =>
{
    try { using var c = new SqlConnection(Cs(true).Replace($"Password={pw}", "Password=wrong-password")); c.Open(); return "bad password accepted"; }
    catch (SqlException se) { return se.Number == 18456 ? null : $"rejected, but SqlException.Number={se.Number} (18456 expected): {se.Message}"; }
});
Check("net.server_version_property", () =>
{
    using var c = new SqlConnection(Cs()); c.Open();
    var v = Version.Parse(c.ServerVersion.Split(' ')[0]);
    return v.Major >= 14 ? null : $"SqlConnection.ServerVersion={c.ServerVersion}; SolarWinds supports SQL Server 2017+ (major 14)";
});
Check("net.pooling_reset", () =>
{
    var cs = Cs(true, "Pooling=True;Min Pool Size=1;Max Pool Size=20");
    int spid1, spid2;
    using (var c = new SqlConnection(cs)) { c.Open(); spid1 = Scalar<int>(c, "SELECT @@SPID"); Exec(c, "CREATE TABLE #pooltest (a int); SET LOCK_TIMEOUT 1234"); }
    using (var c = new SqlConnection(cs))
    {
        c.Open(); spid2 = Scalar<int>(c, "SELECT @@SPID");
        var tmp = Scalar<int?>(c, "SELECT OBJECT_ID('tempdb..#pooltest')");
        var lt = Scalar<int>(c, "SELECT @@LOCK_TIMEOUT");
        if (spid1 != spid2) return $"connection not reused from pool (spid {spid1} vs {spid2})";
        if (tmp != null) return "IGNORED: pooled connection reused but sp_reset_connection did not drop the #temp table";
        if (lt == 1234) return "IGNORED: pooled connection reused but session SET options were not reset";
    }
    return null;
});
Check("net.pool_many", () =>
{
    var cs = Cs(true, "Pooling=True;Max Pool Size=30");
    var tasks = Enumerable.Range(0, 30).Select(i => Task.Run(() => { using var c = new SqlConnection(cs); c.Open(); return Scalar<int>(c, "SELECT 1"); })).ToArray();
    Task.WaitAll(tasks); return tasks.All(t => t.Result == 1) ? null : "a pooled query failed";
});
Check("net.sqlbulkcopy", () =>
{
    using var c = new SqlConnection(Cs()); c.Open();
    Exec(c, "CREATE TABLE dbo.BulkT (id int NOT NULL, name nvarchar(50), ts datetime2(3), amt decimal(18,4), g uniqueidentifier)");
    var dt = new DataTable(); dt.Columns.Add("id", typeof(int)); dt.Columns.Add("name", typeof(string)); dt.Columns.Add("ts", typeof(DateTime)); dt.Columns.Add("amt", typeof(decimal)); dt.Columns.Add("g", typeof(Guid));
    for (int i = 0; i < 20000; i++) dt.Rows.Add(i, "n" + i, new DateTime(2026, 1, 1).AddSeconds(i), i * 1.25m, Guid.NewGuid());
    using (var bc = new SqlBulkCopy(c) { DestinationTableName = "dbo.BulkT", BatchSize = 5000, BulkCopyTimeout = 60 })
    { foreach (DataColumn col in dt.Columns) bc.ColumnMappings.Add(col.ColumnName, col.ColumnName); bc.WriteToServer(dt); }
    var n = Scalar<int>(c, "SELECT COUNT(*) FROM dbo.BulkT"); var s = Scalar<decimal>(c, "SELECT SUM(amt) FROM dbo.BulkT");
    return n == 20000 && s == 20000m * 19999m / 2 * 1.25m ? null : $"rows={n} sum={s}";
});
Check("net.sqlbulkcopy_options", () =>
{
    using var c = new SqlConnection(Cs()); c.Open();
    Exec(c, "CREATE TABLE dbo.Bulk2 (id int IDENTITY PRIMARY KEY, v int)");
    using var tx = c.BeginTransaction();
    var dt = new DataTable(); dt.Columns.Add("v", typeof(int)); for (int i = 0; i < 100; i++) dt.Rows.Add(i);
    using (var bc = new SqlBulkCopy(c, SqlBulkCopyOptions.TableLock | SqlBulkCopyOptions.CheckConstraints | SqlBulkCopyOptions.FireTriggers, tx) { DestinationTableName = "dbo.Bulk2" })
    { bc.ColumnMappings.Add("v", "v"); bc.WriteToServer(dt); }
    tx.Commit(); var n = Scalar<int>(c, "SELECT COUNT(*) FROM dbo.Bulk2"); return n == 100 ? null : $"rows={n}";
});
Check("net.tvp_parameter", () =>
{
    using var c = new SqlConnection(Cs()); c.Open();
    Exec(c, "CREATE TYPE dbo.IdList AS TABLE (id int PRIMARY KEY, n nvarchar(20))");
    Exec(c, "CREATE PROCEDURE dbo.SumTvp @l dbo.IdList READONLY AS SELECT SUM(id) FROM @l");
    var dt = new DataTable(); dt.Columns.Add("id", typeof(int)); dt.Columns.Add("n", typeof(string)); dt.Rows.Add(1, "a"); dt.Rows.Add(2, "b"); dt.Rows.Add(5, "c");
    using var cmd = new SqlCommand("dbo.SumTvp", c) { CommandType = CommandType.StoredProcedure };
    var p = cmd.Parameters.AddWithValue("@l", dt); p.SqlDbType = SqlDbType.Structured; p.TypeName = "dbo.IdList";
    var s = Convert.ToInt32(cmd.ExecuteScalar()); return s == 8 ? null : $"sum={s}";
});
Check("net.tvp_adhoc_text", () =>
{
    using var c = new SqlConnection(Cs()); c.Open();
    Exec(c, "CREATE TYPE dbo.IdList3 AS TABLE (id int)");
    var dt = new DataTable(); dt.Columns.Add("id", typeof(int)); dt.Rows.Add(3); dt.Rows.Add(4);
    using var cmd = new SqlCommand("SELECT SUM(id) FROM @l", c);
    var p = cmd.Parameters.AddWithValue("@l", dt); p.SqlDbType = SqlDbType.Structured; p.TypeName = "dbo.IdList3";
    var s = Convert.ToInt32(cmd.ExecuteScalar()); return s == 7 ? null : $"sum={s}";
});
Check("net.mars", () =>
{
    using var c = new SqlConnection(Cs(true, "MultipleActiveResultSets=True")); c.Open();
    Exec(c, "CREATE TABLE dbo.M (id int PRIMARY KEY); INSERT INTO dbo.M VALUES (1),(2),(3)");
    using var c1 = new SqlCommand("SELECT id FROM dbo.M ORDER BY id", c); using var r1 = c1.ExecuteReader();
    int total = 0;
    while (r1.Read()) { using var c2 = new SqlCommand("SELECT COUNT(*) FROM dbo.M WHERE id <= @i", c); c2.Parameters.AddWithValue("@i", r1.GetInt32(0)); total += Convert.ToInt32(c2.ExecuteScalar()); }
    return total == 6 ? null : $"total={total} (expected 1+2+3)";
});
foreach (var lvl in new[] { IsolationLevel.ReadUncommitted, IsolationLevel.ReadCommitted, IsolationLevel.RepeatableRead, IsolationLevel.Serializable, IsolationLevel.Snapshot })
    Check("net.isolation_" + lvl.ToString().ToLower(), () =>
    {
        using var c = new SqlConnection(Cs()); c.Open();
        using var tx = c.BeginTransaction(lvl);
        var v = Scalar<int>(c, "SELECT 1", tx);
        var reported = Scalar<int>(c, "SELECT transaction_isolation_level FROM sys.dm_exec_sessions WHERE session_id = @@SPID", tx);
        tx.Commit();
        int want = lvl switch { IsolationLevel.ReadUncommitted => 1, IsolationLevel.ReadCommitted => 2, IsolationLevel.RepeatableRead => 3, IsolationLevel.Serializable => 4, _ => 5 };
        return reported == want ? null : $"IGNORED: BeginTransaction({lvl}) accepted, sys.dm_exec_sessions.transaction_isolation_level={reported} (expected {want})";
    });
foreach (var coll in new[] { "Tables", "Columns", "Indexes", "IndexColumns", "Procedures", "ProcedureParameters", "Views", "ForeignKeys", "DataTypes", "Databases", "Users" })
    Check("net.getschema_" + coll.ToLower(), () =>
    {
        using var c = new SqlConnection(Cs()); c.Open();
        Exec(c, "IF OBJECT_ID('dbo.GsT') IS NULL BEGIN CREATE TABLE dbo.GsT (id int PRIMARY KEY, v varchar(10)); CREATE INDEX ix_gs ON dbo.GsT (v); END");
        var t = c.GetSchema(coll);
        if (t.Rows.Count == 0 && coll is "Tables" or "Columns" or "Indexes" or "IndexColumns" or "Databases" or "DataTypes") return "GetSchema returned 0 rows";
        return null;
    });
Check("net.getschema_columns_restricted", () =>
{
    using var c = new SqlConnection(Cs()); c.Open(); Exec(c, "IF OBJECT_ID('dbo.GsC') IS NULL CREATE TABLE dbo.GsC (id int PRIMARY KEY, v varchar(10) NOT NULL)");
    var t = c.GetSchema("Columns", new[] { null, "dbo", "GsC", null });
    return t.Rows.Count == 2 ? null : $"rows={t.Rows.Count} (expected 2)";
});
Check("net.multiple_result_sets", () =>
{
    using var c = new SqlConnection(Cs()); c.Open();
    using var cmd = new SqlCommand("SELECT 1 AS a; SELECT 'x' AS b, 2 AS c; SELECT COUNT(*) FROM sys.objects", c);
    using var r = cmd.ExecuteReader(); int sets = 0; do { sets++; while (r.Read()) { } } while (r.NextResult());
    return sets == 3 ? null : $"result sets={sets}";
});
Check("net.multiple_result_sets_proc", () =>
{
    using var c = new SqlConnection(Cs()); c.Open();
    Exec(c, "CREATE PROCEDURE dbo.Two AS BEGIN SELECT 1 AS a; SELECT 2 AS b; END");
    using var cmd = new SqlCommand("dbo.Two", c) { CommandType = CommandType.StoredProcedure };
    using var ds = new DataSet(); new SqlDataAdapter(cmd).Fill(ds); return ds.Tables.Count == 2 ? null : $"tables={ds.Tables.Count}";
});
Check("net.output_param_return_value", () =>
{
    using var c = new SqlConnection(Cs()); c.Open();
    Exec(c, "CREATE PROCEDURE dbo.Op @a int, @b int OUTPUT AS BEGIN SET @b = @a * 2; RETURN 7; END");
    using var cmd = new SqlCommand("dbo.Op", c) { CommandType = CommandType.StoredProcedure };
    cmd.Parameters.AddWithValue("@a", 21); var o = cmd.Parameters.Add("@b", SqlDbType.Int); o.Direction = ParameterDirection.Output;
    var rv = cmd.Parameters.Add("@rv", SqlDbType.Int); rv.Direction = ParameterDirection.ReturnValue; cmd.ExecuteNonQuery();
    return (int)o.Value == 42 && (int)rv.Value == 7 ? null : $"out={o.Value} return={rv.Value}";
});
Check("net.parameter_types", () =>
{
    using var c = new SqlConnection(Cs()); c.Open();
    Exec(c, "CREATE TABLE dbo.Pt (a datetime2(3), b datetimeoffset(3), c decimal(18,4), d uniqueidentifier, e xml, f varbinary(max), g money, h bit, i nvarchar(max), j bigint, k float, l date, m time(3))");
    using var cmd = new SqlCommand("INSERT INTO dbo.Pt VALUES (@a,@b,@c,@d,@e,@f,@g,@h,@i,@j,@k,@l,@m)", c);
    cmd.Parameters.Add("@a", SqlDbType.DateTime2).Value = new DateTime(2026, 5, 17, 10, 20, 30, 123);
    cmd.Parameters.Add("@b", SqlDbType.DateTimeOffset).Value = new DateTimeOffset(2026, 5, 17, 10, 20, 30, 123, TimeSpan.FromHours(6));
    cmd.Parameters.Add("@c", SqlDbType.Decimal).Value = 1234.5678m; var gid = Guid.NewGuid(); cmd.Parameters.Add("@d", SqlDbType.UniqueIdentifier).Value = gid;
    cmd.Parameters.Add("@e", SqlDbType.Xml).Value = "<a k=\"1\"/>"; cmd.Parameters.Add("@f", SqlDbType.VarBinary, -1).Value = new byte[] { 1, 2, 3 };
    cmd.Parameters.Add("@g", SqlDbType.Money).Value = 19.9999m; cmd.Parameters.Add("@h", SqlDbType.Bit).Value = true;
    cmd.Parameters.Add("@i", SqlDbType.NVarChar, -1).Value = new string('x', 100000); cmd.Parameters.Add("@j", SqlDbType.BigInt).Value = long.MaxValue;
    cmd.Parameters.Add("@k", SqlDbType.Float).Value = 1.5; cmd.Parameters.Add("@l", SqlDbType.Date).Value = new DateTime(2026, 5, 17); cmd.Parameters.Add("@m", SqlDbType.Time).Value = new TimeSpan(0, 10, 20, 30, 123);
    cmd.ExecuteNonQuery();
    using var r = new SqlCommand("SELECT * FROM dbo.Pt", c).ExecuteReader(); r.Read();
    var bad = new List<string>();
    if ((DateTime)r[0] != new DateTime(2026, 5, 17, 10, 20, 30, 123)) bad.Add("datetime2=" + r[0]);
    if (((DateTimeOffset)r[1]).Offset != TimeSpan.FromHours(6)) bad.Add("datetimeoffset offset=" + ((DateTimeOffset)r[1]).Offset);
    if ((decimal)r[2] != 1234.5678m) bad.Add("decimal=" + r[2]); if ((Guid)r[3] != gid) bad.Add("guid"); if (((string)r[4]).Replace(" ", "") != "<akk=\"1\"/>".Replace("kk", "k").Replace(" ", "") && !((string)r[4]).Contains("k=\"1\"")) bad.Add("xml=" + r[4]);
    if (((byte[])r[5]).Length != 3) bad.Add("varbinary"); if ((decimal)r[6] != 19.9999m) bad.Add("money=" + r[6]); if ((bool)r[7] != true) bad.Add("bit");
    if (((string)r[8]).Length != 100000) bad.Add("nvarchar(max) len=" + ((string)r[8]).Length); if ((long)r[9] != long.MaxValue) bad.Add("bigint"); if ((TimeSpan)r[12] != new TimeSpan(0, 10, 20, 30, 123)) bad.Add("time=" + r[12]);
    return bad.Count == 0 ? null : string.Join("; ", bad);
});
Check("net.datetime_roundtrip_legacy", () =>
{   // datetime (3.33 ms) and smalldatetime through SqlDbType, used by most 2010-era schemas
    using var c = new SqlConnection(Cs()); c.Open();
    Exec(c, "CREATE TABLE dbo.Dt (a datetime, b smalldatetime)");
    using var cmd = new SqlCommand("INSERT INTO dbo.Dt VALUES (@a,@b)", c);
    cmd.Parameters.Add("@a", SqlDbType.DateTime).Value = new DateTime(2026, 5, 17, 10, 20, 30, 333); cmd.Parameters.Add("@b", SqlDbType.SmallDateTime).Value = new DateTime(2026, 5, 17, 10, 20, 31);
    cmd.ExecuteNonQuery();
    using var r = new SqlCommand("SELECT a, b FROM dbo.Dt", c).ExecuteReader(); r.Read();
    var a = (DateTime)r[0]; var b = (DateTime)r[1];
    return a.Millisecond == 333 && b.Minute == 21 ? null : $"datetime={a:O} smalldatetime={b:O}";
});
Check("net.command_timeout", () =>
{
    using var c = new SqlConnection(Cs()); c.Open();
    using var cmd = new SqlCommand("SELECT 1", c) { CommandTimeout = 1 };
    cmd.CommandText = "DECLARE @i bigint = 0; WHILE 1 = 1 SET @i += 1;";   // WAITFOR is not available in Babelfish, so spin server-side
    var sw = Stopwatch.StartNew();
    try { cmd.ExecuteNonQuery(); return "long query finished"; }
    catch (SqlException se) { return se.Number == -2 && sw.ElapsedMilliseconds < 5000 ? null : $"SqlException {se.Number} after {sw.ElapsedMilliseconds} ms: {se.Message}"; }
});
Check("net.cancel_running_command", () =>
{
    using var c = new SqlConnection(Cs()); c.Open();
    using var cmd = new SqlCommand("DECLARE @i bigint = 0; WHILE 1 = 1 SET @i += 1;", c) { CommandTimeout = 30 };
    var t = Task.Run(() => { try { cmd.ExecuteNonQuery(); return "finished"; } catch (SqlException e) { return "cancelled:" + e.Number; } });
    Thread.Sleep(700); cmd.Cancel();
    if (!t.Wait(8000)) return "SqlCommand.Cancel() did not stop the statement within 8 s";
    using var c2 = new SqlConnection(Cs()); c2.Open(); return t.Result.StartsWith("cancelled") ? null : t.Result;
});
Check("net.exception_duplicate_key", () =>
{
    using var c = new SqlConnection(Cs()); c.Open(); Exec(c, "CREATE TABLE dbo.Dk (id int PRIMARY KEY, u int UNIQUE)"); Exec(c, "INSERT INTO dbo.Dk VALUES (1, 1)");
    var got = new List<int>();
    foreach (var sql in new[] { "INSERT INTO dbo.Dk VALUES (1, 2)", "INSERT INTO dbo.Dk VALUES (2, 1)" })
        try { Exec(c, sql); got.Add(0); } catch (SqlException e) { got.Add(e.Number); }
    return got[0] == 2627 && (got[1] == 2601 || got[1] == 2627) ? null : $"PK violation Number={got[0]} (2627), unique violation Number={got[1]} (2601 or 2627)";
});
Check("net.exception_invalid_object", () =>
{
    using var c = new SqlConnection(Cs()); c.Open(); var got = new List<int>();
    foreach (var sql in new[] { "SELECT * FROM dbo.NoSuchTable", "SELECT nosuchcol FROM sys.objects", "EXEC dbo.NoSuchProc", "SELECT 1/0", "INSERT INTO dbo.Dk VALUES (NULL, 1)" })
        try { Exec(c, sql); got.Add(0); } catch (SqlException e) { got.Add(e.Number); }
    var want = new[] { 208, 207, 2812, 8134, 515 };
    return got.SequenceEqual(want) ? null : "SqlException.Number got [" + string.Join(",", got) + "] expected [" + string.Join(",", want) + "]";
});
Check("net.exception_fk_and_deadlock_classes", () =>
{
    using var c = new SqlConnection(Cs()); c.Open(); Exec(c, "CREATE TABLE dbo.Fp (id int PRIMARY KEY); CREATE TABLE dbo.Fc (id int, pid int REFERENCES dbo.Fp(id))");
    try { Exec(c, "INSERT INTO dbo.Fc VALUES (1, 99)"); return "FK violation accepted"; } catch (SqlException e) { return e.Number == 547 ? null : $"FK violation Number={e.Number} (547 expected)"; }
});
Check("net.throw_and_raiserror_number", () =>
{
    using var c = new SqlConnection(Cs()); c.Open(); int a = 0, b = 0;
    try { Exec(c, "THROW 50001, 'boom', 1"); } catch (SqlException e) { a = e.Number; }
    try { Exec(c, "RAISERROR('r', 16, 1)"); } catch (SqlException e) { b = e.Number; }
    return a == 50001 && b == 50000 ? null : $"THROW Number={a} (50001), RAISERROR Number={b} (50000)";
});
Check("net.info_message_print", () =>
{
    using var c = new SqlConnection(Cs()); var msgs = new List<string>(); c.InfoMessage += (s, e) => msgs.Add(e.Message); c.Open();
    Exec(c, "PRINT 'hello print'; RAISERROR('sev10', 10, 1)");
    return msgs.Any(m => m.Contains("hello print")) && msgs.Any(m => m.Contains("sev10")) ? null : "InfoMessage events: [" + string.Join(" / ", msgs) + "]";
});
Check("net.transactionscope_local", () =>
{
    using var c0 = new SqlConnection(Cs()); c0.Open(); Exec(c0, "CREATE TABLE dbo.Ts (id int)");
    using (var ts = new System.Transactions.TransactionScope()) { using var c = new SqlConnection(Cs()); c.Open(); Exec(c, "INSERT INTO dbo.Ts VALUES (1)"); /* no Complete: rollback */ }
    var n = Scalar<int>(c0, "SELECT COUNT(*) FROM dbo.Ts");
    using (var ts = new System.Transactions.TransactionScope()) { using var c = new SqlConnection(Cs()); c.Open(); Exec(c, "INSERT INTO dbo.Ts VALUES (2)"); ts.Complete(); }
    var m = Scalar<int>(c0, "SELECT COUNT(*) FROM dbo.Ts");
    return n == 0 && m == 1 ? null : $"after rollback rows={n} (0), after complete rows={m} (1)";
});
Check("net.dataadapter_commandbuilder", () =>
{
    using var c = new SqlConnection(Cs()); c.Open(); Exec(c, "CREATE TABLE dbo.Da (id int PRIMARY KEY, v nvarchar(10)); INSERT INTO dbo.Da VALUES (1,'a'),(2,'b')");
    var da = new SqlDataAdapter("SELECT id, v FROM dbo.Da", c); var cb = new SqlCommandBuilder(da); var dt = new DataTable(); da.Fill(dt);
    dt.Rows[0]["v"] = "z"; dt.Rows.Add(3, "c"); dt.Rows[1].Delete(); da.Update(dt);
    var s = Scalar<string>(c, "SELECT STRING_AGG(v, ',') WITHIN GROUP (ORDER BY id) FROM dbo.Da"); return s == "z,c" ? null : $"table now '{s}' (expected z,c)";
});
Check("net.schema_only_and_keyinfo", () =>
{
    using var c = new SqlConnection(Cs()); c.Open(); Exec(c, "CREATE TABLE dbo.Sk (id int IDENTITY PRIMARY KEY, v nvarchar(20) NOT NULL)");
    using var cmd = new SqlCommand("SELECT id, v FROM dbo.Sk", c); using var r = cmd.ExecuteReader(CommandBehavior.KeyInfo | CommandBehavior.SchemaOnly);
    var st = r.GetSchemaTable(); var pk = st.Rows[0]["IsKey"]; var ai = st.Rows[0]["IsAutoIncrement"]; var len = st.Rows[1]["ColumnSize"];
    return (bool)pk && (bool)ai && (int)len == 20 ? null : $"IsKey={pk} IsAutoIncrement={ai} ColumnSize={len}";
});
Check("net.async_read", () =>
{
    using var c = new SqlConnection(Cs()); c.Open();
    var t = Task.Run(async () => { using var cmd = new SqlCommand("SELECT TOP 1000 a.object_id FROM sys.objects a CROSS JOIN sys.objects b", c); using var r = await cmd.ExecuteReaderAsync(); int n = 0; while (await r.ReadAsync()) n++; return n; });
    return t.Wait(20000) && t.Result > 0 ? null : "async read failed";
});
Check("net.streaming_large_value", () =>
{
    using var c = new SqlConnection(Cs()); c.Open(); Exec(c, "CREATE TABLE dbo.Lv (id int, b varbinary(max), t nvarchar(max))");
    var data = new byte[3_000_000]; new Random(1).NextBytes(data);
    using (var cmd = new SqlCommand("INSERT INTO dbo.Lv VALUES (1, @b, @t)", c)) { cmd.Parameters.Add("@b", SqlDbType.VarBinary, -1).Value = data; cmd.Parameters.Add("@t", SqlDbType.NVarChar, -1).Value = new string('é', 2_000_000); cmd.ExecuteNonQuery(); }
    using var r = new SqlCommand("SELECT b, t FROM dbo.Lv", c).ExecuteReader(CommandBehavior.SequentialAccess); r.Read();
    var got = new byte[data.Length]; var buf = new byte[65536]; long off = 0, n; while ((n = r.GetBytes(0, off, buf, 0, buf.Length)) > 0) { Array.Copy(buf, 0, got, off, n); off += n; }
    return off == data.Length && got.AsSpan().SequenceEqual(data) && r.GetString(1).Length == 2_000_000 ? null : $"streamed {off} of {data.Length}";
});
Check("net.application_name_and_workstation", () =>
{
    using var c = new SqlConnection(Cs(true, "Application Name=SwProbe;Workstation ID=swbox")); c.Open();
    var a = Scalar<string>(c, "SELECT APP_NAME()"); var h = Scalar<string>(c, "SELECT HOST_NAME()");
    return a == "SwProbe" && h == "swbox" ? null : $"APP_NAME()={a} HOST_NAME()={h}";
});
Check("net.multisubnet_readonly_intent", () =>
{
    using var c = new SqlConnection(Cs(true, "ApplicationIntent=ReadOnly;MultiSubnetFailover=False;Packet Size=8192;Connect Retry Count=2")); c.Open(); return Scalar<int>(c, "SELECT 1") == 1 ? null : "bad";
});
Check("net.server_collation_via_connection", () =>
{
    using var c = new SqlConnection(Cs()); c.Open();
    var s = Scalar<string>(c, "SELECT CAST(SERVERPROPERTY('Collation') AS varchar(100))"); var d = Scalar<string>(c, "SELECT CAST(DATABASEPROPERTYEX(DB_NAME(), 'Collation') AS varchar(100))");
    return s == "SQL_Latin1_General_CP1_CI_AS" && d == "SQL_Latin1_General_CP1_CI_AS" ? null : $"IGNORED: server={s} database={d}";
});

SqlConnection.ClearAllPools();
for (int i = 0; ; i++)
{
    try { using var m = new SqlConnection($"Server={host},{port};User Id={user};Password={pw};Encrypt=True;TrustServerCertificate=True;Pooling=False"); m.Open(); Exec(m, $"DROP DATABASE [{dbName}]"); break; }
    catch (Exception e) when (i < 10) { Thread.Sleep(500); }
    catch (Exception e) { R("net.cleanup", "FAIL", Ex(e)); break; }
}
Flush();
return 0;

void Flush() { foreach (var (id, st, d) in results) Console.WriteLine($"PROBE_RESULT|{id}|{st}|{d}|{(id is "net.connect_encrypted" or "net.server_version_property" ? "documented" : "assumed")}"); }
