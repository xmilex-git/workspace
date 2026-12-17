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
\* - Unified single atomic refcount (ctxRefs): owner starts with 1 (dropped once via
\*   atomic_exchange(destroy_pending, 1) == 0 -> fetch_sub(1)), each attach adds 1, each
\*   detach subtracts 1. Eliminates the x86-64 TSO StoreLoad race between store(destroy_pending)
\*   and load(active_users) (caught by mutant-storeload-split.cfg).
\* - Account refcount (accRefs): workmem_query_account_t starts with 1 (owner qctx). External
\*   operators (e.g. memoize::storage on a cached XASL clone) hold an extra ref via
\*   workmem_account_ref so destroying query_ctx unlinks the account without UAF until the
\*   last external holder calls workmem_account_unref (caught by mutant-account-free-on-destroy.cfg).
\* - Safety-net path: when ctxRefs reaches 0 on RequestDestroy or final Detach, all remaining
\*   shards/live chunks are unconditionally reclaimed (zero leak).

CONSTANTS Threads,
          Shards,
          MaxMem,
          Mutant

\* apalache-type: Threads Set(Str)
\* apalache-type: Shards Set(Str)
\* apalache-type: MaxMem Int
\* apalache-type: Mutant Str

VARIABLES ctxState,
          ctxRefs,
          accState,
          accRefs,
          extHolders,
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
          remoteFreeOnce,
          accountOutlivedOnce

\* apalache-type: ctxState Str
\* apalache-type: ctxRefs Int
\* apalache-type: accState Str
\* apalache-type: accRefs Int
\* apalache-type: extHolders Int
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
\* apalache-type: accountOutlivedOnce Bool

vars == <<ctxState, ctxRefs, accState, accRefs, extHolders,
          attached, shardOwner, shardLive, shardRemote,
          ctxMem, gQueryMem, destroyPending, uafDetected, shardRaceDetected,
          handedOffOnce, concurrentPxOnce, killedWhileBusyOnce,
          adoptedOnce, remoteFreeOnce, accountOutlivedOnce>>

ActiveSet == {t \in Threads : attached[t]}
ActiveCount == Cardinality(ActiveSet)

\* @type: (Str -> Int) => Int;
SumShards(f) ==
  (IF "s1" \in Shards THEN f["s1"] ELSE 0)
  + (IF "s2" \in Shards THEN f["s2"] ELSE 0)

Init ==
  /\ ctxState = "absent"
  /\ ctxRefs = 0
  /\ accState = "absent"
  /\ accRefs = 0
  /\ extHolders = 0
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
  /\ accountOutlivedOnce = FALSE

DestroyAccount ==
  IF Mutant = "account_free_on_destroy"
  \* dead-ok: mutant-only branch tested by QueryCtxHandoff.mutant-account-free-on-destroy.cfg
  THEN /\ accState' = "absent"
       /\ accRefs' = 0
  ELSE IF accRefs = 1
       THEN /\ accState' = "absent"
            /\ accRefs' = 0
       ELSE /\ accState' = "unlinked"
            /\ accRefs' = accRefs - 1

\* RPC 1 (execute) on thread t creates query_ctx (owner ref 1 + attach ref 1 = 2) and account (ref 1)
CreateAndAttach(t, s) ==
  /\ ctxState = "absent"
  /\ accState = "absent"
  /\ ~attached[t]
  /\ shardOwner[s] = "none"
  /\ ctxState' = "live"
  /\ ctxRefs' = 2
  /\ accState' = "active"
  /\ accRefs' = 1
  /\ attached' = [attached EXCEPT ![t] = TRUE]
  /\ shardOwner' = [shardOwner EXCEPT ![s] = t]
  /\ shardLive' = [shardLive EXCEPT ![s] = 1]
  /\ ctxMem' = 1
  /\ gQueryMem' = gQueryMem + 1
  /\ UNCHANGED <<extHolders, shardRemote, destroyPending, uafDetected, shardRaceDetected,
                 handedOffOnce, concurrentPxOnce, killedWhileBusyOnce,
                 adoptedOnce, remoteFreeOnce, accountOutlivedOnce>>

