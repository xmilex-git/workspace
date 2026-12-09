# source: env.sh <install>   (#686 probes; claimed port 1700 / broker block 36000, db r686)
R686=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/fold-v2/r686
WS=/home/cubrid/dev/workspace
export CUBRID="$1"
export PATH="$CUBRID/bin:/usr/bin:/bin:$PATH"
export LD_LIBRARY_PATH="$CUBRID/lib:$CUBRID/cci/lib"
TAG=$(basename "$(dirname "$CUBRID")")-$(basename "$CUBRID")
export CUBRID_DATABASES="$R686/db-$TAG"
export CUBRID_TMP=/home/cubrid/.r686tmp
mkdir -p "$CUBRID_DATABASES" "$CUBRID_TMP"
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
DB=r686
