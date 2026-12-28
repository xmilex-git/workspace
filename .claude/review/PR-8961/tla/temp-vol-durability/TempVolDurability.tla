------------------------- MODULE TempVolDurability -------------------------
(*
 * TLA+ specification of PR #8961 r2 (CBRD-27625 + CBRD-27626, head be19214fb59d):
 * Durability, DWB, checkpoint (with disk_lock_extend barrier), pgbuf_flush_and_wait,
 * background page flush, volume format/link/abort, and crash/recovery protocol for
 * a permanent volume with temporary purposes (V_TEMP).
 *
 * Variants:
 *   "head"                         -- exact PR #8961 r2 head (be19214fb59d)
 *   "mutant-r1-h1-unfix-before-flush" -- r1 ca8703b09e5f H1: disk_format unfixes dirty before pgbuf_flush_all
 *   "mutant-r1-h2-no-retry-flush"  -- r1 ca8703b09e5f H2: pgbuf_flush returns without retrying after flush wait
 *   "mutant-no-chkpt-extend-barrier" -- pre-8cd377136e: logpb_checkpoint omits disk_lock_extend() barrier
 *   "mutant-dwb-off-ignore-sync-err" -- pre-be19214fb5: disk_format ignores dwb_synchronize error when DWB off
 *   "mutant-base-no-dwb-skip"      -- CBRD-27625 pre-fix: fileio_reset_volume sends data pages to DWB
 *   "mutant-base-no-format-sync"   -- CBRD-27625 pre-fix: disk_format omits direct fsync when DWB on
 *   "mutant-no-link-sync"          -- missing disk_sync_if_temporary_purpose in disk_set_link
 *   "mutant-no-undo-link-sync"     -- missing disk_sync_if_temporary_purpose in pgbuf_rv_flush_page
 *   "mutant-base-chkpt-syncs"      -- CBRD-27626 pre-fix: checkpoint / sync_all still fsyncs V_TEMP
 *   "mutant-no-recovery-sync"      -- skips V_TEMP sync even when !LOG_ISRESTARTED()
 *)
\* apalache-type: Variant Str
\* apalache-type: DwbEnabled Bool
\* apalache-type: NeighborNondirty Bool
\* apalache-type: MaxOps Int
\* apalache-type: pc Str
\* apalache-type: bgPc Str
\* apalache-type: ckPc Str
\* apalache-type: restarted Bool
\* apalache-type: crashed Bool
\* apalache-type: opsDone Int
\* apalache-type: volTempExists Bool
\* apalache-type: volTempCommitted Bool
\* apalache-type: volNextExists Bool
\* apalache-type: volNextCommitted Bool
\* apalache-type: extLockOwner Str
\* apalache-type: bufHdr Str
\* apalache-type: bufLink Str
\* apalache-type: bufDirty Bool
\* apalache-type: bufFlushing Bool
\* apalache-type: bufLatch Str
\* apalache-type: snapHdr Str
\* apalache-type: snapLink Str
\* apalache-type: osHdr Str
\* apalache-type: osLink Str
\* apalache-type: diskHdr Str
\* apalache-type: diskLink Str
\* apalache-type: dwbHdr Str
\* apalache-type: dwbDataPages Int
\* apalache-type: logFormatLsn Int
\* apalache-type: logLinkLsn Int
\* apalache-type: logLinkTarget Str
\* apalache-type: logSysopActive Bool
\* apalache-type: logUndoPending Str
\* apalache-type: logNextLsn Int
\* apalache-type: chkptRedoLsn Int
\* apalache-type: chkptStartLsn Int
\* apalache-type: runtimeTempSyncs Int
\* apalache-type: flushWaited Bool
EXTENDS Integers

CONSTANTS Variant, DwbEnabled, NeighborNondirty, MaxOps

VARIABLES pc, bgPc, ckPc, restarted, crashed, opsDone,
          volTempExists, volTempCommitted, volNextExists, volNextCommitted,
          extLockOwner,
          bufHdr, bufLink, bufDirty, bufFlushing, bufLatch,
          snapHdr, snapLink, osHdr, osLink, diskHdr, diskLink,
          dwbHdr, dwbDataPages,
          logFormatLsn, logLinkLsn, logLinkTarget, logSysopActive, logUndoPending,
          logNextLsn, chkptRedoLsn, chkptStartLsn, runtimeTempSyncs, flushWaited

vars == <<pc, bgPc, ckPc, restarted, crashed, opsDone,
          volTempExists, volTempCommitted, volNextExists, volNextCommitted,
          extLockOwner,
          bufHdr, bufLink, bufDirty, bufFlushing, bufLatch,
          snapHdr, snapLink, osHdr, osLink, diskHdr, diskLink,
          dwbHdr, dwbDataPages,
          logFormatLsn, logLinkLsn, logLinkTarget, logSysopActive, logUndoPending,
          logNextLsn, chkptRedoLsn, chkptStartLsn, runtimeTempSyncs, flushWaited>>

IsTempPurpose == restarted /\ volTempExists

Init ==
  /\ pc = "Idle"
  /\ bgPc = "BgIdle"
  /\ ckPc = "CkIdle"
  /\ restarted = TRUE
  /\ crashed = FALSE
  /\ opsDone = 0
  /\ volTempExists = FALSE
  /\ volTempCommitted = FALSE
  /\ volNextExists = FALSE
  /\ volNextCommitted = FALSE
  /\ extLockOwner = "none"
  /\ bufHdr = "none"
  /\ bufLink = "null"
  /\ bufDirty = FALSE
  /\ bufFlushing = FALSE
  /\ bufLatch = "none"
  /\ snapHdr = "none"
  /\ snapLink = "null"
  /\ osHdr = "none"
  /\ osLink = "null"
  /\ diskHdr = "none"
  /\ diskLink = "null"
  /\ dwbHdr = "none"
  /\ dwbDataPages = 0
  /\ logFormatLsn = 0
  /\ logLinkLsn = 0
  /\ logLinkTarget = "null"
  /\ logSysopActive = FALSE
  /\ logUndoPending = "none"
  /\ logNextLsn = 1
  /\ chkptRedoLsn = 0
  /\ chkptStartLsn = 0
  /\ runtimeTempSyncs = 0
  /\ flushWaited = FALSE

