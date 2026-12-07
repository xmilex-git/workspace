#!/bin/bash
# mkharness.sh: a private copy of the fold-v2 gate harness for map ticket #683 — own scratch tree, installs
# CUBRID-opt683, worktree cas-fold-v2-opt683, port block 1714 / 374xx, own session confs.
WS=/home/cubrid/dev/workspace; O=$WS/.git_ignored_dir/scratch/opt683; D=$O/fold-v2
[ -e $D ] && { echo "exists: $D"; exit 2; }
rsync -a $WS/tools/fold-v2/harness/ $D/
mkdir -p $O/conf
for c in foldv2s0 foldv2s0-mc foldv2s0-stack u0666 u1667; do
  sed -E 's/^cubrid_port_id=1708$/cubrid_port_id=1714/' $WS/.git_ignored_dir/conf/$c.conf > $O/conf/$c.conf
  echo "$c: $(/usr/bin/grep -c '^cubrid_port_id=1714$' $O/conf/$c.conf) port line(s), $(/usr/bin/grep -E '^(session_state_timeout|update_use_attribute_references|test_mode|use_system_malloc)=' $O/conf/$c.conf | tr '\n' ' ')"
done
mapfile -t F < <(/usr/bin/grep -rlIE 'scratch/fold-v2|CUBRID-cas-fold-v2|cubrid-worktree/cas-fold-v2|\.git_ignored_dir/conf/|\b1708\b|\b368[0-9][0-9]\b' $D)
echo "files rewritten: ${#F[@]}"
sed -i -E \
  -e 's#\.git_ignored_dir/scratch/fold-v2#.git_ignored_dir/scratch/opt683/fold-v2#g' \
  -e 's#CUBRID-cas-fold-v2#CUBRID-opt683#g' \
  -e 's#cubrid-worktree/cas-fold-v2#cubrid-worktree/cas-fold-v2-opt683#g' \
  -e 's#\.git_ignored_dir/conf/#.git_ignored_dir/scratch/opt683/conf/#g' \
  -e 's/\b1708\b/1714/g' -e 's/\b368([0-9][0-9])\b/374\1/g' "${F[@]}"
for c in b2/foldv2s0-mc.conf b4/foldv2s0-mc.conf; do [ -f $D/$c ] || cp $O/conf/foldv2s0-mc.conf $D/$c; done
echo "left: $(/usr/bin/grep -rlIE '\b1708\b|\b368[0-9][0-9]\b|scratch/fold-v2|CUBRID-cas-fold-v2' $D | wc -l)"
# Not copied by this script (git-ignored files of the original scratch harness): stream/stream.conf and
# stream/stream-mc.conf (copy from .git_ignored_dir/scratch/fold-v2/stream with cubrid_port_id set to the claimed
# port), b1a/smoke/broker.conf, m653/deep.sql. Without the stream confs m661's cancel probe and m659's stream smoke
# abort with "ABORT: conf".
# Port: `just port-claim` hands out the first free port, which may be the block of the session using the original
# harness; append the 1714 line to .git_ignored_dir/port-registry/claims.md by hand instead.
# The chain runs through runchain.sh under `flock .git_ignored_dir/scratch/fold-v2/gate.lock` (the gates share the
# /data/core count and the socket directory): run beside another fold gate, m650 case 5, b1a, b4 (memory check),
# m653 and smoke_b1b failed on 2026-12-07 and passed alone.
