------------------------ MODULE QueryCtxHandoff ------------------------
EXTENDS Integers, FiniteSets

\* Models cross-RPC and parallel cross-thread Query-Lifetime Context (query_ctx on QMGR_QUERY_ENTRY)
\* with per-thread shards, O(1) shard ownership transfer (rtmem_qctx_adopt_detached_shards),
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
\* - Per-heap last_qctx/last_shard cache & spare_qctx recycling (d0bc4b3f8b):
\*   When query_ctx is destroyed, it may be parked in the destroying thread's spare_qctx
\*   (spareParked = TRUE) and reused at the same address with a strictly newer generation
\*   (ctxGen). The embedded inline_shard ("s1") is claimed via CAS inlineUsed: FALSE -> TRUE.
\*   An undetached parallel worker (UndetachedWorkerTouch, e.g. px_query_task inside a parent
\*   barrier) caches lastCtxGen[t]/lastShard[t] without calling Detach. Checking
\*   lastCtxGen[t] = ctxGen (plus clearing lastCtxGen on HeapClear and inlineStaleOwner on park)
\*   prevents ABA double-use of inline_shard and UAF of freed heap shard "s2" across recycled
\*   spare_qctx lifetimes (caught by mutant-last-qctx-aba.cfg).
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

\* Bounded generation cap for finite-state TLC (0 = absent/uncached, 1..MaxGen = live/recycled)
MaxGen == 2

VARIABLES ctxState,
          ctxRefs,
          ctxGen,
          spareParked,
          inlineUsed,
          inlineStaleOwner,
          lastCtxGen,
          lastShard,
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
          accountOutlivedOnce,
          spareRecycledOnce,
          mapped

\* apalache-type: mapped Str -> Bool
\* apalache-type: ctxState Str
\* apalache-type: ctxRefs Int
\* apalache-type: ctxGen Int
\* apalache-type: spareParked Bool
\* apalache-type: inlineUsed Bool
\* apalache-type: inlineStaleOwner Str
\* apalache-type: lastCtxGen Str -> Int
\* apalache-type: lastShard Str -> Str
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
\* apalache-type: spareRecycledOnce Bool

cacheVars == <<ctxGen, spareParked, inlineUsed, inlineStaleOwner, lastCtxGen, lastShard>>

ctxVars == <<ctxState, ctxRefs, ctxGen, spareParked, inlineUsed, inlineStaleOwner, lastCtxGen, lastShard,
          accState, accRefs, extHolders,
          attached, shardOwner, shardLive, shardRemote,
          ctxMem, gQueryMem, destroyPending, uafDetected, shardRaceDetected,
          handedOffOnce, concurrentPxOnce, killedWhileBusyOnce,
          adoptedOnce, remoteFreeOnce, accountOutlivedOnce, spareRecycledOnce>>

vars == <<ctxVars, mapped>>

ActiveSet == {t \in Threads : attached[t]}
ActiveCount == Cardinality(ActiveSet)

\* @type: (Str -> Int) => Int;
SumShards(f) ==
  (IF "s1" \in Shards THEN f["s1"] ELSE 0)
  + (IF "s2" \in Shards THEN f["s2"] ELSE 0)

Init ==
  /\ mapped = [s \in Shards |-> FALSE]
  /\ ctxState = "absent"
  /\ ctxRefs = 0
  /\ ctxGen = 0
  /\ spareParked = FALSE
  /\ inlineUsed = FALSE
  /\ inlineStaleOwner = "none"
  /\ lastCtxGen = [t \in Threads |-> 0]
  /\ lastShard = [t \in Threads |-> "none"]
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
  /\ spareRecycledOnce = FALSE

DestroyAccount ==
  IF Mutant = "account_free_on_destroy"
  \* dead-ok: mutant-only branch tested by QueryCtxHandoff.mutant-account-free-on-destroy.cfg
  THEN /\ accState' = "absent"
       /\ accRefs' = 0
  ELSE IF accRefs = 1
       THEN /\ accState' \in {"parked", "absent"}
            /\ accRefs' = 0
       ELSE IF Mutant = "park_account_with_ext"
       \* dead-ok: mutant-only branch tested by QueryCtxHandoff.mutant-park-account-with-ext.cfg
       THEN /\ accState' = "parked"
            /\ accRefs' = accRefs - 1
       ELSE /\ accState' = "unlinked"
            /\ accRefs' = accRefs - 1

