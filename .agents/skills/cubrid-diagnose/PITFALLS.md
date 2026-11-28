# PITFALLS — the rules in SKILL.md and the probes that produced them

Each `P<n>` is one rule. The **Rule** line is the exact sentence SKILL.md carries at the step named in
**Applies at**; keep the two byte-identical. **Case** is the probe or incident that paid for the rule.
**Source** is where the lesson lived before it was folded in here (auto-memory slugs are deleted once
absorbed; kept for traceability only).

Adding a case: one `Case (YYYY-MM-DD):` line under the rule it confirms, in the session that hit it.
A new rule only when no rule fits — then add the sentence to SKILL.md in the same commit.

## Where to run the probe

### P1 — CS mode, not SA
- Rule: A probe runs in CS mode on an optdebug build unless the question is SA-only: `csql -S` shows `show trace` as NULL for every statement, tracks no resource leaks, does not pack values over the network and never runs SERVER_MODE-only paths, so a defect in re-execution, value transfer, tracing or parallel scans is invisible there — use a `fast-cs` job (or JDBC) and read the trace right after the query.
- Applies at: Where to run the probe
- Case (2026-09-29, PR 7991 review): 12 of 12 traces NULL under `csql -S` on three installs; the fast-cs job (fast-sa plus a private netns, `ip link set lo up`, `cubrid server start`, `csql -C`) ran 9 jobs in 5–11 s.
- Case (2026-10-15, PR 7658): `prepare st … execute st` returned the previous execution's value in csql -C and in a CTP shell case, correct values in csql -S and in the CTP sql (JDBC) case — the freed per-execution block was reused, so the stale pointer read the right value unless the network packed it.
- Case (SSOT §1.6): a selftest passed in SA mode while the same query crashed a live server; the resource tracker's leak checks run per request in CS mode only.
- Case (2026-10-20): a tran_info probe copied a shell TC's `grep '$USER'` inside `unshare -U` and marked all 4196 loaddb rows as mismatches — the login user shows as `root` there.
- Source: memory:sa-probe-gotchas, memory:stale-read-defects-need-cs-csql-path, CUBRID_SSOT.md §1.6

