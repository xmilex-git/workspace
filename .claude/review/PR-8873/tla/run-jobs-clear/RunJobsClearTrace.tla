------------------------- MODULE RunJobsClearTrace -------------------------
(* Trace validation: is one root run_jobs () of an instrumented PR-head build a
   behavior of RunJobsClear (head variant)? tools/segment.py cuts the server's
   TLATRACE log at the root executor's LStart, keeps the events up to its LWait
   (and LClear when step 6 clears), plus the interrupt raises and clears of every
   transaction in between, and renames tran indexes (me, o1, ...) and job xasl
   pointers (j1, ...). Tick is the only hidden action: the build logs no event
   when the clock passes the query timeout. *)
EXTENDS RunJobsClear, RunJobsClearTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]
Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "JFail"  /\ JFail(Ev.p)
     \/ Ev.a = "JRaise" /\ (flag[Me] <=> Ev.chg = 0) /\ JRaise(Ev.p)
     \/ Ev.a = "JEnd"   /\ Ev.err = 0 /\ JDone(Ev.p)
     \/ Ev.a = "JEnd"   /\ Ev.err = 1 /\ JEnd(Ev.p)
     \/ Ev.a = "Raise"  /\ Ev.p = Me /\ (flag[Me] <=> Ev.chg = 0) /\ MeRaise
     \/ Ev.a = "Raise"  /\ Ev.p # Me /\ Ev.chg = 1 /\ ORaise(Ev.p)
     \/ Ev.a = "Raise"  /\ Ev.p # Me /\ Ev.chg = 0 /\ flag[Ev.p] /\ UNCHANGED vars
     \/ Ev.a = "Unset"  /\ Ev.p # Me /\ Ev.chg = 1 /\ OClear(Ev.p)
     \/ Ev.a = "Unset"  /\ Ev.p # Me /\ Ev.chg = 0 /\ ~flag[Ev.p] /\ UNCHANGED vars
     \/ Ev.a = "Clear"  /\ Ev.p = Me /\ MeClear
     \/ Ev.a = "Clear"  /\ Ev.p # Me /\ OClear(Ev.p)
     \/ Ev.a = "LWait"  /\ (mint <=> Ev.mint = 1) /\ LWait
     \/ Ev.a = "LClear" /\ (flag[Me] <=> Ev.cleared = 1) /\ LClear
Hidden == Tick /\ UNCHANGED i
TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
