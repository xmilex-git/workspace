# Shell testcase rules (CTP `shell` and `shell_perf`, cubrid-testcases-private-ex)

Work in the TC worktree of [pr-and-jira.md](pr-and-jira.md) §1. The shell rulebook is the source (SKILL.md step 1). This file has only where we differ, facts about CTP, and how to judge CUBRID internals. The cases behind the rules are in `../PITFALLS.md` under "shell rule <n>", by CBRD key.

Model files: the three "Model TCs" of `test-perspectives.md`. For trace and concurrency only: `shell/_06_issues/_26_2h/cbrd_27484/cases/cbrd_27484.sh` (sessions, crash detectors) and `shell/_06_issues/_26_2h/cbrd_27486/cases/cbrd_27486.sh` (parameter, observation for each session). Do not copy their `exit 0`, their `sleep 1` loops, or the core find of cbrd_27484. The guide of CTP is `~/cubrid-testtools/doc/shell_guide.md` §5.

## Where we differ from the rulebook (user, 2026-10-30)

- **Builds**: pre, fix and dev on optdebug only. When a reviewer asks for release:
  - a count or ratio TC gets one develop release row (CBRD-27041),
  - a race TC whose pre NOK depends on a debug assert gets release rows of pre and fix, and the body says which checks separate on release (CBRD-28243).
- **Empty TC PR**: the bot closes it.
- **`kill -INT`**: only on a pid that the TC saved with `$!` from its own `timeout -s INT … &`, with a comment that says why (rule 10).
- **Timing**: no time or footprint check under `shell/` (rules 23, 25).
- **Two sessions on fifos**: start the second one with `3>&-`. Else it inherits the write end of the first fifo, and the first session never
  gets EOF.

## How CTP runs the script

- `. $init_path/init.sh; init test` sets the globals **`result_file`, `case_name`, `case_no`, `cur_path`, `run_mode`, `answer_no`, `pids`** and puts the `cubrid` wrapper of CTP first in `PATH`.
- `write_ok [msg]` and `write_nok [msg|file]` add one line to `${cur_path}/$result_file` and raise `case_no`. **CTP reads only that `.result`.**
- CTP runs the script with **xtrace on**. A result line from two commands has a `+ echo` line between them.
- `finish` stops services, frees broker shared memory, and restores each conf that `change_*_parameter` changed.
- `cubrid deletedb` (the wrapper) looks for cores and fatal errors, and saves volumes and logs.
- The server **starts again** after a crash. Only the pid, a new core or an `assertion` line in `$CUBRID/log/server/<db>_*.err` shows it.
- `show trace` prints `(parallel workers: N, ...)` on the line **after** `SCAN (table: ...)`: use `grep -A1`.
- Digits are **not** masked here: assert worker counts, readkeys, page counts and statistics in a shell TC.

## Skeleton (copy, then fill)

This is a *flow TC*. A *list TC* has each check in `cases/sql/_NN_<name>.sql` with its `.answer`; its cleanup never removes `*.sql`.

