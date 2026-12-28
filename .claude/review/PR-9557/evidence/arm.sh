# one build: databases, one server each, the groups side by side
export P0=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9557
L=$1; shift
mkdir -p $P0/db/$L $P0/out/$L; touch $P0/db/$L/databases.txt
cp /home/cubrid/dev/workspace/.git_ignored_dir/conf/p9557_$(case $L in merged-dbg) echo head_dbg;; dev418-dbg) echo base_dbg;; *) echo ${L/-/_};; esac).conf $P0/runtime/$L/CUBRID/conf/cubrid.conf
sed -i 's/^stored_procedure=yes/stored_procedure=no/;s/^parallelism=24/parallelism=4/' $P0/runtime/$L/CUBRID/conf/cubrid.conf
for G in "$@"; do bash $P0/sh/setup.sh $L $G & done; wait
for G in "$@"; do ( . $P0/sh/lib.sh; $CTL start $G 2>&1 | grep RESULT | grep -v OK ); done
for G in "$@"; do timeout 240 bash $P0/sh/${G:0:2}.sh $L $G > $P0/out/$L/$G.log 2>&1 & done; wait
for G in "$@"; do ( . $P0/sh/lib.sh; $CTL stop $G 2>&1 | grep -E "RESULT|MASTER" | grep -v "OK\|kept"; cubrid deletedb $G > /dev/null 2>&1 ); done
echo "$L done ${SECONDS}s"
