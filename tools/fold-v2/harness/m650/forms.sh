#!/bin/bash
# forms.sh [install] - what each driver does with its altHosts for each shape of a refused connect (fake.py):
# one line per form and driver, "<form> <driver> alt=<times the altHost was dialed> <driver's result>".
# Needs no server. Ports 36850-36856 (the claimed block).
HERE=$(cd "$(dirname "$0")" && pwd)/smoke; INST=${1:-$HOME/release/CUBRID-cas-fold-v2}
OUT=$HERE/out-forms-$(date +%s); mkdir -p "$OUT/java"
javac -d "$OUT/java" "$HERE/M650Jdbc.java" || exit 2
gcc -o "$OUT/m650cci" "$HERE/m650cci.c" -I"$INST/include" -L"$INST/cci/lib" -lcascci -Wl,-rpath,"$INST/cci/lib" || exit 2
python3 "$HERE/fake.py" "$OUT/conn.log" 36850:log 36851:ack-10017 36852:ack-close 36853:db-10017 36854:db-677 36855:db-close &
fp=$!; trap 'kill $fp' EXIT; sleep 1
n=0
alt() { c=$(/usr/bin/grep -c '^36850 ' "$OUT/conn.log" 2>/dev/null); echo $((c - n)); n=$c; }
for pf in 36851:ack-10017 36852:ack-close 36853:db-10017 36854:db-677 36855:db-close; do
  p=${pf%%:*}; f=${pf#*:}
  r=$(java -cp "$OUT/java:$INST/jdbc/cubrid_jdbc.jar" M650Jdbc $p x 36850 2>&1 | head -1 | cut -c1-110); echo "$f jdbc alt=$(alt) $r"
  r=$(java -cp "$OUT/java:$INST/jdbc/cubrid_jdbc.jar" M650Jdbc $p x 36850 lazy 2>&1 | head -1 | cut -c1-110); echo "$f jdbc-lazy alt=$(alt) $r"
  r=$("$OUT/m650cci" $p x 36850 2>&1 | head -1 | cut -c1-110); echo "$f cci alt=$(alt) $r"
done
