#!/bin/bash
# mc.sh: the smoke under the memory check — optdebug, use_system_malloc=yes, MALLOC_CHECK_/MALLOC_PERTURB_ in the
# environment of the server and of every csql
R685=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/fold-v2/r685; F=$HOME/optdebug/CUBRID-cas-fold-v2
export MALLOC_CHECK_=3 MALLOC_PERTURB_=165
EXTRA_CONF="use_system_malloc=yes" bash $R685/setup.sh x $F 32,33 2 4000 > /dev/null
n=0; for p in $(pgrep -u $USER -x cub_server); do
  if tr '\0' '\n' < /proc/$p/environ | /usr/bin/grep -q "^CUBRID=$F\$"; then n=$(tr '\0' '\n' < /proc/$p/environ | /usr/bin/grep -c -E '^MALLOC_(CHECK_|PERTURB_)='); fi
done
TAGSUFFIX=mc bash $R685/smoke_r685.sh $F > $R685/smoke-mc.log 2>&1
echo "INFO malloc env lines of the server: $n, use_system_malloc lines in cubrid.conf: $(/usr/bin/grep -c '^use_system_malloc=yes' $F/conf/cubrid.conf)" >> $R685/smoke-mc.log
bash $R685/stop.sh $F > /dev/null
