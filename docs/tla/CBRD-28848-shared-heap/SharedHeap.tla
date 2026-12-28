--------------------------- MODULE SharedHeap ---------------------------
(* Option 5B named shared heap with THREAD_ENTRY small-block tcache (src/base/runtime_memory.c):
   - One shard lock protects freelist, extents_head, empty_extent, and side-table clear on reclaim.
   - mmap, side-table set (before link), and munmap all happen strictly outside sh->lock (PAR-05).
   - free() reads side[e] without a lock while holding a live chunk reference in e.
   - Each thread entry may cache freed small blocks in its own tcache without touching sh->lock.
   - Cached blocks stay accounted in shard live[e] (preventing unmap) while excluded from monitor liveCnt.
   - Idle trim, retire/exit, overflow, pressure, and reclaimEpoch mismatch flush cached blocks under sh->lock.
   - Any thread can free a chunk allocated by another thread (Transfer action).
   MAP.md names the code line of every action and invariant. *)
EXTENDS Integers, FiniteSets

CONSTANTS Threads, Exts, Slots, MaxOps, Mutant

\* apalache-type: Threads Set(Str)
\* apalache-type: Exts Set(Int)
\* apalache-type: Slots Set(Int)
\* apalache-type: MaxOps Int
\* apalache-type: Mutant Str
\* apalache-type: est Int -> Str
\* apalache-type: side Int -> Int
\* apalache-type: live Int -> Int
\* apalache-type: freeChunks Int -> Int
\* apalache-type: emptyExt Int
\* apalache-type: heldExt Int
\* apalache-type: liveCnt Int
\* apalache-type: setAside Int
\* apalache-type: lock Str
\* apalache-type: pc Str -> Str
\* apalache-type: curExt Str -> Int
\* apalache-type: curSlot Str -> Int
\* apalache-type: slotPhase Int -> (Int -> Str)
\* apalache-type: slotHolders Int -> (Int -> Set(Str))
\* apalache-type: slotCacheHolders Int -> (Int -> Set(Str))
\* apalache-type: slotAllocBy Int -> (Int -> Str)
\* apalache-type: reclaimEpoch Int
\* apalache-type: seenEpoch Str -> Int
\* apalache-type: opsLeft Int
\* apalache-type: uafSeen Bool
\* apalache-type: dblUnmap Bool
\* apalache-type: lockInSys Bool
\* apalache-type: oomStuck Bool
\* apalache-type: flushUnlocked Bool
\* apalache-type: xFreeDone Bool
\* apalache-type: parSysDone Bool
\* apalache-type: cacheReuseDone Bool

VARIABLES est, side, live, freeChunks, emptyExt, heldExt, liveCnt, setAside,
          lock, pc, curExt, curSlot, slotPhase, slotHolders, slotCacheHolders,
          slotAllocBy, reclaimEpoch, seenEpoch, opsLeft, uafSeen, dblUnmap,
          lockInSys, oomStuck, flushUnlocked, xFreeDone, parSysDone, cacheReuseDone

vars == <<est, side, live, freeChunks, emptyExt, heldExt, liveCnt, setAside,
          lock, pc, curExt, curSlot, slotPhase, slotHolders, slotCacheHolders,
          slotAllocBy, reclaimEpoch, seenEpoch, opsLeft, uafSeen, dblUnmap,
          lockInSys, oomStuck, flushUnlocked, xFreeDone, parSysDone, cacheReuseDone>>

None == "none"
Cap == Cardinality(Slots)

\* @type: Set(<<Int, Int>>);
AllSlots == Exts \X Slots

CInit ==
  /\ Threads = {"t1", "t2"}
  /\ Exts = {1, 2}
  /\ Slots = {1, 2}
  /\ MaxOps \in Nat
  /\ MaxOps >= 1
  /\ Mutant = "none"

Init ==
  /\ est = [e \in Exts |-> "unmapped"]
  /\ side = [e \in Exts |-> 0]
  /\ live = [e \in Exts |-> 0]
  /\ freeChunks = [e \in Exts |-> 0]
  /\ emptyExt = 0
  /\ heldExt = 0
  /\ liveCnt = 0
  /\ setAside = 0
  /\ lock = None
  /\ pc = [t \in Threads |-> "idle"]
  /\ curExt = [t \in Threads |-> 0]
  /\ curSlot = [t \in Threads |-> 0]
  /\ slotPhase = [e \in Exts |-> [s \in Slots |-> "free"]]
  /\ slotHolders = [e \in Exts |-> [s \in Slots |-> {}]]
  /\ slotCacheHolders = [e \in Exts |-> [s \in Slots |-> {}]]
  /\ slotAllocBy = [e \in Exts |-> [s \in Slots |-> None]]
  /\ reclaimEpoch = 0
  /\ seenEpoch = [t \in Threads |-> 0]
  /\ opsLeft = MaxOps
  /\ uafSeen = FALSE
  /\ dblUnmap = FALSE
  /\ lockInSys = FALSE
  /\ oomStuck = FALSE
  /\ flushUnlocked = FALSE
  /\ xFreeDone = FALSE
  /\ parSysDone = FALSE
  /\ cacheReuseDone = FALSE

