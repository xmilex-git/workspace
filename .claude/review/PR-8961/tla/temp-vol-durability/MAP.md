# TempVolDurability — Model Map (PR #8961 r2: CBRD-27625 & CBRD-27626)

Target code: CUBRID/cubrid PR #8961 r2 head `be19214fb59d006f8ddef0772072546f1ed7a97f`
(develop merge-base `45d07efdc822c120aa92317aee76dd18e059a409`; incremental commits since r1 `ca8703b09e5f`: `62b30e1cf5cf`, `8cd377136e45`, `65f5d1126809`, `25b6ca9d38a6`, `be19214fb59d`).

## Claim and sources

| ID | Property | Meaning | Source |
|---|---|---|---|
| C1 | `CommittedTempVolHeaderDurable` | Once permanent temporary-purpose volume `V_TEMP` (`addvoldb -p temp`) commits (`disk_format`), its valid volume header (page 0) is durable on disk (`diskHdr = "valid"`), both with DWB on and DWB off (including sync failure handling). | CBRD-27625 AC2, PR #8961 `disk_format:797-833` |
| C2 | `CommittedLinkDurable` | Once a subsequent permanent volume `V_NEXT` commits (`disk_set_link`), `V_TEMP`'s durable page 0 links `V_NEXT` (`diskLink = "next"`), even under concurrent `page_flush_daemon` flush. | CBRD-27626 design, PR #8961 `disk_set_link:1154-1165` |
| C3 | `AbortedLinkUndoneDurable` | When no sysop is active and `V_NEXT` does not exist (committed or after rollback via `disk_rv_undoredo_link` + `pgbuf_rv_flush_page`), `V_TEMP`'s durable page 0 has `diskLink = "null"`. | CBRD-27626 design, PR #8961 `pgbuf_rv_flush_page:16011-16021` |
| C4 | `NoDataPagesInDwb` | Non-header pages of `V_TEMP` never enter DWB (`dwbDataPages = 0`). | CBRD-27625 AC1, PR #8961 `file_io.c:3808` |
| C5 | `NoRuntimeTempVolSync` | Checkpoint and `fileio_synchronize_all` never `fsync` `V_TEMP` while the server is running (`runtimeTempSyncs = 0`). | CBRD-27626 AC1, PR #8961 `file_io.c:4404`, `log_page_buffer.c:7785` |
| C6 | `CrashRecoveryConsistent` | After crash recovery (`log_recovery` + `fileio_synchronize_all` while `!LOG_ISRESTARTED()`), durable disk state matches committed volumes, even when a checkpoint runs concurrently with `disk_set_link` / `log_sysop_abort` CLR undo. | CBRD-27626 AC2, commit `8cd377136e45` (`log_page_buffer.c:7514-7515`) |

## Refinement Map

