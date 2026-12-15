---------------------------- MODULE MergeUndo ----------------------------
(* Two questions of the CBRD-28426 review about a leaf merge that does not commit
   (btree_merge_node_and_advance, btree_merge_node; engine 21596a7295):

   - The merge fixes the leaf after the two it merges only at its last step (btree_merge_node STEP 12), after the
     keys were moved and the right page was marked. A latch that is not given there undoes the merge and fails
     the removal of the key, which vacuum then drops (vacuum.c:3841).
   - The caller unfixes the right page before file_dealloc (). When file_dealloc () fails, the system operation is
     undone in reverse log order: the next leaf's previous link goes back to the right page first, and the right
     page's level (-1, "to be freed") is restored after it. A descending scan that reads the link between the two
     takes the right page with a conditional latch, sees a page that is no valid leaf, and ends with the
     damaged-index error although no link was ever written wrong.

   Leaves are pages 1..NLeaf in key order; a page is never used again, so the order of the leaves is the order of
   their numbers. One merger merges a leaf with its next leaf, step by step, MaxOps times; NScan descending scans
   read every key. The spec is the design: the next leaf is fixed before the first change and a latch that is not
   given skips the merge; the right page stays latched until file_dealloc () has returned. The engine at
   21596a7295 is Mutant = "code" ("late_fix" and "early_unfix" are its two halves).

   Faults: "latch" the wait for the next leaf times out, "intr" it is interrupted, "link" writing the previous
   link fails, "dealloc" file_dealloc () fails (a debug build only: MAP.md). *)
EXTENDS Integers, FiniteSets

CONSTANTS NLeaf, NKey, NScan, MaxOps, MaxLatchFail, Faults, Mutant

\* apalache-type: NLeaf Int
\* apalache-type: NKey Int
\* apalache-type: NScan Int
\* apalache-type: MaxOps Int
\* apalache-type: MaxLatchFail Int
\* apalache-type: Faults Set(Str)
\* apalache-type: Mutant Str

ASSUME Assm ==
  /\ NLeaf \in Nat /\ NLeaf >= 3 /\ NKey = 2 * NLeaf /\ NScan \in Nat /\ NScan >= 1
  /\ MaxOps \in Nat /\ MaxLatchFail \in Nat
  /\ Faults \subseteq {"latch", "intr", "link", "dealloc"}
  /\ Mutant \in {"none", "code", "late_fix", "early_unfix", "timeout_error"}

Pages == 1..NLeaf
NoPage == 0
Parent == NLeaf + 1
Keys == 1..NKey
Inf == NKey + 1
Scans == 1..NScan
\* the leaf key k is in before any merge
Home(k) == (k + 1) \div 2

LateFix == Mutant \in {"code", "late_fix"}
EarlyUnfix == Mutant \in {"code", "early_unfix"}

VARIABLES inUse, dead, own, nxt, prv, mpc, ml, mr, mn, wl, logged, ops, seen, latchLost,
          spc, pos, wpv, cpos, last, ret, fails

\* apalache-type: inUse Int -> Bool
\* apalache-type: dead Int -> Bool
\* apalache-type: own Int -> Int
\* apalache-type: nxt Int -> Int
\* apalache-type: prv Int -> Int
\* apalache-type: mpc Str
\* apalache-type: ml Int
\* apalache-type: mr Int
\* apalache-type: mn Int
\* apalache-type: wl Set(Int)
\* apalache-type: logged Int
\* apalache-type: ops Int
\* apalache-type: seen Set(Str)
\* apalache-type: latchLost Bool
\* apalache-type: spc Int -> Str
\* apalache-type: pos Int -> Int
\* apalache-type: wpv Int -> Int
\* apalache-type: cpos Int -> Int
\* apalache-type: last Int -> Int
\* apalache-type: ret Int -> Set(Int)
\* apalache-type: fails Int

