----------------------------- MODULE WorkBound -----------------------------
EXTENDS Integers, FiniteSets

\* The bound of the work areas in work_memory.c of PR 9330: the smaller form of docs/tla/CBRD-28932/SharedBound. One step for each access
\* of a shared word. What is different from SharedBound:
\* - a thread that starts or ends an area knows the number from its own atomic addition; it does not read it again
\* - a thread whose untunable memory drifts looks at the number of areas first, and leaves when there is none
\* - a change of the target, and pressure, make the bound without a comparison
\* - "old" is last_active = 0: a comparison with 0 always makes the bound. An operator that only asks does not look at it
\* - the owner stores in each round

CONSTANTS Threads,
          MaxAreas,
          Changes,
          Tol,
          Limit,
          Mutant

\* apalache-type: Threads Set(Str)
\* apalache-type: MaxAreas Int
\* apalache-type: Changes Int
\* apalache-type: Tol Int
\* apalache-type: Limit Int
\* apalache-type: Mutant Str

VARIABLES now,
          last,
          bound,
          marks,
          pc,
          seen,
          known,
          round,
          left

\* apalache-type: now Int -> Int
\* apalache-type: last Int -> Int
\* apalache-type: bound Int -> Int
\* apalache-type: marks Int
\* apalache-type: pc Str -> Str
\* apalache-type: seen Str -> (Int -> Int)
\* apalache-type: known Str -> Int
\* apalache-type: round Str -> Int
\* apalache-type: left Int

vars == <<now, last, bound, marks, pc, seen, known, round, left>>

\* 1: active_workareas; 2: the memory that cannot spill; 3: target_bytes
Words == {1, 2, 3}
Zero == [w \in Words |-> 0]

\* @type: (Int) => Int;
Abs(n) == IF n < 0 THEN 0 - n ELSE n
\* @type: (Int -> Int, Int -> Int) => Bool;
Far(f, g) == Abs(f[1] - g[1]) > Tol \/ Abs(f[2] - g[2]) > Tol \/ f[3] # g[3]

Init ==
  /\ now = Zero
  /\ last = Zero
  /\ bound = Zero
  /\ marks = 0
  /\ pc = [t \in Threads |-> "idle"]
  /\ seen = [t \in Threads |-> Zero]
  /\ known = [t \in Threads |-> 0]
  /\ round = [t \in Threads |-> 0]
  /\ left = Changes

\* a thread that has ended the call keeps nothing
GoIdle(t) ==
  \* dead-ok: the uses in Load and in Mark's mutants are counted apart; Load ends the call only in the mutant compares_first
  /\ pc' = [pc EXCEPT ![t] = "idle"]
  /\ seen' = [seen EXCEPT ![t] = Zero]
  /\ known' = [known EXCEPT ![t] = 0]
  /\ round' = [round EXCEPT ![t] = 0]

\* workmem_area_acquire (), workmem_area_finish_growth (), workmem_area_release (): one fetch-and-add, whose result is what it has seen
StartOrEnd(t, by) ==
  /\ pc[t] = "idle"
  /\ left > 0
  /\ now[1] + by >= 0 /\ now[1] + by <= MaxAreas
  /\ now' = [now EXCEPT ![1] = now[1] + by]
  /\ seen' = [seen EXCEPT ![t] = [seen[t] EXCEPT ![1] = now[1] + by]]
  /\ left' = left - 1
  /\ pc' = [pc EXCEPT ![t] = "look_untunable"]
  /\ UNCHANGED <<last, bound, marks, known, round>>

\* the memory that cannot spill grows or shrinks, then workmem_on_untunable_drift ()
Drift(t, by) ==
  /\ pc[t] = "idle"
  /\ left > 0
  /\ now[2] + by >= 0 /\ now[2] + by <= MaxAreas
  /\ now' = [now EXCEPT ![2] = now[2] + by]
  /\ left' = left - 1
  /\ pc' = [pc EXCEPT ![t] = "look_areas"]
  /\ UNCHANGED <<last, bound, marks, seen, known, round>>

\* workmem_apply_config (): the target, then workmem_on_pressure (), which forces
SetTarget(t, by) ==
  /\ pc[t] = "idle"
  /\ left > 0
  /\ now[3] + by >= 0 /\ now[3] + by <= MaxAreas
  /\ now' = [now EXCEPT ![3] = now[3] + by]
  /\ left' = left - 1
  /\ pc' = [pc EXCEPT ![t] = IF Mutant = "force_compares" THEN "look_areas" ELSE "mark"]
  /\ UNCHANGED <<last, bound, marks, seen, known, round>>

