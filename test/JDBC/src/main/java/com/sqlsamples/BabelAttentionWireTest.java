/*
 * Attention at moments that a driver hits only by chance: the test speaks TDS
 * itself, so that it decides which packets arrive together. For each attention
 * the client must get exactly one DONE with DONE_ATTN, otherwise it waits for
 * ever (or takes the answer for that of its next request), and a request that
 * the client has given up must not run.
 */

package com.sqlsamples;

import org.apache.logging.log4j.Logger;
import java.io.*;
import java.net.Socket;
import java.net.SocketTimeoutException;
import java.nio.charset.StandardCharsets;
import java.sql.*;

import static com.sqlsamples.Config.*;
import static com.sqlsamples.Statistics.curr_exec_time;

public class BabelAttentionWireTest {
    private static final int BATCH = 1, RPC = 3, ATTENTION = 6, BULK = 7, TRANSACTION = 14, LOGIN7 = 16, PRELOGIN = 18;
    private static final int EOM = 1, IGNORE = 2, RESET = 8, RESET_SKIP_TRAN = 16;
    private static final int DONE_ERROR = 2, DONE_COUNT = 16, DONE_ATTN = 32;
    private static final int PACKET = 4096;
    private static final String WAIT = "WAITFOR DELAY '00:00:04'";

    /* bytes in little endian order */
    private static class Bytes extends ByteArrayOutputStream {
        Bytes le(long v, int n) { for (int i = 0; i < n; i++) write((int) (v >> (8 * i))); return this; }
        Bytes add(byte[] b) { write(b, 0, b.length); return this; }
        Bytes text(String s) { return add(s.getBytes(StandardCharsets.UTF_16LE)); }
    }

    /* a connection without a driver */
    private static class Wire implements Closeable {
        final Socket s;
        final DataInputStream in;
        final OutputStream out;

        Wire() throws IOException {
            s = new Socket(properties.getProperty("URL"), Integer.parseInt(properties.getProperty("tsql_port")));
            s.setTcpNoDelay(true);
            in = new DataInputStream(new BufferedInputStream(s.getInputStream()));
            out = s.getOutputStream();
            /* VERSION at 11, 6 bytes; ENCRYPTION at 17, 1 byte: not supported */
            send(message(PRELOGIN, 0, new byte[] {0, 0, 11, 0, 6, 1, 0, 17, 0, 1, (byte) 0xff, 16, 0, 0, 0, 0, 0, 2}));
            read(10000);
            String[] names = {"wire", properties.getProperty("user"), properties.getProperty("password"), "wire", "", "", "", "", "master"};
            Bytes table = new Bytes(), text = new Bytes();
            for (int i = 0; i < names.length; i++) {
                byte[] b = names[i].getBytes(StandardCharsets.UTF_16LE);
                if (i == 2)
                    for (int k = 0; k < b.length; k++)
                        b[k] = (byte) ((((b[k] & 0x0f) << 4) | ((b[k] & 0xf0) >> 4)) ^ 0xa5);
                table.le(94 + text.size(), 2).le(names[i].length(), 2);
                text.add(b);
            }
            table.le(0, 6);
            for (int i = 0; i < 3; i++) table.le(94 + text.size(), 2).le(0, 2);
            table.le(0, 4);
            Bytes login = new Bytes().le(94 + text.size(), 4).le(0x74000004, 4).le(PACKET, 4).le(7, 4).le(0, 4).le(0, 4)
                    .le(0xe0, 1).le(3, 1).le(0, 2).le(0, 4).le(0x409, 4).add(table.toByteArray()).add(text.toByteArray());
            send(message(LOGIN7, 0, login.toByteArray()));
            read(10000);
        }

        void send(byte[]... parts) throws IOException {
            Bytes b = new Bytes();
            for (byte[] p : parts) b.add(p);
            out.write(b.toByteArray());
            out.flush();
        }

        /* one message of the server, null if there is none within ms */
        byte[] read(int ms) throws IOException {
            Bytes b = new Bytes();
            s.setSoTimeout(ms);
            while (true) {
                byte[] head = new byte[8];
                int first;
                try { first = in.read(); } catch (SocketTimeoutException e) { return null; }
                if (first < 0) throw new EOFException("connection closed by the server");
                head[0] = (byte) first;
                in.readFully(head, 1, 7);
                byte[] data = new byte[((head[2] & 255) << 8 | head[3] & 255) - 8];
                in.readFully(data);
                b.add(data);
                if ((head[1] & EOM) != 0) return b.toByteArray();
            }
        }

