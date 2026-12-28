# usage: two.sh <label> <name> <setup.sql> <session B statement>
# session A compiles q.sql three times (0s, 2s, 8s); session B runs its statement at 4s; session C is new
D=$(dirname $0); source $D/env.sh $1; N=$2-$1${TAG:-}
csql -u dba pr9034 -i $D/$3 > $D/$N-setup.out 2>&1
{
  echo ';plan detail'
  cat $D/q.sql; sleep 2
  cat $D/q.sql; sleep 6
  cat $D/q.sql; sleep 2
} | csql -u dba pr9034 > $D/$N-A.out 2>&1 &
APID=$!
sleep 4
csql -u dba pr9034 -c "$4" > $D/$N-B.out 2>&1
csql -u dba pr9034 -c "select count(*) from db_histogram where class_name = 't'" >> $D/$N-B.out 2>&1
wait $APID; echo "$N A rc=$?"
{ echo ';plan detail'; cat $D/q.sql; } | csql -u dba pr9034 > $D/$N-C.out 2>&1
echo "$N A sel: $(/usr/bin/grep -o 'sel [0-9.]*' $D/$N-A.out | tr '\n' ' ') | C sel: $(/usr/bin/grep -o 'sel [0-9.]*' $D/$N-C.out | tr '\n' ' ') | B hist rows: $(/usr/bin/grep -A3 'count' $D/$N-B.out | /usr/bin/grep -oE '^ +[0-9]+' | tr -d ' ' | tr '\n' ' ')"
/usr/bin/grep -ciE 'error|assert' $D/$N-A.out $D/$N-B.out $D/$N-C.out $D/$N-setup.out
