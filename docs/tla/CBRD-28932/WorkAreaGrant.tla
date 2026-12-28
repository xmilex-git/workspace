--------------------------- MODULE WorkAreaGrant ---------------------------
EXTENDS Integers, FiniteSets

\* One work area that lanes share (workmem_area_check_grant () in work_memory.c), one step for each access of a shared word.
\* The rest of the server is the environment: other areas reserve and give back, the bound moves to any value.
\* - a grant goes down with the bound, or to what is reserved when nothing more can be; it goes up again to
\*   max (floor, min (op_max, bound)) when a lane wants more than it and there is room for a step at least. Without the
\*   room the ask writes no shared word. With the manual policy an area gets its maximum at the start and reserves nothing,
\*   and an ask only reads its grant
\* - the area of a worker has at most its part, which every ask makes from the number of workers now
\* - the area stands in the class of its maximum, which the bound is shared out by; it moves when its class changes
\* - reserved_bytes is the area's part of granted_bytes, at most its grant once every lane is out of the call

CONSTANTS Lanes,
          Target,
          Floor,
          OpMax,
          Step,
          MaxWorkers,
          Mutant

\* apalache-type: Lanes Set(Str)
\* apalache-type: Target Int
\* apalache-type: Floor Int
\* apalache-type: OpMax Int
\* apalache-type: Step Int
\* apalache-type: MaxWorkers Int
\* apalache-type: Mutant Str

VARIABLES state,
          grant,
          reserved,
          granted,
          other,
          bound,
          pc,
          want,
          cur,
          lim,
          res,
          taken,
          goal,
          calm,
          room,
          keptAtFinish,
          policy,
          grant0,
          res0,
          wrote,
          workers,
          stands,
          members,
          mx,
          old

\* apalache-type: state Str
\* apalache-type: grant Int
\* apalache-type: reserved Int
\* apalache-type: granted Int
\* apalache-type: other Int
\* apalache-type: bound Int
\* apalache-type: pc Str -> Str
\* apalache-type: want Str -> Int
\* apalache-type: cur Str -> Int
\* apalache-type: lim Str -> Int
\* apalache-type: res Str -> Int
\* apalache-type: taken Str -> Int
\* apalache-type: goal Str -> Int
\* apalache-type: calm Str -> Bool
\* apalache-type: room Str -> Int
\* apalache-type: keptAtFinish Int
\* apalache-type: policy Str
\* apalache-type: grant0 Str -> Int
\* apalache-type: res0 Str -> Int
\* apalache-type: wrote Str -> Bool
\* apalache-type: workers Int
\* apalache-type: stands Int
\* apalache-type: members Int -> Int
\* apalache-type: mx Str -> Int
\* apalache-type: old Str -> Int

vars == <<state, grant, reserved, granted, other, bound, pc, want, cur, lim, res, taken, goal, calm, room, keptAtFinish,
          policy, grant0, res0, wrote, workers, stands, members, mx, old>>
workVars == <<workers, stands, members, mx, old>>

Max2(a, b) == IF a >= b THEN a ELSE b
Min2(a, b) == IF a <= b THEN a ELSE b

\* What nothing reads any more counts as one state: the values that a lane loads again before it uses them, and what it
\* remembers of its beginning once another has moved.
\* @type: (Str -> Int, Set(Str)) => Str -> Int;
At(f, pcs) == [l \in Lanes |-> IF pc[l] \in pcs THEN f[l] ELSE 0]
\* @type: (Str -> Int) => Str -> Int;
WhileCalm(f) == [l \in Lanes |-> IF calm[l] THEN f[l] ELSE 0]
View == <<state, grant, reserved, granted, other, bound, pc, taken, calm, keptAtFinish, policy,
          [l \in Lanes |-> IF pc[l] = "idle" /\ ~calm[l] THEN 0 ELSE want[l]],
          [l \in Lanes |-> IF pc[l] = "idle" /\ ~calm[l] THEN 0 ELSE cur[l]],
          At(lim, {"look_reserved", "look_granted", "raise", "lower", "trim", "trim_cas", "cut", "last_trim", "last_trim_cas"}),
          At(res, {"look_granted", "trim_cas", "last_trim_cas", "reserve", "reserve_cas"}), At(goal, {"reserve_cas"}),
          WhileCalm(room), WhileCalm(grant0), WhileCalm(res0), workers, stands, members,
          At(mx, {"load_workers", "move_cas", "move_leave", "move_enter", "load_bound"}), At(old, {"move_cas", "move_leave"}), [l \in Lanes |-> calm[l] /\ wrote[l]]>>

