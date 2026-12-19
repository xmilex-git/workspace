--------------------------- MODULE RevokeRecompile ---------------------------
(* CBRD-27430 A6 (CBRD-28724 auth epoch + CBRD-28482 stmt cache):
   In the folded server, au_revoke_class updates the grantee's authorization
   instance and calls logtb_mark_auth_modified (no sm_touch_class, no SCH_M
   on table t). At commit, log_publish_commit calls logtb_complete_mvcc and
   then logtb_move_auth_epoch_on_commit.

   Each grantee session keeps its Au_cache entries across commits together
   with kept_epoch (authenticate_cache.cpp), and keeps compiled statements in
   its per-session stmt_cache keyed by auth_version (db_stmt_cache.cpp).
   On a new transaction's first statement (or after reset_version moves),
   still_holds calls lock_classes -> locator_find_lockhint_class_oids, which
   sets tm_Tran_auth_epoch from logtb_get_auth_epoch_of_view (snapshot's
   snapshot_auth_epoch if valid, else current logtb_Auth_epoch). check_kept
   then retains Au_cache only when kept_epoch /= 0 /\ kept_epoch = tranEpoch.

   Constants:
     NS        grantee sessions
     MaxStmt   statements per grantee session
     AllowRR   whether a transaction may run under REPEATABLE READ
     Mutant    "none" | "epoch-before-mvcc" | "build-before-epoch-read"
               | "current-epoch-not-snapshot" | "no-epoch-move"
               | "no-version-bump" | "no-lockhint-epoch" *)
EXTENDS Naturals

CONSTANTS NS, MaxStmt, AllowRR, Mutant, TrackWitness

\* apalache-type: NS Int
\* apalache-type: MaxStmt Int
\* apalache-type: AllowRR Bool
\* apalache-type: Mutant Str
\* apalache-type: TrackWitness Bool
\* apalache-type: rev Str
\* apalache-type: mvccVisible Bool
\* apalache-type: authEpoch Int
\* apalache-type: pc Int -> Str
\* apalache-type: iso Int -> Str
\* apalache-type: sLock Int -> Bool
\* apalache-type: pendingSnapEpoch Int -> Int
\* apalache-type: snap Int -> Str
\* apalache-type: snapEpoch Int -> Int
\* apalache-type: tranEpoch Int -> Int
\* apalache-type: auc Int -> Str
\* apalache-type: keptEpoch Int -> Int
\* apalache-type: checkPending Int -> Bool
\* apalache-type: hadCached Int -> Bool
\* apalache-type: resetVer Int -> Int
\* apalache-type: hasKept Int -> Bool
\* apalache-type: keptVer Int -> Int
\* apalache-type: tranAfter Int -> Bool
\* apalache-type: stmts Int -> Int
\* apalache-type: sawSameTxOk Int -> Bool
\* apalache-type: sawH1Compile Int -> Bool
\* apalache-type: bad Bool
\* apalache-type: badRecompute Bool
\* apalache-type: wRevokeOpen Bool
\* apalache-type: wSameThenRef Bool
\* apalache-type: wH1Ref Bool
\* apalache-type: wKeptReused Bool

Sess == 1..NS

ASSUME Assm ==
  /\ NS \in Nat \ {0} /\ MaxStmt \in Nat \ {0}
  /\ AllowRR \in BOOLEAN
  /\ Mutant \in {"none", "epoch-before-mvcc", "build-before-epoch-read",
                 "current-epoch-not-snapshot", "no-epoch-move",
                 "no-version-bump", "no-lockhint-epoch"}
  /\ TrackWitness \in BOOLEAN

VARIABLES rev,            \* idle, updated, mvcc, epoched, done, aborted
  mvccVisible,            \* TRUE once logtb_complete_mvcc made the REVOKE visible
  authEpoch,              \* global logtb_Auth_epoch: 1 before commit, 2 after
  pc,                     \* per-session control point
  iso,                    \* RC or RR
  sLock,                  \* holds SCH_S/IS on t (does NOT block revoker)
  pendingSnapEpoch,       \* snapshot_auth_epoch read before build_mvcc_info
  snap,                   \* none, grant, revoked
  snapEpoch,              \* snapshot_auth_epoch paired with snap
  tranEpoch,              \* client tm_Tran_auth_epoch from lockhint reply
  auc,                    \* Au_cache bits for t: none, grant, revoked
  keptEpoch,              \* Au_cache.kept_epoch (0, 1, 2)
  checkPending,           \* Au_cache.check_pending
  hadCached,              \* TRUE once session computed Au_cache and has not aborted
  resetVer,               \* Au_cache.reset_version
  hasKept,                \* stmt_cache holds a kept compilation for t
  keptVer,                \* privilege_record.auth_version
  tranAfter,              \* ghost: tx began after rev = "done"
  stmts,                  \* statements started by session
  sawSameTxOk,            \* ghost: pre-REVOKE tx succeeded after rev = "done"
  sawH1Compile,           \* ghost: RR tx with grant snapshot compiled after rev = "done"
  bad,                    \* ghost: post-REVOKE tx ran or compiled grant plan on t
  badRecompute,           \* ghost: redundant Au_cache recompute with no REVOKE
  wRevokeOpen,            \* ghost: witness revoke finished while grantee held sLock
  wSameThenRef,           \* ghost: witness same tx succeeded then next tx refused
  wH1Ref,                 \* ghost: witness RR compiled after revoke then next tx refused
  wKeptReused             \* ghost: witness tx reused kept Au_cache and stmt_cache