LookAreas(t) ==
  /\ pc[t] = "look_areas"
  /\ IF now[1] = 0
     THEN GoIdle(t)
     ELSE /\ seen' = [seen EXCEPT ![t] = [seen[t] EXCEPT ![1] = now[1]]]
          /\ pc' = [pc EXCEPT ![t] = "look_untunable"]
          /\ UNCHANGED <<known, round>>
  /\ UNCHANGED <<now, last, bound, marks, left>>

LookUntunable(t) ==
  /\ pc[t] = "look_untunable"
  /\ seen' = [seen EXCEPT ![t] = [seen[t] EXCEPT ![2] = now[2]]]
  /\ pc' = [pc EXCEPT ![t] = IF Mutant \in {"compares_first", "always_stores"} THEN "compare1" ELSE "load"]
  /\ UNCHANGED <<now, last, bound, marks, known, round, left>>

\* ---- workmem_maybe_recompute_bound (): the marks, then the words of the last bound
Load(t) ==
  /\ pc[t] = "load"
  /\ IF marks # 0
     THEN pc' = [pc EXCEPT ![t] = "mark"] /\ UNCHANGED <<seen, known, round>>
     ELSE IF Mutant = "compares_first" THEN GoIdle(t) ELSE pc' = [pc EXCEPT ![t] = "compare1"] /\ UNCHANGED <<seen, known, round>>
  /\ UNCHANGED <<now, last, bound, marks, left>>

Compare1(t) ==
  /\ pc[t] = "compare1"
  \* a step from or to one area or none is never let pass
  /\ pc' = [pc EXCEPT ![t] = IF last[1] = 0 \/ Abs(seen[t][1] - last[1]) > Tol \/ (seen[t][1] # last[1] /\ (seen[t][1] <= 1 \/ last[1] <= 1)) THEN "mark" ELSE "compare2"]
  /\ UNCHANGED <<now, last, bound, marks, seen, known, round, left>>

Compare2(t) ==
  /\ pc[t] = "compare2"
  /\ IF Abs(seen[t][2] - last[2]) > Tol
     THEN pc' = [pc EXCEPT ![t] = "mark"] /\ UNCHANGED <<seen, known, round>>
     \* dead-ok: only the mutant compares_first looks at the marks after the comparison
     ELSE IF Mutant = "compares_first" THEN pc' = [pc EXCEPT ![t] = "load"] /\ UNCHANGED <<seen, known, round>> ELSE GoIdle(t)
  /\ UNCHANGED <<now, last, bound, marks, left>>

\* one add-and-fetch: the first mark is the ownership
Mark(t) ==
  /\ pc[t] = "mark"
  /\ marks' = IF Mutant = "always_stores" \/ (marks > 0 /\ Mutant = "no_mark") THEN marks ELSE marks + 1
  /\ IF marks > 0 /\ Mutant \notin {"no_owner", "always_stores"}
     THEN GoIdle(t)
     ELSE /\ known' = [known EXCEPT ![t] = 1]
          /\ round' = [round EXCEPT ![t] = 1]
          /\ pc' = [pc EXCEPT ![t] = IF Mutant \in {"look_of_before", "always_stores"} THEN "store1" ELSE "own1"]
          /\ seen' = IF Mutant \in {"look_of_before", "always_stores"} THEN [seen EXCEPT ![t] = [seen[t] EXCEPT ![3] = now[3]]] ELSE seen
  /\ UNCHANGED <<now, last, bound, left>>

\* @type: (Str, Int, Str, Str) => Bool;
OwnerLooks(t, w, at, next) ==
  /\ pc[t] = at
  /\ seen' = [seen EXCEPT ![t] = [seen[t] EXCEPT ![w] = now[w]]]
  /\ pc' = [pc EXCEPT ![t] = next]
  /\ UNCHANGED <<now, last, bound, marks, known, round, left>>

\* @type: (Str, Int, Str, Str) => Bool;
StoreLast(t, w, at, next) ==
  /\ pc[t] = at
  /\ last' = [last EXCEPT ![w] = seen[t][w]]
  /\ pc' = [pc EXCEPT ![t] = next]
  /\ UNCHANGED <<now, bound, marks, seen, known, round, left>>

