------------------------- MODULE LeafLatchReentry -------------------------
(* CBRD-28421 (CBRD-20048): an index scan evaluates its key filter with its B-tree leaf latched; a table subquery
   of that filter (ALL / SOME / IN) runs at its first evaluation and scans the same index from the root, so one
   thread asks for the root and for left leaves while it holds a leaf to their right (develop 3f4816831,
   btree_range_scan_advance_over_filtered_keys -> eval_key_filter -> EXECUTE_REGU_VARIABLE_XASL).

   The tree is one root (page 0) over a chain of leaves 1..NLeaf. The latch order of the B-tree is the page
   number here: root before leaf, left leaf before right leaf. Writers follow it: a split fixes the root, the
   leaf, then the next leaf to repair its previous-leaf link (btree_split_node); a delete or vacuum traversal
   fixes the root, the leaf, then the right sibling to test a merge, and a merge then fixes the leaf after the
   pair for the same link (btree_merge_node_and_advance, btree_merge_node).

   Latches are pgbuf's: READ joins READ only while no thread waits or the requester already holds the page; a
   waiter queues in order and the last unfix hands the latch over; a waiter that gives up (latch timeout,
   interrupt) leaves the queue with an error.

   A stored function in the same place (kind "sp") runs its SQL on another thread of the transaction (Helpers),
   which is not a holder of the caller's pages: its READ request queues behind a waiting writer while the caller
   waits for the function (CBRD-28380; the leaf here also stands for the heap page of a fixed heap scan and for the
   leaf of a covered leaf visit). Mutant "sp_under_latch" is that code.

   Opt is how a query runs the subquery of its key filter: "preexec" before the scan fixes a page, "datafilter"
   after the leaf is released (the term is a data filter), "yield" at the first key that needs it, after
   releasing the leaf, with the scan then located again from the root. Mutant "reentry_under_leaf" is the code:
   the subquery runs with the leaf held. Mutant "skip_prev_link" is the code of btree_split_node and
   btree_merge_node: a failed fix of the next leaf is read as "no next leaf" and the change is committed. *)
EXTENDS Integers, FiniteSets

CONSTANTS Queries, Helpers, Splitters, Mergers, NLeaf, Options, Kinds, Needs, Mutant, Timeouts, MaxGiveUp

\* apalache-type: Queries Set(Str)
\* apalache-type: Helpers Set(Str)
\* apalache-type: Kinds Set(Str)
\* apalache-type: Splitters Set(Str)
\* apalache-type: Mergers Set(Str)
\* apalache-type: NLeaf Int
\* apalache-type: Options Set(Str)
\* apalache-type: Needs Set(Bool)
\* apalache-type: Mutant Str
\* apalache-type: Timeouts Bool
\* apalache-type: MaxGiveUp Int

ASSUME Assm ==
  /\ NLeaf \in Nat /\ NLeaf >= 2 /\ MaxGiveUp \in Nat /\ Timeouts \in BOOLEAN
  /\ Options # {} /\ Options \subseteq {"preexec", "datafilter", "yield"}
  /\ Needs # {} /\ Needs \subseteq BOOLEAN      \* whether a key of the range reaches the key filter
  /\ Kinds # {} /\ Kinds \subseteq {"subquery", "sp"}      \* what the filter term runs
  \* "code" is the engine at 3f4816831: the next three together
  /\ Mutant \in {"none", "code", "reentry_under_leaf", "sp_under_latch", "skip_prev_link", "rerun_subq"}

Threads == Queries \cup Helpers \cup Splitters \cup Mergers
\* the thread that runs the SQL of a stored function called by query q
HelperOf(q) == IF q = "q1" THEN "h1" ELSE "h2"
ASSUME HelperAssm == Helpers = {HelperOf(q) : q \in Queries}
Root == 0
Leaves == 1..NLeaf
Pages == 0..NLeaf
NoPage == -1

VARIABLES pc, cnt, pmode, wantP, wantM, qpos, resume, tgt, cur, need, opt, kind, after, merge,
          subqRuns, subqUnneeded, heapBeforeFilter, prevStale, gaveUp, failed

\* apalache-type: pc Str -> Str
\* apalache-type: cnt Str -> (Int -> Int)
\* apalache-type: pmode Int -> Str
\* apalache-type: wantP Str -> Int
\* apalache-type: wantM Str -> Str
\* apalache-type: qpos Str -> Int
\* apalache-type: resume Str -> Str
\* apalache-type: tgt Str -> Int
\* apalache-type: cur Str -> Int
\* apalache-type: need Str -> Bool
\* apalache-type: opt Str -> Str
\* apalache-type: kind Str -> Str
\* apalache-type: after Str -> Str
\* apalache-type: merge Str -> Bool
\* apalache-type: subqRuns Str -> Int
\* apalache-type: subqUnneeded Bool
\* apalache-type: heapBeforeFilter Bool
\* apalache-type: prevStale Bool
\* apalache-type: gaveUp Int
\* apalache-type: failed Str -> Bool

vars == <<pc, cnt, pmode, wantP, wantM, qpos, resume, tgt, cur, need, opt, kind, after, merge,
          subqRuns, subqUnneeded, heapBeforeFilter, prevStale, gaveUp, failed>>