### P2 — archive builds on the host
- Rule: A repro on a develop commit uses the archive build for that sha when the archive still has it, else a local `INSTALL_PREFIX=… just build` (release ≈ 3 min; it then overwrites the conf with the campaign conf — copy the worktree's `conf/cubrid.conf` back and set the port); an archive's binaries carry `RPATH=/home/CUBRID/lib`, so run them with `LD_LIBRARY_PATH=<inst>/lib` and confirm with `ldd`; `CUBRID_TMP` stays short (the socket path must fit 107 bytes); the install's master is stopped by the pid whose `/proc/<pid>/exe` is under it (no `cubrid master stop` in archives, never `cubrid service stop` or `pkill`); after a crash run, wait ~10 s before starting the next version so the respawned orphan does not register with the new master.
- Applies at: Where to run the probe
- Case (2026-10-07, #386): an 83-character `CUBRID_TMP` failed with `-359 Datagram bind error … Invalid argument`; 69 worked. `cubrid master stop` printed "utility-name is invalid". Core names used the thread's comm (`core.vacuum.<pid>`). Release logs `vacuum_er_log_error` lines with the stock conf; `er_log_vacuum=147` gives per-page timelines but GBs of log (`error_log_size` in bytes). An incompressible one-row-per-page payload: `varchar(10000)` of ~70 concatenated `sha2(…,512)` values (CHAR(9000) is rejected).
- Case (2026-10-13): the 2026-09-09 fix commit 3339858ec was gone from the archive (404) although it had been mirrored on 10-08; the window had moved from 09-07 to later. `tc-install.sh <sha>` falls back to a local optdebug build (~10 min).
- Case (2026-10-20, PR 8196 / develop c966fabc6 release tarballs): RPATH `/home/CUBRID/lib` does not exist on this host.
- Case (2026-11-27, CBRD-28426 review fix): the incremental builds had overwritten both installs of the pre-fix head `21596a7295`. The optdebug one was still in a kept CTP run (`~/ctp-run-out/workspace/sql-<run>/shard_0/CUBRID`, same libcubrid fingerprint as the gate record), and the release one on the artifact server as the PR head's CI build (`builds/pr/<head sha>/release/CUBRID.tar.gz`); both ran under the namespace runner, which binds the RPATH.
- Source: memory:host-repro-on-gha-archive-builds

### P3 — release-line installs
- Rule: "Since which version" is answered on release-line installs: `~/release/CUBRID-11.4.6.1963`, `-11.3.6.1321`, `-11.2.9.0866`, `-11.0.16.0419`, `-10.2.18.9024` (no public 11.1); 11.2/11.0/10.2 need `libncurses.so.5` from `nix-build tools/legacy-libs/ncurses5-el8.nix -o .git_ignored_dir/legacy-libs/ncurses5` on `LD_LIBRARY_PATH`; each install's conf is stock except `cubrid_port_id` — claim a port first, and when the port is taken make a shadow install (symlinks except `conf`, `log`, `var`, `tmp`) with the claimed port.
- Applies at: Where to run the probe
- Case (2026-10-18, CBRD-27668): the user asked for every release line, not only 11.5; installs were fetched from `https://ftp.cubrid.org/CUBRID_Engine/<line>/CUBRID-<stamp>-Linux.x86_64.tar.gz` (md5sum file beside). Rocky 8 lacks ncurses 5; nixpkgs `ncurses5` needs GLIBC_2.33+, so the Rocky 8.10 `ncurses-compat-libs` RPM is unpacked by the nix expression (user, 2026-10-27: "nix 이용해서 실행되게 만들어").
- Case (2026-10-19, #455): port 1708 was claimed by another session; shadow installs under `.git_ignored_dir/scratch/issue455/inst-<tag>` kept the shared installs' confs untouched; the runner stops the master by matching `CUBRID=` in `/proc/<pid>/environ` because `exe` resolves to the real install.
- Case (2026-10-25): zsh `$b:src/...` applies the `:s` modifier — write `${b}:src`.
- Source: memory:release-line-installs-for-version-checks

### P4 — A/B confs
- Rule: A/B over two installs starts with their confs: hardlinked variants (`cp -l`, `-pc0`) share one `conf/cubrid.conf` (`ls -i`), so `rg -n '^(max_plan_cache_entries|plus_as_concat|return_null_on_function_errors)' <install>/conf/cubrid.conf` on both before reading any result, and break the link (`cp -p` to a temp name, `mv` back) before editing one.
- Applies at: Where to run the probe
- Case (2026-10-07, PR 8022 review, #389): a develop "latest" install and its `-pc0` hardlink variant shared one conf (same inode), so the base ran with `max_plan_cache_entries=0`; a PREPARE → ALTER → EXECUTE probe then looked like a PR-only plan-reuse defect; with the cache on, develop reused the folded plan like the PR.
- Source: memory:ab-install-conf-check-plan-cache

### P5 — probe datasets
- Rule: A database loaded for a probe is generated by seed table × cross join × `ROWNUM <= N` (`CREATE TABLE t1 (n INT PRIMARY KEY)` with 10 rows, then `INSERT INTO t SELECT ROWNUM, … FROM t1 a, t1 b, t1 c … WHERE ROWNUM <= N`), never `CONNECT BY LEVEL <= N` beyond a few thousand rows; a recursive CTE stops at `cte_max_recursions` (2000).
- Applies at: Where to run the probe
- Case (2026-09-16, PR 7866 boundary check): `INSERT … SELECT level FROM db_root CONNECT BY LEVEL <= 300000` ran 30+ minutes at 100 % CPU with 8 GB+ RSS on the base build too — the hierarchical query's own cost, not the patch.
- Source: CUBRID_SSOT.md §3.19, memory:ctp-new-tc-needs-answer-and-as-is

### P18 — a copied database names the original
- Rule: A copied database is opened by the engine only after its `_vinf` names the copy: a reflink or `cp` copy keeps the original's absolute paths in `_vinf` and in every volume header, the engine reads `_vinf` first (a header path that differs only gives a -114 notification), so a server or SA utility on an unfixed copy opens the original's volumes and `cubrid deletedb` deletes them; rewrite every `_vinf` line to the copy's directory (cubrid-fastmig baseline DBs: `basedb/safe_copy.sh`), print it before the first start, check `ls -l /proc/<cub_server pid>/fd` holds no path outside the copy, and remove a copy by its literal path with `rm -rf`, never `deletedb`.
- Applies at: Where to run the probe
- Case (2026-10-30, workspace#515): the cubrid-fastmig develop baseline `pristine/clean` was reflink-copied to scratch and only `_keys` removed; the server opened the registered DB's `_x001`/`_x002` beside the copy's volume 0, the probe's DML went into them, and the closing `cubrid deletedb` removed the registered DB's volumes and logs. Restored with `rsync -a --delete pristine/clean/ clean/` and a sha256 diff of 0 against `evidence/clean/pristine.sha256`. The same thing happened once with `addvoldb -S` (workspace#494).
- Source: workspace#515 resolution

### P26 — one database directory per SA stream
- Rule: SA work that runs at once (two smoke streams, callgrind or `perf stat` lanes) gets one `CUBRID_DATABASES` directory and one database per stream: `createdb` and `deletedb` rewrite the directory's `databases.txt` under the other stream ("Database … is unknown, or the file "databases.txt" cannot be accessed"), and a second `csql -S` on a database another SA process holds ends at once with "Unable to mount disk volume … is in use", so its output or its profile holds that error and nothing else; a comparison counts the error lines of both sides before it counts differing lines.
- Applies at: Where to run the probe
- Case (2026-11-29, PR 8808 result smoke): a 16-corpus smoke ran two streams in one `CUBRID_DATABASES` directory, each recreating its own database per corpus; the release run showed 494,207 differing lines against the baseline, all from one corpus whose `csql -S` printed "Database "mx" is unknown, or the file "databases.txt" cannot be accessed" while the other stream's `deletedb` rewrote the file. That corpus alone, rerun, differed in 0 lines.
- Case (2026-11-29, PR 8808 callgrind): four `valgrind --tool=callgrind csql -S` runs were started at once on one database; one profile totalled 7,167 Ir for a query of 218M. A probe of two `csql -S` on one database showed the second ending with rc 1 and "Unable to mount disk volume … is in use". The four runs one after another gave the expected totals.
- Source: session 2026-11-29 (PR 8808 index kept for a key with more OIDs than one buffer)

### P25 — HA-only paths need a heartbeat server
- Rule: An HA-only path (a branch on `HA_DISABLED ()`, such as the multi-row UNIQUE check that raises -975) is probed on a CS server started by a one-node heartbeat — `cubrid.conf` `ha_mode=on`, `cubrid_ha.conf` `ha_port_id=<free port>`, `ha_node_list=<group>@<hostname>`, `ha_db_list=<db>`, `setsid cubrid heartbeat start > <file> 2>&1 < /dev/null`, then `cubrid changemode <db>@localhost` until it says active — never `csql -S`, which reads `ha_mode` as off; `cubrid heartbeat stop` leaves the install's `cub_master` on its port, stopped by its pid with SIGTERM, and both confs are restored.
- Applies at: Where to run the probe
- Case (2026-11-24, CBRD-28326): to show that the write order decides a multi-row UPDATE of a UNIQUE column under HA, `csql -S` with `ha_mode=on` in the conf ran both orders without error — `;get ha_mode` printed "off". A one-node heartbeat on the develop optdebug install (030b650ff) reached the check: the key-order index UPDATE gave 2 rows affected, the heap-order table scan -975, and `u = u - 1` the reverse. After `cubrid heartbeat stop` the wrapper's stop printed FAILED and the master stayed on port 1708 until a SIGTERM to its pid.
- Source: session 2026-11-24 (CBRD-28326 grill-with-tla)

## Designing the probe

### P6 — discriminate, and probe the no-key cases
- Rule: A claim about develop is made only after running it on a develop build with a discriminating row; a statement that fails on develop is run three ways on the candidate — with keys reached, on an empty table, and with a bound that skips every key — and the server log's error count is read beside the client message, because a check that moved from scan-open into the key compare fails only when a key is met.
- Applies at: Designing the probe
- Case (2026-10-20, CBRD-27583 an2/24905): develop fails an unindexable key value in `qexec_resolve_key_constant` (`tp_valid_indextype`) before any scan opens; the fork's -181 came from `btree_compare_bound_key` only when the range scan met a key, so a SEQUENCE bind failed on a table with rows but returned 0 rows on an empty table. The TC had rows everywhere. The clue was an extra -181 line in the server log: `scan_key_compare` clears the failed conversion with `er_clear()` after `er_set` wrote the line.
- Case (2026-10-25, PR 8213 Q19): "develop cuts 35203 to '3'" was stated without a run; the user: "develop이 숫자를 저렇게 잘라서 비교한다고??" — false, as was its rationale.
- Case (2026-11-27, CBRD-28426 review probes): two probes read as "no effect" for reasons of their own. (1) "Does a nested SELECT of a stored function give the outer statement a new snapshot?": the first probe's only nested statement started before the other session's commit, so both answers gave the same count; with a nested statement on every row and an index scan (rows looked up one by one) the outer count dropped from 40 to 39. A 40-row heap scan could not show it either: the rows were one page, whose visible rows are collected at once. (2) A series of two-session probes whose writer inserted into the table the next probe's function condition read (`if x = 7` on a count) silently stopped sleeping after the first probe; writers of a probe series touch rows no trigger reads.
- Case (2026-11-27, PR 8782 review probes): the counts of a probe statement that ended in an error were reported as a measurement. `select count(*), sum (o.v) ...` overflowed INT part of the way (`Overflow occurred in addition context`), on each build at a different row, so "39,498 fetches for 19,480 keys against 120,000 for 20,000" compared two aborted runs; only the per-key ratio happened to hold. The driver now prints the statement's result line beside its trace counts, and sums are taken as BIGINT. The same drivers used a table below the parallel scan threshold of their conf, so the "parallel" twin ran serial: the `parallel workers` line is read before a count is called a worker's.
- Source: memory:error-probe-needs-no-key-reached-case, memory:verify-develop-claims-before-stating

### P7 — driver row
- Rule: A "subquery result reused across inner rows" or stale-dptr question is probed behind a driver row: `qexec_clear_all_lists` runs once per root row, so a 2-table join hides a missing per-row dptr reset; `xasl_debug_dump=yes` (optdebug, client parameter) prints which node owns the dptr list.
- Applies at: Designing the probe
- Case (2026-10-06, PR 8114 greptile review): the 2-table ANTI probe was 52/52 correct on develop; the same query behind a 1-row driver was 26/52 stale (CBRD-26872 anti-survive defect). The CBRD-27567 TC's `cz` table does the same.
- Source: memory:dptr-staleness-probe-needs-middle-scan

### P8 — grammar and client-side folding
- Rule: csql and CQT grammar that wastes a probe: `select @v := s a` is ambiguous — write `(@v := s) a`; no quoted values inside probe labels; `… group by g using index a, b order by 1` (not `using index … group by`); ROWNUM / ORDERBY_NUM() cannot share an expression with a column or correlated subquery (only CASE/IF/DECODE conditions escape); `count(*)` over a CONNECT BY subquery returns 1 per start row (CBRD-27461) — use `count(col)` or `max(level)`; CQT answers print only `Error:<code>`, so message-text changes are invisible to CTP; JDBC cannot prepare a CTE whose select list holds an untyped `?` (-494); `cast(? as int)` is coerced on the client, so the server's path never runs — hand it a string with `concat(?, '')`; literal-only expressions fold at compile; an indexed column's comparison fails at scan open on develop too (probe an unindexed column); a PL/CSQL function declared PARALLEL_ENABLE that uses SQL is refused at CREATE, so the runtime refusal text is reachable only by a Java SP or an undeclared SP in a worker, and PL/CSQL in a worker shows the client only -889 (the text is in `log/pl/*_pl.log`).
- Applies at: Designing the probe
- Case (#367 round 3): most bind statements tested nothing — `execute q using 'abc'` into `cast(? as int)` answered -494 on develop and dpin alike before the server's gate ran. Pair each statement with its result block before trusting a TC's coverage.
- Case (2026-10-13, PR 8136 Case 13): the CONNECT BY `count(*)` trap recurred after it had been recorded — the index count-only path in `qexec_intprt_fnc` does not exclude `connect_by_ptr`.
- Case (#364): proving a PX scan over JDBC — CasProbe's `run()` checks the connection with `select 1 from db_root` after every case, so the next `show trace` traces that; read the trace right after the query. CasProbe compiles once per out-dir (`classes-<jar hash>`): a new out-dir after editing it.
- Source: memory:sa-probe-gotchas

### P9 — develop's answer needs a reason to break
- Rule: A statement that runs on develop keeps running unless the break is justified at spec level: SERIAL (`s.next_value`, `s.current_value` in comparisons, arithmetic, aggregates), host variables, PL/CSQL and JDBC binds are written by real applications, so turning their develop result into an error means the engine is wrong, not the test; session variables as typed operands are the only accepted exception, and the exception list is recorded in the ticket.
- Applies at: Designing the probe
- Case (2026-10-07, PR 8022 first-value experiment): the user: "develop에서 되던데 안되려면 그만한 근거가 있어야한다? 하위호환성 깨지면 큰일날만한 질의여야해. 물론 세션변수같은건 아무데서도 안쓰니까 상관없는데, serial 같은건 되어야해."
- Source: memory:develop-worked-needs-reason-to-break

### P10 — widen the view on repetition
- Rule: When the same item fails twice, or a fix for symptom A surfaces symptom B of the same kind, stop patching consumers: write the shared-cause hypothesis in one line (a producer decision vs its consumers), measure develop per consumer kind in separate statements (output, aggregate, comparison, arithmetic, CAST, WHERE/IN/BETWEEN, ORDER BY, CASE) across releases, fix at the decision site, delete the consumer patches, add a generation-time assert comparing the decision with the declaration, and only then rerun the gate; a type the compiler can know from the schema, spec or plan is a generation defect, never an exception.
- Applies at: Designing the probe
- Case (2026-10-19, CBRD-27583 S3-33): b144 and b145 patched consumers (output column, then aggregates) of one untouched producer decision (an ENFORCE cast over ENUM decided as element-less ENUM while type checking declared VARCHAR); per-consumer measurement showed develop decides every consumer as VARCHAR. The user: "교훈좀 써놔. 뭔가 몇번 헤매는 상황에서 더 넓은 시각으로 봐서 고치는. … 자꾸 포기하더라고 몇번 실패하면." "Two failures → stop" is a brake on stacking blind fixes, not a reason to drop the item.
- Source: memory:widen-view-on-repeated-failure

## Instrumenting

### P11 — the server's own stack dump
- Rule: For "where does the server raise error -NNN", add `call_stack_dump_activation_list=-NNN` to the smoke conf: `er_set` writes the symbolized stack into `$CUBRID/log/server/<db>_<date>.err` with no debugger; client-side parser errors do not pass `er_set` — run SA `csql -S` under `timeout N gdb -batch -x <script> --args …` (gdb owns the process and ends with it); SERVER_MODE-only paths show in `xasl_debug_dump=yes` (access-spec flags such as `no_parallel_scan`); never `pgrep -f` with a string that appears in your own command line, never an unbounded `wait`, every csql/gdb under `timeout`, and a smoke that rewrote the install conf copies the claimed-port conf back at the end.
- Applies at: Instrumenting
- Case (2026-10-17): a smoke did `P=$(pgrep -u $USER -f "cub_server svdb")` then `gdb -batch -p $P … &` and `wait`; the pattern was in the calling zsh's own command line, so gdb attached to the tool's parent shell, which waited on the script while the script waited on gdb — the user had to interrupt ("gdb 스크립트에 hang문제가 있는거같아").
- Source: memory:server-stack-at-error-without-gdb

### P12 — the gdb boundary
- Rule: gdb is a diagnosis tool, not verification evidence, and it never attaches to a live `cub_server` (a 2026-08-06 attach produced a server core during QA): it reads cores offline and runs SA `csql -S` inside a namespace job (`gdb -batch -x cmds.gdb --args csql -S … -i <sql>` with a pending breakpoint whose `commands` print `bt` and `continue`; `info breakpoints` at the end gives the hit count; a runner waits for a `printf "=== GDB READY\n"` the commands file emits before its first `continue`, since `-p` attach does not echo "Continuing."); break on a source line, not an extern function (the `@plt` stub stops first with no arguments and aborts the `commands` block), read `info breakpoints` sub-locations before comparing hit counts, and expect an optdebug frame line to sit at a loop head near the real call.
- Applies at: Instrumenting
- Case (2026-08-06, CBRD-27181 QA): a gdb attach session produced `core.cub_server`; live attach has been banned since, and code-path proof moved to `perf record -p` symbol bands, counters and A/B outputs.
- Case (2026-09-27, #368 C11): the namespace gdb job (`gdbjob.sh <job dir> <install> <sql> <gdb cmds> <out prefix>` under `unshare -Urmipf --mount-proc --kill-child`, job dir removed with `podman unshare rm -rf`) hit `domain_key_pairs_make` 0 times on constant collections and once on a row's multiset column — pick SQL that reaches the function. fast-sa jobs share pid 15, so same-second cores overwrite.
- Case (2026-10-06, nodatafilter repro): `break pgbuf_ordered_fix_debug` bound libcubrid.so's PLT stub, a condition on an argument failed ("No symbol caller_func") and hit counters doubled. In b179, a breakpoint with 3 locations showed 15 hits for 5 calls.
- Case (2026-11-05, CBRD-27967/27968 repro): a `gdb -p` non-stop attach held one live `cub_server` thread to widen a race. It worked for a serial second session (H1, 5/5), but while the `commands` block slept, threads the server spawned for a parallel query stayed stopped, so other sessions stalled; a misspelled breakpoint symbol left the commands running against a stopped process and gdb's exit left the server in state T (needed `kill -CONT`). The issues then cited a gdb-held run as a repro — the rule was broken; a timing window belongs in an env-gated delay on a probe build, stated as such.
- Case (2026-11-08, CBRD-27430 A6 H2/H3): `gdb -p` attached to the probe's own `cub_server` (breakpoints whose `commands` printed `bt` and continued) to find who S-locked an authorization instance and why a later fetch never reached the server; no core, but the rule was broken again. Its first conditions named OIDs read before the smoke fixture recreated the user (0|1025|38, now 0|1025|41) and reported no hits. The probe-build way: a TLATRACE line at the lock site, with the OIDs read in the same run (`cubrid lockdb`).
- Source: memory:sa-gdb-breakpoint-in-namespace, memory:sa-probe-gotchas, CUBRID_SSOT.md §1.6

### P13 — cores by pid; container cores with a sysroot
- Rule: A core is matched by the pid you own, never by time and name: start csql with `&` and keep `$!`, take a `cub_server` pid from `/proc/<pid>/exe` before the probe, then `find /data/core/ -name "core.*.<pid>.*"` — `%e` is the crashing thread's comm, so a server assert is `core.transaction.<pid>…` or `core.vacuum.<pid>…`, never `core.cub_server.*` — and run gdb with that process's binary; a core from a `just ctp` container unwinds to `?? ()` without the image's glibc: extract the cubridci image rootfs once (`podman create --name x docker.io/cubridci/cubridci@sha256:<digest>`, `podman export x -o rootfs.tar`, `tar -xf … -C <scratch>/rootfs`, `podman rm x`) and read it with `gdb -batch -ex "set sysroot <rootfs>" -ex "set solib-search-path <run>/shard_0/CUBRID/lib" -ex "file <run>/shard_0/CUBRID/bin/cub_server" -ex "core-file <core>" -ex "bt 40"` (the crashing thread is current; an assert shows as `abort_handler → __assert_fail → <CUBRID frame>` with file:line; the assertion text is not in the core); cores are sparse — `du`, not `stat`.
- Applies at: Instrumenting
- Case (2026-10-07, #388): two parallel lanes used `find /data/core -name "core.csql.*" -newer .mark`; the release lane caught the optdebug lane's csql cores, ran gdb with the wrong binary (all `??`) and deleted them; `core.cub_server.*` never matched the server crashes. `timeout`'s child pid is not `$!` — use a watchdog.
- Case (2026-09-28, #345): four container cores gave full backtraces with file:line once the image rootfs (717 MB) was the sysroot; a copy for digest 79a344fc… sat at `.git_ignored_dir/scratch/cbrd25717-repro/rootfs` as of 2026-10-06.
- Source: memory:match-host-cores-by-pid, memory:container-core-gdb-sysroot, CUBRID_SSOT.md §7.3

### P14 — cross-thread heap frees
- Rule: An `mspace_free` / `db_private_free` abort on a `parallel-query` thread is a cross-thread free until proven otherwise: `cub_server` private heaps are per-thread dlmalloc mspaces (`FOOTERS=0`), so a buffer freed by a thread that did not allocate it aborts only when the address check catches it and silently corrupts both heaps otherwise, which makes a bisect non-monotonic; in gdb, `thrd->private_heap_id` is the `HL_MSPACE*` — print `((mstate) msp)->seg` base/size for the crashing thread and for the connection thread with the same tran_index (the one in `qexec_execute_query` / `run_jobs`) and see which range holds the freed pointer, then look for a main-thread producer (gate, pin, recipe) of the freed value.
- Applies at: Instrumenting
- Case (2026-09-21, #307): the pre-execution gate evaluated a value-invariant expression on the connection thread; the PX worker that ran and cleared the same-tree aptr freed it. The bisect had pointed at four different commits. develop guards `TYPE_SP`/`TYPE_DBVAL` the consumer way in `qexec_clear_regu_var` (`for_parallel_aptr`); the fix rule: whoever settles a slot before execution leaves no allocation in it.
- Source: memory:cross-mspace-free-nonmonotonic-bisect, CUBRID_SSOT.md §4.2

### P15 — checkdb is not a test
- Rule: `cubrid checkdb` is not a test: "정합성 체크" in this workspace means comparing query results (variants against a serial no-hash reference), checkdb runs only for work that changes index structure (page split/merge, overflow keys, prefix separators) on a small DB and is named in the report, and worker prompts carry "no checkdb".
- Applies at: Instrumenting
- Case (2026-10-19, CBRD-27583 S3-37): `FAST_CS_CHECKDB=1` had been set on every smoke job when only the overflow-key B-tree smoke needed it; the user: "checkdb는 개 느려서 테스트로 쓰면 안되긴할텐데." 2026-10-22 (CBRD-27727), after "좀 크게해서 정합성좀 맞는지 체크해봐": "checkdb 는 ㅈㄴ 느리니까 쓰지말라고" — name the method in the first status line ("결과 비교, checkdb 아님").
- Source: memory:checkdb-not-a-default-smoke, memory:checkdb-not-a-test-method

### P19 — heap corruption: make it deterministic
- Rule: An intermittent crash or hang inside glibc `malloc`/`free` (or a crash handler stuck in `__lll_lock_wait_private` under `er_print_crash_callstack`) is heap corruption from an earlier request: rerun the probe with `MALLOC_CHECK_=3 MALLOC_PERTURB_=165` in the server's environment (fast-cs/fast-sa jobs inherit it; CTP takes `CTP_ARGS="--env MALLOC_CHECK_=3 --env MALLOC_PERTURB_=165"`), which turns a use-after-free into a deterministic SIGSEGV at the corrupting statement; then bisect on archive builds with the same environment and read the stack from `out/cubrid-log/coredump/*.coredump` of the run, because the abort-on-core watchdog stops the container while a large core is still being written and gdb cannot read the truncated core. Memory from `db_private_alloc` (per-thread lea mspaces) stays invisible to glibc until the conf also holds `use_system_malloc=yes`, which only non-NDEBUG builds honor (optdebug and debug; release ignores it silently), so the check runs on optdebug: put the line in the conf of an install copy (`cp -al`, then `cp` + `mv` the conf so the hardlink breaks), never in a shared install's conf.
- Applies at: Instrumenting
- Case (2026-11-05, CBRD-27596 TC hang in develop Jenkins #449 → CBRD-27947): QA saw release `cbrd_27596.sql` hang once in three runs with a SIGSEGV in `_int_malloc` under `DMRBMemoryPool::restore` and the crash handler deadlocked in `fopen`→`malloc`. Plain `_26_2h` CTP loops passed 7 of 7 and 60 isolated TC runs passed; with the malloc environment the first run crashed at the real culprit (`json_table::scanner::clear` → `delete_mutable`, a second clear pass added by CBRD-27215 b8199438e), 3 of 3, and a SA/CS minimal repro bisected to b8199438e in one step. The suspected commit in the #448..#449 range (CBRD-27802) was innocent. The first core was truncated (515 MB of 2 GB) and unreadable; the run's coredump callstack file had the full stack.
- Case (2026-11-10, CBRD-27974): `qexec_gby_merge_partials` read a slot of the merge table's array that `qexec_gby_mtable_add` had just freed by growing it. The debug server crashed there 11 times in 15 hours of SQLancer; on a debug SA with `use_system_malloc=yes` + `MALLOC_PERTURB_=165` it crashed every time from 2,001 distinct keys (`s->key = 0xa5a5a5a5a5a5a5a5`), with the default conf it returned the right answer, and release + `use_system_malloc=yes` under valgrind reported nothing because release ignores the parameter. AGENTS.md now runs this check on every change's smoke.
- Source: session 2026-11-05 (CBRD-27947), session 2026-11-10 (CBRD-27974)

### P20 — vacuum during a long query needs its log block filled first
- Rule: A probe that needs vacuum to remove deleted keys while a long query runs (a merge or page reuse inside an injected delay) fills the deletes' log block before that query takes its snapshot (a bulk statement right after the deletes, while a held snapshot still blocks vacuum), and logs the vacuum lag (`show log header` Current_append page minus `cubrid vacuumdb -C --dump` "First log page ID referenced") through the window, because vacuum cleans a block only when every transaction in it is older than every snapshot: a block the query's later statements complete waits until the query ends.
- Applies at: Instrumenting
- Case (2026-11-06, CBRD-27968 pass-after): the dispatcher waited 300-900 s at its first `fix_prev_leaf` while the scenario waited for vacuum to empty and merge the last leaf handed out. Seven runs saw the merge only after Q ended (or after the split it had to precede); the lag log showed vacuum fixed at one page while Q ran (1312 -> 8326 pages behind) although it had caught up (10 pages) before the deletes. Moving the 200000-row pump between the deletes and Q, with the RR session still holding vacuum, gave the merge two rounds after H's commit, inside the delay, on the first try (runs fix9 and base1).
- Case (2026-11-09, lazy-snapshot H2): the deletes of a REPEATABLE READ probe were vacuumed only after the scan ended, until the deleting transaction itself wrote a 20000-row insert after its deletes; then 187 pages were deallocated and one reused as a file table page inside the scan's delay.
- Case (2026-11-27, CBRD-28426, a vacuum merge next to a scan holding the leaf after it): the scan had to start after the deletes, so the block was filled while it ran with log that carries no MVCC id: 8000 values of a NOCACHE serial (`select sq.next_value from t0 where rownum <= 8000`; `select count(*)` over that subquery wrote nothing, the serial was not evaluated). Vacuum took the block within 10 s. The leaf boundaries came from a bulk loaded index (`index_unfill_factor=0.5`, 122 INT keys in each 4K leaf) built 4 s after the insert: built at once, the keys kept their insert MVCC id in one run and not in the other (90 against 122 keys in a leaf). DROP SERIAL could not stand in for vacuum: its key removal runs in the commit's postpone, where a latch wait never times out, and a merge there asserts on a debug build (develop `509ca2c` too).
- Source: session 2026-11-06 (CBRD-27968)

### P21 — a crashed server revives and crashes again
- Rule: A probe that crashes the server on purpose expects `auto_restart_server` (default yes) to revive it with the same environment and crash it again: count one core per revival, read the first core by its pid, and stop the install's master by pid once no `cub_server` of the install is left (`cubrid-server-control` P4).
- Applies at: Instrumenting
- Case (2026-11-09, map #618 A8 trace runs): an injected AREA failure crashed the tracer's server (core 32428); cub_master revived it within seconds with the tracer environment, which crashed at the same step (core 32759, a different symptom: an assert instead of SIGSEGV), and the wrapper's `stop` returned `RESULT: FAILED` with the install's master still listening. Four runs left a master each until it was stopped by pid.

### P22 — vacuum frees a heap page only after its single pending vacuum
- Rule: A probe that needs vacuum to deallocate heap pages gives each page one row (records over half a page, `enable_string_compression=no` in the server conf, which also keeps `CHAR` padding uncompressed), because `vacuum_heap_page` removes an emptied page only when its status is `HEAP_PAGE_VACUUM_ONCE` (`vacuum.c:1825`), i.e. one MVCC operation since its last vacuum; and it holds a parallel scan's workers before their first page fix (not after `scan_open_parallel_heap_scan`), since the workers start reading inside the open.
- Applies at: Instrumenting
- Case (2026-11-09, lazy-snapshot H2): 47699 deleted rows spread at 59 rows per page (compressed `CHAR(1200)`) left 0 pages deallocated though vacuum removed the rows; with string compression off and one 3000-byte row per page, deleting one row per sector deallocated all 187 pages. A 40 s delay after `scan_open_parallel_heap_scan` held nothing: the worker `Fix` events came right after `Collect`; the delay at the worker's first `get_next_vpid_with_fix` held them.
- Source: session 2026-11-09 (lazy-snapshot)

### P23 — find who clears another thread's structure with an owner field
- Rule: A crash in which one thread's list, page or value is destroyed while another thread still uses it is located with an instrumented build of the same sha, not from the core alone: give the structure a debug field naming the thread that uses it (set on entry, restored on exit), abort with `er_print_callstack` where a different thread clears it, and read the clearing thread's stack from that core; before writing the fix, read `git log origin/develop` for the function, since a fix may have merged while you diagnosed.
- Applies at: Instrumenting
- Case (2026-11-12, CBRD-28044): one UNION ALL with two correlated subqueries per arm crashed three ways (main-thread `mspace_free` at the end, a worker's tuple-layout assert, a temp file freed twice). The cores showed the worker's dptr `list_id` already emptied while it wrote a tuple, but not by whom; a walk of the XASL tree from the root found no shared node. An instrumented build (`XASL_NODE::dbg_exec_thread` set in `qexec_execute_mainblock`, an abort in `qexec_clear_xasl_head` for another thread) aborted on every 50-statement run at the main thread's `qexec_intprt_fnc → qexec_clear_all_lists`, which followed the job block's `next` into the sibling arm. The same fix had merged to develop that afternoon as CBRD-27959 (`bb3ccce3f`), found only at the pre-commit fetch.
- Source: session 2026-11-12 (CBRD-28044)

### P24 — fault injection into an inlined release function
- Rule: A release-build gdb fault injection cannot `return` from an inlined function, and a `commands` block ignores everything after `finish`: set a convenience flag at the inlined function's breakpoint and make its first out-of-line callee fail (`break pgbuf_fix_release if $flag == 1` with `return (PAGE_PTR) 0`), then trace the frees that follow with a conditional breakpoint on `db_private_free_release`.
- Applies at: Instrumenting
- Case (2026-11-12, CBRD-28044): forcing `file_tracker_unregister` to fail inside `file_destroy` on a release `csql -S` DROP TABLE: `return (int) -1` failed with "Can not force return from an inlined function", `finish` + `set var error_code` never ran, and a line breakpoint on the check after the call never hit; a flag at the inline breakpoint plus `return (PAGE_PTR) 0` from `pgbuf_fix_release` worked, and the `db_private_free_release` trace showed the exit freeing the transaction's `LOG_TDES` (`0x55555579fa38`, read later by `logtb_clear_tdes`).
- Source: session 2026-11-12 (CBRD-28044)

## Reporting a triage

### P16 — the triage report
- Rule: A defect-triage report says, per issue, whether it occurs on a develop **release** build with the engine-default conf (only the port set) in CS mode, a 0–10 severity (integrity breaks high, shapes nobody writes low; an optdebug-only assert scores 0) and the reason, with repro steps that read "start the server, run this SQL"; no release outcome is stated from source reading (a release PREPARE once failed with "Internal error- reporting semantic error" where the source read as "passes silently"), issue-body claims are re-probed before they are repeated, fix directions and internal tool names stay out (stack frames as evidence are fine), and it is delivered as a Korean `.md` via SendUserFile plus a short summary table.
- Applies at: Reporting a triage
- Case (2026-09-28, #326~#370 triage): the user: "실제로 발생 가능한지, 얼마나 심각한지 이런것만 따져서 보고하면돼. 어떻게 해결할지는 해결하는 사람 마음이라.." and "격리 실행 도구도 넘길 필요없이, 그냥 엔진 켜서 테스트 하는 기준으로 넘겨줘". #347 ("stored as NULL") and #359 ("hidden in develop") were wrong as written; #349 item 3 did not reproduce.
- Case (2026-10-06, #380 item 6 → CBRD-27573): "release passes silently" predicted from an `ER_FAILED` without a parser message; the release PREPARE actually failed — "don't file" became "file".
- Source: memory:defect-triage-report-style

## Cleanup

### P17 — delete what is analyzed
- Rule: A core whose cause is recorded (assert text + case, or a backtrace in `cores-analyzed.txt` under the effort's scratch) is deleted at once by literal path, as are the smoke DB dirs of each batch after their logs are read and every CTP run dir whose evidence has been copied out (keep only the latest passing baseline); other sessions' cores are listed for the user, never touched; a "how much disk" question is answered with a per-location `du` table (scratch, run dirs, cores, worktree).
- Applies at: Cleanup
- Case (2026-09-23 → 2026-10-17, four reminders): "코어 분석된건 지우면서 진행좀" (170 cores, 393 G from one crash-looping shard; 539 G of diagnosed cores in the dpin store); "코어 정리 잘해가면서 작업해 … CTP 결과도 분석끝났으면 좀 지우고!!"; "core 랑 CTP 결과 분석바로바로 해서 정리/제거"; "코어 지워가면서 작업중이지? 디스크 얼마나 사용중이야" (432 smoke DB dirs, 89 G; 65 G of cores from builds whose binaries were gone). After a rebuild of the install the old cores cannot be symbolized anyway. `rm -rf` takes only literal absolute paths written out in full.
- Source: memory:delete-analyzed-cores
