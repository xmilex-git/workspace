------------------------ MODULE QueryCtxHandoff ------------------------
EXTENDS Integers, FiniteSets

\* Models cross-RPC and parallel cross-thread Query-Lifetime Context (query_ctx on QMGR_QUERY_ENTRY)
\* with per-thread shards, O(1) shard ownership transfer (rtmem_qctx_adopt_shard),
\* lock-free MPSC remote_free (for streaming exchanges like parallel hash join), and
\* refcount-0 safety-net bulk reclaim (Q11, Q12 A/(a), Q12-3, Q13):
\* - Primary path: local lock-free alloc/free on owned shard; after worker/RPC detach,
\*   receiver calls AdoptShard (CAS detached -> dst_tid + drain remote_free) and frees locally.
\* - Concurrent streaming path: while another thread owns shard s, caller pushes to MPSC
\*   remote_free (1 CAS); owner drains via atomic_exchange(NULL) or receiver drains on AdoptShard.
\* - Safety-net path: when ActiveCount reaches 0 on RequestDestroy or final Detach with
\*   destroyPending, all remaining shards/live chunks are unconditionally reclaimed (zero leak).

CONSTANTS Threads,
          Shards,
          MaxMem,
          Mutant

\* apalache-type: Threads Set(Str)
\* apalache-type: Shards Set(Str)
\* apalache-type: MaxMem Int
\* apalache-type: Mutant Str

VARIABLES ctxState,
          attached,
          shardOwner,
          shardLive,
          shardRemote,
          ctxMem,
          gQueryMem,
          destroyPending,
          uafDetected,
          shardRaceDetected,
          handedOffOnce,
          concurrentPxOnce,
          killedWhileBusyOnce,
          adoptedOnce,
          remoteFreeOnce

\* apalache-type: ctxState Str
\* apalache-type: attached Str -> Bool
\* apalache-type: shardOwner Str -> Str
\* apalache-type: shardLive Str -> Int
\* apalache-type: shardRemote Str -> Int
\* apalache-type: ctxMem Int
\* apalache-type: gQueryMem Int
\* apalache-type: destroyPending Bool
\* apalache-type: uafDetected Bool
\* apalache-type: shardRaceDetected Bool
\* apalache-type: handedOffOnce Bool
\* apalache-type: concurrentPxOnce Bool
\* apalache-type: killedWhileBusyOnce Bool
\* apalache-type: adoptedOnce Bool
\* apalache-type: remoteFreeOnce Bool

vars == <<ctxState, attached, shardOwner, shardLive, shardRemote,
          ctxMem, gQueryMem, destroyPending, uafDetected, shardRaceDetected,
          handedOffOnce, concurrentPxOnce, killedWhileBusyOnce,
          adoptedOnce, remoteFreeOnce>>

ActiveSet == {t \in Threads : attached[t]}
ActiveCount == Cardinality(ActiveSet)

\* @type: (Str -> Int) => Int;
SumShards(f) ==
  (IF "s1" \in Shards THEN f["s1"] ELSE 0)
  + (IF "s2" \in Shards THEN f["s2"] ELSE 0)

Init ==
  /\ ctxState = "absent"
  /\ attached = [t \in Threads |-> FALSE]
  /\ shardOwner = [s \in Shards |-> "none"]
  /\ shardLive = [s \in Shards |-> 0]
  /\ shardRemote = [s \in Shards |-> 0]
  /\ ctxMem = 0
  /\ gQueryMem = 0
  /\ destroyPending = FALSE
  /\ uafDetected = FALSE
  /\ shardRaceDetected = FALSE
  /\ handedOffOnce = FALSE
  /\ concurrentPxOnce = FALSE
  /\ killedWhileBusyOnce = FALSE
  /\ adoptedOnce = FALSE
  /\ remoteFreeOnce = FALSE

