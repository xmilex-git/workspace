------------------------------- MODULE OvcPx -------------------------------
(* PR #8906 (0cc66236aa) parallel sort: which merges use the loser tree on offset-value codes.
   A worker (px_sort_param[w]) flushes runs with or without codes (sort_run_flush () sets ovc_tree
   when it writes codes), may stop using the normalized key (nk_off), and merges its own runs with
   its own decision. After the join the leader ORs every worker's ovc_tree and nk_off, writes the
   result back into every px_sort_param, and the merge queue (pool contexts reuse px_sort_param)
   and the leader's put merge use it.
   A run's codes are "stale" when a merge without the tree wrote records of two or more runs that
   carry exact codes: each record keeps the code against the record before it in its input run.
   A tree merge that reads stale codes orders records by false codes (C1). *)
EXTENDS Naturals, FiniteSets

CONSTANTS N,          \* workers (px_parallel_num)
          MaxFlush,   \* runs a worker flushes at most
          K,          \* SORT_PX_MERGE_FILES: runs one queued merge reads at most
          PutTarget,  \* runs the queue leaves for the leader's put merge (SORT_MAX_HALF_FILES)
          PoolN,      \* pool contexts: px_sort_param[0 .. pool_size - 1]
          OvcOn,      \* sort_param->ovc_on: the sort has a normalized key
          Mutant

\* apalache-type: N Int
\* apalache-type: MaxFlush Int
\* apalache-type: K Int
\* apalache-type: PutTarget Int
\* apalache-type: PoolN Int
\* apalache-type: OvcOn Bool
\* apalache-type: Mutant Str

ASSUME Assm == /\ N \in Nat /\ N >= 1 /\ MaxFlush \in Nat /\ MaxFlush >= 1
               /\ K \in Nat /\ K >= 2 /\ PutTarget \in Nat /\ PutTarget >= 1
               /\ PoolN \in Nat /\ PoolN >= 1 /\ PoolN <= N /\ OvcOn \in BOOLEAN
               /\ Mutant \in {"none", "no_propagate", "early_combine", "no_nkoff", "no_flush_flag", "no_release"}

Workers == 1..N
Pools == 1..PoolN
MaxRun == 2 * N
RunIds == 1..MaxRun
Min(a, b) == IF a <= b THEN a ELSE b

VARIABLES wpc,        \* worker: "flush" (in-phase), "merge" (its own exphase merge), "done"
          wRuns,      \* runs the worker flushed
          wExact,     \* a run of the worker carries exact codes
          ovcTree,    \* px_sort_param[w].ovc_tree
          nkOff,      \* px_sort_param[w].nk_off
          wOut,       \* the worker's result run
          wUse,       \* how the worker's own merge picked: "none" (one run), "tree", "plain"
          phase,      \* leader: "in" (workers run), "joined" (flags combined), "queue", "done"
          pxType,     \* "orderby": the queue merges to one run, split for put; "put": leader merges the rest
          leaderTree, \* sort_param->ovc_tree after the combine
          runs,       \* the runs of the merge queue ("q" queued, "f" in a merge, "used")
          poolRuns,   \* the runs the merge dispatched to each pool context reads ({} : the context is free)
          nextId,     \* next run id a merge writes
          wrongOrder, \* ghost: a tree merge read stale codes (C1)
          methods,    \* ghost: the methods the merges after the join used (C2)
          race,       \* ghost: the leader read or wrote worker flags while a worker ran (C3)
          wasted      \* ghost: a merge without the tree read exact codes (C4)

\* apalache-type: wpc Int -> Str
\* apalache-type: wRuns Int -> Int
\* apalache-type: wExact Int -> Bool
\* apalache-type: ovcTree Int -> Bool
\* apalache-type: nkOff Int -> Bool
\* apalache-type: wOut Int -> {exact: Bool, stale: Bool}
\* apalache-type: wUse Int -> Str
\* apalache-type: phase Str
\* apalache-type: pxType Str
\* apalache-type: leaderTree Bool
\* apalache-type: runs Int -> {st: Str, exact: Bool, stale: Bool}
\* apalache-type: poolRuns Int -> Set(Int)
\* apalache-type: nextId Int
\* apalache-type: wrongOrder Bool
\* apalache-type: methods Set(Bool)
\* apalache-type: race Bool
\* apalache-type: wasted Bool