Idle == \A l \in Lanes : pc[l] = "idle"
\* what one of n workers may have (half of the target, by the workers); a statement without a second worker has no such limit
Part(n) == IF n <= 1 THEN OpMax ELSE Max2(Floor, OpMax + 1 - n)
\* workmem_get_worker_max (): none with the manual policy
PartNow == IF policy = "manual" THEN OpMax ELSE Part(workers)
Most == Max2(Floor, Min2(Part(workers), bound))
Classes == {1, 2}
Class(m) == IF m <= 1 THEN 1 ELSE 2

\* @type: (Str -> Int) => Int;
SumLanes(f) == (IF "l1" \in Lanes THEN f["l1"] ELSE 0) + (IF "l2" \in Lanes THEN f["l2"] ELSE 0)
               + (IF "l3" \in Lanes THEN f["l3"] ELSE 0)

\* nobody else acted since lane l began: a step of anyone but l ends it
\* @type: (Str) => Str -> Bool;
OnlyBy(l) == [m \in Lanes |-> m = l /\ calm[m]]
NoneCalm == [m \in Lanes |-> FALSE]

Init ==
  /\ state = "growing"
  /\ policy \in {"auto", "manual"}
  /\ grant \in Floor..OpMax
  /\ policy = "manual" => grant = OpMax
  /\ reserved = IF policy = "manual" THEN 0 ELSE Floor
  /\ granted = reserved
  /\ other = 0
  /\ bound = grant
  /\ pc = [l \in Lanes |-> "idle"]
  /\ want = [l \in Lanes |-> 0]
  /\ cur = [l \in Lanes |-> 0]
  /\ lim = [l \in Lanes |-> 0]
  /\ res = [l \in Lanes |-> 0]
  /\ taken = [l \in Lanes |-> 0]
  /\ goal = [l \in Lanes |-> 0]
  /\ calm = NoneCalm
  /\ room = [l \in Lanes |-> 0]
  /\ keptAtFinish = 0
  /\ grant0 = [l \in Lanes |-> 0]
  /\ res0 = [l \in Lanes |-> 0]
  /\ wrote = [l \in Lanes |-> FALSE]
  /\ workers \in 1..MaxWorkers
  /\ stands = Class(PartNow)
  /\ members = [c \in Classes |-> IF c = stands THEN 1 ELSE 0]
  /\ mx = [l \in Lanes |-> 0]
  /\ old = [l \in Lanes |-> 0]

\* ---- the environment
MoveBound(b) ==
  /\ b # bound
  /\ bound' = b
  /\ calm' = NoneCalm
  /\ UNCHANGED <<state, grant, reserved, granted, other, pc, want, cur, lim, res, taken, goal, room, keptAtFinish, policy, grant0, res0, wrote>>
  /\ UNCHANGED workVars

\* rtmem_worker_guard: a worker of the statement comes or goes, whatever the lanes are at
MoveWorkers(n) ==
  /\ n # workers
  /\ workers' = n
  /\ calm' = NoneCalm
  /\ UNCHANGED <<state, grant, reserved, granted, other, bound, pc, want, cur, lim, res, taken, goal, room, keptAtFinish, policy,
                 grant0, res0, wrote, stands, members, mx, old>>

\* workmem_area_acquire () of another area: its floor whatever is left
OtherTakes(n) ==
  /\ n > 0
  /\ granted + n <= Target \/ (other = 0 /\ n = Floor)
  /\ other' = other + n
  /\ granted' = granted + n
  /\ calm' = NoneCalm
  /\ UNCHANGED <<state, grant, reserved, bound, pc, want, cur, lim, res, taken, goal, room, keptAtFinish, policy, grant0, res0, wrote>>
  /\ UNCHANGED workVars

OtherGives ==
  /\ other > 0
  /\ other' = 0
  /\ granted' = granted - other
  /\ calm' = NoneCalm
  /\ UNCHANGED <<state, grant, reserved, bound, pc, want, cur, lim, res, taken, goal, room, keptAtFinish, policy, grant0, res0, wrote>>
  /\ UNCHANGED workVars

\* the parameter changes while the area lives
TogglePolicy ==
  /\ policy' = IF policy = "auto" THEN "manual" ELSE "auto"
  /\ calm' = NoneCalm
  /\ UNCHANGED <<state, grant, reserved, granted, other, bound, pc, want, cur, lim, res, taken, goal, room, keptAtFinish,
                 grant0, res0, wrote>>
  /\ UNCHANGED workVars

