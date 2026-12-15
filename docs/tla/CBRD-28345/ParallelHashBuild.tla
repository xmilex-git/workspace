-------------------------- MODULE ParallelHashBuild --------------------------
(* CBRD-28345: Radix-partitioned 2-Wave lock-free shared-HT parallel build for
   HASHBUILD_PROC (Q10) with dynamic mid-build Hybrid Hash spill (including
   part-0 eviction on extreme skew) and per-worker Blocked Bloom RTF bitwise-OR
   merge (Q11).

   Protocol:
     Wave B1 (BuildWave1):
       All W workers concurrently claim build rows (1..NB), compute canonical
       domain key hash (radix slice = key in 1..NK; part 0 = even keys in RAM,
       part 1 = odd keys spilled when build exceeds MemBudget; if part 0 alone
       still exceeds MemBudget under extreme skew, evict part 0 too), append
       (hash, tuple) into worker-private radix buffers wLocalBuf[w] (or
       worker-private wSpillBuf[w] when spilled), and set bits in worker-private
       wRtf[w] — ZERO locks and ZERO atomics on the hot loop.
     BuildMerge (barrier after Wave B1 workers join):
       Leader checks interrupt: on ERROR/cancel, skips Wave B2 and frees all
       worker buffers without publishing HT or RTF.
       Otherwise:
         - Merges per-worker RTFs via bitwise OR: mergedRtf = UNION wRtf[w].
         - Merges per-worker spill lists wSpillBuf[w] in O(W) into buildSpill.
         - Computes exact part-0 row count N0 and allocates shared HT[0] bucket
           array ONCE at exact size (zero rehash, htCopies <= 1, <= MemBudget).
         - Leaves every radix slice unclaimed (sliceOwner[s] = Unclaimed) for Wave B2.
     Wave B2 (BuildWave2):
       A slice is claimed once, from one shared atomic counter, by a worker or
       by the leader, which takes slices too while it waits. The claimer inserts
       the rows of ALL workers' wLocalBuf[*] for that slice into shared HT[0]'s
       disjoint bucket range. A small build starts no workers for Wave B2: the
       leader links every slice alone.
     Publish (barrier after Wave B2 workers join):
       HT[0], buildSpill, and mergedRtf are published as 100% immutable for
       ParallelHashProbe's px_scan workers, and worker-local buffers are freed.

   Mutants:
     "none"                     correct protocol
     "drop_worker_rtf"          BuildMerge omits worker 2's wRtf -> false negative RTF (C3)
     "overlapping_radix_slice"  two workers write same radix slice in Wave B2 -> data race (C1/C5)
     "publish_before_wave2"     publishes HT[0] before Wave B2 finishes -> partial HT (C1/C5)
     "build_mem_exceed"         ignores MemBudget in Wave B1 without spilling -> OOM (C7)
     "build_error_leaks_buf"    error path skips freeing wLocalBuf / publishes partial RTF (C3/C5) *)

EXTENDS Integers, FiniteSets

CONSTANTS Workers, NB, NK, MemBudget, Mutant

\* apalache-type: Workers Set(Int)
\* apalache-type: NB Int
\* apalache-type: NK Int
\* apalache-type: MemBudget Int
\* apalache-type: Mutant Str
\* apalache-type: phase Str
\* apalache-type: wState Int -> Str
\* apalache-type: rowKey Int -> Int
\* apalache-type: nextRow Int
\* apalache-type: spilled Bool
\* apalache-type: part0Evicted Bool
\* apalache-type: wLocalBuf Int -> Set(Int)
\* apalache-type: wSpillBuf Int -> Set(Int)
\* apalache-type: wRtf Int -> Set(Int)
\* apalache-type: wDoneSlices Int -> Set(Int)
\* apalache-type: sliceOwner Int -> Int
\* apalache-type: ht0Rows Set(Int)
\* apalache-type: ht0Mem Int
\* apalache-type: htCopies Int
\* apalache-type: buildSpill Set(Int)
\* apalache-type: mergedRtf Set(Int)
\* apalache-type: published Bool
\* apalache-type: interrupt Str
\* apalache-type: writeRace Bool
\* apalache-type: partialPublish Bool
\* apalache-type: memExceeded Bool
\* apalache-type: wParallelSpillRtf Bool