\* rtmem_heap_drop_spare_caches unlinks a parked account from g_rtmem_accounts under bucket->lock and frees it.
DropParkedAccount ==
  /\ ctxState = "absent"
  /\ accState = "parked"
  /\ accRefs = 0
  /\ accState' = "absent"
  /\ UNCHANGED <<ctxState, ctxRefs, cacheVars, accRefs, extHolders, attached, shardOwner, shardLive, shardRemote,
                 ctxMem, gQueryMem, destroyPending, uafDetected, shardRaceDetected,
                 handedOffOnce, concurrentPxOnce, killedWhileBusyOnce,
                 adoptedOnce, remoteFreeOnce, accountOutlivedOnce, spareRecycledOnce>>

\* RPC 1 (execute) on thread t creates query_ctx (or pops parked spare_qctx at the same address)
\* with a strictly newer generation (owner ref 1 + attach ref 1 = 2) and account (ref 1).
\* Choosing s = "s1" models CAS-claiming inline_shard immediately; choosing s = "s2" leaves
\* inline_shard unclaimed so a worker may claim it first (matching cbrd_27594).
CreateAndAttach(t, s) ==
  /\ ctxState = "absent"
  /\ accState \in {"absent", "parked"}
  /\ ctxGen < MaxGen
  /\ ~attached[t]
  /\ shardOwner[s] = "none"
  /\ LET newGen == ctxGen + 1
     IN /\ ctxState' = "live"
        /\ ctxRefs' = 2
        /\ ctxGen' = newGen
        /\ spareParked' = FALSE
        /\ inlineUsed' = (s = "s1")
        /\ inlineStaleOwner' = IF s = "s1"
                               THEN t
                               ELSE IF Mutant = "last_qctx_aba"
                                    THEN inlineStaleOwner
                                    ELSE "none"
        /\ lastCtxGen' = [lastCtxGen EXCEPT ![t] = newGen]
        /\ lastShard' = [lastShard EXCEPT ![t] = s]
        /\ accState' = "active"
        /\ accRefs' = 1
        /\ attached' = [attached EXCEPT ![t] = TRUE]
        /\ shardOwner' = [shardOwner EXCEPT ![s] = t]
        /\ shardLive' = [shardLive EXCEPT ![s] = 1]
        /\ ctxMem' = 1
        /\ gQueryMem' = gQueryMem + 1
        /\ spareRecycledOnce' = (spareRecycledOnce \/ spareParked)
  /\ UNCHANGED <<extHolders, shardRemote, destroyPending, uafDetected, shardRaceDetected,
                 handedOffOnce, concurrentPxOnce, killedWhileBusyOnce,
                 adoptedOnce, remoteFreeOnce, accountOutlivedOnce>>

\* Parallel worker thread t attaches concurrently and opens its own free shard s
\* (claiming embedded inline_shard "s1" requires CAS inlineUsed: FALSE -> TRUE)
ParallelWorkerAttach(t, s) ==
  /\ ctxState = "live"
  /\ ActiveCount > 0
  /\ ~destroyPending
  /\ ~attached[t]
  /\ shardOwner[s] = "none"
  /\ (s = "s1") => ~inlineUsed
  /\ ctxRefs' = ctxRefs + 1
  /\ attached' = [attached EXCEPT ![t] = TRUE]
  /\ shardOwner' = [shardOwner EXCEPT ![s] = t]
  /\ inlineUsed' = IF s = "s1" THEN TRUE ELSE inlineUsed
  /\ inlineStaleOwner' = IF s = "s1" THEN t ELSE inlineStaleOwner
  /\ lastCtxGen' = [lastCtxGen EXCEPT ![t] = ctxGen]
  /\ lastShard' = [lastShard EXCEPT ![t] = s]
  /\ concurrentPxOnce' = TRUE
  /\ UNCHANGED <<ctxState, ctxGen, spareParked, accState, accRefs, extHolders, shardLive, shardRemote, ctxMem, gQueryMem,
                 destroyPending, uafDetected, shardRaceDetected,
                 handedOffOnce, killedWhileBusyOnce, adoptedOnce, remoteFreeOnce, accountOutlivedOnce,
                 spareRecycledOnce>>

