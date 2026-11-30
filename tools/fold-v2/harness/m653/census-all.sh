#!/bin/bash
# writable non-TLS data objects (.data*/.bss*) of every SERVER_MODE object of libcubrid
# usage: census-all.sh <build_preset dir>   -> "<object basename>\t<symbol>" sorted
D="${1:?build dir}/cubrid/CMakeFiles/cubrid.dir"
find "$D" -name '*.o' | while read -r o; do
  n=$(basename "$o" .o)
  { readelf -SW "$o" | sed -n 's/^ *\[ *\([0-9]*\)\] \([^ ]*\) .*/S \1 \2/p'; readelf -sW "$o"; } | awk -v f="$n" '
    $1 == "S" { sec[$2] = $3; next }
    $4 == "OBJECT" && $7 ~ /^[0-9]+$/ && sec[$7] ~ /^\.(data|bss)/ && sec[$7] !~ /rel\.ro/ { print f "\t" $8 }'
done | c++filt | sort -u