\* ---- workmem_area_check_grant (area, want): with the manual policy it returns the grant that it has read
Ask(l, w) ==
  /\ pc[l] = "idle"
  /\ state = "growing" \/ (Mutant = "raise_after_finish" /\ state = "finished")
  /\ pc' = [pc EXCEPT ![l] = IF policy = "manual" /\ Mutant # "manual_goes_up" THEN "idle" ELSE "load_workers"]
  /\ want' = [want EXCEPT ![l] = w]
  /\ cur' = [cur EXCEPT ![l] = grant]
  /\ calm' = [m \in Lanes |-> m = l /\ \A k \in Lanes \ {l} : pc[k] = "idle"]
  /\ room' = [room EXCEPT ![l] = Max2(Target - granted, 0)]
  /\ grant0' = [grant0 EXCEPT ![l] = grant]
  /\ res0' = [res0 EXCEPT ![l] = reserved]
  /\ wrote' = [wrote EXCEPT ![l] = FALSE]
  /\ UNCHANGED <<state, grant, reserved, granted, other, bound, lim, res, taken, goal, keptAtFinish, policy>>
  /\ UNCHANGED workVars

\* workmem_area_get_max (): the number of workers now, and whether the area stands in the class of what comes of it
LoadWorkers(l) ==
  /\ pc[l] = "load_workers"
  /\ LET m == IF Mutant = "part_of_the_start" THEN (IF stands = 1 THEN 1 ELSE OpMax) ELSE PartNow
     IN /\ mx' = [mx EXCEPT ![l] = m]
        /\ old' = [old EXCEPT ![l] = stands]
        /\ pc' = [pc EXCEPT ![l] = IF Class(m) # stands /\ state = "growing" THEN "move_cas" ELSE "load_bound"]
  /\ calm' = OnlyBy(l)
  /\ UNCHANGED <<state, grant, reserved, granted, other, bound, want, cur, lim, res, taken, goal, room, keptAtFinish, policy, grant0,
                 res0, wrote, workers, stands, members>>

\* one lane moves the area: the CAS on the class that it stands in
MoveCas(l) ==
  /\ pc[l] = "move_cas"
  /\ IF stands = old[l] \/ Mutant = "move_without_cas"
     THEN /\ stands' = Class(mx[l])
          /\ pc' = [pc EXCEPT ![l] = "move_leave"]
     ELSE /\ stands' = stands
          /\ pc' = [pc EXCEPT ![l] = "load_bound"]
  /\ calm' = OnlyBy(l)
  /\ UNCHANGED <<state, grant, reserved, granted, other, bound, want, cur, lim, res, taken, goal, room, keptAtFinish, policy, grant0,
                 res0, wrote, workers, members, mx, old>>

MoveCount(l) ==
  /\ pc[l] \in {"move_leave", "move_enter"}
  /\ members' = IF pc[l] = "move_leave" THEN [members EXCEPT ![old[l]] = members[old[l]] - 1]
                ELSE [members EXCEPT ![Class(mx[l])] = members[Class(mx[l])] + 1]
  /\ pc' = [pc EXCEPT ![l] = IF pc[l] = "move_leave" THEN "move_enter" ELSE "load_bound"]
  /\ calm' = OnlyBy(l)
  /\ UNCHANGED <<state, grant, reserved, granted, other, bound, want, cur, lim, res, taken, goal, room, keptAtFinish, policy, grant0,
                 res0, wrote, workers, stands, mx, old>>

\* the bound; a policy that changes meanwhile counts at the next ask
LoadBound(l) ==
  /\ pc[l] = "load_bound"
  /\ LET most == IF Mutant = "manual_goes_up" /\ policy = "manual" THEN OpMax
                 ELSE Max2(IF Mutant = "below_the_floor" THEN 0 ELSE Floor, Min2(mx[l], bound))
     IN /\ lim' = [lim EXCEPT ![l] = most]
        /\ pc' = [pc EXCEPT ![l] = IF cur[l] > most THEN "lower"
                                   ELSE IF want[l] > cur[l] /\ cur[l] < most /\ Mutant # "never_up"
                                   THEN "look_reserved"
                                   ELSE "load_reserved"]
  /\ calm' = OnlyBy(l)
  /\ UNCHANGED <<state, grant, reserved, granted, other, bound, want, cur, res, taken, goal, room, keptAtFinish, policy, grant0, res0, wrote>>
  /\ UNCHANGED workVars

