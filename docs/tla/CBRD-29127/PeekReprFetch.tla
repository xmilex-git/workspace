--------------------------- MODULE PeekReprFetch ---------------------------
(* A scan reads rows it peeked in the heap page it holds (CBRD-29127, develop
   260f0ef2c6).

   heap_attrinfo_read_dbvalues reads a record's representation id, fetches
   that representation when its attribute cache holds neither it nor the
   class's last one (heap_attrinfo_recache -> heap_classrepr_get), and then
   reads the values.  A fetch that misses the class representation cache reads
   the class record (heap_classrepr_get_from_record -> heap_get_class_record),
   whose pgbuf_ordered_fix may let go of the heap page this thread holds and
   fix it again (page_was_unfixed): meanwhile another session may change the
   page (its LSA moves, records move: EnvModify) and the buffer pool may load it
   into another frame (EnvMove).  A pointer peeked before the let-go reads
   valid bytes only when the page is back in the same frame with the same LSA.

   One page of N rows, one scanning thread, read by one path:
     "row"    scan_next_heap_scan_rows (and px_scan_slot_iterator.cpp
              next_qualified_slot_with_peek, the same steps): peek a row,
              filter it with the predicate cache, read the rest cache, emit;
              restart the row as a COPY when its page changed or moved.
     "batch"  the chain path (qexec_batch_scan_chain, the px worker's batch
              loop): walk the page a chunk at a time; a chunk is the rows up
              to the first record of a representation the plan does not
              decode, and with nothing collected the plan learns that
              representation there; evaluate the filter (row kids read the
              predicate cache), then the projection reads both caches per
              selected row (scan_batch_row_values) and emits it; a chunk
              handed back, or a refused representation, gives the rest of the
              page to the row path.
     Index scans are not modeled: their heap step reads every row as a COPY
     (an index spec is never a fixed scan: query_executor.c
     qexec_execute_mainblock_internal, specp->fixed_scan; the px index
     manager is opened with is_fixed false), so no read of theirs points into
     the page.

   Settled (rounds 1-2, 2026-12-18): the producer copies a peeked record
   before a fetch (InCall "producer"; since the review of 2026-12-21 only
   before a fetch that misses the cache: a lookup that holds the
   representation fixes it with no page fix, in one step, and copies nothing;
   Mutant "copy_every_fetch" is the head before it); the row path redoes a row when its
   page's frame or LSA changed (RowCheck "frame_lsa"); the batch's fetches
   never miss (BatchFix "hit": the plan pins every representation it learned
   until the execution ends, refuses one the cache cannot keep, and every
   plan filters by representation); fault injection at the miss (FI "miss").
   Round 2's index path (IndexFix) was withdrawn on 2026-12-18: the index
   heap step reads a COPY (above).  The other values of these constants are
   the develop code and the options struck in the rounds, kept as mutants.
*)
EXTENDS Naturals, FiniteSets

\* apalache-type: N Int
\* apalache-type: ReprSet Set(Str)
\* apalache-type: Paths Set(Str)
\* apalache-type: InCall Str
\* apalache-type: RowCheck Str
\* apalache-type: BatchFix Str
\* apalache-type: EvalCheck Bool
\* apalache-type: EvalReads Bool
\* apalache-type: PlanFilter Bool
\* apalache-type: Cacheable Bool
\* apalache-type: LastCached Bool
\* apalache-type: NeedsVec Bool
\* apalache-type: ProjReads Bool
\* apalache-type: Undecodable Set(Str)
\* apalache-type: FI Str
\* apalache-type: Faults Bool
\* apalache-type: Decache Bool
\* apalache-type: MaxEnv Int
\* apalache-type: Mutant Str
\* apalache-type: path Str
\* apalache-type: repr Int -> Str
\* apalache-type: qual Int -> Bool
\* apalache-type: frame Int
\* apalache-type: lsa Int
\* apalache-type: fixed Bool
\* apalache-type: flag Bool
\* apalache-type: envLeft Int
\* apalache-type: ccache Set(Str)
\* apalache-type: acache Str -> Str
\* apalache-type: plan Set(Str)
\* apalache-type: learnStop Bool
\* apalache-type: pins Set(Str)
\* apalache-type: pc Str
\* apalache-type: r Int
\* apalache-type: j Int
\* apalache-type: coll Int
\* apalache-type: cs Int
\* apalache-type: rowStart Int
\* apalache-type: sel Set(Int)
\* apalache-type: ptr Int -> { k: Str, f: Int, l: Int }
\* apalache-type: ref { f: Int, l: Int }
\* apalache-type: mode Str
\* apalache-type: vptr Str -> { k: Str, f: Int, l: Int }
\* apalache-type: vecp { k: Str, f: Int, l: Int }
\* apalache-type: rd { c: Str, i: Int, src: { k: Str, f: Int, l: Int }, ret: Str }
\* apalache-type: emitted Int -> Int
\* apalache-type: chunkEmitted Bool
\* apalache-type: stale Bool
\* apalache-type: copies Int
\* apalache-type: misses Int
\* apalache-type: badRestart Bool
\* apalache-type: fbAfterEmit Bool
\* apalache-type: aborted Bool

CONSTANTS N, ReprSet, Paths, InCall, RowCheck, BatchFix, EvalCheck,
          EvalReads, PlanFilter, Cacheable, LastCached, NeedsVec, ProjReads, Undecodable, FI,
          Faults, Decache, MaxEnv, Mutant

