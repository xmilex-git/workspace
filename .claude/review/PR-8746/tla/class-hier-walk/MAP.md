# ClassHierWalk TLA+ Verification Map (CUBRID/cubrid#8746 / CBRD-28215)

Models per-outer-row scanning over a multi-class `ACCESS_SPEC_TYPE` hierarchy (`ALL superclass`) in nested-loop `SEMI`, `ANTI`, and `FOLLOWING` joins, including `S_INDX_SCAN` state (`key_limit_upper`, `indx_cov`, `bt_scan`) across `qexec_reset_sa_inner_scan_block`, `qexec_execute_scan`, and `qexec_next_scan_block`.

## Claims

| ID | Invariant | Statement |
|---|---|---|
| C1 | `InvNoIndexAssert` | No `S_INDX_SCAN` assertion abort or list-file reuse failure (`indx_cov` closed list append or `btree_range_scan_resume` cleared `cur_key`). |
| C2 | `InvOutputExact` | Every completed outer row produces the exact `SEMI`, `ANTI`, or `FOLLOWING` relational result across all non-empty classes in the hierarchy. |
| C3 | `InvNoDupEmit` | No duplicate row emission for `SEMI`, surviving `ANTI` outer rows, or `FOLLOWING` `(row, class)` pairs (including re-entry and memo replay). |
| C4 | `InvMemoSound` | Every cached `memo[k]` entry reflects the combined result across all classes (boolean match for `SEMI`/`ANTI`, full class set for `FOLLOWING`). |
| C5 | `InvReentryIdempotent` | Re-entry on an active outer row never alters correctness or emits an un-matched tuple. |
| C6 | `InvClassOrderAndEmptySkip` | At most one class spec has `status = "STARTED"`, classes with `hasHeap[c] = FALSE` (`HFID_IS_NULL`) remain `"UNSTARTED"`, and `currSpec` never precedes `firstSpec`. |

## Refinement map

PR head inspected: `debc9b9061014ab5403be9a23c4a94ee282d53bc` (Round 2; Round 1 was `9cf692a080bc9cc5ee4fa1b927c1fe3eec0162a3`)

| Spec variable / action | C symbol / file / line |
|---|---|
| `currSpec`, `hasHeap`, `firstSpec` | `xasl->curr_spec`, `QEXEC_EMPTY_ACCESS_SPEC_SCAN` (`src/query/query_executor.c:165-167, 12260-12265`) |
| `QEXEC_IS_CLASS_HIERARCHY_INNER` | `xasl->spec_list != NULL && xasl->spec_list->next != NULL` (`src/query/query_executor.c:180-181`) |
| `OpenScan` | `qexec_open_scan` (`src/query/query_executor.c:11063`) -> `qexec_next_scan_block` (`11747-11842`) |
| Start-class index reset (`debc9b906`) | `qexec_start_class_spec_scan` (`src/query/query_executor.c:11712-11731`), called at `11838` and `11883`: calls `scan_start_scan` then `scan_reset_scan_block` when `s_id->type == S_INDX_SCAN && XASL_IS_PER_OUTER_ROW (xasl) && QEXEC_IS_CLASS_HIERARCHY_INNER (xasl)` |
| `ResetRow` (fast vs slow path) | `qexec_reset_sa_inner_scan_block` (`src/query/query_executor.c:12243-12283`; fast `scan_reset_scan_block` at `12272`, slow `qexec_next_scan_block` at `12282`) |
| `ReentryGuardOrAdvance` | `qexec_execute_scan` memo check, `curr_spec == NULL` / `single_fetched` latch (`src/query/query_executor.c:12628-12697`), `qexec_execute_nljoin_with_memoize` (`12448-12528`) |
| `LoopStep` | `qexec_execute_scan` loop, `qexec_next_scan_block`, `memoize_put_nullptr`, `qexec_execute_sa_anti_survive` (`src/query/query_executor.c:12688-12984`, `12359-12402`) |
| `klRem[c]` (`"index_kl"`) | `iscan_id->key_limit_upper`, `scan_init_index_key_limit`, `scan_get_index_oidset`, `scan_reset_scan_block` (`src/query/scan_manager.c:2598-2605, 4707-4715, 5036-5050, 4497-4501`) |
| `covClosed[c]`, `covAssertFail` (`"index_cov"`) | `isidp->indx_cov.lsid`/`list_id`, `qfile_close_list`, `QFILE_CHECK_LIST_FILE_IS_CLOSED` (`src/query/scan_manager.c:4725-4752, 6679-6686`, `src/query/list_file.c:83-84, 1264-1275, 1751`) |
| `btsStarted[c]`, `btsAssertFail` (`"index_bts"`) | `bt_scan.is_scan_started`, `BTREE_RESET_SCAN`, `btree_scan_clear_key`, `btree_range_scan_resume` (`src/storage/btree.h:396-419`, `src/storage/btree.c:6733-6738, 20962-20966, 30767-30818`) |
| `MemoDrop`, `ReopenExec` | `memoize` budget evict / drop, cursor close & reopen across outer subquery / batch executions |