```bash
#!/bin/bash
:<<'DESCRIPTION'
Issue:
  CBRD-<N>: <symptom in one sentence>.
  <2-6 lines: cause and what the fix changes, in user-visible terms.>

Setup:
  <tables, sizes, parameters, why the sizes clear the thresholds; the oracle values and why they
  are fixed by the data>

Test:
  1. Positive control: <the trace or statistic that proves the tested path is reached>.
  2. <check>
  3. <check>
  N. No new core and no assertion line in the server error log; cub_server pid unchanged.
DESCRIPTION

. $init_path/init.sh
init test

dbname=db<N>
csql_timeout=300

# --- Cleanup helpers (used by every exit path) ----------------------------
do_cleanup()
{
    cubrid server stop ${dbname} > /dev/null 2>&1
    cubrid deletedb ${dbname} > /dev/null 2>&1 < /dev/null
    rm -rf ${dbname}
    rm -f *.log *.out *_session_*.err csql.err   # flow TC: also the input files its heredocs wrote, by name
}

abort_test()
{
    write_nok "$1"
    do_cleanup
    finish
    exit 1
}

# --- Setup phase ----------------------------------------------------------
change_db_parameter "<param>=<value>"
cubrid server stop ${dbname} > /dev/null 2>&1
cubrid deletedb ${dbname} > /dev/null 2>&1 < /dev/null   # rulebook: /dev/null as stdin of deletedb, backupdb
rm -rf ${dbname}
mkdir -p ${dbname}
cd ${dbname}
# 20M is the rulebook default; a larger size only when the data needs it, with the reason in Setup:
cubrid_createdb ${dbname} --db-volume-size=20M --log-volume-size=20M > ../createdb.log 2>&1
createdb_rc=$?
cd ..
[ "${createdb_rc}" -eq 0 ] || abort_test "createdb.log"
cubrid server start ${dbname} > server_start.log 2>&1 || abort_test "server_start.log"

csql -u dba ${dbname} > load.log 2>&1 <<'EOF'
create table n1 (i int);
insert into n1 values (0),(1),(2),(3),(4),(5),(6),(7),(8),(9);
...
update statistics on all classes with fullscan;
commit;
select count(*) from t;
EOF
grep -q "ERROR" load.log && abort_test "load.log"
loaded=$(grep -cE "^[[:space:]]*<expected rows>[[:space:]]*$" load.log)
[ "${loaded:-0}" -eq 1 ] || abort_test "dataset not loaded"

# --- Case 1: positive control ----------------------------------------------
...
if [ -n "${workers}" ] && [ "${workers}" -ge 2 ]; then
    write_ok "<label>"
else
    cat trace.log
    abort_test "<label> : expected ..., got workers='${workers}' (cores=$(nproc))"
fi

# --- Crash detectors ---------------------------------------------------------
server_pid_before=$(cubrid server status 2>&1 | grep "Server ${dbname} " | sed -e 's/.*pid //' -e 's/[^0-9]//g')
core_before=$(find $init_path $CUBRID ${cur_path} -name "core*" -type f 2>/dev/null | wc -l)
cat $CUBRID/log/server/${dbname}_2*.err > err_before.log 2>/dev/null

# --- Cases 2..N-1 ------------------------------------------------------------
...

# --- Case N: no restart, no core, no assertion --------------------------------
...

# --- Cleanup phase ---------------------------------------------------------
do_cleanup
finish
```

## Rules

1. **Header**: `:<<'DESCRIPTION'` on line 2, with `Issue:` / `Setup:` / `Test:` (one numbered line for each check). At most 40 lines, in terms that the user sees. No workspace numbers.
2. **Placement**: judge.md §2. The directory has the name of the script. One TC for each issue. Split into `cbrd_<N>_<keyword>` only when other settings or a restart, the timeout, or a NOK that cannot name its scenario demands it.
3. **Own database** `db<N>` in its own directory, `--db-volume-size=20M --log-volume-size=20M`. Give the reason for more in `Setup:`. Run `cubrid server stop/deletedb` also **before** createdb.
4. **Parameters** only through `change_db_parameter "k=v"`.
   - Add `change_db_parameter "call_stack_dump_on_error=no"` when the case makes errors on purpose.
   - Pin each parameter that the tested path depends on. A local build carries the campaign conf (`double_write_buffer_size=0`, `log_max_archives=0`, `log_buffer_size=256M`), CI the stock conf.
   - For page flushing, set `double_write_buffer_size=2097152`; `2M` makes createdb fail.
   - `set system parameters` stays until the session ends. Put it after the statements that must run without it (CBRD-28243).
5. **Check 1 is a positive control**: it proves that the path is reached (`parallel workers: N` with N ≥ 2, a statistic, a trace token). When it fails, use the abort path with the measured values, `nproc` and the parameter.
   - The path must also be reached on the latest develop. A dev value equal to the reference is a sign that it is not. Read the dev trace under `;plan detail`: `(batch pages: N (row path: M))` means that the page batch serves the scan. When no token shows the path, build develop with the fix turned off and see the check go NOK (CBRD-27041).