StoreBound(t) ==
  /\ pc[t] = "store_bound"
  /\ bound' = seen[t]
  /\ IF Mutant = "always_stores" THEN GoIdle(t) ELSE pc' = [pc EXCEPT ![t] = "release"] /\ UNCHANGED <<seen, known, round>>
  /\ UNCHANGED <<now, last, marks, left>>

\* the CAS from the marks that the owner knows of to none
Release(t) ==
  /\ pc[t] = "release"
  /\ IF marks = known[t] \/ Mutant = "mark_lost"
     THEN marks' = 0 /\ GoIdle(t)
     ELSE /\ known' = [known EXCEPT ![t] = marks]
          /\ round' = [round EXCEPT ![t] = round[t] + 1]
          /\ pc' = [pc EXCEPT ![t] = IF round[t] < Limit \/ Mutant = "no_limit" THEN "own1" ELSE IF Mutant = "leaves_silently" THEN "leave" ELSE "give_up"]
          /\ UNCHANGED <<marks, seen>>
  /\ UNCHANGED <<now, last, bound, left>>

\* after the last round: last_active = 0, then marks = 0
GiveUp(t) ==
  /\ pc[t] = "give_up"
  /\ last' = [last EXCEPT ![1] = 0]
  /\ pc' = [pc EXCEPT ![t] = "leave"]
  /\ UNCHANGED <<now, bound, marks, seen, known, round, left>>

Leave(t) ==
  /\ pc[t] = "leave"
  /\ marks' = 0
  /\ GoIdle(t)
  /\ UNCHANGED <<now, last, bound, left>>

Work(t) ==
  \/ LookAreas(t) \/ LookUntunable(t) \/ Load(t) \/ Compare1(t) \/ Compare2(t) \/ Mark(t)
  \/ OwnerLooks(t, 3, "own1", "own2") \/ OwnerLooks(t, 1, "own2", "own3") \/ OwnerLooks(t, 2, "own3", "store1")
  \/ StoreLast(t, 1, "store1", "store2") \/ StoreLast(t, 2, "store2", "store_bound") \/ StoreBound(t)
  \/ Release(t) \/ GiveUp(t) \/ Leave(t)

Next ==
  \E t \in Threads :
    \/ \E by \in {-1, 1} : StartOrEnd(t, by) \/ Drift(t, by) \/ SetTarget(t, by)
    \/ Work(t)

Spec == Init /\ [][Next]_vars /\ \A t \in Threads : WF_vars(Work(t))

PCs == {"idle", "look_areas", "look_untunable", "load", "compare1", "compare2", "mark",
        "own1", "own2", "own3", "store1", "store2", "store_bound", "release", "give_up", "leave"}
Owns(t) == pc[t] \in {"own1", "own2", "own3", "store1", "store2", "store_bound", "release", "give_up", "leave"}
Idle == \A t \in Threads : pc[t] = "idle"
IsOld == last[1] = 0

TypeOK ==
  /\ pc \in [Threads -> PCs]
  /\ marks >= 0 /\ left >= 0 /\ left <= Changes
  /\ \A w \in Words : now[w] >= 0 /\ now[w] <= MaxAreas /\ last[w] >= 0 /\ last[w] <= MaxAreas /\ bound[w] >= 0 /\ bound[w] <= MaxAreas

\* C1: once no thread is at work on it, the bound is of the areas, the memory and the target of now, up to the difference that is let
\* pass; or last_active is 0, so that the next start or end of an area, or the next drift, makes it
C1_BoundIsOfNow == Idle => IsOld \/ ~Far(now, bound)

\* C2: one thread at a time stores the bound and the words that it is compared by
C2_OneStores ==
  /\ Cardinality({t \in Threads : Owns(t)}) <= 1
  /\ (\A t \in Threads : ~Owns(t)) => (IsOld \/ last[1] = bound[1]) /\ last[2] = bound[2]

\* C3: one ownership has Limit rounds at most
C3_RoundsAreLimited == \A t \in Threads : round[t] <= Limit + 1 /\ (pc[t] \in {"own1", "own2", "own3", "store1", "store2", "store_bound", "release"} => round[t] <= Limit)

\* C4: nobody waits: when no more changes come, all threads end the call
C4_ComesToAnEnd == <>[]Idle

