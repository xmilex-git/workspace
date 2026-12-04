--------------------------- MODULE PxRestReadTrace ---------------------------
(* Trace validation: is a run the instrumented build recorded a behavior of
   PxRestRead? Each logged event must be the action it names, by that process,
   with the logged outcome. The build does not log a worker's start (W_wait)
   nor the end of its pages (the W_next branch to W_done). *)
EXTENDS PxRestRead, PxRestReadTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

\* the rows whose read the run failed, counted by the worker's W_next events before the failed W_read
NextsBefore(w, k) == Cardinality({j \in 1..k : TraceLog[j].a = "W_next" /\ TraceLog[j].p = w})
BadOf(w) == {NextsBefore(w, k) : k \in {k \in 1..Len(TraceLog) :
                 TraceLog[k].a = "W_read" /\ TraceLog[k].p = w /\ TraceLog[k].err = 1}}
\* Init with bad fixed to the run's failed rows
TInit == /\ bad = [w \in Workers |-> BadOf(w)]
         /\ started = FALSE /\ interrupted = FALSE
         /\ cur = [w \in Workers |-> 0] /\ cache = [w \in Workers |-> 0]
         /\ failed = [w \in Workers |-> FALSE] /\ holder = [w \in Workers |-> "none"]
         /\ done = [w \in Workers |-> FALSE]
         /\ emitted = {} /\ fatal = FALSE /\ afterErr = FALSE /\ qerr = "none"
         /\ pc = [self \in ProcSet |-> IF self \in Workers THEN "W_wait" ELSE "L_spawn"]
         /\ i = 0
Ev == TraceLog[i + 1]
Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "L_spawn" /\ L_spawn
     \/ Ev.a = "L_join"  /\ L_join
     \/ Ev.a = "L_adopt" /\ L_adopt /\ (qerr' = "err" <=> Ev.err = 1)
     \/ Ev.a = "W_next"  /\ W_next(Ev.p) /\ pc'[Ev.p] = "W_filter"
     \/ Ev.a = "W_filter" /\ W_filter(Ev.p) /\ (pc'[Ev.p] = "W_read" <=> Ev.q = 1)
     \/ Ev.a = "W_read"  /\ W_read(Ev.p) /\ (cur[Ev.p] \in bad[Ev.p] <=> Ev.err = 1)
     \/ Ev.a = "W_fetch" /\ W_fetch(Ev.p) /\ ~fatal'
     \/ Ev.a = "W_err"   /\ W_err(Ev.p)
     \/ Ev.a = "W_done"  /\ W_done(Ev.p)
Hidden ==
  /\ \E w \in Workers : W_wait(w) \/ (W_next(w) /\ pc'[w] = "W_done")
  /\ UNCHANGED i
TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