\* ---- 1. AddTempVol: disk_add_volume_extension (disk_lock_extend) + disk_add_volume + disk_format ----

\* disk_add_volume_extension:2499 (disk_lock_extend) + disk_add_volume:2386-2400 + disk_format:581-795
TempFormatReset ==
  /\ ~crashed
  /\ pc = "Idle"
  /\ ~volTempExists
  /\ extLockOwner = "none"
  /\ opsDone < MaxOps
  /\ extLockOwner' = "main"
  /\ volTempExists' = TRUE
  /\ logSysopActive' = TRUE
  /\ logUndoPending' = "format_temp"
  /\ logFormatLsn' = logNextLsn
  /\ logNextLsn' = logNextLsn + 1
  /\ bufHdr' = "valid"
  /\ bufLink' = "null"
  /\ bufDirty' = TRUE
  /\ bufLatch' = "main"
  \* fileio_format + dwb_flush_force + fileio_reset_volume write blank page 0 to disk;
  \* pages 1..N-1 bypass DWB unless mutant-base-no-dwb-skip.
  /\ osHdr' = "blank"
  /\ osLink' = "null"
  /\ diskHdr' = "blank"
  /\ diskLink' = "null"
  /\ dwbHdr' = "none"
  /\ dwbDataPages' = IF DwbEnabled /\ Variant = "mutant-base-no-dwb-skip" THEN dwbDataPages + 1 ELSE dwbDataPages
  /\ pc' = "TempFlush"
  /\ UNCHANGED <<bgPc, ckPc, restarted, crashed, opsDone, volTempCommitted,
                 volNextExists, volNextCommitted, bufFlushing, snapHdr, snapLink,
                 logLinkLsn, logLinkTarget, chkptRedoLsn, chkptStartLsn, runtimeTempSyncs, flushWaited>>

\* disk_format:799-801 (be19214fb5): pgbuf_set_dirty(DONT_FREE) -> pgbuf_flush_and_wait -> pgbuf_unfix_and_init
\* mutant-r1-h1-unfix-before-flush (ca8703b09e5f): pgbuf_set_dirty_and_free before pgbuf_flush_all
TempFlushHeader ==
  /\ ~crashed
  /\ pc = "TempFlush"
  /\ bufLatch = "main"
  /\ IF Variant = "mutant-r1-h1-unfix-before-flush"
     THEN /\ bufDirty' = TRUE
          /\ bufLatch' = "none"
          /\ pc' = "TempFlushAll"
          /\ UNCHANGED <<osHdr, osLink>>
     ELSE /\ ~bufFlushing
          /\ osHdr' = bufHdr
          /\ osLink' = bufLink
          /\ bufDirty' = FALSE
          /\ bufLatch' = "none"
          /\ pc' = "TempSync"
  /\ UNCHANGED <<bgPc, ckPc, restarted, crashed, opsDone,
                 volTempExists, volTempCommitted, volNextExists, volNextCommitted, extLockOwner,
                 bufHdr, bufLink, bufFlushing, snapHdr, snapLink, diskHdr, diskLink,
                 dwbHdr, dwbDataPages, logFormatLsn, logLinkLsn, logLinkTarget,
                 logSysopActive, logUndoPending, logNextLsn, chkptRedoLsn, chkptStartLsn,
                 runtimeTempSyncs, flushWaited>>

\* disk_format:811 (only reachable in mutant-r1-h1-unfix-before-flush): pgbuf_flush_all skips !dirty
TempFlushAll ==
  /\ ~crashed
  /\ pc = "TempFlushAll"
  /\ (~bufDirty \/ (~bufFlushing /\ bufLatch = "none"))
  /\ IF ~bufDirty
     THEN /\ pc' = "TempSync"
          /\ UNCHANGED <<bufDirty, osHdr, osLink>>
     ELSE /\ osHdr' = bufHdr
          /\ osLink' = bufLink
          /\ bufDirty' = FALSE
          /\ pc' = "TempSync"
  /\ UNCHANGED <<bgPc, ckPc, restarted, crashed, opsDone,
                 volTempExists, volTempCommitted, volNextExists, volNextCommitted, extLockOwner,
                 bufHdr, bufLink, bufFlushing, bufLatch, snapHdr, snapLink, diskHdr, diskLink,
                 dwbHdr, dwbDataPages, logFormatLsn, logLinkLsn, logLinkTarget,
                 logSysopActive, logUndoPending, logNextLsn, chkptRedoLsn, chkptStartLsn,
                 runtimeTempSyncs, flushWaited>>

