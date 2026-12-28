#!/bin/bash
# tu.sh: compile the two changed files with the release SA flags into fix.so (the CI library's symbols, replaced at load)
R=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9408; W=/home/cubrid/dev/cubrid-worktree/pr-9408
cd $W/build_preset_release || exit 1
python3 - "$R" <<'P'
import json,sys,re
R=sys.argv[1]; cc=json.load(open('compile_commands.json'))
for f in ('expr_batch.c','expr_compile.c'):
    c=[x for x in cc if x['file'].endswith('/src/query/'+f) and 'cubridsa' in x['command']][0]
    cmd=re.sub(r' -o \S+',' -o %s/%s.o'%(R,f[:-2]),c['command'])
    open('%s/%s.cmd'%(R,f[:-2]),'w').write('cd %s && %s\n'%(c['directory'],cmd))
P
bash $R/expr_batch.cmd > $R/tu1.log 2>&1 & bash $R/expr_compile.cmd > $R/tu2.log 2>&1 & wait
tail -4 $R/tu1.log $R/tu2.log; ls -la $R/*.o
