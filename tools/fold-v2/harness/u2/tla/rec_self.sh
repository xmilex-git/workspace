#!/bin/bash
# rec_self.sh: record the session-extraction runs until both show the session's thread printing an area
U=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/fold-v2/u2
for k in 1 2 3 4 5 6; do
  SELF=1 THR=1 ROWS=${ROWS:-40000} PAGES=${PAGES:-50} bash $U/tla/record.sh | /usr/bin/grep -E '^run|cores'
  a=$(/usr/bin/grep -c 'a=SSelf\b' $U/tla/traces/self.log); b=$(/usr/bin/grep -c 'a=SSelfFail' $U/tla/traces/selferr.log)
  echo "try $k: self SSelf=$a events=$(wc -l < $U/tla/traces/self.log) areas=$(/usr/bin/grep -c 'a=SFetch out=add' $U/tla/traces/self.log); selferr SSelfFail=$b"
  [ "$a" -gt 0 ] && [ "$b" -gt 0 ] && exit 0
done
exit 1
