---------------------- MODULE PartitionCacheResetTrace ----------------------
(* Trace validation: is a run of the instrumented head build (f5e605f98 + TLATRACE, MAP.md "Trace validation")
   a behavior of PartitionCacheReset?  The build logs, for one statement that scans a partitioned table:
   Switch (qexec_init_next_partition, before the reset walk), Reset (qexec_reset_regu_variable on a column leaf,
   k = "pred" under an arithmetic node's pred), and Read (fetch_peek_dbval inline hit = 1, fetch_peek_dbval_slow
   hit = 1 cached / 0 resolved / 2 deferred slot) of a column leaf whose attrinfo is one of the partitioned spec's
   caches, with the address of that attrinfo's values array (base) and whether the pointer read lies inside it
   (cur).  The leaves and their kinds come from the run itself. *)
EXTENDS PartitionCacheReset, PartitionCacheResetTraceData, Sequences

CONSTANTS TraceLog
VARIABLES t,   \* events consumed
  tb,          \* attrinfo -> base of its last Read
  tbuf         \* attrinfo -> the model's array at that Read
TVars == <<vars, t, tb, tbuf>>

Ev == TraceLog[t + 1]
LeafIdx == {j \in 1..Len(TraceLog) : TraceLog[j].a \in {"Reset", "Read"}}
TNodes == {TraceLog[j].n : j \in LeafIdx}
TKind == [n \in TNodes |-> IF \E j \in 1..Len(TraceLog) : TraceLog[j].a = "Reset" /\ TraceLog[j].n = n
                                                          /\ TraceLog[j].k = "pred"
                           THEN "pred" ELSE "other"]
\* a leaf's attrinfo: the base of its first Read (in the first partition every attrinfo's array is live, so the
\* arrays are distinct); a leaf never read gets its own
ReadIdx == {j \in 1..Len(TraceLog) : TraceLog[j].a = "Read"}
FirstBase(n) == LET js == {j \in ReadIdx : TraceLog[j].n = n} IN
                IF js = {} THEN "none" ELSE TraceLog[CHOOSE j \in js : \A k \in js : j <= k].base
TOwner == [n \in TNodes |-> FirstBase(n)]
TAttrs == {TOwner[n] : n \in TNodes}
TNP == Cardinality({j \in 1..Len(TraceLog) : TraceLog[j].a = "Switch"})

TInit == Init /\ t = 0 /\ tb = [a \in Attrs |-> ""] /\ tbuf = [a \in Attrs |-> 0]

TSwitch == Ev.a = "Switch" /\ Switch /\ t' = t + 1 /\ UNCHANGED <<tb, tbuf>>

TReset == Ev.a = "Reset" /\ Kind[Ev.n] = Ev.k /\ ResetNode(Ev.n) /\ t' = t + 1 /\ UNCHANGED <<tb, tbuf>>

\* the inline path logs hit 1 also when it refreshed cache_dbvalp from the deferred slot
TRead ==
  /\ Ev.a = "Read"
  /\ LET a == Owner[Ev.n] IN
       /\ (Ev.base = tb[a]) => buf[a] = tbuf[a]
       /\ (Ev.base # tb[a]) => buf[a] # tbuf[a]
       /\ (Ev.cur = 1) = (Target(Ev.n) = buf[a])
       /\ \E h \in (IF Ev.hit = 1 THEN {1, 2} ELSE {Ev.hit}) : Read(Ev.n, h)
       /\ t' = t + 1 /\ tb' = [tb EXCEPT ![a] = Ev.base] /\ tbuf' = [tbuf EXCEPT ![a] = buf[a]]

\* steps the build does not log
THidden == (EndReset \/ Finish) /\ UNCHANGED <<t, tb, tbuf>>

TNext == (t < Len(TraceLog) /\ (TSwitch \/ TReset \/ TRead)) \/ THidden

TSpec == TInit /\ [][TNext]_TVars

TraceNotDone == t < Len(TraceLog)
=============================================================================