| Model Action | Engine Code Site (`be19214fb59d`) | One step because |
|---|---|---|
| `TempFormatReset` | `disk_add_volume_extension:2499` (`disk_lock_extend`) + `disk_add_volume:2386-2400` + `disk_format:581-795` + `fileio_write_or_add_to_dwb:3795-3825` | Holds `disk_Cache->mutex_extend` and `PGBUF_LATCH_WRITE` on page 0 throughout format/reset |
| `TempFlushHeader` | `disk_format:799-801` (`pgbuf_set_dirty(DONT_FREE)` -> `pgbuf_flush_and_wait` -> `pgbuf_unfix_and_init`) | Holds `PGBUF_LATCH_WRITE` on page 0 continuously since `disk_format:610`; no background flush can start on a WRITE-latched page |
| `TempFlushAll` | `disk_format:811` (`pgbuf_flush_all` -> `pgbuf_flush_all_helper`) | Mutant-only (`mutant-r1-h1-unfix-before-flush`, r1 `ca8703b09e5f` behavior) |
| `TempSyncAndCommit` | `disk_format:812-833` (`dwb_synchronize` / `fileio_synchronize`) + `disk_add_volume:2440` (`log_sysop_commit`) + `disk_add_volume_extension:2578` (`disk_unlock_extend`) | Sync completes before commit and before releasing `mutex_extend` |
| `TempSyncFail` | `disk_format:816-833` (`dwb_synchronize`/`fileio_synchronize` error -> `goto exit`) + `disk_add_volume:2447` (`log_sysop_abort`) + `disk_unlock_extend` | Error path aborts volume creation under `mutex_extend` before releasing lock |
| `LinkStart` | `disk_add_volume_extension:2499` (`disk_lock_extend`) + `disk_set_link:1052-1142` (`pgbuf_fix(WRITE)`, `RVPGBUF_FLUSH_PAGE`, `RVDK_LINK_PERM_VOLEXT`, `vhdr->next_volid = next_volid`, `logpb_force_flush_pages`, `pgbuf_set_dirty`) | Acquires `mutex_extend` and `PGBUF_LATCH_WRITE` (without waiting on `IS_FLUSHING`: `pgbuf_latch_bcb_upon_fix`) |
| `LinkFlushStep`, `LinkFlushWake` | `disk_set_link:1154-1155` (`pgbuf_flush_and_wait` `page_buffer.c:4123-4157` -> `pgbuf_bcb_safe_flush_force_unlock` / `pgbuf_block_bcb(PGBUF_LATCH_FLUSH)` loop -> `pgbuf_unfix`) | Split at BCB mutex acquire/release around `pgbuf_block_bcb(PGBUF_LATCH_FLUSH)` wait and wakeup |
| `LinkSync` | `disk_set_link:1165`, `disk_sync_if_temporary_purpose:1205-1225` | Single `fileio_synchronize` under `mutex_extend` |
| `LinkCommit` | `disk_add_volume:2440` (`log_sysop_commit`) + `disk_add_volume_extension:2578` (`disk_unlock_extend`) | Commits sysop and releases `mutex_extend` |
| `LinkAbortUndo` | `disk_add_volume:2447` (`log_sysop_abort`) -> `disk_rv_undoredo_link:1651-1665` (restores `next_volid = NULL_VOLID`, writes `LOG_COMPENSATE` CLR skipping `RVDK_LINK_PERM_VOLEXT` in undo chain, marks dirty, unfixes) | Single page-latched undo record under `mutex_extend` |
| `RvFix` | `pgbuf_rv_flush_page:15994-16005` (`pgbuf_fix(WRITE)` without checking `IS_FLUSHING`, `pgbuf_set_dirty(DONT_FREE)`) | Acquires `PGBUF_LATCH_WRITE` and sets dirty under `mutex_extend` |
| `RvFlushStep`, `RvFlushWake` | `pgbuf_rv_flush_page:16012-16014` (`pgbuf_flush_and_wait` -> `pgbuf_unfix`) | Split at BCB mutex acquire/release around `pgbuf_block_bcb(PGBUF_LATCH_FLUSH)` |
| `RvSyncAndUnformat` | `pgbuf_rv_flush_page:16015` (`disk_sync_if_temporary_purpose`) + `disk_rv_undo_format` + `LOG_SYSOP_END_ABORT` + `disk_add_volume_extension:2546` (`disk_unlock_extend`) | Syncs restored header and finishes abort before releasing `mutex_extend` |
| `BgStart`, `BgWrite` | `pgbuf_flush_victim_candidates` / `pgbuf_flush_page_and_neighbors_fb` -> `pgbuf_bcb_flush_with_wal:11727-11975` | Split at BCB mutex release between `pgbuf_bcb_mark_is_flushing`+copy and `fileio_write`+`pgbuf_wake_flush_waiters` |
| `CkStart` | `logpb_checkpoint:7473-7506` (`LOG_START_CHKPT` assigns `newchkpt_lsa`, `pgbuf_flush_checkpoint` skips `V_TEMP`, `fileio_synchronize_all` skips `V_TEMP`) | Runs concurrently without holding `mutex_extend` |
| `CkWaitExtend` | `logpb_checkpoint:7514-7515` (`disk_lock_extend(); disk_unlock_extend();`, commit `8cd377136e45`) | Acquires and immediately releases `disk_Cache->mutex_extend` |
| `CkFinish` | `logpb_checkpoint:7749-7788` (`logpb_flush_header` advances `chkpt_redo_lsa`; volume loop skips `dwb_synchronize` for `V_TEMP`) | Advances durable checkpoint redo boundary |
| `OSCrash`, `Recover` | Power loss wiping volatile buffer + OS page cache; `log_recovery` + `fileio_synchronize_all` while `!LOG_ISRESTARTED()` | Atomic crash and single-threaded restart recovery |

## Fault Model

