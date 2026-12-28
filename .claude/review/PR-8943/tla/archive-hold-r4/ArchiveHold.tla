---------------------------- MODULE ArchiveHold ----------------------------
(* PR 8943 (CBRD-28647) at b0ce08a153 (r4). The archive purger
   (logpb_remove_archive_logs_exceed_limit, SERVER_MODE, one daemon thread) names the transaction that keeps
   log archives beyond log_max_archives - for vacuum (its snapshot or its MVCCID is the oldest visible) or for its
   rollback (its first log record is the oldest) - and, when it keeps two or more and the archives left on disk
   take more than log_archive_max_total_size, asks it to abort; when none keeps two, the size is only reported
   (-1436). An abort wakes the checkpoint, and the next call that finds the aborted transaction gone wakes it again
   (logpb_Tran_aborted_for_archives, one per kind since b0ce08a153). With no log copier attached and
   force_remove_log_archives = no ("nocopy"), the purger returns under LOG_CS where HA keeps the archives and only
   reports their size (P6Early).
   Granularity: one vacuum block = one log archive, and the size of an archive is 1, so Lim counts archives.
   Mutants of earlier heads: "nostate" (f2e1437476: no TRAN_ACTIVE recheck at R3), "replonly" (f2e1437476: only
   replication clients are kept from an abort, not the administration utilities), "nosesstrid" (39ec76a28f: the
   loaddb session lookup finds the session by the index alone), "oneslot" (39ec76a28f: one slot for both kinds);
   "noslot" removes the second checkpoint wake.
   Mutant "base" is develop (no report, no abort). The previous head 8d6d83702b is three mutants: "torn" (the blocked
   block and MVCCID stored and read with plain accesses, the block compared with keep_from read again), "unlocked34"
   (the trid/client check and the interrupt apart, with no lock) and "noworker" (no -1435 for a loaddb worker).
   EnvOn names the environment actions a cfg enables ("arrive", "leave", "log", "write", "read", "end", "fill",
   "arch", "ckpt", "prep" (2PC prepare of an active transaction)), "nocopy" (a call may find no log copier
   attached), plus "cut" (a vacuum master iteration that stops
   early) and "blk" (the block-level skip of P2: two blocks in one archive differ although the model sees one
   archive). *)
EXTENDS Integers, FiniteSets

CONSTANTS N, Kinds, L, Lim, MaxArv, MaxId, MaxCid, MaxTr, Mutant, EnvOn

\* apalache-type: N Int
\* apalache-type: Kinds Set(Str)
\* apalache-type: L Int
\* apalache-type: Lim Int
\* apalache-type: MaxArv Int
\* apalache-type: MaxId Int
\* apalache-type: MaxCid Int
\* apalache-type: MaxTr Int
\* apalache-type: Mutant Str
\* apalache-type: EnvOn Set(Str)
\* apalache-type: cl Int -> Int
\* apalache-type: kd Int -> Str
\* apalache-type: cc Int -> Int
\* apalache-type: closing Int -> Bool
\* apalache-type: tr Int -> Int
\* apalache-type: own Int -> Int
\* apalache-type: low Int -> Int
\* apalache-type: hd Int -> Int
\* apalache-type: intr Int -> Bool
\* apalache-type: inh Int -> Bool
\* apalache-type: ncid Int
\* apalache-type: ntr Int
\* apalache-type: nid Int
\* apalache-type: cur Int
\* apalache-type: del Int
\* apalache-type: nw Int -> Int
\* apalache-type: syscr Int
\* apalache-type: vf Int
\* apalache-type: vc Int
\* apalache-type: bB Int
\* apalache-type: bM Int
\* apalache-type: mpc Str
\* apalache-type: mOv Int
\* apalache-type: pc Str
\* apalache-type: vfp Int
\* apalache-type: rb Int
\* apalache-type: bm Int
\* apalache-type: si Int
\* apalache-type: sTr Int
\* apalache-type: sMv Int
\* apalache-type: ui Int
\* apalache-type: uTr Int
\* apalache-type: uHd Int
\* apalache-type: js { on: Bool, i: Int, t: Int, n: Int, k: Str }
\* apalache-type: ju { on: Bool, i: Int, t: Int, n: Int, k: Str }
\* apalache-type: slot Str
\* apalache-type: nmC Int
\* apalache-type: nmA Bool
\* apalache-type: res Bool
\* apalache-type: hitOk Bool
\* apalache-type: hitW Bool
\* apalache-type: rT Str -> Int
\* apalache-type: rN Str -> Int
\* apalache-type: lastN Int -> Int
\* apalache-type: lastK Int -> Str
\* apalache-type: noted Set(Int)
\* apalache-type: ab Set(Int)
\* apalache-type: abK Set(Str)
\* apalache-type: precDrop Bool
\* apalache-type: lagSkip Bool
\* apalache-type: badHolder Bool
\* apalache-type: badNew Bool
\* apalache-type: badConn Bool
\* apalache-type: badKind Bool
\* apalache-type: bad1435 Bool
\* apalache-type: silent Bool
\* apalache-type: badReader Bool
\* apalache-type: badOne Bool
\* apalache-type: badTie Bool
\* apalache-type: badMax Bool
\* apalache-type: dup Bool
\* apalache-type: badOrder Bool
\* apalache-type: ranAt Int
\* apalache-type: st Int -> Str
\* apalache-type: hs Int -> Int
\* apalache-type: nhs Int
\* apalache-type: abSlot Str -> Int
\* apalache-type: wk Bool
\* apalache-type: lft Int
\* apalache-type: abHd Int -> Int
\* apalache-type: slotLost Bool

VARIABLES cl, kd, cc, closing, tr, own, low, hd, intr, inh, ncid, ntr, st, hs, nhs,
          nid, cur, del, nw, syscr, abSlot, wk,
          vf, vc, bB, bM, mpc, mOv,
          pc, vfp, rb, bm, si, sTr, sMv, ui, uTr, uHd, js, ju, slot, nmC, nmA, res, hitOk, hitW, rT, rN, ranAt, lft,
          lastN, lastK, noted, ab, abK, precDrop, lagSkip, abHd, slotLost,
          badHolder, badNew, badConn, badKind, bad1435, silent, badReader, badOne, badTie, badMax, dup, badOrder

cvars == <<cl, kd, cc, closing, tr, own, low, hd, intr, inh, ncid, ntr, st, hs, nhs>>
lvars == <<nid, cur, del, nw, syscr, abSlot, wk>>
vvars == <<vf, vc, bB, bM, mpc, mOv>>
pvars == <<pc, vfp, rb, bm, si, sTr, sMv, ui, uTr, uHd, js, ju, slot, nmC, nmA, res, hitOk, hitW, rT, rN, ranAt, lft>>
gvars == <<lastN, lastK, noted, ab, abK, precDrop, lagSkip, abHd, slotLost,
           badHolder, badNew, badConn, badKind, bad1435, silent, badReader, badOne, badTie, badMax, dup, badOrder>>
vars == <<cvars, lvars, vvars, pvars, gvars>>

Idx == 1..N
\* BOOT_NORMAL_CLIENT_TYPE fails for a replication client ("repl") and an administration utility ("util"); "prep" is a
\* client whose transaction is a 2PC prepared one from the start
NoAbortKinds == IF Mutant = "replonly" THEN {"repl", "prep"} ELSE {"repl", "prep", "util"}
Slots == {"s", "u"}
Max(a, b) == IF a > b THEN a ELSE b
Min(a, b) == IF a < b THEN a ELSE b
\* @type: Set(Int) => Int;
SetMin(S) == CHOOSE x \in S : \A y \in S : x <= y
NoJob == [on |-> FALSE, i |-> 0, t |-> 0, n |-> 0, k |-> "s"]

