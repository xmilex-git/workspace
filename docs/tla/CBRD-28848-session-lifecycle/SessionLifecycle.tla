------------------------- MODULE SessionLifecycle -------------------------
(* Session heap teardown protocol for Wave W3 (CBRD-28848):
   - load_session: wait_for_completion () waits for m_active_task_count = 0
     AND m_unretired_task_count = 0 (decremented in load_task::retire () after
     load_delete (hid, this)) before session_state_uninit () destroys rtmem_heap.
   - stream_handle_table: clear () waits for pinned requests, then
     session_state_uninit () detaches and deletes stream_handles_p under
     stream_mutex before rtmem_session_heap_destroy ().
   - PL_SESSION: session_interrupt_attached_threads () interrupts and waits
     in wait_until_pl_session_done () until m_stack_map is empty, then
     session_state_uninit () deletes pl_session_p before rtmem_session_heap_destroy ().
   MAP.md maps every action to file:function. *)
EXTENDS Integers, FiniteSets

CONSTANTS Tasks, Handles, Stacks, Mutant

\* apalache-type: Tasks Set(Str)
\* apalache-type: Handles Set(Str)
\* apalache-type: Stacks Set(Str)
\* apalache-type: Mutant Str
\* apalache-type: heapState Str
\* apalache-type: teardownPhase Str
\* apalache-type: loadState Str -> Str
\* apalache-type: activeCount Int
\* apalache-type: unretiredCount Int
\* apalache-type: streamTable Str
\* apalache-type: handleState Str -> Str
\* apalache-type: plState Str
\* apalache-type: stackState Str -> Str
\* apalache-type: uafLoad Bool
\* apalache-type: uafStream Bool
\* apalache-type: uafPl Bool
\* apalache-type: leakedHandles Bool
\* apalache-type: hadLoad Bool
\* apalache-type: hadStream Bool
\* apalache-type: hadPl Bool
\* apalache-type: sawFullCycle Bool

VARIABLES heapState, teardownPhase, loadState, activeCount, unretiredCount,
          streamTable, handleState, plState, stackState,
          uafLoad, uafStream, uafPl, leakedHandles,
          hadLoad, hadStream, hadPl, sawFullCycle

vars == <<heapState, teardownPhase, loadState, activeCount, unretiredCount,
          streamTable, handleState, plState, stackState,
          uafLoad, uafStream, uafPl, leakedHandles,
          hadLoad, hadStream, hadPl, sawFullCycle>>

CInit ==
  /\ Tasks = {"t1"}
  /\ Handles = {"h1"}
  /\ Stacks = {"p1"}
  /\ Mutant = "none"

Init ==
  /\ heapState = "none"
  /\ teardownPhase = "active"
  /\ loadState = [t \in Tasks |-> "idle"]
  /\ activeCount = 0
  /\ unretiredCount = 0
  /\ streamTable = "none"
  /\ handleState = [h \in Handles |-> "none"]
  /\ plState = "none"
  /\ stackState = [p \in Stacks |-> "idle"]
  /\ uafLoad = FALSE
  /\ uafStream = FALSE
  /\ uafPl = FALSE
  /\ leakedHandles = FALSE
  /\ hadLoad = FALSE
  /\ hadStream = FALSE
  /\ hadPl = FALSE
  /\ sawFullCycle = FALSE

EnsureHeap ==
  /\ teardownPhase = "active"
  /\ heapState = "none"
  /\ heapState' = "alive"
  /\ UNCHANGED <<teardownPhase, loadState, activeCount, unretiredCount,
                 streamTable, handleState, plState, stackState,
                 uafLoad, uafStream, uafPl, leakedHandles,
                 hadLoad, hadStream, hadPl, sawFullCycle>>

(* --- load_session / load_task lifecycle --- *)

LoadSubmit(t) ==
  /\ teardownPhase = "active"
  /\ heapState = "alive"
  /\ loadState[t] = "idle"
  /\ loadState' = [loadState EXCEPT ![t] = "queued"]
  /\ activeCount' = activeCount + 1
  /\ unretiredCount' = unretiredCount + 1
  /\ hadLoad' = TRUE
  /\ UNCHANGED <<heapState, teardownPhase, streamTable, handleState, plState,
                 stackState, uafLoad, uafStream, uafPl, leakedHandles,
                 hadStream, hadPl, sawFullCycle>>

