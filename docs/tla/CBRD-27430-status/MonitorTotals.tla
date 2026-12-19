---------------------------- MODULE MonitorTotals ----------------------------
(* CBRD-27430: broker shared-memory cumulative monitor totals for direct_handoff
   (src/connection/driver_session.cpp, src/connection/adoption.cpp,
    src/broker/broker_direct.cpp, src/broker/broker_monitor.c).

   Each retiring session publishes its final counters before SESSION_END carries
   them to its broker's channel reader thread.  Reader threads add the totals
   into shared memory (shm_appl->brd_num_ fields) with __atomic_add_fetch.  The
   monitor queries live rows (direct_status_rows) first as a FIFO barrier so
   prior SESSION_END messages are applied before reading brd_num_ fields.

   Claims (numbered after StatusRows's C1-C3 in MAP.md):
     C4 (TotalEqualsAppliedSum): once no non-atomic update is in flight,
         shmTotal equals the exact sum of applied SESSION_END totals.
     C5 (AllEndedPreservedWhenIdle): once all sessions finish and apply,
         shmTotal equals the sum of all sessions' work.
     C6 (MonitorNoUnderCountRetired): monitor's live + shm total is never less
         than the work of sessions retired before the monitor started. *)
EXTENDS Naturals

CONSTANTS NS, MaxWork, Mutant

\* apalache-type: NS Int
\* apalache-type: MaxWork Int
\* apalache-type: Mutant Str
\* apalache-type: spc Int -> Str
\* apalache-type: work Int -> Int
\* apalache-type: pubVal Int -> Int
\* apalache-type: endVal Int -> Int
\* apalache-type: bufVal Int -> Int
\* apalache-type: shmTotal Int
\* apalache-type: totalWork Int
\* apalache-type: liveWork Int
\* apalache-type: appliedSum Int
\* apalache-type: mpc Str
\* apalache-type: mLive Int
\* apalache-type: mShm Int
\* apalache-type: retiredBeforeM Int
\* apalache-type: mustDrain Int -> Bool
\* apalache-type: pendingDrain Int
\* apalache-type: sawMixed Bool

Mutants == {"none", "non_atomic_add", "no_retire_publish", "read_before_barrier"}

ASSUME Assm ==
  /\ NS \in Nat \ {0}
  /\ MaxWork \in Nat \ {0}
  /\ Mutant \in Mutants

S == 1..NS

VARIABLES spc, work, pubVal, endVal, bufVal,
  shmTotal, totalWork, liveWork, appliedSum,
  mpc, mLive, mShm, retiredBeforeM, mustDrain, pendingDrain, sawMixed

svars == <<spc, work, pubVal, endVal, bufVal>>
mvars == <<mpc, mLive, mShm, retiredBeforeM, mustDrain, pendingDrain, sawMixed>>
vars == <<svars, shmTotal, totalWork, liveWork, appliedSum, mvars>>

TypeOK ==
  /\ spc \in [S -> {"live", "published", "queued", "applying", "done"}]
  /\ work \in [S -> 0..MaxWork]
  /\ pubVal \in [S -> 0..MaxWork]
  /\ endVal \in [S -> 0..MaxWork]
  /\ bufVal \in [S -> 0..(NS * MaxWork)]
  /\ shmTotal \in 0..(NS * MaxWork)
  /\ totalWork \in 0..(NS * MaxWork)
  /\ liveWork \in 0..(NS * MaxWork)
  /\ appliedSum \in 0..(NS * MaxWork)
  /\ mpc \in {"idle", "started", "barrier_done", "done"}
  /\ mLive \in 0..(NS * MaxWork)
  /\ mShm \in 0..(NS * MaxWork)
  /\ retiredBeforeM \in 0..(NS * MaxWork)
  /\ mustDrain \in [S -> BOOLEAN]
  /\ pendingDrain \in 0..(NS * MaxWork)
  /\ sawMixed \in BOOLEAN

Init ==
  /\ spc = [s \in S |-> "live"]
  /\ work = [s \in S |-> 0]
  /\ pubVal = [s \in S |-> 0]
  /\ endVal = [s \in S |-> 0]
  /\ bufVal = [s \in S |-> 0]
  /\ shmTotal = 0
  /\ totalWork = 0
  /\ liveWork = 0
  /\ appliedSum = 0
  /\ mpc = "idle"
  /\ mLive = 0
  /\ mShm = 0
  /\ retiredBeforeM = 0
  /\ mustDrain = [s \in S |-> FALSE]
  /\ pendingDrain = 0
  /\ sawMixed = FALSE

(* Live session executes work and increments its local counter. *)
DoWork(s) ==
  /\ spc[s] = "live"
  /\ work[s] < MaxWork
  /\ work' = [work EXCEPT ![s] = work[s] + 1]
  /\ totalWork' = totalWork + 1
  /\ liveWork' = liveWork + 1
  /\ UNCHANGED <<spc, pubVal, endVal, bufVal, shmTotal, appliedSum, mvars>>

(* retire: publish_stats(stats) before registry_auto_finish / SESSION_END. *)
Publish(s) ==
  /\ spc[s] = "live"
  /\ spc' = [spc EXCEPT ![s] = "published"]
  /\ pubVal' = [pubVal EXCEPT ![s] = IF Mutant = "no_retire_publish" THEN 0 ELSE work[s]]
  /\ UNCHANGED <<work, endVal, bufVal, shmTotal, totalWork, liveWork, appliedSum, mvars>>

(* registry_session_finished: erase from registry and send SESSION_END carrying totals. *)
Finish(s) ==
  /\ spc[s] = "published"
  /\ spc' = [spc EXCEPT ![s] = "queued"]
  /\ endVal' = [endVal EXCEPT ![s] = pubVal[s]]
  /\ liveWork' = liveWork - work[s]
  /\ mustDrain' = [mustDrain EXCEPT ![s] = (mpc = "idle")]
  /\ retiredBeforeM' = IF mpc = "idle" THEN retiredBeforeM + work[s] ELSE retiredBeforeM
  /\ pendingDrain' = IF mpc = "idle" THEN pendingDrain + work[s] ELSE pendingDrain
  /\ UNCHANGED <<work, pubVal, bufVal, shmTotal, totalWork, appliedSum, mpc, mLive, mShm, sawMixed>>

(* Broker channel reader: atomic __atomic_add_fetch into shm_appl->brd_num_ fields. *)
ApplyAtomic(s) ==
  /\ spc[s] = "queued"
  /\ Mutant # "non_atomic_add"
  /\ spc' = [spc EXCEPT ![s] = "done"]
  /\ shmTotal' = shmTotal + endVal[s]
  /\ appliedSum' = appliedSum + endVal[s]
  /\ pendingDrain' = IF mustDrain[s] THEN pendingDrain - endVal[s] ELSE pendingDrain
  /\ UNCHANGED <<work, pubVal, endVal, bufVal, totalWork, liveWork, mpc, mLive, mShm, retiredBeforeM, mustDrain, sawMixed>>

(* Mutant non_atomic_add splits read and write of shm_appl->brd_num_ fields. *)
ApplyRead(s) ==
  \* dead-ok: only enabled when Mutant = "non_atomic_add"
  /\ spc[s] = "queued"
  /\ Mutant = "non_atomic_add"
  \* dead-ok: only enabled when Mutant = "non_atomic_add"
  /\ spc' = [spc EXCEPT ![s] = "applying"]
  /\ bufVal' = [bufVal EXCEPT ![s] = shmTotal]
  /\ UNCHANGED <<work, pubVal, endVal, shmTotal, totalWork, liveWork, appliedSum, mvars>>

ApplyWrite(s) ==
  \* dead-ok: only enabled when Mutant = "non_atomic_add"
  /\ spc[s] = "applying"
  /\ Mutant = "non_atomic_add"
  \* dead-ok: only enabled when Mutant = "non_atomic_add"
  /\ spc' = [spc EXCEPT ![s] = "done"]
  /\ shmTotal' = IF bufVal[s] + endVal[s] <= NS * MaxWork THEN bufVal[s] + endVal[s] ELSE NS * MaxWork
  /\ appliedSum' = appliedSum + endVal[s]
  /\ UNCHANGED <<work, pubVal, endVal, bufVal, totalWork, liveWork, mvars>>

(* Monitor starts set_monitor_items for a direct_handoff broker. *)
MStart ==
  /\ mpc = "idle"
  /\ mpc' = "started"
  /\ UNCHANGED <<svars, shmTotal, totalWork, liveWork, appliedSum, mLive, mShm, retiredBeforeM, mustDrain, pendingDrain, sawMixed>>

(* FIFO barrier: direct_status_rows completes after prior SESSION_ENDs are applied. *)
MBarrier ==
  /\ mpc = "started"
  /\ \A s \in S : mustDrain[s] => spc[s] = "done"
  /\ mpc' = "barrier_done"
  /\ mLive' = liveWork
  /\ UNCHANGED <<svars, shmTotal, totalWork, liveWork, appliedSum, mShm, retiredBeforeM, mustDrain, pendingDrain, sawMixed>>

(* Monitor reads brd_num_ fields with __atomic_load_n.  Mutant read_before_barrier skips MBarrier. *)
MRead ==
  /\ (IF Mutant = "read_before_barrier" THEN mpc = "started" ELSE mpc = "barrier_done")
  /\ mpc' = "done"
  /\ mLive' = IF Mutant = "read_before_barrier" THEN liveWork ELSE mLive
  /\ mShm' = shmTotal
  /\ sawMixed' = (mLive > 0 /\ shmTotal > 0)
  /\ UNCHANGED <<svars, shmTotal, totalWork, liveWork, appliedSum, retiredBeforeM, mustDrain, pendingDrain>>

Finished ==
  /\ \A s \in S : spc[s] = "done"
  /\ mpc = "done"
  /\ UNCHANGED vars

Next ==
  \/ \E s \in S : DoWork(s) \/ Publish(s) \/ Finish(s) \/ ApplyAtomic(s) \/ ApplyRead(s) \/ ApplyWrite(s)
  \/ MStart \/ MBarrier \/ MRead
  \/ Finished

Spec == Init /\ [][Next]_vars

(* ---- safety properties ---- *)

\* C4: broker shm total equals exact sum of applied SESSION_END totals
TotalEqualsAppliedSum ==
  (\A s \in S : spc[s] # "applying") => shmTotal = appliedSum

\* C5: once all sessions finish and apply, shmTotal equals total work done
AllEndedPreservedWhenIdle ==
  (\A s \in S : spc[s] = "done") => shmTotal = totalWork

\* C6: monitor's live + shm never undercounts sessions retired before the monitor started
MonitorNoUnderCountRetired ==
  mpc = "done" => (mLive + mShm) >= retiredBeforeM

(* ---- inductive invariant ---- *)

WfSessions ==
  /\ \A s \in S :
       /\ spc[s] = "live" => pubVal[s] = 0 /\ endVal[s] = 0 /\ ~mustDrain[s]
       /\ spc[s] = "published" => pubVal[s] = work[s] /\ endVal[s] = 0 /\ ~mustDrain[s]
       /\ spc[s] = "queued" => pubVal[s] = work[s] /\ endVal[s] = work[s]
       /\ spc[s] = "applying" => Mutant = "non_atomic_add"
       /\ spc[s] = "done" => pubVal[s] = work[s] /\ endVal[s] = work[s]
       /\ mustDrain[s] => spc[s] \in {"queued", "applying", "done"}
       /\ (mustDrain[s] /\ spc[s] \in {"queued", "applying"}) => pendingDrain >= endVal[s]
  /\ retiredBeforeM <= totalWork
  /\ liveWork <= totalWork
  /\ liveWork + retiredBeforeM <= totalWork
  /\ appliedSum <= totalWork
  /\ retiredBeforeM <= appliedSum + pendingDrain
  /\ (\A s \in S : mustDrain[s] => spc[s] = "done") => pendingDrain = 0

WfMonitor ==
  /\ mpc = "barrier_done" =>
       /\ \A s \in S : mustDrain[s] => spc[s] = "done"
       /\ shmTotal >= retiredBeforeM
       /\ mLive >= 0
  /\ mpc = "done" => mShm >= retiredBeforeM

Sum2 ==
  IF NS = 2
    THEN /\ totalWork = work[1] + work[2]
         /\ liveWork = (IF spc[1] \in {"live", "published"} THEN work[1] ELSE 0)
                     + (IF spc[2] \in {"live", "published"} THEN work[2] ELSE 0)
         /\ appliedSum = (IF spc[1] = "done" THEN endVal[1] ELSE 0)
                       + (IF spc[2] = "done" THEN endVal[2] ELSE 0)
         /\ retiredBeforeM = (IF mustDrain[1] THEN work[1] ELSE 0)
                           + (IF mustDrain[2] THEN work[2] ELSE 0)
         /\ pendingDrain = (IF mustDrain[1] /\ spc[1] # "done" THEN work[1] ELSE 0)
                         + (IF mustDrain[2] /\ spc[2] # "done" THEN work[2] ELSE 0)
    ELSE TRUE

IndInv ==
  /\ TypeOK
  /\ WfSessions
  /\ WfMonitor
  /\ Sum2
  /\ TotalEqualsAppliedSum
  /\ AllEndedPreservedWhenIdle
  /\ MonitorNoUnderCountRetired

CInit ==
  /\ NS = 2
  /\ MaxWork = 2
  /\ Mutant = "none"

(* ---- witnesses ---- *)
NotAllRetired == ~(\A s \in S : spc[s] = "done" /\ mpc = "done" /\ shmTotal > 0)
NotMixedLiveRetired == ~sawMixed

===============================================================================
