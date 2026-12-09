#!/usr/bin/env bash
# local-sa.sh <install> <tag>  — run the DBLINK statements of #681 from a standalone csql of <install>
# against the remote broker on R_BPORT. Output: $S/l-<tag>/out.txt
set -u
inst="$1"; tag="$2"
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/ws-681
D="$S/l-$tag"
BPORT="${R_BPORT:-36310}"
export CUBRID="$inst" PATH="$inst/bin:$PATH" LD_LIBRARY_PATH="$inst/lib:$inst/cci/lib"
export CUBRID_DATABASES="$D/db" CUBRID_TMP="$S/u$tag" CUBRID_CONF_FILE="$D/cubrid.conf"
mkdir -p "$D/db/ldb" "$CUBRID_TMP"
printf '[common]\ndata_buffer_size=512M\nmax_clients=50\ncubrid_port_id=%s\n' "${L_PORT:-1704}" > "$D/cubrid.conf"
if [ ! -f "$D/db/databases.txt" ]; then
  ( cd "$D/db/ldb" && cubrid createdb --db-volume-size=64M --log-volume-size=64M ldb en_US.utf8 ) > "$D/createdb.log" 2>&1 || { echo "createdb FAILED"; tail -5 "$D/createdb.log"; exit 1; }
fi
cat > "$D/q.sql" <<EOF
drop server if exists srv681;
create server srv681 (host='127.0.0.1', port=$BPORT, dbname=rdb, user=dba);
select * from dblink(srv681, 'select a, b from rt') as t(a int, b varchar(20));
select a, b from rt@srv681;
drop server srv681;
EOF
cubrid_rel | tail -1 > "$D/out.txt"
csql -S -u dba ldb -i "$D/q.sql" >> "$D/out.txt" 2>&1; echo "csql rc=$?" >> "$D/out.txt"
cat "$D/out.txt"
