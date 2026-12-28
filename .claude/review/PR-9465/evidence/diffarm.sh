. /home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9465/src/lib.sh; arm $1; up || exit 1
timeout 400 csql -u dba -e -i $S/out/diff.sql $D > $S/out/diff-$1.txt 2>&1; echo "$1 rc=$? lines=$(wc -l < $S/out/diff-$1.txt) errors=$(/usr/bin/grep -c '^ERROR' $S/out/diff-$1.txt)"
cubrid checkdb $D > checkdb.log 2>&1; echo "checkdb rc=$?"; /usr/bin/grep -rlE 'assert|ASSERT' $I/log/server 2>/dev/null; ls core* $I/bin/core* 2>/dev/null; down
