---------------------------- MODULE MedianDistinct ----------------------------
(***************************************************************************)
(* PR 8578 (CBRD-26846 follow-up) review model, head 2f8106c5b.  One       *)
(* aggregate of a BUILDVALUE_OPT parallel heap scan over a few rows:       *)
(* MEDIAN or SUM, DISTINCT or ALL, on an operand of one type.  Each of two *)
(* workers writes its rows into its clone's list or accumulator            *)
(* (result_handler::write -> qfile_add_values_tuple_to_list, or           *)
(* accumulate_node), finalize_node chains the worker lists into the main  *)
(* aggregate, and qdata_finalize_aggregate_list reads the main list in its *)
(* column layout, distinct for a DISTINCT aggregate.  A second statement  *)
(* then finds its plan in the XASL cache by the printed text               *)
(* (pt_print_function).  A list element is [v, t, c]: a value, the type   *)
(* it was encoded with, and how many rows it stands for.  The interpolation *)
(* itself is left out: a MEDIAN is a function of the value counts it reads. *)
(***************************************************************************)
EXTENDS Integers, Sequences, FiniteSets

\* apalache-type: Rows Seq(Int)
\* apalache-type: Mutant Str
\* apalache-type: stage Str
\* apalache-type: f Str
\* apalache-type: opt Str
\* apalache-type: typ Str
\* apalache-type: bad Bool
\* apalache-type: asg Int -> Str
\* apalache-type: written Set(Int)
\* apalache-type: wl Str -> Set({v: Int, t: Str, c: Int})
\* apalache-type: peek Str
\* apalache-type: err Bool
\* apalache-type: res Set({v: Int, c: Int})
\* apalache-type: q2 Str
\* apalache-type: res2 Str
\* apalache-type: NRows Int
CONSTANTS Rows, NRows, Mutant
ASSUME Len(Rows) = NRows
ASSUME Mutant \in {"none", "merge-base", "in-place-cast", "distinct-to-accumulate", "merge-base-print"}

N == NRows
Workers == {"w1", "w2"}
VARIABLES stage,  \* "write" -> "final" -> "second" -> "done"
  f,              \* "median" | "sum"
  opt,            \* "distinct" | "all"
  typ,            \* the operand type: "int" | "double" | "date" | "varchar"
  bad,            \* row 1 holds a string that is no number (varchar only)
  asg,            \* the worker each row is scanned by
  written,        \* rows the workers wrote
  wl,             \* each worker's list or accumulator: a set of [v, t, c]
  peek,           \* the type the shared peeked operand value holds after the aggregate read it
  err,            \* a worker raised an error (the scan stops, the leader adopts it)
  res,            \* the final value: a set of [v, c], or Err
  q2,             \* the second statement's DISTINCT option
  res2            \* the DISTINCT option of the plan the second statement ran
vars == <<stage, f, opt, typ, bad, asg, written, wl, peek, err, res, q2, res2>>

Err == {[v |-> -9, c |-> 0]}
NoBad == -1
\* the MEDIAN function domain (qdata_update_agg_interpolation_func_value_and_domain): DOUBLE for numbers and strings
FD(t) == IF t = "date" THEN "date" ELSE "double"
\* the column domain of a worker clone's list (qdata_aggregate_list_domain)
ListDom == IF f = "median" THEN FD(typ) ELSE typ
RowVal(i) == IF bad /\ i = 1 THEN NoBad ELSE Rows[i]

\* write (): the Q_DISTINCT branch that inserts the operand as it is
RawB(ff, oo) == oo = "distinct" /\ (ff # "median" \/ Mutant = "merge-base") /\ Mutant # "distinct-to-accumulate"
RawBranch == RawB(f, opt)

\* @type: (Set({v: Int, t: Str, c: Int}), Int, Str) => Bool;
Has(S, v, t) == \E e \in S : e.v = v /\ e.t = t
\* @type: (Set({v: Int, t: Str, c: Int}), Int, Str) => Set({v: Int, t: Str, c: Int});
Bump(S, v, t) == IF Has(S, v, t) THEN {IF e.v = v /\ e.t = t THEN [e EXCEPT !.c = e.c + 1] ELSE e : e \in S}
                 ELSE S \cup {[v |-> v, t |-> t, c |-> 1]}
\* a list opened with QFILE_FLAG_DISTINCT (initialize_node) keeps one tuple a value
\* @type: (Set({v: Int, t: Str, c: Int}), Int, Str, Bool) => Set({v: Int, t: Str, c: Int});
Ins(S, v, t, dist) == IF dist /\ Has(S, v, t) THEN S ELSE Bump(S, v, t)

Init ==
  /\ stage = "write"
  /\ f \in {"median", "sum"} /\ opt \in {"distinct", "all"} /\ typ \in {"int", "double", "date", "varchar"}
  /\ bad \in IF typ = "varchar" THEN BOOLEAN ELSE {FALSE}
  /\ asg \in [1..N -> Workers]
  /\ written = {} /\ wl = [w \in Workers |-> {}] /\ peek = typ /\ err = FALSE /\ res = {}
  /\ q2 = "none" /\ res2 = "none"

Write(i) ==
  /\ stage = "write" /\ i \notin written /\ ~err
  /\ LET w == asg[i]
         v == RowVal(i)
     IN IF RawBranch
          \* qfile_add_values_tuple_to_list (db_value_p): the operand as it is, into the DISTINCT list
          THEN /\ wl' = [wl EXCEPT ![w] = Ins(@, v, typ, TRUE)]
               /\ UNCHANGED <<err, peek>>
          ELSE IF f = "median"
          \* accumulate_node<PT_MEDIAN>: pr_clone_value, the cast to the function domain, the insert; a string
          \* that is no number fails the cast
          THEN IF v = NoBad
               THEN /\ err' = TRUE /\ UNCHANGED <<wl, peek>>
               ELSE /\ wl' = [wl EXCEPT ![w] = Ins(@, v, FD(typ), opt = "distinct")]
                    /\ peek' = IF Mutant = "in-place-cast" THEN FD(typ) ELSE peek
                    /\ UNCHANGED err
          \* accumulate_node<PT_SUM>: every row counts
          ELSE /\ wl' = [wl EXCEPT ![w] = Bump(@, v, typ)]
               /\ UNCHANGED <<err, peek>>
  /\ written' = written \cup {i}
  /\ UNCHANGED <<stage, f, opt, typ, bad, asg, res, q2, res2>>

\* the main list reads a tuple in its column layout: a tuple encoded with another type reads as another value
\* (debug: the qfile_value_body_size assert in the worker; release: the 4-byte INT read as an 8-byte DOUBLE)
\* @type: ({v: Int, t: Str, c: Int}) => Int;
Read(e) == IF e.t = ListDom THEN e.v ELSE -3
\* @type: (Str, Int) => Int;
CW(w, x) == LET S == {e \in wl[w] : Read(e) = x} IN IF S = {} THEN 0 ELSE (CHOOSE e \in S : TRUE).c
Cnt(x) == CW("w1", x) + CW("w2", x)
ReadVals == {Read(e) : e \in wl["w1"] \cup wl["w2"]}

\* write_finalize (finalize_node chains the lists) and qdata_finalize_aggregate_list (a DISTINCT list is sorted
\* distinct; a string that is no number fails SUM's coercion as it fails the serial one)
Final ==
  /\ stage = "write" /\ (written = 1..N \/ err)
  /\ res' = IF err \/ (f = "sum" /\ bad) THEN Err
            ELSE IF opt = "distinct" /\ (f = "median" \/ Mutant # "distinct-to-accumulate")
            THEN {[v |-> x, c |-> 1] : x \in ReadVals}
            ELSE {[v |-> x, c |-> Cnt(x)] : x \in ReadVals}
  /\ stage' = "second"
  /\ UNCHANGED <<f, opt, typ, bad, asg, written, wl, peek, err, q2, res2>>

\* pt_print_function: the printed text is the XASL cache key; a second MEDIAN statement on the same table finds the
\* first statement's plan when the texts are equal and runs it
Key(o) == IF o = "distinct" /\ Mutant \notin {"merge-base", "merge-base-print"} THEN "median(distinct a)"
          ELSE "median(a)"
Second ==
  /\ stage = "second"
  /\ q2' \in {"distinct", "all"}
  /\ res2' = IF f = "median" /\ Key(q2') = Key(opt) THEN opt ELSE q2'
  /\ stage' = "done"
  /\ UNCHANGED <<f, opt, typ, bad, asg, written, wl, peek, err, res>>

Done == stage = "done" /\ UNCHANGED vars
Next == (\E i \in 1..N : Write(i)) \/ Final \/ Second \/ Done
Spec == Init /\ [][Next]_vars

----------------------------------------------------------------------------
\* the serial answer (NO_PARALLEL_SCAN, qdata_evaluate_aggregate_list): DISTINCT reads each value once
RowCnt(x) == Cardinality({i \in 1..N : Rows[i] = x})
Ref == IF bad THEN Err
       ELSE IF opt = "distinct" THEN {[v |-> Rows[i], c |-> 1] : i \in 1..N}
       ELSE {[v |-> Rows[i], c |-> RowCnt(Rows[i])] : i \in 1..N}

\* C1: every tuple a worker puts into a list is encoded in the list's column domain
TypeMatch == \A w \in Workers : \A e \in wl[w] : e.t = ListDom
\* C2, C6: the parallel answer, or its error, is the serial one
ResultEquiv == stage \in {"second", "done"} => res = Ref
\* C5: the aggregate does not change the shared peeked operand another aggregate of the column reads
PeekIntact == peek = typ
\* C3: a statement runs a plan of its own DISTINCT option
CacheKey == stage = "done" /\ q2 # "none" => res2 = q2

Types == {"int", "double", "date", "varchar"}
TypeOK ==
  /\ stage \in {"write", "second", "done"}
  /\ f \in {"median", "sum"} /\ opt \in {"distinct", "all"} /\ typ \in Types
  /\ bad \in BOOLEAN /\ asg \in [1..N -> Workers] /\ written \in SUBSET (1..N) /\ err \in BOOLEAN
  /\ wl \in [Workers -> SUBSET [v : -1..9, t : Types, c : 1..N]]
  /\ peek \in Types
  /\ res \in SUBSET [v : -9..9, c : 0..N]
  /\ q2 \in {"none", "distinct", "all"} /\ res2 \in {"none", "distinct", "all"}

\* stage conjuncts
StageWrite == stage = "write" => res = {} /\ q2 = "none" /\ res2 = "none"
StageSecond == stage = "second" => q2 = "none" /\ res2 = "none"
BadOnlyVarchar == bad => typ = "varchar"
\* each worker's list is exactly what its written rows make (a failed cast inserts nothing)
Kept(w) == {i \in written : asg[i] = w /\ ~(f = "median" /\ ~RawBranch /\ RowVal(i) = NoBad)}
Exp(w) == IF opt = "distinct" /\ (RawBranch \/ f = "median")
          THEN {[v |-> RowVal(i), t |-> IF RawBranch THEN typ ELSE FD(typ), c |-> 1] : i \in Kept(w)}
          ELSE {[v |-> RowVal(i), t |-> IF f = "median" THEN FD(typ) ELSE typ,
                 c |-> Cardinality({j \in Kept(w) : RowVal(j) = RowVal(i)})] : i \in Kept(w)}
ListRows == \A w \in Workers : wl[w] = Exp(w)
\* a worker fails only on the cast of the string that is no number, and then writes no other row
ErrIff == err = (bad /\ f = "median" /\ ~RawBranch /\ 1 \in written)

IndInv ==
  /\ TypeOK
  /\ StageWrite
  /\ StageSecond
  /\ BadOnlyVarchar
  /\ ListRows
  /\ ErrIff
  /\ TypeMatch
  /\ PeekIntact
  /\ ResultEquiv
  /\ CacheKey

\* @type: Seq(Int);
CInitRows == <<1, 2, 2>>
CInit ==
  /\ Rows = CInitRows
  /\ NRows = 3
  /\ Mutant = "none"

\* witnesses
NotTwoWorkers == ~(stage = "done" /\ wl["w1"] # {} /\ wl["w2"] # {})
NotCastError == ~(stage = "done" /\ err)
NotSameValueTwoWorkers == ~(stage = "done" /\ opt = "distinct" /\ f = "median"
                            /\ \E e1 \in wl["w1"], e2 \in wl["w2"] : e1.v = e2.v)
NotCacheHit == ~(stage = "done" /\ f = "median" /\ q2 = opt)

\* @type: Seq(Int);
MainRows == <<1, 2, 2>>
\* @type: Seq(Int);
ScaleRows == <<1, 2, 2, 3>>
=============================================================================
