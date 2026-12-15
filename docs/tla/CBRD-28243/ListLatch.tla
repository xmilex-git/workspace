----------------------------- MODULE ListLatch -----------------------------
(* CBRD-28243: the workers of a parallel list scan each keep a page of a list file fixed (the outer scan, READ) and
   read the same list again for every outer row: the inner list scan of an NL join, the probe of a hash list scan,
   a subquery of the row, the continuation pages of an overflow tuple. A read that asks for the WRITE latch waits
   for the other workers' outer pages; two such workers wait for each other until the latch timeout (300 s, -72).

   The list is pages 1..NPage of tuples and, with HasOvf, page 0, a continuation page of an overflow tuple. The
   outer scan hands the pages out one by one (the sector bitmap; a continuation page is fixed, seen and let go).

   The four constants Mode* are the latch mode each kind of read asks for. The design is "R" for all four; the
   engine at develop 9bbc50d325 is "W" for all four (ModeReset: the inner scan of a join is opened READ and asks for
   WRITE from the second outer row on, because scan_reset_scan_block opens the list scan again without the
   read-only flag).

   Latches are pgbuf's: READ joins READ only while no thread waits or the requester already holds the page; a
   WRITE request of a thread that holds the page READ is granted when it is the only holder and otherwise gives
   its READ up and queues; a waiter queues in order and the last unfix hands the latch over. *)
EXTENDS Integers, FiniteSets

CONSTANTS Workers, NPage, Rows, MaxJump, Kinds, HasOvf, MainHolds, Faults,
          ModeReset, ModeSubq, ModeOvf, ModeMain

\* apalache-type: Workers Set(Str)
\* apalache-type: NPage Int
\* apalache-type: Rows Int
\* apalache-type: MaxJump Int
\* apalache-type: Kinds Set(Str)
\* apalache-type: HasOvf Bool
\* apalache-type: MainHolds Bool
\* apalache-type: Faults Bool
\* apalache-type: ModeReset Str
\* apalache-type: ModeSubq Str
\* apalache-type: ModeOvf Str
\* apalache-type: ModeMain Str

ASSUME Assm ==
  /\ NPage \in Nat /\ NPage >= 2 /\ Rows \in Nat /\ Rows >= 1 /\ MaxJump \in Nat
  \* what a worker runs for an outer row: the inner list scan of a join read in order, the same read by position
  \* (the probe of a hash list scan), the list scan of a subquery
  /\ Kinds # {} /\ Kinds \subseteq {"join_seq", "join_jump", "subq_seq"}
  /\ HasOvf \in BOOLEAN /\ MainHolds \in BOOLEAN /\ Faults \in BOOLEAN
  /\ ModeReset \in {"R", "W"} /\ ModeSubq \in {"R", "W"} /\ ModeOvf \in {"R", "W"} /\ ModeMain \in {"R", "W"}

Main == "main"
Threads == Workers \cup {Main}
Pages == 0..NPage
TuplePages == 1..NPage
NoPage == -1
FirstOuter == IF HasOvf THEN 0 ELSE 1

VARIABLES pc, cnt, pmode, wantP, wantM, wantC, qpos, resume,
          nextp, outer, cur, tgt, row, reset, kind, jumps, ovfUsed, ret

\* apalache-type: pc Str -> Str
\* apalache-type: cnt Str -> (Int -> Int)
\* apalache-type: pmode Int -> Str
\* apalache-type: wantP Str -> Int
\* apalache-type: wantM Str -> Str
\* apalache-type: wantC Str -> Int
\* apalache-type: qpos Str -> Int
\* apalache-type: resume Str -> Str
\* apalache-type: nextp Int
\* apalache-type: outer Str -> Int
\* apalache-type: cur Str -> Int
\* apalache-type: tgt Str -> Int
\* apalache-type: row Str -> Int
\* apalache-type: reset Str -> Bool
\* apalache-type: kind Str -> Str
\* apalache-type: jumps Str -> Int
\* apalache-type: ovfUsed Str -> Bool
\* apalache-type: ret Str -> Str

