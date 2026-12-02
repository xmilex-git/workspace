----------------------- MODULE NestedHashBuildPhase2 -----------------------
(* PR #8863 (HEAD 5fa02e7204) review model of parallel Phase 2 feeding a nested
   HASHBUILD_PROC sink — the unmodeled/untraced extension noted in
   docs/tla/CBRD-28345/MAP.md:208:
     - hjoin_p2_px_try_start / set_hashbuild_append (src/query/query_hash_join.c:5704-5708)
     - hjoin_px_build_worker_create / insert / finish (query_hash_join.c:2348-2617)
     - hjoin_px_build_leader_append (query_hash_join.c:3161-3288)
     - hjoin_build_store_tuple / hjoin_build_shrink_resident (query_hash_join.c:1567-1688,1885-1941)
     - hjoin_build_end / hjoin_p2_px_finish / hjoin_p2_px_destroy (query_hash_join.c:2102-2201,5817-5910)

   Protocol:
     1. StartP2: inner hash join's Phase 1 already populated outer HASHBUILD_PROC
        state bs (0..|P1Pool| rows, resident or already spilled, optional live RTF).
        Leader sets hashbuild_append and spawns Workers. Each worker attempts to
        allocate w_rtf when bs->rtf != NULL (OOM is non-fatal: wRtfOn[w] = FALSE).
     2. WorkersRun: workers claim Phase 2 probe rows (P2Pool) concurrently, writing
        EVERY row into worker-private partition spill files wSpill[w][Part(r)] and
        setting bits in worker-private wRtfKeys[w] (ZERO mutation to shared bs).
        A worker error raises shared interrupt = "ERROR"; every worker closes (or
        on error destroys) its spill files in WorkerFinish(w).
     3. LeaderJoinAndMergeRtf: after ALL workers finish (wm->wait_workers()),
        leader aborts cleanly if interrupt # "NONE"; otherwise, if bs->rtf != NULL,
        OR-merges wRtfKeys across active workers (setting inFilter = TRUE) or
        aborts bs->rtf (pxRtfAborted = TRUE) if any active worker hit RTF OOM.
     4. AppendLoop (LeaderAppendStep): iterates p = 0..NumParts-1, w in Workers:
        - Fast handover (query_hash_join.c:3233): if p >= resParts and
          (~bsRtfOn \/ inFilter), moves wSpill[w][p] directly to extraBuildSpill[p].
        - Row-by-row store (query_hash_join.c:3241-3267): inserts rows into ht0
          (or buildSpill[p] if already spilled and p >= resParts, e.g., when
          shrink allocated a live RTF mid-append so bsRtfOn /\ ~inFilter!),
          updating live bsRtfKeys when ~inFilter, and shrinking resident_parts
          when Cardinality(ht0) > MemBudget (hjoin_build_shrink_resident).
        - LeaderAppendError models OOM / list-file error during append.
     5. LeaderAppendDone -> LeaderBuildEnd (hjoin_build_end) or LeaderAbortCleanup
        (hjoin_p2_px_destroy + hjoin_px_build_workers_destroy + hjoin_build_clear). *)

EXTENDS Integers, FiniteSets

CONSTANTS Workers, NumParts, P1Pool, P2Pool, MemBudget, Mutant

\* apalache-type: Workers Set(Str)
\* apalache-type: NumParts Int
\* apalache-type: P1Pool Set(Int)
\* apalache-type: P2Pool Set(Int)
\* apalache-type: MemBudget Int
\* apalache-type: Mutant Str
\* apalache-type: phase Str
\* apalache-type: p1Rows Set(Int)
\* apalache-type: p2Remaining Set(Int)
\* apalache-type: wantRtf Bool
\* apalache-type: bsSpilled Bool
\* apalache-type: resParts Int
\* apalache-type: ht0 Set(Int)
\* apalache-type: buildSpill Int -> Set(Int)
\* apalache-type: extraBuildSpill Int -> Set(Int)
\* apalache-type: bsRtfOn Bool
\* apalache-type: bsRtfLive Bool
\* apalache-type: bsRtfKeys Set(Int)
\* apalache-type: pxRtfAborted Bool
\* apalache-type: inFilter Bool
\* apalache-type: wState Str -> Str
\* apalache-type: wRtfOn Str -> Bool
\* apalache-type: wRtfKeys Str -> Set(Int)
\* apalache-type: wSpill Str -> (Int -> Set(Int))
\* apalache-type: wSpillOpen Str -> (Int -> Bool)
\* apalache-type: interrupt Str
\* apalache-type: appendPart Int
\* apalache-type: appendDoneW Set(Str)
\* apalache-type: didFast Bool
\* apalache-type: didRows Bool
\* apalache-type: didShrink Bool
\* apalache-type: outcome Str