-----------------------------------------------------------------------------
(* Page latches: pgbuf_latch_bcb_upon_fix, pgbuf_block_bcb, pgbuf_wakeup_reader_writer,
   pgbuf_timed_sleep_error_handling (page_buffer.c). *)

Holds(t, p) == cnt[t][p] > 0
Waiters(p) == {u \in Threads : wantP[u] = p}
\* qpos is the place in the queue of the page waited for (1 is the head), 0 for a thread that does not wait
IsFirst(u, p) == wantP[u] = p /\ qpos[u] = 1
\* the queue places after the waiters of G left
PosAfter(G) ==
  [u \in Threads |->
     IF u \in G \/ wantP[u] = NoPage THEN 0
     ELSE qpos[u] - Cardinality({g \in G : wantP[g] = wantP[u] /\ qpos[g] < qpos[u]})]
FirstMode(p) == IF \E u \in Threads : IsFirst(u, p) /\ wantM[u] = "W" THEN "W" ELSE "R"

\* a READ request on a READ-latched page passes a waiter only when the requester already holds the page
CanGrant(t, p, m) ==
  \/ pmode[p] = "N"
  \/ m = "R" /\ pmode[p] = "R" /\ (Waiters(p) = {} \/ Holds(t, p))
  \/ Holds(t, p) /\ pmode[p] = "W"

\* dead-ok: `KeepWait`: frame condition under a body listed in this table; live, main, opt-datafilter, opt-preexec-subquery, opt-...
KeepWait == wantP' = wantP /\ wantM' = wantM /\ qpos' = qpos /\ resume' = resume
KeepScan == /\ tgt' = tgt /\ cur' = cur /\ need' = need /\ opt' = opt /\ kind' = kind /\ after' = after
            /\ merge' = merge
KeepGhost == /\ subqRuns' = subqRuns /\ subqUnneeded' = subqUnneeded /\ heapBeforeFilter' = heapBeforeFilter
             /\ prevStale' = prevStale /\ gaveUp' = gaveUp /\ failed' = failed

\* an unconditional fix: granted at once, or the thread queues and sleeps
Fix(t, p, m, next) ==
  IF CanGrant(t, p, m)
  \* dead-ok: `Fix`: a fix the cfg cannot reach: the leaf after the merged pair needs 3 leaves (cfgs with `NLeaf = 2`)
  THEN /\ cnt' = [cnt EXCEPT ![t][p] = @ + 1]
       /\ pmode' = [pmode EXCEPT ![p] = IF @ = "N" THEN m ELSE @]
       /\ pc' = [pc EXCEPT ![t] = next]
       /\ KeepWait
  \* dead-ok: `Fix`: a fix the cfg cannot reach: the leaf after the merged pair needs 3 leaves (cfgs with `NLeaf = 2`)
  ELSE /\ wantP' = [wantP EXCEPT ![t] = p]
       /\ wantM' = [wantM EXCEPT ![t] = m]
       /\ qpos' = [qpos EXCEPT ![t] = Cardinality(Waiters(p)) + 1]
       /\ resume' = [resume EXCEPT ![t] = next]
       /\ pc' = [pc EXCEPT ![t] = "wait"]
       /\ cnt' = cnt /\ pmode' = pmode

\* thread t drops every fix it has on the pages of PS; a page left with no holder is handed to the first waiter,
\* and with a reader first, to every waiting reader
Freed(t, PS) == {p \in PS : Holds(t, p) /\ \A u \in Threads \ {t} : ~Holds(u, p)}
Granted(t, PS) ==
  {u \in Threads : wantP[u] \in Freed(t, PS)
                   /\ (IsFirst(u, wantP[u]) \/ (FirstMode(wantP[u]) = "R" /\ wantM[u] = "R"))}
Release(t, PS, next) ==
  \* dead-ok: `Release`: the release before a nested statement (`DfUnfix`, `YUnfix`) or the handover of a path the cfg does not take
  /\ cnt' = [u \in Threads |-> [p \in Pages |->
               IF u = t /\ p \in PS THEN 0
               ELSE IF u \in Granted(t, PS) /\ wantP[u] = p THEN 1 ELSE cnt[u][p]]]
  \* dead-ok: `Release`: the release before a nested statement (`DfUnfix`, `YUnfix`) or the handover of a path the cfg does not take
  /\ pmode' = [p \in Pages |->
                 IF p \in Freed(t, PS) THEN (IF Waiters(p) = {} THEN "N" ELSE FirstMode(p)) ELSE pmode[p]]
  \* dead-ok: `Release`: the release before a nested statement (`DfUnfix`, `YUnfix`) or the handover of a path the cfg does not take
  /\ wantP' = [u \in Threads |-> IF u \in Granted(t, PS) THEN NoPage ELSE wantP[u]]
  /\ wantM' = [u \in Threads |-> IF u \in Granted(t, PS) THEN "-" ELSE wantM[u]]
  /\ pc' = [u \in Threads |-> IF u = t THEN next ELSE IF u \in Granted(t, PS) THEN resume[u] ELSE pc[u]]
  /\ qpos' = PosAfter(Granted(t, PS))
  /\ resume' = [u \in Threads |-> IF u \in Granted(t, PS) THEN "-" ELSE resume[u]]

