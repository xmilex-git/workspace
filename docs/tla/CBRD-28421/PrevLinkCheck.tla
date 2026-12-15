---------------------------- MODULE PrevLinkCheck ----------------------------
(* The split / merge issue found with CBRD-28421, decision Q3 (b): a descending index scan follows the previous-leaf
   link of the leaf it holds (btree_range_scan_descending_fix_prev_leaf, develop 3f4816831 btree.c:31094). When the
   conditional latch on the left leaf succeeds, the code moves there without looking at that leaf's next link
   (btree.c:31101-31113); only the path that had to let go of the current leaf compares the links
   (btree.c:31150). A database a split or merge committed with the next leaf's link unrepaired (btree.c:18874,
   12890; LeafLatchReentry's C3) therefore loses rows in a descending scan.

   Leaves are pages 1..NPage; own[k] is the leaf that holds key k; leaf p covers the keys from lo[p] up to the lo of its next leaf. A
   split moves the upper keys of a leaf to a free page linked after it; a merge moves the keys of a leaf's next
   leaf into it and frees that page, which a later split may use again. Both repair the previous-leaf link of the
   leaf after them, which needs that leaf's WRITE latch. Stale = TRUE is a database written by the engine before
   the fix: the repair may be skipped (always when the scan holds that leaf, since the writer gave up and
   committed). Next links are written under the latches of the leaves split or merged and are always right.

   The scan holds its current leaf from reading it to leaving it. Mutant "trust_link" is the code.

   OnStale is what the scan does when, with both leaves latched, the left leaf does not confirm the link (which
   only a stale link explains: either link changes under a WRITE latch the scan excludes): "restart" starts the
   scan again from the root at the last key returned, as the code restarts when the leaves stopped being linked
   while it held neither (btree_range_scan_start); that lands in the same leaf and asks for the same link.
   "below" descends from the root for the greatest key below the last key returned. "error" ends the statement. *)
EXTENDS Integers, FiniteSets

CONSTANTS NPage, NKey, MaxOps, MaxLatchFail, Stale, Mutant, OnStale

\* apalache-type: NPage Int
\* apalache-type: NKey Int
\* apalache-type: MaxOps Int
\* apalache-type: MaxLatchFail Int
\* apalache-type: OnStale Str
\* apalache-type: Stale Bool
\* apalache-type: Mutant Str

ASSUME Assm ==
  /\ NPage \in Nat /\ NPage >= 4 /\ NKey \in Nat /\ NKey >= 6 /\ MaxOps \in Nat /\ Stale \in BOOLEAN
  /\ MaxLatchFail \in Nat
  /\ Mutant \in {"none", "trust_link"} /\ OnStale \in {"restart", "below", "error"}

Pages == 1..NPage
NoPage == 0
Keys == 1..NKey
Inf == NKey + 1

VARIABLES inUse, own, lo, nxt, prv, pc, pos, last, ret, ops, wrongMove, relocs, fails

\* apalache-type: inUse Int -> Bool
\* apalache-type: own Int -> Int
\* apalache-type: lo Int -> Int
\* apalache-type: nxt Int -> Int
\* apalache-type: prv Int -> Int
\* apalache-type: pc Str
\* apalache-type: pos Int
\* apalache-type: last Int
\* apalache-type: ret Set(Int)
\* apalache-type: ops Int
\* apalache-type: wrongMove Bool
\* apalache-type: relocs Bool
\* apalache-type: fails Int

vars == <<inUse, own, lo, nxt, prv, pc, pos, last, ret, ops, wrongMove, relocs, fails>>

\* the leaf the scan has latched
Held == IF pc \in {"read", "move"} THEN pos ELSE NoPage

\* a descent from the root for key k ends in own[k]; no key is inserted or deleted, so the greatest key below k is k - 1

Init ==
  /\ inUse = [p \in Pages |-> p <= 3]
  /\ own = [k \in Keys |-> IF k <= 2 THEN 1 ELSE IF k <= 4 THEN 2 ELSE 3]
  /\ lo = [p \in Pages |-> IF p = 2 THEN 3 ELSE IF p = 3 THEN 5 ELSE 0]
  /\ nxt = [p \in Pages |-> IF p = 1 THEN 2 ELSE IF p = 2 THEN 3 ELSE NoPage]
  /\ prv = [p \in Pages |-> IF p = 2 THEN 1 ELSE IF p = 3 THEN 2 ELSE NoPage]
  /\ pc = "start" /\ pos = NoPage /\ last = Inf /\ ret = {} /\ ops = 0 /\ wrongMove = FALSE /\ relocs = FALSE
  /\ fails = 0

KeepTree == inUse' = inUse /\ own' = own /\ lo' = lo /\ nxt' = nxt /\ prv' = prv /\ ops' = ops
KeepScan == /\ pc' = pc /\ pos' = pos /\ last' = last /\ ret' = ret /\ wrongMove' = wrongMove /\ relocs' = relocs
            /\ fails' = fails

