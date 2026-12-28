--------------------------- MODULE PageBatchCopy ---------------------------
(* PR #8868 (CBRD-28429) head c18bdd3fd7: the page batch of a cached heap scan
   collects its chunks from the scan cache's page copy (heap_page_collect_visible),
   lets the page go once a chunk holds a row, and finds the next page by fixing
   the page again (scan_batch_next_page).  A concurrent writer changes page bytes
   in place under a write latch; vacuum deallocates a page none of whose records
   the scan's snapshot sees; a chunk's evaluation may start a nested statement
   (a subquery, a catalog read).  Two executions of the scan: between them a
   writer commits a change the second snapshot sees. *)
EXTENDS Integers, FiniteSets

\* Types for Apalache (tools/tla/apalache-types writes them into the declarations).
\* apalache-type: NP Int
\* apalache-type: NS Int
\* apalache-type: Cap Int
\* apalache-type: E Int
\* apalache-type: MaxW Int
\* apalache-type: Mutant Str
\* apalache-type: ex Int
\* apalache-type: pc Str
\* apalache-type: cur Int
\* apalache-type: slot Int
\* apalache-type: chunkStart Int
\* apalache-type: held Bool
\* apalache-type: copyPg Int
\* apalache-type: copyEp Int
\* apalache-type: copyVer Int
\* apalache-type: chunk Set(Int)
\* apalache-type: chunkVer Int
\* apalache-type: code Str
\* apalache-type: rowStart Int
\* apalache-type: outCur Set(<<Int, Int>>)
\* apalache-type: dup Bool
\* apalache-type: nested Bool
\* apalache-type: pageVer Int -> Int
\* apalache-type: pageEp Int -> Int
\* apalache-type: wlatch Int
\* apalache-type: wcount Int
\* apalache-type: dealloc Set(Int)
\* apalache-type: copies Int
\* apalache-type: badRead Bool
\* apalache-type: badFix Bool
\* apalache-type: nestedHeld Bool

CONSTANTS NP,   \* heap pages 1..NP in chain order
          NS,   \* slots per page 1..NS
          Cap,  \* rows a chunk holds
          E,    \* executions (scan opens) of the block
          MaxW, \* in-place writes per execution
          Mutant

\* the record classes the walk meets, per execution's snapshot:
\* "vis" a row the page answers for, "invis" no row for this snapshot,
\* "away" a visible version elsewhere (relocated, overflow, log): ends a chunk
Classes == {"vis", "invis", "away"}
\* layout: execution 1 sees page 1 = vis .. vis away, the other pages all invis; execution 2
\* no longer sees slot 1 of page 1 (a delete committed in between) and sees slot 2 of the
\* other pages (an insert committed in between)
Lay(e, p, s) ==
  IF p = 1 THEN (IF s = NS THEN "away" ELSE IF e >= 2 /\ s = 1 THEN "invis" ELSE "vis")
  ELSE IF e >= 2 /\ s = 2 THEN "vis" ELSE "invis"

VARIABLES ex, pc, cur, slot, chunkStart, held, copyPg, copyEp, copyVer,
          chunk, chunkVer, code, rowStart, outCur, dup, nested,
          pageVer, pageEp, wlatch, wcount, dealloc, copies,
          badRead, badFix, nestedHeld

vars == <<ex, pc, cur, slot, chunkStart, held, copyPg, copyEp, copyVer,
          chunk, chunkVer, code, rowStart, outCur, dup, nested,
          pageVer, pageEp, wlatch, wcount, dealloc, copies,
          badRead, badFix, nestedHeld>>

Pages == 1..NP
Slots == 1..NS

Init ==
  /\ ex = 1 /\ pc = "open" /\ cur = 0 /\ slot = 0 /\ chunkStart = 0
  /\ held = FALSE /\ copyPg = 0 /\ copyEp = 1 /\ copyVer = 0
  /\ chunk = {} /\ chunkVer = 0 /\ code = "none" /\ rowStart = 0
  /\ outCur = {} /\ dup = FALSE /\ nested = FALSE
  /\ pageVer = [p \in Pages |-> 0] /\ pageEp = [p \in Pages |-> 1]
  /\ wlatch = 0 /\ wcount = 0 /\ dealloc = {} /\ copies = 0
  /\ badRead = FALSE /\ badFix = FALSE /\ nestedHeld = FALSE

