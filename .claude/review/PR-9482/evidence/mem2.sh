. /home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9482/runtime/env.sh $1
export CUBRID_SERVER_CTL_TIMEOUT=60; cd $CUBRID_DATABASES
$CTL stop rdb 2>&1 | /usr/bin/grep -E "RESULT"
bash $R/up.sh $1 $2 -; echo "use_system_malloc=yes" >> $CUBRID/conf/cubrid.conf
$CTL start rdb 2>&1 | /usr/bin/grep RESULT
: > use.sql; for i in $(seq 1 320); do echo "update m$i set v=1 where k=1;" >> use.sql; done
rss(){ for p in $(pgrep -u cubrid cub_server); do [ "$(readlink /proc/$p/exe)" = "$(readlink -f $CUBRID/bin/cub_server)" ] && awk '/RssAnon/{print $2}' /proc/$p/status; done; }
a0=$(rss); timeout 30 csql -u dba -i use.sql rdb > use.out 2>&1; a=$(rss)
echo "$1 start=$a0 one_session=$a errors=$(/usr/bin/grep -c ERROR use.out)"
for r in 1 2 3 4; do for n in $(seq 1 16); do timeout 60 csql -u dba -i use.sql rdb > use$n.out 2>&1 & done; wait; echo "$1 round $r RssAnon_kB=$(rss)"; done
