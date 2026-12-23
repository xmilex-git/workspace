------------------------- MODULE WorkAreaReserve -------------------------
(* The part of the runtime memory that the work areas reserve (work_memory.c): an area reserves in steps while it grows,
   the lanes of a parallel operator share one area, and an area that will not grow again gives its reservation back.

   granted is granted_bytes, reserved and grant are reserved_bytes and grant_bytes of an area. A lane reserves in the
   global counter first and moves it to the area by a compare-and-swap; the loser gives back what it took. *)
EXTENDS Integers

CONSTANTS
  \* @type: Int;
  Cap,
  \* @type: Int;
  Floor,
  \* @type: Int;
  OpMax,
  \* @type: Str;
  Mutant

\* Two lanes share the area "a", the area "b" is another operator's.
Lanes == {"l1", "l2", "l3"}
Areas == {"a", "b"}
AreaOf(l) == IF l = "l3" THEN "b" ELSE "a"

VARIABLES
  \* @type: Int;
  granted,
  \* @type: Str -> Str;
  state,
  \* @type: Str -> Int;
  grant,
  \* @type: Str -> Int;
  reserved,
  \* @type: Str -> Int;
  used,
  \* @type: Str -> Str;
  pc,
  \* @type: Str -> Int;
  seen,
  \* @type: Str -> Int;
  taken,
  \* @type: Bool;
  shortWithRoom,
  \* @type: Bool;
  shortOnce

vars == <<granted, state, grant, reserved, used, pc, seen, taken, shortWithRoom, shortOnce>>

Min2(x, y) == IF x < y THEN x ELSE y
Max2(x, y) == IF x > y THEN x ELSE y
Avail == Max2(0, Cap - granted)
InFlight == taken["l1"] + taken["l2"] + taken["l3"]

Init ==
  /\ granted = 0
  /\ state = [a \in Areas |-> "none"]
  /\ grant = [a \in Areas |-> 0]
  /\ reserved = [a \in Areas |-> 0]
  /\ used = [a \in Areas |-> 0]
  /\ pc = [l \in Lanes |-> "run"]
  /\ seen = [l \in Lanes |-> 0]
  /\ taken = [l \in Lanes |-> 0]
  /\ shortWithRoom = FALSE
  /\ shortOnce = FALSE

\* workmem_area_acquire (): the operator may have what is left, up to its size; only the floor is reserved.
Acquire(a) ==
  /\ state[a] = "none"
  /\ LET first == IF Mutant = "reserve_all" THEN Min2(OpMax, Max2(Avail, Floor)) ELSE Floor
     IN /\ granted' = granted + first
        /\ reserved' = [reserved EXCEPT ![a] = first]
  /\ grant' = [grant EXCEPT ![a] = Min2(OpMax, Max2(Avail, Floor))]
  /\ state' = [state EXCEPT ![a] = "growing"]
  /\ UNCHANGED <<used, pc, seen, taken, shortWithRoom, shortOnce>>

\* workmem_area_check_grant () of a lane about to hold one more: the global counter first.
Reserve(l) ==
  LET a == AreaOf(l)
      need == used[a] + 1 - reserved[a]
      goal == Min2(grant[a], used[a] + 2) - reserved[a]
      got == Min2(goal, Avail)
  IN /\ pc[l] = "run"
     /\ state[a] = "growing"
     /\ need > 0
     /\ reserved[a] < grant[a]
     /\ granted' = granted + got
     /\ taken' = [taken EXCEPT ![l] = got]
     /\ seen' = [seen EXCEPT ![l] = reserved[a]]
     /\ pc' = [pc EXCEPT ![l] = IF got < need THEN "short" ELSE "cas"]
     /\ shortWithRoom' = (shortWithRoom \/ (got < need /\ Avail >= need))
     /\ UNCHANGED <<state, grant, reserved, used, shortOnce>>

\* The compare-and-swap of the area, won or lost.
Swap(l) ==
  LET a == AreaOf(l)
      won == reserved[a] = seen[l]
  IN /\ pc[l] \in {"cas", "short"}
     /\ reserved' = IF won THEN [reserved EXCEPT ![a] = reserved[a] + taken[l]] ELSE reserved
     /\ granted' = IF won \/ Mutant = "loser_keeps" THEN granted ELSE granted - taken[l]
     /\ taken' = [taken EXCEPT ![l] = 0]
     /\ pc' = [pc EXCEPT ![l] = IF won /\ pc[l] = "short" THEN "lower" ELSE "run"]
     /\ UNCHANGED <<state, grant, used, seen, shortWithRoom, shortOnce>>

\* Nothing is left: the operator gets no more than what is reserved now, and spills.
Lower(l) ==
  LET a == AreaOf(l)
      stale == Mutant = "lower_to_seen"
      left == Max2(IF stale THEN seen[l] ELSE reserved[a], Floor)
      cut == IF stale /\ reserved[a] > left THEN reserved[a] - left ELSE 0
  IN /\ pc[l] = "lower"
     /\ grant' = [grant EXCEPT ![a] = Min2(grant[a], left)]
     /\ reserved' = [reserved EXCEPT ![a] = reserved[a] - cut]
     /\ granted' = granted - cut
     /\ pc' = [pc EXCEPT ![l] = "run"]
     /\ shortOnce' = TRUE
     /\ UNCHANGED <<state, used, seen, taken, shortWithRoom>>

