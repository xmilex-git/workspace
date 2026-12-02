---------------------------- MODULE PxScanCteClone ----------------------------
(* The workers of a parallel scan against the CTE results their clones read (PR #8440 review,
   fix 12bc28cd08, 2026-11-25). Extends the order of docs/tla/px-subquery-join/PxCteFirst.tla,
   whose C7 (every CTE ends before an aptr that reads it starts) is taken here as the leader's
   order "cte" before "cap": the leader runs the CTE in its own XASL clone, then opens the
   parallel scan. Each worker takes an XASL clone from the cache's pool (task::clone_xasl), may
   run again a subquery of the scan's predicate that reads the CTE, and returns the clone to the
   pool after clearing it (task::finalize). Clones are the shared state across executions of one
   cached plan; lists are named by the clone whose XASL holds the list descriptor. *)
EXTENDS Naturals, FiniteSets

CONSTANTS NC, NW, NE, Mutant

\* apalache-type: NC Int
\* apalache-type: NW Int
\* apalache-type: NE Int
\* apalache-type: Mutant Str
\* apalache-type: e Int
\* apalache-type: lpc Str
\* apalache-type: lc Int
\* apalache-type: pool Set(Int)
\* apalache-type: cteSt Int -> Str
\* apalache-type: names Int -> Int
\* apalache-type: lst Int -> Str
\* apalache-type: cap Int
\* apalache-type: wpc Int -> Str
\* apalache-type: wc Int -> Int
\* apalache-type: saved Int -> Int
\* apalache-type: savedSt Int -> Str
\* apalache-type: cteRuns Int
\* apalache-type: bad Bool
\* apalache-type: foreign Bool

VARIABLES e, lpc, lc, pool, cteSt, names, lst, cap, wpc, wc, saved, savedSt, cteRuns, bad, foreign

vars == <<e, lpc, lc, pool, cteSt, names, lst, cap, wpc, wc, saved, savedSt, cteRuns, bad, foreign>>

C == 1..NC                          \* XASL clones of the cached plan
W == 1..NW                          \* the workers of the leader's parallel scan

