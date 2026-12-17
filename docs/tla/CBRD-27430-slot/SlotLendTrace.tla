---------------------------- MODULE SlotLendTrace ----------------------------
(* Trace validation: is a run the instrumented build recorded a behavior of SlotLend? The build logs every
   step that touches the slot pool or a thread's slot, inside the lock section that makes it one step: the start
   of a request (Enter), the waiter's return (WakeGiven, WakeIntr), the lock wait's two ends (LockWait,
   WakeLock, and Acq for the slot taken back: a free one or a temporary one), the request's end (LeaveTake, LeaveRel), the give of a popped
   waiter (Give), the wake of a young one (Poke) and its return (WakeRetry), a carried slot's release (PopHand),
   and the daemon's Steal, Expand and Shrink. An event that
   releases a slot names what release_slot decided (rel) and the waiter it popped (w).

   Not logged: what a request does between its two ends (Plain, LockFree, Unlock: the lock manager), the daemon's
   copy of the list (Snap), the passing of the handoff age (Age), and the faults (Interrupt, LockTimeout), which other threads write. A thread entry
   that a new connection takes is the same model session with its transactions counted again (Renew). *)
EXTENDS SlotLend, SlotLendTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]

RelMatch ==
  IF Ev.rel = "pop" THEN /\ \E k \in Tokens : <<Ev.w, k>> \notin fly /\ fly' = fly \cup {<<Ev.w, k>>}
                         /\ poke' = poke
  ELSE IF Ev.rel = "wake" THEN /\ \E k \in Tokens : <<Ev.w, k>> \notin poke /\ poke' = poke \cup {<<Ev.w, k>>}
                               /\ fly' = fly /\ total' = total
  ELSE IF Ev.rel = "store" THEN avail' = avail + 1 /\ fly' = fly /\ total' = total /\ poke' = poke
  ELSE IF Ev.rel = "destroy" THEN total' = total - 1 /\ fly' = fly /\ avail' = avail /\ poke' = poke
  ELSE Ev.rel = "none" /\ fly' = fly /\ avail' = avail /\ total' = total /\ poke' = poke

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "Enter" /\ Enter(Ev.p) /\ ((Ev.out = "take") <=> (pc'[Ev.p] = "run"))
     \/ Ev.a = "Acq" /\ lres[Ev.p] \in {"granted", "denied"} /\ held0[Ev.p] /\ ~has[Ev.p] /\ WakeLock(Ev.p)
                     /\ ((Ev.out = "take") <=> (avail' = avail - 1)) /\ ((Ev.out = "temp") <=> (total' = total + 1))
     \/ Ev.a = "WakeGiven" /\ WakeGiven(Ev.p)
     \/ Ev.a = "WakeRetry" /\ WakeRetry(Ev.p) /\ ((Ev.out = "take") <=> (pc'[Ev.p] = "run"))
     \/ Ev.a = "Poke" /\ ((Ev.out = "woken") <=> (rs[Ev.w] = "susp")) /\ \E k \in Tokens : Poke(Ev.w, k)
     \/ Ev.a = "WakeIntr" /\ ((Ev.has = 1) <=> has[Ev.p]) /\ WakeIntr(Ev.p) /\ (Ev.has = 1 => RelMatch)
     \/ Ev.a = "LockWait" /\ ((Ev.held = 1) <=> has[Ev.p]) /\ LockWait(Ev.p)
     \/ Ev.a = "WakeLock" /\ Ev.out = "kept" /\ lres[Ev.p] \in {"granted", "denied"} /\ held0[Ev.p] /\ has[Ev.p] /\ WakeLock(Ev.p)
     \/ Ev.a = "WakeLock" /\ Ev.out = "timeout" /\ lres[Ev.p] = "timeout" /\ held0[Ev.p] /\ WakeLock(Ev.p) /\ RelMatch
     \/ Ev.a = "WakeLock" /\ Ev.out = "noholder" /\ ~held0[Ev.p] /\ WakeLock(Ev.p)
     \/ Ev.a = "LeaveTake" /\ ((Ev.has = 1) <=> has[Ev.p]) /\ LeaveTake(Ev.p)
     \/ Ev.a = "LeaveRel" /\ ((Ev.mine = 1) <=> mine[Ev.p]) /\ LeaveRel(Ev.p) /\ RelMatch
     \/ Ev.a = "Give" /\ ((Ev.out = "given") <=> (rs[Ev.w] = "susp")) /\ \E k \in Tokens : Give(Ev.w, k)
     \/ Ev.a = "PopHand" /\ PopHand /\ RelMatch
     \/ Ev.a = "Steal" /\ Steal(Ev.p)
     \/ Ev.a = "Expand" /\ Expand /\ RelMatch
     \/ Ev.a = "Shrink" /\ Shrink /\ total' = Ev.total

\* a new connection's thread takes the entry an ended one gave back
Renew(s) ==
  /\ pc[s] = "idle" /\ owner # s /\ left[s] < MaxTx
  /\ left' = [left EXCEPT ![s] = MaxTx]
  /\ UNCHANGED <<pc, has, mine, rs, wflag, held0, lres, lost, fin, wq, rq, fly, avail, hand, total, stall, reg,
                 snap, owner, faults, grown, passed, aged, poke, requeued, temp, ownerWaited>>

Hidden ==
  /\ UNCHANGED i
  /\ \/ Snap
     \/ \E s \in Sessions : Plain(s) \/ LockFree(s) \/ Unlock(s) \/ Interrupt(s) \/ LockTimeout(s) \/ Renew(s) \/ Age(s)

TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(TraceLog)
===============================================================================