\* RPC 1 (execute) on thread t creates query_ctx and opens its initial shard s
CreateAndAttach(t, s) ==
  /\ ctxState = "absent"
  /\ ~attached[t]
  /\ shardOwner[s] = "none"
  /\ ctxState' = "live"
  /\ attached' = [attached EXCEPT ![t] = TRUE]
  /\ shardOwner' = [shardOwner EXCEPT ![s] = t]
  /\ shardLive' = [shardLive EXCEPT ![s] = 1]
  /\ ctxMem' = 1
  /\ gQueryMem' = gQueryMem + 1
  /\ UNCHANGED <<shardRemote, destroyPending, uafDetected, shardRaceDetected,
                 handedOffOnce, concurrentPxOnce, killedWhileBusyOnce,
                 adoptedOnce, remoteFreeOnce>>

\* Parallel worker thread t attaches concurrently and opens its own free shard s
ParallelWorkerAttach(t, s) ==
  /\ ctxState = "live"
  /\ ActiveCount > 0
  /\ ~destroyPending
  /\ ~attached[t]
  /\ shardOwner[s] = "none"
  /\ attached' = [attached EXCEPT ![t] = TRUE]
  /\ shardOwner' = [shardOwner EXCEPT ![s] = t]
  /\ concurrentPxOnce' = TRUE
  /\ UNCHANGED <<ctxState, shardLive, shardRemote, ctxMem, gQueryMem,
                 destroyPending, uafDetected, shardRaceDetected,
                 handedOffOnce, killedWhileBusyOnce, adoptedOnce, remoteFreeOnce>>

\* Another worker-pool thread t attaches for RPC 2 (fetch) when detached (ActiveCount = 0)
AttachForFetch(t) ==
  /\ ctxState = "live"
  /\ ActiveCount = 0
  /\ ~destroyPending
  /\ ~attached[t]
  /\ attached' = [attached EXCEPT ![t] = TRUE]
  /\ handedOffOnce' = TRUE
  /\ UNCHANGED <<ctxState, shardOwner, shardLive, shardRemote, ctxMem, gQueryMem,
                 destroyPending, uafDetected, shardRaceDetected,
                 concurrentPxOnce, killedWhileBusyOnce, adoptedOnce, remoteFreeOnce>>

\* Thread t allocates locally on a shard it owns (0 locks, 0 atomics on fast path)
ShardLocalAlloc(t, s) ==
  /\ attached[t]
  /\ IF ctxState = "absent"
     \* dead-ok: UAF branch unreachable under Mutant = "none" (C8_RefcountNoUaf prevents destroy while attached)
     THEN /\ uafDetected' = TRUE
          /\ UNCHANGED <<ctxState, attached, shardOwner, shardLive, shardRemote,
                         ctxMem, gQueryMem, destroyPending, shardRaceDetected,
                         handedOffOnce, concurrentPxOnce, killedWhileBusyOnce,
                         adoptedOnce, remoteFreeOnce>>
     ELSE /\ IF shardOwner[s] = t
             THEN /\ ctxMem < MaxMem
                  /\ shardLive' = [shardLive EXCEPT ![s] = @ + 1]
                  /\ ctxMem' = ctxMem + 1
                  /\ gQueryMem' = gQueryMem + 1
                  /\ UNCHANGED <<ctxState, attached, shardOwner, shardRemote,
                                 destroyPending, uafDetected, shardRaceDetected,
                                 handedOffOnce, concurrentPxOnce, killedWhileBusyOnce,
                                 adoptedOnce, remoteFreeOnce>>
             ELSE IF Mutant = "use_after_transfer" /\ shardOwner[s] \in (Threads \cup {"detached"})
             \* dead-ok: mutant-only branch tested by QueryCtxHandoff.mutant-use-after-transfer.cfg
             THEN /\ shardRaceDetected' = TRUE
                  /\ UNCHANGED <<ctxState, attached, shardOwner, shardLive, shardRemote,
                                 ctxMem, gQueryMem, destroyPending, uafDetected,
                                 handedOffOnce, concurrentPxOnce, killedWhileBusyOnce,
                                 adoptedOnce, remoteFreeOnce>>
             \* dead-ok: unreachable guard branch
             ELSE /\ FALSE /\ UNCHANGED vars

