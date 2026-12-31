---
name: cubrid-diagnose
description: CUBRID companion to diagnosing-bugs — where to run a probe (SA vs CS, namespace jobs, archive and release-line builds), how to design one that discriminates, how to read a core or a server error stack without hanging anything, the gdb boundary, cross-thread heap aborts, the triage report shape, and cleanup. Use when a CUBRID defect must be reproduced, probed or diagnosed ("재현해봐", "core 분석", "develop에서도 그래?", "왜 이런 에러가", "이 이슈 진짜 결함이야?", triage of a workspace issue, a crash or hang in cub_server/csql), alongside the generic diagnosing-bugs loop.
---

# cubrid-diagnose

`diagnosing-bugs` gives the loop: reproduce, minimise, hypothesise, instrument, fix. This skill adds what that loop needs to know about CUBRID and this host. `(P<n>)` points to the incident in `PITFALLS.md`.

**When a probe runs**: in the final check only (`cubrid-engine-dev`, ADR 0111). Before that, follow the defect through the code, the logs and the cores that exist. Write the cause as an assumption, with the probe that would refute it. A performance question measures when it needs to.

**`RECIPES.md` has the special setups. Read its section before you do one of these:**

| Situation | Section |
|---|---|
| an HA path, or several HA nodes | 1 |
| vacuum must remove keys or pages during the probe | 2 |
| the probe crashes the server, or tests crash recovery | 3 |
| a failure must be injected (allocation, refusal, error return) | 4 |
| a core of a container or of gha-ci must be read | 5 |
| your probe server does not answer | 6 |
| one thread destroys what another thread uses, or a defect needs concurrent sessions | 7 |
| a lock wait, or lost overlap between query stages, must be measured | 8 |
| a tool in a network namespace must be stopped | 9 |
| a message of a CAS fold tool is lost | 10 |

## Terms

- **SA / CS**: `csql -S` runs the engine inside the client. `csql -C` and JDBC use a `cub_server`. Only CS packs values for the network, traces (`show trace`), tracks leaks for each request, and runs SERVER_MODE paths such as parallel scans.
- **namespace job**: a probe under `unshare -Urmipnf` with volatile overlays over the install and a new DB. Use `tools/fast-gate/fast-sa.sh` (SA), or `fast-cs-csql.sh` / `fast-cs-jdbc.sh` (CS). It has private ports and shm, and writes nothing to the install. Inside, the user is `root`: use `$(id -un)`, not `$USER`. The DB names are `cas0`, `cas1`, …: normalize `:cas[0-9]+:` before a diff.
- **archive build**: a gha-ci develop build at `http://192.168.1.48:30080/builds/develop/<40-char sha>/{debug,release}/CUBRID.tar.gz` (`debug` = optdebug). The archive keeps about one month. Check with `curl -sfI --noproxy '*'` before you plan on one.
- **release-line install**: an official release under `~/release/CUBRID-<stamp>`, from `https://ftp.cubrid.org/CUBRID_Engine/<line>/`.
- **discriminating row**: a row that matches only if the claimed mechanism is true.
- **driver row**: a one-row outer table (`/*+ ordered use_nl */`) that keeps every inner emission inside one root row.
- **core store**: host cores are at `/data/core/core.%e.%p.%h.%t`. Use `find /data/core/` with the last slash. Container cores are under `/bench/hdd/core/ctp/<run>/shard_N/`.

## 1. Where to run the probe

- **Use CS mode on an optdebug build**, unless the question is only about SA. `csql -S` cannot show a defect in execution again, value transfer, tracing or parallel scans, and its `show trace` is NULL. Read the trace directly after the query. (P1)
- **A develop commit**: use its archive build, else a local `INSTALL_PREFIX=… just build`. (P2)
  - `just build` writes the campaign conf into a new install. Copy the worktree's `conf/cubrid.conf` back and set the port.
  - An archive binary has `RPATH=/home/CUBRID/lib`. Run it with `LD_LIBRARY_PATH=<inst>/lib` and confirm with `ldd`.
  - Keep `CUBRID_TMP` short: the socket path has 107 bytes at most.
  - Stop the master by the pid whose `/proc/<pid>/exe` is under the install. Never use `cubrid service stop` or `pkill`.
  - After a crash, wait about 10 s before you start the next version.
