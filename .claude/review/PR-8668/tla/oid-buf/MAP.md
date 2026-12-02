# OidBuf — PR 8668 (CBRD-28138, CBRD-28137) at 342186c9ca

Model of the index scan OID buffer a scan takes from the server-wide reuse list
(`scan_alloc_iscan_oid_buf_list ()`), its OID count limit `max_oid_cnt` (soft limit) and capacity
(hard limit), and the range scan iteration that fills it (`btree_range_scan_select_visible_oids ()`).
Units are OIDs. Engine worktree: `~/dev/cubrid-worktree/pr8668-review` (detached at the PR head).

## Claim and sources

| Claim | Kind | Sentence | Source |
|---|---|---|---|
| C1 | safety | A scan's `max_oid_cnt` never passes its buffer's `capacity`, whatever the parameter does between scans or while a buffer is allocated. | CBRD-28138 Acceptance Criteria 2; PR "TO-BE" (1); `scan_open_index_scan ()` assert `max_oid_cnt <= capacity` |
| C2 | safety | An iteration never saves more OIDs than the buffer holds (`n_oids_read_last_iteration <= capacity`), also after a key read past the soft limit. | CBRD-28137 Acceptance Criteria; PR "TO-BE" (2); `BTS_SAVE_OID_IN_BUFFER` assert |
| C3 | safety | A scan runs with the limit the parameter asked when it allocated (`oid_count`), unless the parameter shrank before a new buffer was allocated, in which case the limit is the new buffer's capacity; a reused buffer smaller than the parameter is replaced, not kept with a cut limit. | PR "TO-BE" (1) and Implementation bullet 1; code comment of `scan_alloc_iscan_oid_buf_list ()` |
| C4 | liveness | Every scan ends: the new early end never repeats without progress. | PR Implementation ("다음 회차가 빈 버퍼로 그 키부터 다시 시작") |
| C5 | safety | Every leaf record and overflow page of a key the scan passed was read exactly once (same rows; the PR's extra iteration changes no result). | PR Remarks ("결과·순서는 같음"); CBRD-28137 Spec Changes "None" |
| C6 | safety | When an overflow page stops an iteration at the hard limit, the buffer holds at least one OID. | code assert `bts->n_oids_read_last_iteration > 0` at the hard-limit stop |

## Refinement map

| Model step | Code site | Shared state and protection | One step because |
|---|---|---|---|
| `Alloc(s)` | `scan_manager.c` `scan_alloc_iscan_oid_buf_list ()`: `oid_count = ISCAN_OID_BUFFER_COUNT`, `capacity_needed = MAX (...)` | reads the server-wide parameter (`PRM_ID_BT_OID_BUFFER_SIZE`, `PRM_FOR_SERVER`, not per session) | one read of a float; both locals derive from it |
| `Pop(s)` | same function: pop `scan_Iscan_oid_buf_list` under `scan_Iscan_oid_buf_list_mutex`, then `capacity >= capacity_needed` -> `set_limit`, else `scan_free_oid_list ()` | the list, under the mutex; the check and the free touch the popped (now private) buffer only | the list change is one critical section; the rest is local. The unlocked pre-check `scan_Iscan_oid_buf_list != NULL` is re-done under the mutex, so empty-or-pop is decided inside it. The model pops any slot (the code pops the head): an over-approximation |
| `New(s)` | `scan_alloc_oid_list ()`: `capacity = ISCAN_OID_BUFFER_CAPACITY / OR_OID_SIZE` (the parameter read again), then `set_limit:` `max_oid_cnt = MIN (oid_count, capacity)`, `oid_cnt = 0` | the parameter (second read) | the second read is the only shared access; the limit is local |
| `KeepIt` (inside `Pop`) | `set_limit:` for a popped buffer | none | local |
| `Open(s)` (mutant `mb_alloc` only) | merge-base `scan_open_index_scan ()`: `max_oid_cnt = ISCAN_OID_BUFFER_COUNT` (a third read) | the parameter | one read |
| `KeyStart(s)` | `btree.c` `btree_range_scan_select_visible_oids ()`, `!is_key_partially_processed`: the new `n > 0 && !BTS_IS_SOFT_CAPACITY_ENOUGH (n)` end, then the count check with `btree_range_scan_count_oids_leaf_and_one_ovf ()` | the buffer is private to the scan; the leaf page is READ-latched (`bts->C_page`) for the whole call | the decision reads private fields and the latched leaf; `end_one_iteration` returns to `btree_range_scan ()`, the scan drains the buffer and the next `btree_range_scan ()` resets `n_oids_read_last_iteration = 0` at the same key (`Flush` = `n' = 0`) |
| `Leaf(s)` | `btree_record_process_objects (... BTREE_LEAF_NODE ...)` -> `BTS_SAVE_OID_IN_BUFFER` | private buffer; leaf latched | no capacity check in the code; `v` in 0..leaf OIDs stands for MVCC visibility |
| `Ovf(s)` | the overflow loop: `BTS_IS_HARD_CAPACITY_ENOUGH (n + oid_count)` or stop with `is_key_partially_processed`, else `btree_record_process_objects (... BTREE_OVERFLOW_NODE ...)` | private buffer; overflow page READ-latched | one page per step, as the code checks and reads a page whole; the resume (`btree_ovf_scan_locate_resume ()`) continues at the stopped page with an empty buffer |
| `Free(s)` | `scan_free_iscan_oid_buf_list ()`: push while `scan_Iscan_oid_buf_list_count < MAX_NTRANS`, else `scan_free_oid_list ()` | the list, under the mutex | one critical section |
| `Env` | `SET SYSTEM PARAMETERS 'index_scan_oid_buffer_size=...'` from any session | the parameter | an assignment of one value |

Callers of the entry points (code-index `callers`): `scan_alloc_iscan_oid_buf_list ()` <- `scan_open_index_scan ()` (serial scan) and
`scan_index_alloc_oid_buffer ()` (parallel index scan worker); both now take the limit set by the allocator. `scan_free_iscan_oid_buf_list ()` <-
`scan_close_scan ()` path and `scan_open_index_scan ()` error exit. The parallel walker (`px_scan_index_leaf_slot_walker.cpp`,
`px_scan_index_overflow_drain_fsm.cpp`) fills the buffer through its own capacity checks (`oid_cnt >= capacity`) and reads
`max_oid_cnt` only as a read-ahead window bound; it does not run `btree_range_scan_select_visible_oids ()`, so the model's scan is the serial one.

## Fault table

| Fault | Modeled? | Where / why not |
|---|---|---|
| error return | not applicable | an error in the mapped code ends the scan (`scan_close_scan ()` frees the buffer); it changes no limit and saves no OID. OOM in `scan_alloc_oid_list ()` returns before a limit is set |
| interrupt / query cancel | not applicable | `is_interrupted` and `end_scan` exits leave the loop the same way as LIMIT: a scan that stops early saves no more OIDs; C2 holds on every prefix |
| lock timeout, deadlock victim | not applicable | the mapped steps take no lock |
| conditional latch failure | not applicable | the mapped steps fix pages unconditionally |
| OOM | not applicable | see error return |
| crash / kill -9 | not applicable | the buffer is memory only |
| spurious wakeup | not applicable | no condition wait |
| concurrent DML, vacuum | modeled | visible count `v` in 0..c per leaf record and overflow page; the limits compare against the record's full OID count, so fewer visible OIDs only lower `n` |
| checkpoint, page flush, replacement | not applicable | pages are latched while read |
| HA log apply | not applicable | no replicated state |
| nested statement | not applicable | no snapshot decision in the change |
| parameter change by another session | modeled | `Env` at every step, no fairness |

Fairness: weak fairness on each scan's `Step(s)` (a scan thread runs while it has work); `Env` gets none.
Not modeled: covering index scans (soft limit `indx_cov.max_tuples`, no hard limit: the new end adds an iteration only), unique indexes
(`oid_count = 1` per key; the same rules with a smaller count), MRO and count-only scans (both skip every check, unchanged by the PR),
index skip scan's early outs (before the checks).

## Mutants

| Mutant | Claim | Removes | Expected | Result |
|---|---|---|---|---|
| `mb_alloc` | C1 | merge-base allocation: a popped buffer kept whatever its capacity, limit set in `scan_open_index_scan ()` from a fresh parameter read (CBRD-28138 defect) | violation `LimitWithinCap` | killed |
| `mb_btree` | C2 | merge-base key start: "already processed more than soft limit, don't count" (CBRD-28137 defect) | violation `NoOverrun` | killed |
| `no_min` | C1 | the `MIN (oid_count, capacity)` cut | violation `LimitWithinCap` | killed (needs `Env` between `Alloc` and `New`) |
| `keep_small` | C3 | the free-and-reallocate of a small popped buffer (JIRA's alternative "max_oid_cnt 를 capacity 로 자른다") | violation `LimitHonored` | killed |
| `count_on_empty` | C4 | the `n > 0` exemption of the count check (the PR rewrote that guard into two `if`s) | liveness `AllScansEnd` | killed |
| `skip_key` | C5 | resuming at the same key after the new end (a hypothetical "end after marking the key consumed") | violation `EachUnitOnce` | killed |
| `no_cap_floor` | C6 | the two-page floor of a new buffer (`ISCAN_OID_BUFFER_MIN_CAPACITY` in `ISCAN_OID_BUFFER_CAPACITY` and `capacity_needed`) | violation `HardStopNonEmpty` | killed |

State counts per mutant are in `## Result`.

The `n > 0 &&` in the new `if` has no mutant cfg: with `n = 0`, `BTS_IS_SOFT_CAPACITY_ENOUGH (0)` holds for every `max_oid_cnt >= 1`, and
`max_oid_cnt = MIN (ISCAN_OID_BUFFER_COUNT, capacity) >= 1` (the parameter's lower bound is 0.05 page). The guard is redundant, not a protection.

## Witnesses

| Witness | Outcome | Result |
|---|---|---|
| `witness-new-end` | the new early end fires | reached, depth 8 |
| `witness-big-reuse` | a reused buffer larger than the parameter asks is kept with a smaller limit | reached, depth 4 |
| `witness-small-dropped` | a reused buffer smaller than the parameter asks is freed | reached, depth 4 |
| `witness-hard-stop` | an overflow page stops an iteration at the hard limit | reached, depth 7 |

## Dead expressions

- `OidBuf.tla:88`, `OidBuf.tla:108`, `OidBuf.tla:114`, `OidBuf.tla:115`: the `mb_alloc` branches and `Open`, mutant-only.
- `OidBuf.tla:127`: the `skip_key` branch, mutant-only.
- `OidBuf.tla:106`: the `no_cap_floor` arm of `New`'s capacity, mutant-only.
- `OidBuf.tla:95` (empty list -> new buffer) and `OidBuf.tla:157` (full list -> buffer freed): unreachable with one scan in the main
  cfg (the scan returns the only buffer it took, and `MaxPool = 2`); both fire in `scale-2proc` (two scans, `MaxPool = 1`).
- `OidBuf.tla:146`, `OidBuf.tla:147` (the hard-limit stop): dead in `scale-2proc` only, whose `MaxOvf = 1` gives a key at most
  leaf 2 + one page 2 = 4 = `MinCap` OIDs, which always fit an empty buffer; the main cfg (`MaxOvf = 2`) fires it (`witness-hard-stop`).

## Bounds

- main: `S = {s1}`, `Runs = 2`, `NK = 2`, `MaxOvf = 2`, `PageMax = 2`, `MinCap = 4`, `Params = {1, 4, 8}` (1 = below two pages like `1k`,
  4 = the default where soft = capacity, 8 = above it like `256k`), `Default = 4`, `MaxPool = 2`, `InitPool = 1`; every layout of
  leaf OIDs 1..2, 0..2 overflow pages of 1..2 OIDs per key (144 layouts).
- scale-2proc: two scans sharing the list, `Runs = 1`, `MaxPool = 1`, `MaxOvf = 1` (the two-scan dimension; `MaxOvf = 2` with two
  scans passed 28 million distinct states without ending in 1800 s and was cut back).
- Apalache IndInv: the main constants with `S = {s1, s2}`, `Runs = 2` (CInit), one step from any IndInv state.

## Trace validation

- Build: `342186c9ca` + TLATRACE (add-only diff: `git diff | grep -E '^-[^-]'` empty; scan_manager.c +37, btree.c +24), optdebug,
  install `~/optdebug/CUBRID-pr8668-instr`, SA (`csql -S`), page size 16K (`MinCapR` = `ISCAN_OID_BUFFER_MIN_CAPACITY / OR_OID_SIZE` = 4086).
- Run `traces/run.log` (3759 events): table `b_t` = 300 keys of one OID, key 1 with 5000 OIDs, key 2 with 9000 OIDs; the same range scan at
  the default, `1k`, `256k`, then the default again. Every action appears: `Init` 10, `Alloc`/`Pop`/`Limit`/`Free` 4, `New` 1 (the small
  8192 buffer dropped at `256k`), `Key` d=3/d=0/d=2/d=1 (d=1 three times: twice at `1k`, once at the default with the reused 32768 buffer,
  `n=14000 mx=8192`), `Ovf` h=0 and h=1 (2 hard stops), `Resume` 2, `Iter`, `Leaf`, `KeyDone`.
- The log is rewritten mechanically before `trace2tla` (no negative literal in a module without Integers): ` cnt=-1 d=0` -> ` d=3`,
  ` cnt=-1 d=1` -> ` d=1`.
- Rejects: `reject-unchecked-key` (the d=1 end at the default turned into an unchecked go, its Iter dropped: the merge-base CBRD-28137 step),
  `reject-limit-past-cap` (the 8192 buffer kept at `256k` with `mx=32768`: the merge-base CBRD-28138 state), `reject-no-iter` (an Iter
  after a count end dropped).
- Not reached by a run: the full-list free (`kept=0`) and the empty-list `Pop c=0` (the SA run keeps 10 buffers and runs one scan at a time); the model reaches both in `scale-2proc`.

## Result

- 2026-11-24: no `RESULT: OK` record. The whole-directory run was stopped on the user's instruction after the `no_cap_floor` mutant
  (C6) was added; the previous record attempt failed only on completeness (C1..C6 not named in the Mutants table, C6 without a mutant).
- Per-cfg runs, all as expected: main 462,828 distinct states, depth 36; liveness same graph; scale-2proc 8,940,210, depth 31;
  mutants mb_alloc 2,612, mb_btree 24,701, no_min 4,150, keep_small 1,330, count_on_empty 57,188 (liveness), skip_key 13,014,
  no_cap_floor 17,469; witnesses depth 4..8; apalache-indinv PASS (19 s); trace: witness-trace-run accepted 3,760 states,
  rejects stopped at events 1892, 1416, 2857.
- Engine: `342186c9ca` + TLATRACE, optdebug, SA. TLAPS 요청 없음.
