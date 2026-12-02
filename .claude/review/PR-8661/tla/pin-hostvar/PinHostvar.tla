---------------------------- MODULE PinHostvar ----------------------------
(* PR 8661 (CBRD-28165), head 7ef968e660: a scan-filter leaf that pins an auto-parameterized host variable
   (expr_compile.c).
   - Build (expr_scan_pred_build ()): a comparison whose decided converter turns only the right side into the left
     side's type, with a host variable right side of a pair expr_pin_hostvar_safe () admits, is marked
     rhs_pin_hostvar; the leaf compares same-typed sides.
   - Pin (expr_pred_pin_hostvar ()): if the leaf holds the value of this execution (pin_stamp_valid and pin_stamp ==
     the query id) it returns; otherwise it converts the bound value with the term's converter into pinned_rhs (NULL
     stays NULL), stamps it with the query id, valid iff the query id is not 0.
   - Row path (expr_scan_side_value ()): Pin, then compare with pinned_rhs.  Page batch: expr_scan_pred_prepare ()
     pins every such leaf, then eb_load_leaf_constants () loads pinned_rhs as the batch's constant, at every scan
     open (expr_batch_plan_reset_scan ()).
   - Reset (expr_scan_pred_reset () from qexec_clear_pred () on the final clear of qexec_clear_xasl (), on success
     and on error, and on a parallel worker's clone in task::finalize ()): the flag off, the value NULL.
   One leaf of one XASL clone, run by one thread at a time; the clone returns to the pool after each execution and
   another session's execution may draw it with the same query id (each transaction counts its own). *)
EXTENDS Integers

\* apalache-type: Mutant Str
\* apalache-type: E Int
\* apalache-type: O Int
\* apalache-type: R Int
\* apalache-type: Qids Set(Int)
\* apalache-type: Vals Set(Int)
\* apalache-type: ex Int
\* apalache-type: qid Int
\* apalache-type: bv Int
\* apalache-type: running Bool
\* apalache-type: opens Int
\* apalache-type: rows Int
\* apalache-type: path Str
\* apalache-type: pinValid Bool
\* apalache-type: pinStamp Int
\* apalache-type: pinned Int
\* apalache-type: batchConst Int
\* apalache-type: convs Int
\* apalache-type: wrong Bool
\* apalache-type: overConv Bool
\* apalache-type: convFail Bool
\* apalache-type: reused Bool

\* values: NullV is a NULL bind, Bad a value whose conversion fails, Empty the leaf's value after a reset; any other
\* integer is a bound value, whose conversion the model writes as the value itself
NullV == 0
Empty == -1
Bad == 9

\* Mutant: "none" (head) | "merge-base" (de4bb116e5: the leaf is interpreted, the bound value converted on every row)
\* | "no-reset" (expr_scan_pred_reset () leaves the pin) | "no-prepare" (the batch loads its constant without
\* expr_scan_pred_prepare ()'s pin) | "unsafe-pair" (expr_pin_hostvar_safe () admits a conversion that can fail)
\* | "stamp-ignored" (a valid pin is kept whatever the query id, and the reset is gone too: either one alone keeps
\* the answer, cubrid-tla P74)
CONSTANTS E,      \* executions that draw the clone
  O,              \* scan opens per execution (a correlated subquery reopens its scan)
  R,              \* rows per scan open
  Qids,           \* query ids an execution may carry (0: no identity)
  Vals,           \* bound values
  Mutant

VARIABLES ex, qid, bv, running, opens, rows, path, pinValid, pinStamp, pinned, batchConst, convs, wrong, overConv,
  convFail, reused

vars == <<ex, qid, bv, running, opens, rows, path, pinValid, pinStamp, pinned, batchConst, convs, wrong, overConv,
  convFail, reused>>

BindVals == IF Mutant = "unsafe-pair" THEN Vals \cup {Bad} ELSE Vals

Init ==
  /\ ex = 1 /\ qid = 0 /\ bv = NullV /\ running = FALSE /\ opens = 0 /\ rows = 0 /\ path = "row"
  /\ pinValid = FALSE /\ pinStamp = 0 /\ pinned = Empty /\ batchConst = Empty /\ convs = 0
  /\ wrong = FALSE /\ overConv = FALSE /\ convFail = FALSE /\ reused = FALSE

\* the execution starts on a clone drawn from the pool: its query id and its bound value
Start ==
  /\ ex <= E /\ ~running
  /\ \E q \in Qids, v \in BindVals :
       /\ qid' = q /\ bv' = v
       \* the clone's stamp is the query id of this execution, left by an earlier one (its flag off since the reset)
       /\ reused' = (reused \/ (ex > 1 /\ pinStamp = q /\ q # 0))
  /\ running' = TRUE /\ opens' = 0 /\ rows' = 0 /\ convs' = 0
  /\ UNCHANGED <<ex, path, pinValid, pinStamp, pinned, batchConst, wrong, overConv, convFail>>

\* expr_pred_pin_hostvar (): the pin's next values as a record
\* @type: () => {valid: Bool, stamp: Int, val: Int, conv: Bool};
PinNext ==
  IF pinValid /\ (pinStamp = qid \/ Mutant = "stamp-ignored")
  THEN [valid |-> pinValid, stamp |-> pinStamp, val |-> pinned, conv |-> FALSE]
  ELSE [valid |-> (qid # 0), stamp |-> qid, val |-> bv, conv |-> TRUE]

\* a scan opens: the batch pins (expr_scan_pred_prepare ()) and loads the constant; the row path does nothing yet
OpenScan ==
  /\ running /\ opens < O /\ (opens = 0 \/ rows = R)
  /\ \E p \in (IF Mutant = "merge-base" THEN {"row"} ELSE {"row", "batch"}) :
       /\ path' = p
       /\ IF p = "batch"
            THEN LET pn == PinNext
                 IN IF Mutant = "no-prepare"
                      THEN /\ batchConst' = pinned
                           /\ UNCHANGED <<pinValid, pinStamp, pinned, convs, overConv, convFail>>
                      ELSE /\ pinValid' = pn.valid /\ pinStamp' = pn.stamp /\ pinned' = pn.val
                           /\ batchConst' = pn.val
                           /\ convs' = IF pn.conv THEN convs + 1 ELSE convs
                           /\ overConv' = (overConv \/ (pn.conv /\ qid # 0 /\ convs >= 1))
                           /\ convFail' = (convFail \/ (pn.conv /\ bv = Bad))
            ELSE UNCHANGED <<pinValid, pinStamp, pinned, batchConst, convs, overConv, convFail>>
  /\ opens' = opens + 1 /\ rows' = 0
  /\ UNCHANGED <<ex, qid, bv, running, wrong, reused>>

\* one row compares: the batch reads its constant; the row path pins on use (expr_scan_side_value ()); the
\* merge-base interpreter converts the bound value on every row
Row ==
  /\ running /\ opens >= 1 /\ rows < R
  /\ IF Mutant = "merge-base"
       THEN /\ convs' = convs + 1
            /\ overConv' = (overConv \/ (qid # 0 /\ convs >= 1))
            /\ UNCHANGED <<pinValid, pinStamp, pinned, wrong, convFail>>
       \* a batch chunk handed back to the row path (eb_fallback ()) evaluates its rows by the row path
       ELSE \E how \in (IF path = "batch" THEN {"batch", "row"} ELSE {"row"}) :
         IF how = "batch"
         THEN /\ wrong' = (wrong \/ batchConst # bv)
              /\ UNCHANGED <<pinValid, pinStamp, pinned, convs, overConv, convFail>>
         ELSE LET pn == PinNext
              IN /\ pinValid' = pn.valid /\ pinStamp' = pn.stamp /\ pinned' = pn.val
                 /\ convs' = IF pn.conv THEN convs + 1 ELSE convs
                 /\ overConv' = (overConv \/ (pn.conv /\ qid # 0 /\ convs >= 1))
                 /\ convFail' = (convFail \/ (pn.conv /\ bv = Bad))
                 /\ wrong' = (wrong \/ pn.val # bv)
  /\ rows' = rows + 1
  /\ UNCHANGED <<ex, qid, bv, running, opens, path, batchConst, reused>>

\* the final clear of the execution, its error included: expr_scan_pred_reset ()
End ==
  /\ running /\ opens >= 1
  /\ running' = FALSE /\ ex' = ex + 1
  /\ IF Mutant \in {"no-reset", "stamp-ignored"}
       THEN UNCHANGED <<pinValid, pinStamp, pinned>>
       ELSE /\ pinValid' = FALSE /\ pinned' = Empty /\ UNCHANGED pinStamp
  /\ UNCHANGED <<qid, bv, opens, rows, path, batchConst, convs, wrong, overConv, convFail, reused>>

Done == ex > E /\ UNCHANGED vars

Next == Start \/ OpenScan \/ Row \/ End \/ Done
Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
TypeOK ==
  /\ ex \in 1..(E + 1) /\ qid \in Qids /\ bv \in BindVals \cup {NullV} /\ running \in BOOLEAN
  /\ opens \in 0..O /\ rows \in 0..R /\ path \in {"row", "batch"} /\ pinValid \in BOOLEAN /\ pinStamp \in Qids
  /\ pinned \in BindVals \cup {NullV, Empty} /\ batchConst \in BindVals \cup {NullV, Empty} /\ convs \in 0..(O * (R + 1))
  /\ wrong \in BOOLEAN /\ overConv \in BOOLEAN /\ convFail \in BOOLEAN /\ reused \in BOOLEAN

\* C1 (PR Purpose "결과는 같습니다"): every row compares with the execution's bound value converted, as the interpreter
\* converts it on every row
SameAnswer == ~wrong
\* C2 (PR Implementation, reset): no execution reads another execution's value, the one of another session that drew
\* the clone with the same query id included -- part of SameAnswer, stated for the reset mutant
\* C3 (JIRA Expected Result, PR Purpose; a cost claim): an execution with a query id converts the bound value once
OncePerExecution == ~overConv
\* C4 (PR Implementation, expr_pin_hostvar_safe ()): no pinned conversion fails at execution (the assert (false) branch)
NoConvFail == ~convFail

NotReused == ~reused
NotBatchSecondOpen == ~(path = "batch" /\ opens = 2 /\ convs = 1)

IndInv ==
  /\ TypeOK
  /\ SameAnswer
  /\ OncePerExecution
  /\ NoConvFail
  /\ (~running => (~pinValid /\ pinned = Empty))
  /\ (running /\ pinValid => (pinStamp = qid /\ pinned = bv /\ qid # 0))
  /\ (running /\ path = "batch" /\ opens >= 1 => batchConst = bv)
  /\ (running /\ qid # 0 /\ convs >= 1 => (pinValid /\ convs = 1))
  /\ (running /\ qid # 0 /\ pinValid => convs = 1)
  /\ (opens = 0 => convs = 0)
  /\ (running => ex <= E)
  /\ (running => pinned \in {Empty, bv})
  /\ (running /\ qid # 0 /\ ((path = "batch" /\ opens >= 1) \/ rows >= 1) => pinValid)
  /\ (opens >= 1 => convs <= opens + (opens - 1) * R + rows)

QidsSmall == {0, 1, 2}
ValsSmall == {NullV, 1, 2}
QidsScale == {0, 1, 2, 3}
ValsScale == {NullV, 1, 2, 3}

CInit == E = 2 /\ O = 2 /\ R = 2 /\ Qids = {0, 1, 2} /\ Vals = {NullV, 1, 2} /\ Mutant = "none"
=============================================================================