vars == <<wpc, wRuns, wExact, ovcTree, nkOff, wOut, wUse, phase, pxType, leaderTree, runs, poolRuns, nextId,
          wrongOrder, methods, race, wasted>>
wvars == <<wpc, wRuns, wExact, ovcTree, nkOff, wOut, wUse>>
qvars == <<pxType, leaderTree, runs, poolRuns, nextId>>

NoRun == [st |-> "none", exact |-> FALSE, stale |-> FALSE]
NoOut == [exact |-> FALSE, stale |-> FALSE]

Init == /\ wpc = [w \in Workers |-> "flush"]
        /\ wRuns = [w \in Workers |-> 0]
        /\ wExact = [w \in Workers |-> FALSE]
        /\ ovcTree = [w \in Workers |-> FALSE]
        /\ nkOff = [w \in Workers |-> FALSE]
        /\ wOut = [w \in Workers |-> NoOut]
        /\ wUse = [w \in Workers |-> "none"]
        /\ phase = "in"
        /\ pxType \in {"orderby", "put"}
        /\ leaderTree = FALSE
        /\ runs = [r \in RunIds |-> NoRun]
        /\ poolRuns = [p \in Pools |-> {}]
        /\ nextId = 1
        /\ wrongOrder = FALSE
        /\ methods = {}
        /\ race = FALSE
        /\ wasted = FALSE

(* sort_inphase_sort () -> sort_run_sort () -> sort_run_flush (): one run. coded: sort_nk_run_sort () gave
   the slots codes (ovc_want, not nk_off before it); off: the run set nk_off (survey useless or n_cmp_only). *)
FlushCO(w, coded, off) ==
  /\ wpc[w] = "flush"
  /\ wRuns[w] < MaxFlush
  /\ coded => (OvcOn /\ ~nkOff[w])
  /\ wRuns' = [wRuns EXCEPT ![w] = @ + 1]
  /\ wExact' = [wExact EXCEPT ![w] = @ \/ coded]
  /\ ovcTree' = [ovcTree EXCEPT ![w] = @ \/ (coded /\ Mutant # "no_flush_flag")]
  /\ nkOff' = [nkOff EXCEPT ![w] = @ \/ off]
  /\ race' = (race \/ phase # "in")
  /\ UNCHANGED <<wpc, wOut, wUse, phase, qvars, wrongOrder, methods, wasted>>
Flush(w) == \E coded \in BOOLEAN, off \in BOOLEAN : FlushCO(w, coded, off)

(* the in-phase ends; a worker the scan gave no rows ends with no run *)
EndIn(w) ==
  /\ wpc[w] = "flush"
  /\ wpc' = [wpc EXCEPT ![w] = "merge"]
  /\ UNCHANGED <<wRuns, wExact, ovcTree, nkOff, wOut, wUse, phase, qvars, wrongOrder, methods, race, wasted>>

(* sort_listfile_internal (): tot_runs > 1 -> sort_exphase_merge (), use_tree read once at its start *)
WMerge(w) ==
  /\ wpc[w] = "merge"
  /\ LET use == OvcOn /\ (ovcTree[w] \/ nkOff[w])
         many == wRuns[w] >= 2 IN
     /\ wOut' = [wOut EXCEPT ![w] = [exact |-> wExact[w], stale |-> (many /\ ~use /\ wExact[w])]]
     /\ wUse' = [wUse EXCEPT ![w] = IF ~many THEN "none" ELSE IF use THEN "tree" ELSE "plain"]
     /\ wasted' = (wasted \/ (many /\ ~use /\ wExact[w]))
  /\ wpc' = [wpc EXCEPT ![w] = "done"]
  /\ race' = (race \/ phase # "in")
  /\ UNCHANGED <<wRuns, wExact, ovcTree, nkOff, phase, qvars, wrongOrder, methods>>

