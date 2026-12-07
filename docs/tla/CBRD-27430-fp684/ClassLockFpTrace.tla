-------------------------- MODULE ClassLockFpTrace --------------------------
(* Trace validation: is a run the instrumented build recorded for one class a behavior of ClassLockFp? Each logged
   event is the action it names, by that transaction, with the logged outcome. What the build does not log may
   happen in between: the start of a request and its counter read, the acquisition of a mutex, a visit of a hold
   list that moves nothing, the judgement of a request that does not sleep, the grants after a release. Accepted
   iff TLC reaches i = Len(TraceLog). tools/fold-v2/harness/fp684/trace/split.py writes the per-class logs. *)
EXTENDS ClassLockFp, ClassLockFpTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]

\* some process moves u's fastpath entry into the holder list
MoveOf(u) ==
    /\ (\E t \in Trans : RScan(t)) \/ KScan \/ UTMove(u)
    /\ fp[u] # "none" /\ fp'[u] = "none"

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ /\ Ev.a = "Find"
        /\ FDecide(Ev.p)
        /\ req[Ev.p] = Ev.m /\ obs'[Ev.p] = Ev.o
        /\ IF Ev.fast = 1
           THEN fp'[Ev.p] = Ev.g /\ pc'[Ev.p] \in {"idle", "end"}
           ELSE fp' = fp /\ (Ev.o = "sh" \/ pc'[Ev.p] \in {"s_cnt", "r_lock"})
     \/ Ev.a = "Raise" /\ SCount(Ev.p)
     \/ Ev.a = "Move" /\ MoveOf(Ev.p) /\ shg'[Ev.p] = Ev.g
     \/ /\ Ev.a = "Sleep"
        /\ Decide(Ev.p) /\ pc'[Ev.p] = "sleep"
        /\ IF Ev.holder = 1 THEN shb'[Ev.p] = Ev.b ELSE wm'[Ev.p] = Ev.b
     \/ Ev.a = "Resume" /\ (IF Ev.ok = 1 THEN Wake(Ev.p) ELSE GiveUp(Ev.p))
     \/ Ev.a = "Clean" /\ GiveUpClean(Ev.p)
     \/ /\ Ev.a = "Ret"
        /\ pc[Ev.p] = (IF Ev.counted = 1 THEN "end" ELSE "idle")
        /\ counted[Ev.p] = (Ev.counted = 1)
        /\ IF Ev.ok = 1 THEN ret[Ev.p] = "granted" /\ G(Ev.p) = Ev.g ELSE ret[Ev.p] \in {"timeout", "error"}
        /\ UNCHANGED vars
     \/ Ev.a = "End" /\ End(Ev.p) /\ (flag'[Ev.p] = (Ev.flag = 1)) /\ (Ev.flag = 1 \/ cnt' = cnt - 1)
     \/ /\ Ev.a = "Unlock"
        /\ IF Ev.blocked = 1
           THEN pc[Ev.p] = "tmo" /\ UNCHANGED vars
           ELSE URead(Ev.p, Ev.k) /\ ((Ev.rf = 1) = (fp[Ev.p] # "none"))
     \/ Ev.a = "FpRel" /\ UGo(Ev.p) /\ fp[Ev.p] # "none" /\ fp'[Ev.p] = "none"
     \/ Ev.a = "Rel" /\ URLock(Ev.p) /\ kind[Ev.p] = Ev.k
     \/ Ev.a = "N2Add" /\ URInc(Ev.p) /\ cnt' = cnt + 1
     \/ /\ Ev.a = "FreeDrop"
        /\ \/ URDec(Ev.p) /\ cnt' = cnt - 1
           \/ \E t \in Trans : GUnlock(t) /\ pdec = 1
     \/ /\ Ev.a = "N2Free"
        /\ \/ Decide(Ev.p) /\ pdec' = pdec + 1 /\ n2[Ev.p] # "none"
           \/ pdec > 0 /\ n2[Ev.p] = "none" /\ UNCHANGED vars
     \/ Ev.a = "N2Rm" /\ UFin(Ev.p) /\ n2[Ev.p] # "none" /\ n2'[Ev.p] = "none"
     \/ Ev.a = "Demote" /\ DLock(Ev.p) /\ shg'[Ev.p] = Ev.g
     \/ Ev.a = "DemoteDrop" /\ DDec(Ev.p)
     \/ Ev.a = "RdIn" /\ KStart
     \/ Ev.a = "RdRead" /\ KRead
     \/ Ev.a = "RdOut" /\ KDec

Hidden ==
  /\ UNCHANGED i
  /\ \/ \E t \in Trans :
          \/ \E m \in Modes : Request(t, m)
          \/ FLock(t) \/ FRead(t) \/ XLock(t) \/ RLock(t)
          \/ RScan(t) /\ fp' = fp
          \/ Decide(t) /\ pc'[t] # "sleep" /\ pdec' = pdec
          \/ UGo(t) /\ fp' = fp
          \/ UTLock(t)
          \/ UTMove(t) /\ fp' = fp
          \/ URInc(t) /\ cnt' = cnt
          \/ URDec(t) /\ cnt' = cnt
          \/ USettle(t)
          \/ UFin(t) /\ n2' = n2
          \/ URead(t, "commit") /\ ~Holds(t)
     \/ KLock
     \/ KScan /\ fp' = fp

TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(TraceLog)
===============================================================================
