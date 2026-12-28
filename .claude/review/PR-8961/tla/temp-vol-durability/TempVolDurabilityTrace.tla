----------------------- MODULE TempVolDurabilityTrace -----------------------
(* Trace validation for TempVolDurability against runs of the add-only
   instrumented PR #8961 r2 optdebug build (be19214fb59d).
   Accepted iff TLC reaches i = Len(TraceLog), violating TraceNotDone. *)
EXTENDS TempVolDurability, TempVolDurabilityTraceData, Sequences

CONSTANT TraceLog
VARIABLES i, tempFlushedDone
TVars == <<vars, i, tempFlushedDone>>

TInit == Init /\ i = 0 /\ tempFlushedDone = FALSE

Ev == TraceLog[i + 1]

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ /\ Ev.a = "TempFormatReset"
        /\ ~tempFlushedDone
        /\ TempFormatReset
        /\ tempFlushedDone' = FALSE
     \/ /\ Ev.a = "FlushImmediate"
        /\ pc = "TempFlush"
        /\ ~tempFlushedDone
        /\ Ev.dirty = 0
        /\ UNCHANGED vars
        /\ tempFlushedDone' = TRUE
     \/ /\ Ev.a = "TempFlushHeader"
        /\ pc = "TempFlush"
        /\ tempFlushedDone
        /\ TempFlushHeader
        /\ tempFlushedDone' = FALSE
     \/ /\ Ev.a = "TempSyncAndCommit"
        /\ ~tempFlushedDone
        /\ TempSyncAndCommit
        /\ diskHdr' = Ev.disk_hdr
        /\ ((diskLink' = "null") <=> (Ev.disk_link = -1))
        /\ tempFlushedDone' = FALSE
     \/ /\ Ev.a = "LinkStart"
        /\ ~tempFlushedDone
        /\ LinkStart
        /\ tempFlushedDone' = FALSE
     \/ /\ Ev.a = "FlushImmediate"
        /\ pc = "LinkFlush"
        /\ ~tempFlushedDone
        /\ LinkFlushStep
        /\ ~flushWaited'
        /\ (bufDirty' <=> (Ev.dirty = 1))
        /\ tempFlushedDone' = FALSE
     \/ /\ Ev.a = "FlushWaitStart"
        /\ pc = "LinkFlush"
        /\ ~tempFlushedDone
        /\ LinkFlushStep
        /\ flushWaited'
        /\ tempFlushedDone' = FALSE
     \/ /\ Ev.a = "FlushWaitWake"
        /\ pc = "LinkFlushWake"
        /\ ~tempFlushedDone
        /\ LinkFlushWake
        /\ (bufDirty' <=> (Ev.dirty = 1))
        /\ tempFlushedDone' = FALSE
     \/ /\ Ev.a = "VolHeaderSync"
        /\ pc = "LinkSync"
        /\ ~tempFlushedDone
        /\ LinkSync
        /\ ((diskLink' = "next") <=> (Ev.disk_link = 2))
        /\ tempFlushedDone' = FALSE
     \/ /\ Ev.a = "BgStart"
        /\ ~tempFlushedDone
        /\ BgStart
        /\ snapHdr' = Ev.snap_hdr
        /\ ((snapLink' = "next") <=> (Ev.snap_link = 2))
        /\ tempFlushedDone' = FALSE
     \/ /\ Ev.a = "BgWrite"
        /\ ~tempFlushedDone
        /\ BgWrite
        /\ tempFlushedDone' = FALSE
     \/ /\ Ev.a = "CkStart"
        /\ ~tempFlushedDone
        /\ CkStart
        /\ tempFlushedDone' = FALSE
     \/ /\ Ev.a = "CkWaitExtend"
        /\ ~tempFlushedDone
        /\ CkWaitExtend
        /\ tempFlushedDone' = FALSE
     \/ /\ Ev.a = "CkFinish"
        /\ ~tempFlushedDone
        /\ CkFinish
        /\ tempFlushedDone' = FALSE

\* LinkCommit (log_sysop_commit + disk_unlock_extend after VolHeaderSync) is not separately logged.
Hidden ==
  /\ ~tempFlushedDone
  /\ LinkCommit
  /\ UNCHANGED <<i, tempFlushedDone>>

TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
