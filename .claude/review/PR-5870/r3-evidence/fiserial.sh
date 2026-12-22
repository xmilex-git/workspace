#!/bin/bash
. $init_path/init.sh
init test
db=dbfis
mkdir -p $db; cd $db; cubrid_createdb $db --db-volume-size=20M --log-volume-size=20M > /dev/null 2>&1; cd ..
cubrid server start $db > /dev/null 2>&1
csql -udba -c "create serial s1 start with 1 increment by 1" $db > c.out 2>&1
csql -udba -c "set system parameters 'fault_injection_ids=200001'" $db > fi.out 2>&1
cat > a.sql <<'EOF'
set transaction lock timeout 10;
create table rbt (a int);
insert into rbt values (1);
rollback;
EOF
csql -udba --no-auto-commit -i a.sql $db > a.out 2>&1 < /dev/null &
apid=$!
sleep 4
csql -udba -l -c "show transaction tables where client_program = 'csql' and client_pid = $apid" $db > b.out 2>&1
alive=no; kill -0 $apid 2>/dev/null && alive=yes
w=`grep -E "Wait_msecs[[:space:]]*:" b.out | sed 's/.*: *//' | tr -d ' '`
s=`grep -E "State[[:space:]]*:" b.out | sed 's/.*: *//' | tr '\n' ' '`
if [ "$alive" = yes ] && [ "$w" = 10000 ]; then write_ok "rollback held, Wait_msecs $w, state $s"; else write_nok "alive $alive w [$w] state [$s] a: `cat a.out` b: `head -40 b.out` fi: `cat fi.out` c: `cat c.out`"; fi
echo "FI-RESULT alive=$alive w=$w state=$s"
xkill_pid $apid; wait $apid 2>/dev/null
pkill -9 -f "cub_server $db"; sleep 2
cubrid deletedb $db > /dev/null 2>&1 < /dev/null
finish
