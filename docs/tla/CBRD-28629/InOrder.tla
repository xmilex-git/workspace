------------------------------- MODULE InOrder -------------------------------
(* CBRD-28629: the order in which a scan evaluates the conditions of an IN, = ANY or NOT IN subquery the rewriter
   unnested into a SEMI / ANTI JOIN (qo_rewrite_exists_semi_anti): the subquery's WHERE conjuncts and the equality
   lhs = item it synthesizes from the select list item.

   One behavior is one outer row's probe of the inner table: the inner scan reads the inner rows in order and
   evaluates the conjuncts of its predicate in the order make_pred_from_bitset gives them (pred_order descending,
   then selectivity ascending); a false conjunct ends the row (the AND short-circuits, eval_pred); the item raises
   its error on a row whose value its operator rejects (a BIT bind of t.s + ?, a division by zero); the semi join
   ends at the first row that matches. The subquery's own meaning (Ref): the item is computed only on the rows the
   WHERE keeps. The scan is one thread over its own rows: no shared state. *)
EXTENDS Naturals, FiniteSets

CONSTANTS Mutant, NRows

\* Types for Apalache (tools/tla/apalache-types writes them into the declarations).
\* apalache-type: Mutant Str
\* apalache-type: NRows Int
\* apalache-type: rows Int -> { keep: Bool, raises: Bool, match: Bool }
\* apalache-type: out Str

Mutants == {"none", "eq_first", "where_after_join"}
ASSUME Mutant \in Mutants /\ NRows \in Nat

VARIABLES rows, out
vars == <<rows, out>>

\* an inner row: whether the subquery's WHERE keeps it, whether the item raises on it, whether lhs = item holds
Row == [keep : BOOLEAN, raises : BOOLEAN, match : BOOLEAN]
Answers == {"none", "error", "match", "nomatch"}

(* The order the change gives: the subquery's WHERE conjuncts one pred_order above the synthesized equality
   (pt_set_pred_order); eq_first is develop's, where the equality's lower selectivity puts it first;
   where_after_join moves the WHERE conjuncts out of the inner scan into a filter over the semi join's output, so the
   scan stops at the first row whose equality holds and the filter then drops it when the WHERE does not keep it. *)
WhereFirst == Mutant \notin {"eq_first", "where_after_join"}

\* the outcome of one inner row in the scan: it stops the scan ("error", "match") or the scan goes on ("skip")
\* @type: ({ keep: Bool, raises: Bool, match: Bool }) => Str;
RowEval(r) ==
  IF WhereFirst
    THEN (IF ~r.keep THEN "skip" ELSE IF r.raises THEN "error" ELSE IF r.match THEN "match" ELSE "skip")
    ELSE IF Mutant = "where_after_join"
      THEN (IF r.raises THEN "error" ELSE IF r.match THEN (IF r.keep THEN "match" ELSE "nomatch") ELSE "skip")
    ELSE (IF r.raises THEN "error" ELSE IF r.keep /\ r.match THEN "match" ELSE "skip")

\* the probe's answer: the first row in scan order that stops it
\* @type: (Int -> { keep: Bool, raises: Bool, match: Bool }) => Str;
Scan(rs) ==
  LET stops == {i \in 1..NRows : RowEval(rs[i]) # "skip"} IN
    IF stops = {} THEN "nomatch" ELSE RowEval(rs[CHOOSE i \in stops : \A j \in stops : i <= j])

Init ==
  /\ rows \in [1..NRows -> Row]
  /\ out = "none"

\* The outer row probes the inner table (qexec_execute_mainblock over the semi join's inner scan).
Probe ==
  /\ out = "none"
  /\ out' = Scan(rows)
  /\ UNCHANGED rows

\* The probe is answered.
Done == out # "none" /\ UNCHANGED vars

Next == Probe \/ Done

Spec == Init /\ [][Next]_vars

---------------------------------------------------------------------------
TypeOK ==
  /\ rows \in [1..NRows -> Row]
  /\ out \in Answers

\* C8: the probe raises the item's error only when a row the subquery's WHERE keeps raises it.
NoDroppedRowError == out = "error" => \E i \in 1..NRows : rows[i].keep /\ rows[i].raises
\* C9: a probe that raises nothing matches exactly when a row the WHERE keeps matches.
SameMatch == out \in {"match", "nomatch"} => ((out = "match") = (\E i \in 1..NRows : rows[i].keep /\ rows[i].match))

IndInv ==
  /\ TypeOK
  /\ out # "none" => out = Scan(rows)
  /\ NoDroppedRowError
  /\ SameMatch

\* Apalache's inductive check binds the constants here.
CInit ==
  /\ Mutant = "none"
  /\ NRows = 3

---------------------------------------------------------------------------
\* Witnesses: outcomes that must be reachable.
\* a row the WHERE drops would raise (the ticket's empty IN with a BIT bind, 1 / (t.id - 1) on t.id = 1): no error
NotDroppedRaiseQuiet ==
  ~(out \in {"match", "nomatch"} /\ \E i \in 1..NRows : ~rows[i].keep /\ rows[i].raises)
\* a row the WHERE keeps raises: the item's error (the IN over rows with a BIT bind)
NotKeptRaiseError == ~(out = "error")
=============================================================================
