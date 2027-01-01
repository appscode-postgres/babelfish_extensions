#!/usr/bin/env bash
# Babelfish feature probe runner.
#   BF_PASSWORD=... ./run.sh [-j 6] [-t 30] [-o results.tsv] [regex]
# Every probe gets its own database (swp<N>) and is judged on the RESULT it
# returns (a PROBE_STATUS=PASS|FAIL|IGNORED line), never on "no error".
# A probe that prints no verdict is a FAIL carrying the first server error.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" || exit 1
J=6; T=30; OUT=""; FILTER=""; HATCH=0
while getopts "j:t:o:H" o; do case $o in j) J=$OPTARG;; t) T=$OPTARG;; o) OUT=$OPTARG;; H) HATCH=1;; *) exit 2;; esac; done
shift $((OPTIND-1)); FILTER="${1:-.}"
: "${BF_PASSWORD:?set BF_PASSWORD}"
export BF_HOST="${BF_HOST:-127.0.0.1}" BF_PORT="${BF_PORT:-11433}" BF_USER="${BF_USER:-babelfish_admin}" BF_PASSWORD
export SQLCMD="${SQLCMD:-$(command -v sqlcmd || echo "$here/../../../tools/bin/sqlcmd")}"
[ -x "$SQLCMD" ] || { echo "go-sqlcmd not found; set SQLCMD"; exit 2; }
export PROBE_TIMEOUT=$T HERE="$here"
W="$(mktemp -d)"; export W; trap 'rm -rf "$W"' EXIT
base=("$SQLCMD" -S "$BF_HOST,$BF_PORT" -U "$BF_USER" -P "$BF_PASSWORD" -C)

"${base[@]}" -b -h -1 -W -Q "SELECT 'server: ' + @@VERSION" 2>&1 | head -3 || true
"${base[@]}" -b -Q "SELECT 1" >/dev/null 2>&1 || { echo "cannot connect to $BF_HOST:$BF_PORT"; exit 2; }

# -H: set every babelfishpg_tsql.escape_hatch_* GUC to "ignore" for this run (and restore it after),
# so statements that Babelfish otherwise rejects are accepted and silently dropped. The probes then
# have to prove the feature works, which is how "accepted but ignored" (IGNORED) shows up.
BF_CONTAINER="${BF_CONTAINER:-babelfish-sw-pg}"
pgsu() { docker exec -e PGPASSWORD="$BF_PASSWORD" "$BF_CONTAINER" psql -h /tmp -U postgres -d babelfish_db -Atq "$@"; }
hatch_restore() { pgsu -c "SELECT format('ALTER DATABASE babelfish_db RESET %s', name) FROM pg_settings WHERE name LIKE 'babelfishpg_tsql.escape_hatch%'" | while read -r l; do pgsu -c "$l" >/dev/null; done; true; }
if [ "$HATCH" = 1 ]; then
  trap 'hatch_restore; rm -rf "$W"' EXIT
  pgsu -c "SELECT format('ALTER DATABASE babelfish_db SET %s = ''ignore''', name) FROM pg_settings WHERE name LIKE 'babelfishpg_tsql.escape_hatch%'" | while read -r l; do pgsu -c "$l" >/dev/null; done
  pgsu -c "SELECT pg_reload_conf()" >/dev/null; sleep 1
  echo "escape hatches: all set to ignore for this run"
fi

