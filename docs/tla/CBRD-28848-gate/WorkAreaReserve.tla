------------------------- MODULE WorkAreaReserve -------------------------
(* The part of the runtime memory that the work areas reserve (work_memory.c of 3d9efb336a): an area reserves in steps while
   it grows, the lanes of a parallel operator share one area, and an area that will not grow again gives back what it does
   not use.

   granted is granted_bytes, reserved and grant are reserved_bytes and grant_bytes of an area. A lane reserves in the
   global counter first and moves it to the area by a compare-and-swap; the loser gives back what it took. A lane that
   finds nothing left lowers the grant to what is reserved. Each lane that has reserved looks at the grant after its own
   write and cuts the reservation to it, so that no reservation stays above the grant. The share of an operator (bound)
   goes down when others come, and runtime_memory_limit can be turned off (off) and on while an operator grows. *)
EXTENDS Integers

CONSTANTS
  \* @type: Int;
  Cap,
  \* @type: Int;
  Floor,
  \* @type: Int;
  OpMax,
  \* @type: Set(Str);
  Env,
  \* @type: Str;
  Mutant

\* Two lanes share the area "a", which is on a runtime heap; the area "b" is another operator's and is not.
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
  \* @type: Int;
  bound,
  \* @type: Bool;
  off,
  \* @type: Str -> Bool;
  cutOnce,
  \* @type: Bool;
  shortWithRoom,
  \* @type: Bool;
  shortOnce

lane == <<pc, seen, taken>>
env == <<bound, off>>
ghosts == <<cutOnce, shortWithRoom, shortOnce>>
vars == <<granted, state, grant, reserved, used, lane, env, ghosts>>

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
  /\ bound = OpMax
  /\ off = FALSE
  /\ cutOnce = [a \in Areas |-> FALSE]
  /\ shortWithRoom = FALSE
  /\ shortOnce = FALSE

\* workmem_maybe_recompute_bound; rtmem_set_limit_bytes
SetBound == /\ "bound" \in Env /\ \E b \in Floor..OpMax : b # bound /\ bound' = b
            /\ UNCHANGED <<granted, state, grant, reserved, used, lane, off, ghosts>>
\* dead-ok: reached with "off" in Env: WorkAreaReserve
Toggle == /\ "off" \in Env /\ off' = ~off /\ UNCHANGED <<granted, state, grant, reserved, used, lane, bound, ghosts>>

\* workmem_area_acquire (): the operator may have what is left, up to its share; only the floor is reserved. Without a limit
\* it gets its size, and the area is never counted.
Acquire(a) ==
  /\ state[a] = "none"
  /\ cutOnce' = [cutOnce EXCEPT ![a] = FALSE]
  /\ IF off
\* dead-ok: reached with "off" in Env: WorkAreaReserve
     THEN /\ state' = [state EXCEPT ![a] = "uncounted"] /\ grant' = [grant EXCEPT ![a] = OpMax]
\* dead-ok: reached with "off" in Env: WorkAreaReserve
          /\ UNCHANGED <<granted, reserved>>
     ELSE /\ LET first == IF Mutant = "reserve_all" THEN Min2(OpMax, Max2(Avail, Floor)) ELSE Floor
             IN /\ granted' = granted + first
                /\ reserved' = [reserved EXCEPT ![a] = first]
          /\ grant' = [grant EXCEPT ![a] = Min2(bound, Max2(Avail, Floor))]
          /\ state' = [state EXCEPT ![a] = "growing"]
  /\ UNCHANGED <<used, lane, env, shortWithRoom, shortOnce>>

\* workmem_area_check_grant (), first part: the share went down. workmem_area_lower_grant () lowers the grant, then cuts.
OverBound(l) ==
  LET a == AreaOf(l)
  IN /\ pc[l] = "run" /\ state[a] = "growing" /\ ~off /\ grant[a] > bound
     /\ seen' = [seen EXCEPT ![l] = Max2(bound, Floor)] /\ pc' = [pc EXCEPT ![l] = "lower"]
     /\ UNCHANGED <<granted, state, grant, reserved, used, taken, env, ghosts>>

