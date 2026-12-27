---------------------------- MODULE SharedBound ----------------------------
EXTENDS Integers, FiniteSets

\* The bound of the work areas (global_bound in work_memory.c), which every thread that changes the areas makes anew: one step for
\* each access of a shared word.
\* - a thread changes a word first (an area comes, goes or moves to another class; memory that cannot spill grows or shrinks)
\* - then it looks at the words of the areas, one by one, and compares them with the words that the bound was made of; at the memory
\*   that cannot spill only when the areas are the same, because its sum is dear
\* - when they differ, or when somebody is making the bound (looked at before the comparison), it adds a mark. The first mark makes it the owner; with a later one it
\*   goes on at once, nobody waits
\* - the owner looks, stores, and gives the ownership back by a CAS that fails when a mark has come. Then it looks again
\* - after Limit rounds it leaves although a mark is there: it writes into the bound that it is old, then takes all marks away. The next
\*   thread that changes something, or an operator that asks and reads such a bound, makes it; the operator only when nobody is at it
\* The bound stands for the words that it is made of, so a bound of other words is seen whatever the formula is.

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
          differs,
          known,
          old,
          round,
          left

\* apalache-type: now Int -> Int
\* apalache-type: last Int -> Int
\* apalache-type: bound Int -> Int
\* apalache-type: marks Int
\* apalache-type: pc Str -> Str
\* apalache-type: seen Str -> (Int -> Int)
\* apalache-type: differs Str -> (Int -> Int)
\* apalache-type: known Str -> Int
\* apalache-type: old Bool
\* apalache-type: round Str -> Int
\* apalache-type: left Int

vars == <<now, last, bound, marks, pc, seen, differs, known, old, round, left>>

\* 1 and 2: two classes of areas; 3: the memory that cannot spill
Words == {1, 2, 3}
Zero == [w \in Words |-> 0]

\* @type: (Int) => Int;
Abs(n) == IF n < 0 THEN 0 - n ELSE n
\* @type: (Int -> Int, Int -> Int) => Bool;
Far(f, g) == Abs(f[1] - g[1]) + Abs(f[2] - g[2]) > Tol \/ Abs(f[3] - g[3]) > Tol

