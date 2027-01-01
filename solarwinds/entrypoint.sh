#!/usr/bin/env bash
# Initialise Babelfish on first start, then exec postgres.
#   BABELFISH_PASSWORD   required, no default (admin login and PG superuser)
#   BABELFISH_USER       admin login name (default: babelfish_admin)
#   BABELFISH_DB         PG database holding Babelfish (default: babelfish_db)
set -euo pipefail

if [ "$(id -u)" = 0 ]; then
  mkdir -p "$PGDATA" && chown -R postgres "$(dirname "$PGDATA")"
  exec gosu postgres "$0" "$@"
fi

[ "${1:-}" = postgres ] || exec "$@"
: "${BABELFISH_PASSWORD:?BABELFISH_PASSWORD must be set (there is no default)}"
USER_NAME="${BABELFISH_USER:-babelfish_admin}"
DB_NAME="${BABELFISH_DB:-babelfish_db}"
[[ "$USER_NAME" =~ ^[a-z_][a-z0-9_]*$ && "$DB_NAME" =~ ^[a-z_][a-z0-9_]*$ ]] || { echo "BABELFISH_USER/BABELFISH_DB must match [a-z_][a-z0-9_]*" >&2; exit 1; }
# Passwords are interpolated into SQL literals: refuse the quote characters.
case "$BABELFISH_PASSWORD" in *"'"*|*'\'*) echo "password may not contain ' or backslash" >&2; exit 1;; esac

if [ ! -s "$PGDATA/PG_VERSION" ]; then
  echo "[entrypoint] first start: initdb"
  pwf="$(mktemp)"; printf '%s' "$BABELFISH_PASSWORD" > "$pwf"
  initdb -D "$PGDATA" --locale=C --encoding=UTF8 --username=postgres \
         --auth-local=md5 --auth-host=md5 --pwfile="$pwf" >/dev/null
  rm -f "$pwf"
  # Self-signed server certificate so SqlClient can negotiate Encrypt=true
  # (TrustServerCertificate=true on the client). Replace by mounting your own.
  openssl req -x509 -nodes -newkey rsa:2048 -days 825 -subj "/CN=babelfish-sw" \
    -keyout "$PGDATA/server.key" -out "$PGDATA/server.crt" 2>/dev/null
  chmod 600 "$PGDATA/server.key"
  cat >> "$PGDATA/postgresql.conf" <<CONF
ssl = on
ssl_cert_file = 'server.crt'
ssl_key_file = 'server.key'
listen_addresses = '*'
shared_preload_libraries = 'babelfishpg_tds'
babelfishpg_tds.listen_addresses = '*'
babelfishpg_tds.tds_default_numeric_precision = 38
babelfishpg_tds.tds_default_protocol_version = 'DEFAULT'
babelfishpg_tsql.database_name = '$DB_NAME'
babelfishpg_tsql.migration_mode = 'multi-db'
babelfishpg_tsql.server_collation_name = 'sql_latin1_general_cp1_ci_as'
# SQL Server lets a view without SCHEMABINDING survive the drop of a table or column it reads (the view is
# broken until it is altered). Without this setting such a drop fails, which stops the migrations of
# applications that drop a column and create their views again afterwards.
babelfishpg_tsql.weak_view_binding = on
max_connections = 200
# .NET TransactionScope (nopCommerce setup) begins its transaction with isolation level SERIALIZABLE,
# which Babelfish refuses by default. PostgreSQL serializable (SSI) gives the guarantee SQL Server's
# SERIALIZABLE gives (no phantoms); the price is that a conflict can surface as a serialization
# failure (SQLSTATE 40001) where SQL Server would block or deadlock.
babelfishpg_tsql.isolation_level_serializable = 'pg_isolation'
# REPEATABLE READ is refused the same way. PostgreSQL's repeatable read is a snapshot: it never
# blocks a reader and never shows a phantom, and a concurrent update of a row the transaction
# changed fails with 40001 where SQL Server would have waited for the lock.
babelfishpg_tsql.isolation_level_repeatable_read = 'pg_isolation'
# The TDS listener cannot do SCRAM (tdslogin.c rejects uaSCRAM), only md5/password,
# so passwords must be stored as md5 verifiers. md5 in pg_hba still means
# "md5 or scram" for plain libpq clients.
password_encryption = md5
CONF
  # Never trust: a password is required for every connection, local and remote.
  cat > "$PGDATA/pg_hba.conf" <<HBA
local   all  all                 md5
host    all  all  127.0.0.1/32   md5
host    all  all  ::1/128        md5
host    all  all  0.0.0.0/0      md5
host    all  all  ::/0           md5
HBA
  export PGPASSWORD="$BABELFISH_PASSWORD"
  # Temporary server on the unix socket only (no TCP, no TDS listener).
  pg_ctl -D "$PGDATA" -w -o "-c listen_addresses='' -c unix_socket_directories=/tmp" start >/dev/null
  P=(psql -X -v ON_ERROR_STOP=1 -h /tmp -U postgres -d postgres -q)
  "${P[@]}" <<SQL
-- SUPERUSER as upstream INSTALLING.md and test/JDBC/init.sh do. With CREATEROLE only, CREATE USER fails on
-- PG 16+ ("permission denied to revoke role <db>_guest", rolecmds.c:1375-1393); see solarwinds/GAPS.md.
CREATE USER "$USER_NAME" WITH SUPERUSER CREATEDB CREATEROLE PASSWORD '$BABELFISH_PASSWORD' INHERIT;
CREATE DATABASE "$DB_NAME" OWNER "$USER_NAME";
SQL
  P=(psql -X -v ON_ERROR_STOP=1 -h /tmp -U postgres -d "$DB_NAME" -q)
  "${P[@]}" <<SQL
CREATE EXTENSION IF NOT EXISTS babelfishpg_tds CASCADE;
GRANT ALL ON SCHEMA sys TO "$USER_NAME";
ALTER DATABASE "$DB_NAME" SET babelfishpg_tsql.migration_mode = 'multi-db';
SELECT pg_reload_conf();
SQL
  "${P[@]}" -c "CALL sys.initialize_babelfish('$USER_NAME');"
  # Report SQL Server 2022: SolarWinds requires 2017 or later, Babelfish says 2014 by default.
  cat >> "$PGDATA/postgresql.conf" <<CONF
babelfishpg_tds.product_version = '16.0.4135.4'
babelfishpg_tsql.version = 'Microsoft SQL Server 2022 (RTM) - 16.0.4135.4'
CONF
  # Accept what the SolarWinds installer is expected to run. Each of these sends the client a message
  # saying what is only recorded or emulated. Escape hatches cannot be set in postgresql.conf.
  for h in database_alter_options sp_configure index_columnstore; do
    "${P[@]}" -c "ALTER DATABASE \"$DB_NAME\" SET babelfishpg_tsql.escape_hatch_$h = 'ignore';"
  done
  pg_ctl -D "$PGDATA" -w stop >/dev/null
  unset PGPASSWORD
  echo "[entrypoint] babelfish initialised (multi-db, sql_latin1_general_cp1_ci_as)"
fi
exec postgres -D "$PGDATA" -c babelfishpg_tds.port=1433
