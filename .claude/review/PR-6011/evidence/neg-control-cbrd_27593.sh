#!/bin/bash
:<<'DESCRIPTION'
Issue:
  CBRD-27593: SELECT ... FOR UPDATE read through a parallel index scan locks
  none of the rows it reads, so another transaction updates them at once.
  Parallel scan workers open their scans without row locks. A plain heap scan
  fell back to a serial scan for FOR UPDATE; index and temp list scans, a
  partitioned heap and the inner side of a nested loop read by the workers
  did not. The fix keeps every scan chain holding a FOR UPDATE table serial.

Setup:
  t: 200,000 rows, a = id mod 4000 (50 rows a key), i_a on a. s: 4,000 rows,
  k = 0..3999. tp: the rows of t range partitioned by id into 2 partitions,
  i_tpa on a. parallel_scan_page_threshold=16: i_a, each i_tpa, the heaps and
  the temp list of 200,000 ids have 3x that many pages or more.
  parallel_index_scan_page_threshold=1: a < 400 reads 1/10 of i_a, 10 pages
  or more. Each statement runs once, with its wide range: the parallel
  decision is fixed when a statement is first compiled (plan cache).

Test:
  Each FOR UPDATE check: its twin without FOR UPDATE runs 2 or more workers;
  session 1 runs the FOR UPDATE query and keeps its transaction open, then
  session 2 (lock timeout 1) updates a row session 1 read and must time out
  waiting on X_LOCK.
  1. Positive control: select id from t where a < 400 runs a parallel index scan.
  2. Index scan, no hint (the issue's reproduction).
  3. Index scan, PARALLEL(4) and FORCE INDEX.
  4. Covering index scan.
  5. Nested loop under the parallel index scan, FOR UPDATE OF the inner s.
  6. Nested loop under a parallel heap scan, FOR UPDATE OF the inner s.
  7. Parallel temp list scan of a derived table driving t, FOR UPDATE OF t.
  8. Partitioned index scan.
  9. Partitioned heap scan, PARALLEL(4).
  10. Correlated derived table, FOR UPDATE OF it. Before the fix the workers
      locked its rows themselves, and a debug server sometimes aborted in the
      rollback that released them.
  11. No new core file in the locations checked by CTP test_shell.
DESCRIPTION

. $init_path/init.sh
init test

dbname=db27593
csql_timeout=300

# --- Cleanup helpers (used by every exit path) ----------------------------
do_cleanup()
{
    cubrid server stop ${dbname} > /dev/null 2>&1
    cubrid deletedb ${dbname} > /dev/null 2>&1 < /dev/null
    rm -rf ${dbname}
    rm -f *.log *.err
}

abort_test()
{
    write_nok "$1"
    do_cleanup
    finish
    exit 1
}

# runs $1 with the text trace on into the log $2
run_traced()
{
    local query="$1"
    local log="$2"

    timeout ${csql_timeout} csql -u dba ${dbname} > ${log} 2>&1 <<EOF
set trace on;
${query}
show trace;
EOF
}

# prints the worker count of the first parallel line of kind $2 (index|heap|temp) in log $1, or nothing
workers_of()
{
    grep -o "(parallel workers: [0-9]*, $2 time" $1 | head -1 | sed -e 's/[^0-9]//g'
}

# session 1 runs the FOR UPDATE query $2 and keeps its transaction open for 10 seconds;
# once it has printed its rows and its trace, session 2 runs the update $3 with lock timeout 1
hold_and_update()
{
    local tag="$1"
    local query="$2"
    local update="$3"
    local s1_pid

    # sleep(10) holds the locks of session 1 well past the wait below and the 1 s lock timeout of session 2
    timeout ${csql_timeout} csql -u dba --no-auto-commit ${dbname} > ${tag}_s1.log 2> ${tag}_s1.err <<EOF &
set trace on;
${query}
show trace;
select sleep(10) from db_root;
rollback;
EOF
    s1_pid=$!
    local t0=$SECONDS
    # the FOR UPDATE query and show trace each print a "selected." line, and csql writes its errors to stderr
    wait_until 120 eval '[ "$(grep -c "selected\." ${tag}_s1.log)" -ge 2 ] || grep -q "^ERROR: " ${tag}_s1.err'
    echo "${tag} waited=$((SECONDS - t0))" >> neg_waits.out
    timeout ${csql_timeout} csql -u dba --no-auto-commit ${dbname} > ${tag}_s2.log 2>&1 <<EOF
set transaction lock timeout 1;
${update}
rollback;
EOF
    wait ${s1_pid}
    cp ${tag}_s1.log neg_${tag}_s1_log.out; cp ${tag}_s1.err neg_${tag}_s1_err.out
}

# check_locked <label> <tag> <twin kind: index|heap|temp> <twin> <FOR UPDATE query> <scan line of the FOR UPDATE trace> <update>
check_locked()
{
    local label="$1"
    local tag="$2"
    local kind="$3"
    local twin="$4"
    local query="$5"
    local scan="$6"
    local update="$7"
    local w

    run_traced "${twin}" ${tag}_twin.log
    w=`workers_of ${tag}_twin.log ${kind}`
    hold_and_update ${tag} "${query}" "${update}"
    # the degree depends on the core count and the size of the range, so 2 or more workers count as parallel
    if [ "${w:-0}" -lt 2 ]; then
        write_nok "${label} : the twin without FOR UPDATE ran no parallel ${kind} scan (workers '${w}', cores=`nproc`)"
    elif ! grep -qF "${scan}" ${tag}_s1.log; then
        write_nok "${label} : the FOR UPDATE trace has no '${scan}'"
    elif grep -q "timed out waiting on X_LOCK lock" ${tag}_s2.log; then
        write_ok "${label}"
    else
        write_nok "${label} : session 2 did not wait for session 1: `grep -E 'affected|ERROR' ${tag}_s2.log | head -1`"
    fi
}

# Match CTP shell_utils.sh:do_check_more_errors, including the whole test dir.
# Local CTP runs also require checking the container's /data/core separately.
snapshot_cores()
{
    local snapshot="$1"
    find "$init_path" "$CUBRID" "${cur_path%/cases*}" -name "core*" -type f \
        -printf '%p\t%i\t%s\t%T@\n' > "${snapshot}" || return 1
    LC_ALL=C sort -u -o "${snapshot}" "${snapshot}"
}

no_new_core()
{
    snapshot_cores crash_after.log || return 1
    LC_ALL=C comm -13 crash_before.log crash_after.log > crash_new.log || return 1
    cat crash_new.log
    [ ! -s crash_new.log ]
}

# --- Setup phase ----------------------------------------------------------
change_db_parameter "parallel_scan_page_threshold=16"
change_db_parameter "parallel_index_scan_page_threshold=1"
change_db_parameter "parallelism=4"
change_db_parameter "call_stack_dump_on_error=no"

cubrid server stop ${dbname} > /dev/null 2>&1
cubrid deletedb ${dbname} > /dev/null 2>&1
rm -rf ${dbname}
mkdir -p ${dbname}
cd ${dbname}
cubrid_createdb ${dbname} --db-volume-size=20M --log-volume-size=20M > ../createdb.log 2>&1
createdb_rc=$?
cd ..
if [ ${createdb_rc} -ne 0 ]; then
    abort_test "createdb.log"
fi

cubrid server start ${dbname} > server_start.log 2>&1
if [ $? -ne 0 ]; then
    abort_test "server_start.log"
fi

csql -u dba ${dbname} > load.log 2>&1 <<'EOF'
create table n_digit (i int);
insert into n_digit values (0),(1),(2),(3),(4),(5),(6),(7),(8),(9);
create table t (id int primary key, a int, b int);
insert into t select rownum, mod(rownum, 4000), 0
  from n_digit n1, n_digit n2, n_digit n3, n_digit n4, n_digit n5, n_digit n6 limit 200000;
create index i_a on t (a);
create table s (k int primary key, v int);
insert into s select id - 1, 0 from t where id <= 4000;
create table tp (id int primary key, a int, b int)
  partition by range (id) (partition p0 values less than (100001), partition p1 values less than maxvalue);
insert into tp select id, a, b from t;
create index i_tpa on tp (a);
update statistics on all classes with fullscan;
commit;
select count(*) from t;
select count(*) from s;
select count(*) from tp;
EOF
if grep -q "^ERROR: " load.log; then
    abort_test "load.log"
fi
loaded=$(grep -cE "^[[:space:]]*(200000|4000)[[:space:]]*$" load.log)
if [ "${loaded:-0}" -ne 3 ]; then
    abort_test "dataset not loaded : expected 200000 rows in t and tp and 4000 in s"
fi
snapshot_cores crash_before.log || abort_test "cannot read CTP core locations"

q_idx="select id from t where a < 400"
q_hint="select /*+ parallel(4) */ id from t force index (i_a) where a < 400"
q_cov="select a from t where a < 400"
# force index: cases 5 and 10 lock rows read through a parallel index scan of t; without it the
# optimizer may drive the nested loop by a parallel heap scan of t instead
q_nl_idx="select /*+ ordered use_nl */ t.id, s.v from t force index (i_a), s where t.a < 400 and s.k = t.a"
q_nl_heap="select /*+ ordered use_nl parallel(4) */ t.id, s.v from t, s where mod(t.id, 4000) = 5 and s.k = t.a"
q_list="select /*+ ordered use_nl */ t.id from (select distinct id from t) d, t where t.id = d.id and t.a < 400"
q_part_idx="select id from tp where a < 400"
q_part_heap="select /*+ parallel(4) */ id from tp where mod(id, 4000) = 5"
q_dptr="select /*+ ordered */ t.id, d.v from t force index (i_a), (select s.v from s where s.k = t.a) d where t.a < 400"

u_t="update t set b = b + 1 where id = 5;"
u_s="update s set v = v + 1 where k = 5;"
u_tp="update tp set b = b + 1 where id = 5;"

# --- Case 1: positive control ------------------------------------------------
run_traced "${q_idx};" idx_twin.log
w=`workers_of idx_twin.log index`
if [ "${w:-0}" -ge 2 ]; then
    write_ok "index_scan_without_for_update_runs_in_parallel"
else
    write_nok "index_scan_without_for_update_runs_in_parallel : expected 2 or more index workers, got '${w}' (cores=`nproc`)"
    cat idx_twin.log
    do_cleanup
    finish
    exit 1
fi

# --- Cases 2-10: FOR UPDATE keeps the rows it read locked -----------------------
check_locked "index_scan_for_update_locks_rows" idx index \
    "${q_idx};" "${q_idx} for updat;" "SCAN (index: dba.t.i_a)" "${u_t}"
check_locked "hinted_index_scan_for_update_locks_rows" hint index \
    "${q_hint};" "${q_hint} for update;" "SCAN (index: dba.t.i_a)" "${u_t}"
check_locked "covering_index_scan_for_update_locks_rows" cov index \
    "${q_cov};" "${q_cov} for update;" "SCAN (index: dba.t.i_a)" "${u_t}"
check_locked "nl_inner_under_index_scan_for_update_of_s_locks_rows" nl_idx index \
    "${q_nl_idx};" "${q_nl_idx} for update of s;" "SCAN (index: dba.s.pk_s_k)" "${u_s}"
check_locked "nl_inner_under_heap_scan_for_update_of_s_locks_rows" nl_heap heap \
    "${q_nl_heap};" "${q_nl_heap} for update of s;" "SCAN (index: dba.s.pk_s_k)" "${u_s}"
check_locked "temp_list_driving_t_for_update_of_t_locks_rows" list temp \
    "${q_list};" "${q_list} for update of t;" "SCAN (index: dba.t.pk_t_id)" "${u_t}"
check_locked "partitioned_index_scan_for_update_locks_rows" part_idx index \
    "${q_part_idx};" "${q_part_idx} for update;" "PARTITION (index: dba.tp__p__p0.i_tpa)" "${u_tp}"
check_locked "partitioned_heap_scan_for_update_locks_rows" part_heap heap \
    "${q_part_heap};" "${q_part_heap} for update;" "PARTITION (table: dba.tp__p__p0)" "${u_tp}"
check_locked "correlated_derived_table_for_update_of_it_locks_rows" dptr index \
    "${q_dptr};" "${q_dptr} for update of d;" "SCAN (index: dba.s.pk_s_k)" "${u_s}"

# --- Case 11: no core -------------------------------------------------------------
if no_new_core; then
    write_ok "no_new_core"
else
    write_nok "no_new_core : new core file or failed core lookup; see case log"
fi

# --- Cleanup phase ---------------------------------------------------------
do_cleanup
finish
