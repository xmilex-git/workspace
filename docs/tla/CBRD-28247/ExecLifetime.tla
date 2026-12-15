------------------------------ MODULE ExecLifetime ------------------------------
(* CBRD-28247: lifetime of the parallel subquery executors of one cached plan (an XASL clone) over several
   executions.

   The plan's tree: T, the statement's top block; D, a block T runs inline; Z, a derived table that holds a WITH
   clause and runs as a job of the root executor's queue; P, the body block of Z's CTE.  Y is a sibling job of Z
   that uses only the root's queue.  The root executor lands on the first block in pre-order that has two or more
   job-eligible subqueries (make_parallel_query_executor_recursively): T, or D when T has only one (rootAt).
   Z and P get child executors, which share the root's queue, wake event, interrupt and worker manager.

   A worker running job Z uses the queue's executor and Z's executor, then runs the CTE body P and uses P's
   executor.  At the job's end the job clears Z for a parallel aptr, which resets P (XASL_INITIALIZED) and deletes
   no executor.  At the end of the statement the leader clears the tree from T: a block's executor is deleted
   when the clear reaches the block; deleting the root stops the workers and waits for them.  The CTE branch of
   that clear reaches P only when P is not XASL_INITIALIZED.

   Variant
     "cur"    develop: the executors go with the clear's route (the defect: P's executor stays on the plan)
     "B"      the CTE branch also reaches an XASL_INITIALIZED part
     "A_root" deleting the root also deletes every child executor it made, through the blocks' fields
     "A_top"  the design: the top block's clear deletes the root (stop, wait), then every executor left in the
              tree, through the blocks' fields, before the clear walks the tree
   AnyRoute: the statement-end clear may skip any block below T (any route a block can take, as the user's
   decision says: "정리 경로가 어디로 돌든"); FALSE is today's routes only (the CTE gate). *)
EXTENDS Integers, FiniteSets

CONSTANTS Execs,       \* executions of the cached plan
          NW,          \* workers
          MaxFaults,   \* statements that end on an error while jobs are queued or running
          Variant,     \* "cur" | "B" | "A_root" | "A_top"
          AnyRoute,    \* BOOLEAN
          RootChoices, \* blocks the root may land on: subset of {"T", "D"}
          Mutant       \* "none" | "sweep_early" | "no_null"

\* apalache-type: Execs Int
\* apalache-type: NW Int
\* apalache-type: MaxFaults Int
\* apalache-type: Variant Str
\* apalache-type: AnyRoute Bool
\* apalache-type: RootChoices Set(Str)
\* apalache-type: Mutant Str

Nodes == {"T", "D", "Z", "P"}
Below == {"D", "Z", "P"}
Workers == 1..NW
MaxId == 3 * Execs
Ids == 1..MaxId
NoId == 0
Jobs == {"Z", "Y"}
LeaderPcs == {"build", "run", "endTop", "stop", "free", "sweep", "vT", "vD", "vZ", "vP", "done", "fin"}

VARIABLES rootAt,      \* the block the root lands on (fixed for the plan)
          px,          \* block -> its px_executor (NoId: NULL)
          alive,       \* executor -> allocated
          freed,       \* executor -> deleted once
          rootOf,      \* executor -> the root it shares the queue and workers with
          isRoot,      \* executor -> is a root
          nextId,
          k,           \* the execution
          lpc,         \* the leader's step
          root,        \* this execution's root (NoId: none was made)
          target,      \* the root the leader is deleting (stop, free)
          ret,         \* the leader's step after the root's deletion
          stopped,     \* the root's workers were stopped
          skip,        \* blocks this statement's clear does not reach (AnyRoute)
          statusP,     \* "INIT" | "SUCCESS": P's XASL status
          job,         \* job -> "idle" | "queued" | "running" | "done" | "dropped"
          wpc,         \* worker -> "idle" | "z1" | "z2" | "y1"
          holds,       \* worker -> executors it is using
          faults,
          uaf,         \* ghost: an executor was used or deleted while freed or held, or used after its root went
          dbl,         \* ghost: an executor was deleted twice
          sawOld,      \* ghost: an execution started with an executor on a block
          cteRun2,     \* ghost: the CTE body ran in a job of a later execution
          errRunning,  \* ghost: a statement ended on an error while a worker ran a job
          skipSeen     \* ghost: a statement ended with a block its clear did not reach

