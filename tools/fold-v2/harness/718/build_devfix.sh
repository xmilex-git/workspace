#!/bin/bash
# build_devfix.sh <develop build tree> <develop install> <out dir> — workspace #718: the golden build of develop plus
# the fixes of what never worked (develop_fix.patch over the tree's cm_dep_tasks.c, cm_class_info_sa.c and
# cm_trigger_info_sa.c): libcmdep.so, cub_jobsa, and cub_sainfo built from cm_trigger_info_sa.c as CMakeLists.txt
# meant; compiled with the tree's own flags (compile_commands.json) and linked against the install's libraries. The
# tree itself is left untouched.
set -euo pipefail
B="$(cd "${1:?develop build tree}" && pwd)"; INST="${2:?develop install}"; OUT="${3:?out dir}"
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="$(cd "$B/.." && pwd)/src/cm_common"
mkdir -p "$OUT"
cp "$SRC/cm_dep_tasks.c" "$SRC/cm_class_info_sa.c" "$SRC/cm_trigger_info_sa.c" "$OUT/"
patch -s -d "$OUT" -p0 < "$HERE/develop_fix.patch"
cmd() {  # cmd <target dir name> <source file>: the tree's compile command of that file in that target
  python3 - "$B/compile_commands.json" "$1" "$2" <<'EOF'
import json, sys
for e in json.load(open(sys.argv[1])):
    if sys.argv[2] + ".dir" in e["command"] and e["file"].endswith(sys.argv[3]):
        print(e["command"]); break
EOF
}
cd "$B"
c=$(cmd cmdep cm_dep_tasks.c); obj=$(sed 's/.* -o \([^ ]*\) .*/\1/' <<< "$c")
c=${c/"-o $obj"/"-o $OUT/cm_dep_tasks.o"}; c=${c/"-c $SRC/cm_dep_tasks.c"/"-c $OUT/cm_dep_tasks.c -I$SRC"}
eval "$c"
CXX=${c%% *}
O=cm_common/CMakeFiles/cmdep.dir/__/src/cm_common
$CXX -fPIC -shared -Wl,--hash-style=both -Wl,-z,relro,-z,now -static-libstdc++ -Wl,-soname,libcmdep.so.11.5 \
  -o "$OUT/libcmdep.so" "$OUT/cm_dep_tasks.o" $O/cm_dstring.c.o $O/cm_nameval.c.o $O/cm_utils.c.o \
  "$INST/lib/libcubridcs.so" -lstdc++fs -lpthread -ldl -lrt "$INST/lib/libcascci.so"
# cub_jobsa, and cub_sainfo from its own source (develop's cm_common/CMakeLists.txt:101 builds it from
# cm_class_info_sa.c); both with the compile command of cub_sainfo's cm_class_info_sa.c
for prog in cub_jobsa:cm_class_info_sa cub_sainfo:cm_trigger_info_sa; do
  c=$(cmd cub_sainfo cm_class_info_sa.c); obj=$(sed 's/.* -o \([^ ]*\) .*/\1/' <<< "$c")
  c=${c/"-o $obj"/"-o $OUT/${prog#*:}.o"}; c=${c/"$SRC/cm_class_info_sa.c"/"$OUT/${prog#*:}.c -I$SRC"}
  eval "$c"
  $CXX -Wl,--hash-style=both -Wl,-z,relro,-z,now -pie -static-libstdc++ -pthread "$OUT/${prog#*:}.o" \
    -o "$OUT/${prog%%:*}" "$INST/lib/libcubridsa.so" -ldl -lstdc++fs -lrt "$INST/lib/libcascci.so"
done
echo "built $OUT/libcmdep.so $OUT/cub_jobsa $OUT/cub_sainfo"