Note on Apalache `IndInv` normalization: `FixKL`/`FixCov`/`FixBts` under `Mutant = "none"` clear/reset `S_INDX_SCAN` state on both close (`ended*` in `LoopStep`) and class start (`OpenScan`/`LoopStep`), preserving `IndInv`'s `CleanIdxFor(c)` check while matching `debc9b906`'s unconditional `qexec_start_class_spec_scan` reset on class entry.

## Fault model

| Assumption | Modeling decision | Justification |
|---|---|---|
| F1 Bounded class count `NC = 2, 3` | Distinct non-partitioned specs in `spec_list` | `qexec_reset_sa_inner_scan_block` only branches on `curr_spec == first` vs `curr_spec != first`; 3 classes cover skip-first, middle-empty, and last-class walks. |
| F2 Bounded outer rows `NR = 2` and keys `NK = 2` | Probes per execution and join key space | 2 rows x 2 keys cover switching from class 2 -> class 1 -> class 2, repeat-key memo hits, and slow-path index-scan reuse. |
| F3 Reopen bound `NExec = 2` | Two consecutive query executions | Covers `singleFetched`, `spec1Latch`, and index state survival across `ReopenExec` without modeling catalog DDL changes. |
| F4 Index-scan fix & mutant separation (`AllowIndex`, `Mutant`) | `ClassHierWalk.cfg` (`AllowIndex = TRUE, Mutant = "none"`) vs `Mutant = "r1_no_index_reset"` | `debc9b906` adds `qexec_start_class_spec_scan` and passes all index assertions/exactness; `ClassHierWalk.mutant-r1-no-index-reset.cfg` isolates the Round-1 `9cf692a08` `S_INDX_SCAN` hole. |
| F5 Class-level index scan abstraction | Each class's `S_INDX_SCAN` summarizes at most one batch stop or close | Models the three per-spec states restored by `qexec_start_class_spec_scan` -> `scan_reset_scan_block` (`key_limit_upper`, `indx_cov`, `bt_scan`) without modeling internal B+tree leaf splits. |
| F6 Non-empty heap existence `\E c : hasHeap[c]` | At least one class in `spec_list` has an allocated heap (`HFID`) | Observed in CUBRID that `CREATE TABLE` allocates a heap unless empty subclass `HFID` is uninitialized; `firstSpec = 0` all-empty subclasses are outside this bound unless verified. |
| F7 No mid-query DDL (`ALTER` / `TRUNCATE`) | `hasHeap`, `matchMat`, `access` fixed within `Init` | Query execution holds schema stability lock; catalog shape does not mutate during a scan. |
| F8 Partitioned first class `hasPartsFirst` | Boolean flag forcing slow path on class 1 (`first->parts != NULL`) | Models the `first->parts == NULL` condition at `query_executor.c:12270`. |
| F9 Serial scan execution | Single active thread per `XASL_NODE` | Verified `px_scan_checker.cpp:604-608` disables parallel scan whenever an inner `spec_list->next != NULL`. |
| F10 No transaction abort mid-scan | No `ER_FAILED` / MVCC lock-timeout paths except index assertions | Orthogonal error unwind (`qexec_end_mainthread_scan`) does not emit tuples. |
| F11 Correlated subquery `memoize` scope | `memo` indexed only by key `1..NK` and cleared on `MemoDrop` | Accurate for equi-join NL keys (`memoize.cpp`); non-keyed scans have `hasMemo = FALSE`. |
| F12 `FOLLOWING JOIN` one tuple per class match | `classDone[c]` emits class `c` once when `matchMat[<<c, k>>]` holds | Multi-row cardinality inside one class exercises the same `S_INDX_SCAN` close/resume transitions at batch/pass boundaries. |

