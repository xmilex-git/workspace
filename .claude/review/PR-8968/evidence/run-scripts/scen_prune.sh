# 28602: one-shot XASL; workers after the first wait (10 s max) until M swaps its unpack info pointer in
# stx_map_stream_to_func_pred (), which waits (3 s max) until a worker cloned.
# usage: bash scen_prune.sh head|base <tag> [noarm]
. "$(dirname "$0")/env.sh" "$1"; TAG=$2; NOARM=$3
OUT=$R/$V/$TAG; mkdir -p $OUT
: > $CUBRID_TLA_TRACE
[ "$NOARM" = noarm ] || touch $CUBRID_TLA_PRUNE_FILE
csql -u dba $DB -i $R/sql/q_prune.sql > $OUT/q.out 2>&1; echo "csql rc=$?"
rm -f $CUBRID_TLA_PRUNE_FILE
cp $CUBRID_TLA_TRACE $OUT/trace.raw
grep -A2 'count' $OUT/q.out | tail -1 | tr -s ' '
grep -m4 -E 'workers|SCAN|ERROR' $OUT/q.out
grep -c -E 'a=(Swap|WWaitSwap|WRead|SetInfo)' $OUT/trace.raw
