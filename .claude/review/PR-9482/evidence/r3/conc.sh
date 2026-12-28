. /home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9482/r3/env.sh trace; export DB=rv9482new
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9482/r3; P=/home/cubrid/dev/workspace/.claude/review/PR-9482/tla/pred-slots/traces
export CUBRID_DATABASES=/bench/ssd/pr9482-r3/trace; cd $CUBRID_DATABASES; export DB=rv9482tr
cp $S/new-debug.conf.mine $CUBRID/conf/cubrid.conf; sed -i '/^read_only/d;/^use_system_malloc/d' $CUBRID/conf/cubrid.conf
sed -i 's/^BROKER_PORT .*=30000/BROKER_PORT =25501/;s/^BROKER_PORT .*=33000/BROKER_PORT =25502/;s/^APPL_SERVER_SHM_ID .*=30000/APPL_SERVER_SHM_ID =25501/;s/^APPL_SERVER_SHM_ID .*=33000/APPL_SERVER_SHM_ID =25502/;s/^MASTER_SHM_ID .*/MASTER_SHM_ID =25503/' $CUBRID/conf/cubrid_broker.conf
/usr/bin/grep -E "^cubrid_port_id" $CUBRID/conf/cubrid.conf; /usr/bin/grep -E "PORT|SHM_ID" $CUBRID/conf/cubrid_broker.conf
[ -f rv9482tr ] || cubrid createdb --db-volume-size=64M --log-volume-size=64M $DB en_US.utf8 > createdb.out 2>&1 < /dev/null
$CTL start $DB > start.out 2>&1; /usr/bin/grep RESULT start.out
cubrid broker start > br.out 2>&1 < /dev/null; tail -1 br.out
U=jdbc:cubrid:localhost:25502:$DB:::; CP=$CUBRID/jdbc/cubrid_jdbc.jar:.
cp $P/T9482.java .; javac -cp $CP T9482.java && java -cp $CP T9482 $U setup
for m in unlocked conc; do rm -f bt.raw; sudo -n $(command -v bpftrace) $S/trace.bt -o bt.raw > bt.err 2>&1 &
 for i in $(seq 1 40); do /usr/bin/grep -q ready bt.raw 2>/dev/null && break; sleep 0.5; done
 timeout 50 java -cp $CP T9482 $U $m; sleep 1; sudo -n pkill -INT -f "bpftrace $S/trace.bt"; sleep 1; cp bt.raw $S/$m-new.raw; /usr/bin/grep -c . $S/$m-new.raw; done
cubrid broker stop > /dev/null 2>&1 < /dev/null; $CTL stop $DB > stop.out 2>&1; /usr/bin/grep RESULT stop.out
