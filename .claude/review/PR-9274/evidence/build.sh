set -e
cd /home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9274/db
. ../scripts/env.sh head
cubrid deletedb p9274 > /dev/null 2>&1 || true
cubrid createdb --db-volume-size=2G --log-volume-size=512M p9274 en_US.utf8 > createdb.out 2>&1
q () { csql -S -u dba p9274 -c "$1"; }
q "create table d10 (n int); insert into d10 values (0),(1),(2),(3),(4),(5),(6),(7),(8),(9); create table d1k (n int); insert into d1k select a.n*100+b.n*10+c.n from d10 a, d10 b, d10 c;"
q "create table s (id int, pad varchar(900)) dont_reuse_oid; insert into s select id, sha2(id+0,512)||sha2(id+100000000,512)||sha2(id+200000000,512)||sha2(id+300000000,512)||sha2(id+400000000,512)||sha2(id+500000000,512)||sha2(id+600000000,512) from (select a.n*1000+b.n+1 id from d1k a, d1k b where a.n < 6) x;"
q "create table m (id int, pad varchar(900)) dont_reuse_oid; insert into m select id, sha2(id+0,512)||sha2(id+100000000,512)||sha2(id+200000000,512)||sha2(id+300000000,512)||sha2(id+400000000,512)||sha2(id+500000000,512)||sha2(id+600000000,512) from (select c.n*1000000+a.n*1000+b.n+1 id from d1k a, d1k b, d10 c where c.n*1000000+a.n*1000+b.n < 1850000) x;"
q "create table f (id int, pad varchar(900)); insert into f select id, sha2(id+0,512)||sha2(id+100000000,512)||sha2(id+200000000,512)||sha2(id+300000000,512)||sha2(id+400000000,512)||sha2(id+500000000,512)||sha2(id+600000000,512) from (select a.n*1000+b.n+1 id from d1k a, d1k b where a.n < 960) x;"
q "create table t (id int, pad varchar(900)) dont_reuse_oid; insert into t select id, sha2(id+0,512)||sha2(id+100000000,512)||sha2(id+200000000,512)||sha2(id+300000000,512)||sha2(id+400000000,512)||sha2(id+500000000,512)||sha2(id+600000000,512) from (select c.n*1000000+a.n*1000+b.n+1 id from d1k a, d1k b, d10 c where c.n*1000000+a.n*1000+b.n < 1920000) x;"
q "drop table f;"
q "insert into t select id, sha2(id+0,512)||sha2(id+100000000,512)||sha2(id+200000000,512)||sha2(id+300000000,512)||sha2(id+400000000,512)||sha2(id+500000000,512)||sha2(id+600000000,512) from (select c.n*1000000+a.n*1000+b.n+1 id from d1k a, d1k b, d10 c where c.n*1000000+a.n*1000+b.n >= 1920000 and c.n*1000000+a.n*1000+b.n < 2880000) x;"
for tb in s m t; do echo "== $tb"; csql -S -u dba p9274 -l -c "show heap capacity of $tb" 2>&1 | /usr/bin/grep -E "Num_recs  |Num_pages"; done
ls -la /home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9274/db
