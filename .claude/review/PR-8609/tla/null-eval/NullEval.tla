------------------------------ MODULE NullEval ------------------------------
(* PR 8609 (CBRD-28029), head 9be024bb5: qo_expr_rejects_null () (query_rewrite_term.c) computes the set of truth
   values a WHERE term can take while the columns of one spec are NULL (the rows an outer join pads), and the outer
   join reduction (qo_rewrite_outerjoin) and the sort skip by an index (query_planner.c) act only when TRUE is not in
   it.  The model enumerates the terms of a small grammar, evaluates each concretely in three-valued logic with the
   target column NULL and every value of the other columns, and checks that the abstract set of qo_null_eval_* holds
   every concrete value (soundness), so a term it calls null-rejecting is never TRUE on a padded row.
   A decision table: Init picks a term, one step evaluates, the invariants judge. *)
EXTENDS Naturals, FiniteSets, Sequences

CONSTANTS Mutant,  \* "none" | "strict-nullif" | "isfalse-rejects" | "notbetween-strict" | "row-some-ne"
                   \* | "row-all-ignored" | "notin-strict-empty"
  Parts            \* the terms checked, as a tuple of sets (TLC unions of large sets of records are quadratic)

VARIABLES term, phase, sound, rejects
vars == <<term, phase, sound, rejects>>

\* ---- the grammar: a node is [op, args]; leaves: t (target column, NULL), c and d (other nullable columns),
\* k0 / k1 (constants), nul (NULL literal)
Leaf(o) == [op |-> o, args |-> <<>>]
N1(o, a) == [op |-> o, args |-> <<a>>]
N2(o, a, b) == [op |-> o, args |-> <<a, b>>]
N3(o, a, b, c) == [op |-> o, args |-> <<a, b, c>>]
N4(o, a, b, c, d) == [op |-> o, args |-> <<a, b, c, d>>]

Envs == [c : {"N", "0", "1"}, d : {"N", "0", "1"}]

\* ---- concrete three-valued semantics (values N, 0, 1; truth T, F, U)
Not3(p) == IF p = "T" THEN "F" ELSE IF p = "F" THEN "T" ELSE "U"
And3(p, q) == IF p = "F" \/ q = "F" THEN "F" ELSE IF p = "U" \/ q = "U" THEN "U" ELSE "T"
Or3(p, q) == IF p = "T" \/ q = "T" THEN "T" ELSE IF p = "U" \/ q = "U" THEN "U" ELSE "F"
Xor3(p, q) == IF p = "U" \/ q = "U" THEN "U" ELSE IF p = q THEN "F" ELSE "T"
Eq3(a, b) == IF a = "N" \/ b = "N" THEN "U" ELSE IF a = b THEN "T" ELSE "F"
Lt3(a, b) == IF a = "N" \/ b = "N" THEN "U" ELSE IF a = "0" /\ b = "1" THEN "T" ELSE "F"
Le3(a, b) == Or3(Lt3(a, b), Eq3(a, b))