## Mutants

| Config | Mutant | Target Claim | Expected Violation |
|---|---|---|---|
| `ClassHierWalk.mutant-base.cfg` | `Mutant = "base"` | C2, C4, C6 | Base `a5819390d3` lacks class-walk & rewind -> misses subclass/superclass matches (`InvOutputExact`). |
| `ClassHierWalk.mutant-no-latch-clear.cfg` | `Mutant = "no_latch_clear"` | C2 | Forgets clearing `spec_list->s_id.single_fetched` in `qexec_reset_sa_inner_scan_block` (`InvOutputExact`). |
| `ClassHierWalk.mutant-memo-each-class.cfg` | `Mutant = "memo_each_class"` | C4 | Calls `memoize_put_nullptr` at end of class 1 instead of after last class (`InvMemoSound`). |
| `ClassHierWalk.mutant-no-null-reentry-guard.cfg` | `Mutant = "no_null_reentry_guard"` | C3, C5 | Drops `single_fetched` guard when `curr_spec == NULL` -> `ANTI` survive double-emits on re-entry (`InvNoDupEmit`). |
| `ClassHierWalk.mutant-no-empty-skip.cfg` | `Mutant = "no_empty_skip"` | C6 | Fails to skip `QEXEC_EMPTY_ACCESS_SPEC_SCAN` classes in `OpenScan`/`LoopStep` -> enters empty class (`InvClassOrderAndEmptySkip`). |
| `ClassHierWalk.mutant-no-kl-reset.cfg` | `Mutant = "no_kl_reset"` | C2 | Omits `scan_init_index_key_limit` on slow-path reset (`InvOutputExact`). |
| `ClassHierWalk.mutant-no-cov-reset.cfg` | `Mutant = "no_cov_reset"` | C1 | Omits `indx_cov` close/truncate on slow-path reset (`InvNoIndexAssert`). |
| `ClassHierWalk.mutant-no-bts-reset.cfg` | `Mutant = "no_bts_reset"` | C1 | Omits `BTREE_RESET_SCAN` on slow-path reset (`InvNoIndexAssert`). |
| `ClassHierWalk.mutant-r1-no-index-reset.cfg` | `Mutant = "r1_no_index_reset"` | C1, C2 | Reproduces Round-1 `9cf692a08` hole where slow-path / block transition `scan_start_scan` skips `scan_reset_scan_block` (`InvNoIndexAssert`). |

## Dead-expression notes

Under `Mutant = "none"` with `AllowIndex = TRUE` (`ClassHierWalk`, `ClassHierWalk.liveness`, `ClassHierWalk.scale-3-classes`), branches exclusive to mutants or `NExec = 1` reopen are dead by design:
- `Mutant = "no_null_reentry_guard"` branch in `ReentryGuardOrAdvance` (`ClassHierWalk.mutant-no-null-reentry-guard.cfg`): `ClassHierWalk.tla:224-231`.
- `Mutant = "no_latch_clear"` stale-latch guard in `ReentryGuardOrAdvance` (`ClassHierWalk.mutant-no-latch-clear.cfg`): `ClassHierWalk.tla:292`.
- `hitCovBug` / `hitBtsBug` assertion-failure traps in `LoopStep` (`ClassHierWalk.mutant-r1-no-index-reset.cfg`, `ClassHierWalk.mutant-no-cov-reset.cfg`, `ClassHierWalk.mutant-no-bts-reset.cfg`): `ClassHierWalk.tla:321-323, 327-329`.
- `Mutant = "base"` non-walking branch in `LoopStep` (`ClassHierWalk.mutant-base.cfg`): `ClassHierWalk.tla:372-377, 379-381`.
- `Mutant = "memo_each_class"` early-null memo store (`ClassHierWalk.mutant-memo-each-class.cfg`): `ClassHierWalk.tla:392-393`.
- `Mutant = "base"` branch in `ResetRow` (`ClassHierWalk.mutant-base.cfg`): `ClassHierWalk.tla:437-440, 442-443`.
- `ReopenExec` body when `NExec = 1` (`ClassHierWalk.scale-3-classes.cfg`, covered when `NExec = 2` in `ClassHierWalk.cfg`): `ClassHierWalk.tla:480-493`.