vars == <<pc, cnt, pmode, wantP, wantM, wantC, qpos, resume,
          nextp, outer, cur, tgt, row, reset, kind, jumps, ovfUsed, ret>>

-----------------------------------------------------------------------------
(* Page latches: pgbuf_latch_bcb_upon_fix, pgbuf_block_bcb, pgbuf_wakeup_reader_writer (page_buffer.c). *)

Holds(t, p) == cnt[t][p] > 0
Waiters(p) == {u \in Threads : wantP[u] = p}
IsFirst(u, p) == wantP[u] = p /\ qpos[u] = 1
PosAfter(G) ==
  [u \in Threads |->
     IF u \in G \/ wantP[u] = NoPage THEN 0
     ELSE qpos[u] - Cardinality({g \in G : wantP[g] = wantP[u] /\ qpos[g] < qpos[u]})]
FirstMode(p) == IF \E u \in Threads : IsFirst(u, p) /\ wantM[u] = "W" THEN "W" ELSE "R"
OnlyHolder(t, p) == \A u \in Threads \ {t} : ~Holds(u, p)

CanGrant(t, p, m) ==
  \/ pmode[p] = "N"
  \/ m = "R" /\ pmode[p] = "R" /\ (Waiters(p) = {} \/ Holds(t, p))
  \/ Holds(t, p) /\ pmode[p] = "W"
  \/ m = "W" /\ pmode[p] = "R" /\ Holds(t, p) /\ OnlyHolder(t, p)

