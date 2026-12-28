# InnerRestart — CBRD-28237 / CUBRID PR 8904 (head edb367ce8b, merge-base 860ee29c7e)

The leader of a parallel scan over a partitioned outer and the TARGET_LIST inner of its NL join.
Workers join on their own XASL clones and are out of the model (fault table).

## Claim and sources

| # | Claim | Source |
|---|---|---|
| C1 | A query ends with no list scan of the inner left open: the thread's `m_qlist_count` at the end of `qexec_execute_query` equals entry + result lists (safety). | JIRA CBRD-28237 Expected Result ("결과 리스트만 남습니다"); PR description Purpose |
| C2 | The reset never opens a list scan that is already open (an open over an open `lsid` loses the first list id copy) (safety). | change's own correctness condition: the PR's comment "start it again" is valid only on an ended scan |
| C3 | A row the leader joins serially (a partition below the parallel threshold, after a parallel one) reads the inner's whole list, so the answer equals the serial one (safety). | PR description Implementation ("일부 파티션만 병렬 ... 그대로 동작"); JIRA Expected Result (102 for both queries) |

## Refinement map (model -> code, at edb367ce8b)

| Model | Code | One step because |
|---|---|---|
| `Init` | `qexec_start_mainblock_iterations` -> `qexec_open_scan` + `scan_start_scan` on the inner (`S_LIST_SCAN`: `qfile_open_list_scan`) | single thread (leader); no other thread touches the leader's XASL |
| `MEnd` | `px_scan.cpp` `parallel_scan::manager::next` (`!m_task_started`, MERGEABLE_LIST / BUILDVALUE_OPT): `scan_end_scan` on each `scan_ptr` whose `spec_list->type == TARGET_LIST`; `scan_end_scan` returns at once on `S_ENDED` (`scan_manager.c` `scan_end_scan`), else `qfile_end_scan_fix` + `qfile_close_scan`, status `S_ENDED` | leader thread, before any worker of the pass starts |
| `SerialPass` | the block iterator opened a partition whose pages are below `parallel_scan_page_threshold`: the leader runs `qexec_execute_scan` itself | leader only |
| `RowReset` | `qexec_execute_scan_row_body` / `qexec_intprt_fnc` -> `qexec_reset_sa_inner_scan_block` (generic branch) | one call on the leader's own XASL |
| `Read` | `scan_next_scan` of the inner for the outer row | reads only the leader's own `lsid` |
| `MoveReset` | `qexec_next_scan_block_iterations` -> `XASL_IS_PER_OUTER_ROW (scan_ptr)` -> `qexec_reset_sa_inner_scan_block` | one call |
| `MovePlain` | same, an inner that is not per outer row: `qexec_next_scan_block_renew_memoize` -> `qexec_next_scan_block`, which leaves the inner started on a freshly opened list scan (recorded run `plain`: the first reset after `MEnd` reads `kind=rewind wasopen=1`); this is why develop does not leak on a plain NL join (CTP run below) | one call |
| `Reset` (`Mutant = "none"`) | `qexec_reset_sa_inner_scan_block`: `s_id.status == S_ENDED` -> `scan_start_scan` (`S_LIST_SCAN`: `qfile_open_list_scan`, then status `S_STARTED`), else `scan_reset_scan_block` (`S_LIST_SCAN`: `qfile_end_scan_fix`, `qfile_close_scan` (no-op on `S_CLOSED`, `list_file.c`), `qfile_open_list_scan`) | one call, leader only |
| `Clear` | the block iterator's close path when the outer ends (`qexec_next_scan_block_iterations`: `scan_end_scan` on each following scan, `curr_spec = NULL`), or `qexec_clear_xasl` `SCAN_PROC` (`scan_end_scan`, returns on `S_ENDED`; `scan_close_scan` leaves the `lsid` alone, the hash table of a hash list scan is freed there). Either ends a started scan once | single thread |
| `cnt` | the share of `thread_p->m_qlist_count` this inner's `lsid` holds: `qfile_open_list_scan` copies the list id (+1), `qfile_close_scan` clears it (-1) | |
| `failed` | `scan_start_scan` / `scan_reset_scan_block` returned an error: the caller returns `S_ERROR`, the query goes to clear | |
| `doubleOpen`, `badRead`, `restarted` | ghosts | |