(* sort_listfile (): after SORT_WAIT_PARALLEL, the OR over px_sort_param[i].ovc_tree / nk_off, written back *)
Combine ==
  /\ phase = "in"
  /\ (Mutant = "early_combine" \/ \A w \in Workers : wpc[w] = "done")
  /\ LET comb == \E w \in Workers : ovcTree[w] \/ (nkOff[w] /\ Mutant # "no_nkoff") IN
     /\ leaderTree' = comb
     /\ ovcTree' = IF Mutant = "no_propagate" THEN ovcTree ELSE [w \in Workers |-> comb]
  /\ race' = (race \/ \E w \in Workers : wpc[w] # "done")
  /\ phase' = "joined"
  /\ UNCHANGED <<wpc, wRuns, wExact, nkOff, wOut, wUse, pxType, runs, poolRuns, nextId, wrongOrder, methods, wasted>>

(* sort_end_parallelism () -> sort_merge_queue_enqueue_initial_runs (): one result run per worker that had rows *)
Enqueue ==
  /\ phase = "joined"
  /\ \A w \in Workers : wpc[w] = "done"
  /\ runs' = [r \in RunIds |-> IF r <= N /\ wRuns[r] >= 1
                               THEN [st |-> "q", exact |-> wOut[r].exact, stale |-> wOut[r].stale]
                               ELSE runs[r]]
  /\ nextId' = N + 1
  /\ phase' = "queue"
  /\ UNCHANGED <<wvars, pxType, leaderTree, poolRuns, wrongOrder, methods, race, wasted>>

Queued == {r \in RunIds : runs[r].st = "q"}
Target == IF pxType = "orderby" THEN 1 ELSE PutTarget

InFlight == {p \in Pools : poolRuns[p] # {}}
InFlightRuns == {r \in RunIds : runs[r].st = "f"}

(* sort_merge_queue_try_dispatch () under qctx->mtx: while queue >= 2 and queue + in_flight > target, take
   k = MIN (queue, K, queue + in_flight - target + 1) runs into a free pool context (px_sort_param[pool]) *)
Dispatch(p, S) ==
  /\ phase = "queue"
  /\ poolRuns[p] = {}
  /\ Cardinality(Queued) >= 2
  /\ Cardinality(Queued) + Cardinality(InFlight) > Target
  /\ S \subseteq Queued
  /\ Cardinality(S) = Min(Min(Cardinality(Queued), K), Cardinality(Queued) + Cardinality(InFlight) - Target + 1)
  /\ runs' = [r \in RunIds |-> IF r \in S THEN [st |-> "f", exact |-> runs[r].exact, stale |-> runs[r].stale] ELSE runs[r]]
  /\ poolRuns' = [poolRuns EXCEPT ![p] = S]
  /\ UNCHANGED <<wvars, phase, pxType, leaderTree, nextId, wrongOrder, methods, race, wasted>>

(* sort_merge_nruns_queue_cb () -> sort_merge_nruns () -> sort_exphase_merge () on px_sort_param[pool] (use_tree read
   at its start), then the result enqueued and the context released under qctx->mtx *)
PoolMergeP(p) ==
  /\ phase = "queue"
  /\ poolRuns[p] # {}
  /\ nextId <= MaxRun
  /\ LET S == poolRuns[p]
         use == OvcOn /\ (ovcTree[p] \/ nkOff[p])
         anyExact == \E r \in S : runs[r].exact
         anyStale == \E r \in S : runs[r].stale IN
     /\ wrongOrder' = (wrongOrder \/ (use /\ anyStale))
     /\ wasted' = (wasted \/ (~use /\ anyExact))
     /\ methods' = methods \cup {use}
     /\ runs' = [r \in RunIds |->
                   IF r \in S THEN [st |-> "used", exact |-> runs[r].exact, stale |-> runs[r].stale]
                   ELSE IF r = nextId THEN [st |-> "q", exact |-> anyExact, stale |-> (anyStale \/ (~use /\ anyExact))]
                   ELSE runs[r]]
  /\ poolRuns' = IF Mutant = "no_release" THEN poolRuns ELSE [poolRuns EXCEPT ![p] = {}]
  /\ nextId' = nextId + 1
  /\ UNCHANGED <<wvars, phase, pxType, leaderTree, race>>
