#!/bin/bash
# cores.sh <install name>: how many cores in /data/core came from a process of that install (a file of
# <...>/<install name>/ is mapped in the core's NT_FILE note). The gates' "no new core" checks count these only:
# /data/core is the whole host's, and other sessions' unit tests and CTP runs drop cores there while a gate runs.
# A chain wrapper that runs the harness on another install rewrites the name at each call site.
n=0
for c in /data/core/core.*; do
  [ -f "$c" ] || continue
  eu-readelf -n "$c" 2> /dev/null | /usr/bin/grep -qF "/$1/" && n=$((n+1))
done
echo $n
