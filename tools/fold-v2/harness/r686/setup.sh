#!/bin/bash
# setup.sh <install> [extra conf line]: writes the probe conf (claimed port, 512M buffer, engine defaults otherwise)
# into the install, creates the db if missing, starts the server. An install this session does not own is passed
# as a copy under the scratch directory.
set -u
H=/home/cubrid/dev/workspace/tools/fold-v2/harness/r686
. $H/env.sh "$1"
CONF=$R686/$TAG.conf
printf '[common]\ncubrid_port_id=1700\ndata_buffer_size=512M\nmax_clients=100\nstored_procedure=yes\nlog_max_archives=0\n' > $CONF
[ -n "${2:-}" ] && printf '%s\n' "$2" >> $CONF
cp -f $CONF $CUBRID/conf/cubrid.conf
if [ ! -f "$CUBRID_DATABASES/databases.txt" ] || ! /usr/bin/grep -q "^$DB" "$CUBRID_DATABASES/databases.txt"; then
  mkdir -p $CUBRID_DATABASES/$DB && (cd $CUBRID_DATABASES/$DB && cubrid createdb --db-volume-size=64M --log-volume-size=64M $DB en_US.utf8 > $R686/$TAG.createdb.out 2>&1)
  csql -S -u dba $DB -c "create table t (id int primary key, v int); insert into t values (1,0),(2,0),(3,0);" >> $R686/$TAG.createdb.out 2>&1
fi
bash $CTL start $DB > $R686/$TAG.start.out 2>&1
/usr/bin/grep -E '^RESULT' $R686/$TAG.start.out
