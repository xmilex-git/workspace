# PITFALLS — the cases behind the rules

`### P<n>` holds the cases that paid for the rule marked `(P<n>)`. The rule itself is only in `SKILL.md` or a file that `SKILL.md` names.

For a new case, add one `- Case (YYYY-MM-DD):` line under its rule. For a new rule, write the rule in `SKILL.md` and its entry here in the same commit. A `Case (reason)` line gives the why of a rule.

## Format

### P1 — GoogleTest in the shape of OOS
- Case (2026-12-10, #698): the user fixed the form after the OOS benchmark (46 cpp files, 576 `TEST`s, 91 `add_test`
  of which one runs a shell script): "oos의 테스트 방식이나 형식 ... 착실히 벤치마크해서 유닛테스트 형식화해서"; the fold
  harness (68 shell scripts, 1.5–2 h a chain) moves to GoogleTest items, only JDBC-driver behaviour stays Java.

### P2 — no assert in a test, and OOS runs on optdebug
- Case (2026-12-10, benchmark): `ServerEnv::StartServer` checks `db_restart` with `assert (err == NO_ERROR)`
  (`test_oos_common.hpp:76`); on a release unit build a failed boot runs every test against no database. OOS
  documents "configure an assert-enabled mode"; `unit_tests/AGENTS.md` asks own-`main` modules for a non-zero exit.

### P3 — a bridge calls the code, never a copy
- Case (2026-12-10, CBRD-27430-slot pilot): the daemon's steal of a waiting thread was a lambda inside
  `steal_from_entries_if_excess`; it became `steal_slot_if_wait_expired`, called by the daemon and by
  `bridge_steal`, so the `no_steal` and `steal_running` mutant patches change the one function both run.

## Layers and fixtures

### P4 — a test that writes its installation runs on its own
- Case (2026-12-10, benchmark): `scripts/setup_unittestdb.sh` removes old fixture sections from
  `$CUBRID/conf/cubrid.conf`, appends its own and restores a backup on exit, and `createdb` registers databases in
  `$CUBRID_DATABASES/databases.txt`; run against `~/CUBRID` it edits the conf other sessions' servers read. ws-697
  gave each fold binary a root of its own (`fold_test_env.hpp`, fork 72fc1e453f) and the items run on 4 port slots
  side by side (30 items, 86.63 s).

## Items