\* The lane is about to hold one more: the global counter first.
Reserve(l) ==
  LET a == AreaOf(l)
      need == used[a] + 1 - reserved[a]
      goal == Min2(grant[a], used[a] + 2) - reserved[a]
      got == Min2(goal, Avail)
  IN /\ pc[l] = "run"
     /\ state[a] = "growing" /\ ~off /\ grant[a] <= bound
     /\ need > 0
     /\ reserved[a] < grant[a]
     /\ granted' = granted + got
     /\ taken' = [taken EXCEPT ![l] = got]
     /\ seen' = [seen EXCEPT ![l] = reserved[a]]
     /\ pc' = [pc EXCEPT ![l] = IF got < need /\ got < goal THEN "short" ELSE "cas"]
     /\ shortWithRoom' = (shortWithRoom \/ (got < need /\ got < goal /\ Avail >= need))
     /\ UNCHANGED <<state, grant, reserved, used, env, cutOnce, shortOnce>>

\* The compare-and-swap of the area, won or lost. The loser gives back and tries again.
Swap(l) ==
  LET a == AreaOf(l)
      won == reserved[a] = seen[l]
  IN /\ pc[l] \in {"cas", "short"}
     /\ reserved' = IF won THEN [reserved EXCEPT ![a] = reserved[a] + taken[l]] ELSE reserved
     /\ granted' = IF won \/ Mutant = "loser_keeps" THEN granted ELSE granted - taken[l]
     /\ taken' = [taken EXCEPT ![l] = 0]
     /\ pc' = [pc EXCEPT ![l] = IF ~won THEN "run" ELSE IF pc[l] = "short" THEN "left" ELSE "look"]
     /\ UNCHANGED <<state, grant, used, seen, env, ghosts>>

\* Nothing is left: the operator gets no more than what is reserved now, and spills. Read, then the swap of the grant.
Left(l) ==
  /\ pc[l] = "left" /\ pc' = [pc EXCEPT ![l] = "spill"]
  /\ seen' = [seen EXCEPT ![l] = Max2(reserved[AreaOf(l)], Floor)]
  /\ UNCHANGED <<granted, state, grant, reserved, used, taken, env, ghosts>>
Spill(l) ==
  LET a == AreaOf(l)
  IN /\ pc[l] = "spill" /\ pc' = [pc EXCEPT ![l] = "look"]
     /\ grant' = [grant EXCEPT ![a] = Min2(@, seen[l])]
     /\ cutOnce' = [cutOnce EXCEPT ![a] = @ \/ seen[l] < grant[a]]
     /\ shortOnce' = TRUE
     /\ UNCHANGED <<granted, state, reserved, used, seen, taken, env, shortWithRoom>>

\* The look at the grant after the own write, then workmem_area_lower_grant (): the grant, the reservation, the counter.
Look(l) ==
  /\ pc[l] = "look" /\ pc' = [pc EXCEPT ![l] = IF Mutant = "no_look" THEN "run" ELSE "lower"]
  /\ seen' = [seen EXCEPT ![l] = grant[AreaOf(l)]]
  /\ UNCHANGED <<granted, state, grant, reserved, used, taken, env, ghosts>>
Lower(l) ==
  LET a == AreaOf(l)
  IN /\ pc[l] = "lower" /\ pc' = [pc EXCEPT ![l] = "cut"]
     /\ grant' = [grant EXCEPT ![a] = Min2(@, seen[l])]
     /\ cutOnce' = [cutOnce EXCEPT ![a] = @ \/ seen[l] < grant[a]]
     /\ UNCHANGED <<granted, state, reserved, used, seen, taken, env, shortWithRoom, shortOnce>>
Cut(l) ==
  LET a == AreaOf(l)
      more == Max2(0, reserved[a] - seen[l])
  IN /\ pc[l] = "cut" /\ pc' = [pc EXCEPT ![l] = IF more > 0 THEN "give" ELSE "run"]
     /\ reserved' = [reserved EXCEPT ![a] = @ - more]
     /\ taken' = [taken EXCEPT ![l] = more]
     /\ UNCHANGED <<granted, state, grant, used, seen, env, ghosts>>
