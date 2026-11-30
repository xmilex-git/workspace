#!/bin/bash
# ports.sh <from port> <from broker prefix> <to port> <to broker prefix> [--write]: the hardcoded port block of the harness
cd /home/cubrid/dev/workspace/.git_ignored_dir/scratch/fold-v2 || exit 2
fp=$1; fb=$2; tp=$3; tb=$4
mapfile -t F < <(/usr/bin/grep -rlE "\b$fp\b|\b$fb[0-9][0-9]\b" --include='*.sh' --include='*.java' --include='*.py' --include='*.conf' . | /usr/bin/grep -vE '/out-|/stream/|/confbak/|s0/srcdiff|/m653/')
echo "files ${#F[@]}"
/usr/bin/grep -hoE ".{14}(\b$fp\b|\b$fb[0-9][0-9]\b).{4}" "${F[@]}" | sed -E "s/$fb[0-9][0-9]/${fb}NN/" | sort | uniq -c | sort -rn | head -40
if [ "$5" = --write ]; then
  sed -i -E "s/\b$fp\b/$tp/g; s/\b$fb([0-9][0-9])\b/$tb\1/g" "${F[@]}"
  echo written; /usr/bin/grep -rlE "\b$fp\b|\b$fb[0-9][0-9]\b" "${F[@]}" | head
fi