\* the previous-leaf link of leaf n after a split or merge put leaf l before it: repaired under n's WRITE latch, or,
\* in a database written before the fix, left as it was
Repair(n, l) ==
  IF n = NoPage THEN prv' = prv
  ELSE \/ n # Held /\ prv' = [prv EXCEPT ![n] = l]
       \* dead-ok: `Repair`: the branch of a database with no stale link (`Stale = FALSE`) or of one the cfg does not reach
       \/ Stale /\ prv' = prv

\* btree_split_node: the keys from c up move from leaf i to the free page f
Split(i, f, c) ==
  /\ ops < MaxOps /\ inUse[i] /\ ~inUse[f] /\ i # Held
  /\ own[c] = i /\ \E k \in Keys : own[k] = i /\ k < c
  /\ own' = [k \in Keys |-> IF own[k] = i /\ k >= c THEN f ELSE own[k]]
  /\ lo' = [lo EXCEPT ![f] = c]
  /\ nxt' = [nxt EXCEPT ![f] = nxt[i], ![i] = f]
  /\ inUse' = [inUse EXCEPT ![f] = TRUE]
  /\ \/ nxt[i] = NoPage /\ prv' = [prv EXCEPT ![f] = i]
     \/ nxt[i] # NoPage /\ nxt[i] # Held /\ prv' = [prv EXCEPT ![f] = i, ![nxt[i]] = f]
     \* dead-ok: `Split`: the branch that leaves the next leaf's link unrepaired: `Stale = FALSE` in the cfg
     \/ nxt[i] # NoPage /\ Stale /\ prv' = [prv EXCEPT ![f] = i]
  /\ ops' = ops + 1 /\ KeepScan

\* btree_merge_node: the keys of leaf i's next leaf move into i, and that page is freed
Merge(i) ==
  /\ ops < MaxOps /\ inUse[i] /\ nxt[i] # NoPage /\ i # Held /\ nxt[i] # Held
  /\ own' = [k \in Keys |-> IF own[k] = nxt[i] THEN i ELSE own[k]]
  /\ inUse' = [inUse EXCEPT ![nxt[i]] = FALSE]
  /\ nxt' = [nxt EXCEPT ![i] = nxt[nxt[i]]]
  /\ Repair(nxt[nxt[i]], i)
  /\ lo' = lo /\ ops' = ops + 1 /\ KeepScan

\* the scan starts at the rightmost leaf
Start ==
  /\ pc = "start"
  /\ pos' = own[NKey] /\ pc' = "read"
  /\ last' = last /\ ret' = ret /\ wrongMove' = wrongMove /\ relocs' = relocs /\ fails' = fails /\ KeepTree

