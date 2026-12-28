# PITFALLS — the cases behind the rules

`### P<n>` holds the cases that paid for the rule marked `(P<n>)`. The rule itself is only in `SKILL.md` or a file that `SKILL.md` names.

For a new case, add one `- Case (YYYY-MM-DD):` line under its rule. For a new rule, write the rule in `SKILL.md` and its entry here in the same commit. A `Case (reason)` line gives the why of a rule.

## Where to run the probe

### P1 — CS mode, not SA
- Case (2026-09-29, PR 7991 review): 12 of 12 traces NULL under `csql -S` on three installs; the fast-cs job (fast-sa plus a private netns, `ip link set lo up`, `cubrid server start`, `csql -C`) ran 9 jobs in 5–11 s.
- Case (2026-10-15, PR 7658): `prepare st … execute st` returned the previous execution's value in csql -C and in a CTP shell case, correct values in csql -S and in the CTP sql (JDBC) case — the freed per-execution block was reused, so the stale pointer read the right value unless the network packed it.
- Case (SSOT §1.6): a selftest passed in SA mode while the same query crashed a live server; the resource tracker's leak checks run per request in CS mode only.
- Case (2026-10-20): a tran_info probe copied a shell TC's `grep '$USER'` inside `unshare -U` and marked all 4196 loaddb rows as mismatches — the login user shows as `root` there.
- Case (2026-12-17, CBRD-29037): the ticket filed 12-16 concluded from an SA gdb run (16 = 16) that `pgbuf_io_read_cnt` and `Num_data_page_ioreads` count the same event; SA never waits in `pgbuf_lock_page` (SERVER_MODE only) for another thread's read of the page. A CS run on 11.5.0.3505-7722adc release, cold buffer, 2 and 4 sessions scanning one 3,297-page table: counter sum 4,276 and 9,220 against 3,297 ioreads (979 and 5,923 page waits) — the ticket's premise was false.
- Source: memory:sa-probe-gotchas, memory:stale-read-defects-need-cs-csql-path, CUBRID_SSOT.md §1.6

