# Helpers for .sh probes (two-session, multi-connection and server-level tests).
# Provided by run.sh: SQLCMD, BF_HOST, BF_PORT, BF_USER, BF_PASSWORD, DB (this probe's database), PW (scratch dir).
#   q "<sql>"                run a batch in $DB as the admin login (NOCOUNT on, aborts on error)
#   QDB=other qa user pw "<sql>"   the same as another login / database
#   hold "<sql1>" <secs> "<sql2>" <outfile>   second session in the background: run sql1, keep the
#        connection (and any open transaction) for <secs>, then run sql2. WAITFOR is not used because
#        Babelfish does not support it (see GAPS.md), so the pause is client-side.
#   emit STATUS [detail]     print the verdict line the runner looks for
sq() { "$SQLCMD" -S "$BF_HOST,$BF_PORT" -U "$1" -P "$2" -C -b -h -1 -W -d "$3" "${@:5}" -Q "SET NOCOUNT ON; $4" 2>&1; }
q()  { sq "$BF_USER" "$BF_PASSWORD" "$DB" "$1"; }
qa() { local u="$1" p="$2"; shift 2; sq "$u" "$p" "${QDB:-$DB}" "$1"; }
hold() {
  ( printf 'SET NOCOUNT ON;\n%s\nGO\n' "$1"; sleep "$2"; printf '%s\nGO\n' "$3" ) |
    "$SQLCMD" -S "$BF_HOST,$BF_PORT" -U "$BF_USER" -P "$BF_PASSWORD" -C -b -h -1 -W -d "$DB" > "$4" 2>&1 &
}
emit() { echo "PROBE_STATUS=$1${2:+: $2}"; }
# first error (number, message) of a sqlcmd output squashed to one line
err1() { awk '/^Msg [0-9]+/{getline n; printf "%s %s\n",$0,n; exit}' <<<"$1"; }
errnum() { awk '/^Msg [0-9]+/{gsub(/,.*/,"",$2); print $2; exit}' <<<"$1"; }
# last non-empty line
last() { grep -v '^$' <<<"$1" | tail -1 | tr -d '[:space:]'; }
