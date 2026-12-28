------------------------ MODULE BatchFilterDecision ------------------------
(* PR #8868 head c18bdd3fd7: the page batch's filter plan over a chunk, decided once
   at the plan's build (eb_build_filter) and kept across the opens of one execution
   (scan_batch_keep_matches), against the row path that stops at LIMIT / ROWNUM /
   EXISTS.  The filter is "col > (precomputed scalar subquery) AND kid", where kid
   is a term evaluated per surviving row: none, a linked query (subquery, list, SP),
   a storage-reading operator (INDEX_CARDINALITY), or a side effect (serial).
   Two opens of the scan (an inner block run again): each has its own scan mode
   (a copy of the page, or the page held: a fixed scan or a COPY-mode iterator)
   and its own value of the precomputed subquery. *)
EXTENDS Integers, FiniteSets

\* Types for Apalache (tools/tla/apalache-types writes them into the declarations).
\* apalache-type: N Int
\* apalache-type: L Int
\* apalache-type: Mutant Str
\* apalache-type: kind Str
\* apalache-type: fail Set(Int)
\* apalache-type: qual Int -> Bool
\* apalache-type: mode Int -> Str
\* apalache-type: val Int -> Str
\* apalache-type: o Int
\* apalache-type: phase Str
\* apalache-type: built Bool
\* apalache-type: pMode Str
\* apalache-type: pLeaf Bool
\* apalache-type: pDecl Bool
\* apalache-type: pVal Str
\* apalache-type: kNull Bool
\* apalache-type: kFb Bool
\* apalache-type: outB Int -> Set(Int)
\* apalache-type: errB Int -> Bool
\* apalache-type: drawsB Int -> Int
\* apalache-type: queryHeld Bool

CONSTANTS N,      \* rows in the chunk, in heap order 1..N; column value col(i) = i
          L,      \* the row path stops after L qualifying rows
          Mutant

Rows == 1..N
Opens == 1..2
Kinds == {"none", "linked", "storage", "side"}
Vals == {"1", "2", "null", "other"}     \* "other": the value 1 in another type
Modes == {"copy", "held"}

VARIABLES kind, fail, qual, mode, val,       \* the inputs, chosen once
          o, phase, built, pMode, pLeaf, pDecl, pVal, kNull, kFb,
          outB, errB, drawsB, queryHeld

vars == <<kind, fail, qual, mode, val, o, phase, built, pMode, pLeaf, pDecl, pVal, kNull, kFb,
          outB, errB, drawsB, queryHeld>>

VNum(x) == IF x = "2" THEN 2 ELSE 1
\* the row path's comparison: NULL is UNKNOWN, another type is coerced
RefLeaf(x, i) == x # "null" /\ i > VNum(x)

\* ---------------------------------------------------------- reference ---
\* the row path over the chunk for open k: rows in order until L qualify; the kid is
\* evaluated on each reached row the leaf passes; a failing kid fails the query there
Pass(k, i) == RefLeaf(val[k], i) /\ qual[i] /\ ~(i \in fail /\ kind \in {"linked", "storage"})
QualBefore(k, i) == Cardinality({j \in Rows : j < i /\ Pass(k, j)})
Reached(k, i) == QualBefore(k, i) < L
ErrRow(k, i) == RefLeaf(val[k], i) /\ i \in fail /\ kind \in {"linked", "storage"}
NoErrBefore(k, i) == \A j \in Rows : j < i => ~ErrRow(k, j)
RefErr(k) == \E i \in Rows : Reached(k, i) /\ ErrRow(k, i)
RefOut(k) == IF RefErr(k) THEN {} ELSE {i \in Rows : Pass(k, i) /\ Reached(k, i)}
RefDraws(k) == IF kind = "side"
                 THEN Cardinality({i \in Rows : Reached(k, i) /\ RefLeaf(val[k], i) /\ NoErrBefore(k, i)})
                 ELSE 0