\* before the raise: what is left of the target, by reads only
LookReserved(l) ==
  /\ pc[l] = "look_reserved"
  /\ res' = [res EXCEPT ![l] = reserved]
  /\ pc' = [pc EXCEPT ![l] = "look_granted"]
  /\ calm' = OnlyBy(l)
  /\ UNCHANGED <<state, grant, reserved, granted, other, bound, want, cur, lim, taken, goal, room, keptAtFinish, policy, grant0, res0, wrote>>
  /\ UNCHANGED workVars

LookGranted(l) ==
  /\ pc[l] = "look_granted"
  /\ LET left == Max2(Target - granted, 0)
         up == IF Mutant = "raise_blind" THEN lim[l] ELSE Min2(lim[l], res[l] + left)
         enough == left >= Min2(Step, lim[l] - res[l]) \/ Mutant = "raise_blind"
     IN /\ lim' = [lim EXCEPT ![l] = up]
        /\ pc' = [pc EXCEPT ![l] = IF enough /\ up > cur[l] THEN "raise" ELSE "load_reserved"]
  /\ calm' = OnlyBy(l)
  /\ UNCHANGED <<state, grant, reserved, granted, other, bound, want, cur, res, taken, goal, room, keptAtFinish, policy, grant0, res0, wrote>>
  /\ UNCHANGED workVars

\* the CAS loop up: cur < lim
Raise(l) ==
  /\ pc[l] = "raise"
  /\ IF grant = cur[l]
     THEN /\ grant' = lim[l]
          /\ cur' = [cur EXCEPT ![l] = lim[l]]
          /\ pc' = [pc EXCEPT ![l] = "load_reserved"]
     ELSE /\ grant' = grant
          /\ cur' = [cur EXCEPT ![l] = grant]
          /\ pc' = [pc EXCEPT ![l] = IF grant < lim[l] THEN "raise" ELSE "load_reserved"]
  /\ calm' = OnlyBy(l)
  /\ UNCHANGED <<state, reserved, granted, other, bound, want, lim, res, taken, goal, room, keptAtFinish, policy, grant0, res0>>
  /\ wrote' = [wrote EXCEPT ![l] = TRUE]
  /\ UNCHANGED workVars

\* workmem_area_lower_grant (area, lim): the CAS loop down, then the reservation
Lower(l) ==
  /\ pc[l] \in {"lower", "last_lower"}
  /\ LET next == IF pc[l] = "lower" THEN "trim" ELSE "last_trim"
     IN IF cur[l] > lim[l]
        THEN IF grant = cur[l]
             THEN /\ grant' = lim[l]
                  /\ cur' = [cur EXCEPT ![l] = lim[l]]
                  /\ pc' = [pc EXCEPT ![l] = next]
             ELSE /\ grant' = grant
                  /\ cur' = [cur EXCEPT ![l] = grant]
                  /\ pc' = pc
        ELSE /\ pc' = [pc EXCEPT ![l] = next]
             /\ UNCHANGED <<grant, cur>>
  /\ calm' = OnlyBy(l)
  /\ UNCHANGED <<state, reserved, granted, other, bound, want, lim, res, taken, goal, room, keptAtFinish, policy, grant0, res0>>
  /\ wrote' = [wrote EXCEPT ![l] = wrote[l] \/ cur[l] > lim[l]]
  /\ UNCHANGED workVars

Trim(l) ==
  /\ pc[l] \in {"trim", "last_trim"}
  /\ res' = [res EXCEPT ![l] = reserved]
  /\ pc' = [pc EXCEPT ![l] = IF reserved > lim[l] /\ Mutant # "lower_without_trim"
                             THEN (IF pc[l] = "trim" THEN "trim_cas" ELSE "last_trim_cas")
                             ELSE (IF pc[l] = "trim" THEN "load_reserved" ELSE "idle")]
  /\ calm' = OnlyBy(l)
  /\ UNCHANGED <<state, grant, reserved, granted, other, bound, want, cur, lim, taken, goal, room, keptAtFinish, policy, grant0, res0, wrote>>
  /\ UNCHANGED workVars

\* taken holds what is given back until granted_bytes has it (negative: on its way out)
TrimCas(l) ==
  /\ pc[l] \in {"trim_cas", "last_trim_cas"}
  /\ IF reserved = res[l]
     THEN /\ reserved' = lim[l]
          /\ taken' = [taken EXCEPT ![l] = res[l] - lim[l]]
          /\ pc' = [pc EXCEPT ![l] = IF pc[l] = "trim_cas" THEN "give_back" ELSE "last_give_back"]
     ELSE /\ pc' = [pc EXCEPT ![l] = IF pc[l] = "trim_cas" THEN "trim" ELSE "last_trim"]
          /\ UNCHANGED <<reserved, taken>>
  /\ calm' = OnlyBy(l)
  /\ UNCHANGED <<state, grant, granted, other, bound, want, cur, lim, res, goal, room, keptAtFinish, policy, grant0, res0>>
  /\ wrote' = [wrote EXCEPT ![l] = TRUE]
  /\ UNCHANGED workVars

