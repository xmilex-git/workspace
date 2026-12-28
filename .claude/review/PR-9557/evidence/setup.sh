L=$1; G=$2; . $P0/sh/lib.sh
cubrid createdb --db-volume-size=64M --log-volume-size=64M $DB en_US.utf8 > $O/create.log 2>&1 || { echo "$L $G createdb failed"; exit 1; }
csql -S -u dba $DB -c "create table t_rdy (a int, b int, c int, d int, e int, f int, g int)" > /dev/null
