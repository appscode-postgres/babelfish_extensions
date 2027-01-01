using System.Data;
using Microsoft.Data.SqlClient;
var cs = Environment.GetEnvironmentVariable("CS")!;
var only = args.Length > 0 ? args[0] : null;
int fails = 0;
void Run(string name, Action<SqlConnection> a)
{
    if (only != null && only != name) return;
    try { using var c = new SqlConnection(cs); c.Open(); a(c); Console.WriteLine($"ok   {name}"); }
    catch (Exception e) { fails++; Console.WriteLine($"FAIL {name}: {e.GetType().Name}: {e.Message}"); }
}
void X(SqlConnection c, string sql, SqlTransaction t = null) { using var m = new SqlCommand(sql, c, t); m.ExecuteNonQuery(); }
T S<T>(SqlConnection c, string sql, SqlTransaction t = null) { using var m = new SqlCommand(sql, c, t); var o = m.ExecuteScalar(); return (T)Convert.ChangeType(o, typeof(T)); }
void Eq(object a, object b, string w) { if (!Equals(a, b)) throw new Exception($"{w}: expected {b} got {a}"); }
DataTable Dt(params (string, Type)[] cols) { var d = new DataTable(); foreach (var (n, t) in cols) d.Columns.Add(n, t); return d; }

