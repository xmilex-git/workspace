#!/usr/bin/env python3
# mkcfg.py: from the recorded runs (.git_ignored_dir/scratch/fold-v2/r693/tla/traces/*.log) writes
# docs/tla/CBRD-27430-files/traces/, ToolFilesTraceData.tla, a witness cfg for every run (the bounds are the
# run's own counts: frames of the writer, file operations and output frames of the session's thread) and the
# reject cfgs of two corrupted copies of the run "ok": an answer dropped, and a writer's frame begun while the
# session's thread still waits for its answer. Run from the tooling repository's root.
import os, re, subprocess, sys

D = 'docs/tla/CBRD-27430-files'
SRC = '.git_ignored_dir/scratch/fold-v2/r693/tla/traces'
os.makedirs(D + '/traces', exist_ok=True)
runs = sorted(f[:-4] for f in os.listdir(SRC) if f.endswith('.log'))
assert 'ok' in runs, runs


def events(path):
    return [l.rstrip('\n') for l in open(path) if 'TLATRACE' in l]


def renumber(lines):
    return [re.sub(r'seq=\d+', 'seq=%d' % (n + 1), l) for n, l in enumerate(lines)]


for r in runs:
    open(f'{D}/traces/{r}.log', 'w').write('\n'.join(renumber(events(f'{SRC}/{r}.log'))) + '\n')
ok = events(f'{D}/traces/ok.log')
# an answer dropped: the first answer the writer read
k = next(n for n, l in enumerate(ok) if ' p=W ' in l and 'a=Wait' in l)
open(f'{D}/traces/ok-answer-dropped.log', 'w').write('\n'.join(renumber(ok[:k] + ok[k + 1:])) + '\n')
# a frame inside another thread's: the writer's first Begin moved in front of the answer the session's thread
# waits for (its first Wait)
w = next(n for n, l in enumerate(ok) if ' p=W ' in l and 'a=Begin' in l)
s = next(n for n, l in enumerate(ok) if ' p=S ' in l and 'a=Wait' in l)
assert s < w
moved = ok[:s] + [ok[w]] + ok[s:w] + ok[w + 1:]
open(f'{D}/traces/ok-begin-inside.log', 'w').write('\n'.join(renumber(moved)) + '\n')

name = lambda r: ''.join(p.capitalize() for p in re.split(r'[-_]', r)) + 'Run'
args = [f'{name(r)}={D}/traces/{r}.log' for r in runs + ['ok-answer-dropped', 'ok-begin-inside']]
data = subprocess.run(['tools/tla/trace2tla', 'ToolFilesTraceData'] + args, capture_output=True, text=True, check=True).stdout
open(f'{D}/ToolFilesTraceData.tla', 'w').write(data)


def bounds(r):
    ev = events(f'{D}/traces/{r}.log')
    nb = sum(1 for l in ev if ' p=W ' in l and 'a=Begin' in l)
    nlog = sum(1 for l in ev if ' p=S ' in l and 'a=Begin k=op' in l)
    nout = sum(1 for l in ev if ' p=S ' in l and 'a=Begin k=out' in l)
    return f'CONSTANTS NB = {nb}  QMax = 2  NOut = {nout}  NLog = {nlog}  Carrier = "mutex"  Ack = "each"  Mutant = "none"'


for r in runs:
    open(f'{D}/ToolFilesTrace.witness-trace-{r}.cfg', 'w').write('\n'.join([
        r'\* expect: violation TraceNotDone', r'\* deadlock-off: trace', r'\* tlc: -difftrace', 'SPECIFICATION TSpec',
        bounds(r), f'CONSTANT TraceLog <- {name(r)}', 'INVARIANT TraceNotDone', 'CHECK_DEADLOCK FALSE']) + '\n')
for r in ('ok-answer-dropped', 'ok-begin-inside'):
    open(f'{D}/ToolFilesTrace.reject-{r}.cfg', 'w').write('\n'.join([
        r'\* expect: pass',
        r'\* deadlock-off: the trace spec stops where the corrupted run leaves the spec; that stop is the rejection',
        'SPECIFICATION TSpec', bounds('ok'), f'CONSTANT TraceLog <- {name(r)}', 'INVARIANT TraceNotDone',
        'CHECK_DEADLOCK FALSE']) + '\n')
for r in runs:
    ev = events(f'{D}/traces/{r}.log')
    kinds = {}
    for l in ev:
        m = re.search(r'p=(.) a=(\w+)(?: (?:k|out|res|closed)=(\w+))?', l)
        key = f'{m.group(1)}.{m.group(2)}' + (f'.{m.group(3)}' if m.group(3) else '')
        kinds[key] = kinds.get(key, 0) + 1
    print(r, len(ev), 'events:', ' '.join(f'{k}:{v}' for k, v in sorted(kinds.items())))