vars == <<rev, mvccVisible, authEpoch, pc, iso, sLock, pendingSnapEpoch, snap,
          snapEpoch, tranEpoch, auc, keptEpoch, checkPending, hadCached,
          resetVer, hasKept, keptVer, tranAfter, stmts, sawSameTxOk,
          sawH1Compile, bad, badRecompute, wRevokeOpen, wSameThenRef,
          wH1Ref, wKeptReused>>

\* @type: <<Int -> Str, Int -> Str, Int -> Bool, Int -> Int, Int -> Str, Int -> Int, Int -> Int, Int -> Str, Int -> Int, Int -> Bool, Int -> Bool, Int -> Int, Int -> Bool, Int -> Int, Int -> Bool, Int -> Int, Int -> Bool, Int -> Bool>>;
SessVars == <<pc, iso, sLock, pendingSnapEpoch, snap, snapEpoch, tranEpoch,
              auc, keptEpoch, checkPending, hadCached, resetVer, hasKept,
              keptVer, tranAfter, stmts, sawSameTxOk, sawH1Compile>>

Init ==
  /\ rev = "idle"
  /\ mvccVisible = FALSE
  /\ authEpoch = 1
  /\ pc = [s \in Sess |-> "idle"]
  /\ iso = [s \in Sess |-> "RC"]
  /\ sLock = [s \in Sess |-> FALSE]
  /\ pendingSnapEpoch = [s \in Sess |-> 0]
  /\ snap = [s \in Sess |-> "none"]
  /\ snapEpoch = [s \in Sess |-> 0]
  /\ tranEpoch = [s \in Sess |-> 0]
  /\ auc = [s \in Sess |-> "none"]
  /\ keptEpoch = [s \in Sess |-> 0]
  /\ checkPending = [s \in Sess |-> TRUE]
  /\ hadCached = [s \in Sess |-> FALSE]
  /\ resetVer = [s \in Sess |-> 0]
  /\ hasKept = [s \in Sess |-> FALSE]
  /\ keptVer = [s \in Sess |-> 0]
  /\ tranAfter = [s \in Sess |-> FALSE]
  /\ stmts = [s \in Sess |-> 0]
  /\ sawSameTxOk = [s \in Sess |-> FALSE]
  /\ sawH1Compile = [s \in Sess |-> FALSE]
  /\ bad = FALSE
  /\ badRecompute = FALSE
  /\ wRevokeOpen = FALSE
  /\ wSameThenRef = FALSE
  /\ wH1Ref = FALSE
  /\ wKeptReused = FALSE

(* ---------------- the revoker ---------------- *)

\* au_revoke_class -> heap_update_logical -> logtb_mark_auth_modified (no SCH_M touch)
RUpdate ==
  /\ rev = "idle"
  /\ rev' = "updated"
  /\ UNCHANGED <<mvccVisible, authEpoch, SessVars, bad, badRecompute,
                 wRevokeOpen, wSameThenRef, wH1Ref, wKeptReused>>

\* log_publish_commit: logtb_complete_mvcc makes the REVOKE visible to new snapshots
RCommitMvcc ==
  /\ rev = IF Mutant = "epoch-before-mvcc" THEN "epoched" ELSE "updated"
  /\ rev' = IF Mutant = "epoch-before-mvcc" THEN "done" ELSE "mvcc"
  /\ mvccVisible' = TRUE
  \* dead-ok: witness-only ghost
  /\ wRevokeOpen' = IF TrackWitness THEN (wRevokeOpen \/ (rev' = "done" /\ (\E s \in Sess : sLock[s]))) ELSE wRevokeOpen
  /\ UNCHANGED <<authEpoch, SessVars, bad, badRecompute, wSameThenRef, wH1Ref, wKeptReused>>

