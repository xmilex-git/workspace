---------------------------- MODULE PlanPool ----------------------------
(* The pool the memory of cached plans comes from (runtime_memory.c, rtmem_pool_take (), rtmem_pool_put ()).
   What runs under g_pool.mutex is one step. mmap, the side table and munmap run without it, each a step of its own. *)
EXTENDS Integers, FiniteSets

CONSTANTS
  \* @type: Set(Str);
  Threads,
  \* @type: Set(Int);
  Slots,
  \* @type: Set(Int);
  Units,
  \* @type: Set(Int);
  Addrs,
  \* @type: Int;
  Keep,
  \* @type: Int;
  MaxOwn,
  \* @type: Str;
  Mutant

VARIABLES
  \* @type: Int -> Int;
  slotAddr,   \* 0: the slot is a hole
  \* @type: Int -> Set(Int);
  free,
  \* @type: Set(Int);
  mapped,     \* addresses the system has given out
  \* @type: Set(Int);
  side,       \* addresses the side table shows as arena memory
  \* @type: Str -> Set(<<Int, Int, Int>>);
  owned,      \* runs an arena holds: slot, unit, address it writes to
  \* @type: Str -> Str;
  pc,
  \* @type: Str -> Int;
  cur,        \* the address a thread maps or unmaps
  \* @type: Str -> Int;
  gs,         \* the slot of the segment it unmaps
  \* @type: Int;
  nSegs,
  \* @type: Int;
  nFree,
  \* @type: Bool;
  slotReused, \* a slot got a new segment while its old one was still mapped
  \* @type: Bool;
  noSlot      \* a mapped segment found no slot

vars == <<slotAddr, free, mapped, side, owned, pc, cur, gs, nSegs, nFree, slotReused, noSlot>>