\* dead-ok: `Unfix` of a page the thread fixed twice, at the call sites where it has one fix: the continuation page (`WPage`, `WO...
KeepWait == wantP' = wantP /\ wantM' = wantM /\ wantC' = wantC /\ qpos' = qpos /\ resume' = resume
KeepLatch == cnt' = cnt /\ pmode' = pmode /\ KeepWait

\* an unconditional fix: granted at once, or the thread queues and sleeps. A holder of READ that asks for WRITE
\* beside other readers gives its fixes up and gets them back with the latch.
Fix(t, p, m, next) ==
  IF CanGrant(t, p, m)
  THEN /\ cnt' = [cnt EXCEPT ![t][p] = @ + 1]
       /\ pmode' = [pmode EXCEPT ![p] = IF @ = "N" \/ m = "W" THEN m ELSE @]
       /\ pc' = [pc EXCEPT ![t] = next]
       /\ KeepWait
  \* dead-ok: the queueing branch of `Fix`: with every mode READ no request waits (C1). It fires in every mutant cfg and, for `WOvf...
  ELSE /\ wantP' = [wantP EXCEPT ![t] = p]
       /\ wantM' = [wantM EXCEPT ![t] = m]
       /\ wantC' = [wantC EXCEPT ![t] = cnt[t][p] + 1]
       /\ qpos' = [qpos EXCEPT ![t] = Cardinality(Waiters(p)) + 1]
       /\ resume' = [resume EXCEPT ![t] = next]
       /\ pc' = [pc EXCEPT ![t] = "wait"]
       /\ cnt' = [cnt EXCEPT ![t][p] = 0]
       /\ pmode' = pmode

Freed(t, PS) == {p \in PS : Holds(t, p) /\ OnlyHolder(t, p)}
Granted(t, PS) ==
  {u \in Threads : wantP[u] \in Freed(t, PS)
                   /\ (IsFirst(u, wantP[u]) \/ (FirstMode(wantP[u]) = "R" /\ wantM[u] = "R"))}
Release(t, PS, next) ==
  \* dead-ok: `Release` and the rest of `WErr` in the cfgs run with `Faults = FALSE` (`live`, `scale-3-workers`, `opt-ovf-w`, `opt-...
  /\ cnt' = [u \in Threads |-> [p \in Pages |->
               IF u = t /\ p \in PS THEN 0
               ELSE IF u \in Granted(t, PS) /\ wantP[u] = p THEN wantC[u] ELSE cnt[u][p]]]
  \* dead-ok: `Release` and the rest of `WErr` in the cfgs run with `Faults = FALSE` (`live`, `scale-3-workers`, `opt-ovf-w`, `opt-...
  /\ pmode' = [p \in Pages |->
                 IF p \in Freed(t, PS) THEN (IF Waiters(p) = {} THEN "N" ELSE FirstMode(p)) ELSE pmode[p]]
  /\ wantP' = [u \in Threads |-> IF u \in Granted(t, PS) THEN NoPage ELSE wantP[u]]
  /\ wantM' = [u \in Threads |-> IF u \in Granted(t, PS) THEN "-" ELSE wantM[u]]
  /\ wantC' = [u \in Threads |-> IF u \in Granted(t, PS) THEN 0 ELSE wantC[u]]
  /\ pc' = [u \in Threads |-> IF u = t THEN next ELSE IF u \in Granted(t, PS) THEN resume[u] ELSE pc[u]]
  /\ qpos' = PosAfter(Granted(t, PS))
  /\ resume' = [u \in Threads |-> IF u \in Granted(t, PS) THEN "-" ELSE resume[u]]

Unfix(t, p, next) ==
  IF cnt[t][p] > 1
  \* dead-ok: `Unfix` of a page the thread fixed twice, at the call sites where it has one fix: the continuation page (`WPage`, `WO...
  THEN /\ cnt' = [cnt EXCEPT ![t][p] = @ - 1] /\ pmode' = pmode /\ pc' = [pc EXCEPT ![t] = next] /\ KeepWait
  ELSE Release(t, {p}, next)

-----------------------------------------------------------------------------
\* the latch mode of the list scan a worker runs for a row
InnerMode(k, r) == IF k = "subq_seq" THEN ModeSubq ELSE IF r THEN ModeReset ELSE "R"
IsJoin(k) == k \in {"join_seq", "join_jump"}

KeepOuter == nextp' = nextp /\ outer' = outer /\ row' = row
KeepInner == cur' = cur /\ tgt' = tgt /\ reset' = reset /\ kind' = kind /\ jumps' = jumps
\* dead-ok: `Release` and the rest of `WErr` in the cfgs run with `Faults = FALSE` (`live`, `scale-3-workers`, `opt-ovf-w`, `opt-...
KeepOvf == ovfUsed' = ovfUsed /\ ret' = ret

\* the outer scan claims the next page of the list (the sector bitmap and its shared index)
WClaim(w) ==
  /\ pc[w] = "w_claim"
  /\ IF nextp > NPage
     THEN /\ pc' = [pc EXCEPT ![w] = "done"] /\ nextp' = nextp /\ outer' = outer
     ELSE /\ pc' = [pc EXCEPT ![w] = "w_fix"] /\ nextp' = nextp + 1 /\ outer' = [outer EXCEPT ![w] = nextp]
  /\ row' = row /\ KeepLatch /\ KeepInner /\ KeepOvf

WFix(w) ==
  /\ pc[w] = "w_fix"
  /\ Fix(w, outer[w], "R", "w_page")
  /\ row' = [row EXCEPT ![w] = 1]
  /\ nextp' = nextp /\ outer' = outer /\ KeepInner /\ KeepOvf

\* a continuation page of an overflow tuple is let go at once
WPage(w) ==
  /\ pc[w] = "w_page"
  /\ IF outer[w] = 0
     THEN /\ Unfix(w, 0, "w_claim") /\ outer' = [outer EXCEPT ![w] = NoPage] /\ ovfUsed' = ovfUsed
     ELSE /\ pc' = [pc EXCEPT ![w] = "w_row"] /\ KeepLatch /\ outer' = outer
          /\ ovfUsed' = [ovfUsed EXCEPT ![w] = FALSE]
  /\ nextp' = nextp /\ row' = row /\ KeepInner /\ ret' = ret

\* a row that reads the list no more
WRowSkip(w) ==
  /\ pc[w] = "w_row"
  /\ pc' = [pc EXCEPT ![w] = "w_next"]
  /\ KeepLatch /\ KeepOuter /\ KeepInner /\ KeepOvf

\* the tuple under the outer or the inner scan is an overflow tuple: its continuation page is read with the
\* scan's pages held
WOvfFix(w) ==
  /\ pc[w] \in {"w_row", "w_scan"} /\ HasOvf /\ ~ovfUsed[w]
  /\ ovfUsed' = [ovfUsed EXCEPT ![w] = TRUE]
  /\ ret' = [ret EXCEPT ![w] = pc[w]]
  /\ Fix(w, 0, ModeOvf, "w_ovf")
  /\ KeepOuter /\ KeepInner

WOvfUnfix(w) ==
  /\ pc[w] = "w_ovf"
  /\ Unfix(w, 0, ret[w])
  /\ KeepOuter /\ KeepInner /\ KeepOvf

\* the row's list scan fixes its first page
WInner(w) ==
  /\ pc[w] = "w_row"
  /\ \E k \in Kinds :
       \E p \in (IF k = "join_jump" THEN TuplePages ELSE {1}) :
          /\ kind' = [kind EXCEPT ![w] = k]
          /\ tgt' = [tgt EXCEPT ![w] = p]
          /\ Fix(w, p, InnerMode(k, reset[w]), "w_got")
  /\ jumps' = [jumps EXCEPT ![w] = 0]
  /\ cur' = cur /\ reset' = reset /\ KeepOuter /\ KeepOvf

\* the page asked for is fixed; the page the scan was on is let go after it
WGot(w) ==
  /\ pc[w] = "w_got"
  /\ IF cur[w] # NoPage THEN Unfix(w, cur[w], "w_scan")
                        ELSE pc' = [pc EXCEPT ![w] = "w_scan"] /\ KeepLatch
  /\ cur' = [cur EXCEPT ![w] = tgt[w]]
  /\ tgt' = [tgt EXCEPT ![w] = NoPage]
  /\ reset' = reset /\ kind' = kind /\ jumps' = jumps /\ KeepOuter /\ KeepOvf

WScanNext(w) ==
  /\ pc[w] = "w_scan"
  /\ \/ /\ kind[w] # "join_jump" /\ cur[w] < NPage
        /\ tgt' = [tgt EXCEPT ![w] = cur[w] + 1]
        /\ Fix(w, cur[w] + 1, InnerMode(kind[w], reset[w]), "w_got")
        /\ jumps' = jumps
     \/ /\ kind[w] = "join_jump" /\ jumps[w] < MaxJump
        /\ \E p \in TuplePages \ {cur[w]} :
             /\ tgt' = [tgt EXCEPT ![w] = p]
             /\ Fix(w, p, InnerMode(kind[w], reset[w]), "w_got")
        /\ jumps' = [jumps EXCEPT ![w] = @ + 1]
  /\ cur' = cur /\ reset' = reset /\ kind' = kind /\ KeepOuter /\ KeepOvf

\* the row's scan ends (the last page, a single fetch, no more matches); the inner scan of a join is opened again
\* for the next outer row
WScanEnd(w) ==
  /\ pc[w] = "w_scan"
  /\ Unfix(w, cur[w], "w_next")
  /\ cur' = [cur EXCEPT ![w] = NoPage]
  /\ reset' = [reset EXCEPT ![w] = @ \/ IsJoin(kind[w])]
  /\ tgt' = tgt /\ kind' = kind /\ jumps' = jumps /\ KeepOuter /\ KeepOvf

WNext(w) ==
  /\ pc[w] = "w_next"
  /\ IF row[w] < Rows
     \* dead-ok: the second row of an outer page in `scale-3-workers`, run with `Rows = 1` to bound the third worker's states; it fire...
     THEN /\ row' = [row EXCEPT ![w] = @ + 1] /\ pc' = [pc EXCEPT ![w] = "w_row"] /\ KeepLatch
          /\ outer' = outer /\ ovfUsed' = [ovfUsed EXCEPT ![w] = FALSE]
     ELSE /\ Unfix(w, outer[w], "w_claim") /\ outer' = [outer EXCEPT ![w] = NoPage]
          /\ row' = row /\ ovfUsed' = ovfUsed
  /\ nextp' = nextp /\ KeepInner /\ ret' = ret

\* an error or an interrupt: the worker lets every page go and ends
WErr(w) ==
  /\ Faults /\ pc[w] \notin {"done", "wait"}
  /\ Release(w, Pages, "done")
  \* dead-ok: `Release` and the rest of `WErr` in the cfgs run with `Faults = FALSE` (`live`, `scale-3-workers`, `opt-ovf-w`, `opt-...
  /\ outer' = [outer EXCEPT ![w] = NoPage]
  /\ cur' = [cur EXCEPT ![w] = NoPage]
  /\ tgt' = [tgt EXCEPT ![w] = NoPage]
  /\ nextp' = nextp /\ row' = row /\ reset' = reset /\ kind' = kind /\ jumps' = jumps /\ KeepOvf

\* the thread that started the scan waits for every worker with the page of its own scan of the list held
MJoin ==
  /\ pc[Main] = "m_wait" /\ \A w \in Workers : pc[w] = "done"
  /\ Release(Main, Pages, "done")
  /\ KeepOuter /\ KeepInner /\ KeepOvf

Terminated == (\A t \in Threads : pc[t] = "done") /\ UNCHANGED vars

Step(t) ==
  IF t = Main THEN MJoin
  ELSE \/ WClaim(t) \/ WFix(t) \/ WPage(t) \/ WRowSkip(t) \/ WOvfFix(t) \/ WOvfUnfix(t)
       \/ WInner(t) \/ WGot(t) \/ WScanNext(t) \/ WScanEnd(t) \/ WNext(t) \/ WErr(t)

Init ==
  /\ pc = [t \in Threads |-> IF t = Main THEN "m_wait" ELSE "w_claim"]
  /\ cnt = [t \in Threads |-> [p \in Pages |-> IF t = Main /\ MainHolds /\ p = 1 THEN 1 ELSE 0]]
  /\ pmode = [p \in Pages |-> IF MainHolds /\ p = 1 THEN ModeMain ELSE "N"]
  /\ wantP = [t \in Threads |-> NoPage]
  /\ wantM = [t \in Threads |-> "-"]
  /\ wantC = [t \in Threads |-> 0]
  /\ qpos = [t \in Threads |-> 0]
  /\ resume = [t \in Threads |-> "-"]
  /\ nextp = FirstOuter
  /\ outer = [t \in Threads |-> NoPage]
  /\ cur = [t \in Threads |-> NoPage]
  /\ tgt = [t \in Threads |-> NoPage]
  /\ row = [t \in Threads |-> 1]
  /\ reset = [t \in Threads |-> FALSE]
  /\ kind = [t \in Threads |-> "join_seq"]
  /\ jumps = [t \in Threads |-> 0]
  /\ ovfUsed = [t \in Threads |-> FALSE]
  /\ ret = [t \in Threads |-> "w_row"]

Next == (\E t \in Threads : Step(t)) \/ Terminated
Spec == Init /\ [][Next]_vars /\ \A t \in Threads : WF_vars(Step(t))

-----------------------------------------------------------------------------
PcSet == {"w_claim", "w_fix", "w_page", "w_row", "w_ovf", "w_got", "w_scan", "w_next", "m_wait", "wait", "done"}
ResumeSet == {"-", "w_page", "w_ovf", "w_got"}

TypeOK ==
  /\ pc \in [Threads -> PcSet]
  /\ \A t \in Threads : \A p \in Pages : cnt[t][p] \in 0..3
  /\ pmode \in [Pages -> {"N", "R", "W"}]
  /\ wantP \in [Threads -> Pages \cup {NoPage}]
  /\ wantM \in [Threads -> {"-", "R", "W"}]
  /\ wantC \in [Threads -> 0..3]
  /\ \A t \in Threads : qpos[t] >= 0 /\ qpos[t] <= Cardinality(Threads)
  /\ resume \in [Threads -> ResumeSet]
  /\ nextp >= 0 /\ nextp <= NPage + 1
  /\ outer \in [Threads -> Pages \cup {NoPage}]
  /\ cur \in [Threads -> TuplePages \cup {NoPage}]
  /\ tgt \in [Threads -> TuplePages \cup {NoPage}]
  /\ \A t \in Threads : row[t] >= 1 /\ row[t] <= Rows
  /\ reset \in [Threads -> BOOLEAN]
  /\ kind \in [Threads -> {"join_seq", "join_jump", "subq_seq"}]
  /\ \A t \in Threads : jumps[t] >= 0 /\ jumps[t] <= MaxJump
  /\ ovfUsed \in [Threads -> BOOLEAN]
  /\ ret \in [Threads -> {"w_row", "w_scan"}]

\* C1: a thread that reads the list never waits for a page latch
NoWait == \A t \in Threads : wantP[t] = NoPage

\* C2: every worker ends and the thread that waits for them goes on
Finishes == <>(\A t \in Threads : pc[t] = "done")

\* the fixes a worker has on page p, from where it is
OuterHeld(w) == pc[w] \in {"w_page", "w_row", "w_ovf", "w_got", "w_scan", "w_next"}
B(b) == IF b THEN 1 ELSE 0
Expect(w, p) ==
  B(OuterHeld(w) /\ outer[w] = p) + B(cur[w] = p) + B(pc[w] = "w_got" /\ tgt[w] = p) + B(pc[w] = "w_ovf" /\ p = 0)

NoWaitInv ==
  \A t \in Threads : wantP[t] = NoPage /\ wantM[t] = "-" /\ wantC[t] = 0 /\ qpos[t] = 0 /\ resume[t] = "-"
ReadOnlyInv == \A p \in Pages : pmode[p] \in {"N", "R"} /\ (pmode[p] = "N" <=> \A t \in Threads : cnt[t][p] = 0)
CountInv == \A w \in Workers : \A p \in Pages : cnt[w][p] = Expect(w, p)
MainInv ==
  /\ pc[Main] \in {"m_wait", "done"}
  /\ \A p \in Pages : cnt[Main][p] = B(MainHolds /\ p = 1 /\ pc[Main] = "m_wait")
  /\ outer[Main] = NoPage /\ cur[Main] = NoPage /\ tgt[Main] = NoPage
WorkerInv ==
  \A w \in Workers :
    /\ pc[w] \notin {"m_wait", "wait"}
    /\ (OuterHeld(w) \/ pc[w] = "w_fix") <=> outer[w] # NoPage
    /\ pc[w] \in {"w_row", "w_ovf", "w_got", "w_scan", "w_next"} => outer[w] \in TuplePages
    /\ pc[w] = "w_got" <=> tgt[w] # NoPage
    /\ pc[w] = "w_scan" => cur[w] # NoPage
    /\ pc[w] = "w_ovf" => /\ HasOvf
                          /\ IF ret[w] = "w_scan" THEN cur[w] # NoPage ELSE cur[w] = NoPage
    /\ pc[w] \in {"w_claim", "w_fix", "w_page", "w_row", "w_next", "done"} => cur[w] = NoPage
    /\ outer[w] = 0 => HasOvf

IndInv ==
  /\ TypeOK
  /\ NoWait
  /\ NoWaitInv
  /\ ReadOnlyInv
  /\ CountInv
  /\ MainInv
  /\ WorkerInv

\* witnesses
NotAllDone == ~(\A t \in Threads : pc[t] = "done")
NotShared == \A p \in Pages : Cardinality({t \in Threads : Holds(t, p)}) <= 1
NotResetScan == \A w \in Workers : ~(reset[w] /\ pc[w] = "w_scan" /\ IsJoin(kind[w]))
NotOvfRead == \A w \in Workers : pc[w] # "w_ovf"
NotWaited == NoWait
=============================================================================
