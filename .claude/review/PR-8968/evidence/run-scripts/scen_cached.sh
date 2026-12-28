# 28655: cached plan; S's workers are held 5 s in clone_xasl () while R recompiles the same SQL.
# usage: bash scen_cached.sh head|base <tag> [drop]   (drop: D runs plandump -d during the hold)
. "$(dirname "$0")/env.sh" "$1"; TAG=$2; DROP=$3
OUT=$R/$V/$TAG; mkdir -p $OUT
cubrid plandump -d $DB > /dev/null 2>&1
csql -u dba $DB -i $R/sql/s_trace.sql > $OUT/s0.out 2>&1
cubrid plandump $DB > $OUT/plandump-before.txt 2>&1
: > $CUBRID_TLA_TRACE
touch $CUBRID_TLA_CLONE_DELAY_FILE
( csql -u dba $DB -i $R/sql/s.sql > $OUT/s.out 2>&1 ) &
SP=$!
sleep 1.5
csql -u dba $DB -i $R/sql/r.sql > $OUT/r.out 2>&1
[ "$DROP" = drop ] && cubrid plandump -d $DB > $OUT/drop.out 2>&1
wait $SP
rm -f $CUBRID_TLA_CLONE_DELAY_FILE
cubrid plandump $DB > $OUT/plandump-after.txt 2>&1
cp $CUBRID_TLA_TRACE $OUT/trace.raw
echo "S0: $(grep -A2 'count' $OUT/s0.out | tail -1 | tr -s ' ') | S: $(grep -A2 'count' $OUT/s.out | tail -1 | tr -s ' ') | R: $(grep -A2 'count' $OUT/r.out | tail -1 | tr -s ' ')"
grep -m3 -E 'workers|SCAN' $OUT/s0.out