        public void close() throws IOException { s.close(); }
    }

    private static byte[] packet(int type, int status, byte[] data, int from, int to) {
        int n = to - from + 8;
        Bytes b = new Bytes().le(type, 1).le(status, 1).le(n >> 8, 1).le(n, 1).le(0, 4);
        b.write(data, from, to - from);
        return b.toByteArray();
    }

    /* the packets of a message, the first one with the status bits given */
    private static byte[][] packets(int type, int status, byte[] data) {
        int max = PACKET - 8, n = Math.max(1, (data.length + max - 1) / max);
        byte[][] p = new byte[n][];
        for (int i = 0; i < n; i++)
            p[i] = packet(type, (i == 0 ? status : 0) | (i == n - 1 ? EOM : 0), data, i * max, Math.min(data.length, (i + 1) * max));
        return p;
    }

    private static byte[] join(byte[][] p, int from, int to) {
        Bytes b = new Bytes();
        for (int i = from; i < to; i++) b.add(p[i]);
        return b.toByteArray();
    }

    private static byte[] message(int type, int status, byte[] data) {
        byte[][] p = packets(type, status, data);
        return join(p, 0, p.length);
    }

    /* the same last packet, but with the IGNORE bit */
    private static byte[] ignored(byte[][] p) {
        byte[] last = p[p.length - 1].clone();
        last[1] |= IGNORE;
        return last;
    }

    private static Bytes headers() { return new Bytes().le(22, 4).le(18, 4).le(2, 2).le(0, 8).le(1, 4); }

    private static byte[] sql(String q) { return headers().text(q).toByteArray(); }

    /* sp_executesql with one nvarchar parameter */
    private static byte[] rpc(String q) {
        return headers().le(0xffff, 2).le(10, 2).le(0, 2).le(0, 2).le(0xe7, 1).le(8000, 2).le(0x3400d00409L, 5)
                .le(2 * q.length(), 2).text(q).toByteArray();
    }

    /* rows with one int column */
    private static byte[] rows(int n, int v) {
        Bytes b = new Bytes().le(0x81, 1).le(1, 2).le(0, 4).le(9, 2).le(0x26, 1).le(4, 1).le(1, 1).text("a");
        for (int i = 0; i < n; i++) b.le(0xd1, 1).le(4, 1).le(v, 4);
        return b.le(0xfd, 1).le(0, 12).toByteArray();
    }

    private static String filler() {
        StringBuilder b = new StringBuilder(" /* ");
        for (int i = 0; i < 9000; i++) b.append('x');
        return b.append(" */").toString();
    }

    /* status of the DONE token that ends a message */
    private static int done(byte[] m) { return (m[m.length - 12] & 255) | (m[m.length - 11] & 255) << 8; }

    /*
     * Read answers until no more come; say whether there is one acknowledgement
     * for each attention, each at the end of a message of its own, and after
     * the answer to the request.
     */
    private static String answers(Wire w, int attentions) throws IOException {
        rollbacks = 0;
        StringBuilder r = new StringBuilder();
        long t0 = System.nanoTime();
        int got = 0;
        long ms = 0;
        try {
            while (got < attentions) {
                byte[] m = w.read(2500);
                if (m == null) return r + "NO ACKNOWLEDGEMENT";
                rollbacks += rollbacks(m);
                boolean ack = (done(m) & DONE_ATTN) != 0;
                if (ack) got++;
                /* a reset is announced in front of it, 6 bytes */
                if (ack && m.length != 13 && m.length != 19) r.append("not in a message of its own, ");
                ms = (System.nanoTime() - t0) / 1000000;
            }
            if (w.read(300) != null) return r + "TOO MANY ANSWERS";
        } catch (EOFException e) { return r + e.getMessage(); }
        return r + (got + " acknowledged") + (ms < 2000 ? ", prompt" : ", SLOW");
    }

    /* how often the client was told that its transaction is rolled back: ENVCHANGE 10 with the 8 byte descriptor */
    private static int rollbacks;

