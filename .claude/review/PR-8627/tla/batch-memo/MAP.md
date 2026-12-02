# BatchMemoCode — TLA+ Review Model & Trace Validation (PR #8627 / CBRD-28032)

Target: `CUBRID/cubrid#8627` HEAD `772b4695b3fd01f0ef9de45e75a0c47b37f40a5d`
Code under review:
- `src/query/query_executor.c:13203-13386, 13510-13649, 14132-14360`
- `src/query/memoize.cpp:610-800`
- `src/query/memoize.hpp:85-100`

## Refinement Map

| Spec variable / action | Engine state / site (`772b4695b3`) |
|---|---|
| `heldCnt`, `heldOuter`, `heldFirst`, `heldLast` | `sq->b.n_rows`, `sq->b.rows[i]` (`key_first`, `key_last`) |
| `seen` | `sq->b.seen` (`qexec_nl_batch_seen`, `query_executor.c:12923-12972`) |
| `closePending`, `closeNow` | `sq->close_pending` (L14272), `sq->close_now` (L13211, L13364) |
| `early`, `flush`, `skip`, `taint` | `sq->early`, `sq->b.flush`, `sq->b.skip > 0` (L14355), `sq->taint` |
| `memoCnt[k]` | `xasl->memoize_storage->m_key_value_map.count(key)` (`std::unordered_multimap`) |
| `Arrive` | `qexec_execute_scan_row` L13203-13213 (checks `sq->b.n_rows > 0`, `seen`, `has_key()`) |
| `MemoHit` / `MemoMiss` | `qexec_execute_scan_row` L13216-13231 (`qexec_execute_nljoin_with_memoize`) |
| `ReplayBegin` / `ReplayStep` / `ReplayEnd` | `qexec_execute_scan_row` L13267-13332 + `qexec_sq_batch_close` / `qexec_sq_batch_end` (L13309 ignores `begin_key()`) |
| `ScanHold` / `ScanLive` | `qexec_sq_batch_add` L14132-14278 + L13523-13539 (row 0 not inserted into `sq->b.seen` in `Mode = "code"`) |
| `ScanEnd` | `qexec_execute_scan_row` L13353-13386 |

## Claim

