# Helpers for .sh probes (two-session, multi-connection and server-level tests).
# Provided by run.sh: SQLCMD, BF_HOST, BF_PORT, BF_USER, BF_PASSWORD, DB (this probe's database).
# q "<sql>"       run a batch in $DB, print raw output (no headers), abort batch on error
# qa "<sql>"      same, as another login: qa user password "<sql>"
# emit STATUS msg print the verdict line the runner looks for
q()  { "$SQLCMD" -S "$BF_HOST,$BF_PORT" -U "$BF_USER" -P "$BF_PASSWORD" -C -b -h -1 -W -d "$DB" -Q "$1" 2>&1; }
qa() { local u="$1" p="$2"; shift 2; "$SQLCMD" -S "$BF_HOST,$BF_PORT" -U "$u" -P "$p" -C -b -h -1 -W -d "$DB" -Q "$1" 2>&1; }
emit() { echo "PROBE_STATUS=$1${2:+: $2}"; }
# first error line pair of a sqlcmd output, squashed to one line
err1() { awk '/^Msg [0-9]+/{getline n; printf "%s %s\n",$0,n; exit}' <<<"$1"; }
