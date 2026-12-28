--------------------------- MODULE PxDptrHashJoin ---------------------------
(* PR CUBRID/cubrid#9157 (CBRD-28837) at e32df65203.
   px_scan_checker lets the outer scan of a block go parallel when a correlated
   dptr (or a subquery) below it holds a hash join.  Each px_scan worker then runs
   that dptr per outer row in its own XASL clone: hjoin_build_start allocates the
   clone's build state, hjoin_prepare_chain_after_aptrs attaches the runtime filter
   list, the probe produces the row, hjoin_chain_release_rtfs frees the list.  At
   the end the worker merges its clone's trace stats into the leader's XASL
   (merge_xasl_tree, under m_mutex), clears the clone (qexec_clear_xasl ->
   hjoin_build_clear) and retires it to the shared XASL cache clone pool.
   Model: one leader, the worker set, a clone pool, NR outer rows. *)
EXTENDS Naturals, FiniteSets

CONSTANTS Workers, Clones, NR, Shapes, Mutant, FixMerge, Faults
ASSUME Assm == /\ NR \in Nat /\ NR >= 1
               /\ Cardinality(Clones) >= Cardinality(Workers)
               /\ Shapes \subseteq {"plain", "probeKeySess", "onSP", "buildKeySP", "outerNoPHJ"}
               /\ Mutant \in {"none", "base", "no-during", "no-probe-key", "no-own-hj",
                              "no-clear-finalize", "leader-clears", "no-clear-start", "dup-take"}
               /\ FixMerge \in BOOLEAN /\ Faults \in BOOLEAN
               /\ "none" \notin Workers /\ "leader" \notin Workers
\* apalache-type: Workers Set(Str)
\* apalache-type: Clones Set(Str)
\* apalache-type: NR Int
\* apalache-type: Shapes Set(Str)
\* apalache-type: Mutant Str
\* apalache-type: FixMerge Bool
\* apalache-type: Faults Bool
\* apalache-type: shape Str
\* apalache-type: par Bool
\* apalache-type: lst Str
\* apalache-type: cursor Int
\* apalache-type: wst Str -> Str
\* apalache-type: wc Str -> Str
\* apalache-type: row Str -> Int
\* apalache-type: ph Str -> Str
\* apalache-type: bs Str -> Str
\* apalache-type: rtf Str -> Str
\* apalache-type: hst Str -> Int
\* apalache-type: mainHst Int
\* apalache-type: built Bool
\* apalache-type: pool Set(Str)
\* apalache-type: cnt Int -> Int
\* apalache-type: err Bool
\* apalache-type: badFree Bool
\* apalache-type: leaked Bool

VARIABLES shape,   \* the query shape the checker judges (decision-table input)
          par,     \* the checker's verdict: outer scan parallel
          lst,     \* leader: "start" | "serial" | "wait" | "joined"
          cursor,  \* next outer row the px_scan input hands out
          wst,     \* worker: "idle" | "run" | "fin" | "merged" | "done"
          wc,      \* worker's clone, or "none"
          row,     \* outer row the worker is on (0 = none)
          ph,      \* dptr execution phase: "idle" | "built" | "attached" | "probed" | "scanerr" | "relerr" | "err"
          bs,      \* clone -> owner thread of its build state, or "none"
          rtf,     \* clone -> owner thread of its runtime filter list, or "none"
          hst,     \* clone -> 1 when its HASHBUILD stats hold a build
          mainHst, \* 1 when the leader's HASHBUILD stats (what SHOW TRACE prints) hold a build
          built,   \* ghost: some worker built a hash table
          pool,    \* free clones of the XASL cache entry
          cnt,     \* ghost: row -> times its dptr result reached the gather
          err,     \* some worker failed
          badFree, \* ghost: a thread freed build state another thread owns
          leaked   \* ghost: build state overwritten while allocated

vars == <<shape, par, lst, cursor, wst, wc, row, ph, bs, rtf, hst, mainHst, built, pool, cnt, err, badFree, leaked>>
Rows == 1..NR