vars == <<inUse, dead, own, nxt, prv, mpc, ml, mr, mn, wl, logged, ops, seen, latchLost,
          spc, pos, wpv, cpos, last, ret, fails>>

\* q is the first page in use after p (NoPage: none), the last one before p, the page a root descent for key k ends in
IsSucc(p, q) ==
  \/ q = NoPage /\ \A x \in Pages : x > p => ~inUse[x]
  \/ q \in Pages /\ q > p /\ inUse[q] /\ \A x \in Pages : (p < x /\ x < q) => ~inUse[x]
IsPred(p, q) ==
  \/ q = NoPage /\ \A x \in Pages : x < p => ~inUse[x]
  \/ q \in Pages /\ q < p /\ inUse[q] /\ \A x \in Pages : (q < x /\ x < p) => ~inUse[x]
IsBase(k, p) ==
  /\ p \in Pages /\ inUse[p] /\ p <= Home(k)
  /\ \A x \in Pages : (inUse[x] /\ x <= Home(k)) => x <= p

\* scan s holds page p READ: its current leaf, or the left leaf it got after waiting
Holds(s, p) ==
  \/ spc[s] \in {"read", "move"} /\ pos[s] = p
  \/ spc[s] = "wait2" /\ wpv[s] = p
Free(p) == \A s \in Scans : ~Holds(s, p)

Init ==
  /\ inUse = [p \in Pages |-> TRUE] /\ dead = [p \in Pages |-> FALSE]
  /\ own = [k \in Keys |-> Home(k)]
  /\ nxt = [p \in Pages |-> IF p < NLeaf THEN p + 1 ELSE NoPage]
  /\ prv = [p \in Pages |-> p - 1]
  /\ mpc = "idle" /\ ml = NoPage /\ mr = NoPage /\ mn = NoPage /\ wl = {} /\ logged = 0 /\ ops = 0
  /\ seen = {} /\ latchLost = FALSE
  /\ spc = [s \in Scans |-> "start"] /\ pos = [s \in Scans |-> NoPage]
  /\ wpv = [s \in Scans |-> NoPage] /\ cpos = [s \in Scans |-> NoPage]
  /\ last = [s \in Scans |-> Inf] /\ ret = [s \in Scans |-> {}] /\ fails = 0

\* dead-ok: `KeepTree`: frame condition under a body listed in this table; code-no-dealloc-error
KeepTree == inUse' = inUse /\ dead' = dead /\ own' = own /\ nxt' = nxt /\ prv' = prv
KeepScan ==
  \* dead-ok: `KeepScan`: frame condition under a body listed in this table; code-no-dealloc-error
  /\ spc' = spc /\ pos' = pos /\ wpv' = wpv /\ cpos' = cpos /\ last' = last /\ ret' = ret /\ fails' = fails
KeepMerger ==
  /\ mpc' = mpc /\ ml' = ml /\ mr' = mr /\ mn' = mn /\ wl' = wl /\ logged' = logged /\ ops' = ops
  /\ seen' = seen /\ latchLost' = latchLost

MSet(npc, nwl, nlogged, nops, nseen, nlost) ==
  \* dead-ok: `MSet`: frame condition under a body listed in this table; code-no-dealloc-error, live, main, scale-4-leaves
  /\ mpc' = npc /\ wl' = nwl /\ logged' = nlogged /\ ops' = nops /\ seen' = nseen /\ latchLost' = nlost
  /\ ml' = ml /\ mr' = mr

