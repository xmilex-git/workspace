--------------------------- MODULE PeekReprFetch ---------------------------
(* A fixed heap scan reads rows it peeked in the page it holds (CBRD-29127,
   develop 260f0ef2c6).

   heap_attrinfo_read_dbvalues reads a record's representation id, fetches
   that representation when its attribute cache holds neither it nor the
   class's last one (heap_attrinfo_recache -> heap_classrepr_get), and then
   reads the values.  A fetch that misses the class representation cache reads
   the class record (heap_classrepr_get_from_record -> heap_get_class_record),
   whose pgbuf_ordered_fix may let go of the heap page this thread holds and
   fix it again (page_was_unfixed): meanwhile another session may change the
   page (its LSA moves, records move: Modify) and the buffer pool may load it
   into another frame (Move).  A pointer peeked before the let-go reads valid
   bytes only when the page is in the same frame with the same LSA.

   One page of N rows, one scanning thread, read by either path:
     "row"    scan_next_heap_scan_rows (and px_scan_slot_iterator.cpp
              next_qualified_slot_with_peek, the same steps): peek a row,
              filter it with the predicate cache, read the rest cache, emit;
              restart the row as a COPY when its page changed.
     "batch"  the chain path (qexec_batch_scan_chain, the px worker's batch
              loop): learn representations with nothing collected, collect
              the page's rows (all peeked), evaluate the filter (row kids read
              the predicate cache), then the projection reads both caches per
              selected row (scan_batch_row_values) and emits it; a chunk
              handed back goes to the row path.

   Open decisions are constants:
     InCall    where the read itself is protected: "none" (develop),
               "producer" (heap_attrinfo_read_dbvalues copies a peeked record
               before the fetch and reads the copy), "caller" (the scan copies
               the row into its scan cache area before a read that fetches,
               as PR 9307 does for the statistics scans)
     RowCheck  the row path's test after a read: "lsa" (develop,
               PGBUF_IS_PAGE_CHANGED), "frame_lsa" (frame or LSA changed),
               "flag" (page_was_unfixed)
     BatchFix  "none" (develop), "hit" (a representation the plan learned
               stays pinned in the class representation cache and one the
               cache cannot keep is not learned, so the batch's fetches never
               miss), "resume" (after each read: a let-go hands the rows from
               the current one to the row path), "whole" (the same from the
               chunk's first row)
     EvalCheck the batch filter's row-kid loop stops at a let-go
     FI        "none" (the code: a let-go needs a miss), "miss" (fault
               injection 900001 moved to the miss: every miss lets go),
               "recache" (900001 as PR 9307 places it: every fetch through
               heap_attrinfo_recache lets go, a cache hit too)
*)
EXTENDS Naturals, FiniteSets

CONSTANTS N, ReprSet, Paths, InCall, RowCheck, BatchFix, EvalCheck,
          EvalReads, PlanFilter, Cacheable, NeedsVec, FI, MaxEnv, Mutant

ASSUME Assm ==
  /\ N \in Nat /\ N >= 1
  /\ "L" \in ReprSet
  /\ Paths \subseteq {"row", "batch"} /\ Paths # {}
  /\ InCall \in {"none", "producer", "caller"}
  /\ RowCheck \in {"lsa", "frame_lsa", "flag"}
  /\ BatchFix \in {"none", "hit", "resume", "whole"}
  /\ EvalCheck \in BOOLEAN /\ EvalReads \in BOOLEAN /\ PlanFilter \in BOOLEAN
  /\ Cacheable \in BOOLEAN /\ NeedsVec \in BOOLEAN
  /\ FI \in {"none", "miss", "recache"}
  /\ MaxEnv \in Nat
  /\ Mutant \in {"none", "copy_always"}

Rows == 1..N
Caches == {"pred", "rest"}
NONE == [k |-> "none", f |-> 0, l |-> 0]
COPY == [k |-> "copy", f |-> 0, l |-> 0]    \* the scan cache area
PCOPY == [k |-> "pcopy", f |-> 0, l |-> 0]  \* the producer's copy in the attribute cache