\* Undetached parallel worker (e.g. px_query_task inside a parent barrier) allocates from qctx
\* via rtmem_qctx_get_or_create_shard without calling rtmem_qctx_attach/detach.
\* Checks per-heap last_qctx cache first; on miss claims inline_shard "s1" via CAS or heap shard "s2".
UndetachedWorkerTouch(t) ==
  /\ ctxState = "live"
  /\ ActiveCount > 0
  /\ ~destroyPending
  /\ ~attached[t]
  /\ IF lastCtxGen[t] = ctxGen /\ lastShard[t] # "none"
     THEN UNCHANGED ctxVars
     ELSE IF Mutant = "last_qctx_aba" /\ lastCtxGen[t] >= 1 /\ lastCtxGen[t] < ctxGen /\ lastShard[t] = "s1" /\ inlineStaleOwner = t /\ ~inlineUsed
     \* dead-ok: mutant-only ABA branch where recycled spare_qctx bypasses inlineUsed CAS
     THEN /\ shardRaceDetected' = TRUE
          /\ UNCHANGED <<ctxState, ctxRefs, cacheVars, accState, accRefs, extHolders, attached, shardOwner, shardLive,
                         shardRemote, ctxMem, gQueryMem, destroyPending, uafDetected, handedOffOnce, concurrentPxOnce,
                         killedWhileBusyOnce, adoptedOnce, remoteFreeOnce, accountOutlivedOnce, spareRecycledOnce>>
     ELSE IF Mutant = "last_qctx_aba" /\ lastCtxGen[t] >= 1 /\ lastCtxGen[t] < ctxGen /\ lastShard[t] = "s2"
     \* dead-ok: mutant-only UAF branch reading freed non-inline last_shard->qctx after spare_qctx reuse
     THEN /\ uafDetected' = TRUE
          /\ UNCHANGED <<ctxState, ctxRefs, cacheVars, accState, accRefs, extHolders, attached, shardOwner, shardLive,
                         shardRemote, ctxMem, gQueryMem, destroyPending, shardRaceDetected, handedOffOnce, concurrentPxOnce,
                         killedWhileBusyOnce, adoptedOnce, remoteFreeOnce, accountOutlivedOnce, spareRecycledOnce>>
     ELSE IF ~inlineUsed /\ shardOwner["s1"] = "none"
     THEN /\ inlineUsed' = TRUE
          /\ inlineStaleOwner' = t
          /\ lastCtxGen' = [lastCtxGen EXCEPT ![t] = ctxGen]
          /\ lastShard' = [lastShard EXCEPT ![t] = "s1"]
          /\ UNCHANGED <<ctxState, ctxRefs, ctxGen, spareParked, accState, accRefs, extHolders, attached, shardOwner,
                         shardLive, shardRemote, ctxMem, gQueryMem, destroyPending, uafDetected, shardRaceDetected,
                         handedOffOnce, concurrentPxOnce, killedWhileBusyOnce, adoptedOnce, remoteFreeOnce,
                         accountOutlivedOnce, spareRecycledOnce>>
     ELSE IF inlineUsed /\ shardOwner["s2"] = "none"
     THEN /\ lastCtxGen' = [lastCtxGen EXCEPT ![t] = ctxGen]
          /\ lastShard' = [lastShard EXCEPT ![t] = "s2"]
          /\ UNCHANGED <<ctxState, ctxRefs, ctxGen, spareParked, inlineUsed, inlineStaleOwner, accState, accRefs,
                         extHolders, attached, shardOwner, shardLive, shardRemote, ctxMem, gQueryMem, destroyPending,
                         uafDetected, shardRaceDetected, handedOffOnce, concurrentPxOnce, killedWhileBusyOnce,
                         adoptedOnce, remoteFreeOnce, accountOutlivedOnce, spareRecycledOnce>>
     \* dead-ok: unreachable guard branch
     ELSE /\ FALSE /\ UNCHANGED ctxVars

\* Request/task-end rtmem_heap_clear_internal() drops per-heap last_qctx/last_shard cache
HeapClear(t) ==
  /\ ~attached[t]
  /\ lastCtxGen[t] # 0
  /\ Mutant # "last_qctx_aba"
  /\ lastCtxGen' = [lastCtxGen EXCEPT ![t] = 0]
  /\ lastShard' = [lastShard EXCEPT ![t] = "none"]
  /\ UNCHANGED <<ctxState, ctxRefs, ctxGen, spareParked, inlineUsed, inlineStaleOwner, accState, accRefs, extHolders,
                 attached, shardOwner, shardLive, shardRemote, ctxMem, gQueryMem, destroyPending, uafDetected,
                 shardRaceDetected, handedOffOnce, concurrentPxOnce, killedWhileBusyOnce, adoptedOnce,
                 remoteFreeOnce, accountOutlivedOnce, spareRecycledOnce>>

