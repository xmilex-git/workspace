# Layers, fixtures and timing — what to copy

Read at develop `c5d82b8d42` (`unit_tests/oos`) and fork `cas-fold-v2` (`unit_tests/fold`, `unit_tests/tla_paths`,
local branches of #697 and #698 until they land). The benchmark behind this file:
`docs/research/unit-tests-oos-benchmark-2026-12-10.md`.

## Environments

| Environment | Header | Boots | Notes |
|---|---|---|---|
| `ServerEnv` | `oos/test_oos_common.hpp` | `db_restart ("unit_test", TRUE, "unittestdb")` in `SA_MODE`, `er_init (<prefix>, ER_NEVER_EXIT)` | checks the boot with `assert` (optdebug only, P2); `StopServer` removes the files the test created, commits, `db_shutdown` |
| `ServerModeEnv` | `oos/test_oos_server_common.hpp` | `boot_restart_server (thread_p, false, "unittestdb", ...)` in `SERVER_MODE`; vacuum and the daemons run | `er_init (NULL, ...)`: the default error log; a global `thread_p` |
| `SqlServerEnv` | `oos/sql/test_oos_sql_common.hpp` | the SA client with SQL (`db_execute`) | every `sql/` binary, `RUN_SERIAL TRUE` |
| none, forked child | `oos/test_oos_server_crash_recovery.cpp`, `oos/sql/test_oos_sql_crash_recovery.cpp` | each child boots its own database; the parent kills and restarts | owns an isolated database |
| `fold_test_env.hpp` | `fold/fold_test_env.hpp` (fork) | the installed `cubrid` programs on a CUBRID root of its own per binary | conf, var, log, tmp and databases real, the rest symlinks into the install; ports from the item's slot |
| `model_path.hpp` | `common/model_path.hpp` (fork) | nothing: engine objects built in-process, actor threads | the TLA+ path tests (`TLA-PATHS.md`) |

## Fixtures: OOS against fold

| | unit_tests/oos (develop) | unit_tests/fold (fork) |
|---|---|---|
| where the database lives | `$CUBRID_DATABASES` of the unit install | the binary's own root under `FOLD_TEST_RUN_DIR` |
| conf | `scripts/setup_unittestdb.sh` removes old fixture sections from `$CUBRID/conf/cubrid.conf`, backs it up, appends its section, restores the backup on exit | the root's own `conf/`, written by the environment; the install is never written |
| sharing | one `unittestdb` per run (`FIXTURES_SETUP OOS_DB`), reused if it exists; isolated databases `oosnologdb`, `oosrecoverydb`, `oosservercrashdb`, `oosserialdb` (4K pages), `oosformatdb`, `oosconcurdb` | one root per binary, created per run |
| what serializes | `RESOURCE_LOCK OOS_SHARED_UNITTESTDB` (SA), `RUN_SERIAL TRUE` (SERVER, sql/, and every fixture user: the loop at the end of `oos/CMakeLists.txt`), `OOS_DATABASES_REGISTRY` around `databases.txt` | `RESOURCE_LOCK fold_port_slot_<n>`: as many items at once as port slots |
| cleanup | `cleanup_*` scripts stop and delete only databases their setup created (a receipt file) | the root is the run's; nothing outside it is touched |
| memory check | not built in | an `_mc` twin per item |

A new module that needs a server or installed programs follows fold; one that boots an in-process server follows
OOS's environments but keeps its databases in a root of its own when it changes conf.

## CMake patterns

- OOS: `SA_MODE_TESTS` / `SERVER_MODE_TESTS` lists with a `foreach` that only creates executables; registration is
  separate (`add_test`, then `set_tests_properties` with the fixture and `TIMEOUT`); `sql/` globs
  `test_oos_sql_*.cpp`. One binary is split into several items with `--gtest_filter` lists built by
  `string(CONCAT ...)` (`test_oos_real_vacuum_*`, `test_oos_update_reuse_*`, `test_oos_workspace_*`,
  `test_oos_sql_deferred_write_*`).
- `cmake_language(DEFER CALL oos_check_test_timeouts)`: any item without a TIMEOUT from 1 to 60 stops configure.
- `set_property(TEST ${oos_tests} APPEND PROPERTY ENVIRONMENT "CUBRID_CALL_STACK_DUMP_ON_ERROR=no" ...)`: no call
  stack dumps in the logs.
- fold: `fold_binary (<name> [CCI])` and `fold_item (<item> <binary> <timeout> <filter>)` which also registers
  `<item>_mc` and assigns the port slot round-robin.
- tla_paths: `tla_path_items (<binary> <spec dir>)`.

## Timing patterns (code)

- Hold an interleaving point: a function-pointer hook in the engine (`static std::atomic<void (*) (THREAD_ENTRY *)>
  oos_Test_reclaim_postpone_hook`, set by `oos_test_set_reclaim_postpone_hook ()`), the test's hook waits on a
  condition variable until the test releases it; or `UNIT_TEST_STEP` sites with `model_path::scheduler`.
- Parameters by environment: `ENVIRONMENT "CUBRID_PAGE_LATCH_TIMEOUT_IN_MSECS=2000;CUBRID_FAULT_INJECTION_IDS=800000;CUBRID_VACUUM_WORKER_COUNT=1"`
  (`test_oos_real_vacuum_latch_timeout`). Fault injection works only in debug and optdebug (`FI_TEST` is compiled
  out under `NDEBUG`).
- Poll until a deadline, `test_oos_real_vacuum_server.cpp`: `wait_for_vacuum (pred, timeout_sec)` checks every
  100 ms; an expected non-event is checked by a short poll that must stay false (`drained_early = wait_for_vacuum
  (..., 3)` then `EXPECT_FALSE`).
- A crash: fork, the child boots and is killed (`SIGKILL`) at the point under test, the next child restarts and
  checks recovery.
- Python drivers are used only where many client sessions must run at once (`scripts/test_oos_concurrent_insert.py`,
  8 sessions × 1500 rows, run as 3 rounds); new tests drive sessions from C++ threads or the CCI driver
  (`fold_test_cci.hpp`).