\* log_publish_commit: logtb_move_auth_epoch_on_commit moves logtb_Auth_epoch
RCommitEpoch ==
  /\ rev = IF Mutant = "epoch-before-mvcc" THEN "updated" ELSE "mvcc"
  /\ rev' = IF Mutant = "epoch-before-mvcc" THEN "epoched" ELSE "done"
  /\ authEpoch' = IF Mutant = "no-epoch-move" THEN authEpoch ELSE 2
  \* dead-ok: witness-only ghost
  /\ wRevokeOpen' = IF TrackWitness THEN (wRevokeOpen \/ (rev' = "done" /\ (\E s \in Sess : sLock[s]))) ELSE wRevokeOpen
  /\ UNCHANGED <<mvccVisible, SessVars, bad, badRecompute, wSameThenRef, wH1Ref, wKeptReused>>

\* REVOKE rolls back: neither mvccVisible nor authEpoch changes
RAbort ==
  /\ rev = "updated"
  /\ rev' = "aborted"
  /\ UNCHANGED <<mvccVisible, authEpoch, SessVars, bad, badRecompute,
                 wRevokeOpen, wSameThenRef, wH1Ref, wKeptReused>>

(* ---------------- a grantee session ---------------- *)

SBegin(s) ==
  /\ pc[s] = "idle" /\ stmts[s] < MaxStmt
  /\ pc' = [pc EXCEPT ![s] = "stmt"]
  /\ tranAfter' = [tranAfter EXCEPT ![s] = (rev = "done")]
  /\ \E i \in (IF AllowRR THEN {"RC", "RR"} ELSE {"RC"}) : iso' = [iso EXCEPT ![s] = i]
  /\ UNCHANGED <<rev, mvccVisible, authEpoch, sLock, pendingSnapEpoch, snap,
                 snapEpoch, tranEpoch, auc, keptEpoch, checkPending, hadCached,
                 resetVer, hasKept, keptVer, stmts, sawSameTxOk, sawH1Compile,
                 bad, badRecompute, wRevokeOpen, wSameThenRef, wH1Ref, wKeptReused>>

\* Statement start: RC invalidates snapshot. Fast-path skips lockhint/check if
\* stmt_cache holds a kept compilation matching current reset_version.
SStmt(s) ==
  /\ pc[s] = "stmt" /\ stmts[s] < MaxStmt
  /\ stmts' = [stmts EXCEPT ![s] = @ + 1]
  /\ snap' = [snap EXCEPT ![s] = IF iso[s] = "RC" THEN "none" ELSE @]
  /\ snapEpoch' = [snapEpoch EXCEPT ![s] = IF iso[s] = "RC" THEN 0 ELSE @]
  /\ \/ /\ hasKept[s] /\ keptVer[s] = resetVer[s]
        /\ pc' = [pc EXCEPT ![s] = "end"]
        /\ bad' = (bad \/ tranAfter[s])
        \* dead-ok: witness-only ghost
        /\ sawSameTxOk' = IF TrackWitness THEN [sawSameTxOk EXCEPT ![s] = @ \/ (~tranAfter[s] /\ rev = "done")] ELSE sawSameTxOk
        /\ UNCHANGED <<pendingSnapEpoch, sawH1Compile>>
     \/ /\ ~(hasKept[s] /\ keptVer[s] = resetVer[s])
        /\ pc' = [pc EXCEPT ![s] = "pre"]
        /\ UNCHANGED <<bad, sawSameTxOk, pendingSnapEpoch, sawH1Compile>>
  /\ UNCHANGED <<rev, mvccVisible, authEpoch, iso, sLock, tranEpoch, auc,
                 keptEpoch, checkPending, hadCached, resetVer, hasKept, keptVer,
                 tranAfter, badRecompute, wRevokeOpen, wSameThenRef, wH1Ref, wKeptReused>>

\* Earlier statement (RR) or another class in the same statement builds a snapshot before lockhint
SSkipOther(s) ==
  /\ pc[s] = "pre"
  /\ pc' = [pc EXCEPT ![s] = "lockhint"]
  /\ UNCHANGED <<rev, mvccVisible, authEpoch, iso, sLock, pendingSnapEpoch, snap,
                 snapEpoch, tranEpoch, auc, keptEpoch, checkPending, hadCached,
                 resetVer, hasKept, keptVer, tranAfter, stmts, sawSameTxOk,
                 sawH1Compile, bad, badRecompute, wRevokeOpen, wSameThenRef,
                 wH1Ref, wKeptReused>>

