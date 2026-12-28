# perf1.sh <label> <sql> <n>: user instructions of the server for each execution
. /home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9482/scripts/env.sh $1; cd $R/scripts
U="jdbc:cubrid:localhost:$((BR+1)):$DB:::?charSet=UTF-8"; J="java -cp .:$CUBRID/jdbc/cubrid_jdbc.jar P9482"
[ "$2" = setup ] && { timeout 100 $J "$U" setup; exit; }
$J "$U" run "$2" 50 > /dev/null
sudo -n $(which perf) stat -x, -e instructions:u -p $(srvpid) -o $R/out/perf-$1.txt & sleep 1.5
r=$($J "$U" run "$2" $3); sudo -n pkill -INT -f "perf stat -x, -e instructions:u -p $(srvpid) " ; wait
echo "$1 | $2 | instr/exec=$(awk -F, -v n=$3 '/instructions/{printf "%.0f", $1/n}' $R/out/perf-$1.txt) $r"