The diff touches only `qexec_reset_sa_inner_scan_block`; its other branches (deferred partition walk, class hierarchy, partitioned semi/anti or following join) are unchanged and run before the changed branch, so they are not in the model (fault table).

## Properties

| Name | Kind | Statement | Claim |
|---|---|---|---|
| `NoLeak` | invariant | `phase = "done" => cnt = 0` | C1 |
| `NoDoubleOpen` | invariant | never open an open `lsid` | C2 |
| `ReadOk` | invariant | every leader read finds the `lsid` open | C3 |
| `IndInv` | inductive | `TypeOK`, `CntMatches`, `EndedClosed` (`S_ENDED => lsid closed`), `DoneEnded`, `ReadReady`, and the three claims | C1-C3 |

## Fault model and environment assumptions

| Fault | Modeled as |
|---|---|
| error return | `Reset` with `err`: `qfile_open_list_scan` fails (no copy made); the rewind's close already ran. Enabled at every reset (row and move) until the first error, which ends the query |
| interrupt / query cancel | not applicable to the changed branch: an interrupt surfaces as an error of the outer scan, which goes to `Clear` like `failed`; the clear path is modeled |
| lock timeout, conditional latch, page flush | not applicable: list files of the leader's own query, no lock or page latch on the reset path |
| OOM | `qfile_open_list_scan` -> list id copy allocation failure is the `err` branch |
| crash / `kill -9` | not applicable: temp list files are dropped with the transaction; the claim is the debug count at query end |
| concurrent DML, vacuum, HA, nested statement | not applicable: the inner reads a temp list the query built |
| PX workers | out of the model: each worker resets its own clone's inner (`px_scan_task.cpp` `task::row_body`) and never sees the leader's `S_ENDED` status; the trace shows every worker `Reset` as `kind=rewind` |
| other branches of `qexec_reset_sa_inner_scan_block` | unchanged by the diff, run before the generic branch |
| spurious wakeup | not applicable: no wait |

## Mutants

| cfg | Change | Expected | Kills |
|---|---|---|---|
| `mutant-base` | merge-base 860ee29c7e: always rewind | `NoLeak` violated: MEnd ends, MoveReset reopens under `S_ENDED`, the next MEnd and Clear skip it | C1 (the JIRA defect) |
| `mutant-always-start` | head without the `S_ENDED` test | `NoDoubleOpen` violated at the first row reset | C2 |
| `mutant-no-status` | restart reopens but leaves `S_ENDED` | `NoLeak` violated | C1 |
| `mutant-skip-ended` | an ended inner is left alone (no rewind, no start) | `ReadOk` violated: a serial partition after a parallel one reads a closed list | C3 |

## Witnesses

| cfg | Reached state |
|---|---|
| `witness-restart-read` | the leader reads a restarted inner (a serial partition after a parallel one) |
| `witness-error-end` | a reset error ends the query |
| `witness-all-parallel` | every partition ran in parallel and the query ended |

## Dead expressions (pass cfg)