- **"Since which version"**: use the release-line installs `~/release/CUBRID-11.4.6.1963`, `-11.3.6.1321`, `-11.2.9.0866`, `-11.0.16.0419`, `-10.2.18.9024`. There is no public 11.1. (P3)
  - 11.2, 11.0 and 10.2 need `libncurses.so.5` on `LD_LIBRARY_PATH`: `nix-build tools/legacy-libs/ncurses5-el8.nix -o .git_ignored_dir/legacy-libs/ncurses5`.
  - Claim a port first. If the port of the install is taken, make a shadow install with your port: symlinks except `conf`, `log`, `var`, `tmp`.
- **A/B over two installs**: compare the confs before you read a result. (P4)
  - `rg -n '^(max_plan_cache_entries|plus_as_concat|return_null_on_function_errors)' <install>/conf/cubrid.conf` on both.
  - Hardlinked variants (`cp -l`, `-pc0`) share one conf (`ls -i`). Break the link before an edit: `cp -p` to a new name, then `mv` back.
- **A baseline from an earlier run** has the conf of that time. Compare `ls -l --time-style=+%T` of each conf with the baseline's output file. If the conf changed later, give the new arm the old lines that change the measured quantity, or run the baseline again. (P31)
- **Generate rows** with a seed table, a cross join and `ROWNUM <= N`: `CREATE TABLE t1 (n INT PRIMARY KEY)` with 10 rows, then `INSERT INTO t SELECT ROWNUM, … FROM t1 a, t1 b, t1 c … WHERE ROWNUM <= N`. Do not use `CONNECT BY LEVEL <= N` for more than a few thousand rows. A recursive CTE stops at `cte_max_recursions` (2000). (P5)
- **A copied database still names the original in `_vinf`.** Without a correction, the engine opens the volumes of the original, and `cubrid deletedb` deletes them. (P18)
  1. Rewrite every line of `_vinf` to the directory of the copy (cubrid-fastmig: `basedb/safe_copy.sh`) and print it before the first start.
  2. After the start, check that `ls -l /proc/<cub_server pid>/fd` has no path outside the copy.
  3. Remove the copy with `rm -rf` and its literal path, never with `deletedb`.
- **Parallel SA work**: give each stream its own `CUBRID_DATABASES` directory and its own database. Count the error lines of both sides before you count differing lines. (P26)

## 2. Design the probe

- Make a claim about develop only after a run on a develop build with a discriminating row. (P6)
- If a statement fails on develop, run it on the candidate in three ways: with keys reached, on an empty table, and with a bound that skips every key. Read the error count of the server log beside the client message. (P6)
- For a stale subquery result or dptr, put a driver row in front. A 2-table join hides a missing reset for each row. `xasl_debug_dump=yes` (optdebug, client parameter) prints the node that owns the dptr list. (P7)
- A statement that runs on develop must continue to run, unless a spec decision breaks it. SERIAL (`s.next_value`, `s.current_value`), host variables, PL/CSQL and JDBC binds are in real applications: if they now fail, the engine is wrong, not the test. The only exception is a session variable as a typed operand. Record it in the ticket. (P9)
- **After two failures of one item, stop patching consumers.** The same applies when a fix for one symptom shows a second symptom of the same kind. (P10)
  1. Write the shared cause in one line: one producer decision and its consumers.
  2. Measure develop for each kind of consumer in separate statements: output, aggregate, comparison, arithmetic, CAST, WHERE/IN/BETWEEN, ORDER BY, CASE. Do it across releases.
  3. Fix the decision at its site and delete the consumer patches.
  4. Add an assert at generation time that compares the decision with the declaration. Then run the gate again.
  - A type that the compiler can know from the schema, the spec or the plan is a generation defect, never an exception.

**Probe data for the change:**

- **Comparison, coercion or key reading**: use values that compare equal but differ (`-0.0` and `0.0` DOUBLE, a TZ type, a collation without `allow_index_opt`). Add a NULL (MIN/MAX of an empty partition) and a pair of one type with another precision (CHAR, NUMERIC). Add a converted first column of a multi-column index. (P34)
- **Binds**: use `prepare s from '…'; execute s using …` in csql besides CQT binds. The TC needs a PREPARE/EXECUTE case. Say that a bind is typed at compile only after a plan probe on the exact statement. (P35)
- **Statements folded to no row**: select plain columns, or groups with GROUP BY, never `count(*)`. A folded statement has no XASL, so `;plan` prints nothing. (P36)
- **Subquery result cache** (`/*+ QUERY_CACHE */`): run six or more such subqueries in csql, or the concurrent-miss shape. With one to five, the registered lookup is never reached. (P37)
- **OOS values**: write incompressible values. `repeat ('x', N)` compresses and stays in the row. (P41)

