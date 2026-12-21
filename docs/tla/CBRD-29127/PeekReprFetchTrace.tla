------------------------- MODULE PeekReprFetchTrace -------------------------
(* Trace validation: is a run of the instrumented build (dfceb44548 plus
   TLATRACE events, docs/tla/CBRD-29127/traces) a behavior of PeekReprFetch?
   traces/convert.py folds the scanning thread's events into the steps below;
   each logged event must be the action it names, with the logged outcome.
   Steps the build does not log happen in between: the row path's move to the
   next row, the batch's checks between reads, the environment (another
   session's update, the fault injection's frame move), the end of a row
   path scan.  Accepted iff TLC reaches i = Len(TraceLog). *)
EXTENDS PeekReprFetch, PeekReprFetchTraceData, Sequences

CONSTANTS TraceLog, TraceRepr, TracePath
VARIABLE i
TVars == <<vars, i>>

Repr2 == <<"L", "L", "L", "L", "A", "A">>
Repr3 == <<"L", "L", "A", "A", "B", "B">>

TInit ==
  /\ Init
  /\ repr = TraceRepr /\ qual = [k \in Rows |-> TRUE] /\ path = TracePath
  /\ i = 0

Ev == TraceLog[i + 1]
ReadStart == RPred \/ RRest \/ BEval \/ BProj \/ BPChk1

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "RPeek" /\ RPeek /\ r = Ev.row /\ mode = Ev.mode /\ frame = Ev.f /\ lsa = Ev.l
     \/ Ev.a = "RdStart" /\ ReadStart /\ pc' = "rd_hdr" /\ rd'.c = Ev.c
     \/ Ev.a = "RdHdr" /\ RdHdr /\ repr[rd.i] = Ev.repr
        /\ ((pc' = "rd_fetch") <=> (Ev.fetch = 1 /\ Ev.hit = 0)) /\ ((rd'.src.k = "pcopy") <=> (Ev.pcopy = 1))
     \/ Ev.a = "RdFetchHeld" /\ RdFetchHeld
     \/ Ev.a = "LetGo" /\ (RdFetchLetGo \/ BLearnLetGo)
     \/ Ev.a = "Refix" /\ RdRefix /\ frame = Ev.f /\ lsa = Ev.l
     \/ Ev.a = "BLearnRefix" /\ BLearnRefix /\ frame = Ev.f /\ lsa = Ev.l /\ ((plan' # plan) <=> (Ev.acc = 1))
     \/ Ev.a = "BLearnHeld" /\ BLearnHeld /\ ((plan' # plan) <=> (Ev.acc = 1))
     \/ Ev.a = "RdVal" /\ RdVal /\ rd.src.k = Ev.src
     \/ Ev.a = "RChk1" /\ RChk1 /\ ((pc' = "r_peek") <=> (Ev.restart = 1))
     \/ Ev.a = "RChk2" /\ RChk2 /\ ((pc' = "r_peek") <=> (Ev.restart = 1))
     \/ Ev.a = "ROut" /\ ROut
     \/ Ev.a = "BCollect" /\ BCollect /\ (IF pc' = "b_lrn" THEN 0 ELSE coll' - cs' + 1) = Ev.n
     \/ Ev.a = "BPost" /\ BPost /\ ((pc' = "r_peek") <=> (Ev.fb = 1))
     \/ Ev.a = "BEmit" /\ BEmit /\ j = Ev.row
     \/ Ev.a = "Abort" /\ Abort
     \/ Ev.a = "Cleanup" /\ Cleanup /\ Cardinality(pins) = Ev.pins

Hidden ==
  /\ \/ RNext \/ BEvChk \/ BPChk2 \/ EnvModify \/ EnvMove
     \/ (path = "row" /\ Cleanup)
     \/ (~ProjReads /\ BProj)
  /\ UNCHANGED i

TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
