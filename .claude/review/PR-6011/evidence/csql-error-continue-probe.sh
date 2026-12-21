#!/bin/bash
# csql statement-loop probe: which input modes go on after an error (SA mode, develop a06e9f5af5 debug)
S=<scratch dir holding i/CUBRID (develop a06e9f5af5 debug tarball, libcubrid ce4843e7) and db/>
export CUBRID=$S/i/CUBRID CUBRID_DATABASES=$S/db LD_LIBRARY_PATH=$S/i/CUBRID/lib PATH=$S/i/CUBRID/bin:$PATH
cd $S/db || exit 1
[ -f databases.txt ] || touch databases.txt
if ! grep -q '^probedb' databases.txt; then
  cubrid createdb --db-volume-size=20M --log-volume-size=20M probedb en_US.utf8 > createdb.log 2>&1 || { cat createdb.log; exit 1; }
fi
cat > syn.sql <<'SQL'
select 'S1_before' from db_root;
select x from;
select 'S2_after' from db_root;
SQL
cat > run.sql <<'SQL'
select 'R1_before' from db_root;
drop table if exists t;
create table t (i int primary key);
insert into t values (1);
insert into t values (1);
select 'R2_after' from db_root;
SQL
one() { # $1 label, rest: command; prints which markers reached stdout and the error lines on stderr
  local label="$1"; shift
  "$@" > out_$label.log 2> err_$label.log
  local rc=$?
  printf '%-28s rc=%-3s stdout_markers=[%s] stderr_ERROR_lines=%s\n' "$label" "$rc" \
    "$(grep -oE "'(S1_before|S2_after|R1_before|R2_after)'" out_$label.log | sort -u | tr -d "'" | tr '\n' ' ')" \
    "$(grep -c '^ERROR: ' err_$label.log)"
}
for f in syn run; do
  one ${f}_stdin            bash -c "csql -S -u dba probedb < $f.sql"
  one ${f}_stdin_nosingle   bash -c "csql -S -u dba --no-single-line probedb < $f.sql"
  one ${f}_i                csql -S -u dba probedb -i $f.sql
  one ${f}_i_nosingle       csql -S -u dba --no-single-line probedb -i $f.sql
  one ${f}_i_e              csql -S -u dba -e probedb -i $f.sql
  one ${f}_c                csql -S -u dba probedb -c "$(tr '\n' ' ' < $f.sql)"
  one ${f}_c_e              csql -S -u dba -e probedb -c "$(tr '\n' ' ' < $f.sql)"
done