6. **The data gives the oracle values** (`4 x 600 x 8 = 19200`), written in `Setup:`, never measured and pasted. A count that is not equal to the oracle is a defect to name, not a range (CBRD-27299).
7. **Helpers**: each variable in a function is `local`. Never use the names of the CTP globals. Use `pids` only when the case does not call `xkill` between set and read.
8. **One write for each result line**: `echo "${count:-NO_RESULT}"`, `awk '... {print $1; exit}'`, never `printf` + `echo`. Background: `run_session ... > out_N.log 2> session_N.err &`. No glob character (`*`, `?`, `[`) in a message of `write_ok` or `write_nok` (CBRD-27215).
9. **Anchor each grep**: `^[[:space:]]*19200[[:space:]]*$`, `grep -o "0\.00"`. Compare a pid as a full string.
10. **Bounded waits**: `timeout ${csql_timeout} csql ...` on each csql in a loop. Wait for a state with `wait_until <whole seconds> eval '<condition>'`, never with a counter loop or a fixed `sleep`.
    - Run a utility beside a statement as `timeout -s INT <bound> cubrid ... &`, save `$!`, and stop it with `kill -INT` on that pid. `xkill_pid` is `kill -9` and loses the last output of `cubrid statdump -i`.
    - "The statement is running" is an event: `wait_until` on `cubrid tranlist -f <db>` that shows its text. Such a check needs a statement of many seconds, and run time counts (CBRD-27604).
11. **Concurrency** only when the defect needs it: N sessions × M iterations, one verdict line for each iteration, added up by `check_results` as in cbrd_27484.
12. **Crash detectors** around the dangerous phase, as numbered checks: server pid before and after, new cores, `grep -ic assertion` on the new part of the error log.
    - Read the pid with `grep "Server ${dbname} "`: full name and the space (CBRD-27645).
    - Count cores only with `find $init_path $CUBRID ${cur_path} -name "core*" -type f`, never in a host directory (user, 2026-10-12).
    - No file of the case starts with `core` (CBRD-26965).
    - An assert text does not reach the `.err` in a CTP container.
    - A TC that reproduces a crash judges the new cores directly after that step. Then it removes exactly those files (`comm -13` over the sorted finds) (CBRD-28243). When it writes `FATAL ERROR` on purpose, it sets `export SKIP_CHECK_FATAL_ERROR=TRUE` after `init test`.
13. **Verdict count**: the lines of `<case>.result` equal the `write_ok`/`write_nok` calls that ran. Check it after the first CTP run (`CTP_KEEP_COPIES=1`).
14. **Every exit path** reaches `do_cleanup`, then `finish`. An abort path ends `write_nok; do_cleanup; finish; exit 1`. The normal path has no `exit`. `rm -f` names only files of the case.
15. **Judge numbers with computed invariants.** Output of many rows can use an answer file: `format_csql_output` / `format_query_plan` / `format_path_output`, then `compare_result_between_files` (user, 2026-10-30). Compare a string or binary value with its source value, never only by length or row count (CBRD-28243).
16. No fixed paths (`/tmp`, `/home/...`): only `$CUBRID`, `$init_path` and the working directory.
17. **Trace counters** (readkeys, rows, lookup rows, cache hits): compare the parallel run with its `NO_PARALLEL_SCAN` twin **and** with the count from the data.
    - Never use fetch or ioread for that. Caches for each worker (SUBQUERY_CACHE, MEMOIZE) are fixed only as hit+miss.
    - Worker XASL statistics merge only under a buildvalue or mergeable-list gather (cbrd_27184). Before CBRD-27184, a correlated subquery at depth k is counted k times.
    - A partitioned inner multiplies the counters of outer nodes, also in a serial run. Compare only the partitioned node and its PARTITION lines.
    - An aggregate with ROWNUM stays a row-by-row gather on each point: a stable control.
    - FUNC `calls` can be more than one for each row. Judge "at least the row count" or "equal to the serial twin" (CBRD-27299).