| Id | Property | Source |
|---|---|---|
| C1 | `NoDuplicateMemo`: `\A k \in Keys : memoCnt[k] <= 1` (each key stored at most once in `m_key_value_map`) | `memoize.cpp:764` (`put` into `unordered_multimap`), `query_executor.c:13309` |
| C2 | `NoExtra /\ ExactEmit`: every outer row emits exactly `fan[key[o]]` inner rows | SQL nested-loop join equivalence (PR #8627 BatchMemo C1) |
| C3 | `InOrder`: `~badOrder` (emitted rows preserve outer-row order) | PR #8627 BatchMemo C3 (`ORDER` preservation) |
| C4 | `SameHits`: `phase = "done" => hits = RefHits` (memoize hits match row-at-a-time join) | PR #8627 BatchMemo C11 (`SameHits`) |

## Mutants

| Mutant cfg | Fault injected | Claim killed |
|---|---|---|
| `BatchMemoCode.mutant-no_seen_ignore_bk.cfg` | Omit row-0 `seen` insert and ignore `begin_key()` at L13309 (exact PR #8627 bug) | C1 (`NoDuplicateMemo`), C2 (`NoExtra`) |
| `BatchMemoCode.mutant-no_end_flush.cfg` | Skip end-of-outer flush (`ReplayBegin` at `next > N`) | C2 (`ExactEmit`) |
| `BatchMemoCode.mutant-no_has_key.cfg` | Drop `memoize_storage->has_key()` check in `Arrive` (L13205) | C3 (`InOrder`) |
| `BatchMemoCode.mutant-no_seen_init.cfg` | Omit row-0 `seen` insert while checking `begin_key()` at L13309 | C4 (`SameHits`) |

## Trace Validation

- Instrumented scratch build: `772b4695b3` + add-only `TLATRACE` logger (`scratch/pr8627/tla_instr.diff`, gated by `CUBRID_TLA_TRACE_BM`)
- Binary fingerprint: `libcubrid.so.11.5` sha256 `3e60d8114a678e9dd5dff89267c6e4fa31eacd15621ea892211357f9982a5706`
- Recorded traces (`BatchMemoCodeTraceData.tla`):
  - `TraceClean` (27 events, `s5cl` outer keys `<<1,2,3,1,2>>`, `count(*)=5`): accepted by `Mode = "fixed"` (`BatchMemoCodeTrace.witness-trace-clean.cfg`).
  - `TraceBug` (47 events, `s5c` outer keys `<<1,1,2,2,3,3,1,2,3,1>>`, `count(*)=12` instead of `10`, `MemoPut cnt=2` at seq 13): accepted by `Mode = "code"` (`BatchMemoCodeTrace.witness-trace-bug-code.cfg`) and rejected by `Mode = "fixed"` (`BatchMemoCodeTrace.reject-bug-on-fixed.cfg`).
  - `CorruptClean` (forged `MemoPut cnt=2` at event 9): rejected by `Mode = "code"` (`BatchMemoCodeTrace.reject-corrupt.cfg`).

## Result Record

Run dir: `/home/cubrid/dev/workspace/.git_ignored_dir/scratch/tla/batch-memo-20261125-163013-771664`
Command: `tools/tla/tla-check /home/cubrid/dev/workspace/.claude/review/PR-8627/tla/batch-memo`

| Config | Expect | Got | States / Depth / Time | Notes |
|---|---|---|---|---|
| `BatchMemoCode.cfg` (`Mode="code"`) | pass | **violation `NoDuplicateMemo`** | 350 / 344 / d=11 / 1s | Intentional failure proving PR #8627 bug (`cubrid-tla` P9) |
| `BatchMemoCode.fixed.cfg` | pass | pass | 1744 / 1506 / d=23 / 1s | Zero dead expressions |
| `BatchMemoCode.scale-fixed.cfg` | pass | pass | 4290 / 3766 / d=26 / 2s | `N=4, K=2, F=2, Cap=2`, zero dead expressions |
| `BatchMemoCode.apalache-ind.cfg` | pass | pass | Apalache 0.62.4 / 18s | `IndInv` inductive (`--cinit=CInit --length=1`) |
| `BatchMemoCode.mutant-no_seen_ignore_bk.cfg` | violation `NoDuplicateMemo` | violation `NoDuplicateMemo` | 350 / 344 / d=11 / 2s | Kills C1, C2 |
| `BatchMemoCode.mutant-no_end_flush.cfg` | violation `ExactEmit` | violation `ExactEmit` | 571 / 493 / d=16 / 1s | Kills C2 |
| `BatchMemoCode.mutant-no_has_key.cfg` | violation `InOrder` | violation `InOrder` | 622 / 548 / d=18 / 1s | Kills C3 |
| `BatchMemoCode.mutant-no_seen_init.cfg` | violation `SameHits` | violation `SameHits` | 567 / 551 / d=15 / 1s | Kills C4 |
| `BatchMemoCode.witness-hit.cfg` | violation `NotHit` | violation `NotHit` | 296 / 288 / d=9 / 1s | Reaches memoize hit path |
| `BatchMemoCode.witness-skip-live.cfg` | violation `NotSkipLive` | violation `NotSkipLive` | 383 / 363 / d=11 / 1s | Reaches warm-buffer `skip` live path |
| `BatchMemoCodeTrace.witness-trace-bug-code.cfg` | violation `TraceNotDone` | violation `TraceNotDone` | 48 / 48 / d=48 / 2s | Accepts all 47 real events of buggy `s5c` run under `Mode="code"` |
| `BatchMemoCodeTrace.witness-trace-clean.cfg` | violation `TraceNotDone` | violation `TraceNotDone` | 28 / 28 / d=28 / 1s | Accepts all 27 real events of clean `s5cl` run under `Mode="fixed"` |
| `BatchMemoCodeTrace.reject-bug-on-fixed.cfg` | pass | pass | 5 / 5 / d=5 / 1s | Rejects real buggy trace at event 5 (`OuterCheck key=1 early=0`) |
| `BatchMemoCodeTrace.reject-corrupt.cfg` | pass | pass | 9 / 9 / d=9 / 1s | Rejects forged `MemoPut cnt=2` at event 9 |
