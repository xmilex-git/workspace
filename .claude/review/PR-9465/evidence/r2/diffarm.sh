# diffarm.sh <arm>: both SQL files in two sessions at once; the head arm runs with the memory check on
. /home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9465/src/lib.sh; arm $1
[ $1 = head-debug ] && { export MALLOC_CHECK_=3 MALLOC_PERTURB_=165; X=use_system_malloc=yes; }
up $X || exit 1; csql -u dba -c "create user u2" $D > /dev/null 2>&1
timeout 400 csql -u dba -e -i $S/out/diff.sql $D > $S/out/diff-$1.txt 2>&1 & timeout 400 csql -u u2 -e -i $S/out/diff2.sql $D > $S/out/diff2-$1.txt 2>&1 & wait
for f in diff diff2; do echo "$1 $f lines=$(wc -l < $S/out/$f-$1.txt) errors=$(/usr/bin/grep -c '^ERROR' $S/out/$f-$1.txt)"; done
echo "$1 env: $(tr '\0' '\n' < /proc/$SPID/environ | /usr/bin/grep MALLOC_ | tr '\n' ' ')"; down
cubrid checkdb -S $D > checkdb.log 2>&1; echo "$1 checkdb rc=$?"; /usr/bin/grep -rlE 'assert|ASSERT' $I/log/server 2>/dev/null; ls $O/core* $I/bin/core* 2>/dev/null; ls /data/core/ | /usr/bin/grep "\.$SPID\."
