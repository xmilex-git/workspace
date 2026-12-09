# source: env.sh <install>   (r685 probes; port 1700 / broker 36000 block)
R685=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/fold-v2/r685
WS=/home/cubrid/dev/workspace
export CUBRID="$1"
export PATH="$CUBRID/bin:/usr/bin:/bin:$PATH"
export LD_LIBRARY_PATH="$CUBRID/lib:$CUBRID/cci/lib"
export CUBRID_DATABASES="$R685/db-$(basename "$CUBRID")"
export CUBRID_TMP=${R685TMP:-/home/cubrid/.r685tmp}
mkdir -p "$CUBRID_DATABASES" "$CUBRID_TMP"
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
DB=r685
