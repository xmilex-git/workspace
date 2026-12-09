#!/bin/bash
# probe_loaddb.sh <install> — map ticket #687: KILL TRANSACTION against a running CS-mode loaddb (its load session
# and worker transactions). Prints how long loaddb lives after the kill, its exit code and its last lines.
# Rewrites the install's cubrid.conf (restored on exit). Port 1700 (claimed as ws687).
set -u
INST="${1:?install}"; DB=ws687l
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
OUT=$WS/.git_ignored_dir/scratch/ws-687/probe/out-loaddb-${TAG:-x}-$(date +%s)
mkdir -p "$OUT/db/$DB" "$OUT/confbak"
export CUBRID="$INST" CUBRID_DATABASES="$OUT/db" PATH="$INST/bin:$PATH" LD_LIBRARY_PATH="$INST/lib:${LD_LIBRARY_PATH:-}"
export CUBRID_TMP=/home/cubrid/.r687tmp; mkdir -p $CUBRID_TMP
cp "$INST/conf/cubrid.conf" "$OUT/confbak/"
cleanup() { "$CTL" stop "$DB" > "$OUT/final.stop" 2>&1; cp "$OUT/confbak/cubrid.conf" "$INST/conf/"; }
trap cleanup EXIT
printf '[common]\ncubrid_port_id=1700\ndata_buffer_size=512M\nmax_clients=100\nlog_max_archives=0\n' > "$OUT/probe.conf"
(cd $WS && CONF=$OUT/probe.conf CUBRID=$INST just conf > "$OUT/conf.out" 2>&1) || { echo "ABORT: conf"; exit 2; }
(cd "$OUT/db/$DB" && cubrid createdb --db-volume-size=512M --log-volume-size=256M $DB en_US.utf8 > "$OUT/createdb.out" 2>&1) || { echo "ABORT: createdb"; exit 2; }
"$CTL" start "$DB" > "$OUT/start.out" 2>&1 || { echo "ABORT: start"; exit 2; }
csql -u dba $DB -c "create table l (id int, pad varchar(200))" > "$OUT/schema.out" 2>&1
{ echo '%class l (id pad)'; awk 'BEGIN { for (i = 1; i <= 4000000; i++) printf "%d '"'"'%0150d'"'"'\n", i, i }'; } > "$OUT/l.data"
ms() { echo $(( $(date +%s%N) / 1000000 )); }
s0=$(ms)
cubrid loaddb -C -u dba -d "$OUT/l.data" --no-statistics $DB > "$OUT/loaddb.out" 2>&1 &
L=$!
sleep 4
cubrid tranlist $DB > "$OUT/tranlist.out" 2>&1
trs=$(/usr/bin/grep -i -E 'loaddb|load' "$OUT/tranlist.out" | sed -E 's/^ *([0-9]+).*/\1/' | tr '\n' ' ')
t=$(ms)
for tr in $trs; do csql -u dba $DB -c "kill transaction $tr" >> "$OUT/kill.out" 2>&1; break; done
wait $L; rc=$?
echo "P loaddb killed tran=$(echo $trs | cut -d' ' -f1) (loaddb transactions: $trs) exit=$rc ended $(( $(ms) - t )) ms after the kill, $(( $(ms) - s0 )) ms after its start | $(tail -2 "$OUT/loaddb.out" | tr '\n' ' ' | cut -c1-200) | $(tr '\n' ' ' < "$OUT/kill.out" | cut -c1-80)"
echo "INFO rows loaded: $(csql -u dba $DB -c 'select count(*) from l' 2>&1 | /usr/bin/grep -E '^ +[0-9]+' | tr -d ' ') ; tranlist rows left: $(cubrid tranlist $DB 2> /dev/null | /usr/bin/grep -c -i load) ; fingerprint $(sha256sum $INST/lib/libcubrid.so | cut -c1-12) ; OUT=$OUT"
