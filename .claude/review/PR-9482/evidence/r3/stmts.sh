. /home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9482/r3/env.sh trace; export DB=rv9482tr
S=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9482/r3; E=/home/cubrid/dev/workspace/.claude/review/PR-9482/evidence/r2
$CTL start $DB > start.out 2>&1; /usr/bin/grep RESULT start.out; cubrid broker start > br.out 2>&1 < /dev/null; tail -1 br.out
cp $E/L9482.java .; cat > restart.sh <<X
for p in \$(pgrep -u cubrid cub_server); do tr '\\0' ' ' < /proc/\$p/cmdline | /usr/bin/grep -q ' rv9482tr ' && echo \$p; done | head -1
X
U=jdbc:cubrid:localhost:25502:$DB:::; CP=$CUBRID/jdbc/cubrid_jdbc.jar:.
javac -cp $CP L9482.java; timeout 60 java -cp $CP L9482 $U setup 0 0
for d in 0 1; do timeout 110 java -cp $CP L9482 $U all $d 4 x > $S/new3-debug-ddl$d.txt 2>&1; echo "ddl$d lines $(wc -l < $S/new3-debug-ddl$d.txt) differ-from-r2 $(diff $E/new-debug-all-ddl$d.txt $S/new3-debug-ddl$d.txt | /usr/bin/grep -c '^[<>]') base-r2 $(diff $E/base-debug-all-ddl$d.txt $S/new3-debug-ddl$d.txt | /usr/bin/grep -c '^[<>]')"; done
echo "pid $(srvpid) stops $(/usr/bin/grep -c SERVER-STOPPED $S/new3-debug-ddl?.txt | tr '\n' ' ')"
cubrid broker stop > /dev/null 2>&1 < /dev/null; $CTL stop $DB > stop.out 2>&1; /usr/bin/grep RESULT stop.out
