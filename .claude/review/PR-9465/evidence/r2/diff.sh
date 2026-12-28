S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9465; cd $S; PY=/home/cubrid/dev/workspace/.venv/bin/python3; $PY src/gen.py; $PY src/gen2.py out/diff2.sql; date +%T
bash src/diffarm.sh base-debug & bash src/diffarm.sh head-debug & wait; date +%T
for f in diff diff2; do for a in base head; do sed -E 's/\([0-9.]+ sec\)//g' out/$f-$a-debug.txt > out/$f-$a.n; done; echo "$f differing lines: $(diff out/$f-base.n out/$f-head.n | /usr/bin/grep -c '^[<>]')"; diff out/$f-base.n out/$f-head.n | head -20; done
