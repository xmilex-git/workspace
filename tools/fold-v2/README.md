# fold-v2 — non-unit helpers of the CAS fold re-port (CBRD-27430, map #618)

All functional, memory-check and TLA+ path verification of the CAS fold re-port lives in the
engine fork's GoogleTest suites (`unit_tests/fold/` and `unit_tests/tla_paths/`, run through
`just unit-build` / `just unit-test` / `just unit-select` per `.agents/skills/cubrid-unit-test/SKILL.md`).
After a pre-landing rebase, run `WORKSPACE=<wt> just gate-plan <old-base> <new-base>` to decide
what to rerun vs reuse; for TLA+ specs, run `tools/tla/tla-check <dir>` during iteration
(intermediate mode + per-cfg cache) and `tools/tla/tla-check --final <dir>` once before landing.

The legacy shell harness under `tools/fold-v2/harness/` was retired by
[workspace #739](https://github.com/xmilex-git/workspace/issues/739); `just hygiene-check` fails
if any file is added there. Only tooling that cannot be a `UNIT_TESTS` GoogleTest item stays here:

- `perf/` — release-build benchmark runners for `perf-node0/1` (`cubrid-perf-server`; `UNIT_TESTS`
  builds compile `CUBRID_UNIT_TEST_ENABLED` hooks and cannot be timed). Every script sets a
  per-run `CUBRID_TMP` outside `/tmp`:
  - `perf/ycsb-node.sh` — YCSB workload C/A runner (`#662` final gate).
  - `perf/tpcc-node.sh` — BenchmarkSQL TPC-C runner (`#662` / `#727`).
  - `perf/u2-perf-round.sh` — 5M-row `loaddb`/`unloaddb` timing round (`#668`).
- `memhdr.sh <worktree> [base ref]` and `add_wrapper.py <worktree> <file>...` — CI
  `memory-monitor-check` static source linter/fixer (`#662`).
- `stdio-census.sh <build tree> [<path regex>]` — every write of the server library to its own
  stdout or stderr (relocations to stdout, stderr, printf, vprintf, puts, putchar, perror) with
  file:line and function; `unit_tests/fold/test_fold_statics.cpp` `FoldToolConsole` keeps the
  utilities' files at zero.
- `statics-census.sh <base tree> <new tree> [<worktree> <develop ref>]` — the process and TLS variables a change (a
  develop merge) adds to the server library, object by object, and the client-only files of develop that
  `test_fold_statics` SOURCES does not list (`cubrid-unit-test` P55).
- `recover/` — archival transcript replay scripts from the 2026-11-24 scratch recovery
  (`extract.py`, `replay.py`, `diverge.py`, `audit.py`).