### P2 — archive builds on the host
- Case (reason): After a crash the master starts the server again; that orphan registers with the next master if the next version starts too early.
- Case (2026-10-07, #386): an 83-character `CUBRID_TMP` failed with `-359 Datagram bind error … Invalid argument`; 69 worked. `cubrid master stop` printed "utility-name is invalid". Core names used the thread's comm (`core.vacuum.<pid>`). Release logs `vacuum_er_log_error` lines with the stock conf; `er_log_vacuum=147` gives per-page timelines but GBs of log (`error_log_size` in bytes). An incompressible one-row-per-page payload: `varchar(10000)` of ~70 concatenated `sha2(…,512)` values (CHAR(9000) is rejected).
- Case (2026-10-13): the 2026-09-09 fix commit 3339858ec was gone from the archive (404) although it had been mirrored on 10-08; the window had moved from 09-07 to later. `tc-install.sh <sha>` falls back to a local optdebug build (~10 min).
- Case (2026-10-20, PR 8196 / develop c966fabc6 release tarballs): RPATH `/home/CUBRID/lib` does not exist on this host.
- Case (2026-11-27, CBRD-28426 review fix): the incremental builds had overwritten both installs of the pre-fix head `21596a7295`. The optdebug one was still in a kept CTP run (`~/ctp-run-out/workspace/sql-<run>/shard_0/CUBRID`, same libcubrid fingerprint as the gate record), and the release one on the artifact server as the PR head's CI build (`builds/pr/<head sha>/release/CUBRID.tar.gz`); both ran under the namespace runner, which binds the RPATH.
- Source: memory:host-repro-on-gha-archive-builds

### P3 — release-line installs
- Case (2026-10-18, CBRD-27668): the user asked for every release line, not only 11.5; installs were fetched from `https://ftp.cubrid.org/CUBRID_Engine/<line>/CUBRID-<stamp>-Linux.x86_64.tar.gz` (md5sum file beside). Rocky 8 lacks ncurses 5; nixpkgs `ncurses5` needs GLIBC_2.33+, so the Rocky 8.10 `ncurses-compat-libs` RPM is unpacked by the nix expression (user, 2026-10-27: "nix 이용해서 실행되게 만들어").
- Case (2026-10-19, #455): port 1708 was claimed by another session; shadow installs under `.git_ignored_dir/scratch/issue455/inst-<tag>` kept the shared installs' confs untouched; the runner stops the master by matching `CUBRID=` in `/proc/<pid>/environ` because `exe` resolves to the real install.
- Case (2026-10-25): zsh `$b:src/...` applies the `:s` modifier — write `${b}:src`.
- Source: memory:release-line-installs-for-version-checks

### P4 — A/B confs
- Case (2026-10-07, PR 8022 review, #389): a develop "latest" install and its `-pc0` hardlink variant shared one conf (same inode), so the base ran with `max_plan_cache_entries=0`; a PREPARE → ALTER → EXECUTE probe then looked like a PR-only plan-reuse defect; with the cache on, develop reused the folded plan like the PR.
- Source: memory:ab-install-conf-check-plan-cache

### P5 — probe datasets
- Case (2026-09-16, PR 7866 boundary check): `INSERT … SELECT level FROM db_root CONNECT BY LEVEL <= 300000` ran 30+ minutes at 100 % CPU with 8 GB+ RSS on the base build too — the hierarchical query's own cost, not the patch.
- Source: CUBRID_SSOT.md §3.19, memory:ctp-new-tc-needs-answer-and-as-is

### P18 — a copied database names the original
- Case (reason): The volume headers of a copy also name the original, but the engine reads `_vinf` first; a header path that differs gives only a -114 notification.
- Case (2026-10-30, workspace#515): the cubrid-fastmig develop baseline `pristine/clean` was reflink-copied to scratch and only `_keys` removed; the server opened the registered DB's `_x001`/`_x002` beside the copy's volume 0, the probe's DML went into them, and the closing `cubrid deletedb` removed the registered DB's volumes and logs. Restored with `rsync -a --delete pristine/clean/ clean/` and a sha256 diff of 0 against `evidence/clean/pristine.sha256`. The same thing happened once with `addvoldb -S` (workspace#494).
- Source: workspace#515 resolution

### P26 — one database directory per SA stream
- Case (reason): `createdb` and `deletedb` rewrite `databases.txt` under the other stream ("Database … is unknown, or the file "databases.txt" cannot be accessed"); a second `csql -S` on a held database ends with "Unable to mount disk volume … is in use".
- Case (2026-11-29, PR 8808 result smoke): a 16-corpus smoke ran two streams in one `CUBRID_DATABASES` directory, each recreating its own database per corpus; the release run showed 494,207 differing lines against the baseline, all from one corpus whose `csql -S` printed "Database "mx" is unknown, or the file "databases.txt" cannot be accessed" while the other stream's `deletedb` rewrote the file. That corpus alone, rerun, differed in 0 lines.
- Case (2026-11-29, PR 8808 callgrind): four `valgrind --tool=callgrind csql -S` runs were started at once on one database; one profile totalled 7,167 Ir for a query of 218M. A probe of two `csql -S` on one database showed the second ending with rc 1 and "Unable to mount disk volume … is in use". The four runs one after another gave the expected totals.
- Source: session 2026-11-29 (PR 8808 index kept for a key with more OIDs than one buffer)

### P25 — HA-only paths need a heartbeat server
- Case (2026-11-24, CBRD-28326): to show that the write order decides a multi-row UPDATE of a UNIQUE column under HA, `csql -S` with `ha_mode=on` in the conf ran both orders without error — `;get ha_mode` printed "off". A one-node heartbeat on the develop optdebug install (030b650ff) reached the check: the key-order index UPDATE gave 2 rows affected, the heap-order table scan -975, and `u = u - 1` the reverse. After `cubrid heartbeat stop` the wrapper's stop printed FAILED and the master stayed on port 1708 until a SIGTERM to its pid.
- Source: session 2026-11-24 (CBRD-28326 grill-with-tla)

### P30 — several HA nodes: containers, per-start logs, a lag device on release
- Case (2026-12-08, workspace #691): three nodes `hanode1..3` from the cubridci image ran develop e85f8a019b archive builds; `getent hosts` inside showed the peers only through the `--add-host` lines. The applier-slot table of hanode2 was rebuilt from its `css_notify_ha_log_applier_state: client N state S` lines; a sixth kill trial read as HIT because that restart began in minute 01:06 like the one before, appended to `hadb_20261208_0106.err`, and the replay carried the earlier broken table into it; reset at the `ha_Server_state idle state` line, it was a MISS. On release (r5) the applier applied a 500k-row commit 3.25 s before the failover promoted the node, so the run could not discriminate; r6/r7 stopped the applier with SIGSTOP before the commit and continued it 30 s after the master crash.
- Source: work session ws-691, 2026-12-08

### P31 — a reused baseline measured under another conf
- Case (2026-12-08, PR #8940 r3 review): the develop and head release installs logged their per-row sizes at 22:33 without `supplemental_log`; at 22:42 the head installs got `supplemental_log=1` for the flashback and trace probes. The fix variant's session conf copied the head's current conf, so every variant shape logged about 64 bytes a row more than the head (X1 448 against 384, the supplemental record), which read as the fix making things worse. With the baseline's conf the variant logged X1 384 and Y1 546, equal to develop.
- Source: PR 8940 r3 review

## Designing the probe

### P6 — discriminate, and probe the no-key cases
- Case (reason): A check that moved from scan open into the key compare fails only when a key is met.
- Case (2026-10-20, CBRD-27583 an2/24905): develop fails an unindexable key value in `qexec_resolve_key_constant` (`tp_valid_indextype`) before any scan opens; the fork's -181 came from `btree_compare_bound_key` only when the range scan met a key, so a SEQUENCE bind failed on a table with rows but returned 0 rows on an empty table. The TC had rows everywhere. The clue was an extra -181 line in the server log: `scan_key_compare` clears the failed conversion with `er_clear()` after `er_set` wrote the line.
- Case (2026-10-25, PR 8213 Q19): "develop cuts 35203 to '3'" was stated without a run; the user: "develop이 숫자를 저렇게 잘라서 비교한다고??" — false, as was its rationale.
- Case (2026-11-27, CBRD-28426 review probes): two probes read as "no effect" for reasons of their own. (1) "Does a nested SELECT of a stored function give the outer statement a new snapshot?": the first probe's only nested statement started before the other session's commit, so both answers gave the same count; with a nested statement on every row and an index scan (rows looked up one by one) the outer count dropped from 40 to 39. A 40-row heap scan could not show it either: the rows were one page, whose visible rows are collected at once. (2) A series of two-session probes whose writer inserted into the table the next probe's function condition read (`if x = 7` on a count) silently stopped sleeping after the first probe; writers of a probe series touch rows no trigger reads.
- Case (2026-11-27, PR 8782 review probes): the counts of a probe statement that ended in an error were reported as a measurement. `select count(*), sum (o.v) ...` overflowed INT part of the way (`Overflow occurred in addition context`), on each build at a different row, so "39,498 fetches for 19,480 keys against 120,000 for 20,000" compared two aborted runs; only the per-key ratio happened to hold. The driver now prints the statement's result line beside its trace counts, and sums are taken as BIGINT. The same drivers used a table below the parallel scan threshold of their conf, so the "parallel" twin ran serial: the `parallel workers` line is read before a count is called a worker's.
- Source: memory:error-probe-needs-no-key-reached-case, memory:verify-develop-claims-before-stating

### P7 — driver row
- Case (reason): `qexec_clear_all_lists` runs once for each root row.
- Case (2026-10-06, PR 8114 greptile review): the 2-table ANTI probe was 52/52 correct on develop; the same query behind a 1-row driver was 26/52 stale (CBRD-26872 anti-survive defect). The CBRD-27567 TC's `cz` table does the same.
- Source: memory:dptr-staleness-probe-needs-middle-scan

### P8 — grammar and client-side folding
- Case (#367 round 3): most bind statements tested nothing — `execute q using 'abc'` into `cast(? as int)` answered -494 on develop and dpin alike before the server's gate ran. Pair each statement with its result block before trusting a TC's coverage.
- Case (2026-10-13, PR 8136 Case 13): the CONNECT BY `count(*)` trap recurred after it had been recorded — the index count-only path in `qexec_intprt_fnc` does not exclude `connect_by_ptr`.
- Case (#364): proving a PX scan over JDBC — CasProbe's `run()` checks the connection with `select 1 from db_root` after every case, so the next `show trace` traces that; read the trace right after the query. CasProbe compiles once per out-dir (`classes-<jar hash>`): a new out-dir after editing it.
- Source: memory:sa-probe-gotchas

### P9 — develop's answer needs a reason to break
- Case (2026-10-07, PR 8022 first-value experiment): the user: "develop에서 되던데 안되려면 그만한 근거가 있어야한다? 하위호환성 깨지면 큰일날만한 질의여야해. 물론 세션변수같은건 아무데서도 안쓰니까 상관없는데, serial 같은건 되어야해."
- Source: memory:develop-worked-needs-reason-to-break

### P10 — widen the view on repetition
- Case (2026-10-19, CBRD-27583 S3-33): b144 and b145 patched consumers (output column, then aggregates) of one untouched producer decision (an ENFORCE cast over ENUM decided as element-less ENUM while type checking declared VARCHAR); per-consumer measurement showed develop decides every consumer as VARCHAR. The user: "교훈좀 써놔. 뭔가 몇번 헤매는 상황에서 더 넓은 시각으로 봐서 고치는. … 자꾸 포기하더라고 몇번 실패하면." "Two failures → stop" is a brake on stacking blind fixes, not a reason to drop the item.
- Case (2026-12-03, CBRD-28426 PR #8887 review): a SOME subquery whose outer reference a fold removed ran under the index leaf (debug assert). The first proposal set `XASL_ZERO_CORR_LEVEL` where the planner resets `correlation_level` to 0; that field is the distance to the closest outer block and the reset proves only "no name of this block", so a three-block probe returned (5, 2) where (5, 0) is right. The second proposal patched a consumer (the planner reading the level and the flag together). The user asked three times ("그렇게 따져도 되나??", "이런 경우가 뭐가있는데??", "누락된 부분에서 제대로 처리를 해주면 되는거 아니야..?") before the producer was found: `pt_attribute_to_regu ()`, the one place a subquery binds an outer value, whose loop comment already read "mark successive enclosing scopes correlated". Before a flag is set from another field, every writer of that field is read and one input where the field says less than the flag means is probed.
- Case (2026-12-03, CBRD-28426 PR #8887, the fix of the case above): the producer fix (04ed311a8d) took the number of symbol-stack frames climbed as the nesting distance and passed a 17-statement smoke; `/run all` failed 12 sql/medium cases with wrong values. `parser_walk_tree ()` walks a node's `next` before its post, so the frames of the queries earlier in a select list are still on the stack (gdb: `old=1 new=2` on the second of two correlated select list subqueries). After that fix a census build (one log line for every statement whose level the new site changes, written to `$CUBRID/log/`, which a CTP run keeps as `shard_N/out/cubrid-log/`) over whole sql and medium found a second cause no smoke held: rewrites write levels of 2 and more by their own count (a pushed predicate gives a union's arms the union's level, a regenerated CTE query keeps its hoisted level), and recounting them moved two cases' trace lines. The new site now re-decides level 1 only. A decision moved to a new site is censused over the whole suite before the gate; the census is a log line, not an abort, so a shard's core cap cannot cut the list.
- Source: memory:widen-view-on-repeated-failure

### P33 — a tool's message is traced on the build, not by grep
- Case (2026-12-13, workspace #714): #712 counted 19 `fprintf (stderr, …)` in unloaddb.c and filed them as lost to the server's stderr, with the `--as-dba` refusal (unloaddb.c:517) as the example. unloaddb.c redefines `stderr` to the tool's (UTIL_SERVER_TOOL_CONSOLE), and the fold item ul16 already showed the refusal in the tool's `.err`, equal to develop 7ccb5bc867. The object census (437 writes in the server library) found the real ones elsewhere: loaddb's `%format` error from load_common.cpp `cubload::split` and unloaddb's `hash filename: No such file or directory` from file_hash.c `fh_create` went to the server's start log (106 bytes) and the tool printed nothing, while develop printed both on the tool's stderr.
- Source: work session ws-714, 2026-12-13

## Instrumenting

### P11 — the server's own stack dump
- Case (2026-10-17): a smoke did `P=$(pgrep -u $USER -f "cub_server svdb")` then `gdb -batch -p $P … &` and `wait`; the pattern was in the calling zsh's own command line, so gdb attached to the tool's parent shell, which waited on the script while the script waited on gdb — the user had to interrupt ("gdb 스크립트에 hang문제가 있는거같아").
- Case (2026-12-05, CBRD-28653): `call_stack_dump_activation_list=-72` in the server conf named the deadlock victim's request (`slocator_fetch` → `lock_object`) but not the client call that swallowed it: a server error reaching the client goes through `er_set_area_error`, which dumps no stack. Running only the CS client under gdb (`gdb -batch -x cmds --args csql -u dba <db> -i b.sql`, `break tran_abort_only_client` with `bt 30` + `continue`, `run`, `bt 30`; the server untouched) named the swallowing caller in one run: `sm_get_class_with_statistics` clearing a `_db_histogram` fetch failure during an internal query's compile.
- Source: memory:server-stack-at-error-without-gdb

### P12 — the gdb boundary
- Case (2026-08-06, CBRD-27181 QA): a gdb attach session produced `core.cub_server`; live attach has been banned since, and code-path proof moved to `perf record -p` symbol bands, counters and A/B outputs.
- Case (2026-09-27, #368 C11): the namespace gdb job (`gdbjob.sh <job dir> <install> <sql> <gdb cmds> <out prefix>` under `unshare -Urmipf --mount-proc --kill-child`, job dir removed with `podman unshare rm -rf`) hit `domain_key_pairs_make` 0 times on constant collections and once on a row's multiset column — pick SQL that reaches the function. fast-sa jobs share pid 15, so same-second cores overwrite.
- Case (2026-10-06, nodatafilter repro): `break pgbuf_ordered_fix_debug` bound libcubrid.so's PLT stub, a condition on an argument failed ("No symbol caller_func") and hit counters doubled. In b179, a breakpoint with 3 locations showed 15 hits for 5 calls.
- Case (2026-11-05, CBRD-27967/27968 repro): a `gdb -p` non-stop attach held one live `cub_server` thread to widen a race. It worked for a serial second session (H1, 5/5), but while the `commands` block slept, threads the server spawned for a parallel query stayed stopped, so other sessions stalled; a misspelled breakpoint symbol left the commands running against a stopped process and gdb's exit left the server in state T (needed `kill -CONT`). The issues then cited a gdb-held run as a repro — the rule was broken; a timing window belongs in an env-gated delay on a probe build, stated as such.
- Case (2026-11-08, CBRD-27430 A6 H2/H3): `gdb -p` attached to the probe's own `cub_server` (breakpoints whose `commands` printed `bt` and continued) to find who S-locked an authorization instance and why a later fetch never reached the server; no core, but the rule was broken again. Its first conditions named OIDs read before the smoke fixture recreated the user (0|1025|38, now 0|1025|41) and reported no hits. The probe-build way: a TLATRACE line at the lock site, with the OIDs read in the same run (`cubrid lockdb`).
- Case (2026-11-30, CBRD-27430 map #653 develop merge): the rule was broken a third time on the fold, six `gdb -p` runs against the smoke's own optdebug `cub_server` (print-and-continue breakpoints on the resume login and on `tran_defer_abort_to_pl_caller`). What it cost: `printf` of an argument that is `<optimized out>` at one of a breakpoint's locations aborted the whole commands file, and an unhandled `SIGUSR2` ended the batch with every breakpoint unreported, so two runs showed "0 hits" that meant nothing; and one stack dump took its pid from `pgrep -n cub_server` and stopped another session's server (`pr8793_base`) for the length of a `thread apply all bt`. The login defect it found (`au_find_user ()` returning the current user for a name equal to the current schema) shows as two `set_user` calls with one MOP — a TLATRACE line at `set_user` in a probe build shows the same, and the hit count of the deferred abort belongs in a recorded trace of the A3 model, which the ticket left to the final gate.
- Source: memory:sa-gdb-breakpoint-in-namespace, memory:sa-probe-gotchas, CUBRID_SSOT.md §1.6

### P13 — cores by pid; container cores with a sysroot
- Case (2026-10-07, #388): two parallel lanes used `find /data/core -name "core.csql.*" -newer .mark`; the release lane caught the optdebug lane's csql cores, ran gdb with the wrong binary (all `??`) and deleted them; `core.cub_server.*` never matched the server crashes. `timeout`'s child pid is not `$!` — use a watchdog.
- Case (2026-12-05, CBRD-28653): the same slip again — a repro loop ran `timeout 120 csql … &` and logged `$!`, the timeout pid; the core was `core.csql.<that pid + 1>`. It was matched through the server log instead (the deadlock line names the victim `csql(<pid>)`), and the final repro ran `csql` unwrapped, whose pid bash prints with "Segmentation fault (core dumped)".
- Case (2026-12-07, CBRD-28653 comment 4780521): the csql core of gha-ci run 47500665472 was not in `feedback.log` beyond its CORE ANALYZER text; `ERROR_BACKUP/AUTO_11.5.0.3266-03bb2bc_20261205_180056.tar.gz` (957 MB) held core.24105, the install and the server log whose deadlock line named the victim csql(24105) 13 ms before the crash; gdb with the cbrd28345 rootfs as sysroot printed the planner's freed `_db_class` class info. The probe loop again logged `timeout`'s pid as `$!` (cores were `core.csql.<pid + 1>`); the server log's victim pid and the mapped library path in the core (`strings -n 20 <core> | grep libcubridcs`) matched them.
- Case (2026-09-28, #345): four container cores gave full backtraces with file:line once the image rootfs (717 MB) was the sysroot; a copy for digest 79a344fc… sat at `.git_ignored_dir/scratch/cbrd25717-repro/rootfs` as of 2026-10-06.
- Case (2026-12-20, ws-658): four optdebug cores of the `qexec_init_next_partition` assert printed `query_executor.c:17419` in gdb 8.2 (`info line *0x6aed42`: "Line 17419 … starts at address 0x6aed00"), a trace-stats line with no assert; `addr2line -i` on the same offset and the server's text dumps gave `:17824 (discriminator 5)`, the `ASSERT_NO_ERROR_OR_INTERRUPTED` at the function's end.
- Source: memory:match-host-cores-by-pid, memory:container-core-gdb-sysroot, CUBRID_SSOT.md §7.3

### P14 — cross-thread heap frees
- Case (reason): `cub_server` private heaps are dlmalloc mspaces with `FOOTERS=0`: a free by another thread aborts only when the address check catches it, else it silently corrupts both heaps.
- Case (2026-09-21, #307): the pre-execution gate evaluated a value-invariant expression on the connection thread; the PX worker that ran and cleared the same-tree aptr freed it. The bisect had pointed at four different commits. develop guards `TYPE_SP`/`TYPE_DBVAL` the consumer way in `qexec_clear_regu_var` (`for_parallel_aptr`); the fix rule: whoever settles a slot before execution leaves no allocation in it.
- Source: memory:cross-mspace-free-nonmonotonic-bisect, CUBRID_SSOT.md §4.2

### P15 — checkdb is not a test
- Case (2026-10-19, CBRD-27583 S3-37): `FAST_CS_CHECKDB=1` had been set on every smoke job when only the overflow-key B-tree smoke needed it; the user: "checkdb는 개 느려서 테스트로 쓰면 안되긴할텐데." 2026-10-22 (CBRD-27727), after "좀 크게해서 정합성좀 맞는지 체크해봐": "checkdb 는 ㅈㄴ 느리니까 쓰지말라고" — name the method in the first status line ("결과 비교, checkdb 아님").
- Source: memory:checkdb-not-a-default-smoke, memory:checkdb-not-a-test-method

### P19 — heap corruption: make it deterministic
- Case (2026-11-05, CBRD-27596 TC hang in develop Jenkins #449 → CBRD-27947): QA saw release `cbrd_27596.sql` hang once in three runs with a SIGSEGV in `_int_malloc` under `DMRBMemoryPool::restore` and the crash handler deadlocked in `fopen`→`malloc`. Plain `_26_2h` CTP loops passed 7 of 7 and 60 isolated TC runs passed; with the malloc environment the first run crashed at the real culprit (`json_table::scanner::clear` → `delete_mutable`, a second clear pass added by CBRD-27215 b8199438e), 3 of 3, and a SA/CS minimal repro bisected to b8199438e in one step. The suspected commit in the #448..#449 range (CBRD-27802) was innocent. The first core was truncated (515 MB of 2 GB) and unreadable; the run's coredump callstack file had the full stack.
- Case (2026-11-10, CBRD-27974): `qexec_gby_merge_partials` read a slot of the merge table's array that `qexec_gby_mtable_add` had just freed by growing it. The debug server crashed there 11 times in 15 hours of SQLancer; on a debug SA with `use_system_malloc=yes` + `MALLOC_PERTURB_=165` it crashed every time from 2,001 distinct keys (`s->key = 0xa5a5a5a5a5a5a5a5`), with the default conf it returned the right answer, and release + `use_system_malloc=yes` under valgrind reported nothing because release ignores the parameter. AGENTS.md now runs this check on every change's smoke.
- Case (2026-12-25, PR 9532 / CBRD-29389, review comment 5048314565): the memory check of the PR was silent, and a reviewer found that `~class_truncate_context` sets one bit of a freed `SM_CLASS`. glibc looks only at the ends of a block. csql under valgrind showed it in each interrupted TRUNCATE, and three more places in `update_class`, `update_subclasses` and `drop_foreign_key_ref`. With the malloc environment those three stopped csql with SIGSEGV in 7 of 31 runs, but the smoke had no foreign key.
- Source: session 2026-11-05 (CBRD-27947), session 2026-11-10 (CBRD-27974), session 2026-12-25 (CBRD-29389)

### P20 — vacuum during a long query needs its log block filled first
- Case (2026-11-06, CBRD-27968 pass-after): the dispatcher waited 300-900 s at its first `fix_prev_leaf` while the scenario waited for vacuum to empty and merge the last leaf handed out. Seven runs saw the merge only after Q ended (or after the split it had to precede); the lag log showed vacuum fixed at one page while Q ran (1312 -> 8326 pages behind) although it had caught up (10 pages) before the deletes. Moving the 200000-row pump between the deletes and Q, with the RR session still holding vacuum, gave the merge two rounds after H's commit, inside the delay, on the first try (runs fix9 and base1).
- Case (2026-11-09, lazy-snapshot H2): the deletes of a REPEATABLE READ probe were vacuumed only after the scan ended, until the deleting transaction itself wrote a 20000-row insert after its deletes; then 187 pages were deallocated and one reused as a file table page inside the scan's delay.
- Case (2026-11-27, CBRD-28426, a vacuum merge next to a scan holding the leaf after it): the scan had to start after the deletes, so the block was filled while it ran with log that carries no MVCC id: 8000 values of a NOCACHE serial (`select sq.next_value from t0 where rownum <= 8000`; `select count(*)` over that subquery wrote nothing, the serial was not evaluated). Vacuum took the block within 10 s. The leaf boundaries came from a bulk loaded index (`index_unfill_factor=0.5`, 122 INT keys in each 4K leaf) built 4 s after the insert: built at once, the keys kept their insert MVCC id in one run and not in the other (90 against 122 keys in a leaf). DROP SERIAL could not stand in for vacuum: its key removal runs in the commit's postpone, where a latch wait never times out, and a merge there asserts on a debug build (develop `509ca2c` too).
- Source: session 2026-11-06 (CBRD-27968)

### P21 — a crashed server revives and crashes again
- Case (2026-11-09, map #618 A8 trace runs): an injected AREA failure crashed the tracer's server (core 32428); cub_master revived it within seconds with the tracer environment, which crashed at the same step (core 32759, a different symptom: an assert instead of SIGSEGV), and the wrapper's `stop` returned `RESULT: FAILED` with the install's master still listening. Four runs left a master each until it was stopped by pid.
- Case (2026-12-08, PR #8940 r2 smoke): a kill -9 and flashback probe written for round 1 ran on new installs whose confs came from `just port-claim`, which carries neither `auto_restart_server=no` nor `supplemental_log=1`. On three installs flashback printed 0 statements, the master revived the killed server before the probe restarted it ("Failed to connect"), and the wrapper left `cub_server` and two masters running; with both keys added to the session confs the same probe gave flashback 10 and equal rows.

### P22 — vacuum frees a heap page only after its single pending vacuum
- Case (2026-11-09, lazy-snapshot H2): 47699 deleted rows spread at 59 rows per page (compressed `CHAR(1200)`) left 0 pages deallocated though vacuum removed the rows; with string compression off and one 3000-byte row per page, deleting one row per sector deallocated all 187 pages. A 40 s delay after `scan_open_parallel_heap_scan` held nothing: the worker `Fix` events came right after `Collect`; the delay at the worker's first `get_next_vpid_with_fix` held them.
- Source: session 2026-11-09 (lazy-snapshot)

### P23 — find who clears another thread's structure with an owner field
- Case (2026-11-12, CBRD-28044): one UNION ALL with two correlated subqueries per arm crashed three ways (main-thread `mspace_free` at the end, a worker's tuple-layout assert, a temp file freed twice). The cores showed the worker's dptr `list_id` already emptied while it wrote a tuple, but not by whom; a walk of the XASL tree from the root found no shared node. An instrumented build (`XASL_NODE::dbg_exec_thread` set in `qexec_execute_mainblock`, an abort in `qexec_clear_xasl_head` for another thread) aborted on every 50-statement run at the main thread's `qexec_intprt_fnc → qexec_clear_all_lists`, which followed the job block's `next` into the sibling arm. The same fix had merged to develop that afternoon as CBRD-27959 (`bb3ccce3f`), found only at the pre-commit fetch.
- Source: session 2026-11-12 (CBRD-28044)

### P24 — fault injection into an inlined release function
- Case (2026-11-12, CBRD-28044): forcing `file_tracker_unregister` to fail inside `file_destroy` on a release `csql -S` DROP TABLE: `return (int) -1` failed with "Can not force return from an inlined function", `finish` + `set var error_code` never ran, and a line breakpoint on the check after the call never hit; a flag at the inline breakpoint plus `return (PAGE_PTR) 0` from `pgbuf_fix_release` worked, and the `db_private_free_release` trace showed the exit freeing the transaction's `LOG_TDES` (`0x55555579fa38`, read later by `logtb_clear_tdes`).
- Source: session 2026-11-12 (CBRD-28044)

## Reporting a triage

### P16 — the triage report
- Case (2026-09-28, #326~#370 triage): the user: "실제로 발생 가능한지, 얼마나 심각한지 이런것만 따져서 보고하면돼. 어떻게 해결할지는 해결하는 사람 마음이라.." and "격리 실행 도구도 넘길 필요없이, 그냥 엔진 켜서 테스트 하는 기준으로 넘겨줘". #347 ("stored as NULL") and #359 ("hidden in develop") were wrong as written; #349 item 3 did not reproduce.
- Case (2026-10-06, #380 item 6 → CBRD-27573): "release passes silently" predicted from an `ER_FAILED` without a parser message; the release PREPARE actually failed — "don't file" became "file".
- Case (2026-12-08, workspace #691): every HA run's cubrid.conf also carried `force_remove_log_archives=no` and `log_max_archives=10`, while the JIRA draft's Repro said "나머지는 기본값입니다"; checking the report against this rule found it, and a release rerun with the template conf plus `ha_mode=on` only (r9) reproduced (active 8.0 s after the master crash, 0 of 500000 rows, 11093 pages unapplied) and replaced the evidence row; the HA settings a probe cannot run without are named in the report, everything else stays the template's.
- Source: memory:defect-triage-report-style

## Cleanup

### P17 — delete what is analyzed
- Case (2026-09-23 → 2026-10-17, four reminders): "코어 분석된건 지우면서 진행좀" (170 cores, 393 G from one crash-looping shard; 539 G of diagnosed cores in the dpin store); "코어 정리 잘해가면서 작업해 … CTP 결과도 분석끝났으면 좀 지우고!!"; "core 랑 CTP 결과 분석바로바로 해서 정리/제거"; "코어 지워가면서 작업중이지? 디스크 얼마나 사용중이야" (432 smoke DB dirs, 89 G; 65 G of cores from builds whose binaries were gone). After a rebuild of the install the old cores cannot be symbolized anyway. `rm -rf` takes only literal absolute paths written out in full.
- Source: memory:delete-analyzed-cores

### P32 — an overlay work directory refuses rm -rf
- Case (2026-12-09, CBRD-28689): cleaning up before `완료`, the session's `rm -rf` of its namespace probe directories failed with Permission denied on the overlay work dirs the probes left. `chmod -R u+rwx` on the same literal path, then `rm -rf`, removed them.
- Source: work session cbrd-28689, 2026-12-09

### P27 — a memory check covers statements that compile more than once
- Case (reason): The next compilation reads a pointer that the previous one left in `PARSER_CONTEXT`; whole-suite CTP passes while the freed block still holds its old content.
- Case (2026-12-03, CBRD-28426 PR #8887): a check added to `parser_generate_xasl_pre ()` read `parser->symbols` at the root of a generation, where it can still name the scope `pt_to_func_pred ()` allocated in a packing buffer already freed. The memory check of that commit ran four sets of subquery SELECTs and passed, the local sql gate passed 17,989 of 17,990, and gha-ci shell then lost five cases to a csql SIGSEGV (cbrd_25035, cbrd_24409, cbrd_24933, cbrd_28071, cbrd_25230; 1 of 50 full shell runs each). Under the malloc environment a single partitioned CTAS crashed every time, and a 1,069-file sample of the sql suite (partition, ODKU, CTAS and two issue directories) showed 1 SIGSEGV before the fix and 0 after.
- Source: cubrid-pr-merge run of PR #8887, session 2026-12-03

### P28 — crash recovery of a CS-only path
- Case (reason): A release `createdb` refuses a conf with the debug-log parameters: "Unrecognized keyword".
- Case (2026-12-07, workspace #688): the serial drop path (mark deleted + `RVBT_DELETE_OBJECT_POSTPONE`) runs only on a server, so SA gdb could not reach it and the whole commit postpone lasted a few milliseconds, too short to hit with kill -9. An optdebug build of d921abce9d with the one assert relaxed and five named points (merge commit before and after, the merge's sysop postpone, the n-th postponed delete) crashed at each point; six restarts showed 0 recovery errors and 1 re-executed delete each. The first try wrote `log_btree_ops=yes` (the C define name; the parameter is `log_btree_operations`), and a release install refused the conf at `createdb` (job rc 93).
- Source: ws-688 session 2026-12-07

### P29 — lost overlap is read per thread, not from totals
- Case (2026-12-08, CBRD-28345 QA comment 4780588): QA measured JOB 10c +8.38% and 19d +6.63% wall time after the streaming hash join and read the trace as two build inputs that used to run at once. On release archives 11.5.0.3208-fd397a5 and 11.5.0.3235-9fddbdc (QA JOB conf, n=6 over two server starts) the server's instructions:u fell (10c 35.72G -> 29.11G, 19d 77.29G -> 75.90G mean), so the totals alone said nothing about the slowdown. After the warm-up runs the server had 137 threads, one of them `parallel-query`; the next record of 10c held samples from 12 `parallel-query` tids. Bucketed per tid, 19d showed 7-9 busy threads in the first 0.6 s before (cast_info workers beside the movie_info scan) and one thread for 2.0 s after (HASH BUILD #1), which answered the reply 4780589.
- Source: work session cbrd-28345, 2026-12-08

### P43 — a stopped tool under sudo stops its sudo
- Case (2026-12-08, workspace #693): `tools/fold-v2/harness/r693/smoke_r693.sh` runs every tool inside a network namespace (`sudo ip netns exec ws693 sudo -u cubrid ns.sh …`). Case x1 stopped a remote `unloaddb` with `kill -STOP`, ran `killtran` on its transaction and continued the tool: the develop baseline run then stood still for minutes with `[cub_admin] <defunct>` under two `sudo` processes in state `T`. `sudo kill -CONT` on both let the run go on; the script got `contall` (walk `pgrep -P` from the background subshell and continue each) and `toolpid` for the signals.
- Case (2026-12-08, workspace #693, the same day): the trace recorder ran beside the U2 gate chain and took the tool's pid with `pgrep -n -u cubrid -x cub_admin`. Its `kill -9` hit the gate's own `loaddb` (U2 case ld36 ended with rc 254 and no output: 14 lines outside the gate's expected diff), while the recorder's run went on as if nothing had been killed (61 events, the same as the run without a kill). `toolpid` now reads `ip netns pids`.
- Source: work session ws-693, 2026-12-08

### P44 — a hung probe server is read by SIGQUIT
- Case (reason): cub_server has no SIGQUIT handler. `er_print_crash_callstack` calls `malloc`, so on a corrupted heap the crash handler aborts again and leaves a 0-byte `log/coredump/cub_server_*.coredump`.
- Case (2026-12-20, ws-701 / CBRD-27865): on develop a09d6ee106 optdebug, four csql sessions made the first calls of a new PL/CSQL function at once, ten runs. In run d03 one call never returned: its request thread ran at 99% CPU for 5 minutes, the wrapper's `stop` ended in TIMEOUT after 120 s and kept the master, and the batch's next run failed to start on the held port. `perf record --call-graph dwarf` printed no chain; `-g` (frame pointers) showed `_M_insert_unique_node → _M_rehash`. `/proc/<pid>/status` showed SIGQUIT neither caught nor ignored, and `kill -QUIT` gave a 3.6 GB core in which that thread sat in `sp_code_attr_init` (sp_code.cpp:51) with `attr_idx_map` holding 23 elements for its 9 keys. In runs d01 and e1 the crash handler itself aborted in `malloc_printerr` (inside `er_addr2line`) and the `log/coredump` text stayed 0 bytes; only the OS core had the stack.
- Source: work session ws-701, 2026-12-20

### P34 — values that compare equal, NULL and precision
- Case (reason): Covering returns the stored sign for each row of one key; `type->cmpval` asserts on the NULL that `tp_value_compare` ordered lowest; a column domain from a MIDXKEY key type takes the next column's domain along through `next`.
- Case (2026-11-06, PR 6466 r3 review): covering a plain DOUBLE column on develop 4e389935d returned `-0` for both rows (1, -0.0) and (1, 0.0); `cast(d as varchar)` gave `'-0'` twice. Trailing-space strings stayed two keys under utf8_bin.
- Case (2026-10-17, CBRD-27583 4.3 commit 3): swapping `tp_value_compare` for `type->cmpval` in `qdata_evaluate_aggregate_hierarchy` cored twice in CTP sql (`_11_trigger_dtltz`, `insert_subquery_default`) on an empty partition's NULL accumulator; a "converts nothing" test by converter pointer missed CHAR→CHAR and NUMERIC→NUMERIC precision converters.
- Case (2026-10-17, CBRD-27583 4.4 build 78): one line `regu->domain = column` (a MIDXKEY column domain) gave 7 server cores and 7 hung CTP shards (db_get_double asserts in INSERT, compare cross-check asserts, a cyclic domain chain hanging `tp_domain_match_internal`); fixed with `domain_copy_one (column)`. The smoke had converted only last columns and single-column indexes.
- Source: memory:btree-signed-zero-shares-key, memory:cmpval-replacing-tp-value-compare-nulls, memory:midxkey-setdomain-element-is-a-chain (terms in GLOSSARY: 같게 비교되는 다른 값, NULL 최하위 전순서, MIDXKEY 열 도메인 사슬)

### P35 — binds are smoked through PREPARE/EXECUTE
- Case (reason): A bind compared with an INT or BIGINT column gets no expected domain on develop; a CAST around a copy of a MAYBE host variable types the user's position for every use of it.
- Case (2026-10-22, PR 8213 / CBRD-27583 6a39d1525): wrapping the bind `qo_reduce_equality_terms` copies in CAST preset the user position's domain; gha-ci shell 39744444298 failed itrack_1003147 (lost rows), bug_bts_15228/15229 ("Cannot coerce host var") and bug_bts_1305 (plan printed twice), while the local gate (CQT binds + medium) passed.
- Case (2026-09-28, #372 D-372-05): "move compile-typed bind sites to the load" was announced for `id IN (?×30)` before a probe; the gdb plan probe showed those binds carry no compiled domain, and the plan was retracted.
- Source: memory:cast-over-maybe-hostvar-presets-position, memory:numeric-compare-binds-are-gate-slots (terms in GLOSSARY: 바인드 위치 도메인, 기대 도메인 없는 바인드)

### P36 — whole-statement false folding hides from count(*)
- Case (reason): `pt_false_where` leaves an aggregate without GROUP BY unfolded.
- Case (2026-12-09, CBRD-28774): `select count(*)` probes never showed the empty-view NOT EXISTS defect, which folds the whole statement; plain column selects did.
- Source: memory:pt-false-where-hidden-by-count (term in GLOSSARY: 문장 전체 거짓 접기)

### P37 — QUERY_CACHE subqueries end in batches
- Case (reason): csql ends the first five subquery queries just before the sixth executes and the rest with the main query; JDBC and PL/CSQL end them only at commit or close.
- Case (2026-12-08, PR 8985 / CBRD-28638 review, develop cc83b86d2a): single-subquery repros never reached the registered lookup; the issue's "5 of 6" came from csql ending the first five subquery queries before the sixth executed.
- Source: memory:query-cache-subquery-end-batching (term in GLOSSARY: 부질의 캐시 종료 묶음)

### P38 — a concurrency-only defect is a reused clone first
- Case (2026-09-23, CBRD-27484, PR #8009): a worker left `indexptr->btid` as a partition BTID and a stale `s_id.partition_stats` on its clone; another session's leader got the clone and `heap_get_indexinfo_of_btid` failed with no `er_set` → -495 / assert partition.c:903. It vanished with `call_stack_dump_on_error=yes`.
- Case (2026-09-24, #340, D-340-09): BUILDVALUE and hash GROUP BY worker init did not empty `accumulator_domain`, so a reused clone summed a string-bind execution in the previous integer execution's domain; 6 concurrent clients reproduced it about 1 round in 6.
- Source: memory:xasl-clone-pool-shared-by-px-workers (term in GLOSSARY: XASL clone 풀)

### P39 — lock waits are measured off CPU with futex tracepoints
- Case (reason): A backgrounded sudo ignores SIGINT; this kernel has no BTF.
- Case (2026-10-13, PR 8145 merge-lock wait): cycles:u sampling showed nothing; the futex enter/exit pairing named the lock sites; one hung run of a backgrounded sudo perf recorded 1.3 GB before SIGTERM.
- Source: memory:off-cpu-wait-via-sudo-perf

### P40 — plandump Fix lags Unfix by Inserts
- Case (reason): `xcache_insert ()` starts a new entry fixed without counting the fix.
- Case (2026-12-08, PR 8968 / CBRD-28602 r1): "develop Fix +7 / Unfix +8" was the one insert of that run, not a missing fix.
- Source: memory:pr8968-cbrd28602-review-state

### P41 — OOS needs incompressible values
- Case (2026-11-20, CBRD-28188 build fix PR #8662): a `repeat ('x', N)` smoke never produced an OOS record.
- Source: memory:cbrd26928-page-visibility-poc-state (term in GLOSSARY: OOS 레코드 플래그)

### P42 — a leak is measured with memmon
- Case (reason): RSS misses untouched malloc pages.
- Case (2026-09-29, PR 8009 review): a reviewer claimed worker scans leaked; release 616c704bd, 4 workers × 3 partitions, 100 runs showed 0 growth at scan_manager.c:1336 and page_buffer.c:857 in `cubrid memmon`, and gdb counted 60 opens and 60 closes.
- Source: memory:xasl-clone-pool-shared-by-px-workers

### P45 — enable_memory_monitoring=yes writes finalize_dump.txt in cub_server's cwd
- Case (2026-12-20, workspace #750 / PR #7837): `run-mmon-smoke.sh` started `cubrid-server-ctl.sh start` from `/home/cubrid/dev/workspace`, leaving `finalize_dump.txt` at the repository root on `cubrid server stop` and failing `just hygiene-check`.
- Source: workspace#750

### P46 — the same build ran 25% more cycles with its code on the other NUMA node
- Case (2026-12-22, PR 9330 / CBRD-28848): OLTP-A showed +12-16% user cycles against 7decf9e with equal instructions, cache misses and data stalls; `icache_16b.ifdata_stall` held most of it. With the code pages locked (36 pairs, servers on node 0), 7decf9e with its own code on node 1 ran +24.7% [19.0, 28.7] cycles over itself on node 0, and the PR build on node 0 +1.5% [-1.0, 3.2]. Two attempts before it proved nothing: bare `cp` copies mapped the original install's library (`DT_RPATH`), and unlocked pages moved between the nodes within 90 s (page cache reclaim, `kernel.numa_balancing=1`).
- Case (2026-12-22, same day): two copies of one build, pinned to a node but sharing its CPUs with builds and other servers at load 167-554, differed by 36.7% in wall time, 2.54% in cycles and 0.21% in instructions; and this container's CPUs 32-63 are the sibling threads of 0-31, which other containers use. The user: "측정 환경 만들때 numa랑 cpuset 신경써서 만들어. 이건 수칙화해서 자기개선해." Each session had pinned by hand (`taskset` 40-47, a cgroup on 48-63) and one had measured the wrong library, so the setup became a script.
- Case (2026-12-22, dev environment image tests): `bench-env rest` printed nothing for about two minutes, for every session. A test ran root podman (`sudo podman run`) without `--cgroup-parent`; that made `/sys/fs/cgroup/cpuset/libpod_parent` with all of 32-63, left it behind empty, and `rest` took it for an environment holding every CPU. `rest` now skips a group that spans every CPU and names it on stderr. Root podman here still gets `--cgroup-parent=/<own group>`, made first with only the CPUs it uses, so that `rest` leaves those out, and the group is removed (`rmdir`) at the end.
- Source: workspace scratch heaplayers-rtmem out/abc

### P47 — gdb grew to 90 GB on a breakpoint in memoize.cpp, and timeout did not stop it
- Case (2026-12-22, PR 9330 / CBRD-28848): two `timeout 100 gdb -batch` runs that should make one allocation of memoize fail held 90 GB after 22 minutes and 48 GB after 10; the user got a memory warning and the orchestrator killed them. They had never reached the injection: the log ended at `Breakpoint 1 (memoize::storage::add_entry) pending`. With 4 GB and 25 s each, `break` on `memoize::storage::put` or `memoize_get` never came back in the builds of develop, of the PR head and of the change, while `sq_put` and `cubstorage::bestspace::find_from_shards` took 5-6 s: it is the debug information of that file, not the engine. The preload shim made 17 failures in under two minutes; each ended in "Out of virtual memory" or went on without the cache, and the next run was right. A first shim that set no error tripped `assert (er_errid () != 0)` three times, which was the shim's fault.
- Case (2026-12-22, same day, user): "gdb 쓸때 그런 위험이 있다는거 수칙으로 등록해서 자기개선해". The limits a script had to remember became `scripts/gdb-safe` behind the plain name `gdb` (a gdb that ignored SIGTERM ended 5 s after its limit, one that took 6 GB under a 4 GB cap got a MemoryError, and the debugged program runs without the cap), and the tick terminal tells the orchestrator of any process above 40 GB.
- Source: scratch rtmem-gate/src/failalloc.cpp, inject2.sh, gdbwhy2.sh

### P48 — 214 injected failures passed and a reviewer found NULLs in results
- Case (2026-12-23, PR 9330 / CBRD-28848, review 6467552151): the preload shim of P47 had failed 214 allocations of 16 statements with no wrong result. The reviewer ran FIRST_VALUE, LAG and GROUP BY with MAX over 3 MB strings at a 64M limit and got NULLs without an error. The memory of a thread is refused only above 1 MB, and the longest value of the 16 statements had 1,500 characters: 15 of them had 0 calls of that kind, which the script skipped without a word, and the 16th only had buffers whose failure is checked. The shim also ran in `csql -S`, where nothing is ever refused, so the refused block that brings the use below the limit and takes the abort back never happened. With the real refusal at 41 statements the same day: wrong results, a server death in JSON_ARRAYAGG, four leaks and three debug asserts.
- Source: scratch rtmem-gate/src/refinject.sh, trapabort.cpp

### P49 — an injection over 750 places reported no false success, and its reference run had failed
- Case (2026-12-25, PR 9330 / CBRD-28848, review 6507483516): `loaddb -S` of the corrected build ran once for each refused allocation. The summary said 0 false successes, but the run without a refusal already ended with 3: `rsync` without `--checksum` had skipped a volume with the same size and second, so the snapshot had no table for the last classes of the file. Only the number of places (129 instead of 1,105) showed it. The runner now stops there, and the repeated run had 5,945 refusals.
- Case (same day): the first runner copied the volumes and took about 7 s a run at 90 processes: the disk wrote 650 MB/s. With the upper layer on a tmpfs, 200 runs took 7 s.
- Source: scratch rtmem-gate/h6/li.sh

### P50 — a cancel "in 5 ms" while the server ran on
- Case (2026-12-27, CBRD-28985): `timeout -s INT 2 csql` ended 5 ms after the signal with no error text, and the table of stop times took it as the time of the server. On develop 60f8fbe6a6 one of these statements (a parallel scan with a correlated subquery) used the CPU for more than 90 s after the cancel. In the same script `killtran -i` got `1(ACTIVE)` as the index, printed its usage and ended nothing.
- Source: scripts hang.sh and stop.sh of patches/CBRD-28985-scripts

### P51 — a cancel was lost at a place that the list of the clears did not have
- Case (2026-12-27, PR 9574 / CBRD-29448): the list of the places that clear `tdes->interrupt` came from a search for `logtb_set_tran_index_interrupt`. Its wrapper `xlogtb_set_interrupt (thread_p, false)` in `qexec_execute_query ()` was not in it. The TLA+ model had the same gap and passed. After the correction of the two listed places, 3 of 5 cancels on release still did not end. A `watch -l` on the flag showed the third place in its first run.
- Source: scripts watch.sh and cancel.sh of patches/px-cancel-scripts

### P52 — a timing script waited 40 minutes for its own `cubrid statdump`
- Case (2026-12-28, review of PR 9517): the script started `cubrid statdump -i 1 &`, and ended it with `kill -INT` and `wait`. The first row came after 2 s, then nothing. The job held a test lane and a bench-env until the orchestrator asked. The servers and csql were idle; the statdump slept in its interval with SIGINT ignored.
- Source: the process tree (`do_wait` over `hrtimer_nanosleep`)