18. **Old comparison points**: lower `parallel_scan_page_threshold` with `change_db_parameter`. Before 7355bcec7 (2026-09-09) the default is 2048 pages, after it 256. For index scans in cases and probes, set `parallel_scan_page_threshold=16` (CBRD-26722). The gather of plain LIMIT/ROWNUM queries changed at e4a79972c: read the trace on pre and dev first (cbrd_27217).
19. **Margins** (user, 2026-10-08): an estimate is ≥5x above or ≤1/5 of its threshold, a page or row count ≥3x. Write the margin into `Setup:`. Get the size from values that do not compress (sql-pitfalls.md): list files compress long strings too. Probe a resource-limit scenario after the same statements that the case runs before it, and size its query for each shape that the engine can select (CBRD-28345).
20. **Checks of one shape share one helper**, and each check keeps its own trace guard (CBRD-28243).
    - A missing measurement is a failure, never 0 (cbrd_27217 `loop_verdict`).
    - A check that passes near 0 must prove in the same guard that the workload ran (CBRD-27604).
    - Require the token of the plan shape too (`hash_probe` lines 0, `HASH BUILD #N (..., method: memory)`), so that a later plan change cannot pass (CBRD-28243, CBRD-28345).
21. **csql after an error**: the default single-line mode continues after a failed statement (heredoc, `-i` file; exit code 0). `-c` and `--no-single-line` stop at the first failed statement (exit code 1). `-e` makes `-c` continue after a failed execution, but not after a syntax error. A loop of failing statements uses a heredoc or `-i` file, or `-c` with `-e`. Read the errors from stderr, where each starts a line with `ERROR: `. (P23)
22. The server's b-tree page count is one more than `Num_total_page` of `SHOW INDEX CAPACITY` for an index with data. Assert a range (CBRD-27100).
23. **No time checks** (user, 2026-10-12): never compare a measured duration with anything: trace `time:` / `fetch_time:`, `SLEEP()`, `SYS_DATETIME`, `date`, "(N sec)" of csql, a ratio of two times, an expected timeout. A timing change becomes a `shell_perf` TC when a switch runs the old path, else the "성능 TC 필요" comment.
    - Exception (user, 2026-12-31): the check "a time in a trace is not 0" is permitted when the defect prints 0 on each run (CBRD-29589).
24. **Plan reuse**: run the same text without `recompile`, and prove the reuse with `cubrid plandump` (never `-d`). The global `Recompiles:` count and `time_stored` of the entry do not change. The `reference count` proves nothing. A `recompile` copy of the same query is the negative control (CBRD-27100).
25. **`shell_perf` TC** (R4 with a twin; user, 2026-10-30): the form of a shell TC under `shell_perf/_06_issues/_26_2h/cbrd_<N>/` or `shell_perf/_40_guava/cbrd_<N>/`. Model: `shell_perf/_40_guava/cbrd_26678/cases/cbrd_26678.sh`.
    - Judge a **ratio of twins in the same run**, over a few repetitions after a warm-up. Never use an absolute time or a baseline of another run.
    - The threshold is at least 15% below the lowest ratio of 4 runs or more. A comment names the build, the machine (cores), the ratios and the margin. Ratios of this shared host show only the direction.
    - A machine with too few cores gets `write_nok` with the count.
    - A state check beside the time check proves that the new path ran.
26. **A NOK prints what it judged**: `cat` the output before `write_nok` or `abort_test`. The message has the measured values, not a file name (CBRD-28243).

## Checklist before you save

- `bash -n <file>` → no output
- `/usr/bin/grep -nE '^\s*(result_file|case_name|case_no|cur_path|run_mode|answer_no)=' <file>` → nothing
- `/usr/bin/grep -nE 'write_(ok|nok) "[^"]*[*?[]' <file>` → nothing
- `/usr/bin/grep -nE '\[ +[`$]\(?|\[ +`' <file>` → nothing (put a command substitution into a variable before `[ ]`)
- `/usr/bin/grep -c 'write_ok\|write_nok' <file>` equals the numbered `Test:` lines plus the abort paths
- each heredoc delimiter is quoted, unless its body expands a variable
- each `cubrid deletedb` and `backupdb` reads `< /dev/null`
- each background `&` has a `wait`, each csql in a loop a `timeout`, and each `sleep` a reason
- `finish` is the last command of the file
- rules 1, 5, 7, 12, 14, 23 and 26 hold for each check
- the `writing-rules.md` of the rulebook is walked rule by rule: a break is corrected, or it is one of "Where we differ"
