#!/bin/bash
# mkcopy-u2.sh: point the private copy of the U2 gate at scratch/fp684, the installs CUBRID-fp684 and port block 1714
O=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/fp684
mapfile -t F < <(/usr/bin/grep -rlIE 'scratch/fold-v2|CUBRID-cas-fold-v2|git_ignored_dir/conf/u2668|1708|368\[' $O/fold-v2/u2)
printf '%s\n' "${F[@]}"
sed -i -E -e 's#scratch/fold-v2#scratch/fp684/fold-v2#g' -e 's#\.git_ignored_dir/conf/u2668\.conf#.git_ignored_dir/scratch/fp684/conf/u2668.conf#g' \
  -e 's#PREFIX:-CUBRID-cas-fold-v2\}#PREFIX:-CUBRID-fp684}#' -e 's#\(1708\|368\[#(1714|374[#' "${F[@]}"