ASSUME Assm ==
  /\ N \in Nat /\ N >= 1
  /\ "L" \in ReprSet
  /\ Paths \subseteq {"row", "batch"} /\ Paths # {}
  /\ InCall \in {"none", "producer", "caller"}
  /\ RowCheck \in {"lsa", "frame_lsa", "flag"}
  /\ BatchFix \in {"none", "hit", "resume", "whole"}
  /\ EvalCheck \in BOOLEAN /\ EvalReads \in BOOLEAN /\ PlanFilter \in BOOLEAN
  /\ Cacheable \in BOOLEAN /\ LastCached \in BOOLEAN /\ NeedsVec \in BOOLEAN /\ ProjReads \in BOOLEAN
  /\ Undecodable \subseteq ReprSet /\ "L" \notin Undecodable
  /\ FI \in {"none", "miss", "recache"}
  /\ Faults \in BOOLEAN /\ Decache \in BOOLEAN
  /\ MaxEnv \in Nat
  /\ Mutant \in {"none", "copy_always", "no_pins", "keep_pins_on_error", "decache", "copy_every_fetch",
                  "unpinned_lookup"}

ASSUME EnvNoDecacheUnderClassLock == ~Decache \/ Mutant = "decache"

\* Environment assumption (round 1 Q3, EnvNoDecacheUnderClassLock): while the scan holds its class lock, the
\* class's entry in the representation cache is not decached.  heap_classrepr_decache
\* is called only from tx_transient_class_registry::decache_heap_repr, at the end of
\* a transaction (log_cleanup_modified_class_list) or system operation
\* (log_sysop_abort) that changed the class record; such a change holds SCH_M on the
\* class, which the scan's IS/S class lock excludes.  The model never removes a
\* representation from ccache except by EnvEvict, the replacement of an entry no
\* one pins; EnvDecache, enabled only in mutant-decache, shows the assumption is
\* load-bearing.

Rows == 1..N
Caches == {"pred", "rest"}
NONE == [k |-> "none", f |-> 0, l |-> 0]
COPY == [k |-> "copy", f |-> 0, l |-> 0]    \* the scan cache area
PCOPY == [k |-> "pcopy", f |-> 0, l |-> 0]  \* the producer's copy in the attribute cache

VARIABLES path,       \* "row" | "batch": the scan's path (a choice of the plan)
  repr,       \* [Rows -> ReprSet]: each row's representation (fixed)
  qual,       \* [Rows -> BOOLEAN]: whether the filter keeps the row (fixed)
  frame,      \* the buffer frame the page is in
  lsa,        \* the page's LSA
  fixed,      \* the scanning thread holds the page
  flag,       \* page_was_unfixed of the scan cache's watcher
  envLeft,    \* environment budget (EnvModify, EnvMove)
  ccache,     \* the representations the class representation cache holds
  acache,     \* [Caches -> ReprSet]: each attribute cache's read representation
  plan,       \* the representations the batch plan decodes
  learnStop,  \* the plan refused a representation: the walk stops before it
  pins,       \* the representations the batch plan holds cache references to
  pc,         \* the scanning thread's step
  r,          \* row path: the current row
  j,          \* batch: the current row of the chunk
  coll,       \* batch: rows cs..coll are in the chunk
  cs,         \* batch: the chunk's first row
  rowStart,   \* batch: where the walk goes on (the first row after the chunk)
  sel,        \* batch: the selected rows of the chunk
  ptr,        \* [Rows -> pointer]: where each row's record is read from
  ref,        \* row path: the frame and LSA when the row was peeked
  mode,       \* row path: "PEEK" | "COPY"
  vptr,       \* [Caches -> pointer]: where each cache's values point
  vecp,       \* batch: where the plan's pointed vectors point
  rd,         \* the read in progress: cache, row, source, return step
  emitted,    \* ghost: [Rows -> Nat] times each row went out
  chunkEmitted, \* ghost: a row of the chunk went out
  stale,      \* ghost: a read through a pointer whose bytes were gone
  copies,     \* ghost: record copies made for a read
  misses,     \* ghost: reads whose lookup missed the class representation cache
  badRestart, \* ghost: a row was redone though its page neither changed nor moved
  fbAfterEmit, \* ghost: a chunk was handed back after part of it went out
  aborted     \* ghost: the scan ended on an error or an interrupt

pageVars == <<frame, lsa, fixed, flag, envLeft>>
cacheVars == <<ccache, acache, plan, learnStop, pins>>
scanVars == <<pc, r, j, coll, cs, rowStart, sel, ptr, ref, mode, vptr, vecp, rd>>
ghostVars == <<emitted, chunkEmitted, stale, copies, misses, badRestart, fbAfterEmit, aborted>>
vars == <<path, repr, qual, pageVars, cacheVars, scanVars, ghostVars>>

PagePtr == [k |-> "page", f |-> frame, l |-> lsa]
\* @type: ({ k: Str, f: Int, l: Int }) => Bool;
Valid(p) == p.k # "page" \/ (p.f = frame /\ p.l = lsa)
Needs(c, i) == repr[i] # "L" /\ repr[i] # acache[c]
Load(R) == IF Cacheable THEN ccache \cup {R} ELSE ccache
Moved == lsa # ref.l \/ frame # ref.f
Changed == CASE RowCheck = "lsa" -> lsa # ref.l
             [] RowCheck = "frame_lsa" -> Moved
             [] RowCheck = "flag" -> flag

Min(S) == CHOOSE x \in S : \A y \in S : x <= y

TypeOK ==
  /\ path \in {"row", "batch"}
  /\ fixed \in BOOLEAN /\ flag \in BOOLEAN /\ stale \in BOOLEAN /\ aborted \in BOOLEAN
  /\ ccache \subseteq ReprSet /\ plan \subseteq ReprSet /\ pins \subseteq ReprSet
  /\ acache \in [Caches -> ReprSet]
  /\ r \in Rows /\ j \in Rows /\ coll \in 0..N /\ cs \in Rows /\ rowStart \in 1..(N + 1)
  /\ mode \in {"PEEK", "COPY"}
  /\ emitted \in [Rows -> Nat]
  /\ copies \in Nat /\ misses \in Nat /\ envLeft \in 0..MaxEnv

-----------------------------------------------------------------------------
(* The read: heap_attrinfo_read_dbvalues (heap_file.c) on cache c, row i.  The
   caller's copy (option "caller", struck) is taken in the step that starts the
   read. *)