| Fault | Status | Detail |
|---|---|---|
| Concurrent background flush (`BgStart`/`BgWrite`) | Modeled | Fires whenever `bufLatch = "none" /\ ~bufFlushing` (both dirty and `NeighborNondirty=TRUE` clean neighbor flushes) |
| Concurrent checkpoint (`CkStart`/`CkWaitExtend`/`CkFinish`) | Modeled | Fires concurrently with volume format, link write, and CLR abort rollback (`extLockOwner = "main"`), gated only by `CkWaitExtend` |
| Volume addition rollback (`LinkAbortUndo`..`RvSyncAndUnformat`) | Modeled | Nondeterministic abort after `LinkSync`, including CLR undo chain jump (`logUndoPending = "format_next_only"`) |
| Sync I/O failure (`TempSyncFail`) | Modeled | Fires at `TempSync` for both DWB on and DWB off |
| OS crash / power loss (`OSCrash`/`Recover`) | Modeled | Fires at any state; wipes page buffer and OS cache, replays redo `>= chkptRedoLsn` and uncompensated undo |
| `ER_INTERRUPTED` in `pgbuf_rv_flush_page` | N/A | `log_sysop_abort:4345` sets `tdes->state = TRAN_UNACTIVE_ABORTED`, so `LOG_ISTRAN_ACTIVE` is false and neither `net_server_wakeup_workers:1064` nor `css_stop_non_log_writer:2464` wakes it with `THREAD_RESUME_DUE_TO_INTERRUPT` |
| Lock timeout / conditional latch / MVCC vacuum / HA apply / nested SP | N/A | Volume header durability uses unconditional page latches and `disk_Cache->mutex_extend`; no MVCC snapshots or row locks |

## Mutants

| Config | Injected Defect | Killed Claim |
|---|---|---|
| `mutant-r1-h1-unfix-before-flush` | r1 `ca8703b09e5f` H1: `disk_format` unfixes dirty before `pgbuf_flush_all` | `CommittedTempVolHeaderDurable` (C1) |
| `mutant-r1-h2-link-no-retry` | r1 `ca8703b09e5f` H2a: `disk_set_link` `pgbuf_flush` returns without retrying after flush wait | `CommittedLinkDurable` (C2) |
| `mutant-r1-h2-abort-no-retry` | r1 `ca8703b09e5f` H2b: `pgbuf_rv_flush_page` `pgbuf_flush` returns without retrying after flush wait | `AbortedLinkUndoneDurable` (C3) |
| `mutant-no-chkpt-extend-barrier` | pre-`8cd377136e45`: `logpb_checkpoint` omits `disk_lock_extend()` barrier at line 7514 | `CrashRecoveryConsistent` (C6) |
| `mutant-dwb-off-ignore-sync-err` | pre-`be19214fb59d`: `disk_format` ignores `dwb_synchronize` error when DWB is off | `CommittedTempVolHeaderDurable` (C1) |
| `mutant-base-no-dwb-skip` | CBRD-27625 pre-fix: `fileio_write_or_add_to_dwb` sends `V_TEMP` data pages to DWB | `NoDataPagesInDwb` (C4) |
| `mutant-base-no-format-sync` | CBRD-27625 pre-fix: `disk_format` omits direct `fileio_synchronize` when DWB on | `CommittedTempVolHeaderDurable` (C1) |
| `mutant-base-chkpt-syncs` | CBRD-27626 pre-fix: `logpb_checkpoint` still fsyncs `V_TEMP` | `NoRuntimeTempVolSync` (C5) |
| `mutant-no-link-sync` | `disk_set_link` omits `disk_sync_if_temporary_purpose` | `CommittedLinkDurable` (C2) |
| `mutant-no-undo-link-sync` | `pgbuf_rv_flush_page` omits `disk_sync_if_temporary_purpose` | `AbortedLinkUndoneDurable` (C3) |
| `mutant-no-recovery-sync` | `Recover` omits `fileio_synchronize_all` | `CrashRecoveryConsistent` (C6) |

## Witnesses

- `witness-commit-both`: reaches `volNextCommitted /\ chkptRedoLsn > logLinkLsn /\ pc = "Recovered"` (`NotBothCommitted` violated).
- `witness-abort-link`: reaches `volTempCommitted /\ ~volNextExists /\ logLinkLsn > 0 /\ chkptRedoLsn > logLinkLsn /\ pc = "Recovered"` (`NotAbortRecovered` violated).
- `witness-ck-waited-extend`: reaches `ckPc = "CkWaitExtend" /\ extLockOwner = "main" /\ pc = "RvSync"` (`NotCkWaitedForExtend` violated — confirms checkpoint actually encounters the `disk_lock_extend` barrier during link rollback sync).

## Dead Expressions (in `Variant = "head"` cfgs)

