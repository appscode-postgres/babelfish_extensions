/*
 * A client that cancels a running request (Statement.setQueryTimeout and
 * Statement.cancel in the JDBC driver, CommandTimeout in SqlClient) sends a TDS
 * attention packet. The server has to notice it while the statement runs, stop
 * the statement, acknowledge with DONE(ATTN), keep an open transaction open
 * (unless XACT_ABORT is ON), never run a CATCH block for it, and leave the
 * connection usable. Output is deterministic: elapsed times are only compared
 * against a generous bound.
 */

package com.sqlsamples;

import org.apache.logging.log4j.Logger;
import java.io.*;
import java.sql.*;
import java.util.*;
import java.util.concurrent.*;

import static com.sqlsamples.Config.*;
import static com.sqlsamples.Statistics.curr_exec_time;

public class BabelAttentionTest {
    /*
     * The server sends a DONE token for every statement a T-SQL loop runs, which
     * keeps this driver's reader so busy that its timeout timer never gets to
     * send the attention. Loops are covered by the SqlClient based test in the
     * report; here the statement that runs long is a single plain query.
     */
    private static final String LONGQ = "SELECT count(*) FROM sys.columns a, sys.columns b, sys.columns c, sys.columns d";
    /* the attention must be acknowledged well inside this, the old server needed 6 s or never */
    private static final long LIMIT_MS = 3000;

    private static Connection connect() throws SQLException {
        String cs = createSQLServerConnectionString(properties.getProperty("URL"),
                properties.getProperty("tsql_port"), properties.getProperty("databaseName"),
                properties.getProperty("user"), properties.getProperty("password"));
        return DriverManager.getConnection(cs);
    }

    private static int scalar(Connection c, String sql) throws SQLException {
        try (Statement s = c.createStatement(); ResultSet r = s.executeQuery(sql)) {
            r.next();
            return r.getInt(1);
        }
    }

    /* run sql with a 1 second query timeout; report whether it was cancelled promptly */
    private static String timed(Connection c, String sql) {
        long t0 = System.nanoTime();
        try (Statement s = c.createStatement()) {
            s.setQueryTimeout(1);
            s.execute(sql);
            return "finished";
        } catch (SQLException e) {
            long ms = (System.nanoTime() - t0) / 1000000;
            boolean timeout = e.getMessage() != null && e.getMessage().toLowerCase().contains("timeout")
                    || e.getMessage() != null && e.getMessage().toLowerCase().contains("timed out");
            return (timeout ? "timeout" : "error: " + e.getMessage()) + (ms < LIMIT_MS ? ", prompt" : ", slow (" + ms + " ms)");
        }
    }

    private static void line(BufferedWriter bw, String s) throws IOException {
        bw.write(s);
        bw.newLine();
    }

    private static void run(Connection c, String... sql) throws SQLException {
        try (Statement s = c.createStatement()) {
            for (String q : sql) s.execute(q);
        }
    }

    private static final String W = "WAITFOR DELAY '00:00:10'";
    private static final String BEGIN = "BEGIN TRAN; INSERT INTO %t VALUES (1, 'tran')";

    /* what is cancelled, and optionally how the transaction starts; %t is a table of the case's own */
    private static final String[][] XACT_ABORT_CASES = {
        {W}, {LONGQ}, {"BEGIN TRY " + W + " END TRY BEGIN CATCH INSERT INTO %t VALUES (3, 'caught') END CATCH"},
        {"BEGIN TRY SELECT 1/0 END TRY BEGIN CATCH " + W + " END CATCH"},
        {"EXEC babel_attn_try"}, {"EXEC babel_attn_on"}, {"EXEC babel_attn_off"}, {"EXEC babel_attn_on_only; " + W},
        {"EXEC('EXEC(''" + W.replace("'", "''''") + "'')')"},
        {"EXEC sp_executesql N'INSERT INTO %t VALUES (2, ''text''); WAITFOR DELAY ''00:00:10'''"},
        {"INSERT INTO %t EXEC babel_attn_rows"},
        {"UPDATE babel_attn_lock SET id = 2"}, {"SELECT * FROM babel_attn_lock WITH (UPDLOCK)"},
        {"DECLARE c CURSOR GLOBAL FOR SELECT 1; OPEN c; FETCH c; " + W},
        {"DECLARE c CURSOR GLOBAL STATIC FOR " + LONGQ + "; OPEN c; FETCH c"},
        {"INSERT INTO %t_trg VALUES (1)"}, {"INSERT INTO %t_trg_off VALUES (1)"},
        {W, "BEGIN TRAN; INSERT INTO %t VALUES (1, 'tran'); BEGIN TRAN; INSERT INTO %t VALUES (2, 'tran')"},
        {W, "BEGIN TRAN; INSERT INTO %t VALUES (1, 'tran'); SAVE TRAN s; INSERT INTO %t VALUES (2, 'tran')"},
        {W, "SET IMPLICIT_TRANSACTIONS ON; INSERT INTO %t VALUES (1, 'tran')"},
        {W, "INSERT INTO %t VALUES (1, 'none')"},
    };

