------------------------- MODULE RedoDiffBodyTrace -------------------------
(* Trace validation: is a run the instrumented head build (aa3126f3ab plus the review's
   TLATRACE lines, patch tla-instrumentation-2a4.patch; head 2a4cf4117f) recorded a behavior of
   RedoDiffBody?  A W event is the writer's Write of the canonical pair (Canon) of the
   logged record classes, with the logged body-XOR decision (al) and record type (df =
   is_diff), which must be the model's; an R event is a reader's Read of the durable
   record whose undo hash it logged, with the recovery index it passed (rc), its body-XOR
   decision (al), and a decoded-redo hash that must equal the hash of the redo the writer
   was given exactly when the model decodes the redo.  Flush, Crash and Restart are not
   logged.  Accepted iff TLC reaches ti = Len(TraceLog). *)
EXTENDS RedoDiffBody, RedoDiffBodyTraceData, Sequences

CONSTANT TraceLog
VARIABLES ti, ids, rhs
TVars == <<vars, ti, ids, rhs>>

TInit ==
  /\ Init
  /\ bin = "new"
  /\ ti = 0
  /\ ids = [k \in 1..MaxRecs |-> -1]
  /\ rhs = [k \in 1..MaxRecs |-> -1]

Ev == TraceLog[ti + 1]

LoggedW ==
  /\ Ev.a = "W"
  /\ Write(IF Ev.rcv = 1 THEN "upd" ELSE "other", Pr(Canon(Ev.ut, Ev.uf), Canon(Ev.rt, Ev.rf)), Ev.zip = 1,
           Ev.uzip = 1 /\ Ev.zip = 1)
  /\ Al(log'[nw + 1]) <=> (Ev.al = 1)
  /\ IsDiff(log'[nw + 1]) <=> (Ev.df = 1)
  /\ ids' = [ids EXCEPT ![nw + 1] = Ev.idu]
  /\ rhs' = [rhs EXCEPT ![nw + 1] = Ev.rh]

LoggedR ==
  /\ Ev.a = "R"
  /\ \E k \in 1..MaxRecs :
       /\ k <= nd
       /\ ids[k] = Ev.idu
       /\ IsDiff(log[k])
       /\ Read(Ev.p, k)
       /\ (RR(Ev.p, log[k]) = "upd") <=> (Ev.rc = 1)
       /\ RdAl(Ev.p, bin, log[k]) <=> (Ev.al = 1)
       /\ (Ev.dh = rhs[k]) <=> (Decode(Ev.p, bin, log[k]) = log[k].r)
  /\ UNCHANGED <<ids, rhs>>

Logged ==
  /\ ti < Len(TraceLog)
  /\ ti' = ti + 1
  /\ LoggedW \/ LoggedR

Hidden == (Flush \/ Crash \/ Restart) /\ UNCHANGED <<ti, ids, rhs>>

TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == ti < Len(TraceLog)
=============================================================================
