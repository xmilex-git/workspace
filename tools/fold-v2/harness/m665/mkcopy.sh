#!/bin/bash
# mkcopy.sh <src install> <dst install>: a private copy of an install whose ELFs run the copy's own lib (RPATH rewritten).
SRC=${1:?src}; DST=${2:?dst}
[ -e "$DST" ] && { echo "ABORT: $DST exists"; exit 2; }
f1=$(sha256sum $SRC/lib/libcubrid.so.11.5 | cut -c1-12)
cp -a "$SRC" "$DST" || exit 2
f2=$(sha256sum $SRC/lib/libcubrid.so.11.5 | cut -c1-12); f3=$(sha256sum $DST/lib/libcubrid.so.11.5 | cut -c1-12)
[ "$f1" = "$f2" ] && [ "$f1" = "$f3" ] || { echo "ABORT: source changed during copy $f1 $f2 $f3"; exit 2; }
n=0
for f in "$DST"/bin/* "$DST"/lib/*.so*; do
  [ -L "$f" ] && continue
  head -c4 "$f" | /usr/bin/grep -q ELF || continue
  patchelf --remove-rpath "$f" 2>/dev/null && patchelf --force-rpath --set-rpath "$DST/lib" "$f" && n=$((n+1))
done
rm -f "$DST"/databases/databases.txt
echo "COPY $DST fingerprint=$f3 elfs=$n rpath=$(readelf -d $DST/bin/csql | /usr/bin/grep -E 'RPATH|RUNPATH' | sed 's/.*\[//;s/\]//') size=$(du -sh $DST | cut -f1)"
