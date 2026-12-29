-------------------------- MODULE SharedHeapTrace --------------------------
(* Trace validation for SharedHeap (Option 5B named shared heap with THREAD_ENTRY tcache).
   Each logged event from an instrumented build must match the action it names, by that
   process, with the logged extent, slot, and reclaim outcome. Hidden only allows ghost
   ownership Transfer(t1, Ev.p) directly before Ev.p frees a slot held by another thread.
   Accepted iff TLC reaches i = Len(Log) without violating any safety invariant. *)
EXTENDS SharedHeap, SharedHeapTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

Log == TraceLog

TInit == Init /\ i = 0
Ev == Log[i + 1]

Logged ==
  /\ i < Len(Log)
  /\ i' = i + 1
  /\ \/ /\ Ev.a = "AllocCacheHit"
        /\ AllocCacheHit(Ev.p)
        /\ slotPhase'[Ev.e][Ev.s] = "live"
        /\ slotPhase[Ev.e][Ev.s] = "cached"
        /\ Ev.p \in slotCacheHolders[Ev.e][Ev.s]
     \/ /\ Ev.a = "AllocTryHit"
        /\ AllocTryHit(Ev.p)
        /\ slotPhase'[Ev.e][Ev.s] = "live"
        /\ slotPhase[Ev.e][Ev.s] = "free"
        /\ est[Ev.e] = "linked"
     \/ /\ Ev.a = "AllocMiss"
        /\ AllocMiss(Ev.p)
     \/ /\ Ev.a = "RefillMmapOk"
        /\ RefillMmapOk(Ev.p)
        /\ curExt'[Ev.p] = Ev.e
     \/ /\ Ev.a = "RefillMmapOom"
        /\ RefillMmapOom(Ev.p)
     \/ /\ Ev.a = "RefillPublishOk"
        /\ RefillPublishOk(Ev.p)
        /\ curExt[Ev.p] = Ev.e
     \/ /\ Ev.a = "RefillPublishOom"
        /\ RefillPublishOom(Ev.p)
        /\ curExt[Ev.p] = Ev.e
     \/ /\ Ev.a = "RefillLinkAndAlloc"
        /\ RefillLinkAndAlloc(Ev.p)
        /\ curExt[Ev.p] = Ev.e
        /\ slotPhase'[Ev.e][Ev.s] = "live"
     \/ /\ Ev.a = "BumpReclaimEpoch"
        /\ BumpReclaimEpoch
     \/ /\ Ev.a = "TcacheSyncEpoch"
        /\ TcacheSyncEpoch(Ev.p)
     \/ /\ Ev.a = "FreeToCache"
        /\ FreeToCache(Ev.p)
        /\ slotPhase'[Ev.e][Ev.s] = "cached"
        /\ slotPhase[Ev.e][Ev.s] = "live"
        /\ Ev.p \in slotHolders[Ev.e][Ev.s]
     \/ /\ Ev.a = "TcacheFlushStart"
        /\ TcacheFlushStart(Ev.p)
        /\ curExt'[Ev.p] = Ev.e
        /\ curSlot'[Ev.p] = Ev.s
     \/ /\ Ev.a = "FreeLookup"
        /\ FreeLookup(Ev.p)
        /\ curExt'[Ev.p] = Ev.e
        /\ curSlot'[Ev.p] = Ev.s
     \/ /\ Ev.a = "TcacheFlushRelease"
        /\ curExt[Ev.p] = Ev.e
        /\ curSlot[Ev.p] = Ev.s
        /\ TcacheFlushRelease(Ev.p)
        /\ (Ev.unmap = 1) <=> (pc'[Ev.p] = "free_unmap")
        /\ (Ev.retain = 1) <=> (Ev.empty = 1 /\ pc'[Ev.p] = "idle" /\ est'[Ev.e] = "linked")
        /\ (Ev.empty = 1) <=> (live'[Ev.e] = 0)
     \/ /\ Ev.a = "FreeRelease"
        /\ curExt[Ev.p] = Ev.e
        /\ curSlot[Ev.p] = Ev.s
        /\ FreeRelease(Ev.p)
        /\ (Ev.unmap = 1) <=> (pc'[Ev.p] = "free_unmap")
        /\ (Ev.retain = 1) <=> (Ev.empty = 1 /\ pc'[Ev.p] = "idle" /\ est'[Ev.e] = "linked")
        /\ (Ev.empty = 1) <=> (live'[Ev.e] = 0)
     \/ /\ Ev.a = "FreeUnmap"
        /\ curExt[Ev.p] = Ev.e
        /\ FreeUnmap(Ev.p)

Hidden ==
  /\ i < Len(Log)
  /\ Ev.a \in {"FreeToCache", "FreeLookup"}
  /\ slotPhase[Ev.e][Ev.s] = "live"
  /\ Ev.p \notin slotHolders[Ev.e][Ev.s]
  /\ \E t1 \in Threads \ {Ev.p} :
       /\ t1 \in slotHolders[Ev.e][Ev.s]
       /\ Transfer(t1, Ev.p)
       /\ Ev.p \in slotHolders'[Ev.e][Ev.s]
  /\ UNCHANGED i

TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(Log)
=============================================================================
