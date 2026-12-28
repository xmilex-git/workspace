# usage: source env.sh <head-debug|head-release>
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9034
export CUBRID=$S/runtime/$1/CUBRID
export CUBRID_DATABASES=$S/db-$1
export CUBRID_TMP=$S/t-$1
export PATH=$CUBRID/bin:$PATH
export LD_LIBRARY_PATH=$CUBRID/lib:$CUBRID/cci/lib:${LD_LIBRARY_PATH:-}
mkdir -p $CUBRID_DATABASES $CUBRID_TMP
