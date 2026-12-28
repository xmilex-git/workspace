# setup.sh <tag>: database, tables, functions
. /home/cubrid/dev/workspace/.git_ignored_dir/scratch/pr9482/r3/env.sh $1
CONF=$R/.git_ignored_dir/conf/$DB.conf; (cd $R; CONF=$CONF just conf) | tail -1
/usr/bin/grep -v '^read_only' $CUBRID/conf/cubrid.conf > c.tmp; cp c.tmp $CUBRID/conf/cubrid.conf
cubrid createdb --db-volume-size=64M --log-volume-size=64M $DB en_US.utf8 > createdb.out 2>&1 < /dev/null; tail -2 createdb.out
$CTL start $DB 2>&1 | /usr/bin/grep RESULT
cat > mk.sql <<'Q'
create table a (k int primary key);
insert into a values (1), (2), (3);
create table p (k int, x int) partition by hash (k) partitions 4;
insert into p values (1, 10), (2, 20), (3, 30);
create index ip on p (k);
create table w (id int primary key, v int);
insert into w values (1, 1);
create serial sr nocache;
create or replace function f (i int) return int as
  v int;
begin
  select sr.next_value into v from db_root;
  return v;
end;
create or replace function g (i int) return int as
  v int;
begin
  begin
    select sr.next_value into v from db_root;
  exception when others then v := -1;
  end;
  select sleep (4) into v from db_root;
  select count (*) into v from p;
  return v;
end;
create or replace function g0 (i int) return int as
  v int;
begin
  begin
    select sr.next_value into v from db_root;
  exception when others then v := -1;
  end;
  return -1;
end;
create or replace function d (i int) return int as
begin
  execute immediate 'alter table p add partition partitions 1';
  return 1;
end;
select f (1), g (1);
Q
csql -u dba -i mk.sql $DB > mk.out 2>&1; /usr/bin/grep -A3 -i error mk.out | head; tail -8 mk.out
$CTL stop $DB 2>&1 | /usr/bin/grep RESULT