    private static int rollbacks(byte[] m) {
        int n = 0;
        for (int i = 0; i + 14 <= m.length; i++)
            if ((m[i] & 255) == 0xe3 && m[i + 1] == 11 && m[i + 2] == 0 && m[i + 3] == 10 && m[i + 4] == 0 && m[i + 5] == 8) n++;
        return n;
    }

    /* a transaction that the driver starts by the transaction manager request, then something that is cancelled */
    private static void transaction(String name, int value, Case c) throws Exception {
        for (String setting : new String[]{"ON", "OFF"})
            run(name + ", XACT_ABORT " + setting, 0, w -> {
                w.send(message(BATCH, 0, sql("SET XACT_ABORT " + setting))); w.read(5000);
                w.send(message(TRANSACTION, 0, headers().le(5, 2).le(0, 2).toByteArray())); w.read(5000);
                w.send(message(BATCH, 0, sql("INSERT INTO babel_attnw_t2 VALUES (" + value + ")"))); w.read(5000);
                c.run(w);
                String r = answers(w, 1) + ", told of " + rollbacks + " rollback";
                w.send(message(BATCH, 0, sql("SELECT @@TRANCOUNT")));
                byte[] m = w.read(5000);
                r += ", @@TRANCOUNT " + m[m.length - 17];
                w.send(message(BATCH, 0, sql("IF @@TRANCOUNT > 0 COMMIT"))); w.read(5000);
                r += ", rows: " + scalar("SELECT COUNT(*) FROM babel_attnw_t2 WHERE a = " + value);
                w.send(message(BATCH, 0, sql("DELETE babel_attnw_t2 WHERE a = " + value))); w.read(5000);
                return r;
            });
    }

    /* open a cursor of the API, answer with its handle */
    private static int open(Wire w, String q) throws IOException {
        w.send(message(RPC, 0, headers().le(0xffff, 2).le(2, 2).le(0, 2).le(0, 1).le(1, 1).le(0x26, 1).le(4, 1).le(0, 1)
                .le(0, 2).le(0xe7, 1).le(8000, 2).le(0x3400d00409L, 5).le(2 * q.length(), 2).text(q)
                .add(number(0x10)).add(number(1)).le(0, 1).le(1, 1).le(0x26, 1).le(4, 1).le(0, 1).toByteArray()));
        byte[] m = w.read(5000);
        for (int i = 0; i + 4 < m.length; i++)     /* the first RETURNVALUE: int of 4 bytes */
            if ((m[i] & 255) == 0xac)
                for (i++; i + 6 < m.length; i++)
                    if (m[i] == 0x26 && m[i + 1] == 4 && m[i + 2] == 4)
                        return (m[i + 3] & 255) | (m[i + 4] & 255) << 8 | (m[i + 5] & 255) << 16 | (m[i + 6] & 255) << 24;
        throw new IOException("no cursor");
    }

    private static byte[] number(int v) { return new Bytes().le(0, 2).le(0x26, 1).le(4, 1).le(4, 1).le(v, 4).toByteArray(); }

    private interface Case { String run(Wire w) throws Exception; }

    private static BufferedWriter out;
    private static Connection other;

    private static int scalar(String q) throws SQLException {
        try (Statement s = other.createStatement(); ResultSet r = s.executeQuery(q)) { r.next(); return r.getInt(1); }
    }

    /* run a case on a new connection, then see whether the connection still answers */
    private static void run(String name, int value, Case c) throws Exception {
        String r;
        try (Wire w = new Wire()) {
            try {
                r = c.run(w);
                w.send(message(BATCH, 0, sql("SELECT 1")));
                byte[] m = w.read(5000);
                r += m != null && done(m) == DONE_COUNT ? ", usable" : ", NOT USABLE";
            } catch (IOException e) { r = "FAILED: " + e.getMessage(); }
        }
        if (value != 0) r += ", rows: " + scalar("SELECT COUNT(*) FROM babel_attnw_t WHERE a = " + value);
        out.write(name + ": " + r);
        out.newLine();
    }