\* one unfix: a page fixed twice by the thread stays latched
Unfix(t, p, next) ==
  IF cnt[t][p] > 1
  \* dead-ok: `Unfix`: the branch for a page the thread fixed twice: only the code mutant `reentry_under_leaf` re-fixes the outer l...
  THEN /\ cnt' = [cnt EXCEPT ![t][p] = @ - 1] /\ pmode' = pmode /\ pc' = [pc EXCEPT ![t] = next] /\ KeepWait
  ELSE Release(t, {p}, next)

ReleaseAll(t, next) == Release(t, Pages, next)

-----------------------------------------------------------------------------
\* how query q runs the subquery of its key filter
\* "code": in place, with the leaf held. A stored function has nothing to precompute: under "preexec" its term is a
\* data filter.
UnderLatch(q) == \/ kind[q] = "subquery" /\ Mutant \in {"reentry_under_leaf", "code"}
                 \/ kind[q] = "sp" /\ Mutant \in {"sp_under_latch", "code"}
Mode(q) == IF UnderLatch(q) THEN "code" ELSE IF kind[q] = "sp" /\ opt[q] = "preexec" THEN "datafilter" ELSE opt[q]

QStart(q) ==
  /\ pc[q] = "q_start"
  /\ \E n \in Needs, l \in Leaves, o \in Options, k \in Kinds :
       /\ need' = [need EXCEPT ![q] = n]          \* does a key of the range reach the key filter
       /\ tgt' = [tgt EXCEPT ![q] = l]            \* the leaf of that key
       /\ opt' = [opt EXCEPT ![q] = o]
       /\ kind' = [kind EXCEPT ![q] = k]
       /\ IF k = "subquery" /\ o = "preexec" /\ Mutant \notin {"reentry_under_leaf", "code"}
          \* dead-ok: `QStart`: the branch of an option or kind the cfg does not run (one option per cfg; `opt-*` and `Kinds`)
          THEN /\ pc' = [pc EXCEPT ![q] = "nest"]
               /\ after' = [after EXCEPT ![q] = "o_root"]
               /\ subqUnneeded' = (subqUnneeded \/ ~n)
          ELSE /\ pc' = [pc EXCEPT ![q] = "o_root"]
               /\ after' = after /\ subqUnneeded' = subqUnneeded
  /\ cnt' = cnt /\ pmode' = pmode /\ KeepWait /\ cur' = cur /\ merge' = merge
  /\ subqRuns' = subqRuns /\ heapBeforeFilter' = heapBeforeFilter /\ prevStale' = prevStale
  /\ gaveUp' = gaveUp /\ failed' = failed

\* the nested statement starts: on the query's own thread (a subquery) or on its helper (a stored function), for
\* which the query then waits
Nest(q) ==
  /\ pc[q] = "nest"
  /\ pc' = IF kind[q] = "sp" THEN [pc EXCEPT ![q] = "call", ![HelperOf(q)] = "sub_root"]
           ELSE [pc EXCEPT ![q] = "sub_root"]
  /\ cnt' = cnt /\ pmode' = pmode /\ KeepWait /\ KeepScan /\ KeepGhost
Return(q) ==
  /\ pc[q] = "call" /\ pc[HelperOf(q)] \in {"h_ret", "h_fail"}
  \* dead-ok: `Return`: the helper of a stored function comes back: cfgs that run kind "subquery" only
  /\ pc' = [pc EXCEPT ![q] = IF pc[HelperOf(q)] = "h_ret" THEN after[q] ELSE "q_err", ![HelperOf(q)] = "h_idle"]
  /\ subqRuns' = [subqRuns EXCEPT ![q] = IF pc[HelperOf(q)] = "h_ret" THEN @ + 1 ELSE @]
  /\ cnt' = cnt /\ pmode' = pmode /\ KeepWait /\ KeepScan
  /\ subqUnneeded' = subqUnneeded /\ heapBeforeFilter' = heapBeforeFilter /\ prevStale' = prevStale
  /\ gaveUp' = gaveUp /\ failed' = failed

\* outer scan: root, leaf (with the root held), root released
ORoot(q) == pc[q] = "o_root" /\ Fix(q, Root, "R", "o_leaf") /\ KeepScan /\ KeepGhost
OLeaf(q) == pc[q] = "o_leaf" /\ Fix(q, tgt[q], "R", "o_unroot") /\ KeepScan /\ KeepGhost
OUnroot(q) == pc[q] = "o_unroot" /\ Unfix(q, Root, "o_eval") /\ KeepScan /\ KeepGhost