\* Parallel worker thread t attaches concurrently and opens its own free shard s
ParallelWorkerAttach(t, s) ==
  /\ ctxState = "live"
  /\ ActiveCount > 0
  /\ ~destroyPending
  /\ ~attached[t]
  /\ shardOwner[s] = "none"
  /\ ctxRefs' = ctxRefs + 1
  /\ attached' = [attached EXCEPT ![t] = TRUE]
  /\ shardOwner' = [shardOwner EXCEPT ![s] = t]
  /\ concurrentPxOnce' = TRUE
  /\ UNCHANGED <<ctxState, accState, accRefs, extHolders, shardLive, shardRemote, ctxMem, gQueryMem,
                 destroyPending, uafDetected, shardRaceDetected,
                 handedOffOnce, killedWhileBusyOnce, adoptedOnce, remoteFreeOnce, accountOutlivedOnce>>

\* Another worker-pool thread t attaches for RPC 2 (fetch) when detached (ActiveCount = 0)
AttachForFetch(t) ==
  /\ ctxState = "live"
  /\ ActiveCount = 0
  /\ ~destroyPending
  /\ ~attached[t]
  /\ ctxRefs' = ctxRefs + 1
  /\ attached' = [attached EXCEPT ![t] = TRUE]
  /\ handedOffOnce' = TRUE
  /\ UNCHANGED <<ctxState, accState, accRefs, extHolders, shardOwner, shardLive, shardRemote, ctxMem, gQueryMem,
                 destroyPending, uafDetected, shardRaceDetected,
                 concurrentPxOnce, killedWhileBusyOnce, adoptedOnce, remoteFreeOnce, accountOutlivedOnce>>

\* External operator (e.g. memoize::storage on cached XASL clone) acquires workmem_account_ref
AcquireAccountRef(t) ==
  /\ ctxState = "live"
  /\ attached[t]
  /\ accState = "active"
  /\ extHolders < 1
  /\ extHolders' = extHolders + 1
  /\ accRefs' = accRefs + 1
  /\ UNCHANGED <<ctxState, ctxRefs, accState, attached, shardOwner, shardLive, shardRemote,
                 ctxMem, gQueryMem, destroyPending, uafDetected, shardRaceDetected,
                 handedOffOnce, concurrentPxOnce, killedWhileBusyOnce,
                 adoptedOnce, remoteFreeOnce, accountOutlivedOnce>>

\* External operator calls workmem_area_release -> workmem_account_unref (may run after query_ctx destroy)
ReleaseAccountRef ==
  /\ extHolders > 0
  /\ IF accState = "absent"
     \* dead-ok: UAF branch unreachable under Mutant = "none" (accRefs keeps account alive)
     THEN /\ uafDetected' = TRUE
          /\ extHolders' = extHolders - 1
          /\ UNCHANGED <<accState, accRefs, accountOutlivedOnce>>
     ELSE /\ extHolders' = extHolders - 1
          /\ accRefs' = accRefs - 1
          /\ UNCHANGED uafDetected
          /\ IF accRefs = 1
             THEN /\ accState' = "absent"
                  /\ accountOutlivedOnce' = TRUE
             ELSE /\ UNCHANGED <<accState, accountOutlivedOnce>>
  /\ UNCHANGED <<ctxState, ctxRefs, attached, shardOwner, shardLive, shardRemote,
                 ctxMem, gQueryMem, destroyPending, shardRaceDetected,
                 handedOffOnce, concurrentPxOnce, killedWhileBusyOnce,
                 adoptedOnce, remoteFreeOnce>>

