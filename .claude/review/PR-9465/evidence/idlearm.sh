. /home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9465/src/lib.sh; arm $1
for b in 16M 512M; do for r in 1 2 3; do DB=$b LB=16M; up || exit 1; sleep 4; echo "$1 $b run$r $(awk '/RssAnon|VmSize|Threads/ {printf "%s%d ", $1, $2/($1=="Threads:"?1:1024)}' /proc/$SPID/status)"; down > /dev/null; done; done
