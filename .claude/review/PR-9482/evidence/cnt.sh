. /home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9482/runtime/env.sh $1; cd $CUBRID_DATABASES
sym=$(nm $CUBRID/lib/libcubrid.so | awk '/ T .*stx_map_stream_to_func_pred/{print $3}')
{ for i in $(seq 1 20); do echo "select v from ph where id=5;"; done; } > c1.sql; { for i in $(seq 1 20); do echo "update ph set v=v+1 where id=5;"; done; } > c2.sql
csql -u dba -i c1.sql rdb > /dev/null; csql -u dba -i c2.sql rdb >/dev/null
for q in c1 c2; do sudo -n timeout 6 /home/cubrid/.nix-profile/bin/bpftrace -e "uprobe:$CUBRID/lib/libcubrid.so:$sym { @n = count(); }" > $R/cnt-$1-$q.txt 2>&1 & sleep 3; csql -u dba -i $q.sql rdb > /dev/null; wait; echo "$1 $q: $(/usr/bin/grep '@n' $R/cnt-$1-$q.txt || echo '@n: 0')"; done
