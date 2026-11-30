------------------------ MODULE StreamOwnershipTrace ------------------------
(* Trace validation of StreamOwnership: checks that recorded runs of the
   instrumented build are behaviors of StreamOwnership. Every action is
   logged directly by the server (MAP.md "Trace validation"); there is no
   hidden step. Accepted iff TLC reaches i = Len(TraceLog). *)
EXTENDS StreamOwnership, StreamOwnershipTraceData, Sequences

CONSTANTS TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]
B(x) == IF x THEN 1 ELSE 0

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "Begin" /\ Begin(Ev.s)
     \/ Ev.a = "UploadOpen" /\ UploadOpen(Ev.s, Ev.uow = 1, Ev.ac = 1)
     \/ Ev.a = "UploadEnd" /\ UploadEnd(Ev.s, Ev.ok = 1) /\ B(inTran'[Ev.s]) = Ev.inTran
     \/ Ev.a = "DownloadOpen" /\ DownloadOpen(Ev.s, Ev.h)
     \/ Ev.a = "DownloadReadOrRelease"
          /\ DownloadReadOrRelease(Ev.s, Ev.h, Ev.ac = 1, Ev.rel = 1)
          /\ B(inTran'[Ev.s]) = Ev.inTran
     \/ Ev.a = "Commit" /\ Commit(Ev.s)
     \/ Ev.a = "Rollback" /\ Rollback(Ev.s)
     \/ Ev.a = "Yield" /\ Yield(Ev.s) /\ Ev.up = 0 /\ Ev.dl = 0
     \/ Ev.a = "Resume" /\ Resume(Ev.s)
     \/ Ev.a = "Disconnect" /\ Disconnect(Ev.s)
     \/ Ev.a = "Expire" /\ Expire(Ev.s) /\ B(clDlBuf[Ev.s]) = Ev.hadBuf

TSpec == TInit /\ [][Logged]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
