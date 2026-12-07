#!/usr/bin/env python3
# stylecheck.py <worktree> <base>: lines this ticket added or changed that indent (.c/.h) or astyle (.cpp/.hpp)
# would rewrite. The files are not format-clean elsewhere, so only the ticket's lines count.
import subprocess, sys, os, re, tempfile, shutil
ws, base = sys.argv[1:3]
files = subprocess.run(['git', '-C', ws, 'diff', '--name-only', base], capture_output=True, text=True).stdout.split()
tmp = tempfile.mkdtemp(dir='/home/cubrid/dev/workspace/.git_ignored_dir/scratch/fold-v2/u2/style')
bad = 0
for f in files:
    if not f.endswith(('.c', '.h', '.cpp', '.hpp')): continue
    src = os.path.join(ws, f); t = os.path.join(tmp, f.replace('/', '_'))
    shutil.copy(src, t)
    if f.endswith(('.c', '.h')):
        subprocess.run(['indent', '-l120', '-lc120', t], capture_output=True)
    else:
        subprocess.run(['astyle', '--style=gnu', '--mode=c', '--indent-namespaces', '--indent=spaces=2', '-xT8', '-xt4', '--add-brackets', '--max-code-length=120', '--align-pointer=name', '--indent-classes', '--pad-header', '--pad-first-paren-out', '-n', t], capture_output=True)
    mine = set()
    for m in re.finditer(r'^@@ -\d+(?:,\d+)? \+(\d+)(?:,(\d+))? @@', subprocess.run(['git', '-C', ws, 'diff', '-U0', base, '--', f], capture_output=True, text=True).stdout, re.M):
        s, n = int(m.group(1)), int(m.group(2) or 1); mine.update(range(s, s + n))
    d = subprocess.run(['diff', '-U0', src, t], capture_output=True, text=True).stdout
    for m in re.finditer(r'^@@ -(\d+)(?:,(\d+))? \+\d+(?:,\d+)? @@', d, re.M):
        s, n = int(m.group(1)), int(m.group(2) or 1)
        hit = sorted(mine & set(range(s, s + max(n, 1))))
        if hit:
            bad += 1; print(f'{f}:{hit[0]}' + (f'-{hit[-1]}' if len(hit) > 1 else ''))
print('style hunks on the ticket lines:', bad)