\* Terminal stutter once finite generation bound MaxGen is exhausted and system is idle
StutterAtMaxGen ==
  /\ ctxState = "absent"
  /\ accState \in {"absent", "parked"}
  /\ ctxGen = MaxGen
  /\ UNCHANGED ctxVars

\* Another worker-pool thread t attaches for RPC 2 (fetch) when detached (ActiveCount = 0)
AttachForFetch(t) ==
  /\ ctxState = "live"
  /\ ActiveCount = 0
  /\ ~destroyPending
  /\ ~attached[t]
  /\ ctxRefs' = ctxRefs + 1
  /\ attached' = [attached EXCEPT ![t] = TRUE]
  /\ handedOffOnce' = TRUE
  /\ UNCHANGED <<ctxState, cacheVars, accState, accRefs, extHolders, shardOwner, shardLive, shardRemote, ctxMem, gQueryMem,
                 destroyPending, uafDetected, shardRaceDetected,
                 concurrentPxOnce, killedWhileBusyOnce, adoptedOnce, remoteFreeOnce, accountOutlivedOnce,
                 spareRecycledOnce>>

\* External operator (e.g. memoize::storage on cached XASL clone) acquires workmem_account_ref
AcquireAccountRef(t) ==
  /\ ctxState = "live"
  /\ attached[t]
  /\ accState = "active"
  /\ extHolders < 1
  /\ extHolders' = extHolders + 1
  /\ accRefs' = accRefs + 1
  /\ UNCHANGED <<ctxState, ctxRefs, cacheVars, accState, attached, shardOwner, shardLive, shardRemote,
                 ctxMem, gQueryMem, destroyPending, uafDetected, shardRaceDetected,
                 handedOffOnce, concurrentPxOnce, killedWhileBusyOnce,
                 adoptedOnce, remoteFreeOnce, accountOutlivedOnce, spareRecycledOnce>>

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
  /\ UNCHANGED <<ctxState, ctxRefs, cacheVars, attached, shardOwner, shardLive, shardRemote,
                 ctxMem, gQueryMem, destroyPending, shardRaceDetected,
                 handedOffOnce, concurrentPxOnce, killedWhileBusyOnce,
                 adoptedOnce, remoteFreeOnce, spareRecycledOnce>>

\* Thread t allocates locally on a shard it owns (0 locks, 0 atomics on fast path)
ShardLocalAlloc(t, s) ==
  /\ attached[t]
  /\ IF ctxState = "absent"
     \* dead-ok: UAF branch unreachable under Mutant = "none" (C8_RefcountNoUaf prevents destroy while attached)
     THEN /\ uafDetected' = TRUE
          /\ UNCHANGED <<ctxState, ctxRefs, cacheVars, accState, accRefs, extHolders, attached, shardOwner, shardLive, shardRemote,
                         ctxMem, gQueryMem, destroyPending, shardRaceDetected,
                         handedOffOnce, concurrentPxOnce, killedWhileBusyOnce,
                         adoptedOnce, remoteFreeOnce, accountOutlivedOnce, spareRecycledOnce>>
     ELSE /\ IF shardOwner[s] = t
             THEN /\ ctxMem < MaxMem
                  /\ shardLive' = [shardLive EXCEPT ![s] = @ + 1]
                  /\ ctxMem' = ctxMem + 1
                  /\ gQueryMem' = gQueryMem + 1
                  /\ UNCHANGED <<ctxState, ctxRefs, cacheVars, accState, accRefs, extHolders, attached, shardOwner, shardRemote,
                                 destroyPending, uafDetected, shardRaceDetected,
                                 handedOffOnce, concurrentPxOnce, killedWhileBusyOnce,
                                 adoptedOnce, remoteFreeOnce, accountOutlivedOnce, spareRecycledOnce>>
             ELSE IF Mutant = "use_after_transfer" /\ shardOwner[s] \in (Threads \cup {"detached"})
             \* dead-ok: mutant-only branch tested by QueryCtxHandoff.mutant-use-after-transfer.cfg
             THEN /\ shardRaceDetected' = TRUE
                  /\ UNCHANGED <<ctxState, ctxRefs, cacheVars, accState, accRefs, extHolders, attached, shardOwner, shardLive, shardRemote,
                                 ctxMem, gQueryMem, destroyPending, uafDetected,
                                 handedOffOnce, concurrentPxOnce, killedWhileBusyOnce,
                                 adoptedOnce, remoteFreeOnce, accountOutlivedOnce, spareRecycledOnce>>
             \* dead-ok: unreachable guard branch
             ELSE /\ FALSE /\ UNCHANGED ctxVars