Init ==
  /\ kind \in Kinds /\ fail \in SUBSET Rows /\ qual \in [Rows -> BOOLEAN]
  /\ mode \in [Opens -> Modes] /\ val \in [Opens -> Vals]
  /\ o = 1 /\ phase = "open"
  /\ built = FALSE /\ pMode = "copy" /\ pLeaf = FALSE /\ pDecl = FALSE /\ pVal = "1"
  /\ kNull = FALSE /\ kFb = FALSE
  /\ outB = [k \in Opens |-> {}] /\ errB = [k \in Opens |-> FALSE] /\ drawsB = [k \in Opens |-> 0]
  /\ queryHeld = FALSE

\* scan_batch_open_internal: the kept plan when scan_batch_keep_matches, else eb_build_filter
KeepMatches == built /\ (pMode = mode[o] \/ Mutant = "keep_ignores_copy")
Open ==
  /\ phase = "open"
  /\ IF KeepMatches
       THEN UNCHANGED <<built, pMode, pLeaf, pDecl, pVal>>
       ELSE LET copy == mode[o] = "copy"
                \* expr_scan_pred_node_raw_info: a precomputed scalar subquery is a leaf when its
                \* value is not NULL and of the comparison's type
                leaf == val[o] \in {"1", "2"}
                \* a non-leaf precomputed subquery is a regu with xasl: a linked query
                linkedKid == kind = "linked" \/ ~leaf
                decl == \/ (kind = "side" /\ Mutant # "no_side_decline")
                        \/ (~copy /\ (linkedKid \/ kind = "storage"))
                        \/ (copy /\ linkedKid /\ Mutant # "no_linked_decline")
            IN /\ built' = TRUE /\ pMode' = mode[o] /\ pLeaf' = leaf /\ pDecl' = decl
               /\ pVal' = val[o]
  /\ phase' = "load"
  /\ UNCHANGED <<kind, fail, qual, mode, val, o, kNull, kFb, outB, errB, drawsB, queryHeld>>

\* eb_load_leaf_constants: the leaf reads the subquery's value of this open through its pointer
Load ==
  /\ phase = "load"
  /\ LET k == IF Mutant = "cache_at_build" THEN pVal ELSE val[o]
     IN /\ kNull' = (pLeaf /\ k = "null")
        /\ kFb' = (pLeaf /\ k = "other" /\ Mutant # "no_type_check")
  /\ phase' = "run"
  /\ UNCHANGED <<kind, fail, qual, mode, val, o, built, pMode, pLeaf, pDecl, pVal, outB, errB, drawsB, queryHeld>>

\* the batch's leaf on row i with the loaded constant (no_type_check: another type's bytes read as 0)
BLeaf(i) ==
  LET k == IF Mutant = "cache_at_build" THEN pVal ELSE val[o]
  IN IF kNull THEN FALSE
     ELSE IF k = "other" THEN i > 0
     ELSE i > VNum(k)

\* expr_batch_run + qexec_batch_scan_chain: the chunk evaluated as arrays, or handed back
Run ==
  /\ phase = "run"
  /\ LET batch   == ~pDecl /\ ~kFb
         evalRows == {i \in Rows : BLeaf(i)}
         failAny == kind \in {"linked", "storage"} /\ \E i \in evalRows : i \in fail
         \* a linked query that failed in the batch stays failed (XASL_FAILURE) after the fallback
         sticky  == batch /\ failAny /\ kind = "linked"
         bDraws  == IF batch /\ kind = "side" THEN Cardinality(evalRows) ELSE 0
         bOut    == {i \in Rows : BLeaf(i) /\ qual[i] /\ Cardinality({j \in Rows : j < i /\ BLeaf(j) /\ qual[j]}) < L}
         rowPath == ~batch \/ failAny
     IN /\ queryHeld' = (queryHeld \/ (batch /\ mode[o] = "held" /\ kind \in {"linked", "storage"}))
        /\ outB' = [outB EXCEPT ![o] = IF rowPath THEN (IF sticky THEN {} ELSE RefOut(o)) ELSE bOut]
        /\ errB' = [errB EXCEPT ![o] = IF rowPath THEN (sticky \/ RefErr(o)) ELSE FALSE]
        /\ drawsB' = [drawsB EXCEPT ![o] = bDraws + (IF rowPath THEN RefDraws(o) ELSE 0)]
  /\ IF o = 1 THEN o' = 2 /\ phase' = "open" ELSE o' = o /\ phase' = "done"
  /\ UNCHANGED <<kind, fail, qual, mode, val, built, pMode, pLeaf, pDecl, pVal, kNull, kFb>>

Done == phase = "done" /\ UNCHANGED vars
Next == Open \/ Load \/ Run \/ Done
Spec == Init /\ [][Next]_vars /\ WF_vars(Open \/ Load \/ Run)

\* ------------------------------------------------------------ properties ---
TypeOK == /\ o \in Opens /\ phase \in {"open", "load", "run", "done"}
          /\ kind \in Kinds /\ pMode \in Modes /\ pVal \in Vals

\* C4 (hornetmj review, PR body): an open's rows and error are the row path's
SameAnswer == \A k \in Opens : (phase = "done" \/ k < o) =>
                (outB[k] = RefOut(k) /\ errB[k] = RefErr(k))
\* C5 (PR body: a serial is drawn once per row, as develop): side effects as the row path's
SameDraws == \A k \in Opens : (phase = "done" \/ k < o) => drawsB[k] = RefDraws(k)
\* C8 (CBRD-28426 rule kept by qexec_batch_filter_eligible): no query or storage read
\* evaluated by the batch while the scan holds its page
NoQueryUnderHeldPage == ~queryHeld

Terminates == <>(phase = "done")

\* ------------------------------------------------------ inductive invariant ---
DeclOf(m, leaf) == \/ kind = "side"
                   \/ (m = "held" /\ (kind = "linked" \/ ~leaf \/ kind = "storage"))
                   \/ (m = "copy" /\ (kind = "linked" \/ ~leaf))
WellFormed ==
  /\ TypeOK /\ fail \in SUBSET Rows /\ qual \in [Rows -> BOOLEAN]
  /\ mode \in [Opens -> Modes] /\ val \in [Opens -> Vals]
  /\ outB \in [Opens -> SUBSET Rows] /\ errB \in [Opens -> BOOLEAN] /\ drawsB \in [Opens -> Int]
  /\ built \in BOOLEAN /\ pLeaf \in BOOLEAN /\ pDecl \in BOOLEAN /\ kNull \in BOOLEAN /\ kFb \in BOOLEAN
  /\ queryHeld \in BOOLEAN /\ \A k \in Opens : drawsB[k] >= 0
PlanState ==
  /\ (built => pLeaf = (pVal \in {"1", "2"}) /\ pDecl = DeclOf(pMode, pLeaf))
  /\ (phase \in {"load", "run"} => built /\ pMode = mode[o])
  /\ (phase = "run" => kNull = (pLeaf /\ val[o] = "null") /\ kFb = (pLeaf /\ val[o] = "other"))
  /\ (phase = "done" => o = 2)
  /\ (o = 1 => phase # "done")

IndInv ==
  /\ WellFormed
  /\ PlanState
  /\ SameAnswer
  /\ SameDraws
  /\ NoQueryUnderHeldPage

\* the chunk's size fixed (a set), the LIMIT over every value
CInit == N = 3 /\ L \in Nat /\ L >= 1 /\ Mutant = "none"

\* witnesses
NotBatchedPrecomp == ~(phase = "done" /\ ~pDecl /\ pLeaf /\ mode[2] = "copy" /\ kind = "storage")
NotKeptAcrossOpens == ~(phase = "done" /\ mode[1] = mode[2] /\ val[1] # val[2] /\ pLeaf /\ ~pDecl)
NotStorageFallback == ~(phase = "done" /\ kind = "storage" /\ ~pDecl /\ fail # {} /\ errB[2] = FALSE)
=============================================================================
