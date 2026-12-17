#!/bin/bash
# setup2.sh <run-dir>: createdb radb2 and load the author's fixture (perf_heap_14500, perf_overflow_22000)
R=$1
mkdir -p $CUBRID_DATABASES/radb2 && cd $CUBRID_DATABASES/radb2
cubrid createdb --db-volume-size=6G --log-volume-size=512M radb2 en_US.utf8 > create.log 2>&1 || { cat create.log; exit 1; }
csql -S -u dba -i $R/kit/fixture.sql radb2 > load.log 2>&1; tail -4 load.log
csql -S -u dba -c "SELECT COUNT(*) FROM perf_heap_14500; SELECT COUNT(*) FROM perf_overflow_22000" radb2 | grep -E '^ +[0-9]+'
ls -la $CUBRID_DATABASES/radb2