\* Thread t frees locally on a shard it owns (primary fast path: 0 locks, 0 atomics)
ShardLocalFree(t, s) ==
  /\ attached[t]
  /\ ctxState = "live"
  /\ shardOwner[s] = t
  /\ shardLive[s] > shardRemote[s]
  /\ shardLive' = [shardLive EXCEPT ![s] = @ - 1]
  /\ ctxMem' = ctxMem - 1
  /\ gQueryMem' = gQueryMem - 1
  /\ UNCHANGED <<ctxState, ctxRefs, cacheVars, accState, accRefs, extHolders, attached, shardOwner, shardRemote,
                 destroyPending, uafDetected, shardRaceDetected,
                 handedOffOnce, concurrentPxOnce, killedWhileBusyOnce,
                 adoptedOnce, remoteFreeOnce, accountOutlivedOnce, spareRecycledOnce>>

\* Cross-thread streaming free (e.g. HJOIN_EXCH_BATCH): thread t pushes to another shard's MPSC remote_free
RemoteFreePush(t, s) ==
  /\ attached[t]
  /\ ctxState = "live"
  /\ shardOwner[s] \in (Threads \cup {"detached"})
  /\ shardOwner[s] # t
  /\ shardLive[s] > shardRemote[s]
  /\ shardRemote' = [shardRemote EXCEPT ![s] = @ + 1]
  /\ remoteFreeOnce' = TRUE
  /\ UNCHANGED <<ctxState, ctxRefs, cacheVars, accState, accRefs, extHolders, attached, shardOwner, shardLive, ctxMem, gQueryMem,
                 destroyPending, uafDetected, shardRaceDetected,
                 handedOffOnce, concurrentPxOnce, killedWhileBusyOnce, adoptedOnce, accountOutlivedOnce,
                 spareRecycledOnce>>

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
        /\ UNCHANGED <<ctxState, ctxRefs, cacheVars, accState, accRefs, extHolders, attached, shardOwner, destroyPending,
                       uafDetected, shardRaceDetected, handedOffOnce,
                       concurrentPxOnce, killedWhileBusyOnce, adoptedOnce, remoteFreeOnce, accountOutlivedOnce,
                       spareRecycledOnce>>

\* O(1) shard ownership transfer (rtmem_qctx_adopt_detached_shards): CAS owner detached -> t + drain remote_free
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
             /\ UNCHANGED <<ctxState, ctxRefs, cacheVars, accState, accRefs, extHolders, attached, destroyPending, uafDetected,
                            shardRaceDetected, handedOffOnce, concurrentPxOnce,
                            killedWhileBusyOnce, remoteFreeOnce, accountOutlivedOnce, spareRecycledOnce>>
     ELSE IF Mutant = "double_adopt" /\ shardOwner[s] \in Threads /\ shardOwner[s] # t
     \* dead-ok: mutant-only branch tested by QueryCtxHandoff.mutant-double-adopt.cfg
     THEN /\ shardOwner' = [shardOwner EXCEPT ![s] = t]
          /\ shardRaceDetected' = TRUE
          /\ UNCHANGED <<ctxState, ctxRefs, cacheVars, accState, accRefs, extHolders, attached, shardLive, shardRemote, ctxMem, gQueryMem,
                         destroyPending, uafDetected, handedOffOnce, concurrentPxOnce,
                         killedWhileBusyOnce, adoptedOnce, remoteFreeOnce, accountOutlivedOnce, spareRecycledOnce>>
     \* dead-ok: unreachable guard branch
     ELSE /\ FALSE /\ UNCHANGED ctxVars