Give(l) ==
  /\ pc[l] = "give" /\ pc' = [pc EXCEPT ![l] = "run"]
  /\ granted' = granted - (IF Mutant = "cut_twice" THEN 2 ELSE 1) * taken[l]
  /\ taken' = [taken EXCEPT ![l] = 0]
  /\ UNCHANGED <<state, grant, reserved, used, seen, env, ghosts>>

\* An operator takes one more within what is reserved; without a limit within its grant (workmem_area_check_grant ()
\* returns the grant and reserves nothing).
Use(l) ==
  LET a == AreaOf(l)
  IN /\ pc[l] = "run"
     /\ \/ state[a] = "growing" /\ used[a] < (IF off THEN grant[a] ELSE Min2(reserved[a], grant[a]))
        \/ state[a] = "uncounted" /\ used[a] < grant[a]
     /\ used' = [used EXCEPT ![a] = used[a] + 1]
     /\ cutOnce' = [cutOnce EXCEPT ![a] = @ \/ off]
     /\ UNCHANGED <<granted, state, grant, reserved, lane, env, shortWithRoom, shortOnce>>

LanesDone(a) == \A l \in Lanes : AreaOf(l) = a => pc[l] = "run"

\* workmem_area_finish_growth (): the heap of "a" counts what it holds from now on; "b" keeps what it uses.
Finish(a) ==
  LET keep == IF Mutant = "finish_keeps" THEN reserved[a] ELSE IF a = "a" THEN 0 ELSE Min2(used[a], reserved[a])
  IN /\ state[a] = "growing"
     /\ LanesDone(a)
     /\ state' = [state EXCEPT ![a] = "finished"]
     /\ reserved' = [reserved EXCEPT ![a] = keep]
     /\ granted' = granted - (reserved[a] - keep)
     /\ UNCHANGED <<grant, used, lane, env, ghosts>>

Release(a) ==
  /\ state[a] \in {"growing", "finished", "uncounted"}
  /\ LanesDone(a)
  /\ state' = [state EXCEPT ![a] = "none"]
  /\ granted' = granted - (IF Mutant = "release_grant" THEN grant[a] ELSE reserved[a])
  /\ reserved' = [reserved EXCEPT ![a] = 0]
  /\ grant' = [grant EXCEPT ![a] = 0]
  /\ used' = [used EXCEPT ![a] = 0]
  /\ UNCHANGED <<lane, env, ghosts>>

Next ==
  \/ SetBound \/ Toggle
  \/ \E a \in Areas : Acquire(a) \/ Finish(a) \/ Release(a)
  \/ \E l \in Lanes : \/ OverBound(l) \/ Reserve(l) \/ Swap(l) \/ Left(l) \/ Spill(l) \/ Look(l) \/ Lower(l) \/ Cut(l) \/ Give(l)
                      \/ Use(l)

Spec == Init /\ [][Next]_vars

TypeOK ==
  /\ granted \in Int
  /\ state \in [Areas -> {"none", "growing", "finished", "uncounted"}]
  /\ grant \in [Areas -> 0..OpMax]
  /\ reserved \in [Areas -> 0..OpMax]
  /\ used \in [Areas -> 0..OpMax]
  /\ pc \in [Lanes -> {"run", "cas", "short", "left", "spill", "look", "lower", "cut", "give"}]
  /\ seen \in [Lanes -> 0..OpMax]
  /\ taken \in [Lanes -> 0..OpMax]
  /\ bound \in Floor..OpMax /\ off \in BOOLEAN /\ cutOnce \in [Areas -> BOOLEAN]
  /\ shortWithRoom \in BOOLEAN
  /\ shortOnce \in BOOLEAN

\* R1: the counter is what the areas and the lanes on their way hold, so it never goes below 0.
R1_CounterExact == granted = reserved["a"] + reserved["b"] + InFlight

