---------------------------- MODULE CrashSqlTrace ----------------------------
(* Trace validation: is a run of the instrumented build a behavior of CrashSql? The session threads and the crash
   handler append TLATRACE lines to one file; events.py orders them by CLOCK_MONOTONIC and renames threads into
   sessions and slot nodes into 1, 2, ... (MAP.md "Trace validation"). The free of a statement's memory is the one
   step the build does not log (Hidden). Accepted iff TLC reaches i = Len(TraceLog). *)
EXTENDS CrashSql, CrashSqlTraceData, Sequences

CONSTANTS TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]
Bit(x) == IF x THEN 1 ELSE 0

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "AcquireCas" /\ AcquireCas(Ev.s, Ev.n)
     \/ Ev.a = "AllocNew" /\ AllocNew(Ev.s, Ev.n)
     \/ Ev.a = "Push" /\ Push(Ev.s)
     \/ Ev.a = "Identify" /\ Identify(Ev.s)
     \/ Ev.a = "Begin" /\ Begin(Ev.s) /\ Bit(spc'[Ev.s] = "pub1") = Ev.pub
     \/ Ev.a = "PubPtr" /\ PubPtr(Ev.s)
     \/ Ev.a = "PubLen" /\ PubLen(Ev.s)
     \/ Ev.a = "Clear" /\ Clear(Ev.s)
     \/ Ev.a = "Release" /\ Release(Ev.s)
     \/ Ev.a = "Crash" /\ Crash(Ev.c)
     \/ Ev.a = "HPick" /\ HPick /\ hpc' = "inuse" /\ hcur' = Ev.n
     \/ Ev.a = "HInUse" /\ HInUse /\ Bit(hpc' = "len") = Ev.use
     \/ Ev.a = "HLen" /\ HLen /\ Bit(hl' # 0) = Ev.len
     \/ Ev.a = "HPtr" /\ HPtr
     \/ Ev.a = "HCopy" /\ HCopy /\ Bit(otext'[hcur] \in B) = Ev.ok
     \/ Ev.a = "HDone" /\ HPick /\ hpc' = "done"

Hidden == i' = i /\ \E s \in S : Free(s)

TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