Run("simple", c => {
    X(c, "DROP TABLE IF EXISTS bc1; CREATE TABLE bc1 (Id int NOT NULL, Name nvarchar(50), D datetime2)");
    var d = Dt(("Id", typeof(int)), ("Name", typeof(string)), ("D", typeof(DateTime)));
    d.Rows.Add(1, "a", DateTime.Now); d.Rows.Add(2, null, DBNull.Value);
    using var b = new SqlBulkCopy(c) { DestinationTableName = "bc1" }; b.WriteToServer(d);
    Eq(S<int>(c, "select count(*) from bc1"), 2, "count");
});
Run("mapped", c => {
    X(c, "DROP TABLE IF EXISTS bc2; CREATE TABLE bc2 (Id int NOT NULL, Name nvarchar(50), D datetime2)");
    var d = Dt(("Id", typeof(int)), ("Name", typeof(string)), ("D", typeof(DateTime)));
    d.Rows.Add(1, "a", DateTime.Now);
    using var b = new SqlBulkCopy(c) { DestinationTableName = "bc2" };
    foreach (DataColumn col in d.Columns) b.ColumnMappings.Add(col.ColumnName, col.ColumnName);
    b.WriteToServer(d); Eq(S<int>(c, "select count(*) from bc2"), 1, "count");
});
Run("bracketed", c => {
    X(c, "DROP TABLE IF EXISTS [dbo].[bc 3]; CREATE TABLE [dbo].[bc 3] ([Id] int, [Na,me] nvarchar(50), [Mixed Case] int, [a]]b] int)");
    var d = Dt(("Id", typeof(int)), ("Na,me", typeof(string)), ("Mixed Case", typeof(int)), ("a]b", typeof(int)));
    d.Rows.Add(1, "a", 2, 3);
    using var b = new SqlBulkCopy(c) { DestinationTableName = "[dbo].[bc 3]" };
    foreach (DataColumn col in d.Columns) b.ColumnMappings.Add(col.ColumnName, col.ColumnName);
    b.WriteToServer(d); Eq(S<int>(c, "select count(*) from [bc 3]"), 1, "count");
});
Run("ordinalmap", c => {
    X(c, "DROP TABLE IF EXISTS bc4; CREATE TABLE bc4 (a int, b int, c int)");
    var d = Dt(("x", typeof(int)), ("y", typeof(int))); d.Rows.Add(1, 2);
    using var b = new SqlBulkCopy(c) { DestinationTableName = "bc4" };
    b.ColumnMappings.Add(0, 2); b.ColumnMappings.Add("y", "a"); b.WriteToServer(d);
    Eq(S<int>(c, "select c from bc4"), 1, "c"); Eq(S<int>(c, "select a from bc4"), 2, "a");
});
Run("identity", c => {
    X(c, "DROP TABLE IF EXISTS bc5; CREATE TABLE bc5 (Id int IDENTITY(1,1) PRIMARY KEY, Name nvarchar(20))");
    var d = Dt(("Id", typeof(int)), ("Name", typeof(string))); d.Rows.Add(10, "x"); d.Rows.Add(20, "y");
    using (var b = new SqlBulkCopy(c, SqlBulkCopyOptions.KeepIdentity, null) { DestinationTableName = "bc5" }) b.WriteToServer(d);
    Eq(S<int>(c, "select max(Id) from bc5"), 20, "max");
    var e = Dt(("Name", typeof(string))); e.Rows.Add("z");
    using (var b = new SqlBulkCopy(c) { DestinationTableName = "bc5" }) { b.ColumnMappings.Add("Name", "Name"); b.WriteToServer(e); }
    Eq(S<int>(c, "select count(*) from bc5"), 3, "count");
});
Run("computed_defaults_nulls", c => {
    X(c, "DROP TABLE IF EXISTS bc6; CREATE TABLE bc6 (a int, b int, s AS a+b, d int DEFAULT 7, n nvarchar(10) NULL)");
    var d = Dt(("a", typeof(int)), ("b", typeof(int)), ("n", typeof(string))); d.Rows.Add(1, 2, DBNull.Value);
    using var b = new SqlBulkCopy(c) { DestinationTableName = "bc6" };
    foreach (var n in new[] { "a", "b", "n" }) b.ColumnMappings.Add(n, n);
    b.WriteToServer(d);
    Eq(S<int>(c, "select s from bc6"), 3, "computed"); Eq(S<int>(c, "select d from bc6"), 7, "default");
});
Run("types", c => {
    X(c, @"DROP TABLE IF EXISTS bc7; CREATE TABLE bc7 (i int, bi bigint, si smallint, ti tinyint, bt bit, de decimal(18,4), nu numeric(10,2), f float, r real, m money, sm smallmoney,
      c char(5), vc varchar(20), nc nchar(5), nv nvarchar(20), nvm nvarchar(max), vbm varbinary(max), vb varbinary(10), g uniqueidentifier, dt datetime, sdt smalldatetime, d2 date, t time, dt2 datetime2(3), dto datetimeoffset)");
    var d = Dt(("i", typeof(int)), ("bi", typeof(long)), ("si", typeof(short)), ("ti", typeof(byte)), ("bt", typeof(bool)), ("de", typeof(decimal)), ("nu", typeof(decimal)), ("f", typeof(double)), ("r", typeof(float)),
      ("m", typeof(decimal)), ("sm", typeof(decimal)), ("c", typeof(string)), ("vc", typeof(string)), ("nc", typeof(string)), ("nv", typeof(string)), ("nvm", typeof(string)), ("vbm", typeof(byte[])), ("vb", typeof(byte[])),
      ("g", typeof(Guid)), ("dt", typeof(DateTime)), ("sdt", typeof(DateTime)), ("d2", typeof(DateTime)), ("t", typeof(TimeSpan)), ("dt2", typeof(DateTime)), ("dto", typeof(DateTimeOffset)));
    d.Rows.Add(1, 2L, (short)3, (byte)4, true, 1.2345m, 2.5m, 1.5, 2.5f, 3.25m, 1.5m, "abc", "vc", "nc", "ünï", new string('x', 5000), new byte[20000], new byte[] { 1, 2 },
      Guid.NewGuid(), new DateTime(2020, 1, 2, 3, 4, 5), new DateTime(2020, 1, 2, 3, 4, 0), new DateTime(2020, 1, 2), new TimeSpan(1, 2, 3), new DateTime(2020, 1, 2, 3, 4, 5, 678), DateTimeOffset.Now);
    d.Rows.Add(DBNull.Value, DBNull.Value, DBNull.Value, DBNull.Value, DBNull.Value, DBNull.Value, DBNull.Value, DBNull.Value, DBNull.Value, DBNull.Value, DBNull.Value, DBNull.Value, DBNull.Value, DBNull.Value, DBNull.Value, DBNull.Value, DBNull.Value, DBNull.Value, DBNull.Value, DBNull.Value, DBNull.Value, DBNull.Value, DBNull.Value, DBNull.Value, DBNull.Value);
    using var b = new SqlBulkCopy(c) { DestinationTableName = "bc7" }; b.WriteToServer(d);
    Eq(S<int>(c, "select count(*) from bc7"), 2, "count"); Eq(S<int>(c, "select len(nvm) from bc7 where i=1"), 5000, "len"); Eq(S<int>(c, "select datalength(vbm) from bc7 where i=1"), 20000, "vb");
});
Run("temp", c => {
    X(c, "CREATE TABLE #t (a int, b nvarchar(10))");
    var d = Dt(("a", typeof(int)), ("b", typeof(string))); d.Rows.Add(1, "q");
    using var b = new SqlBulkCopy(c) { DestinationTableName = "#t" }; b.WriteToServer(d);
    Eq(S<int>(c, "select count(*) from #t"), 1, "count");
});
Run("qualified", c => {
    X(c, "DROP TABLE IF EXISTS dbo.bc8; CREATE TABLE dbo.bc8 (a int)");
    var db = S<string>(c, "select db_name()");
    var d = Dt(("a", typeof(int))); d.Rows.Add(1);
    using (var b = new SqlBulkCopy(c) { DestinationTableName = "dbo.bc8" }) b.WriteToServer(d);
    using (var b = new SqlBulkCopy(c) { DestinationTableName = $"{db}.dbo.bc8" }) b.WriteToServer(d);
    using (var b = new SqlBulkCopy(c) { DestinationTableName = $"[{db}].[dbo].[bc8]" }) b.WriteToServer(d);
    Eq(S<int>(c, "select count(*) from dbo.bc8"), 3, "count");
});
Run("triggers_constraints", c => {
    X(c, "DROP TABLE IF EXISTS bc9; DROP TABLE IF EXISTS bc9log; CREATE TABLE bc9log (n int); CREATE TABLE bc9 (a int CHECK (a > 0))");
    X(c, "CREATE TRIGGER bc9t ON bc9 AFTER INSERT AS INSERT INTO bc9log SELECT COUNT(*) FROM inserted");
    var d = Dt(("a", typeof(int))); d.Rows.Add(1); d.Rows.Add(2);
    using (var b = new SqlBulkCopy(c, SqlBulkCopyOptions.FireTriggers | SqlBulkCopyOptions.CheckConstraints, null) { DestinationTableName = "bc9" }) b.WriteToServer(d);
    Eq(S<int>(c, "select count(*) from bc9log"), 1, "trigger");
    var e = Dt(("a", typeof(int))); e.Rows.Add(-1);
    try { using var b = new SqlBulkCopy(c, SqlBulkCopyOptions.CheckConstraints, null) { DestinationTableName = "bc9" }; b.WriteToServer(e); throw new Exception("constraint not enforced"); }
    catch (SqlException) { }
});
Run("transaction_batches", c => {
    X(c, "DROP TABLE IF EXISTS bc10; CREATE TABLE bc10 (a int)");
    var d = Dt(("a", typeof(int))); for (int i = 0; i < 2500; i++) d.Rows.Add(i);
    using (var t = c.BeginTransaction()) { using (var b = new SqlBulkCopy(c, SqlBulkCopyOptions.Default, t) { DestinationTableName = "bc10", BatchSize = 1000 }) b.WriteToServer(d); t.Rollback(); }
    Eq(S<int>(c, "select count(*) from bc10"), 0, "rolled back");
    using (var t = c.BeginTransaction()) { using (var b = new SqlBulkCopy(c, SqlBulkCopyOptions.Default, t) { DestinationTableName = "bc10", BatchSize = 1000 }) b.WriteToServer(d); t.Commit(); }
    Eq(S<int>(c, "select count(*) from bc10"), 2500, "committed");
});
Run("async_reader", c => {
    X(c, "DROP TABLE IF EXISTS bc11; CREATE TABLE bc11 (a int, b nvarchar(10)); DROP TABLE IF EXISTS bc11s; CREATE TABLE bc11s (a int, b nvarchar(10)); INSERT bc11s VALUES (1,'x'),(2,NULL)");
    using var m = new SqlCommand("select a,b from bc11s", c); using var r = m.ExecuteReader();
    using var b = new SqlBulkCopy(cs) { DestinationTableName = "bc11" };
    b.WriteToServerAsync(r).GetAwaiter().GetResult(); r.Close();
    Eq(S<int>(c, "select count(*) from bc11"), 2, "count");
});