VARIABLES phase, p1Rows, p2Remaining, wantRtf, bsSpilled, resParts,
          ht0, buildSpill, extraBuildSpill, bsRtfOn, bsRtfLive, bsRtfKeys,
          pxRtfAborted, inFilter, wState, wRtfOn, wRtfKeys, wSpill, wSpillOpen,
          interrupt, appendPart, appendDoneW, didFast, didRows, didShrink, outcome

vars == <<phase, p1Rows, p2Remaining, wantRtf, bsSpilled, resParts,
          ht0, buildSpill, extraBuildSpill, bsRtfOn, bsRtfLive, bsRtfKeys,
          pxRtfAborted, inFilter, wState, wRtfOn, wRtfKeys, wSpill, wSpillOpen,
          interrupt, appendPart, appendDoneW, didFast, didRows, didShrink, outcome>>

Parts == 0..(NumParts - 1)
AllRows == P1Pool \cup P2Pool
Part(r) == r % NumParts

CInit ==
  /\ Workers = {"w1", "w2"}
  /\ NumParts = 2
  /\ P1Pool = {1, 2}
  /\ P2Pool = {3, 4}
  /\ MemBudget = 2
  /\ Mutant = "none"

WorkerRows(w) == UNION { wSpill[w][p] : p \in Parts }
WorkerHasRows(w) == \E p \in Parts : wSpill[w][p] # {}
AllWorkerSpill == UNION { WorkerRows(w) : w \in Workers }
AllBsSpill == UNION { buildSpill[p] \cup extraBuildSpill[p] : p \in Parts }
BsAllRows == ht0 \cup AllBsSpill

ShrinkRes(rows, curRes) ==
  IF curRes = 0 \/ Cardinality(rows) <= MemBudget
  THEN curRes
  ELSE LET half == IF curRes <= 1 THEN 0 ELSE curRes \div 2
           kept == { r \in rows : Part(r) < half }
       IN IF half = 0 \/ Cardinality(kept) <= MemBudget
          THEN half
          ELSE 0

TypeOK ==
  /\ phase \in {"Init", "WorkersRun", "AppendLoop", "Appended", "AbortCleanup", "Done"}
  /\ p1Rows \in SUBSET P1Pool
  /\ p2Remaining \in SUBSET P2Pool
  /\ wantRtf \in BOOLEAN
  /\ bsSpilled \in BOOLEAN
  /\ resParts \in 0..NumParts
  /\ ht0 \in SUBSET AllRows
  /\ buildSpill \in [Parts -> SUBSET AllRows]
  /\ extraBuildSpill \in [Parts -> SUBSET AllRows]
  /\ bsRtfOn \in BOOLEAN
  /\ bsRtfLive \in BOOLEAN
  /\ bsRtfKeys \in SUBSET AllRows
  /\ pxRtfAborted \in BOOLEAN
  /\ inFilter \in BOOLEAN
  /\ wState \in [Workers -> {"Init", "Running", "Finished"}]
  /\ wRtfOn \in [Workers -> BOOLEAN]
  /\ wRtfKeys \in [Workers -> SUBSET P2Pool]
  /\ wSpill \in [Workers -> [Parts -> SUBSET P2Pool]]
  /\ wSpillOpen \in [Workers -> [Parts -> BOOLEAN]]
  /\ interrupt \in {"NONE", "ERROR"}
  /\ appendPart \in 0..NumParts
  /\ appendDoneW \in SUBSET Workers
  /\ didFast \in BOOLEAN
  /\ didRows \in BOOLEAN
  /\ didShrink \in BOOLEAN
  /\ outcome \in {"none", "ok", "error"}