\* Thread t allocates locally on a shard it owns (0 locks, 0 atomics on fast path)
ShardLocalAlloc(t, s) ==
  /\ attached[t]
  /\ IF ctxState = "absent"
     \* dead-ok: UAF branch unreachable under Mutant = "none" (C8_RefcountNoUaf prevents destroy while attached)
     THEN /\ uafDetected' = TRUE
          /\ UNCHANGED <<ctxState, ctxRefs, accState, accRefs, extHolders, attached, shardOwner, shardLive, shardRemote,
                         ctxMem, gQueryMem, destroyPending, shardRaceDetected,
                         handedOffOnce, concurrentPxOnce, killedWhileBusyOnce,
                         adoptedOnce, remoteFreeOnce, accountOutlivedOnce>>
     ELSE /\ IF shardOwner[s] = t
             THEN /\ ctxMem < MaxMem
                  /\ shardLive' = [shardLive EXCEPT ![s] = @ + 1]
                  /\ ctxMem' = ctxMem + 1
                  /\ gQueryMem' = gQueryMem + 1
                  /\ UNCHANGED <<ctxState, ctxRefs, accState, accRefs, extHolders, attached, shardOwner, shardRemote,
                                 destroyPending, uafDetected, shardRaceDetected,
                                 handedOffOnce, concurrentPxOnce, killedWhileBusyOnce,
                                 adoptedOnce, remoteFreeOnce, accountOutlivedOnce>>
             ELSE IF Mutant = "use_after_transfer" /\ shardOwner[s] \in (Threads \cup {"detached"})
             \* dead-ok: mutant-only branch tested by QueryCtxHandoff.mutant-use-after-transfer.cfg
             THEN /\ shardRaceDetected' = TRUE
                  /\ UNCHANGED <<ctxState, ctxRefs, accState, accRefs, extHolders, attached, shardOwner, shardLive, shardRemote,
                                 ctxMem, gQueryMem, destroyPending, uafDetected,
                                 handedOffOnce, concurrentPxOnce, killedWhileBusyOnce,
                                 adoptedOnce, remoteFreeOnce, accountOutlivedOnce>>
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
  /\ UNCHANGED <<ctxState, ctxRefs, accState, accRefs, extHolders, attached, shardOwner, shardRemote,
                 destroyPending, uafDetected, shardRaceDetected,
                 handedOffOnce, concurrentPxOnce, killedWhileBusyOnce,
                 adoptedOnce, remoteFreeOnce, accountOutlivedOnce>>