## Witnesses

| Config | Property | What it reaches |
|---|---|---|
| `ClassHierWalk.witness-anti-survive.cfg` | `NoWitAntiSurvive` | `ANTI` query exhausts all classes and emits outer row (`qexec_execute_sa_anti_survive`). |
| `ClassHierWalk.witness-semi-second-class.cfg` | `NoWitSemiSecondClass` | `SEMI` misses class 1 and matches class `NC` (re-entry with `currSpec = NC`). |
| `ClassHierWalk.witness-follow-multi-class.cfg` | `NoWitFollowMultiClass` | `FOLLOWING` join emits matches from multiple classes on one outer row. |
| `ClassHierWalk.witness-empty-first-class.cfg` | `NoWitEmptyFirstClass` | Skips `hasHeap[1] = FALSE` cleanly using `firstSpec > 1`. |
| `ClassHierWalk.witness-memo-hit.cfg` | `NoWitMemoHit` | Reuses memoized hierarchy answer on row 2+. |
| `ClassHierWalk.witness-memo-dropped.cfg` | `NoWitMemoDropped` | Drops memo storage mid-run and completes safely via live scan. |
| `ClassHierWalk.witness-fast-path.cfg` | `NoWitFastPath` | Takes fast path (`scan_reset_scan_block`) when `currSpec = firstSpec`. |
| `ClassHierWalk.witness-reopen.cfg` | `NoWitReopen` | Completes `execNo = 1` and re-executes cleanly in `execNo = 2`. |

## Bounds

- `ClassHierWalk.cfg` (PR head `debc9b906`): `NC=2, NR=2, NK=2, NExec=2, AllowIndex=TRUE, Mutant="none"`
- `ClassHierWalk.liveness.cfg`: `NC=2, NR=2, NK=2, NExec=2, AllowIndex=TRUE, Mutant="none"`
- `ClassHierWalk.mutant-r1-no-index-reset.cfg` (Round-1 `9cf692a08` regression mutant): `NC=2, NR=2, NK=2, NExec=2, AllowIndex=TRUE, Mutant="r1_no_index_reset"` (`expect: violation InvNoIndexAssert`)
- `ClassHierWalk.scale-3-classes.cfg`: `NC=3, NR=2, NK=2, NExec=1, AllowIndex=TRUE, Mutant="none"`
- `ClassHierWalk.apalache-indinv.cfg`: `CInit` (`NC=2, NR=2, NK=2, NExec=1, AllowIndex=TRUE, Mutant="none"`), `--init=IndInv --cinit=CInit --inv=IndInv --length=1`

## Counterexamples

- None on `debc9b9061014ab5403be9a23c4a94ee282d53bc` (`ClassHierWalk.cfg` `AllowIndex = TRUE, Mutant = "none"` passes `295808/256896` states, depth `35`).
- Historical Round-1 regression (`9cf692a08` without `qexec_start_class_spec_scan`) is preserved as mutant `ClassHierWalk.mutant-r1-no-index-reset.cfg` (`expect: violation InvNoIndexAssert`, `80252/76002` states, depth `7`) and trace `traces/reject_r1_hole.log`.

## Trace validation

