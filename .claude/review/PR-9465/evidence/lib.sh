W=/home/cubrid/dev/workspace; S=$W/.git_ignored_dir/scratch/pr9465; CTL=$W/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
arm () { A=$1 I=$HOME/pr9465/$1; case $1 in base-release) P=1753 D=p9465rb;; head-release) P=1754 D=p9465rh;; base-debug) P=1755 D=p9465db;; head-debug) P=1756 D=p9465dh;; esac; O=$S/db/$A; mkdir -p $O; cd $O
 export CUBRID=$I PATH=$I/bin:/usr/bin:/bin:$PATH CUBRID_DATABASES=$O LD_LIBRARY_PATH=$I/lib:$I/cci/lib CUBRID_TMP=$I/var CUBRID_MSG_LANG=en_US CUBRID_CHARSET=en_US MALLOC_TRIM_THRESHOLD_=0; mkdir -p $I/var; }
up () { { printf '[common]\nlog_buffer_size=%s\ndata_buffer_size=%s\nmax_clients=100\nauto_restart_server=no\nstored_procedure=no\ndouble_write_buffer_size=0\ncubrid_port_id=%s\n' "${LB:-64M}" "${DB:-512M}" $P; printf '%s\n' "$@"; } > $I/conf/cubrid.conf
 touch databases.txt; grep -q "^$D" databases.txt || cubrid createdb --db-volume-size=512M --log-volume-size=128M $D en_US.utf8 > create.log 2>&1 || { tail -3 create.log; return 1; }
 CUBRID_SERVER_CTL_LOGDIR=$O $CTL start $D > start.log 2>&1; grep -q 'RESULT: OK' start.log || { tail -8 start.log; return 1; }; SPID=$(for p in $(pgrep -x cub_server); do [ "$(readlink /proc/$p/exe)" = "$I/bin/cub_server" ] && echo $p; done | head -1); }
down () { CUBRID_SERVER_CTL_LOGDIR=$O $CTL stop $D > stop.log 2>&1; grep -oE '(RESULT|MASTER).*' stop.log | tr '\n' ' '; echo; }
