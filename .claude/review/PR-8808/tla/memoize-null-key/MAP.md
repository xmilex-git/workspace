# MemoizeNullKey — TLA+ Verification Map (PR #8808 commits 4 & 5 / CBRD-28032)

## Claim

PR #8808 commits 4 (`bc7107e361`) and 5 (`b59b870bf8`, `src/query/memoize.cpp`, `src/query/memoize.hpp`, `src/query/query_executor.c`) add a NULL first-key-value fast path in `memoize::storage::get()` / `storage::has_key()`, exclude `use_iss != 0` from batch reads via `batch->pass`, and check `join_null` before calling `memoize_storage->has_key()` in `qexec_nl_batch_add()`:

| ID | Claim | Invariants | Code source |
|---|---|---|---|
| C1 | Exact join row-count and error equivalence with unoptimized baseline across INNER / OUTER / SEMI / ANTI and `r_key` / `r_range` / `midx_key` / `midx_range` / `iss` / `keylist` | `ResultMatchesRef`, `ErrorMatchesRef` | `memoize.cpp:492-525, 652-750`, `query_executor.c:13220-13358, 14243-14526` |
| C2 | `null_ends_scan()` enables `m_null_ends` only on eligible inner/semi/anti index scans (never OUTER, ISS, 1-col `R_RANGE`, or `key_cnt != 1`), and `storage::get()` clears `has_range = false` + `key_changed = false` so ANTIJOIN re-entry never double-emits | `EligibilitySafe`, `AntiReentrySafe` | `memoize.cpp:492-525, 654-668, 728-749`, `query_executor.c:13247-13261, 14408-14522` |
| C3 | The first NULL row still goes through lookup/scan/store before setting `m_null_ended`, and subsequent NULL rows (including multi-column distinct `k2` and `insert_stopped = true`) answer `ENDED` in `get()` and `true` in `has_key()`, preserving `sq_batch` early-flush order | `FirstNullScanned`, `HasKeyConsistent`, `SqOrderSafe` | `memoize.cpp:654-668, 752-780, 903-935`, `query_executor.c:14231-14241` |
| C4 | Commit 4: `batch->pass` is `true` for `use_iss != 0` and `qexec_nl_batch_add()` checks `join_null` before calling `has_key()` | `IssPassSafe`, `NoWastedHasKeyOnJoinNull` | `query_executor.c:13598-13600, 14022-14025` |

## Refinement Map (`b59b870bf826c519034ca46c04eec98474bc1d5b`)

| Model state / action | Engine code |
|---|---|
| `joinMode`, `scanShape` | `spec->single_fetch`, `XASL_NL_SEMIJOIN`/`XASL_NL_ANTIJOIN`, `spec->indexptr->{range_type, use_iss, key_info}` |
| `nullEnds` (`CodeNullEnds`) | `memoize::null_ends_scan (xasl)` (`src/query/memoize.cpp:492-525`) |
| `nullEnded` | `storage::m_null_ended` (`src/query/memoize.hpp:173`, `memoize.cpp:656-667`) |
| `batchPass` (`CodeBatchPass`) | `batch->pass` in `qexec_nl_batch_arm ()` (`src/query/query_executor.c:13598-13600`) |
| `keyChanged`, `hasRange`, `singleFetched` | `storage::{key_changed, has_range}`, `spec->s_id.single_fetched` |
| `insertStopped`, `disabled`, `map`, `mapSize` | `storage::{insert_stopped, disabled, m_key_value_map}` |
| `sqHeld` | `sq->b.n_rows` in `qexec_execute_scan_row_body ()` (`query_executor.c:14231-14241`) |
| `StepBatchAdd` | `qexec_nl_batch_add ()` (`query_executor.c:14022-14025`) + `sq_batch` `has_key()` check (`L14231-14241`) |
| `StepMemoGetNullFast` | `storage::get ()` fast path (`memoize.cpp:654-665`) + `qexec_execute_nljoin_with_memoize ()` (`query_executor.c:13234-13262`) |
| `StepMemoGetNormal` | `storage::get ()` first-null + map lookup (`memoize.cpp:667-726`) + real scan + `put ()` / `put_nullptr ()` |
| `StepReenterAnti` | ANTIJOIN re-entry (`query_executor.c:14244-14258, 14380-14522`, `memoize.cpp:728-749`) |

## Fault Table

