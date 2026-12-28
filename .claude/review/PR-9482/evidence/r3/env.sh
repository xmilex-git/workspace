# env.sh <old|base|new>: environment of one install
R=/home/cubrid/dev/workspace; S=$R/.git_ignored_dir/scratch/pr9482/r3; T=$1
export CUBRID=$S/$T-debug DB=rv9482$T CUBRID_DATABASES=/bench/ssd/pr9482-r3/$T
export PATH=$CUBRID/bin:$PATH LD_LIBRARY_PATH=$CUBRID/lib:$CUBRID/cci/lib
CTL=$R/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
mkdir -p $CUBRID_DATABASES; cd $CUBRID_DATABASES; touch databases.txt
srvpid () { local p; for p in $(pgrep -u cubrid cub_server); do tr '\0' ' ' < /proc/$p/cmdline | /usr/bin/grep -q " $DB " && echo $p; done | head -1; }
