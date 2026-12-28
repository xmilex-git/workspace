W=/home/cubrid/dev/workspace; S=$W/.git_ignored_dir/scratch/pr9465; B=/bench/ssd/pr9465; CTL=$W/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh; mkdir -p $S/out
arm () { A=$1 I=$B/inst/$1; case $1 in base-release) P=1759 D=p9465rb;; head-release) P=1760 D=p9465rh;; base-debug) P=1761 D=p9465db;; head-debug) P=1762 D=p9465dh;; esac; O=$B/db/$A; mkdir -p $O $I/var; cd $O
 export CUBRID=$I PATH=$I/bin:/usr/bin:/bin:$PATH CUBRID_DATABASES=$O LD_LIBRARY_PATH=$I/lib:$I/cci/lib CUBRID_TMP=$I/var CUBRID_MSG_LANG=en_US CUBRID_CHARSET=en_US; }
up () { { printf '[common]\nlog_buffer_size=64M\ndata_buffer_size=512M\nmax_clients=50\nauto_restart_server=no\nstored_procedure=no\ndouble_write_buffer_size=0\ncubrid_port_id=%s\n' $P; printf '%s\n' "$@"; } > $I/conf/cubrid.conf
 touch databases.txt; grep -q "^$D" databases.txt || cubrid createdb --db-volume-size=512M --log-volume-size=128M $D en_US.utf8 > create.log 2>&1 || { tail -3 create.log; return 1; }
 CUBRID_SERVER_CTL_LOGDIR=$O $CTL start $D > start.log 2>&1; grep -q 'RESULT: OK' start.log || { tail -8 start.log; return 1; }; SPID=$(for p in $(pgrep -x cub_server); do [ "$(readlink /proc/$p/exe)" = "$I/bin/cub_server" ] && echo $p; done | head -1); }
down () { CUBRID_SERVER_CTL_LOGDIR=$O $CTL stop $D > stop.log 2>&1; grep -oE '(RESULT|MASTER).*' stop.log | tr '\n' ' '; echo; }