All dead-expression lines reported under `TempVolDurability.cfg`, `TempVolDurability.head-dwb-off.cfg`, and `TempVolDurability.scale-3.cfg` belong to mutant-only branches or defensive clean-exit arms of `pgbuf_flush_and_wait`:
- `TempVolDurability.tla:158`, `TempVolDurability.tla:159`, `TempVolDurability.tla:160`, `TempVolDurability.tla:161`: `Variant = "mutant-r1-h1-unfix-before-flush"` branch in `TempFlushHeader` (covered by `mutant-r1-h1-unfix-before-flush`).
- `TempVolDurability.tla:181`, `TempVolDurability.tla:182`, `TempVolDurability.tla:183`, `TempVolDurability.tla:184`, `TempVolDurability.tla:185`, `TempVolDurability.tla:186`, `TempVolDurability.tla:187`: `TempFlushAll` action (reachable only in `mutant-r1-h1-unfix-before-flush`).
- `TempVolDurability.tla:201`: `Variant = "mutant-base-no-format-sync"` branch in `TempSyncAndCommit` (covered by `mutant-base-no-format-sync`).
- `TempVolDurability.tla:221`, `TempVolDurability.tla:222`, `TempVolDurability.tla:223`, `TempVolDurability.tla:224`, `TempVolDurability.tla:225`, `TempVolDurability.tla:226`, `TempVolDurability.tla:227`, `TempVolDurability.tla:228`: `Variant = "mutant-dwb-off-ignore-sync-err"` branch in `TempSyncFail` (covered by `mutant-dwb-off-ignore-sync-err`).
- `TempVolDurability.tla:301`, `TempVolDurability.tla:302`, `TempVolDurability.tla:303`, `TempVolDurability.tla:304`: `~bufDirty /\ ~bufFlushing` clean-exit arm of `pgbuf_flush_and_wait` in `LinkFlushStep` (defensive arm for READ-latched/clean callers; `disk_set_link:1142` always calls `pgbuf_set_dirty` while holding `PGBUF_LATCH_WRITE` right before `pgbuf_flush_and_wait`).
- `TempVolDurability.tla:319`, `TempVolDurability.tla:320`, `TempVolDurability.tla:321`: `Variant = "mutant-r1-h2-no-retry-flush"` branch in `LinkFlushWake` (covered by `mutant-r1-h2-link-no-retry`).
- `TempVolDurability.tla:339`: `Variant = "mutant-no-link-sync"` branch in `LinkSync` (covered by `mutant-no-link-sync`).
- `TempVolDurability.tla:416`, `TempVolDurability.tla:417`, `TempVolDurability.tla:418`, `TempVolDurability.tla:419`: `~bufDirty /\ ~bufFlushing` clean-exit arm of `pgbuf_flush_and_wait` in `RvFlushStep` (`pgbuf_rv_flush_page:16005` always calls `pgbuf_set_dirty` while holding `PGBUF_LATCH_WRITE`).
- `TempVolDurability.tla:431`, `TempVolDurability.tla:432`, `TempVolDurability.tla:433`: `Variant = "mutant-r1-h2-no-retry-flush"` branch in `RvFlushWake` (covered by `mutant-r1-h2-abort-no-retry`).
- `TempVolDurability.tla:452`: `Variant = "mutant-no-undo-link-sync"` branch in `RvSyncAndUnformat` (covered by `mutant-no-undo-link-sync`).
- `TempVolDurability.tla:542`, `TempVolDurability.tla:543`, `TempVolDurability.tla:544`: `Variant = "mutant-base-chkpt-syncs"` branch in `CkFinish` (covered by `mutant-base-chkpt-syncs`).
- `TempVolDurability.tla:612`: `Variant = "mutant-no-recovery-sync"` branch in `Recover` (covered by `mutant-no-recovery-sync`).

## Bounds

- Volumes: 1 permanent temporary-purpose volume `V_TEMP` and 1 subsequent permanent volume `V_NEXT`.
- Operations: `MaxOps = 2` (default) and `MaxOps = 3` (`scale-3`, and Apalache `1..3`).
- `OSCrash` fires at most once per trace (`pc # "Recovered"`).

## Trace Validation

