----------------------- MODULE PageLatchWaiterTrace -----------------------
(* Trace validation: is a run of the instrumented head build (76a68499e + TLATRACE, MAP.md "Trace validation") a
   behavior of PageLatchWaiter?  The build logs, for a BCB from the first time a request blocks on it: Fix (the
   decision of pgbuf_latch_bcb_upon_fix under the BCB mutex, with the latch word after it), LfFix / LfUnfix (the
   lock-free READ CAS), Ret (the return of the timed wait), Check (pgbuf_timed_sleep's decision under the entry
   lock), EH (the end of pgbuf_timed_sleep_error_handling: case, grants, latch word) and Unfix (the end of
   pgbuf_unlatch_bcb_upon_unfix: grants, latch word).  Threads, their modes and the initial holders come from the
   run: a thread whose first event is an unfix held the page before the first block. *)
EXTENDS PageLatchWaiter, PageLatchWaiterTraceData, Sequences

CONSTANTS TraceLog
VARIABLES i
TVars == <<vars, i>>

Ev == TraceLog[i + 1]
Idx == 1..Len(TraceLog)
TThreads == {TraceLog[j].p : j \in Idx}
FirstOf(t) == CHOOSE j \in Idx : TraceLog[j].p = t /\ \A k \in Idx : TraceLog[k].p = t => j <= k
THolders0 == {t \in TThreads : TraceLog[FirstOf(t)].a \in {"Unfix", "LfUnfix"}}
TModes == [t \in TThreads |->
            LET ms == {TraceLog[j].m : j \in {k \in Idx : TraceLog[k].p = t /\ TraceLog[k].a = "Fix"}}
                lf == IF \E k \in Idx : TraceLog[k].p = t /\ TraceLog[k].a = "LfFix" THEN {"read"} ELSE {}
            IN IF ms \cup lf = {} THEN {"read"} ELSE ms \cup lf]
TCanGiveUp == {t \in TThreads : \E k \in Idx : TraceLog[k].p = t /\ TraceLog[k].a = "Ret"}
TCanRetry == {t \in TThreads : \E k \in Idx : TraceLog[k].p = t /\ TraceLog[k].a = "Check" /\ TraceLog[k].res = "retry"}
TMax == Len(TraceLog) + 1

ModeNum(m) == IF m = "no" THEN 0 ELSE IF m = "read" THEN 1 ELSE 2
Word(e) == fcnt' = e.fcnt /\ (wex' = (e.wex = 1)) /\ ModeNum(mode') = e.mode

TInit == Init /\ i = 0

TFix ==
  /\ Ev.a = "Fix" /\ Ev.r \in {"grant", "block"}
  /\ Fix(Ev.p, Ev.m)
  /\ (Ev.r = "grant") = (pc'[Ev.p] = "hold")
  /\ Word(Ev)
TLfFix == Ev.a = "LfFix" /\ LfFix(Ev.p) /\ fcnt' = Ev.fcnt
TLfUnfix == Ev.a = "LfUnfix" /\ LfUnfix(Ev.p) /\ fcnt' = Ev.fcnt
\* r = ok of a granted wait is the first half of the wake, logged again by its Check; else an interrupt
TRet ==
  /\ Ev.a = "Ret"
  /\ \/ Ev.r = "to" /\ TimeoutRet(Ev.p)
     \/ Ev.r = "ok" /\ pc[Ev.p] = "wait" /\ res[Ev.p] = "resumed" /\ elock[Ev.p] = "none" /\ UNCHANGED vars
     \/ Ev.r = "ok" /\ res[Ev.p] # "resumed" /\ Interrupt(Ev.p)
TCheck ==
  /\ Ev.a = "Check"
  /\ \/ Ev.k = "int" /\ Ev.res = "resumed" /\ pc[Ev.p] = "wait" /\ Wake(Ev.p)
     \/ /\ Ev.k = "int" /\ pc[Ev.p] = "int" /\ Check(Ev.p)
        /\ pc'[Ev.p] = (IF Ev.res = "resumed" THEN "hold" ELSE "eh")
     \/ /\ Ev.k = "to" /\ pc[Ev.p] = "to" /\ Check(Ev.p)
        /\ pc'[Ev.p] = (IF Ev.res = "resumed" THEN "hold" ELSE IF Ev.res = "retry" THEN "sleep" ELSE "eh")
TEH ==
  /\ Ev.a = "EH" /\ EH(Ev.p)
  /\ (Ev.case = 1) = (qpos[Ev.p] = 0)
  /\ (Ev.case = 3) = IsHead(qpos, Ev.p)
  /\ Ev.g = Cardinality(holders' \ holders)
  /\ Word(Ev)
TUnfix ==
  /\ Ev.a = "Unfix" /\ Unfix(Ev.p)
  /\ Ev.g = Cardinality(holders' \ (holders \ {Ev.p}))
  /\ Word(Ev)

\* the step the build does not log: the timed wait releases the entry lock and sleeps
THidden == \E t \in Threads : Sleep(t) /\ UNCHANGED i

TNext ==
  \/ i < Len(TraceLog) /\ (TFix \/ TLfFix \/ TLfUnfix \/ TRet \/ TCheck \/ TEH \/ TUnfix) /\ i' = i + 1
  \/ THidden

TSpec == TInit /\ [][TNext]_TVars
TraceNotDone == i < Len(TraceLog)
=============================================================================
