#!/bin/bash
# run_cs.sh <install> <out file> — workspace #718: a fresh fixture.sql database ws718 on <install>, the server started,
# cs_up.script run through libcmdep, the server stopped and the database deleted.
# CMDEP_LIB=<libcmdep.so> runs another build of the library (the golden of develop plus a fix) against the same
# install. The caller sets CUBRID_DATABASES and CUBRID_TMP and owns the install's cubrid.conf with its claimed port, which PORT names.
set -u
INST="${1:?install}"; OUT="${2:?out file}"
HERE="$(cd "$(dirname "$0")" && pwd)"
WS="$(cd "$HERE/../../../.." && pwd)"
CTL="$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh"
DRIVER="${CMDEP_RUN:?CMDEP_RUN=<built cmdep_run>}"
export CUBRID="$INST" PATH="$INST/bin:$PATH" LD_LIBRARY_PATH="$INST/lib:$INST/cci/lib"
[ "$(command -v cubrid)" = "$INST/bin/cubrid" ] || { echo "cubrid is not $INST/bin/cubrid" >&2; exit 2; }
port=$(sed -n 's/^cubrid_port_id=\([0-9]*\).*/\1/p' "$INST/conf/cubrid.conf")
[ "${port:-1523}" = "${PORT:?PORT=<the claimed cubrid_port_id>}" ] || { echo "$INST/conf/cubrid.conf has port ${port:-1523}, not $PORT" >&2; exit 2; }
cd "$CUBRID_DATABASES" || exit 2
cubrid deletedb ws718 > /dev/null 2>&1
cubrid createdb --db-volume-size=64M --log-volume-size=64M ws718 en_US.utf8 > "$OUT.createdb" 2>&1 || { echo "createdb failed" >&2; exit 1; }
csql -S -u dba ws718 -i "$HERE/fixture.sql" > "$OUT.fixture" 2>&1
if /usr/bin/grep -q ERROR "$OUT.fixture"; then echo "fixture failed: $OUT.fixture" >&2; exit 1; fi
"$CTL" start ws718 > "$OUT.start" 2>&1 || { echo "server start failed: $OUT.start" >&2; exit 1; }
"$DRIVER" "${CMDEP_LIB:-$INST/lib/libcmdep.so}" "$HERE/cs_up.script" > "$OUT" 2> "$OUT.stdout"
rc=$?
"$CTL" stop ws718 > "$OUT.stop" 2>&1
cubrid deletedb ws718 > /dev/null 2>&1
echo "driver exit $rc, $(wc -l < "$OUT") lines -> $OUT"