Init ==
  /\ phase = "Init"
  /\ p1Rows = {}
  /\ p2Remaining = P2Pool
  /\ wantRtf = TRUE
  /\ bsSpilled = FALSE
  /\ resParts = NumParts
  /\ ht0 = {}
  /\ buildSpill = [p \in Parts |-> {}]
  /\ extraBuildSpill = [p \in Parts |-> {}]
  /\ bsRtfOn = FALSE
  /\ bsRtfLive = FALSE
  /\ bsRtfKeys = {}
  /\ pxRtfAborted = FALSE
  /\ inFilter = FALSE
  /\ wState = [w \in Workers |-> "Init"]
  /\ wRtfOn = [w \in Workers |-> FALSE]
  /\ wRtfKeys = [w \in Workers |-> {}]
  /\ wSpill = [w \in Workers |-> [p \in Parts |-> {}]]
  /\ wSpillOpen = [w \in Workers |-> [p \in Parts |-> FALSE]]
  /\ interrupt = "NONE"
  /\ appendPart = 0
  /\ appendDoneW = {}
  /\ didFast = FALSE
  /\ didRows = FALSE
  /\ didShrink = FALSE
  /\ outcome = "none"

(* hjoin_p2_px_try_start (root_xasl->type == HASHBUILD_PROC, set_hashbuild_append)
   + hjoin_px_build_worker_create(append = true).
   Captures all valid post-Phase-1 outer HASHBUILD_PROC states:
   - unspilled (resParts = NumParts, ht0 = p1Rows, optional live RTF from parallel Phase 1)
   - spilled   (resParts < NumParts, ht0 = part < resParts, buildSpill = part >= resParts,
                optional live RTF or aborted RTF). *)