\* ---------------------------------------------------------------- scan ---
\* scan_reset_scan_block / heap_scancache_start: VPID_SET_NULL (local_cache_vpid)
Open ==
  /\ pc = "open"
  /\ copyPg' = IF Mutant = "stale_copy" THEN copyPg ELSE 0
  /\ cur' = 0 /\ held' = FALSE /\ outCur' = {} /\ dup' = FALSE /\ wcount' = 0
  /\ pc' = "next"
  /\ UNCHANGED <<ex, slot, chunkStart, copyEp, copyVer, chunk, chunkVer, code, rowStart,
                 nested, pageVer, pageEp, wlatch, dealloc, copies, badRead, badFix, nestedHeld>>

\* scan_batch_next_page: the first page; or the current page fixed again when let go
\* (OLD_PAGE_PREVENT_DEALLOC), its successor fixed, the current one unfixed (ordered fix)
NextPage ==
  /\ pc = "next"
  /\ IF cur = 0
       THEN /\ wlatch # 1
            /\ cur' = 1 /\ held' = TRUE /\ pc' = "collect" /\ UNCHANGED badFix
       ELSE /\ (held \/ wlatch # cur)
            /\ badFix' = (badFix \/ (~held /\ cur \in dealloc))
            /\ IF cur + 1 > NP
                 THEN cur' = cur /\ held' = FALSE /\ pc' = "endexec"
                 ELSE /\ wlatch # cur + 1
                      /\ cur' = cur + 1 /\ held' = TRUE /\ pc' = "collect"
  /\ slot' = 0 /\ copies' = 0
  /\ UNCHANGED <<ex, chunkStart, copyPg, copyEp, copyVer, chunk, chunkVer, code, rowStart,
                 outCur, dup, nested, pageVer, pageEp, wlatch, wcount, dealloc, badRead, nestedHeld>>

\* the walk heap_page_collect_visible makes from slot `from` over a page of execution epoch ep
StopAt(ep, p, from) ==
  IF \E s \in Slots : s > from /\ Lay(ep, p, s) = "away"
    THEN CHOOSE s \in Slots : s > from /\ Lay(ep, p, s) = "away"
                              /\ \A t \in Slots : (t > from /\ t < s) => Lay(ep, p, t) # "away"
    ELSE NS + 1
VisIn(ep, p, from, stop) == {s \in Slots : s > from /\ s < stop /\ Lay(ep, p, s) = "vis"}
FirstK(S, k) == {s \in S : Cardinality({t \in S : t <= s}) <= k}

\* heap_page_collect_visible: a later chunk of the page reads the copy its first chunk took;
\* else the page is fixed (if let go) and copied afresh (pgbuf_copy_page_for_scan)
Collect ==
  /\ pc = "collect"
  /\ LET reuse == (copyPg = cur) /\ (slot > 0 \/ Mutant = "stale_copy") /\ Mutant # "recopy_each_chunk"
         fixOk == reuse \/ held \/ wlatch # cur
         ep    == IF reuse THEN copyEp ELSE pageEp[cur]
         ver   == IF reuse THEN copyVer ELSE pageVer[cur]
         stop  == StopAt(ep, cur, slot)
         vis   == VisIn(ep, cur, slot, stop)
         rows  == IF Cardinality(vis) >= Cap THEN FirstK(vis, Cap) ELSE vis
         n     == Cardinality(rows)
         lastR == IF n = 0 THEN slot ELSE CHOOSE s \in rows : \A t \in rows : t <= s
         hAfter == held \/ ~reuse
         rc    == IF n >= Cap /\ Cardinality(vis) >= Cap THEN "SUCCESS"
                  ELSE IF stop = NS + 1 THEN "END"
                  ELSE IF n > 0 THEN "SUCCESS" ELSE "DOESNT_FIT"
     IN /\ fixOk
        /\ copyPg' = cur /\ copyEp' = ep /\ copyVer' = ver
        /\ copies' = IF reuse THEN copies ELSE copies + 1
        /\ chunkStart' = slot
        /\ slot' = IF rc = "SUCCESS" /\ n < Cap THEN stop - 1
                   ELSE IF rc = "END" THEN NS ELSE lastR
        /\ code' = rc
        /\ IF n > 0
             THEN /\ chunk' = rows /\ chunkVer' = ver /\ pc' = "eval"
                  \* heap_page_collect_let_go: the page goes once a row was collected
                  /\ held' = IF Mutant = "no_let_go" THEN hAfter ELSE FALSE
                  /\ UNCHANGED rowStart
             ELSE /\ chunk' = {} /\ UNCHANGED chunkVer
                  /\ held' = IF Mutant = "let_go_always" THEN FALSE ELSE hAfter
                  /\ IF rc = "END" THEN pc' = "next" /\ UNCHANGED rowStart
                     ELSE pc' = "rowpath" /\ rowStart' = slot
  /\ UNCHANGED <<ex, cur, outCur, dup, nested, pageVer, pageEp, wlatch, wcount, dealloc,
                 badRead, badFix, nestedHeld>>

\* expr_batch_run on the chunk: its filter or consumer may start another statement
EvalNested ==
  /\ pc = "eval" /\ ~nested
  /\ nested' = TRUE /\ nestedHeld' = (nestedHeld \/ held)
  /\ UNCHANGED <<ex, pc, cur, slot, chunkStart, held, copyPg, copyEp, copyVer, chunk, chunkVer,
                 code, rowStart, outCur, dup, pageVer, pageEp, wlatch, wcount, dealloc, copies,
                 badRead, badFix>>

\* the chunk's rows read: from the copy (or, mutant live_page, from the page itself)
RowsIntact ==
  IF Mutant = "live_page" THEN pageVer[cur] = chunkVer /\ pageEp[cur] = copyEp
  ELSE copyPg = cur /\ copyVer = chunkVer

EvalDone ==
  /\ pc = "eval"
  /\ badRead' = (badRead \/ ~RowsIntact)
  /\ dup' = (dup \/ \E s \in chunk : <<cur, s>> \in outCur)
  /\ outCur' = outCur \cup {<<cur, s>> : s \in chunk}
  /\ nested' = FALSE
  /\ pc' = IF code = "END" THEN "next" ELSE "collect"
  /\ UNCHANGED <<ex, cur, slot, chunkStart, held, copyPg, copyEp, copyVer, chunk, chunkVer, code,
                 rowStart, pageVer, pageEp, wlatch, wcount, dealloc, copies, badFix, nestedHeld>>

\* expr_batch_run hands the chunk back (EXPR_BATCH_FALLBACK): nothing of it accumulated
EvalFallback ==
  /\ pc = "eval"
  /\ badRead' = (badRead \/ ~RowsIntact)
  /\ nested' = FALSE /\ rowStart' = chunkStart /\ pc' = "rowpath"
  /\ UNCHANGED <<ex, cur, slot, chunkStart, held, copyPg, copyEp, copyVer, chunk, chunkVer, code,
                 outCur, dup, pageVer, pageEp, wlatch, wcount, dealloc, copies, badFix, nestedHeld>>

\* scan_batch_page_rowmode + heap_next_1page (cached): the rest of the page from rowStart, in the
\* copy when it is this page's, a visible version elsewhere read with the page fixed again
RowPath ==
  /\ pc = "rowpath"
  /\ LET reuse == copyPg = cur
         ep    == IF reuse THEN copyEp ELSE pageEp[cur]
         rows  == {s \in Slots : s > rowStart /\ Lay(ep, cur, s) \in {"vis", "away"}}
         needFix == ~held /\ (~reuse \/ \E s \in rows : Lay(ep, cur, s) = "away")
     IN /\ (~needFix \/ wlatch # cur)
        /\ badFix' = (badFix \/ (needFix /\ cur \in dealloc))
        /\ copyPg' = cur /\ copyEp' = ep
        /\ copyVer' = IF reuse THEN copyVer ELSE pageVer[cur]
        /\ copies' = IF reuse THEN copies ELSE copies + 1
        /\ dup' = (dup \/ \E s \in rows : <<cur, s>> \in outCur)
        /\ outCur' = outCur \cup {<<cur, s>> : s \in rows}
        \* a cached row path lets the page go after a row it returned
        /\ held' = IF rows # {} THEN FALSE ELSE (held \/ needFix)
        /\ pc' = "next"
  /\ UNCHANGED <<ex, cur, slot, chunkStart, chunk, chunkVer, code, rowStart, nested,
                 pageVer, pageEp, wlatch, wcount, dealloc, badRead, nestedHeld>>

\* the scan's end; between executions a writer commits what the next snapshot sees
EndExec ==
  /\ pc = "endexec" /\ wlatch = 0
  /\ IF ex < E
       THEN /\ ex' = ex + 1 /\ pc' = "open"
            /\ pageEp' = [p \in Pages |-> ex + 1]
            /\ pageVer' = [p \in Pages |-> pageVer[p] + 1]
       ELSE /\ pc' = "done" /\ UNCHANGED <<ex, pageEp, pageVer>>
  /\ UNCHANGED <<cur, slot, chunkStart, held, copyPg, copyEp, copyVer, chunk, chunkVer, code,
                 rowStart, outCur, dup, nested, wlatch, wcount, dealloc, copies,
                 badRead, badFix, nestedHeld>>

\* ---------------------------------------------------------- environment ---
\* an in-place change under the write latch (an UPDATE's new version, a slot moved by compaction):
\* the snapshot's visible rows stay, the bytes change
WriteLatch(p) ==
  /\ pc \notin {"done", "endexec"} /\ wlatch = 0 /\ wcount < MaxW /\ p \notin dealloc
  /\ ~(held /\ cur = p)
  /\ wlatch' = p /\ pageVer' = [pageVer EXCEPT ![p] = @ + 1] /\ wcount' = wcount + 1
  /\ UNCHANGED <<ex, pc, cur, slot, chunkStart, held, copyPg, copyEp, copyVer, chunk, chunkVer,
                 code, rowStart, outCur, dup, nested, pageEp, dealloc, copies, badRead, badFix, nestedHeld>>
WriteUnlatch ==
  /\ wlatch # 0 /\ wlatch' = 0
  /\ UNCHANGED <<ex, pc, cur, slot, chunkStart, held, copyPg, copyEp, copyVer, chunk, chunkVer,
                 code, rowStart, outCur, dup, nested, pageVer, pageEp, wcount, dealloc, copies,
                 badRead, badFix, nestedHeld>>
\* vacuum removes a page holding no record the active snapshot sees (heap_remove_page_on_vacuum)
Vacuum ==
  /\ pc \in {"collect", "eval", "rowpath", "next"} /\ cur # 0 /\ ~held /\ wlatch # cur
  /\ cur \notin dealloc
  /\ \A s \in Slots : Lay(pageEp[cur], cur, s) = "invis"
  /\ dealloc' = dealloc \cup {cur}
  /\ UNCHANGED <<ex, pc, cur, slot, chunkStart, held, copyPg, copyEp, copyVer, chunk, chunkVer,
                 code, rowStart, outCur, dup, nested, pageVer, pageEp, wlatch, wcount, copies,
                 badRead, badFix, nestedHeld>>

Done == pc = "done" /\ wlatch = 0 /\ UNCHANGED vars

Next ==
  \/ Open \/ NextPage \/ Collect \/ EvalNested \/ EvalDone \/ EvalFallback \/ RowPath \/ EndExec
  \/ \E p \in Pages : WriteLatch(p)
  \/ WriteUnlatch \/ Vacuum \/ Done

Spec == Init /\ [][Next]_vars /\ WF_vars(Open \/ NextPage \/ Collect \/ EvalDone \/ RowPath \/ EndExec \/ WriteUnlatch)

\* ------------------------------------------------------------ properties ---
TypeOK ==
  /\ ex \in 1..E /\ cur \in 0..NP /\ slot \in 0..NS /\ held \in BOOLEAN
  /\ copyPg \in 0..NP /\ chunk \subseteq Slots /\ wlatch \in 0..NP /\ dealloc \subseteq Pages

\* C1 (JIRA AC 2, CBRD-28426 rule): no statement starts under the chunk while the scan holds its page
NoNestedWhileHeld == ~nestedHeld
\* C2: the chunk's rows are read from bytes that stayed as collected
NoStaleRows == ~badRead
\* C6: a page fixed again after it was let go was not deallocated
NoFixOfFreedPage == ~badFix
\* C3: each execution returns exactly the rows its snapshot sees, once each
\* @type: Int => Set(<<Int, Int>>);
VisibleRows(e) == {<<p, s>> \in Pages \X Slots : Lay(e, p, s) \in {"vis", "away"}}
SameRows == pc = "endexec" => (outCur = VisibleRows(ex) /\ ~dup)
\* C7 (PR body: the page's next chunk reuses the copy): one copy per page visit
OneCopyPerVisit == copies <= 1

Terminates == <>(pc = "done")

\* ------------------------------------------------------ inductive invariant ---
Cls(p, s) == Lay(ex, p, s)
\* @type: (Int, Int) => Set(<<Int, Int>>);
Emitted(p, upto) == {<<p, s>> : s \in {t \in Slots : t <= upto /\ Cls(p, t) = "vis"}}
Before(c) == {r \in VisibleRows(ex) : r[1] < c}
NoAwayUpTo(upto) == \A t \in Slots : t <= upto => Cls(cur, t) # "away"
HasVisible(p) == \E t \in Slots : Cls(p, t) \in {"vis", "away"}

WellFormed ==
  /\ ex \in 1..E /\ cur \in 0..NP /\ slot \in 0..NS /\ chunkStart \in 0..NS /\ rowStart \in 0..NS
  /\ held \in BOOLEAN /\ dup \in BOOLEAN /\ nested \in BOOLEAN
  /\ badRead \in BOOLEAN /\ badFix \in BOOLEAN /\ nestedHeld \in BOOLEAN
  /\ copyPg \in 0..NP /\ copyEp \in 1..E /\ chunk \in SUBSET Slots /\ wlatch \in 0..NP
  /\ wcount \in Int /\ wcount >= 0 /\ wcount <= MaxW /\ copies \in 0..1 /\ dealloc \in SUBSET Pages /\ outCur \in SUBSET (Pages \X Slots)
  /\ code \in {"none", "SUCCESS", "END", "DOESNT_FIT"}
  /\ pc \in {"open", "next", "collect", "eval", "rowpath", "endexec", "done"}
  /\ pageVer \in [Pages -> Int] /\ pageEp \in [Pages -> 1..E]
  /\ \A p \in Pages : pageEp[p] = ex /\ pageVer[p] >= 0
  /\ copyVer \in Int /\ chunkVer \in Int /\ copyVer >= 0 /\ chunkVer >= 0
WalkState ==
  /\ (held => cur > 0)
  /\ (pc \in {"collect", "eval", "rowpath"} => cur \in Pages)
  /\ (wlatch # 0 => ~(held /\ cur = wlatch))
  /\ (nested => pc = "eval")
  /\ (pc = "eval" => ~held)
  /\ (pc \in {"collect", "eval"} => NoAwayUpTo(slot))
  /\ (pc = "collect" => (IF slot > 0 THEN copyPg = cur /\ copies = 1 /\ ~held ELSE copies = 0 /\ held))
  /\ (pc = "eval" => /\ copyPg = cur /\ copies = 1 /\ copyVer = chunkVer /\ chunkStart < slot
                     /\ chunk = {t \in Slots : chunkStart < t /\ t <= slot /\ Cls(cur, t) = "vis"}
                     /\ chunk # {} /\ code \in {"SUCCESS", "END"}
                     /\ (code = "END" => slot = NS))
  /\ (pc = "rowpath" => copyPg = cur /\ copies = 1 /\ NoAwayUpTo(rowStart))
  /\ (copyPg # 0 /\ pc # "open" => copyEp = ex)
  /\ (pc \in {"collect", "eval", "rowpath", "next"} /\ cur > 0 /\ ~held => HasVisible(cur))
  /\ dealloc = {}
Progress ==
  /\ (pc = "next" => outCur = Before(cur + 1))
  /\ (pc = "collect" => outCur = Before(cur) \cup Emitted(cur, slot))
  /\ (pc = "eval" => outCur = Before(cur) \cup Emitted(cur, chunkStart))
  /\ (pc = "rowpath" => outCur = Before(cur) \cup Emitted(cur, rowStart))
  /\ (pc = "endexec" => outCur = VisibleRows(ex) /\ cur = NP)
  /\ ~dup

IndInv ==
  /\ WellFormed
  /\ WalkState
  /\ Progress
  /\ NoNestedWhileHeld
  /\ NoStaleRows
  /\ NoFixOfFreedPage
  /\ SameRows
  /\ OneCopyPerVisit

\* role-set sizes fixed (pages, slots, executions); the chunk cap and the writer's bound over every value
CInit == NP = 2 /\ NS = 3 /\ E = 2 /\ Mutant = "none" /\ Cap \in Nat /\ Cap >= 1 /\ MaxW \in Nat

\* witnesses
NotFallback == ~(pc = "rowpath" /\ chunkStart > 0)
NotNestedUnheld == ~(nested /\ ~held)
NotWriteUnderChunk == ~(pc = "eval" /\ wlatch = cur)
NotSecondExecDone == ~(pc = "endexec" /\ ex = 2)
=============================================================================
