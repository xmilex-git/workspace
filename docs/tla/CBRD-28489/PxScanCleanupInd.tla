------------------------- MODULE PxScanCleanupInd -------------------------
(* Apalache inductive check of PxScanCleanup!IndInv for NW = 2 workers. *)
EXTENDS PxScanCleanup, Apalache

CInit ==
  /\ NW = 2
  /\ GuardDecacheFlag = "guard"
  /\ ScanFuncMode = "guarded_erset"
  /\ SnapshotErrMode = "fix_both"
  /\ Mutant = "none"

IndInit ==
  /\ resultType = Gen(1)
  /\ usesClone = Gen(1)
  /\ hasInnerJoin = Gen(1)
  /\ useSysMalloc = Gen(1)
  /\ interrupt = Gen(1)
  /\ firstErrValid = Gen(1)
  /\ activeResults = Gen(1)
  /\ bvCompleted = Gen(1)
  /\ snapNextIdx = Gen(1)
  /\ snapClosed = Gen(2)
  /\ lpc = Gen(1)
  /\ wpc = Gen(2)
  /\ wErr = Gen(2)
  /\ wInitFailed = Gen(2)
  /\ wXasl = Gen(2)
  /\ wCloneHeld = Gen(2)
  /\ wCacheFixed = Gen(2)
  /\ wUnpackHeld = Gen(2)
  /\ wStateHeld = Gen(2)
  /\ wScansOpen = Gen(2)
  /\ wScanFuncHeld = Gen(2)
  /\ wHandlersInit = Gen(2)
  /\ wWriteInitOk = Gen(2)
  /\ wSnapHdr = Gen(2)
  /\ wTplBufHeld = Gen(2)
  /\ nullDerefXasl = Gen(1)
  /\ nullDerefScanFunc = Gen(1)
  /\ nullDerefSnapHdr = Gen(1)
  /\ snapAllocScanFunc = Gen(1)
  /\ emptyErrMoved = Gen(1)
  /\ badLeaderErr = Gen(1)
  /\ anyCloneFail = Gen(1)
  /\ anyScanFuncOom = Gen(1)
  /\ anySnapInitFail = Gen(1)
  /\ IndInv
=============================================================================
