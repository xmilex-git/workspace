#!/bin/bash
# usage: bash rowcmp.sh : dump every user table of the size-probe DBs of develop release (rb) and head release (rh) in SA mode, count differing lines
WS=/home/cubrid/dev/workspace; R=$WS/.git_ignored_dir/scratch/pr8940/runtime; O=$WS/.git_ignored_dir/scratch/pr8940/r5/out/rowcmp
mkdir -p $O
dumpdb () { local inst=$1 run=$2 db=$3 out=$4
  ( export CUBRID=$inst PATH=$inst/bin:/usr/bin:/bin CUBRID_DATABASES=$R/$run/dbs LD_LIBRARY_PATH=$inst/lib CUBRID_TMP=$HOME/ctmp/cmp
    mkdir -p $CUBRID_TMP; cd $R/$run
    for t in $(csql -u dba -S -c "select class_name from db_class where is_system_class = 'NO' order by 1" $db 2>/dev/null | grep -E "^ +'" | tr -d " '"); do
      echo "== $t"; csql -u dba -S -c "select * from [$t] order by 1" $db 2>&1 | grep -vE "^ *$|rows selected|^Current transaction|^=+$"
    done ) > $out; }
for d in $R/*-rb; do
  run=$(basename $d .rb); run=${run%-rb}
  [ -d $R/$run-rh ] || continue
  for db in $(awk 'NR > 1 {print $1}' $d/dbs/databases.txt); do
    base=${db%rb}
    dumpdb $R/base-release/CUBRID $run-rb $db $O/$base-rb.txt
    dumpdb /home/cubrid/release/CUBRID-PR8940 $run-rh ${base}rh $O/$base-rh.txt
    echo "$run/$base tables=$(grep -c '^== ' $O/$base-rb.txt) lines=$(wc -l < $O/$base-rb.txt) diff=$(diff $O/$base-rb.txt $O/$base-rh.txt | grep -c '^[<>]')"
  done
done