# ---- split probe files into one unit per probe --------------------------------
n=0
for f in "$here"/*.sql "$here"/*.sh; do
  [ -e "$f" ] || continue
  case "$f" in */lib.sh|*/run.sh) continue;; esac
  ext="${f##*.}"
  awk -v W="$W" -v ext="$ext" -v start="$n" '
    BEGIN{n=start; cur=""}
    /^(--|#) @@probe /{
      line=$0; sub(/^(--|#) @@probe /,"",line)
      split(line,a,"|"); id=a[1]; src=a[2]; desc=a[3]
      gsub(/^ +| +$/,"",id); gsub(/^ +| +$/,"",src); gsub(/^ +| +$/,"",desc)
      n++; cur=sprintf("%s/%04d.%s",W,n,ext)
      printf "%s\t%s\t%s\n", id, src, desc > sprintf("%s/%04d.meta",W,n)
      next}
    cur!=""{print > cur}
    END{print n > W "/.count." start}' "$f"
  n=$(ls "$W"/*.meta 2>/dev/null | wc -l)
done
total=$n
[ "$total" -ge 10 ] || { echo "parsed only $total probes, refusing to report"; exit 2; }

cleanup_server() {
  "${base[@]}" -h -1 -W -Q "SET NOCOUNT ON; SELECT name FROM sys.databases WHERE name LIKE 'swp%'" 2>/dev/null \
    | while read -r d; do [ -n "$d" ] && "${base[@]}" -Q "DROP DATABASE [$d]" >/dev/null 2>&1; done
  "${base[@]}" -h -1 -W -Q "SET NOCOUNT ON; SELECT name FROM sys.server_principals WHERE name LIKE 'swp[_]%' AND type = 'S'" 2>/dev/null \
    | while read -r l; do [ -n "$l" ] && "${base[@]}" -Q "DROP LOGIN [$l]" >/dev/null 2>&1; done
}
# drop leftovers from an earlier aborted run
cleanup_server

run_one() {
  local k="$1" id src desc f db res out st rc
  IFS=$'\t' read -r id src desc < "$W/$k.meta"
  f="$(ls "$W/$k".sql "$W/$k".sh 2>/dev/null | head -1)"; db="swp$((10#$k))"
  res="$W/$k.res"
  local tmo="$PROBE_TIMEOUT"; [[ "$desc" =~ \[timeout=([0-9]+)\] ]] && tmo="${BASH_REMATCH[1]}"
  # the database creation is part of the probe environment, not the probe
  local try=0
  while :; do
    out="$("${base[@]}" -b -Q "CREATE DATABASE [$db] COLLATE SQL_Latin1_General_CP1_CI_AS" 2>&1)" && break
    try=$((try+1))
    if [ $try -ge 8 ]; then
      printf 'ERROR\t%s\n' "probe database not created after $try tries: $(awk '/^Msg [0-9]+/{getline n; print $0" "n; exit}' <<<"$out")" > "$res"; return; fi
    echo "$k $try $(awk '/^Msg [0-9]+/{getline n; print n; exit}' <<<"$out")" >> "$W/create-db-retries.log"
    sleep "0.$((RANDOM % 9 + 1))"
  done
  export PW="$W/$k.d"; mkdir -p "$PW"
  if [ "${f##*.}" = sh ]; then
    out="$(cd "$W" && DB="$db" PW="$PW" timeout "$tmo" bash -c 'source "$HERE/lib.sh"; source "$1"' _ "$f" 2>&1)"; rc=$?
  else
    out="$(timeout "$tmo" "${base[@]}" -b -h -1 -W -d "$db" -v DB="$db" -i "$f" 2>&1)"; rc=$?
  fi
  printf '%s\n' "$out" > "$W/$k.out"
  if [ $rc -eq 124 ]; then printf 'FAIL\ttimeout after %ss\n' "$tmo" > "$res"
  elif grep -q '^PROBE_RESULT|' <<<"$out"; then grep '^PROBE_RESULT|' <<<"$out" > "$W/$k.multi"; printf 'MULTI\t\n' > "$res"
  elif st="$(grep '^PROBE_STATUS=' <<<"$out" | tail -1)" && [ -n "$st" ]; then
    st="${st#PROBE_STATUS=}"; printf '%s\t%s\n' "${st%%:*}" "$(sed -e 's/^[A-Z]*:\? \?//' <<<"$st")" > "$res"
  else
    local e; e="$(awk '/^Msg [0-9]+/{getline n; print $0" "n; exit}' <<<"$out")"
    [ -n "$e" ] || e="$(grep -v '^$' <<<"$out" | head -2 | tr '\n' ' ')"
    printf 'FAIL\t%s\n' "${e:-no verdict and no output}" > "$res"
  fi
  "${base[@]}" -Q "DROP DATABASE [$db]" >/dev/null 2>&1
}
export -f run_one
export base_str="${base[*]}"
# arrays cannot be exported: rebuild inside the worker
worker() { base=($base_str); run_one "$1"; }
export -f worker

t0=$(date +%s)
seq -f '%04g' 1 "$total" | while read -r k; do
  IFS=$'\t' read -r id _ _ < "$W/$k.meta"; [[ "$id" =~ $FILTER ]] && echo "$k"
done | xargs -P "$J" -I{} bash -c 'worker {}'
t1=$(date +%s)
cleanup_server

# ---- report -------------------------------------------------------------------
rows="$W/rows.tsv"; : > "$rows"
for k in $(seq -f '%04g' 1 "$total"); do
  [ -e "$W/$k.res" ] || continue
  IFS=$'\t' read -r id src desc < "$W/$k.meta"
  IFS=$'\t' read -r st det < "$W/$k.res"
  if [ "$st" = MULTI ]; then
    while IFS='|' read -r _ sid sst sdet ssrc; do printf '%s\t%s\t%s\t%s\t%s\n' "$sid" "${ssrc:-$src}" "$sst" "$sdet" "$desc" >> "$rows"; done < "$W/$k.multi"
  else printf '%s\t%s\t%s\t%s\t%s\n' "$id" "$src" "$st" "$det" "$desc" >> "$rows"; fi
done
[ -n "$OUT" ] && cp "$rows" "$OUT"
awk -F'\t' '{d=$4; gsub(/[ \t]+/," ",d); if(length(d)>110)d=substr(d,1,107)"..."; printf "%-34s %-10s %-8s %s\n",$1,$2,$3,d}
  {c[$3]++} END{printf "\nPASS=%d FAIL=%d IGNORED=%d ERROR=%d total=%d\n",c["PASS"],c["FAIL"],c["IGNORED"],c["ERROR"],NR}' "$rows"
echo "elapsed $((t1-t0))s with -j$J"
[ -s "$W/create-db-retries.log" ] && echo "note: probe CREATE DATABASE needed $(wc -l < "$W/create-db-retries.log") retries ($(head -1 "$W/create-db-retries.log" | cut -d" " -f3-)); see probe conn.concurrent_create_database"