(* Mutants (each re-enables one wrong step the claims depend on):
     none            : the fix
     head            : PR head 351a5892: no capture, no bind; a worker reads its clone's copy
     no_unbind       : bind, but finalize clears and retires the clone still naming the leader's list
     status_kept     : unbind gives the list back but leaves the clone's CTE status at XASL_SUCCESS
     capture_early   : capture without the XASL_SUCCESS check, and the scan opened before the CTE
                       ran (both protections removed, P74: the order of PxCteFirst C7 is the second)
     worker_runs_cte : the worker runs the CTE in its clone instead of reading the leader's result *)
Bind == Mutant \notin {"head", "worker_runs_cte"}

\* the leader's steps per execution, in order
NextPc(p) == IF Mutant = "capture_early"
             THEN IF p = "take" THEN "cap" ELSE IF p = "cap" THEN "cte" ELSE IF p = "cte" THEN "join"
                  ELSE IF p = "join" THEN "use" ELSE IF p = "use" THEN "clear" ELSE "take"
             ELSE IF p = "take" THEN "cte" ELSE IF p = "cte" THEN "cap" ELSE IF p = "cap" THEN "join"
                  ELSE IF p = "join" THEN "use" ELSE IF p = "use" THEN "clear" ELSE "take"

\* the workers run once the scan is open: after the capture
ScanOpen == IF Mutant = "capture_early" THEN lpc \in {"cte", "join"} ELSE lpc = "join"

Init == /\ e = 1 /\ lpc = "take" /\ lc = 0 /\ pool = C
        /\ cteSt = [c \in C |-> "init"] /\ names = [c \in C |-> c] /\ lst = [c \in C |-> "empty"]
        /\ cap = 0 /\ wpc = [w \in W |-> "idle"] /\ wc = [w \in W |-> 0]
        /\ saved = [w \in W |-> 0] /\ savedSt = [w \in W |-> "init"]
        /\ cteRuns = 0 /\ bad = FALSE /\ foreign = FALSE

\* qmgr_process_query: the leader's clone from the pool (xcache_find_xasl_id_for_execute)
LTake == /\ lpc = "take" /\ e <= NE
         /\ \E c \in pool : lc' = c /\ pool' = pool \ {c}
         /\ lpc' = NextPc(lpc) /\ cap' = 0 /\ cteRuns' = 0
         /\ wpc' = [w \in W |-> "idle"] /\ wc' = [w \in W |-> 0]
         /\ saved' = [w \in W |-> 0] /\ savedSt' = [w \in W |-> "init"]
         /\ UNCHANGED <<e, cteSt, names, lst, bad, foreign>>

\* qexec_execute_ctes_first -> qexec_execute_cte: once; a CTE already XASL_SUCCESS returns at once
LCte == /\ lpc = "cte"
        /\ IF cteSt[lc] = "done" THEN UNCHANGED <<cteSt, lst, cteRuns>>
           ELSE /\ lst' = [lst EXCEPT ![names[lc]] = "full"] /\ cteSt' = [cteSt EXCEPT ![lc] = "done"]
                /\ cteRuns' = cteRuns + 1
        /\ lpc' = NextPc(lpc)
        /\ UNCHANGED <<e, lc, pool, names, cap, wpc, wc, saved, savedSt, bad, foreign>>

\* manager::next, first call: pre_execution_info::capture_cte_lists
LCap == /\ lpc = "cap"
        /\ cap' = IF ~Bind THEN 0
                  ELSE IF Mutant = "capture_early" \/ cteSt[lc] = "done" THEN names[lc] ELSE 0
        /\ lpc' = NextPc(lpc)
        /\ UNCHANGED <<e, lc, pool, cteSt, names, lst, wpc, wc, saved, savedSt, cteRuns, bad, foreign>>

\* the scan ends when every worker ended (the leader waits for its workers); its
\* pre_execution_info and its tasks go with it
LJoin == /\ lpc = "join" /\ \A w \in W : wpc[w] = "done"
         /\ lpc' = NextPc(lpc) /\ cap' = 0 /\ wpc' = [w \in W |-> "idle"]
         /\ UNCHANGED <<e, lc, pool, cteSt, names, lst, wc, saved, savedSt, cteRuns, bad, foreign>>

\* the leader's own readers of the CTE after the scan (a hash join build, the outer SELECT)
LUse == /\ lpc = "use"
        /\ bad' = (bad \/ lst[names[lc]] # "full")
        /\ lpc' = NextPc(lpc)
        /\ UNCHANGED <<e, lc, pool, cteSt, names, lst, cap, wpc, wc, saved, savedSt, cteRuns, foreign>>

\* end of query: qexec_clear_xasl of the whole tree, then xcache_retire_clone
LClear == /\ lpc = "clear"
          /\ lst' = [lst EXCEPT ![names[lc]] = "empty"]
          /\ cteSt' = [cteSt EXCEPT ![lc] = "init"]
          /\ pool' = pool \cup {lc} /\ lc' = 0
          /\ e' = e + 1 /\ lpc' = NextPc(lpc)
          /\ UNCHANGED <<names, cap, wpc, wc, saved, savedSt, cteRuns, bad, foreign>>

\* task::clone_xasl: a clone from the pool, or a failure before any clone (wc stays 0)
WClone(w) == /\ ScanOpen /\ wpc[w] = "idle"
             /\ \/ \E c \in pool : wc' = [wc EXCEPT ![w] = c] /\ pool' = pool \ {c}
                                  /\ wpc' = [wpc EXCEPT ![w] = "cl"]
                \/ wpc' = [wpc EXCEPT ![w] = "fin"] /\ UNCHANGED <<wc, pool>>
             /\ UNCHANGED <<e, lpc, lc, cteSt, names, lst, cap, saved, savedSt, cteRuns, bad, foreign>>

\* task::bind_cte_lists (after the precomputed values): the clone's CTE names the leader's list
WBind(w) == /\ wpc[w] = "cl"
            /\ LET c == wc[w] IN
               IF Mutant = "worker_runs_cte"
               THEN /\ lst' = [lst EXCEPT ![names[c]] = "full"] /\ cteSt' = [cteSt EXCEPT ![c] = "done"]
                    /\ cteRuns' = cteRuns + 1 /\ UNCHANGED <<names, saved, savedSt>>
               ELSE IF Bind /\ cap # 0
               THEN /\ saved' = [saved EXCEPT ![w] = names[c]] /\ savedSt' = [savedSt EXCEPT ![w] = cteSt[c]]
                    /\ names' = [names EXCEPT ![c] = cap] /\ cteSt' = [cteSt EXCEPT ![c] = "done"]
                    /\ UNCHANGED <<lst, cteRuns>>
               ELSE UNCHANGED <<lst, cteSt, names, saved, savedSt, cteRuns>>
            /\ wpc' = [wpc EXCEPT ![w] = "bd"]
            /\ UNCHANGED <<e, lpc, lc, pool, cap, wc, bad, foreign>>

\* a predicate subquery the worker runs again reads the list its clone's CTE names
WRead(w) == /\ wpc[w] = "bd"
            /\ bad' = (bad \/ lst[names[wc[w]]] # "full")
            /\ wpc' = [wpc EXCEPT ![w] = "fin"]
            /\ UNCHANGED <<e, lpc, lc, pool, cteSt, names, lst, cap, wc, saved, savedSt, cteRuns, foreign>>

\* an error or an interrupt before the read: initialize () returns, finalize () still runs
WFail(w) == /\ wpc[w] \in {"cl", "bd"}
            /\ wpc' = [wpc EXCEPT ![w] = "fin"]
            /\ UNCHANGED <<e, lpc, lc, pool, cteSt, names, lst, cap, wc, saved, savedSt, cteRuns, bad, foreign>>

(* task::finalize: unbind_cte_lists, then qexec_clear_xasl of the clone, which may reach the CTE
   (through a regu var's subquery and its list spec) and destroy the list it names, then
   xcache_retire_clone *)
WFin(w) == /\ wpc[w] = "fin"
           /\ IF wc[w] = 0
              THEN UNCHANGED <<pool, cteSt, names, lst, foreign, saved>>
              ELSE LET c == wc[w]
                       bound == saved[w] # 0
                       n1 == IF bound /\ Mutant # "no_unbind" THEN saved[w] ELSE names[c]
                       s1 == IF bound /\ Mutant \notin {"no_unbind", "status_kept"} THEN savedSt[w] ELSE cteSt[c]
                   IN /\ names' = [names EXCEPT ![c] = n1]
                      /\ \E reach \in BOOLEAN :
                           IF reach
                           THEN /\ lst' = [lst EXCEPT ![n1] = "empty"]
                                /\ cteSt' = [cteSt EXCEPT ![c] = "init"]
                                /\ foreign' = (foreign \/ n1 # c)
                           ELSE /\ cteSt' = [cteSt EXCEPT ![c] = s1] /\ UNCHANGED <<lst, foreign>>
                      /\ pool' = pool \cup {c}
                      /\ saved' = [saved EXCEPT ![w] = 0]
           /\ wpc' = [wpc EXCEPT ![w] = "done"] /\ wc' = [wc EXCEPT ![w] = 0]
           /\ UNCHANGED <<e, lpc, lc, cap, savedSt, cteRuns, bad>>

Done == lpc = "take" /\ e > NE /\ UNCHANGED vars

Next == \/ LTake \/ LCte \/ LCap \/ LJoin \/ LUse \/ LClear
        \/ \E w \in W : WClone(w) \/ WBind(w) \/ WRead(w) \/ WFail(w) \/ WFin(w)
        \/ Done

Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
Pcs == {"take", "cte", "cap", "join", "use", "clear"}
WPcs == {"idle", "cl", "bd", "fin", "done"}

TypeOK == /\ e \in 1..(NE + 1) /\ lpc \in Pcs /\ lc \in 0..NC /\ pool \subseteq C
          /\ cteSt \in [C -> {"init", "done"}] /\ names \in [C -> C] /\ lst \in [C -> {"empty", "full"}]
          /\ cap \in 0..NC /\ wpc \in [W -> WPcs] /\ wc \in [W -> 0..NC]
          /\ saved \in [W -> 0..NC] /\ savedSt \in [W -> {"init", "done"}]
          /\ cteRuns \in 0..(NW + 1) /\ bad \in BOOLEAN /\ foreign \in BOOLEAN

\* C1: every reader of the CTE, a worker's subquery or the leader's, reads its whole result
NoWrongRead == ~bad

\* C2: no worker destroys a list its own clone does not hold
NoForeignDestroy == ~foreign

\* C3: a clone back in the pool names its own list, empty, and its CTE has not run
PoolClean == \A c \in pool : names[c] = c /\ cteSt[c] = "init" /\ lst[c] = "empty"

\* C4: one execution runs the CTE once
CteOnce == cteRuns <= 1

\* witnesses
NotWorkerRead == ~(\E w \in W : wpc[w] = "fin" /\ saved[w] # 0 /\ lst[cap] = "full" /\ ~bad)
NotFailAfterBind == ~(\E w \in W : wpc[w] = "fin" /\ saved[w] # 0 /\ names[wc[w]] = cap /\ e = 1
                                    /\ \A v \in W : wpc[v] # "bd")
NotReuseWorkerClone == ~(e = 2 /\ lpc = "cte" /\ lc # 1)

-----------------------------------------------------------------------------
\* the inductive invariant of the fix (Mutant "none")
Owned == \A c \in C : (IF c \in pool THEN 1 ELSE 0) + (IF c = lc THEN 1 ELSE 0)
                       + Cardinality({w \in W : wc[w] = c}) = 1
LeaderClean == lpc = "take" => lc = 0 /\ \A w \in W : wc[w] = 0
LeaderHeld == lpc # "take" => lc \in C /\ names[lc] = lc
LeaderRan == lpc \in {"cap", "join", "use", "clear"} => cteSt[lc] = "done" /\ lst[lc] = "full" /\ cteRuns = 1
LeaderBefore == lpc = "cte" => cteSt[lc] = "init" /\ lst[lc] = "empty" /\ cteRuns = 0
CapIsLeader == cap # 0 => cap = lc /\ lpc = "join"
CapSet == lpc = "join" => cap = lc
WorkersIdle == lpc # "join" => \A w \in W : wpc[w] = "idle"
WorkerClone == \A w \in W : (wpc[w] \in {"cl", "bd"} => wc[w] \in C) /\ (wpc[w] \in {"idle", "done"} => wc[w] = 0)
OtherClones == \A c \in C : c # lc => lst[c] = "empty"
Borrow == \A c \in C : c # lc => (names[c] = c \/ \E w \in W : wc[w] = c /\ saved[w] = c /\ names[c] = lc)
BorrowState == \A w \in W : /\ (saved[w] # 0 => wc[w] = saved[w] /\ names[saved[w]] = cap /\ cteSt[saved[w]] = "done"
                                                 /\ savedSt[w] = "init" /\ wpc[w] \in {"bd", "fin"})
                            /\ (wc[w] \in C /\ wpc[w] \in {"bd", "fin"} /\ saved[w] = 0 => names[wc[w]] = wc[w])
                            /\ (wc[w] \in C /\ wpc[w] = "cl" => names[wc[w]] = wc[w] /\ saved[w] = 0)
UnboundInit == \A c \in C : c # lc /\ names[c] = c => cteSt[c] = "init"
NotLeaderInPool == lc \notin pool
ExecBound == e > NE => lpc = "take"
BoundBeforeRead == \A w \in W : wpc[w] = "bd" => saved[w] # 0

IndInv ==
  /\ TypeOK
  /\ NoWrongRead
  /\ NoForeignDestroy
  /\ PoolClean
  /\ CteOnce
  /\ Owned
  /\ LeaderClean
  /\ LeaderHeld
  /\ LeaderRan
  /\ LeaderBefore
  /\ CapIsLeader
  /\ CapSet
  /\ WorkersIdle
  /\ WorkerClone
  /\ OtherClones
  /\ Borrow
  /\ BorrowState
  /\ UnboundInit
  /\ NotLeaderInPool
  /\ ExecBound
  /\ BoundBeforeRead

IndInit == /\ e \in 1..(NE + 1) /\ lpc \in Pcs /\ lc \in 0..NC /\ pool \in SUBSET C
           /\ cteSt \in [C -> {"init", "done"}] /\ names \in [C -> C] /\ lst \in [C -> {"empty", "full"}]
           /\ cap \in 0..NC /\ wpc \in [W -> WPcs] /\ wc \in [W -> 0..NC]
           /\ saved \in [W -> 0..NC] /\ savedSt \in [W -> {"init", "done"}]
           /\ cteRuns \in 0..(NW + 1) /\ bad \in BOOLEAN /\ foreign \in BOOLEAN /\ IndInv
=============================================================================
