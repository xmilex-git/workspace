# two-session scenario: A holds the histogram cache, B drops the histograms
source $(dirname $0)/env.sh $1
D=$(dirname $0); O=$D/s1-$1.out; : > $O
csql -u dba pr9034 -i $D/setup1.sql > $D/s1-$1-setup.out 2>&1
{
  echo ';plan detail'
  cat $D/q.sql; sleep 2
  cat $D/q.sql; sleep 6
  cat $D/q.sql; sleep 2
} | csql -u dba pr9034 > $D/s1-$1-A.out 2>&1 &
APID=$!
sleep 4
csql -u dba pr9034 -c "update statistics on t with drop histogram" > $D/s1-$1-B.out 2>&1
csql -u dba pr9034 -c "select attr_name from db_histogram where class_name = 't'" >> $D/s1-$1-B.out 2>&1
wait $APID
{ echo ';plan detail'; cat $D/q.sql; } | csql -u dba pr9034 > $D/s1-$1-C.out 2>&1