    private static String xactAbort(int n, boolean on) throws Exception {
        String t = "babel_attn_x" + n + (on ? "_on" : "_off"), r;
        String sql = XACT_ABORT_CASES[n][0].replace("%t", t);
        String begin = (XACT_ABORT_CASES[n].length > 1 ? XACT_ABORT_CASES[n][1] : BEGIN).replace("%t", t);
        try (Connection c = connect(); Connection other = connect()) {
            run(c, "CREATE TABLE " + t + " (id INT, note VARCHAR(20))");
            if (sql.contains("_trg"))
                run(c, "CREATE TABLE " + t + "_trg (id INT)", "CREATE TABLE " + t + "_trg_off (id INT)",
                        "CREATE TRIGGER " + t + "_a ON " + t + "_trg AFTER INSERT AS " + W,
                        "CREATE TRIGGER " + t + "_b ON " + t + "_trg_off AFTER INSERT AS SET XACT_ABORT OFF; " + W);
            run(c, "CREATE TABLE #before (id INT); INSERT INTO #before VALUES (1)", "SET XACT_ABORT " + (on ? "ON" : "OFF"),
                    begin, "INSERT INTO #before VALUES (2)", "CREATE TABLE #during (id INT)");
            r = timed(c, sql);
            r += ", @@TRANCOUNT " + scalar(c, "SELECT @@TRANCOUNT") + ", rows " + scalar(c, "SELECT COUNT(*) FROM " + t)
                    + ", #before " + scalar(c, "SELECT COUNT(*) FROM #before")
                    + ", #during " + scalar(c, "SELECT CASE WHEN OBJECT_ID('tempdb..#during') IS NULL THEN 0 ELSE 1 END")
                    + ", setting " + scalar(c, "SELECT CASE WHEN @@OPTIONS & 16384 = 0 THEN 0 ELSE 1 END");
            run(c, "WHILE @@TRANCOUNT > 0 COMMIT", "SET IMPLICIT_TRANSACTIONS OFF");
            r += ", committed " + scalar(other, "SELECT COUNT(*) FROM " + t);
            if (sql.contains("_trg")) run(c, "DROP TABLE " + t + "_trg", "DROP TABLE " + t + "_trg_off");
            run(c, "DROP TABLE " + t);
        }
        return (on ? "ON  " : "OFF ") + XACT_ABORT_CASES[n][0] + (XACT_ABORT_CASES[n].length > 1 ? " after " + begin : "") + ": " + r;
    }

    /* with XACT_ABORT ON at the moment of the cancel the whole transaction goes, and with OFF it stays */
    private static void xactAbortCases(Connection c, BufferedWriter bw) throws Exception {
        run(c, "CREATE TABLE babel_attn_lock (id INT)", "INSERT INTO babel_attn_lock VALUES (1)",
                "CREATE PROCEDURE babel_attn_try AS BEGIN TRY " + W + " END TRY BEGIN CATCH SELECT 'caught' END CATCH",
                "CREATE PROCEDURE babel_attn_on AS SET XACT_ABORT ON; EXEC babel_attn_try",
                "CREATE PROCEDURE babel_attn_off AS SET XACT_ABORT OFF; " + W,
                "CREATE PROCEDURE babel_attn_on_only AS SET XACT_ABORT ON",
                "CREATE PROCEDURE babel_attn_rows AS SELECT 1, 'row'; " + W);
        ExecutorService pool = Executors.newFixedThreadPool(6);
        try (Connection locker = connect()) {
            run(locker, "BEGIN TRAN; UPDATE babel_attn_lock SET id = 3");
            List<Future<String>> lines = new ArrayList<>();
            for (int i = 0; i < XACT_ABORT_CASES.length; i++) {
                final int n = i;
                lines.add(pool.submit(() -> xactAbort(n, true)));
                lines.add(pool.submit(() -> xactAbort(n, false)));
            }
            for (Future<String> l : lines) line(bw, l.get());
            run(locker, "ROLLBACK");
        } finally { pool.shutdownNow(); }
        run(c, "DROP PROCEDURE babel_attn_try, babel_attn_on, babel_attn_off, babel_attn_on_only, babel_attn_rows", "DROP TABLE babel_attn_lock");
    }