Use(l) ==
  LET a == AreaOf(l)
  IN /\ pc[l] = "run"
     /\ state[a] = "growing"
     /\ used[a] < reserved[a]
     /\ used' = [used EXCEPT ![a] = used[a] + 1]
     /\ UNCHANGED <<granted, state, grant, reserved, pc, seen, taken, shortWithRoom, shortOnce>>

LanesDone(a) == \A l \in Lanes : AreaOf(l) = a => pc[l] = "run"

\* workmem_area_finish_growth () of an area on a runtime heap: that heap counts what it holds.
Finish(a) ==
  /\ state[a] = "growing"
  /\ LanesDone(a)
  /\ state' = [state EXCEPT ![a] = "finished"]
  /\ reserved' = IF Mutant = "finish_keeps" THEN reserved ELSE [reserved EXCEPT ![a] = 0]
  /\ granted' = IF Mutant = "finish_keeps" THEN granted ELSE granted - reserved[a]
  /\ UNCHANGED <<grant, used, pc, seen, taken, shortWithRoom, shortOnce>>

Release(a) ==
  /\ state[a] \in {"growing", "finished"}
  /\ LanesDone(a)
  /\ state' = [state EXCEPT ![a] = "none"]
  /\ granted' = granted - (IF Mutant = "release_grant" THEN grant[a] ELSE reserved[a])
  /\ reserved' = [reserved EXCEPT ![a] = 0]
  /\ grant' = [grant EXCEPT ![a] = 0]
  /\ used' = [used EXCEPT ![a] = 0]
  /\ UNCHANGED <<pc, seen, taken, shortWithRoom, shortOnce>>

Next ==
  \/ \E a \in Areas : Acquire(a) \/ Finish(a) \/ Release(a)
  \/ \E l \in Lanes : Reserve(l) \/ Swap(l) \/ Lower(l) \/ Use(l)

Spec == Init /\ [][Next]_vars

TypeOK ==
  /\ granted \in Int
  /\ state \in [Areas -> {"none", "growing", "finished"}]
  /\ grant \in [Areas -> 0..OpMax]
  /\ reserved \in [Areas -> 0..OpMax]
  /\ used \in [Areas -> 0..OpMax]
  /\ pc \in [Lanes -> {"run", "cas", "short", "lower"}]
  /\ seen \in [Lanes -> 0..OpMax]
  /\ taken \in [Lanes -> 0..OpMax]
  /\ shortWithRoom \in BOOLEAN
  /\ shortOnce \in BOOLEAN

\* R1: the counter is what the areas and the lanes on their way hold, so it never goes below 0.
R1_CounterExact == granted = reserved["a"] + reserved["b"] + InFlight

\* R2: the areas stay within the limit; only the floors, which every operator gets, may pass it.
R2_WithinCap == granted <= Cap + 2 * Floor

\* R3: what an operator holds while it grows is reserved.
R3_UsedIsReserved == \A a \in Areas : state[a] = "growing" => used[a] <= reserved[a]

\* R4: an operator that will not grow again takes nothing from the others.
R4_FinishedReservesNothing == \A a \in Areas : state[a] /= "growing" => reserved[a] = 0

\* R5: an operator spills only when nothing was left.
R5_SpillsOnlyWithoutRoom == ~shortWithRoom

\* R6: a reservation is at most one step ahead of what is held.
R6_OneStepAhead == \A a \in Areas : reserved[a] <= Max2(Floor, used[a] + 2)

IndInv ==
  /\ TypeOK
  /\ R1_CounterExact
  /\ R2_WithinCap
  /\ R3_UsedIsReserved
  /\ R4_FinishedReservesNothing
  /\ R5_SpillsOnlyWithoutRoom
  /\ R6_OneStepAhead
  /\ \A a \in Areas : state[a] = "none" => (grant[a] = 0 /\ used[a] = 0)
  /\ \A a \in Areas : state[a] = "growing" => reserved[a] >= Floor
  /\ \A l \in Lanes : pc[l] \in {"cas", "short"} =>
       (state[AreaOf(l)] = "growing" /\ seen[l] <= reserved[AreaOf(l)] /\ seen[l] + taken[l] <= Max2(Floor, used[AreaOf(l)] + 2)
        /\ seen[l] + taken[l] <= OpMax)
  /\ \A l \in Lanes : pc[l] = "lower" => state[AreaOf(l)] = "growing"
  /\ \A l \in Lanes : pc[l] \in {"run", "lower"} => taken[l] = 0

CInit == Cap = 5 /\ Floor = 1 /\ OpMax = 4 /\ Mutant = "none"

\* Violated = an operator was told that nothing is left.
W1_NoOneShort == ~shortOnce
\* Violated = both operators hold more than their floors at once.
W2_NotBothGrown == ~(used["a"] > Floor /\ used["b"] > Floor)
=============================================================================