LoadStart(t) ==
  /\ loadState[t] = "queued"
  /\ loadState' = [loadState EXCEPT ![t] = "executing"]
  /\ uafLoad' = (uafLoad \/ heapState # "alive")
  /\ UNCHANGED <<heapState, teardownPhase, activeCount, unretiredCount,
                 streamTable, handleState, plState, stackState,
                 uafStream, uafPl, leakedHandles,
                 hadLoad, hadStream, hadPl, sawFullCycle>>

LoadFinishExecute(t) ==
  /\ loadState[t] = "executing"
  /\ loadState' = [loadState EXCEPT ![t] = "done_unretired"]
  /\ activeCount' = activeCount - 1
  /\ uafLoad' = (uafLoad \/ heapState # "alive")
  /\ UNCHANGED <<heapState, teardownPhase, unretiredCount,
                 streamTable, handleState, plState, stackState,
                 uafStream, uafPl, leakedHandles,
                 hadLoad, hadStream, hadPl, sawFullCycle>>

LoadRetireBegin(t) ==
  /\ loadState[t] = "done_unretired"
  /\ loadState' = [loadState EXCEPT ![t] = "retiring"]
  /\ uafLoad' = (uafLoad \/ heapState # "alive")
  /\ UNCHANGED <<heapState, teardownPhase, activeCount, unretiredCount,
                 streamTable, handleState, plState, stackState,
                 uafStream, uafPl, leakedHandles,
                 hadLoad, hadStream, hadPl, sawFullCycle>>

LoadRetireNotify(t) ==
  /\ loadState[t] = "retiring"
  /\ loadState' = [loadState EXCEPT ![t] = "retired"]
  /\ unretiredCount' = unretiredCount - 1
  /\ UNCHANGED <<heapState, teardownPhase, activeCount,
                 streamTable, handleState, plState, stackState,
                 uafLoad, uafStream, uafPl, leakedHandles,
                 hadLoad, hadStream, hadPl, sawFullCycle>>

(* --- stream_handle_table lifecycle --- *)

StreamTableCreate ==
  /\ teardownPhase = "active"
  /\ heapState = "alive"
  /\ streamTable = "none"
  /\ streamTable' = "open"
  /\ UNCHANGED <<heapState, teardownPhase, loadState, activeCount, unretiredCount,
                 handleState, plState, stackState,
                 uafLoad, uafStream, uafPl, leakedHandles,
                 hadLoad, hadStream, hadPl, sawFullCycle>>

StreamHandleOpen(h) ==
  /\ teardownPhase = "active"
  /\ streamTable = "open"
  /\ handleState[h] = "none"
  /\ handleState' = [handleState EXCEPT ![h] = "pinned"]
  /\ uafStream' = (uafStream \/ heapState # "alive")
  /\ hadStream' = TRUE
  /\ UNCHANGED <<heapState, teardownPhase, loadState, activeCount, unretiredCount,
                 streamTable, plState, stackState,
                 uafLoad, uafPl, leakedHandles,
                 hadLoad, hadPl, sawFullCycle>>

StreamHandleUnpin(h) ==
  /\ handleState[h] = "pinned"
  /\ handleState' = [handleState EXCEPT ![h] = "open"]
  /\ uafStream' = (uafStream \/ heapState # "alive")
  /\ UNCHANGED <<heapState, teardownPhase, loadState, activeCount, unretiredCount,
                 streamTable, plState, stackState,
                 uafLoad, uafPl, leakedHandles,
                 hadLoad, hadStream, hadPl, sawFullCycle>>

StreamHandleClose(h) ==
  /\ handleState[h] = "open"
  /\ streamTable = "open"
  /\ handleState' = [handleState EXCEPT ![h] = "closed"]
  /\ uafStream' = (uafStream \/ heapState # "alive")
  /\ UNCHANGED <<heapState, teardownPhase, loadState, activeCount, unretiredCount,
                 streamTable, plState, stackState,
                 uafLoad, uafPl, leakedHandles,
                 hadLoad, hadStream, hadPl, sawFullCycle>>

(* --- PL_SESSION lifecycle --- *)

PlSessionCreate ==
  /\ teardownPhase = "active"
  /\ heapState = "alive"
  /\ plState = "none"
  /\ plState' = "alive"
  /\ UNCHANGED <<heapState, teardownPhase, loadState, activeCount, unretiredCount,
                 streamTable, handleState, stackState,
                 uafLoad, uafStream, uafPl, leakedHandles,
                 hadLoad, hadStream, hadPl, sawFullCycle>>