\* Cross-thread streaming free (e.g. HJOIN_EXCH_BATCH): thread t pushes to another shard's MPSC remote_free
RemoteFreePush(t, s) ==
  /\ attached[t]
  /\ ctxState = "live"
  /\ shardOwner[s] \in (Threads \cup {"detached"})
  /\ shardOwner[s] # t
  /\ shardLive[s] > shardRemote[s]
  /\ shardRemote' = [shardRemote EXCEPT ![s] = @ + 1]
  /\ remoteFreeOnce' = TRUE
  /\ UNCHANGED <<ctxState, ctxRefs, accState, accRefs, extHolders, attached, shardOwner, shardLive, ctxMem, gQueryMem,
                 destroyPending, uafDetected, shardRaceDetected,
                 handedOffOnce, concurrentPxOnce, killedWhileBusyOnce, adoptedOnce, accountOutlivedOnce>>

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
        /\ UNCHANGED <<ctxState, ctxRefs, accState, accRefs, extHolders, attached, shardOwner, destroyPending,
                       uafDetected, shardRaceDetected, handedOffOnce,
                       concurrentPxOnce, killedWhileBusyOnce, adoptedOnce, remoteFreeOnce, accountOutlivedOnce>>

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
             /\ UNCHANGED <<ctxState, ctxRefs, accState, accRefs, extHolders, attached, destroyPending, uafDetected,
                            shardRaceDetected, handedOffOnce, concurrentPxOnce,
                            killedWhileBusyOnce, remoteFreeOnce, accountOutlivedOnce>>
     ELSE IF Mutant = "double_adopt" /\ shardOwner[s] \in Threads /\ shardOwner[s] # t
     \* dead-ok: mutant-only branch tested by QueryCtxHandoff.mutant-double-adopt.cfg
     THEN /\ shardOwner' = [shardOwner EXCEPT ![s] = t]
          /\ shardRaceDetected' = TRUE
          /\ UNCHANGED <<ctxState, ctxRefs, accState, accRefs, extHolders, attached, shardLive, shardRemote, ctxMem, gQueryMem,
                         destroyPending, uafDetected, handedOffOnce, concurrentPxOnce,
                         killedWhileBusyOnce, adoptedOnce, remoteFreeOnce, accountOutlivedOnce>>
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
          /\ UNCHANGED <<ctxState, ctxRefs, accState, accRefs, extHolders, shardOwner, shardLive, shardRemote,
                         ctxMem, gQueryMem, destroyPending, shardRaceDetected, handedOffOnce,
                         concurrentPxOnce, killedWhileBusyOnce, adoptedOnce, remoteFreeOnce, accountOutlivedOnce>>
     ELSE /\ attached' = [attached EXCEPT ![t] = FALSE]
          /\ IF ctxRefs = 1
             THEN /\ ctxState' = "absent"
                  /\ ctxRefs' = 0
                  /\ shardOwner' = [s \in Shards |-> "none"]
                  /\ shardLive' = [s \in Shards |-> 0]
                  /\ shardRemote' = [s \in Shards |-> 0]
                  /\ ctxMem' = 0
                  /\ gQueryMem' = IF Mutant = "leak_on_deferred_destroy"
                                  THEN gQueryMem
                                  ELSE gQueryMem - ctxMem
                  /\ destroyPending' = FALSE
                  /\ DestroyAccount
             ELSE LET drained == SumShards([s \in Shards |->
                                   IF shardOwner[s] = t THEN shardRemote[s] ELSE 0])
                  IN /\ ctxRefs' = ctxRefs - 1
                     /\ shardOwner' = [s \in Shards |->
                          IF shardOwner[s] = t THEN "detached" ELSE shardOwner[s]]
                     /\ shardLive' = [s \in Shards |->
                          IF shardOwner[s] = t THEN shardLive[s] - shardRemote[s] ELSE shardLive[s]]
                     /\ shardRemote' = [s \in Shards |->
                          IF shardOwner[s] = t THEN 0 ELSE shardRemote[s]]
                     /\ ctxMem' = ctxMem - drained
                     /\ gQueryMem' = gQueryMem - drained
                     /\ UNCHANGED <<ctxState, destroyPending, accState, accRefs>>
          /\ UNCHANGED <<extHolders, uafDetected, shardRaceDetected, handedOffOnce,
                         concurrentPxOnce, killedWhileBusyOnce, adoptedOnce, remoteFreeOnce, accountOutlivedOnce>>

