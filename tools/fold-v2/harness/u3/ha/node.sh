#!/bin/bash
# runs inside one HA node container: bash /probe/node.sh <cmd> [args]. Command output goes to a file, never a pipe.
export CUBRID=/home/CUBRID CUBRID_DATABASES=/home/CUBRID/databases
export PATH=$CUBRID/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export LD_LIBRARY_PATH=$CUBRID/lib
O=$CUBRID/log/probe
# an instrumented build writes its TLATRACE lines here when the directory exists (trace/trace_u3.sh makes it)
[ -d $CUBRID/log/tlatrace ] && export CUBRID_TLATRACE=$CUBRID/log/tlatrace
mkdir -p "$O"
ts() { date +%H%M%S%N | cut -c1-9; }
cmd="${1:?cmd}"; shift || :
case "$cmd" in
  init)
    mkdir -p "$CUBRID_DATABASES/hadb"
    cd "$CUBRID_DATABASES/hadb" && timeout 300 cubrid createdb --db-volume-size=128M --log-volume-size=64M hadb en_US.utf8 >"$O/createdb.out" 2>&1 < /dev/null
    echo "createdb rc=$?"; tail -3 "$O/createdb.out" ;;
  hb)  # hb start|stop|status|copylogdb start hadb hanode1 ...
    f="$O/hb_$(ts).out"
    setsid timeout ${HB_TIMEOUT:-300} cubrid heartbeat "$@" >"$f" 2>&1 < /dev/null
    echo "heartbeat $* rc=$?"; cat "$f" ;;
  mode)
    f="$O/mode_$(ts).out"
    timeout 60 cubrid changemode "$@" hadb@localhost >"$f" 2>&1 < /dev/null; cat "$f" ;;
  sql)  # sql "<statements>"  (CS mode, dba)
    f="$O/sql_$(ts)_$$.out"
    timeout 120 csql -u dba hadb@localhost -c "$1" >"$f" 2>&1 < /dev/null
    echo "csql rc=$?"; cat "$f" ;;
  run)  # run <command...>: any command with the node's environment, rc on the last line
    f="$O/run_$(ts)_$$.out"
    cd "$O" && setsid timeout ${RUN_TIMEOUT:-120} "$@" >"$f" 2>&1 < /dev/null
    rc=$?; cat "$f"; echo "rc=$rc" ;;
  bg)  # bg <name> <command...>: run it in the background (podman exec -d); output and "rc=<n>" in bg_<name>.out
    name=$1; shift
    cd "$O" && setsid "$@" >"$O/bg_$name.out" 2>&1 < /dev/null
    echo "rc=$?" >> "$O/bg_$name.out" ;;
  bgdone) grep -q '^rc=' "$O/bg_$1.out" 2>/dev/null ;;
  bgout) cat "$O/bg_$1.out" ;;
  maps)  # how many CUBRID processes of the node, cub_master aside (it links libcubridcs), map libcubridcs
    c=0; t=0
    for p in $(pgrep 'cub_|csql|cubrid'); do
      [ "$(cat /proc/$p/comm 2>/dev/null)" = cub_master ] && continue
      t=$((t+1)); grep -q libcubridcs /proc/$p/maps 2>/dev/null && c=$((c+1))
    done
    echo "processes=$t libcubridcs=$c" ;;
  ps)
    ps -eo pid,ppid,args | grep -E 'cub_|copylogdb|applylogdb' | grep -v grep ;;
  *) echo "unknown $cmd"; exit 2 ;;
esac
