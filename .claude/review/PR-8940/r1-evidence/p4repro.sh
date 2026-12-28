#!/bin/bash
# cubrid-server-control P4: a stop after a failed start still ends the master the start spawned
WS=/home/cubrid/dev/workspace
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
I=$HOME/optdebug/CUBRID-PR8940
export CUBRID=$I PATH=$I/bin:$HOME/.local/bin:/usr/bin:/bin:/usr/sbin CUBRID_DATABASES=$WS/.git_ignored_dir/scratch/pr8940/smoke/p4dbs CUBRID_TMP=$HOME/ctmp/p4c LD_LIBRARY_PATH=$I/lib
(cd $WS && CONF=$WS/.git_ignored_dir/conf/pr8940c.conf just conf) | tail -1
grep -E '^cubrid_port_id' $I/conf/cubrid.conf
echo "before: listeners on 1708: $(ss -ltn | grep -c ':1708 ')"
$CTL start nosuchdb8940 | grep -E 'RESULT|MASTER'
echo "after start: masters of the install: $(for p in $(pgrep -u $(id -u) -x cub_master); do [ "$(readlink /proc/$p/exe)" = "$I/bin/cub_master" ] && echo -n "$p "; done) listeners on 1708: $(ss -ltn | grep -c ':1708 ')"
$CTL stop nosuchdb8940 | grep -E 'RESULT|MASTER'
echo "after stop: masters of the install: $(for p in $(pgrep -u $(id -u) -x cub_master); do [ "$(readlink /proc/$p/exe)" = "$I/bin/cub_master" ] && echo -n "$p "; done) listeners on 1708: $(ss -ltn | grep -c ':1708 ')"
(cd $WS && CONF=$WS/.git_ignored_dir/conf/pr8940b.conf just conf) | tail -1
grep -E '^cubrid_port_id' $I/conf/cubrid.conf
