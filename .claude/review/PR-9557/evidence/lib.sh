# usage: lib.sh sourced with L=<label> G=<group>
P=/home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9557
W=/home/cubrid/dev/workspace
export CUBRID=$P/runtime/$L/CUBRID CUBRID_DATABASES=$P/db/$L/$G CUBRID_TMP=$P/db/$L
export PATH=$CUBRID/bin:$PATH LD_LIBRARY_PATH=$CUBRID/lib:$CUBRID/cci/lib
export CUBRID_SERVER_CTL_LOGDIR=$P/out/$L
CTL=$W/.agents/skills/cubrid-server-control/scripts/cubrid-server-ctl.sh
DB=$G; O=$P/out/$L/$G; mkdir -p $O $P/db/$L/$G; cd $P/db/$L/$G
R=$O/result.txt; case $0 in */g[0-9].sh) : > $R;; esac  # only the group script empties it
q(){ csql -u dba $DB -c "$1" 2>&1; }
say(){ echo "$*" >> $R; }
rows(){ q "get statistics '#objects' of $1" | sed -n 's/^ *\([0-9][0-9]*\) *$/\1/p'; }
# hold NAME SQL : a session with autocommit off that has run SQL
hold(){ rm -f $1.f; mkfifo $1.f; csql -u dba --no-auto-commit $DB < $1.f > $1.log 2>&1 & eval "$1_pid=$!"
  exec {fd}> $1.f; eval "$1_fd=$fd"; echo "$2" >&$fd; mark $fd $1.log || say "HOLD TIMEOUT $1"; }
# mark FD LOG : wait until the session behind FD has done all that it was given. csql flushes only the summary of
# UPDATE STATISTICS, and only t_rdy has 7 columns
mark(){ local n=$(grep -ac "1 table, 7 columns" $2); echo "update statistics on t_rdy with no histogram;" >&$1
  for i in $(seq 240); do [ $(grep -ac "1 table, 7 columns" $2) -gt $n ] && return 0; sleep 0.05; done; return 1; }
send(){ local fd; eval "fd=\$$1_fd"; echo "$2" >&$fd; }
bye(){ local fd p; eval "fd=\$$1_fd; p=\$$1_pid"; echo "$2" >&$fd; echo ";exit" >&$fd; exec {fd}>&-; wait $p; }
# wait until pid $1 ends or a lock waiter shows
blocked(){ for i in $(seq 60); do kill -0 $1 2>/dev/null || return 1
  timeout 5 cubrid lockdb $DB 2>/dev/null | grep -q "Blocked_mode" && return 0; sleep 0.1; done; return 2; }
sum(){ grep -aE "ERROR|Statistics updated|WARN" $1 | grep -av "1 table, 7 columns" | sed 's/(index [^)]*)/(index ..)/;s/|[0-9]*|[0-9]*//g' | cut -c1-170 | tr '\n' ' '; }
cd $P/db/$L/$G; touch databases.txt
