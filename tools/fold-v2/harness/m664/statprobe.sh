#!/bin/bash
# statprobe.sh: what `cubrid statdump` prints for the plan cache counters on the optdebug install
WS=/home/cubrid/dev/workspace; S=$WS/.git_ignored_dir/scratch/fold-v2; I=$HOME/optdebug/CUBRID-cas-fold-v2
CTL=$WS/.claude/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
export CUBRID=$I CUBRID_DATABASES=$S/smoke/db PATH=$I/bin:$PATH
cp $I/conf/cubrid.conf $S/m664/statprobe.conf.bak
(cd $WS && CONF=$WS/.git_ignored_dir/conf/foldv2s0.conf CUBRID=$I just conf > /dev/null 2>&1)
$CTL start foldv2s0 > $S/m664/statprobe.start 2>&1
cubrid statdump foldv2s0 < /dev/null 2>&1 | /usr/bin/grep -n -i 'plan_cache' | head
csql -u dba foldv2s0 -c "SELECT COUNT(*) FROM db_class WHERE class_name = 'x'" > /dev/null 2>&1
cubrid statdump foldv2s0 < /dev/null 2>&1 | /usr/bin/grep -i 'plan_cache_lookup'
cubrid statdump -c foldv2s0 < /dev/null 2>&1 | /usr/bin/grep -i 'plan_cache_lookup'
$CTL stop foldv2s0 > $S/m664/statprobe.stop 2>&1
cp $S/m664/statprobe.conf.bak $I/conf/cubrid.conf