SOtherSnap1(s) ==
  /\ pc[s] = "pre" /\ snap[s] = "none"
  /\ IF Mutant = "build-before-epoch-read"
     \* dead-ok: mutant-only branch (build-before-epoch-read)
     THEN /\ snap' = [snap EXCEPT ![s] = IF mvccVisible THEN "revoked" ELSE "grant"]
          /\ UNCHANGED pendingSnapEpoch
     ELSE /\ pendingSnapEpoch' = [pendingSnapEpoch EXCEPT ![s] = authEpoch]
          /\ UNCHANGED snap
  /\ pc' = [pc EXCEPT ![s] = "osnap2"]
  /\ UNCHANGED <<rev, mvccVisible, authEpoch, iso, sLock, snapEpoch, tranEpoch,
                 auc, keptEpoch, checkPending, hadCached, resetVer, hasKept,
                 keptVer, tranAfter, stmts, sawSameTxOk, sawH1Compile,
                 bad, badRecompute, wRevokeOpen, wSameThenRef, wH1Ref, wKeptReused>>

SOtherSnap2(s) ==
  /\ pc[s] = "osnap2"
  /\ IF Mutant = "build-before-epoch-read"
     \* dead-ok: mutant-only branch (build-before-epoch-read)
     THEN /\ snapEpoch' = [snapEpoch EXCEPT ![s] = authEpoch]
          /\ UNCHANGED <<snap, pendingSnapEpoch>>
     ELSE /\ snap' = [snap EXCEPT ![s] = IF mvccVisible THEN "revoked" ELSE "grant"]
          /\ snapEpoch' = [snapEpoch EXCEPT ![s] = pendingSnapEpoch[s]]
          /\ UNCHANGED pendingSnapEpoch
  /\ pc' = [pc EXCEPT ![s] = "lockhint"]
  /\ UNCHANGED <<rev, mvccVisible, authEpoch, iso, sLock, tranEpoch, auc,
                 keptEpoch, checkPending, hadCached, resetVer, hasKept, keptVer,
                 tranAfter, stmts, sawSameTxOk, sawH1Compile,
                 bad, badRecompute, wRevokeOpen, wSameThenRef, wH1Ref, wKeptReused>>

\* locator_find_lockhint_class_oids: acquires SCH_S/IS (never waits on revoker)
\* and stores logtb_get_auth_epoch_of_view in tm_Tran_auth_epoch
SLockHint(s) ==
  /\ pc[s] = "lockhint"
  /\ sLock' = [sLock EXCEPT ![s] = TRUE]
  /\ tranEpoch' = [tranEpoch EXCEPT ![s] =
       IF Mutant = "no-lockhint-epoch" THEN 0
       ELSE IF Mutant = "current-epoch-not-snapshot" THEN authEpoch
       ELSE IF snap[s] /= "none" THEN snapEpoch[s] ELSE authEpoch]
  /\ pc' = [pc EXCEPT ![s] = "aucheck"]
  /\ UNCHANGED <<rev, mvccVisible, authEpoch, iso, pendingSnapEpoch, snap,
                 snapEpoch, auc, keptEpoch, checkPending, hadCached, resetVer,
                 hasKept, keptVer, tranAfter, stmts, sawSameTxOk, sawH1Compile,
                 bad, badRecompute, wRevokeOpen, wSameThenRef, wH1Ref, wKeptReused>>