GiveBack(l) ==
  /\ pc[l] \in {"give_back", "last_give_back"}
  /\ granted' = granted - taken[l]
  /\ taken' = [taken EXCEPT ![l] = 0]
  /\ pc' = [pc EXCEPT ![l] = IF pc[l] = "give_back" THEN "load_reserved" ELSE "idle"]
  /\ calm' = OnlyBy(l)
  /\ UNCHANGED <<state, grant, reserved, other, bound, want, cur, lim, res, goal, room, keptAtFinish, policy, grant0, res0>>
  /\ wrote' = [wrote EXCEPT ![l] = TRUE]
  /\ UNCHANGED workVars

LoadReserved(l) ==
  /\ pc[l] = "load_reserved"
  /\ res' = [res EXCEPT ![l] = reserved]
  /\ pc' = [pc EXCEPT ![l] = IF reserved < cur[l] /\ want[l] > reserved THEN "reserve" ELSE "idle"]
  /\ calm' = OnlyBy(l)
  /\ UNCHANGED <<state, grant, reserved, granted, other, bound, want, cur, lim, taken, goal, room, keptAtFinish, policy, grant0, res0, wrote>>
  /\ UNCHANGED workVars

\* workmem_reserve (): the CAS loop on granted_bytes is one step; g is want and a part ahead, at most the grant
Reserve(l, g) ==
  /\ pc[l] = "reserve"
  /\ g = cur[l] \/ (g = want[l] /\ want[l] < cur[l])
  /\ LET n == IF Mutant = "raise_unreserved" THEN g - res[l] ELSE Min2(g - res[l], Max2(Target - granted, 0))
     IN /\ taken' = [taken EXCEPT ![l] = n]
        /\ granted' = granted + n
  /\ goal' = [goal EXCEPT ![l] = g]
  /\ pc' = [pc EXCEPT ![l] = "reserve_cas"]
  /\ calm' = OnlyBy(l)
  /\ UNCHANGED <<state, grant, reserved, other, bound, want, cur, lim, res, room, keptAtFinish, policy, grant0, res0>>
  /\ wrote' = [wrote EXCEPT ![l] = TRUE]
  /\ UNCHANGED workVars

ReserveCas(l) ==
  /\ pc[l] = "reserve_cas"
  /\ IF reserved = res[l]
     THEN /\ reserved' = res[l] + taken[l]
          /\ taken' = [taken EXCEPT ![l] = 0]
          /\ pc' = [pc EXCEPT ![l] = IF res[l] + taken[l] < want[l] /\ res[l] + taken[l] < goal[l] THEN "cut_load"
                                     ELSE IF Mutant = "no_last_lower" THEN "idle" ELSE "last_load"]
     ELSE /\ reserved' = reserved
          /\ taken' = IF Mutant = "lost_cas_keeps" THEN [taken EXCEPT ![l] = 0] ELSE taken
          /\ pc' = [pc EXCEPT ![l] = IF Mutant = "lost_cas_keeps" THEN "load_reserved" ELSE "give_back"]
  /\ calm' = OnlyBy(l)
  /\ UNCHANGED <<state, grant, granted, other, bound, want, cur, lim, res, goal, room, keptAtFinish, policy, grant0, res0>>
  /\ wrote' = [wrote EXCEPT ![l] = TRUE]
  /\ UNCHANGED workVars

\* nothing is left: the grant is what is reserved
CutLoad(l) ==
  /\ pc[l] = "cut_load"
  /\ lim' = [lim EXCEPT ![l] = Max2(reserved, Floor)]
  /\ pc' = [pc EXCEPT ![l] = "cut"]
  /\ calm' = OnlyBy(l)
  /\ UNCHANGED <<state, grant, reserved, granted, other, bound, want, cur, res, taken, goal, room, keptAtFinish, policy, grant0, res0, wrote>>
  /\ UNCHANGED workVars