PlStackPush(p) ==
  /\ teardownPhase = "active"
  /\ plState = "alive"
  /\ stackState[p] = "idle"
  /\ stackState' = [stackState EXCEPT ![p] = "active"]
  /\ uafPl' = (uafPl \/ heapState # "alive")
  /\ hadPl' = TRUE
  /\ UNCHANGED <<heapState, teardownPhase, loadState, activeCount, unretiredCount,
                 streamTable, handleState, plState,
                 uafLoad, uafStream, leakedHandles,
                 hadLoad, hadStream, sawFullCycle>>

PlStackPop(p) ==
  /\ stackState[p] = "active"
  /\ stackState' = [stackState EXCEPT ![p] = "done"]
  /\ uafPl' = (uafPl \/ plState = "freed" \/ heapState # "alive")
  /\ UNCHANGED <<heapState, teardownPhase, loadState, activeCount, unretiredCount,
                 streamTable, handleState, plState,
                 uafLoad, uafStream, leakedHandles,
                 hadLoad, hadStream, hadPl, sawFullCycle>>

(* --- session_state_uninit () -> session_state_free () --- *)

TeardownInterrupt ==
  /\ teardownPhase = "active"
  /\ teardownPhase' = "interrupted"
  /\ plState' = IF plState = "alive" THEN "interrupted" ELSE plState
  /\ UNCHANGED <<heapState, loadState, activeCount, unretiredCount,
                 streamTable, handleState, stackState,
                 uafLoad, uafStream, uafPl, leakedHandles,
                 hadLoad, hadStream, hadPl, sawFullCycle>>

TeardownWaitLoad ==
  /\ teardownPhase = "interrupted"
  /\ activeCount = 0
  /\ IF Mutant = "skip-unretired" THEN TRUE ELSE unretiredCount = 0
  /\ teardownPhase' = "load_waited"
  /\ UNCHANGED <<heapState, loadState, activeCount, unretiredCount,
                 streamTable, handleState, plState, stackState,
                 uafLoad, uafStream, uafPl, leakedHandles,
                 hadLoad, hadStream, hadPl, sawFullCycle>>

