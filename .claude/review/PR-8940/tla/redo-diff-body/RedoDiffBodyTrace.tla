------------------------- MODULE RedoDiffBodyTrace -------------------------
(* Trace validation: is a run the instrumented head build (bd0b9feeb2 plus added
   TLATRACE lines) recorded a behavior of RedoDiffBody?  A W event is the writer's
   Write of the canonical pair (EvPair) of the logged record classes, with the logged
   alignment decision, which must agree with the two counts the code logged (lb, lf:
   left_body, left_first_byte; -1 when log_diff_can_align_recdes_body did not count);
   an R event is a reader's Read of the durable record whose undo
   hash it logged, with the logged flag and a decoded-redo hash that must equal the
   hash of the redo the writer was given.  Flush, Crash and Restart are not logged.
   Accepted iff TLC reaches ti = Len(TraceLog). *)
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

\* the class a W event logs: type 0 REC_HOME, 1 REC_NEWHOME, 2 other (flag 3); flag = header bytes / 8 - 1
Cls(img) == IF img.b[1] = HOME \/ img.b[1] = NEWHOME THEN <<img.b[1], img.b[2]>> ELSE <<2, 3>>

(* the writer counts every eligible update (home classes of different header lengths,
   RVHF_UPDATE, RVHF_UPDATE_NOTIFY_VACUUM) and decides by its counts: body to body iff it leaves fewer units (a tie
   keeps log_diff); develop's writer and round 1's writer count nothing *)
Better(ev) == IF Mutant = "tie_body" THEN ev.lb <= ev.lf ELSE ev.lb < ev.lf
EligEv(ev) == ev.rcv = 1 /\ ev.ut \in {0, 1} /\ ev.rt \in {0, 1} /\ ev.uf # ev.rf
SelOK(ev) ==
  IF Mutant \in {"base_writer", "always_body"}
  THEN ev.lb < 0 /\ ((ev.al = 1) <=> (EligEv(ev) /\ Mutant = "always_body"))
  ELSE IF EligEv(ev) THEN ev.lb >= 0 /\ ((ev.al = 1) <=> Better(ev))
  ELSE ev.al = 0

(* the pair a W event stands for: the class's Canon pair when its decision is the logged one,
   else its CanonB pair; one pair per event, so the search does not branch on equal pairs *)
\* @type: ($img, $img) => $rec;
AsRec(u, r) == [w |-> bin, rcv |-> IF Ev.rcv = 1 THEN "upd" ELSE "other", u |-> u, r |-> r,
                zip |-> Ev.zip = 1, uzip |-> Ev.uzip = 1 /\ Ev.zip = 1, huge |-> FALSE]
EvPair ==
  LET pc == Pr(Canon(Ev.ut, Ev.uf), Canon(Ev.rt, Ev.rf))
      pb == Pr(CanonB(Ev.ut, Ev.uf), CanonB(Ev.rt, Ev.rf))
  IN IF Al(AsRec(pc.u, pc.r)) <=> (Ev.al = 1) THEN pc ELSE pb

LoggedW ==
  /\ Ev.a = "W"
  /\ SelOK(Ev)
  /\ Cls(EvPair.u) = <<Ev.ut, Ev.uf>>
  /\ Cls(EvPair.r) = <<Ev.rt, Ev.rf>>
  /\ Write(IF Ev.rcv = 1 THEN "upd" ELSE "other", EvPair, Ev.zip = 1, Ev.uzip = 1 /\ Ev.zip = 1, FALSE)
  /\ Al(log'[nw + 1]) <=> (Ev.al = 1)
  /\ ids' = [ids EXCEPT ![nw + 1] = Ev.idu]
  /\ rhs' = [rhs EXCEPT ![nw + 1] = Ev.rh]

LoggedR ==
  /\ Ev.a = "R"
  /\ \E k \in 1..MaxRecs :
       /\ k <= nd
       /\ ids[k] = Ev.idu
       /\ Read(Ev.p, k)
       /\ FlagRead(bin, log[k]) <=> (Ev.al = 1)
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