| Fault class | Modeled? | Handling / Justification |
|---|---|---|
| Join mode & scan shape eligibility (`outer`, `iss`, 1-col `r_range`, `keylist`, `midx_key`, `midx_range`, `r_key`) | Yes | Exhaustive nondeterministic choice over `JoinModes x ScanShapes` |
| 1-col `R_RANGE` 2nd-bound error (`key2` evaluated before NULL `key1`) | Yes | `key2Err` on `r_range`, `RefRowError`, `ErrorMatchesRef` |
| ANTIJOIN cached-match stale `has_range` (CBRD-27465) | Yes | `StepMemoGetNormal` sets `hasRange' = TRUE` on ANTI cached match; `StepReenterAnti` double-emits if `hasRange = TRUE` |
| Memory budget / `insert_stopped` / multi-column distinct `k2` | Yes | `Budget`, `insertStopped`, `K2Vals = 1..K2Max` |
| `sq_batch` early-flush ordering (`has_key()` vs `get()`) | Yes | `useSq`, `sqHeld`, `HasKeyFor`, `SqOrderSafe` |
| Parallel scan workers (`px_scan_task`) | Abstracted | Each worker allocates its own `memoize_storage` (`px_scan_task.cpp:433`); stats merged at worker join (`xasl_iteration.cpp:251`) |
| Partitioned inner (`ACCESS_SPEC_FLAG_PRUNE_PER_ROW`) | Static + runtime | `partition_prune_spec_for_row()` clears coercion errors (`er_clear()`) and skips non-const `TYPE_INARITH`; verified BASE vs HEAD CS differential (0 diffs) |
| Crash / recovery / vacuum | N/A | Read-only in-memory query execution cache |

## Mutants

| Mutant cfg | Claim killed | Expected violation | Fault injected |
|---|---|---|---|
| `MemoizeNullKey.mutant-allow-outer.cfg` | C1/C2 | `ResultMatchesRef` | `null_ends_scan` permits `QPROC_NO_SINGLE_OUTER` |
| `MemoizeNullKey.mutant-allow-iss.cfg` | C1/C2 | `ResultMatchesRef` | `null_ends_scan` permits `use_iss != 0` |
| `MemoizeNullKey.mutant-allow-rrange.cfg` | C1/C2 | `ErrorMatchesRef` | `null_ends_scan` permits 1-col scalar `R_RANGE` |
| `MemoizeNullKey.mutant-keep-has-range.cfg` | C2 | `AntiReentrySafe` | `storage::get()` fast path forgets `has_range = false` (`N=4, Budget=2`) |
| `MemoizeNullKey.mutant-skip-first-null.cfg` | C3 | `FirstNullScanned` | `m_null_ended` starts `TRUE` before first NULL row |
| `MemoizeNullKey.mutant-haskey-ignores-null.cfg` | C3 | `SqOrderSafe` | `storage::has_key()` omits `m_null_ended` check |
| `MemoizeNullKey.mutant-haskey-before-joinnull.cfg` | C4 | `NoWastedHasKeyOnJoinNull` | `qexec_nl_batch_add()` calls `has_key()` before `join_null` |
| `MemoizeNullKey.mutant-iss-not-pass.cfg` | C4 | `IssPassSafe` | `qexec_nl_batch_arm()` omits `use_iss != 0` from `batch->pass` |

## Witnesses

- `MemoizeNullKey.witness-null-fast-multicol.cfg` (`NotNullFastMultiCol`)
- `MemoizeNullKey.witness-anti-reentry.cfg` (`NotAntiReentry`)
- `MemoizeNullKey.witness-stopped-null-fast.cfg` (`NotStoppedNullFast`)
- `MemoizeNullKey.witness-sq-early-flush.cfg` (`NotSqEarlyFlush`)
- `MemoizeNullKey.witness-iss-pass.cfg` (`NotIssPass`)
- `MemoizeNullKey.witness-joinnull-skip.cfg` (`NotJoinNullSkip`)
- `MemoizeNullKey.witness-rrange-err.cfg` (`NotRRangeErr`)

## Trace validation

Recorded on an add-only instrumented optdebug build (`git diff | grep -E '^-[^-]'` empty, `cubrid-tla` P78) of exact PR #8808 HEAD `b59b870bf826c519034ca46c04eec98474bc1d5b` (`libcubrid.so.11.5` sha256 `3e7adecfb168603170b87400e3c054ea8bcb6901bedcd01fed58e1c56462a2c9`), CS mode on claimed port `1708` (`data_buffer_size=512M`):