\* authenticate_cache::check_kept + cache lookup
SAuCheck(s) ==
  /\ pc[s] = "aucheck"
  /\ LET invalidating == checkPending[s] /\ ~(keptEpoch[s] /= 0 /\ keptEpoch[s] = tranEpoch[s])
         effAuc == IF invalidating THEN "none" ELSE auc[s]
         newKeptEpoch == IF invalidating THEN tranEpoch[s] ELSE keptEpoch[s]
         reusedOk == checkPending[s] /\ hadCached[s] /\ ~invalidating /\ effAuc = "grant" /\ rev = "idle"
         recompNoRev == invalidating /\ hadCached[s] /\ rev \in {"idle", "updated", "aborted"}
     IN
     /\ checkPending' = [checkPending EXCEPT ![s] = FALSE]
     /\ keptEpoch' = [keptEpoch EXCEPT ![s] = newKeptEpoch]
     /\ auc' = [auc EXCEPT ![s] = effAuc]
     /\ IF effAuc = "grant"
        THEN /\ pc' = [pc EXCEPT ![s] = "end"]
             /\ hasKept' = [hasKept EXCEPT ![s] = TRUE]
             /\ keptVer' = [keptVer EXCEPT ![s] = resetVer[s]]
             /\ bad' = (bad \/ tranAfter[s])
             /\ badRecompute' = badRecompute
             \* dead-ok: witness-only ghost
             /\ sawSameTxOk' = IF TrackWitness THEN [sawSameTxOk EXCEPT ![s] = @ \/ (~tranAfter[s] /\ rev = "done")] ELSE sawSameTxOk
             /\ wSameThenRef' = wSameThenRef
             /\ wH1Ref' = wH1Ref
             \* dead-ok: witness-only ghost
             /\ wKeptReused' = IF TrackWitness THEN (wKeptReused \/ reusedOk) ELSE wKeptReused
        ELSE IF effAuc = "revoked"
        THEN /\ pc' = [pc EXCEPT ![s] = "end"]
             /\ hasKept' = [hasKept EXCEPT ![s] = FALSE]
             /\ UNCHANGED <<keptVer, bad, badRecompute, sawSameTxOk, wKeptReused>>
             \* dead-ok: witness-only ghost
             /\ wSameThenRef' = IF TrackWitness THEN (wSameThenRef \/ (tranAfter[s] /\ sawSameTxOk[s])) ELSE wSameThenRef
             \* dead-ok: witness-only ghost
             /\ wH1Ref' = IF TrackWitness THEN (wH1Ref \/ (tranAfter[s] /\ sawH1Compile[s])) ELSE wH1Ref
        ELSE /\ pc' = [pc EXCEPT ![s] = IF snap[s] /= "none" THEN "aucomp" ELSE "ausnap1"]
             /\ badRecompute' = (badRecompute \/ recompNoRev)
             /\ UNCHANGED <<hasKept, keptVer, bad, sawSameTxOk, wSameThenRef, wH1Ref, wKeptReused>>
  /\ UNCHANGED <<rev, mvccVisible, authEpoch, iso, sLock, pendingSnapEpoch, snap,
                 snapEpoch, tranEpoch, hadCached, resetVer, tranAfter, stmts,
                 sawH1Compile, wRevokeOpen>>

\* logtb_get_mvcc_snapshot (2 steps: read authEpoch, then build MVCC snapshot)
SAuSnap1(s) ==
  /\ pc[s] = "ausnap1"
  /\ IF Mutant = "build-before-epoch-read"
     \* dead-ok: mutant-only branch (build-before-epoch-read)
     THEN /\ snap' = [snap EXCEPT ![s] = IF mvccVisible THEN "revoked" ELSE "grant"]
          /\ UNCHANGED pendingSnapEpoch
     ELSE /\ pendingSnapEpoch' = [pendingSnapEpoch EXCEPT ![s] = authEpoch]
          /\ UNCHANGED snap
  /\ pc' = [pc EXCEPT ![s] = "ausnap2"]
  /\ UNCHANGED <<rev, mvccVisible, authEpoch, iso, sLock, snapEpoch, tranEpoch,
                 auc, keptEpoch, checkPending, hadCached, resetVer, hasKept,
                 keptVer, tranAfter, stmts, sawSameTxOk, sawH1Compile,
                 bad, badRecompute, wRevokeOpen, wSameThenRef, wH1Ref, wKeptReused>>

SAuSnap2(s) ==
  /\ pc[s] = "ausnap2"
  /\ IF Mutant = "build-before-epoch-read"
     \* dead-ok: mutant-only branch (build-before-epoch-read)
     THEN /\ snapEpoch' = [snapEpoch EXCEPT ![s] = authEpoch]
          /\ UNCHANGED <<snap, pendingSnapEpoch>>
     ELSE /\ snap' = [snap EXCEPT ![s] = IF mvccVisible THEN "revoked" ELSE "grant"]
          /\ snapEpoch' = [snapEpoch EXCEPT ![s] = pendingSnapEpoch[s]]
          /\ UNCHANGED pendingSnapEpoch
  /\ pc' = [pc EXCEPT ![s] = "aucomp"]
  /\ UNCHANGED <<rev, mvccVisible, authEpoch, iso, sLock, tranEpoch, auc,
                 keptEpoch, checkPending, hadCached, resetVer, hasKept, keptVer,
                 tranAfter, stmts, sawSameTxOk, sawH1Compile,
                 bad, badRecompute, wRevokeOpen, wSameThenRef, wH1Ref, wKeptReused>>

