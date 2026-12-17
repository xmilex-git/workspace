#!/bin/bash
# usage: setup.sh <label>   (label = head-release | base-release | head-debug | base-debug)
set -u
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr8848
L=$1
export CUBRID=$S/runtime/$L/CUBRID
export PATH=$CUBRID/bin:/usr/bin:/bin
export LD_LIBRARY_PATH=$CUBRID/lib:$CUBRID/cci/lib
export CUBRID_DATABASES=$S/db/$L
export CUBRID_TMP=$S/t/$L
mkdir -p $CUBRID_DATABASES/radb $CUBRID_TMP
cd $CUBRID_DATABASES/radb
[ -f $CUBRID_DATABASES/databases.txt ] || touch $CUBRID_DATABASES/databases.txt
cubrid createdb --db-volume-size=1G --log-volume-size=256M radb en_US.utf8 > create.log 2>&1 || { cat create.log; exit 1; }
cat > load.sql <<'SQL'
CREATE TABLE t_plain (id INT, name VARCHAR(64));
INSERT INTO t_plain SELECT LEVEL, MD5(TO_CHAR(LEVEL)) FROM db_root CONNECT BY LEVEL <= 1000000;
INSERT INTO t_plain SELECT id + 1000000, name FROM t_plain;
COMMIT;
CREATE TABLE t_oos (id INT, name VARCHAR(64), pad BIT VARYING, doc BIT VARYING);
INSERT INTO t_oos SELECT LEVEL, MD5(TO_CHAR(LEVEL)), CAST(REPEAT(X'11', 1200) AS BIT VARYING), CAST(REPEAT(X'AA', 5000) AS BIT VARYING) FROM db_root CONNECT BY LEVEL <= 50000;
COMMIT;
SQL
csql -S -u dba -i load.sql radb > load.log 2>&1; tail -3 load.log
cubrid spacedb -S radb 2>&1 | tail -15