LiveCountInExt(e) ==
  Cardinality({s \in Slots : slotPhase[e][s] \in {"live", "releasing"}})

CachedCountInExt(e) ==
  Cardinality({s \in Slots : slotPhase[e][s] \in {"cached", "flushing"}})

OtherActiveInExt(e, s) ==
  Cardinality({s2 \in Slots : s2 # s /\ slotPhase[e][s2] \in {"live", "releasing"}})

OtherCachedInExt(e, s) ==
  Cardinality({s2 \in Slots : s2 # s /\ slotPhase[e][s2] \in {"cached", "flushing"}})

TotalLiveSlots ==
  Cardinality({p \in AllSlots : slotPhase[p[1]][p[2]] \in {"live", "releasing"}})

(* ------------------------------------------------ Alloc: cache hit / shard hit / miss *)
AllocCacheHit(t) ==
  /\ pc[t] = "idle"
  /\ opsLeft > 0
  /\ \E e \in Exts : \E s \in Slots :
       /\ slotPhase[e][s] = "cached"
       /\ t \in slotCacheHolders[e][s]
       /\ slotPhase' = [slotPhase EXCEPT ![e][s] = "live"]
       /\ slotCacheHolders' = [slotCacheHolders EXCEPT ![e][s] = @ \ {t}]
       /\ slotHolders' = [slotHolders EXCEPT ![e][s] = {t}]
       /\ slotAllocBy' = [slotAllocBy EXCEPT ![e][s] = t]
       /\ liveCnt' = liveCnt + 1
       /\ opsLeft' = opsLeft - 1
       /\ uafSeen' = (uafSeen \/ side[e] # 1 \/ est[e] # "linked")
       /\ cacheReuseDone' = TRUE
  /\ UNCHANGED <<est, side, live, freeChunks, emptyExt, heldExt, setAside, lock, pc,
                 curExt, curSlot, reclaimEpoch, seenEpoch, dblUnmap, lockInSys,
                 oomStuck, flushUnlocked, xFreeDone, parSysDone>>

AllocTryHit(t) ==
  /\ pc[t] = "idle"
  /\ opsLeft > 0
  /\ lock = None
  /\ \E e \in Exts : \E s \in Slots :
       /\ est[e] = "linked"
       /\ freeChunks[e] > 0
       /\ slotPhase[e][s] = "free"
       /\ freeChunks' = [freeChunks EXCEPT ![e] = @ - 1]
       /\ live' = [live EXCEPT ![e] = @ + 1]
       /\ liveCnt' = liveCnt + 1
       /\ slotPhase' = [slotPhase EXCEPT ![e][s] = "live"]
       /\ slotHolders' = [slotHolders EXCEPT ![e][s] = {t}]
       /\ slotAllocBy' = [slotAllocBy EXCEPT ![e][s] = t]
       /\ opsLeft' = opsLeft - 1
  /\ UNCHANGED <<est, side, emptyExt, heldExt, setAside, lock, pc, curExt, curSlot,
                 slotCacheHolders, reclaimEpoch, seenEpoch, uafSeen, dblUnmap,
                 lockInSys, oomStuck, flushUnlocked, xFreeDone, parSysDone, cacheReuseDone>>

AllocMiss(t) ==
  /\ pc[t] = "idle"
  /\ opsLeft > 0
  /\ lock = None
  /\ \A e \in Exts : est[e] # "linked" \/ freeChunks[e] = 0
  /\ opsLeft' = opsLeft - 1
  /\ pc' = [pc EXCEPT ![t] = "refill_mmap"]
  \* dead-ok: mutant-mmap-under-lock branch only
  /\ lock' = IF Mutant = "mmap-under-lock" THEN t ELSE None
  /\ UNCHANGED <<est, side, live, freeChunks, emptyExt, heldExt, liveCnt, setAside,
                 curExt, curSlot, slotPhase, slotHolders, slotCacheHolders, slotAllocBy,
                 reclaimEpoch, seenEpoch, uafSeen, dblUnmap, lockInSys, oomStuck,
                 flushUnlocked, xFreeDone, parSysDone, cacheReuseDone>>

(* ------------------------------------------------ Refill (strictly unlocked) *)
RefillMmapOk(t) ==
  /\ pc[t] = "refill_mmap"
  /\ \E e \in Exts :
       /\ est[e] = "unmapped"
       /\ est' = [est EXCEPT ![e] = "mapped"]
       /\ curExt' = [curExt EXCEPT ![t] = e]
       /\ pc' = [pc EXCEPT ![t] = "refill_publish"]
       /\ lockInSys' = (lockInSys \/ (lock # None))
       /\ parSysDone' = (parSysDone \/ (\E u \in Threads : u # t /\ pc[u] = "free_unmap"))
  /\ UNCHANGED <<side, live, freeChunks, emptyExt, heldExt, liveCnt, setAside,
                 lock, curSlot, slotPhase, slotHolders, slotCacheHolders, slotAllocBy,
                 reclaimEpoch, seenEpoch, opsLeft, uafSeen, dblUnmap, oomStuck,
                 flushUnlocked, xFreeDone, cacheReuseDone>>

RefillMmapOom(t) ==
  /\ pc[t] = "refill_mmap"
  /\ pc' = [pc EXCEPT ![t] = "idle"]
  /\ IF Mutant = "forget-unlock-oom"
       \* dead-ok: mutant-forget-unlock-oom branch only
       THEN /\ lock' = t
            /\ oomStuck' = TRUE
       ELSE /\ lock' = IF lock = t THEN None ELSE lock
            /\ oomStuck' = oomStuck
  /\ UNCHANGED <<est, side, live, freeChunks, emptyExt, heldExt, liveCnt, setAside,
                 curExt, curSlot, slotPhase, slotHolders, slotCacheHolders, slotAllocBy,
                 reclaimEpoch, seenEpoch, opsLeft, uafSeen, dblUnmap, lockInSys,
                 flushUnlocked, xFreeDone, parSysDone, cacheReuseDone>>

RefillPublishOk(t) ==
  /\ pc[t] = "refill_publish"
  /\ curExt[t] \in Exts
  /\ LET e == curExt[t]
     IN /\ side' = [side EXCEPT ![e] = 1]
        /\ est' = [est EXCEPT ![e] = "published"]
        /\ pc' = [pc EXCEPT ![t] = "refill_link"]
  /\ UNCHANGED <<live, freeChunks, emptyExt, heldExt, liveCnt, setAside,
                 lock, curExt, curSlot, slotPhase, slotHolders, slotCacheHolders, slotAllocBy,
                 reclaimEpoch, seenEpoch, opsLeft, uafSeen, dblUnmap, lockInSys, oomStuck,
                 flushUnlocked, xFreeDone, parSysDone, cacheReuseDone>>

RefillPublishOom(t) ==
  /\ pc[t] = "refill_publish"
  /\ curExt[t] \in Exts
  /\ LET e == curExt[t]
     IN /\ est' = [est EXCEPT ![e] = "unmapped"]
        /\ curExt' = [curExt EXCEPT ![t] = 0]
        /\ pc' = [pc EXCEPT ![t] = "idle"]
        /\ IF Mutant = "forget-unlock-oom"
             \* dead-ok: mutant-forget-unlock-oom branch only
             THEN /\ lock' = t
                  /\ oomStuck' = TRUE
             ELSE /\ lock' = IF lock = t THEN None ELSE lock
                  /\ oomStuck' = oomStuck
  /\ UNCHANGED <<side, live, freeChunks, emptyExt, heldExt, liveCnt, setAside,
                 curSlot, slotPhase, slotHolders, slotCacheHolders, slotAllocBy,
                 reclaimEpoch, seenEpoch, opsLeft, uafSeen, dblUnmap, lockInSys,
                 flushUnlocked, xFreeDone, parSysDone, cacheReuseDone>>

RefillLinkAndAlloc(t) ==
  /\ pc[t] = "refill_link"
  /\ curExt[t] \in Exts
  /\ (lock = None \/ lock = t)
  /\ \E s \in Slots :
       LET e == curExt[t]
       IN /\ est' = [est EXCEPT ![e] = "linked"]
          /\ live' = [live EXCEPT ![e] = 1]
          /\ freeChunks' = [freeChunks EXCEPT ![e] = Cap - 1]
          /\ heldExt' = heldExt + 1
          /\ setAside' = setAside + 1
          /\ liveCnt' = liveCnt + 1
          /\ slotPhase' = [slotPhase EXCEPT ![e][s] = "live"]
          /\ slotHolders' = [slotHolders EXCEPT ![e][s] = {t}]
          /\ slotAllocBy' = [slotAllocBy EXCEPT ![e][s] = t]
          /\ curExt' = [curExt EXCEPT ![t] = 0]
          /\ lock' = None
          /\ pc' = [pc EXCEPT ![t] = "idle"]
  /\ UNCHANGED <<side, emptyExt, curSlot, slotCacheHolders, reclaimEpoch, seenEpoch,
                 opsLeft, uafSeen, dblUnmap, lockInSys, oomStuck, flushUnlocked,
                 xFreeDone, parSysDone, cacheReuseDone>>

(* ------------------------------------------------ Transfer (cross-thread free) *)
Transfer(t1, t2) ==
  /\ t1 # t2
  /\ pc[t1] = "idle"
  /\ \E e \in Exts : \E s \in Slots :
       /\ slotPhase[e][s] = "live"
       /\ t1 \in slotHolders[e][s]
       /\ t2 \notin slotHolders[e][s]
       \* dead-ok: mutant-dup-handle branch only
       /\ slotHolders' = [slotHolders EXCEPT ![e][s] =
            IF Mutant = "dup-handle" THEN @ \cup {t2} ELSE (@ \ {t1}) \cup {t2}]
  /\ UNCHANGED <<est, side, live, freeChunks, emptyExt, heldExt, liveCnt, setAside,
                 lock, pc, curExt, curSlot, slotPhase, slotCacheHolders, slotAllocBy,
                 reclaimEpoch, seenEpoch, opsLeft, uafSeen, dblUnmap, lockInSys, oomStuck,
                 flushUnlocked, xFreeDone, parSysDone, cacheReuseDone>>

(* ------------------------------------------------ Reclaim epoch & tcache *)
BumpReclaimEpoch ==
  /\ reclaimEpoch = 0
  /\ reclaimEpoch' = 1
  /\ UNCHANGED <<est, side, live, freeChunks, emptyExt, heldExt, liveCnt, setAside,
                 lock, pc, curExt, curSlot, slotPhase, slotHolders, slotCacheHolders,
                 slotAllocBy, seenEpoch, opsLeft, uafSeen, dblUnmap, lockInSys, oomStuck,
                 flushUnlocked, xFreeDone, parSysDone, cacheReuseDone>>

TcacheSyncEpoch(t) ==
  /\ pc[t] = "idle"
  /\ seenEpoch[t] # reclaimEpoch
  /\ \A e \in Exts : \A s \in Slots : t \notin slotCacheHolders[e][s]
  /\ seenEpoch' = [seenEpoch EXCEPT ![t] = reclaimEpoch]
  /\ UNCHANGED <<est, side, live, freeChunks, emptyExt, heldExt, liveCnt, setAside,
                 lock, pc, curExt, curSlot, slotPhase, slotHolders, slotCacheHolders,
                 slotAllocBy, reclaimEpoch, opsLeft, uafSeen, dblUnmap, lockInSys, oomStuck,
                 flushUnlocked, xFreeDone, parSysDone, cacheReuseDone>>

FreeToCache(t) ==
  /\ pc[t] = "idle"
  /\ seenEpoch[t] = reclaimEpoch
  /\ \E e \in Exts : \E s \in Slots :
       /\ slotPhase[e][s] = "live"
       /\ t \in slotHolders[e][s]
       /\ slotPhase' = [slotPhase EXCEPT ![e][s] = "cached"]
       /\ slotHolders' = [slotHolders EXCEPT ![e][s] = @ \ {t}]
       /\ IF Mutant = "block-in-two-caches"
            \* dead-ok: mutant-block-in-two-caches branch only
            THEN \E u \in Threads \ {t} :
                   \* dead-ok: mutant-block-in-two-caches branch only
                   slotCacheHolders' = [slotCacheHolders EXCEPT ![e][s] = {t, u}]
            ELSE slotCacheHolders' = [slotCacheHolders EXCEPT ![e][s] = {t}]
       /\ liveCnt' = liveCnt - 1
       /\ uafSeen' = (uafSeen \/ side[e] # 1 \/ est[e] # "linked")
       /\ xFreeDone' = (xFreeDone \/ slotAllocBy[e][s] # t)
  /\ UNCHANGED <<est, side, live, freeChunks, emptyExt, heldExt, setAside,
                 lock, pc, curExt, curSlot, slotAllocBy, reclaimEpoch, seenEpoch,
                 opsLeft, dblUnmap, lockInSys, oomStuck, flushUnlocked, parSysDone,
                 cacheReuseDone>>

(* Models idle trim, retire/exit, bin overflow, and pressure/epoch flush. *)
TcacheFlushStart(t) ==
  /\ pc[t] = "idle"
  /\ \E e \in Exts : \E s \in Slots :
       /\ slotPhase[e][s] = "cached"
       /\ t \in slotCacheHolders[e][s]
       /\ curExt' = [curExt EXCEPT ![t] = e]
       /\ curSlot' = [curSlot EXCEPT ![t] = s]
       /\ slotPhase' = [slotPhase EXCEPT ![e][s] = "flushing"]
       /\ slotCacheHolders' = [slotCacheHolders EXCEPT ![e][s] = @ \ {t}]
       /\ seenEpoch' = [seenEpoch EXCEPT ![t] = reclaimEpoch]
       /\ uafSeen' = (uafSeen \/ side[e] # 1 \/ est[e] # "linked")
       /\ pc' = [pc EXCEPT ![t] = "tcache_flush"]
  /\ UNCHANGED <<est, side, live, freeChunks, emptyExt, heldExt, liveCnt, setAside,
                 lock, slotHolders, slotAllocBy, reclaimEpoch, opsLeft, dblUnmap,
                 lockInSys, oomStuck, flushUnlocked, xFreeDone, parSysDone, cacheReuseDone>>

(* ------------------------------------------------ Free: lock-free lookup -> locked release -> unlocked unmap *)
FreeLookup(t) ==
  /\ pc[t] = "idle"
  /\ \E e \in Exts : \E s \in Slots :
       /\ slotPhase[e][s] = "live"
       /\ t \in slotHolders[e][s]
       /\ curExt' = [curExt EXCEPT ![t] = e]
       /\ curSlot' = [curSlot EXCEPT ![t] = s]
       /\ slotPhase' = [slotPhase EXCEPT ![e][s] = "releasing"]
       /\ slotHolders' = [slotHolders EXCEPT ![e][s] = @ \ {t}]
       /\ uafSeen' = (uafSeen \/ side[e] # 1 \/ est[e] # "linked")
       /\ xFreeDone' = (xFreeDone \/ slotAllocBy[e][s] # t)
       /\ pc' = [pc EXCEPT ![t] = "free_release"]
  /\ UNCHANGED <<est, side, live, freeChunks, emptyExt, heldExt, liveCnt, setAside,
                 lock, slotCacheHolders, slotAllocBy, reclaimEpoch, seenEpoch, opsLeft,
                 dblUnmap, lockInSys, oomStuck, flushUnlocked, parSysDone, cacheReuseDone>>

ReleaseChunk(t, isFlush) ==
  /\ curExt[t] \in Exts
  /\ curSlot[t] \in Slots
  /\ IF isFlush /\ Mutant = "flush-without-lock"
       \* dead-ok: mutant-flush-without-lock branch only
       THEN flushUnlocked' = TRUE
       ELSE /\ lock = None
            /\ flushUnlocked' = flushUnlocked
  /\ LET e == curExt[t]
         s == curSlot[t]
         newLive == live[e] - 1
         newLiveCnt == IF isFlush THEN liveCnt ELSE liveCnt - 1
         canRetain == IF emptyExt = 0 THEN TRUE
                      ELSE IF emptyExt = e THEN TRUE
                      ELSE live[emptyExt] > 0
         badCachedUnmap == Mutant = "unmap-with-cached"
                           /\ OtherActiveInExt(e, s) = 0
                           /\ OtherCachedInExt(e, s) > 0
     IN IF (Mutant = "unmap-nonempty" /\ newLive > 0) \/ badCachedUnmap
          \* dead-ok: mutant-unmap-nonempty and mutant-unmap-with-cached branches only
          THEN /\ est' = [est EXCEPT ![e] = "draining"]
               /\ side' = [side EXCEPT ![e] = 0]
               /\ heldExt' = heldExt - 1
               /\ setAside' = setAside - 1
               /\ live' = [live EXCEPT ![e] = newLive]
               /\ freeChunks' = [freeChunks EXCEPT ![e] = @ + 1]
               /\ liveCnt' = newLiveCnt
               /\ slotPhase' = [slotPhase EXCEPT ![e][s] = "free"]
               /\ slotAllocBy' = [slotAllocBy EXCEPT ![e][s] = None]
               /\ curSlot' = [curSlot EXCEPT ![t] = 0]
               /\ pc' = [pc EXCEPT ![t] = "free_unmap"]
               /\ UNCHANGED <<emptyExt, curExt, lock, dblUnmap>>
        ELSE IF newLive > 0
          THEN /\ live' = [live EXCEPT ![e] = newLive]
               /\ freeChunks' = [freeChunks EXCEPT ![e] = @ + 1]
               /\ liveCnt' = newLiveCnt
               /\ slotPhase' = [slotPhase EXCEPT ![e][s] = "free"]
               /\ slotAllocBy' = [slotAllocBy EXCEPT ![e][s] = None]
               /\ curExt' = [curExt EXCEPT ![t] = 0]
               /\ curSlot' = [curSlot EXCEPT ![t] = 0]
               /\ pc' = [pc EXCEPT ![t] = "idle"]
               /\ UNCHANGED <<est, side, emptyExt, heldExt, setAside, lock, dblUnmap>>
        ELSE \* Extent is empty: retain as single emptyExt, or unlink+clear+drain
          \E pressure \in {FALSE, TRUE} :
            IF ~pressure /\ canRetain
              THEN /\ live' = [live EXCEPT ![e] = 0]
                   /\ freeChunks' = [freeChunks EXCEPT ![e] = Cap]
                   /\ liveCnt' = newLiveCnt
                   /\ slotPhase' = [slotPhase EXCEPT ![e][s] = "free"]
                   /\ slotAllocBy' = [slotAllocBy EXCEPT ![e][s] = None]
                   /\ emptyExt' = e
                   /\ curExt' = [curExt EXCEPT ![t] = 0]
                   /\ curSlot' = [curSlot EXCEPT ![t] = 0]
                   /\ pc' = [pc EXCEPT ![t] = "idle"]
                   /\ UNCHANGED <<est, side, heldExt, setAside, lock, dblUnmap>>
              ELSE /\ live' = [live EXCEPT ![e] = 0]
                   /\ freeChunks' = [freeChunks EXCEPT ![e] = 0]
                   /\ liveCnt' = newLiveCnt
                   /\ slotPhase' = [slotPhase EXCEPT ![e][s] = "free"]
                   /\ slotAllocBy' = [slotAllocBy EXCEPT ![e][s] = None]
                   /\ emptyExt' = IF emptyExt = e THEN 0 ELSE emptyExt
                   /\ est' = [est EXCEPT ![e] = "draining"]
                   \* dead-ok: mutant-unmap-before-clear and mutant-unlock-before-unlink branches only
                   /\ side' = IF Mutant \in {"unmap-before-clear", "unlock-before-unlink"}
                                THEN side
                                ELSE [side EXCEPT ![e] = 0]
                   \* dead-ok: mutant-skip-held-dec branch only
                   /\ heldExt' = IF Mutant = "skip-held-dec" THEN heldExt ELSE heldExt - 1
                   \* dead-ok: mutant-skip-held-dec branch only
                   /\ setAside' = IF Mutant = "skip-held-dec" THEN setAside ELSE setAside - 1
                   /\ dblUnmap' = (dblUnmap \/ est[e] # "linked")
                   /\ lock' = None
                   \* dead-ok: mutant-unlock-before-unlink branch only
                   /\ pc' = [pc EXCEPT ![t] = IF Mutant = "unlock-before-unlink"
                                               THEN "free_race_clear"
                                               ELSE "free_unmap"]
                   /\ curSlot' = [curSlot EXCEPT ![t] = 0]
                   /\ UNCHANGED curExt
  /\ UNCHANGED <<slotHolders, slotCacheHolders, reclaimEpoch, seenEpoch, opsLeft,
                 uafSeen, lockInSys, oomStuck, xFreeDone, parSysDone, cacheReuseDone>>

FreeRelease(t) ==
  /\ pc[t] = "free_release"
  /\ ReleaseChunk(t, FALSE)

TcacheFlushRelease(t) ==
  /\ pc[t] = "tcache_flush"
  /\ ReleaseChunk(t, TRUE)

\* dead-ok: mutant-unlock-before-unlink only
FreeRaceClear(t) ==
  /\ pc[t] = "free_race_clear"
  /\ curExt[t] \in Exts
  /\ LET e == curExt[t]
     \* dead-ok: mutant-unlock-before-unlink only
     IN /\ side' = [side EXCEPT ![e] = 0]
        /\ pc' = [pc EXCEPT ![t] = "free_unmap"]
  /\ UNCHANGED <<est, live, freeChunks, emptyExt, heldExt, liveCnt, setAside,
                 lock, curExt, curSlot, slotPhase, slotHolders, slotCacheHolders,
                 slotAllocBy, reclaimEpoch, seenEpoch, opsLeft, uafSeen, dblUnmap,
                 lockInSys, oomStuck, flushUnlocked, xFreeDone, parSysDone, cacheReuseDone>>

FreeUnmap(t) ==
  /\ pc[t] = "free_unmap"
  /\ curExt[t] \in Exts
  /\ LET e == curExt[t]
     IN /\ dblUnmap' = (dblUnmap \/ est[e] # "draining" \/ live[e] # 0)
        /\ lockInSys' = (lockInSys \/ lock # None)
        \* dead-ok: mutant-unmap-before-clear branch only
        /\ uafSeen' = (uafSeen \/ (Mutant = "unmap-before-clear" /\ side[e] # 0))
        /\ est' = [est EXCEPT ![e] = "unmapped"]
        \* dead-ok: mutant-unmap-before-clear branch only
        /\ side' = IF Mutant = "unmap-before-clear" THEN [side EXCEPT ![e] = 0] ELSE side
        /\ curExt' = [curExt EXCEPT ![t] = 0]
        /\ pc' = [pc EXCEPT ![t] = "idle"]
        /\ parSysDone' = (parSysDone \/ (\E u \in Threads : u # t /\ pc[u] = "refill_mmap"))
  /\ UNCHANGED <<live, freeChunks, emptyExt, heldExt, liveCnt, setAside,
                 lock, curSlot, slotPhase, slotHolders, slotCacheHolders, slotAllocBy,
                 reclaimEpoch, seenEpoch, opsLeft, oomStuck, flushUnlocked, xFreeDone,
                 cacheReuseDone>>

(* ------------------------------------------------ Next *)
Next ==
  \/ \E t \in Threads :
       \/ AllocCacheHit(t)
       \/ AllocTryHit(t)
       \/ AllocMiss(t)
       \/ RefillMmapOk(t)
       \/ RefillMmapOom(t)
       \/ RefillPublishOk(t)
       \/ RefillPublishOom(t)
       \/ RefillLinkAndAlloc(t)
       \/ TcacheSyncEpoch(t)
       \/ FreeToCache(t)
       \/ TcacheFlushStart(t)
       \/ TcacheFlushRelease(t)
       \/ FreeLookup(t)
       \/ FreeRelease(t)
       \* dead-ok: mutant-unlock-before-unlink only
       \/ FreeRaceClear(t)
       \/ FreeUnmap(t)
  \/ \E t1, t2 \in Threads : Transfer(t1, t2)
  \/ BumpReclaimEpoch
  \/ /\ opsLeft = 0
     /\ \A t \in Threads : pc[t] = "idle"
     /\ \A e \in Exts : \A s \in Slots : slotPhase[e][s] = "free"
     /\ UNCHANGED vars

Spec == Init /\ [][Next]_vars

(* ------------------------------------------------ Invariants (C1..C6) *)
TypeOK ==
  /\ est \in [Exts -> {"unmapped", "mapped", "published", "linked", "draining"}]
  /\ side \in [Exts -> {0, 1}]
  /\ live \in [Exts -> Int]
  /\ \A e \in Exts : live[e] >= 0 /\ live[e] <= Cap
  /\ freeChunks \in [Exts -> Int]
  /\ \A e \in Exts : freeChunks[e] >= 0 /\ freeChunks[e] <= Cap
  /\ emptyExt \in ({0} \cup Exts)
  /\ heldExt \in Int
  /\ heldExt >= 0 /\ heldExt <= Cardinality(Exts) + 1
  /\ liveCnt \in Int
  /\ liveCnt >= 0 /\ liveCnt <= Cardinality(Exts) * Cap
  /\ setAside \in Int
  /\ setAside >= 0 /\ setAside <= Cardinality(Exts) + 1
  /\ lock \in ({None} \cup Threads)
  /\ pc \in [Threads -> {"idle", "refill_mmap", "refill_publish", "refill_link",
                         "free_release", "tcache_flush", "free_race_clear", "free_unmap"}]
  /\ curExt \in [Threads -> ({0} \cup Exts)]
  /\ curSlot \in [Threads -> ({0} \cup Slots)]
  /\ slotPhase \in [Exts -> [Slots -> {"free", "live", "releasing", "cached", "flushing"}]]
  /\ slotHolders \in [Exts -> [Slots -> SUBSET Threads]]
  /\ slotCacheHolders \in [Exts -> [Slots -> SUBSET Threads]]
  /\ slotAllocBy \in [Exts -> [Slots -> ({None} \cup Threads)]]
  /\ reclaimEpoch \in {0, 1}
  /\ seenEpoch \in [Threads -> {0, 1}]
  /\ opsLeft \in Int
  /\ opsLeft >= 0 /\ opsLeft <= MaxOps
  /\ uafSeen \in BOOLEAN
  /\ dblUnmap \in BOOLEAN
  /\ lockInSys \in BOOLEAN
  /\ oomStuck \in BOOLEAN
  /\ flushUnlocked \in BOOLEAN
  /\ xFreeDone \in BOOLEAN
  /\ parSysDone \in BOOLEAN
  /\ cacheReuseDone \in BOOLEAN

\* C1: Lock-free side_table lookup never observes cleared/stale metadata for a live or cached chunk
SideTableSafe ==
  /\ ~uafSeen
  /\ \A e \in Exts : est[e] = "linked" => side[e] = 1
  /\ \A e \in Exts : est[e] = "unmapped" => side[e] = 0
  /\ \A e \in Exts : est[e] = "draining" => side[e] = 0

\* C2: An extent is unmapped only when unlinked, empty, and holding zero cached/flushing chunks
NoDoubleOrNonEmptyUnmap ==
  /\ ~dblUnmap
  /\ \A e \in Exts : est[e] = "draining" => (live[e] = 0 /\ CachedCountInExt(e) = 0)
  /\ \A e \in Exts : est[e] = "unmapped" => (live[e] = 0 /\ freeChunks[e] = 0 /\ CachedCountInExt(e) = 0)

\* C3: Exact accounting: held == linked, shard live == live + cached, monitor liveCnt excludes cached
AccountingExact ==
  /\ heldExt = Cardinality({e \in Exts : est[e] = "linked"})
  /\ setAside = heldExt
  /\ liveCnt <= heldExt * Cap
  /\ \A e \in Exts : est[e] = "linked" => live[e] + freeChunks[e] = Cap
  /\ emptyExt # 0 => est[emptyExt] = "linked"

\* C4: Never hold sh->lock during mmap/munmap, and OOM never leaves lock held
NoLockInSysOrLeak ==
  /\ ~lockInSys
  /\ ~oomStuck

\* C5: Live-handle conservation: every live slot has one owner, every releasing slot has one thread
HandleConservation ==
  /\ \A e \in Exts : \A s \in Slots :
       slotPhase[e][s] = "live" => Cardinality(slotHolders[e][s]) = 1
  /\ \A e \in Exts : \A s \in Slots :
       slotPhase[e][s] # "live" => slotHolders[e][s] = {}
  /\ \A e \in Exts : live[e] = LiveCountInExt(e) + CachedCountInExt(e)
  /\ \A e \in Exts : \A s \in Slots :
       slotPhase[e][s] = "releasing" <=>
         (\E t \in Threads : pc[t] = "free_release" /\ curExt[t] = e /\ curSlot[t] = s)

\* C6: tcache exclusivity, linked extent backing, and locked flush
CacheSafe ==
  /\ ~flushUnlocked
  /\ \A e \in Exts : \A s \in Slots :
       slotPhase[e][s] = "cached" => (Cardinality(slotCacheHolders[e][s]) = 1 /\ est[e] = "linked")
  /\ \A e \in Exts : \A s \in Slots :
       slotPhase[e][s] # "cached" => slotCacheHolders[e][s] = {}
  /\ \A e \in Exts : \A s \in Slots :
       slotPhase[e][s] = "flushing" <=>
         (\E t \in Threads : pc[t] = "tcache_flush" /\ curExt[t] = e /\ curSlot[t] = s)

\* Witnesses (expected violated)
NotCrossThreadFree == ~xFreeDone
NotParallelSys == ~parSysDone
NotCacheReuse == ~cacheReuseDone

\* Well-formedness conjuncts for IndInv
LiveCntExact == liveCnt = TotalLiveSlots

ExtNonLinkedEmpty ==
  \A e \in Exts : est[e] # "linked" =>
    (live[e] = 0 /\ freeChunks[e] = 0 /\ (\A s \in Slots : slotPhase[e][s] = "free"))

ExtSideMappedZero ==
  \A e \in Exts : est[e] = "mapped" => side[e] = 0

ExtSidePublishedOne ==
  \A e \in Exts : est[e] = "published" => side[e] = 1

ThreadIdleCur ==
  \A t \in Threads : pc[t] \in {"idle", "refill_mmap"} => (curExt[t] = 0 /\ curSlot[t] = 0)

ThreadNoSlotCur ==
  \A t \in Threads : pc[t] \in {"refill_publish", "refill_link", "free_unmap"} =>
    (curExt[t] \in Exts /\ curSlot[t] = 0)

ThreadReleaseCur ==
  \A t \in Threads : pc[t] = "free_release" =>
    (curExt[t] \in Exts /\ curSlot[t] \in Slots /\
     IF curExt[t] \in Exts /\ curSlot[t] \in Slots
       THEN slotPhase[curExt[t]][curSlot[t]] = "releasing"
            /\ est[curExt[t]] = "linked"
            /\ live[curExt[t]] >= 1
       ELSE FALSE)

ThreadFlushCur ==
  \A t \in Threads : pc[t] = "tcache_flush" =>
    (curExt[t] \in Exts /\ curSlot[t] \in Slots /\
     IF curExt[t] \in Exts /\ curSlot[t] \in Slots
       THEN slotPhase[curExt[t]][curSlot[t]] = "flushing"
            /\ est[curExt[t]] = "linked"
            /\ live[curExt[t]] >= 1
       ELSE FALSE)

ThreadPhaseEst ==
  \A t \in Threads :
    /\ (pc[t] = "refill_publish" => IF curExt[t] \in Exts THEN est[curExt[t]] = "mapped" ELSE FALSE)
    /\ (pc[t] = "refill_link" => IF curExt[t] \in Exts THEN est[curExt[t]] = "published" ELSE FALSE)
    /\ (pc[t] = "free_unmap" => IF curExt[t] \in Exts THEN est[curExt[t]] = "draining" ELSE FALSE)

ExtOwnerMapped ==
  \A e \in Exts : est[e] = "mapped" => (\E t \in Threads : pc[t] = "refill_publish" /\ curExt[t] = e)

ExtOwnerPublished ==
  \A e \in Exts : est[e] = "published" => (\E t \in Threads : pc[t] = "refill_link" /\ curExt[t] = e)

ExtOwnerDraining ==
  \A e \in Exts : est[e] = "draining" => (\E t \in Threads : pc[t] = "free_unmap" /\ curExt[t] = e)

UniqueExtOwner ==
  \A t1, t2 \in Threads :
    (t1 # t2
     /\ pc[t1] \in {"refill_publish", "refill_link", "free_unmap"}
     /\ pc[t2] \in {"refill_publish", "refill_link", "free_unmap"})
    => curExt[t1] # curExt[t2]

UniqueSlotOwner ==
  \A t1, t2 \in Threads :
    (t1 # t2
     /\ pc[t1] \in {"free_release", "tcache_flush"}
     /\ pc[t2] \in {"free_release", "tcache_flush"})
    => (curExt[t1] # curExt[t2] \/ curSlot[t1] # curSlot[t2])

NoRaceClearPc == \A t \in Threads : pc[t] # "free_race_clear"

LockFreeAtBoundary == lock = None

IndInv ==
  /\ TypeOK
  /\ SideTableSafe
  /\ NoDoubleOrNonEmptyUnmap
  /\ AccountingExact
  /\ NoLockInSysOrLeak
  /\ HandleConservation
  /\ CacheSafe
  /\ LiveCntExact
  /\ ExtNonLinkedEmpty
  /\ ExtSideMappedZero
  /\ ExtSidePublishedOne
  /\ ThreadIdleCur
  /\ ThreadNoSlotCur
  /\ ThreadReleaseCur
  /\ ThreadFlushCur
  /\ ThreadPhaseEst
  /\ ExtOwnerMapped
  /\ ExtOwnerPublished
  /\ ExtOwnerDraining
  /\ UniqueExtOwner
  /\ UniqueSlotOwner
  /\ NoRaceClearPc
  /\ LockFreeAtBoundary

=============================================================================