\* au_compute_privilege: reads groups/grants through the transaction's MVCC snapshot
SAuCompute(s) ==
  /\ pc[s] = "aucomp"
  /\ auc' = [auc EXCEPT ![s] = snap[s]]
  /\ hadCached' = [hadCached EXCEPT ![s] = TRUE]
  /\ IF snap[s] = "grant"
     THEN /\ hasKept' = [hasKept EXCEPT ![s] = TRUE]
          /\ keptVer' = [keptVer EXCEPT ![s] = resetVer[s]]
          /\ bad' = (bad \/ tranAfter[s])
          \* dead-ok: witness-only ghost
          /\ sawSameTxOk' = IF TrackWitness THEN [sawSameTxOk EXCEPT ![s] = @ \/ (~tranAfter[s] /\ rev = "done")] ELSE sawSameTxOk
          \* dead-ok: witness-only ghost
          /\ sawH1Compile' = IF TrackWitness THEN [sawH1Compile EXCEPT ![s] = @ \/ (iso[s] = "RR" /\ ~tranAfter[s] /\ rev = "done")] ELSE sawH1Compile
          /\ UNCHANGED <<wSameThenRef, wH1Ref>>
     ELSE /\ hasKept' = [hasKept EXCEPT ![s] = FALSE]
          /\ UNCHANGED <<keptVer, bad, sawSameTxOk, sawH1Compile>>
          \* dead-ok: witness-only ghost
          /\ wSameThenRef' = IF TrackWitness THEN (wSameThenRef \/ (tranAfter[s] /\ sawSameTxOk[s])) ELSE wSameThenRef
          \* dead-ok: witness-only ghost
          /\ wH1Ref' = IF TrackWitness THEN (wH1Ref \/ (tranAfter[s] /\ sawH1Compile[s])) ELSE wH1Ref
  /\ pc' = [pc EXCEPT ![s] = "end"]
  /\ UNCHANGED <<rev, mvccVisible, authEpoch, iso, sLock, pendingSnapEpoch, snap,
                 snapEpoch, tranEpoch, keptEpoch, checkPending, resetVer,
                 tranAfter, stmts, badRecompute, wRevokeOpen, wKeptReused>>

SNext(s) ==
  /\ pc[s] = "end" /\ stmts[s] < MaxStmt
  /\ pc' = [pc EXCEPT ![s] = "stmt"]
  /\ UNCHANGED <<rev, mvccVisible, authEpoch, iso, sLock, pendingSnapEpoch, snap,
                 snapEpoch, tranEpoch, auc, keptEpoch, checkPending, hadCached,
                 resetVer, hasKept, keptVer, tranAfter, stmts, sawSameTxOk,
                 sawH1Compile, bad, badRecompute, wRevokeOpen, wSameThenRef,
                 wH1Ref, wKeptReused>>

\* tran_commit: keep_for_next_transaction keeps auc and keptEpoch, bumps reset_version
SCommit(s) ==
  /\ pc[s] = "end"
  /\ pc' = [pc EXCEPT ![s] = "idle"]
  /\ sLock' = [sLock EXCEPT ![s] = FALSE]
  /\ pendingSnapEpoch' = [pendingSnapEpoch EXCEPT ![s] = 0]
  /\ snap' = [snap EXCEPT ![s] = "none"]
  /\ snapEpoch' = [snapEpoch EXCEPT ![s] = 0]
  /\ tranEpoch' = [tranEpoch EXCEPT ![s] = 0]
  /\ checkPending' = [checkPending EXCEPT ![s] = TRUE]
  /\ resetVer' = [resetVer EXCEPT ![s] =
       IF Mutant = "no-version-bump" \/ @ = MaxStmt THEN @ ELSE @ + 1]
  /\ tranAfter' = [tranAfter EXCEPT ![s] = FALSE]
  /\ UNCHANGED <<rev, mvccVisible, authEpoch, iso, auc, keptEpoch, hadCached,
                 hasKept, keptVer, stmts, sawSameTxOk, sawH1Compile,
                 bad, badRecompute, wRevokeOpen, wSameThenRef, wH1Ref, wKeptReused>>

\* tran_abort: au_reset_authorization_caches clears auc and keptEpoch
SAbort(s) ==
  /\ pc[s] \in {"pre", "osnap2", "lockhint", "aucheck", "ausnap1", "ausnap2", "aucomp"}
  /\ pc' = [pc EXCEPT ![s] = "idle"]
  /\ sLock' = [sLock EXCEPT ![s] = FALSE]
  /\ pendingSnapEpoch' = [pendingSnapEpoch EXCEPT ![s] = 0]
  /\ snap' = [snap EXCEPT ![s] = "none"]
  /\ snapEpoch' = [snapEpoch EXCEPT ![s] = 0]
  /\ tranEpoch' = [tranEpoch EXCEPT ![s] = 0]
  /\ auc' = [auc EXCEPT ![s] = "none"]
  /\ keptEpoch' = [keptEpoch EXCEPT ![s] = 0]
  /\ checkPending' = [checkPending EXCEPT ![s] = TRUE]
  /\ hadCached' = [hadCached EXCEPT ![s] = FALSE]
  /\ resetVer' = [resetVer EXCEPT ![s] = IF @ = MaxStmt THEN @ ELSE @ + 1]
  /\ tranAfter' = [tranAfter EXCEPT ![s] = FALSE]
  /\ UNCHANGED <<rev, mvccVisible, authEpoch, iso, hasKept, keptVer, stmts,
                 sawSameTxOk, sawH1Compile, bad, badRecompute, wRevokeOpen,
                 wSameThenRef, wH1Ref, wKeptReused>>