\* Thread t finishes RPC or parallel task: drains own shards' remote_free, detaches them ("detached");
\* if last attached user and destroyPending, safety-net bulk reclaim destroys query_ctx cleanly
Detach(t) ==
  /\ attached[t]
  /\ IF ctxState = "absent"
     \* dead-ok: UAF branch unreachable under Mutant = "none" (C8_RefcountNoUaf prevents destroy while attached)
     THEN /\ uafDetected' = TRUE
          /\ attached' = [attached EXCEPT ![t] = FALSE]
          /\ UNCHANGED <<ctxState, ctxRefs, cacheVars, accState, accRefs, extHolders, shardOwner, shardLive, shardRemote,
                         ctxMem, gQueryMem, destroyPending, shardRaceDetected, handedOffOnce,
                         concurrentPxOnce, killedWhileBusyOnce, adoptedOnce, remoteFreeOnce, accountOutlivedOnce,
                         spareRecycledOnce>>
     ELSE /\ attached' = [attached EXCEPT ![t] = FALSE]
          /\ lastCtxGen' = [lastCtxGen EXCEPT ![t] = 0]
          /\ lastShard' = [lastShard EXCEPT ![t] = "none"]
          /\ IF ctxRefs = 1
             THEN /\ ctxState' = "absent"
                  /\ ctxRefs' = 0
                  /\ spareParked' = TRUE
                  /\ inlineUsed' = FALSE
                  /\ inlineStaleOwner' = IF Mutant = "last_qctx_aba" THEN inlineStaleOwner ELSE "none"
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
                          IF shardOwner[s] = t /\ Mutant # "second_number" THEN "detached" ELSE shardOwner[s]]
                     /\ shardLive' = [s \in Shards |->
                          IF shardOwner[s] = t THEN shardLive[s] - shardRemote[s] ELSE shardLive[s]]
                     /\ shardRemote' = [s \in Shards |->
                          IF shardOwner[s] = t THEN 0 ELSE shardRemote[s]]
                     /\ ctxMem' = ctxMem - drained
                     /\ gQueryMem' = gQueryMem - drained
                     /\ UNCHANGED <<ctxState, spareParked, inlineUsed, inlineStaleOwner, destroyPending, accState, accRefs>>
          /\ UNCHANGED <<ctxGen, extHolders, uafDetected, shardRaceDetected, handedOffOnce,
                         concurrentPxOnce, killedWhileBusyOnce, adoptedOnce, remoteFreeOnce, accountOutlivedOnce,
                         spareRecycledOnce>>

\* end_query / KILL TRANSACTION, or a thread t that is attached itself (it lets its cached shard go, the last user frees it).
\* Destroyed here the context is freed and not parked: rtmem_qctx_destroy_internal (qctx, NULL). Only Detach parks it.
\* atomic_exchange(destroy_pending, 1) == 0 -> fetch_sub(ctxRefs, 1):
\* - ctxRefs = 1 (owner was last ref): safety-net bulk reclaim destroys query_ctx immediately
\* - ctxRefs > 1: defer destruction until last attached thread drops ctxRefs to 0
RequestDestroy(t) ==
  /\ ctxState = "live"
  /\ ~destroyPending
  /\ IF ctxRefs = 1
     THEN /\ ctxState' = "absent"
          /\ ctxRefs' = 0
          /\ spareParked' = (Mutant = "last_qctx_aba")
          /\ inlineUsed' = FALSE
          /\ inlineStaleOwner' = IF Mutant = "last_qctx_aba" THEN inlineStaleOwner ELSE "none"
          /\ lastCtxGen' = [lastCtxGen EXCEPT ![t] = 0]
          /\ lastShard' = [lastShard EXCEPT ![t] = "none"]
          /\ shardOwner' = [s \in Shards |-> "none"]
          /\ shardLive' = [s \in Shards |-> 0]
          /\ shardRemote' = [s \in Shards |-> 0]
          /\ ctxMem' = 0
          /\ gQueryMem' = gQueryMem - ctxMem
          /\ DestroyAccount
          /\ UNCHANGED <<ctxGen, extHolders, attached, destroyPending, uafDetected, shardRaceDetected,
                         handedOffOnce, concurrentPxOnce, killedWhileBusyOnce,
                         adoptedOnce, remoteFreeOnce, accountOutlivedOnce, spareRecycledOnce>>
     ELSE IF Mutant = "storeload_split_destroy" /\ ActiveCount = 1
     \* dead-ok: mutant-only branch modeling pre-fix TSO StoreLoad reordering between store(destroy_pending) and load(active_users)
     THEN /\ destroyPending' = TRUE
          /\ ctxRefs' = 0
          /\ attached' = [x \in Threads |-> FALSE]
          /\ shardOwner' = [s \in Shards |-> IF shardOwner[s] \in Threads THEN "detached" ELSE shardOwner[s]]
          /\ UNCHANGED <<ctxState, cacheVars, accState, accRefs, extHolders, shardLive, shardRemote, ctxMem, gQueryMem,
                         uafDetected, shardRaceDetected, handedOffOnce, concurrentPxOnce,
                         killedWhileBusyOnce, adoptedOnce, remoteFreeOnce, accountOutlivedOnce, spareRecycledOnce>>
     ELSE IF Mutant = "destroy_while_attached"
     \* dead-ok: mutant-only branch tested by QueryCtxHandoff.mutant-destroy-while-attached.cfg
     THEN /\ ctxState' = "absent"
          /\ ctxRefs' = 0
          /\ spareParked' = TRUE
          /\ inlineUsed' = FALSE
          /\ inlineStaleOwner' = "none"
          /\ shardOwner' = [s \in Shards |-> "none"]
          /\ shardLive' = [s \in Shards |-> 0]
          /\ shardRemote' = [s \in Shards |-> 0]
          /\ ctxMem' = 0
          /\ gQueryMem' = gQueryMem - ctxMem
          /\ accState' = "absent"
          /\ accRefs' = 0
          \* dead-ok: mutant-only branch tested by QueryCtxHandoff.mutant-destroy-while-attached.cfg
          /\ UNCHANGED <<ctxGen, lastCtxGen, lastShard, extHolders, attached, destroyPending, uafDetected, shardRaceDetected,
                         handedOffOnce, concurrentPxOnce, killedWhileBusyOnce,
                         adoptedOnce, remoteFreeOnce, accountOutlivedOnce, spareRecycledOnce>>
     ELSE /\ destroyPending' = TRUE
          /\ ctxRefs' = ctxRefs - 1
          /\ killedWhileBusyOnce' = TRUE
          /\ lastCtxGen' = [lastCtxGen EXCEPT ![t] = IF @ = ctxGen THEN 0 ELSE @]
          /\ lastShard' = [lastShard EXCEPT ![t] = IF lastCtxGen[t] = ctxGen THEN "none" ELSE @]
          /\ UNCHANGED <<ctxState, ctxGen, spareParked, inlineUsed, inlineStaleOwner, accState, accRefs, extHolders, attached, shardOwner, shardLive, shardRemote,
                         ctxMem, gQueryMem, uafDetected, shardRaceDetected,
                         handedOffOnce, concurrentPxOnce, adoptedOnce, remoteFreeOnce, accountOutlivedOnce,
                         spareRecycledOnce>>