VARIABLES
  path,       \* "row" | "batch": the scan's path (a choice of the plan)
  repr,       \* [Rows -> ReprSet]: each row's representation (fixed)
  qual,       \* [Rows -> BOOLEAN]: whether the filter keeps the row (fixed)
  frame,      \* the buffer frame the page is in
  lsa,        \* the page's LSA
  fixed,      \* the scanning thread holds the page
  flag,       \* page_was_unfixed of the scan cache's watcher
  ccache,     \* the representations the class representation cache holds
  acache,     \* [Caches -> ReprSet]: each attribute cache's read representation
  plan,       \* the representations the batch plan decodes
  learnStop,  \* the plan refused a representation: the walk stops before it
  pc,         \* the scanning thread's step
  r,          \* row path: the current row
  j,          \* batch: the current row of the chunk
  coll,       \* batch: rows 1..coll are in the chunk
  rowStart,   \* batch: the first row after the chunk
  sel,        \* batch: the selected rows of the chunk
  ptr,        \* [Rows -> pointer]: where each row's record is read from
  ref,        \* row path: the frame and LSA when the row was peeked
  mode,       \* row path: "PEEK" | "COPY" (is_peeking)
  vptr,       \* [Caches -> pointer]: where each cache's values point
  vecp,       \* batch: where the plan's pointed vectors point
  rd,         \* the read in progress: cache, row, source, return step
  envLeft,    \* environment budget (Modify, Move)
  emitted,    \* ghost: [Rows -> Nat] times each row went out
  chunkEmitted, \* ghost: a row of the chunk went out
  stale,      \* ghost: a read through a pointer whose bytes were gone
  copies,     \* ghost: record copies made for a fetch
  fetches,    \* ghost: representation fetches
  badRestart, \* ghost: a row restarted though its page neither changed nor moved
  fbAfterEmit \* ghost: a chunk was handed back after part of it went out

vars == <<path, repr, qual, frame, lsa, fixed, flag, ccache, acache, plan, learnStop, pc, r, j, coll,
          rowStart, sel, ptr, ref, mode, vptr, vecp, rd, envLeft, emitted, chunkEmitted, stale, copies,
          fetches, badRestart, fbAfterEmit>>

PagePtr == [k |-> "page", f |-> frame, l |-> lsa]
Valid(p) == p.k # "page" \/ (p.f = frame /\ p.l = lsa)
Needs(c, i) == repr[i] # "L" /\ repr[i] # acache[c]
Load(R) == IF Cacheable THEN ccache \cup {R} ELSE ccache
Changed == CASE RowCheck = "lsa" -> lsa # ref.l
             [] RowCheck = "frame_lsa" -> lsa # ref.l \/ frame # ref.f
             [] RowCheck = "flag" -> flag

Min(S) == CHOOSE x \in S : \A y \in S : x <= y

TypeOK ==
  /\ path \in {"row", "batch"}
  /\ fixed \in BOOLEAN /\ flag \in BOOLEAN /\ stale \in BOOLEAN
  /\ ccache \subseteq ReprSet /\ plan \subseteq ReprSet
  /\ acache \in [Caches -> ReprSet]
  /\ r \in Rows /\ j \in Rows /\ coll \in 0..N /\ rowStart \in 1..(N + 1)
  /\ mode \in {"PEEK", "COPY"}
  /\ emitted \in [Rows -> Nat]
  /\ copies \in Nat /\ fetches \in Nat /\ envLeft \in 0..MaxEnv