Done ==
  /\ rev \in {"done", "aborted"}
  /\ \A s \in Sess : pc[s] = "idle" /\ stmts[s] = MaxStmt
  /\ UNCHANGED vars

Next ==
  \/ RUpdate \/ RCommitMvcc \/ RCommitEpoch \/ RAbort
  \/ \E s \in Sess : \/ SBegin(s) \/ SStmt(s) \/ SSkipOther(s) \/ SOtherSnap1(s)
                     \/ SOtherSnap2(s) \/ SLockHint(s) \/ SAuCheck(s)
                     \/ SAuSnap1(s) \/ SAuSnap2(s) \/ SAuCompute(s)
                     \/ SNext(s) \/ SCommit(s) \/ SAbort(s)
  \/ Done

Spec == Init /\ [][Next]_vars

(* ---------------- properties ---------------- *)

TypeOK ==
  /\ rev \in {"idle", "updated", "mvcc", "epoched", "done", "aborted"}
  /\ mvccVisible \in BOOLEAN
  /\ authEpoch \in {1, 2}
  /\ pc \in [Sess -> {"idle", "stmt", "pre", "osnap2", "lockhint", "aucheck",
                      "ausnap1", "ausnap2", "aucomp", "end"}]
  /\ iso \in [Sess -> {"RC", "RR"}]
  /\ sLock \in [Sess -> BOOLEAN]
  /\ pendingSnapEpoch \in [Sess -> {0, 1, 2}]
  /\ snap \in [Sess -> {"none", "grant", "revoked"}]
  /\ snapEpoch \in [Sess -> {0, 1, 2}]
  /\ tranEpoch \in [Sess -> {0, 1, 2}]
  /\ auc \in [Sess -> {"none", "grant", "revoked"}]
  /\ keptEpoch \in [Sess -> {0, 1, 2}]
  /\ checkPending \in [Sess -> BOOLEAN]
  /\ hadCached \in [Sess -> BOOLEAN]
  /\ resetVer \in [Sess -> 0..MaxStmt]
  /\ hasKept \in [Sess -> BOOLEAN]
  /\ keptVer \in [Sess -> 0..MaxStmt]
  /\ tranAfter \in [Sess -> BOOLEAN]
  /\ stmts \in [Sess -> 0..MaxStmt]
  /\ sawSameTxOk \in [Sess -> BOOLEAN]
  /\ sawH1Compile \in [Sess -> BOOLEAN]
  /\ bad \in BOOLEAN /\ badRecompute \in BOOLEAN
  /\ wRevokeOpen \in BOOLEAN /\ wSameThenRef \in BOOLEAN
  /\ wH1Ref \in BOOLEAN /\ wKeptReused \in BOOLEAN

NoRevokedRun == ~bad
NoRedundantRecompute == ~badRecompute

NotRevokeWhileOpen == ~wRevokeOpen
NotSameTranThenRefused == ~wSameThenRef
NotH1RRThenRefused == ~wH1Ref
NotKeptReused == ~wKeptReused
NotRevokeAborted == rev /= "aborted"

(* ---------------- inductive invariant (Mutant "none") ---------------- *)