(* px_scan_checker verdict per shape (process_xasl_node_recursive at head):
   plain        -> dptr_subtree_worker_safe_impl accepts the hash probe spec (probe keys only)
   probeKeySess -> check<false> (probe_key_list) sees the session variable
   onSP         -> check<false> (during_join_pred) sees a non-PARALLEL_ENABLE SP
   buildKeySP   -> check<false> (HASHBUILD_PROC) over the build's outptr/regu lists
   outerNoPHJ   -> check_own_hash_join: the outer block's own probe stage is NO_PARALLEL_SCAN *)
Decide(s) ==
  IF s = "plain" THEN Mutant # "base"
  ELSE IF s = "onSP" THEN Mutant = "no-during"
  ELSE IF s = "probeKeySess" THEN Mutant = "no-probe-key"
  ELSE IF s = "outerNoPHJ" THEN Mutant = "no-own-hj"
  ELSE FALSE

Init == /\ shape \in Shapes /\ par = FALSE /\ lst = "start" /\ cursor = 1
        /\ wst = [w \in Workers |-> "idle"] /\ wc = [w \in Workers |-> "none"]
        /\ row = [w \in Workers |-> 0] /\ ph = [w \in Workers |-> "idle"]
        /\ bs = [c \in Clones |-> "none"] /\ rtf = [c \in Clones |-> "none"]
        /\ hst = [c \in Clones |-> 0] /\ mainHst = 0 /\ built = FALSE /\ pool = Clones
        /\ cnt = [r \in Rows |-> 0] /\ err = FALSE /\ badFree = FALSE /\ leaked = FALSE

\* leader: the checker runs once when the XASL is loaded (scan_check_parallel_scan_possible)
LDecide == /\ lst = "start"
           /\ par' = Decide(shape)
           /\ lst' = IF Decide(shape) THEN "wait" ELSE "serial"
           /\ UNCHANGED <<shape, cursor, wst, wc, row, ph, bs, rtf, hst, mainHst, built, pool, cnt, err, badFree, leaked>>

\* serial path: unchanged by the PR; the leader runs every row itself
LSerial == /\ lst = "serial"
           /\ lst' = "joined" /\ cnt' = [r \in Rows |-> 1]
           /\ UNCHANGED <<shape, par, cursor, wst, wc, row, ph, bs, rtf, hst, mainHst, built, pool, err, badFree, leaked>>

\* leader waits for every worker (px_scan join), then reads the trace
LJoin == /\ lst = "wait" /\ \A w \in Workers : wst[w] = "done"
         /\ lst' = "joined"
         /\ IF Mutant = "leader-clears"
              THEN /\ badFree' = (badFree \/ \E c \in Clones : bs[c] \in Workers)
                   /\ bs' = [c \in Clones |-> "none"] /\ rtf' = [c \in Clones |-> "none"]
              ELSE UNCHANGED <<badFree, bs, rtf>>
         /\ UNCHANGED <<shape, par, cursor, wst, wc, row, ph, hst, mainHst, built, pool, cnt, err, leaked>>

\* task::clone_xasl: xcache_clone_fixed_entry under m_px_lock_mutex
WStart(w) == /\ lst = "wait" /\ wst[w] = "idle"
             /\ \E c \in pool : /\ wc' = [wc EXCEPT ![w] = c] /\ pool' = pool \ {c}
             /\ wst' = [wst EXCEPT ![w] = "run"]
             /\ UNCHANGED <<shape, par, lst, cursor, row, ph, bs, rtf, hst, mainHst, built, cnt, err, badFree, leaked>>

\* px_scan input hands out the next outer row; a worker stops at the end or once a sibling failed (interrupt)
WTake(w) == /\ wst[w] = "run" /\ ph[w] = "idle" /\ row[w] = 0
            /\ IF err \/ cursor > NR
                 THEN /\ wst' = [wst EXCEPT ![w] = "fin"] /\ UNCHANGED <<cursor, row>>
                 ELSE /\ row' = [row EXCEPT ![w] = cursor]
                      \* dup-take: a load and a store of the dispenser instead of one atomic step
                      /\ cursor' \in IF Mutant = "dup-take" THEN {cursor, cursor + 1} ELSE {cursor + 1}
                      /\ UNCHANGED wst
            /\ UNCHANGED <<shape, par, lst, wc, ph, bs, rtf, hst, mainHst, built, pool, cnt, err, badFree, leaked>>

\* qexec_execute_mainblock_internal on the dptr: hjoin_prepare_chain_before_aptrs resets the stats,
\* the HASHBUILD aptr runs hjoin_build_start (hjoin_build_clear of the last row's state, then new) and fills it
WBuild(w) == LET c == wc[w] IN
             /\ wst[w] = "run" /\ row[w] # 0 /\ ph[w] = "idle"
             /\ IF bs[c] # "none" /\ Mutant = "no-clear-start"
                  THEN leaked' = TRUE ELSE UNCHANGED leaked
             /\ badFree' = (badFree \/ (bs[c] # "none" /\ bs[c] # w))
             /\ bs' = [bs EXCEPT ![c] = w] /\ hst' = [hst EXCEPT ![c] = 1] /\ built' = TRUE
             /\ ph' = [ph EXCEPT ![w] = "built"]
             /\ UNCHANGED <<shape, par, lst, cursor, wst, wc, row, rtf, mainHst, pool, cnt, err>>

\* fault: the build fails: OOM in hjoin_build_start after it cleared the last row's state (none left),
\* or an error while filling (the new state stays on the clone: exit_on_error of
\* qexec_execute_mainblock_internal does not clear it; task::finalize's qexec_clear_xasl does)
WBuildErr(w) == LET c == wc[w] IN
                /\ Faults /\ wst[w] = "run" /\ row[w] # 0 /\ ph[w] = "idle"
                /\ badFree' = (badFree \/ (bs[c] # "none" /\ bs[c] # w))
                /\ bs' \in {[bs EXCEPT ![c] = "none"], [bs EXCEPT ![c] = w]}
                /\ err' = TRUE /\ wst' = [wst EXCEPT ![w] = "fin"] /\ row' = [row EXCEPT ![w] = 0]
                /\ UNCHANGED <<shape, par, lst, cursor, wc, ph, rtf, hst, mainHst, built, pool, cnt, leaked>>

\* hjoin_prepare_chain_after_aptrs: frees the last list, callocs the target stage's rtf_list
WAttach(w) == LET c == wc[w] IN
              /\ ph[w] = "built"
              /\ rtf' = [rtf EXCEPT ![c] = w] /\ ph' = [ph EXCEPT ![w] = "attached"]
              /\ UNCHANGED <<shape, par, lst, cursor, wst, wc, row, bs, hst, mainHst, built, pool, cnt, err, badFree, leaked>>

\* the probe stage joins the row; the dptr's result reaches the outer row and the gather
WProbe(w) == /\ ph[w] = "attached"
             /\ cnt' = [cnt EXCEPT ![row[w]] = @ + 1] /\ ph' = [ph EXCEPT ![w] = "probed"]
             /\ UNCHANGED <<shape, par, lst, cursor, wst, wc, row, bs, rtf, hst, mainHst, built, pool, err, badFree, leaked>>

\* fault: the probe stage's scan loop fails (an expression error, an interrupt): no row reaches the gather
WScanErr(w) == /\ Faults /\ ph[w] = "attached"
               /\ ph' = [ph EXCEPT ![w] = "scanerr"]
               /\ UNCHANGED <<shape, par, lst, cursor, wst, wc, row, bs, rtf, hst, mainHst, built, pool, cnt, err, badFree, leaked>>

\* exit_on_error of qexec_execute_mainblock_internal on the dptr: after the scan loop failed and released the
\* list ("relerr"), or straight from an error between the attach and the loop ("attached": the list stays on
\* the clone until task::finalize); the build state stays on the clone
WProbeErr(w) == /\ ph[w] \in {"attached", "relerr"} /\ (ph[w] = "attached" => Faults)
                /\ err' = TRUE /\ ph' = [ph EXCEPT ![w] = "err"] /\ wst' = [wst EXCEPT ![w] = "fin"]
                /\ row' = [row EXCEPT ![w] = 0]
                /\ UNCHANGED <<shape, par, lst, cursor, wc, bs, rtf, hst, mainHst, built, pool, cnt, badFree, leaked>>

\* hjoin_chain_release_rtfs after the scan loop, whether the loop succeeded or failed
WRelease(w) == LET c == wc[w] IN
               /\ ph[w] \in {"probed", "scanerr"}
               /\ rtf' = [rtf EXCEPT ![c] = "none"]
               /\ ph' = [ph EXCEPT ![w] = IF ph[w] = "probed" THEN "idle" ELSE "relerr"]
               /\ row' = [row EXCEPT ![w] = IF ph[w] = "probed" THEN 0 ELSE row[w]]
               /\ UNCHANGED <<shape, par, lst, cursor, wst, wc, bs, hst, mainHst, built, pool, cnt, err, badFree, leaked>>

\* task::finalize: trace_storage_for_sibling_xasl::merge_xasl_tree under m_mutex (xasl_merge_stats);
\* at the head it merges scan and xasl stats only, not proc.hashbuild.stats nor hash_probe_node.stats
WMerge(w) == LET c == wc[w] IN
             /\ wst[w] = "fin"
             /\ mainHst' = IF FixMerge /\ hst[c] = 1 THEN 1 ELSE mainHst
             /\ wst' = [wst EXCEPT ![w] = "merged"]
             /\ UNCHANGED <<shape, par, lst, cursor, wc, row, ph, bs, rtf, hst, built, pool, cnt, err, badFree, leaked>>

\* task::finalize: qexec_clear_xasl on this thread (hjoin_build_clear, hjoin_rtf_free_list), then
\* xcache_retire_clone under m_px_lock_mutex
WRetire(w) == LET c == wc[w] IN
              /\ wst[w] = "merged"
              /\ IF Mutant \in {"no-clear-finalize", "leader-clears"}
                   THEN UNCHANGED <<bs, rtf, badFree>>
                   ELSE /\ badFree' = (badFree \/ (bs[c] # "none" /\ bs[c] # w))
                        /\ bs' = [bs EXCEPT ![c] = "none"] /\ rtf' = [rtf EXCEPT ![c] = "none"]
              /\ pool' = pool \cup {c} /\ wc' = [wc EXCEPT ![w] = "none"]
              /\ wst' = [wst EXCEPT ![w] = "done"] /\ ph' = [ph EXCEPT ![w] = "idle"]
              /\ UNCHANGED <<shape, par, lst, cursor, row, hst, mainHst, built, cnt, err, leaked>>

\* a worker the leader never needed: px_scan reserves its workers, every one of them starts and ends
Next == \/ LDecide \/ LSerial \/ LJoin
        \/ \E w \in Workers : \/ WStart(w) \/ WTake(w) \/ WBuild(w) \/ WBuildErr(w) \/ WAttach(w)
                              \/ WProbe(w) \/ WScanErr(w) \/ WProbeErr(w) \/ WRelease(w) \/ WMerge(w) \/ WRetire(w)
Done == lst = "joined" /\ UNCHANGED vars
Spec == Init /\ [][Next \/ Done]_vars /\ WF_vars(LDecide \/ LSerial \/ LJoin)
        /\ \A w \in Workers : WF_vars(WStart(w) \/ WTake(w) \/ WBuild(w) \/ WAttach(w) \/ WProbe(w)
                                       \/ WRelease(w) \/ (ph[w] = "relerr" /\ WProbeErr(w)) \/ WMerge(w) \/ WRetire(w))

---------------------------------------------------------------------------
TypeOK == /\ shape \in Shapes /\ par \in BOOLEAN
          /\ lst \in {"start", "serial", "wait", "joined"} /\ cursor \in 1..(NR + 1)
          /\ wst \in [Workers -> {"idle", "run", "fin", "merged", "done"}]
          /\ wc \in [Workers -> Clones \cup {"none"}] /\ row \in [Workers -> 0..NR]
          /\ ph \in [Workers -> {"idle", "built", "attached", "probed", "scanerr", "relerr", "err"}]
          /\ bs \in [Clones -> Workers \cup {"none"}] /\ rtf \in [Clones -> Workers \cup {"none"}]
          /\ hst \in [Clones -> 0..1] /\ mainHst \in 0..1 /\ built \in BOOLEAN /\ pool \in SUBSET Clones
          /\ cnt \in [Rows -> 0..2] /\ err \in BOOLEAN /\ badFree \in BOOLEAN /\ leaked \in BOOLEAN

\* C0: the regression is gone: a dptr hash join with nothing a worker cannot run keeps the outer scan parallel
ParallelWhenEligible == lst # "start" /\ shape = "plain" => par
\* C5: a shape whose probe keys, ON condition, build keys or own hash join keep it off workers stays serial
SerialWhenBlocked == par => shape = "plain"
\* C1: every outer row's dptr result reaches the gather once
ResultEq == lst = "joined" /\ ~err => \A r \in Rows : cnt[r] = 1
\* C2: build state and lists are freed by the thread that owns them, never overwritten while allocated
OwnerFree == ~badFree /\ ~leaked
NoLeakAtJoin == lst = "joined" => \A c \in Clones : bs[c] = "none" /\ rtf[c] = "none"
\* C3: a clone back in the shared pool carries no build state or list of the run that used it
PoolClean == \A c \in pool : bs[c] = "none" /\ rtf[c] = "none"
\* C4: SHOW TRACE of a parallel run reports the dptr's hash build, as the serial run does
TraceShowsBuild == lst = "joined" /\ par /\ built => mainHst = 1

Finishes == <>(lst = "joined")

\* witnesses
NotParallelJoined == ~(lst = "joined" /\ par /\ ~err /\ built)
NotErrorJoined == ~(lst = "joined" /\ par /\ err)
NotRebuildOwn == ~(\E w \in Workers : wst[w] = "run" /\ ph[w] = "idle" /\ row[w] # 0 /\ bs[wc[w]] = w)

---------------------------------------------------------------------------
InUse(c) == \E w \in Workers : wc[w] = c
ParPhase == (lst \in {"start", "serial"} => \A w \in Workers : wst[w] = "idle")
ParVerdict == (lst = "wait" => par) /\ (lst = "serial" => ~par) /\ (lst = "start" => ~par)
ParDecided == (lst # "start" => par = Decide(shape))
CloneHeld == \A w \in Workers : (wst[w] \in {"run", "fin", "merged"}) <=> (wc[w] # "none")
CloneExcl == \A w1, w2 \in Workers : w1 # w2 /\ wc[w1] # "none" => wc[w1] # wc[w2]
CloneNotPool == \A w \in Workers : wc[w] # "none" => wc[w] \notin pool
PoolAll == \A c \in Clones : c \in pool \/ InUse(c)
BsOwner == \A c \in Clones : bs[c] # "none" => \E w \in Workers : wc[w] = c /\ bs[c] = w
RtfOwner == \A c \in Clones : rtf[c] # "none" => \E w \in Workers : wc[w] = c /\ rtf[c] = w
PhRun == \A w \in Workers : ph[w] \in {"built", "attached", "probed", "scanerr", "relerr"} => wst[w] = "run" /\ row[w] # 0
PhBs == \A w \in Workers : ph[w] \in {"built", "attached", "probed", "scanerr", "relerr"} => bs[wc[w]] = w
PhRtf == \A w \in Workers : ph[w] \in {"attached", "probed", "scanerr"} => rtf[wc[w]] = w
RtfPh == \A w \in Workers : wc[w] # "none" /\ rtf[wc[w]] = w => ph[w] \in {"attached", "probed", "scanerr", "err"}
PhErr == \A w \in Workers : ph[w] = "err" => err /\ wst[w] \in {"fin", "merged"}
IdleRow == \A w \in Workers : wst[w] # "run" => row[w] = 0
RowRange == \A w \in Workers : row[w] # 0 => row[w] < cursor
RowsDisj == \A w1, w2 \in Workers : w1 # w2 /\ row[w1] # 0 => row[w1] # row[w2]
CntFuture == par => \A r \in Rows : r >= cursor => cnt[r] = 0
CntOnce == \A r \in Rows : cnt[r] <= 1
CntProbed == \A w \in Workers : ph[w] = "probed" => cnt[row[w]] = 1
CntPending == \A w \in Workers : ph[w] \in {"idle", "built", "attached", "scanerr", "relerr"} /\ row[w] # 0 => cnt[row[w]] = 0
CntLost == \A r \in Rows : par /\ r < cursor /\ cnt[r] = 0 => (err \/ \E w \in Workers : row[w] = r)
FinCursor == (\E w \in Workers : wst[w] \in {"fin", "merged", "done"}) /\ ~err => cursor = NR + 1
SerialCnt == lst \in {"start", "serial"} => \A r \in Rows : cnt[r] = 0
SerialDone == lst = "joined" /\ ~par => \A r \in Rows : cnt[r] = 1
JoinedDone == lst = "joined" /\ par => \A w \in Workers : wst[w] = "done"
ParOnly == ~par => cursor = 1 /\ ~built /\ ~err /\ \A w \in Workers : wst[w] = "idle"
MainHst == mainHst = 1 => built
HstBuilt == \A c \in Clones : hst[c] = 1 => built

IndInv ==
  /\ TypeOK
  /\ ParPhase
  /\ ParVerdict
  /\ ParDecided
  /\ CloneHeld
  /\ CloneExcl
  /\ CloneNotPool
  /\ PoolAll
  /\ BsOwner
  /\ RtfOwner
  /\ PhRun
  /\ PhBs
  /\ PhRtf
  /\ RtfPh
  /\ PhErr
  /\ IdleRow
  /\ RowRange
  /\ RowsDisj
  /\ CntFuture
  /\ CntOnce
  /\ CntProbed
  /\ CntPending
  /\ CntLost
  /\ FinCursor
  /\ SerialCnt
  /\ SerialDone
  /\ JoinedDone
  /\ ParOnly
  /\ MainHst
  /\ HstBuilt
  /\ ParallelWhenEligible
  /\ SerialWhenBlocked
  /\ ResultEq
  /\ OwnerFree
  /\ NoLeakAtJoin
  /\ PoolClean

\* Apalache: role sets and NR fixed (Rows = 1..NR is a function domain); integer counters unbounded only through IndInv
CInit == /\ Workers = {"w1", "w2"} /\ Clones = {"c1", "c2", "c3"} /\ NR = 3
         /\ Shapes = {"plain", "probeKeySess", "onSP", "buildKeySP", "outerNoPHJ"}
         /\ Mutant = "none" /\ FixMerge = TRUE /\ Faults = TRUE
=============================================================================