**Grammar that wastes a probe** (P8):

- Write `(@v := s) a`, not `select @v := s a`. Put no quoted value into a probe label.
- Write `… group by g using index a, b order by 1`, not `using index … group by`.
- ROWNUM and ORDERBY_NUM() cannot share an expression with a column or a correlated subquery, except in a CASE/IF/DECODE condition.
- `count(*)` over a CONNECT BY subquery gives 1 for each start row (CBRD-27461). Use `count(col)` or `max(level)`.
- CQT answers print only `Error:<code>`, so CTP does not see a changed message text.
- JDBC cannot prepare a CTE with an untyped `?` in its select list (-494).
- The client coerces `cast(? as int)`. Use `concat(?, '')` to reach the server path. A literal-only expression folds at compile.
- An indexed column fails at scan open on develop too. Probe an unindexed column.
- A PL/CSQL function with PARALLEL_ENABLE that uses SQL is refused at CREATE. Only a Java SP or an undeclared SP in a worker reaches the runtime refusal. The client sees only -889 for PL/CSQL in a worker; the text is in `log/pl/*_pl.log`.

## 3. Instrument

- **Where does the server raise error -NNN?** Add `call_stack_dump_activation_list=-NNN` to the smoke conf. `er_set` then writes the stack into `$CUBRID/log/server/<db>_<date>.err`. (P11)
  - Client parser errors do not pass `er_set`: run `timeout N gdb -batch -x <script> --args csql -S …`.
  - `xasl_debug_dump=yes` shows SERVER_MODE paths (access-spec flags such as `no_parallel_scan`).
- Put every csql and gdb under `timeout`. Never use `pgrep -f` with a string of your own command line, and never an unbounded `wait`. (P11)
- **gdb is for diagnosis, not for evidence. Never attach it to a live `cub_server`**, except a server of your own that you started for this: to force one failure (`cubrid-engine-dev` section 4). Else use it offline on a core, or on SA `csql -S` in a namespace job: `gdb -batch -x cmds.gdb --args csql -S … -i <sql>`. (P12)
  - Set a pending breakpoint whose `commands` print `bt` and `continue`. `info breakpoints` at the end gives the hit count; read its sub-locations before you compare counts.
  - Break on a source line, not on an extern function: the `@plt` stub stops first and has no arguments.
  - A runner waits for a `printf "=== GDB READY\n"` that the command file prints before its first `continue`.
  - The frame line of an optdebug build can be a loop head near the real call.
- Start gdb by its plain name, never the binary of the distribution. The name is a link to `scripts/gdb-safe`, which limits memory (`GDB_MEM_GB`, 16) and time (`GDB_TIMEOUT`, 600 s). Set no breakpoint in `memoize.cpp`: gdb never finishes with its debug information. (P47)
- **To time a cancel**, send `KILL QUERY <tran index>` from a second csql and measure until the first client has its error and the server uses no CPU. The end of a client that got `^C` proves nothing. Take the index from `cubrid tranlist -s` as a bare number. (P50)
- **To list the places that change a flag**, first list every function and every assignment that writes the field. Then list the callers of each function. A search for one function name misses its wrappers. Confirm the list with a gdb `watch -l` on the field in a failing run. (P51)
- **In a script, end a background job with `kill` (TERM), never with `kill -INT`.** The script starts it with SIGINT ignored, so the `wait`
  after it does not end. Put `timeout` around each turn of a script. (P52)
- **Match a core by the pid that you own**, never by time and name. (P13)
  - Start csql with `&` and keep `$!`. `$!` of a `timeout` command is not the pid of csql.
  - Take the `cub_server` pid from `/proc/<pid>/exe` before the probe.
  - Then `find /data/core/ -name "core.*.<pid>.*"`. `%e` is the name of the thread: a server assert is `core.transaction.<pid>…` or `core.vacuum.<pid>…`, never `core.cub_server.*`.
  - Run gdb with the binary of that process. Cores are sparse: use `du`, not `stat`.
- **An `mspace_free` or `db_private_free` abort on a `parallel-query` thread** is a cross-thread free until you prove otherwise. Private heaps belong to one thread, so such a free aborts only sometimes and makes a bisect jump. (P14)
  - In gdb, `thrd->private_heap_id` is the `HL_MSPACE*`. Print base and size of `((mstate) msp)->seg` for the crashing thread and for the connection thread with the same tran_index (in `qexec_execute_query` / `run_jobs`).
  - See which range holds the pointer. Then look for the producer of that value in the main thread (gate, pin, recipe).