-----------------------------------------------------------------------------
(* The read: heap_attrinfo_read_dbvalues (heap_file.c) on cache c, row i.  The
   caller's copy ("caller") is taken in the step that starts the read. *)

StartRead(c, i, ret) ==
  LET copyNow == InCall = "caller" /\ Needs(c, i) /\ ptr[i].k = "page"
      src == IF copyNow THEN COPY ELSE ptr[i]
  \* dead-ok: counted per call site: BEval's call is unreached where EvalReads is FALSE (opt-resume-fi-recache-c1c2)
  IN /\ rd' = [c |-> c, i |-> i, src |-> src, ret |-> ret]
     /\ ptr' = IF copyNow THEN [ptr EXCEPT ![i] = COPY] ELSE ptr
     /\ copies' = IF copyNow THEN copies + 1 ELSE copies
     /\ stale' = (stale \/ (copyNow /\ ~Valid(ptr[i])))
     /\ pc' = "rd_hdr"

\* OR_GET_MVCC_REPID (recdes->data), then the recache decision
RdHdr ==
  /\ pc = "rd_hdr"
  /\ LET R == repr[rd.i]
         fetch == R # "L" /\ R # acache[rd.c]
         pcopy == rd.src.k = "page" /\ ((InCall = "producer" /\ fetch) \/ Mutant = "copy_always")
     IN /\ stale' = (stale \/ ~Valid(rd.src))
        /\ rd' = IF pcopy THEN [rd EXCEPT !.src = PCOPY] ELSE rd
        /\ copies' = IF pcopy THEN copies + 1 ELSE copies
        /\ fetches' = IF fetch THEN fetches + 1 ELSE fetches
        /\ acache' = IF R = "L" THEN [acache EXCEPT ![rd.c] = "L"] ELSE acache
        /\ pc' = IF fetch THEN "rd_fetch" ELSE "rd_val"
  /\ UNCHANGED <<path, repr, qual, frame, lsa, fixed, flag, ccache, plan, learnStop, r, j, coll, rowStart,
                 sel, ptr, ref, mode, vptr, vecp, envLeft, emitted, chunkEmitted, badRestart,
                 fbAfterEmit>>

\* heap_classrepr_get: a hit, or a miss whose class record fix got its latch at once
RdFetchHeld ==
  /\ pc = "rd_fetch"
  /\ LET R == repr[rd.i] IN
       /\ FI # "recache"
       /\ ~(FI = "miss" /\ R \notin ccache)
       \* dead-ok: FI recache lets every fetch through heap_attrinfo_recache go (opt-resume-fi-recache-c1c2)
       /\ acache' = [acache EXCEPT ![rd.c] = R]
       /\ ccache' = Load(R)
  /\ pc' = "rd_val"
  /\ UNCHANGED <<path, repr, qual, frame, lsa, fixed, flag, plan, learnStop, r, j, coll, rowStart, sel, ptr,
                 ref, mode, vptr, vecp, rd, envLeft, emitted, chunkEmitted, stale, copies, fetches, badRestart,
                 fbAfterEmit>>

\* a miss whose ordered fix of the class record page lets go of the heap page
RdFetchLetGo ==
  /\ pc = "rd_fetch"
  /\ FI = "recache" \/ repr[rd.i] \notin ccache
  \* dead-ok: unreached in develop-batch-common, the finding it records: a column plan whose cache keeps its representations never misses in a read
  /\ fixed' = FALSE
  /\ pc' = "rd_wait"
  /\ UNCHANGED <<path, repr, qual, frame, lsa, flag, ccache, acache, plan, learnStop, r, j, coll, rowStart,
                 sel, ptr, ref, mode, vptr, vecp, rd, envLeft, emitted, chunkEmitted, stale, copies, fetches,
                 badRestart, fbAfterEmit>>

\* the ordered fix fixes the heap page again (page_was_unfixed)
RdRefix ==
  /\ pc = "rd_wait"
  /\ LET R == repr[rd.i] IN
       \* dead-ok: RdRefix is unreached in develop-batch-common, the finding it records (see RdFetchLetGo)
       /\ acache' = [acache EXCEPT ![rd.c] = R]
       /\ ccache' = Load(R)
  /\ fixed' = TRUE
  /\ flag' = TRUE
  /\ pc' = "rd_val"
  /\ UNCHANGED <<path, repr, qual, frame, lsa, plan, learnStop, r, j, coll, rowStart, sel, ptr, ref, mode,
                 vptr, vecp, rd, envLeft, emitted, chunkEmitted, stale, copies, fetches, badRestart,
                 fbAfterEmit>>

\* heap_attrinfo_read_dbvalues_with_oos_prefetch: the values, from the source
RdVal ==
  /\ pc = "rd_val"
  /\ stale' = (stale \/ ~Valid(rd.src))
  /\ vptr' = [vptr EXCEPT ![rd.c] = rd.src]
  /\ pc' = rd.ret
  /\ UNCHANGED <<path, repr, qual, frame, lsa, fixed, flag, ccache, acache, plan, learnStop, r, j, coll,
                 rowStart, sel, ptr, ref, mode, vecp, rd, envLeft, emitted, chunkEmitted, copies, fetches,
                 badRestart, fbAfterEmit>>

-----------------------------------------------------------------------------
(* The environment while the page is let go *)

EnvModify ==   \* another session changes the page: records move (spage compaction)
  /\ ~fixed /\ envLeft > 0
  /\ lsa' = lsa + 1 /\ envLeft' = envLeft - 1
  /\ UNCHANGED <<path, repr, qual, frame, fixed, flag, ccache, acache, plan, learnStop, pc, r, j, coll,
                 rowStart, sel, ptr, ref, mode, vptr, vecp, rd, emitted, chunkEmitted, stale, copies,
                 fetches, badRestart, fbAfterEmit>>

EnvMove ==     \* the unfixed page is replaced and read again into another frame
  /\ ~fixed /\ envLeft > 0
  /\ frame' = frame + 1 /\ envLeft' = envLeft - 1
  /\ UNCHANGED <<path, repr, qual, lsa, fixed, flag, ccache, acache, plan, learnStop, pc, r, j, coll,
                 rowStart, sel, ptr, ref, mode, vptr, vecp, rd, emitted, chunkEmitted, stale, copies,
                 fetches, badRestart, fbAfterEmit>>

-----------------------------------------------------------------------------
(* The row path: scan_next_heap_scan_rows *)

RowFrom(i) ==   \* the row path takes the page from row i (scan_batch_page_rowmode)
  \* dead-ok: counted per call site: BCollect's and AfterChunk's calls need a refused representation (full-cache cfg), BEvChk's needs EvalCheck and ProjCheck's needs BatchFix resume|whole (mutant-opt-resume-*, mutant-opt-whole)
  /\ r' = i /\ mode' = "PEEK" /\ pc' = "r_peek"

Restart ==      \* is_peeking = COPY; goto restart_scan_oid
  \* dead-ok: Restart's body counted per call site: RChk2's call needs the rest read to let go, a miss right after the predicate read of the same row loaded that representation, so only when the cache cannot keep it (full-cache cfg); in develop-batch-common no read lets go
  /\ mode' = "COPY"
  /\ badRestart' = (badRestart \/ (lsa = ref.l /\ frame = ref.f))
  /\ pc' = "r_peek"

RPeek ==        \* heap_next (PEEK | COPY); LSA_COPY (&ref_lsa, ...)
  /\ pc = "r_peek"
  /\ ptr' = [ptr EXCEPT ![r] = IF mode = "PEEK" THEN PagePtr ELSE COPY]
  /\ ref' = [f |-> frame, l |-> lsa]
  /\ flag' = IF RowCheck = "flag" THEN FALSE ELSE flag
  /\ vptr' = [c \in Caches |-> NONE]
  /\ pc' = "r_pred"
  /\ UNCHANGED <<path, repr, qual, frame, lsa, fixed, ccache, acache, plan, learnStop, r, j, coll, rowStart,
                 sel, mode, vecp, rd, envLeft, emitted, chunkEmitted, stale, copies, fetches, badRestart,
                 fbAfterEmit>>

RPred ==        \* eval_data_filter: the predicate cache's read
  /\ pc = "r_pred"
  /\ StartRead("pred", r, "r_chk1")
  /\ UNCHANGED <<path, repr, qual, frame, lsa, fixed, flag, ccache, acache, plan, learnStop, r, j, coll,
                 rowStart, sel, ref, mode, vptr, vecp, envLeft, emitted, chunkEmitted, fetches, badRestart,
                 fbAfterEmit>>

RChk1 ==        \* the filter's verdict, then the check after eval_data_filter
  /\ pc = "r_chk1"
  /\ IF mode = "PEEK" /\ Changed
       \* dead-ok: no read lets go in develop-batch-common, so its row path never restarts
       THEN Restart /\ UNCHANGED r
       ELSE /\ pc' = IF qual[r] THEN "r_rest" ELSE "r_next"
            /\ UNCHANGED <<mode, badRestart, r>>
  /\ UNCHANGED <<path, repr, qual, frame, lsa, fixed, flag, ccache, acache, plan, learnStop, j, coll, rowStart,
                 sel, ptr, ref, vptr, vecp, rd, envLeft, emitted, chunkEmitted, stale, copies, fetches,
                 fbAfterEmit>>

RRest ==        \* heap_attrinfo_read_dbvalues on the rest cache
  /\ pc = "r_rest"
  /\ StartRead("rest", r, "r_chk2")
  /\ UNCHANGED <<path, repr, qual, frame, lsa, fixed, flag, ccache, acache, plan, learnStop, r, j, coll,
                 rowStart, sel, ref, mode, vptr, vecp, envLeft, emitted, chunkEmitted, fetches, badRestart,
                 fbAfterEmit>>

RChk2 ==
  /\ pc = "r_chk2"
  /\ IF mode = "PEEK" /\ Changed
       \* dead-ok: see Restart: the rest read lets go only when the cache cannot keep the representation (full-cache cfg)
       THEN Restart /\ UNCHANGED r
       ELSE pc' = "r_out" /\ UNCHANGED <<mode, badRestart, r>>
  /\ UNCHANGED <<path, repr, qual, frame, lsa, fixed, flag, ccache, acache, plan, learnStop, j, coll, rowStart,
                 sel, ptr, ref, vptr, vecp, rd, envLeft, emitted, chunkEmitted, stale, copies, fetches,
                 fbAfterEmit>>

ROut ==         \* fetch_val_list (PEEK) and the tuple: both caches' values
  /\ pc = "r_out"
  /\ stale' = (stale \/ ~Valid(vptr["pred"]) \/ ~Valid(vptr["rest"]))
  /\ emitted' = [emitted EXCEPT ![r] = @ + 1]
  /\ mode' = "PEEK"
  /\ pc' = "r_next"
  /\ UNCHANGED <<path, repr, qual, frame, lsa, fixed, flag, ccache, acache, plan, learnStop, r, j, coll,
                 rowStart, sel, ptr, ref, vptr, vecp, rd, envLeft, chunkEmitted, copies, fetches, badRestart,
                 fbAfterEmit>>

RNext ==
  /\ pc = "r_next"
  /\ IF r = N THEN pc' = "done" /\ UNCHANGED r ELSE r' = r + 1 /\ pc' = "r_peek"
  /\ UNCHANGED <<path, repr, qual, frame, lsa, fixed, flag, ccache, acache, plan, learnStop, j, coll, rowStart,
                 sel, ptr, ref, mode, vptr, vecp, rd, envLeft, emitted, chunkEmitted, stale, copies, fetches,
                 badRestart, fbAfterEmit>>

-----------------------------------------------------------------------------
(* The batch chain path *)

FirstUnknown == Min({k \in Rows : repr[k] \notin plan})
LearnDone == ~PlanFilter \/ learnStop \/ \A k \in Rows : repr[k] \in plan
Accept(R, cc) == ~(BatchFix = "hit" /\ R \notin cc)

LearnDecide(R, cc) ==
  \* dead-ok: counted per call site: BLearnHeld's call is unreached under FI miss (fi-miss cfg), where every learn is a miss that lets go
  /\ plan' = IF Accept(R, cc) THEN plan \cup {R} ELSE plan
  /\ learnStop' = ~Accept(R, cc)

\* scan_batch_collect_chunk -> expr_batch_plan_learn_repr -> heap_classrepr_get, nothing collected
BLearnHeld ==
  /\ pc = "b_learn" /\ ~LearnDone
  /\ LET R == repr[FirstUnknown] IN
       /\ ~(FI = "miss" /\ R \notin ccache)
       \* dead-ok: BLearnHeld is unreached under FI miss (fi-miss cfg)
       /\ ccache' = Load(R)
       /\ LearnDecide(R, Load(R))
  \* dead-ok: BLearnHeld is unreached under FI miss (fi-miss cfg)
  /\ UNCHANGED <<path, repr, qual, frame, lsa, fixed, flag, acache, pc, r, j, coll, rowStart, sel, ptr, ref,
                 mode, vptr, vecp, rd, envLeft, emitted, chunkEmitted, stale, copies, fetches, badRestart,
                 fbAfterEmit>>

BLearnLetGo ==
  /\ pc = "b_learn" /\ ~LearnDone
  /\ repr[FirstUnknown] \notin ccache
  /\ fixed' = FALSE /\ pc' = "b_lwait"
  /\ UNCHANGED <<path, repr, qual, frame, lsa, flag, ccache, acache, plan, learnStop, r, j, coll, rowStart,
                 sel, ptr, ref, mode, vptr, vecp, rd, envLeft, emitted, chunkEmitted, stale, copies, fetches,
                 badRestart, fbAfterEmit>>

BLearnRefix ==
  /\ pc = "b_lwait"
  /\ LET R == repr[FirstUnknown] IN
       /\ ccache' = Load(R)
       /\ LearnDecide(R, Load(R))
  /\ fixed' = TRUE /\ flag' = TRUE /\ pc' = "b_learn"
  /\ UNCHANGED <<path, repr, qual, frame, lsa, acache, r, j, coll, rowStart, sel, ptr, ref, mode, vptr, vecp,
                 rd, envLeft, emitted, chunkEmitted, stale, copies, fetches, badRestart, fbAfterEmit>>

\* heap_page_collect_visible: the rows up to the first representation the plan does not decode
BCollect ==
  /\ pc = "b_learn" /\ LearnDone
  /\ LET c == IF PlanFilter /\ \E k \in Rows : repr[k] \notin plan THEN FirstUnknown - 1 ELSE N IN
       /\ coll' = c
       /\ rowStart' = c + 1
       /\ ptr' = [k \in Rows |-> IF k <= c THEN PagePtr ELSE ptr[k]]
       /\ vecp' = PagePtr
       /\ IF c = 0
            \* dead-ok: the first row's representation refused: full-cache cfg
            THEN RowFrom(1) /\ UNCHANGED j
            ELSE /\ j' = 1 /\ pc' = IF EvalReads THEN "b_eval" ELSE "b_post"
                 /\ UNCHANGED <<r, mode>>
  /\ UNCHANGED <<path, repr, qual, frame, lsa, fixed, flag, ccache, acache, plan, learnStop, sel, ref, vptr, rd,
                 envLeft, emitted, chunkEmitted, stale, copies, fetches, badRestart, fbAfterEmit>>

Fallback(i) ==  \* EXPR_BATCH_FALLBACK: the row path from row i
  /\ RowFrom(i)
  \* dead-ok: Fallback's body counted per call site; see RowFrom
  /\ fbAfterEmit' = (fbAfterEmit \/ chunkEmitted)

AfterChunk ==   \* the rest of the page after the chunk
  IF rowStart <= N THEN RowFrom(rowStart) ELSE pc' = "done" /\ UNCHANGED <<r, mode>>

BEval ==        \* eb_run_chunk: a row kid's predicate cache read (heap_attrinfo_read_dbvalues_lazy)
  /\ pc = "b_eval"
  /\ StartRead("pred", j, "b_evchk")
  \* dead-ok: BEval is unreached where EvalReads is FALSE (opt-resume-fi-recache-c1c2)
  /\ UNCHANGED <<path, repr, qual, frame, lsa, fixed, flag, ccache, acache, plan, learnStop, r, j, coll,
                 rowStart, sel, ref, mode, vptr, vecp, envLeft, emitted, chunkEmitted, fetches, badRestart,
                 fbAfterEmit>>

BEvChk ==
  /\ pc = "b_evchk"
  /\ IF EvalCheck /\ flag
       \* dead-ok: EvalCheck belongs to the resume option (mutant-opt-resume-* cfgs)
       THEN Fallback(1) /\ UNCHANGED j
       ELSE IF j = coll THEN pc' = "b_post" /\ UNCHANGED <<j, r, mode, fbAfterEmit>>
            ELSE j' = j + 1 /\ pc' = "b_eval" /\ UNCHANGED <<r, mode, fbAfterEmit>>
  /\ UNCHANGED <<path, repr, qual, frame, lsa, fixed, flag, ccache, acache, plan, learnStop, coll, rowStart, sel,
                 ptr, ref, vptr, vecp, rd, envLeft, emitted, chunkEmitted, stale, copies, fetches, badRestart>>

BPost ==        \* expr_batch_run: page_was_unfixed hands the chunk back; else the selection
  /\ pc = "b_post"
  /\ IF flag
       THEN Fallback(1) /\ UNCHANGED <<j, sel>>
       ELSE LET s == {k \in 1..coll : qual[k]} IN
              /\ sel' = s
              /\ IF s = {} THEN AfterChunk /\ UNCHANGED j
                 ELSE j' = Min(s) /\ pc' = "b_proj" /\ UNCHANGED <<r, mode>>
              /\ UNCHANGED fbAfterEmit
  /\ UNCHANGED <<path, repr, qual, frame, lsa, fixed, flag, ccache, acache, plan, learnStop, coll, rowStart, ptr,
                 ref, vptr, vecp, rd, envLeft, emitted, chunkEmitted, stale, copies, fetches, badRestart>>

ProjCheck(next) ==
  IF BatchFix \in {"resume", "whole"} /\ flag
    THEN Fallback(IF BatchFix = "resume" THEN j ELSE 1)
         \* dead-ok: BatchFix resume|whole only (mutant-opt-resume-*, mutant-opt-whole)
         /\ UNCHANGED <<rd, ptr, copies, stale>>
    ELSE next /\ UNCHANGED <<r, mode, fbAfterEmit>>

BProj ==        \* scan_batch_row_values: the predicate cache's lazy read
  /\ pc = "b_proj"
  /\ StartRead("pred", j, "b_pchk1")
  /\ UNCHANGED <<path, repr, qual, frame, lsa, fixed, flag, ccache, acache, plan, learnStop, r, j, coll,
                 rowStart, sel, ref, mode, vptr, vecp, envLeft, emitted, chunkEmitted, fetches, badRestart,
                 fbAfterEmit>>

BPChk1 ==       \* then the rest cache's read
  /\ pc = "b_pchk1"
  /\ ProjCheck(StartRead("rest", j, "b_pchk2"))
  /\ UNCHANGED <<path, repr, qual, frame, lsa, fixed, flag, ccache, acache, plan, learnStop, j, coll, rowStart,
                 sel, ref, vptr, vecp, envLeft, emitted, chunkEmitted, fetches, badRestart>>

BPChk2 ==
  /\ pc = "b_pchk2"
  /\ ProjCheck(pc' = "b_emit" /\ UNCHANGED <<rd, ptr, copies, stale>>)
  /\ UNCHANGED <<path, repr, qual, frame, lsa, fixed, flag, ccache, acache, plan, learnStop, j, coll, rowStart,
                 sel, ref, vptr, vecp, envLeft, emitted, chunkEmitted, fetches, badRestart>>

BEmit ==        \* expr_batch_proj_row and st->emit: the values and the pointed vectors
  /\ pc = "b_emit"
  /\ stale' = (stale \/ ~Valid(vptr["pred"]) \/ ~Valid(vptr["rest"]) \/ (NeedsVec /\ ~Valid(vecp)))
  /\ emitted' = [emitted EXCEPT ![j] = @ + 1]
  /\ chunkEmitted' = TRUE
  /\ LET rest == {k \in sel : k > j} IN
       IF rest = {} THEN AfterChunk /\ UNCHANGED j
       ELSE j' = Min(rest) /\ pc' = "b_proj" /\ UNCHANGED <<r, mode>>
  /\ UNCHANGED <<path, repr, qual, frame, lsa, fixed, flag, ccache, acache, plan, learnStop, coll, rowStart,
                 sel, ptr, ref, vptr, vecp, rd, envLeft, copies, fetches, badRestart, fbAfterEmit>>

-----------------------------------------------------------------------------

Init ==
  /\ path \in Paths
  /\ repr \in [Rows -> ReprSet]
  /\ qual \in [Rows -> BOOLEAN]
  /\ frame = 0 /\ lsa = 0 /\ fixed = TRUE /\ flag = FALSE
  /\ ccache = {"L"}
  /\ acache = [c \in Caches |-> "L"]
  /\ plan = {"L"} /\ learnStop = FALSE
  /\ pc = IF path = "row" THEN "r_peek" ELSE "b_learn"
  /\ r = 1 /\ j = 1 /\ coll = 0 /\ rowStart = 1 /\ sel = {}
  /\ ptr = [k \in Rows |-> NONE]
  /\ ref = [f |-> 0, l |-> 0]
  /\ mode = "PEEK"
  /\ vptr = [c \in Caches |-> NONE]
  /\ vecp = NONE
  /\ rd = [c |-> "pred", i |-> 1, src |-> NONE, ret |-> "done"]
  /\ envLeft = MaxEnv
  /\ emitted = [k \in Rows |-> 0]
  /\ chunkEmitted = FALSE /\ stale = FALSE
  /\ copies = 0 /\ fetches = 0
  /\ badRestart = FALSE /\ fbAfterEmit = FALSE

Done == pc = "done" /\ UNCHANGED vars

Next ==
  \/ RdHdr \/ RdFetchHeld \/ RdFetchLetGo \/ RdRefix \/ RdVal
  \/ EnvModify \/ EnvMove
  \/ RPeek \/ RPred \/ RChk1 \/ RRest \/ RChk2 \/ ROut \/ RNext
  \/ BLearnHeld \/ BLearnLetGo \/ BLearnRefix \/ BCollect
  \/ BEval \/ BEvChk \/ BPost \/ BProj \/ BPChk1 \/ BPChk2 \/ BEmit
  \/ Done

Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
(* Claims (MAP.md) *)

NoStaleRead == ~stale                                       \* C1
ExactlyOnce ==                                              \* C2
  pc = "done" => \A k \in Rows : emitted[k] = IF qual[k] THEN 1 ELSE 0
CopyOnlyOnFetch == pc # "rd_hdr" => copies <= fetches     \* C3 (the caller's copy precedes the decision by one step)
NoNeedlessRestart == ~badRestart                            \* C4
FallbackLeavesNothing == ~fbAfterEmit                       \* C5

\* witnesses
NotLetGoChangedEmitted ==
  ~(pc = "done" /\ (lsa > 0 \/ frame > 0) /\ \E k \in Rows : emitted[k] = 1)
NotRestarted == ~(mode = "COPY")
NotRejected == ~learnStop
=============================================================================
