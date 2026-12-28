#!/bin/bash
# usage: run_race.sh <head|base> <perturb 0|1> <probe 0|1> [b_delay c_delay]
set -u
side=$1; perturb=$2; probe=$3; run=${4:-0}; bd=0.2; cd_=6
R=/home/cubrid/dev/workspace; S=$R/.git_ignored_dir/scratch/pr8985
case $side in head) t=h;; base) t=b;; esac
db=pr8985$t
export CUBRID=$S/runtime/$side/CUBRID PATH=$S/runtime/$side/CUBRID/bin:/usr/bin:/bin LD_LIBRARY_PATH=$S/runtime/$side/CUBRID/lib
export CUBRID_DATABASES=$S/repro/db-$side CUBRID_TMP=/home/cubrid/ctmp/$db
out=$S/repro/race3-$side-r$run.log; : > $out
if [ "$perturb" = 1 ]; then export MALLOC_PERTURB_=165; else unset MALLOC_PERTURB_; fi
$R/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh start $db | grep RESULT >> $out
spid=$(pgrep -u cubrid -f "cub_server $db\$" | head -1); echo "server pid=$spid perturb=$perturb" >> $out
csql -u dba $db -i $S/repro/race_setup.sql > $S/repro/race_setup-$side.log 2>&1; echo "setup rc=$?" >> $out
if [ "$probe" = 1 ]; then
  sudo -n /usr/bin/perf record -q -e "probe_libcubrid:p8985*" -a -o $S/repro/perf-race3-$side-r$run.data > /dev/null 2>&1 &
  pp=$!; sleep 3
fi
t0=$(date +%s.%N)
( csql -u dba $db -i $S/repro/race3_a.sql > $S/repro/race3-a-$side-r$run.log 2>&1; echo "A rc=$? end=$(echo "$(date +%s.%N) - $t0" | bc)" >> $out ) &
pa=$!
sleep $bd
( csql -u dba $db -i $S/repro/race3_b.sql > $S/repro/race3-b-$side-r$run.log 2>&1; echo "B rc=$? end=$(echo "$(date +%s.%N) - $t0" | bc)" >> $out ) &
pb=$!
sleep $cd_
csql -u dba $db -i $S/repro/race_c.sql > $S/repro/race3-c-$side-r$run.log 2>&1; echo "C rc=$? end=$(echo "$(date +%s.%N) - $t0" | bc)" >> $out
wait $pa $pb
if [ "$probe" = 1 ]; then sleep 1; sudo -n kill -INT $(pgrep -P $pp perf || echo $pp); sleep 3; fi
spid2=$(pgrep -u cubrid -f "cub_server $db\$" | head -1); echo "server pid after=$spid2" >> $out
csql -u dba $db -c "select count(*) from t2" >> $out 2>&1 && echo "alive" >> $out || echo "ALIVE-CHECK FAILED" >> $out
$R/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh stop $db | grep -E 'RESULT|MASTER' >> $out
cat $out
