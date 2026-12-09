#!/bin/bash
# listeners.sh <port regex>: the listeners on those ports that a CUBRID process holds (its executable or its
# command line names an install, CUBRID-<name>, or a cub_* / cubrid binary). The gates' "listener left" checks
# count these only: the broker block of the harness (368xx) lies inside the kernel's ephemeral port range
# (32768-60999), so any program of this host may listen there; a listener without a readable pid is another
# user's and no gate started it.
ss -ltnpH | /usr/bin/grep -E ":($1)\b" | while read -r line; do
  for pid in $(echo "$line" | /usr/bin/grep -oE 'pid=[0-9]+' | cut -d= -f2 | sort -u); do
    if { readlink "/proc/$pid/exe"; tr '\0' ' ' < "/proc/$pid/cmdline"; } 2> /dev/null | /usr/bin/grep -qE '/CUBRID-|/cub_[a-z_]+|/cubrid( |$)'; then
      echo "$line"; break
    fi
  done
done
