#!/bin/bash
# srv.sh <label> <start|stop>
R=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9408
bash $R/up.sh "$1" bash /home/cubrid/dev/workspace/.agents/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh "$2" r9408 | /usr/bin/grep -E 'RESULT|MASTER'