\* Thread t frees locally on a shard it owns (primary fast path: 0 locks, 0 atomics)
ShardLocalFree(t, s) ==
  /\ attached[t]
  /\ ctxState = "live"
  /\ shardOwner[s] = t
  /\ shardLive[s] > shardRemote[s]
  /\ shardLive' = [shardLive EXCEPT ![s] = @ - 1]
  /\ ctxMem' = ctxMem - 1
  /\ gQueryMem' = gQueryMem - 1
  /\ UNCHANGED <<ctxState, attached, shardOwner, shardRemote,
                 destroyPending, uafDetected, shardRaceDetected,
                 handedOffOnce, concurrentPxOnce, killedWhileBusyOnce,
                 adoptedOnce, remoteFreeOnce>>

\* Cross-thread streaming free (e.g. HJOIN_EXCH_BATCH): thread t pushes to another shard's MPSC remote_free
RemoteFreePush(t, s) ==
  /\ attached[t]
  /\ ctxState = "live"
  /\ shardOwner[s] \in (Threads \cup {"detached"})
  /\ shardOwner[s] # t
  /\ shardLive[s] > shardRemote[s]
  /\ shardRemote' = [shardRemote EXCEPT ![s] = @ + 1]
  /\ remoteFreeOnce' = TRUE
  /\ UNCHANGED <<ctxState, attached, shardOwner, shardLive, ctxMem, gQueryMem,
                 destroyPending, uafDetected, shardRaceDetected,
                 handedOffOnce, concurrentPxOnce, killedWhileBusyOnce, adoptedOnce>>

\* Shard owner t drains its MPSC remote_free stack via 1 atomic_exchange(NULL)
OwnerDrainRemote(t, s) ==
  /\ attached[t]
  /\ ctxState = "live"
  /\ shardOwner[s] = t
  /\ shardRemote[s] > 0
  /\ LET d == shardRemote[s]
     IN /\ shardLive' = [shardLive EXCEPT ![s] = @ - d]
        /\ shardRemote' = [shardRemote EXCEPT ![s] = 0]
        /\ ctxMem' = ctxMem - d
        /\ gQueryMem' = gQueryMem - d
        /\ UNCHANGED <<ctxState, attached, shardOwner, destroyPending,
                       uafDetected, shardRaceDetected, handedOffOnce,
                       concurrentPxOnce, killedWhileBusyOnce, adoptedOnce, remoteFreeOnce>>

\* O(1) shard ownership transfer (rtmem_qctx_adopt_shard): CAS owner detached -> t + drain remote_free
AdoptShard(t, s) ==
  /\ attached[t]
  /\ ctxState = "live"
  /\ IF shardOwner[s] = "detached"
     THEN LET d == shardRemote[s]
          IN /\ shardOwner' = [shardOwner EXCEPT ![s] = t]
             /\ shardLive' = [shardLive EXCEPT ![s] = @ - d]
             /\ shardRemote' = [shardRemote EXCEPT ![s] = 0]
             /\ ctxMem' = ctxMem - d
             /\ gQueryMem' = gQueryMem - d
             /\ adoptedOnce' = TRUE
             /\ UNCHANGED <<ctxState, attached, destroyPending, uafDetected,
                            shardRaceDetected, handedOffOnce, concurrentPxOnce,
                            killedWhileBusyOnce, remoteFreeOnce>>
     ELSE IF Mutant = "double_adopt" /\ shardOwner[s] \in Threads /\ shardOwner[s] # t
     \* dead-ok: mutant-only branch tested by QueryCtxHandoff.mutant-double-adopt.cfg
     THEN /\ shardOwner' = [shardOwner EXCEPT ![s] = t]
          /\ shardRaceDetected' = TRUE
          /\ UNCHANGED <<ctxState, attached, shardLive, shardRemote, ctxMem, gQueryMem,
                         destroyPending, uafDetected, handedOffOnce, concurrentPxOnce,
                         killedWhileBusyOnce, adoptedOnce, remoteFreeOnce>>
     \* dead-ok: unreachable guard branch
     ELSE /\ FALSE /\ UNCHANGED vars

