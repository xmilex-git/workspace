----------------------- MODULE RevokeRecompileTraceData -----------------------
EXTENDS Integers
(* Recorded traces from test_revoke_recompile_paths (A6_RECORD_SCENARIO) on
   the reverted CBRD-27430 A6 build (docs/tla/CBRD-27430-A6/traces/). *)

RevokeWhileOpen == <<
  [a |-> "SLockHint", p |-> 1, ok |-> -1],
  [a |-> "SAuCheck", p |-> 1, ok |-> -1],
  [a |-> "SAuSnap1", p |-> 1, ok |-> -1],
  [a |-> "SAuSnap2", p |-> 1, ok |-> -1],
  [a |-> "SAuCompute", p |-> 1, ok |-> 1],
  [a |-> "SCommit", p |-> 1, ok |-> -1],
  [a |-> "SLockHint", p |-> 1, ok |-> -1],
  [a |-> "RUpdate", p |-> 0, ok |-> -1],
  [a |-> "RCommitMvcc", p |-> 0, ok |-> -1],
  [a |-> "RCommitEpoch", p |-> 0, ok |-> -1],
  [a |-> "SAuCheck", p |-> 1, ok |-> 1],
  [a |-> "SCommit", p |-> 1, ok |-> -1],
  [a |-> "SLockHint", p |-> 1, ok |-> -1],
  [a |-> "SAuCheck", p |-> 1, ok |-> -1],
  [a |-> "SAuSnap1", p |-> 1, ok |-> -1],
  [a |-> "SAuSnap2", p |-> 1, ok |-> -1],
  [a |-> "SAuCompute", p |-> 1, ok |-> 0],
  [a |-> "SCommit", p |-> 1, ok |-> -1]
>>

H1RrThenRefused == <<
  [a |-> "SOtherSnap1", p |-> 1, ok |-> -1],
  [a |-> "SOtherSnap2", p |-> 1, ok |-> -1],
  [a |-> "RUpdate", p |-> 0, ok |-> -1],
  [a |-> "RCommitMvcc", p |-> 0, ok |-> -1],
  [a |-> "RCommitEpoch", p |-> 0, ok |-> -1],
  [a |-> "SLockHint", p |-> 1, ok |-> -1],
  [a |-> "SAuCheck", p |-> 1, ok |-> -1],
  [a |-> "SAuCompute", p |-> 1, ok |-> 1],
  [a |-> "SCommit", p |-> 1, ok |-> -1],
  [a |-> "SLockHint", p |-> 1, ok |-> -1],
  [a |-> "SAuCheck", p |-> 1, ok |-> -1],
  [a |-> "SAuSnap1", p |-> 1, ok |-> -1],
  [a |-> "SAuSnap2", p |-> 1, ok |-> -1],
  [a |-> "SAuCompute", p |-> 1, ok |-> 0],
  [a |-> "SCommit", p |-> 1, ok |-> -1]
>>

(* Negative trace: flips event 14 of H1RrThenRefused (post-REVOKE SAuCompute)
   from ok=0 to ok=1; the model must reject it. *)
StaleGrantAfterRevoke == <<
  [a |-> "SOtherSnap1", p |-> 1, ok |-> -1],
  [a |-> "SOtherSnap2", p |-> 1, ok |-> -1],
  [a |-> "RUpdate", p |-> 0, ok |-> -1],
  [a |-> "RCommitMvcc", p |-> 0, ok |-> -1],
  [a |-> "RCommitEpoch", p |-> 0, ok |-> -1],
  [a |-> "SLockHint", p |-> 1, ok |-> -1],
  [a |-> "SAuCheck", p |-> 1, ok |-> -1],
  [a |-> "SAuCompute", p |-> 1, ok |-> 1],
  [a |-> "SCommit", p |-> 1, ok |-> -1],
  [a |-> "SLockHint", p |-> 1, ok |-> -1],
  [a |-> "SAuCheck", p |-> 1, ok |-> -1],
  [a |-> "SAuSnap1", p |-> 1, ok |-> -1],
  [a |-> "SAuSnap2", p |-> 1, ok |-> -1],
  [a |-> "SAuCompute", p |-> 1, ok |-> 1],
  [a |-> "SCommit", p |-> 1, ok |-> -1]
>>
=============================================================================
