# usage: bash stats.sh head|base : Fix/Unfix/Lookups deltas of one parallel cached execution
. "$(dirname "$0")/env.sh" "$1"
csql -u dba $DB -i $R/sql/s.sql > /dev/null 2>&1
cubrid plandump $DB 2>/dev/null | grep -E '^(Lookups|Hits|Fix|Unfix):' > $R/$V/st0.txt
csql -u dba $DB -i $R/sql/s_trace.sql > $R/$V/st.out 2>&1
cubrid plandump $DB 2>/dev/null | grep -E '^(Lookups|Hits|Fix|Unfix):' > $R/$V/st1.txt
paste $R/$V/st0.txt $R/$V/st1.txt | awk '{printf "%s delta=%d  ", $1, $4-$2} END {print ""}'
grep -m1 -o 'parallel workers: [0-9]*' $R/$V/st.out