\* the key filter is evaluated with the leaf latched
OEval(q) ==
  /\ pc[q] = "o_eval"
  /\ IF ~need[q] \/ ((subqRuns[q] > 0 \/ Mode(q) = "preexec") /\ Mutant # "rerun_subq")
     THEN pc' = [pc EXCEPT ![q] = "o_done"] /\ after' = after
     ELSE IF Mode(q) = "code"
     \* dead-ok: `OEval`: the branch of `Mode = "code"` (mutants only) or of an option the cfg does not run
     THEN pc' = [pc EXCEPT ![q] = "nest"] /\ after' = [after EXCEPT ![q] = "o_done"]
     ELSE IF Mode(q) = "datafilter"
     \* dead-ok: `OEval`: the branch of `Mode = "code"` (mutants only) or of an option the cfg does not run
     THEN pc' = [pc EXCEPT ![q] = "df_unfix"] /\ after' = after
     ELSE pc' = [pc EXCEPT ![q] = "y_unfix"] /\ after' = after
  /\ cnt' = cnt /\ pmode' = pmode /\ KeepWait /\ KeepGhost
  /\ tgt' = tgt /\ cur' = cur /\ need' = need /\ opt' = opt /\ kind' = kind /\ merge' = merge

\* data filter: the key leaves the leaf first (for a scan that does not cover the query, through the heap)
DfUnfix(q) ==
  /\ pc[q] = "df_unfix" /\ Unfix(q, tgt[q], "nest")
  \* dead-ok: `DfUnfix`: option "datafilter", or a stored function under "preexec": cfgs that run neither
  /\ after' = [after EXCEPT ![q] = "done"]
  /\ heapBeforeFilter' = TRUE
  /\ tgt' = tgt /\ cur' = cur /\ need' = need /\ opt' = opt /\ kind' = kind /\ merge' = merge
  /\ subqRuns' = subqRuns /\ subqUnneeded' = subqUnneeded /\ prevStale' = prevStale
  /\ gaveUp' = gaveUp /\ failed' = failed

\* yield: release the leaf, run the subquery, locate the key again from the root
YUnfix(q) ==
  /\ pc[q] = "y_unfix" /\ Unfix(q, tgt[q], "nest")
  \* dead-ok: `YUnfix`: option "yield": the comparison cfg `opt-yield` only (round 2 chose "preexec")
  /\ after' = [after EXCEPT ![q] = "o_root"]
  /\ tgt' = tgt /\ cur' = cur /\ need' = need /\ opt' = opt /\ kind' = kind /\ merge' = merge /\ KeepGhost

ODone(q) == pc[q] = "o_done" /\ Unfix(q, tgt[q], "done") /\ KeepScan /\ KeepGhost

\* the nested statement: an index scan of the same B-tree from its leftmost leaf, by the query or by its helper
SubRoot(q) == pc[q] = "sub_root" /\ Fix(q, Root, "R", "sub_first") /\ KeepScan /\ KeepGhost
SubFirst(q) ==
  /\ pc[q] = "sub_first" /\ Fix(q, 1, "R", "sub_unroot")
  /\ cur' = [cur EXCEPT ![q] = 1]
  /\ tgt' = tgt /\ need' = need /\ opt' = opt /\ kind' = kind /\ after' = after /\ merge' = merge /\ KeepGhost
SubUnroot(q) == pc[q] = "sub_unroot" /\ Unfix(q, Root, "sub_walk") /\ KeepScan /\ KeepGhost
SubWalk(q) ==
  /\ pc[q] = "sub_walk"
  /\ \/ cur[q] < NLeaf /\ Fix(q, cur[q] + 1, "R", "sub_unprev")
     \/ /\ pc' = [pc EXCEPT ![q] = "sub_end"]          \* the range ends in this leaf
        /\ cnt' = cnt /\ pmode' = pmode /\ KeepWait
  /\ KeepScan /\ KeepGhost
SubUnprev(q) ==
  /\ pc[q] = "sub_unprev" /\ Unfix(q, cur[q], "sub_walk")
  /\ cur' = [cur EXCEPT ![q] = @ + 1]
  /\ tgt' = tgt /\ need' = need /\ opt' = opt /\ kind' = kind /\ after' = after /\ merge' = merge /\ KeepGhost
SubEnd(q) ==
  /\ pc[q] = "sub_end" /\ Unfix(q, cur[q], IF q \in Helpers THEN "h_ret" ELSE after[q])
  /\ subqRuns' = [subqRuns EXCEPT ![q] = IF q \in Helpers THEN @ ELSE @ + 1]
  /\ KeepScan /\ subqUnneeded' = subqUnneeded /\ heapBeforeFilter' = heapBeforeFilter
  /\ prevStale' = prevStale /\ gaveUp' = gaveUp /\ failed' = failed

\* a split of leaf tgt: root, leaf, then the next leaf for its previous-leaf link
SStart(s) ==
  /\ pc[s] = "s_start"
  /\ \E l \in Leaves : tgt' = [tgt EXCEPT ![s] = l]
  /\ pc' = [pc EXCEPT ![s] = "s_root"]
  /\ cnt' = cnt /\ pmode' = pmode /\ KeepWait /\ KeepGhost
  /\ cur' = cur /\ need' = need /\ opt' = opt /\ kind' = kind /\ after' = after /\ merge' = merge
SRoot(s) == pc[s] = "s_root" /\ Fix(s, Root, "W", "s_leaf") /\ KeepScan /\ KeepGhost
SLeaf(s) == pc[s] = "s_leaf" /\ Fix(s, tgt[s], "W", "s_next") /\ KeepScan /\ KeepGhost
SNext(s) ==
  /\ pc[s] = "s_next"
  /\ IF tgt[s] < NLeaf
     THEN Fix(s, tgt[s] + 1, "W", "s_link")
     ELSE pc' = [pc EXCEPT ![s] = "s_commit"] /\ cnt' = cnt /\ pmode' = pmode /\ KeepWait
  /\ KeepScan /\ KeepGhost
SLink(s) == pc[s] = "s_link" /\ Unfix(s, tgt[s] + 1, "s_commit") /\ KeepScan /\ KeepGhost

\* a delete or vacuum traversal to leaf tgt: the right sibling is fixed before the merge test; a merge then
\* fixes the leaf after the pair
MStart(m) ==
  /\ pc[m] = "m_start"
  /\ \E l \in Leaves, d \in BOOLEAN :
       /\ (d => l < NLeaf)
       /\ tgt' = [tgt EXCEPT ![m] = l] /\ merge' = [merge EXCEPT ![m] = d]
  /\ pc' = [pc EXCEPT ![m] = "m_root"]
  /\ cnt' = cnt /\ pmode' = pmode /\ KeepWait /\ KeepGhost
  /\ cur' = cur /\ need' = need /\ opt' = opt /\ kind' = kind /\ after' = after
MRoot(m) ==
  pc[m] = "m_root" /\ Fix(m, Root, IF merge[m] THEN "W" ELSE "R", "m_leaf") /\ KeepScan /\ KeepGhost
MLeaf(m) == pc[m] = "m_leaf" /\ Fix(m, tgt[m], "W", "m_right") /\ KeepScan /\ KeepGhost
MRight(m) ==
  /\ pc[m] = "m_right"
  /\ IF tgt[m] < NLeaf
     THEN Fix(m, tgt[m] + 1, "W", "m_decide")
     ELSE pc' = [pc EXCEPT ![m] = "m_commit"] /\ cnt' = cnt /\ pmode' = pmode /\ KeepWait
  /\ KeepScan /\ KeepGhost
MDecide(m) ==
  /\ pc[m] = "m_decide"
  /\ IF merge[m]
     THEN pc' = [pc EXCEPT ![m] = "m_next"] /\ cnt' = cnt /\ pmode' = pmode /\ KeepWait
     ELSE Unfix(m, tgt[m] + 1, "m_commit")
  /\ KeepScan /\ KeepGhost
MNext(m) ==
  /\ pc[m] = "m_next"
  /\ IF tgt[m] + 2 <= NLeaf
     THEN Fix(m, tgt[m] + 2, "W", "m_link")
     ELSE pc' = [pc EXCEPT ![m] = "m_commit"] /\ cnt' = cnt /\ pmode' = pmode /\ KeepWait
  /\ KeepScan /\ KeepGhost
MLink(m) == pc[m] = "m_link" /\ Unfix(m, tgt[m] + 2, "m_commit") /\ KeepScan /\ KeepGhost

\* the end of a thread's work, with or without an error: every page it still holds is released
Finish(t) ==
  /\ pc[t] \in {"s_commit", "m_commit", "q_err", "s_abort", "m_abort", "h_abort"}
  /\ ReleaseAll(t, IF t \in Helpers THEN "h_fail" ELSE "done")
  /\ failed' = [failed EXCEPT ![t] = @ \/ pc[t] \in {"q_err", "s_abort", "m_abort", "h_abort"}]
  /\ KeepScan /\ subqRuns' = subqRuns /\ subqUnneeded' = subqUnneeded
  /\ heapBeforeFilter' = heapBeforeFilter /\ prevStale' = prevStale /\ gaveUp' = gaveUp

\* fault: a waiter gives up (latch timeout, interrupt). pgbuf_timed_sleep_error_handling: when it was first in the
\* queue of a READ-latched page, the readers now at the head join the latch.
SkipsLink(t) == Mutant \in {"skip_prev_link", "code"} /\ resume[t] \in {"s_link", "m_link"}
OnGiveUp(t) ==
  IF t \in Queries THEN "q_err"
  ELSE IF t \in Helpers THEN "h_abort"
  ELSE IF t \in Splitters THEN (IF SkipsLink(t) THEN "s_commit" ELSE "s_abort")
  ELSE (IF SkipsLink(t) THEN "m_commit" ELSE "m_abort")
Lead(t) ==
  IF IsFirst(t, wantP[t]) /\ pmode[wantP[t]] = "R"
  THEN {u \in Waiters(wantP[t]) \ {t} :
          wantM[u] = "R" /\ \A v \in Waiters(wantP[t]) \ {t} : wantM[v] = "W" => qpos[u] < qpos[v]}
  ELSE {}
GiveUp(t) ==
  /\ Timeouts /\ pc[t] = "wait" /\ gaveUp < MaxGiveUp
  \* dead-ok: `GiveUp`: `Timeouts = FALSE` in the cfg (C5 is claimed with no waiter giving up); fires in the main cfg
  /\ cnt' = [u \in Threads |-> [p \in Pages |-> IF u \in Lead(t) /\ p = wantP[t] THEN 1 ELSE cnt[u][p]]]
  /\ wantP' = [u \in Threads |-> IF u = t \/ u \in Lead(t) THEN NoPage ELSE wantP[u]]
  /\ wantM' = [u \in Threads |-> IF u = t \/ u \in Lead(t) THEN "-" ELSE wantM[u]]
  /\ pc' = [u \in Threads |-> IF u = t THEN OnGiveUp(t) ELSE IF u \in Lead(t) THEN resume[u] ELSE pc[u]]
  /\ pmode' = pmode
  /\ qpos' = PosAfter(Lead(t) \cup {t})
  /\ resume' = [u \in Threads |-> IF u = t \/ u \in Lead(t) THEN "-" ELSE resume[u]]
  /\ gaveUp' = gaveUp + 1
  /\ prevStale' = (prevStale \/ SkipsLink(t))      \* the change is committed with the next leaf's link unrepaired
  /\ KeepScan /\ subqRuns' = subqRuns /\ subqUnneeded' = subqUnneeded
  /\ heapBeforeFilter' = heapBeforeFilter /\ failed' = failed

-----------------------------------------------------------------------------
Init ==
  /\ pc = [t \in Threads |-> IF t \in Queries THEN "q_start" ELSE IF t \in Helpers THEN "h_idle"
                              ELSE IF t \in Splitters THEN "s_start" ELSE "m_start"]
  /\ cnt = [t \in Threads |-> [p \in Pages |-> 0]]
  /\ pmode = [p \in Pages |-> "N"]
  /\ wantP = [t \in Threads |-> NoPage]
  /\ wantM = [t \in Threads |-> "-"]
  /\ qpos = [t \in Threads |-> 0]
  /\ resume = [t \in Threads |-> "-"]
  /\ tgt = [t \in Threads |-> 1]
  /\ cur = [t \in Threads |-> 1]
  /\ need = [t \in Threads |-> FALSE]
  /\ opt = [t \in Threads |-> "yield"]
  /\ kind = [t \in Threads |-> "subquery"]
  /\ after = [t \in Threads |-> "-"]
  /\ merge = [t \in Threads |-> FALSE]
  /\ subqRuns = [t \in Threads |-> 0]
  /\ subqUnneeded = FALSE /\ heapBeforeFilter = FALSE /\ prevStale = FALSE
  /\ gaveUp = 0
  /\ failed = [t \in Threads |-> FALSE]

Step(t) ==
  \/ t \in Queries /\ (\/ QStart(t) \/ ORoot(t) \/ OLeaf(t) \/ OUnroot(t) \/ OEval(t) \/ DfUnfix(t) \/ YUnfix(t)
                       \/ ODone(t) \/ Nest(t) \/ Return(t))
  \/ t \in Queries \cup Helpers /\ (\/ SubRoot(t) \/ SubFirst(t) \/ SubUnroot(t) \/ SubWalk(t) \/ SubUnprev(t)
                                     \/ SubEnd(t))
  \/ t \in Splitters /\ (SStart(t) \/ SRoot(t) \/ SLeaf(t) \/ SNext(t) \/ SLink(t))
  \/ t \in Mergers /\ (\/ MStart(t) \/ MRoot(t) \/ MLeaf(t) \/ MRight(t) \/ MDecide(t) \/ MNext(t) \/ MLink(t))
  \/ Finish(t)

AllDone == \A t \in Threads : pc[t] \in {"done", "h_idle"}
Next == (\E t \in Threads : Step(t) \/ GiveUp(t)) \/ (AllDone /\ UNCHANGED vars)

Spec == Init /\ [][Next]_vars /\ \A t \in Threads : WF_vars(Step(t))

-----------------------------------------------------------------------------
(* Properties *)

\* C1: a thread waits only for a page after every page it holds (root, then leaves left to right)
NoReverseWait == \A t \in Threads : \A p \in Pages : (wantP[t] # NoPage /\ Holds(t, p)) => p < wantP[t]

\* C2: a nested statement (a subquery, the SQL of a stored function) starts, and is waited for, with no page fixed
\* by the thread that runs the outer scan
NoLatchAtNested == \A q \in Queries : \A p \in Pages : pc[q] \in {"nest", "call"} => cnt[q][p] = 0

\* C3: a committed split or merge has repaired the previous-leaf link of the leaf after it
ChainConsistent == ~prevStale

\* C4: the subquery runs at most once for a query
SubqAtMostOnce == \A q \in Queries : subqRuns[q] <= 1

\* C5: every statement ends (no latch wait lasts forever), without any waiter giving up
Finishes == <>AllDone

\* option claims: the subquery does not run when no key reaches the filter; a key is filtered before it leaves the
\* leaf
LazySubq == ~subqUnneeded
FilterBeforeHeap == ~heapBeforeFilter

\* witnesses
NotAllDoneClean == ~(AllDone /\ \A t \in Threads : ~failed[t])
NotGaveUp == gaveUp = 0
NotQueuedReaderBehindWriter ==
  ~(\E t \in Queries, p \in Pages : wantP[t] = p /\ pmode[p] = "R" /\ \E u \in Threads : wantP[u] = p /\ wantM[u] = "W")
NotSubqRan == \A q \in Queries : subqRuns[q] = 0
NotSpRan == \A q \in Queries : ~(kind[q] = "sp" /\ subqRuns[q] = 1)

-----------------------------------------------------------------------------
(* Inductive invariant *)

SubPc == {"sub_root", "sub_first", "sub_unroot", "sub_walk", "sub_unprev", "sub_end"}
PcQ == {"q_start", "o_root", "o_leaf", "o_unroot", "o_eval", "df_unfix", "y_unfix", "o_done", "nest", "call",
        "q_err", "wait", "done"} \cup SubPc
PcH == {"h_idle", "h_ret", "h_abort", "h_fail", "wait"} \cup SubPc
PcS == {"s_start", "s_root", "s_leaf", "s_next", "s_link", "s_commit", "s_abort", "wait", "done"}
PcM == {"m_start", "m_root", "m_leaf", "m_right", "m_decide", "m_next", "m_link", "m_commit", "m_abort", "wait",
        "done"}
ResH == {"sub_first", "sub_unroot", "sub_unprev"}
ResQ == {"o_leaf", "o_unroot"} \cup ResH
ResS == {"s_leaf", "s_next", "s_link"}
ResM == {"m_leaf", "m_right", "m_decide", "m_link"}

\* the label of the fix a waiter sleeps in
Site(t) ==
  IF pc[t] # "wait" THEN pc[t]
  ELSE IF resume[t] = "o_leaf" THEN "o_root"
  ELSE IF resume[t] = "o_unroot" THEN "o_leaf"
  ELSE IF resume[t] = "sub_first" THEN "sub_root"
  ELSE IF resume[t] = "sub_unroot" THEN "sub_first"
  ELSE IF resume[t] = "sub_unprev" THEN "sub_walk"
  ELSE IF resume[t] = "s_leaf" THEN "s_root"
  ELSE IF resume[t] = "s_next" THEN "s_leaf"
  ELSE IF resume[t] = "s_link" THEN "s_next"
  ELSE IF resume[t] = "m_leaf" THEN "m_root"
  ELSE IF resume[t] = "m_right" THEN "m_leaf"
  ELSE IF resume[t] = "m_decide" THEN "m_right"
  ELSE "m_next"

\* the page and mode that fix asks for
SitePage(t) ==
  IF Site(t) \in {"o_root", "sub_root", "s_root", "m_root"} THEN Root
  ELSE IF Site(t) = "sub_first" THEN 1
  ELSE IF Site(t) = "sub_walk" THEN cur[t] + 1
  ELSE IF Site(t) \in {"o_leaf", "s_leaf", "m_leaf"} THEN tgt[t]
  ELSE IF Site(t) \in {"s_next", "m_right"} THEN tgt[t] + 1
  ELSE tgt[t] + 2
SiteMode(t) ==
  IF t \in Queries \cup Helpers THEN "R"
  ELSE IF Site(t) = "m_root" THEN (IF merge[t] THEN "W" ELSE "R")
  ELSE "W"

One(b) == IF b THEN 1 ELSE 0

\* the fixes a thread has at each label
Exp(t, p) ==
  IF t \in Queries \cup Helpers THEN
    IF Site(t) \in {"q_start", "o_root", "done", "nest", "call", "h_idle", "h_ret", "h_fail"} THEN 0
    ELSE IF Site(t) = "o_leaf" THEN One(p = Root)
    ELSE IF Site(t) = "o_unroot" THEN One(p = Root) + One(p = tgt[t])
    ELSE IF Site(t) \in {"o_eval", "df_unfix", "y_unfix", "o_done"} THEN One(p = tgt[t])
    ELSE IF Site(t) = "sub_root" THEN 0
    ELSE IF Site(t) = "sub_first" THEN One(p = Root)
    ELSE IF Site(t) = "sub_unroot" THEN One(p = Root) + One(p = 1)
    ELSE IF Site(t) \in {"sub_walk", "sub_end"} THEN One(p = cur[t])
    ELSE One(p = cur[t]) + One(p = cur[t] + 1)            \* sub_unprev
  ELSE IF t \in Splitters THEN
    IF Site(t) \in {"s_start", "s_root", "done"} THEN 0
    ELSE IF Site(t) = "s_leaf" THEN One(p = Root)
    ELSE IF Site(t) \in {"s_next", "s_commit"} THEN One(p = Root) + One(p = tgt[t])
    ELSE One(p = Root) + One(p = tgt[t]) + One(p = tgt[t] + 1)       \* s_link
  ELSE
    IF Site(t) \in {"m_start", "m_root", "done"} THEN 0
    ELSE IF Site(t) = "m_leaf" THEN One(p = Root)
    ELSE IF Site(t) = "m_right" THEN One(p = Root) + One(p = tgt[t])
    ELSE IF Site(t) \in {"m_decide", "m_next"} THEN One(p = Root) + One(p = tgt[t]) + One(p = tgt[t] + 1)
    ELSE IF Site(t) = "m_link"
      THEN One(p = Root) + One(p = tgt[t]) + One(p = tgt[t] + 1) + One(p = tgt[t] + 2)
    ELSE One(p = Root) + One(p = tgt[t]) + One(merge[t] /\ p = tgt[t] + 1)      \* m_commit

ErrPc == {"q_err", "s_abort", "m_abort", "h_abort"}
PcOf(t) == IF t \in Queries THEN PcQ ELSE IF t \in Helpers THEN PcH ELSE IF t \in Splitters THEN PcS ELSE PcM
ResOf(t) == IF t \in Queries THEN ResQ ELSE IF t \in Helpers THEN ResH ELSE IF t \in Splitters THEN ResS ELSE ResM

TypeOK ==
  /\ pc \in [Threads -> PcQ \cup PcH \cup PcS \cup PcM]
  /\ \A t \in Threads : pc[t] \in PcOf(t)
  /\ DOMAIN cnt = Threads /\ \A t \in Threads : DOMAIN cnt[t] = Pages /\ \A p \in Pages : cnt[t][p] \in 0..2
  /\ pmode \in [Pages -> {"N", "R", "W"}]
  /\ wantP \in [Threads -> Pages \cup {NoPage}]
  /\ wantM \in [Threads -> {"R", "W", "-"}]
  /\ DOMAIN qpos = Threads /\ \A t \in Threads : (qpos[t] >= 0 /\ qpos[t] <= Cardinality(Threads))
  /\ resume \in [Threads -> ResQ \cup ResS \cup ResM \cup {"-"}]
  /\ tgt \in [Threads -> Leaves] /\ cur \in [Threads -> Leaves]
  /\ need \in [Threads -> BOOLEAN] /\ merge \in [Threads -> BOOLEAN]
  /\ opt \in [Threads -> {"preexec", "datafilter", "yield"}]
  /\ kind \in [Threads -> {"subquery", "sp"}]
  /\ after \in [Threads -> {"-", "o_root", "o_done", "done"}]
  /\ DOMAIN subqRuns = Threads /\ \A t \in Threads : subqRuns[t] \in 0..1
  /\ subqUnneeded \in BOOLEAN /\ heapBeforeFilter \in BOOLEAN /\ prevStale \in BOOLEAN
  /\ gaveUp \in Nat
  /\ failed \in [Threads -> BOOLEAN]

\* a waiter sleeps in a fix of its own role, for the page and mode of that fix
WaitOK ==
  \A t \in Threads :
    /\ (pc[t] = "wait") = (wantP[t] # NoPage)
    /\ pc[t] = "wait" =>
         /\ resume[t] \in ResOf(t)
         /\ wantP[t] = SitePage(t) /\ wantM[t] = SiteMode(t)
         /\ qpos[t] >= 1 /\ qpos[t] <= Cardinality(Waiters(wantP[t]))
         /\ ~Holds(t, wantP[t])
         /\ pmode[wantP[t]] # "N"
    /\ pc[t] # "wait" => (wantM[t] = "-" /\ qpos[t] = 0 /\ resume[t] = "-")

\* the waiters of a page stand in places 1..n, one each
QueueOK ==
  \A t, u \in Threads : (t # u /\ wantP[t] # NoPage /\ wantP[t] = wantP[u]) => qpos[t] # qpos[u]

\* what each label holds; an error label holds no more than a thread of its role can
HoldsOK ==
  \A t \in Threads : \A p \in Pages :
    IF pc[t] \in ErrPc THEN cnt[t][p] \in 0..1 ELSE cnt[t][p] = Exp(t, p)

\* the pages a label names exist
RangeOK ==
  \A t \in Threads :
    /\ Site(t) \in {"sub_unprev"} => cur[t] + 1 <= NLeaf
    /\ Site(t) \in {"s_link"} => tgt[t] + 1 <= NLeaf
    /\ Site(t) \in {"m_decide", "m_next", "m_link"} => tgt[t] + 1 <= NLeaf
    /\ Site(t) = "m_link" => tgt[t] + 2 <= NLeaf
    /\ (t \in Mergers /\ merge[t]) => tgt[t] < NLeaf
    /\ (pc[t] = "wait" /\ Site(t) = "sub_walk") => cur[t] + 1 <= NLeaf

\* the latch word agrees with the holders
LatchOK ==
  \A p \in Pages :
    /\ (pmode[p] = "N") = (\A t \in Threads : ~Holds(t, p))
    /\ pmode[p] = "W" => \A t, u \in Threads : (Holds(t, p) /\ Holds(u, p)) => t = u
    /\ pmode[p] = "R" =>
         \A t \in Threads : Holds(t, p) => (t \in Queries \cup Helpers \/ (t \in Mergers /\ p = Root /\ ~merge[t]))
    /\ \A t \in Threads : (Holds(t, p) /\ t \notin Queries \cup Helpers /\ ~(t \in Mergers /\ p = Root /\ ~merge[t]))
                            => pmode[p] = "W"

\* where the nested statement stands in a query, and whose thread runs it
SubqOK ==
  \A q \in Queries :
    /\ Site(q) \in SubPc \cup {"q_start", "nest", "call", "df_unfix", "y_unfix"} => subqRuns[q] = 0
    /\ Site(q) \in SubPc \cup {"nest", "call"} =>
         after[q] = (IF Mode(q) = "datafilter" THEN "done" ELSE "o_root")
    /\ Site(q) \in SubPc => kind[q] = "subquery"
    /\ Site(q) = "call" => kind[q] = "sp"
    /\ (pc[q] = "call") = (pc[HelperOf(q)] # "h_idle")
    /\ Site(q) = "df_unfix" => Mode(q) = "datafilter"
    /\ Site(q) = "y_unfix" => Mode(q) = "yield"

IndInv ==
  /\ TypeOK
  /\ WaitOK
  /\ QueueOK
  /\ HoldsOK
  /\ RangeOK
  /\ LatchOK
  /\ SubqOK
  /\ NoReverseWait
  /\ NoLatchAtNested
  /\ ChainConsistent
  /\ SubqAtMostOnce

=============================================================================
