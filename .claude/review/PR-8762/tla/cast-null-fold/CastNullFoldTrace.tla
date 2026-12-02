------------------------- MODULE CastNullFoldTrace -------------------------
(* Replays recorded libcubridcs parser traces against CastNullFold.
   Usage: witness-trace-*.cfg expect violation TraceNotDone (full log accepted);
          reject-*.cfg expect pass (corrupted log stops before end). *)
EXTENDS Naturals, Sequences, CastNullFoldTraceData

CONSTANTS MaxCastDepth, MaxPasses, Mutant, TraceLog

VARIABLES pc, castDepth, foldedDepth, preFolds, passNum, shouldFold, parentOp, childKind, parentOutcome, idx

C == INSTANCE CastNullFold

TcIdx == CHOOSE i \in 1..Len(TraceLog) : TraceLog[i].a = "TypeCheck"

TInit ==
  /\ idx = 1
  /\ C!Init
  /\ parentOp = TraceLog[TcIdx].parentOp
  /\ castDepth = TraceLog[TcIdx].castDepth
  /\ shouldFold = (TraceLog[TcIdx].shouldFold = 1)

Match(e) ==
  IF e.a = "FoldChild"
     THEN (\/ (/\ pc = "TypeCheck"
               /\ C!PreFoldChild
               /\ e.castDepth <= castDepth
               /\ ((e.shouldFold = 1) <=> shouldFold)
               /\ childKind' = e.childKind)
           \/ (/\ pc = "FoldChild"
               /\ C!FoldChild
               /\ ((castDepth = 0 /\ e.castDepth = 0) \/ (castDepth > 0 /\ foldedDepth' = e.castDepth))
               /\ ((e.shouldFold = 1) <=> shouldFold)
               /\ childKind' = e.childKind))
     ELSE IF e.a = "TypeCheck"
             THEN /\ ((\/ (pc = "TypeCheck" /\ C!TypeCheck)
                       \/ (pc = "Done" /\ C!ReTypeCheck)))
                  /\ parentOp = e.parentOp
                  /\ castDepth = e.castDepth
                  /\ ((e.shouldFold = 1) <=> shouldFold)
                  /\ ((e.outcome = "uuid_error") <=> (parentOutcome' = "uuid_error"))
             ELSE IF e.a = "FoldParent"
                     THEN /\ C!FoldParent
                          /\ parentOp = e.parentOp
                          /\ childKind = e.childKind
                          /\ parentOutcome' = e.parentOutcome
                     ELSE FALSE

TNext ==
  /\ idx <= Len(TraceLog)
  /\ Match(TraceLog[idx])
  /\ idx' = idx + 1

TSpec == TInit /\ [][TNext]_<<C!vars, idx>>

TraceNotDone == idx <= Len(TraceLog)
=============================================================================
