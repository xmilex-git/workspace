--------------------------- MODULE StatusRowsTrace ---------------------------
(* Trace validation of StatusRows. A session's number is the rank of its token among the broker's sessions
   (events.py); a copied row is named by the request numbers the instrumented build counts beside the row
   (MAP.md "Trace validation"). No hidden step. *)
EXTENDS StatusRows, StatusRowsTraceData, Sequences

CONSTANTS TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]

\* registry_publish_stats: the first row, the end of a request, or the row again
Pub(s) == SFirst(s) \/ SEnd(s) \/ SAgain(s)

RowAs(s, st, start, text) ==
  /\ cst'[s] = (IF st = 1 THEN "busy" ELSE "wait")
  /\ cstart'[s] = start
  /\ ctext'[s] = text

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "SNew" /\ SNew(Ev.s)
     \/ Ev.a = "SPub" /\ Pub(Ev.s)
     \/ Ev.a = "SBegin" /\ SBegin(Ev.s) /\ q'[Ev.s] = Ev.q
     \/ Ev.a = "SSql" /\ SSql(Ev.s)
     \/ Ev.a = "SGone" /\ SGone(Ev.s)
     \/ Ev.a = "RBegin" /\ RBegin
     \/ Ev.a = "RRow" /\ RRow(Ev.s) /\ (Ev.pub = 1 <=> Published(Ev.s))
                      /\ (Ev.pub = 1 => RowAs(Ev.s, Ev.st, Ev.start, Ev.text))
     \/ Ev.a = "RUnlock" /\ RUnlock
     \/ Ev.a = "RReply" /\ RReply
                        /\ (lpc = "ask" => /\ after = Ev.after
                                           /\ Cardinality(pg') = Ev.n
                                           /\ more' = (Ev.more = 1)
                                           /\ (Ev.n > 0 => Max(pg') = Ev.last))
     \/ Ev.a = "LBegin" /\ LBegin
     \/ Ev.a = "LTake" /\ LTake /\ Cardinality(pg) = Ev.n /\ after' = Ev.after /\ more = (Ev.more = 1)
     \/ Ev.a = "LTimeout" /\ LTimeout

TSpec == TInit /\ [][Logged]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