\* ---- inductive, for Tol = 0
\* Thread t, which owns nothing, will leave a mark for a change of word w.
\* @type: (Str, Int) => Bool;
WillFind(t, w) ==
  \/ pc[t] = "mark"
  \/ w = 1 /\ seen[t][1] = now[1] /\ (pc[t] \in {"look_untunable", "load"} \/ (pc[t] = "compare1" /\ marks = 0))
  \/ w = 2 /\ pc[t] \in {"look_areas", "look_untunable"}
  \/ w = 2 /\ seen[t][2] = now[2] /\ (pc[t] = "load" \/ (pc[t] \in {"compare1", "compare2"} /\ marks = 0))

\* A drift without an area is not looked at: the next start is.
\* @type: (Int) => Bool;
Counts(w) == w # 2 \/ now[1] > 0

\* @type: (Str, Int) => Bool;
HasLooked(t, w) ==
  \/ pc[t] \in {"store1", "store2", "store_bound", "release"}
  \/ (pc[t] = "own2" /\ w = 3)
  \/ (pc[t] = "own3" /\ w \in {1, 3})

StaleIsFound ==
  Tol = 0 /\ marks = 0 /\ ~IsOld =>
    /\ \A w \in {1, 2} : now[w] # last[w] /\ Counts(w) => \E t \in Threads : WillFind(t, w)
    /\ now[3] # bound[3] => \E t \in Threads : pc[t] = "mark"
MissedIsMarked ==
  \A o \in Threads : \A w \in Words :
    Owns(o) /\ HasLooked(o, w) /\ seen[o][w] # now[w] /\ Counts(w) => marks > known[o] \/ \E t \in Threads : WillFind(t, w)
MarksAreOwned == (marks > 0) = (\E t \in Threads : Owns(t))
OneOwner == \A t, s \in Threads : Owns(t) /\ Owns(s) => t = s
KnownMarks == \A t \in Threads : Owns(t) => known[t] >= 1 /\ known[t] <= marks
LeavesAnOldBound == \A t \in Threads : pc[t] = "leave" => IsOld
StoredSoFar ==
  \A t \in Threads :
    /\ pc[t] \in {"store2", "store_bound", "release", "give_up"} => last[1] = seen[t][1]
    /\ pc[t] \in {"store_bound", "release", "give_up", "leave"} => last[2] = seen[t][2]
    /\ pc[t] \in {"release", "give_up", "leave"} => bound = seen[t]
BoundIsLast == (\A t \in Threads : pc[t] \notin {"store1", "store2", "store_bound"}) => (IsOld \/ bound[1] = last[1]) /\ bound[2] = last[2]
Typed ==
  /\ DOMAIN now = Words /\ DOMAIN last = Words /\ DOMAIN bound = Words
  /\ DOMAIN seen = Threads /\ DOMAIN known = Threads /\ DOMAIN round = Threads
  /\ \A t \in Threads : DOMAIN seen[t] = Words
  /\ pc \in [Threads -> PCs] /\ marks >= 0 /\ left >= 0
  /\ \A w \in Words : now[w] >= 0 /\ last[w] >= 0 /\ bound[w] >= 0
  /\ \A t \in Threads : \A w \in Words : seen[t][w] >= 0

C1_IfExact == Tol = 0 => C1_BoundIsOfNow

IndInv ==
  /\ Typed
  /\ StaleIsFound
  /\ MissedIsMarked
  /\ MarksAreOwned
  /\ OneOwner
  /\ KnownMarks
  /\ LeavesAnOldBound
  /\ C3_RoundsAreLimited
  /\ StoredSoFar
  /\ BoundIsLast
  /\ C2_OneStores
  /\ C1_IfExact

\* Violated = a mark comes when the owner has looked and stored, and has not given the ownership back
NotMarkedAtTheEnd == ~(\E t \in Threads : pc[t] = "release" /\ marks > known[t] /\ now # bound)
\* Violated = the known limit: the owner has left after its last round, nobody is at work, and areas stand beside a bound that is not of them
NotLeftOld == ~(Idle /\ IsOld /\ now[1] > 0 /\ Far(now, bound))
\* Violated = the target changes while another thread makes the bound, and the owner stores the new one
NotTargetByTheOwner == ~(\E t \in Threads : pc[t] = "release" /\ round[t] > 1 /\ marks = known[t] /\ bound[3] > 0 /\ now = bound)

CInit ==
  /\ Threads = {"t1", "t2", "t3"}
  /\ Mutant = "none"
  /\ Limit \in 1..100
  /\ MaxAreas \in 1..100
  /\ Changes \in 0..100
  /\ Tol = 0
=============================================================================