StartRead(c, i, ret) ==
  LET copyNow == InCall = "caller" /\ Needs(c, i) /\ ptr[i].k = "page"
      src == IF copyNow THEN COPY ELSE ptr[i]
  \* dead-ok: counted per call site: BProj's and BPChk1's calls are unreached when the projection reads nothing (proj-vectors cfg)
  IN /\ rd' = [c |-> c, i |-> i, src |-> src, ret |-> ret]
     /\ ptr' = IF copyNow THEN [ptr EXCEPT ![i] = COPY] ELSE ptr
     /\ copies' = IF copyNow THEN copies + 1 ELSE copies
     /\ stale' = (stale \/ (copyNow /\ ~Valid(ptr[i])))
     /\ pc' = "rd_hdr"

\* OR_GET_MVCC_REPID (recdes->data), then the recache decision; option
\* "producer" (heap_attrinfo_recache_record): the cache's own lookup (heap_classrepr_get_from_cache, cached_only)
\* fixes a representation the cache holds under its mutexes, with no page fix, in this step; on a miss a peeked
\* record (area_size < 0) is copied before the fetch that reads the class record.  FI "recache" (900001 as PR 9307
\* placed it) lets go at every fetch: every lookup is a miss.  Mutant "copy_every_fetch": the copy on a hit too
\* (head 73655b60a3); "unpinned_lookup": the copy decided by a lookup that fixes nothing, the fetch a later step
RdHdr ==
  /\ pc = "rd_hdr"
  /\ LET R == repr[rd.i]
         fetch == R # "L" /\ R # acache[rd.c]
         miss == fetch /\ (R \notin ccache \/ FI = "recache")
         hit == InCall = "producer" /\ rd.src.k = "page" /\ fetch /\ ~miss
                /\ Mutant \notin {"copy_every_fetch", "unpinned_lookup"}
         pcopy == rd.src.k = "page"
                  /\ ((InCall = "producer" /\ (miss \/ (fetch /\ Mutant = "copy_every_fetch"))) \/ Mutant = "copy_always")
     IN /\ stale' = (stale \/ ~Valid(rd.src))
        /\ rd' = IF pcopy THEN [rd EXCEPT !.src = PCOPY] ELSE rd
        /\ copies' = IF pcopy THEN copies + 1 ELSE copies
        /\ misses' = IF miss THEN misses + 1 ELSE misses
        /\ acache' = IF R = "L" \/ hit THEN [acache EXCEPT ![rd.c] = R] ELSE acache
        /\ pc' = IF fetch /\ ~hit THEN "rd_fetch" ELSE "rd_val"
  /\ UNCHANGED <<path, repr, qual, pageVars, ccache, plan, learnStop, pins, r, j, coll, cs, rowStart, sel, ptr, ref,
                 mode, vptr, vecp, emitted, chunkEmitted, badRestart, fbAfterEmit, aborted>>

\* heap_classrepr_get: a hit, or a miss whose conditional class-page fix got its latch at once
RdFetchHeld ==
  /\ pc = "rd_fetch"
  /\ LET R == repr[rd.i] IN
       /\ FI # "recache"
       /\ ~(FI = "miss" /\ R \notin ccache)
       /\ acache' = [acache EXCEPT ![rd.c] = R]
       /\ ccache' = Load(R)
  /\ pc' = "rd_val"
  /\ UNCHANGED <<path, repr, qual, pageVars, plan, learnStop, pins, r, j, coll, cs, rowStart, sel, ptr, ref, mode,
                 vptr, vecp, rd, ghostVars>>

\* a miss whose ordered fix of the class record page lets go of the heap page
RdFetchLetGo ==
  /\ pc = "rd_fetch"
  /\ FI = "recache" \/ repr[rd.i] \notin ccache
  /\ fixed' = FALSE
  /\ pc' = "rd_wait"
  /\ UNCHANGED <<path, repr, qual, frame, lsa, flag, envLeft, cacheVars, r, j, coll, cs, rowStart, sel, ptr, ref,
                 mode, vptr, vecp, rd, ghostVars>>

\* the ordered fix fixes the heap page again (page_was_unfixed)
RdRefix ==
  /\ pc = "rd_wait"
  /\ LET R == repr[rd.i] IN
       /\ acache' = [acache EXCEPT ![rd.c] = R]
       /\ ccache' = Load(R)
  /\ fixed' = TRUE
  /\ flag' = TRUE
  /\ pc' = "rd_val"
  /\ UNCHANGED <<path, repr, qual, frame, lsa, envLeft, plan, learnStop, pins, r, j, coll, cs, rowStart, sel, ptr,
                 ref, mode, vptr, vecp, rd, ghostVars>>

\* heap_attrinfo_read_dbvalues_with_oos_prefetch: the values, from the source
RdVal ==
  /\ pc = "rd_val"
  /\ stale' = (stale \/ ~Valid(rd.src))
  /\ vptr' = [vptr EXCEPT ![rd.c] = rd.src]
  /\ pc' = rd.ret
  /\ UNCHANGED <<path, repr, qual, pageVars, cacheVars, r, j, coll, cs, rowStart, sel, ptr, ref, mode, vecp, rd,
                 emitted, chunkEmitted, copies, misses, badRestart, fbAfterEmit, aborted>>