Next ==
  \/ (ReleaseAccountRef /\ UNCHANGED mapped)
  \/ (DropParkedAccount /\ UNCHANGED mapped)
  \/ (StutterAtMaxGen /\ UNCHANGED mapped)
  \/ \E t \in Threads :
       \/ (AttachForFetch(t) /\ UNCHANGED mapped)
       \/ (AcquireAccountRef(t) /\ UNCHANGED mapped)
       \/ (UndetachedWorkerTouch(t) /\ UNCHANGED mapped)
       \/ (HeapClear(t) /\ UNCHANGED mapped)
       \/ (Detach(t) /\ mapped' = [s \in Shards |-> mapped[s] /\ shardOwner'[s] # "none"])
       \/ (RequestDestroy(t) /\ mapped' = [s \in Shards |-> mapped[s] /\ shardOwner'[s] # "none"])
       \/ \E s \in Shards :
            \/ (CreateAndAttach(t, s) /\ mapped' = [mapped EXCEPT ![s] = @ \/ shardLive'[s] > 0])
            \/ (ParallelWorkerAttach(t, s) /\ mapped' = [mapped EXCEPT ![s] = @ \/ shardLive'[s] > 0])
            \/ (ShardLocalAlloc(t, s) /\ mapped' = [mapped EXCEPT ![s] = @ \/ shardLive'[s] > shardLive[s]])
            \/ (ShardLocalFree(t, s) /\ \E back \in BOOLEAN : mapped' = [mapped EXCEPT ![s] = @ /\ ~(back /\ (IF Mutant = "return_with_remote" THEN shardLive'[s] = shardRemote[s] ELSE shardLive'[s] = 0))])
            \/ (RemoteFreePush(t, s) /\ UNCHANGED mapped)
            \/ (OwnerDrainRemote(t, s) /\ \E back \in BOOLEAN : mapped' = [mapped EXCEPT ![s] = @ /\ ~(back /\ shardLive'[s] = 0)])
            \/ (AdoptShard(t, s) /\ \E back \in BOOLEAN : mapped' = [mapped EXCEPT ![s] = @ /\ ~(back /\ shardLive'[s] = 0)])