foreach (var (cname, ctype, val) in new (string, string, object)[] { ("m","money",1.5m), ("sm","smallmoney",1.5m), ("r","real",1.5f), ("x","int",1), ("t","time(7)",new TimeSpan(1,2,3)), ("dto","datetimeoffset(7)",DateTimeOffset.Now), ("f","float",1.5), ("de","decimal(18,4)",1.5m), ("c","char(5)","abc") })
  Run("col_"+cname, c => {
    X(c, $"DROP TABLE IF EXISTS bcv; CREATE TABLE bcv (a int, [{cname}] {ctype})");
    var d = new DataTable(); d.Columns.Add("a", typeof(int)); d.Columns.Add(cname, val.GetType()); d.Rows.Add(1, val);
    using var b = new SqlBulkCopy(c) { DestinationTableName = "bcv" }; b.WriteToServer(d);
  });

Run("txscope_one", c => {
    X(c, "DROP TABLE IF EXISTS ts1; CREATE TABLE ts1 (a int)");
    using var scope = new System.Transactions.TransactionScope();
    using var c2 = new SqlConnection(cs); c2.Open(); X(c2, "INSERT ts1 VALUES (1)"); scope.Complete();
});
Run("txscope_two", c => {
    X(c, "DROP TABLE IF EXISTS ts2; CREATE TABLE ts2 (a int)");
    using var scope = new System.Transactions.TransactionScope();
    using (var c2 = new SqlConnection(cs)) { c2.Open(); X(c2, "INSERT ts2 VALUES (1)"); }
    using (var c3 = new SqlConnection(cs)) { c3.Open(); X(c3, "INSERT ts2 VALUES (2)"); }
    scope.Complete();
});
Run("pooled_reset_in_txscope", c => {
    // a connection that is handed on inside the transaction it is enlisted in (RESETCONSKIPTRAN) must
    // not show the SET options its previous user left behind, and must keep the transaction
    X(c, "DROP TABLE IF EXISTS ts4; CREATE TABLE ts4 (a int)");
    using (var scope = new System.Transactions.TransactionScope())
    {
        using (var c2 = new SqlConnection(cs)) { c2.Open(); X(c2, "SET DATEFIRST 3"); X(c2, "INSERT ts4 VALUES (1)"); }
        using (var c3 = new SqlConnection(cs))
        {
            c3.Open();
            using var m = new SqlCommand("SELECT CAST(@@DATEFIRST AS int)", c3);
            int df = (int)m.ExecuteScalar();
            if (df != 7) throw new Exception("SET DATEFIRST of the previous user is visible: " + df);
            X(c3, "INSERT ts4 VALUES (2)");
        }
        scope.Complete();
    }
    using var n = new SqlCommand("SELECT COUNT(*) FROM ts4", c);
    if ((int)n.ExecuteScalar() != 2) throw new Exception("the transaction did not keep both inserts");
});
Run("pooled_reset_keeps_transaction", c => {
    // the transaction of the scope must survive the reset: a rollback undoes the insert
    X(c, "DROP TABLE IF EXISTS ts3; CREATE TABLE ts3 (a int)");
    using (var scope = new System.Transactions.TransactionScope())
    {
        using (var c1 = new SqlConnection(cs)) { c1.Open(); X(c1, "INSERT ts3 VALUES (1)"); }
        using (var c2 = new SqlConnection(cs)) { c2.Open(); X(c2, "INSERT ts3 VALUES (2)"); }
    }
    using var m = new SqlCommand("SELECT COUNT(*) FROM ts3", c);
    if ((int)m.ExecuteScalar() != 0) throw new Exception("rollback of the scope did not undo the inserts");
});
Console.WriteLine(fails == 0 ? "ALL OK" : $"{fails} FAILED");