    public static void runTest(BufferedWriter bw, Logger logger) {
        long start = System.nanoTime();
        final byte[] att = packet(ATTENTION, EOM, new byte[0], 0, 0);
        out = bw;
        try (Connection c = DriverManager.getConnection(createSQLServerConnectionString(properties.getProperty("URL"),
                properties.getProperty("tsql_port"), "master", properties.getProperty("user"), properties.getProperty("password")))) {
            other = c;
            try (Statement s = c.createStatement()) {
                s.execute("DROP TABLE IF EXISTS master.dbo.babel_attnw_t; CREATE TABLE master.dbo.babel_attnw_t (a INT)");
            }
            final String big = "INSERT INTO babel_attnw_t VALUES (%d)" + filler();

            run("while the statement runs", 0, w -> { w.send(message(BATCH, 0, sql(WAIT))); Thread.sleep(300); w.send(att); return answers(w, 1); });
            run("two attentions together", 0, w -> { w.send(message(BATCH, 0, sql(WAIT))); Thread.sleep(300); w.send(att, att); return answers(w, 2); });
            run("together with the request", 0, w -> { w.send(message(BATCH, 0, sql(WAIT)), att); return answers(w, 1); });
            /* a pooled connection that is used again: the reset threw the attention away */
            run("together with a request that resets the connection", 0, w -> { w.send(message(BATCH, RESET, sql(WAIT)), att); return answers(w, 1); });
            run("the same, transaction kept", 0, w -> { w.send(message(BATCH, RESET_SKIP_TRAN, sql(WAIT)), att); return answers(w, 1); });
            run("the same, by RPC", 0, w -> { w.send(message(RPC, RESET, rpc(WAIT)), att); return answers(w, 1); });
            run("the same, a request of several packets", 0, w -> { w.send(message(BATCH, RESET, sql(WAIT + filler())), att); return answers(w, 1); });
            run("header of the attention in two parts, after a reset", 0, w -> {
                w.send(message(BATCH, RESET, sql(WAIT)), java.util.Arrays.copyOf(att, 3)); Thread.sleep(300);
                w.send(java.util.Arrays.copyOfRange(att, 3, 8)); return answers(w, 1); });
            run("with sp_reset_connection", 0, w -> { w.send(message(BATCH, 0, sql("EXEC sp_reset_connection")), att); return answers(w, 1); });
            run("after the response", 0, w -> { w.send(message(BATCH, 0, sql("SELECT 1"))); w.read(5000); w.send(att); return answers(w, 1); });
            run("without a request", 0, w -> { w.send(att); return answers(w, 1); });
            run("in front of the next request", 0, w -> {
                w.send(att, message(BATCH, 0, sql("SELECT 7")));
                byte[] a = w.read(5000), b = w.read(5000);
                return "status " + done(a) + " then " + done(b) + (w.read(300) == null ? "" : " AND MORE"); });
            /* requests that the client gives up before it has sent all of them */
            run("in the middle of a request", 1, w -> {
                byte[][] p = packets(BATCH, 0, sql(String.format(big, 1)));
                w.send(join(p, 0, 2)); Thread.sleep(200); w.send(att); return answers(w, 1); });
            run("request ended with IGNORE, then the attention", 2, w -> {
                byte[][] p = packets(BATCH, 0, sql(String.format(big, 2)));
                w.send(join(p, 0, p.length - 1), ignored(p)); Thread.sleep(200); w.send(att); return answers(w, 1); });
            run("request ended with IGNORE only", 3, w -> {
                byte[][] p = packets(BATCH, 0, sql(String.format(big, 3)));
                w.send(join(p, 0, p.length - 1), ignored(p)); return "status " + done(w.read(5000)) + (w.read(300) == null ? "" : " AND MORE"); });
            /* bulk load */
            run("bulk load", 4, w -> bulk(w, 4, p -> { w.send(join(p, 0, p.length)); return "status " + done(w.read(9000)); }));
            run("bulk load, in the middle", 5, w -> bulk(w, 5, p -> { w.send(join(p, 0, 3)); Thread.sleep(200); w.send(att); return answers(w, 1); }));
            run("bulk load, together with packets", 6, w -> bulk(w, 6, p -> { w.send(join(p, 0, 3), att); return answers(w, 1); }));
            run("bulk load, after the last packet", 0, w -> bulk(w, 7, p -> { w.send(join(p, 0, p.length)); w.read(9000); w.send(att); return answers(w, 1); }));
            run("bulk load ended with IGNORE only", 8, w -> bulk(w, 8, p -> { w.send(join(p, 0, p.length - 1), ignored(p)); return "status " + done(w.read(9000)); }));
            run("bulk load with an error, then given up", 9, w -> bulk(w, 9, p -> { p[1][100] = p[1][101] = p[1][102] = p[1][103] = p[1][104] = p[1][105] = 0x77;
                w.send(join(p, 0, 2)); Thread.sleep(300); w.send(att); return answers(w, 1); }));
            run("bulk load in a transaction", 10, w -> {
                w.send(message(BATCH, 0, sql("SET XACT_ABORT OFF; BEGIN TRAN; INSERT INTO babel_attnw_t VALUES (10)"))); w.read(5000);
                String r = bulk(w, 11, p -> { w.send(join(p, 0, 3)); Thread.sleep(200); w.send(att); return answers(w, 1); });
                w.send(message(BATCH, 0, sql("IF @@TRANCOUNT = 1 COMMIT"))); w.read(5000); return r; });
            run("bulk load in a transaction, XACT_ABORT ON", 12, w -> {
                w.send(message(BATCH, 0, sql("SET XACT_ABORT ON; BEGIN TRAN; INSERT INTO babel_attnw_t VALUES (12)"))); w.read(5000);
                String r = bulk(w, 12, p -> { w.send(join(p, 0, 3)); Thread.sleep(200); w.send(att); return answers(w, 1); });
                w.send(message(BATCH, 0, sql("IF @@TRANCOUNT > 0 COMMIT"))); w.read(5000); return r; });
            /* the client has to know whether its transaction is still there */
            try (Statement s = c.createStatement()) { s.execute("CREATE TABLE babel_attnw_t2 (a INT)"); }
            transaction("transaction, batch", 1, w -> { w.send(message(BATCH, 0, sql(WAIT))); Thread.sleep(300); w.send(att); return ""; });
            transaction("transaction, string in a string", 2, w -> { w.send(message(BATCH, 0, sql("EXEC('EXEC(''" + WAIT.replace("'", "''''") + "'')')"))); Thread.sleep(300); w.send(att); return ""; });
            transaction("transaction, RPC", 3, w -> { w.send(message(RPC, 0, rpc(WAIT))); Thread.sleep(300); w.send(att); return ""; });
            transaction("transaction, bulk load", 4, w -> bulk(w, 14, p -> { w.send(join(p, 0, 3)); Thread.sleep(200); w.send(att); return ""; }));
            transaction("transaction, fetch from a cursor", 5, w -> {
                int h = open(w, "SELECT COUNT(*) FROM sys.columns a, sys.columns b, sys.columns c, sys.columns d");
                w.send(message(RPC, 0, headers().le(0xffff, 2).le(7, 2).le(0, 2).add(number(h)).add(number(2)).add(number(0)).add(number(5)).toByteArray()));
                Thread.sleep(300); w.send(att); return ""; });
            transaction("transaction, nothing runs", 6, w -> { w.send(att); return ""; });
            try (Statement s = c.createStatement()) { s.execute("DROP TABLE babel_attnw_t2"); }
            /* all packets are read, the insert waits for a lock */
            c.setAutoCommit(false);
            scalar("SELECT COUNT(*) FROM babel_attnw_t WITH (TABLOCKX)");
            run("bulk load that waits for a lock", 0, w -> bulk(w, 13, p -> {
                w.send(message(BULK, 0, rows(20, 13))); Thread.sleep(400); w.send(att); return answers(w, 1); }));
            c.rollback();
            c.setAutoCommit(true);
            try (Statement s = c.createStatement()) { s.execute("DROP TABLE babel_attnw_t"); }
            bw.write("Test finished");
            bw.newLine();
        } catch (Exception e) {
            try { bw.write("Test failed: " + e); bw.newLine(); } catch (IOException ioe) { ioe.printStackTrace(); }
        }
        curr_exec_time = System.nanoTime() - start;
    }

    private interface Load { String run(byte[][] packets) throws Exception; }

    private static String bulk(Wire w, int value, Load l) throws Exception {
        w.send(message(BATCH, 0, sql("INSERT BULK babel_attnw_t (a int)")));
        w.read(5000);
        return l.run(packets(BULK, 0, rows(3000, value)));
    }
}