\* a transaction is at the index: tdes->trid != NULL_TRANID (cl = 0: a server-internal client, client_id -1)
Active(i) == tr[i] # 0
\* logtb_find_tran_of_oldest_mvccid: the lowest visible MVCCID of its snapshot, or its own MVCCID if older
TranMv(i) == IF own[i] # 0 /\ (low[i] = 0 \/ own[i] < low[i]) THEN own[i] ELSE low[i]
Owners == {j \in Idx : Active(j) /\ own[j] # 0}
\* the lowest active MVCCID of the current status (the load's MVCCIDs commit inside Fill)
LowestActive == IF Owners = {} THEN nid ELSE SetMin({own[j] : j \in Owners})
Holders == {j \in Idx : Active(j) /\ TranMv(j) # 0}
\* mvcctable::compute_oldest_visible_mvccid
OldestVisible == IF Holders = {} THEN nid ELSE Min(SetMin({TranMv(j) : j \in Holders}), nid)

\* what a transaction really keeps: the archives below Wanted (the purge target before the two transaction bounds)
Wanted == cur - L
VacStopFor(m) == LET B == {a \in 1..MaxArv : vf <= a /\ a < cur /\ nw[a] >= m} IN IF B = {} THEN cur ELSE SetMin(B)
HeldVac(i) == IF TranMv(i) # 0 /\ VacStopFor(TranMv(i)) < Wanted THEN Wanted - VacStopFor(TranMv(i)) ELSE 0
HeldUndo(i) == IF hd[i] # 0 /\ hd[i] < Wanted THEN Wanted - hd[i] ELSE 0
Held(i) == Max(HeldVac(i), HeldUndo(i))

Init ==
  /\ cl = [i \in Idx |-> 0] /\ kd = [i \in Idx |-> "ord"] /\ cc = [i \in Idx |-> 0]
  /\ closing = [i \in Idx |-> FALSE] /\ tr = [i \in Idx |-> 0] /\ own = [i \in Idx |-> 0]
  /\ low = [i \in Idx |-> 0] /\ hd = [i \in Idx |-> 0] /\ intr = [i \in Idx |-> FALSE]
  /\ inh = [i \in Idx |-> FALSE] /\ ncid = 1 /\ ntr = 1 /\ st = [i \in Idx |-> "act"]
  /\ hs = [i \in Idx |-> 0] /\ nhs = 1
  /\ nid = 1 /\ cur = 1 /\ del = 1 /\ nw = [a \in 1..MaxArv |-> 0] /\ syscr = 1
  /\ abSlot = [k \in Slots |-> 0] /\ wk = FALSE /\ lft = 0 /\ abHd = [t \in 1..MaxTr |-> 0] /\ slotLost = FALSE
  /\ vf = 1 /\ vc = 1 /\ bB = 0 /\ bM = 0 /\ mpc = "idle" /\ mOv = 0
  /\ pc = "idle" /\ vfp = 0 /\ rb = 0 /\ bm = 0 /\ si = 0 /\ sTr = 0 /\ sMv = 0 /\ ui = 0 /\ uTr = 0 /\ uHd = 0
  /\ js = NoJob /\ ju = NoJob /\ slot = "s" /\ nmC = 0 /\ nmA = FALSE /\ res = FALSE /\ hitOk = FALSE /\ hitW = FALSE
  /\ rT = [k \in Slots |-> 0] /\ rN = [k \in Slots |-> 0] /\ ranAt = 0
  /\ lastN = [t \in 1..MaxTr |-> 0] /\ lastK = [t \in 1..MaxTr |-> "s"] /\ noted = {} /\ ab = {} /\ abK = {} /\ precDrop = FALSE /\ lagSkip = FALSE
  /\ badHolder = FALSE /\ badNew = FALSE /\ badConn = FALSE /\ badKind = FALSE /\ bad1435 = FALSE
  /\ silent = FALSE /\ badReader = FALSE /\ badOne = FALSE /\ badTie = FALSE /\ badMax = FALSE /\ dup = FALSE
  /\ badOrder = FALSE

-----------------------------------------------------------------------------
(* Clients (environment). A client registers at a free index (logtb_assign_tran_index, TR_TABLE_CS write) and
   keeps it until it leaves (logtb_release_tran_index). kind "work" is a loaddb worker transaction: its
   tdes->client_id is the client id of the loaddb session's connection, which is at the session's own index, and
   no connection has the worker's index (load_task::execute).
   kinds "repl" (log copier/applier) and "prep" (a 2PC prepared transaction) may not be aborted. *)
Arrive(i) ==
  /\ "arrive" \in EnvOn
  /\ cl[i] = 0 /\ cc[i] = 0 /\ ntr <= MaxTr
  /\ \/ /\ ncid <= MaxCid
        /\ \E k \in Kinds \ {"work"} : kd' = [kd EXCEPT ![i] = k]
        /\ cl' = [cl EXCEPT ![i] = ncid] /\ cc' = [cc EXCEPT ![i] = ncid] /\ ncid' = ncid + 1
     \/ /\ "work" \in Kinds
        /\ \E j \in Idx : /\ j # i /\ kd[j] = "ord" /\ cl[j] # 0 /\ cc[j] = cl[j] /\ ~closing[j]
                          /\ cl' = [cl EXCEPT ![i] = cl[j]]
        /\ kd' = [kd EXCEPT ![i] = "work"] /\ UNCHANGED <<cc, ncid>>
  /\ tr' = [tr EXCEPT ![i] = ntr] /\ ntr' = ntr + 1
  /\ UNCHANGED <<closing, own, low, hd, intr, inh, st, hs, nhs>>
  /\ UNCHANGED <<lvars, vvars, pvars, gvars>>

\* a log record that carries no MVCCID (a savepoint, a DDL record): tdes->head_lsa is set
LogRec(i) ==
  /\ "log" \in EnvOn
  /\ Active(i) /\ hd[i] = 0 /\ ~closing[i] /\ st[i] = "act" /\ nhs <= MaxTr
  /\ hd' = [hd EXCEPT ![i] = cur]
  \* the order of first log records inside one archive (LSAs are strictly ordered)
  /\ hs' = [hs EXCEPT ![i] = nhs] /\ nhs' = nhs + 1
  /\ UNCHANGED <<cl, kd, cc, closing, tr, own, low, intr, inh, ncid, ntr, st>>
  /\ UNCHANGED <<lvars, vvars, pvars, gvars>>

\* the first MVCC write: an MVCCID is assigned and logged in the active archive
Write(i) ==
  /\ "write" \in EnvOn
  /\ Active(i) /\ own[i] = 0 /\ nid <= MaxId /\ ~closing[i] /\ kd[i] # "repl" /\ st[i] = "act"
  /\ (hd[i] # 0 \/ nhs <= MaxTr)
  /\ hs' = (IF hd[i] = 0 THEN [hs EXCEPT ![i] = nhs] ELSE hs)
  /\ nhs' = (IF hd[i] = 0 THEN nhs + 1 ELSE nhs)
  /\ own' = [own EXCEPT ![i] = nid] /\ nid' = nid + 1
  /\ hd' = [hd EXCEPT ![i] = IF hd[i] = 0 THEN cur ELSE hd[i]]
  /\ nw' = [nw EXCEPT ![cur] = Max(nw[cur], nid)]
  /\ UNCHANGED <<cl, kd, cc, closing, tr, low, intr, inh, ncid, ntr, st>>
  /\ UNCHANGED <<cur, del, syscr, abSlot, wk>>
  /\ UNCHANGED <<vvars, pvars, gvars>>

\* the first snapshot of the transaction (mvcctable::build_mvcc_info keeps a valid lowest visible MVCCID until
\* log_complete): inh records that it is the MVCCID of another active transaction
Read(i) ==
  /\ "read" \in EnvOn
  /\ Active(i) /\ low[i] = 0 /\ ~closing[i] /\ st[i] = "act"
  /\ low' = [low EXCEPT ![i] = LowestActive]
  /\ inh' = [inh EXCEPT ![i] = \E j \in Idx : j # i /\ Active(j) /\ own[j] # 0 /\ own[j] = LowestActive]
  /\ UNCHANGED <<cl, kd, cc, closing, tr, own, hd, intr, ncid, ntr, st, hs, nhs>>
  /\ UNCHANGED <<lvars, vvars, pvars, gvars>>

(* An interrupted transaction, or the one of a connection that is shut down, rolls back: tdes->state is not
   TRAN_ACTIVE any more, and it keeps its first log record, its MVCCID and its snapshot until log_complete. *)
RbStart(i) ==
  /\ Active(i) /\ st[i] = "act" /\ (intr[i] \/ closing[i])
  /\ st' = [st EXCEPT ![i] = "rbk"]
  /\ UNCHANGED <<cl, kd, cc, closing, tr, own, low, hd, intr, inh, ncid, ntr, hs, nhs>>
  /\ UNCHANGED <<lvars, vvars, pvars, gvars>>

\* 2PC prepare: the transaction is not TRAN_ACTIVE any more and waits for its coordinator
Prep(i) ==
  /\ "prep" \in EnvOn
  /\ Active(i) /\ st[i] = "act" /\ kd[i] = "ord" /\ ~closing[i]
  /\ st' = [st EXCEPT ![i] = "prep"]
  /\ UNCHANGED <<cl, kd, cc, closing, tr, own, low, hd, intr, inh, ncid, ntr, hs, nhs>>
  /\ UNCHANGED <<lvars, vvars, pvars, gvars>>

\* commit, or the end of a rollback (log_complete gives the client a new trid at once)
End(i) ==
  /\ (("end" \in EnvOn /\ st[i] # "rbk") \/ st[i] = "rbk")
  /\ Active(i) /\ ntr <= MaxTr /\ ~closing[i]
  /\ own' = [own EXCEPT ![i] = 0] /\ low' = [low EXCEPT ![i] = 0] /\ hd' = [hd EXCEPT ![i] = 0]
  /\ inh' = [inh EXCEPT ![i] = FALSE] /\ intr' = [intr EXCEPT ![i] = FALSE]
  /\ tr' = [tr EXCEPT ![i] = ntr] /\ ntr' = ntr + 1 /\ st' = [st EXCEPT ![i] = "act"] /\ hs' = [hs EXCEPT ![i] = 0]
  /\ UNCHANGED <<cl, kd, cc, closing, ncid, nhs>>
  /\ UNCHANGED <<lvars, vvars, pvars, gvars>>

\* the client leaves (a closed connection aborts its transaction: rolled back first), and the index is free
\* (logtb_free_tran_index; a loaddb worker frees it with the session mutex held); the connection entry may keep
\* the index a while longer
Leave(i) ==
  /\ (("leave" \in EnvOn /\ st[i] # "rbk") \/ (closing[i] /\ st[i] = "rbk"))
  /\ cl[i] # 0
  /\ cl' = [cl EXCEPT ![i] = 0]
  /\ tr' = [tr EXCEPT ![i] = 0] /\ own' = [own EXCEPT ![i] = 0] /\ low' = [low EXCEPT ![i] = 0]
  /\ hd' = [hd EXCEPT ![i] = 0] /\ intr' = [intr EXCEPT ![i] = FALSE] /\ inh' = [inh EXCEPT ![i] = FALSE]
  /\ st' = [st EXCEPT ![i] = "act"] /\ hs' = [hs EXCEPT ![i] = 0]
  /\ UNCHANGED <<kd, cc, closing, ncid, ntr, nhs>>
  /\ UNCHANGED <<lvars, vvars, pvars, gvars>>

\* the connection entry of a client that has left goes away (css_free_conn); only then is the index given again
ConnClose(i) ==
  /\ cc[i] # 0 /\ cl[i] = 0
  /\ cc' = [cc EXCEPT ![i] = 0] /\ closing' = [closing EXCEPT ![i] = FALSE]
  /\ UNCHANGED <<cl, kd, tr, own, low, hd, intr, inh, ncid, ntr, st, hs, nhs>>
  /\ UNCHANGED <<lvars, vvars, pvars, gvars>>

(* The log. The load's short transactions take an MVCCID, log it in the active archive and commit (Fill);
   an archive is made (Arch, under LOG_CS); a checkpoint moves last_arv_num_for_syscrashes up to the archive of
   the oldest first log record of an active transaction (Ckpt, logpb_checkpoint under LOG_CS). *)
Fill ==
  /\ "fill" \in EnvOn
  /\ nid <= MaxId
  /\ nw' = [nw EXCEPT ![cur] = Max(nw[cur], nid)] /\ nid' = nid + 1
  /\ UNCHANGED <<cur, del, syscr, abSlot, wk>>
  /\ UNCHANGED <<cvars, vvars, pvars, gvars>>

Arch ==
  /\ "arch" \in EnvOn
  /\ cur < MaxArv /\ cur' = cur + 1
  /\ UNCHANGED <<nid, del, nw, syscr, abSlot, wk>>
  /\ UNCHANGED <<cvars, vvars, pvars, gvars>>

HeadArvs == {hd[j] : j \in {j2 \in Idx : Active(j2) /\ hd[j2] # 0}}
CkptTo == Max(syscr, IF HeadArvs = {} THEN cur ELSE SetMin(HeadArvs))
\* a checkpoint on its own schedule (checkpoint_interval)
Ckpt ==
  /\ "ckpt" \in EnvOn
  /\ syscr' = CkptTo
  /\ syscr' # syscr
  /\ UNCHANGED <<nid, cur, del, nw, abSlot, wk>>
  /\ UNCHANGED <<cvars, vvars, pvars, gvars>>

\* the checkpoint the purger woke (log_wakeup_checkpoint_daemon)
CkptW ==
  /\ wk
  /\ syscr' = CkptTo /\ wk' = FALSE
  /\ UNCHANGED <<nid, cur, del, nw, abSlot>>
  /\ UNCHANGED <<cvars, vvars, pvars, gvars>>

-----------------------------------------------------------------------------
(* Vacuum. vacuum_master_task::execute computes the oldest visible MVCCID, hands out the blocks from its cursor
   while is_cursor_entry_ready_to_vacuum, and at the first block whose newest MVCCID it cannot pass stores
   blocked_oldest_visible_mvccid and blocked_blockid under blocked_mutex (MW12); an iteration that stops for
   another reason (the job queue is full, the end of the log) stores VACUUM_NULL_LOG_BLOCKID and MVCCID_NULL under it
   (MW0). Mutant "torn": the two stores are plain and apart, the MVCCID first (MW1, MW2), and MW0 clears the block only.
   VacDone: the workers vacuum the first handed-out block and vacuum_update_keep_from_log_pageid moves on. *)
MStepAt(c, stop, ov) ==
  /\ vc' = c
  /\ IF c = stop /\ stop < cur
     THEN mpc' = (IF Mutant = "torn" THEN "w1" ELSE "w12") /\ mOv' = ov
     ELSE mpc' = "w0" /\ UNCHANGED mOv
  /\ UNCHANGED <<vf, bB, bM>>
  /\ UNCHANGED <<cvars, lvars, pvars, gvars>>

MStop == LET B == {a \in 1..MaxArv : vc <= a /\ a < cur /\ nw[a] >= OldestVisible} IN IF B = {} THEN cur ELSE SetMin(B)

\* the iteration reaches the first block it cannot pass
MStep == mpc = "idle" /\ MStepAt(MStop, MStop, OldestVisible)
\* the iteration stops early (the job queue is full): not blocked
MStepCut == "cut" \in EnvOn /\ mpc = "idle" /\ \E c \in vc..MStop : c < MStop /\ MStepAt(c, MStop, OldestVisible)

\* the head: both stores under blocked_mutex, one step
MW12 ==
  /\ mpc = "w12"
  /\ bM' = mOv /\ bB' = vc /\ mpc' = "idle"
  /\ UNCHANGED <<vf, vc, mOv>>
  /\ UNCHANGED <<cvars, lvars, pvars, gvars>>

\* Mutant "torn" (8d6d83702b): the MVCCID, then the block, two plain stores
MW1 ==
  /\ mpc = "w1"
  /\ bM' = mOv /\ mpc' = "w2"
  /\ UNCHANGED <<vf, vc, bB, mOv>>
  /\ UNCHANGED <<cvars, lvars, pvars, gvars>>

MW2 ==
  /\ mpc = "w2"
  /\ bB' = vc /\ mpc' = "idle"
  /\ UNCHANGED <<vf, vc, bM, mOv>>
  /\ UNCHANGED <<cvars, lvars, pvars, gvars>>

MW0 ==
  /\ mpc = "w0"
  /\ bB' = 0 /\ bM' = (IF Mutant = "torn" THEN bM ELSE 0) /\ mpc' = "idle"
  /\ UNCHANGED <<vf, vc, mOv>>
  /\ UNCHANGED <<cvars, lvars, pvars, gvars>>

VacDone ==
  /\ vf < vc /\ vf' = vf + 1
  /\ UNCHANGED <<vc, bB, bM, mpc, mOv>>
  /\ UNCHANGED <<cvars, lvars, pvars, gvars>>

-----------------------------------------------------------------------------
(* The archive purger: one call of logpb_remove_archive_logs_exceed_limit.
   P0   vacuum_first_pageid = vacuum_min_log_pageid_to_keep ()         (plain load of keep_from_log_pageid)
   P13  vacuum_get_blocking_mvccid (vacuum_first_pageid): blocked_blockid and blocked_oldest_visible_mvccid under
        blocked_mutex, the block compared with vacuum_first_pageid of P0
   P4   logtb_find_tran_of_oldest_mvccid + the MVCC_ID_PRECEDES drop     (TR_TABLE_CS read)
   P5   logtb_find_tran_of_smallest_lsa                                  (TR_TABLE_CS read)
   P6   the LOG_CS section: the counts, the purge
   Mutant "torn" (8d6d83702b): P1 loads the block, P2 compares it with keep_from_log_pageid loaded again, P3 loads
   the MVCCID, each a plain load. *)
\* the daemon runs once per archive made (log_wakeup_remove_log_archive_daemon); with
\* remove_log_archive_interval_in_secs > 0 (hidden parameter) it also runs on a timer ("interval")
\* logtb_istran_finished: no index has the trid
Gone(t) == \A j \in Idx : tr[j] # t
\* the slot an abort is recorded in: one per kind at the head, one for both with "oneslot" (39ec76a28f)
SlotKey(k) == IF Mutant = "oneslot" THEN "s" ELSE k
SeenGone == {k \in Slots : abSlot[k] # 0 /\ Gone(abSlot[k])}
P0 ==
  /\ pc = "idle"
  /\ (cur - del > L \/ "nogate" \in EnvOn)
  /\ (cur > ranAt \/ "interval" \in EnvOn \/ "nogate" \in EnvOn)
  /\ vfp' = vf /\ pc' = (IF Mutant = "torn" THEN "p1" ELSE "p13") /\ ranAt' = cur
  \* the aborted transaction is seen gone: the checkpoint is woken again
  /\ IF SeenGone # {} /\ Mutant # "noslot"
     THEN abSlot' = [k \in Slots |-> IF k \in SeenGone THEN 0 ELSE abSlot[k]] /\ wk' = TRUE
     ELSE UNCHANGED <<abSlot, wk>>
  /\ UNCHANGED <<rb, bm, si, sTr, sMv, ui, uTr, uHd, js, ju, slot, nmC, nmA, res, hitOk, hitW, rT, rN, lft>>
  /\ UNCHANGED <<cvars, nid, cur, del, nw, syscr, vvars, gvars>>

\* "blk" (trace only): two blocks of one archive differ, so the code skips although the model sees one archive
P13Go ==
  /\ pc = "p13"
  /\ bB # 0 /\ (bB = vfp \/ Mutant = "nokeep")
  /\ rb' = bB /\ bm' = bM /\ pc' = "p4"
  /\ UNCHANGED <<vfp, si, sTr, sMv, ui, uTr, uHd, js, ju, slot, nmC, nmA, res, hitOk, hitW, rT, rN, ranAt, lft>>
  /\ UNCHANGED <<cvars, lvars, vvars, gvars>>

P13Skip ==
  /\ pc = "p13"
  /\ (bB = 0 \/ (bB # vfp /\ Mutant # "nokeep") \/ "blk" \in EnvOn)
  /\ rb' = bB /\ bm' = 0 /\ pc' = "p4"
  /\ lagSkip' = (lagSkip \/ (bB # 0 /\ bB # vfp))
  /\ UNCHANGED <<vfp, si, sTr, sMv, ui, uTr, uHd, js, ju, slot, nmC, nmA, res, hitOk, hitW, rT, rN, ranAt, lft>>
  /\ UNCHANGED <<cvars, lvars, vvars>>
  /\ UNCHANGED <<lastN, lastK, noted, ab, abK, precDrop, badHolder, badNew, badConn, badKind, bad1435, silent,
                 badReader, badOrder, badOne, badTie, badMax, dup, abHd, slotLost>>

\* Mutant "torn": three plain loads
P1 ==
  /\ pc = "p1"
  /\ rb' = bB /\ pc' = "p2"
  /\ UNCHANGED <<vfp, bm, si, sTr, sMv, ui, uTr, uHd, js, ju, slot, nmC, nmA, res, hitOk, hitW, rT, rN, ranAt, lft>>
  /\ UNCHANGED <<cvars, lvars, vvars, gvars>>

P2Go ==
  /\ pc = "p2"
  /\ rb # 0 /\ rb = vf /\ pc' = "p3"
  /\ UNCHANGED <<vfp, rb, bm, si, sTr, sMv, ui, uTr, uHd, js, ju, slot, nmC, nmA, res, hitOk, hitW, rT, rN, ranAt, lft>>
  /\ UNCHANGED <<cvars, lvars, vvars, gvars>>

P2Skip ==
  /\ pc = "p2"
  /\ (rb = 0 \/ rb # vf)
  /\ lagSkip' = (lagSkip \/ (rb # 0 /\ rb # vf))
  /\ bm' = 0 /\ pc' = "p4"
  /\ UNCHANGED <<vfp, rb, si, sTr, sMv, ui, uTr, uHd, js, ju, slot, nmC, nmA, res, hitOk, hitW, rT, rN, ranAt, lft>>
  /\ UNCHANGED <<cvars, lvars, vvars>>
  /\ UNCHANGED <<lastN, lastK, noted, ab, abK, precDrop, badHolder, badNew, badConn, badKind, bad1435, silent,
                 badReader, badOrder, badOne, badTie, badMax, dup, abHd, slotLost>>

P3 ==
  /\ pc = "p3"
  /\ bm' = bM /\ pc' = "p4"
  /\ UNCHANGED <<vfp, rb, si, sTr, sMv, ui, uTr, uHd, js, ju, slot, nmC, nmA, res, hitOk, hitW, rT, rN, ranAt, lft>>
  /\ UNCHANGED <<cvars, lvars, vvars, gvars>>

\* the scan in index order: a smaller MVCCID replaces, an equal one replaces only if it is its own MVCCID
SnapMin == SetMin({TranMv(i) : i \in Holders})
SnapTied == {i \in Holders : TranMv(i) = SnapMin}
SnapOwner == {i \in SnapTied : own[i] = SnapMin}
SnapPick == IF Holders = {} THEN 0
            ELSE IF SnapOwner # {} /\ Mutant # "notie" THEN SetMin(SnapOwner) ELSE SetMin(SnapTied)
P4 ==
  /\ pc = "p4"
  /\ IF bm = 0
     THEN si' = 0 /\ sTr' = 0 /\ sMv' = 0 /\ UNCHANGED <<precDrop, badTie>>
     ELSE LET r == SnapPick IN
          /\ IF r # 0 /\ (Mutant = "noprec" \/ ~(bm < TranMv(r)))
             THEN si' = r /\ sTr' = tr[r] /\ sMv' = TranMv(r) /\ UNCHANGED precDrop
             ELSE si' = 0 /\ sTr' = 0 /\ sMv' = 0 /\ precDrop' = (precDrop \/ r # 0)
          /\ badTie' = (badTie \/ (r # 0 /\ SnapOwner # {} /\ own[r] # SnapMin))
  /\ pc' = "p5"
  /\ UNCHANGED <<vfp, rb, bm, ui, uTr, uHd, js, ju, slot, nmC, nmA, res, hitOk, hitW, rT, rN, ranAt, lft>>
  /\ UNCHANGED <<cvars, lvars, vvars>>
  /\ UNCHANGED <<lastN, lastK, noted, ab, abK, lagSkip, badHolder, badNew, badConn, badKind, bad1435, silent,
                 badReader, badOrder, badOne, badMax, dup, abHd, slotLost>>

UndoCand == {i \in Idx : Active(i) /\ hd[i] # 0}
P5 ==
  /\ pc = "p5"
  /\ IF UndoCand = {}
     THEN ui' = 0 /\ uTr' = 0 /\ uHd' = 0
     ELSE \E r \in UndoCand :
            /\ \A j \in UndoCand : hd[r] < hd[j] \/ (hd[r] = hd[j] /\ hs[r] <= hs[j])
            /\ ui' = r /\ uTr' = tr[r] /\ uHd' = hd[r]
  /\ pc' = "p6"
  /\ UNCHANGED <<vfp, rb, bm, si, sTr, sMv, js, ju, slot, nmC, nmA, res, hitOk, hitW, rT, rN, ranAt, lft>>
  /\ UNCHANGED <<cvars, lvars, vvars, gvars>>

Over == cur - del > L
WantedP == cur - L
NS == IF Over /\ si # 0 /\ vfp < cur /\ vfp < WantedP THEN WantedP - vfp ELSE 0
NU == IF Over /\ ui # 0 /\ uHd < cur /\ uHd < WantedP THEN WantedP - uHd ELSE 0
SameTran == si # 0 /\ ui # 0 /\ sTr = uTr
DelAfter == LET vclamp == IF vfp < cur THEN vfp ELSE WantedP
                last == Min(Min(WantedP, syscr), vclamp)
            IN IF Over /\ last > del THEN last ELSE del

P6 ==
  /\ pc = "p6"
  /\ LET thr == IF Mutant = "one" THEN 0 ELSE 1
         big == IF Mutant = "nomax" THEN NS ELSE Max(NS, NU)
     IN /\ del' = DelAfter
        /\ IF Mutant = "base"
           THEN js' = NoJob /\ ju' = NoJob
           ELSE IF SameTran
           THEN /\ js' = IF big > thr
                         THEN [on |-> TRUE, i |-> si, t |-> sTr, n |-> big, k |-> IF NS >= NU THEN "s" ELSE "u"]
                         ELSE NoJob
                /\ ju' = NoJob
           ELSE /\ js' = IF NS > thr THEN [on |-> TRUE, i |-> si, t |-> sTr, n |-> NS, k |-> "s"] ELSE NoJob
                /\ ju' = IF NU > thr THEN [on |-> TRUE, i |-> ui, t |-> uTr, n |-> NU, k |-> "u"] ELSE NoJob
        /\ badMax' = (badMax \/ (SameTran /\ big < Max(NS, NU)))
  \* num_arv_left: the archives on disk once these are removed
  /\ lft' = cur - DelAfter
  /\ pc' = "r1" /\ slot' = "s"
  /\ UNCHANGED <<vfp, rb, bm, si, sTr, sMv, ui, uTr, uHd, nmC, nmA, res, hitOk, hitW, rT, rN, ranAt>>
  /\ UNCHANGED <<cvars, nid, cur, nw, syscr, abSlot, wk, vvars>>
  /\ UNCHANGED <<lastN, lastK, noted, ab, abK, precDrop, lagSkip, badHolder, badNew, badConn, badKind, bad1435, silent,
                 badReader, badOrder, badOne, badTie, dup, abHd, slotLost>>

(* P6Early (b0ce08a153, "nocopy"): force_remove_log_archives = no and logwr_get_min_copied_fpageid () finds no log
   copier (or logpb_get_archive_number finds no archive for its page): num_arv_left read under LOG_CS, LOG_CS_EXIT,
   -1436 if the archives take more than the limit, return. Nothing is removed and nobody is named. *)
P6Early ==
  /\ pc = "p6"
  /\ "nocopy" \in EnvOn
  /\ js' = NoJob /\ ju' = NoJob /\ lft' = cur - del
  /\ pc' = "end" /\ slot' = "s"
  /\ UNCHANGED <<vfp, rb, bm, si, sTr, sMv, ui, uTr, uHd, nmC, nmA, res, hitOk, hitW, rT, rN, ranAt>>
  /\ UNCHANGED <<cvars, lvars, vvars, gvars>>

(* logpb_report_tran_holding_archives, once per job: the merged job of one transaction, or the snapshot job then
   the undo job.
   R1  logtb_get_client_of_tran_holding_archives  (TR_TABLE_CS read: trid check, copy of the client, can_abort),
       then the notification (-1433/-1434) unless the same trid and count were the last of this kind
   R3  logtb_abort_tran_holding_archives: limit, can_abort, then under TR_TABLE_CS read mode the tdes->trid and
       tdes->client_id check and logtb_set_tran_index_interrupt (tran_index): one step, since a client that leaves
       the index (logtb_free_tran_index) and one that takes it (logtb_assign_tran_index) need TR_TABLE_CS in write mode
   R5  css_shutdown_conn_by_tran_index_and_client_id (active connection anchor, exclusive); if it shut nothing down,
       cubload::worker_manager_interrupt_session_of_tran (tran_index, trid) (below); -1435 if either holds
   Mutant "unlocked34" (8d6d83702b): R3 checks with no lock, R4 interrupts in a later step.
   Mutant "noworker" (8d6d83702b): -1435 only if the shutdown shut a connection down. *)
Job == IF slot = "s" THEN js ELSE ju
JobDone == IF slot = "s" THEN pc' = "r1" /\ slot' = "u" ELSE pc' = "end" /\ slot' = "s"

(* R1+R2: the copy under TR_TABLE_CS, then the notification, which reads only what R1 copied and the
   reporter's own static memory: one step. *)
\* @type: ({ on: Bool, i: Int, t: Int, n: Int, k: Str }) => Bool;
Note(j) ==
  IF rT[j.k] # j.t \/ rN[j.k] # j.n \/ Mutant = "nodedup"
  THEN /\ rT' = [rT EXCEPT ![j.k] = j.t] /\ rN' = [rN EXCEPT ![j.k] = j.n]
       /\ dup' = (dup \/ (lastN[j.t] = j.n /\ lastK[j.t] = j.k))
       /\ lastN' = [lastN EXCEPT ![j.t] = j.n] /\ lastK' = [lastK EXCEPT ![j.t] = j.k]
       /\ badOne' = (badOne \/ j.n <= 1)
       /\ noted' = noted \cup {j.t}
  ELSE UNCHANGED <<rT, rN, dup, lastN, lastK, badOne, noted>>

R1 ==
  /\ pc = "r1"
  /\ IF Job.on /\ tr[Job.i] = Job.t
     THEN /\ nmC' = cl[Job.i]
          /\ nmA' = ((kd[Job.i] \notin NoAbortKinds /\ st[Job.i] = "act") \/ Mutant = "nogate")
          /\ Note(Job)
          /\ pc' = "r3" /\ UNCHANGED slot
     ELSE JobDone /\ UNCHANGED <<nmC, nmA, rT, rN, dup, lastN, lastK, badOne, noted>>
  /\ UNCHANGED <<vfp, rb, bm, si, sTr, sMv, ui, uTr, uHd, js, ju, res, hitOk, hitW, ranAt, lft>>
  /\ UNCHANGED <<cvars, lvars, vvars>>
  /\ UNCHANGED <<ab, abK, precDrop, lagSkip, badHolder, badNew, badConn, badKind, bad1435, silent, badReader, badOrder,
                 badTie, badMax, abHd, slotLost>>

\* a session that only read, whose snapshot starts at the MVCCID of a write transaction open at the time
PureReader(i) == tr[i] # 0 /\ own[i] = 0 /\ hd[i] = 0 /\ inh[i]

\* the interrupt of R4 with its ghosts
Interrupt(i) ==
  /\ intr' = IF tr[i] # 0 THEN [intr EXCEPT ![i] = TRUE] ELSE intr
  /\ hitOk' = (tr[i] = Job.t)
  /\ hitW' = (tr[i] = Job.t /\ kd[i] = "work")
  /\ badNew' = (badNew \/ (tr[i] # 0 /\ cl[i] # nmC))
  /\ badHolder' = (badHolder \/ (tr[i] = Job.t /\ ~(Held(i) > 1 /\ cur - del > Lim)))
  /\ badKind' = (badKind \/ (tr[i] # 0 /\ (kd[i] \in {"repl", "prep", "util"} \/ st[i] = "prep")))
  /\ abHd' = IF tr[i] = Job.t THEN [abHd EXCEPT ![Job.t] = hd[i]] ELSE abHd
  /\ badReader' = (badReader \/ (PureReader(i) /\ Job.k = "s"))
  /\ badOrder' = (badOrder \/ (PureReader(i) /\ Job.k = "s" /\ \E j \in Idx : j # i /\ Active(j) /\ own[j] = low[i]))

\* @type: ({ on: Bool, i: Int, t: Int, n: Int, k: Str }) => Bool;
AbortOk(j) == (Mutant = "nolim" \/ (Lim > 0 /\ lft > Lim)) /\ nmA /\ nmC # 0
              /\ (Mutant = "norecheck" \/ (tr[j.i] = j.t /\ cl[j.i] = nmC /\ (st[j.i] = "act" \/ Mutant = "nostate")))

R3 ==
  /\ pc = "r3"
  /\ IF AbortOk(Job)
     THEN IF Mutant = "unlocked34"
          THEN pc' = "r4" /\ UNCHANGED <<slot, intr, hitOk, hitW, badNew, badHolder, badKind, badReader, badOrder, abHd>>
          ELSE Interrupt(Job.i) /\ pc' = "r5" /\ UNCHANGED slot
     ELSE JobDone /\ UNCHANGED <<intr, hitOk, hitW, badNew, badHolder, badKind, badReader, badOrder, abHd>>
  /\ UNCHANGED <<vfp, rb, bm, si, sTr, sMv, ui, uTr, uHd, js, ju, nmC, nmA, res, rT, rN, ranAt, lft>>
  /\ UNCHANGED <<cl, kd, cc, closing, tr, own, low, hd, inh, ncid, ntr, st, hs, nhs>>
  /\ UNCHANGED <<lvars, vvars>>
  /\ UNCHANGED <<lastN, lastK, noted, ab, abK, precDrop, lagSkip, badConn, bad1435, silent, badOne, badTie, badMax, dup,
                 slotLost>>

R4 ==
  /\ pc = "r4"
  /\ Interrupt(Job.i)
  /\ pc' = "r5"
  /\ UNCHANGED <<vfp, rb, bm, si, sTr, sMv, ui, uTr, uHd, js, ju, slot, nmC, nmA, res, rT, rN, ranAt, lft>>
  /\ UNCHANGED <<cl, kd, cc, closing, tr, own, low, hd, inh, ncid, ntr, st, hs, nhs>>
  /\ UNCHANGED <<lvars, vvars>>
  /\ UNCHANGED <<lastN, lastK, noted, ab, abK, precDrop, lagSkip, badConn, bad1435, silent, badOne, badTie, badMax, dup,
                 slotLost>>

(* R5: the shutdown under the active connection anchor, without waiting for the connection to close; when it shut
   nothing down, cubload::worker_manager_interrupt_session_of_tran (tran_index, trid), with no transaction table
   lock: under g_wp_mutex and each session's m_mutex, the session whose m_tran_indexes holds the index, while
   all_tdes[tran_index]->trid is still the trid R1 copied (b0ce08a153), has every worker index interrupted and is
   failed. A worker frees its index and leaves m_tran_indexes under m_mutex in one
   step (Leave). -1435 if the shutdown or the lookup holds. The abort records the trid in the slot and wakes the
   checkpoint.
   Mutant "noworker": no session lookup. Mutant "nosesstrid" (39ec76a28f): the lookup does not check the trid. *)
\* the loaddb session whose worker is at index i now (its client id), 0 if none
SessAt(i) == IF kd[i] = "work" /\ cl[i] # 0 /\ (Mutant = "nosesstrid" \/ tr[i] = Job.t) THEN cl[i] ELSE 0
Emit1435(shut, worker, delivered) ==
  LET emit == Mutant # "noemit" /\ (shut \/ Mutant = "always1435" \/ worker) IN
  IF emit
  THEN /\ bad1435' = (bad1435 \/ ~delivered)
       /\ ab' = ab \cup {Job.t} /\ abK' = abK \cup {Job.k}
       /\ abSlot' = [abSlot EXCEPT ![SlotKey(Job.k)] = Job.t] /\ wk' = TRUE
       \* the slot drops an earlier aborted transaction that is still rolling back its log
       /\ slotLost' = (slotLost \/ (abSlot[SlotKey(Job.k)] \notin {0, Job.t}
                                    /\ \E j \in Idx : tr[j] = abSlot[SlotKey(Job.k)] /\ hd[j] # 0))
       /\ UNCHANGED silent
  ELSE \* C6 narrowed (P41): a transaction that ended, or whose client left, before R5 gets no -1435
       /\ silent' = (silent \/ (hitOk /\ Job.t \notin ab /\ tr[Job.i] = Job.t))
       /\ UNCHANGED <<bad1435, ab, abK, abSlot, wk, slotLost>>

R5 ==
  /\ pc = "r5"
  /\ LET i == Job.i
         shut == cc[i] # 0 /\ (cc[i] = nmC \/ Mutant = "nocid") /\ ~closing[i]
         s == SessAt(i)
         found == ~shut /\ Mutant # "noworker" /\ s # 0
     IN /\ IF shut
           THEN /\ closing' = [closing EXCEPT ![i] = TRUE]
                /\ badConn' = (badConn \/ cc[i] # nmC)
           ELSE UNCHANGED <<closing, badConn>>
        /\ IF found
           THEN /\ intr' = [j \in Idx |-> IF kd[j] = "work" /\ cl[j] = s /\ tr[j] # 0 THEN TRUE ELSE intr[j]]
                /\ badNew' = (badNew \/ s # nmC)
           ELSE UNCHANGED <<intr, badNew>>
        /\ Emit1435(shut, found, shut \/ hitW)
  /\ JobDone
  /\ UNCHANGED <<vfp, rb, bm, si, sTr, sMv, ui, uTr, uHd, js, ju, nmC, nmA, res, hitOk, hitW, rT, rN, ranAt, lft>>
  /\ UNCHANGED <<cl, kd, cc, tr, own, low, hd, inh, ncid, ntr, st, hs, nhs>>
  /\ UNCHANGED <<nid, cur, del, nw, syscr, vvars>>
  /\ UNCHANGED <<lastN, lastK, noted, precDrop, lagSkip, badHolder, badKind, badReader, badOrder, badOne, badTie, badMax, dup,
                 abHd>>

\* the call returns: its locals are gone
PEnd ==
  /\ pc = "end"
  /\ pc' = "idle"
  /\ vfp' = 0 /\ rb' = 0 /\ bm' = 0 /\ si' = 0 /\ sTr' = 0 /\ sMv' = 0 /\ ui' = 0 /\ uTr' = 0 /\ uHd' = 0
  /\ js' = NoJob /\ ju' = NoJob /\ nmC' = 0 /\ nmA' = FALSE /\ res' = FALSE /\ hitOk' = FALSE /\ hitW' = FALSE
  /\ lft' = 0
  /\ UNCHANGED <<slot, rT, rN, ranAt>>
  /\ UNCHANGED <<cvars, lvars, vvars, gvars>>

Purger == P0 \/ P13Go \/ P13Skip \/ P1 \/ P2Go \/ P2Skip \/ P3 \/ P4 \/ P5 \/ P6 \/ P6Early \/ R1 \/ R3 \/ R4 \/ R5 \/ PEnd
Master == MStep \/ MStepCut \/ MW12 \/ MW1 \/ MW2 \/ MW0
Client(i) == Arrive(i) \/ LogRec(i) \/ Write(i) \/ Read(i) \/ RbStart(i) \/ Prep(i) \/ End(i) \/ Leave(i) \/ ConnClose(i)
Env == Fill \/ Arch \/ Ckpt \/ CkptW \/ VacDone \/ \E i \in Idx : Client(i)

Next == Purger \/ Master \/ Env

\* liveness only: the purger and the vacuum master run, the workers finish handed-out blocks, an interrupted
\* transaction rolls back to its end, a client whose connection is shut down leaves, and a woken checkpoint runs.
\* The other clients, the load, archives and the scheduled checkpoints get no fairness.
Spec == Init /\ [][Next]_vars /\ WF_vars(Purger) /\ SF_vars(P13Go \/ P2Go) /\ WF_vars(MStep \/ MW12 \/ MW1 \/ MW2 \/ MW0)
                /\ WF_vars(VacDone) /\ WF_vars(CkptW)
                /\ \A i \in Idx : /\ WF_vars(RbStart(i)) /\ WF_vars(st[i] = "rbk" /\ End(i))
                                  /\ WF_vars(closing[i] /\ Leave(i))

-----------------------------------------------------------------------------
TypeOK ==
  /\ \A i \in Idx : cl[i] \in 0..MaxCid /\ cc[i] \in 0..MaxCid /\ tr[i] \in 0..MaxTr
                    /\ own[i] \in 0..MaxId /\ low[i] \in 0..(MaxId + 1) /\ hd[i] \in 0..MaxArv
                    /\ kd[i] \in {"ord", "work", "repl", "prep", "util"} /\ st[i] \in {"act", "prep", "rbk"}
                    /\ hs[i] \in 0..(MaxTr + 1)
  /\ ncid \in 1..(MaxCid + 1) /\ ntr \in 1..(MaxTr + 1) /\ nid \in 1..(MaxId + 1) /\ nhs \in 1..(MaxTr + 1)
  /\ cur \in 1..MaxArv /\ del \in 1..MaxArv /\ syscr \in 1..MaxArv
  /\ vf \in 1..MaxArv /\ vc \in 1..MaxArv /\ bB \in 0..MaxArv /\ bM \in 0..(MaxId + 1)
  /\ pc \in {"idle", "p13", "p1", "p2", "p3", "p4", "p5", "p6", "r1", "r3", "r4", "r5", "end"}
  /\ mpc \in {"idle", "w0", "w12", "w1", "w2"} /\ mOv \in 0..(MaxId + 1) /\ ranAt \in 0..MaxArv /\ ranAt <= cur
  /\ slot \in Slots
  /\ vfp \in 0..MaxArv /\ rb \in 0..MaxArv /\ bm \in 0..(MaxId + 1) /\ uHd \in 0..MaxArv
  /\ si \in 0..N /\ ui \in 0..N /\ sTr \in 0..MaxTr /\ uTr \in 0..MaxTr /\ sMv \in 0..(MaxId + 1)
  /\ nmC \in 0..MaxCid
  /\ \A k \in Slots : abSlot[k] \in 0..MaxTr
  /\ wk \in BOOLEAN /\ lft \in 0..MaxArv /\ \A t \in 1..MaxTr : abHd[t] \in 0..MaxArv /\ slotLost \in BOOLEAN

\* C1: the purger interrupts a transaction only while it keeps two or more archives and the archives on disk are more
\* than the limit
AbortOnlyHolder == ~badHolder
\* C2: with the limit at 0 nothing is interrupted
NoAbortWithoutLimit == Lim = 0 => \A i \in Idx : ~intr[i]
\* C3: the interrupt and the shutdown reach only the client that was seen at the index
NewcomerSafe == ~badNew
ConnOfSeenClient == ~badConn
\* C4: -1435 only when the connection of the client that was seen is shut down (a), and every transaction the
\* purger interrupts gets it (b)
Notice1435OnlyIfAborted == ~bad1435
\* C6 (narrowed, review session judgment P41): a loaddb worker only while its session's connection is open
AbortIsNoticed == ~silent
\* C5: a replication client, an administration utility or a prepared transaction is never interrupted
NoReplOrPrepared == ~badKind
\* C6: a session that took its snapshot while an older write transaction was open is not aborted
ReaderStays == ~badReader
\* C6r (what the head does): such a session is aborted only once that write transaction is gone
ReaderAfterWriter == ~badOrder
\* C10 (narrowed, review session judgment P41): the same kind of notice comes again only when the count changes
NoDupNotice == ~dup
\* C8: when transactions share the oldest MVCCID, its owner is named
OwnerNamed == ~badTie
\* C9: a transaction holding archives both ways is judged by the larger count
LargerCount == ~badMax
\* C10: one archive is never named
NotOne == ~badOne

\* C0 (liveness): the transaction that keeps the most archives, two or more, is named unless that changes
HoldsMost(t) == \E i \in Idx : tr[i] = t /\ Active(i) /\ Held(i) >= 2
                                /\ \A j \in Idx : (j # i /\ Active(j)) => Held(j) < Held(i)
Named == \A t \in 1..MaxTr : HoldsMost(t) ~> (t \in noted \/ ~HoldsMost(t))

\* C15 (liveness): once a transaction the purger aborted has ended, a checkpoint lets its rollback log go (unless
\* another transaction still needs it), with no scheduled checkpoint
Released(t) == abHd[t] = 0 \/ syscr > abHd[t] \/ \E j \in Idx : Active(j) /\ hd[j] # 0 /\ hd[j] <= abHd[t]
AbortReleased == \A t \in 1..MaxTr : (t \in ab /\ Gone(t)) ~> Released(t)

\* C15s (safety form of C15): the slot never drops an aborted transaction that still rolls back its log
SlotKeepsUndo == ~slotLost

\* witnesses
NotAbortSnap == "s" \notin abK
NotAbortUndo == "u" \notin abK
NotPrecDrop == ~precDrop
NotLagSkip == ~lagSkip
NotNoted == noted = {}

\* inductive invariant: well-formedness plus the claims that hold at the head
JobShape == \A j \in {js, ju} : j.on => (j.i \in Idx /\ j.t \in 1..MaxTr /\ j.n >= 2 /\ j.k \in Slots)
CursorOrder == vf <= vc /\ vc <= cur /\ del <= vf /\ del <= syscr
HeadsKept == \A i \in Idx : hd[i] # 0 => (syscr <= hd[i] /\ hd[i] <= cur)
SyscrBelowCur == syscr <= cur
VfpBelowVf == vfp <= vf
FinderShape == /\ (si # 0 => (sTr # 0 /\ sMv # 0)) /\ (ui # 0 => (uTr # 0 /\ uHd # 0 /\ uHd <= cur))
FreeIndexReset == \A i \in Idx : cl[i] = 0 => (tr[i] = 0 /\ own[i] = 0 /\ low[i] = 0 /\ hd[i] = 0
                                                /\ ~intr[i] /\ ~inh[i] /\ st[i] = "act" /\ hs[i] = 0)
ClosingHasConn == \A i \in Idx : closing[i] => cc[i] # 0
PhaseJob == pc \in {"r3", "r4", "r5"} => (Job.on /\ Job.i \in Idx /\ Job.t \in 1..MaxTr)
AbortPhase == pc \in {"r4", "r5"} => (nmA /\ nmC # 0)
\* R1 copied the client of the job's transaction; a transaction keeps its client
SeenClient == pc \in {"r3", "r4", "r5"} => (tr[Job.i] = Job.t => cl[Job.i] = nmC)
HitWorkerShape == hitW => hitOk
\* trids only grow at an index, and the seen client's id was given before the next one
\* the head never takes the 8d6d83702b steps (mutants torn and unlocked34)
HeadPhases == pc \notin {"p1", "p2", "p3", "r4"} /\ mpc \notin {"w1", "w2"}
JobTridOrder == pc \in {"r3", "r4", "r5"} => (Job.t < ntr /\ nmC < ncid /\ (tr[Job.i] # 0 => tr[Job.i] >= Job.t))
\* a client id stays at its index: after the interrupt, another index holds a connection of the seen client only when
\* the job was a loaddb worker (the connection is its session's)
SeenConnPlace == pc = "r5" => \A j \in Idx : (j # Job.i /\ nmC # 0 /\ cc[j] = nmC) => hitW
KindsAllowed == \A i \in Idx : cl[i] # 0 => kd[i] \in Kinds
\* a worker shares the client id of the session it works for; every other client id is one connection's
UniqueClients == \A i, j \in Idx : (i # j /\ cl[i] # 0 /\ kd[i] # "work" /\ kd[j] # "work") => (cl[i] # cl[j] /\ cl[i] # cc[j])
RegisteredHasTrid == \A i \in Idx : (cl[i] # 0) = (tr[i] # 0)
ConnShape == \A i \in Idx : cl[i] # 0 => (cc[i] = IF kd[i] = "work" THEN 0 ELSE cl[i])
\* a worker never has a connection of its own, and a connection entry belongs to one index
WorkerNoConn == \A i \in Idx : kd[i] = "work" => cc[i] = 0
ConnUnique == \A i, j \in Idx : (i # j /\ cc[i] # 0) => cc[i] # cc[j]
NoTwoOwners == \A i, j \in Idx : (i # j /\ own[i] # 0) => own[i] # own[j]
IdsBelowNext == \A i \in Idx : own[i] < nid /\ low[i] <= nid /\ cl[i] < ncid /\ cc[i] < ncid /\ tr[i] < ntr

\* the domains and ranges Apalache's IndInit leaves open (Gen)
DomOK ==
  /\ DOMAIN cl = Idx /\ DOMAIN kd = Idx /\ DOMAIN cc = Idx /\ DOMAIN closing = Idx /\ DOMAIN tr = Idx
  /\ DOMAIN own = Idx /\ DOMAIN low = Idx /\ DOMAIN hd = Idx /\ DOMAIN intr = Idx /\ DOMAIN inh = Idx
  /\ DOMAIN st = Idx /\ DOMAIN hs = Idx /\ DOMAIN abSlot = Slots /\ DOMAIN abHd = 1..MaxTr
  /\ DOMAIN nw = 1..MaxArv /\ \A a \in 1..MaxArv : nw[a] \in 0..(MaxId + 1)
  /\ DOMAIN rT = Slots /\ DOMAIN rN = Slots /\ \A k \in Slots : rT[k] \in 0..MaxTr /\ rN[k] \in 0..MaxArv
  /\ DOMAIN lastN = 1..MaxTr /\ \A t \in 1..MaxTr : lastN[t] \in 0..MaxArv
  /\ DOMAIN lastK = 1..MaxTr /\ \A t \in 1..MaxTr : lastK[t] \in Slots
  /\ \A j \in {js, ju} : j.i \in 0..N /\ j.t \in 0..MaxTr /\ j.n \in 0..MaxArv /\ j.k \in Slots

IndInv ==
  /\ DomOK
  /\ TypeOK
  /\ JobShape
  /\ CursorOrder
  /\ HeadsKept
  /\ SyscrBelowCur
  /\ VfpBelowVf
  /\ FinderShape
  /\ FreeIndexReset
  /\ ClosingHasConn
  /\ PhaseJob
  /\ AbortPhase
  /\ SeenClient
  /\ HitWorkerShape
  /\ HeadPhases
  /\ JobTridOrder
  /\ SeenConnPlace
  /\ KindsAllowed
  /\ UniqueClients
  /\ RegisteredHasTrid
  /\ ConnShape
  /\ WorkerNoConn
  /\ ConnUnique
  /\ NoTwoOwners
  /\ IdsBelowNext
  /\ ConnOfSeenClient
  /\ Notice1435OnlyIfAborted
  /\ NoReplOrPrepared
  /\ OwnerNamed
  /\ LargerCount
  /\ NotOne

\* Apalache: the role sets and ranges fixed as in ArchiveHold.cfg; the inductive check starts from every IndInv state
CInit ==
  /\ N = 2 /\ Kinds = {"ord"} /\ L = 0 /\ Lim = 1 /\ MaxArv = 3 /\ MaxId = 1 /\ MaxCid = 2 /\ MaxTr = 3
  /\ Mutant = "none"
  /\ EnvOn = {"arrive", "leave", "log", "write", "read", "end", "arch", "ckpt", "nocopy"}
=============================================================================