\* end_query / KILL TRANSACTION from an unattached thread t:
\* atomic_exchange(destroy_pending, 1) == 0 -> fetch_sub(ctxRefs, 1):
\* - ctxRefs = 1 (owner was last ref): safety-net bulk reclaim destroys query_ctx immediately
\* - ctxRefs > 1: defer destruction until last attached thread drops ctxRefs to 0
RequestDestroy(t) ==
  /\ ~attached[t]
  /\ ctxState = "live"
  /\ ~destroyPending
  /\ IF ctxRefs = 1
     THEN /\ ctxState' = "absent"
          /\ ctxRefs' = 0
          /\ shardOwner' = [s \in Shards |-> "none"]
          /\ shardLive' = [s \in Shards |-> 0]
          /\ shardRemote' = [s \in Shards |-> 0]
          /\ ctxMem' = 0
          /\ gQueryMem' = gQueryMem - ctxMem
          /\ DestroyAccount
          /\ UNCHANGED <<extHolders, attached, destroyPending, uafDetected, shardRaceDetected,
                         handedOffOnce, concurrentPxOnce, killedWhileBusyOnce,
                         adoptedOnce, remoteFreeOnce, accountOutlivedOnce>>
     ELSE IF Mutant = "storeload_split_destroy" /\ ActiveCount = 1
     \* dead-ok: mutant-only branch modeling pre-fix TSO StoreLoad reordering between store(destroy_pending) and load(active_users)
     THEN /\ destroyPending' = TRUE
          /\ ctxRefs' = 0
          /\ attached' = [x \in Threads |-> FALSE]
          /\ shardOwner' = [s \in Shards |-> IF shardOwner[s] \in Threads THEN "detached" ELSE shardOwner[s]]
          /\ UNCHANGED <<ctxState, accState, accRefs, extHolders, shardLive, shardRemote, ctxMem, gQueryMem,
                         uafDetected, shardRaceDetected, handedOffOnce, concurrentPxOnce,
                         killedWhileBusyOnce, adoptedOnce, remoteFreeOnce, accountOutlivedOnce>>
     ELSE IF Mutant = "destroy_while_attached"
     \* dead-ok: mutant-only branch tested by QueryCtxHandoff.mutant-destroy-while-attached.cfg
     THEN /\ ctxState' = "absent"
          /\ ctxRefs' = 0
          /\ shardOwner' = [s \in Shards |-> "none"]
          /\ shardLive' = [s \in Shards |-> 0]
          /\ shardRemote' = [s \in Shards |-> 0]
          /\ ctxMem' = 0
          /\ gQueryMem' = gQueryMem - ctxMem
          /\ accState' = "absent"
          /\ accRefs' = 0
          \* dead-ok: mutant-only branch tested by QueryCtxHandoff.mutant-destroy-while-attached.cfg
          /\ UNCHANGED <<extHolders, attached, destroyPending, uafDetected, shardRaceDetected,
                         handedOffOnce, concurrentPxOnce, killedWhileBusyOnce,
                         adoptedOnce, remoteFreeOnce, accountOutlivedOnce>>
     ELSE /\ destroyPending' = TRUE
          /\ ctxRefs' = ctxRefs - 1
          /\ killedWhileBusyOnce' = TRUE
          /\ UNCHANGED <<ctxState, accState, accRefs, extHolders, attached, shardOwner, shardLive, shardRemote,
                         ctxMem, gQueryMem, uafDetected, shardRaceDetected,
                         handedOffOnce, concurrentPxOnce, adoptedOnce, remoteFreeOnce, accountOutlivedOnce>>

Next ==
  \/ ReleaseAccountRef
  \/ \E t \in Threads :
       \/ AttachForFetch(t)
       \/ AcquireAccountRef(t)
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
  /\ ctxRefs \in 0..(Cardinality(Threads) + 1)
  /\ accState \in {"absent", "active", "unlinked"}
  /\ accRefs \in 0..2
  /\ extHolders \in 0..1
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
  /\ accountOutlivedOnce \in BOOLEAN

\* C8: No UAF; unified ctxRefs exact; no leaked live ctx; account refcount exact across destroy
C8_RefcountNoUaf ==
  /\ ~uafDetected
  /\ (ctxState = "absent") => (ActiveCount = 0 /\ ~destroyPending /\ ctxRefs = 0)
  /\ (ctxState = "live") => (ctxRefs = ActiveCount + (IF destroyPending THEN 0 ELSE 1) /\ ctxRefs >= 1)
  /\ (accState = "absent") => (ctxState = "absent" /\ accRefs = 0 /\ extHolders = 0)
  /\ (accState = "active") => (ctxState = "live" /\ accRefs = 1 + extHolders)
  /\ (accState = "unlinked") => (ctxState = "absent" /\ extHolders >= 1 /\ accRefs = extHolders)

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
NotAccountOutlived == ~accountOutlivedOnce

CInit ==
  /\ Threads = {"t1", "t2", "t3"}
  /\ Shards = {"s1", "s2"}
  /\ Mutant = "none"
  /\ MaxMem \in 2..4

=============================================================================
