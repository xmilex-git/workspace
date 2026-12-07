#!/bin/bash
O=/home/cubrid/dev/workspace/.git_ignored_dir/scratch
mapfile -t F < <(/usr/bin/grep -rlIE 'opt683' $O/fp684/fold-v2 $O/fp684/conf)
echo "files: ${#F[@]}"
sed -i -E -e 's#scratch/opt683#scratch/fp684#g' -e 's#CUBRID-opt683#CUBRID-fp684#g' -e 's#cas-fold-v2-opt683#cas-fold-v2-fp684#g' "${F[@]}"
echo "left: $(/usr/bin/grep -rlI 'opt683' $O/fp684/fold-v2 $O/fp684/conf | wc -l)"
/usr/bin/grep -rlI 'opt683' $O/fp684/fold-v2 $O/fp684/conf | head
