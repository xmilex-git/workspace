#!/bin/bash
# The memory-monitor-check step of .github/workflows/check.yml over the files the branch changes against develop.
# usage: memhdr.sh <worktree> [base ref]   prints FAIL lines and a count
W=${1:?worktree}; BASE=${2:-origin/develop}
cd "$W" || exit 2
hdr=.github/workflows/memory_header_include
nfail=0
for f in $(git diff --name-only --diff-filter=AM "$BASE"...HEAD); do
  [ -f "$f" ] || continue
  case "$f" in *.c|*.cpp|*.C|*.CPP) ;; *) continue;; esac
  r=FAIL
  for h in $(find $hdr -type f); do
    /usr/bin/grep "#include" "$f" | /usr/bin/grep "memory_wrapper.hpp" | diff -w - "$h" >/dev/null 2>&1 && { r=PASS; break; }
  done
  if [ "$f" != src/heaplayers/lea_heap.c ]; then
    last=$(/usr/bin/grep -n "^#include" "$f" | /usr/bin/grep -v -E "strict_warnings_(on|off)\.hpp" | cut -d: -f1 | tail -1)
    wl=$(/usr/bin/grep -n "^#include" "$f" | /usr/bin/grep "memory_wrapper.hpp" | cut -d: -f1)
    if [ "$last" != "$wl" ]; then r=FAIL
    else
      c=$(head -n "$wl" "$f" | tail -2 | head -1)
      [ "$c" != "// XXX: SHOULD BE THE LAST INCLUDE HEADER" ] && r=FAIL
    fi
  fi
  case "$f" in src/base/memory_monitor_sr.cpp|src/base/memory_monitor_api.cpp|src/base/memory_wrapper.cpp) r=PASS;; esac
  /usr/bin/grep -q -E "/$(basename "$f")\$" cubrid/CMakeLists.txt || r=PASS
  if [ $r = FAIL ]; then
    nfail=$((nfail+1))
    dev=absent
    if git cat-file -e "$BASE:$f" 2>/dev/null; then
      if git show "$BASE:$f" | /usr/bin/grep -q "memory_wrapper.hpp"; then dev=has; else dev=lacks; fi
      /usr/bin/grep -q -E "/$(basename "$f")\$" <(git show "$BASE:cubrid/CMakeLists.txt") && dev="$dev,in-server" || dev="$dev,not-in-server"
    fi
    echo "FAIL $f develop=$dev wrapper=$(/usr/bin/grep -c memory_wrapper.hpp "$f")"
  fi
done
echo "MEMHDR_FAIL=$nfail"