VARIABLES phase, wState, rowKey, nextRow, spilled, part0Evicted,
          wLocalBuf, wSpillBuf, wRtf, wDoneSlices, sliceOwner,
          ht0Rows, ht0Mem, htCopies, buildSpill, mergedRtf, published,
          interrupt, writeRace, partialPublish, memExceeded,
          wParallelSpillRtf

vars == <<phase, wState, rowKey, nextRow, spilled, part0Evicted,
          wLocalBuf, wSpillBuf, wRtf, wDoneSlices, sliceOwner,
          ht0Rows, ht0Mem, htCopies, buildSpill, mergedRtf, published,
          interrupt, writeRace, partialPublish, memExceeded,
          wParallelSpillRtf>>

RowIds == 1..NB
KeySpace == 0..NK
NonNullKeys == 1..NK
RadixSlices == NonNullKeys

EmptyWorkerRows == [w \in Workers |-> {}]
EmptyWorkerKeys == [w \in Workers |-> {}]
AllWorkersDone == \A w \in Workers : wState[w] = "Done"
AllLocalBuf == UNION { wLocalBuf[w] : w \in Workers }
AllSpillBuf == UNION { wSpillBuf[w] : w \in Workers }
AllWorkerRtf == UNION { wRtf[w] : w \in Workers }

\* Even non-null keys stay in partition 0 (RAM); odd non-null keys spill to part 1 when spilled = TRUE.
\* Under extreme skew on part 0, part0Evicted = TRUE evicts part 0 to buildSpill as well.
IsSpillKey(k) == (k \in NonNullKeys) /\ (k % 2 = 1)
AllNonNullRows == { r \in RowIds : rowKey[r] \in NonNullKeys }
ExpectedPart0Rows ==
  IF part0Evicted THEN {}
  ELSE IF spilled THEN { r \in AllNonNullRows : ~IsSpillKey(rowKey[r]) }
  ELSE AllNonNullRows
ExpectedSpillRows ==
  IF part0Evicted THEN AllNonNullRows
  ELSE IF spilled THEN { r \in AllNonNullRows : IsSpillKey(rowKey[r]) }
  ELSE {}
ExpectedRtfKeys == { rowKey[r] : r \in AllNonNullRows }