RECURSIVE CE(_, _)
CE(e, env) ==
  LET o == e.op
      A(i) == CE(e.args[i], env)
  IN IF o = "t" THEN "N" ELSE IF o = "c" THEN env.c ELSE IF o = "d" THEN env.d
     ELSE IF o = "k0" THEN "0" ELSE IF o = "k1" THEN "1" ELSE IF o = "nul" THEN "N"
     \* values
     ELSE IF o = "plus" THEN (IF A(1) = "N" \/ A(2) = "N" THEN "N" ELSE IF A(1) = A(2) THEN "0" ELSE "1")
     ELSE IF o = "nullif" THEN (IF A(1) = "N" THEN "N" ELSE IF A(2) # "N" /\ A(1) = A(2) THEN "N" ELSE A(1))
     ELSE IF o = "coalesce" THEN (IF A(1) # "N" THEN A(1) ELSE A(2))
     ELSE IF o = "case" THEN (IF A(1) = "T" THEN A(2) ELSE A(3))
     ELSE IF o = "cast" THEN A(1)
     \* predicates
     ELSE IF o = "eq" THEN Eq3(A(1), A(2))
     ELSE IF o = "lt" THEN Lt3(A(1), A(2))
     ELSE IF o = "isnull" THEN (IF A(1) = "N" THEN "T" ELSE "F")
     ELSE IF o = "isnotnull" THEN (IF A(1) = "N" THEN "F" ELSE "T")
     ELSE IF o = "between" THEN And3(Le3(A(2), A(1)), Le3(A(1), A(3)))
     ELSE IF o = "notbetween" THEN Not3(And3(Le3(A(2), A(1)), Le3(A(1), A(3))))
     ELSE IF o = "in" THEN Or3(Eq3(A(1), A(2)), Eq3(A(1), A(3)))
     ELSE IF o = "notin" THEN And3(Not3(Eq3(A(1), A(2))), Not3(Eq3(A(1), A(3))))
     \* x IN / NOT IN a subquery that returns no row (a constant false WHERE): FALSE / TRUE, even for a NULL x
     ELSE IF o = "inempty" THEN "F"
     ELSE IF o = "notinempty" THEN "T"
     ELSE IF o = "roweq" THEN And3(Eq3(A(1), A(3)), Eq3(A(2), A(4)))
     ELSE IF o = "rowne" THEN Not3(And3(Eq3(A(1), A(3)), Eq3(A(2), A(4))))
     ELSE IF o = "not" THEN Not3(A(1))
     ELSE IF o = "and" THEN And3(A(1), A(2))
     ELSE IF o = "or" THEN Or3(A(1), A(2))
     ELSE IF o = "xor" THEN Xor3(A(1), A(2))
     ELSE IF o = "istrue" THEN (IF A(1) = "T" THEN "T" ELSE "F")
     ELSE IF o = "isfalse" THEN (IF A(1) = "F" THEN "T" ELSE "F")
     ELSE IF o = "isunknown" THEN (IF A(1) = "U" THEN "T" ELSE "F")
     ELSE IF o = "isnottrue" THEN (IF A(1) = "T" THEN "F" ELSE "T")
     ELSE IF o = "isnotfalse" THEN (IF A(1) = "F" THEN "F" ELSE "T")
     ELSE (IF A(1) = "U" THEN "F" ELSE "T")   \* isnotunknown

\* ---- the abstract evaluation of the head (qo_null_eval, qo_null_eval_expr, qo_null_eval_row, qo_null_eval_combine)
UNK == {"U"}
NN == {"T", "F"}                 \* QO_NULL_EVAL_NOT_NULL
ANY == {"T", "F", "U"}
Map(s, ifT, ifF, ifU) == (IF "T" \in s THEN ifT ELSE {}) \cup (IF "F" \in s THEN ifF ELSE {})
                         \cup (IF "U" \in s THEN ifU ELSE {})
Combine(f(_, _), l, r) == {f(x, y) : x \in l, y \in r}
Strict(l, r) == IF l = UNK \/ r = UNK THEN UNK ELSE ANY

RECURSIVE HasT(_)
HasT(e) == e.op = "t" \/ \E k \in DOMAIN e.args : HasT(e.args[k])

RECURSIVE AE(_)
\* QO_NULL_ROW_*: how many elements of a row operand are known NULL (a row is given as two arguments here)
RowState(a, b) == LET na == (AE(a) = UNK) nb == (AE(b) = UNK)
                  IN IF na /\ nb THEN "all" ELSE IF na \/ nb THEN "some" ELSE "none"
RowCmp(op, x1, x2, y1, y2) ==
  LET rx == RowState(x1, x2) ry == RowState(y1, y2)
  IN IF Mutant # "row-all-ignored" /\ (rx = "all" \/ ry = "all") THEN UNK
     ELSE IF rx = "some" \/ ry = "some"
          THEN IF op = "eq" THEN {"F", "U"} ELSE IF Mutant = "row-some-ne" THEN {"F", "U"} ELSE {"T", "U"}
     ELSE ANY   \* the default: a row value is not NULL itself, STRICT (ANY, ANY)
AE(e) ==
  LET o == e.op
      B(i) == AE(e.args[i])
  IN IF o = "t" THEN UNK ELSE IF o \in {"c", "d"} THEN ANY
     ELSE IF o \in {"k0", "k1"} THEN NN ELSE IF o = "nul" THEN UNK
     ELSE IF o = "plus" THEN Strict(B(1), B(2))
     ELSE IF o = "nullif" THEN (IF Mutant = "strict-nullif" THEN Strict(B(1), B(2)) ELSE ANY)
     ELSE IF o \in {"coalesce", "case"} THEN ANY
     ELSE IF o = "cast" THEN Strict(B(1), ANY)   \* the default: NULL when the first operand is
     ELSE IF o \in {"eq", "lt"} THEN Strict(B(1), B(2))
     ELSE IF o = "isnull" THEN Map(B(1), {"F"}, {"F"}, {"T"})
     ELSE IF o = "isnotnull" THEN Map(B(1), {"T"}, {"T"}, {"F"})
     ELSE IF o \in {"between", "notbetween"} THEN
       LET v == Combine(And3, Strict(B(1), B(2)), Strict(B(1), B(3)))
       IN IF o = "between" THEN v
          ELSE IF Mutant = "notbetween-strict" THEN Strict(B(1), Strict(B(2), B(3)))
          ELSE Map(v, {"F"}, {"T"}, {"U"})
     ELSE IF o = "in" THEN Combine(Or3, Combine(Or3, {"F"}, Strict(B(1), B(2))), Strict(B(1), B(3)))
     ELSE IF o = "notin" THEN Combine(And3, Combine(And3, {"T"}, Strict(B(1), B(2))), Strict(B(1), B(3)))
     \* qo_null_eval_quantified: on_empty, before the left operand is looked at
     ELSE IF o = "inempty" THEN {"F"}
     ELSE IF o = "notinempty" THEN (IF Mutant = "notin-strict-empty" THEN Strict(B(1), ANY) ELSE {"T"})
     ELSE IF o \in {"roweq", "rowne"} THEN RowCmp(IF o = "roweq" THEN "eq" ELSE "ne", e.args[1], e.args[2], e.args[3], e.args[4])
     ELSE IF o = "not" THEN Map(B(1), {"F"}, {"T"}, {"U"})
     ELSE IF o = "and" THEN Combine(And3, B(1), B(2))
     ELSE IF o = "or" THEN Combine(Or3, B(1), B(2))
     ELSE IF o = "xor" THEN Combine(Xor3, B(1), B(2))
     ELSE IF o = "istrue" THEN Map(B(1), {"T"}, {"F"}, {"F"})
     ELSE IF o = "isfalse" THEN (IF Mutant = "isfalse-rejects" /\ HasT(e.args[1]) THEN UNK ELSE Map(B(1), {"F"}, {"T"}, {"F"}))
     ELSE IF o = "isunknown" THEN Map(B(1), {"F"}, {"F"}, {"T"})
     ELSE IF o = "isnottrue" THEN Map(Map(B(1), {"T"}, {"F"}, {"F"}), {"F"}, {"T"}, {"U"})
     ELSE IF o = "isnotfalse" THEN Map(Map(B(1), {"F"}, {"T"}, {"F"}), {"F"}, {"T"}, {"U"})
     ELSE Map(Map(B(1), {"F"}, {"F"}, {"T"}), {"F"}, {"T"}, {"U"})   \* isnotunknown

\* a concrete value is described by the abstract set: NULL by U, any other value by T or F
Covers(s, v) == IF v \in {"T", "F", "U"} THEN v \in s ELSE IF v = "N" THEN "U" \in s ELSE s \cap NN # {}

Init == (\E k \in DOMAIN Parts : term \in Parts[k]) /\ phase = "start" /\ sound = TRUE /\ rejects = FALSE

Eval ==
  /\ phase = "start"
  /\ sound' = \A env \in Envs : Covers(AE(term), CE(term, env))
  /\ rejects' = ("T" \notin AE(term))
  /\ phase' = "done"
  /\ UNCHANGED term

Next == Eval \/ (phase = "done" /\ UNCHANGED vars)
Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
\* C1 (PR body 5·6, JIRA items 5 and 6; qo_expr_rejects_null's comment): the abstract set holds every value the term
\* takes on a padded row, so an outer join reduced, or a sort skipped, by a term the function calls null-rejecting
\* loses no row
Sound == phase = "done" => sound
\* C1 as the reduction sees it: a term called null-rejecting is never TRUE on a padded row
RejectRight == phase = "done" => (rejects => \A env \in Envs : CE(term, env) # "T")
NoReject == ~rejects
TypeOK == phase \in {"start", "done"} /\ sound \in BOOLEAN /\ rejects \in BOOLEAN
IndInv == TypeOK /\ Sound /\ RejectRight /\ (phase = "start" => (sound /\ ~rejects))
\* inductiveness by TLC (Apalache cannot type the recursive term records): every state of IndInv, one step, IndInv again
IndInit == (\E k \in DOMAIN Parts : term \in Parts[k]) /\ phase \in {"start", "done"} /\ sound \in BOOLEAN /\ rejects \in BOOLEAN /\ IndInv
IndSpec == IndInit /\ [][Next]_vars

\* ---- the terms
Leaves == {Leaf(o) : o \in {"t", "c", "k0", "k1", "nul"}}
Vals == Leaves \cup {N1("cast", a) : a \in Leaves} \cup {N2(o, a, b) : o \in {"plus", "nullif", "coalesce"}, a \in Leaves, b \in Leaves}
        \cup {N3("case", N2("eq", a, b), x, y) : a \in {Leaf("t"), Leaf("c")}, b \in {Leaf("k1"), Leaf("nul")},
                                                  x \in Leaves, y \in Leaves}
Atoms == {N2(o, v, l) : o \in {"eq", "lt"}, v \in Vals, l \in Leaves}
         \cup {N1(o, v) : o \in {"isnull", "isnotnull"}, v \in Vals}
         \cup {N1(o, a) : o \in {"inempty", "notinempty"}, a \in Leaves}
         \cup {N3(o, a, b, c) : o \in {"between", "notbetween", "in", "notin"}, a \in Leaves, b \in Leaves, c \in Leaves}
         \cup {N4(o, a, b, c, d) : o \in {"roweq", "rowne"}, a \in {Leaf("t"), Leaf("c")}, b \in {Leaf("t"), Leaf("k1")},
                                   c \in {Leaf("k1"), Leaf("c")}, d \in {Leaf("k0"), Leaf("t")}}
SmallAtoms == {N2("eq", a, b) : a \in {Leaf("t"), Leaf("c")}, b \in {Leaf("k1"), Leaf("nul"), Leaf("d")}}
              \cup {N1("isnull", a) : a \in {Leaf("t"), Leaf("c")}}
Bools == {N2(o, p, q) : o \in {"and", "or", "xor"}, p \in SmallAtoms, q \in SmallAtoms}
IsOps == {"istrue", "isfalse", "isunknown", "isnottrue", "isnotfalse", "isnotunknown"}
AllParts == <<Atoms, {N1("not", a) : a \in Atoms}, {N1(o, a) : o \in IsOps, a \in Atoms}, {N1(o, b) : o \in IsOps, b \in Bools},
              Bools, {N1("not", b) : b \in Bools}>>
\* scale: two-level boolean terms over a wider atom set, and the IS tests of them
WideAtoms == SmallAtoms \cup {N3(o, a, b, c) : o \in {"between", "notbetween", "in", "notin"}, a \in {Leaf("t"), Leaf("c")},
                                               b \in {Leaf("k0"), Leaf("nul")}, c \in {Leaf("k1"), Leaf("d")}}
             \cup {N2("eq", N2("nullif", Leaf("t"), Leaf("k1")), Leaf("k1")), N2("lt", N1("cast", Leaf("t")), Leaf("k1"))}
WideBools == {N2(o, p, q) : o \in {"and", "or", "xor"}, p \in WideAtoms, q \in WideAtoms}
ScaleParts == AllParts \o <<WideBools, {N1(o, b) : o \in IsOps \cup {"not"}, b \in WideBools}>>
MustReject == {N2("eq", Leaf("t"), Leaf("k1")), N2("lt", N1("cast", Leaf("t")), Leaf("c")),
               N3("notin", Leaf("t"), Leaf("k1"), Leaf("k0")), N3("between", Leaf("t"), Leaf("k0"), Leaf("k1")),
               N4("roweq", Leaf("t"), Leaf("t"), Leaf("c"), Leaf("k0")), N4("rowne", Leaf("t"), Leaf("t"), Leaf("k1"), Leaf("k0")),
               N4("roweq", Leaf("t"), Leaf("k1"), Leaf("k1"), Leaf("k0"))}
\* C2 (PR body, review fix 30281506c): the terms the reduction must still use (a NULL comparison, NOT IN of a NULL, a
\* row with every element or one element NULL) are called null-rejecting, so the plan of develop is kept
Complete == phase = "done" => (term \in MustReject => rejects)
=============================================================================
