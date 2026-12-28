------------------------------ MODULE OvcPxTrace ------------------------------
(* Trace validation: is a parallel sort the head 0cc66236aa optdebug build ran (uprobes, traces/record.sh and
   traces/conv.py) a behavior of OvcPx? Each logged event is the action it names, by that worker, with the logged
   outcome: Flush (coded, nk_off after it), WMerge (use_tree), Combine (the OR), PoolMerge (use_tree of that slot),
   Final (use_tree of the leader's merge). Not logged: EndIn, a worker's merge of one run (no sort_exphase_merge
   call), Enqueue, the dispatch of a queued merge (sort_merge_queue_try_dispatch ()), and Final without a merge (orderby: the last run is split and put). Accepted iff TLC reaches
   i = Len(TraceLog). *)
EXTENDS OvcPx, OvcPxTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]
B(x) == (x = 1)
Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "Flush" /\ FlushCO(Ev.p, B(Ev.coded), B(Ev.off)) /\ (nkOff'[Ev.p] = B(Ev.off))
     \/ Ev.a = "WMerge" /\ wRuns[Ev.p] >= 2 /\ WMerge(Ev.p) /\ (wUse'[Ev.p] = IF B(Ev.use) THEN "tree" ELSE "plain")
     \/ Ev.a = "Combine" /\ Combine /\ (leaderTree' = B(Ev.comb))
     \/ Ev.a = "PoolMerge" /\ PoolMergeP(Ev.p) /\ (OvcOn /\ (ovcTree[Ev.p] \/ nkOff[Ev.p])) = B(Ev.use)
     \/ Ev.a = "Final" /\ pxType = "put" /\ Cardinality(Queued) >= 2 /\ Final /\ (OvcOn /\ leaderTree) = B(Ev.use)
Hidden ==
  /\ \/ \E w \in Workers : EndIn(w)
     \/ \E w \in Workers : wRuns[w] <= 1 /\ WMerge(w)
     \/ Enqueue
     \/ \E p \in Pools : \E S \in SUBSET Queued : Dispatch(p, S)
     \/ Final /\ ~(pxType = "put" /\ Cardinality(Queued) >= 2)
  /\ UNCHANGED i
TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
