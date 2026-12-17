#!/bin/bash
# setup2.sh <label>: SA createdb radb + perf tables (t_plain 2M non-OOS, t_oos 50k with 5000 B OOS doc) and the
# correctness tables (t, o, tp) from r1's correctness-load.sql
set -u
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr8848
L=$1
export CUBRID=$S/runtime/$L/CUBRID PATH=$S/runtime/$L/CUBRID/bin:/usr/bin:/bin LD_LIBRARY_PATH=$S/runtime/$L/CUBRID/lib CUBRID_DATABASES=$S/db/$L CUBRID_TMP=$S/t/$L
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
cat $S/../../../.claude/review/PR-8848/evidence/correctness-load.sql >> load.sql
csql -S -u dba -i load.sql radb > load.log 2>&1; tail -3 load.log
echo "$L loaded"
