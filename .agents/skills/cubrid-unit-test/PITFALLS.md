# PITFALLS — the rules and the runs that produced them

Each `P<n>` is one rule. The **Rule** line is the exact sentence SKILL.md or the reference file named in
**Applies at** carries; keep the two byte-identical (`tools/skills/check-pitfalls-drift.sh
.agents/skills/cubrid-unit-test`). **Case** is the run or user decision that paid for the rule.

Adding a case: one `Case (YYYY-MM-DD):` line under the rule it confirms, in the session that hit it. A new rule only
when no rule fits — then the sentence goes into the skill in the same commit. Rule numbers are stable.

## Format

### P1 — GoogleTest in the shape of OOS
- Rule: A new unit test is GoogleTest C++ in the shape of `unit_tests/oos` and `unit_tests/fold`: one case is one `TEST`,
- Applies at: SKILL.md Format
- Case (2026-12-10, #698): the user fixed the form after the OOS benchmark (46 cpp files, 576 `TEST`s, 91 `add_test`
  of which one runs a shell script): "oos의 테스트 방식이나 형식 ... 착실히 벤치마크해서 유닛테스트 형식화해서"; the fold
  harness (68 shell scripts, 1.5–2 h a chain) moves to GoogleTest items, only JDBC-driver behaviour stays Java.

### P2 — no assert in a test, and OOS runs on optdebug
- Rule: A check is `EXPECT_*`/`ASSERT_*`, never `assert`: release builds define `NDEBUG` and the test passes whatever
- Applies at: SKILL.md Format, Build and run; LAYERS.md
- Case (2026-12-10, benchmark): `ServerEnv::StartServer` checks `db_restart` with `assert (err == NO_ERROR)`
  (`test_oos_common.hpp:76`); on a release unit build a failed boot runs every test against no database. OOS
  documents "configure an assert-enabled mode"; `unit_tests/AGENTS.md` asks own-`main` modules for a non-zero exit.

### P3 — a bridge calls the code, never a copy
- Rule: The bridge calls the code, never a copy of it: code the test needs to call separately is extracted into one
- Applies at: SKILL.md Format
- Case (2026-12-10, CBRD-27430-slot pilot): the daemon's steal of a waiting thread was a lambda inside
  `steal_from_entries_if_excess`; it became `steal_slot_if_wait_expired`, called by the daemon and by
  `bridge_steal`, so the `no_steal` and `steal_running` mutant patches change the one function both run.

## Layers and fixtures

### P4 — a test that writes its installation runs on its own
- Rule: A test that writes its CUBRID installation (OOS fixtures edit `$CUBRID/conf/cubrid.conf` and register databases)
- Applies at: SKILL.md Layers and fixtures
- Case (2026-12-10, benchmark): `scripts/setup_unittestdb.sh` removes old fixture sections from
  `$CUBRID/conf/cubrid.conf`, appends its own and restores a backup on exit, and `createdb` registers databases in
  `$CUBRID_DATABASES/databases.txt`; run against `~/CUBRID` it edits the conf other sessions' servers read. ws-697
  gave each fold binary a root of its own (`fold_test_env.hpp`, fork 72fc1e453f) and the items run on 4 port slots
  side by side (30 items, 86.63 s).

## Items