\* an error (a read's: header underflow, an OOS read, the fetch, the ordered fix's re-fix; a filter's or an output
\* column's evaluation) or an interrupt (a query cancel, a session kill; the re-fix after a let-go raises it): the
\* scan ends and qexec_clear_xasl cleans it
Abort ==
  /\ Faults
  /\ pc \notin {"cleanup", "ended"}
  /\ pc' = "cleanup"
  /\ aborted' = TRUE
  /\ UNCHANGED <<path, repr, qual, pageVars, cacheVars, r, j, coll, cs, rowStart, sel, ptr, ref, mode, vptr, vecp,
                 rd, emitted, chunkEmitted, stale, copies, misses, badRestart, fbAfterEmit>>

\* qexec_clear_access_spec_list -> scan_batch_keep_free -> expr_batch_plan_free:
\* the plan's representation references go back (option "hit")
Cleanup ==
  /\ pc = "cleanup"
  /\ pins' = IF Mutant = "keep_pins_on_error" /\ aborted THEN pins ELSE {}
  /\ pc' = "ended"
  /\ UNCHANGED <<path, repr, qual, pageVars, ccache, acache, plan, learnStop, r, j, coll, cs, rowStart, sel, ptr, ref,
                 mode, vptr, vecp, rd, ghostVars>>

-----------------------------------------------------------------------------
(* The environment *)

EnvModify ==   \* another session changes the page: records move (spage compaction)
  /\ ~fixed /\ envLeft > 0
  /\ lsa' = lsa + 1 /\ envLeft' = envLeft - 1
  /\ UNCHANGED <<path, repr, qual, frame, fixed, flag, cacheVars, scanVars, ghostVars>>

EnvMove ==     \* the unfixed page is replaced and read again into another frame
  /\ ~fixed /\ envLeft > 0
  /\ frame' = frame + 1 /\ envLeft' = envLeft - 1
  /\ UNCHANGED <<path, repr, qual, lsa, fixed, flag, cacheVars, scanVars, ghostVars>>

\* the class's cache entry is reused for another class: only when nothing pins
\* it (heap_classrepr_entry_alloc takes an entry with fcnt 0).  The attribute
\* caches pin it through last_classrepr when that one is cached (LastCached) and
\* through a read_classrepr other than the last one; the batch plan through pins.
\* Both paths: a row path whose caches read the last representation again
\* holds no other one, and its next fetch of it may miss (since 2026-12-21 the
\* copy depends on the lookup's hit, so the reuse matters to the row path too).
EnvEvict ==
  /\ ~LastCached /\ pins = {}
  /\ \A c \in Caches : acache[c] = "L"
  /\ ccache # {"L"}
  /\ pc \notin {"cleanup", "ended"}
  \* dead-ok: EnvEvict needs an entry no one pins and a representation besides the last cached: unreached when the cache keeps none (full-cache cfg) or the attribute caches pin it (last-cached cfg)
  /\ ccache' = {"L"}
  /\ UNCHANGED <<path, repr, qual, pageVars, acache, plan, learnStop, pins, scanVars, ghostVars>>

\* the class's entry leaves the hash chain although pinned (force_decache): excluded
\* by EnvNoDecacheUnderClassLock, enabled only in mutant-decache
EnvDecache ==
  /\ Decache /\ path = "batch"
  /\ ccache # {"L"}
  /\ pc \notin {"cleanup", "ended"}
  \* dead-ok: EnvDecache is excluded by EnvNoDecacheUnderClassLock in every pass cfg (mutant-decache fires it)
  /\ ccache' = {"L"}
  /\ UNCHANGED <<path, repr, qual, pageVars, acache, plan, learnStop, pins, scanVars, ghostVars>>

-----------------------------------------------------------------------------
(* The row path: scan_next_heap_scan_rows *)

RowFrom(i) ==   \* the row path takes the page from row i (scan_batch_page_rowmode)
  \* dead-ok: counted per call site: Learned's call needs a refused representation (full-cache cfg); BEvChk's and ProjCheck's belong to struck options (mutant-opt-resume-*, mutant-opt-whole)
  /\ r' = i /\ mode' = "PEEK" /\ pc' = "r_peek"

Restart(to) ==  \* is_peeking = COPY; goto restart_scan_oid
  \* dead-ok: Restart's body counted per call site: RChk2's call needs the rest read to let go, a miss right after the predicate read of the same row loaded that representation, so only when the cache cannot keep it (full-cache cfg)
  /\ mode' = "COPY"
  /\ badRestart' = (badRestart \/ ~Moved)
  /\ pc' = to

RPeek ==        \* heap_next (PEEK | COPY); LSA_COPY (&ref_lsa, ...) and the frame
  /\ pc = "r_peek"
  /\ ptr' = [ptr EXCEPT ![r] = IF mode = "PEEK" THEN PagePtr ELSE COPY]
  /\ ref' = [f |-> frame, l |-> lsa]
  /\ flag' = IF RowCheck = "flag" THEN FALSE ELSE flag
  /\ vptr' = [c \in Caches |-> NONE]
  /\ pc' = "r_pred"
  /\ UNCHANGED <<path, repr, qual, frame, lsa, fixed, envLeft, cacheVars, r, j, coll, cs, rowStart, sel, mode, vecp,
                 rd, ghostVars>>

RPred ==        \* eval_data_filter: the predicate cache's read
  /\ pc = "r_pred"
  /\ StartRead("pred", r, "r_chk1")
  /\ UNCHANGED <<path, repr, qual, pageVars, cacheVars, r, j, coll, cs, rowStart, sel, ref, mode, vptr, vecp,
                 emitted, chunkEmitted, misses, badRestart, fbAfterEmit, aborted>>

RChk1 ==        \* the filter's verdict, then the check after eval_data_filter
  /\ pc = "r_chk1"
  /\ IF mode = "PEEK" /\ Changed
       THEN Restart("r_peek")
       ELSE /\ pc' = IF qual[r] THEN "r_rest" ELSE "r_next"
            /\ UNCHANGED <<mode, badRestart>>
  /\ UNCHANGED <<path, repr, qual, pageVars, cacheVars, r, j, coll, cs, rowStart, sel, ptr, ref, vptr, vecp, rd,
                 emitted, chunkEmitted, stale, copies, misses, fbAfterEmit, aborted>>

RRest ==        \* heap_attrinfo_read_dbvalues on the rest cache
  /\ pc = "r_rest"
  /\ StartRead("rest", r, "r_chk2")
  /\ UNCHANGED <<path, repr, qual, pageVars, cacheVars, r, j, coll, cs, rowStart, sel, ref, mode, vptr, vecp,
                 emitted, chunkEmitted, misses, badRestart, fbAfterEmit, aborted>>

RChk2 ==
  /\ pc = "r_chk2"
  /\ IF mode = "PEEK" /\ Changed
       \* dead-ok: see Restart: the rest read lets go only when the cache cannot keep the representation (full-cache cfg)
       THEN Restart("r_peek")
       ELSE pc' = "r_out" /\ UNCHANGED <<mode, badRestart>>
  /\ UNCHANGED <<path, repr, qual, pageVars, cacheVars, r, j, coll, cs, rowStart, sel, ptr, ref, vptr, vecp, rd,
                 emitted, chunkEmitted, stale, copies, misses, fbAfterEmit, aborted>>

ROut ==         \* fetch_val_list (PEEK) and the tuple: both caches' values
  /\ pc = "r_out"
  /\ stale' = (stale \/ ~Valid(vptr["pred"]) \/ ~Valid(vptr["rest"]))
  /\ emitted' = [emitted EXCEPT ![r] = @ + 1]
  /\ mode' = "PEEK"
  /\ pc' = "r_next"
  /\ UNCHANGED <<path, repr, qual, pageVars, cacheVars, r, j, coll, cs, rowStart, sel, ptr, ref, vptr, vecp, rd,
                 chunkEmitted, copies, misses, badRestart, fbAfterEmit, aborted>>

RNext ==
  /\ pc = "r_next"
  /\ IF r = N THEN pc' = "cleanup" /\ UNCHANGED r ELSE r' = r + 1 /\ pc' = "r_peek"
  /\ UNCHANGED <<path, repr, qual, pageVars, cacheVars, j, coll, cs, rowStart, sel, ptr, ref, mode, vptr, vecp, rd,
                 ghostVars>>

-----------------------------------------------------------------------------
(* The batch chain path: qexec_batch_scan_chain walks the page a chunk at a
   time.  Each scan_batch_collect_chunk call collects from rowStart
   (heap_page_collect_visible) and stops before the first record of a
   representation the plan does not decode: with rows collected, that chunk
   goes out and the next call meets the record first; with nothing collected,
   the plan learns the representation there (expr_batch_plan_learn_repr) and
   the walk goes on through it, or, refused, the row path takes the page from
   that record.  A chunk handed back goes to the row path from its first row. *)

\* the plan refuses a representation whose columns or keys do not read as its own (Undecodable: a column the filter or
\* the projection decodes is missing or typed otherwise, expr_batch_plan_learn_repr), and, option "hit", one the
\* cache does not keep
Accept(R, cc) == R \notin Undecodable /\ ~(BatchFix = "hit" /\ R \notin cc)
Pinning == BatchFix = "hit" /\ Mutant # "no_pins"
Unknown == {k \in Rows : k >= rowStart /\ repr[k] \notin plan}
ChunkLen == IF PlanFilter /\ Unknown # {} THEN Min(Unknown) - rowStart ELSE N - rowStart + 1

\* heap_page_collect_visible from rowStart: a chunk, or nothing before a record to learn
BCollect ==
  /\ pc = "b_learn"
  /\ IF ChunkLen = 0
       THEN /\ pc' = "b_lrn"
            /\ UNCHANGED <<j, coll, cs, rowStart, ptr, vecp, chunkEmitted>>
       ELSE /\ cs' = rowStart /\ coll' = rowStart + ChunkLen - 1 /\ rowStart' = rowStart + ChunkLen
            /\ ptr' = [k \in Rows |-> IF rowStart <= k /\ k < rowStart + ChunkLen THEN PagePtr ELSE ptr[k]]
            /\ vecp' = PagePtr
            /\ chunkEmitted' = FALSE
            /\ j' = rowStart /\ pc' = IF EvalReads THEN "b_eval" ELSE "b_post"
  /\ UNCHANGED <<path, repr, qual, pageVars, cacheVars, r, sel, ref, mode, vptr, rd, emitted, stale, copies, misses,
                 badRestart, fbAfterEmit, aborted>>

\* the representation learned: kept, the walk goes on through the record; or refused (option "hit": one the cache
\* does not keep), the row path takes the page from that record
Learned(R, cc) ==
  IF Accept(R, cc)
    \* dead-ok: counted per call site: BLearnHeld's call is unreached under FI miss (fi-miss cfg); full-cache refuses every representation it learns
    THEN /\ plan' = plan \cup {R} /\ learnStop' = learnStop
         /\ pins' = IF Pinning THEN pins \cup {R} ELSE pins
         /\ pc' = "b_learn" /\ UNCHANGED <<r, mode>>
    \* dead-ok: a refusal needs a representation the cache does not keep (full-cache cfg)
    ELSE /\ learnStop' = TRUE /\ UNCHANGED <<plan, pins>>
         /\ RowFrom(rowStart)

\* expr_batch_plan_learn_repr -> heap_classrepr_get with nothing collected: a hit, or a miss whose class page fix got
\* its latch at once
BLearnHeld ==
  /\ pc = "b_lrn"
  /\ LET R == repr[rowStart] IN
       \* dead-ok: BLearnHeld is unreached under FI miss (fi-miss cfg): the plan learns only a representation no read loaded yet, a miss that lets go
       /\ ~(FI = "miss" /\ R \notin ccache)
       \* dead-ok: BLearnHeld is unreached under FI miss (fi-miss cfg)
       /\ ccache' = Load(R)
       /\ Learned(R, Load(R))
  \* dead-ok: BLearnHeld is unreached under FI miss (fi-miss cfg)
  /\ UNCHANGED <<path, repr, qual, pageVars, acache, j, coll, cs, rowStart, sel, ptr, ref, vptr, vecp, rd, ghostVars>>

BLearnLetGo ==
  /\ pc = "b_lrn"
  /\ repr[rowStart] \notin ccache
  /\ fixed' = FALSE /\ pc' = "b_lwait"
  /\ UNCHANGED <<path, repr, qual, frame, lsa, flag, envLeft, cacheVars, r, j, coll, cs, rowStart, sel, ptr, ref,
                 mode, vptr, vecp, rd, ghostVars>>

BLearnRefix ==
  /\ pc = "b_lwait"
  /\ LET R == repr[rowStart] IN
       /\ ccache' = Load(R)
       /\ Learned(R, Load(R))
  /\ fixed' = TRUE /\ flag' = TRUE
  /\ UNCHANGED <<path, repr, qual, frame, lsa, envLeft, acache, j, coll, cs, rowStart, sel, ptr, ref, vptr, vecp, rd,
                 ghostVars>>

Fallback(i) ==  \* EXPR_BATCH_FALLBACK: the row path from row i
  /\ RowFrom(i)
  \* dead-ok: Fallback's body counted per call site; see RowFrom
  /\ fbAfterEmit' = (fbAfterEmit \/ chunkEmitted)

AfterChunk ==   \* the walk goes on after the chunk (scan_batch_collect_chunk again), or the page ends
  /\ pc' = IF rowStart <= N THEN "b_learn" ELSE "cleanup"
  /\ UNCHANGED <<r, mode>>

BEval ==        \* eb_run_chunk: a row kid's predicate cache read (heap_attrinfo_read_dbvalues_lazy)
  /\ pc = "b_eval"
  /\ StartRead("pred", j, "b_evchk")
  /\ UNCHANGED <<path, repr, qual, pageVars, cacheVars, r, j, coll, cs, rowStart, sel, ref, mode, vptr, vecp,
                 emitted, chunkEmitted, misses, badRestart, fbAfterEmit, aborted>>

BEvChk ==
  /\ pc = "b_evchk"
  /\ IF EvalCheck /\ flag
       \* dead-ok: EvalCheck belongs to the struck option resume (mutant-opt-resume-* cfgs)
       THEN Fallback(cs) /\ UNCHANGED j
       ELSE IF j = coll THEN pc' = "b_post" /\ UNCHANGED <<j, r, mode, fbAfterEmit>>
            ELSE j' = j + 1 /\ pc' = "b_eval" /\ UNCHANGED <<r, mode, fbAfterEmit>>
  /\ UNCHANGED <<path, repr, qual, pageVars, cacheVars, coll, cs, rowStart, sel, ptr, ref, vptr, vecp, rd, emitted,
                 chunkEmitted, stale, copies, misses, badRestart, aborted>>

BPost ==        \* expr_batch_run: page_was_unfixed hands the chunk back; else the selection
  /\ pc = "b_post"
  /\ IF flag
       \* dead-ok: full-cache refuses every representation, so no learn lets the page go before a chunk
       THEN Fallback(cs) /\ UNCHANGED <<j, sel>>
       ELSE LET s == {k \in Rows : cs <= k /\ k <= coll /\ qual[k]} IN
              /\ sel' = s
              /\ IF s = {} THEN AfterChunk /\ UNCHANGED j
                 ELSE j' = Min(s) /\ pc' = "b_proj" /\ UNCHANGED <<r, mode>>
              /\ UNCHANGED fbAfterEmit
  /\ UNCHANGED <<path, repr, qual, pageVars, cacheVars, coll, cs, rowStart, ptr, ref, vptr, vecp, rd, emitted,
                 chunkEmitted, stale, copies, misses, badRestart, aborted>>

ProjCheck(next) ==
  IF BatchFix \in {"resume", "whole"} /\ flag
    THEN Fallback(IF BatchFix = "resume" THEN j ELSE cs)
         \* dead-ok: BatchFix resume|whole only, struck options (mutant-opt-resume-*, mutant-opt-whole)
         /\ UNCHANGED <<rd, ptr, copies, stale>>
    \* dead-ok: counted per call site: BPChk1's and BPChk2's calls are unreached when the projection reads nothing (proj-vectors cfg)
    ELSE next /\ UNCHANGED <<r, mode, fbAfterEmit>>

BProj ==        \* scan_batch_row_values: the predicate cache's lazy read; none when the plan computes every output
                \* column as vectors (expr_batch_proj_needs_values () false: ProjReads)
  /\ pc = "b_proj"
  /\ IF ProjReads
       THEN StartRead("pred", j, "b_pchk1")
       \* dead-ok: every cfg but proj-vectors (ProjReads FALSE) projects through the caches
       ELSE pc' = "b_emit" /\ UNCHANGED <<rd, ptr, copies, stale>>
  /\ UNCHANGED <<path, repr, qual, pageVars, cacheVars, r, j, coll, cs, rowStart, sel, ref, mode, vptr, vecp,
                 emitted, chunkEmitted, misses, badRestart, fbAfterEmit, aborted>>

BPChk1 ==       \* then the rest cache's read
  /\ pc = "b_pchk1"
  /\ ProjCheck(StartRead("rest", j, "b_pchk2"))
  \* dead-ok: BPChk1 is unreached when the projection reads nothing (proj-vectors cfg)
  /\ UNCHANGED <<path, repr, qual, pageVars, cacheVars, j, coll, cs, rowStart, sel, ref, vptr, vecp, emitted,
                 chunkEmitted, misses, badRestart, aborted>>

BPChk2 ==
  /\ pc = "b_pchk2"
  \* dead-ok: BPChk2 is unreached when the projection reads nothing (proj-vectors cfg)
  /\ ProjCheck(pc' = "b_emit" /\ UNCHANGED <<rd, ptr, copies, stale>>)
  /\ UNCHANGED <<path, repr, qual, pageVars, cacheVars, j, coll, cs, rowStart, sel, ref, vptr, vecp, emitted,
                 chunkEmitted, misses, badRestart, aborted>>

BEmit ==        \* expr_batch_proj_row and st->emit: the values and the pointed vectors
  /\ pc = "b_emit"
  /\ stale' = (stale \/ (ProjReads /\ (~Valid(vptr["pred"]) \/ ~Valid(vptr["rest"]))) \/ (NeedsVec /\ ~Valid(vecp)))
  /\ emitted' = [emitted EXCEPT ![j] = @ + 1]
  /\ chunkEmitted' = TRUE
  /\ LET rest == {k \in sel : k > j} IN
       IF rest = {} THEN AfterChunk /\ UNCHANGED j
       ELSE j' = Min(rest) /\ pc' = "b_proj" /\ UNCHANGED <<r, mode>>
  /\ UNCHANGED <<path, repr, qual, pageVars, cacheVars, coll, cs, rowStart, sel, ptr, ref, vptr, vecp, rd, copies,
                 misses, badRestart, fbAfterEmit, aborted>>

-----------------------------------------------------------------------------

Init ==
  /\ path \in Paths
  /\ repr \in [Rows -> ReprSet]
  /\ qual \in [Rows -> BOOLEAN]
  /\ frame = 0 /\ lsa = 0 /\ fixed = TRUE /\ flag = FALSE /\ envLeft = MaxEnv
  /\ ccache = {"L"}
  /\ acache = [c \in Caches |-> "L"]
  /\ plan = {"L"} /\ learnStop = FALSE /\ pins = {}
  /\ pc = IF path = "row" THEN "r_peek" ELSE "b_learn"
  /\ r = 1 /\ j = 1 /\ coll = 0 /\ cs = 1 /\ rowStart = 1 /\ sel = {}
  /\ ptr = [k \in Rows |-> NONE]
  /\ ref = [f |-> 0, l |-> 0]
  /\ mode = "PEEK"
  /\ vptr = [c \in Caches |-> NONE]
  /\ vecp = NONE
  /\ rd = [c |-> "pred", i |-> 1, src |-> NONE, ret |-> "cleanup"]
  /\ emitted = [k \in Rows |-> 0]
  /\ chunkEmitted = FALSE /\ stale = FALSE
  /\ copies = 0 /\ misses = 0
  /\ badRestart = FALSE /\ fbAfterEmit = FALSE /\ aborted = FALSE

Ended == pc = "ended" /\ UNCHANGED vars

Next ==
  \/ RdHdr \/ RdFetchHeld \/ RdFetchLetGo \/ RdRefix \/ RdVal \/ Abort \/ Cleanup
  \/ EnvModify \/ EnvMove \/ EnvEvict \/ EnvDecache
  \/ RPeek \/ RPred \/ RChk1 \/ RRest \/ RChk2 \/ ROut \/ RNext
  \/ BLearnHeld \/ BLearnLetGo \/ BLearnRefix \/ BCollect
  \/ BEval \/ BEvChk \/ BPost \/ BProj \/ BPChk1 \/ BPChk2 \/ BEmit
  \/ Ended

Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
(* Claims (MAP.md) *)

NoStaleRead == ~stale                                       \* C1
ExactlyOnce ==                                              \* C2
  pc = "ended" /\ ~aborted => \A k \in Rows : emitted[k] = IF qual[k] THEN 1 ELSE 0
CopyOnlyOnMiss == pc # "rd_hdr" => copies <= misses       \* C3 (the caller's copy precedes the decision by one step)
NoNeedlessRestart == ~badRestart                            \* C4
FallbackLeavesNothing == ~fbAfterEmit                       \* C5
PinsReleased == pc = "ended" => pins = {}                   \* C6

-----------------------------------------------------------------------------
(* The inductive invariant of the settled design (InCall producer, RowCheck
   frame_lsa, BatchFix hit, PlanFilter,
   Decache off, Mutant none; PeekReprFetchInd.tla fixes them).  Where is the
   step a read returns to: the step of the path while a read is in progress. *)

ReadPcs == {"rd_hdr", "rd_fetch", "rd_wait", "rd_val"}
RowPcs == {"r_peek", "r_pred", "r_chk1", "r_rest", "r_chk2", "r_out", "r_next"}
BatPcs == {"b_learn", "b_lrn", "b_lwait", "b_eval", "b_evchk", "b_post", "b_proj", "b_pchk1", "b_pchk2", "b_emit"}
BatWalkPcs == {"b_learn", "b_lrn", "b_lwait"}
BatChunkPcs == {"b_eval", "b_evchk", "b_post", "b_proj", "b_pchk1", "b_pchk2", "b_emit"}
BatProjPcs == {"b_proj", "b_pchk1", "b_pchk2", "b_emit"}
EndPcs == {"cleanup", "ended"}
RowRets == {"r_chk1", "r_chk2"}
BatRets == {"b_evchk", "b_pchk1", "b_pchk2"}
Where == IF pc \in ReadPcs THEN rd.ret ELSE pc
Q(k) == IF qual[k] THEN 1 ELSE 0
\* @type: ({ k: Str, f: Int, l: Int }) => Bool;
PtrOK(p) == p.k \in {"none", "copy", "pcopy", "page"} /\ p.f >= 0 /\ p.l >= 0
\* @type: ({ k: Str, f: Int, l: Int }) => Bool;
AtRef(p) == p.k = "page" /\ p.f = ref.f /\ p.l = ref.l

ITypeCtl ==
  /\ path \in Paths
  /\ pc \in ReadPcs \cup RowPcs \cup BatPcs \cup EndPcs
  /\ rd.ret \in RowRets \cup BatRets \cup {"cleanup"}
  /\ rd.c \in Caches /\ rd.i \in Rows
  /\ mode \in {"PEEK", "COPY"}
ITypeData ==
  /\ DOMAIN repr = Rows /\ \A k \in Rows : repr[k] \in ReprSet
  /\ DOMAIN qual = Rows
  /\ DOMAIN acache = Caches /\ \A c \in Caches : acache[c] \in ReprSet
  /\ ccache \subseteq ReprSet /\ plan \subseteq ReprSet /\ pins \subseteq ReprSet
  /\ 1 <= r /\ r <= N /\ 1 <= j /\ j <= N /\ 0 <= coll /\ coll <= N /\ 1 <= cs /\ cs <= N
  /\ 1 <= rowStart /\ rowStart <= N + 1
  /\ sel \subseteq Rows
  /\ DOMAIN emitted = Rows /\ \A k \in Rows : emitted[k] >= 0
  /\ copies >= 0 /\ misses >= 0
ITypePtr ==
  /\ DOMAIN ptr = Rows /\ \A k \in Rows : PtrOK(ptr[k])
  /\ DOMAIN vptr = Caches /\ \A c \in Caches : PtrOK(vptr[c])
  /\ PtrOK(vecp) /\ PtrOK(rd.src)
  /\ ref.f >= 0 /\ ref.l >= 0
IEnv == frame >= 0 /\ lsa >= 0 /\ envLeft >= 0 /\ frame + lsa + envLeft = MaxEnv
IFixed ==
  /\ pc \in {"rd_wait", "b_lwait"} => ~fixed
  /\ pc \notin {"rd_wait", "b_lwait", "cleanup", "ended"} => fixed
IPathPc ==
  /\ path = "row" => Where \in RowPcs \cup EndPcs
  /\ path = "batch" => Where \in BatPcs \cup RowPcs \cup EndPcs
IReadSrc ==
  /\ pc \in {"rd_hdr", "rd_val"} => Valid(rd.src)
  /\ pc \in {"rd_fetch", "rd_wait"} => rd.src.k # "page"
  /\ pc \in ReadPcs => rd.src.k # "none" /\ rd.ret # "cleanup"
IReadCache ==
  /\ pc \in ReadPcs /\ rd.ret \in {"r_chk1", "b_evchk", "b_pchk1"} => rd.c = "pred"
  /\ pc \in ReadPcs /\ rd.ret \in {"r_chk2", "b_pchk2"} => rd.c = "rest"
IRowRead ==
  pc \in ReadPcs /\ rd.ret \in RowRets =>
    /\ rd.i = r
    /\ (rd.src.k = "page" => AtRef(rd.src) /\ mode = "PEEK" /\ AtRef(ptr[r]))
IBatRead ==
  pc \in ReadPcs /\ rd.ret \in BatRets =>
    /\ rd.i = j
    /\ pc # "rd_wait"
    /\ (rd.src.k = "page" => rd.src = PagePtr)
IRowPtr ==
  /\ Where \in {"r_pred", "r_chk1", "r_rest", "r_chk2", "r_out"} =>
       /\ (mode = "PEEK" => AtRef(ptr[r]))
       /\ (mode = "COPY" => ptr[r] = COPY)
       /\ \A c \in Caches : vptr[c].k = "page" => mode = "PEEK" /\ AtRef(vptr[c])
  /\ pc \in {"r_pred", "r_rest", "r_out"} /\ mode = "PEEK" => ~Moved
  /\ Where \in {"r_rest", "r_chk2", "r_out"} => qual[r]
IBatch ==
  /\ path # "batch" => plan = {"L"} /\ pins = {} /\ ~chunkEmitted
  /\ pc # "ended" => plan = {"L"} \cup pins
  /\ "L" \in ccache /\ pins \subseteq ccache
  /\ Where \in BatPcs => ~learnStop
  /\ Where \in BatChunkPcs =>
       /\ cs <= j /\ j <= coll /\ rowStart = coll + 1
       /\ \A k \in Rows : cs <= k /\ k <= coll => repr[k] \in plan /\ ptr[k] = PagePtr
       /\ vecp = PagePtr
  /\ ProjReads /\ (pc = "b_pchk1" \/ (pc \in ReadPcs /\ rd.ret = "b_pchk2")) => Valid(vptr["pred"])
  /\ ProjReads /\ pc \in {"b_pchk2", "b_emit"} => Valid(vptr["pred"]) /\ Valid(vptr["rest"])
  /\ Where \in BatProjPcs => sel = {k \in Rows : cs <= k /\ k <= coll /\ qual[k]} /\ j \in sel
  /\ Where \in BatWalkPcs => rowStart <= N
  /\ pc \in {"b_lrn", "b_lwait"} => repr[rowStart] \notin plan
IEmit ==
  /\ Where \in RowPcs =>
       /\ \A k \in Rows : k < r => emitted[k] = Q(k)
       /\ \A k \in Rows : k > r => emitted[k] = 0
       /\ emitted[r] = IF Where = "r_next" THEN Q(r) ELSE 0
  /\ Where \in BatWalkPcs => \A k \in Rows : emitted[k] = IF k < rowStart THEN Q(k) ELSE 0
  /\ Where \in BatChunkPcs \ BatProjPcs => \A k \in Rows : emitted[k] = IF k < cs THEN Q(k) ELSE 0
  /\ Where \in BatProjPcs =>
       \A k \in Rows : emitted[k] = IF k < cs THEN Q(k) ELSE IF k \in sel /\ k < j THEN 1 ELSE 0
  /\ pc \in EndPcs /\ ~aborted => \A k \in Rows : emitted[k] = Q(k)
  /\ Where \in BatChunkPcs \ BatProjPcs => ~chunkEmitted
IClaims ==
  /\ NoStaleRead
  /\ ~badRestart
  /\ ~fbAfterEmit
  /\ copies <= misses
  /\ (pc = "ended" => pins = {})

IndInv ==
  /\ ITypeCtl
  /\ ITypeData
  /\ ITypePtr
  /\ IEnv
  /\ IFixed
  /\ IPathPc
  /\ IReadSrc
  /\ IReadCache
  /\ IRowRead
  /\ IBatRead
  /\ IRowPtr
  /\ IBatch
  /\ IEmit
  /\ IClaims

\* witnesses
NotLetGoChangedEmitted ==
  ~(pc = "ended" /\ (lsa > 0 \/ frame > 0) /\ \E k \in Rows : emitted[k] = 1)
NotRestarted == ~(mode = "COPY")
NotRejected == ~learnStop
NotAbortedWithPins == ~(pc = "cleanup" /\ aborted /\ pins # {})
NotEvicted == ~(path = "batch" /\ pc = "b_proj" /\ \E k \in Rows : repr[k] # "L" /\ repr[k] \notin ccache)
=============================================================================
