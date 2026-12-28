------------------------- MODULE RedoDiffSplitTrace -------------------------
(* Trace validation: is a run the instrumented head build (c862e3677d plus added TLATRACE
   lines; round 4 634c3d7ee4, round 3 0e30e8d826) recorded a behavior of RedoDiffSplit?  A W event is the writer's Write of the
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

\* the header units of a class, as Canon writes them
\* @type: (Int) => Seq(Int);
HdrU(f) == IF f = 0 THEN <<>> ELSE IF f = 1 THEN <<1>> ELSE IF f = 2 THEN <<1, 1>> ELSE <<1, 1, 1>>

(* round 4: two home images of the same header length and different record lengths split only
   with a tail longer than MinSuf units, so they take an undo body of 3 units and a redo body of 4
   that ends like it (split) or not (log_diff); classes with flag 3 do not fit MaxL *)
\* @type: (Int, Int) => $img;
CanonE(t, f) == Mk(<<t, f>> \o HdrU(f) \o <<2, 1, 0>>)
\* @type: (Int, Int) => $img;
CanonELong(t, f) == Mk(<<t, f>> \o HdrU(f) \o <<3, 2, 1, 0>>)
\* @type: (Int, Int) => $img;
CanonELongN(t, f) == Mk(<<t, f>> \o HdrU(f) \o <<3, 2, 1, 1>>)
(* the same layout (header and record of the same lengths) with a tail of 3 units: only a code
   mutant without the layout check splits it *)
\* @type: (Int, Int) => $img;
CanonELongS(t, f) == Mk(<<t, f>> \o HdrU(f) \o <<1, 2, 1, 0>>)

(* round 4: two home images of a longer redo header and the same record length that log_diff
   keeps (the probe finds the body before the tail at the same offsets): 7 units each, padded
   with 1s after the header, ending <<2, 3, 1>> and <<2, 3, 2>> (P13's shape) *)
\* @type: (Int, Int) => $img;
CanonMU(t, f) == Mk(<<t, f>> \o HdrU(f) \o [i \in 1..(2 - f) |-> 1] \o <<2, 3, 1>>)
\* @type: (Int, Int) => $img;
CanonMR(t, f) == Mk(<<t, f>> \o HdrU(f) \o [i \in 1..(2 - f) |-> 1] \o <<2, 3, 2>>)

(* round 5: two home images whose redo header is longer by 1 or 2 units and whose records differ
   in length, logged as log_diff: the head keeps log_diff there only when the redo body before
   the tail passes the undo record (rest > u.n) and the probes do not favour the body (P18's
   shape: the first unit shrinks by the header growth, the unit after it stays at its offsets,
   the last grows) *)
\* @type: (Int, Int) => $img;
CanonZU(t, rf) == IF rf = 1 THEN Mk(<<t, 0, 1, 2, 3, 1, 2>>) ELSE Mk(<<t, 0, 1, 2, 3, 3, 2>>)
\* @type: (Int, Int) => $img;
CanonZR(t, rf) == IF rf = 1 THEN Mk(<<t, 1, 1, 1, 3, 1, 1, 3>>) ELSE Mk(<<t, 2, 1, 1, 1, 3, 1, 3>>)

(* the pair a W event stands for: the classes' Canon pair, except for two home images of the
   same layout logged as split (a code mutant: CanonELong, CanonELongS), two home images of the
   same header length and different record lengths (CanonE, by the logged decision), and two
   home images whose redo header is longer, of the same record length, on which the writer's
   probe found the same offsets: it kept log_diff, or (a code mutant) took a middle (CanonMU,
   CanonMR) *)
EvPair ==
  IF Ev.ut \in {0, 1} /\ Ev.rt \in {0, 1} /\ Ev.uf = Ev.rf /\ Ev.uf <= 2 /\ Ev.ul = Ev.rl /\ Ev.sp = 1
  THEN Pr(CanonELong(Ev.ut, Ev.uf), CanonELongS(Ev.rt, Ev.rf))
  ELSE IF Ev.ut \in {0, 1} /\ Ev.rt \in {0, 1} /\ Ev.uf = Ev.rf /\ Ev.ul # Ev.rl
  THEN IF Ev.sp = 1 THEN Pr(CanonE(Ev.ut, Ev.uf), CanonELong(Ev.rt, Ev.rf))
       ELSE Pr(CanonE(Ev.ut, Ev.uf), CanonELongN(Ev.rt, Ev.rf))
  ELSE IF Ev.ut \in {0, 1} /\ Ev.rt \in {0, 1} /\ Ev.uf < Ev.rf /\ Ev.rf <= 2 /\ Ev.ul = Ev.rl /\ (Ev.sp = 0 \/ Ev.m > 0)
  THEN Pr(CanonMU(Ev.ut, Ev.uf), CanonMR(Ev.rt, Ev.rf))
  ELSE IF Ev.ut \in {0, 1} /\ Ev.rt \in {0, 1} /\ Ev.uf = 0 /\ Ev.rf \in {1, 2} /\ Ev.ul # Ev.rl /\ Ev.sp = 0
  THEN Pr(CanonZU(Ev.ut, Ev.rf), CanonZR(Ev.rt, Ev.rf))
  ELSE Pr(Canon(Ev.ut, Ev.uf), Canon(Ev.rt, Ev.rf))

LoggedW ==
  /\ Ev.a = "W"
  /\ Cls(EvPair.u) = <<Ev.ut, Ev.uf>>
  /\ Cls(EvPair.r) = <<Ev.rt, Ev.rf>>
  /\ Write(IF Ev.rcv = 1 THEN "upd" ELSE "other", EvPair, Ev.zip = 1, Ev.uzip = 1 /\ Ev.zip = 1, FALSE)
  /\ LET y == log'[nw + 1] IN Sp(y) <=> (Ev.sp = 1)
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