IndInv ==
  /\ TypeOK
  /\ ~bad /\ ~badRecompute
  /\ rev /= "epoched"
  /\ mvccVisible <=> rev \in {"mvcc", "done"}
  /\ authEpoch = IF rev = "done" THEN 2 ELSE 1
  /\ \A s \in Sess : pc[s] = "idle" =>
       ~sLock[s] /\ snap[s] = "none" /\ snapEpoch[s] = 0 /\ pendingSnapEpoch[s] = 0
       /\ tranEpoch[s] = 0 /\ checkPending[s] /\ ~tranAfter[s]
  /\ \A s \in Sess : resetVer[s] <= stmts[s]
  /\ \A s \in Sess : pc[s] \notin {"idle", "stmt"} => resetVer[s] < stmts[s]
  /\ \A s \in Sess : keptVer[s] <= resetVer[s]
  /\ \A s \in Sess : (pc[s] = "idle" /\ stmts[s] > 0) => keptVer[s] < resetVer[s]
  /\ \A s \in Sess : (hasKept[s] /\ keptVer[s] = resetVer[s]) =>
       pc[s] \in {"stmt", "end"} /\ ~checkPending[s] /\ auc[s] = "grant" /\ ~tranAfter[s]
  /\ \A s \in Sess : ~checkPending[s] => keptEpoch[s] \in {1, 2}
  /\ \A s \in Sess : (keptEpoch[s] /= 0 /\ rev \in {"idle", "updated", "aborted"}) => keptEpoch[s] = 1
  /\ \A s \in Sess : pc[s] = "osnap2" => snap[s] = "none" /\ pendingSnapEpoch[s] \in {1, 2}
  /\ \A s \in Sess : pc[s] = "ausnap1" => snap[s] = "none" /\ ~checkPending[s]
  /\ \A s \in Sess : pc[s] = "ausnap2" => snap[s] = "none" /\ ~checkPending[s] /\ pendingSnapEpoch[s] \in {1, 2}
  /\ \A s \in Sess : pc[s] = "aucomp" => snap[s] /= "none" /\ ~checkPending[s]
  /\ \A s \in Sess : pc[s] = "aucheck" => tranEpoch[s] \in {1, 2}
  /\ \A s \in Sess : (pc[s] = "osnap2" /\ tranAfter[s]) => pendingSnapEpoch[s] = 2
  /\ \A s \in Sess : (pc[s] = "ausnap2" /\ tranAfter[s]) => pendingSnapEpoch[s] = 2
  /\ \A s \in Sess : pendingSnapEpoch[s] = 2 => mvccVisible /\ rev = "done"
  /\ \A s \in Sess : snap[s] = "grant" => snapEpoch[s] = 1
  /\ \A s \in Sess : snap[s] = "revoked" => mvccVisible /\ snapEpoch[s] \in {1, 2}
  /\ \A s \in Sess : snap[s] = "none" => snapEpoch[s] = 0
  /\ \A s \in Sess : snapEpoch[s] = 2 => mvccVisible /\ rev = "done"
  /\ \A s \in Sess : (snap[s] /= "none" /\ tranAfter[s]) => snap[s] = "revoked" /\ snapEpoch[s] = 2
  /\ \A s \in Sess : tranEpoch[s] = 2 => mvccVisible /\ rev = "done"
  /\ \A s \in Sess : keptEpoch[s] = 2 => mvccVisible /\ rev = "done"
  /\ \A s \in Sess : (pc[s] = "aucheck" /\ tranAfter[s]) => tranEpoch[s] = 2
  /\ \A s \in Sess : auc[s] = "grant" => keptEpoch[s] = 1 /\ (~tranAfter[s] \/ checkPending[s])
  /\ \A s \in Sess : (auc[s] = "grant" /\ ~checkPending[s]) => ~tranAfter[s]
  /\ \A s \in Sess : hadCached[s] => (auc[s] /= "none" \/ pc[s] \in {"ausnap1", "ausnap2", "aucomp"})
  /\ \A s \in Sess : (hadCached[s] /\ rev \in {"idle", "updated", "aborted"}) => keptEpoch[s] = 1
  /\ \A s \in Sess : (pc[s] = "aucheck" /\ rev \in {"idle", "updated", "aborted"}) => tranEpoch[s] = 1
  /\ \A s \in Sess : (pc[s] = "aucheck" /\ snap[s] /= "none") => tranEpoch[s] = snapEpoch[s]
  /\ \A s \in Sess : (~checkPending[s] /\ pc[s] \notin {"ausnap1", "ausnap2", "aucomp"}) => auc[s] /= "none"
  /\ \A s \in Sess : (keptEpoch[s] /= 0 /\ pc[s] \notin {"ausnap1", "ausnap2", "aucomp"}) => auc[s] /= "none"
  /\ \A s \in Sess : pc[s] \in {"ausnap1", "ausnap2", "aucomp"} =>
       (keptEpoch[s] \in {1, 2}
        /\ (rev \in {"idle", "updated", "aborted"} => keptEpoch[s] = 1)
        /\ (snap[s] = "grant" => keptEpoch[s] = 1)
        /\ (tranAfter[s] => keptEpoch[s] = 2))
  /\ \A s \in Sess : tranAfter[s] => rev = "done" /\ mvccVisible /\ authEpoch = 2

=============================================================================