Cut(l) ==
  /\ pc[l] = "cut"
  /\ IF cur[l] > lim[l]
     THEN IF grant = cur[l]
          THEN /\ grant' = lim[l]
               /\ cur' = [cur EXCEPT ![l] = lim[l]]
               /\ pc' = [pc EXCEPT ![l] = IF Mutant = "no_last_lower" THEN "idle" ELSE "last_load"]
          ELSE /\ grant' = grant
               /\ cur' = [cur EXCEPT ![l] = grant]
               /\ pc' = pc
     ELSE /\ pc' = [pc EXCEPT ![l] = IF Mutant = "no_last_lower" THEN "idle" ELSE "last_load"]
          /\ UNCHANGED <<grant, cur>>
  /\ calm' = OnlyBy(l)
  /\ UNCHANGED <<state, reserved, granted, other, bound, want, lim, res, taken, goal, room, keptAtFinish, policy, grant0, res0>>
  /\ wrote' = [wrote EXCEPT ![l] = wrote[l] \/ cur[l] > lim[l]]
  /\ UNCHANGED workVars

\* the grant read again, and the reservation cut to it when another lane has lowered it meanwhile. What the lane is told
\* (cur) stays: the CAS loop down of this call changes nothing, as its limit is the grant itself
LastLoad(l) ==
  /\ pc[l] = "last_load"
  /\ lim' = [lim EXCEPT ![l] = grant]
  /\ pc' = [pc EXCEPT ![l] = "last_trim"]
  /\ calm' = OnlyBy(l)
  /\ UNCHANGED <<state, grant, reserved, granted, other, bound, want, cur, res, taken, goal, room, keptAtFinish, policy, grant0, res0, wrote>>
  /\ UNCHANGED workVars

\* ---- the end, by one thread when no lane is at work (workmem_area_finish_growth (), workmem_area_release ())
Alone == Idle \/ Mutant = "end_beside_lanes"

\* the class that the area leaves: the one it stands in, not the one that its maximum has now
Left == IF Mutant = "leaves_class_of_now" THEN Class(PartNow) ELSE stands

Finish(u) ==
  /\ state = "growing"
  /\ Alone
  /\ state' = "finished"
  /\ reserved' = Min2(reserved, u)
  /\ granted' = granted - (reserved - Min2(reserved, u))
  /\ keptAtFinish' = Min2(reserved, u)
  /\ calm' = NoneCalm
  /\ UNCHANGED <<grant, other, bound, pc, want, cur, lim, res, taken, goal, room, policy, grant0, res0, wrote>>
  /\ members' = IF state # "growing" THEN members ELSE [members EXCEPT ![Left] = members[Left] - 1]
  /\ UNCHANGED <<workers, stands, mx, old>>

Release ==
  /\ state \in {"growing", "finished"}
  /\ Alone
  /\ state' = "released"
  /\ granted' = granted - reserved
  /\ reserved' = 0
  /\ grant' = 0
  /\ keptAtFinish' = 0
  /\ calm' = NoneCalm
  /\ UNCHANGED <<other, bound, pc, want, cur, lim, res, taken, goal, room, policy, grant0, res0, wrote>>
  /\ members' = IF state # "growing" THEN members ELSE [members EXCEPT ![Left] = members[Left] - 1]
  /\ UNCHANGED <<workers, stands, mx, old>>

Next ==
  \/ \E b \in 0..4 : b <= OpMax /\ MoveBound(b)
  \/ \E n \in 1..6 : n <= Target /\ OtherTakes(n)
  \/ OtherGives
  \/ \E n \in 1..3 : n <= MaxWorkers /\ MoveWorkers(n)
  \/ TogglePolicy
  \/ \E l \in Lanes :
       \/ \E w \in 1..4 : w <= OpMax /\ Ask(l, w)
       \/ LoadWorkers(l)
       \/ MoveCas(l)
       \/ MoveCount(l)
       \/ LoadBound(l)
       \/ LookReserved(l)
       \/ LookGranted(l)
       \/ Raise(l)
       \/ Lower(l)
       \/ Trim(l)
       \/ TrimCas(l)
       \/ GiveBack(l)
       \/ LoadReserved(l)
       \/ \E g \in 1..4 : g <= OpMax /\ Reserve(l, g)
       \/ ReserveCas(l)
       \/ CutLoad(l)
       \/ Cut(l)
       \/ LastLoad(l)
  \/ \E u \in 0..4 : u <= OpMax /\ Finish(u)
  \/ Release

Spec == Init /\ [][Next]_vars

PCs == {"idle", "load_workers", "move_cas", "move_leave", "move_enter", "load_bound", "look_reserved", "look_granted", "raise", "lower", "trim", "trim_cas", "give_back", "load_reserved", "reserve",
        "reserve_cas", "cut_load", "cut", "last_load", "last_trim", "last_trim_cas", "last_give_back"}

