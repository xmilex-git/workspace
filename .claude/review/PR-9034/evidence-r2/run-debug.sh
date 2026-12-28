D=$(dirname $0); source $D/env.sh head-debug
command -v cubrid
cd $CUBRID_DATABASES && [ -f pr9034 ] || cubrid createdb --db-volume-size=128M --log-volume-size=128M pr9034 en_US.utf8 > $D/createdb-head-debug.out 2>&1
/home/cubrid/dev/workspace/.agents/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh start pr9034 | head -3
bash $D/all.sh head-debug
/home/cubrid/dev/workspace/.agents/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh stop pr9034 | /usr/bin/grep -E "RESULT|MASTER"