PCs == {"idle", "take", "map", "setside", "insert", "clear", "munmap"}
Used == {s \in Slots : slotAddr[s] # 0}
WithRoom == {s \in Slots : free[s] # {}}
Lowest(S) == CHOOSE s \in S : \A x \in S : s <= x

Init ==
  /\ slotAddr = [s \in Slots |-> 0]
  /\ free = [s \in Slots |-> {}]
  /\ mapped = {} /\ side = {}
  /\ owned = [t \in Threads |-> {}]
  /\ pc = [t \in Threads |-> "idle"]
  /\ cur = [t \in Threads |-> 0]
  /\ gs = [t \in Threads |-> 0]
  /\ nSegs = 0 /\ nFree = 0
  /\ slotReused = FALSE /\ noSlot = FALSE

Ask(t) ==
  /\ pc[t] = "idle" /\ Cardinality(owned[t]) < MaxOwn
  /\ pc' = [pc EXCEPT ![t] = "take"]
  /\ UNCHANGED <<slotAddr, free, mapped, side, owned, cur, gs, nSegs, nFree, slotReused, noSlot>>

(* rtmem_pool_take (), locked: a unit of the lowest segment that has one, or go and map a segment *)
Take(t) ==
  /\ pc[t] = "take"
  /\ IF WithRoom # {}
       THEN \E u \in free[Lowest(WithRoom)] :
              LET s == Lowest(WithRoom) IN
              /\ free' = [free EXCEPT ![s] = IF Mutant = "keep_bit" THEN @ ELSE @ \ {u}]
              /\ owned' = [owned EXCEPT ![t] = @ \cup {<<s, u, slotAddr[s]>>}]
              /\ nFree' = nFree - 1
              /\ pc' = [pc EXCEPT ![t] = "idle"]
       ELSE /\ pc' = [pc EXCEPT ![t] = "map"]
            /\ UNCHANGED <<free, owned, nFree>>
  /\ UNCHANGED <<slotAddr, mapped, side, cur, gs, nSegs, slotReused, noSlot>>

(* rtmem_arena_map (): mmap, then the side table *)
Map(t) ==
  /\ pc[t] = "map"
  /\ \/ \E a \in Addrs \ mapped :
          /\ mapped' = mapped \cup {a}
          /\ cur' = [cur EXCEPT ![t] = a]
          /\ pc' = [pc EXCEPT ![t] = "setside"]
     \/ /\ pc' = [pc EXCEPT ![t] = "idle"]       \* mmap failed: the caller gets an error
        /\ UNCHANGED <<mapped, cur>>
  /\ UNCHANGED <<slotAddr, free, side, owned, gs, nSegs, nFree, slotReused, noSlot>>

SetSide(t) ==
  /\ pc[t] = "setside"
  /\ side' = side \cup {cur[t]}
  /\ pc' = [pc EXCEPT ![t] = "insert"]
  /\ UNCHANGED <<slotAddr, free, mapped, owned, cur, gs, nSegs, nFree, slotReused, noSlot>>

(* rtmem_pool_take (), locked again: the new segment goes into a hole, and the units are taken in the same section, from
   the lowest segment that has room by now *)
Insert(t) ==
  /\ pc[t] = "insert"
  /\ IF Used = Slots
       THEN /\ pc' = [pc EXCEPT ![t] = "clear"]
            /\ noSlot' = TRUE
            /\ UNCHANGED <<slotAddr, free, owned, cur, nSegs, nFree, slotReused>>
       ELSE LET h == Lowest(Slots \ Used)
                f1 == [free EXCEPT ![h] = Units]
                a1 == [slotAddr EXCEPT ![h] = cur[t]]
                room == {s \in Slots : f1[s] # {}}
                s == Lowest(room)
            IN \E u \in f1[s] :
               /\ slotAddr' = a1
               /\ free' = [f1 EXCEPT ![s] = @ \ {u}]
               /\ owned' = [owned EXCEPT ![t] = @ \cup {<<s, u, a1[s]>>}]
               /\ nSegs' = nSegs + 1
               /\ nFree' = nFree + Cardinality(Units) - 1
               /\ cur' = [cur EXCEPT ![t] = 0]
               /\ pc' = [pc EXCEPT ![t] = "idle"]
               /\ slotReused' = (slotReused \/ \E o \in Threads : pc[o] \in {"clear", "munmap"} /\ gs[o] = h)
               /\ UNCHANGED noSlot
  /\ UNCHANGED <<mapped, side, gs>>

(* rtmem_pool_put (), locked: the unit goes back; a segment that is empty now leaves the pool when the pool is over its
   limit. Its address is copied out before the mutex is released. *)
Put(t) ==
  /\ pc[t] = "idle"
  /\ \E r \in owned[t] :
       LET s == r[1]
           back == free[s] \cup {r[2]}
           gone == back = Units /\ nSegs > Keep
       IN /\ owned' = [owned EXCEPT ![t] = @ \ {r}]
          /\ IF gone
               THEN /\ free' = [free EXCEPT ![s] = IF Mutant = "keep_mask" THEN back ELSE {}]
                    /\ slotAddr' = [slotAddr EXCEPT ![s] = IF Mutant = "keep_mask" THEN @ ELSE 0]
                    /\ nSegs' = nSegs - 1
                    /\ nFree' = nFree + 1 - (IF Mutant = "keep_count" THEN 0 ELSE Cardinality(Units))
                    /\ cur' = [cur EXCEPT ![t] = slotAddr[s]]
                    /\ gs' = [gs EXCEPT ![t] = s]
                    /\ pc' = [pc EXCEPT ![t] = IF Mutant = "munmap_first" THEN "munmap" ELSE "clear"]
               ELSE /\ free' = [free EXCEPT ![s] = back]
                    /\ nFree' = nFree + 1
                    /\ UNCHANGED <<slotAddr, nSegs, cur, gs, pc>>
  /\ UNCHANGED <<mapped, side, slotReused, noSlot>>

(* rtmem_arena_unmap (): the side table first, then munmap *)
Clear(t) ==
  /\ pc[t] = "clear"
  /\ LET a == IF Mutant = "late_slot_read" /\ gs[t] # 0 /\ slotAddr[gs[t]] # 0 THEN slotAddr[gs[t]] ELSE cur[t]
     IN /\ side' = side \ {a}
        /\ cur' = [cur EXCEPT ![t] = IF Mutant = "munmap_first" THEN 0 ELSE a]
  /\ gs' = [gs EXCEPT ![t] = IF Mutant = "munmap_first" THEN 0 ELSE @]
  /\ pc' = [pc EXCEPT ![t] = IF Mutant = "munmap_first" THEN "idle" ELSE "munmap"]
  /\ UNCHANGED <<slotAddr, free, mapped, owned, nSegs, nFree, slotReused, noSlot>>

Munmap(t) ==
  /\ pc[t] = "munmap"
  /\ mapped' = mapped \ {cur[t]}
  /\ cur' = [cur EXCEPT ![t] = IF Mutant = "munmap_first" THEN @ ELSE 0]
  /\ gs' = [gs EXCEPT ![t] = IF Mutant = "munmap_first" THEN @ ELSE 0]
  /\ pc' = [pc EXCEPT ![t] = IF Mutant = "munmap_first" THEN "clear" ELSE "idle"]
  /\ UNCHANGED <<slotAddr, free, side, owned, nSegs, nFree, slotReused, noSlot>>

Next == \E t \in Threads : Ask(t) \/ Take(t) \/ Map(t) \/ SetSide(t) \/ Insert(t) \/ Put(t) \/ Clear(t) \/ Munmap(t)

Spec == Init /\ [][Next]_vars

TypeOK ==
  /\ slotAddr \in [Slots -> Addrs \cup {0}]
  /\ free \in [Slots -> SUBSET Units]
  /\ mapped \in SUBSET Addrs /\ side \in SUBSET Addrs
  /\ owned \in [Threads -> SUBSET (Slots \X Units \X Addrs)]
  /\ pc \in [Threads -> PCs]
  /\ cur \in [Threads -> Addrs \cup {0}]
  /\ gs \in [Threads -> Slots \cup {0}]
  /\ nSegs \in 0..Cardinality(Slots) /\ nFree \in 0..(Cardinality(Slots) * Cardinality(Units))
  /\ slotReused \in BOOLEAN /\ noSlot \in BOOLEAN

(* C18: a unit has one holder, and none while it is free *)
C18_UnitHasOneHolder ==
  /\ \A t \in Threads : \A r \in owned[t] : r[2] \notin free[r[1]]
  /\ \A t, o \in Threads : \A r \in owned[t] : \A q \in owned[o] : (r[1] = q[1] /\ r[2] = q[2]) => (t = o /\ r = q)

(* C19: memory an arena holds is mapped, belongs to the segment of its slot, and the side table knows it *)
C19_HeldMemoryIsMapped ==
  \A t \in Threads : \A r \in owned[t] : r[3] \in mapped /\ r[3] \in side /\ slotAddr[r[1]] = r[3]

(* C20: the counters rtmem_get_pool_bytes () reads are exact, so the limit of the plan cache is applied to what is held *)
C20_PoolCountersExact ==
  /\ nSegs = Cardinality(Used)
  /\ \A s \in Slots : slotAddr[s] = 0 => free[s] = {}
  /\ nFree + Cardinality(UNION {owned[t] : t \in Threads}) = Cardinality(Units) * nSegs

(* Threads between mmap and the pool, or between the pool and munmap *)
Holding(t) == pc[t] \in {"setside", "insert", "clear", "munmap"}
InFlight ==
  /\ \A t \in Threads : Holding(t) <=> cur[t] # 0
  /\ \A t \in Threads : pc[t] \notin {"clear", "munmap"} => gs[t] = 0
  /\ \A t \in Threads : cur[t] # 0 => cur[t] \in mapped /\ \A s \in Slots : slotAddr[s] # cur[t]
  /\ \A t, o \in Threads : (t # o /\ cur[t] # 0) => cur[t] # cur[o]
  /\ \A t \in Threads : pc[t] \in {"insert", "clear"} => cur[t] \in side
  /\ \A t \in Threads : pc[t] \in {"setside", "munmap"} => cur[t] \notin side
SlotsMapped ==
  /\ \A s \in Slots : slotAddr[s] # 0 => slotAddr[s] \in mapped /\ slotAddr[s] \in side
  /\ \A s, z \in Slots : (s # z /\ slotAddr[s] # 0) => slotAddr[s] # slotAddr[z]
  /\ side \subseteq mapped

IndInv == TypeOK /\ C18_UnitHasOneHolder /\ C19_HeldMemoryIsMapped /\ C20_PoolCountersExact /\ InFlight /\ SlotsMapped

NotReturned == ~(\E t \in Threads : pc[t] = "munmap")
NotSlotReused == ~slotReused
NotNoSlot == ~noSlot

CInit ==
  /\ Threads = {"t1", "t2"} /\ Slots = {1, 2} /\ Units = {1, 2} /\ Addrs = {1, 2, 3}
  /\ Keep \in 0..3 /\ MaxOwn \in 1..3 /\ Mutant = "none"
=============================================================================
