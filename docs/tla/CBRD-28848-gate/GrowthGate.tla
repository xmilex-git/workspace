---------------------------- MODULE GrowthGate ----------------------------
(* What holds a server below the memory it has while its statements grow (runtime_memory.c rtmem_check_growth,
   rtmem_must_refuse; work_memory.c workmem_pay_growth_debt).

   A block is added to the counter of the thread first and the counters are summed afterwards, one by one, without a
   lock. Near the limit the thread writes down a debt and sleeps for it where it holds no page another thread may wait
   for. A statement that is over the limit alone, or that was marked and has not shrunk since, gives the block back and
   ends with an error. Only the scan, once a second, marks statements and takes marks back (rtmem_periodic_check): a server
   that goes over its limit between two scans ends no one but a statement that is over it alone. *)
EXTENDS Integers, FiniteSets

CONSTANTS
  \* @type: Set(Str);
  Threads,
  \* @type: Set(Str);
  Exempt,
  \* @type: Int;
  Limit,
  \* @type: Int;
  MaxHeld,
  \* @type: Str;
  Mutant

VARIABLES
  \* @type: Str -> Str;
  pc,
  \* @type: Str -> Int;
  held,
  \* @type: Str -> Int;
  cnt,
  \* @type: Str -> Set(Str);
  seen,
  \* @type: Str -> Int;
  sum,
  \* @type: Str -> Bool;
  debt,
  \* @type: Str -> Str;
  page,
  \* @type: Str -> Bool;
  marked,
  \* @type: Str -> Bool;
  failed,
  \* @type: Str -> Int;
  markedAt,
  \* @type: Bool;
  ended,
  \* @type: Str -> Bool;
  cause

vars == <<pc, held, cnt, seen, sum, debt, page, marked, failed, markedAt, ended, cause>>

\* The slowing starts under the limit (9/10 of it in the code).
SlowFrom == Limit - 1

\* Threads is a part of {"t1", "t2", "t3"}.
CountedSum == LET Of(t) == IF t \in Threads THEN cnt[t] ELSE 0 IN Of("t1") + Of("t2") + Of("t3")

Init ==
  /\ pc = [t \in Threads |-> "run"]
  /\ held = [t \in Threads |-> 0]
  /\ cnt = [t \in Threads |-> 0]
  /\ seen = [t \in Threads |-> {}]
  /\ sum = [t \in Threads |-> 0]
  /\ debt = [t \in Threads |-> FALSE]
  /\ page = [t \in Threads |-> "none"]
  /\ marked = [t \in Threads |-> FALSE]
  /\ failed = [t \in Threads |-> FALSE]
  /\ markedAt = [t \in Threads |-> 0]
  /\ ended = FALSE
  /\ cause = [t \in Threads |-> FALSE]

\* The block is counted, and only then the sum is taken.
Take(t) ==
  /\ pc[t] = "run" /\ ~failed[t] /\ held[t] < MaxHeld
  /\ cnt' = [cnt EXCEPT ![t] = @ + 1]
  /\ pc' = [pc EXCEPT ![t] = "sum"]
  /\ seen' = [seen EXCEPT ![t] = {}]
  /\ sum' = [sum EXCEPT ![t] = 0]
  /\ UNCHANGED <<held, debt, page, marked, failed, markedAt, ended, cause>>

\* The counters are read in the order of their index (rtmem_sum_stats).
Rank(u) == IF u = "t1" THEN 1 ELSE IF u = "t2" THEN 2 ELSE 3
Read(t, u) ==
  /\ pc[t] = "sum" /\ u \notin seen[t] /\ \A v \in Threads \ seen[t] : Rank(u) <= Rank(v)
  /\ sum' = [sum EXCEPT ![t] = @ + cnt[u]]
  /\ seen' = [seen EXCEPT ![t] = @ \cup {u}]
  /\ UNCHANGED <<pc, held, cnt, debt, page, marked, failed, markedAt, ended, cause>>

MayFail(t) == t \notin Exempt