StartP2 ==
  /\ phase = "Init"
  /\ \E p1 \in SUBSET P1Pool,
        wRtf \in BOOLEAN,
        sp \in BOOLEAN,
        rp \in 0..NumParts,
        rtfOn \in BOOLEAN,
        rtfAb \in BOOLEAN,
        wRtfAlloc \in [Workers -> BOOLEAN] :
       /\ (~sp => rp = NumParts)
       /\ (sp => rp < NumParts /\ p1 # {})
       /\ Cardinality({ r \in p1 : Part(r) < rp }) <= MemBudget
       /\ (rtfOn => wRtf /\ ~rtfAb /\ p1 # {})
       /\ (~wRtf => ~rtfOn /\ ~rtfAb)
       /\ \A w \in Workers : (~rtfOn => ~wRtfAlloc[w])
       /\ p1Rows' = p1
       /\ wantRtf' = wRtf
       /\ bsSpilled' = sp
       /\ resParts' = rp
       /\ ht0' = { r \in p1 : Part(r) < rp }
       /\ buildSpill' = [p \in Parts |-> IF p >= rp THEN { r \in p1 : Part(r) = p } ELSE {}]
       /\ extraBuildSpill' = [p \in Parts |-> {}]
       /\ bsRtfOn' = rtfOn
       /\ bsRtfLive' = rtfOn
       /\ bsRtfKeys' = IF rtfOn THEN p1 ELSE {}
       /\ pxRtfAborted' = rtfAb
       /\ wRtfOn' = wRtfAlloc
  /\ p2Remaining' = P2Pool
  /\ inFilter' = FALSE
  /\ wState' = [w \in Workers |-> "Running"]
  /\ wRtfKeys' = [w \in Workers |-> {}]
  /\ wSpill' = [w \in Workers |-> [p \in Parts |-> {}]]
  /\ wSpillOpen' = [w \in Workers |-> [p \in Parts |-> FALSE]]
  /\ interrupt' = "NONE"
  /\ appendPart' = 0
  /\ appendDoneW' = {}
  /\ didFast' = FALSE
  /\ didRows' = FALSE
  /\ didShrink' = FALSE
  /\ outcome' = "none"
  /\ phase' = "WorkersRun"

(* hjoin_p2_worker_task::run_one_wave -> hjoin_px_build_worker_insert(append = true):
   worker claims a Phase 2 row and writes it exclusively to wSpill[w][Part(r)]
   and wRtfKeys[w]. Shared bs is untouched. *)
WorkerInsert(w) ==
  /\ phase = "WorkersRun"
  /\ wState[w] = "Running"
  /\ interrupt = "NONE"
  /\ p2Remaining # {}
  /\ \E r \in p2Remaining :
       LET p == Part(r)
       IN /\ p2Remaining' = p2Remaining \ {r}
          /\ wSpill' = [wSpill EXCEPT ![w][p] = @ \cup {r}]
          /\ wSpillOpen' = [wSpillOpen EXCEPT ![w][p] = TRUE]
          /\ wRtfKeys' = IF wRtfOn[w]
                         THEN [wRtfKeys EXCEPT ![w] = @ \cup {r}]
                         ELSE wRtfKeys
  /\ UNCHANGED <<phase, p1Rows, wantRtf, bsSpilled, resParts,
                 ht0, buildSpill, extraBuildSpill, bsRtfOn, bsRtfLive, bsRtfKeys,
                 pxRtfAborted, inFilter, wState, wRtfOn, interrupt,
                 appendPart, appendDoneW, didFast, didRows, didShrink, outcome>>

(* Worker hits execution error or user cancel in run_one_wave / worker_insert. *)
WorkerError(w) ==
  /\ phase = "WorkersRun"
  /\ wState[w] = "Running"
  /\ interrupt = "NONE"
  /\ IF Mutant = "swallow_error"
     THEN /\ interrupt' = "NONE"
          /\ wState' = [wState EXCEPT ![w] = "Finished"]
          /\ wSpill' = [wSpill EXCEPT ![w] = [p \in Parts |-> {}]]
          /\ wSpillOpen' = [wSpillOpen EXCEPT ![w] = [p \in Parts |-> FALSE]]
     ELSE /\ interrupt' = "ERROR"
          /\ UNCHANGED <<wState, wSpill, wSpillOpen>>
  /\ UNCHANGED <<phase, p1Rows, p2Remaining, wantRtf, bsSpilled, resParts,
                 ht0, buildSpill, extraBuildSpill, bsRtfOn, bsRtfLive, bsRtfKeys,
                 pxRtfAborted, inFilter, wRtfOn, wRtfKeys,
                 appendPart, appendDoneW, didFast, didRows, didShrink, outcome>>

(* hjoin_px_build_worker_finish (called from result_handler::write_finalize):
   on error destroys worker's own spill lists; on success closes them for leader. *)
WorkerFinish(w) ==
  /\ phase = "WorkersRun"
  /\ wState[w] = "Running"
  /\ (p2Remaining = {} \/ interrupt # "NONE")
  /\ wState' = [wState EXCEPT ![w] = "Finished"]
  /\ IF interrupt # "NONE"
     THEN /\ wSpill' = [wSpill EXCEPT ![w] = [p \in Parts |-> {}]]
          /\ wSpillOpen' = [wSpillOpen EXCEPT ![w] = [p \in Parts |-> FALSE]]
          /\ wRtfOn' = [wRtfOn EXCEPT ![w] = FALSE]
          /\ wRtfKeys' = [wRtfKeys EXCEPT ![w] = {}]
     ELSE UNCHANGED <<wSpill, wSpillOpen, wRtfOn, wRtfKeys>>
  /\ UNCHANGED <<phase, p1Rows, p2Remaining, wantRtf, bsSpilled, resParts,
                 ht0, buildSpill, extraBuildSpill, bsRtfOn, bsRtfLive, bsRtfKeys,
                 pxRtfAborted, inFilter, interrupt,
                 appendPart, appendDoneW, didFast, didRows, didShrink, outcome>>

(* hjoin_p2_px_finish (wait_workers) -> result_handler::read ->
   hjoin_px_build_leader_append RTF merge/abort block (query_hash_join.c:3180-3219). *)
LeaderJoinAndMergeRtf ==
  /\ phase = "WorkersRun"
  /\ ((\A w \in Workers : wState[w] = "Finished") \/ Mutant = "append_before_join")
  /\ IF interrupt # "NONE"
     THEN /\ phase' = "AbortCleanup"
          /\ UNCHANGED <<bsRtfOn, bsRtfLive, bsRtfKeys, pxRtfAborted, inFilter, appendPart, appendDoneW>>
     ELSE /\ IF bsRtfOn
             THEN LET mergeable == \A w \in Workers : (WorkerHasRows(w) => wRtfOn[w])
                  IN IF mergeable
                     THEN /\ bsRtfKeys' = IF Mutant = "drop_worker_rtf"
                                          THEN bsRtfKeys \cup UNION { wRtfKeys[w] : w \in Workers \ {"w2"} }
                                          ELSE bsRtfKeys \cup UNION { wRtfKeys[w] : w \in Workers }
                          /\ inFilter' = TRUE
                          /\ UNCHANGED <<bsRtfOn, bsRtfLive, pxRtfAborted>>
                     ELSE /\ bsRtfOn' = FALSE
                          /\ bsRtfLive' = FALSE
                          /\ bsRtfKeys' = {}
                          /\ pxRtfAborted' = TRUE
                          /\ inFilter' = FALSE
             ELSE /\ inFilter' = FALSE
                  /\ UNCHANGED <<bsRtfOn, bsRtfLive, bsRtfKeys, pxRtfAborted>>
          /\ appendPart' = 0
          /\ appendDoneW' = {}
          /\ phase' = "AppendLoop"
  /\ UNCHANGED <<p1Rows, p2Remaining, wantRtf, bsSpilled, resParts,
                 ht0, buildSpill, extraBuildSpill, wState, wRtfOn, wRtfKeys, wSpill, wSpillOpen,
                 interrupt, didFast, didRows, didShrink, outcome>>

(* hjoin_px_build_leader_append loop body (query_hash_join.c:3221-3269):
   processes one (appendPart, w) worker spill list per step. *)
LeaderAppendStep ==
  /\ phase = "AppendLoop"
  /\ appendPart < NumParts
  /\ \E w \in Workers \ appendDoneW :
       LET p == appendPart
           lst == wSpill[w][p]
           nextDoneW == appendDoneW \cup {w}
           advPart == (nextDoneW = Workers)
       IN /\ appendPart' = IF advPart THEN p + 1 ELSE p
          /\ appendDoneW' = IF advPart THEN {} ELSE nextDoneW
          /\ IF lst = {}
             THEN /\ wSpillOpen' = [wSpillOpen EXCEPT ![w][p] = FALSE]
                  /\ UNCHANGED <<bsSpilled, resParts, ht0, buildSpill, extraBuildSpill,
                                 bsRtfOn, bsRtfLive, bsRtfKeys, wSpill, didFast, didRows, didShrink>>
             ELSE /\ wSpill' = [wSpill EXCEPT ![w][p] = {}]
                  /\ wSpillOpen' = IF Mutant = "leak_worker_spill"
                                   THEN wSpillOpen
                                   ELSE [wSpillOpen EXCEPT ![w][p] = FALSE]
                  /\ IF p >= resParts /\ ((~bsRtfOn \/ inFilter) \/ Mutant = "fast_handover_unfiltered")
                     THEN (* Fast spill-list handover: query_hash_join.c:3233-3240 *)
                          /\ extraBuildSpill' = [extraBuildSpill EXCEPT ![p] = @ \cup lst]
                          /\ didFast' = TRUE
                          /\ UNCHANGED <<bsSpilled, resParts, ht0, buildSpill,
                                         bsRtfOn, bsRtfLive, bsRtfKeys, didRows, didShrink>>
                     ELSE (* Row-by-row store via hjoin_build_append_list -> hjoin_build_store_tuple *)
                          /\ didRows' = TRUE
                          /\ IF (~bsSpilled) \/ (p < resParts)
                             THEN LET candHt == ht0 \cup lst
                                      needShrink == (Cardinality(candHt) > MemBudget) /\ (Mutant # "no_shrink_budget")
                                  IN IF needShrink
                                     THEN LET newRes == ShrinkRes(candHt, resParts)
                                              allocRtf == (~bsSpilled) /\ (~pxRtfAborted) /\ wantRtf /\ (~bsRtfOn)
                                          IN /\ bsSpilled' = TRUE
                                             /\ resParts' = newRes
                                             /\ ht0' = { r \in candHt : Part(r) < newRes }
                                             /\ buildSpill' = IF Mutant = "skip_evict_to_spill"
                                                              THEN buildSpill
                                                              ELSE [q \in Parts |->
                                                                      IF q >= newRes
                                                                      THEN buildSpill[q] \cup { r \in candHt : Part(r) = q }
                                                                      ELSE buildSpill[q]]
                                             /\ bsRtfOn' = IF allocRtf THEN TRUE ELSE bsRtfOn
                                             /\ bsRtfLive' = IF allocRtf THEN TRUE ELSE bsRtfLive
                                             /\ bsRtfKeys' = IF allocRtf
                                                             THEN candHt
                                                             ELSE IF bsRtfLive /\ bsRtfOn /\ (~inFilter)
                                                                  THEN bsRtfKeys \cup lst
                                                                  ELSE bsRtfKeys
                                             /\ didShrink' = TRUE
                                             /\ UNCHANGED <<extraBuildSpill, didFast>>
                                     ELSE /\ ht0' = candHt
                                          /\ bsRtfKeys' = IF bsRtfLive /\ bsRtfOn /\ (~inFilter)
                                                          THEN bsRtfKeys \cup lst
                                                          ELSE bsRtfKeys
                                          /\ UNCHANGED <<bsSpilled, resParts, buildSpill, extraBuildSpill,
                                                         bsRtfOn, bsRtfLive, didFast, didShrink>>
                             ELSE (* Already spilled & p >= resParts, reached when bsRtfOn /\ ~inFilter *)
                                  /\ buildSpill' = [buildSpill EXCEPT ![p] = @ \cup lst]
                                  /\ bsRtfKeys' = IF bsRtfLive /\ bsRtfOn /\ (~inFilter)
                                                  THEN bsRtfKeys \cup lst
                                                  ELSE bsRtfKeys
                                  /\ UNCHANGED <<bsSpilled, resParts, ht0, extraBuildSpill,
                                                 bsRtfOn, bsRtfLive, didFast, didShrink>>
  /\ UNCHANGED <<phase, p1Rows, p2Remaining, wantRtf, pxRtfAborted, inFilter,
                 wState, wRtfOn, wRtfKeys, interrupt, outcome>>

(* OOM / list-file error during hjoin_px_build_leader_append (query_hash_join.c:3247,3263). *)
LeaderAppendError ==
  /\ phase = "AppendLoop"
  /\ appendPart < NumParts
  /\ interrupt' = "ERROR"
  /\ phase' = "AbortCleanup"
  /\ UNCHANGED <<p1Rows, p2Remaining, wantRtf, bsSpilled, resParts,
                 ht0, buildSpill, extraBuildSpill, bsRtfOn, bsRtfLive, bsRtfKeys,
                 pxRtfAborted, inFilter, wState, wRtfOn, wRtfKeys, wSpill, wSpillOpen,
                 appendPart, appendDoneW, didFast, didRows, didShrink, outcome>>

(* End of hjoin_px_build_leader_append + hjoin_px_build_workers_destroy (px_scan_result_handler.cpp:865). *)
LeaderAppendDone ==
  /\ phase = "AppendLoop"
  /\ appendPart = NumParts
  /\ IF Mutant = "stall_append"
     THEN UNCHANGED vars
     ELSE /\ wRtfOn' = [w \in Workers |-> FALSE]
          /\ wRtfKeys' = [w \in Workers |-> {}]
          /\ phase' = "Appended"
          /\ UNCHANGED <<p1Rows, p2Remaining, wantRtf, bsSpilled, resParts,
                         ht0, buildSpill, extraBuildSpill, bsRtfOn, bsRtfLive, bsRtfKeys,
                         pxRtfAborted, inFilter, wState, wSpill, wSpillOpen, interrupt,
                         appendPart, appendDoneW, didFast, didRows, didShrink, outcome>>

(* hjoin_build_end (query_hash_join.c:2102-2201): builds RTF from ht0 if
   unspilled and not already built/aborted, then marks finalized. *)
LeaderBuildEnd ==
  /\ phase = "Appended"
  /\ IF (~pxRtfAborted) /\ wantRtf /\ (~bsRtfOn) /\ (~bsSpilled) /\ ht0 # {}
     THEN /\ bsRtfOn' = TRUE
          /\ bsRtfKeys' = ht0
     ELSE UNCHANGED <<bsRtfOn, bsRtfKeys>>
  /\ outcome' = "ok"
  /\ phase' = "Done"
  /\ UNCHANGED <<p1Rows, p2Remaining, wantRtf, bsSpilled, resParts,
                 ht0, buildSpill, extraBuildSpill, bsRtfLive, pxRtfAborted, inFilter,
                 wState, wRtfOn, wRtfKeys, wSpill, wSpillOpen, interrupt,
                 appendPart, appendDoneW, didFast, didRows, didShrink>>

(* hjoin_p2_px_destroy -> read_finalize -> hjoin_px_build_workers_destroy + hjoin_build_clear. *)
LeaderAbortCleanup ==
  /\ phase = "AbortCleanup"
  /\ wSpill' = [w \in Workers |-> [p \in Parts |-> {}]]
  /\ wSpillOpen' = IF Mutant = "leak_worker_spill"
                   THEN wSpillOpen
                   ELSE [w \in Workers |-> [p \in Parts |-> FALSE]]
  /\ wRtfOn' = [w \in Workers |-> FALSE]
  /\ wRtfKeys' = [w \in Workers |-> {}]
  /\ ht0' = {}
  /\ buildSpill' = [p \in Parts |-> {}]
  /\ extraBuildSpill' = [p \in Parts |-> {}]
  /\ bsRtfOn' = FALSE
  /\ bsRtfLive' = FALSE
  /\ bsRtfKeys' = {}
  /\ outcome' = "error"
  /\ phase' = "Done"
  /\ UNCHANGED <<p1Rows, p2Remaining, wantRtf, bsSpilled, resParts,
                 pxRtfAborted, inFilter, wState, interrupt,
                 appendPart, appendDoneW, didFast, didRows, didShrink>>

DoneStutter ==
  /\ phase = "Done"
  /\ UNCHANGED vars

Next ==
  \/ StartP2
  \/ \E w \in Workers : WorkerInsert(w)
  \/ \E w \in Workers : WorkerError(w)
  \/ \E w \in Workers : WorkerFinish(w)
  \/ LeaderJoinAndMergeRtf
  \/ LeaderAppendStep
  \/ LeaderAppendError
  \/ LeaderAppendDone
  \/ LeaderBuildEnd
  \/ LeaderAbortCleanup
  \/ DoneStutter

Progress ==
  \/ StartP2
  \/ \E w \in Workers : WorkerInsert(w)
  \/ \E w \in Workers : WorkerFinish(w)
  \/ LeaderJoinAndMergeRtf
  \/ LeaderAppendStep
  \/ LeaderAppendDone
  \/ LeaderBuildEnd
  \/ LeaderAbortCleanup

Spec == Init /\ [][Next]_vars /\ WF_vars(Progress)

(* ==================== Safety & Liveness Claims ==================== *)

(* C1: Exact row conservation and partition placement on clean completion *)
NestedBuildExact ==
  (phase = "Done" /\ outcome = "ok") =>
    /\ BsAllRows = p1Rows \cup P2Pool
    /\ ht0 \cap AllBsSpill = {}
    /\ \A r \in ht0 : Part(r) < resParts
    /\ \A p \in Parts :
         /\ \A r \in buildSpill[p] \cup extraBuildSpill[p] : Part(r) = p /\ p >= resParts
         /\ buildSpill[p] \cap extraBuildSpill[p] = {}

(* C2: Complete RTF keys (zero false negatives) whenever bs->rtf is active *)
NestedRtfComplete ==
  (phase = "Done" /\ outcome = "ok" /\ bsRtfOn) =>
    (p1Rows \cup P2Pool) \subseteq bsRtfKeys

(* C3: Leader never mutates bs or tears down while any worker is still running *)
NestedNoRace ==
  phase \in {"AppendLoop", "Appended", "AbortCleanup", "Done"} =>
    \A w \in Workers : wState[w] = "Finished"

(* C4: Clean worker spill teardown and error propagation on all exits *)
NestedCleanTeardown ==
  phase = "Done" =>
    /\ \A w \in Workers, p \in Parts : (~wSpillOpen[w][p]) /\ wSpill[w][p] = {}
    /\ \A w \in Workers : (~wRtfOn[w]) /\ wRtfKeys[w] = {}

NestedErrorHonored ==
  /\ (phase = "Done" /\ outcome = "ok") => (interrupt = "NONE" /\ p2Remaining = {})
  /\ (phase = "Done" /\ interrupt # "NONE") => outcome = "error"

(* C5: Resident HT strictly within MemBudget, and guaranteed termination *)
NestedMemBounded ==
  phase \in {"WorkersRun", "AppendLoop", "Appended", "Done"} =>
    Cardinality(ht0) <= MemBudget

NestedFinishes == <>(phase = "Done")

(* ==================== Witnesses ==================== *)

WitnessFastHandover ==
  ~(phase = "Done" /\ outcome = "ok" /\ didFast /\ didRows /\ bsRtfOn)

WitnessMidAppendShrink ==
  ~(phase = "Done" /\ outcome = "ok" /\ didShrink /\ bsSpilled /\ bsRtfOn /\ ~inFilter)

WitnessWorkerRtfOomAbort ==
  ~(phase = "Done" /\ outcome = "ok" /\ pxRtfAborted /\ ~bsRtfOn)

WitnessEmptyP1Resident ==
  ~(phase = "Done" /\ outcome = "ok" /\ p1Rows = {} /\ ~bsSpilled /\ bsRtfOn)

WitnessErrorCleanup ==
  ~(phase = "Done" /\ outcome = "error" /\ interrupt = "ERROR")

(* ==================== Apalache Inductive Invariant ==================== *)

WorkerDisjoint ==
  /\ \A w \in Workers, p \in Parts :
       /\ \A r \in wSpill[w][p] : Part(r) = p
       /\ (wSpill[w][p] # {} => wSpillOpen[w][p])
  /\ \A w1 \in Workers, w2 \in Workers, p \in Parts :
       w1 # w2 => wSpill[w1][p] \cap wSpill[w2][p] = {}

BsPartitionOK ==
  /\ (~bsSpilled => resParts = NumParts /\ AllBsSpill = {})
  /\ (bsSpilled => resParts < NumParts)
  /\ ht0 \cap AllBsSpill = {}
  /\ \A r \in ht0 : Part(r) < resParts
  /\ \A p \in Parts :
       /\ \A r \in buildSpill[p] \cup extraBuildSpill[p] : Part(r) = p /\ p >= resParts
       /\ buildSpill[p] \cap extraBuildSpill[p] = {}

IndInv ==
  /\ TypeOK
  /\ NestedNoRace
  /\ NestedCleanTeardown
  /\ NestedErrorHonored
  /\ NestedMemBounded
  /\ (phase = "Init" =>
       /\ p1Rows = {} /\ p2Remaining = P2Pool /\ ht0 = {} /\ AllBsSpill = {}
       /\ ~bsSpilled /\ resParts = NumParts /\ ~bsRtfOn /\ ~bsRtfLive /\ bsRtfKeys = {}
       /\ ~pxRtfAborted /\ ~inFilter /\ interrupt = "NONE" /\ outcome = "none"
       /\ \A w \in Workers : wState[w] = "Init" /\ ~wRtfOn[w] /\ wRtfKeys[w] = {}
            /\ \A p \in Parts : wSpill[w][p] = {} /\ ~wSpillOpen[w][p])
  /\ (phase = "WorkersRun" =>
       /\ outcome = "none"
       /\ \A w \in Workers : wState[w] \in {"Running", "Finished"}
       /\ (interrupt = "NONE" =>
            /\ BsPartitionOK
            /\ WorkerDisjoint
            /\ BsAllRows = p1Rows
            /\ p2Remaining \cup AllWorkerSpill = P2Pool
            /\ p2Remaining \cap AllWorkerSpill = {}
            /\ ((\E w \in Workers : wState[w] = "Finished") => p2Remaining = {})
            /\ (bsRtfOn => bsRtfLive /\ p1Rows \subseteq bsRtfKeys)
            /\ \A w \in Workers :
                 /\ (wRtfOn[w] => wRtfKeys[w] = WorkerRows(w))
                 /\ (~wRtfOn[w] => wRtfKeys[w] = {})))
  /\ (phase = "AppendLoop" =>
       /\ outcome = "none"
       /\ interrupt = "NONE"
       /\ p2Remaining = {}
       /\ BsPartitionOK
       /\ WorkerDisjoint
       /\ BsAllRows \cup AllWorkerSpill = p1Rows \cup P2Pool
       /\ BsAllRows \cap AllWorkerSpill = {}
       /\ \A w \in Workers, p \in Parts :
            (p < appendPart \/ (p = appendPart /\ w \in appendDoneW)) =>
              (wSpill[w][p] = {} /\ ~wSpillOpen[w][p])
       /\ (bsRtfOn => bsRtfLive)
       /\ (inFilter => bsRtfOn)
       /\ (bsRtfOn /\ inFilter => (p1Rows \cup P2Pool) \subseteq bsRtfKeys)
       /\ (bsRtfOn /\ ~inFilter => BsAllRows \subseteq bsRtfKeys))
  /\ (phase = "Appended" =>
       /\ outcome = "none"
       /\ interrupt = "NONE"
       /\ p2Remaining = {}
       /\ appendPart = NumParts
       /\ BsPartitionOK
       /\ BsAllRows = p1Rows \cup P2Pool
       /\ \A w \in Workers, p \in Parts : wSpill[w][p] = {} /\ ~wSpillOpen[w][p]
       /\ \A w \in Workers : ~wRtfOn[w] /\ wRtfKeys[w] = {}
       /\ (bsRtfOn => (p1Rows \cup P2Pool) \subseteq bsRtfKeys))
  /\ (phase = "AbortCleanup" =>
       /\ outcome = "none"
       /\ interrupt = "ERROR")
  /\ (phase = "Done" =>
       /\ outcome \in {"ok", "error"}
       /\ (outcome = "ok" =>
            /\ BsPartitionOK
            /\ NestedBuildExact
            /\ NestedRtfComplete))
=============================================================================