### P5 — items small enough to be selected
- Rule: One ctest item covers one feature: a binary per feature, or one binary registered as several items by
- Applies at: SKILL.md Items
- Case (2026-12-10, #698 round 1): the user's answer to Q2 — the selective run picks ctest items, so a new module
  splits its items by feature; OOS already splits `test_oos_real_vacuum_server` into 9 items and
  `test_oos_workspace` into 6 by `--gtest_filter`, each under the 60 s TIMEOUT.

### P6 — ctest with --no-tests=error
- Rule: `ctest` always runs with `--no-tests=error`: a regex that matches nothing prints "No tests were found!!!" and
- Applies at: SKILL.md Items
- Case (2026-12-10, benchmark): `unit_tests/AGENTS.md` records it; the first configure of the pilot module ran
  before its path files existed (`file(GLOB)` at configure), and `ctest -N` listed 0 items until the tree was
  configured again.

## Build and run

### P7 — develop's own failures first
- Rule: Before judging a failure as yours, run the same items on the develop worktree's unit build: four develop items
- Applies at: SKILL.md Build and run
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
- Rule: A change to a file that the server, SA and CS libraries all compile (`src/base/*`) is compiled for all three
- Applies at: SKILL.md Build and run
- Case (2026-12-10, pilot): the step hooks in `fault_injection.c` built for `libcubrid` (the test's library) and
  `libcubridsa`, and failed for `libcubridcs` (`pthread_mutex_unlock` not declared: CS mode does not include
  `pthread.h` through the same headers); the test target alone never compiled the CS object.

## Scope and TLA+ paths (path tests retired 2026-12-20)

### P9 — unit tests only in the CAS fold program; no TLA+ path tests
- Rule: Unit tests are written only for a large program that already carries its own unit-test suite (the CAS fold map #618: `unit_tests/fold`; the query executor refactor EPIC CBRD-28929: `unit_tests/exec`). Any other change (a CBRD fix or improvement) is verified by its builds, smoke, CTP and memory check and ends with CTP testcases (`cubrid-tc-author`): no unit test and no unit-test framework in its PR. No change carries TLA+ path tests: a verified TLA+ model stays in `docs/tla/<key>/` with its TLC, Apalache and trace-validation results (`cubrid-tla`), and the path-test records in older MAP.md files are history.
- Applies at: SKILL.md intro
- Case (2026-12-10, #698 §6): the user, "남의 PR에는 하지마": the rule applies to our implementation and to
  `grill-with-tla` designs; `cubrid-tla` and `cubrid-pr-review` carry the exception.
- Case (2026-12-10, CBRD-28805): a CBRD improvement was told to port the path-test framework into its public PR and write 14 path items; the user: "그 cas fold 같이 큰 일이 아니면 tla - unittest 만들지마. 그냥 tc 만들고 끝내. 적어둬."
- Case (2026-12-20, PR 7837): the fold's engine PR carried `unit_tests/tla_paths` at 1,354 files and +1,531,585 lines; the user: "PR 7837 << 이거 왜 tla path 까지 테스트로 올라가있냐? 무슨 200만줄을 추가해? 다지워. 필요한 테스트만 남겨". ws-662 removed `unit_tests/tla_paths` from the engine; here `TLA-PATHS.md`, `tools/tla/mutant-paths`, `tools/tla/tla2path` and the path-only rules (P10–P16, P23–P25, P28, P32, P35, P37, P38, P41, P44, P48, P50, P54) were retired, and TLA+ verification itself (TLC, Apalache, mutants and witnesses on the spec, trace validation, `docs/tla`) stays.
- Case (2026-12-21, CBRD-28929): the user asked for the executor refactor EPIC's sub-issues to be done in order from M0; its body (user, 12-15) verifies every one of its 46 sub-tasks with `unit_tests/exec/` and its first M0 sub-task CBRD-28982 is that suite, so the EPIC is a large program of the CAS fold's kind ("cas fold 같이 큰 일") and carries its own unit tests; its `unit_tests/tla_paths/` part stays retired.
- Source: the user, through the orchestrator (session tla-paths-retire)

### P10 — a mutant item counts only when its mutant build fails it
- Retired rule (path tests retired, user 2026-12-20): A mutant item that passes on its own mutant build proves nothing; its patch or its driver step is fixed before the item counts.
- Applies at: TLA-PATHS.md Which paths
- Case (2026-12-10, CBRD-27430-slot): 21 of 23 items passed on the original code at once, the mutant items among
  them; `tools/tla/mutant-paths` then showed `give_unchecked` and `intr_no_pass` surviving: their items passed on
  the mutant builds too, because the code left those paths for another reason before the defect's step.

### P11 — a step site holds no lock another actor needs
- Retired rule (path tests retired, user 2026-12-20): A site never parks a thread that holds a lock another actor's next step needs.
- Applies at: TLA-PATHS.md The engine side
- Case (2026-12-10, pilot design): the model lets an interrupt reach a waiter between the give and the waiter's
  return (`Interrupt` with `rs = "resumed"`); a site after `pthread_cond_wait` that parked the waiter with its entry
  lock held would block that interrupt forever. `UNIT_TEST_STEP_UNLOCKED` parks it with the lock released.

### P12 — an unfollowable witness is a finding about the model or the code
- Retired rule (path tests retired, user 2026-12-20): A witness path the code cannot follow is a finding about the model or the code: compare the step with MAP.md.
- Applies at: TLA-PATHS.md When the code cannot follow a path
- Case (2026-12-10, CBRD-27430-slot): `witness-requeued` stopped at step 7: the model let the releasing session start
  its next request before its own wake of the popped waiter, which the code's releaser (the same thread) finishes
  first; the path is generated under `ACTION_CONSTRAINT Followable`. `witness-handed-then-interrupted` stopped at
  its `Interrupt`: `thread_wakeup` keeps a `RESUMED` status (CBRD-28191), so the model's interrupt of a handed
  slot never happens in the code; the model's guard is a user decision.

### P13 — the test scheduler counts parks
- Retired rule (path tests retired, user 2026-12-20): The scheduler waits for the actor's next park by its park count, never for "not parked, then parked": an actor
  can leave and park again before the test's thread wakes.
- Applies at: TLA-PATHS.md The driver
- Case (2026-12-10, pilot): the first `advance` waited for `!parked` then `parked`; the session parked at
  `enter.done` again before the main thread woke and the test hung at its first step.

### P14 — a tool script is not edited while it runs
- Retired rule (path tests retired, user 2026-12-20; `unit-select` is Python): `tools/tla/mutant-paths` and `tools/unit-select/unit-select` are not edited while a run of them is in flight:
  bash reads a running script from its open file.
- Applies at: TLA-PATHS.md Files
- Case (2026-12-10): `-V` was added to `tools/tla/mutant-paths` in place during the slot run; the lines after the
  loop were read at shifted offsets (cubrid-tla P18 is the same lesson for `tla-check`).

### P15 — a path constraint is shown to bite
- Retired rule (path tests retired, user 2026-12-20): A path-generation `ACTION_CONSTRAINT` is shown to bite before its paths are used: the regenerated path no longer contains the step it excludes; the conjunction bullets of a multi-line constraint start at one column, since a `/\` one column off parses into another formula without an error.
- Applies at: TLA-PATHS.md When the code cannot follow a path
- Case (2026-12-10, CBRD-27430-slot): `Followable` got a second conjunct with its `/\` one column left of the first;
  TLC accepted the module, `witness-requeued` passed, and its new path let the releasing session enter while its
  poke was in flight; the path test hung at that step until the item's 30 s TIMEOUT.

### P16 — paths come from full-state logs
- Retired rule (path tests retired, user 2026-12-20): `tools/tla/tla2path` reads full-state TLC logs only: a cfg that runs with `\* tlc: -difftrace` (every trace-validation witness) is run again without that line from a copy of the spec directory under `.git_ignored_dir/scratch/`, since `-difftrace` leaves changed variables out of some states.
- Applies at: TLA-PATHS.md Files
- Case (2026-12-10, CBRD-27430-slot): the `-difftrace` log of `SlotLendTrace.witness-trace-sleep` printed a Shrink
  state with `stall = 1`, `total = 2` and no `avail` line, so the path kept `avail = 3` from the state before; the
  path test diverged on `avail+inflight` (code 2, model 3). The full-state run of the same cfg has `avail = 2`.
  tla2path now refuses a log whose states lack a variable of the state before.

## Selective run

### P17 — the map's tree is optimized code with counters
- Rule: `JOBS=8 WORKSPACE=<wt> just unit-build coverage`: `build_unit_coverage`, optdebug code with `--coverage -fPIE`
- Applies at: SELECT.md The map
- Case (2026-12-10, develop c5d82b8d42): the first map ran on the `coverage` preset (`-O0`): `test_memory_alloc`
  took 91 s and `test_lockfree_cqueue` 181 s (25.5 s on optdebug); ctest 3.26 cannot lift a test's own TIMEOUT, and
  an item killed at its TIMEOUT never reaches the exit that writes `.gcda`. The map tree became optdebug +
  `--coverage`; its first configure failed in CMake's `sys/sdt.h` try-compile (`relocation R_X86_64_32 ... PIE`)
  until `-fPIE` joined `--coverage` in `CMAKE_C_FLAGS`/`CMAKE_CXX_FLAGS`.

### P18 — your cores, by executable path
- Rule: The cores a run of yours made are found by the executable path recorded in each core (`file <core>`, its `execfn`, inside your build tree or unit install) within the run's time, explained (develop's own failure, a mutant build, a reverted fix), and deleted by literal path before the work is reported done; the number of files in the shared `/data/core` is never the evidence, since other sessions write there too.
- Applies at: SKILL.md Build and run
- Case (2026-12-10, #698): the orchestrator counted 34 new cores in `/data/core` during the session's runs; by
  `execfn` 59 were this session's (develop's `test_packing` and `test_radix_sort` failures 6, the `no_register`
  mutant build's assert in `leave_request` 3, the reverted `a75eb7b072` 50 including `recovery-redo` thread names)
  and 2 were ws-697's, which stayed. A `cub_master` of the unit install, started by an OOS test at 03:26, was still
  running at 05:10 and was stopped by its pid after matching `/proc/<pid>/exe`.

### P19 — compared runs start from fresh databases
- Rule: Runs whose failures are compared (a selected run against the whole suite, before against after) each start with none of the fixture databases: `cubrid deletedb` each one before the run, because the OOS fixture reuses an existing `unittestdb` (a run that crashed hands its database to the next) and its fixture items carry the `CUBRID_DATABASES` of configure time, which a per-run directory does not reach.
- Applies at: SELECT.md The miss check
- Case (2026-12-10, revert of `a75eb7b072`): the whole-suite run failed 14 items; the selected run after it, on the
  same `$CUBRID_DATABASES`, failed 44, among them items the whole run had passed: `oos_setup_update_reuse_tables`
  failed on the database the crashed run left, and every item requiring it failed after it.

### P20 — revert the logic, keep what the test calls
- Rule: The revert of a fix keeps what the fix's test calls (a `bridge_*`, a hook, a new declaration): the fix's logic is reverted inside the functions, never by reverting its whole source diff, which leaves the test unable to build.
- Applies at: SKILL.md Proof of a fix
- Case (2026-12-10, revert of `c5d82b8d42` src): `test_oos_bestspace.cpp` calls functions the fix added to
  `oos_file.hpp`; the reverted tree did not build and the commit gave no measurement.

### P21 — coverage is not an assertion
- Rule: A selected run shows only that the items which execute the changed code passed; a defect no assertion observes passes the selected run and the whole suite alike, so a fix still needs its own test failing before the fix (Proof of a fix).
- Applies at: SELECT.md The selection
- Case (2026-12-10, develop c5d82b8d42): the hash branch of `oos_stats_evict_stale_hint` was emptied (the stale hint
  stays); `just unit-select HEAD` selected the one item that executes the function, `test_oos_bestspace`, which
  passed: no case of it checks that branch's effect.

### P22 — inlined functions through their call sites
- Rule: A changed function with no line counts of its own is looked up through its call sites before it is called uncovered: an inlined static function keeps no counts under `-O2` (gcov 8) while the line that calls it does, so the items that executed a call site (code-index `callers`, up to three levels) are its items.
- Applies at: SELECT.md The selection
- Case (2026-12-10, develop c5d82b8d42 map): `oos_insert_across_pages` and `oos_read_across_pages` had 0 counts in
  every item while their call line in `oos_insert` (2404) ran 65 times in `test_oos` alone: GCC inlined them and gcov
  8 attributed nothing to their bodies. A planted line in `oos_insert_across_pages` first came out uncovered; through
  its call sites it selects 37 of 99 items.

### P23 — a masked mutant leaves the model
- Retired rule (path tests retired, user 2026-12-20): A mutant that survives because the code's other path does the same work (the defect is masked, not reached) is removed from the model with the claim only it showed, on the session's judgment reported with its evidence, and MAP.md records the redundant branch; a mutant that survives because the model allows a step the code cannot take is fixed in the model's guard (P12).
- Applies at: TLA-PATHS.md Which paths
- Case (2026-12-10, CBRD-27430-slot, #698 round 2): `intr_no_pass` (an interrupted waiter does not pass on the free
  slot a release left for it) survived its path test, and once `Interrupt` reached only a suspended waiter (the
  code: `thread_wakeup` keeps a RESUMED status, CBRD-28191) TLC also found `Starts` holding without the pass
  (1,354,061 states): the releaser's loop takes the slot back when it finds its waiter gone. The pass branch of
  `acquire_slot` is reachable but redundant, so no mutant can show it necessary; the user removed claim C8 with the
  mutant, kept the code, and the narrowed guard gave the claim C9 `HandedKept` with the mutant `intr_resumed`
  instead. Its sibling `witness-handed-then-interrupted` was unreachable (P12).

### P24 — an action constraint does not keep the last step out
- Retired rule (path tests retired, user 2026-12-20): A step the path tests cannot drive (an error of the code's own files) is turned off by a constant of the spec in the witness and mutant cfgs, never by an `ACTION_CONSTRAINT`, when it can be the last step of a counterexample: TLC checks the invariant on a successor the action constraint refuses, so the excluded step still ends the path.
- Applies at: TLA-PATHS.md When the code cannot follow a path
- Case (2026-12-10, CBRD-27430-U3 `RecvStop`, #702): `ACTION_CONSTRAINT Followable` with
  `Followable == ~(rpc = "wait" /\ rpc' = "ended")` was added to the witness cfgs to keep `RecvErrors` out of the
  paths. `RecvStop.witness-stopped-in-wait` still ended `StopRequest`, `RecvErrors` (3 states): the violating state
  is the successor of the refused step, and TLC reports the invariant before it drops the state. A constant
  `Errors` guarding the action (`FALSE` in the witness and mutant cfgs, `TRUE` in the main, scale, Apalache and
  trace cfgs) gave paths through `RecvFails`, `RecvClassifies`. The slot spec's `Followable` bites because the step
  it excludes is never the last one of its witnesses.

### P25 — no call stack dump in an in-process path test
- Retired rule (path tests retired, user 2026-12-20): A path test that boots the server in-process turns the call stack dump of errors off after the boot (`call_stack_dump_on_error`, `call_stack_dump_activation_list`): a notification or error of the driven thread dumps its stack through addr2line, which takes seconds on a loaded host and outlasts the driver's wait for the next step.
- Applies at: TLA-PATHS.md The driver
- Case (2026-12-10, #702, `test_recv_stop_paths`): with the host's load at 200 to 300, 17 of 34 path items timed
  out at `RecvWrites`; gdb showed the receiver's thread in `er_set` → `er_dump_call_stack` →
  `er_resolve_function_name` (fgets from addr2line) for the notification -1040 of `logwr_flush_header_page`. With
  `prm_set_bool_value (PRM_ID_CALL_STACK_DUMP_ON_ERROR, false)` and
  `prm_set_integer_list_value (PRM_ID_CALL_STACK_DUMP_ACTIVATION, NULL)` after `boot_restart_server` the 34 items
  took 181 s and passed.

### P26 — fold items run on the ports of their lane
- Rule: A unit build that has `unit_tests/fold` items gets the ports its lane claimed, `FOLD_PORT_BASE=<first cubrid_port_id> FOLD_BROKER_BASE=<first broker port> [FOLD_PORT_SLOTS=<n>]` before `just unit-build` (slot k uses `cubrid_port_id` base + k and the broker ports from base + 100 k, each a row of the port registry, all outside `net.ipv4.ip_local_port_range`); the recipe refuses a fold build without them or without their claim rows, and the ports stay in the tree's ctest items, so `unit-test`, `unit-select` and `unit-map` need nothing more.
- Applies at: SKILL.md Build and run
- Case (2026-12-11, #697): `unit_tests/fold/CMakeLists.txt` has default ports (21500 / 22000) for a build that names
  none, and `just unit-build` passed no port option: two lanes building the fold items would have started their
  servers and brokers on the same ports, each item's `RESOURCE_LOCK` holding only inside its own ctest. The first
  author configured by a script of his own to get his claimed slots (1709 to 1711, 26900 to 27199). Brokers on
  ports inside the outgoing port range had failed three items of a whole run earlier with "Address already in
  use" (36600 to 36899; the fold CMake now refuses that range at configure). The recipe takes the ports from
  the environment, checks each slot's row in `.git_ignored_dir/port-registry/claims.md` and passes
  `-DFOLD_TEST_PORT_BASE`, `-DFOLD_TEST_BROKER_BASE`, `-DFOLD_TEST_PORT_SLOTS` and a run directory of the worktree.

### P27 — an ignored file is not in the commit
- Rule: A file a test keeps in the repository (a golden file, a fixture's data) is checked with `git status --short --ignored <dir>` before its commit: the engine's `.gitignore` ignores `*.out` among others, and an ignored file passes in the author's worktree and is missing in every other one.
- Applies at: SKILL.md Build and run
- Case (2026-12-10, #697): 307 golden files of `unit_tests/fold/golden/` ended in `.out` (a tool's standard
  output) and were never committed; 58 commits of the branch passed in the author's worktree, and the work
  sessions that had branched from it would have failed every comparison of those files. Found only when
  `rg` did not list a golden file that was on disk. `golden/.gitignore` with `!*.out` keeps them.

### P28 — a mutant build that aborts leaves a core
- Retired rule (path tests retired, user 2026-12-20): A path-test session checks `/data/core` after every `tools/tla/mutant-paths` run and deletes the cores whose executable (`file <core>`, `execfn`) is a test binary of its own unit build: a mutant item that ends in an abort or a segmentation fault leaves one of about 3 GB per run.
- Applies at: SKILL.md TLA+ spec to unit test
- Case (2026-12-11, #703): the mutant runs of five specs left 100 cores of `test_fold_boundary_paths`, `test_csc_sessions_paths`,
  `test_fold_oom_paths` and the stream drivers in `/data/core` (195 GB apparent in the first 68), found by an `ls` hours
  later. Each was matched to `build_unit_optdebug/bin/` of the session's worktree before it was deleted with a
  script of literal `rm` lines.

### P29 — release makes a warning an error
- Rule: A test file is built on the release unit build before its ticket's gate: release compiles with `-Werror`, so a file that builds on optdebug can fail there; the CAS headers go last in a test that includes them, after `#undef FREE` and inside `#pragma GCC diagnostic ignored "-Wredundant-decls"`.
- Applies at: SKILL.md Build and run
- Case (2026-12-11, #703): `test_stream_ownership_paths.cpp` and `test_stream_boundary_paths.cpp` built and passed on
  optdebug and failed the first release unit build: `cas.h` and `page_buffer.h` both define `FREE`, a CAS header
  and `db.h` both declare `db_get_connect_status`, and the test repeated a declaration `session.h` has.

### P30 — a `|` in a ctest argument breaks the recipe
- Rule: Arguments of `just unit-test` carry no `|` and no parentheses (a whole fold run is `-L fold`), and a run whose log has no `tests passed` line ran nothing.
- Applies at: SKILL.md Build and run
- Case (2026-12-11, #703): `just unit-test optdebug -L 'fold|tla'` ended in `tla: command not found` (exit 127) after
  a build of several minutes; the script around it went on, restored its probe patch and reported no failed item.
  The log's missing `tests passed` line showed that ctest had not run.

### P31 — a library's std::string is not assigned in the test binary
- Rule: A struct of libcubrid with `std::string` members (`BOOT_CLIENT_CREDENTIAL`) is filled inside the library, through a bridge that takes `const char *`: assigned in the test binary, the member is freed with the binary's own empty-string storage and glibc aborts with `free(): invalid pointer`.
- Applies at: SKILL.md Build and run
- Case (2026-12-11, #703): the stream path driver set `credential.db_name` before `boot_resume_client ()` and aborted
  in `std::string::assign`; `bridge_ux_resume_client (client_type, db_name, db_user, program_name)` in
  `cas_execute.c` builds the credential in the library.

### P32 — a unit tree configured outside the recipe runs nothing
- Retired rule (path tests retired, user 2026-12-20; P40 carries the configure rule): A unit tree is configured again only through `just unit-build`, never by a bare `cmake <tree>`: the tla fixture items take `CUBRID` and `CUBRID_DATABASES` from the environment of the configure, so a configure from another shell points their database setup at another install; and a `tools/tla/mutant-paths` line counts only when the item ran (`NOTRUN` is a failure).
- Applies at: SKILL.md TLA+ spec to unit test
- Case (2026-12-11, #705): a new path file needs a configure before ctest lists its item. `cmake build_unit_optdebug`
  from the session's shell baked `CUBRID=/home/cubrid/CUBRID` into `tla_remote_setup_db`, the setup failed, every
  MasterAdopt item was `Not Run`, and `mutant-paths` printed `KILLED ... Failed` for all six mutants and
  `RESULT: OK`: nothing had run. Reconfigured with `just unit-build`, the same six were killed by "the code
  followed the mutant path to the end". `mutant-paths` now prints `NOTRUN` for a log with `No tests were found`,
  `Not Run` or `Failed test dependencies`, and the run fails.

### P33 — a kill by user or by name reaches other sessions' servers
- Rule: A process a test left behind is killed only as a descendant of the test's own pid (`ps --ppid <pid>`, the pid a `run_in_background` or `$!` gave), never by `pkill -u`, `pkill -x <name>` or a name pattern: every session of this user runs `cub_server`, `cub_pl` and `cub_master` under the same names, so a kill by user or name reaches their processes. It is the class of the CTP teardown incident (root `AGENTS.md`, CTP execution rule: `pkill cub` over `ps -u $USER`).
- Applies at: SKILL.md Build and run
- Case (2026-12-11, #705): a loop that reran one path under a time limit cleaned up after each run with
  `pkill -KILL -u cubrid -x cub_pl`, about five times; it killed whatever `cub_pl` other sessions had at that
  moment (ws-704, cbrd-28841 were told the time). The loop now kills `ps -o pid= --ppid <test pid>` only.

### P34 — two runs on one unit tree fail each other
- Rule: Before a unit run on a tree, no other run of the same tree or port slot is alive (`ps -u $USER -o pid,etime,args`, the tree's path): a selective run left in the background reruns on binaries rebuilt under it, and each fold binary's slot sweep kills the other's servers and namespace holders, so both report failures that are not the code's.
- Applies at: SKILL.md Build and run
- Case (2026-12-11, #705): a `just unit-select` started before a context break was still running after 54 minutes
  on `build_unit_optdebug`, which had been rebuilt three times since. A run of the 13 `test_fold_remote_admission`
  items failed at once (`createdb` status 137, `nsenter: cannot open /proc/<holder>/ns/net`): the other run's slot
  sweep had killed them. Stopped, the same 13 passed.

### P35 — a driver that leaks its transaction passes only with the double write buffer off
- Retired rule (path tests retired, user 2026-12-20; `just unit-build` copies the engine's conf): An in-process path driver ends a connection (rollback, `boot_unregister_client`) by whether the connection began, never by the error of its last request: a transaction left active at `xboot_shutdown_server` is aborted through `css_push_external_task`, which with no worker pool runs on the main thread and leaves the main entry `TS_FREE`, and only the checkpoint's double write buffer wait then asserts (`thread_prepare_suspension`). A unit install's conf is the engine's own `conf/cubrid.conf` (double write buffer on), which `just unit-build` installs and every incremental install keeps, so one commit gives one result; a value a test needs is appended in the recipe with a one-line reason, never the campaign conf, whose `double_write_buffer_size=0` hid this leak. (P35)
- Applies at: SKILL.md TLA+ spec to unit test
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
- Rule: A lane runs its unit items in parallel: it claims 4 consecutive port slots (`just port-claim` four times, `cubrid_port_id` base..base+3 with broker blocks base+100 k, which `port-claim`'s 20000 + 100 × index layout gives for consecutive ports), builds with `FOLD_PORT_SLOTS=4`, and runs `just unit-test` / `unit-select` at the default `UNIT_JOBS=8`; `ctest -j 1` and a single slot are only for reproducing one item, and an item that fails only under `-j` is fixed (its fixture, its lock or its timeout, #710), never run serially to pass.
- Applies at: Build and run
- Case (2026-12-12, #705): ws-705 ran its optdebug unit suite as `ctest -j 1` for 1 h 44 min, and lanes built with the default `FOLD_PORT_SLOTS=1`, so every fold item queued on one port-slot `RESOURCE_LOCK`; the tla items that failed under `-j` (shared `databases.txt`, the `model_path` uninstall race) were the reason, and #710 fixes them. The user: "근데 유닛테스트는 병렬 안됨?", then "응 병렬로 빠르게 진행되게해줘".
- Case (2026-12-13, #706): the final fold+tla run at -j 8 failed 1 of 1914, `tla_HaGateTrace.witness-trace-regrace_mc`, diverged at its `Leave` with the session thread still running from `drv.sess.loop_done` (the actor dump at 2.3 s): the driver waited `BLOCKS` (300 ms, the wait for a step that blocks) for a step that runs to a site (`ha.unreg.transited`, after the session's rollback and unregistration), and under the memory check and load the session's end took longer. 12 runs alone passed. Fixed in the driver (engine `d40e9f6915`): a step that reaches a site waits as long as any reached site, `BLOCKS` stays for the steps that block.
- Source: the user, to the orchestrator session

### P37 — a mutant build that was not built
- Retired rule (path tests retired, user 2026-12-20): A `tools/tla/mutant-paths` line counts only from a run whose build log shows the patched file compiled: ninja 1.8 here compares mtimes in whole seconds, so a patch applied (or reverted) in the second its object was built leaves the previous binary, and the item proves the previous mutant, or none; the tool now touches the patched files a second later after every apply and revert, and names the build log by spec directory and mutant (`mutant-<spec dir>.<Mutant>.build.log`), since mutants of one name live in several directories. (P37)
- Applies at: TLA-PATHS.md Files
- Case (2026-12-12, #708): ninja 1.8.2 on this host. In two `mutant-paths` runs over the five cub_master mutants of
  HaGroupImpl, a different mutant each time "SURVIVED" (no_restart and quit_as_ended, then no_restart and
  stop_from_job); `mutant-stop_from_job.build.log` had no line compiling `master_heartbeat.c`, and the item's log
  showed the stop request at UserStop, which that patch removes: the binary was the one before. A cached compile
  takes under a second, so apply, build, run and revert of one mutant fit in the second of the next. Applied by
  hand and built, quit_as_ended followed its path to the end (KILLED). Fixed in the tool (`fresh`: `sleep 1` and
  `touch` of the patch's files); the earlier `RESULT: OK` runs of U3 were run again.
- Case (2026-12-13, #711): the build log was `mutant-<Mutant>.build.log`, and `no_mutex`, `no_route`, `no_restore`
  and `volume_cache` are mutants of two or three spec directories each. In one sequential run of A7, U1, U2 and files,
  files' `no_mutex` overwrote U1's log, so U1 TdeKeys' `no_mutex` KILLED had no log left that showed `util_cs.c`
  compiled; the log now carries the spec directory, and U1 was run again.

### P38 — another spec's landing broke an earlier spec's mutant patch
- Retired rule (path tests retired, user 2026-12-20): Every `tools/tla/mutant-paths` run also checks that every other spec directory's `mutants/*.patch` still applies at the head (a `STALE` line each, `RESULT: FAILED`): a landing that changes a file an earlier spec's patch touches leaves that patch unappliable, and nobody runs that spec again; the landing that broke a patch regenerates it at its head (apply the patch without the conflicting hunk, `git diff`) before it lands. (P38)
- Applies at: TLA-PATHS.md Files
- Case (2026-12-12, #711): ReqEnd's `no_boundary.patch` and `no_end_wake.patch` (fork `81cd088a9f`) added
  `#include "fault_injection.h"` to `network_interface_cl.c`; FoldBoundary's path tests (`35c632bb63`, the next commit
  of #703) put the same include into the source, so from then on both patches failed `git apply` and three ReqEnd
  mutant items (`no-boundary`, `no-boundary-clear`, `no-end-wake`) proved nothing. The reqend `RESULT: OK` in its
  MAP.md was true when written (2026-12-11, at `81cd088a9f`): `mutant-paths` already counted `NOAPPLY` as a failure,
  but it ran only the landing spec's own patches. The #711 re-run found it (`RESULT: FAILED`, 3 `NOAPPLY`); the include
  hunk was dropped and the patches regenerated (fork `003921baf2`), after which all 136 `tla_paths` patches applied
  and reqend gave 9 of 9 KILLED. The tool now checks every other spec's patches first (`STALE`).
- Source: the orchestrator session, on the #711 report

### P39 — the coverage map ran one item at a time
- Rule: `WORKSPACE=<wt> just unit-map` runs `UNIT_JOBS` (8) items at a time as `ctest -j` keeps them apart (resource locks, `RUN_SERIAL`), each in a ctest of its own (`-FA .*`) whose processes write their counters under a `GCOV_PREFIX` of the item's own, a fixture's setup once before the items, after the setups of the fixtures it requires, and its cleanup once after them in the reverse order (what they executed counts for every item that requires the fixture, directly or through another fixture's setup), and `gcov -i` over each item's counters in a pool of `UNIT_JOBS` processes; the map file is `.git_ignored_dir/unit-map/<worktree>/<commit>.json` (lines executed per item and file, the item's seconds, the items that failed). Run item by item with gcov in the loop, gcov alone took about 32 s per item. (P39)
- Applies at: SELECT.md The map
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
- Rule: A unit tree is configured only through `just unit-build` (and `just unit-select` / `unit-map`, which call it): never a bare `cmake .` or `cmake -S/-B` in `build_unit_<mode>`. The recipe's environment (`CUBRID`, `CUBRID_DATABASES` and `PATH` of the unit install, the fold ports) is written into every ctest item when cmake runs, and every recipe that builds the tree (`unit-build`, `unit-select`) exports the same one; a bare cmake writes the shell's `CUBRID` instead, and the items' fixtures run another install's `cubrid` or none. After a CMakeLists change, rerun `just unit-build` (it reconfigures), or build one target with `ninja <target>` when the CMakeLists did not change. A `ninja` that a command outside the recipe runs re-runs cmake when a CMakeLists changed since the last configure, with that command's environment: no CMakeLists is edited while such a run is alive. (P40)
- Applies at: SKILL.md Build and run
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

### P41 — a hang that would not come back
- Retired rule (path tests retired, user 2026-12-20): A path test that hangs only now and then (an `_mc` item at its 60 s TIMEOUT in a loaded `-j 8` run, never alone) is diagnosed from the stacks every path test prints when it still runs after `MODEL_PATH_STACKS_AFTER` seconds (45; `unit_tests/common/model_path.hpp` has gdb print all its threads' backtraces into the item's output, which `just unit-test` shows on failure), not by rerunning it until it hangs again; `MODEL_PATH_STACKS_AFTER=1` shows the dump on any item. (P41)
- Applies at: TLA-PATHS.md Files
- Case (2026-12-13, #711/#710): `_mc` items of `test_ha_group_paths` (ApplyOwnerTrace failover-n2 in ws-705's release
  run, two CopyLogFdTrace items in ws-706's, ApplySlots witness-waited and HaGroupImpl witness-escalated once in
  ws-711's) ended at the 60 s TIMEOUT under loaded `-j 8` runs and passed alone in 1.5-6.6 s. ws-711 tried to catch
  one: 150 runs alone under a watchdog, 19 runs of the U3 label at `-j 8` (about 4800 items, 8 of them with six other
  tla labels running beside), one item pinned to one CPU: no hang. The items had run with no output kept. The path
  tests now dump their stacks at 45 s; on `FoldOom.mutant-cb-under-mutex`, whose planted defect hangs by design, the
  dump shows the thread waiting in `area_alloc:439` for the mutex it took in `area_alloc:454`. The next loaded release
  run caught one (`AutoSessionPaths.mutant-retry-after-claim_mc`): its main thread was in `boot_restart_server` ->
  `pl_server_wait_for_ready` -> `server_monitor_task::wait_for_ready`, a wait with no bound, after "PL server can not
  be started: Error occured while starting Java SP Server by CallStaticIntMethod()", the pl-monitor daemon retrying
  its connection. The PL server's socket is `$CUBRID_TMP/sp_<db>.sock`, and the items had the user's `CUBRID_TMP`:
  the cause was another lane's run of the same items (P42).
  Found on the way: a driver's destructor that posts to an actor after `uninstall ()` waited the post's whole 5 s
  timeout (the actor's park returned at once and counted nothing) while the actor spun on two mutexes; an actor now
  counts its finished commands and post () waits for its own (6.34 s -> 1.28 s for ApplyOwnerTrace failover-n2, 12.3 s
  -> 2.3 s for the StreamBoundary witnesses).
- Source: the orchestrator session, #710 reopened

### P42 — every lane's path items shared one socket directory
- Rule: An item that makes a socket named by its database (the PL server's `sp_<db>.sock`, the adoption socket `CUBRID_adopt_<db>` of the broker's dial and of csql's wire, cub_master's `CUBRID<port>`) gets a `CUBRID_TMP` of its own lane, the fold root's `tmp` (`fold_test_env.hpp`): the user's `CUBRID_TMP` is one directory for every lane, whose items use the same database names. (P42)
- Applies at: Build and run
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
- Rule: A rebase onto another lane's landing is proven only by a `just unit-build` whose exit code is 0 at the rebased head, checked before any item is read: a failed configure or link leaves the previous binaries and the previous item list, so ctest passes the old count. Two causes break that build without a textual conflict: a conflict at the end of a CMakeLists both sides appended to, where git keeps the shared closing line (`endforeach()`) once (diff the resolved file against the landed side: only your own lines may differ), and a signature your series changes that the landed tests declare with an `extern` of their own (a link error only; `rg -n '<function> \('` over `unit_tests` before the build). (P43)
- Applies at: SKILL.md Build and run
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

### P44 — a stopped run left the path databases behind
- Retired rule (path tests retired, user 2026-12-20): A unit run stopped before its end (`TaskStop`, Ctrl-C) leaves the `tla_paths` databases whose cleanup items never ran, some without the receipt their setup writes after `createdb`: the next run's `*_setup_db` items refuse them ("this fixture did not create it") and every item of those modules is `Not Run`. Before the next run, `cubrid deletedb <db>` each leftover with `CUBRID_DATABASES=<unit install>/databases/tla/<db>` and remove a half-made data directory by its literal path; a run whose `*_setup_db` items failed is never read as the change's result. (P44)
- Applies at: Build and run
- Case (2026-12-13, #713): ws-713 stopped its first fold+tla run (it had started on binaries older than the commit)
  with `TaskStop`. The next full run on the committed head failed `tla_so/sb/a5/a6/a7/u1/u2_setup_db` in 0.02 s
  each and left 295 items `Not Run`: `sopathsdb` and the others were still registered without a receipt, and
  `u2pathsdb` had only an empty `u2pathsdb_lgat` (its `createdb` was cut). After `cubrid deletedb` of the six and the
  removal of the seventh's data directory, the tla label ran 1537 of 1537.
- Source: ws-713

### P45 — a fold timeout with no trace
- Rule: A fold item that times out only under `-j` is diagnosed from the dump every fold binary prints when it still runs after `FOLD_TEST_STACKS_AFTER` seconds (50; `stacks_on_hang` in `fold_test_env.hpp`): the binary's children and every program of its slot's roots with their wchan, the stacks of the binary and its children, and 4 s later those of the roots' daemons, cub_server first, read with `set sysroot /` because an HA node runs in a namespace of its own; the daemons come last because gdb stops a process while it reads it, and a dump of every program at 50 s pushed loaded HA items, which pass in 48 s, to 53-59 s. A loop that hunts such a stall runs the binary itself on every slot with `FOLD_TEST_STACKS_AFTER` below the item's normal time plus a margin and a kill later than 60 s, and keeps the output of every slow run, not only of the failed ones. (P45)
- Applies at: Build and run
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
- Rule: A lane's first `just unit-select` finds a map only under `.git_ignored_dir/unit-map/<its own worktree>/`: a new worktree copies the newest map of an ancestor commit from another worktree's directory (`git merge-base --is-ancestor <map commit> <base>`) into its own before it selects; without one the recipe stops ("no unit map of an ancestor") and runs nothing. (P46)
- Applies at: Selective run
- Case (2026-12-13, #715): ws-715's `just unit-select 72b3a7f856 optdebug` on the new worktree `cas-fold-v2-715`
  ended at once with "no unit map of an ancestor of 72b3a7f856 in .git_ignored_dir/unit-map/cas-fold-v2-715". The map
  of `cas-fold-v2-706` at d40e9f6915, an ancestor, copied into the lane's directory made it select (1766 of 1864
  items, then a full run of 1948 for the CMakeLists change).
- Source: ws-715

### P47 — a unit tree with no modules
- Rule: A fold or exec lane builds its unit tree with the modules it runs (`just unit-build <mode> FOLD` or `EXEC`): no modules means `-DUNIT_TESTS=ON`, which also builds develop's own unit tests, and those have stopped it under `-Werror` (2026-12-13 `unit_tests/string_buffer/src/test_string_buffer.cpp:127`, `-Werror=format-security`; 2026-12-21 the release tree at `unit_tests/oos/test_oos_vacuum_retry_schedule.cpp:70`, `-Werror=attributes`). A module list turns `UNIT_TESTS` off in the cache of a tree configured with it, so the tree is reconfigured, not removed; an engine change every module executes gets its run of every module (P59) on the optdebug tree. (P47)
- Applies at: Build and run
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

### P48 — a mutant run under another build
- Retired rule (path tests retired, user 2026-12-20): A `tools/tla/mutant-paths` run patches the engine worktree's source: no other build of that worktree (the other mode's `just unit-build`, a gate build) runs while it is in flight, and a build that overlapped one is run again through `just unit-build` after it, whose incremental pass recompiles the files the tool touched on its revert; a run stopped before its end leaves its current mutant applied, which `git apply -R` of that `mutants/<Mutant>.patch` removes before anything else builds or runs. (P48)
- Applies at: TLA+ spec to unit test
- Case (2026-12-14, #720): ws-720 started `tools/tla/mutant-paths` (B3) on `build_unit_optdebug` and
  `just unit-build release` of the same worktree together; the release build ended with rc 0 while the tool had
  patches applied, so its objects of `src/broker/cas_*.c` could hold a mutant. An incremental `just unit-build` of
  both modes afterwards recompiled 105 (optdebug) and 209 (release) objects from the clean source. An earlier run of
  the tool stopped with `TaskStop` for a rebase left `reset_no_close.patch` applied (`git status`: three
  `src/broker/cas_*.c` modified); `git apply -R` of it cleaned the tree before the rebase.
- Source: ws-720

### P49 — a mutant left in the tree by a restore that kept the old time
- Rule: A mutant or a revert made by hand is undone with a command that gives the restored file a new modification time (`git apply -R`, `git checkout -- <file>`, or a `cp` without `-p` followed by `touch`), and the unit tree is rebuilt before any item runs: ninja rebuilds by time, so a source restored with `cp -p` keeps its older time, the mutant object stays newer than it, and every later run of that tree, a full gate run included, tests the mutant. (P49)
- Applies at: Proof of a fix
- Case (2026-12-14, #722): ws-722 proved candidate 3 (`netval_to_dbval`, one collation lookup per string bind)
  with a hand mutant: `cp -p` of `src/broker/cas_execute.c` to scratch, `sed` to `LANG_SYS_COLLATION`, rebuild, the
  four `test_fold_string_bind` items failed, then `cp -p` back. The file was restored but kept its older time, so the
  next `just unit-build optdebug` left the mutant `cas_execute.c.o` in place. The full fold+tla run of the committed
  head failed the same four items, with the mutant's output (the bind's collation `utf8_bin` after `SET NAMES utf8
  COLLATE utf8_en_ci`, then an iso88591 value with a utf8 collation that took the server down, -20004). The release
  unit tree, built afresh from the source, was not affected.
- Source: ws-722

### P50 — a long worktree name broke every tla path test at Init
- Retired rule (path tests retired, user 2026-12-20): A path test whose servers or stubs make an adoption socket takes its `CUBRID_TMP` from `tla_tmp::set_cubrid_tmp` (`unit_tests/tla_paths/tla_tmp.hpp`: `$HOME/fu/tla/<hash of its CUBRID_DATABASES>`, `-<pid>` added when its items run side by side with no `RESOURCE_LOCK`) and ends with `tla_tmp::remove`, never a directory under the unit install: the install's path grows with the worktree's name, and past the 108 bytes of `sun_path` `cubconn::adoption::start` fails before `socket ()` and every item diverges at step 1 (Init). On a fork base before `07240c2f7c` a worktree name longer than 15 characters still hits this, and a run whose tla items all diverge at Init is read as this, never as the change. (P50)
- Applies at: Build and run
- Case (2026-12-15, #733): ws-676 built fork `799d70c342` in a worktree `cas-fold-v2-676-base` to rerun #732 on the
  base. 186 of 2114 items failed; every `tla_*` one of the master-adopt binary (MasterAdopt, RemoteChannel,
  RemoteAdmit, AdmissionPush, HaGate, Handoff, AutoSession and their Trace and Paths items) diverged at step 1 (Init):
  "the adoption manager, the tool's port or the descriptor numbers could not be set up". strace showed no AF_UNIX
  `socket`; gdb at `adoption.cpp:2731` showed the socket path
  `/home/cubrid/optdebug/CUBRID-cas-fold-v2-676-base-unit/databases/tla/remotepathsdb/t/CUBRID_adopt_remotepathsdb`,
  112 bytes. The same items pass in `cas-fold-v2-676` (107 bytes).
- Case (2026-12-15, #733 fix): fork `07240c2f7c` moved the thirteen tests (the twelve above and
  `test_dispatch_paths`) to `tla_tmp.hpp`. In `cas-fold-v2-733-longlane` (24 characters) `-L tla` went from 134/1703
  failed (all master-adopt items) to 1703/1703. Two traps on the way: the broker leaves its `br_session_0` socket in
  `CUBRID_TMP`, so an `rmdir` at the end failed and one dispatch directory per item piled up under `~/fu/tla`
  (`remove` deletes the directory with its contents); and the 14 `tla_client_ThinCancel*` items hold no
  `RESOURCE_LOCK`, so with one directory per test one item's `remove` took another's socket (Init "the test's server
  could not be set up"): such a test takes `-<pid>`.
- Source: ws-676

### P51 — a regex of 1648 item names
- Rule: A list of items handed to ctest is `-I 0,0,0,<test numbers>` of the tree's own `ctest -N` order (the last line `unit-select` prints), never a `-R` alternation of names: ctest compiles `-R` into a cmsys regular expression of at most 32 KB, and about 800 item names overflow it.
- Applies at: Selective run, miss check
- Case (2026-12-15, #735): the new `unit-select` chose 1648 tla items for `4b26da6db1` (`model_path.hpp`, which every
  tla binary includes); `just unit-test optdebug -R '^(…)$'` with the 71 KB regex printed
  `RegularExpression::compile(): Expression too big.` and `No tests were found!!!`, and ran nothing. The old tool never
  got there only because such a change ended in exit 3. `-I 0,0,0,3,5,2000` runs exactly those numbers, and ctest adds
  the fixture items they require (`test_fold_no_leftovers`).
- Source: ws-735

### P52 — ctest sorts labels
- Rule: A label is read by its role, never by its place in the list: ctest sorts an item's `LABELS` alphabetically, so an item's bundle label can come before or after its module label; `unit-select` takes as an item's bundle the label fewest items carry.
- Applies at: Selective run
- Case (2026-12-15, #735): the first sample took an item's last label as its bundle; every tla item's last label was
  `tla`, and the tree of `819da9d09a` showed 46 bundles; read as the label fewest items carry, the tree of
  `07240c2f7c` has 75 (fold 45 test binaries, tla 30 spec directories).
- Source: ws-735


### P53 — a crash cub_master hid
- Rule: A fold root's conf has `auto_restart_server=no`, so a server that dies stays dead and the test's next request fails; the root also fails at its end on any record in its `log/coredump` (`er_print_crash_callstack`: server, CAS, csql, master, PL and the utilities write one), which catches a crash outside the server or after the last request; a binary whose tests crash a program on purpose sets `crashes_expected` on its root in `main`, and a test that kills the server on purpose starts it again itself.
- Applies at: Layers and fixtures (fold)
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

### P54 — a wire read after its request returned
- Retired rule (path tests retired, user 2026-12-20): A path test reads an engine object through a bridge only while the object lives: an object local to a request (`fn_csql_request`'s `csql_tool_wire wire`) is gone once its actor parks at `cmd.done`, so the driver reads the state it ended with (a destructor under `CUBRID_UNIT_TEST_ENABLED` keeps it on its thread, read through `inject`), never the pointer it took at the start; a `_mc` item that alone diverges on such a read is read as this first.
- Applies at: TLA+ spec to unit test (drivers)
- Case (2026-12-16, #743): `tla_ToolFiles.witness-torn-send_mc` and `tla_ToolFilesTrace.witness-trace-{killed,sendstop}_mc`
  diverged at every run with `mtx: code held, model free` (5/5 at `085838f56f`); `MODEL_PATH_TRACE=2` showed S at
  `cmd.done` at the diverging step: a torn frame or a dead tool ends the request with no reply, and the driver still
  `try_lock`ed the wire's mutex on the stack the request had left, which glibc's checked `free` (`MALLOC_CHECK_=3`) on
  the same thread overwrote; the plain items passed on stale bytes. With `bridge_csql_wire_end` the three `_mc` items
  passed 20/20, the 80 `CBRD-27430-files` items passed and the 10 ToolFiles mutants were still killed.
- Source: ws-743

### P55 — a develop static that is a process variable in the fold
- Rule: A develop merge into the fold runs `tools/fold-v2/statics-census.sh <pre-merge tree> <merge tree> <worktree> <develop ref>` on two optdebug trees and judges every line before landing: a NEW SHARED variable is safe only when nothing writes it after server boot or it is synchronized, a NEW TLS one ends each session as the thread began it or goes into `tls_Kept`, and an UNLISTED file goes into `test_fold_statics` SOURCES; develop's `CUB_THREAD_LOCAL` is empty, so a variable develop marks with it is a process variable in the fold until the merge makes it `thread_local` or the session's.
- Applies at: Selective run (develop merges of map #618)
- Case (2026-12-17, #746): the merge of develop `ac6dd56b81` brought `query_set_one_shot_plan_key`'s
  `static CUB_THREAD_LOCAL` `hash_text` and `one_shot_count` (query_cl.c, CBRD-26929): `.bss`, one buffer for every
  session thread that streams a LOB value read from a file; it was seen by `readelf` after the build, not by the
  merge. The census of the merge (fold tip `2496eb7a4c` tree against the merge tree) listed 22 NEW lines (11 SHARED, all
  written only at boot or synchronized; 11 TLS) and 0 UNLISTED of 125 client-only files. `test_fold_statics` checks
  the process variables of the SOURCES files only, so it misses a static in the client-only part of a file develop's
  server also compiles and a new client-only file no one adds to SOURCES.
- Source: ws-746

### P56 — a signal that ends csql and not its statement
- Rule: A fold test that holds statements to observe them (long `sleep`s) ends them itself with `cubrid killtran --kill-transaction-index` of the indexes `tranlist` shows for the statements' own user, or `KILL TRANSACTION`: a signal ends a `csql -c` process (it has no SIGINT handler) and leaves its statement running, and `--kill-user-name` matches the OS login, not the database user.
- Applies at: Timing-dependent cases
- Case (2026-12-17, #746): `FoldRequestSlot.SleepingStatementsHoldUpNobody` lost its wall-time bounds: six
  `select sleep(v+60)` are held until the test ends them. SIGINT to the six csql processes ended csql (only an
  interactive csql installs `signal_intr`, csql.c) and the server slept on, so the pool stayed above two slots for
  30 s; `killtran --kill-user-name=U_SLEEP --force` answered "There is not a transaction with the specified argument
  values." (`doesmatch_transaction` compares `login_name`). The indexes of `U_SLEEP` from `tranlist` with
  `--kill-transaction-index` passed 5/5 repeats of the item and its `_mc` twin.
- Source: ws-746

### P57 — the same macro line in 160 functions
- Rule: A macro line repeated in many functions, differing only in its arguments, counts as covered when an item executes the macro's body and a mechanical check shows every site's arguments are right; a changed function nothing calls is only reported.
- Applies at: Selective run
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
- Rule: A test that types into a program on a terminal of its own types once the terminal is in the mode the program reads it in (`tcgetattr` on the pty's master: ICANON off for a pager's key), not when the prompt shows, and ends its input (VEOF) once the program reads a line; a program prints its question before it switches the mode.
- Applies at: Timing-dependent cases
- Case (2026-12-17, #746): `FoldUtilWorkFlashback.SummaryOnTerminalWhoseInputEnds` fed `script(1)` its keys 2 s after
  the start and ended the input 2 s later, and failed once in a run of four items at once. The thin tool's pager
  (`util_thin_prompt`, util_cs.c) prints "press 'q' to quit ..." and then turns ICANON off: keys that came before were
  echoed as a line, not as `x-1^J`, and an end of input that came while a pager waited was read as a key. Waiting for
  `reads_keys ()` before the keys and for "Enter transaction id" before VEOF passed 5/5 repeats of the item and its
  `_mc` twin at -j4 with two builds running.
- Source: ws-746

### P59 — the whole unit suite rerun for every fix round of the final gate
- Rule: A fix round inside a map's final gate (a CI failure fixed, a review finding fixed) runs the selected items of its own commits (`just unit-select <last pushed head>`) and goes on to sync, push and `/run all`; the whole suite ran once when the gate started and is not run again per round.
- Applies at: When the whole suite runs
- Case (2026-12-20, #662): after `/run all` #8 went green, ws-662 committed two more fold fixes (`bf1922aa84`, `fe47f77128`), ran their targeted items (optdebug and release 97/97) and the memory check, and then started the whole fold+tla suite in both modes again, reading "at a map's final gate" as every commit of the gate. The user: "유닛테스트 왜 또 전체로 돌리고있냐; 빨리빨리진행안시켜?". The run was stopped and the lane went on to sync, push and `/run all`.
- Source: orchestrator

### P60 — a hand mutant the compiler removed
- Rule: A mutant made by hand to prove a test is one the compiler keeps — an allocation whose pointer escapes into a structure, a store through `volatile` — and a mutant that passes is first checked for having been compiled away (`objdump -d` of the function, or the same mutant in a form the compiler keeps) before the test is called blind: gcc removes `free (malloc (n))` and a store of the value just loaded from the same place.
- Applies at: Proof of a fix
- Case (2026-12-22, CBRD-28930): of five mutants of `src/query/exec`, `free (malloc (16))` in `qexec_ctx_reuse_reset ()`
  and `((ROW_SOURCE *) node)->spec_off = node->spec_off;` in the state binding passed `test_exec_lifecycle` and
  `test_exec_lifecycle_shared_plan`. As `ctx->legacy_xasl = malloc (16); free (ctx->legacy_xasl);` and a `volatile`
  store, the first failed `ReexecutionAllocatesNothing` (100 heap allocations for 0) and the second stopped the shared
  plan item with SIGSEGV on the plan mapped read-only.
- Source: cbrd-28930

### P61 — the first error of a process allocates
- Rule: A test that counts the allocations of code that may set an error runs that failing code once before it counts: the first `er_set` of a process reads the message catalog, the first of each error code can allocate once more, and the count is otherwise charged to the code under test.
- Applies at: Proof of a fix
- Case (2026-12-22, CBRD-28930): `PlanBlob.RejectsABadHeader`, the first test of `test_exec_plan_blob` whose plan the
  validator rejects, counted 10 heap allocations in `xasl_plan_validate ()`, which allocates nothing; the other 39
  rejections counted 0. One `er_set` in `main` after `er_init` made it 0.
- Case (2026-12-22, CBRD-28983): `test_exec_plan_link`, in a booted database, set `ER_GENERIC_ERROR` first and still
  counted 1 allocation kept after a refused `xasl_plan_link ()`, once for each of its two error codes; the second
  refusal with the same code kept 0.
- Source: cbrd-28930, cbrd-28983

### P62 — a test of a check that another check also answered
- Rule: A test of one check feeds an input that only that check refuses, proven by a mutant that removes that check alone: an input another check also refuses lets the mutant survive, and the test proves nothing about the check it names.
- Applies at: Proof of a fix
- Case (2026-12-22, CBRD-28931): `RowsetUnpack.LayoutThatDiffersIsRefused` fed a rowset (VARCHAR, INTEGER) a list
  (INTEGER, VARCHAR). The mutant that dropped the type and FIXED-kind checks of `ru_bind_layout ()` survived, because
  the SLICE-kind check refused the swap on its own. A rowset (BIGINT, VARCHAR) on the same list, the same kind with
  another type, failed under the mutant and is the case the type check needs.
- Source: cbrd-28931

### P63 — a parameter a test sets for itself
- Rule: A test that changes a system parameter for its own process sets it with `prm_set_<type>_value ()` and puts the old value back when it ends: `sysprm_set_force ()` stores a value that the next parameter load applies, so a read in the same process still returns the old one.
- Applies at: Layers and fixtures
- Case (2026-12-22, CBRD-28932): `MemBudgetDefaults.EachKindReadsItsParameter` set `max_hash_list_scan_size`,
  `max_agg_hash_size`, `sort_buffer_pages`, `temp_file_memory_size_in_pages` and `max_subquery_cache_size` with
  `sysprm_set_force ()`, which returned `NO_ERROR` for each, and `exec_mem_budget_default_bytes ()` still returned the
  defaults (8388608 for 5242880). `prm_set_bigint_value ()` / `prm_set_integer_value ()` changed them at once.
- Source: cbrd-28932

### P64 — a statement the test reads after executing it
- Rule: A test that reads a statement after it ran (its `xasl_id`, then what the plan cache keeps of it) executes it with `db_execute_and_keep_statement ()`: `db_execute_statement ()` frees the statement, and `session->statements[stmt - 1]` is gone when it returns.
- Applies at: Layers and fixtures
- Case (2026-12-22, CBRD-28984): `PlanMetaLegacy.AnswersAsTheStreamDoes` ran each statement with
  `db_execute_statement ()` and read `session->statements[stmt - 1]->xasl_id` to find its cache entry; the item died
  with SIGSEGV on that line (gdb, `test_exec_plan_meta.cpp:141`). With `db_execute_and_keep_statement ()` the
  statement and its `xasl_id` stay until `db_close_session ()`, and `xcache_find_sha1 ()` finds the entry.
- Source: cbrd-28984

### P65 — mutants "killed" by the runner
- Rule: A script that runs mutants runs the unchanged code through the same path first, and its kills count only when that control passes: a runner that breaks the test's own setup reports every mutant killed.
- Applies at: Proof of a fix
- Case (2026-12-22, CBRD-28962): mutants of `xasl_plan_compile.c` were compiled one TU at a time into a `.so` and put
  in front of `libcubridsa.so` with `LD_PRELOAD`, eight at a time in 20 s without touching the build tree. The first
  run reported 14 of 14 killed, and so were both controls: `ExecSaEnv` runs `cubrid createdb`, whose shell inherited
  `LD_PRELOAD`, so no test ran ("0 tests, listed below"). With a constructor in the `.so` that unsets `LD_PRELOAD` the
  controls passed and one mutant survived; it showed that a second domain rule in the code decided nothing.
- Source: cbrd-28962
