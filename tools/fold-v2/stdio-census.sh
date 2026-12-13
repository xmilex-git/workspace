#!/bin/bash
# stdio-census.sh <engine build tree> [<source path regex>]
#
# Every write of the server library to the process's own stdout or stderr: each relocation to stdout, stderr,
# printf, vprintf, puts, putchar or perror in the objects of <tree>/cubrid/CMakeFiles/cubrid.dir, with the source
# file:line and the function it comes from (objdump -dlr; an optdebug or a unit tree, which carry line tables).
# Code that a thin command tool's request runs on a server thread (a utility, the client half under the thin csql)
# must print to the tool's streams instead (utility.h UTIL_SERVER_TOOL_STREAMS, util_server_stdout/stderr): read
# the functions this lists against the paths the tool's request reaches (#714, #715). A redirected write shows as a
# call of util_server_stdout/util_server_stderr, not as a relocation to the symbol, so it is not listed.
#
# Output, sorted: <file>:<line> <TAB> <symbol> <TAB> <demangled function>
# Example: tools/fold-v2/stdio-census.sh ~/dev/cubrid-worktree/cas-fold-v2/build_unit_optdebug 'src/(query|parser)/'
set -u
tree=${1:?engine build tree}
filter=${2:-.}
cd "$tree/cubrid/CMakeFiles/cubrid.dir" || exit 1
find . -name '*.o' | sort | while read -r o; do
  nm -u "$o" 2>/dev/null | awk '{print $2}' | /usr/bin/grep -qxE 'stderr|stdout|printf|vprintf|puts|putchar|perror' || continue
  objdump -dlr --no-show-raw-insn "$o" 2>/dev/null | awk '
    /^[0-9a-f]+ <.*>:$/ { fn=$2; gsub(/[<>:]/,"",fn) }
    /^\/.*:[0-9]+/ { loc=$1 }
    /R_X86_64_/ { s=$NF; sub(/[-+@].*/,"",s)
      if (s ~ /^(stderr|stdout|printf|vprintf|puts|putchar|perror)$/) print loc "\t" s "\t" fn }'
done | sort -u | c++filt | /usr/bin/grep -E "$filter"
