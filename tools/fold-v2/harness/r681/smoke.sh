#!/usr/bin/env bash
# smoke.sh <local install> <tag>  — #681: DBLINK to an earlier release is refused, to the same release it works.
#   old remote  = ~/release/CUBRID-11.4.7.1995 (server 1703, broker 36310)
#   same remote = the local install itself (server 1703 after the old one stopped, broker 36320)
#   local       = <local install>, server 1704, CS csql (local-cs.sh)
# Prints one line per check and "SMOKE681 FAIL=<n>". Memory check: L_EXTRA_CONF=use_system_malloc=yes MALLOC_CHECK_=3 MALLOC_PERTURB_=165.
set -u
inst="$1"; tag="$2"
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/ws-681
OLD=/home/cubrid/release/CUBRID-11.4.7.1995
fail=0
ck() { # ck <name> <file> <fixed string that must be there>
  if /usr/bin/grep -q -F -- "$3" "$2"; then echo "ok   $1"; else echo "FAIL $1 (no '$3')"; fail=$((fail + 1)); fi
}
no() { # no <name> <file> <fixed string that must not be there>
  if /usr/bin/grep -q -F -- "$3" "$2"; then echo "FAIL $1 (has '$3')"; fail=$((fail + 1)); else echo "ok   $1"; fi
}

run_local() { # run_local <remote broker port> <out file>
  R_BPORT="$1" bash "$S/local-cs.sh" "$inst" "$tag" > "$2" 2>&1
}

# 1. old remote: every DBLINK statement ends with the refusal, nothing reaches the remote
bash "$S/remote.sh" up "$OLD" old > "$S/smoke-$tag-remote-old.log" 2>&1
run_local 36310 "$S/smoke-$tag-old.txt"
bash "$S/remote.sh" down "$OLD" old >> "$S/smoke-$tag-remote-old.log" 2>&1
o="$S/smoke-$tag-old.txt"
ck "old: refusal text"            "$o" "remote CUBRID 11.4.7.1995"
ck "old: is older than"           "$o" "is older than this server (11.5.0."
no "old: no row comes back"       "$o" "'remote-old'"
no "old: no remote DML"           "$o" "1 row affected"
n=$(/usr/bin/grep -c -F "is older than this server" "$o")
[ "$n" -eq 5 ] && echo "ok   old: 5 statements refused" || { echo "FAIL old: $n statements refused, want 5"; fail=$((fail + 1)); }

# 2. same release remote: unchanged
R_BPORT=36320 bash "$S/remote.sh" up "$inst" same > "$S/smoke-$tag-remote-same.log" 2>&1
run_local 36320 "$S/smoke-$tag-same.txt"
R_BPORT=36320 bash "$S/remote.sh" down "$inst" same >> "$S/smoke-$tag-remote-same.log" 2>&1
o="$S/smoke-$tag-same.txt"
no "same: no refusal"             "$o" "is older than"
n=$(/usr/bin/grep -c -F "'remote-same'" "$o")
[ "$n" -eq 2 ] && echo "ok   same: 2 selects return the row" || { echo "FAIL same: $n rows, want 2"; fail=$((fail + 1)); }
n=$(/usr/bin/grep -c -F "1 row affected" "$o")
[ "$n" -eq 2 ] && echo "ok   same: remote insert and delete" || { echo "FAIL same: $n DML, want 2"; fail=$((fail + 1)); }
ck "same: csql rc"                "$o" "csql rc=0"

# 3. hygiene: no listener, no core
l=$(ss -ltn | /usr/bin/grep -c -E ':(1703|1704|36310|36320) ')
[ "$l" -eq 0 ] && echo "ok   no listener left" || { echo "FAIL $l listeners left"; fail=$((fail + 1)); }
c=$(find "$S" -name 'core*' -type f 2>/dev/null | wc -l)
[ "$c" -eq 0 ] && echo "ok   no core" || { echo "FAIL $c core files"; fail=$((fail + 1)); }
echo "SMOKE681 FAIL=$fail"