\* R2: the areas stay within the limit; only the floors, which every operator gets, may pass it.
R2_WithinCap == granted <= Cap + 2 * Floor

\* R3: what an operator holds while it grows is reserved, unless its grant was cut below it (it spills then) or there was no limit.
R3_UsedIsReserved == \A a \in Areas : (state[a] = "growing" /\ ~cutOnce[a]) => used[a] <= reserved[a]

\* R4: an operator that will not grow again takes from the others no more than it uses.
R4_FinishedReservesNothing == /\ state["a"] /= "growing" => reserved["a"] = 0
                              /\ state["b"] /= "growing" => reserved["b"] <= used["b"]

\* R5: an operator spills only when nothing was left.
R5_SpillsOnlyWithoutRoom == ~shortWithRoom

\* R6: a reservation is at most one step ahead of what is held.
R6_OneStepAhead == \A a \in Areas : reserved[a] <= Max2(Floor, used[a] + 2)

\* R7: with no lane on its way no reservation is above the grant.
R7_WithinGrant == \A a \in Areas : (state[a] = "growing" /\ LanesDone(a)) => reserved[a] <= Max2(grant[a], Floor)

\* What the steps keep true between the properties
I1_Idle == \A a \in Areas : /\ (state[a] = "none" => (reserved[a] = 0 /\ used[a] = 0 /\ grant[a] = 0))
                           /\ (state[a] = "uncounted" => reserved[a] = 0)
                           /\ (state[a] = "growing" => (reserved[a] >= Floor /\ grant[a] >= Floor))
I2_Lanes == \A l \in Lanes : /\ (pc[l] # "run" => state[AreaOf(l)] = "growing")
                            /\ (pc[l] \in {"run", "left", "spill", "look", "lower", "cut"} => taken[l] = 0)
                            /\ (pc[l] \in {"spill", "lower", "cut"} => seen[l] >= Floor)
I3_OnTheWay == \A l \in Lanes : pc[l] \in {"cas", "short"} =>
                 /\ seen[l] + taken[l] <= OpMax
                 /\ seen[l] + taken[l] <= Max2(Floor, used[AreaOf(l)] + 2)
                 /\ (~cutOnce[AreaOf(l)] => seen[l] + taken[l] <= grant[AreaOf(l)])
\* a reservation above the grant has a lane that will cut it
I4_WillCut == \A a \in Areas : (state[a] = "growing" /\ reserved[a] > grant[a]) =>
                \E l \in Lanes : AreaOf(l) = a /\ (pc[l] \in {"left", "spill", "look"} \/ (pc[l] \in {"lower", "cut"} /\ seen[l] <= grant[a]))
I5_Uncut == \A a \in Areas : (state[a] = "growing" /\ ~cutOnce[a]) =>
              /\ reserved[a] <= grant[a]
              /\ \A l \in Lanes : (AreaOf(l) = a /\ pc[l] = "cut") => seen[l] >= grant[a]
I6_Cap == granted <= Cap + Min2(Floor, reserved["a"]) + Min2(Floor, reserved["b"])

IndInv ==
  /\ TypeOK
  /\ R1_CounterExact
  /\ R2_WithinCap
  /\ R3_UsedIsReserved
  /\ R4_FinishedReservesNothing
  /\ R5_SpillsOnlyWithoutRoom
  /\ R6_OneStepAhead
  /\ R7_WithinGrant
  /\ I1_Idle
  /\ I2_Lanes
  /\ I3_OnTheWay
  /\ I4_WillCut
  /\ I5_Uncut
  /\ I6_Cap

CInit == Cap = 5 /\ Floor = 1 /\ OpMax = 4 /\ Env = {"bound", "off"} /\ Mutant = "none"

\* Violated = an operator was told that nothing is left.
W1_NoOneShort == ~shortOnce
\* Violated = both operators hold more than their floors at once.
W2_NotBothGrown == ~(used["a"] > Floor /\ used["b"] > Floor)
=============================================================================
