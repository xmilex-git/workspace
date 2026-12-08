#!/bin/bash
# t_refused.sh <install>: the tools from a network namespace against the host end of a veth, where no cub_master
# listens on the install's port (connection refused), and against the unreachable 192.0.2.1
I="$1"; O=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/ws694
NS=ws694; HOSTIP=10.94.0.1; NSIP=10.94.0.2
S=/usr/bin/sudo; IP=/usr/sbin/ip
cleanup() { $S $IP netns del $NS > /dev/null 2>&1; $S $IP link del ${NS}h > /dev/null 2>&1; }
trap cleanup EXIT
$S $IP netns add $NS || exit 2
$S $IP link add ${NS}h type veth peer name ${NS}n; $S $IP link set ${NS}n netns $NS
$S $IP addr add $HOSTIP/24 dev ${NS}h; $S $IP link set ${NS}h up
$S $IP netns exec $NS $IP addr add $NSIP/24 dev ${NS}n; $S $IP netns exec $NS $IP link set ${NS}n up; $S $IP netns exec $NS $IP link set lo up
cat > $O/ns.sh <<E2
#!/bin/bash
export CUBRID="$I" CUBRID_DATABASES="$I/databases" PATH="$I/bin:\$PATH" LD_LIBRARY_PATH="$I/lib"
cd $O && exec "\$@"
E2
chmod +x $O/ns.sh
t() { local s=$(date +%s.%N); timeout 40 $S $IP netns exec $NS $S -u cubrid $O/ns.sh "$@" > $O/last.out 2>&1; local rc=$?; printf '%s rc=%s %.1fs | %s\n' "$*" $rc $(echo "$(date +%s.%N) - $s" | bc) "$(head -c 160 $O/last.out | tr '\n' ' ')"; }
mkdir -p $O/ul
python3 $O/silent.py $HOSTIP 1523 & SP=$!; sleep 1
for h in $HOSTIP; do
t cubrid compactdb -C nodb@$h
t cubrid lockdb nodb@$h
t cubrid checkdb -C nodb@$h
t cubrid unloaddb -C -s -O $O/ul nodb@$h
t cubrid loaddb -C -u dba -d /dev/null nodb@$h
t csql -u dba -c "select 1" nodb@$h
done; kill $SP
