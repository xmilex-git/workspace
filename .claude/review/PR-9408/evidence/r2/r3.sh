#!/bin/bash
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9408; L=$1; bash $S/srv.sh $L start
for f in p7 p8 par2; do bash $S/q.sh $L $S/$f.sql > $S/$f.$L.out & done; wait; bash $S/srv.sh $L stop
