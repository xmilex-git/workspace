------------------------- MODULE ShareGroupSettleTrace -------------------------
(* Trace validation against ShareGroupSettle:
   Checks that real runs of the additive-only instrumented build (14b4f25b52 + TLATRACE)
   follow ShareGroupSettle transitions:
     OkTrace       : clean settle + pushdown narrows 3 -> 2 (Mutant = "none")
     F1Trace       : QUERY_CACHE subquery partial settle 3 -> 2 -> 3 (Mutant = "head")
     F3Trace       : COUNT-all PT_VALUE sentinel narrow sets bad=1 (Mutant = "head")
     BadOrderTrace : SubqSettle/bad=1 before SettlePreOpt under Mutant="none" -> rejected *)
EXTENDS ShareGroupSettle, ShareGroupSettleTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]

ActiveCount == Cardinality({m \in M : inGroup[m]})
ActiveCountNext == Cardinality({m \in M : inGroup'[m]})

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ /\ Ev.a = "Collect" /\ Collect
        /\ (Ev.sentinel = 1 <=> groupAttrs' = {})
     \/ /\ Ev.a = "Settle"
        /\ \/ /\ phase = "pre_opt" /\ SettlePreOpt
              /\ ActiveCountNext = Ev.nm
              /\ (Ev.bad = 1 <=> badNarrow')
           \/ /\ phase = "pre_settle" /\ SettleMain
              /\ ActiveCountNext = Ev.nm
              /\ (Ev.bad = 1 <=> badNarrow')
           \/ /\ phase \in {"settled", "done"}
              /\ ActiveCount = Ev.nm
              /\ (Ev.bad = 1 <=> badNarrow)
              /\ UNCHANGED vars
     \/ /\ Ev.a = "SubqSettle"
        /\ phase = "subq"
        /\ (Ev.bad = 1 => HasSentinelBug)
        /\ \/ /\ Ev.nm = ActiveCount /\ HasQCacheBug
              /\ UNCHANGED vars \* do_prepare_select(stmt) before stmt->next cleared
           \/ /\ SubqSettle
              /\ ActiveCountNext = Ev.nm \/ (Cardinality({m \in M : inSubq[m] /\ inGroup'[m]}) = Ev.nm)
              /\ (Ev.bad = 1 <=> badNarrow')

Hidden ==
  /\ UNCHANGED i
  /\ \/ \E m \in M : RewriteDerived(m)
     \/ \E m \in M : RewriteMerged(m)
     \/ FinishRewrite
     \/ \E m \in M : PushPred(m)
     \/ FinishOpt
     \/ (phase = "subq" /\ (~HasQCacheBug \/ \A m \in M : ~inSubq[m]) /\ SubqSettle)
     \/ GenAndCheck

TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