\* the keys of the current leaf below the last key returned, in descending order
Read ==
  /\ pc = "read"
  /\ ret' = ret \cup {k \in Keys : own[k] = pos /\ k < last}
  /\ IF \E k \in Keys : own[k] = pos /\ k < last
     THEN \E m \in Keys : /\ own[m] = pos /\ m < last /\ last' = m
                           /\ \A k \in Keys : (own[k] = pos /\ k < last) => m <= k
     \* dead-ok: `Read`: the leaf read holds no key below the last one returned: only after the scan started again at its last key (a...
     ELSE last' = last
  /\ pc' = "move" /\ pos' = pos /\ wrongMove' = wrongMove /\ relocs' = relocs /\ fails' = fails /\ KeepTree

LinkOK == prv[pos] # NoPage /\ inUse[prv[pos]] /\ nxt[prv[pos]] = pos

\* btree_range_scan_descending_fix_prev_leaf. The conditional latch on the left leaf succeeds: the design moves
\* only over a link the left leaf confirms, the code over any link to an allocated page; an unconfirmed link is
\* handled as OnStale says. Or the latch fails, at most MaxLatchFail times: the current leaf is released and the
\* scan starts again from the root.
Move ==
  /\ pc = "move"
  /\ \/ /\ prv[pos] = NoPage
        /\ pc' = "done" /\ pos' = pos /\ wrongMove' = wrongMove /\ relocs' = relocs /\ fails' = fails
     \/ /\ prv[pos] # NoPage /\ inUse[prv[pos]]
        /\ Mutant = "trust_link" \/ LinkOK
        /\ pos' = prv[pos] /\ pc' = "read"
        /\ wrongMove' = (wrongMove \/ ~LinkOK) /\ relocs' = relocs /\ fails' = fails
     \/ /\ prv[pos] # NoPage /\ ~LinkOK /\ (Mutant = "none" \/ ~inUse[prv[pos]])
        \* dead-ok: `Move`: the branch of the other `OnStale` value or of `Mutant = "trust_link"`: one value per cfg
        /\ pc' = (IF OnStale = "error" THEN "error" ELSE "reloc")
        /\ pos' = NoPage /\ wrongMove' = wrongMove /\ relocs' = TRUE /\ fails' = fails
     \/ /\ prv[pos] # NoPage /\ fails < MaxLatchFail
        /\ pc' = "reloc" /\ pos' = NoPage /\ wrongMove' = wrongMove /\ relocs' = relocs /\ fails' = fails + 1
  /\ last' = last /\ ret' = ret /\ KeepTree

\* the scan starts again from the root: at the last key returned (btree_range_scan_start with the key the scan
\* stood on), or, under OnStale = "below", at the greatest key below it
Reloc ==
  /\ pc = "reloc"
  /\ IF OnStale = "below"
     THEN IF last = 1
          \* dead-ok: `Reloc`: the branch of the other `OnStale` value: `OnStale = "below"` in `opt-below*` only, "restart" in the mutant a...
          THEN pc' = "done" /\ pos' = pos
          ELSE pc' = "read" /\ pos' = own[last - 1]
     ELSE pc' = "read" /\ pos' = own[IF last = Inf THEN NKey ELSE last]
  /\ last' = last /\ ret' = ret /\ wrongMove' = wrongMove /\ relocs' = relocs /\ fails' = fails /\ KeepTree

Scan == Start \/ Read \/ Move \/ Reloc
Write == \E i \in Pages : Merge(i) \/ \E f \in Pages, c \in Keys : Split(i, f, c)
Next == Scan \/ Write \/ (pc \in {"done", "error"} /\ UNCHANGED vars)

Spec == Init /\ [][Next]_vars /\ WF_vars(Scan)

-----------------------------------------------------------------------------
\* C6: the scan enters a leaf over a previous-leaf link only when that leaf's next link names the leaf it leaves
NoWrongMove == ~wrongMove

\* C7: the scan returns every key
Complete == pc = "done" => ret = Keys

\* C8: the scan ends: with every key, or, under OnStale = "error", with an error
Ends == <>(pc \in {"done", "error"})

\* witnesses
NotError == pc # "error"
NotDone == pc # "done"
NotRelocated == ~relocs
NotStaleSeen == ~(pc = "move" /\ prv[pos] # NoPage /\ inUse[prv[pos]] /\ ~LinkOK)

-----------------------------------------------------------------------------
(* Inductive invariant *)

TypeOK ==
  /\ inUse \in [Pages -> BOOLEAN]
  /\ own \in [Keys -> Pages]
  /\ lo \in [Pages -> 0..NKey]
  /\ nxt \in [Pages -> Pages \cup {NoPage}]
  /\ prv \in [Pages -> Pages \cup {NoPage}]
  /\ pc \in {"start", "read", "move", "reloc", "done", "error"}
  /\ pos \in Pages \cup {NoPage}
  /\ last \in 1..Inf
  /\ ret \subseteq Keys
  /\ ops \in Nat /\ relocs \in BOOLEAN /\ fails \in Nat
  /\ wrongMove \in BOOLEAN

\* every key is in a leaf in use, and a leaf in use holds a key
KeysOK ==
  /\ \A k \in Keys : inUse[own[k]]
  /\ \A p \in Pages : inUse[p] => \E k \in Keys : own[k] = p

\* the next links order the leaves in use by their lower bounds, and a leaf's keys lie in its range
ChainOK ==
  /\ \A p, q \in Pages : (p # q /\ inUse[p] /\ inUse[q]) => lo[p] # lo[q]
  /\ \E p \in Pages : inUse[p] /\ lo[p] = 0
  /\ \A p \in Pages : inUse[p] =>
       /\ \A k \in Keys : own[k] = p => k >= lo[p]
       /\ nxt[p] # NoPage =>
            /\ inUse[nxt[p]] /\ lo[p] < lo[nxt[p]]
            /\ \A k \in Keys : own[k] = p => k < lo[nxt[p]]
            /\ \A q \in Pages : inUse[q] => ~(lo[p] < lo[q] /\ lo[q] < lo[nxt[p]])
       /\ nxt[p] = NoPage => \A q \in Pages : inUse[q] => lo[q] <= lo[p]

\* only the leftmost leaf has no previous-leaf link; without stale links every link is confirmed by the left leaf
PrevOK ==
  /\ \A p \in Pages : inUse[p] => ((prv[p] = NoPage) = (lo[p] = 0))
  /\ ~Stale => \A p \in Pages : (inUse[p] /\ prv[p] # NoPage) => (inUse[prv[p]] /\ nxt[prv[p]] = p)

\* what the scan has returned, and where the keys it still owes are
ScanOK ==
  /\ ret = {k \in Keys : k >= last}
  /\ pc = "start" => last = Inf
  /\ pc \in {"read", "move"} => (pos # NoPage /\ inUse[pos])
  /\ pc = "read" => \A k \in Keys : k < last => lo[own[k]] <= lo[pos]
  /\ pc = "move" => \A k \in Keys : k < last => lo[own[k]] < lo[pos]
  /\ pc = "done" => last <= 1

IndInv ==
  /\ TypeOK
  /\ KeysOK
  /\ ChainOK
  /\ PrevOK
  /\ ScanOK
  /\ NoWrongMove
  /\ Complete

=============================================================================
