D=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9034/ev; source $D/env.sh head-debug
export MALLOC_CHECK_=3 MALLOC_PERTURB_=165 TAG=-mem
CTL=/home/cubrid/dev/workspace/.agents/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
$CTL start pr9034 | head -1
cubrid paramdump -C pr9034 2>/dev/null | /usr/bin/grep -i "use_system_malloc"
bash $D/all.sh head-debug
bash $D/wide.sh head-debug
$CTL stop pr9034 | /usr/bin/grep -E "RESULT|MASTER"
ls $CUBRID_DATABASES | /usr/bin/grep -c core; find $D/.. -maxdepth 3 -name 'core*' | head
