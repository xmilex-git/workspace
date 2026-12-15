---------------------------- MODULE NextLeafRelease ----------------------------
(* CBRD-28426 (2026-12-01): a parallel index scan whose block starts another scan or statement for a row (the outer
   scan of a join, a block with a correlated subquery or a stored procedure call) stays parallel, and its workers
   hold no leaf while a row is out of their hands. An ascending walk used to hand out the right leaf of the last
   leaf while the last leaf's worker still held it (leaf_page_dispatcher::m_frontier), so that no merge could free
   the right leaf. With the leaves let go (m_release), the dispatcher keeps of the last leaf handed out its page,
   its LSA and its last key (save_last_leaf), and its right link (m_current_leaf_vpid):

     fix_next_leaf           fixes the last leaf again; while its LSA is the saved one, its right link is still its
                             right leaf, which is fixed before the last leaf is let go
     resume_after_last_key   otherwise finds the saved key again (btree_locate_key_from_saved_leaf) and goes on with
                             the first key after it

   A leaf handed out stays latched by its worker until the worker has read every key of it (read_leaf), so "hand
   out" and "read" are one step here.

   Leaves are pages 1..NPage; leaf p covers the keys from lo[p] up to the lo of its next leaf. ver[p] stands for the
   page LSA: every change of a page, its deallocation included (pgbuf_dealloc_page logs on the page), gives it a new
   value. The keys of Stable are the ones the scan's snapshot sees: they are in the index from before the scan to
   its end. The other keys are inserted and removed (vacuum) while the scan runs.

   Mutant "trust_link" walks over the saved right link without the LSA check. Mutant "resume_at_key" goes on at the
   saved key instead of after it. *)
EXTENDS Integers, FiniteSets

CONSTANTS NPage, NKey, Stable, MaxOps, Mutant

\* apalache-type: NPage Int
\* apalache-type: NKey Int
\* apalache-type: Stable Set(Int)
\* apalache-type: MaxOps Int
\* apalache-type: Mutant Str

ASSUME Assm ==
  /\ NPage \in Nat /\ NPage >= 3 /\ NKey \in Nat /\ NKey >= 4 /\ MaxOps \in Nat
  /\ Stable \subseteq 1..NKey
  /\ Mutant \in {"none", "trust_link", "resume_at_key"}

Pages == 1..NPage
NoPage == 0
Keys == 1..NKey

VARIABLES inUse, lo, nxt, ver, has, lsa, ops, st, cur, lastPg, lastVer, lastKey, cnt, bad, resumed

\* apalache-type: inUse Int -> Bool
\* apalache-type: lo Int -> Int
\* apalache-type: nxt Int -> Int
\* apalache-type: ver Int -> Int
\* apalache-type: has Int -> Bool
\* apalache-type: lsa Int
\* apalache-type: ops Int
\* apalache-type: st Str
\* apalache-type: cur Int
\* apalache-type: lastPg Int
\* apalache-type: lastVer Int
\* apalache-type: lastKey Int
\* apalache-type: cnt Int -> Int
\* apalache-type: bad Bool
\* apalache-type: resumed Bool

vars == <<inUse, lo, nxt, ver, has, lsa, ops, st, cur, lastPg, lastVer, lastKey, cnt, bad, resumed>>

\* the upper bound of leaf p's range
Hi(p) == IF nxt[p] = NoPage THEN NKey + 1 ELSE lo[nxt[p]]

\* key value k belongs to leaf p (a descent from the root for k ends there)
Covers(p, k) == inUse[p] /\ lo[p] <= k /\ k < Hi(p)

\* the keys on leaf p
KeysOf(p) == {k \in Keys : has[k] /\ Covers(p, k)}

Init ==
  /\ inUse = [p \in Pages |-> p <= 2]
  /\ lo = [p \in Pages |-> IF p = 2 THEN 3 ELSE 0]
  /\ nxt = [p \in Pages |-> IF p = 1 THEN 2 ELSE NoPage]
  /\ ver = [p \in Pages |-> 0]
  /\ has = [k \in Keys |-> k \in Stable \/ k = 2]
  /\ lsa = 0 /\ ops = 0
  /\ st = "start" /\ cur = NoPage /\ lastPg = NoPage /\ lastVer = 0 /\ lastKey = 0
  /\ cnt = [k \in Keys |-> 0] /\ bad = FALSE /\ resumed = FALSE

KeepScan == /\ st' = st /\ cur' = cur /\ lastPg' = lastPg /\ lastVer' = lastVer /\ lastKey' = lastKey
            /\ cnt' = cnt /\ bad' = bad /\ resumed' = resumed