PoolMerge == \E p \in Pools : PoolMergeP(p)

(* orderby: sort_merge_queue_stage_final_run () + sort_split_last_run (): one run read by
   sort_put_result_from_tmpfile (), no merge. put: sort_put_worker_runs () merges the rest on sort_param. *)
Final ==
  /\ phase = "queue"
  /\ InFlight = {}
  /\ Cardinality(Queued) <= Target
  /\ LET use == OvcOn /\ leaderTree
         many == pxType = "put" /\ Cardinality(Queued) >= 2
         anyExact == \E r \in Queued : runs[r].exact
         anyStale == \E r \in Queued : runs[r].stale IN
     /\ wrongOrder' = (wrongOrder \/ (many /\ use /\ anyStale))
     /\ wasted' = (wasted \/ (many /\ ~use /\ anyExact))
     /\ methods' = IF many THEN methods \cup {use} ELSE methods
  /\ runs' = [r \in RunIds |-> IF r \in Queued THEN [st |-> "used", exact |-> runs[r].exact, stale |-> runs[r].stale]
                               ELSE runs[r]]
  /\ phase' = "done"
  /\ UNCHANGED <<wvars, pxType, leaderTree, poolRuns, nextId, race>>

Finished == phase = "done" /\ UNCHANGED vars

Next == \/ \E w \in Workers : Flush(w) \/ EndIn(w) \/ WMerge(w)
        \/ Combine \/ Enqueue \/ PoolMerge \/ Final
        \/ \E p \in Pools : \E S \in SUBSET Queued : Dispatch(p, S)
        \/ Finished

Spec == Init /\ [][Next]_vars
FairSpec == Spec /\ \A w \in Workers : WF_vars(EndIn(w)) /\ WF_vars(WMerge(w))
                 /\ WF_vars(Combine) /\ WF_vars(Enqueue) /\ WF_vars(Final)
                 /\ WF_vars(\E p \in Pools : \E S \in SUBSET Queued : Dispatch(p, S))
                 /\ \A p \in Pools : WF_vars(PoolMergeP(p))

\* ---- properties ----
TypeOK ==
  /\ DOMAIN wpc = Workers /\ \A w \in Workers : wpc[w] \in {"flush", "merge", "done"}
  /\ DOMAIN wRuns = Workers /\ \A w \in Workers : 0 <= wRuns[w] /\ wRuns[w] <= MaxFlush
  /\ DOMAIN wExact = Workers /\ \A w \in Workers : wExact[w] \in BOOLEAN
  /\ DOMAIN ovcTree = Workers /\ \A w \in Workers : ovcTree[w] \in BOOLEAN
  /\ DOMAIN nkOff = Workers /\ \A w \in Workers : nkOff[w] \in BOOLEAN
  /\ DOMAIN wOut = Workers /\ \A w \in Workers : wOut[w].exact \in BOOLEAN /\ wOut[w].stale \in BOOLEAN
  /\ DOMAIN wUse = Workers /\ \A w \in Workers : wUse[w] \in {"none", "tree", "plain"}
  /\ phase \in {"in", "joined", "queue", "done"}
  /\ pxType \in {"orderby", "put"}
  /\ leaderTree \in BOOLEAN
  /\ DOMAIN runs = RunIds
  /\ \A r \in RunIds : runs[r].st \in {"none", "q", "f", "used"} /\ runs[r].exact \in BOOLEAN /\ runs[r].stale \in BOOLEAN
  /\ DOMAIN poolRuns = Pools /\ \A p \in Pools : poolRuns[p] \subseteq RunIds
  /\ 1 <= nextId /\ nextId <= MaxRun + 1
  /\ methods \subseteq BOOLEAN
  /\ wrongOrder \in BOOLEAN /\ race \in BOOLEAN /\ wasted \in BOOLEAN

