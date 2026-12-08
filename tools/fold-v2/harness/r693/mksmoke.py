#!/usr/bin/env python3
# mksmoke.py: writes smoke_r693.sh from the loaddb and unloaddb sections of ../u2/smoke/smoke_u2.sh (map ticket
# #693). Every tool of those sections runs inside a network namespace against <db>@HOSTIP; the cases this ticket
# adds follow (section x). Run from the tooling repository's root.
import re

src = open('tools/fold-v2/harness/u2/smoke/smoke_u2.sh').read().split('\n')
out = []
tool_line = re.compile(r'(^|\s|\(|&& )(ld|ul|ult) |loaddb -C|unloaddb -C')
skip = False
for l in src:
    # drop compactdb (its remote path was #682's) and the cases after the server stops
    if l.startswith('if [[ $ONLY == *" cmp "* ]]; then'):
        skip = True
    if skip:
        if l == 'fi':
            skip = False
        continue
    if l.startswith('"$CTL" stop "$DB" > "$OUT/mid.stop"'):
        break
    if tool_line.search(l) and not l.lstrip().startswith(('ld()', 'ul()', 'ult()', 'ldlog()', '#')):
        l = l.replace('"$DB"', '"$T"')
        # a tool started in a subshell runs in the namespace
        if l.lstrip().startswith('('):
            l = re.sub(r'(timeout [^"]*?|exec )?(cubrid|cub_admin) (loaddb|unloaddb) -C',
                       lambda m: 'far ' + (m.group(1) or '').replace('exec ', '') + m.group(2) + ' ' + m.group(3) + ' -C', l)
    # the names an unload and a load give their files are read from the first run of each
    l = l.replace('${DB}_objects', '${OP}_objects').replace('${DB}_loaddb.log', '${LP}_loaddb.log')
    out.append(l)
s = '\n'.join(out) + '\n'


def rep(a, b, cnt=1):
    global s
    assert s.count(a) == cnt, (a, s.count(a))
    s = s.replace(a, b)


rep('''  (cd "$OUT/cwd" && timeout ${TMO:-90} "$@" < "${STDIN:-/dev/null}" > "$OUT/$c.out" 2> "$OUT/$c.err"; echo $? > "$OUT/$c.rc")
''', '''  (cd "$OUT/cwd" && far timeout ${TMO:-90} "$@" < "${STDIN:-/dev/null}" > "$OUT/$c.out" 2> "$OUT/$c.err"; echo $? > "$OUT/$c.rc")
''')
s = open('tools/fold-v2/harness/r693/smoke_head.sh').read() + s[s.index('norm() {'):]
rep('''tran() { run "$1" cubrid tranlist -s "$DB"; }	# who is still connected''',
    '''# who is still connected: asked on this host
tran() { (cd "$OUT/cwd" && timeout 90 cubrid tranlist -s "$DB" < /dev/null > "$OUT/$1.out" 2> "$OUT/$1.err"; echo $? > "$OUT/$1.rc")
  emit "$1" out "$OUT/$1.out"; emit "$1" err "$OUT/$1.err"; echo "OBS $1 rc: $(cat "$OUT/$1.rc")"; }''')
rep('''ldlog() { file "$1-log" "$OUT/cwd/${LP}_loaddb.log"; rm -f "$OUT/cwd/${LP}_loaddb.log"; }''',
    '''ldlog() { LP=$(ls "$OUT/cwd" | sed -n 's/_loaddb\\.log$//p' | head -1); LP=${LP:-$DB}; echo "OBS $1 log name: $LP" | norm; file "$1-log" "$OUT/cwd/${LP}_loaddb.log"; rm -f "$OUT/cwd/${LP}_loaddb.log"; }''')
rep('''ul ul1 "$T"; errlog unloaddb ul1
''', '''ul ul1 "$T"; errlog unloaddb ul1
OP=$(ls "$U/ul1" | sed -n 's/_schema$//p'); OP=${OP:-$DB}
''')
rep('(cd "$OUT/cwd" && timeout 120 cub_admin unloaddb -C -O "$U/ul66"',
    '(cd "$OUT/cwd" && far timeout 120 cub_admin unloaddb -C -O "$U/ul66"')
s = s.replace('kill -INT $MP', 'kill -INT $(toolpid)').replace('kill -9 $MP', 'kill -9 $(toolpid)')
s = re.sub(r'maps (loaddb|unloaddb) \$MP', r'maps \1 $(toolpid)', s)
# cases of the local smoke that name a host themselves
s = '\n'.join(l for l in s.split('\n') if not re.search(r'ld-err2|ld-remote|ul-err2|ul-remote', l))
s = s.replace('ld ld-err1 -u dba -d "$L/obj-arg" nodb_u2', 'ld ld-err1 -u dba -d "$L/obj-arg" "nodb_r693@$HOSTIP"')
s = s.replace('ul ul-err1 nodb_u2', 'ul ul-err1 "nodb_r693@$HOSTIP"')
s = s.replace('u2pw', 'r693pw')
s = s.rstrip('\n') + '\n' + open('tools/fold-v2/harness/r693/smoke_tail.sh').read()
open('tools/fold-v2/harness/r693/smoke_r693.sh', 'w').write(s)
