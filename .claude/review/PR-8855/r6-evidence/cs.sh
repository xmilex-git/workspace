set -e
W=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr8855
export CUBRID=$W/runtime/head/CUBRID CUBRID_DATABASES=$W/r6/db-cs CUBRID_TMP=$W/r6/tmp
export PATH=$CUBRID/bin:$PATH LD_LIBRARY_PATH=$CUBRID/lib
mkdir -p $CUBRID_DATABASES $CUBRID_TMP; cd $CUBRID_DATABASES; touch databases.txt
cd /home/cubrid/dev/workspace && CONF=$W/../../conf/r8855h6.conf just conf >/dev/null
cd $CUBRID_DATABASES
cubrid createdb --db-volume-size=64M --log-volume-size=64M r6cs en_US.utf8 > create.out 2>&1
SC=/home/cubrid/dev/workspace/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
bash $SC start r6cs > start.out 2>&1 || { cat start.out; exit 1; }
csql -u dba r6cs@localhost -i $W/r6/setup.sql > $W/r6/setup-cs.out 2>&1
csql -u dba r6cs@localhost -i $W/r6/probe.sql > $W/r6/probe-cs.out 2>&1 || echo "csql exit $?"
bash $SC stop r6cs > stop.out 2>&1; tail -2 stop.out