\* Thread t finishes RPC or parallel task: drains own shards' remote_free, detaches them ("detached");
\* if last attached user and destroyPending, safety-net bulk reclaim destroys query_ctx cleanly
Detach(t) ==
  /\ attached[t]
  /\ IF ctxState = "absent"
     \* dead-ok: UAF branch unreachable under Mutant = "none" (C8_RefcountNoUaf prevents destroy while attached)
     THEN /\ uafDetected' = TRUE
          /\ attached' = [attached EXCEPT ![t] = FALSE]
          /\ UNCHANGED <<ctxState, shardOwner, shardLive, shardRemote, ctxMem, gQueryMem,
                         destroyPending, shardRaceDetected, handedOffOnce,
                         concurrentPxOnce, killedWhileBusyOnce, adoptedOnce, remoteFreeOnce>>
     ELSE /\ attached' = [attached EXCEPT ![t] = FALSE]
          /\ IF (ActiveCount = 1) /\ destroyPending
             THEN /\ ctxState' = "absent"
                  /\ shardOwner' = [s \in Shards |-> "none"]
                  /\ shardLive' = [s \in Shards |-> 0]
                  /\ shardRemote' = [s \in Shards |-> 0]
                  /\ ctxMem' = 0
                  /\ gQueryMem' = IF Mutant = "leak_on_deferred_destroy"
                                  THEN gQueryMem
                                  ELSE gQueryMem - ctxMem
                  /\ destroyPending' = FALSE
             ELSE LET drained == SumShards([s \in Shards |->
                                   IF shardOwner[s] = t THEN shardRemote[s] ELSE 0])
                  IN /\ shardOwner' = [s \in Shards |->
                          IF shardOwner[s] = t THEN "detached" ELSE shardOwner[s]]
                     /\ shardLive' = [s \in Shards |->
                          IF shardOwner[s] = t THEN shardLive[s] - shardRemote[s] ELSE shardLive[s]]
                     /\ shardRemote' = [s \in Shards |->
                          IF shardOwner[s] = t THEN 0 ELSE shardRemote[s]]
                     /\ ctxMem' = ctxMem - drained
                     /\ gQueryMem' = gQueryMem - drained
                     /\ UNCHANGED <<ctxState, destroyPending>>
          /\ UNCHANGED <<uafDetected, shardRaceDetected, handedOffOnce,
                         concurrentPxOnce, killedWhileBusyOnce, adoptedOnce, remoteFreeOnce>>

\* end_query / KILL TRANSACTION from an unattached thread t:
\* - ActiveCount = 0: safety-net bulk reclaim destroys query_ctx immediately (even if leaked chunks > 0)
\* - ActiveCount > 0: defer destruction until last attached thread detaches
RequestDestroy(t) ==
  /\ ~attached[t]
  /\ ctxState = "live"
  /\ ~destroyPending
  /\ IF ActiveCount = 0
     THEN /\ ctxState' = "absent"
          /\ shardOwner' = [s \in Shards |-> "none"]
          /\ shardLive' = [s \in Shards |-> 0]
          /\ shardRemote' = [s \in Shards |-> 0]
          /\ ctxMem' = 0
          /\ gQueryMem' = gQueryMem - ctxMem
          /\ UNCHANGED <<attached, destroyPending, uafDetected, shardRaceDetected,
                         handedOffOnce, concurrentPxOnce, killedWhileBusyOnce,
                         adoptedOnce, remoteFreeOnce>>
     ELSE IF Mutant = "destroy_while_attached"
     \* dead-ok: mutant-only branch tested by QueryCtxHandoff.mutant-destroy-while-attached.cfg
     THEN /\ ctxState' = "absent"
          /\ shardOwner' = [s \in Shards |-> "none"]
          /\ shardLive' = [s \in Shards |-> 0]
          /\ shardRemote' = [s \in Shards |-> 0]
          /\ ctxMem' = 0
          /\ gQueryMem' = gQueryMem - ctxMem
          /\ UNCHANGED <<attached, destroyPending, uafDetected, shardRaceDetected,
                         handedOffOnce, concurrentPxOnce, killedWhileBusyOnce,
                         adoptedOnce, remoteFreeOnce>>
     ELSE /\ destroyPending' = TRUE
          /\ killedWhileBusyOnce' = TRUE
          /\ UNCHANGED <<ctxState, attached, shardOwner, shardLive, shardRemote,
                         ctxMem, gQueryMem, uafDetected, shardRaceDetected,
                         handedOffOnce, concurrentPxOnce, adoptedOnce, remoteFreeOnce>>

