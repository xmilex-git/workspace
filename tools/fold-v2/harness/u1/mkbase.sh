#!/bin/bash
# mkbase.sh: keep the installs before the move (cas-fold-v2 a8d042d57f) as real installs under <mode>/CUBRID-cas-fold-v2-u1base
# (a plain copy would run the original prefix's libraries through DT_RPATH).
for m in optdebug release; do
  src=$HOME/$m/CUBRID-cas-fold-v2; dst=$HOME/$m/CUBRID-cas-fold-v2-u1base
  [ -e $dst ] && { echo "$dst exists"; continue; }
  cp -a $src $dst || exit 1
  for f in $dst/bin/* $dst/lib/*; do
    [ -f $f ] && [ ! -L $f ] || continue
    r=$(patchelf --print-rpath $f 2>/dev/null) || continue
    case "$r" in *$src/lib*) patchelf --remove-rpath $f && patchelf --force-rpath --set-rpath "${r//$src/$dst}" $f ;; esac
  done
  echo "$m: $(readelf -d $dst/bin/csql | /usr/bin/grep -E 'RPATH|RUNPATH') $(sha256sum $src/lib/libcubrid.so.11.5 | cut -c1-12)"
done
