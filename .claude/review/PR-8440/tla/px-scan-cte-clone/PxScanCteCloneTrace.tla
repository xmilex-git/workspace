------------------------- MODULE PxScanCteCloneTrace -------------------------
(* Trace validation: is a run of the instrumented build (12bc28cd08 + TLATRACE lines) a behavior
   of PxScanCteClone? Logged: LCte (qexec_execute_cte), LCap (capture_cte_lists), WBind
   (bind_cte_lists), WFin (unbind_cte_lists, a borrowed CTE). A clone is named by its CTE node
   (px_tla_id of the CTE_PROC pointer); a worker by its bind order, NW per scan. The rest is
   hidden: the clone the pool hands out, the join, the leader's reads and clear, the worker's
   clone, read, failure and a finalize with nothing borrowed. *)
EXTENDS PxScanCteClone, PxScanCteCloneTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0

Ev == TraceLog[i + 1]
Wk(n) == ((n - 1) % NW) + 1

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "LCte" /\ lpc = "cte" /\ lc = Ev.c /\ LCte /\ cteRuns' = cteRuns + Ev.ran
     \/ Ev.a = "LCap" /\ LCap /\ cap' = Ev.c
     \/ Ev.a = "WBind" /\ LET w == Wk(Ev.w) IN
                          /\ wpc[w] = "cl" /\ wc[w] = Ev.c /\ WBind(w)
                          /\ ((saved'[w] # 0) <=> Ev.bound = 1)
     \/ Ev.a = "WFin" /\ LET w == Wk(Ev.w) IN wpc[w] = "fin" /\ wc[w] = Ev.c /\ saved[w] # 0 /\ WFin(w)

Hidden == /\ UNCHANGED i
          /\ \/ LTake \/ LJoin \/ LUse \/ LClear
             \/ \E w \in W : \/ WClone(w) \/ WRead(w) \/ WFail(w)
                             \/ (wpc[w] = "fin" /\ saved[w] = 0 /\ WFin(w))

TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