Next ==
  \E t \in Threads :
    \/ AttachForFetch(t)
    \/ Detach(t)
    \/ RequestDestroy(t)
    \/ \E s \in Shards :
         \/ CreateAndAttach(t, s)
         \/ ParallelWorkerAttach(t, s)
         \/ ShardLocalAlloc(t, s)
         \/ ShardLocalFree(t, s)
         \/ RemoteFreePush(t, s)
         \/ OwnerDrainRemote(t, s)
         \/ AdoptShard(t, s)

Spec == Init /\ [][Next]_vars

TypeOK ==
  /\ ctxState \in {"absent", "live"}
  /\ attached \in [Threads -> BOOLEAN]
  /\ shardOwner \in [Shards -> Threads \cup {"detached", "none"}]
  /\ shardLive \in [Shards -> Int]
  /\ \A s \in Shards : shardLive[s] >= 0 /\ shardLive[s] <= MaxMem
  /\ shardRemote \in [Shards -> Int]
  /\ \A s \in Shards : shardRemote[s] >= 0 /\ shardRemote[s] <= MaxMem
  /\ ctxMem \in 0..MaxMem
  /\ gQueryMem \in 0..(MaxMem * 2)
  /\ destroyPending \in BOOLEAN
  /\ uafDetected \in BOOLEAN
  /\ shardRaceDetected \in BOOLEAN
  /\ handedOffOnce \in BOOLEAN
  /\ concurrentPxOnce \in BOOLEAN
  /\ killedWhileBusyOnce \in BOOLEAN
  /\ adoptedOnce \in BOOLEAN
  /\ remoteFreeOnce \in BOOLEAN

\* C8: No UAF; absent query_ctx has zero attached threads and no pending destroy
C8_RefcountNoUaf ==
  /\ ~uafDetected
  /\ (ctxState = "absent") => (ActiveCount = 0 /\ ~destroyPending)

\* C9: Global query runtime memory counter equals ctxMem and exact sum of shard live chunks (0 when absent)
C9_QueryMemExact ==
  /\ gQueryMem = ctxMem
  /\ ctxMem = SumShards(shardLive)
  /\ (ctxState = "absent") =>
       /\ ctxMem = 0
       /\ \A s \in Shards : shardOwner[s] = "none" /\ shardLive[s] = 0 /\ shardRemote[s] = 0

\* C10: Exclusive shard ownership (no use-after-transfer or double-adopt); live owner must be attached;
\* remote_free count never exceeds shard's live count; "none" shard holds zero memory
C10_ShardOwnershipExclusive ==
  /\ ~shardRaceDetected
  /\ \A s \in Shards :
       /\ (shardOwner[s] \in Threads) => attached[shardOwner[s]]
       /\ (shardOwner[s] = "none") => (shardLive[s] = 0 /\ shardRemote[s] = 0)
       /\ shardRemote[s] <= shardLive[s]

IndInv ==
  /\ TypeOK
  /\ C8_RefcountNoUaf
  /\ C9_QueryMemExact
  /\ C10_ShardOwnershipExclusive

NotHandedOff == ~handedOffOnce
NotConcurrentPx == ~concurrentPxOnce
NotKilledWhileBusy == ~killedWhileBusyOnce
NotAdoptedAndRemote == ~(adoptedOnce /\ remoteFreeOnce)

CInit ==
  /\ Threads = {"t1", "t2", "t3"}
  /\ Shards = {"s1", "s2"}
  /\ Mutant = "none"
  /\ MaxMem \in 2..4

=============================================================================