Decide(t) ==
  /\ pc[t] = "sum" /\ seen[t] = Threads
  /\ LET alone == cnt[t] > Limit
         refuse == MayFail(t) /\ sum[t] > Limit /\ ((alone /\ Mutant # "alone_passes") \/ (marked[t] /\ cnt[t] >= markedAt[t])
                                                    \/ Mutant = "allocator_chooses")
     IN IF refuse
        THEN /\ held' = held
             /\ cnt' = IF Mutant = "no_undo" THEN cnt ELSE [cnt EXCEPT ![t] = @ - 1]
             /\ failed' = [failed EXCEPT ![t] = TRUE]
             /\ cause' = [cause EXCEPT ![t] = alone \/ marked[t]]
             /\ debt' = debt
        ELSE /\ held' = [held EXCEPT ![t] = @ + 1]
             /\ cnt' = cnt
             /\ UNCHANGED <<failed, cause>>
             /\ debt' = [debt EXCEPT ![t] = @ \/ sum[t] > SlowFrom]
  /\ pc' = [pc EXCEPT ![t] = "run"]
  /\ UNCHANGED <<seen, sum, page, ended, marked, markedAt>>

\* rtmem_periodic_check: the largest are marked while the server is over its limit; under it all marks go.
Scan ==
  /\ LET largest(u) == MayFail(u) /\ held[u] > 0 /\ \A v \in Threads : held[v] <= held[u]
     IN IF CountedSum > Limit
        THEN /\ marked' = [u \in Threads |-> marked[u] \/ largest(u)]
             /\ markedAt' = [u \in Threads |-> IF ~marked[u] /\ largest(u) THEN held[u] ELSE markedAt[u]]
        ELSE marked' = [u \in Threads |-> FALSE] /\ markedAt' = [u \in Threads |-> 0]
  /\ UNCHANGED <<pc, held, cnt, seen, sum, debt, page, failed, ended, cause>>

\* The scan asks a marked statement to end after the grace: at its next check, asleep or not, if it has not shrunk and the
\* server is still over its limit (rtmem_account_must_end).
StopMarked(t) ==
  /\ marked[t] /\ ~failed[t] /\ MayFail(t) /\ pc[t] \in {"run", "sleep"}
  /\ CountedSum > Limit /\ (cnt[t] >= markedAt[t] \/ Mutant = "shrunk_ends")
  /\ failed' = [failed EXCEPT ![t] = TRUE] /\ cause' = [cause EXCEPT ![t] = cnt[t] >= markedAt[t]]
  /\ pc' = [pc EXCEPT ![t] = "run"]
  /\ UNCHANGED <<held, cnt, seen, sum, debt, page, marked, markedAt, ended>>

\* A statement gives a part of its memory back and goes on.
Shrink(t) == /\ pc[t] = "run" /\ ~failed[t] /\ held[t] > 1
             /\ held' = [held EXCEPT ![t] = @ - 1] /\ cnt' = [cnt EXCEPT ![t] = @ - 1]
             /\ UNCHANGED <<pc, seen, sum, debt, page, marked, failed, markedAt, ended, cause>>

\* "own": the last page of the list it writes, new and known to no one; "shared": any page another thread may ask for.
Fix(t) == /\ pc[t] = "run" /\ ~failed[t] /\ page[t] = "none" /\ \E k \in {"own", "shared"} : page' = [page EXCEPT ![t] = k]
          /\ UNCHANGED <<pc, held, cnt, seen, sum, debt, marked, failed, markedAt, ended, cause>>

Unfix(t) == /\ pc[t] = "run" /\ page[t] # "none" /\ page' = [page EXCEPT ![t] = "none"]
            /\ UNCHANGED <<pc, held, cnt, seen, sum, debt, marked, failed, markedAt, ended, cause>>

Sleep(t) ==
  /\ pc[t] = "run" /\ debt[t] /\ ~failed[t]
  /\ (Mutant = "sleep_with_page" \/ page[t] # "shared")
  /\ pc' = [pc EXCEPT ![t] = "sleep"] /\ debt' = [debt EXCEPT ![t] = FALSE]
  /\ UNCHANGED <<held, cnt, seen, sum, page, marked, failed, markedAt, ended, cause>>

Wake(t) == /\ pc[t] = "sleep" /\ pc' = [pc EXCEPT ![t] = "run"]
           /\ UNCHANGED <<held, cnt, seen, sum, debt, page, marked, failed, markedAt, ended, cause>>

\* The statement ends, well or with an error; the session goes on with the next one.
End(t) ==
  /\ pc[t] = "run" /\ page[t] = "none" /\ (failed[t] \/ held[t] > 0)
  /\ cnt' = [cnt EXCEPT ![t] = @ - held[t]]
  /\ held' = [held EXCEPT ![t] = 0]
  /\ failed' = [failed EXCEPT ![t] = FALSE] /\ marked' = [marked EXCEPT ![t] = FALSE]
  /\ debt' = [debt EXCEPT ![t] = IF Mutant = "debt_kept" THEN @ ELSE FALSE]
  /\ ended' = (ended \/ failed[t])
  /\ markedAt' = [markedAt EXCEPT ![t] = 0] /\ cause' = [cause EXCEPT ![t] = FALSE]
  /\ UNCHANGED <<pc, seen, sum, page>>

Next == \/ Scan
        \/ \E t \in Threads : \/ Shrink(t) \/ Take(t) \/ Decide(t) \/ StopMarked(t) \/ Fix(t) \/ Unfix(t) \/ Sleep(t) \/ Wake(t) \/ End(t)
                           \/ \E u \in Threads : Read(t, u)

Fair == \A t \in Threads : /\ WF_vars(Decide(t)) /\ WF_vars(Wake(t)) /\ WF_vars(Unfix(t) /\ failed[t]) /\ WF_vars(End(t) /\ failed[t])
                           /\ \A u \in Threads : WF_vars(Read(t, u))
Spec == Init /\ [][Next]_vars /\ Fair

TypeOK == /\ pc \in [Threads -> {"run", "sum", "sleep"}] /\ held \in [Threads -> 0..MaxHeld] /\ cnt \in [Threads -> Int]
\* A statement that may fail never holds more than the limit alone.
G1_AloneUnderLimit == \A t \in Threads \ Exempt : held[t] <= Limit
\* No one sleeps with a page another thread may wait for.
G2_NoOneWaitsForSleeper == \A t \in Threads : pc[t] = "sleep" => page[t] # "shared"
\* Nothing stays counted that no one holds, and an exempt thread never fails.
G3_CountExact == \A t \in Threads : pc[t] # "sum" => cnt[t] = held[t]
G4_ExemptNeverFails == \A t \in Exempt : ~failed[t]
G5_FreshStatementOwesNothing == \A t \in Threads : (held[t] = 0 /\ pc[t] = "run" /\ ~failed[t]) => ~debt[t]
\* No statement ends but one over the limit alone, or one a scan chose that holds no less since.
G6_ChosenByScan == \A t \in Threads : failed[t] => cause[t]
\* A statement that failed ends, and its session goes on.
L1_FailedEnds == \A t \in Threads : failed[t] ~> ~failed[t]

\* What a step keeps from any state that has it: the block being decided is counted, and the sum the thread took holds at
\* least its own bytes, so a statement over the limit alone never misses it.
MaxSum == 3 * (MaxHeld + 1)
IndInv ==
  /\ pc \in [Threads -> {"run", "sum", "sleep"}]
  /\ held \in [Threads -> 0..MaxHeld]
  /\ cnt \in [Threads -> 0..(MaxHeld + 1)]
  /\ seen \in [Threads -> SUBSET Threads]
  /\ sum \in [Threads -> 0..MaxSum]
  /\ debt \in [Threads -> BOOLEAN]
  /\ page \in [Threads -> {"none", "own", "shared"}]
  /\ marked \in [Threads -> BOOLEAN]
  /\ failed \in [Threads -> BOOLEAN]
  /\ markedAt \in [Threads -> 0..MaxHeld]
  /\ ended \in BOOLEAN /\ cause \in [Threads -> BOOLEAN] /\ G6_ChosenByScan
  /\ G1_AloneUnderLimit /\ G2_NoOneWaitsForSleeper /\ G3_CountExact /\ G4_ExemptNeverFails /\ G5_FreshStatementOwesNothing
  /\ \A t \in Threads : pc[t] = "sum" => /\ cnt[t] = held[t] + 1 /\ held[t] < MaxHeld /\ ~failed[t]
                                        /\ (t \in seen[t] => sum[t] >= cnt[t])
                                        /\ sum[t] <= Cardinality(seen[t]) * (MaxHeld + 1)
                                        /\ (held[t] = 0 => ~debt[t])
  /\ \A t \in Threads : pc[t] = "sleep" => ~failed[t] /\ held[t] > 0

CInit == /\ Threads = {"t1", "t2", "t3"} /\ Exempt \in {{}, {"t3"}} /\ Limit = 3 /\ MaxHeld = 5 /\ Mutant = "none"

W1_NoOneMarked == \A t \in Threads : ~marked[t]
W2_NoOneEndsWithError == ~ended
W3_NoOneSleeps == \A t \in Threads : pc[t] # "sleep"
W4_SleepsWithOwnPage == \A t \in Threads : ~(pc[t] = "sleep" /\ page[t] = "own")
============================================================================