\* disk_format:812-833 + disk_add_volume:2440 (log_sysop_commit) + disk_add_volume_extension:2578 (disk_unlock_extend)
TempSyncAndCommit ==
  /\ ~crashed
  /\ pc = "TempSync"
  /\ IF (~DwbEnabled) \/ (DwbEnabled /\ Variant # "mutant-base-no-format-sync")
     THEN /\ diskHdr' = osHdr
          /\ diskLink' = osLink
     ELSE UNCHANGED <<diskHdr, diskLink>>
  /\ volTempCommitted' = TRUE
  /\ logSysopActive' = FALSE
  /\ logUndoPending' = "none"
  /\ extLockOwner' = "none"
  /\ pc' = "Idle"
  /\ UNCHANGED <<bgPc, ckPc, restarted, crashed, opsDone,
                 volTempExists, volNextExists, volNextCommitted,
                 bufHdr, bufLink, bufDirty, bufFlushing, bufLatch, snapHdr, snapLink,
                 osHdr, osLink, dwbHdr, dwbDataPages, logFormatLsn, logLinkLsn, logLinkTarget,
                 logNextLsn, chkptRedoLsn, chkptStartLsn, runtimeTempSyncs, flushWaited>>

\* disk_format:816-833 (sync failure):
\* head (be19214fb5): both dwb_synchronize (DWB off) and fileio_synchronize (DWB on) check error for is_temp_purpose -> goto exit -> log_sysop_abort -> unlock extend
\* mutant-dwb-off-ignore-sync-err: ignores dwb_synchronize error when DWB off and commits with unsynced diskHdr
TempSyncFail ==
  /\ ~crashed
  /\ pc = "TempSync"
  /\ opsDone < MaxOps
  /\ IF (~DwbEnabled /\ Variant = "mutant-dwb-off-ignore-sync-err")
     THEN /\ volTempCommitted' = TRUE
          /\ volTempExists' = TRUE
          /\ logSysopActive' = FALSE
          /\ logUndoPending' = "none"
          /\ extLockOwner' = "none"
          /\ opsDone' = opsDone + 1
          /\ pc' = "Idle"
          /\ UNCHANGED <<bufHdr, bufLink, bufDirty, osHdr, osLink, diskHdr, diskLink, logFormatLsn>>
     ELSE /\ ~bufFlushing
          /\ volTempExists' = FALSE
          /\ volTempCommitted' = FALSE
          /\ bufHdr' = "none"
          /\ bufLink' = "null"
          /\ bufDirty' = FALSE
          /\ osHdr' = "none"
          /\ osLink' = "null"
          /\ diskHdr' = "none"
          /\ diskLink' = "null"
          /\ logFormatLsn' = 0
          /\ logSysopActive' = FALSE
          /\ logUndoPending' = "none"
          /\ extLockOwner' = "none"
          /\ opsDone' = opsDone + 1
          /\ pc' = "Idle"
  /\ UNCHANGED <<bgPc, ckPc, restarted, crashed,
                 volNextExists, volNextCommitted,
                 bufFlushing, bufLatch, snapHdr, snapLink, dwbHdr, dwbDataPages,
                 logLinkLsn, logLinkTarget, logNextLsn, chkptRedoLsn, chkptStartLsn,
                 runtimeTempSyncs, flushWaited>>

\* ---- 2. AddNextVol: disk_add_volume_extension (disk_lock_extend) -> disk_set_link -> commit or abort ----

\* disk_add_volume_extension:2499 (disk_lock_extend) + disk_set_link:1052-1142:
\* acquires PGBUF_LATCH_WRITE (does not wait for bufFlushing), logs RVPGBUF_FLUSH_PAGE + RVDK_LINK_PERM_VOLEXT,
\* updates vhdr->next_volid = V_NEXT, forces log, marks dirty.
LinkStart ==
  /\ ~crashed
  /\ pc = "Idle"
  /\ volTempCommitted
  /\ ~volNextExists
  /\ extLockOwner = "none"
  /\ bufLatch = "none"
  /\ opsDone < MaxOps
  /\ opsDone' = opsDone + 1
  /\ extLockOwner' = "main"
  /\ volNextExists' = TRUE
  /\ logSysopActive' = TRUE
  /\ logUndoPending' = "link_and_format_next"
  /\ logLinkLsn' = logNextLsn
  /\ logNextLsn' = logNextLsn + 1
  /\ logLinkTarget' = "next"
  /\ bufLatch' = "main"
  /\ bufLink' = "next"
  /\ bufDirty' = TRUE
  /\ flushWaited' = FALSE
  /\ pc' = "LinkFlush"
  /\ UNCHANGED <<bgPc, ckPc, restarted, crashed,
                 volTempExists, volTempCommitted, volNextCommitted,
                 bufHdr, bufFlushing, snapHdr, snapLink, osHdr, osLink, diskHdr, diskLink,
                 dwbHdr, dwbDataPages, logFormatLsn, chkptRedoLsn, chkptStartLsn, runtimeTempSyncs>>

\* disk_set_link:1154: pgbuf_flush_and_wait (page_buffer.c:4123-4157) -> pgbuf_unfix
LinkFlushStep ==
  /\ ~crashed
  /\ pc = "LinkFlush"
  /\ bufLatch = "main"
  /\ IF bufDirty /\ ~bufFlushing
     THEN \* pgbuf_bcb_safe_flush_force_unlock -> pgbuf_bcb_flush_with_wal -> loop sees !dirty && !flushing -> unfix
          /\ osHdr' = bufHdr
          /\ osLink' = bufLink
          /\ bufDirty' = FALSE
          /\ bufLatch' = "none"
          /\ flushWaited' = FALSE
          /\ pc' = "LinkSync"
     ELSE IF bufFlushing
     THEN \* pgbuf_bcb_safe_flush_force_unlock (or else branch) -> pgbuf_block_bcb(PGBUF_LATCH_FLUSH)
          /\ flushWaited' = TRUE
          /\ pc' = "LinkFlushWake"
          /\ UNCHANGED <<osHdr, osLink, bufDirty, bufLatch>>
     ELSE \* ~bufDirty /\ ~bufFlushing: exit while loop and unfix
          /\ bufLatch' = "none"
          /\ flushWaited' = FALSE
          /\ pc' = "LinkSync"
          /\ UNCHANGED <<osHdr, osLink, bufDirty>>
  /\ UNCHANGED <<bgPc, ckPc, restarted, crashed, opsDone,
                 volTempExists, volTempCommitted, volNextExists, volNextCommitted, extLockOwner,
                 bufHdr, bufLink, bufFlushing, snapHdr, snapLink, diskHdr, diskLink,
                 dwbHdr, dwbDataPages, logFormatLsn, logLinkLsn, logLinkTarget,
                 logSysopActive, logUndoPending, logNextLsn, chkptRedoLsn, chkptStartLsn, runtimeTempSyncs>>

\* Wakes after BgWrite clears bufFlushing:
\* head (be19214fb5): pgbuf_flush_and_wait re-locks BCB and re-checks while (dirty || flushing) -> LinkFlush
\* mutant-r1-h2-no-retry-flush (ca8703b09e5f): old pgbuf_flush returns without retrying -> unfixes dirty!
LinkFlushWake ==
  /\ ~crashed
  /\ pc = "LinkFlushWake"
  /\ ~bufFlushing
  /\ IF Variant = "mutant-r1-h2-no-retry-flush"
     THEN /\ bufLatch' = "none"
          /\ flushWaited' = FALSE
          /\ pc' = "LinkSync"
     ELSE /\ flushWaited' = FALSE
          /\ pc' = "LinkFlush"
          /\ UNCHANGED bufLatch
  /\ UNCHANGED <<bgPc, ckPc, restarted, crashed, opsDone,
                 volTempExists, volTempCommitted, volNextExists, volNextCommitted, extLockOwner,
                 bufHdr, bufLink, bufDirty, bufFlushing, snapHdr, snapLink,
                 osHdr, osLink, diskHdr, diskLink, dwbHdr, dwbDataPages,
                 logFormatLsn, logLinkLsn, logLinkTarget, logSysopActive, logUndoPending,
                 logNextLsn, chkptRedoLsn, chkptStartLsn, runtimeTempSyncs>>

\* disk_set_link:1165: disk_sync_if_temporary_purpose(V_TEMP)
LinkSync ==
  /\ ~crashed
  /\ pc = "LinkSync"
  /\ IF Variant # "mutant-no-link-sync" /\ IsTempPurpose
     THEN /\ diskHdr' = osHdr
          /\ diskLink' = osLink
     ELSE UNCHANGED <<diskHdr, diskLink>>
  /\ pc' = "LinkDecide"
  /\ UNCHANGED <<bgPc, ckPc, restarted, crashed, opsDone,
                 volTempExists, volTempCommitted, volNextExists, volNextCommitted, extLockOwner,
                 bufHdr, bufLink, bufDirty, bufFlushing, bufLatch, snapHdr, snapLink,
                 osHdr, osLink, dwbHdr, dwbDataPages, logFormatLsn, logLinkLsn, logLinkTarget,
                 logSysopActive, logUndoPending, logNextLsn, chkptRedoLsn, chkptStartLsn,
                 runtimeTempSyncs, flushWaited>>

\* disk_add_volume:2440 (log_sysop_commit) + disk_add_volume_extension:2578 (disk_unlock_extend)
LinkCommit ==
  /\ ~crashed
  /\ pc = "LinkDecide"
  /\ volNextCommitted' = TRUE
  /\ logSysopActive' = FALSE
  /\ logUndoPending' = "none"
  /\ extLockOwner' = "none"
  /\ pc' = "Idle"
  /\ UNCHANGED <<bgPc, ckPc, restarted, crashed, opsDone,
                 volTempExists, volTempCommitted, volNextExists,
                 bufHdr, bufLink, bufDirty, bufFlushing, bufLatch, snapHdr, snapLink,
                 osHdr, osLink, diskHdr, diskLink, dwbHdr, dwbDataPages,
                 logFormatLsn, logLinkLsn, logLinkTarget, logNextLsn,
                 chkptRedoLsn, chkptStartLsn, runtimeTempSyncs, flushWaited>>

\* disk_add_volume:2447 (log_sysop_abort):
\* Step 1 = disk_rv_undoredo_link restores next_volid=null, writes LOG_COMPENSATE (CLR) jumping over RVDK_LINK_PERM_VOLEXT
\* (so recovery undo will only run disk_rv_undo_format, NOT disk_rv_undoredo_link again!), marks dirty, unfixes.
\* Note: extLockOwner remains "main" throughout log_sysop_abort!
LinkAbortUndo ==
  /\ ~crashed
  /\ pc = "LinkDecide"
  /\ bufLatch = "none"
  /\ bufLink' = "null"
  /\ bufDirty' = TRUE
  /\ logLinkLsn' = logNextLsn
  /\ logNextLsn' = logNextLsn + 1
  /\ logLinkTarget' = "null"
  /\ logUndoPending' = "format_next_only"
  /\ pc' = "RvFlushFix"
  /\ UNCHANGED <<bgPc, ckPc, restarted, crashed, opsDone,
                 volTempExists, volTempCommitted, volNextExists, volNextCommitted, extLockOwner,
                 bufHdr, bufFlushing, bufLatch, snapHdr, snapLink, osHdr, osLink,
                 diskHdr, diskLink, dwbHdr, dwbDataPages, logFormatLsn, logSysopActive,
                 chkptRedoLsn, chkptStartLsn, runtimeTempSyncs, flushWaited>>

\* pgbuf_rv_flush_page:15994-16005: pgbuf_fix(WRITE) without waiting for bufFlushing, pgbuf_set_dirty(DONT_FREE)
RvFix ==
  /\ ~crashed
  /\ pc = "RvFlushFix"
  /\ bufLatch = "none"
  /\ bufLatch' = "main"
  /\ bufDirty' = TRUE
  /\ flushWaited' = FALSE
  /\ pc' = "RvFlush"
  /\ UNCHANGED <<bgPc, ckPc, restarted, crashed, opsDone,
                 volTempExists, volTempCommitted, volNextExists, volNextCommitted, extLockOwner,
                 bufHdr, bufLink, bufFlushing, snapHdr, snapLink, osHdr, osLink,
                 diskHdr, diskLink, dwbHdr, dwbDataPages, logFormatLsn, logLinkLsn, logLinkTarget,
                 logSysopActive, logUndoPending, logNextLsn, chkptRedoLsn, chkptStartLsn, runtimeTempSyncs>>

\* pgbuf_rv_flush_page:16012-16014: pgbuf_flush_and_wait -> pgbuf_unfix
RvFlushStep ==
  /\ ~crashed
  /\ pc = "RvFlush"
  /\ bufLatch = "main"
  /\ IF bufDirty /\ ~bufFlushing
     THEN /\ osHdr' = bufHdr
          /\ osLink' = bufLink
          /\ bufDirty' = FALSE
          /\ bufLatch' = "none"
          /\ flushWaited' = FALSE
          /\ pc' = "RvSync"
     ELSE IF bufFlushing
     THEN /\ flushWaited' = TRUE
          /\ pc' = "RvFlushWake"
          /\ UNCHANGED <<osHdr, osLink, bufDirty, bufLatch>>
     ELSE /\ bufLatch' = "none"
          /\ flushWaited' = FALSE
          /\ pc' = "RvSync"
          /\ UNCHANGED <<osHdr, osLink, bufDirty>>
  /\ UNCHANGED <<bgPc, ckPc, restarted, crashed, opsDone,
                 volTempExists, volTempCommitted, volNextExists, volNextCommitted, extLockOwner,
                 bufHdr, bufLink, bufFlushing, snapHdr, snapLink, diskHdr, diskLink,
                 dwbHdr, dwbDataPages, logFormatLsn, logLinkLsn, logLinkTarget,
                 logSysopActive, logUndoPending, logNextLsn, chkptRedoLsn, chkptStartLsn, runtimeTempSyncs>>

RvFlushWake ==
  /\ ~crashed
  /\ pc = "RvFlushWake"
  /\ ~bufFlushing
  /\ IF Variant = "mutant-r1-h2-no-retry-flush"
     THEN /\ bufLatch' = "none"
          /\ flushWaited' = FALSE
          /\ pc' = "RvSync"
     ELSE /\ flushWaited' = FALSE
          /\ pc' = "RvFlush"
          /\ UNCHANGED bufLatch
  /\ UNCHANGED <<bgPc, ckPc, restarted, crashed, opsDone,
                 volTempExists, volTempCommitted, volNextExists, volNextCommitted, extLockOwner,
                 bufHdr, bufLink, bufDirty, bufFlushing, snapHdr, snapLink,
                 osHdr, osLink, diskHdr, diskLink, dwbHdr, dwbDataPages,
                 logFormatLsn, logLinkLsn, logLinkTarget, logSysopActive, logUndoPending,
                 logNextLsn, chkptRedoLsn, chkptStartLsn, runtimeTempSyncs>>

\* pgbuf_rv_flush_page:16015 (disk_sync_if_temporary_purpose) + disk_rv_undo_format + LOG_SYSOP_END_ABORT
\* + disk_add_volume_extension:2546 (disk_unlock_extend)
RvSyncAndUnformat ==
  /\ ~crashed
  /\ pc = "RvSync"
  /\ IF Variant # "mutant-no-undo-link-sync" /\ IsTempPurpose
     THEN /\ diskHdr' = osHdr
          /\ diskLink' = osLink
     ELSE UNCHANGED <<diskHdr, diskLink>>
  /\ volNextExists' = FALSE
  /\ volNextCommitted' = FALSE
  /\ logSysopActive' = FALSE
  /\ logUndoPending' = "none"
  /\ extLockOwner' = "none"
  /\ pc' = "Idle"
  /\ UNCHANGED <<bgPc, ckPc, restarted, crashed, opsDone,
                 volTempExists, volTempCommitted,
                 bufHdr, bufLink, bufDirty, bufFlushing, bufLatch, snapHdr, snapLink,
                 osHdr, osLink, dwbHdr, dwbDataPages, logFormatLsn, logLinkLsn, logLinkTarget,
                 logNextLsn, chkptRedoLsn, chkptStartLsn, runtimeTempSyncs, flushWaited>>

\* ---- 3. BgFlusher: page flush daemon (pgbuf_flush_page_and_neighbors_fb -> pgbuf_bcb_flush_with_wal) ----

BgStart ==
  /\ ~crashed
  /\ bgPc = "BgIdle"
  /\ volTempExists
  /\ bufHdr # "none"
  /\ bufLatch = "none"
  /\ ~bufFlushing
  /\ (bufDirty \/ NeighborNondirty)
  /\ bufFlushing' = TRUE
  /\ bufDirty' = FALSE
  /\ snapHdr' = bufHdr
  /\ snapLink' = bufLink
  /\ bgPc' = "BgWriting"
  /\ UNCHANGED <<pc, ckPc, restarted, crashed, opsDone,
                 volTempExists, volTempCommitted, volNextExists, volNextCommitted, extLockOwner,
                 bufHdr, bufLink, bufLatch, osHdr, osLink, diskHdr, diskLink,
                 dwbHdr, dwbDataPages, logFormatLsn, logLinkLsn, logLinkTarget,
                 logSysopActive, logUndoPending, logNextLsn, chkptRedoLsn, chkptStartLsn,
                 runtimeTempSyncs, flushWaited>>

BgWrite ==
  /\ ~crashed
  /\ bgPc = "BgWriting"
  /\ osHdr' = snapHdr
  /\ osLink' = snapLink
  /\ bufFlushing' = FALSE
  /\ snapHdr' = "none"
  /\ snapLink' = "null"
  /\ bgPc' = "BgIdle"
  /\ UNCHANGED <<pc, ckPc, restarted, crashed, opsDone,
                 volTempExists, volTempCommitted, volNextExists, volNextCommitted, extLockOwner,
                 bufHdr, bufLink, bufDirty, bufLatch, diskHdr, diskLink,
                 dwbHdr, dwbDataPages, logFormatLsn, logLinkLsn, logLinkTarget,
                 logSysopActive, logUndoPending, logNextLsn, chkptRedoLsn, chkptStartLsn,
                 runtimeTempSyncs, flushWaited>>

\* ---- 4. Checkpoint: logpb_checkpoint (commit 8cd377136e adds disk_lock_extend barrier at line 7514) ----

\* logpb_checkpoint:7473 (LOG_START_CHKPT assigns newchkpt_lsa) + 7496 (pgbuf_flush_checkpoint skips V_TEMP)
\* + 7503 (fileio_synchronize_all skips V_TEMP). Can start CONCURRENTLY with volume extension / sysop!
CkStart ==
  /\ ~crashed
  /\ ckPc = "CkIdle"
  /\ volTempExists
  /\ opsDone < MaxOps
  /\ chkptStartLsn' = logNextLsn
  /\ opsDone' = opsDone + 1
  /\ ckPc' = "CkWaitExtend"
  /\ UNCHANGED <<pc, bgPc, restarted, crashed,
                 volTempExists, volTempCommitted, volNextExists, volNextCommitted, extLockOwner,
                 bufHdr, bufLink, bufDirty, bufFlushing, bufLatch, snapHdr, snapLink,
                 osHdr, osLink, diskHdr, diskLink, dwbHdr, dwbDataPages,
                 logFormatLsn, logLinkLsn, logLinkTarget, logSysopActive, logUndoPending,
                 logNextLsn, chkptRedoLsn, runtimeTempSyncs, flushWaited>>

\* logpb_checkpoint:7514-7515: disk_lock_extend(); disk_unlock_extend();
\* Waits for any in-flight volume format / link write / link rollback sync to finish and release mutex_extend.
CkWaitExtend ==
  /\ ~crashed
  /\ ckPc = "CkWaitExtend"
  /\ (Variant = "mutant-no-chkpt-extend-barrier" \/ extLockOwner = "none")
  /\ ckPc' = "CkFlushHeader"
  /\ UNCHANGED <<pc, bgPc, restarted, crashed, opsDone,
                 volTempExists, volTempCommitted, volNextExists, volNextCommitted, extLockOwner,
                 bufHdr, bufLink, bufDirty, bufFlushing, bufLatch, snapHdr, snapLink,
                 osHdr, osLink, diskHdr, diskLink, dwbHdr, dwbDataPages,
                 logFormatLsn, logLinkLsn, logLinkTarget, logSysopActive, logUndoPending,
                 logNextLsn, chkptRedoLsn, chkptStartLsn, runtimeTempSyncs, flushWaited>>

\* logpb_checkpoint:7749 (logpb_flush_header advances chkpt_redo_lsa) + 7785 (skips dwb_synchronize for V_TEMP)
CkFinish ==
  /\ ~crashed
  /\ ckPc = "CkFlushHeader"
  /\ chkptRedoLsn' = chkptStartLsn
  /\ IF Variant = "mutant-base-chkpt-syncs"
     THEN /\ diskHdr' = osHdr
          /\ diskLink' = osLink
          /\ runtimeTempSyncs' = runtimeTempSyncs + 1
     ELSE UNCHANGED <<diskHdr, diskLink, runtimeTempSyncs>>
  /\ ckPc' = "CkIdle"
  /\ UNCHANGED <<pc, bgPc, restarted, crashed, opsDone,
                 volTempExists, volTempCommitted, volNextExists, volNextCommitted, extLockOwner,
                 bufHdr, bufLink, bufDirty, bufFlushing, bufLatch, snapHdr, snapLink,
                 osHdr, osLink, dwbHdr, dwbDataPages, logFormatLsn, logLinkLsn, logLinkTarget,
                 logSysopActive, logUndoPending, logNextLsn, chkptStartLsn, flushWaited>>

\* ---- 5. OSCrash & Recovery ----

OSCrash ==
  /\ ~crashed
  /\ pc # "Recovered"
  /\ volTempExists
  /\ crashed' = TRUE
  /\ restarted' = FALSE
  /\ pc' = "Recover"
  /\ bgPc' = "BgIdle"
  /\ ckPc' = "CkIdle"
  /\ extLockOwner' = "none"
  /\ bufHdr' = diskHdr
  /\ bufLink' = diskLink
  /\ bufDirty' = FALSE
  /\ bufFlushing' = FALSE
  /\ bufLatch' = "none"
  /\ snapHdr' = "none"
  /\ snapLink' = "null"
  /\ osHdr' = diskHdr
  /\ osLink' = diskLink
  /\ flushWaited' = FALSE
  /\ UNCHANGED <<opsDone, volTempExists, volTempCommitted, volNextExists, volNextCommitted,
                 diskHdr, diskLink, dwbHdr, dwbDataPages,
                 logFormatLsn, logLinkLsn, logLinkTarget, logSysopActive, logUndoPending,
                 logNextLsn, chkptRedoLsn, chkptStartLsn, runtimeTempSyncs>>

\* log_recovery: replays redo from chkptRedoLsn, undoes remaining uncompensated sysop records,
\* then calls fileio_synchronize_all (!LOG_ISRESTARTED()).
\* Note: if logUndoPending = "format_next_only", the CLR from disk_rv_undoredo_link already skipped
\* RVDK_LINK_PERM_VOLEXT in the undo chain, so recovery only undoes disk_rv_undo_format (deletes V_NEXT)
\* and relies on redoLink (if CLR >= chkptRedoLsn) OR durable diskLink for V_TEMP's header!
Recover ==
  /\ crashed
  /\ pc = "Recover"
  /\ LET redoFormat == (logFormatLsn > 0 /\ logFormatLsn >= chkptRedoLsn)
         redoLink   == (logLinkLsn > 0 /\ logLinkLsn >= chkptRedoLsn)
         undoTemp   == (logSysopActive /\ logUndoPending = "format_temp")
         undoLink   == (logSysopActive /\ logUndoPending = "link_and_format_next")
         undoNext   == (logSysopActive /\ logUndoPending \in {"link_and_format_next", "format_next_only"})
         hdrAfter   == IF undoTemp THEN "none"
                       ELSE IF redoFormat THEN "valid"
                       ELSE diskHdr
         linkAfter  == IF undoTemp THEN "null"
                       ELSE IF undoLink THEN "null"
                       ELSE IF redoLink THEN logLinkTarget
                       ELSE diskLink
     IN
       /\ volTempExists' = IF undoTemp THEN FALSE ELSE volTempExists
       /\ volTempCommitted' = IF undoTemp THEN FALSE ELSE volTempCommitted
       /\ volNextExists' = IF undoNext THEN FALSE ELSE volNextExists
       /\ volNextCommitted' = IF undoNext THEN FALSE ELSE volNextCommitted
       /\ bufHdr' = hdrAfter
       /\ bufLink' = linkAfter
       /\ osHdr' = hdrAfter
       /\ osLink' = linkAfter
       /\ IF Variant # "mutant-no-recovery-sync"
          THEN /\ diskHdr' = hdrAfter
               /\ diskLink' = linkAfter
          ELSE UNCHANGED <<diskHdr, diskLink>>
       /\ logFormatLsn' = IF undoTemp THEN 0 ELSE logFormatLsn
       /\ logLinkLsn' = IF undoTemp \/ undoNext THEN 0 ELSE logLinkLsn
       /\ logLinkTarget' = linkAfter
       /\ logSysopActive' = FALSE
       /\ logUndoPending' = "none"
       /\ crashed' = FALSE
       /\ restarted' = TRUE
       /\ pc' = "Recovered"
       /\ UNCHANGED <<bgPc, ckPc, opsDone, extLockOwner, bufDirty, bufFlushing, bufLatch,
                      snapHdr, snapLink, dwbHdr, dwbDataPages,
                      logNextLsn, chkptRedoLsn, chkptStartLsn, runtimeTempSyncs, flushWaited>>

Done ==
  /\ ~crashed
  /\ (pc = "Recovered" \/ (pc = "Idle" /\ bgPc = "BgIdle" /\ ckPc = "CkIdle" /\ opsDone = MaxOps))
  /\ UNCHANGED vars

Next ==
  \/ TempFormatReset
  \/ TempFlushHeader
  \/ TempFlushAll
  \/ TempSyncAndCommit
  \/ TempSyncFail
  \/ LinkStart
  \/ LinkFlushStep
  \/ LinkFlushWake
  \/ LinkSync
  \/ LinkCommit
  \/ LinkAbortUndo
  \/ RvFix
  \/ RvFlushStep
  \/ RvFlushWake
  \/ RvSyncAndUnformat
  \/ BgStart
  \/ BgWrite
  \/ CkStart
  \/ CkWaitExtend
  \/ CkFinish
  \/ OSCrash
  \/ Recover
  \/ Done

Spec == Init /\ [][Next]_vars

\* ---- Claims (Safety Properties) ----

TypeOK ==
  /\ pc \in {"Idle", "TempFlush", "TempFlushAll", "TempSync",
             "LinkFlush", "LinkFlushWake", "LinkSync", "LinkDecide",
             "RvFlushFix", "RvFlush", "RvFlushWake", "RvSync", "Recover", "Recovered"}
  /\ bgPc \in {"BgIdle", "BgWriting"}
  /\ ckPc \in {"CkIdle", "CkWaitExtend", "CkFlushHeader"}
  /\ restarted \in BOOLEAN
  /\ crashed \in BOOLEAN
  /\ opsDone \in 0..MaxOps
  /\ volTempExists \in BOOLEAN
  /\ volTempCommitted \in BOOLEAN
  /\ volNextExists \in BOOLEAN
  /\ volNextCommitted \in BOOLEAN
  /\ extLockOwner \in {"none", "main"}
  /\ bufHdr \in {"none", "blank", "valid"}
  /\ bufLink \in {"null", "next"}
  /\ bufDirty \in BOOLEAN
  /\ bufFlushing \in BOOLEAN
  /\ bufLatch \in {"none", "main"}
  /\ snapHdr \in {"none", "blank", "valid"}
  /\ snapLink \in {"null", "next"}
  /\ osHdr \in {"none", "blank", "valid"}
  /\ osLink \in {"null", "next"}
  /\ diskHdr \in {"none", "blank", "valid"}
  /\ diskLink \in {"null", "next"}
  /\ dwbHdr \in {"none", "blank"}
  /\ dwbDataPages \in 0..MaxOps
  /\ logFormatLsn \in 0..(MaxOps * 4 + 2)
  /\ logLinkLsn \in 0..(MaxOps * 4 + 2)
  /\ logLinkTarget \in {"null", "next"}
  /\ logSysopActive \in BOOLEAN
  /\ logUndoPending \in {"none", "format_temp", "link_and_format_next", "format_next_only"}
  /\ logNextLsn \in 1..(MaxOps * 4 + 3)
  /\ chkptRedoLsn \in 0..(MaxOps * 4 + 2)
  /\ chkptStartLsn \in 0..(MaxOps * 4 + 2)
  /\ runtimeTempSyncs \in 0..MaxOps
  /\ flushWaited \in BOOLEAN

\* C1 (CBRD-27625): Once V_TEMP is committed, its valid header is on disk (durable)
CommittedTempVolHeaderDurable ==
  volTempCommitted => diskHdr = "valid"

\* C2 (CBRD-27626): Once V_NEXT is committed after V_TEMP, V_TEMP's durable header links V_NEXT
CommittedLinkDurable ==
  volNextCommitted => diskLink = "next"

\* C3 (CBRD-27626): When no sysop is active and V_NEXT does not exist (committed or after abort),
\* V_TEMP's durable header does NOT point to a deleted/nonexistent V_NEXT
AbortedLinkUndoneDurable ==
  (volTempCommitted /\ ~logSysopActive /\ ~volNextExists) => diskLink = "null"

\* C4 (CBRD-27625): Non-header pages of V_TEMP never enter DWB
NoDataPagesInDwb ==
  dwbDataPages = 0

\* C5 (CBRD-27626): Checkpoint / sync_all never fsyncs V_TEMP while server runs
NoRuntimeTempVolSync ==
  runtimeTempSyncs = 0

\* C6 (CBRD-27625/27626): After crash recovery completes, durable disk state matches committed volumes
CrashRecoveryConsistent ==
  pc = "Recovered" =>
    /\ (volTempExists <=> volTempCommitted)
    /\ (volTempCommitted => diskHdr = "valid")
    /\ (volNextExists <=> volNextCommitted)
    /\ (volNextCommitted => diskLink = "next")
    /\ (volTempCommitted /\ ~volNextCommitted => diskLink = "null")

\* ---- Inductive Invariant (for Apalache & TLC, Variant = "head") ----

WfPhase ==
  /\ (crashed <=> (pc = "Recover"))
  /\ (restarted <=> ~crashed)
  /\ (bgPc = "BgWriting" <=> bufFlushing)
  /\ (bgPc = "BgIdle" => snapHdr = "none" /\ snapLink = "null")
  /\ (bgPc = "BgWriting" => volTempExists /\ snapHdr = "valid")
  /\ (crashed => bgPc = "BgIdle" /\ ckPc = "CkIdle" /\ extLockOwner = "none" /\ bufLatch = "none" /\ ~bufDirty /\ ~bufFlushing /\ ~flushWaited)
  /\ (pc = "Idle" => extLockOwner = "none" /\ bufLatch = "none" /\ ~logSysopActive /\ logUndoPending = "none" /\ ~flushWaited)
  /\ (pc = "Recovered" => extLockOwner = "none" /\ bufLatch = "none" /\ ~logSysopActive /\ logUndoPending = "none" /\ ~flushWaited)
  /\ (pc \notin {"Idle", "Recover", "Recovered"} => extLockOwner = "main")
  /\ (pc \in {"TempFlush", "LinkFlush", "LinkFlushWake", "RvFlush", "RvFlushWake"} => bufLatch = "main" /\ bufDirty)
  /\ (pc \notin {"TempFlush", "LinkFlush", "LinkFlushWake", "RvFlush", "RvFlushWake"} => bufLatch = "none")
  /\ (pc \in {"LinkFlushWake", "RvFlushWake"} => flushWaited)
  /\ (pc \notin {"LinkFlushWake", "RvFlushWake"} => ~flushWaited)
  /\ (pc # "TempFlushAll")

WfVolumes ==
  /\ (volTempCommitted => volTempExists)
  /\ (volNextCommitted => volNextExists /\ volTempCommitted)
  /\ (volNextExists => volTempCommitted)
  /\ (~volTempExists =>
        /\ bufHdr = "none" /\ bufLink = "null" /\ ~bufDirty /\ ~bufFlushing
        /\ osHdr = "none" /\ osLink = "null" /\ diskHdr = "none" /\ diskLink = "null"
        /\ logFormatLsn = 0 /\ logLinkLsn = 0 /\ logLinkTarget = "null"
        /\ ~logSysopActive /\ logUndoPending = "none"
        /\ extLockOwner = "none"
        /\ pc \in {"Idle", "Recovered"})
  /\ (volTempExists /\ ~crashed => bufHdr = "valid" /\ osHdr \in {"blank", "valid"} /\ diskHdr \in {"blank", "valid"})
  /\ (volTempExists /\ crashed => bufHdr = diskHdr /\ osHdr = diskHdr /\ bufLink = diskLink /\ osLink = diskLink /\ diskHdr \in {"blank", "valid"})
  /\ (volTempExists => logFormatLsn > 0 /\ logFormatLsn < logNextLsn)
  /\ (volTempCommitted => osHdr = "valid" /\ diskHdr = "valid")
  /\ (logSysopActive <=> logUndoPending # "none")
  /\ (logUndoPending = "format_temp" <=> (volTempExists /\ ~volTempCommitted))
  /\ (logUndoPending \in {"link_and_format_next", "format_next_only"} <=> (volNextExists /\ ~volNextCommitted))
  /\ (pc = "TempFlush" => volTempExists /\ ~volTempCommitted /\ logSysopActive /\ logUndoPending = "format_temp" /\ osHdr = "blank" /\ diskHdr = "blank" /\ bgPc = "BgIdle" /\ ~bufFlushing)
  /\ (~volTempCommitted => bufLink = "null" /\ osLink = "null" /\ diskLink = "null" /\ logLinkLsn = 0 /\ logLinkTarget = "null")
  /\ (~volTempCommitted /\ bgPc = "BgWriting" => snapLink = "null")
  /\ (pc = "TempSync" => volTempExists /\ ~volTempCommitted /\ logSysopActive /\ logUndoPending = "format_temp" /\ osHdr = "valid" /\ diskHdr = "blank")
  /\ (pc \in {"LinkFlush", "LinkFlushWake", "LinkSync", "LinkDecide"} =>
        volTempCommitted /\ volNextExists /\ ~volNextCommitted /\ logSysopActive /\ logUndoPending = "link_and_format_next" /\ logLinkTarget = "next" /\ logLinkLsn > 0 /\ logLinkLsn < logNextLsn /\ bufLink = "next")
  /\ (pc \in {"RvFlushFix", "RvFlush", "RvFlushWake", "RvSync"} =>
        volTempCommitted /\ volNextExists /\ ~volNextCommitted /\ logSysopActive /\ logUndoPending = "format_next_only" /\ logLinkTarget = "null" /\ logLinkLsn > 0 /\ logLinkLsn < logNextLsn /\ bufLink = "null")
  /\ (pc \in {"LinkSync", "LinkDecide"} => osLink = "next")
  /\ (pc = "LinkDecide" => diskLink = "next")
  /\ (pc = "RvSync" => osLink = "null")
  /\ (volNextCommitted => bufLink = "next" /\ osLink = "next" /\ diskLink = "next" /\ logLinkTarget = "next" /\ logLinkLsn > 0 /\ logLinkLsn < logNextLsn)
  /\ (volTempCommitted /\ ~logSysopActive /\ ~volNextExists => bufLink = "null" /\ osLink = "null" /\ diskLink = "null" /\ logLinkTarget = "null")
  /\ (bgPc = "BgWriting" /\ volTempCommitted /\ ~logSysopActive /\ volNextCommitted => snapLink = "next")
  /\ (bgPc = "BgWriting" /\ volTempCommitted /\ ~logSysopActive /\ ~volNextExists => snapLink = "null")
  /\ (bgPc = "BgWriting" /\ pc = "RvSync" => snapLink = "null")
  /\ (bgPc = "BgWriting" /\ pc \in {"LinkSync", "LinkDecide"} => snapLink = "next")
  \* Key barrier invariant established by CkWaitExtend (disk_lock_extend):
  \* Once checkpoint passes CkWaitExtend (ckPc = "CkFlushHeader"), chkptStartLsn <= logLinkLsn whenever a CLR undo
  \* is still pending sync (format_next_only), because any CLR created before CkWaitExtend already completed RvSyncAndUnformat!
  /\ (ckPc = "CkFlushHeader" /\ logUndoPending = "format_next_only" => chkptStartLsn <= logLinkLsn)
  /\ (logUndoPending = "format_next_only" => logLinkLsn > 0 /\ logLinkLsn < logNextLsn /\ logLinkTarget = "null" /\ chkptRedoLsn <= logLinkLsn)
  /\ (ckPc \in {"CkWaitExtend", "CkFlushHeader"} => chkptStartLsn <= logNextLsn)
  /\ (chkptRedoLsn <= logNextLsn)
  /\ (~volTempExists /\ pc # "Recovered" => logNextLsn <= 1 + opsDone * 2)
  /\ (volTempExists /\ pc # "Recovered" => logNextLsn <= 2 + opsDone * 2)
  /\ (pc \in {"LinkFlush", "LinkFlushWake", "LinkSync", "LinkDecide"} => logNextLsn <= 1 + opsDone * 2)
  /\ (pc \in {"Recover", "Recovered"} => logNextLsn <= MaxOps * 2 + 2)
  /\ (dwbHdr = "none")
  /\ (opsDone <= MaxOps)

IndInv ==
  /\ TypeOK
  /\ WfPhase
  /\ WfVolumes
  /\ CommittedTempVolHeaderDurable
  /\ CommittedLinkDurable
  /\ AbortedLinkUndoneDurable
  /\ NoDataPagesInDwb
  /\ NoRuntimeTempVolSync
  /\ CrashRecoveryConsistent

\* ---- Witnesses ----
NotBothCommitted == ~(volNextCommitted /\ chkptRedoLsn > logLinkLsn /\ pc = "Recovered")
NotAbortRecovered == ~(volTempCommitted /\ ~volNextExists /\ logLinkLsn > 0 /\ chkptRedoLsn > logLinkLsn /\ pc = "Recovered")
NotCkWaitedForExtend == ~(ckPc = "CkWaitExtend" /\ extLockOwner = "main" /\ pc = "RvSync")

\* ---- Apalache CInit (for Variant = "head") ----
CInit ==
  /\ Variant = "head"
  /\ DwbEnabled \in BOOLEAN
  /\ NeighborNondirty \in BOOLEAN
  /\ MaxOps \in Nat /\ MaxOps >= 1 /\ MaxOps <= 3

=============================================================================
