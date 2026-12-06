#!/usr/bin/env python3
# resolve.py <worktree>: the text conflicts of the develop 7ccb5bc867 merge (map ticket #664)
import re, sys
W = sys.argv[1]
RX = re.compile(r'<<<<<<< HEAD\n(.*?)=======\n(.*?)>>>>>>> origin/develop\n', re.S)
def blocks(path):
    s = open(f'{W}/{path}').read()
    return s, list(RX.finditer(s))
def write(path, s):
    assert '<<<<<<<' not in s and '>>>>>>>' not in s, path
    open(f'{W}/{path}', 'w').write(s)
def each(path, fn):
    s, ms = blocks(path)
    out, pos = [], 0
    for i, m in enumerate(ms):
        out.append(s[pos:m.start()]); out.append(fn(i, m.group(1), m.group(2))); pos = m.end()
    out.append(s[pos:]); write(path, ''.join(out)); print(path, len(ms))

# system_parameter.c: develop's two entries, then the fold's three (the enum order below)
s, ms = blocks('src/base/system_parameter.c')
assert len(ms) == 2
a1, d1, a2, d2 = ms[0].group(1), ms[0].group(2), ms[1].group(1), ms[1].group(2)
common = s[ms[0].end():ms[1].start()]
tail = '   (char *) NULL,\n   (DUP_PRM_FUNC) NULL,\n   (DUP_PRM_FUNC) NULL},\n'
assert s[ms[1].end():].startswith(tail)
s = s[:ms[0].start()] + d1 + common + d2 + tail + a1 + common + a2 + s[ms[1].end():]
write('src/base/system_parameter.c', s); print('system_parameter.c 2')

each('src/base/system_parameter.h', lambda i, a, d: '''  PRM_ID_HA_ENABLE_REPLICATION_OPTION,

  /* eager receive: the transaction thread waits on its socket for the next request */
  PRM_ID_CSS_EAGER_RECEIVE_WINDOW_IN_MSECS,

''' + a)
each('src/query/execute_schema.c', lambda i, a, d: d + a)
each('src/broker/cas.c', lambda i, a, d: a)                      # process_request lives in cas_dispatch.c
each('src/broker/cas_handle.c', lambda i, a, d: d + a)           # memory_wrapper.hpp stays last
each('src/broker/cas_common_main.c', lambda i, a, d: a)          # restart_is_needed/near live in cas_conn_helpers.c
each('src/connection/master_connector.cpp', lambda i, a, d: d)
