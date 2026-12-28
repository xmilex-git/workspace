D=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9034/ev; source $D/env.sh head-release
CTL=/home/cubrid/dev/workspace/.agents/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
cd $CUBRID_DATABASES && { [ -f pr9034 ] || cubrid createdb --db-volume-size=128M --log-volume-size=128M pr9034 en_US.utf8 > $D/createdb-head-release.out 2>&1; }
$CTL start pr9034 | head -1
bash $D/two.sh head-release s1 setup1.sql "update statistics on t with drop histogram" | head -2
bash $D/wide.sh head-release
$CTL stop pr9034 | /usr/bin/grep -E "RESULT|MASTER"