- Instrumented build: engine PR `#8746` Round-2 head `debc9b9061014ab5403be9a23c4a94ee282d53bc` with strictly additive `TLATRACE` RAII instrumentation in `src/query/query_executor.c` (`optdebug`, `libcubrid.so.11.5` sha256 `5d1a33296ae77da7c50955b3bd6b96fb5b6190adf4789a783f22287d3e717dc7`).
- Accepted traces (`ClassHierWalkTrace.witness-trace-*.cfg`, all `6` captured on `debc9b906`):
  - `semi.log` (`Open`, fast & slow `Reset`, `Match`, `SpecEnd` re-entry, `NextBlock` across classes `1 -> 2 -> 0`, `21` lines)
  - `anti.log` (`Open`, fast & slow `Reset`, `Match`, `NextBlock`, `AntiSurvive`, `ReentryEnd`, `20` lines)
  - `follow.log` (`Open`, `XASL_NL_FOLLOWING_JOIN` multi-class match `Match(1)` -> `NextBlock(1->2)` -> `Match(2)` -> `NextBlock(2->0)`, `Reset`, `23` lines)
  - `empty.log` (unpopulated superclass `t_ehp`: confirms `CREATE TABLE` allocates a non-NULL `HFID`, `hmask=3`, `14` lines)
  - `reopen.log` (two consecutive executions `Open(x5)` -> `ReopenExec` -> `Open(x6)`, `42` lines)
  - `index_cov.log` (`Open kind=semi nc=2 hmask=3 acc=indx` -> `Match(spec=2)` -> slow `Reset(from=2, to=1)` -> `NextBlock(from=1, to=2, kl=1, cov=0, bts=0)` -> `Match(spec=2, kl=0, cov=1, bts=0)` returning all `3` rows `(1,1), (2,2), (3,4)`, `16` lines)
- Rejected traces (`ClassHierWalkTrace.reject-*.cfg`, `3/3` pass negative expectation):
  - `reject-r1-hole` (`traces/reject_r1_hole.log`, preserved Round-1 `kl=0` hole trace refused by `debc9b906` `Mutant = "none"`)
  - `reject-swap` (`traces/reject_swap.log`, `anti.log` with `AntiSurvive` and `ReentryEnd` swapped and `seq=` renumbered)
  - `reject-empty-enter` (`traces/reject_empty_enter.log`, `hmask=2` `EmptyEnterHasHeap` refuses `Reset` entering empty class `1`)
- Unreached fault/action branches:
  - `MemoReplayStep` / `MemoDrop`: tiny trace tables trigger `XASL_NO_MEMOIZE`; covered exhaustively in TLC/Apalache and in runtime probe `probe_1ab_follow.sql` (`MEMOIZE (hit: 6, miss: 2)` on `debc9b906`).
  - `hasHeap[c] = FALSE` (`QEXEC_EMPTY_ACCESS_SPEC_SCAN`): `CREATE TABLE` allocates an `HFID` in 11.5 (`hmask=3` in `empty.log`); covered as a defensive guard in TLC (`ClassHierWalk.witness-empty-first-class.cfg` and `mutant-no-empty-skip.cfg`).

## Result

