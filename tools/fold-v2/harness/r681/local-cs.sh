#!/usr/bin/env bash
# local-cs.sh <install> <tag>  — DBLINK statements of #681 through a running server of <install> (CS csql),
# against the remote broker on R_BPORT. Output: $S/l-<tag>/out-cs.txt. Starts and stops its own server.
set -u
inst="$1"; tag="$2"
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/ws-681
D="$S/l-$tag"
BPORT="${R_BPORT:-36310}"
export CUBRID="$inst" PATH="$inst/bin:$PATH" LD_LIBRARY_PATH="$inst/lib:$inst/cci/lib"
export CUBRID_DATABASES="$D/db" CUBRID_TMP="$S/u$tag" CUBRID_CONF_FILE="$D/cubrid.conf"
export CUBRID_SERVER_CTL_LOGDIR="$D/ctl"
CTL=/home/cubrid/dev/workspace/.agents/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
mkdir -p "$D/db/ldb" "$CUBRID_TMP" "$D/ctl"
printf '[common]\ndata_buffer_size=512M\nmax_clients=50\ncubrid_port_id=%s\n%s\n' "${L_PORT:-1704}" "${L_EXTRA_CONF:-}" > "$D/cubrid.conf"
if [ ! -f "$D/db/databases.txt" ]; then
  ( cd "$D/db/ldb" && cubrid createdb --db-volume-size=64M --log-volume-size=64M ldb en_US.utf8 ) > "$D/createdb.log" 2>&1 || { echo "createdb FAILED"; tail -5 "$D/createdb.log"; exit 1; }
fi
cat > "$D/q.sql" <<EOF
drop server if exists srv681;
create server srv681 (host='127.0.0.1', port=$BPORT, dbname=rdb, user=dba);
select * from dblink(srv681, 'select a, b from rt') as t(a int, b varchar(20));
select a, b from rt@srv681;
insert into rt@srv681 values (2, 'from-local');
select count(*) from rt@srv681;
delete from rt@srv681 where a = 2;
drop server srv681;
EOF
"$CTL" start ldb | tail -1
cubrid_rel | tail -1 > "$D/out-cs.txt"
csql -u dba ldb@localhost -i "$D/q.sql" >> "$D/out-cs.txt" 2>&1; echo "csql rc=$?" >> "$D/out-cs.txt"
"$CTL" stop ldb | tail -1
/usr/bin/grep -v -E '^$' "$D/out-cs.txt" | sed -E 's/ \([0-9.]+ sec\)//g'
ls "$D"/db/ldb/core* "$D"/core* 2>/dev/null