-----------------------------------------------------------------------------
(* The merger: btree_merge_node_and_advance at the level above the leaves, then the key's removal in the leaf *)

\* the child the key leads to and its right sibling are read from the parent
MBegin(i) ==
  /\ mpc = "idle" /\ ops < MaxOps /\ inUse[i] /\ nxt[i] # NoPage
  /\ ml' = i /\ mr' = nxt[i] /\ mn' = NoPage
  /\ mpc' = "fixL" /\ wl' = wl /\ logged' = logged /\ ops' = ops /\ seen' = seen /\ latchLost' = latchLost
  /\ KeepTree /\ KeepScan

MFixL ==
  /\ mpc = "fixL" /\ Free(ml)
  /\ MSet("fixR", wl \cup {ml}, logged, ops, seen, latchLost) /\ mn' = mn
  /\ KeepTree /\ KeepScan

\* the right sibling is fixed and tested; a merge takes the parent's latch WRITE too, no merge lets the sibling go
MFixR ==
  /\ mpc = "fixR" /\ Free(mr)
  /\ \/ /\ MSet(IF LateFix THEN "merge" ELSE "fixN", wl \cup {mr, Parent}, logged, ops, seen, latchLost)
        /\ mn' = nxt[mr]
     \/ MSet("advance", wl, logged, ops, seen, latchLost) /\ mn' = mn
  /\ KeepTree /\ KeepScan

\* design: the next leaf is fixed before the first change; a latch that is not given skips the merge
MFixN ==
  /\ mpc = "fixN"
  /\ \/ mn = NoPage /\ MSet("merge", wl, logged, ops, seen, latchLost)
     \/ mn # NoPage /\ Free(mn) /\ MSet("merge", wl \cup {mn}, logged, ops, seen, latchLost)
     \/ /\ mn # NoPage /\ "latch" \in Faults /\ Mutant # "timeout_error"
        /\ MSet("advance", {ml}, logged, ops, seen \cup {"skip"}, latchLost)
     \/ /\ mn # NoPage /\ "latch" \in Faults /\ Mutant = "timeout_error"
        /\ MSet("idle", {}, logged, ops + 1, seen \cup {"fail"}, TRUE)
     \/ /\ mn # NoPage /\ "intr" \in Faults
        /\ MSet("idle", {}, logged, ops + 1, seen \cup {"fail"}, latchLost)
  \* dead-ok: `MFixN`: the design's step; the engine at `21596a7295` (`Mutant = "code"`) fixes the next leaf in `MLink`
  /\ mn' = mn /\ KeepTree /\ KeepScan

\* btree_merge_node STEP 1..11 in a system operation: the keys move left, the left leaf's next link skips the
\* right page, the right page is marked (log records 1 and 2)
MMerge ==
  /\ mpc = "merge"
  /\ own' = [k \in Keys |-> IF own[k] = mr THEN ml ELSE own[k]]
  /\ nxt' = [nxt EXCEPT ![ml] = mn]
  /\ dead' = [dead EXCEPT ![mr] = TRUE]
  /\ inUse' = inUse /\ prv' = prv
  /\ MSet("link", wl, 2, ops, seen, latchLost) /\ mn' = mn /\ KeepScan

AfterLink == IF EarlyUnfix THEN (wl \ {mn}) \ {mr} ELSE wl \ {mn}

\* STEP 12: the next leaf's previous link (log record 3); the code fixes that leaf here
MLink ==
  /\ mpc = "link"
  /\ \/ /\ mn = NoPage /\ prv' = prv /\ MSet("dealloc", AfterLink, 3, ops, seen, latchLost)
     \/ /\ mn # NoPage /\ (mn \in wl \/ Free(mn))
        /\ prv' = [prv EXCEPT ![mn] = ml] /\ MSet("dealloc", AfterLink, 3, ops, seen, latchLost)
     \/ /\ mn # NoPage /\ mn \notin wl /\ "latch" \in Faults
        \* dead-ok: `MLink`: the next leaf's latch times out at STEP 12: the code's path (`mutant-code-latch-timeout`, `mutant-late-fix`)...
        /\ prv' = prv /\ MSet("abort", wl, logged, ops, seen, TRUE)
     \/ /\ mn # NoPage /\ mn \notin wl /\ "intr" \in Faults
        \* dead-ok: `MLink`: the next leaf's fix is interrupted at STEP 12: the code's path; the design holds the leaf since `MFixN`
        /\ prv' = prv /\ MSet("abort", wl, logged, ops, seen, latchLost)
     \/ /\ mn # NoPage /\ "link" \in Faults
        /\ prv' = prv /\ MSet("abort", wl, logged, ops, seen, latchLost)
  /\ mn' = mn /\ inUse' = inUse /\ dead' = dead /\ own' = own /\ nxt' = nxt /\ KeepScan

\* file_dealloc (): design, the right page is unfixed after it returned
MDealloc ==
  /\ mpc = "dealloc"
  /\ \/ MSet("commit", wl \ {mr}, logged, ops, seen, latchLost)
     \/ "dealloc" \in Faults /\ MSet("abort", wl, logged, ops, seen, latchLost)
  /\ mn' = mn /\ KeepTree /\ KeepScan

\* log_sysop_commit runs the postponed deallocation, which fixes the right page
MCommit ==
  /\ mpc = "commit" /\ Free(mr)
  /\ inUse' = [inUse EXCEPT ![mr] = FALSE] /\ dead' = [dead EXCEPT ![mr] = FALSE]
  /\ own' = own /\ nxt' = nxt /\ prv' = prv
  /\ MSet("advance", {ml}, 0, ops, seen \cup {"commit"}, latchLost) /\ mn' = mn /\ KeepScan

\* log_sysop_abort: one log record at a time, last first; each fixes its page unless the merger holds it
MAbort ==
  /\ mpc = "abort"
  /\ IF logged = 3 THEN
       /\ mn = NoPage \/ mn \in wl \/ Free(mn)
       \* dead-ok: `MAbort`: the undo of the next leaf's link: only after `file_dealloc ()` failed, a fault this cfg does not have
       /\ prv' = IF mn = NoPage THEN prv ELSE [prv EXCEPT ![mn] = mr]
       /\ dead' = dead /\ own' = own /\ nxt' = nxt
       /\ MSet("abort", wl, 2, ops, seen, latchLost)
     ELSE IF logged = 2 THEN
       /\ mr \in wl \/ Free(mr)
       /\ dead' = [dead EXCEPT ![mr] = FALSE]
       /\ prv' = prv /\ own' = own /\ nxt' = nxt
       /\ MSet("abort", wl, 1, ops, seen, latchLost)
     ELSE IF logged = 1 THEN
       /\ own' = [k \in Keys |-> IF IsBase(k, mr) THEN mr ELSE own[k]]
       /\ nxt' = [nxt EXCEPT ![ml] = mr]
       /\ dead' = dead /\ prv' = prv
       /\ MSet("abort", wl, 0, ops, seen, latchLost)
     ELSE
       /\ dead' = dead /\ prv' = prv /\ own' = own /\ nxt' = nxt
       /\ MSet("idle", {}, 0, ops + 1, seen \cup {"abort"}, latchLost)
  /\ inUse' = inUse /\ mn' = mn /\ KeepScan

\* the key is removed in the leaf, which is then let go
MAdvance ==
  /\ mpc = "advance"
  /\ MSet("idle", {}, logged, ops + 1, seen, latchLost) /\ mn' = mn
  /\ KeepTree /\ KeepScan

MergerCont == MFixL \/ MFixR \/ MFixN \/ MMerge \/ MLink \/ MDealloc \/ MCommit \/ MAbort \/ MAdvance

-----------------------------------------------------------------------------
(* A descending scan *)

\* from the root to the leaf of the last key returned (the first time: the greatest key). The merger's WRITE latch
\* on the parent of the two leaves it merges stops a descent to those two; another leaf may have another parent
SDescend(s) ==
  /\ spc[s] \in {"start", "reloc"}
  /\ LET k == IF last[s] = Inf THEN NKey ELSE last[s]
         t == own[k]
     IN /\ t \notin wl /\ (Parent \notin wl \/ t \notin {ml, mr})
        /\ pos' = [pos EXCEPT ![s] = t]
  /\ spc' = [spc EXCEPT ![s] = "read"]
  /\ wpv' = wpv /\ cpos' = cpos /\ last' = last /\ ret' = ret /\ fails' = fails
  /\ KeepTree /\ KeepMerger

\* the keys of the current leaf below the last key returned
SRead(s) ==
  /\ spc[s] = "read"
  /\ LET c == pos[s]
         l == last[s]
         below == {k \in Keys : own[k] = c /\ k < l}
     IN /\ ret' = [ret EXCEPT ![s] = ret[s] \cup below]
        /\ IF below # {}
           THEN \E m \in below : (\A k \in below : m <= k) /\ last' = [last EXCEPT ![s] = m]
           ELSE last' = last
  /\ spc' = [spc EXCEPT ![s] = "move"]
  /\ pos' = pos /\ wpv' = wpv /\ cpos' = cpos /\ fails' = fails
  /\ KeepTree /\ KeepMerger

\* btree_range_scan_descending_fix_prev_leaf: the conditional latch on the left leaf is given and the leaf
\* confirms the link, or does not (the damaged-index error); or the latch is not given and the current leaf is let go
SMove(s) ==
  /\ spc[s] = "move"
  /\ LET c == pos[s]
         pv == prv[c]
         ok == pv # NoPage /\ inUse[pv] /\ ~dead[pv] /\ nxt[pv] = c
     IN \/ /\ pv = NoPage
           /\ spc' = [spc EXCEPT ![s] = "done"] /\ pos' = [pos EXCEPT ![s] = NoPage]
           /\ wpv' = wpv /\ cpos' = cpos /\ fails' = fails
        \/ /\ pv # NoPage /\ pv \notin wl /\ ok
           /\ spc' = [spc EXCEPT ![s] = "read"] /\ pos' = [pos EXCEPT ![s] = pv]
           /\ wpv' = wpv /\ cpos' = cpos /\ fails' = fails
        \/ /\ pv # NoPage /\ pv \notin wl /\ ~ok
           \* dead-ok: `SMove`: the damaged-index error: the violation of C10 (`mutant-code-dealloc-error`, `mutant-early-unfix`)
           /\ spc' = [spc EXCEPT ![s] = "error"] /\ pos' = [pos EXCEPT ![s] = NoPage]
           /\ wpv' = wpv /\ cpos' = cpos /\ fails' = fails
        \/ /\ pv # NoPage /\ (pv \in wl \/ fails < MaxLatchFail)
           /\ spc' = [spc EXCEPT ![s] = "wait"] /\ pos' = [pos EXCEPT ![s] = NoPage]
           /\ wpv' = [wpv EXCEPT ![s] = pv] /\ cpos' = [cpos EXCEPT ![s] = c]
           /\ fails' = IF pv \in wl THEN fails ELSE fails + 1
  /\ last' = last /\ ret' = ret /\ KeepTree /\ KeepMerger

\* the left leaf with an unconditional latch, holding nothing: freed, no valid leaf or no longer linked starts again
SWait(s) ==
  /\ spc[s] = "wait"
  /\ LET pv == wpv[s]
         c == cpos[s]
     IN /\ pv \notin wl
        /\ IF inUse[pv] /\ ~dead[pv] /\ nxt[pv] = c
           THEN spc' = [spc EXCEPT ![s] = "wait2"] /\ wpv' = wpv /\ cpos' = cpos
           ELSE /\ spc' = [spc EXCEPT ![s] = "reloc"]
                /\ wpv' = [wpv EXCEPT ![s] = NoPage] /\ cpos' = [cpos EXCEPT ![s] = NoPage]
  /\ pos' = pos /\ last' = last /\ ret' = ret /\ fails' = fails
  /\ KeepTree /\ KeepMerger

\* the leaf it left is fixed again, the left leaf held: the last key is looked up in it
SWait2(s) ==
  /\ spc[s] = "wait2"
  /\ LET pv == wpv[s]
         c == cpos[s]
         l == last[s]
     IN /\ c \notin wl
        /\ IF l # Inf /\ own[l] = c
           THEN /\ spc' = [spc EXCEPT ![s] = "read"]
                /\ pos' = [pos EXCEPT ![s] = IF \E k \in Keys : own[k] = c /\ k < l THEN c ELSE pv]
           \* dead-ok: `SWait2`: the last key is no longer in the leaf the scan left (`btree.c:31406` `BTREE_KEY_BIGGER`): needs a split of...
           ELSE spc' = [spc EXCEPT ![s] = "reloc"] /\ pos' = pos
  /\ wpv' = [wpv EXCEPT ![s] = NoPage] /\ cpos' = [cpos EXCEPT ![s] = NoPage]
  /\ last' = last /\ ret' = ret /\ fails' = fails
  /\ KeepTree /\ KeepMerger

ScanStep(s) == SDescend(s) \/ SRead(s) \/ SMove(s) \/ SWait(s) \/ SWait2(s)

Terminal == mpc = "idle" /\ \A s \in Scans : spc[s] \in {"done", "error"}

Next ==
  \/ \E s \in Scans : ScanStep(s)
  \/ \E i \in Pages : MBegin(i)
  \/ MergerCont
  \/ Terminal /\ UNCHANGED vars

Spec == Init /\ [][Next]_vars /\ WF_vars(MergerCont) /\ \A s \in Scans : WF_vars(ScanStep(s))

-----------------------------------------------------------------------------
\* C9: a latch that is not given on the next leaf neither undoes a merge nor fails the key's removal
NoLatchLoss == ~latchLost

\* C10: every link of this tree was written right, so no scan ends with the damaged-index error
NoFalseError == \A s \in Scans : spc[s] # "error"

\* C7: a scan that ends has returned every key
Complete == \A s \in Scans : spc[s] = "done" => ret[s] = Keys

\* C8: every scan ends
Ends == <>(\A s \in Scans : spc[s] \in {"done", "error"})

\* witnesses
NotCommitted == "commit" \notin seen
NotSkipped == "skip" \notin seen
NotAbortedAndDone == ~("abort" \in seen /\ \A s \in Scans : spc[s] = "done")
NotRelocated == \A s \in Scans : spc[s] # "reloc"
NotWaitedAndMoved == \A s \in Scans : spc[s] # "wait2"

-----------------------------------------------------------------------------
(* Inductive invariant of the design (Mutant = "none") *)

TypeOK ==
  /\ inUse \in [Pages -> BOOLEAN] /\ dead \in [Pages -> BOOLEAN]
  /\ own \in [Keys -> Pages]
  /\ nxt \in [Pages -> Pages \cup {NoPage}] /\ prv \in [Pages -> Pages \cup {NoPage}]
  /\ mpc \in {"idle", "fixL", "fixR", "fixN", "merge", "link", "dealloc", "commit", "abort", "advance"}
  /\ ml \in Pages \cup {NoPage} /\ mr \in Pages \cup {NoPage} /\ mn \in Pages \cup {NoPage}
  /\ wl \subseteq Pages \cup {Parent}
  /\ logged \in 0..3 /\ ops \in Nat /\ fails \in Nat
  /\ seen \subseteq {"commit", "skip", "abort", "fail"} /\ latchLost \in BOOLEAN
  /\ spc \in [Scans -> {"start", "read", "move", "wait", "wait2", "reloc", "done", "error"}]
  /\ pos \in [Scans -> Pages \cup {NoPage}]
  /\ wpv \in [Scans -> Pages \cup {NoPage}] /\ cpos \in [Scans -> Pages \cup {NoPage}]
  /\ last \in [Scans -> 1..Inf]
  /\ DOMAIN ret = Scans /\ \A s \in Scans : ret[s] \subseteq Keys

NSet == IF mn = NoPage THEN {} ELSE {mn}

\* what the merger holds and has logged at each step
MergerOK ==
  /\ mpc # "idle" => ml \in Pages /\ inUse[ml]
  /\ mpc \notin {"idle", "advance"} => mr \in Pages /\ inUse[mr] /\ IsSucc(ml, mr)
  /\ mpc \in {"fixN", "merge", "link", "dealloc", "commit", "abort"} => IsSucc(mr, mn)
  /\ mpc \in {"idle", "fixL"} => wl = {} /\ logged = 0
  /\ mpc = "fixR" => wl = {ml} /\ logged = 0
  /\ mpc = "fixN" => wl = {ml, mr, Parent} /\ logged = 0
  /\ mpc = "merge" => wl = {ml, mr, Parent} \cup NSet /\ logged = 0
  /\ mpc = "link" => wl = {ml, mr, Parent} \cup NSet /\ logged = 2
  /\ mpc = "dealloc" => wl = {ml, mr, Parent} /\ logged = 3
  /\ mpc = "commit" => wl = {ml, Parent} /\ logged = 3
  /\ mpc = "abort" => {ml, mr, Parent} \subseteq wl /\ wl \subseteq {ml, mr, Parent} \cup NSet
  /\ mpc = "advance" => wl = {ml} /\ logged = 0

\* the keys are in the left leaf; the right page is marked
Merged == mpc \in {"link", "dealloc", "commit"} \/ (mpc = "abort" /\ logged >= 1)
DeadR == mpc \in {"link", "dealloc", "commit"} \/ (mpc = "abort" /\ logged >= 2)

\* the tree is the one the pages in use give, but for the changes of the merge in progress
TreeOK ==
  /\ inUse[1]
  /\ \A p \in Pages : ~inUse[p] => ~dead[p]
  /\ \A p \in Pages : inUse[p] =>
       /\ dead[p] <=> (DeadR /\ p = mr)
       /\ LET n == nxt[p] IN IF Merged /\ p = ml THEN n = mn ELSE IsSucc(p, n)
       /\ LET q == prv[p] IN IF logged = 3 /\ p = mn THEN q = ml ELSE IsPred(p, q)
  /\ \A k \in Keys : LET o == own[k] IN IF Merged /\ IsBase(k, mr) THEN o = ml ELSE IsBase(k, o)

\* what a scan has returned, what it holds, and where the keys it still owes are
ScanOK ==
  \A s \in Scans :
    /\ ret[s] = {k \in Keys : k >= last[s]}
    /\ spc[s] = "start" => last[s] = Inf
    /\ spc[s] \in {"read", "move"} =>
         pos[s] \in Pages /\ inUse[pos[s]] /\ ~dead[pos[s]] /\ pos[s] \notin wl
    /\ spc[s] \notin {"read", "move"} => pos[s] = NoPage
    /\ spc[s] = "read" => \A k \in Keys : k < last[s] => own[k] <= pos[s]
    /\ spc[s] = "move" => \A k \in Keys : k < last[s] => own[k] < pos[s]
    /\ spc[s] = "wait" => wpv[s] \in Pages /\ cpos[s] \in Pages
    /\ spc[s] = "wait2" =>
         /\ wpv[s] \in Pages /\ cpos[s] \in Pages
         /\ inUse[wpv[s]] /\ ~dead[wpv[s]] /\ wpv[s] \notin wl /\ nxt[wpv[s]] = cpos[s]
    /\ spc[s] \notin {"wait", "wait2"} => wpv[s] = NoPage /\ cpos[s] = NoPage
    /\ spc[s] = "done" => \A k \in Keys : k >= last[s]

IndInv ==
  /\ TypeOK
  /\ MergerOK
  /\ TreeOK
  /\ ScanOK
  /\ NoLatchLoss
  /\ NoFalseError
  /\ Complete

=============================================================================