    public static void runTest(BufferedWriter bw, Logger logger) {
        long start = System.nanoTime();
        try (Connection c = connect()) {
            try (Statement s = c.createStatement()) {
                s.execute("DROP TABLE IF EXISTS babel_attn_t");
                s.execute("CREATE TABLE babel_attn_t (id INT, note VARCHAR(20))");
            }

            line(bw, "plain query: " + timed(c, LONGQ));
            line(bw, "connection usable afterwards: " + (scalar(c, "SELECT 1") == 1));

            /* open transaction survives the attention when XACT_ABORT is OFF */
            try (Statement s = c.createStatement()) {
                s.execute("BEGIN TRAN; INSERT INTO babel_attn_t VALUES (1, 'before')");
            }
            line(bw, "in transaction: " + timed(c, LONGQ));
            line(bw, "@@TRANCOUNT afterwards: " + scalar(c, "SELECT @@TRANCOUNT"));
            line(bw, "row still there: " + scalar(c, "SELECT count(*) FROM babel_attn_t WHERE id = 1"));
            try (Statement s = c.createStatement()) {
                s.execute("ROLLBACK");
            }

            /* XACT_ABORT ON rolls it back */
            try (Statement s = c.createStatement()) {
                s.execute("SET XACT_ABORT ON; BEGIN TRAN; INSERT INTO babel_attn_t VALUES (2, 'before')");
            }
            line(bw, "in transaction, XACT_ABORT ON: " + timed(c, LONGQ));
            line(bw, "@@TRANCOUNT afterwards: " + scalar(c, "SELECT @@TRANCOUNT"));
            line(bw, "row still there: " + scalar(c, "SELECT count(*) FROM babel_attn_t WHERE id = 2"));
            try (Statement s = c.createStatement()) {
                s.execute("SET XACT_ABORT OFF");
            }

            /* CATCH must not run, in the same batch or in a called procedure */
            line(bw, "TRY/CATCH: " + timed(c, "BEGIN TRY " + LONGQ + "; END TRY BEGIN CATCH INSERT INTO babel_attn_t VALUES (3, 'caught') END CATCH"));
            line(bw, "CATCH ran: " + scalar(c, "SELECT count(*) FROM babel_attn_t WHERE id = 3"));

            /* Statement.cancel() from another thread */
            try (Statement s = c.createStatement()) {
                final Statement running = s;
                Thread t = new Thread(() -> {
                    try { Thread.sleep(700); running.cancel(); } catch (Exception e) { /* reported below */ }
                });
                long t0 = System.nanoTime();
                t.start();
                String r;
                try { s.execute(LONGQ); r = "finished"; } catch (SQLException e) { r = "cancelled"; }
                long ms = (System.nanoTime() - t0) / 1000000;
                line(bw, "Statement.cancel(): " + r + (ms < LIMIT_MS ? ", prompt" : ", slow (" + ms + " ms)"));
                t.join();
            }
            line(bw, "connection usable afterwards: " + (scalar(c, "SELECT 1") == 1));

            /* only the statement goes, and not the transaction, however deep the WAITFOR is */
            try (Statement s = c.createStatement()) {
                s.execute("CREATE PROCEDURE babel_attn_p AS SELECT 1, 'w'; EXEC('SELECT 2, ''w''; WAITFOR DELAY ''00:00:10''; SELECT 3, ''w''')");
                s.execute("CREATE PROCEDURE babel_attn_q AS BEGIN TRY EXEC sp_executesql N'SELECT 2, ''w''; WAITFOR DELAY ''00:00:10''' END TRY BEGIN CATCH SELECT 9, 'caught' END CATCH");
            }
            String[] nested = {"WAITFOR DELAY '00:00:10'", "EXEC('WAITFOR DELAY ''00:00:10''')",
                    "INSERT INTO babel_attn_t EXEC babel_attn_p", "INSERT INTO babel_attn_t EXEC babel_attn_q",
                    "DECLARE @q varchar(99) = 'EXEC babel_attn_p'; INSERT INTO babel_attn_t EXEC (@q)"};
            for (String sql : nested) {
                try (Statement s = c.createStatement()) {
                    s.execute("TRUNCATE TABLE babel_attn_t; BEGIN TRAN; INSERT INTO babel_attn_t VALUES (5, 'tran')");
                }
                line(bw, sql + ": " + timed(c, sql));
                line(bw, "@@TRANCOUNT afterwards: " + scalar(c, "SELECT @@TRANCOUNT") + ", rows: "
                        + scalar(c, "SELECT count(*) FROM babel_attn_t") + ", of before: "
                        + scalar(c, "SELECT count(*) FROM babel_attn_t WHERE id = 5"));
                try (Statement s = c.createStatement()) {
                    s.execute("IF @@TRANCOUNT > 0 ROLLBACK");
                }
            }
            try (Statement s = c.createStatement()) {
                s.execute("DROP PROCEDURE babel_attn_p, babel_attn_q");
            }

            try (Statement s = c.createStatement()) {
                s.execute("DROP TABLE babel_attn_t");
            }
            xactAbortCases(c, bw);
            line(bw, "Test passed");
        } catch (Exception e) {
            try {
                line(bw, "Test failed: " + e.getMessage());
            } catch (IOException ioe) {
                ioe.printStackTrace();
            }
        }
        curr_exec_time = System.nanoTime() - start;
    }
}
