#!/bin/bash
# setup.sh <run-dir>: 256M buffer in both installs, createdb radb, load t_oos (200k rows, 5000 B OOS doc)
R=$1
for i in $R/install-*; do sed -i 's/^data_buffer_size=.*/data_buffer_size=256M/' $i/conf/cubrid.conf; grep ^data_buffer_size $i/conf/cubrid.conf; done
mkdir -p $CUBRID_DATABASES/radb && cd $CUBRID_DATABASES/radb
cubrid createdb --db-volume-size=3G --log-volume-size=512M radb en_US.utf8 > create.log 2>&1 || { cat create.log; exit 1; }
csql -S -u dba -i $R/kit/load.sql radb > load.log 2>&1; tail -2 load.log
csql -S -u dba -c "SELECT COUNT(*), SUM(BIT_LENGTH(doc)) FROM t_oos" radb
ls -la $CUBRID_DATABASES/radb