Spec == Init /\ [][Next]_vars

TypeOK ==
  /\ ctxState \in {"absent", "live"}
  /\ ctxRefs \in 0..(Cardinality(Threads) + 1)
  /\ ctxGen \in 0..MaxGen
  /\ spareParked \in BOOLEAN
  /\ inlineUsed \in BOOLEAN
  /\ inlineStaleOwner \in Threads \cup {"none"}
  /\ lastCtxGen \in [Threads -> Int]
  /\ \A t \in Threads : lastCtxGen[t] >= 0 /\ lastCtxGen[t] <= MaxGen
  /\ lastShard \in [Threads -> Shards \cup {"none"}]
  /\ accState \in {"absent", "active", "unlinked", "parked"}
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
  /\ spareRecycledOnce \in BOOLEAN
  /\ mapped \in [Shards -> BOOLEAN]

\* C8: No UAF; unified ctxRefs exact; no leaked live ctx; account refcount exact across destroy
C8_RefcountNoUaf ==
  /\ ~uafDetected
  /\ (ctxState = "absent") => (ActiveCount = 0 /\ ~destroyPending /\ ctxRefs = 0)
  /\ (ctxState = "live") => (ctxRefs = ActiveCount + (IF destroyPending THEN 0 ELSE 1) /\ ctxRefs >= 1)
  /\ (accState = "absent") => (ctxState = "absent" /\ accRefs = 0 /\ extHolders = 0)
  /\ (accState = "parked") => (ctxState = "absent" /\ accRefs = 0 /\ extHolders = 0 /\ ctxMem = 0)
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

\* C24: a thread that detached owns no shard, so that the receiver can adopt every one of them. The model gives a thread one
\* name; the code has to give it one number whatever its private_heap_id names (rtmem_tid_from_heap).
C24_NoShardAfterDetach == \A t \in Threads : ~attached[t] => \A s \in Shards : shardOwner[s] # t

\* C11: Per-heap last_qctx cache generation prevents ABA/UAF across recycled spare_qctx lifetimes;
\* inline_shard ("s1") is never live or cached in the current generation without inlineUsed = TRUE;
\* residual inlineStaleOwner is cleared whenever query_ctx is parked (absent).
C11_CacheNoAba ==
  /\ (ctxState = "live") => ctxGen >= 1
  /\ (ctxState = "absent") => ~inlineUsed
  /\ (ctxState = "absent" /\ spareParked) => ctxGen >= 1
  /\ (Mutant = "none" /\ ctxState = "absent") => (inlineStaleOwner = "none")
  /\ (ctxState = "live" /\ shardOwner["s1"] # "none") => inlineUsed
  /\ \A t \in Threads :
       /\ (lastCtxGen[t] = 0) <=> (lastShard[t] = "none")
       /\ lastCtxGen[t] <= ctxGen
       /\ (ctxState = "live" /\ lastCtxGen[t] = ctxGen /\ lastShard[t] = "s1") => inlineUsed

\* C23: a shard gives its memory back only when no chunk of it is live; a chunk another thread freed and the owner has not
\* taken off remote_free yet is live, its link is written in the chunk itself.
C23_LiveChunkIsMapped == \A s \in Shards : shardLive[s] > 0 => mapped[s]

IndInv ==
  /\ TypeOK
  /\ C23_LiveChunkIsMapped
  /\ C24_NoShardAfterDetach
  /\ C8_RefcountNoUaf
  /\ C9_QueryMemExact
  /\ C10_ShardOwnershipExclusive
  /\ C11_CacheNoAba

NotHandedOff == ~handedOffOnce
NotConcurrentPx == ~concurrentPxOnce
NotKilledWhileBusy == ~killedWhileBusyOnce
NotAdoptedAndRemote == ~(adoptedOnce /\ remoteFreeOnce)
NotAccountOutlived == ~accountOutlivedOnce
NotSpareRecycled == ~spareRecycledOnce
NotReturnedByAdopter == ~(adoptedOnce /\ \E s \in Shards : shardOwner[s] \in Threads /\ lastShard[shardOwner[s]] # s /\ ~mapped[s])

CInit ==
  /\ Threads = {"t1", "t2", "t3"}
  /\ Shards = {"s1", "s2"}
  /\ Mutant = "none"
  /\ MaxMem \in 2..4

=============================================================================
