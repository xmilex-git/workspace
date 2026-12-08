#!/bin/bash
# t_unreach.sh <install> [conf-line]: time the tools against an unreachable host
I="$1"; O=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/ws694
export CUBRID=$I CUBRID_DATABASES=$I/databases LD_LIBRARY_PATH=$I/lib PATH=$I/bin:$PATH ; cd $O
t() { local s=$(date +%s.%N); timeout 150 "$@" > $O/last.out 2>&1; local rc=$?; printf '%s rc=%s %.1fs | %s\n' "$*" $rc $(echo "$(date +%s.%N) - $s" | bc) "$(head -c 200 $O/last.out | tr '\n' ' ')"; }
t cubrid compactdb -C nodb@192.0.2.1
t cubrid lockdb nodb@192.0.2.1
t csql -u dba -c "select 1" nodb@192.0.2.1
mkdir -p $O/ul
t cubrid checkdb -C nodb@192.0.2.1
t cubrid unloaddb -C -s -O $O/ul nodb@192.0.2.1
t cubrid loaddb -C -u dba -d /dev/null nodb@192.0.2.1