### P5 — items small enough to be selected
- Case (reason): An item that runs every case of a large file is picked by every change to that file and defeats the selective run.
- Case (2026-12-10, #698 round 1): the user's answer to Q2 — the selective run picks ctest items, so a new module
  splits its items by feature; OOS already splits `test_oos_real_vacuum_server` into 9 items and
  `test_oos_workspace` into 6 by `--gtest_filter`, each under the 60 s TIMEOUT.

### P6 — ctest with --no-tests=error
- Case (reason): A regex that matches nothing prints "No tests were found!!!" and exits 0.
- Case (2026-12-10, benchmark): `unit_tests/AGENTS.md` records it; the first configure of the pilot module ran
  before its path files existed (`file(GLOB)` at configure), and `ctest -N` listed 0 items until the tree was
  configured again.

## Build and run

### P7 — develop's own failures first
- Case (2026-12-10, develop c5d82b8d42, `UNIT_TESTS=ON` optdebug, 116 items, 281 s at -j8): `test_packing`
  aborts with `free(): invalid pointer`, `test_oos_reference_errors` fails
  `InlineReferencesUseZeroHeapAllocations` (17 allocations, expected 0), `test_radix_sort` aborts on
  `db_make_numeric`'s digits assertion. gha-ci does not run unit tests, so nothing keeps develop green.
- Case (2026-12-19, develop a26e778570, OOS-only optdebug unit tree): `test_oos_vacuum_server` fails
  `HeapRecdesGetOosRefsRejectsShortFieldBeforeAnotherAttribute` (`:361`, -1 for the expected
  `ER_HEAP_OOS_BAD_INLINE_HEADER` -1396, then SIGTRAP): c1d6e687bf (CBRD-26929) moved the slot walk onto
  `heap_oos_parse_inline_stub`, which returns `ER_FAILED`. The #662 lane first called it develop's own from a run on
  the fold head, which proves nothing about develop.

### P8 — a base file is compiled for every library
- Case (2026-12-10, pilot): the step hooks in `fault_injection.c` built for `libcubrid` (the test's library) and
  `libcubridsa`, and failed for `libcubridcs` (`pthread_mutex_unlock` not declared: CS mode does not include
  `pthread.h` through the same headers); the test target alone never compiled the CS object.

## Scope and TLA+ paths (path tests retired 2026-12-20)

### P9 — unit tests only in the CAS fold program; no TLA+ path tests
- Case (2026-12-10, #698 §6): the user, "남의 PR에는 하지마": the rule applies to our implementation and to
  `grill-with-tla` designs; `cubrid-tla` and `cubrid-pr-review` carry the exception.
- Case (2026-12-10, CBRD-28805): a CBRD improvement was told to port the path-test framework into its public PR and write 14 path items; the user: "그 cas fold 같이 큰 일이 아니면 tla - unittest 만들지마. 그냥 tc 만들고 끝내. 적어둬."
- Case (2026-12-20, PR 7837): the fold's engine PR carried `unit_tests/tla_paths` at 1,354 files and +1,531,585 lines; the user: "PR 7837 << 이거 왜 tla path 까지 테스트로 올라가있냐? 무슨 200만줄을 추가해? 다지워. 필요한 테스트만 남겨". ws-662 removed `unit_tests/tla_paths` from the engine; here `TLA-PATHS.md`, `tools/tla/mutant-paths`, `tools/tla/tla2path` and the path-only rules (P10–P16, P23–P25, P28, P32, P35, P37, P38, P41, P44, P48, P50, P54) were retired, and TLA+ verification itself (TLC, Apalache, mutants and witnesses on the spec, trace validation, `docs/tla`) stays.
- Case (2026-12-21, CBRD-28929): the user asked for the executor refactor EPIC's sub-issues to be done in order from M0; its body (user, 12-15) verifies every one of its 46 sub-tasks with `unit_tests/exec/` and its first M0 sub-task CBRD-28982 is that suite, so the EPIC is a large program of the CAS fold's kind ("cas fold 같이 큰 일") and carries its own unit tests; its `unit_tests/tla_paths/` part stays retired.
- Source: the user, through the orchestrator (session tla-paths-retire)

## Selective run

### P17 — the map's tree is optimized code with counters
- Case (2026-12-10, develop c5d82b8d42): the first map ran on the `coverage` preset (`-O0`): `test_memory_alloc`
  took 91 s and `test_lockfree_cqueue` 181 s (25.5 s on optdebug); ctest 3.26 cannot lift a test's own TIMEOUT, and
  an item killed at its TIMEOUT never reaches the exit that writes `.gcda`. The map tree became optdebug +
  `--coverage`; its first configure failed in CMake's `sys/sdt.h` try-compile (`relocation R_X86_64_32 ... PIE`)
  until `-fPIE` joined `--coverage` in `CMAKE_C_FLAGS`/`CMAKE_CXX_FLAGS`.

### P18 — your cores, by executable path
- Case (2026-12-10, #698): the orchestrator counted 34 new cores in `/data/core` during the session's runs; by
  `execfn` 59 were this session's (develop's `test_packing` and `test_radix_sort` failures 6, the `no_register`
  mutant build's assert in `leave_request` 3, the reverted `a75eb7b072` 50 including `recovery-redo` thread names)
  and 2 were ws-697's, which stayed. A `cub_master` of the unit install, started by an OOS test at 03:26, was still
  running at 05:10 and was stopped by its pid after matching `/proc/<pid>/exe`.

### P19 — compared runs start from fresh databases
- Case (2026-12-10, revert of `a75eb7b072`): the whole-suite run failed 14 items; the selected run after it, on the
  same `$CUBRID_DATABASES`, failed 44, among them items the whole run had passed: `oos_setup_update_reuse_tables`
  failed on the database the crashed run left, and every item requiring it failed after it.

### P20 — revert the logic, keep what the test calls
- Case (reason): A revert of the full source diff leaves the test unable to build.
- Case (2026-12-10, revert of `c5d82b8d42` src): `test_oos_bestspace.cpp` calls functions the fix added to
  `oos_file.hpp`; the reverted tree did not build and the commit gave no measurement.

### P21 — coverage is not an assertion
- Case (2026-12-10, develop c5d82b8d42): the hash branch of `oos_stats_evict_stale_hint` was emptied (the stale hint
  stays); `just unit-select HEAD` selected the one item that executes the function, `test_oos_bestspace`, which
  passed: no case of it checks that branch's effect.

### P22 — inlined functions through their call sites
- Case (2026-12-10, develop c5d82b8d42 map): `oos_insert_across_pages` and `oos_read_across_pages` had 0 counts in
  every item while their call line in `oos_insert` (2404) ran 65 times in `test_oos` alone: GCC inlined them and gcov
  8 attributed nothing to their bodies. A planted line in `oos_insert_across_pages` first came out uncovered; through
  its call sites it selects 37 of 99 items.
- Correction (2026-12-27): the notes files of both functions hold `.isra` clones, so P67 explains these counts. The call sites stay as the
  way for a function that really has no counts of its own.

### P26 — fold items run on the ports of their lane
- Case (2026-12-11, #697): `unit_tests/fold/CMakeLists.txt` has default ports (21500 / 22000) for a build that names
  none, and `just unit-build` passed no port option: two lanes building the fold items would have started their
  servers and brokers on the same ports, each item's `RESOURCE_LOCK` holding only inside its own ctest. The first
  author configured by a script of his own to get his claimed slots (1709 to 1711, 26900 to 27199). Brokers on
  ports inside the outgoing port range had failed three items of a whole run earlier with "Address already in
  use" (36600 to 36899; the fold CMake now refuses that range at configure). The recipe takes the ports from
  the environment, checks each slot's row in `.git_ignored_dir/port-registry/claims.md` and passes
  `-DFOLD_TEST_PORT_BASE`, `-DFOLD_TEST_BROKER_BASE`, `-DFOLD_TEST_PORT_SLOTS` and a run directory of the worktree.

### P27 — an ignored file is not in the commit
- Case (2026-12-10, #697): 307 golden files of `unit_tests/fold/golden/` ended in `.out` (a tool's standard
  output) and were never committed; 58 commits of the branch passed in the author's worktree, and the work
  sessions that had branched from it would have failed every comparison of those files. Found only when
  `rg` did not list a golden file that was on disk. `golden/.gitignore` with `!*.out` keeps them.

### P29 — release makes a warning an error
- Case (2026-12-11, #703): `test_stream_ownership_paths.cpp` and `test_stream_boundary_paths.cpp` built and passed on
  optdebug and failed the first release unit build: `cas.h` and `page_buffer.h` both define `FREE`, a CAS header
  and `db.h` both declare `db_get_connect_status`, and the test repeated a declaration `session.h` has.

### P30 — a `|` in a ctest argument breaks the recipe
- Case (2026-12-11, #703): `just unit-test optdebug -L 'fold|tla'` ended in `tla: command not found` (exit 127) after
  a build of several minutes; the script around it went on, restored its probe patch and reported no failed item.
  The log's missing `tests passed` line showed that ctest had not run.

### P31 — a library's std::string is not assigned in the test binary
- Case (reason): Assigned in the test binary, the member is freed with the binary's own empty-string storage, and glibc aborts with `free(): invalid pointer`.
- Case (2026-12-11, #703): the stream path driver set `credential.db_name` before `boot_resume_client ()` and aborted
  in `std::string::assign`; `bridge_ux_resume_client (client_type, db_name, db_user, program_name)` in
  `cas_execute.c` builds the credential in the library.

### P33 — a kill by user or by name reaches other sessions' servers
- Case (2026-12-11, #705): a loop that reran one path under a time limit cleaned up after each run with
  `pkill -KILL -u cubrid -x cub_pl`, about five times; it killed whatever `cub_pl` other sessions had at that
  moment (ws-704, cbrd-28841 were told the time). The loop now kills `ps -o pid= --ppid <test pid>` only.

### P34 — two runs on one unit tree fail each other
- Case (reason): A selective run in the background runs on binaries that were rebuilt under it, and the slot sweep of each fold binary kills the other's servers.
- Case (2026-12-11, #705): a `just unit-select` started before a context break was still running after 54 minutes
  on `build_unit_optdebug`, which had been rebuilt three times since. A run of the 13 `test_fold_remote_admission`
  items failed at once (`createdb` status 137, `nsenter: cannot open /proc/<holder>/ns/net`): the other run's slot
  sweep had killed them. Stopped, the same 13 passed.

### P35 — a driver that leaks its transaction passes only with the double write buffer off
- Case (2026-12-11, #703 reopened): fork `b9cac9668d` landed with 733/733 on a unit install holding the campaign
  conf; ws-704 and ws-705 ran the same items on installs whose conf was the engine template (DWB on) and 10
  StreamBoundary items with their `_mc` twins aborted at `thread_entry.cpp:737` from `log_final` → `logpb_checkpoint`
  → `dwb_wait_for_block_completion`. The driver stored `er_errid ()` of each request in `ses.error`, which
  `end_connection` reads as "the connection began"; a watchpoint on the main entry's `m_status` showed
  `css_server_external_task::execute` setting it to `TS_FREE` under `log_abort_all_active_transaction`. Fix
  `5a4dcda1cf` (the line deleted); the `tla` label then passed 352/352 on the template conf.
- Case (2026-12-11, #703 conf): the same install flipped between confs: a fresh `just unit-build` applied the
  campaign conf after its install, and the next `just unit-select` reinstalled through CMake's install step,
  which copies the template back (workspace#157), so the landing gate and the sessions after it ran different
  confs on one commit. `just unit-build` now copies the worktree's `conf/cubrid.conf`; the whole `fold` + `tla`
  set on `5a4dcda1cf` passed 733/733 on it, with no value to append.

### P36 — the fold suite ran on one port slot at -j 1
- Case (2026-12-12, #705): ws-705 ran its optdebug unit suite as `ctest -j 1` for 1 h 44 min, and lanes built with the default `FOLD_PORT_SLOTS=1`, so every fold item queued on one port-slot `RESOURCE_LOCK`; the tla items that failed under `-j` (shared `databases.txt`, the `model_path` uninstall race) were the reason, and #710 fixes them. The user: "근데 유닛테스트는 병렬 안됨?", then "응 병렬로 빠르게 진행되게해줘".
- Case (2026-12-13, #706): the final fold+tla run at -j 8 failed 1 of 1914, `tla_HaGateTrace.witness-trace-regrace_mc`, diverged at its `Leave` with the session thread still running from `drv.sess.loop_done` (the actor dump at 2.3 s): the driver waited `BLOCKS` (300 ms, the wait for a step that blocks) for a step that runs to a site (`ha.unreg.transited`, after the session's rollback and unregistration), and under the memory check and load the session's end took longer. 12 runs alone passed. Fixed in the driver (engine `d40e9f6915`): a step that reaches a site waits as long as any reached site, `BLOCKS` stays for the steps that block.
- Source: the user, to the orchestrator session

### P39 — the coverage map ran one item at a time
- Case (2026-12-13, #711): `just unit-map` on fork `003921baf2` (1230 items) reached item 504 after 4 h 13 min. It ran
  every item alone (`ctest -R ^item$` with its fixtures, counters of the whole build tree cleared before it) and then
  `gcov -i` over every counter file in its main loop: on 22 items, the items ran 158 s in all and the map took 855 s,
  about 32 s of gcov per item. Counters per item are kept apart by `GCOV_PREFIX` (libgcov writes an object's `.gcda`
  under that prefix plus the object's absolute path; gcov reads it with the build's `.gcno` linked in beside it), so
  items run side by side as `ctest -j 8` runs them, with fixtures set up once as `ctest` does, and gcov runs in a pool.
  The same 22 items: 185 s; the lines per item differ from the serial map as much as two parallel maps differ from
  each other (median 7–12 lines of about 52 000, at most 45 and once 238, a cub_pl start in one run of
  `test_fold_thin_csql_interrupt`). The pool takes the `fork` context: Python 3.15's default forkserver imports the
  tool's script again and ran `main ()` a second time.
- Case (2026-12-13, #706): the map of fork `d40e9f6915` (1864 items) failed 79, every item of `REMOTE_PATHS_DB`
  (RemoteAdmit, AdmissionPush, AutoSession, HaGate, Handoff); each passed alone under `ctest`. The map ran the fixtures
  in name order, so `tla_remote_users` (sets up `REMOTE_PATHS_DB`, requires `REMOTE_PATHS_DB_BASE`) ran before
  `tla_remote_setup_db` created the database and failed (rc=8), and the items then found no users. The map now orders
  the setups by the fixtures each setup item requires, as `ctest` does, and counts those setups' lines for the items.
- Source: the orchestrator session, on the #711 report

### P40 — a bare cmake rewrote the items' install
- Case (reason): The environment of the recipe (`CUBRID`, `CUBRID_DATABASES`, `PATH`, the fold ports) is written into every ctest item when cmake runs; a `ninja` outside the recipe runs cmake again with its own environment.
- Case (2026-12-13, #706): after adding a test target to `unit_tests/tla_paths/CMakeLists.txt`, `cmake .` in
  `build_unit_optdebug` (to register its items) rewrote every item's `CUBRID` to `/home/cubrid/CUBRID`. The next run's
  `tla_logunit_setup_db` failed in 0.02 s (`setup_isolated_db.sh: cubrid: command not found`), its 37 items did not
  run, and the fixture had made `/home/cubrid/databases/tla/lupdb` under the default install. `just unit-build`
  restored the items.
- Case (2026-12-13, #706, the same day): a block appended to `unit_tests/tla_paths/CMakeLists.txt` while
  `tools/tla/mutant-paths` ran: the `ninja` of its next mutant re-ran cmake from the mutant-paths shell
  (`CUBRID=/home/cubrid/CUBRID`), and two mutant items came back NOTRUN (`tla_configpush_setup_db`: `cubrid: command
  not found`).
- Case (2026-12-14, #718): a comment edited in `cm_common/CMakeLists.txt` after `just unit-build`; the next
  `just unit-select` rebuilt the tree, which re-ran cmake with the recipe's environment, and `unit-select` exported
  `CUBRID` but not `PATH`. Every item's `PATH` lost the unit install's `bin`: the full run the change called for had 25
  setup items fail in 0.02 s (`setup_isolated_db.sh: cubrid: command not found`) and 1271 items behind them NOTRUN
  (1298 of 2054 failed).
  `unit-select` now exports `CUBRID`, `CUBRID_DATABASES` and `PATH` as `unit-build` does.

### P42 — every lane's path items shared one socket directory
- Case (reason): The user's `CUBRID_TMP` is one directory for every lane, whose items use the same database names.
- Case (2026-12-13, #711/#710): the tla path items inherited `CUBRID_TMP=/home/cubrid/CUBRID/var/CUBRID_SOCK` from the
  user's profile, so ws-705's, ws-706's and ws-711's suites made `sp_hapathsdb.sock`, `CUBRID_adopt_remotepathsdb`
  and `CUBRID_adopt_tfpathsdb` in one directory. When two lanes ran their `-j 8` suites at once: an `_mc` item hung in
  `pl_server_wait_for_ready` after "PL server can not be started" (P41's dump), HandoffPaths/HandoffTrace/
  AdmissionPushTrace witnesses left their paths at a dial that never came (6 items in one run), ToolFiles witnesses
  saw csql's wire held (6 items in the next, while ws-706 ran its path tests); alone every item passed, and runs with
  no other lane never failed. `tla_path_items` now gives each item `CUBRID_TMP=$CUBRID/tmp` and
  `CUBRID_STORED_PROCEDURE=no` (no path drives the PL server; each boot 0.7-1 s shorter), fork `692eda49b6`.
- Source: ws-711, #710 reopened

### P43 — a rebased head gated on the previous binaries
- Case (2026-12-13, #712): ws712 (5 commits) rebased onto #706's landing (22 commits, `d40e9f6915`). Both had
  appended a block at the end of `unit_tests/tla_paths/CMakeLists.txt`; the conflict resolution kept both blocks
  but the DomainCache loop's `endforeach()` had been the shared last line, so configure failed ("Flow control
  statements are not properly nested"). The gate script went on: mutant-paths printed `NOITEM` for every CrashSql,
  LogUnit, LogLease and ConfigPush mutant and `RESULT: OK` (0 killed), and the fold+tla run passed 1585 of 1585 —
  the pre-rebase count. With the CMake fixed, the link of `test_crash_sql_paths` failed: #706's test declares
  `cas_server_crash_sql_begin` with an `extern` of four arguments, and #712 had added a fifth (`framed`).
- Case (2026-12-17, #744): ws-744 ran `tools/tla/mutant-paths <worktree> build_unit_optdebug ...` from the tooling
  repo for eight specs. The relative build dir was read against the tooling repo's cwd, where it does not exist:
  `ctest --test-dir` failed for every cfg, each printed `NOITEM`, and all eight runs ended `RESULT: OK` with 0
  killed. mutant-paths now reads a relative build dir as the worktree's, stops with `NOBUILD` when the dir has no
  ctest tree, and ends `RESULT: FAILED` (`NONE KILLED`) when no mutant item of the spec ran.
- Source: ws-712, ws-744

### P45 — a fold timeout with no trace
- Case (reason): The daemons come last in the dump because gdb stops a process while it reads it; a dump of every program at 50 s pushed loaded HA items, which pass in 48 s, to 53-59 s. The stacks are read with `set sysroot /` because an HA node runs in its own namespace.
- Case (2026-12-13, #710): `test_fold_thin_csql_hangup_mc` and
  `test_fold_util_load_unloaddbextractorthreadscompressedandprocesses` each hit Timeout 60 once in a loaded run and
  left no trace. Alone they pass in 13.0-13.2 s and 10.2-13.3 s. Neither came back in 8 full `-j 8` runs, 320 runs
  on 4 slots at once, 48 under a CPU quota or 32 stops timed 0-1000 ms after the csql start. The fold binaries got
  the dump. Its first form read every program at 50 s and pushed the HA items, which pass in 48 s alone, to 53-59 s.
  gdb printed no symbols for the HA nodes ("could not open as an executable file: Operation not permitted",
  `unshare -r -m`) until `set sysroot /`. Its server pass came after ctest's kill until it was anchored at +4 s.
  With all three fixed, an 8-slot loop of `FoldHa.NodeAddressIsTrustedLikeOwnHost` (dump at 40 s, kill at 150 s,
  every slow run's output kept) caught the stall a parallel heartbeat stop had exposed. The server's main thread
  was in `cubconn::adoption::stop`, and a session thread was parked in `xlogwr_get_log_pages` (INF_WAIT,
  THREAD_LOGWR_SUSPENDED), which nothing wakes there (#716).
- Source: ws-710

### P46 — a new worktree has no map
- Case (2026-12-13, #715): ws-715's `just unit-select 72b3a7f856 optdebug` on the new worktree `cas-fold-v2-715`
  ended at once with "no unit map of an ancestor of 72b3a7f856 in .git_ignored_dir/unit-map/cas-fold-v2-715". The map
  of `cas-fold-v2-706` at d40e9f6915, an ancestor, copied into the lane's directory made it select (1766 of 1864
  items, then a full run of 1948 for the CMakeLists change).
- Source: ws-715

### P47 — a unit tree with no modules
- Case (reason): Seen failures: `unit_tests/string_buffer/src/test_string_buffer.cpp:127` (`-Werror=format-security`, 2026-12-13), `unit_tests/oos/test_oos_vacuum_retry_schedule.cpp:70` (`-Werror=attributes`, 2026-12-21).
- Case (2026-12-13, #715): ws-715's first `just unit-build optdebug` with no modules failed at
  `test_string_buffer.cpp:127:26: error: format not a string literal and no format arguments
  [-Werror=format-security]`, a develop unit test the fold lanes never build; the lanes' trees have only
  `UNIT_TEST_FOLD` and `UNIT_TEST_TLA_PATHS` on. The tree was removed and `"FOLD TLA_PATHS"` built it.
- Source: ws-715
- Case (2026-12-21, CBRD-28982): the first exec lane (`unit_tests/exec`, engine worktree cbrd-28929 at develop
  6d2f3be658) built `just unit-build optdebug` with no modules, since its counters sit in `db_private_alloc` and
  `pgbuf_fix`, which every module executes: it built (string_buffer no longer stops it) and ran 137 items. `just
  unit-build release` with no modules stopped at `test_oos_vacuum_retry_schedule.cpp:70:1: error: declaration of
  'void operator delete(void*)' with attribute 'noinline' follows inline declaration [-Werror=attributes]`, a
  develop test the change does not touch. `just unit-build release EXEC` on that same tree reconfigured it
  (`UNIT_TESTS:BOOL=OFF`, `UNIT_TEST_EXEC:BOOL=ON` in its cache), built, installed, and its 4 exec items passed.
- Source: cbrd-28982

### P49 — a mutant left in the tree by a restore that kept the old time
- Case (reason): ninja rebuilds by time: a source restored with `cp -p` is older than the mutant object, so every later run of that tree tests the mutant.
- Case (2026-12-14, #722): ws-722 proved candidate 3 (`netval_to_dbval`, one collation lookup per string bind)
  with a hand mutant: `cp -p` of `src/broker/cas_execute.c` to scratch, `sed` to `LANG_SYS_COLLATION`, rebuild, the
  four `test_fold_string_bind` items failed, then `cp -p` back. The file was restored but kept its older time, so the
  next `just unit-build optdebug` left the mutant `cas_execute.c.o` in place. The full fold+tla run of the committed
  head failed the same four items, with the mutant's output (the bind's collation `utf8_bin` after `SET NAMES utf8
  COLLATE utf8_en_ci`, then an iso88591 value with a utf8 collation that took the server down, -20004). The release
  unit tree, built afresh from the source, was not affected.
- Source: ws-722

### P51 — a regex of 1648 item names
- Case (2026-12-15, #735): the new `unit-select` chose 1648 tla items for `4b26da6db1` (`model_path.hpp`, which every
  tla binary includes); `just unit-test optdebug -R '^(…)$'` with the 71 KB regex printed
  `RegularExpression::compile(): Expression too big.` and `No tests were found!!!`, and ran nothing. The old tool never
  got there only because such a change ended in exit 3. `-I 0,0,0,3,5,2000` runs exactly those numbers, and ctest adds
  the fixture items they require (`test_fold_no_leftovers`).
- Source: ws-735

### P52 — ctest sorts labels
- Case (2026-12-15, #735): the first sample took an item's last label as its bundle; every tla item's last label was
  `tla`, and the tree of `819da9d09a` showed 46 bundles; read as the label fewest items carry, the tree of
  `07240c2f7c` has 75 (fold 45 test binaries, tla 30 spec directories).
- Source: ws-735

### P53 — a crash cub_master hid
- Case (reason): `er_print_crash_callstack` writes a record for the server, CAS, csql, master, PL and the utilities.
- Case (2026-12-16, #742): `test_fold_keep_on_timeout` crashed its optdebug server at every run (`tls_check_end`
  assert, driver_session.cpp:771) and passed whenever cub_master's restart came before the driver's reconnect; only
  the record in `log/coredump` and the new server pid showed it, and nothing checked either. With the check, the whole
  fold run of `2f54cf2ce1` (543 items) failed exactly `test_fold_keep_on_timeout(_mc)` on both signs; at `2cf67a82a8`
  (the `cas_network.c` fix) 541/541 passed. "Server revive success" in cub_master's log is `er_log_debug`, off by
  default, so it is no sign.
- Case (2026-12-16, #745): the server pid check at a stop caught a revived server only after the fact; with
  `auto_restart_server=no` in the root's conf it went. A SIGKILL of the server inside `test_fold_thin_csql_local`
  (no crash record) failed the item under the new conf (csql status 1, no rows) and passed with only the conf line
  removed; `unit-select 085838f56f` passed 541/541. On `6d0c7e546b` the new conf showed a crash the restart had
  hidden: five `test_fold_util_remote_*interruptedandkilled`/`extractorthreadsstopped` items failed on a dead server
  whose `log/coredump` record was the `tls_check_end` assert on #743's `csql_Wire_end_gave_up`; with both wire-end
  names in `tls_Kept` (`0655c3f29f`) `unit-select e2d0952e90` at `c0d90537dd` passed 845/845.
- Source: ws-742, ws-745

### P55 — a develop static that is a process variable in the fold
- Case (2026-12-17, #746): the merge of develop `ac6dd56b81` brought `query_set_one_shot_plan_key`'s
  `static CUB_THREAD_LOCAL` `hash_text` and `one_shot_count` (query_cl.c, CBRD-26929): `.bss`, one buffer for every
  session thread that streams a LOB value read from a file; it was seen by `readelf` after the build, not by the
  merge. The census of the merge (fold tip `2496eb7a4c` tree against the merge tree) listed 22 NEW lines (11 SHARED, all
  written only at boot or synchronized; 11 TLS) and 0 UNLISTED of 125 client-only files. `test_fold_statics` checks
  the process variables of the SOURCES files only, so it misses a static in the client-only part of a file develop's
  server also compiles and a new client-only file no one adds to SOURCES.
- Source: ws-746

### P56 — a signal that ends csql and not its statement
- Case (2026-12-17, #746): `FoldRequestSlot.SleepingStatementsHoldUpNobody` lost its wall-time bounds: six
  `select sleep(v+60)` are held until the test ends them. SIGINT to the six csql processes ended csql (only an
  interactive csql installs `signal_intr`, csql.c) and the server slept on, so the pool stayed above two slots for
  30 s; `killtran --kill-user-name=U_SLEEP --force` answered "There is not a transaction with the specified argument
  values." (`doesmatch_transaction` compares `login_name`). The indexes of `U_SLEEP` from `tranlist` with
  `--kill-transaction-index` passed 5/5 repeats of the item and its `_mc` twin.
- Source: ws-746

### P57 — the same macro line in 160 functions
- Case (2026-12-17, #747): the stmt-fail refusal put `RETURN_IF_STMT_FAIL_REFUSED (NET_SERVER_X, ...)` (or
  `STMT_FAIL_REFUSES`) before `enter_server` in 160 wrappers of `network_interface_cl.c`. `just unit-select 2496eb7a4c`
  selected 1561 items, all passed, and exited 2 on 29 wrappers no item executed, 10 of them with no caller outside the
  file (`heap_destroy`, `tran_is_blocked`, `tran_server_start_topop`, ...). A test per wrapper would show only that the
  line falls through on a clear mark, and no test can reach an uncalled one; what differs per site is the request code,
  which decides the allowlist. An awk check compared each site's code with the code its `enter_server` takes and the
  code develop's twin passes to `net_client_request*`: 160/160 equal, the allowlist equal to develop's 20 codes, and
  two planted wrong codes were both reported. `test_fold_stmt_fail` runs the macro's body (`stmt_fail_refuse`).
- Source: ws-747

### P58 — keys typed after the prompt, before the program reads keys
- Case (reason): A program prints its question before it switches the mode.
- Case (2026-12-17, #746): `FoldUtilWorkFlashback.SummaryOnTerminalWhoseInputEnds` fed `script(1)` its keys 2 s after
  the start and ended the input 2 s later, and failed once in a run of four items at once. The thin tool's pager
  (`util_thin_prompt`, util_cs.c) prints "press 'q' to quit ..." and then turns ICANON off: keys that came before were
  echoed as a line, not as `x-1^J`, and an end of input that came while a pager waited was read as a key. Waiting for
  `reads_keys ()` before the keys and for "Enter transaction id" before VEOF passed 5/5 repeats of the item and its
  `_mc` twin at -j4 with two builds running.
- Source: ws-746

### P59 — the whole unit suite rerun for every fix round of the final gate
- Case (2026-12-20, #662): after `/run all` #8 went green, ws-662 committed two more fold fixes (`bf1922aa84`, `fe47f77128`), ran their targeted items (optdebug and release 97/97) and the memory check, and then started the whole fold+tla suite in both modes again, reading "at a map's final gate" as every commit of the gate. The user: "유닛테스트 왜 또 전체로 돌리고있냐; 빨리빨리진행안시켜?". The run was stopped and the lane went on to sync, push and `/run all`.
- Source: orchestrator

### P60 — a hand mutant the compiler removed
- Case (reason): gcc removes `free (malloc (n))` and a store of the value just loaded from the same place.
- Case (2026-12-22, CBRD-28930): of five mutants of `src/query/exec`, `free (malloc (16))` in `qexec_ctx_reuse_reset ()`
  and `((ROW_SOURCE *) node)->spec_off = node->spec_off;` in the state binding passed `test_exec_lifecycle` and
  `test_exec_lifecycle_shared_plan`. As `ctx->legacy_xasl = malloc (16); free (ctx->legacy_xasl);` and a `volatile`
  store, the first failed `ReexecutionAllocatesNothing` (100 heap allocations for 0) and the second stopped the shared
  plan item with SIGSEGV on the plan mapped read-only.
- Source: cbrd-28930

### P61 — the first error of a process allocates
- Case (reason): The first `er_set` of a process reads the message catalog, and the first of each error code can allocate once more.
- Case (2026-12-22, CBRD-28930): `PlanBlob.RejectsABadHeader`, the first test of `test_exec_plan_blob` whose plan the
  validator rejects, counted 10 heap allocations in `xasl_plan_validate ()`, which allocates nothing; the other 39
  rejections counted 0. One `er_set` in `main` after `er_init` made it 0.
- Case (2026-12-22, CBRD-28983): `test_exec_plan_link`, in a booted database, set `ER_GENERIC_ERROR` first and still
  counted 1 allocation kept after a refused `xasl_plan_link ()`, once for each of its two error codes; the second
  refusal with the same code kept 0.
- Source: cbrd-28930, cbrd-28983

### P62 — a test of a check that another check also answered
- Case (2026-12-22, CBRD-28931): `RowsetUnpack.LayoutThatDiffersIsRefused` fed a rowset (VARCHAR, INTEGER) a list
  (INTEGER, VARCHAR). The mutant that dropped the type and FIXED-kind checks of `ru_bind_layout ()` survived, because
  the SLICE-kind check refused the swap on its own. A rowset (BIGINT, VARCHAR) on the same list, the same kind with
  another type, failed under the mutant and is the case the type check needs.
- Source: cbrd-28931

### P63 — a parameter a test sets for itself
- Case (2026-12-22, CBRD-28932): `MemBudgetDefaults.EachKindReadsItsParameter` set `max_hash_list_scan_size`,
  `max_agg_hash_size`, `sort_buffer_pages`, `temp_file_memory_size_in_pages` and `max_subquery_cache_size` with
  `sysprm_set_force ()`, which returned `NO_ERROR` for each, and `exec_mem_budget_default_bytes ()` still returned the
  defaults (8388608 for 5242880). `prm_set_bigint_value ()` / `prm_set_integer_value ()` changed them at once.
- Source: cbrd-28932

### P64 — a statement the test reads after executing it
- Case (2026-12-22, CBRD-28984): `PlanMetaLegacy.AnswersAsTheStreamDoes` ran each statement with
  `db_execute_statement ()` and read `session->statements[stmt - 1]->xasl_id` to find its cache entry; the item died
  with SIGSEGV on that line (gdb, `test_exec_plan_meta.cpp:141`). With `db_execute_and_keep_statement ()` the
  statement and its `xasl_id` stay until `db_close_session ()`, and `xcache_find_sha1 ()` finds the entry.
- Source: cbrd-28984

### P65 — mutants "killed" by the runner
- Case (reason): A runner that breaks the test's own setup reports every mutant killed.
- Case (2026-12-22, CBRD-28962): mutants of `xasl_plan_compile.c` were compiled one TU at a time into a `.so` and put
  in front of `libcubridsa.so` with `LD_PRELOAD`, eight at a time in 20 s without touching the build tree. The first
  run reported 14 of 14 killed, and so were both controls: `ExecSaEnv` runs `cubrid createdb`, whose shell inherited
  `LD_PRELOAD`, so no test ran ("0 tests, listed below"). With a constructor in the `.so` that unsets `LD_PRELOAD` the
  controls passed and one mutant survived; it showed that a second domain rule in the code decided nothing.
- Case (2026-12-27, CBRD-28989): the changed source was compiled with the command of the library (`ninja -t commands`) and linked into the
  test program, where its symbols stand before those of the library. No `LD_PRELOAD`, so `createdb` is not touched: 35 mutants, eight at a
  time, with a green control. It works for a file whose functions the test calls itself, not for calls inside the library that bind there.
- Source: cbrd-28962, cbrd-28989

### P66 — the test of a corrected defect passed also without the correction
- Case (2026-12-27, CBRD-28932): a shrink of the work buffers could free the group of the row in work. The correction got a test, and the
  mutant without the correction survived it: the test did not reach the place. A changed test killed the mutant.
- Source: cbrd-28932

### P67 — the coverage map lost the function clones of GCC
- Case (2026-12-27, CBRD-28933, engine 82c27c06aa): GCC 8 marks a clone that it makes before the profile pass (`f.isra.0`) as artificial,
  and gcov 8.3 leaves such a function out. The source function stays in the notes with the count 0, although its clone ran. The full unit
  tree had 11,003 of them. In a map of six exec items, 203 functions of 191 source files were missing. The call sites (P22) hid it for
  most: `rs_equal_to_constant` got its 4 items. For 6 functions the selection was wrong: `eval_compare_resolved` got 2 items through its
  call sites, and 4 items run it. `unit-map` now clears the mark in the `.gcno` files before it runs the items.
- Source: cbrd-28933

### P68 — an item failed one time in thousands, and another one in one run of ten
- Case (2026-12-27, CBRD-28932): `WorkMemory.WorkersShareHalfOfTheTarget` failed one time, then passed 40 of 40. With a boot for each try,
  400 tries took minutes. With `--gtest_repeat` it failed 1 of 2,400 (release) and 1 of 4,000 (optdebug) in about a minute each. The
  printed fields gave the number by calculation: the engine stored an old value, the test was right.
- The same loop showed `WorkMemory.LanesAskAtOnce` failing in about 10 % of its runs. It wanted a grant to move while other areas were
  there, and the lanes could all ask before or after that time. The thread that holds the other areas now asks too.
- Source: cbrd-28932
