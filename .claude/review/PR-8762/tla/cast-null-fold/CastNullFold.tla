--------------------------- MODULE CastNullFold ---------------------------
(* Models type preservation and constant folding of CAST(NULL AS T) across CUBRID's
   multi-pass parser pipeline:
   - PreFoldChild: bottom-up pt_fold_const_expr during child semantic resolution
   - TypeCheck / ReTypeCheck: pt_apply_expressions_definition (including UUID guard
     and query_rewrite_term re-type-check passes)
   - FoldChild / FoldParent: pt_fold_constants_post -> pt_fold_const_expr and
     pt_evaluate_db_value_expr (including PT_NULLSAFE_EQ node_type check).

   Mutant selects counterfactual parser variants to show each claim catches its bug. *)
EXTENDS Naturals

CONSTANTS MaxCastDepth, MaxPasses, Mutant

ASSUME Assm == /\ MaxCastDepth \in 0..5
               /\ MaxPasses \in 1..3
               /\ Mutant \in {"none", "base", "never_fold_cast",
                              "no_logical_null_fold", "no_nested_cast",
                              "fold_subq", "uuid_old_check",
                              "drop_logical_guard", "nullsafe_always_fold"}

\* apalache-type: MaxCastDepth Int
\* apalache-type: MaxPasses Int
\* apalache-type: Mutant Str
\* apalache-type: pc Str
\* apalache-type: castDepth Int
\* apalache-type: foldedDepth Int
\* apalache-type: preFolds Int
\* apalache-type: passNum Int
\* apalache-type: shouldFold Bool
\* apalache-type: parentOp Str
\* apalache-type: childKind Str
\* apalache-type: parentOutcome Str

VARIABLES pc, castDepth, foldedDepth, preFolds, passNum, shouldFold, parentOp, childKind, parentOutcome

vars == <<pc, castDepth, foldedDepth, preFolds, passNum, shouldFold, parentOp, childKind, parentOutcome>>

ParentOps == {"none", "eq", "is_null", "nullsafe_eq", "in_subq", "uuid", "coalesce", "arith"}
LogicalOps == {"eq", "is_null", "nullsafe_eq", "in_subq"}
Labels == {"TypeCheck", "FoldChild", "FoldParent", "Done"}

IsNullOrCastOfNull ==
  IF Mutant = "no_nested_cast"
     THEN castDepth <= 1
     ELSE TRUE

IsNullFoldOperand ==
  IF childKind = "null_val"
     THEN TRUE
     ELSE IF Mutant = "no_logical_null_fold"
             THEN FALSE
             ELSE IF Mutant = "drop_logical_guard"
                     THEN IsNullOrCastOfNull
                     ELSE (parentOp \in LogicalOps /\ IsNullOrCastOfNull)

UuidArgRejected ==
  IF Mutant = "uuid_old_check"
     THEN castDepth = 0
     ELSE IsNullOrCastOfNull

TypeOK ==
  /\ pc \in Labels
  /\ castDepth \in 0..5
  /\ castDepth <= MaxCastDepth
  /\ foldedDepth \in 0..5
  /\ foldedDepth <= castDepth
  /\ preFolds \in 0..4
  /\ passNum \in 1..3
  /\ passNum <= MaxPasses
  /\ shouldFold \in BOOLEAN
  /\ (castDepth = 0 => ~shouldFold)
  /\ parentOp \in ParentOps
  /\ childKind \in {"pending", "null_val", "typed_cast"}
  /\ parentOutcome \in {"pending", "none", "folded_const", "deferred_subq", "kept_runtime", "uuid_error"}

CInit ==
  /\ MaxCastDepth \in 1..5
  /\ MaxPasses \in 1..3
  /\ Mutant = "none"

Init ==
  /\ pc = "TypeCheck"
  /\ castDepth \in 0..MaxCastDepth
  /\ foldedDepth = 0
  /\ preFolds = 0
  /\ passNum = 1
  /\ shouldFold \in IF castDepth = 0 THEN {FALSE} ELSE BOOLEAN
  /\ parentOp \in ParentOps
  /\ childKind = "pending"
  /\ parentOutcome = "pending"

