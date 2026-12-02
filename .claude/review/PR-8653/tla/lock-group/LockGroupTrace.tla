---------------------------- MODULE LockGroupTrace ----------------------------
(* Trace validation: is a run of the instrumented build (802149e07 + TLATRACE lines in lock_group.cpp and
   lock_manager.c) a behavior of LockGroup? Each logged event is the action it names, by that thread, with the
   logged outcome; the steps the build does not log (the fast path's abort read, the end of the owner's lock
   work, the other transaction's grant or timeout, the guest's call ending without a sleep, the abort itself)
   may happen in between. Accepted iff TLC reaches i = Len(TraceLog). *)
EXTENDS LockGroup, LockGroupTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

TraceThreads == {TraceLog[j].p : j \in 1..Len(TraceLog)}
TraceRequests == {}
AnyType == {"row", "dir", "class", "root", "mvcc", "other"}

EvKey(kt, ki) == IF kt = "none" THEN NoKey ELSE [t |-> kt, id |-> ki]
EvReq(e) == [r |-> e.r, key |-> NoKey, gk |-> EvKey(e.gkt, e.gki), page |-> e.page = 1, rel |-> e.rel]
EvHeld(e) == IF e.held = "k0" THEN NoKey ELSE [t |-> "row", id |-> e.held]

TInit == Init /\ i = 0
Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ LET e == TraceLog[i + 1]
         p == e.p
     IN \/ e.a = "Begin" /\ Begin(p, EvReq(e))
        \/ e.a = "Cas" /\ e.ok = 1 /\ CasOk(p)
        \/ e.a = "Cas" /\ e.ok = 0 /\ CasFail(p)
        \/ e.a = "Recheck" /\ Recheck(p) /\ ((pc'[p] = "idle") <=> (e.ab = 1))
        \/ e.a = "Alloc" /\ Alloc(p) /\ (handed'[p] <=> (e.ok = 1))
        \/ e.a = "Loop" /\ LoopOutcome(p) = e.out /\ Loop(p)
        \/ e.a = "TWake" /\ TWake(p)
        \/ e.a = "OwnerSleep" /\ OwnerSleepK(p, EvKey(e.kt, e.ki), EvHeld(e)) /\ pc'[p] = "osleep"
        \/ e.a = "OwnerSleepAbort" /\ OwnerSleepK(p, KA, NoKey) /\ pc'[p] = "owaitg"
        \/ e.a = "OwnerWakes" /\ OwnerWakes(p) /\ (blocked' <=> (e.g = 1))
        \/ e.a = "OwnerWaitGuest" /\ OwnerWaitGuest(p)
           /\ IF e.g = 0 THEN guest = NoThread
              ELSE guest # NoThread /\ ((pc'[guest] = "gresumed" /\ pc[guest] = "gsleep") <=> (e.intr = 1))
        \/ e.a = "OwnerExit" /\ OwnerExit(p) /\ ((pc'[p] = "leave") <=> (e.pend = 1))
        \/ e.a = "Leave" /\ Leave(p) /\ ((pc'[p] = "idle") <=> (e.n = 0))
           /\ (e.n > 0 => Cardinality(local'[p]) = e.n)
        \/ e.a = "Run" /\ RunRelease(p)
        \/ e.a = "GuestSleep" /\ GuestSleep(p) /\ ((pc'[p] = "gexit") <=> (e.ab = 1))
        \/ e.a = "GuestWake" /\ GuestWake(p)
        \/ e.a = "GuestExit" /\ GuestExit(p)
        \/ e.a \in {"Reenter", "Reexit"} /\ (owner = p \/ guest = p) /\ UNCHANGED vars

Hidden ==
  /\ UNCHANGED i
  /\ \/ Abort
     \/ \E t \in Threads : Fast(t) \/ OwnerDone(t) \/ OwnerResume(t) \/ GuestResume(t) \/ GuestNoSleep(t)

TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