Add-only instrumented optdebug build of PR #8961 r2 head `be19214fb59d006f8ddef0772072546f1ed7a97f` (`git diff | /usr/bin/grep -E '^-[^-]'` empty; `libcubrid.so.11.5` sha256 `8441e2390ed49b7ae77ddc67b6fbed45f9f3398c673bc2d6cabd625d6f07b002`):
- `traces/trace-r2-ok.log` (`RunR2Ok`, no delays, default DWB 2M): normal `addvoldb -C -p temp` -> `addvoldb -C -p generic` -> `;checkpoint` on CS optdebug server (`TempFormatReset -> FlushImmediate(dirty=0) -> TempFlushHeader -> TempSyncAndCommit(disk_hdr=valid disk_link=-1) -> LinkStart(next=2) -> FlushImmediate(dirty=0) -> VolHeaderSync(disk_hdr=valid disk_link=2) -> CkStart -> CkWaitExtend -> CkFinish`). Accepted by `TempVolDurabilityTrace.witness-trace-ok.cfg` (14/13 states, depth 12).
- `traces/trace-r2-h1-h2-retry.log` (`RunR2H2Retry`, `CUBRID_TLA_H1_DELAY_MS=2000`, `CUBRID_TLA_BG_FLUSH_DELAY_MS=15000`, `data_buffer_size=16M`, `data_buffer_neighbor_flush_nondirty=yes`, DWB default 2M): verifies H1 closed (`TempSyncAndCommit disk_hdr=valid disk_link=-1`) and live H2a contention + retry (`BgStart(snap_link=-1) -> LinkStart(next=2) -> FlushWaitStart(dirty=1) -> BgWrite(snap_link=-1) -> FlushWaitWake(dirty=1 flushing=0) -> FlushImmediate(dirty=0) -> VolHeaderSync(disk_hdr=valid disk_link=2)`). Accepted by `TempVolDurabilityTrace.witness-trace-h2-retry.cfg` (`Variant = "head"`, 21/20 states, depth 19) and **refused** by `TempVolDurabilityTrace.reject-h2-retry-on-r1.cfg` (`Variant = "mutant-r1-h2-no-retry-flush"`, 13/13 states).
- `traces/trace-r2-bad-swap.log` (`RunR2BadSwap`, corrupted trace swapping `TempSyncAndCommit` ahead of `TempFlushHeader` with re-sequenced `seq=`): **refused** by `TempVolDurabilityTrace.reject-swapped-sync.cfg` (`Variant = "head"`, 2/2 states).
- Unlogged actions in trace runs: `OSCrash`, `Recover` (destructive power-loss fault injection), `TempSyncFail` (I/O error fault), `LinkAbortUndo`/`RvFix`/`RvFlushStep`/`RvFlushWake`/`RvSyncAndUnformat` (covered statically and by TLC `witness-abort-link`, `witness-ck-waited-extend`, `mutant-r1-h2-abort-no-retry`, `mutant-no-undo-link-sync`, `mutant-no-chkpt-extend-barrier`).

## Result

- Date: 2026-12-09
- Run dir: `/home/cubrid/dev/workspace/.git_ignored_dir/scratch/tla/temp-vol-durability-20261209-194356-2375331`
- Final verdict: **`RESULT: OK`**
- PR #8961 r2 head (`be19214fb59d`):
  - `TempVolDurability` (DWB on, `NeighborNondirty=TRUE`, `MaxOps=2`): **PASS** (1,126/432 states, depth 21, 6s)
  - `TempVolDurability.head-dwb-off` (DWB off, `MaxOps=2`): **PASS** (1,126/432 states, depth 21, 5s)
  - `TempVolDurability.scale-3` (DWB on, `MaxOps=3`): **PASS** (4,641/1,707 states, depth 28, 4s)
- Apalache inductive invariant (`TempVolDurability.apalache-indinv`): **PASS** (27s, `IndInv` proved for `DwbEnabled \in BOOLEAN`, `NeighborNondirty \in BOOLEAN`, `MaxOps \in 1..3`)
- TLAPS: TLAPS 요청 없음
- Mutants (11/11): **PASS** (`mutant-r1-h1-unfix-before-flush`, `mutant-r1-h2-link-no-retry`, `mutant-r1-h2-abort-no-retry`, `mutant-no-chkpt-extend-barrier`, `mutant-dwb-off-ignore-sync-err`, `mutant-base-no-dwb-skip`, `mutant-base-no-format-sync`, `mutant-base-chkpt-syncs`, `mutant-no-link-sync`, `mutant-no-undo-link-sync`, `mutant-no-recovery-sync`)
- Witnesses (3/3): **PASS** (`witness-commit-both`, `witness-abort-link`, `witness-ck-waited-extend`)
- Trace validation (4/4): **PASS** (`witness-trace-ok` 14/13, `witness-trace-h2-retry` 21/20, `reject-h2-retry-on-r1` 13/13, `reject-swapped-sync` 2/2)
- Spec sha256:
  - `TempVolDurability.tla`: `4b4bf2297c2f6e64ff08c3b136d6e1332abbfd0948697f26922ccb97b6237724`
  - `TempVolDurabilityTrace.tla`: `882d705d1c44eecd27d50c0209f4de678d270f539239a81ed9db0c0f056ee7e9`
  - `TempVolDurabilityTraceData.tla`: `46dfba201386226d31599d0799ab89cd7ea18f6f9bd3d7c602c7b5bf6e7a8814`

