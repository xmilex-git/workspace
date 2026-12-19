------------------------- MODULE RevokeRecompileTrace -------------------------
(* Trace validation: is a recorded run of the reverted A6 build a behavior of
   RevokeRecompile? Logged events carry action a, process p (0 = revoker,
   1 = grantee), and ok (-1 = fell through to snapshot/compute, 0 = refused,
   1 = granted). Unlogged session boundary actions (SBegin, SStmt, SSkipOther,
   SNext) are free in Hidden. Accepted iff TLC reaches i = Len(TraceLog). *)
EXTENDS RevokeRecompile, RevokeRecompileTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]
P == Ev.p
Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "RUpdate" /\ RUpdate
     \/ Ev.a = "RCommitMvcc" /\ RCommitMvcc
     \/ Ev.a = "RCommitEpoch" /\ RCommitEpoch
     \/ Ev.a = "RAbort" /\ RAbort
     \/ Ev.a = "SOtherSnap1" /\ SOtherSnap1(P)
     \/ Ev.a = "SOtherSnap2" /\ SOtherSnap2(P)
     \/ Ev.a = "SLockHint" /\ SLockHint(P)
     \/ Ev.a = "SAuCheck" /\ SAuCheck(P)
          /\ IF Ev.ok = -1 THEN pc'[P] \in {"ausnap1", "aucomp"}
             ELSE IF Ev.ok = 1 THEN pc'[P] = "end" /\ auc'[P] = "grant"
             ELSE pc'[P] = "end" /\ auc'[P] = "revoked"
     \/ Ev.a = "SAuSnap1" /\ SAuSnap1(P)
     \/ Ev.a = "SAuSnap2" /\ SAuSnap2(P)
     \/ Ev.a = "SAuCompute" /\ SAuCompute(P)
          /\ ((auc'[P] = "grant") <=> (Ev.ok = 1))
     \/ Ev.a = "SCommit" /\ SCommit(P)
     \/ Ev.a = "SAbort" /\ SAbort(P)
Hidden ==
  /\ UNCHANGED i
  /\ \E s \in Sess : SBegin(s) \/ SStmt(s) \/ SSkipOther(s) \/ SNext(s)
TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