\* apalache-type: rootAt Str
\* apalache-type: px Str -> Int
\* apalache-type: alive Int -> Bool
\* apalache-type: freed Int -> Bool
\* apalache-type: rootOf Int -> Int
\* apalache-type: isRoot Int -> Bool
\* apalache-type: nextId Int
\* apalache-type: k Int
\* apalache-type: lpc Str
\* apalache-type: root Int
\* apalache-type: target Int
\* apalache-type: ret Str
\* apalache-type: stopped Bool
\* apalache-type: skip Set(Str)
\* apalache-type: statusP Str
\* apalache-type: job Str -> Str
\* apalache-type: wpc Int -> Str
\* apalache-type: holds Int -> Set(Int)
\* apalache-type: faults Int
\* apalache-type: uaf Bool
\* apalache-type: dbl Bool
\* apalache-type: sawOld Bool
\* apalache-type: cteRun2 Bool
\* apalache-type: errRunning Bool
\* apalache-type: skipSeen Bool

vars == <<rootAt, px, alive, freed, rootOf, isRoot, nextId, k, lpc, root, target, ret, stopped, skip, statusP,
          job, wpc, holds, faults, uaf, dbl, sawOld, cteRun2, errRunning, skipSeen>>
\* @type: <<Bool, Bool, Bool, Bool, Bool, Bool>>;
ghosts == <<uaf, dbl, sawOld, cteRun2, errRunning, skipSeen>>

ExecNodes == {rootAt, "Z", "P"}

Init ==
  /\ rootAt \in RootChoices
  /\ px = [n \in Nodes |-> NoId]
  /\ alive = [i \in Ids |-> FALSE]
  /\ freed = [i \in Ids |-> FALSE]
  /\ rootOf = [i \in Ids |-> NoId]
  /\ isRoot = [i \in Ids |-> FALSE]
  /\ nextId = 1
  /\ k = 1
  /\ lpc = "build"
  /\ root = NoId
  /\ target = NoId
  /\ ret = "vD"
  /\ stopped = FALSE
  /\ skip = {}
  /\ statusP = "INIT"
  /\ job = [j \in Jobs |-> "idle"]
  /\ wpc = [w \in Workers |-> "idle"]
  /\ holds = [w \in Workers |-> {}]
  /\ faults = 0
  /\ uaf = FALSE /\ dbl = FALSE /\ sawOld = FALSE /\ cteRun2 = FALSE /\ errRunning = FALSE /\ skipSeen = FALSE

(* ---------------- the leader ---------------- *)

\* make_parallel_query_executor_recursively () at the top block (query_executor.c:26679): only when T has no
\* executor; a block whose px_executor is not NULL keeps it (px_query_executor.cpp:393); the first new one in
\* pre-order is the root
IsNew(n) == px[n] = NoId
B01(n) == IF IsNew(n) THEN 1 ELSE 0
NewId(n) == IF n = rootAt THEN nextId
            ELSE IF n = "Z" THEN nextId + B01(rootAt)
            ELSE nextId + B01(rootAt) + B01("Z")