KeepTree == inUse' = inUse /\ lo' = lo /\ nxt' = nxt /\ ver' = ver /\ has' = has /\ lsa' = lsa /\ ops' = ops

\* btree_split_node: the range of leaf i from c up moves to the free page f
Split(i, f, c) ==
  /\ ops < MaxOps /\ inUse[i] /\ ~inUse[f]
  /\ lo[i] < c /\ c < Hi(i)
  /\ lo' = [lo EXCEPT ![f] = c]
  /\ nxt' = [nxt EXCEPT ![f] = nxt[i], ![i] = f]
  /\ inUse' = [inUse EXCEPT ![f] = TRUE]
  /\ lsa' = lsa + 1 /\ ver' = [ver EXCEPT ![i] = lsa + 1, ![f] = lsa + 1]
  /\ has' = has /\ ops' = ops + 1 /\ KeepScan

\* btree_merge_node: the keys of leaf i's next leaf move into i, and that page is freed
Merge(i) ==
  /\ ops < MaxOps /\ inUse[i] /\ nxt[i] # NoPage
  /\ inUse' = [inUse EXCEPT ![nxt[i]] = FALSE]
  /\ nxt' = [nxt EXCEPT ![i] = nxt[nxt[i]]]
  /\ lsa' = lsa + 1 /\ ver' = [ver EXCEPT ![i] = lsa + 1, ![nxt[i]] = lsa + 1]
  /\ lo' = lo /\ has' = has /\ ops' = ops + 1 /\ KeepScan

\* a key the snapshot does not see is inserted, or removed by vacuum: its leaf changes
Change(k) ==
  /\ ops < MaxOps /\ k \notin Stable
  /\ has' = [has EXCEPT ![k] = ~has[k]]
  /\ \E p \in Pages : /\ Covers(p, k)
                      /\ lsa' = lsa + 1 /\ ver' = [ver EXCEPT ![p] = lsa + 1]
  /\ inUse' = inUse /\ lo' = lo /\ nxt' = nxt /\ ops' = ops + 1 /\ KeepScan

\* leaf p goes to a worker, which reads the keys K of it; the dispatcher keeps what save_last_leaf keeps
HandOut(p, K) ==
  /\ cnt' = [k \in Keys |-> IF k \in K /\ cnt[k] < 2 THEN cnt[k] + 1 ELSE cnt[k]]
  /\ lastPg' = p /\ lastVer' = ver[p]
  /\ IF KeysOf(p) = {}
     \* dead-ok: `HandOut` under `WalkResume` with keys after the saved key: the leaf handed out holds a key there, so the branch of a...
     THEN lastKey' = lastKey
     ELSE \E m \in KeysOf(p) : (\A k \in KeysOf(p) : k <= m) /\ lastKey' = m
  /\ cur' = nxt[p]
  /\ st' = (IF nxt[p] = NoPage THEN "done" ELSE "walk")

\* descend_to_first_leaf: the leaf of the range's first key
First ==
  /\ st = "start"
  /\ \E p \in Pages : Covers(p, 1) /\ LET K == KeysOf(p) IN HandOut(p, K)
  /\ bad' = bad /\ resumed' = resumed /\ KeepTree

LastUnchanged == inUse[lastPg] /\ ver[lastPg] = lastVer

\* fix_next_leaf: the saved right link, while the last leaf is unchanged
WalkLink ==
  /\ st = "walk"
  /\ Mutant = "trust_link" \/ LastUnchanged
  /\ IF inUse[cur]
     THEN (LET K == KeysOf(cur) IN HandOut(cur, K)) /\ bad' = bad
     \* dead-ok: `WalkLink`: the saved right link names a page that is no leaf: only under `Mutant = "trust_link"`
     ELSE /\ bad' = TRUE /\ st' = "done"
          /\ cur' = cur /\ lastPg' = lastPg /\ lastVer' = lastVer /\ lastKey' = lastKey /\ cnt' = cnt
  /\ resumed' = resumed /\ KeepTree