TypeOK ==
  /\ state \in {"growing", "finished", "released"}
  /\ policy \in {"auto", "manual"}
  /\ pc \in [Lanes -> PCs]
  /\ calm \in [Lanes -> BOOLEAN]
  /\ wrote \in [Lanes -> BOOLEAN]
  /\ grant >= 0 /\ grant <= OpMax
  /\ reserved >= 0 /\ reserved <= OpMax
  /\ bound >= 0 /\ bound <= OpMax
  /\ keptAtFinish >= 0 /\ keptAtFinish <= OpMax
  /\ granted >= 0
  /\ workers >= 1 /\ workers <= MaxWorkers
  /\ stands \in Classes
  /\ \A c \in Classes : members[c] >= -2 /\ members[c] <= 3
  /\ other >= 0
  /\ \A l \in Lanes :
       /\ want[l] >= 0 /\ want[l] <= OpMax
       /\ cur[l] >= 0 /\ cur[l] <= OpMax
       /\ lim[l] >= 0 /\ lim[l] <= OpMax
       /\ res[l] >= 0 /\ res[l] <= OpMax
       /\ taken[l] >= 0 /\ taken[l] <= OpMax
       /\ goal[l] >= 0 /\ goal[l] <= OpMax
       /\ grant0[l] >= 0 /\ grant0[l] <= OpMax
       /\ res0[l] >= 0 /\ res0[l] <= OpMax
       /\ mx[l] >= 0 /\ mx[l] <= OpMax
       /\ old[l] >= 0 /\ old[l] <= 2
       /\ room[l] >= 0 /\ room[l] <= Target

\* C25: once every lane is out of the call, the area reserves no more than its grant
C25_ReservationInGrant == Idle => reserved <= grant

\* C26: granted_bytes is the sum of the reservations and of what a lane has in its hands between two of its steps
C26_GrantedIsTheSum == granted = reserved + other + SumLanes(taken)

\* C27: all areas together stay within the target, except for the floors that an acquire gets whatever is left
C27_WithinTarget == granted <= Target + (IF other > 0 THEN Floor ELSE 0)

\* C28: the grant stays between the floor and the operator's maximum for as long as the area lives
C28_GrantInRange == state # "released" => grant >= Floor /\ grant <= OpMax

\* What a lane found when it asked, and nothing else moved: room[l] left of the target, res0[l] reserved, grant0[l] granted.
\* @type: (Str) => Bool;
AskedAlone(l) == calm[l] /\ pc[l] = "idle"
\* @type: (Str) => Bool;
RoomForAStep(l) == room[l] >= Min2(Step, Most - res0[l])

\* C29: an ask under the auto policy gets what it wants when the bound and the target have it, whatever the grant was
C29_GetsWhatIsThere ==
  \A l \in Lanes :
    AskedAlone(l) /\ policy = "auto" /\ want[l] <= Most /\ want[l] <= res0[l] + room[l] /\ RoomForAStep(l)
      => want[l] <= cur[l] /\ want[l] <= reserved

\* C31: an ask that needs nothing new, that finds no room, or with the manual policy, writes no shared word
C31_NoWriteWithoutGain ==
  \A l \in Lanes :
    AskedAlone(l)
      /\ (policy = "manual" \/ (grant0[l] <= Most
                                 /\ (want[l] <= res0[l] \/ (grant0[l] = res0[l] /\ (grant0[l] = Most \/ ~RoomForAStep(l))))))
      => ~wrote[l]

\* C32: the manual policy changes no grant
C32_ManualStays == \A l \in Lanes : AskedAlone(l) /\ policy = "manual" => cur[l] = grant0[l] /\ grant = grant0[l]

\* C30: an area that has ended its growth reserves nothing more, and a released one nothing at all
C30_EndedStaysEnded ==
  /\ state = "finished" => reserved = keptAtFinish
  /\ state = "released" => reserved = 0 /\ grant = 0

\* C33: after an ask that nothing else moved in, the area is not above the part of a worker of now, whatever it was at the start
C33_PartOfNow ==
  \A l \in Lanes : AskedAlone(l) /\ policy = "auto" /\ state = "growing" => grant <= Max2(Floor, Part(workers)) /\ reserved <= grant