PreFoldChild ==
  /\ pc = "TypeCheck"
  /\ passNum = 1
  /\ castDepth > 0
  /\ preFolds < 4
  /\ preFolds' = preFolds + 1
  /\ IF Mutant = "base" \/ (shouldFold /\ Mutant # "never_fold_cast")
        THEN childKind' = "null_val"
        ELSE childKind' = "typed_cast"
  /\ UNCHANGED <<pc, castDepth, foldedDepth, passNum, shouldFold, parentOp, parentOutcome>>

TypeCheck ==
  /\ pc = "TypeCheck"
  /\ foldedDepth' = 0
  /\ IF parentOp = "uuid" /\ UuidArgRejected
        THEN /\ parentOutcome' = "uuid_error"
             /\ pc' = "Done"
        ELSE /\ parentOutcome' = "pending"
             /\ pc' = "FoldChild"
  /\ UNCHANGED <<castDepth, preFolds, passNum, shouldFold, parentOp, childKind>>

FoldChild ==
  /\ pc = "FoldChild"
  /\ IF castDepth = 0
        THEN /\ childKind' = "null_val"
             /\ foldedDepth' = 0
             /\ pc' = "FoldParent"
        ELSE /\ foldedDepth' = foldedDepth + 1
             /\ IF Mutant = "base" \/ (shouldFold /\ Mutant # "never_fold_cast")
                   THEN childKind' = "null_val"
                   ELSE childKind' = "typed_cast"
             /\ IF foldedDepth + 1 = castDepth
                   THEN pc' = "FoldParent"
                   ELSE pc' = "FoldChild"
  /\ UNCHANGED <<castDepth, preFolds, passNum, shouldFold, parentOp, parentOutcome>>

FoldParent ==
  /\ pc = "FoldParent"
  /\ IF parentOp = "none"
        THEN parentOutcome' = "none"
        ELSE IF parentOp = "in_subq"
                THEN IF Mutant # "fold_subq" /\ IsNullFoldOperand
                        THEN parentOutcome' = "deferred_subq"
                        ELSE parentOutcome' = "folded_const"
                ELSE IF parentOp = "nullsafe_eq"
                        THEN IF Mutant = "nullsafe_always_fold"
                                THEN IF IsNullFoldOperand
                                        THEN parentOutcome' = "folded_const"
                                        ELSE parentOutcome' = "kept_runtime"
                                ELSE IF childKind = "null_val"
                                        THEN parentOutcome' = "folded_const"
                                        ELSE parentOutcome' = "kept_runtime"
                        ELSE IF parentOp \in {"eq", "is_null"}
                                THEN IF IsNullFoldOperand
                                        THEN parentOutcome' = "folded_const"
                                        ELSE parentOutcome' = "kept_runtime"
                                ELSE IF parentOp = "coalesce"
                                        THEN IF childKind = "null_val"
                                                THEN parentOutcome' = "folded_const"
                                                ELSE parentOutcome' = "kept_runtime"
                                        ELSE IF parentOp = "uuid"
                                                THEN parentOutcome' = "kept_runtime"
                                                ELSE IF IsNullFoldOperand
                                                        THEN parentOutcome' = "folded_const"
                                                        ELSE parentOutcome' = "kept_runtime"
  /\ pc' = "Done"
  /\ UNCHANGED <<castDepth, foldedDepth, preFolds, passNum, shouldFold, parentOp, childKind>>

ReTypeCheck ==
  /\ pc = "Done"
  /\ passNum < MaxPasses
  /\ parentOutcome \in {"deferred_subq", "kept_runtime"}
  /\ passNum' = passNum + 1
  /\ foldedDepth' = 0
  /\ parentOutcome' = "pending"
  /\ pc' = "FoldChild"
  /\ UNCHANGED <<castDepth, preFolds, shouldFold, parentOp, childKind>>

Terminating ==
  /\ pc = "Done"
  /\ UNCHANGED vars

Step == PreFoldChild \/ TypeCheck \/ FoldChild \/ FoldParent

Next == Step \/ ReTypeCheck \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars(Step)

\* Safety claims C1..C6
TypedNullPreserved ==
  (childKind # "pending" /\ castDepth > 0 /\ ~shouldFold)
    => childKind = "typed_cast"

ParserCastFolds ==
  (childKind # "pending" /\ castDepth > 0 /\ shouldFold)
    => childKind = "null_val"

LogicalPredAndSubq ==
  pc = "Done" =>
    /\ (parentOp \in {"eq", "is_null"} => parentOutcome = "folded_const")
    /\ (parentOp = "in_subq" => parentOutcome = "deferred_subq")

UuidRejectsNull ==
  (pc = "Done" /\ parentOp = "uuid") => parentOutcome = "uuid_error"

NonLogicalKeepsTypedNull ==
  (pc = "Done" /\ parentOp \in {"coalesce", "arith"} /\ childKind = "typed_cast")
    => parentOutcome = "kept_runtime"

NullSafeEqMatchesNodeKind ==
  (pc = "Done" /\ parentOp = "nullsafe_eq") =>
    /\ (childKind = "null_val" => parentOutcome = "folded_const")
    /\ (childKind = "typed_cast" => parentOutcome = "kept_runtime")

ReachesDone == <>(pc = "Done")

\* Inductive invariant of the fixed implementation (Mutant = "none")
ExpectedChildKindOk ==
  IF castDepth = 0 \/ shouldFold
     THEN childKind = "null_val"
     ELSE childKind = "typed_cast"

ExpectedParentOutcomeOk ==
  /\ (parentOp = "none" => parentOutcome = "none")
  /\ (parentOp = "in_subq" => parentOutcome = "deferred_subq")
  /\ (parentOp \in {"eq", "is_null"} => parentOutcome = "folded_const")
  /\ (parentOp = "nullsafe_eq" =>
        ((childKind = "null_val" => parentOutcome = "folded_const")
         /\ (childKind = "typed_cast" => parentOutcome = "kept_runtime")))
  /\ (parentOp \in {"coalesce", "arith"} =>
        (IF childKind = "null_val"
            THEN parentOutcome = "folded_const"
            ELSE parentOutcome = "kept_runtime"))

IndInv ==
  /\ TypeOK
  /\ (pc = "TypeCheck" =>
        (/\ passNum = 1
         /\ foldedDepth = 0
         /\ parentOutcome = "pending"
         /\ (IF preFolds = 0 THEN childKind = "pending" ELSE ExpectedChildKindOk)))
  /\ (pc = "FoldChild" =>
        (/\ parentOutcome = "pending"
         /\ parentOp # "uuid"
         /\ (IF castDepth = 0 THEN foldedDepth = 0 ELSE foldedDepth < castDepth)
         /\ (IF preFolds = 0 /\ foldedDepth = 0 /\ passNum = 1
                THEN childKind = "pending"
                ELSE ExpectedChildKindOk)))
  /\ (pc = "FoldParent" =>
        (foldedDepth = castDepth /\ parentOutcome = "pending" /\ parentOp # "uuid" /\ ExpectedChildKindOk))
  /\ (pc = "Done" =>
        ((parentOutcome = "uuid_error" /\ foldedDepth = 0 /\ passNum = 1 /\ parentOp = "uuid"
          /\ (preFolds = 0 => childKind = "pending")
          /\ (preFolds > 0 => ExpectedChildKindOk))
         \/ (parentOutcome # "uuid_error" /\ foldedDepth = castDepth /\ parentOp # "uuid"
             /\ ExpectedChildKindOk /\ ExpectedParentOutcomeOk)))
  /\ TypedNullPreserved
  /\ ParserCastFolds
  /\ LogicalPredAndSubq
  /\ UuidRejectsNull
  /\ NonLogicalKeepsTypedNull
  /\ NullSafeEqMatchesNodeKind

\* Reachability witnesses (each violated in its witness-*.cfg)
NotKeptTypedNull ==
  ~(pc = "Done" /\ castDepth = 2 /\ ~shouldFold /\ childKind = "typed_cast" /\ parentOp = "none")

NotFoldedParserCast ==
  ~(pc = "Done" /\ castDepth = 1 /\ shouldFold /\ childKind = "null_val")

NotPredFolded ==
  ~(pc = "Done" /\ parentOp = "eq" /\ castDepth = 2 /\ ~shouldFold /\ parentOutcome = "folded_const")

NotDeferSubq ==
  ~(pc = "Done" /\ parentOp = "in_subq" /\ castDepth = 1 /\ ~shouldFold /\ parentOutcome = "deferred_subq")

NotUuidError ==
  ~(pc = "Done" /\ parentOp = "uuid" /\ castDepth = 2 /\ parentOutcome = "uuid_error")

NotNullSafeRuntime ==
  ~(pc = "Done" /\ parentOp = "nullsafe_eq" /\ castDepth = 1 /\ ~shouldFold /\ parentOutcome = "kept_runtime")
=============================================================================
