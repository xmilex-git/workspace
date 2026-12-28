. /home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9465/src/lib.sh; arm head-debug; export MALLOC_CHECK_=3 MALLOC_PERTURB_=165; up use_system_malloc=yes || exit 1
timeout 400 csql -u dba -e -i $S/out/diff.sql $D > $S/out/diff-mem.txt 2>&1; echo "mem rc=$? lines=$(wc -l < $S/out/diff-mem.txt)"; tr '\0' '\n' < /proc/$SPID/environ | /usr/bin/grep MALLOC_; ls core* $I/bin/core* 2>/dev/null; down