- **Date:** 2026-11-26
- **Final command:** `/home/cubrid/dev/workspace/tools/tla/tla-check --workers 8 /home/cubrid/dev/workspace/.claude/review/PR-8746/tla/class-hier-walk`
- **Verdict line:** `RESULT: OK` (`exit=0`, `30/30` configs passed)
- **Run directory:** `/home/cubrid/dev/workspace/.git_ignored_dir/scratch/tla/class-hier-walk-20261126-133639-1777566`
- **Engine SHA / Build:** `debc9b9061014ab5403be9a23c4a94ee282d53bc` (`optdebug` with additive `TLATRACE` in `src/query/query_executor.c`, `libcubrid.so.11.5` sha256 `5d1a33296ae77da7c50955b3bd6b96fb5b6190adf4789a783f22287d3e717dc7`)
- **TLAPS:** TLAPS 요청 없음 (`P48`)
- **Per-cfg results:**
  - `ClassHierWalk`: `PASS` (`295808/256896`, depth `35`, `13s`)
  - `ClassHierWalk.liveness`: `PASS` (`295808/256896`, depth `35`, `11s`)
  - `ClassHierWalk.scale-3-classes`: `PASS` (`1549312/1332352`, depth `25`, `45s`)
  - `ClassHierWalk.apalache-indinv`: `PASS` (`IndInv` inductive under `CInit`, `apalache` `23s`)
  - `ClassHierWalk.mutant-base`: `PASS` (`violation InvOutputExact`, `8435/8435`, depth `4`, `2s`)
  - `ClassHierWalk.mutant-memo-each-class`: `PASS` (`violation InvMemoSound`, `8461/8461`, depth `4`, `2s`)
  - `ClassHierWalk.mutant-no-bts-reset`: `PASS` (`violation InvNoIndexAssert`, `81227/76871`, depth `7`, `4s`)
  - `ClassHierWalk.mutant-no-cov-reset`: `PASS` (`violation InvNoIndexAssert`, `81703/77300`, depth `7`, `5s`)
  - `ClassHierWalk.mutant-no-empty-skip`: `PASS` (`violation InvClassOrderAndEmptySkip`, `2324/2324`, depth `2`, `1s`)
  - `ClassHierWalk.mutant-no-kl-reset`: `PASS` (`violation InvOutputExact`, `97578/91456`, depth `8`, `6s`)
  - `ClassHierWalk.mutant-no-latch-clear`: `PASS` (`violation InvOutputExact`, `16054/15507`, depth `6`, `3s`)
  - `ClassHierWalk.mutant-no-null-reentry-guard`: `PASS` (`violation InvNoDupEmit`, `15481/15023`, depth `6`, `2s`)
  - `ClassHierWalk.mutant-r1-no-index-reset`: `PASS` (`violation InvNoIndexAssert`, `80252/76002`, depth `7`, `4s`)
  - 8 witnesses (`witness-{anti-survive,empty-first-class,fast-path,follow-multi-class,memo-dropped,memo-hit,reopen,semi-second-class}`): all `PASS` (`8560/8560` .. `40483/37542`)
  - 6 trace witnesses (`ClassHierWalkTrace.witness-trace-{semi,anti,follow,empty,reopen,index-cov}`): all `PASS` (`18/18` .. `52/52`)
  - 3 trace rejects (`ClassHierWalkTrace.reject-{r1-hole,swap,empty-enter}`): all `PASS` (`17/17`, `18/18`, `2/2`)
- **Spec / cfg SHA256 (`class-hier-walk-20261126-133639-1777566`):**
  - `ClassHierWalk.tla`: `62e5087a71cf2f18dd6f1547ed4950c2bf0520f3bfd2a9cada55e3aa7cc39826`
  - `ClassHierWalkTrace.tla`: `597500f515630f24aea0fbd2f8423ff81c1a62b049faf55fec128767ffb3a3e4`
  - `ClassHierWalkTraceData.tla`: `150721e5376606490e73fc160cf833b7124d0b34092e2c8454d3042791079967`
  - `ClassHierWalk.apalache-indinv.cfg`: `c125b833db849703bad4a87e5bc559c44349d966bfcf8a9439802e30d0bc967b`
  - `ClassHierWalk.cfg`: `0b3015baccf3222cb43dad7cf53cd4ae9f970b551507a2864aec36ecabe76026`
  - `ClassHierWalk.liveness.cfg`: `3082488b893dc970c76fc5209787ba211f2b542887ef618fa303f29de4215733`
  - `ClassHierWalk.scale-3-classes.cfg`: `6bf8f7166291c6b65db4de5241a8d195e050d877191db842b46ad1063011ed2d`
  - `ClassHierWalk.mutant-r1-no-index-reset.cfg`: `0e8275540b29b3efd4ff9548d148c28bdb82d666260bea826b97344f0bd0b8a9`
  - `ClassHierWalkTrace.witness-trace-index-cov.cfg`: `db60f3a7dcb08017453bab8cca4ed102df65ee48d7c6790c02668427a8de8b80`
  - `ClassHierWalkTrace.reject-r1-hole.cfg`: `b1117af188f8379fc0ce49a95c59463c060f221de1e621ed7e0e2602a0f4b1e4`