NoBuild == (rootAt = "T" /\ px["T"] # NoId) \/ (~IsNew(rootAt) /\ ~IsNew("Z") /\ ~IsNew("P"))
RootNode == IF IsNew(rootAt) THEN rootAt ELSE IF IsNew("Z") THEN "Z" ELSE "P"
MadeNow(i) == ~NoBuild /\ \E n \in ExecNodes : IsNew(n) /\ NewId(n) = i

Build ==
  /\ lpc = "build"
  /\ \A w \in Workers : wpc[w] = "idle"
  /\ sawOld' = (sawOld \/ \E n \in Nodes : px[n] # NoId)
  /\ px' = [n \in Nodes |-> IF ~NoBuild /\ n \in ExecNodes /\ IsNew(n) THEN NewId(n) ELSE px[n]]
  /\ alive' = [i \in Ids |-> alive[i] \/ MadeNow(i)]
  /\ rootOf' = [i \in Ids |-> IF MadeNow(i) THEN NewId(RootNode) ELSE rootOf[i]]
  /\ isRoot' = [i \in Ids |-> IF MadeNow(i) THEN i = NewId(RootNode) ELSE isRoot[i]]
  /\ nextId' = IF NoBuild THEN nextId ELSE nextId + B01(rootAt) + B01("Z") + B01("P")
  /\ root' = IF NoBuild THEN NoId ELSE NewId(RootNode)
  /\ job' = [j \in Jobs |-> "queued"]
  /\ stopped' = FALSE
  /\ skip' = {}
  /\ lpc' = "run"
  /\ UNCHANGED <<rootAt, freed, k, target, ret, statusP, wpc, holds, faults, uaf, dbl, cteRun2, errRunning,
                 skipSeen>>

\* run_jobs () returned: every job ended
RunEnd ==
  /\ lpc = "run"
  /\ \A j \in Jobs : job[j] = "done"
  /\ lpc' = "endTop"
  /\ UNCHANGED <<rootAt, px, alive, freed, rootOf, isRoot, nextId, k, root, target, ret, stopped, skip, statusP,
                 job, wpc, holds, faults, ghosts>>

\* an error ends the statement while jobs are queued or running (GOTO_EXIT_ON_ERROR, then
\* qexec_clear_xasl () at query_executor.c:28111)
ErrEnd ==
  /\ lpc = "run"
  /\ faults < MaxFaults
  /\ \E j \in Jobs : job[j] # "done"
  /\ faults' = faults + 1
  /\ errRunning' = (errRunning \/ \E w \in Workers : wpc[w] # "idle")
  /\ lpc' = "endTop"
  /\ UNCHANGED <<rootAt, px, alive, freed, rootOf, isRoot, nextId, k, root, target, ret, stopped, skip, statusP,
                 job, wpc, holds, uaf, dbl, sawOld, cteRun2, skipSeen>>

\* deleting a set of executors
DelGhosts(S) ==
  \* dead-ok: `DelGhosts`'s body; an operator with primed variables: TLC counts it at its call sites (`FreeRoot`, `Sweep`, `Visit`)...
  /\ dbl' = (dbl \/ \E i \in S : freed[i])
  /\ uaf' = (uaf \/ \E w \in Workers : holds[w] \cap S # {})
  /\ freed' = [i \in Ids |-> freed[i] \/ i \in S]
  /\ alive' = [i \in Ids |-> alive[i] /\ i \notin S]

\* qexec_clear_xasl () of T starts; the route of this clear is chosen (AnyRoute)
EndTop ==
  /\ lpc = "endTop"
  /\ skip' \in (IF AnyRoute THEN SUBSET Below ELSE {{}})
  /\ IF Variant = "A_top"
       \* dead-ok: `EndTop`'s A_top branch
       THEN /\ lpc' = IF Mutant = "sweep_early" THEN "sweep" ELSE "stop"
            /\ target' = root
            /\ ret' = "sweep"
       ELSE /\ lpc' = "vT"
            /\ UNCHANGED <<target, ret>>
  /\ UNCHANGED <<rootAt, px, alive, freed, rootOf, isRoot, nextId, k, root, stopped, statusP, job, wpc, holds,
                 faults, ghosts>>

\* ~query_executor () of a root, first half: the workers stop and no queued job starts
Stop ==
  /\ lpc = "stop"
  /\ stopped' = TRUE
  /\ job' = [j \in Jobs |-> IF job[j] = "queued" THEN "dropped" ELSE job[j]]
  /\ lpc' = "free"
  /\ UNCHANGED <<rootAt, px, alive, freed, rootOf, isRoot, nextId, k, root, target, ret, skip, statusP, wpc,
                 holds, faults, ghosts>>

\* second half: release_workers () waits until no task runs (wait_workers ()), then the root goes; its field is
\* NULLed.  A_root also deletes every executor that names this root, through the blocks' fields.
RootKids == {px[n] : n \in {m \in Nodes : px[m] # NoId /\ rootOf[px[m]] = target}}
FreeRoot ==
  /\ lpc = "free"
  /\ \A w \in Workers : wpc[w] = "idle"
  /\ LET S == IF Variant = "A_root" THEN RootKids \cup {target} ELSE {target}
     IN /\ DelGhosts(S)
        /\ px' = [n \in Nodes |-> IF px[n] \in S THEN NoId ELSE px[n]]
  /\ lpc' = IF Mutant = "sweep_early" THEN "vT" ELSE ret
  /\ UNCHANGED <<rootAt, rootOf, isRoot, nextId, k, root, target, ret, stopped, skip, statusP, job, wpc, holds,
                 faults, sawOld, cteRun2, errRunning, skipSeen>>

\* A_top: every executor left in the tree goes, through the blocks' fields (Mutant "no_null": the fields stay)
\* the root's field is already NULL here, except under Mutant "sweep_early", which leaves the root to Stop and FreeRoot
Left == {px[n] : n \in {m \in Nodes : px[m] # NoId /\ px[m] # root}}
Sweep ==
  /\ lpc = "sweep"
  /\ DelGhosts(Left)
  \* dead-ok: `ExecLifetime.tla:232`, `ExecLifetime.tla:233`, `ExecLifetime.tla:234`, `ExecLifetime.tla:235`, `ExecLifetime.tla:236...
  /\ px' = IF Mutant = "no_null" THEN px ELSE [n \in Nodes |-> NoId]
  /\ lpc' = IF Mutant = "sweep_early" THEN "stop" ELSE "vT"
  /\ target' = IF Mutant = "sweep_early" THEN root ELSE target
  /\ ret' = IF Mutant = "sweep_early" THEN "vT" ELSE ret
  /\ UNCHANGED <<rootAt, rootOf, isRoot, nextId, k, root, stopped, skip, statusP, job, wpc, holds, faults,
                 sawOld, cteRun2, errRunning, skipSeen>>

\* the clear reaches block n (T always; the CTE branch reaches P only when P is not XASL_INITIALIZED,
\* query_executor.c:3195, or always under Variant "B"); query_executor.c:2833 deletes the block's executor:
\* a root through Stop and FreeRoot, a child at once
Reaches(n) == n = "T" \/ (n \notin skip /\ (n # "P" \/ Variant = "B" \/ statusP # "INIT"))
PcOf(n) == IF n = "T" THEN "vT" ELSE IF n = "D" THEN "vD" ELSE IF n = "Z" THEN "vZ" ELSE "vP"
NextOf(n) == IF n = "T" THEN "vD" ELSE IF n = "D" THEN "vZ" ELSE IF n = "Z" THEN "vP" ELSE "done"
Visit(n) ==
  /\ lpc = PcOf(n)
  /\ IF Reaches(n) /\ px[n] # NoId
       THEN IF isRoot[px[n]] /\ ~freed[px[n]]
              \* dead-ok: under A_top the sweep has NULLed every field before the walk (C4 at `vT`); fired by `mutant-no-null` and the other va...
              THEN /\ lpc' = "stop"
                   /\ target' = px[n]
                   /\ ret' = NextOf(n)
                   /\ UNCHANGED <<px, alive, freed, uaf, dbl>>
              ELSE /\ DelGhosts({px[n]})
                   \* dead-ok: under A_top the sweep has NULLed every field before the walk (C4 at `vT`); fired by `mutant-no-null` and the other va...
                   /\ px' = [px EXCEPT ![n] = NoId]
                   /\ lpc' = NextOf(n)
                   /\ UNCHANGED <<target, ret>>
       ELSE /\ lpc' = NextOf(n)
            /\ UNCHANGED <<px, alive, freed, uaf, dbl, target, ret>>
  /\ UNCHANGED <<rootAt, rootOf, isRoot, nextId, k, root, stopped, skip, statusP, job, wpc, holds, faults,
                 sawOld, cteRun2, errRunning, skipSeen>>

\* the statement ended; the next execution of the same plan starts
Done ==
  /\ lpc = "done"
  /\ skipSeen' = (skipSeen \/ skip # {})
  /\ k' = k + 1
  /\ lpc' = IF k < Execs THEN "build" ELSE "fin"
  /\ UNCHANGED <<rootAt, px, alive, freed, rootOf, isRoot, nextId, root, target, ret, stopped, skip, statusP,
                 job, wpc, holds, faults, uaf, dbl, sawOld, cteRun2, errRunning>>

(* ---------------- the workers ---------------- *)

\* using executors: each must be allocated and so must its root
Use(w, S) ==
  /\ uaf' = (uaf \/ \E i \in S : ~alive[i] \/ ~alive[rootOf[i]])
  /\ holds' = [holds EXCEPT ![w] = holds[w] \cup S]

NonNull(S) == S \ {NoId}

\* a worker takes job Z from the queue of the executor on rootAt and runs Z's block with Z's executor
ZStart(w) ==
  /\ wpc[w] = "idle"
  /\ job["Z"] = "queued"
  /\ ~stopped
  /\ job' = [job EXCEPT !["Z"] = "running"]
  /\ wpc' = [wpc EXCEPT ![w] = "z1"]
  /\ Use(w, NonNull({px[rootAt], px["Z"]}))
  /\ UNCHANGED <<rootAt, px, alive, freed, rootOf, isRoot, nextId, k, lpc, root, target, ret, stopped, skip,
                 statusP, faults, dbl, sawOld, cteRun2, errRunning, skipSeen>>

\* qexec_execute_ctes_first () runs P inside the job; P's block uses P's executor (run_jobs)
ZCte(w) ==
  /\ wpc[w] = "z1"
  /\ wpc' = [wpc EXCEPT ![w] = "z2"]
  /\ statusP' = "SUCCESS"
  /\ cteRun2' = (cteRun2 \/ (k >= 2 /\ px["P"] # NoId))
  /\ Use(w, NonNull({px["P"]}))
  /\ UNCHANGED <<rootAt, px, alive, freed, rootOf, isRoot, nextId, k, lpc, root, target, ret, stopped, skip,
                 job, faults, dbl, sawOld, errRunning, skipSeen>>

\* the job ends: qexec_clear_xasl_for_parallel_aptr () of Z resets P (XASL_INITIALIZED), deletes no executor
ZEnd(w) ==
  /\ wpc[w] = "z2"
  /\ wpc' = [wpc EXCEPT ![w] = "idle"]
  /\ holds' = [holds EXCEPT ![w] = {}]
  /\ statusP' = "INIT"
  /\ job' = [job EXCEPT !["Z"] = "done"]
  /\ UNCHANGED <<rootAt, px, alive, freed, rootOf, isRoot, nextId, k, lpc, root, target, ret, stopped, skip,
                 faults, ghosts>>

YStart(w) ==
  /\ wpc[w] = "idle"
  /\ job["Y"] = "queued"
  /\ ~stopped
  /\ job' = [job EXCEPT !["Y"] = "running"]
  /\ wpc' = [wpc EXCEPT ![w] = "y1"]
  /\ Use(w, NonNull({px[rootAt]}))
  /\ UNCHANGED <<rootAt, px, alive, freed, rootOf, isRoot, nextId, k, lpc, root, target, ret, stopped, skip,
                 statusP, faults, dbl, sawOld, cteRun2, errRunning, skipSeen>>

YEnd(w) ==
  /\ wpc[w] = "y1"
  /\ wpc' = [wpc EXCEPT ![w] = "idle"]
  /\ holds' = [holds EXCEPT ![w] = {}]
  /\ job' = [job EXCEPT !["Y"] = "done"]
  /\ UNCHANGED <<rootAt, px, alive, freed, rootOf, isRoot, nextId, k, lpc, root, target, ret, stopped, skip,
                 statusP, faults, ghosts>>

Fin ==
  /\ lpc = "fin"
  /\ UNCHANGED vars

Next ==
  \/ Build \/ RunEnd \/ ErrEnd \/ EndTop \/ Stop \/ FreeRoot \/ Sweep
  \/ Visit("T") \/ Visit("D") \/ Visit("Z") \/ Visit("P") \/ Done
  \/ \E w \in Workers : ZStart(w) \/ ZCte(w) \/ ZEnd(w) \/ YStart(w) \/ YEnd(w)
  \/ Fin

Spec == Init /\ [][Next]_vars

(* ---------------- properties ---------------- *)

TypeOK ==
  /\ rootAt \in {"T", "D"}
  /\ px \in [Nodes -> 0..MaxId]
  /\ alive \in [Ids -> BOOLEAN] /\ freed \in [Ids -> BOOLEAN]
  /\ rootOf \in [Ids -> 0..MaxId] /\ isRoot \in [Ids -> BOOLEAN]
  /\ nextId \in 1..(MaxId + 1) /\ k \in 1..(Execs + 1)
  /\ lpc \in LeaderPcs /\ root \in 0..MaxId /\ target \in 0..MaxId
  /\ ret \in {"vT", "vD", "vZ", "vP", "done", "sweep"}
  /\ stopped \in BOOLEAN /\ skip \subseteq Below /\ statusP \in {"INIT", "SUCCESS"}
  /\ job \in [Jobs -> {"idle", "queued", "running", "done", "dropped"}]
  /\ wpc \in [Workers -> {"idle", "z1", "z2", "y1"}]
  /\ holds \in [Workers -> SUBSET Ids]
  /\ faults \in 0..MaxFaults

\* C1: no executor is used or deleted while it is freed, held by a worker, or its root is gone
NoUseAfterFree == ~uaf
\* C2: no executor is deleted twice
NoDoubleDelete == ~dbl
\* C3: an execution of the plan never finds an executor of an earlier execution on a block
NoOldExecutor == ~sawOld
\* C4: when a statement ends, no block holds an executor and none is allocated, whatever route the clear took
NoneLeftAtEnd == lpc = "done" => (\A n \in Nodes : px[n] = NoId) /\ (\A i \in Ids : ~alive[i])

\* witnesses (expected violated)
NotCte2 == ~cteRun2
NotErrRunning == ~errRunning
NotSkipEnd == ~skipSeen

(* ---------------- inductive invariant (Variant "A_top", Mutant "none") ---------------- *)

Busy(w) == wpc[w] # "idle"
AfterSweep == lpc \in {"vT", "vD", "vZ", "vP", "done", "fin", "build"}

AliveNotFreed == \A i \in Ids : ~(alive[i] /\ freed[i])
JobsPhase == lpc \notin {"build", "fin"} => \A j \in Jobs : job[j] # "idle"
IdsBelowNext == \A i \in Ids : (alive[i] \/ freed[i]) => i < nextId
FieldsAlive == \A n \in Nodes : px[n] # NoId => alive[px[n]] /\ px[n] < nextId
AliveOnField == \A i \in Ids : alive[i] => \E n \in Nodes : px[n] = i
FieldsDistinct == \A m, n \in Nodes : m # n /\ px[m] # NoId => px[m] # px[n]
\* every allocated executor belongs to this execution's root; the root is allocated, except between FreeRoot and
\* Sweep, when only its children are
RootsShape ==
  /\ \A i \in Ids : alive[i] => rootOf[i] = root /\ root \in Ids
  /\ root \in Ids => isRoot[root]
  /\ \A i \in Ids : alive[i] /\ isRoot[i] => i = root
  /\ lpc \in {"run", "endTop", "stop", "free"} =>
        \A i \in Ids : alive[i] => alive[root]
  /\ \A n \in Nodes : n \notin {rootAt, "Z", "P"} => px[n] = NoId
HeldAlive == \A w \in Workers : \A i \in holds[w] : alive[i] /\ alive[rootOf[i]]
IdleHoldsNothing == \A w \in Workers : ~Busy(w) => holds[w] = {}
JobsMatchWorkers ==
  /\ \A w \in Workers : wpc[w] \in {"z1", "z2"} => job["Z"] = "running"
  /\ \A w \in Workers : wpc[w] = "y1" => job["Y"] = "running"
  /\ job["Z"] = "running" => \E w \in Workers : wpc[w] \in {"z1", "z2"}
  /\ job["Y"] = "running" => \E w \in Workers : wpc[w] = "y1"
  /\ \A v, w \in Workers : v # w /\ wpc[v] \in {"z1", "z2"} => wpc[w] \notin {"z1", "z2"}
  /\ \A v, w \in Workers : v # w /\ wpc[v] = "y1" => wpc[w] # "y1"
  /\ statusP = "SUCCESS" => \E w \in Workers : wpc[w] = "z2"
  /\ (lpc = "build" \/ lpc = "fin") => \A w \in Workers : ~Busy(w)
StoppedPhase ==
  /\ lpc \in {"free", "sweep", "vT", "vD", "vZ", "vP", "done"} => stopped /\ \A j \in Jobs : job[j] # "queued"
  /\ lpc \in {"run", "endTop", "stop"} => ~stopped
  /\ lpc \in {"build", "fin"} => \A j \in Jobs : job[j] # "queued"
  /\ lpc \in {"run", "endTop", "stop", "free", "sweep"} => root \in Ids /\ isRoot[root]
  /\ lpc \in {"run", "endTop", "stop", "free"} => px[rootAt] = root /\ alive[root]
  /\ lpc \in {"stop", "free"} => target = root /\ ret = "sweep"
EmptyAfterSweep == AfterSweep => (\A n \in Nodes : px[n] = NoId) /\ (\A i \in Ids : ~alive[i])
                                 /\ (lpc # "build" => \A w \in Workers : ~Busy(w))
SweepPhase == lpc = "sweep" => ~alive[root] /\ (\A w \in Workers : ~Busy(w))
BuildPhase ==
  /\ lpc = "build" => nextId <= 3 * (k - 1) + 1
  /\ lpc \in {"run", "endTop", "stop", "free", "sweep"} => nextId <= 3 * k + 1
  /\ AfterSweep /\ lpc # "build" => nextId <= 3 * k + 1
  /\ lpc = "fin" => k = Execs + 1
  /\ lpc # "fin" => k <= Execs
IndInv ==
  /\ TypeOK
  /\ NoUseAfterFree
  /\ NoDoubleDelete
  /\ NoOldExecutor
  /\ NoneLeftAtEnd
  /\ IdsBelowNext
  /\ AliveNotFreed
  /\ JobsPhase
  /\ FieldsAlive
  /\ AliveOnField
  /\ FieldsDistinct
  /\ RootsShape
  /\ HeldAlive
  /\ IdleHoldsNothing
  /\ JobsMatchWorkers
  /\ StoppedPhase
  /\ EmptyAfterSweep
  /\ SweepPhase
  /\ BuildPhase
=============================================================================
