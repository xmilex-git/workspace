# usage: . env.sh head|base
V=$1
WS=/home/cubrid/dev/workspace
R=$WS/.git_ignored_dir/scratch/pr8968/run
export CUBRID=$HOME/optdebug/CUBRID-pr8968-tla-$V
export PATH=$CUBRID/bin:$PATH
export LD_LIBRARY_PATH=$CUBRID/lib
export CUBRID_DATABASES=$R/dbs-$V
export CUBRID_TLA_TRACE=$R/$V/trace.log
export CUBRID_TLA_CLONE_DELAY_FILE=$R/$V/arm-delay
export CUBRID_TLA_PRUNE_FILE=$R/$V/arm-prune
DB=px$V
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
mkdir -p $CUBRID_DATABASES $R/$V
