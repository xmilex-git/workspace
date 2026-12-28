------------------------- MODULE RedoDiffSplitTrace -------------------------
(* Trace validation: is a run the instrumented head build (0e30e8d826 plus added TLATRACE
   lines) recorded a behavior of RedoDiffSplit?  A W event is the writer's Write of the
   canonical pair (EvPair) of the logged record classes and lengths, with the logged split
   decision; an R event is a reader's Read of the durable record whose undo hash it logged,
   with the logged flag and a decoded-redo hash that must equal the hash of the redo the
   writer was given.  Flush, Crash and Restart are not logged.  Accepted iff TLC reaches
   ti = Len(TraceLog). *)
EXTENDS RedoDiffSplit, RedoDiffSplitTraceData, Sequences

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

\* the same class with one more body unit: it ends like Canon (a shared tail) or not
\* @type: (Int, Int) => $img;
CanonLong(t, f) == Mk(<<t, f>> \o (IF f = 0 THEN <<>> ELSE IF f = 1 THEN <<1>> ELSE IF f = 2 THEN <<1, 1>> ELSE <<1, 1, 1>>) \o <<2, 1, 0>>)
\* @type: (Int, Int) => $img;
CanonLongN(t, f) == Mk(<<t, f>> \o (IF f = 0 THEN <<>> ELSE IF f = 1 THEN <<1>> ELSE IF f = 2 THEN <<1, 1>> ELSE <<1, 1, 1>>) \o <<2, 1, 1>>)

(* the pair a W event stands for: the classes' Canon pair, except for two home images of the
   same header length and different record lengths, which take a longer redo that ends like the
   undo when the record was split and one that does not when it was not *)
EvPair ==
  IF Ev.ut \in {0, 1} /\ Ev.rt \in {0, 1} /\ Ev.uf = Ev.rf /\ Ev.ul # Ev.rl
  THEN IF Ev.sp = 1 THEN Pr(Canon(Ev.ut, Ev.uf), CanonLong(Ev.rt, Ev.rf))
       ELSE Pr(Canon(Ev.ut, Ev.uf), CanonLongN(Ev.rt, Ev.rf))
  ELSE Pr(Canon(Ev.ut, Ev.uf), Canon(Ev.rt, Ev.rf))

LoggedW ==
  /\ Ev.a = "W"
  /\ Cls(EvPair.u) = <<Ev.ut, Ev.uf>>
  /\ Cls(EvPair.r) = <<Ev.rt, Ev.rf>>
  /\ Write(IF Ev.rcv = 1 THEN "upd" ELSE "other", EvPair, Ev.zip = 1, Ev.uzip = 1 /\ Ev.zip = 1, FALSE)
  /\ Sp(log'[nw + 1]) <=> (Ev.sp = 1)
  /\ (Ev.sp = 1 => Ev.s >= 0 /\ Ev.m >= 0)
  /\ ids' = [ids EXCEPT ![nw + 1] = Ev.idu]
  /\ rhs' = [rhs EXCEPT ![nw + 1] = Ev.rh]

LoggedR ==
  /\ Ev.a = "R"
  /\ \E k \in 1..MaxRecs :
       /\ k <= nd
       /\ ids[k] = Ev.idu
       /\ Read(Ev.p, k)
       /\ FlagRead(bin, log[k]) <=> (Ev.sp = 1)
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
