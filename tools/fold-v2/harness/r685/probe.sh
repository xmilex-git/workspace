#!/bin/bash
# probe.sh <copy name> <E1|E2|E3> : prints OBS lines (elapsed ms of the probing csql, errors)
R685=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/fold-v2/r685
NAME=$1; EXP=$2
case $NAME in /*) INST=$NAME; TAG=$(basename $(dirname $NAME))-$(basename $NAME);; *) INST=$R685/$NAME; TAG=$NAME;; esac
. $R685/env.sh "$INST"
O=$R685/out-$TAG-$EXP; mkdir -p $O
ms() { echo $(( $(date +%s%N) / 1000000 )); }
timed() { # timed <label> <sql>
  local s=$(ms); csql -u dba $DB -c "$2" > $O/$1.out 2>&1; local rc=$?; local e=$(ms)
  echo "OBS $EXP $1 rc=$rc elapsed_ms=$((e-s)) $(/usr/bin/grep -m1 -E 'ERROR|error' $O/$1.out | cut -c1-160)"
}
slots() { cubrid statdump $DB 2>/dev/null | /usr/bin/grep -i -E 'request.*(slot|concurr|worker)' | tr -s ' ' | tr '\n' ';'; echo; }
holder() { # a session that updates row 1, holds the lock <secs>, then commits
  (echo "update t set v=v+1 where id=1;"; sleep $1; echo "commit;") | csql -u dba --no-auto-commit $DB > $O/holder.out 2>&1
  echo "OBS $EXP holder rc=$? done_at_ms=$(( $(ms) - T0 ))"
}
T0=$(ms)
timed base "select 1"
case $EXP in
E1) # more sleeping statements than slots; a hard cap would run them in turns (16 s, 24 s)
  for i in 1 2 3 4 5 6; do
    ( s=$(ms); csql -u dba $DB -c "select sleep(v+8) from t where id=2" > $O/s$i.out 2>&1; echo "OBS $EXP sleeper$i rc=$? elapsed_ms=$(( $(ms) - s ))" ) &
  done
  sleep 2
  timed third "select 1"
  timed fourth "select 1"
  echo "OBS $EXP slots_during: $(slots)"
  wait
  sleep 3; echo "OBS $EXP slots_after: $(slots)" ;;
E2) # two lock waiters hold both slots; does a third statement run before the lock is released (8 s)?
  holder 8 &
  sleep 1
  csql -u dba $DB -c "update t set v=v+1 where id=1" > $O/w1.out 2>&1 &
  csql -u dba $DB -c "update t set v=v+1 where id=1" > $O/w2.out 2>&1 &
  sleep 2; echo "OBS $EXP slots_during: $(slots)"
  timed third "select count(*) from t"
  wait
  echo "OBS $EXP waiters: $(/usr/bin/grep -c -E 'ERROR' $O/w1.out $O/w2.out | tr '\n' ' ')" ;;
E3) # the holder's commit needs a worker while lock waiters fill max_request_worker
  holder 5 &
  sleep 1
  for i in 1 2 3 4; do
    ( s=$(ms); csql -u dba $DB -c "update t set v=v+1 where id=1" > $O/w$i.out 2>&1; echo "OBS $EXP w$i rc=$? elapsed_ms=$(( $(ms) - s )) $(/usr/bin/grep -m1 -E 'ERROR' $O/w$i.out | cut -c1-200)" ) &
  done
  wait ;;
esac
echo "OBS $EXP total_ms=$(( $(ms) - T0 ))"
/usr/bin/grep -h -E 'NOTENOUGH|not enough|Not enough' $CUBRID/log/server/*.err 2>/dev/null | tail -3