TeardownClearStream ==
  /\ teardownPhase = "load_waited"
  /\ (streamTable = "none" \/ \A h \in Handles : handleState[h] # "pinned")
  /\ streamTable' = IF streamTable = "open" THEN "cleared" ELSE streamTable
  /\ handleState' = [h \in Handles |-> IF handleState[h] = "open" THEN "closed" ELSE handleState[h]]
  /\ teardownPhase' = "stream_cleared"
  /\ UNCHANGED <<heapState, loadState, activeCount, unretiredCount,
                 plState, stackState,
                 uafLoad, uafStream, uafPl, leakedHandles,
                 hadLoad, hadStream, hadPl, sawFullCycle>>

TeardownFreeStream ==
  /\ teardownPhase = "stream_cleared"
  /\ IF Mutant = "free-stream-after-heap"
     \* dead-ok: mutant-2 only (session.c frees stream_handles_p in session_state_uninit)
     THEN /\ streamTable' = streamTable
          /\ uafStream' = uafStream
     ELSE /\ IF streamTable = "cleared"
             THEN /\ uafStream' = (uafStream \/ heapState # "alive")
                  /\ streamTable' = "freed"
             ELSE /\ uafStream' = uafStream
                  /\ streamTable' = streamTable
  /\ teardownPhase' = "stream_freed"
  /\ UNCHANGED <<heapState, loadState, activeCount, unretiredCount,
                 handleState, plState, stackState,
                 uafLoad, uafPl, leakedHandles,
                 hadLoad, hadStream, hadPl, sawFullCycle>>

TeardownWaitPl ==
  /\ teardownPhase = "stream_freed"
  /\ (Mutant = "skip-pl-wait" \/ \A p \in Stacks : stackState[p] # "active")
  /\ teardownPhase' = "pl_waited"
  /\ UNCHANGED <<heapState, loadState, activeCount, unretiredCount,
                 streamTable, handleState, plState, stackState,
                 uafLoad, uafStream, uafPl, leakedHandles,
                 hadLoad, hadStream, hadPl, sawFullCycle>>

TeardownFreePl ==
  /\ teardownPhase = "pl_waited"
  /\ IF plState \in {"alive", "interrupted"}
     THEN /\ uafPl' = (uafPl \/ heapState # "alive")
          /\ plState' = "freed"
     ELSE /\ uafPl' = uafPl
          /\ plState' = plState
  /\ teardownPhase' = "pl_freed"
  /\ UNCHANGED <<heapState, loadState, activeCount, unretiredCount,
                 streamTable, handleState, stackState,
                 uafLoad, uafStream, leakedHandles,
                 hadLoad, hadStream, hadPl, sawFullCycle>>

TeardownDestroyHeap ==
  /\ teardownPhase = "pl_freed"
  /\ heapState' = IF heapState = "alive" THEN "destroyed" ELSE heapState
  /\ teardownPhase' = "heap_destroyed"
  /\ UNCHANGED <<loadState, activeCount, unretiredCount,
                 streamTable, handleState, plState, stackState,
                 uafLoad, uafStream, uafPl, leakedHandles,
                 hadLoad, hadStream, hadPl, sawFullCycle>>

TeardownFreeSession ==
  /\ teardownPhase = "heap_destroyed"
  /\ IF Mutant = "free-stream-after-heap" /\ streamTable = "cleared"
     \* dead-ok: mutant-2 only (session.c asserts stream_handles_p == NULL in session_state_free)
     THEN /\ uafStream' = TRUE
          /\ streamTable' = "freed"
          /\ leakedHandles' = leakedHandles
     ELSE /\ uafStream' = uafStream
          /\ streamTable' = streamTable
          /\ leakedHandles' = (leakedHandles \/ streamTable \notin {"none", "freed"})
  /\ teardownPhase' = "session_freed"
  /\ sawFullCycle' = (hadLoad /\ hadStream /\ hadPl)
  /\ UNCHANGED <<heapState, loadState, activeCount, unretiredCount,
                 handleState, plState, stackState,
                 uafLoad, uafPl,
                 hadLoad, hadStream, hadPl>>

StutterDone ==
  /\ teardownPhase = "session_freed"
  /\ \A t \in Tasks : loadState[t] \in {"idle", "retired"}
  /\ \A p \in Stacks : stackState[p] \in {"idle", "done"}
  /\ UNCHANGED vars

Next ==
  \/ EnsureHeap
  \/ \E t \in Tasks : LoadSubmit(t) \/ LoadStart(t) \/ LoadFinishExecute(t)
                      \/ LoadRetireBegin(t) \/ LoadRetireNotify(t)
  \/ StreamTableCreate
  \/ \E h \in Handles : StreamHandleOpen(h) \/ StreamHandleUnpin(h) \/ StreamHandleClose(h)
  \/ PlSessionCreate
  \/ \E p \in Stacks : PlStackPush(p) \/ PlStackPop(p)
  \/ TeardownInterrupt
  \/ TeardownWaitLoad
  \/ TeardownClearStream
  \/ TeardownFreeStream
  \/ TeardownWaitPl
  \/ TeardownFreePl
  \/ TeardownDestroyHeap
  \/ TeardownFreeSession
  \/ StutterDone

Spec == Init /\ [][Next]_vars

LivenessSpec ==
  /\ Spec
  /\ \A t \in Tasks :
       /\ WF_vars(LoadStart(t))
       /\ WF_vars(LoadFinishExecute(t))
       /\ WF_vars(LoadRetireBegin(t))
       /\ WF_vars(LoadRetireNotify(t))
  /\ \A h \in Handles : WF_vars(StreamHandleUnpin(h))
  /\ \A p \in Stacks : WF_vars(PlStackPop(p))
  /\ WF_vars(TeardownWaitLoad)
  /\ WF_vars(TeardownClearStream)
  /\ WF_vars(TeardownFreeStream)
  /\ WF_vars(TeardownWaitPl)
  /\ WF_vars(TeardownFreePl)
  /\ WF_vars(TeardownDestroyHeap)
  /\ WF_vars(TeardownFreeSession)

(* --- Properties --- *)

TypeOK ==
  /\ heapState \in {"none", "alive", "destroyed"}
  /\ teardownPhase \in {"active", "interrupted", "load_waited", "stream_cleared",
                        "stream_freed", "pl_waited", "pl_freed",
                        "heap_destroyed", "session_freed"}
  /\ loadState \in [Tasks -> {"idle", "queued", "executing", "done_unretired", "retiring", "retired"}]
  /\ activeCount \in 0..Cardinality(Tasks)
  /\ unretiredCount \in 0..Cardinality(Tasks)
  /\ streamTable \in {"none", "open", "cleared", "freed"}
  /\ handleState \in [Handles -> {"none", "pinned", "open", "closed"}]
  /\ plState \in {"none", "alive", "interrupted", "freed"}
  /\ stackState \in [Stacks -> {"idle", "active", "done"}]
  /\ uafLoad \in BOOLEAN
  /\ uafStream \in BOOLEAN
  /\ uafPl \in BOOLEAN
  /\ leakedHandles \in BOOLEAN
  /\ hadLoad \in BOOLEAN
  /\ hadStream \in BOOLEAN
  /\ hadPl \in BOOLEAN
  /\ sawFullCycle \in BOOLEAN

NoLoadUAF == ~uafLoad
NoStreamUAF == ~uafStream
NoPlUAF == ~uafPl
NoLeakedHandles == ~leakedHandles
NotFullCycle == ~sawFullCycle

EventuallySessionFreed == (teardownPhase = "interrupted") ~> (teardownPhase = "session_freed")

(* --- Inductive invariant (Mutant = "none") --- *)

CountExact ==
  /\ activeCount = Cardinality({t \in Tasks : loadState[t] \in {"queued", "executing"}})
  /\ unretiredCount = Cardinality({t \in Tasks : loadState[t] \in {"queued", "executing", "done_unretired", "retiring"}})

HeapOrder ==
  /\ (teardownPhase \in {"heap_destroyed", "session_freed"}) => (heapState \in {"none", "destroyed"})
  /\ (teardownPhase \in {"active", "interrupted", "load_waited", "stream_cleared",
                         "stream_freed", "pl_waited", "pl_freed"}) => (heapState \in {"none", "alive"})
  /\ (streamTable \in {"open", "cleared"}) => (heapState = "alive")
  /\ (plState \in {"alive", "interrupted"}) => (heapState = "alive")
  /\ (\E t \in Tasks : loadState[t] \in {"queued", "executing", "done_unretired", "retiring"}) => (heapState = "alive")
  /\ (\E h \in Handles : handleState[h] \in {"pinned", "open"}) => (streamTable = "open" /\ heapState = "alive")
  /\ (\E p \in Stacks : stackState[p] = "active") => (plState \in {"alive", "interrupted"} /\ heapState = "alive")

TeardownOrder ==
  /\ (teardownPhase = "active") => (plState \in {"none", "alive"})
  /\ (teardownPhase \in {"load_waited", "stream_cleared", "stream_freed", "pl_waited",
                         "pl_freed", "heap_destroyed", "session_freed"})
       => (\A t \in Tasks : loadState[t] \in {"idle", "retired"})
  /\ (teardownPhase \in {"stream_cleared", "stream_freed", "pl_waited", "pl_freed",
                         "heap_destroyed", "session_freed"})
       => (streamTable \in {"none", "cleared", "freed"} /\ \A h \in Handles : handleState[h] \in {"none", "closed"})
  /\ (teardownPhase \in {"stream_freed", "pl_waited", "pl_freed", "heap_destroyed", "session_freed"})
       => (streamTable \in {"none", "freed"})
  /\ (teardownPhase \in {"pl_waited", "pl_freed", "heap_destroyed", "session_freed"})
       => (\A p \in Stacks : stackState[p] \in {"idle", "done"})
  /\ (teardownPhase \in {"pl_freed", "heap_destroyed", "session_freed"})
       => (plState \in {"none", "freed"})
  /\ (teardownPhase \in {"active", "interrupted", "load_waited"}) => (streamTable \in {"none", "open"})
  /\ (teardownPhase \in {"active", "interrupted", "load_waited", "stream_cleared",
                         "stream_freed", "pl_waited"}) => (plState \in {"none", "alive", "interrupted"})
  /\ (teardownPhase = "interrupted") => (plState # "alive")
  /\ (teardownPhase \in {"load_waited", "stream_cleared", "stream_freed", "pl_waited"}) => (plState # "alive")
  /\ (teardownPhase \in {"active", "interrupted", "load_waited", "stream_cleared"}) => (streamTable # "freed")
  /\ (teardownPhase \in {"stream_cleared", "stream_freed", "pl_waited", "pl_freed",
                         "heap_destroyed", "session_freed"}) => (streamTable # "open")

HistoryConsistent ==
  /\ sawFullCycle => (teardownPhase = "session_freed")
  /\ (plState = "freed") => (teardownPhase \in {"pl_freed", "heap_destroyed", "session_freed"})
  /\ (streamTable = "freed") => (teardownPhase \in {"stream_freed", "pl_waited", "pl_freed", "heap_destroyed", "session_freed"})
  /\ (heapState = "destroyed") => (teardownPhase \in {"heap_destroyed", "session_freed"})

IndInv ==
  /\ TypeOK
  /\ CountExact
  /\ HeapOrder
  /\ TeardownOrder
  /\ HistoryConsistent
  /\ NoLoadUAF
  /\ NoStreamUAF
  /\ NoPlUAF
  /\ NoLeakedHandles
=============================================================================