\* resume_after_last_key: the last leaf changed or is gone. No key handed out yet: the range starts again. Otherwise
\* the leaf of the saved key, from the first key after it; with none there, that leaf becomes the last leaf
WalkResume ==
  /\ st = "walk" /\ ~LastUnchanged /\ Mutant # "trust_link"
  /\ IF lastKey = 0
     THEN \E p \in Pages : Covers(p, 1) /\ LET K == KeysOf(p) IN HandOut(p, K)
     ELSE \E p \in Pages :
            /\ Covers(p, lastKey)
            /\ LET K == {k \in KeysOf(p) : IF Mutant = "resume_at_key" THEN k >= lastKey ELSE k > lastKey}
               IN IF K # {}
                  THEN HandOut(p, K)
                  ELSE /\ lastPg' = p /\ lastVer' = ver[p] /\ cur' = nxt[p] /\ lastKey' = lastKey /\ cnt' = cnt
                       /\ st' = (IF nxt[p] = NoPage THEN "done" ELSE "walk")
  /\ bad' = bad /\ resumed' = TRUE /\ KeepTree

Scan == First \/ WalkLink \/ WalkResume
Write == \/ \E i \in Pages : Merge(i) \/ \E f \in Pages, c \in Keys : Split(i, f, c)
         \/ \E k \in Keys : Change(k)
Next == Scan \/ Write \/ (st = "done" /\ UNCHANGED vars)

Spec == Init /\ [][Next]_vars /\ WF_vars(Scan)

-----------------------------------------------------------------------------
\* C11: no key the snapshot sees is handed out twice
NoDup == \A k \in Stable : cnt[k] <= 1

\* C11: a walk that ends has handed out every key the snapshot sees
Complete == st = "done" => \A k \in Stable : cnt[k] = 1

\* C12: the walk fixes only leaves of the index
NoBadPage == ~bad

\* C13: the walk ends
Ends == <>(st = "done")

\* witnesses
NotDone == st # "done"
NotResumed == ~resumed
NotResumedWithKeys == ~(resumed /\ st = "done" /\ \A k \in Stable : cnt[k] = 1)

-----------------------------------------------------------------------------
(* Inductive invariant *)

TypeOK ==
  /\ inUse \in [Pages -> BOOLEAN]
  /\ lo \in [Pages -> 0..NKey]
  /\ nxt \in [Pages -> Pages \cup {NoPage}]
  /\ ver \in [Pages -> 0..MaxOps]
  /\ has \in [Keys -> BOOLEAN]
  /\ lsa \in 0..MaxOps /\ ops \in 0..MaxOps
  /\ st \in {"start", "walk", "done"}
  /\ cur \in Pages \cup {NoPage} /\ lastPg \in Pages \cup {NoPage}
  /\ lastVer \in 0..MaxOps /\ lastKey \in 0..NKey
  /\ cnt \in [Keys -> 0..2]
  /\ bad \in BOOLEAN /\ resumed \in BOOLEAN

\* the next links order the leaves in use by their lower bounds, from the leaf whose range starts at 0
ChainOK ==
  /\ \A p, q \in Pages : (p # q /\ inUse[p] /\ inUse[q]) => lo[p] # lo[q]
  /\ \E p \in Pages : inUse[p] /\ lo[p] = 0
  /\ \A p \in Pages : inUse[p] =>
       /\ nxt[p] # NoPage =>
            /\ inUse[nxt[p]] /\ lo[p] < lo[nxt[p]]
            /\ \A q \in Pages : inUse[q] => ~(lo[p] < lo[q] /\ lo[q] < lo[nxt[p]])
       /\ nxt[p] = NoPage => \A q \in Pages : inUse[q] => lo[q] <= lo[p]

\* no page carries a version newer than the log, and the keys the snapshot sees stay
VerOK ==
  /\ lsa = ops
  /\ \A p \in Pages : ver[p] <= lsa
  /\ \A k \in Stable : has[k]

\* what the dispatcher keeps of the last leaf handed out
LastOK ==
  /\ st = "start" => (lastKey = 0 /\ lastPg = NoPage /\ \A k \in Keys : cnt[k] = 0)
  /\ st = "walk" => (lastPg # NoPage /\ cur # NoPage /\ lastVer <= lsa)
  /\ (st = "walk" /\ LastUnchanged) =>
       /\ nxt[lastPg] = cur
       /\ \A k \in Stable : (cnt[k] = 1) = (k < lo[cur])
  /\ (st = "walk" /\ lastKey # 0) => \A k \in Stable : (cnt[k] = 1) = (k <= lastKey)
  /\ (st = "walk" /\ lastKey = 0) => \A k \in Stable : cnt[k] = 0
  /\ ~bad

IndInv ==
  /\ TypeOK
  /\ ChainOK
  /\ VerOK
  /\ LastOK
  /\ NoDup
  /\ Complete
  /\ NoBadPage

=============================================================================