- **An intermittent crash or hang in glibc `malloc` or `free`** is heap corruption from an earlier request. The same is true for a crash handler that waits in `__lll_lock_wait_private`. (P19)
  - Run the probe again with `MALLOC_CHECK_=3 MALLOC_PERTURB_=165` in the environment of the server. For CTP: `CTP_ARGS="--env MALLOC_CHECK_=3 --env MALLOC_PERTURB_=165"`.
  - Also set `use_system_malloc=yes`, else memory from `db_private_alloc` stays invisible. Only optdebug and debug obey it; release ignores it silently.
  - Put that line into the conf of an install copy (`cp -al`, then `cp` + `mv` of the conf), never into a shared install.
  - These settings do not report a write inside a freed block. For a use after a free, also run csql or the server under `valgrind --undef-value-errors=no` with `use_system_malloc=yes`. Compare with a develop build.
  - A rollback to a savepoint frees each cached `SM_CLASS` of the client. If a change adds such a rollback or a new error before one, interrupt its statements under valgrind. Include foreign keys, partitions and CASCADE.
  - Bisect on archive builds with the same environment. Read the stack from `out/cubrid-log/coredump/*.coredump`, because the watchdog can cut a large core.
- **Memory check of a change in query compilation** (parser, semantic check, XASL generation): also run statements that compile several times in one parser. (P27)
  - `CREATE TABLE ... PARTITION BY ... AS SELECT`, a function index, `INSERT ... VALUES` followed by `INSERT ... SELECT`, `ON DUPLICATE KEY UPDATE`, `ALTER ... ADD PARTITION`.
  - Add a sample of the DDL and INSERT cases of the sql suite through `csql -S`, with the malloc environment above.
- **A leak**: use `enable_memory_monitoring=yes` and `cubrid memmon -o <file> <db>` around repeated runs. RSS and private-heap counts miss malloc. (P42) First `cd` into a scratch directory, because the server writes `finalize_dump.txt` into its working directory. (P45)
- **`cubrid plandump`**: compare `Fix` and `Unfix` only over runs whose `Inserts` delta is 0. (P40)
- **`cubrid checkdb` is not a test.** "정합성 체크" means that you compare query results with a serial no-hash reference. Run checkdb only for work that changes the index structure, on a small DB, and name it in the report. (P15)

**Measure cycles or wall time only inside `tools/bench-env/bench-env`** (P46):

1. `bench-env open <name> <cpus> <mem GB> <install>...`. It gives one NUMA node, one thread for each physical core, and code pages that stay on that node.
2. Give each compared build its own `just install-copy`, never the install of another session. All builds use the same environment.
3. Start servers, clients and containers through `bench-env run`.
4. `bench-env check` must return 0 before the first timed round and after the last one. If not, discard the rounds between.
5. Run builds beside it under `taskset -c "$(bench-env rest)"`. End with `bench-env close`.
6. Report the node, the CPUs, and the difference between two copies of one build.

Instruction counts do not depend on the placement and need none of this.

## 4. Report a triage

For each issue, write (P16):

- Does it occur on a develop **release** build in CS mode, with the default conf (only the port set)? Say so only after a run, never from the source.
- A severity from 0 to 10 with its reason. Broken data is high, a shape that nobody writes is low, an assert that only optdebug has is 0.
- Repro steps that read "start the server, run this SQL". Name each setting that the probe cannot do without.

Test the claims of the issue body again before you repeat them. Leave out fix directions and names of internal tools; stack frames are permitted. Deliver a Korean `.md` with SendUserFile and a short summary table. Evidence for JIRA comes from develop builds only (`cubrid-jira-issue-write` P2). A repro on a branch install stays in the workspace issue.

## 5. Clean up

- Delete a core directly after you recorded its cause: the assert text and the case, or a backtrace in `cores-analyzed.txt` of your scratch. Delete the DB directories of a smoke after you read the logs. Delete a CTP run dir after you copied its evidence. Keep only the latest passing baseline. (P17)
- Never touch the cores of another session: list them for the user. Answer "how much disk" with a `du` table for each location. (P17)
- Stop the servers and masters of the probe by pid and release their ports (`cubrid-server-control` P4, P8). Restore a conf that the smoke rewrote. (P11)
- The `work` directory of an overlay refuses `rm -rf`. Run `chmod -R u+rwx <the same literal path>` first. (P32)
