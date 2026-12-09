#!/bin/bash
# chain.sh [gate script, default tools/fold-v2/harness/r693/gate.sh]: the gate chain of the fold-v2 harness on
# the installs of a session that does not own ~/<mode>/CUBRID-cas-fold-v2 (map ticket #679, as r696/chain.sh, in parallel with the
# session that does). The chain's scripts name that install and its worktree; here every one of them that does is
# covered, inside a private mount namespace, by a copy that names $PREFIX and $WORKTREE instead. Data, databases,
# confs and ports are the chain's own (shared, so: run under flock .git_ignored_dir/scratch/fold-v2/gate.lock).
# r693.conf (port 1700, another session's block) is covered by a copy on PORT. Processes run from the real path of the session's install, so no script of the other session matches them.
set -u
WS=/home/cubrid/dev/workspace; S=$WS/.git_ignored_dir/scratch/fold-v2
export PREFIX=${PREFIX:-CUBRID-cas-fold-v2-679}
WORKTREE=${WORKTREE:-cas-fold-v2-679}
M=$WS/.git_ignored_dir/scratch/ws-679/chain
GATE=${1:-$WS/tools/fold-v2/harness/r693/gate.sh}
mkdir -p $M; : > $M/binds.txt
while read -r f; do
  rel=${f#$S/}; mkdir -p "$M/$(dirname "$rel")"
  sed -E -e "s#CUBRID-cas-fold-v2([^-A-Za-z0-9]|\$)#$PREFIX\\1#g" -e "s#cubrid-worktree/cas-fold-v2([^-A-Za-z0-9]|\$)#cubrid-worktree/$WORKTREE\\1#g" "$f" > "$M/$rel"
  chmod --reference="$f" "$M/$rel"
  printf '%s\t%s\n' "$M/$rel" "$f" >> $M/binds.txt
done < <(find $S -maxdepth 4 \( -name 'out-*' -o -name r685 -o -name r677 -o -name p99 -o -name db \) -prune -o -type f \( -name '*.sh' -o -name '*.py' \) -print0 | xargs -0 /usr/bin/grep -lE 'CUBRID-cas-fold-v2([^-A-Za-z0-9]|$)|cubrid-worktree/cas-fold-v2([^-A-Za-z0-9]|$)')
# the scripts map ticket #679 changed (no SHOW SESSION STATUS: broker status, tranlist, the driver's own token) come
# from the tracked harness until the shared scratch copies are replaced at landing
for rel in b2/smoke/smoke_b2.sh b2/trace/run.sh b4/smoke/smoke_b4.sh b4/smoke/B4Jdbc.java b4/smoke/B4Cancel.java b4/trace/run.sh b5/smoke/smoke_b5.sh; do
  mkdir -p "$M/$(dirname "$rel")"
  sed -E -e "s#CUBRID-cas-fold-v2([^-A-Za-z0-9]|\$)#$PREFIX\\1#g" -e "s#cubrid-worktree/cas-fold-v2([^-A-Za-z0-9]|\$)#cubrid-worktree/$WORKTREE\\1#g" "$WS/tools/fold-v2/harness/$rel" > "$M/$rel"
  chmod --reference="$S/$rel" "$M/$rel"
  /usr/bin/grep -v -F "	$S/$rel" $M/binds.txt > $M/binds.tmp; mv $M/binds.tmp $M/binds.txt
  printf '%s\t%s\n' "$M/$rel" "$S/$rel" >> $M/binds.txt
done
# the one conf of the chain outside the harness's fixed block (r693.conf, port 1700) gets this session's port
sed -e "s#^cubrid_port_id=.*#cubrid_port_id=${PORT:-1702}#" $WS/.git_ignored_dir/conf/r693.conf > $M/r693.conf
printf '%s\t%s\n' "$M/r693.conf" "$WS/.git_ignored_dir/conf/r693.conf" >> $M/binds.txt
echo "chain: $(wc -l < $M/binds.txt) scripts covered, PREFIX=$PREFIX"
cat > $M/inner.sh <<EOS
#!/bin/bash
while IFS=\$'\\t' read -r src dst; do /usr/bin/mount --bind "\$src" "\$dst" || exit 98; done < $M/binds.txt
exec /usr/bin/sudo -u $(id -un) /usr/bin/env PREFIX=$PREFIX PATH="\$PATH" HOME=$HOME bash $GATE
EOS
chmod +x $M/inner.sh
/usr/bin/sudo /usr/bin/unshare -m --propagation private /usr/bin/env PATH="$PATH" $M/inner.sh
