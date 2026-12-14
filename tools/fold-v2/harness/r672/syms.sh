#!/bin/bash
# syms.sh <install> <out tsv> — the libcubrid TLS symbols as "offset<TAB>size<TAB>demangled name", and the
# segment memsz on stdout (the input of tlsdiff.py)
L=$1/lib/libcubrid.so.11.5
readelf -sW "$L" | awk '$4=="TLS" {print $2"\t"$3"\t"$8}' | sort -u | while IFS=$'\t' read v s n; do
  printf '%d\t%s\t%s\n' "0x$v" "$s" "$(echo "$n" | c++filt)"
done | sort -n -u > "$2"
readelf -lW "$L" | awk '$1=="TLS"{print $6}'