- Accepted live witnesses (`MemoizeNullKeyTrace.tla`):
  - `MemoizeNullKeyTrace.witness-trace-null-multicol.cfg` (`RunNullMultiCol`, 28 events): 2-col `F_MIDXKEY` (`mkeys=2, midx=1, null_ends=1`), `MemoGetNullFirst` -> `MemoGetMap(miss)` -> `MemoPutNull` -> 9x `MemoGetNullFast` across distinct `k2`.
  - `MemoizeNullKeyTrace.witness-trace-anti-reentry.cfg` (`RunAntiReentry`, 20 events): ANTIJOIN (`sf=1, anti=1, null_ends=1`), cached match `MemoGetMap(res=2)` followed immediately by `MemoGetNullFast` (10x).
  - `MemoizeNullKeyTrace.witness-trace-haskey-stopped.cfg` (`RunHasKeyStopped`, 115 events): `memoize_memory_limit=4K` hitting `ins_stop=1` with 49x `MemoGetNullFast` and 8x `MemoHasKeyNullFast`.
  - `MemoizeNullKeyTrace.witness-trace-excl-outer.cfg` (`RunExclOuter`, 20 events): `LEFT OUTER JOIN` (`sf=3 -> null_ends=0`), all lookups via `MemoGetMap`.
  - `MemoizeNullKeyTrace.witness-trace-excl-rrange.cfg` (`RunExclRRange`, 13 events): 1-col non-`R_KEY` range (`midx=0, rtype=4 -> null_ends=0`), all lookups via `MemoGetMap`.
- Rejected corrupted runs (re-numbered `seq` per P85):
  - `MemoizeNullKeyTrace.reject-outer-null-ends.cfg` (`BadOuterNullEnds`): `MemoInit` with `null_ends=1` on `sf=3` (`QPROC_NO_SINGLE_OUTER`).
  - `MemoizeNullKeyTrace.reject-fast-before-first.cfg` (`BadFastBeforeFirst`): `MemoGetNullFast` fires with `MemoGetNullFirst` dropped.
  - `MemoizeNullKeyTrace.reject-map-after-null-ended.cfg` (`BadMapAfterNullEnded`): `MemoGetMap` with `null_val=1, null_ended=1` after first NULL already completed.

## Dead expressions

All lines flagged by TLC `-coverage` under `Mutant = "none"` are the CBRD-27465 mutant-only branch in `StepReenterAnti`:

- `MemoizeNullKey.tla:341`, `MemoizeNullKey.tla:342`, `MemoizeNullKey.tla:343`: `IF hasRange THEN` double-emit fault branch in `StepReenterAnti`, reachable only under `mutant-keep-has-range` (`Mutant = "keep_has_range"`).

## Result record

- Run command: `tools/tla/tla-check /home/cubrid/dev/workspace/.claude/review/PR-8808/tla/memoize-null-key`
- Run dir: `/home/cubrid/dev/workspace/.git_ignored_dir/scratch/tla/memoize-null-key-20261128-125457-3417627`
- Toolchain: `/nix/store/mcnrlar201f0kiwhaz2d8pfxhbl6h3zb-tla-tools` (TLC 2.18, Apalache 0.62.4)
- Spec sha256:
  - `MemoizeNullKey.tla`: `bd967085f226cf6f5913c6e02639a017ba80cc89ef257eb9227103512070a29e`
  - `MemoizeNullKeyTrace.tla`: `0b88983feed0a9e527bd6ae3f92ce45f11a6bae09b0669bebf0b3b3c3cce2450`
  - `MemoizeNullKeyTraceData.tla`: `4a2d67d4e0d18d81fe2156c3833450b4f352b116ba85337e18c3f3c8c43f3867`
- Summary: 26/26 cfgs PASS — `MemoizeNullKey` (158,732 / 141,452 distinct states, depth 11, 10s), `scale-1` (1,159,564 / 1,055,884 distinct states, depth 14, 42s), `apalache-indinv` (PASS, 10s), 8/8 mutants PASS, 7/7 witnesses PASS, 5/5 live trace witnesses PASS (28 + 20 + 115 + 20 + 13 events), 3/3 corrupted trace rejects PASS.
- Final line: `RESULT: OK`
