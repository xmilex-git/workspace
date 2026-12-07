H=/home/cubrid/dev/workspace/tools/fold-v2/harness
/usr/bin/grep -rhoE '.{24}\b(1708|36[78][0-9]{2})\b.{6}' $H --include='*.sh' --include='*.py' --include='*.java' --include='*.conf' | sed -E 's/36([78])[0-9]{2}/36\1NN/' | sort | uniq -c | sort -rn | head -40
echo; /usr/bin/grep -rlE '\b1708\b|\b368[0-9]{2}\b' $H | sed "s#$H/##" | cut -d/ -f1 | sort | uniq -c
find $H -name '*.conf' | head
cat $H/m664/gate.sh | cut -c1-210