| Line | Why never evaluated |
|---|---|
| InnerRestart.tla:71, InnerRestart.tla:72 | `skip_ended` branch: `mutant-skip-ended` only |
| InnerRestart.tla:75, InnerRestart.tla:77, InnerRestart.tla:78, InnerRestart.tla:79, InnerRestart.tla:80, InnerRestart.tla:81, InnerRestart.tla:82, InnerRestart.tla:83 | the `scan_start_scan` branch inside `RowReset` (the same lines under `MoveReset` fire; `witness-restart-read`): a serial pass's row reset never finds `S_ENDED`, because the only step that ends the inner and keeps `curr_spec` (`MEnd`) is followed by a partition move, which restarts the inner (`MoveReset` start, or `MovePlain`) before the next serial row. Code: `parallel_scan::manager::next` runs only at a pass's start; every recorded run's row resets are `kind=rewind` (leader and workers, 4 runs). Dead at scale-4 too |
| InnerRestart.tla:105 | `MEnd` on an ended inner: with the change every move restarts the inner, so each pass starts on `S_STARTED` (hash run: `did=1` on all 3 passes). On the merge-base this branch is the leak (`mutant-base`) |

## Trace validation

- Build: scratch worktree `pr8904-instr` at edb367ce8b plus additions-only instrumentation (`git diff | grep -E '^-[^-]'` empty): `TLATRACE` lines from `qexec_reset_sa_inner_scan_block` (TARGET_LIST generic branch: kind, wasopen, err, st), `parallel_scan::manager::next` (`MEnd did`), `qexec_clear_xasl` `SCAN_PROC` (worker clones only, unused), `qexec_execute_query` before the `m_qlist_count` assert (`Done leak`). optdebug, `libcubrid.so` sha256 `3c791ab34a4e932ccd761e90a57fbd6a6115f66a113ab2788d77302fffcc160e`.
- Server: CS mode, `parallelism=4`, `parallel_scan_page_threshold=8`, data of TC `cbrd_28237` (t_hash 3 hash partitions all parallel; t_mix range m1 100 rows serial, m2 49900 rows parallel, m3 100 rows serial). Leader lines only (the thread that logs `MEnd`); worker lines are all `Reset kind=rewind`, 12475 per query.
- Accepted: `mixed` (EXISTS on t_mix, 54 events, 420 rows), `hash` (EXISTS on t_hash, 6 events, 501), `plain` (NL inner join on a derived list, t_mix, 52 events, 420), `anti` (NOT EXISTS on t_mix, 54 events, 12105). Every `Done` has `leak=0`.
- Refused: `corrupt_mixed_start_as_rewind` (the restart after `MEnd` relabelled `kind=rewind`).
- Not reached in a run: the `err` branch (no injection; `witness-error-end` reaches it in the model).

## Bounds and limits

- TLC: `P = 3` partitions, `R = 2` rows per serial pass, every parallel/serial assignment of the partitions and both inner kinds (per outer row or not) from `Init`; scale `P = 4, R = 3`.
- Apalache (`apalache-indinv`): IndInv inductive for every `R \in Nat`, `P = 3` (the domain size of `par` is fixed, like a role set).
- No liveness claim: the change adds no wait or loop; the JIRA and the PR claim only the count and the answers.
- One inner. A following join or a second TARGET_LIST inner behaves the same way per inner (each has its own `s_id`), so it is not modeled jointly.

## Result

- 2026-12-03, `tools/tla/tla-check`, run dir `.git_ignored_dir/scratch/tla/inner-restart-20261203-140925-1686398`: `RESULT: OK`.
- TLC: main 711/563 states depth 15 (P=3, R=2, faults on); scale-4 2615/2049 depth 20 (P=4, R=3); 4 mutants rejected (base: NoLeak, always-start: NoDoubleOpen, no-status: NoLeak, skip-ended: ReadOk); 3 witnesses reached.
- Apalache `apalache-indinv`: IndInv inductive for every R in Nat, P = 3.
- Trace: 4 recorded runs accepted, 1 corrupted run refused. Engine edb367ce8b + instrumentation, optdebug, libcubrid.so sha256 3c791ab34a4e....
- TLAPS 요청 없음.
- Spec sha256: InnerRestart.tla 124c8946be12..., InnerRestartTrace.tla 853f8a6ddca4..., InnerRestartTraceData.tla c6211b713a29....