\* Who claimed a radix slice in Wave B2: a worker (Workers are positive), the leader, or nobody yet.
LeaderId == 0
Unclaimed == -1
NoOwner == [s \in RadixSlices |-> Unclaimed]
ClaimedSlices == { s \in RadixSlices : sliceOwner[s] # Unclaimed }

Init ==
  /\ phase = "InitBuild"
  /\ wState = [w \in Workers |-> "Idle"]
  /\ rowKey = [r \in RowIds |-> 0]
  /\ nextRow = 1
  /\ spilled = FALSE
  /\ part0Evicted = FALSE
  /\ wLocalBuf = EmptyWorkerRows
  /\ wSpillBuf = EmptyWorkerRows
  /\ wRtf = EmptyWorkerKeys
  /\ wDoneSlices = EmptyWorkerKeys
  /\ sliceOwner = NoOwner
  /\ ht0Rows = {}
  /\ ht0Mem = 0
  /\ htCopies = 0
  /\ buildSpill = {}
  /\ mergedRtf = {}
  /\ published = FALSE
  /\ interrupt = "NONE"
  /\ writeRace = FALSE
  /\ partialPublish = FALSE
  /\ memExceeded = FALSE
  /\ wParallelSpillRtf = FALSE

StartBuild ==
  /\ phase = "InitBuild"
  /\ \E rk \in [RowIds -> KeySpace] :
       /\ rowKey' = rk
       /\ nextRow' = 1
       /\ spilled' = FALSE
       /\ part0Evicted' = FALSE
       /\ wState' = [w \in Workers |-> "Running"]
       /\ wLocalBuf' = EmptyWorkerRows
       /\ wSpillBuf' = EmptyWorkerRows
       /\ wRtf' = EmptyWorkerKeys
       /\ wDoneSlices' = EmptyWorkerKeys
       /\ sliceOwner' = NoOwner
       /\ ht0Rows' = {}
       /\ ht0Mem' = 0
       /\ htCopies' = 0
       /\ buildSpill' = {}
       /\ mergedRtf' = {}
       /\ published' = FALSE
       /\ interrupt' = "NONE"
       /\ phase' = "Wave1"
  /\ UNCHANGED <<writeRace, partialPublish, memExceeded, wParallelSpillRtf>>

\* Wave B1: worker claims one build row, updates worker-private RTF, and appends to
\* worker-private local radix buffer (or triggers dynamic spill / part-0 eviction when
\* total resident rows exceed MemBudget). NULL keys (k = 0) are discarded immediately.
WorkerWave1Row(w) ==
  /\ phase = "Wave1"
  /\ wState[w] = "Running"
  /\ interrupt = "NONE"
  /\ nextRow <= NB
  /\ LET r == nextRow
         k == rowKey[r]
     IN
       /\ nextRow' = nextRow + 1
       /\ IF k = 0 THEN
            UNCHANGED <<spilled, part0Evicted, wLocalBuf, wSpillBuf, wRtf, memExceeded>>
          ELSE
            LET newRtf == [wRtf EXCEPT ![w] = @ \cup {k}]
                \* Step 1: candidate placement under current (spilled, part0Evicted)
                candLocal ==
                  IF part0Evicted \/ (spilled /\ IsSpillKey(k)) THEN wLocalBuf
                  ELSE [wLocalBuf EXCEPT ![w] = @ \cup {r}]
                candSpill ==
                  IF part0Evicted \/ (spilled /\ IsSpillKey(k)) THEN [wSpillBuf EXCEPT ![w] = @ \cup {r}]
                  ELSE wSpillBuf
                candLocalCnt == Cardinality(UNION { candLocal[u] : u \in Workers })
                \* Step 2: if over MemBudget and not mutant, first spill odd partition
                needSpill == (candLocalCnt > MemBudget) /\ (Mutant # "build_mem_exceed")
                effSpilled == spilled \/ needSpill
                afterOddLocal ==
                  IF needSpill /\ ~spilled THEN
                    [u \in Workers |-> { x \in candLocal[u] : ~IsSpillKey(rowKey[x]) }]
                  ELSE candLocal
                afterOddSpill ==
                  IF needSpill /\ ~spilled THEN
                    [u \in Workers |-> candSpill[u] \cup { x \in candLocal[u] : IsSpillKey(rowKey[x]) }]
                  ELSE candSpill
                afterOddCnt == Cardinality(UNION { afterOddLocal[u] : u \in Workers })
                \* Step 3: if even part 0 alone exceeds MemBudget (extreme skew), evict part 0 too
                needEvict0 == (afterOddCnt > MemBudget) /\ (Mutant # "build_mem_exceed")
                effEvict0 == part0Evicted \/ needEvict0
                nextLocal ==
                  IF needEvict0 THEN EmptyWorkerRows
                  ELSE afterOddLocal
                nextSpill ==
                  IF needEvict0 THEN [u \in Workers |-> afterOddSpill[u] \cup afterOddLocal[u]]
                  ELSE afterOddSpill
                newLocalCnt == Cardinality(UNION { nextLocal[u] : u \in Workers })
            IN
              /\ spilled' = effSpilled
              /\ part0Evicted' = effEvict0
              /\ wLocalBuf' = nextLocal
              /\ wSpillBuf' = nextSpill
              /\ wRtf' = newRtf
              /\ memExceeded' = (memExceeded \/ (newLocalCnt > MemBudget))
  /\ UNCHANGED <<phase, wState, rowKey, wDoneSlices, sliceOwner,
                 ht0Rows, ht0Mem, htCopies, buildSpill, mergedRtf, published,
                 interrupt, writeRace, partialPublish, wParallelSpillRtf>>

WorkerWave1Finish(w) ==
  /\ phase = "Wave1"
  /\ wState[w] = "Running"
  /\ (nextRow > NB \/ interrupt # "NONE")
  /\ wState' = [wState EXCEPT ![w] = "Done"]
  /\ UNCHANGED <<phase, rowKey, nextRow, spilled, part0Evicted,
                 wLocalBuf, wSpillBuf, wRtf, wDoneSlices, sliceOwner,
                 ht0Rows, ht0Mem, htCopies, buildSpill, mergedRtf, published,
                 interrupt, writeRace, partialPublish, memExceeded, wParallelSpillRtf>>

\* Worker error or cancel during Wave B1 or Wave B2
WorkerBuildError(w) ==
  /\ phase \in {"Wave1", "Wave2"}
  /\ wState[w] = "Running"
  /\ interrupt = "NONE"
  /\ wState' = [wState EXCEPT ![w] = "Done"]
  /\ interrupt' = "ERROR"
  /\ UNCHANGED <<phase, rowKey, nextRow, spilled, part0Evicted,
                 wLocalBuf, wSpillBuf, wRtf, wDoneSlices, sliceOwner,
                 ht0Rows, ht0Mem, htCopies, buildSpill, mergedRtf, published,
                 writeRace, partialPublish, memExceeded, wParallelSpillRtf>>

\* Barrier between Wave B1 and Wave B2:
\* Leader merges RTFs via bitwise OR, links wSpillBuf[*] in O(W), allocates ONE exact-sized
\* shared HT[0] bucket array, and starts Wave B2 with disjoint radix slice ownership.
LeaderBuildMerge ==
  /\ phase = "Wave1"
  /\ AllWorkersDone
  /\ IF interrupt # "NONE" THEN
       /\ IF Mutant = "build_error_leaks_buf" THEN
            \* Mutant: leaves partial mergedRtf published and leaks wLocalBuf on error
            \* dead-ok: mutant-only: `LeaderBuildMerge` `Mutant = "build_error_leaks_buf"` error-leak branch
            /\ mergedRtf' = AllWorkerRtf
            /\ published' = TRUE
            /\ phase' = "Done"
            /\ UNCHANGED <<wState, wLocalBuf, wSpillBuf, wRtf, wDoneSlices, ht0Rows, ht0Mem, htCopies, buildSpill, partialPublish>>
          ELSE
            /\ phase' = "BuildAbort"
            /\ UNCHANGED <<wState, wLocalBuf, wSpillBuf, wRtf, wDoneSlices, ht0Rows, ht0Mem, htCopies, buildSpill, mergedRtf, published, partialPublish>>
     ELSE
       LET rtfMerged ==
             IF Mutant = "drop_worker_rtf" THEN wRtf[1]
             ELSE AllWorkerRtf
           spillMerged == AllSpillBuf
           n0 == Cardinality(AllLocalBuf)
       IN
         /\ mergedRtf' = rtfMerged
         /\ buildSpill' = spillMerged
         /\ wSpillBuf' = EmptyWorkerRows
         /\ wRtf' = EmptyWorkerKeys
         /\ ht0Mem' = n0
         /\ htCopies' = IF n0 > 0 THEN 1 ELSE 0
         /\ ht0Rows' = {}
         /\ wDoneSlices' = EmptyWorkerKeys
         /\ IF Mutant = "publish_before_wave2" /\ n0 > 0 THEN
              \* Mutant: publishes HT[0] before Wave B2 indexes rows into it
              \* dead-ok: mutant-only: `LeaderBuildMerge` `Mutant = "publish_before_wave2"` premature-publish branch
              /\ published' = TRUE
              /\ partialPublish' = TRUE
              /\ wState' = [w \in Workers |-> "Running"]
              /\ phase' = "Wave2"
              /\ UNCHANGED <<wLocalBuf>>
            ELSE IF n0 = 0 THEN
              \* Empty part 0 (empty build or part0Evicted): publish immediately without Wave B2
              /\ published' = TRUE
              /\ partialPublish' = FALSE
              /\ wLocalBuf' = EmptyWorkerRows
              /\ phase' = "Done"
              /\ UNCHANGED <<wState>>
            ELSE
              \* Wave B2 runs on the workers and the leader, or (a small build) on the leader alone.
              /\ published' = FALSE
              /\ partialPublish' = FALSE
              /\ \E par \in BOOLEAN :
                   wState' = IF par THEN [w \in Workers |-> "Running"] ELSE wState
              /\ phase' = "Wave2"
              /\ UNCHANGED <<wLocalBuf>>
  /\ UNCHANGED <<rowKey, nextRow, spilled, part0Evicted, sliceOwner, interrupt, writeRace, memExceeded, wParallelSpillRtf>>

\* Wave B2: worker w claims one unclaimed radix slice s (one atomic fetch-add hands every slice out
\* once) and indexes it from ALL workers' wLocalBuf[*] into disjoint bucket range s of shared HT[0].
WorkerWave2Slice(w) ==
  /\ phase = "Wave2"
  /\ wState[w] = "Running"
  /\ interrupt = "NONE"
  /\ \E s \in RadixSlices :
       /\ IF Mutant = "overlapping_radix_slice" THEN TRUE ELSE (sliceOwner[s] = Unclaimed)
       /\ s \notin wDoneSlices[w]
       /\ LET sliceRows == { r \in AllLocalBuf : rowKey[r] = s }
              peerWritingSame == sliceOwner[s] \notin {Unclaimed, w}
          IN
            /\ wDoneSlices' = [wDoneSlices EXCEPT ![w] = @ \cup {s}]
            /\ sliceOwner' = [sliceOwner EXCEPT ![s] = w]
            /\ ht0Rows' = ht0Rows \cup sliceRows
            /\ writeRace' = (writeRace \/ peerWritingSame)
  /\ UNCHANGED <<phase, wState, rowKey, nextRow, spilled, part0Evicted,
                 wLocalBuf, wSpillBuf, wRtf,
                 ht0Mem, htCopies, buildSpill, mergedRtf, published,
                 interrupt, partialPublish, memExceeded, wParallelSpillRtf>>

\* Wave B2: the leader claims and indexes a slice the same way, with or without workers.
LeaderWave2Slice ==
  /\ phase = "Wave2"
  /\ interrupt = "NONE"
  /\ \E s \in RadixSlices :
       /\ sliceOwner[s] = Unclaimed
       /\ sliceOwner' = [sliceOwner EXCEPT ![s] = LeaderId]
       /\ ht0Rows' = ht0Rows \cup { r \in AllLocalBuf : rowKey[r] = s }
  /\ UNCHANGED <<phase, wState, rowKey, nextRow, spilled, part0Evicted,
                 wLocalBuf, wSpillBuf, wRtf, wDoneSlices,
                 ht0Mem, htCopies, buildSpill, mergedRtf, published,
                 interrupt, writeRace, partialPublish, memExceeded, wParallelSpillRtf>>

WorkerWave2Finish(w) ==
  /\ phase = "Wave2"
  /\ wState[w] = "Running"
  /\ (interrupt # "NONE" \/ ClaimedSlices = RadixSlices)
  /\ wState' = [wState EXCEPT ![w] = "Done"]
  /\ UNCHANGED <<phase, rowKey, nextRow, spilled, part0Evicted,
                 wLocalBuf, wSpillBuf, wRtf, wDoneSlices, sliceOwner,
                 ht0Rows, ht0Mem, htCopies, buildSpill, mergedRtf, published,
                 interrupt, writeRace, partialPublish, memExceeded, wParallelSpillRtf>>

\* Final barrier: publish immutable HT[0], buildSpill, and mergedRtf, and free Wave B1 local buffers.
LeaderPublish ==
  /\ phase = "Wave2"
  /\ AllWorkersDone
  /\ (interrupt # "NONE" \/ ClaimedSlices = RadixSlices)
  /\ IF interrupt # "NONE" THEN
       /\ phase' = "BuildAbort"
       /\ UNCHANGED <<wLocalBuf, wDoneSlices, published, wParallelSpillRtf>>
     ELSE
       /\ wLocalBuf' = EmptyWorkerRows
       /\ wDoneSlices' = EmptyWorkerKeys
       /\ published' = TRUE
       /\ wParallelSpillRtf' =
            (wParallelSpillRtf \/ (spilled /\ ~part0Evicted /\ ht0Rows # {} /\ buildSpill # {} /\ Cardinality(mergedRtf) >= 2))
       /\ phase' = "Done"
  /\ UNCHANGED <<wState, rowKey, nextRow, spilled, part0Evicted, wSpillBuf, wRtf, sliceOwner,
                 ht0Rows, ht0Mem, htCopies, buildSpill, mergedRtf,
                 interrupt, writeRace, partialPublish, memExceeded>>

\* Clean error abort: release every worker buffer, shared HT, spill list, and RTF without publishing.
LeaderAbort ==
  /\ phase = "BuildAbort"
  /\ wLocalBuf' = EmptyWorkerRows
  /\ wSpillBuf' = EmptyWorkerRows
  /\ wRtf' = EmptyWorkerKeys
  /\ wDoneSlices' = EmptyWorkerKeys
  /\ ht0Rows' = {}
  /\ ht0Mem' = 0
  /\ htCopies' = 0
  /\ buildSpill' = {}
  /\ mergedRtf' = {}
  /\ published' = FALSE
  /\ phase' = "Done"
  /\ UNCHANGED <<wState, rowKey, nextRow, spilled, part0Evicted, sliceOwner,
                 interrupt, writeRace, partialPublish, memExceeded, wParallelSpillRtf>>

DoneStutter ==
  /\ phase = "Done"
  /\ UNCHANGED vars

Next ==
  \/ StartBuild
  \/ \E w \in Workers : WorkerWave1Row(w)
  \/ \E w \in Workers : WorkerWave1Finish(w)
  \/ \E w \in Workers : WorkerBuildError(w)
  \/ LeaderBuildMerge
  \/ \E w \in Workers : WorkerWave2Slice(w)
  \/ LeaderWave2Slice
  \/ \E w \in Workers : WorkerWave2Finish(w)
  \/ LeaderPublish
  \/ LeaderAbort
  \/ DoneStutter

Fairness ==
  /\ WF_vars(StartBuild)
  /\ \A w \in Workers : WF_vars(WorkerWave1Row(w))
  /\ \A w \in Workers : WF_vars(WorkerWave1Finish(w))
  /\ WF_vars(LeaderBuildMerge)
  /\ \A w \in Workers : WF_vars(WorkerWave2Slice(w))
  /\ WF_vars(LeaderWave2Slice)
  /\ \A w \in Workers : WF_vars(WorkerWave2Finish(w))
  /\ WF_vars(LeaderPublish)
  /\ WF_vars(LeaderAbort)

Spec == Init /\ [][Next]_vars /\ Fairness

\* ======================== Safety & Liveness Properties ========================

TypeOK ==
  /\ phase \in {"InitBuild", "Wave1", "Wave2", "BuildAbort", "Done"}
  /\ wState \in [Workers -> {"Idle", "Running", "Done"}]
  /\ rowKey \in [RowIds -> KeySpace]
  /\ nextRow \in 1..(NB + 1)
  /\ spilled \in BOOLEAN
  /\ part0Evicted \in BOOLEAN
  /\ wLocalBuf \in [Workers -> SUBSET RowIds]
  /\ wSpillBuf \in [Workers -> SUBSET RowIds]
  /\ wRtf \in [Workers -> SUBSET NonNullKeys]
  /\ wDoneSlices \in [Workers -> SUBSET RadixSlices]
  /\ sliceOwner \in [RadixSlices -> Workers \cup {LeaderId, Unclaimed}]
  /\ ht0Rows \in SUBSET RowIds
  /\ ht0Mem \in 0..NB
  /\ htCopies \in 0..1
  /\ buildSpill \in SUBSET RowIds
  /\ mergedRtf \in SUBSET NonNullKeys
  /\ published \in BOOLEAN
  /\ interrupt \in {"NONE", "ERROR"}
  /\ writeRace \in BOOLEAN
  /\ partialPublish \in BOOLEAN
  /\ memExceeded \in BOOLEAN
  /\ wParallelSpillRtf \in BOOLEAN

\* C1/C5: Disjoint radix bucket ownership -> zero write races in Wave B2
NoBucketWriteRace == ~writeRace

\* C1/C3/C5: Never publish HT[0] or RTF before Wave B2 completes
BuildBeforeProbePublish == ~partialPublish /\ (published => phase = "Done")

\* C1: Exact partition of build rows into HT[0] and buildSpill on clean publish
BuildResultExact ==
  (phase = "Done" /\ interrupt = "NONE") =>
    (/\ published
     /\ ht0Rows = ExpectedPart0Rows
     /\ buildSpill = ExpectedSpillRows
     /\ ht0Rows \cap buildSpill = {})

\* C3: Merged Bloom RTF covers 100% of non-null build keys (zero false negatives)
BuildRtfComplete ==
  (published => (ExpectedRtfKeys \subseteq mergedRtf /\ interrupt = "NONE"))

\* C5: Clean teardown on both normal publish (local buffers freed) and error abort (nothing leaked/published)
BuildCleanTeardown ==
  /\ (phase = "Done") => (AllLocalBuf = {} /\ AllSpillBuf = {} /\ AllWorkerRtf = {})
  /\ (phase = "Done" /\ interrupt = "ERROR") =>
       (~published /\ ht0Rows = {} /\ ht0Mem = 0 /\ htCopies = 0 /\ buildSpill = {} /\ mergedRtf = {})

\* C7: Resident build rows in Wave B1 and HT[0] strictly obey MemBudget (and only 1 shared HT copy)
BuildMemBounded == ~memExceeded /\ ht0Mem <= MemBudget /\ htCopies <= 1

\* C6: Liveness
BuildFinishes == <>(phase = "Done")

\* Witness
NotParallelSpillRtf == ~wParallelSpillRtf

\* ======================== Inductive Invariant (for Apalache) ========================

InvBuildSync ==
  /\ (phase \in {"InitBuild", "Wave1"}) => (sliceOwner = NoOwner)
  /\ (part0Evicted => spilled)
  /\ (phase = "InitBuild") =>
       (/\ \A w \in Workers : wState[w] = "Idle"
        /\ nextRow = 1 /\ ~spilled /\ ~part0Evicted /\ ~published /\ interrupt = "NONE"
        /\ AllLocalBuf = {} /\ AllSpillBuf = {} /\ AllWorkerRtf = {}
        /\ ht0Rows = {} /\ ht0Mem = 0 /\ htCopies = 0 /\ buildSpill = {} /\ mergedRtf = {})
  /\ (phase = "Wave1") =>
       (/\ \A w \in Workers : wState[w] \in {"Running", "Done"}
        /\ ~published /\ ht0Rows = {} /\ ht0Mem = 0 /\ htCopies = 0 /\ buildSpill = {} /\ mergedRtf = {}
        /\ Cardinality(AllLocalBuf) <= MemBudget
        /\ (interrupt = "NONE" =>
             (/\ (\E w \in Workers : wState[w] = "Done") => nextRow = NB + 1
              /\ \A w1, w2 \in Workers : w1 # w2 =>
                   (wLocalBuf[w1] \cap wLocalBuf[w2] = {} /\ wSpillBuf[w1] \cap wSpillBuf[w2] = {})
              /\ AllLocalBuf \cap AllSpillBuf = {}
              /\ LET seenNonNull == { r \in RowIds : r < nextRow /\ rowKey[r] \in NonNullKeys }
                 IN
                   /\ (AllLocalBuf \cup AllSpillBuf = seenNonNull)
                   /\ (part0Evicted => AllLocalBuf = {} /\ AllSpillBuf = seenNonNull)
                   /\ ((spilled /\ ~part0Evicted) =>
                        (\A r \in AllLocalBuf : ~IsSpillKey(rowKey[r]))
                        /\ (\A r \in AllSpillBuf : IsSpillKey(rowKey[r])))
                   /\ (~spilled => AllSpillBuf = {})
                   /\ (AllWorkerRtf = { rowKey[r] : r \in seenNonNull }))))
  /\ (phase = "Wave2") =>
       (/\ \A w \in Workers : wState[w] \in {"Running", "Done"}
        /\ ~published /\ nextRow = NB + 1 /\ AllSpillBuf = {} /\ AllWorkerRtf = {}
        /\ ht0Mem = Cardinality(AllLocalBuf) /\ ht0Mem <= MemBudget /\ htCopies = 1
        /\ \A w \in Workers : \A s \in wDoneSlices[w] : sliceOwner[s] = w
        /\ \A s \in RadixSlices : (sliceOwner[s] \in Workers) => (s \in wDoneSlices[sliceOwner[s]])
        /\ (interrupt = "NONE" =>
             (/\ ~part0Evicted
              /\ AllLocalBuf = ExpectedPart0Rows
              /\ buildSpill = ExpectedSpillRows
              /\ mergedRtf = ExpectedRtfKeys
              /\ ht0Rows = { r \in AllLocalBuf : rowKey[r] \in ClaimedSlices })))
  /\ (phase = "BuildAbort") => (interrupt = "ERROR" /\ ~published)
  /\ (phase = "Done" /\ interrupt = "NONE") =>
       (published /\ AllLocalBuf = {} /\ AllSpillBuf = {} /\ AllWorkerRtf = {}
        /\ ht0Rows = ExpectedPart0Rows /\ buildSpill = ExpectedSpillRows /\ mergedRtf = ExpectedRtfKeys)

BuildIndInv ==
  /\ TypeOK
  /\ NoBucketWriteRace
  /\ BuildBeforeProbePublish
  /\ BuildResultExact
  /\ BuildRtfComplete
  /\ BuildCleanTeardown
  /\ BuildMemBounded
  /\ InvBuildSync

CInit ==
  /\ Workers = {1, 2}
  /\ NB = 2
  /\ NK = 2
  /\ MemBudget = 1
  /\ Mutant = "none"

=============================================================================