\* C34: a class counts the areas that stand in it; the area is in one while it grows and in none after
\* @type: (Int) => Int;
OnTheWay(c) == SumLanes([l \in Lanes |-> IF pc[l] = "move_leave" /\ old[l] = c THEN 1 ELSE 0])
               - SumLanes([l \in Lanes |-> IF pc[l] \in {"move_leave", "move_enter"} /\ Class(mx[l]) = c THEN 1 ELSE 0])
C34_ClassesExact ==
  \A c \in Classes : members[c] = (IF state = "growing" /\ stands = c THEN 1 ELSE 0) + OnTheWay(c)

\* what each step knows of the lane's own values
LaneOK(l) ==
  /\ pc[l] \notin {"give_back", "last_give_back", "reserve_cas"} => taken[l] = 0
  /\ pc[l] \in {"lower", "trim", "trim_cas", "raise", "cut", "last_trim", "last_trim_cas", "look_reserved", "look_granted"}
       => lim[l] >= Floor
  /\ pc[l] \in {"look_reserved", "look_granted"} => cur[l] < lim[l]
  /\ pc[l] = "raise" => cur[l] < lim[l]
  /\ pc[l] \in {"move_cas", "move_leave", "move_enter", "load_bound"} => mx[l] >= Floor
  /\ pc[l] \in {"move_cas", "move_leave"} => old[l] \in Classes /\ old[l] # Class(mx[l])
  /\ pc[l] \in {"trim_cas", "last_trim_cas"} => res[l] > lim[l]
  /\ pc[l] \in {"reserve", "reserve_cas"} => res[l] < cur[l] /\ res[l] < want[l]
  /\ pc[l] = "reserve_cas" => goal[l] <= cur[l] /\ res[l] + taken[l] <= goal[l]
  /\ pc[l] # "idle" => cur[l] >= Floor /\ want[l] >= 1

\* a lane whose next steps cut the reservation to a grant read from now on, or to a grant that it has lowered itself
WillTrim(l) ==
  \/ pc[l] \in {"trim", "last_trim", "trim_cas", "last_trim_cas"} /\ lim[l] <= grant
  \/ pc[l] \in {"last_load", "cut_load", "cut"}

Typed ==
  /\ workers \in Int /\ stands \in Int /\ grant \in Int /\ reserved \in Int /\ granted \in Int /\ other \in Int /\ bound \in Int /\ keptAtFinish \in Int
  /\ want \in [Lanes -> Int] /\ cur \in [Lanes -> Int] /\ lim \in [Lanes -> Int] /\ res \in [Lanes -> Int] /\ taken \in [Lanes -> Int]
  /\ members \in [Classes -> Int] /\ mx \in [Lanes -> Int] /\ old \in [Lanes -> Int]
  /\ goal \in [Lanes -> Int] /\ grant0 \in [Lanes -> Int] /\ res0 \in [Lanes -> Int] /\ room \in [Lanes -> Int]

EndedIdle == state # "growing" => Idle
OverGrantIsTrimmed == reserved > grant => \E l \in Lanes : WillTrim(l)
LanesOK == \A l \in Lanes : LaneOK(l)

IndInv ==
  /\ Typed
  /\ TypeOK
  /\ C26_GrantedIsTheSum
  /\ C27_WithinTarget
  /\ C28_GrantInRange
  /\ C30_EndedStaysEnded
  /\ C34_ClassesExact
  /\ EndedIdle
  /\ OverGrantIsTrimmed
  /\ LanesOK

\* Violated = a grant went up after it had gone down, and the reservation followed
NotUpAgain == ~(\E l \in Lanes : pc[l] = "idle" /\ calm[l] /\ want[l] = OpMax /\ cur[l] = OpMax /\ reserved = OpMax /\ grant = OpMax)
\* Violated = one lane lowers while the other raises
NotBothWays == ~(\E l, m \in Lanes : pc[l] = "raise" /\ pc[m] = "lower")
\* Violated = a worker went, and its former part comes back to the others
NotMoreForFewer == ~(\E l \in Lanes : calm[l] /\ pc[l] = "idle" /\ workers = 1 /\ stands = 2 /\ grant0[l] = 1 /\ grant = OpMax
                       /\ reserved = OpMax)
\* Violated = a raise finds no room and the grant goes back to what is reserved
NotRefused == ~(\E l \in Lanes : pc[l] = "cut" /\ lim[l] < cur[l])

CInit ==
  /\ Lanes = {"l1", "l2"}
  /\ Mutant = "none"
  /\ Floor = 1
  /\ OpMax \in 2..4
  /\ Target \in 2..6
  /\ Step \in 1..2
  /\ MaxWorkers = 3
=============================================================================
