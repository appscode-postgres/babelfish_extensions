/*
 * Runs a file with the batches of several sessions, some of them at the same
 * time: one session holds a lock, another one waits for it, and the first one
 * looks at the views for running work.
 *
 * -- session <name>         the next batches run in this session
 * -- session <name> waits   the next batch is sent, and the file goes on as soon
 *                           as the session waits in the server
 * -- session <name> ends    gets the results of the batch that was sent
 *
 * The name of the session is its program name.  A session "low <login>" logs in
 * as this login.
 */

package com.sqlsamples;

import org.apache.logging.log4j.Logger;
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.sql.*;
import java.util.*;

import static com.sqlsamples.Config.*;
import static com.sqlsamples.Statistics.curr_exec_time;

public class BabelSessionsTest {
    private static class Running extends Thread {
        final Connection con;
        final String sql;
        final StringWriter text = new StringWriter();

        Running(Connection con, String sql) {
            this.con = con;
            this.sql = sql;
        }

        public void run() {
            try (BufferedWriter bw = new BufferedWriter(text)) {
                execute(con, sql, bw);
            } catch (Exception e) {
                text.write(e.toString() + "\n");
            }
        }
    }

    private static final Map<String, Connection> sessions = new LinkedHashMap<>();

    private static Connection session(String name) throws SQLException {
        Connection con = sessions.get(name);
        if (con == null) {
            String user = properties.getProperty("user");
            if (name.startsWith("low "))
                user = name.substring(4);
            con = DriverManager.getConnection(createSQLServerConnectionString(properties.getProperty("URL"),
                properties.getProperty("tsql_port"), properties.getProperty("databaseName"), user,
                properties.getProperty("password")) + ";applicationName=" + name);
            sessions.put(name, con);
        }
        return con;
    }

    private static void execute(Connection con, String sql, BufferedWriter bw) throws Exception {
        try (Statement stmt = con.createStatement()) {
            boolean isResult = false;
            boolean first = true;
            while (true) {
                try {
                    isResult = first ? stmt.execute(sql) : stmt.getMoreResults();
                    first = false;
                    if (!isResult && stmt.getUpdateCount() == -1)
                        break;
                    if (!isResult)
                        continue;
                    ResultSet rs = stmt.getResultSet();
                    int n = rs.getMetaData().getColumnCount();
                    while (rs.next()) {
                        StringBuilder line = new StringBuilder();
                        for (int i = 1; i <= n; i++)
                            line.append(i > 1 ? "|" : "").append(rs.getString(i));
                        bw.write(line.toString());
                        bw.newLine();
                    }
                } catch (SQLException e) {
                    bw.write("error " + e.getErrorCode() + ": " + e.getMessage());
                    bw.newLine();
                    if (first)
                        break;
                }
            }
        }
    }

    private static void waitUntilBlocked(String name) throws Exception {
        try (PreparedStatement stmt = session("watch").prepareStatement(
                "SELECT COUNT(*) FROM sys.dm_exec_requests r JOIN sys.dm_exec_sessions s ON s.session_id = r.session_id " +
                "WHERE s.program_name = ? AND r.wait_type IS NOT NULL AND (r.blocking_session_id <> 0 OR r.wait_type = 'WAITFOR')")) {
            for (int i = 0; i < 600; i++) {
                stmt.setString(1, name);
                try (ResultSet rs = stmt.executeQuery()) {
                    rs.next();
                    if (rs.getInt(1) > 0)
                        return;
                }
                Thread.sleep(50);
            }
        }
        throw new Exception("session " + name + " does not wait");
    }

    public static void runTest(String file, BufferedWriter bw, Logger logger) {
        long startTime = System.nanoTime();
        Map<String, Running> running = new HashMap<>();
        String name = "1";
        boolean waits = false;
        StringBuilder batch = new StringBuilder();

        sessions.clear();
        try {
            for (String line : Files.readAllLines(Paths.get(file), StandardCharsets.UTF_8)) {
                bw.write(line);
                bw.newLine();
                if (line.startsWith("-- session ")) {
                    name = line.substring(11).trim();
                    waits = name.endsWith(" waits");
                    if (waits)
                        name = name.substring(0, name.length() - 6);
                    if (name.endsWith(" ends")) {
                        name = name.substring(0, name.length() - 5);
                        Running r = running.remove(name);
                        r.join(60000);
                        bw.write(r.isAlive() ? "still running\n" : r.text.toString());
                    }
                } else if (line.trim().equalsIgnoreCase("GO")) {
                    if (waits) {
                        Running r = new Running(session(name), batch.toString());
                        r.start();
                        running.put(name, r);
                        waitUntilBlocked(name);
                        waits = false;
                    } else
                        execute(session(name), batch.toString(), bw);
                    batch.setLength(0);
                } else
                    batch.append(line).append("\n");
            }
        } catch (Exception e) {
            try {
                bw.write(e.toString());
                bw.newLine();
            } catch (IOException io) {
                logger.error("IO Exception: " + io.getMessage(), io);
            }
        }
        for (Connection con : sessions.values()) {
            try {
                con.close();
            } catch (SQLException e) {
                logger.warn("SQL Exception: " + e.getMessage(), e);
            }
        }
        curr_exec_time = System.nanoTime() - startTime;
    }
}
