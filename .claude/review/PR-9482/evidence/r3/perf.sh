# perf.sh: user instructions of the server for one prepared SELECT by primary key, old and new release in turn
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9482/r3; E=/home/cubrid/dev/workspace/.claude/review/PR-9482/evidence/r2
. $S/env.sh $1; export CUBRID=$S/$1-release DB=rv9482$1; export PATH=$CUBRID/bin:$PATH LD_LIBRARY_PATH=$CUBRID/lib:$CUBRID/cci/lib CUBRID_DATABASES=/bench/ssd/pr9482-r3/$1-rel; mkdir -p $CUBRID_DATABASES; cd $CUBRID_DATABASES; touch databases.txt
[ $1 = old ] && B=253 || B=255
/usr/bin/grep -v '^read_only' /home/cubrid/dev/workspace/.git_ignored_dir/conf/$DB.conf > $CUBRID/conf/cubrid.conf
sed -i "s/^BROKER_PORT .*=30000/BROKER_PORT =${B}01/;s/^BROKER_PORT .*=33000/BROKER_PORT =${B}02/;s/^APPL_SERVER_SHM_ID .*=30000/APPL_SERVER_SHM_ID =${B}01/;s/^APPL_SERVER_SHM_ID .*=33000/APPL_SERVER_SHM_ID =${B}02/;s/^MASTER_SHM_ID .*/MASTER_SHM_ID =${B}03/" $CUBRID/conf/cubrid_broker.conf
[ -f $DB ] || cubrid createdb --db-volume-size=128M --log-volume-size=64M $DB en_US.utf8 > createdb.out 2>&1 < /dev/null
$CTL start $DB > start.out 2>&1; /usr/bin/grep RESULT start.out; cubrid broker start > br.out 2>&1 < /dev/null; tail -1 br.out
cp $E/P9482.java .; CP=$CUBRID/jdbc/cubrid_jdbc.jar:.; javac -cp $CP P9482.java; U="jdbc:cubrid:localhost:${B}02:$DB:::?charSet=UTF-8"; J="java -cp $CP P9482"
timeout 100 $J "$U" setup > setup.out 2>&1; tail -2 setup.out
q="select v from h16 where id = ?"; $J "$U" run "$q" 50 > /dev/null
for r in 1 2 3 4 5; do sudo -n $(command -v perf) stat -x, -e instructions:u -p $(srvpid) -o perf.txt & sleep 1; $J "$U" run "$q" 5000 > r.txt; sudo -n pkill -INT -f "instructions:u -p $(srvpid) "; wait $!; echo "$1 instr/exec $(awk -F, '/instructions/{printf "%.0f", $1/5000}' perf.txt)"; done
cubrid broker stop > /dev/null 2>&1 < /dev/null; $CTL stop $DB > stop.out 2>&1; /usr/bin/grep RESULT stop.out