\* What a thread reads again before it uses it counts as one state.
View == <<now, last, bound, marks, pc, left, old,
          [t \in Threads |-> [w \in Words |-> IF pc[t] \in {"idle", "take", "enter1", "enter2", "look1", "own1"} \/ (pc[t] = "mark" /\ Mutant # "look_of_before")
                                                 \/ (pc[t] \in {"look2", "own2"} /\ w > 1) \/ (pc[t] \in {"look3", "own3", "load", "compare1", "compare2", "judge_areas"} /\ w > 2)
                                              THEN 0 ELSE seen[t][w]]],
          [t \in Threads |-> IF pc[t] \in {"compare2", "judge_areas", "look3", "compare3"} THEN [differs[t] EXCEPT ![3] = 0] ELSE IF pc[t] = "judge" THEN differs[t] ELSE Zero],
          [t \in Threads |-> IF pc[t] \in {"own1", "own2", "own3", "weigh", "store1", "store2", "store3", "store_bound", "release"} THEN known[t] ELSE 0],
          [t \in Threads |-> IF pc[t] \in {"own1", "own2", "own3", "weigh", "store1", "store2", "store3", "store_bound", "release"} THEN round[t] ELSE 0]>>

Init ==
  /\ now = Zero
  /\ last = Zero
  /\ bound = Zero
  /\ marks = 0
  /\ pc = [t \in Threads |-> "idle"]
  /\ seen = [t \in Threads |-> Zero]
  /\ differs = [t \in Threads |-> Zero]
  /\ known = [t \in Threads |-> 0]
  /\ old = FALSE
  /\ round = [t \in Threads |-> 0]
  /\ left = Changes

\* ---- the change, one atomic addition for each word
Change(t, w, by) ==
  /\ pc[t] = "idle"
  /\ left > 0
  /\ now[w] + by >= 0 /\ now[w] + by <= MaxAreas
  /\ now' = [now EXCEPT ![w] = now[w] + by]
  /\ left' = left - 1
  /\ pc' = [pc EXCEPT ![t] = "look1"]
  /\ UNCHANGED <<last, bound, marks, seen, differs, known, old, round>>

\* workmem_area_move_class (): out of one class, then into the other
MoveLeave(t, w) ==
  /\ pc[t] = "idle"
  /\ left > 0
  /\ w \in {1, 2} /\ now[w] > 0
  /\ now' = [now EXCEPT ![w] = now[w] - 1]
  /\ left' = left - 1
  /\ pc' = [pc EXCEPT ![t] = IF w = 1 THEN "enter2" ELSE "enter1"]
  /\ UNCHANGED <<last, bound, marks, seen, differs, known, old, round>>

MoveEnter(t) ==
  /\ pc[t] \in {"enter1", "enter2"}
  /\ LET w == IF pc[t] = "enter1" THEN 1 ELSE 2
     IN now' = [now EXCEPT ![w] = now[w] + 1]
  /\ pc' = [pc EXCEPT ![t] = "look1"]
  /\ UNCHANGED <<last, bound, marks, seen, differs, known, old, round, left>>

\* workmem_area_check_grant (): an operator asks. It reads the bound only; when that says that it is old, it takes the ownership if
\* nobody has it. It leaves no mark, as it has changed nothing
Ask(t) ==
  /\ pc[t] = "idle"
  /\ old /\ Mutant # "ask_only_reads"
  /\ pc' = [pc EXCEPT ![t] = "take"]
  /\ UNCHANGED <<now, last, bound, marks, seen, differs, known, old, round, left>>

Take(t) ==
  /\ pc[t] = "take"
  /\ IF marks = 0
     THEN /\ marks' = 1
          /\ known' = [known EXCEPT ![t] = 1]
          /\ round' = [round EXCEPT ![t] = 1]
          /\ pc' = [pc EXCEPT ![t] = "own1"]
     ELSE /\ pc' = [pc EXCEPT ![t] = "idle"]
          /\ UNCHANGED <<marks, known, round>>
  /\ UNCHANGED <<now, last, bound, seen, differs, old, left>>

\* ---- workmem_look_at_areas (): by a thread that has changed something, and by the owner
\* @type: (Str, Int, Str, Str) => Bool;
LookAt(t, w, at, next) ==
  /\ pc[t] = at
  /\ seen' = [seen EXCEPT ![t] = [seen[t] EXCEPT ![w] = now[w]]]
  /\ pc' = [pc EXCEPT ![t] = next]
  /\ UNCHANGED <<now, last, bound, marks, differs, known, old, round, left>>

Look(t) ==
  \/ LookAt(t, 1, "look1", "look2")
  \/ LookAt(t, 2, "look2", IF Mutant = "always_stores" THEN "look3" ELSE IF Mutant = "compares_first" THEN "compare1" ELSE "load")
  \/ LookAt(t, 3, "look3", IF Mutant = "always_stores" THEN "store1" ELSE "compare3")
  \/ LookAt(t, 1, "own1", "own2")
  \/ LookAt(t, 2, "own2", "own3")
  \/ LookAt(t, 3, "own3", "weigh")

\* ---- workmem_maybe_recompute_bound (): the marks, then the words of the last bound. A bound that is made after the load is
\* of a look that sees the change of this thread, so a comparison with half of its words does no harm
Load(t) ==
  /\ pc[t] = "load"
  /\ pc' = [pc EXCEPT ![t] = IF marks = 0 THEN "compare1" ELSE "mark"]
  /\ UNCHANGED <<now, last, bound, marks, seen, differs, known, old, round, left>>

\* @type: (Str, Int, Str, Str) => Bool;
CompareWith(t, w, at, next) ==
  /\ pc[t] = at
  /\ differs' = [differs EXCEPT ![t] = [differs[t] EXCEPT ![w] = Abs(seen[t][w] - last[w])]]
  /\ pc' = [pc EXCEPT ![t] = next]
  /\ UNCHANGED <<now, last, bound, marks, seen, known, old, round, left>>

Compare(t) ==
  \/ CompareWith(t, 1, "compare1", "compare2")
  \/ CompareWith(t, 2, "compare2", "judge_areas")
  \/ CompareWith(t, 3, "compare3", "judge")

\* number_only: one number for all areas, not one for each class
\* @type: (Str) => Bool;
AreasDiffer(t) == (IF Mutant = "number_only" THEN Abs(seen[t][1] + seen[t][2] - last[1] - last[2]) ELSE differs[t][1] + differs[t][2]) > Tol

JudgeAreas(t) ==
  /\ pc[t] = "judge_areas"
  /\ pc' = [pc EXCEPT ![t] = IF AreasDiffer(t) \/ old THEN "mark" ELSE "look3"]
  /\ UNCHANGED <<now, last, bound, marks, seen, differs, known, old, round, left>>

Judge(t) ==
  /\ pc[t] = "judge"
  /\ pc' = [pc EXCEPT ![t] = IF (differs[t][3] <= Tol /\ (marks = 0 \/ Mutant # "compares_first")) THEN "idle" ELSE "mark"]
  /\ UNCHANGED <<now, last, bound, marks, seen, differs, known, old, round, left>>

\* one fetch-and-add: the first mark is the ownership
Mark(t) ==
  /\ pc[t] = "mark"
  /\ marks' = IF marks > 0 /\ Mutant = "no_mark" THEN marks ELSE marks + 1
  /\ known' = [known EXCEPT ![t] = 1]
  /\ round' = [round EXCEPT ![t] = 1]
  /\ pc' = [pc EXCEPT ![t] = IF marks > 0 /\ Mutant # "no_owner" THEN "idle" ELSE IF Mutant = "look_of_before" THEN "weigh" ELSE "own1"]
  /\ UNCHANGED <<now, last, bound, seen, differs, old, left>>

\* the owner alone writes the words of the last bound, so it compares in one step. The first time it stores: it came for a reason
Weigh(t) ==
  /\ pc[t] = "weigh"
  /\ pc' = [pc EXCEPT ![t] = IF known[t] > 1 /\ ~Far(seen[t], last) THEN "release" ELSE "store1"]
  /\ UNCHANGED <<now, last, bound, marks, seen, differs, known, old, round, left>>

\* @type: (Str, Int, Str, Str) => Bool;
StoreLast(t, w, at, next) ==
  /\ pc[t] = at
  /\ last' = [last EXCEPT ![w] = seen[t][w]]
  /\ pc' = [pc EXCEPT ![t] = next]
  /\ UNCHANGED <<now, bound, marks, seen, differs, known, old, round, left>>

Store(t) ==
  \/ StoreLast(t, 1, "store1", "store2")
  \/ StoreLast(t, 2, "store2", "store3")
  \/ StoreLast(t, 3, "store3", "store_bound")

StoreBound(t) ==
  /\ pc[t] = "store_bound"
  /\ bound' = seen[t]
  /\ old' = FALSE
  /\ pc' = [pc EXCEPT ![t] = IF Mutant = "always_stores" THEN "idle" ELSE "release"]
  /\ UNCHANGED <<now, last, marks, seen, differs, known, round, left>>

\* the CAS from the marks that the owner knows of to none; it fails when a mark has come
Release(t) ==
  /\ pc[t] = "release"
  /\ IF marks = known[t] \/ Mutant = "mark_lost"
     THEN /\ marks' = 0
          /\ pc' = [pc EXCEPT ![t] = "idle"]
          /\ UNCHANGED <<known, round>>
     ELSE /\ known' = [known EXCEPT ![t] = marks]
          /\ round' = [round EXCEPT ![t] = round[t] + 1]
          /\ pc' = [pc EXCEPT ![t] = IF round[t] < Limit \/ Mutant = "no_limit" THEN "own1" ELSE IF Mutant = "leaves_silently" THEN "leave" ELSE "give_up"]
          /\ UNCHANGED marks
  /\ UNCHANGED <<now, last, bound, seen, differs, old, left>>

\* the owner leaves after its last round: first the bound says that it is old, then the marks go
GiveUp(t) ==
  /\ pc[t] = "give_up"
  /\ old' = TRUE
  /\ pc' = [pc EXCEPT ![t] = "leave"]
  /\ UNCHANGED <<now, last, bound, marks, seen, differs, known, round, left>>

Leave(t) ==
  /\ pc[t] = "leave"
  /\ marks' = 0
  /\ pc' = [pc EXCEPT ![t] = "idle"]
  /\ UNCHANGED <<now, last, bound, seen, differs, known, old, round, left>>

Work(t) == Take(t) \/ MoveEnter(t) \/ Look(t) \/ Load(t) \/ Compare(t) \/ JudgeAreas(t) \/ Judge(t) \/ Mark(t) \/ Weigh(t) \/ Store(t) \/ StoreBound(t) \/ Release(t) \/ GiveUp(t) \/ Leave(t)

Next ==
  \E t \in Threads :
    \/ \E w \in Words : Change(t, w, 1) \/ Change(t, w, -1) \/ MoveLeave(t, w)
    \/ Ask(t)
    \/ Work(t)

Spec == Init /\ [][Next]_vars /\ \A t \in Threads : WF_vars(Work(t)) /\ WF_vars(Ask(t))

PCs == {"idle", "take", "enter1", "enter2", "look1", "look2", "look3", "load", "compare1", "compare2", "judge_areas", "compare3", "judge", "mark",
        "own1", "own2", "own3", "weigh", "store1", "store2", "store3", "store_bound", "release", "give_up", "leave"}
Owns(t) == pc[t] \in {"own1", "own2", "own3", "weigh", "store1", "store2", "store3", "store_bound", "release", "give_up", "leave"}
Idle == \A t \in Threads : pc[t] = "idle"

TypeOK ==
  /\ pc \in [Threads -> PCs]
  /\ marks >= 0 /\ old \in BOOLEAN
  /\ left >= 0 /\ left <= Changes
  /\ \A w \in Words : now[w] >= 0 /\ now[w] <= MaxAreas + 2 /\ last[w] >= 0 /\ last[w] <= MaxAreas + 2 /\ bound[w] >= 0 /\ bound[w] <= MaxAreas + 2

\* C35: once no thread is at work, the bound is of the areas and the memory of now, up to the difference that is let pass; or it says that
\* it is old
C35_BoundIsOfNow == Idle => old \/ ~Far(now, bound)

\* C36: what the bound was made of is what the next thread compares with: one thread at a time stores both
C36_OneStores == Cardinality({t \in Threads : Owns(t)}) <= 1 /\ ((\A t \in Threads : ~Owns(t)) => last = bound)

\* C37: when no more changes come and operators ask, all threads come to an end, and the bound is of now: an old one does not stay
C37_ComesToAnEnd == <>[](Idle /\ ~old /\ ~Far(now, bound))

\* C38: one ownership has Limit rounds at most
C38_RoundsAreLimited == \A t \in Threads : pc[t] \in {"own1", "own2", "own3", "weigh", "store1", "store2", "store3", "store_bound", "release"} => round[t] <= Limit

\* ---- inductive, for Tol = 0
\* Thread t, which owns nothing, will leave a mark or find that word w differs from the last bound.
\* @type: (Str, Int) => Bool;
WillFind(t, w) ==
  \/ pc[t] \in {"enter1", "enter2", "look1", "mark"} \/ (pc[t] = "look2" /\ w >= 2)
  \/ seen[t][w] = now[w] /\ w = 1 /\ (pc[t] \in {"look2", "load"} \/ (marks = 0 /\ pc[t] = "compare1"))
  \/ seen[t][w] = now[w] /\ w = 2 /\ (pc[t] = "load" \/ (marks = 0 /\ pc[t] \in {"compare1", "compare2"}))
  \/ w = 3 /\ (pc[t] = "load" \/ (marks = 0 /\ pc[t] \in {"compare1", "compare2", "judge_areas", "look3"}))
  \/ w = 3 /\ marks = 0 /\ pc[t] = "compare3" /\ seen[t][w] = now[w]
  \/ differs[t][w] > 0 /\ ((pc[t] = "compare2" /\ w = 1) \/ (pc[t] = "judge_areas" /\ w <= 2) \/ (pc[t] = "judge" /\ w = 3))

\* the owner has looked at word w and will not do so again unless a mark comes
\* @type: (Str, Int) => Bool;
HasLooked(t, w) == pc[t] \in {"weigh", "store1", "store2", "store3", "store_bound", "release"} \/ (pc[t] = "own2" /\ w = 1) \/ (pc[t] = "own3" /\ w <= 2)

StaleIsFound == Tol = 0 /\ marks = 0 /\ ~old => \A w \in Words : now[w] # last[w] => \E t \in Threads : WillFind(t, w)
MissedIsMarked ==
  \A o \in Threads : \A w \in Words :
    Owns(o) /\ HasLooked(o, w) /\ seen[o][w] # now[w] => marks > known[o] \/ \E t \in Threads : WillFind(t, w)
MarksAreOwned == (marks > 0) = (\E t \in Threads : Owns(t))
OneOwner == \A t, s \in Threads : Owns(t) /\ Owns(s) => t = s
KnownMarks == \A t \in Threads : Owns(t) => known[t] >= 1 /\ known[t] <= marks
LeavesAnOldBound == \A t \in Threads : pc[t] = "leave" => old
StoredSoFar ==
  \A t \in Threads :
    /\ pc[t] \in {"store2", "store3", "store_bound", "release", "give_up", "leave"} => last[1] = seen[t][1]
    /\ pc[t] \in {"store3", "store_bound", "release", "give_up", "leave"} => last[2] = seen[t][2]
    /\ pc[t] \in {"store_bound", "release", "give_up", "leave"} => last[3] = seen[t][3]
BoundIsLast == (\A t \in Threads : pc[t] \notin {"store1", "store2", "store3", "store_bound"}) => bound = last
DiffersInRange == \A t \in Threads : \A w \in Words : differs[t][w] >= 0
Typed ==
  /\ DOMAIN now = Words /\ DOMAIN last = Words /\ DOMAIN bound = Words
  /\ DOMAIN seen = Threads /\ DOMAIN differs = Threads /\ DOMAIN known = Threads /\ DOMAIN round = Threads /\ old \in BOOLEAN
  /\ \A t \in Threads : DOMAIN seen[t] = Words /\ DOMAIN differs[t] = Words
  /\ pc \in [Threads -> PCs] /\ marks >= 0 /\ left >= 0

C35_IfExact == Tol = 0 => C35_BoundIsOfNow

IndInv ==
  /\ Typed
  /\ StaleIsFound
  /\ MissedIsMarked
  /\ MarksAreOwned
  /\ OneOwner
  /\ KnownMarks
  /\ LeavesAnOldBound
  /\ C38_RoundsAreLimited
  /\ StoredSoFar
  /\ BoundIsLast
  /\ DiffersInRange
  /\ C36_OneStores
  /\ C35_IfExact

\* Violated = a mark comes when the owner has looked and stored, and has not given the ownership back
NotMarkedAtTheEnd == ~(\E t \in Threads : pc[t] = "release" /\ marks > known[t] /\ now # last)
\* Violated = an owner leaves with a mark, and an operator that only asks makes the bound
NotMadeByAnAsk == ~(\E t \in Threads : pc[t] = "store1" /\ old /\ left = 0 /\ \A o \in Threads \ {t} : pc[o] = "idle")
\* Violated = a thread compares with words of two bounds, finds no difference, and leaves
NotHalfOfABound == ~(\E t, o \in Threads : pc[t] = "judge" /\ t # o /\ differs[t][3] = 0 /\ pc[o] \in {"store2", "store3"} /\ now # last)

CInit ==
  /\ Threads = {"t1", "t2", "t3"}
  /\ Mutant = "none"
  /\ Limit \in 1..100
  /\ MaxAreas \in 1..100
  /\ Changes \in 0..100
  /\ Tol = 0
=============================================================================