\* C1: no merge with the loser tree reads codes a merge without it left stale
NoWrongOrder == ~wrongOrder
\* C2: every merge after the join picks the same way
Uniform == \A a, b \in methods : a = b
\* C3: the leader reads and writes the worker flags only after every worker finished
NoRace == ~race
\* C4: a run that carries codes is merged with the tree (codes are not built for nothing)
NoWaste == ~wasted
\* C5: the sort finishes
Finishes == <>(phase = "done")

\* witnesses (each expected violated)
NotTreeInQueue == ~(TRUE \in methods)
NotMixedWorkers == ~(\E a, b \in Workers : wUse[a] = "plain" /\ wUse[b] = "tree")
NotTreeOverPlainWorker == ~(phase = "done" /\ TRUE \in methods /\ \E w \in Workers : wUse[w] = "plain")

\* ---- inductive invariant ----
InvWorker ==
  \A w \in Workers :
    /\ (wpc[w] # "done" => wOut[w] = NoOut /\ wUse[w] = "none")
    /\ (wExact[w] => OvcOn)
    /\ (wRuns[w] = 0 => (~wExact[w] /\ ~nkOff[w]))
    /\ (wUse[w] # "none" => wRuns[w] >= 2)
    /\ ((wpc[w] = "done" /\ wRuns[w] >= 2) => wUse[w] # "none")
InvFlagBeforeJoin == phase = "in" => \A w \in Workers : ovcTree[w] = wExact[w]
InvJoined == phase # "in" => \A w \in Workers : wpc[w] = "done"
InvCombined ==
  phase # "in" =>
    /\ leaderTree = (\E w \in Workers : wExact[w] \/ nkOff[w])
    /\ \A w \in Workers : ovcTree[w] = leaderTree
InvWorkerOut ==
  \A w \in Workers : wpc[w] = "done" =>
    /\ wOut[w].exact = wExact[w]
    /\ ~wOut[w].stale
    /\ (wUse[w] = "plain" => ~wExact[w])
InvRunsBefore == phase \in {"in", "joined"} => (nextId = 1 /\ \A r \in RunIds : runs[r] = NoRun)
InvPools ==
  /\ \A p \in Pools : \A r \in poolRuns[p] : runs[r].st = "f"
  /\ \A r \in RunIds : runs[r].st = "f" => \E p \in Pools : r \in poolRuns[p]
  /\ \A p, q \in Pools : p # q => poolRuns[p] \cap poolRuns[q] = {}
  /\ \A p \in Pools : poolRuns[p] # {} => Cardinality(poolRuns[p]) >= 2
  /\ phase # "queue" => \A p \in Pools : poolRuns[p] = {}
InvRunsQueue ==
  phase \in {"queue", "done"} =>
    /\ nextId >= N + 1
    /\ \A r \in RunIds : r <= N => ((runs[r].st = "none") = (wRuns[r] = 0))
    /\ \A r \in RunIds : (r <= N /\ runs[r].st # "none") => (runs[r].exact = wOut[r].exact /\ runs[r].stale = wOut[r].stale)
    /\ \A r \in RunIds : r > N => ((r < nextId) = (runs[r].st # "none"))
    /\ \A r \in RunIds : runs[r].st = "none" => runs[r] = NoRun
    /\ \A r \in RunIds : ~runs[r].stale
    /\ \A r \in RunIds : runs[r].exact => (OvcOn /\ leaderTree)
    /\ ((phase = "queue" /\ \E w \in Workers : wRuns[w] >= 1) => (Queued \cup InFlightRuns) # {})
InvMethods ==
  /\ (phase \in {"in", "joined"} => methods = {})
  /\ methods \subseteq {OvcOn /\ leaderTree}
InvGhosts == ~wrongOrder /\ ~race /\ ~wasted

IndInv ==
  /\ TypeOK
  /\ InvWorker
  /\ InvFlagBeforeJoin
  /\ InvJoined
  /\ InvCombined
  /\ InvWorkerOut
  /\ InvRunsBefore
  /\ InvPools
  /\ InvRunsQueue
  /\ InvMethods
  /\ InvGhosts

=============================================================================
