#!/bin/bash
# $1 case name  $2 create  $3 drop ; own SA database per case, develop release 8f58b3a
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9477; I=$S/runtime/b8-release/CUBRID
export CUBRID=$I CUBRID_DATABASES=$S/db/drop-$1 CUBRID_TMP=/home/cubrid/.r94pb LD_LIBRARY_PATH=$I/lib CUBRID_MSG_LANG=en_US PATH=$I/bin:/usr/bin:/bin
mkdir -p $CUBRID_DATABASES; cd $CUBRID_DATABASES; : > databases.txt; cubrid createdb --db-volume-size=64M --log-volume-size=64M d1 en_US.utf8 > create.log 2>&1
csql -S -u dba -c "$2" d1 > c.out 2>&1; timeout 40 csql -S -u dba -c "$3" d1 > d.out 2>&1; rc=$?
echo "$1: drop exit=$rc $(grep -hE 'ERROR|OK' d.out | head -1) left=$(csql -S -u dba -t -N -c "select count(*) from db_class where is_system_class='NO'" d1 | tr -d ' \n')"
