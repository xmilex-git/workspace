# usage: bash run.sh <label> [malloc]  -- SA run of setup + probe on runtime/<label>
set -e
L=$1; W=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr8855
export CUBRID=$W/runtime/$L/CUBRID CUBRID_DATABASES=$W/r6/db-$L${2:+-$2}
export PATH=$CUBRID/bin:$PATH LD_LIBRARY_PATH=$CUBRID/lib:$CUBRID/cci/lib
if [ -n "$2" ]; then cp -n $CUBRID/conf/cubrid.conf $CUBRID/conf/cubrid.conf.orig; grep -q '^use_system_malloc' $CUBRID/conf/cubrid.conf || echo 'use_system_malloc=yes' >> $CUBRID/conf/cubrid.conf; export MALLOC_CHECK_=3 MALLOC_PERTURB_=165; fi
mkdir -p $CUBRID_DATABASES; cd $CUBRID_DATABASES
[ -f databases.txt ] || touch databases.txt
cubrid createdb --db-volume-size=64M --log-volume-size=64M r6db en_US.utf8 > create.out 2>&1
csql -S -u dba r6db -i $W/r6/setup.sql > $W/r6/setup-$L${2:+-$2}.out 2>&1
csql -S -u dba r6db -i $W/r6/probe.sql > $W/r6/probe-$L${2:+-$2}.out 2>&1 || echo "csql exit $?"
cubrid deletedb r6db >/dev/null 2>&1 || true
if [ -n "$2" ]; then mv $CUBRID/conf/cubrid.conf.orig $CUBRID/conf/cubrid.conf; fi
