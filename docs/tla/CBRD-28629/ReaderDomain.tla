---------------------------- MODULE ReaderDomain ----------------------------
(* CBRD-28629: the domain XASL generation gives the readers of an aggregate's or an analytic function's value,
   and the plan's load check (stx_map_stream_to_xasl) that refuses a plan holding a domain left to the values.

   One behavior is one client session of a typed plan per bind type signature: XASL generation compiles a function
   over an operand into a plan (Compile), and the server loads and runs a plan over a table with or without rows
   (Exec). Every step is a pure function of the plan's input class on one thread: no shared state, no concurrency.

   Input class of a compilation:
     fn    "extreme" MIN / MAX; "copy" FIRST_VALUE, LAST_VALUE, NTH_VALUE, LAG, LEAD (the function yields its
           operand's values, or LEAD / LAG's default coerced into the function's domain); "count" COUNT
     kind  "aggregate" (pt_function_to_regu) or "analytic" (pt_decide_analytic_domains, the analytic lists)
     pt    the parse tree domain of the function node (pt_xasl_node_to_domain): "var" a variable type, "leave" a
           string type whose collation type checking left to the values (LEAVE / ENFORCE), "str" a string type
           in a NORMAL collation, "num" any other fixed type
     op    the operand's domain after pt_decide_node_domain: "fail" an operator that rejects its operands' types
           (VARCHAR + BIT): the NULL domain, and the row that computes it raises the error (arith->fails);
           "nullval" the NULL domain of an operand every row gives NULL; "str"; "num"
   Domains a plan carries: "var", "leave" (undecided: the load check counts them), "str", "num", "null";
   a decision is "none" when pt_decide_function_domain returns NULL (the function keeps its parse tree domain). *)
EXTENDS Naturals, FiniteSets

CONSTANTS Mutant, NComp

\* Types for Apalache (tools/tla/apalache-types writes them into the declarations).
\* apalache-type: Mutant Str
\* apalache-type: NComp Int
\* apalache-type: plans Set({ fn: Str, kind: Str, pt: Str, op: Str })
\* apalache-type: outs Set({ fn: Str, kind: Str, pt: Str, op: Str, rows: Int, ans: Str })
\* apalache-type: nComp Int

Fns == {"extreme", "copy", "count"}
Kinds == {"aggregate", "analytic"}
PtDoms == {"var", "leave", "str", "num"}
Ops == {"fail", "nullval", "str", "num"}
Doms == {"var", "leave", "str", "num", "null"}
Answers == {"refused", "empty", "error", "values"}
Rows == {0, 1}

Mutants == {"none", "dev_function_reader", "null_only", "no_null_producer", "final_from_parse_tree", "no_row_raise",
            "producer_str", "reader_takes_operand", "option_reader_str", "no_copy_retype", "no_string_read",
            "no_branch_declared", "conv_any"}
ASSUME Mutant \in Mutants /\ NComp \in Nat

VARIABLES plans, outs, nComp
vars == <<plans, outs, nComp>>

(* Which input classes XASL generation meets: a COUNT is an integer whatever its operand; an aggregate is a
   MIN / MAX or a COUNT (GROUP_CONCAT and the rest read their operand through other rules). A string node whose
   collation type checking left to the values can be decided any type: t.s + ? is a concatenation for a string
   bind, an addition (DOUBLE) for a number, a DATE for a date and NULL for a BIT (pt_decide_node_domain). *)
Meets(fn, kind, pt, op) ==
  /\ fn = "count" => pt = "num"
  /\ kind = "aggregate" => fn # "copy"
  \* a copy function type checking typed a number has an argument it typed (only a string the values decide is
  \* retyped by a bind)
  /\ (fn = "copy" /\ pt = "num") => op # "str"

TypeOf(d) == IF d = "leave" THEN "str" ELSE d
Undecided(d) == d \in {"var", "leave"}

(* The operand's domain: a rejecting operator is NULL (pt_decide_node_domain: result.domain = &tp_Null_domain),
   or (producer_str, the alternative of typing it as pt_incompatible_collation_domain types a collation clash)
   the string type in its first string operand's collation. dev is develop's, whatever the variant. *)
OpDomV(op, dev) == IF op = "fail" THEN (IF Mutant = "producer_str" /\ ~dev THEN "str" ELSE "null")
                   ELSE IF op = "nullval" THEN "null" ELSE op

(* pt_extreme_operand_retyped: a MIN / MAX over an operand of another type than its compiled one, never NULL; the
   second change adds a copy function compiled into a string type over an operand the bind made of no string type
   (no_copy_retype: without it). dev is develop's. *)
Retyped(fn, pt, od, dev) ==
  /\ od # "null"
  /\ TypeOf(od) # TypeOf(pt)
  /\ \/ fn = "extreme"
     \/ fn = "copy" /\ TypeOf(pt) = "str" /\ ~dev
        \* null_only and option_reader_str are reader-rule alternatives without this clause: it guards the number
        \* class too (a LEAVE string over a number), so each mutant removes both protections
        /\ Mutant \notin {"no_copy_retype", "null_only", "option_reader_str"}

(* pt_decide_function_domain: none for a function type checking typed (a fixed parse tree domain, not retyped);
   else the rule types it by its operand (domain_resolve over the operand's domain): a COUNT is fixed already. *)
Decision(fn, pt, od, dev) == IF pt \in {"str", "num"} /\ ~Retyped(fn, pt, od, dev) THEN "none" ELSE od

\* the function's domain after the decision (func->domain / agg->domain)
FnDom(fn, pt, od, dev) == IF Decision(fn, pt, od, dev) = "none" THEN pt ELSE Decision(fn, pt, od, dev)

(* The type of the values the function yields: a MIN / MAX or a copy function its operand's values (the operator
   computes them in the operand's decided type), a COUNT an integer. *)
ValType(fn, op, dev) == IF fn = "count" THEN "num" ELSE TypeOf(OpDomV(op, dev))

(* pt_function_reader_domain (parse_tree, decided): the change adds the clause "a decided domain of no string type
   (NULL, a number, a date) decides a collation left to the values"; null_only is the first candidate, the NULL
   type alone; option_reader_str takes the parse tree's string type in a NORMAL collation instead. dev is
   develop's. *)
FRD(pt, d, dev) ==
  IF d = "none" THEN pt
  ELSE IF pt = "var" THEN d
  ELSE IF pt = "leave" /\ TypeOf(d) # "str" /\ (d = "null" \/ Mutant # "null_only") /\ ~dev
          /\ Mutant # "dev_function_reader"
    THEN (IF Mutant = "option_reader_str" THEN "str" ELSE d)
  ELSE IF pt = "leave" /\ d = "str" THEN "str"
  ELSE pt

(* pt_reader_domain (parse_tree, producer): its NULL clause is CBRD-28134's (develop has it). *)
PRD(pt, prod) ==
  IF pt = "var" THEN prod
  ELSE IF prod = "null" /\ pt = "leave" /\ Mutant # "no_null_producer" THEN prod
  ELSE IF prod \notin {"var", "null"} /\ TypeOf(prod) # TypeOf(pt) THEN prod
  ELSE IF pt = "leave" /\ prod = "str" THEN "str"
  ELSE pt

(* The readers of the function's value.
   aggregate (pt_function_to_regu): a MIN / MAX whose decided type differs from the parse tree's takes the
     decided domain; a parse tree domain left to the values takes pt_function_reader_domain.
   analytic: r0 = the initial outlist's column and the scan's load (pt_decide_analytic_domains' readers: the
     decided domain when retyped, pt_function_reader_domain else; untouched when there is no decision);
     r1 = the a_regu_list positions reading that column and the a_val_list slots they fill
     (pt_set_list_position_domains: pt_reader_domain); r2 = the final outlists' references into the a_val_list
     (pt_to_regu_variable's PT_POINTER branch: the slot's domain when it is fixed, the parse tree's else).
   reader_takes_operand: a reader typed by the operand instead of the function. *)
Readers(fn, kind, pt, op, dev) ==
  LET od == OpDomV(op, dev)
      d == Decision(fn, pt, od, dev)
      fd == FnDom(fn, pt, od, dev)
      agg == IF Mutant = "reader_takes_operand" /\ ~dev THEN od
             ELSE IF fn = "extreme" /\ TypeOf(fd) # TypeOf(pt) THEN fd
             ELSE IF Undecided(pt) THEN FRD(pt, fd, dev) ELSE pt
      r0 == IF Mutant = "reader_takes_operand" /\ ~dev THEN od
            ELSE IF d = "none" THEN pt
            ELSE IF Retyped(fn, pt, od, dev) THEN d ELSE FRD(pt, d, dev)
      r1 == PRD(pt, r0)
      r2 == IF Mutant = "final_from_parse_tree" \/ Undecided(r1) THEN pt ELSE r1
  IN IF kind = "aggregate" THEN [fd |-> fd, r0 |-> agg, r1 |-> agg, r2 |-> agg]
     ELSE [fd |-> fd, r0 |-> r0, r1 |-> r1, r2 |-> r2]

\* what stx_unpack_domain counts: the plan is refused at load (ER_QPROC_DOMAIN_UNRESOLVED) when any is undecided
\* @type: ({ fd: Str, r0: Str, r1: Str, r2: Str }) => Bool;
Refused(r) == Undecided(r.fd) \/ Undecided(r.r0) \/ Undecided(r.r1) \/ Undecided(r.r2)

(* The consumers of the function's value, which read the aggregate's reader or the analytic function's final
   reference (r2): "strarg" an argument every signature of a string function takes as a string (CONCAT, LPAD,
   LENGTH); "branch" NVL, IFNULL, COALESCE and NVL2, which return the value converted into their domain; "any" an
   argument of any type (TYPEOF, CAST, arithmetic, GREATEST). Declared is the type type checking gave the value: it
   cast nothing to a string around a value it typed a string. *)
Consumers == {"strarg", "branch", "any"}
Declared(pt) == TypeOf(pt)
\* @type: (Str, { fd: Str, r0: Str, r1: Str, r2: Str }) => Str;
ConsumerReader(kind, r) == IF kind = "aggregate" THEN r.r0 ELSE r.r2
(* pt_read_retyped_strings: the change converts a value type checking typed a string, read in another type, into
   that string at a string argument (no_string_read: without it; conv_any: at every argument); the converter is
   chosen from the reader's domain. dev is develop's. *)
Converts(c, pt, rt, dev) ==
  /\ ~dev
  /\ Declared(pt) = "str"
  /\ ~Undecided(rt)
  /\ TypeOf(rt) \notin {"str", "null"}
  /\ \/ c = "strarg" /\ Mutant # "no_string_read"
     \/ c = "any" /\ Mutant = "conv_any"
\* the type of the values a consumer reads
ConsumerInput(c, fn, kind, pt, op, dev) ==
  LET rt == ConsumerReader(kind, Readers(fn, kind, pt, op, dev)) IN
    IF Converts(c, pt, rt, dev) THEN "str" ELSE ValType(fn, op, dev)
(* The domain NVL, IFNULL, COALESCE and NVL2 take over the value and a literal of no string type: develop's character
   rule types it NULL when no operand carries a collation; the change types the value as its declared string
   (no_branch_declared: without it). *)
BranchDom(fn, kind, pt, op, dev) ==
  LET vt == ValType(fn, op, dev) IN
    IF Declared(pt) # "str" \/ vt \in {"str", "null"} THEN vt
    ELSE IF ~dev /\ Mutant # "no_branch_declared" THEN "str" ELSE "null"

(* The answer of a run. A refused plan runs no row (-1383). A table without rows gives an analytic query no row
   and an aggregate one NULL row; a row computes the operand, and a rejecting operator raises its error there
   (no_row_raise: one that raises nothing). Ref is the answer without the load check (11.4, and develop before
   CBRD-27510): the same rules. *)
Ref(kind, op, rows) ==
  IF rows = 0 THEN (IF kind = "aggregate" THEN "values" ELSE "empty")
  ELSE IF op = "fail" THEN "error" ELSE "values"
Answer(fn, kind, pt, op, rows) ==
  IF Refused(Readers(fn, kind, pt, op, FALSE)) THEN "refused"
  ELSE IF rows > 0 /\ op = "fail" /\ Mutant = "no_row_raise" THEN "values"
  ELSE Ref(kind, op, rows)

Init ==
  /\ plans = {}
  /\ outs = {}
  /\ nComp = 0

\* XASL generation compiles a function over an operand into a typed plan (xts_process_* pack its domains).
Compile(fn, kind, pt, op) ==
  /\ nComp < NComp
  /\ Meets(fn, kind, pt, op)
  /\ plans' = plans \cup {[fn |-> fn, kind |-> kind, pt |-> pt, op |-> op]}
  /\ nComp' = nComp + 1
  /\ UNCHANGED outs

\* The server loads the plan (stx_map_stream_to_xasl, its load check) and runs it over a table of rows rows.
Exec(p, rows) ==
  /\ p \in plans
  /\ outs' = outs \cup {[fn |-> p.fn, kind |-> p.kind, pt |-> p.pt, op |-> p.op, rows |-> rows,
                         ans |-> Answer(p.fn, p.kind, p.pt, p.op, rows)]}
  /\ UNCHANGED <<plans, nComp>>

\* The session ends once its compilations are spent.
Done == nComp = NComp /\ UNCHANGED vars

Next ==
  \/ \E fn \in Fns, kind \in Kinds, pt \in PtDoms, op \in Ops : Compile(fn, kind, pt, op)
  \/ \E p \in plans, rows \in Rows : Exec(p, rows)
  \/ Done

Spec == Init /\ [][Next]_vars

---------------------------------------------------------------------------
TypeOK ==
  /\ plans \in SUBSET [fn : Fns, kind : Kinds, pt : PtDoms, op : Ops]
  /\ outs \in SUBSET [fn : Fns, kind : Kinds, pt : PtDoms, op : Ops, rows : Rows, ans : Answers]
  /\ nComp \in 0..NComp

\* C1: every domain of a compiled plan is decided: the load check refuses none, so no run is refused.
LoadDecided == \A p \in plans : ~Refused(Readers(p.fn, p.kind, p.pt, p.op, FALSE))
NoRefusal == \A o \in outs : o.ans # "refused"
\* C2: a run answers as without the load check: no row - no row (analytic) or one NULL row (aggregate); a row
\* over a rejecting operator - its error.
SameAnswer == \A o \in outs : o.ans = Ref(o.kind, o.op, o.rows)
\* C3: a plan develop loads whose readers have the type of its values keeps develop's domains.
DevEquivalent ==
  \A p \in plans :
    LET dr == Readers(p.fn, p.kind, p.pt, p.op, TRUE)
        dvt == ValType(p.fn, p.op, TRUE) IN
      (~Refused(dr) /\ (dvt = "null" \/ \A x \in {dr.fd, dr.r0, dr.r1, dr.r2} : TypeOf(x) = dvt))
        => Readers(p.fn, p.kind, p.pt, p.op, FALSE) = dr
\* C4: the function's domain and every reader have the type of the values the function yields (or NULLs only).
ReaderTypeOK ==
  \A p \in plans :
    LET r == Readers(p.fn, p.kind, p.pt, p.op, FALSE)
        vt == ValType(p.fn, p.op, FALSE) IN
      vt = "null" \/ \A x \in {r.fd, r.r0, r.r1, r.r2} : Undecided(x) \/ TypeOf(x) = vt
\* C5: a string argument reads a value type checking typed a string as a string, converted from its values' type.
StringArgsReadStrings ==
  \A p \in plans :
    /\ Declared(p.pt) = "str" => ConsumerInput("strarg", p.fn, p.kind, p.pt, p.op, FALSE) \in {"str", "null"}
    /\ \A c \in Consumers :
         LET rt == ConsumerReader(p.kind, Readers(p.fn, p.kind, p.pt, p.op, FALSE)) IN
           Converts(c, p.pt, rt, FALSE) => TypeOf(rt) = ValType(p.fn, p.op, FALSE)
\* C6: NVL, IFNULL, COALESCE and NVL2 over a value type checking typed a string are a string, as the client reads them.
BranchDeclared ==
  \A p \in plans : (Declared(p.pt) = "str" /\ ValType(p.fn, p.op, FALSE) # "null")
                     => BranchDom(p.fn, p.kind, p.pt, p.op, FALSE) = "str"
\* C7: an argument of any type reads the values as they are (TYPEOF of MAX (t.s + ?) with a number is 'double').
AnyReadsValues ==
  \A p \in plans : ConsumerInput("any", p.fn, p.kind, p.pt, p.op, FALSE) = ValType(p.fn, p.op, FALSE)

IndInv ==
  /\ TypeOK
  /\ \A p \in plans : Meets(p.fn, p.kind, p.pt, p.op)
  /\ \A o \in outs : [fn |-> o.fn, kind |-> o.kind, pt |-> o.pt, op |-> o.op] \in plans
                     /\ o.ans = Answer(o.fn, o.kind, o.pt, o.op, o.rows)
  /\ LoadDecided
  /\ NoRefusal
  /\ SameAnswer
  /\ DevEquivalent
  /\ ReaderTypeOK
  /\ StringArgsReadStrings
  /\ BranchDeclared
  /\ AnyReadsValues

\* Apalache's inductive check binds the constants here.
CInit ==
  /\ Mutant = "none"
  /\ NComp \in Nat

---------------------------------------------------------------------------
\* Witnesses: outcomes that must be reachable.
\* the ticket's p2: an analytic function over a rejecting operand, a row: the operand's error
NotAnalyticFailError == ~(\E o \in outs : o.kind = "analytic" /\ o.op = "fail" /\ o.ans = "error")
\* the ticket's p1, p3, p4: the same without rows: no row
NotAnalyticFailEmpty == ~(\E o \in outs : o.kind = "analytic" /\ o.op = "fail" /\ o.ans = "empty")
\* a reader of a collation left to the values takes the decided one (MAX over a string bind)
NotCollated ==
  ~(\E p \in plans : p.pt = "leave" /\ p.op = "str" /\ Readers(p.fn, p.kind, p.pt, p.op, FALSE).r0 = "str")
\* a copy function over a string + number bind (FIRST_VALUE (t.s + ?) with 1) gives its readers the number type
NotCopyNumber ==
  ~(\E p \in plans : p.fn = "copy" /\ p.kind = "analytic" /\ p.pt = "leave" /\ p.op = "num"
                      /\ Readers(p.fn, p.kind, p.pt, p.op, FALSE).r2 = "num")
\* a string argument over MAX or a copy function of t.s + ? with a number bind reads a string (CONCAT gives '30')
NotStringArgConverted ==
  ~(\E p \in plans : p.fn \in {"extreme", "copy"} /\ Declared(p.pt) = "str" /\ ValType(p.fn, p.op, FALSE) = "num"
                     /\ Converts("strarg", p.pt, ConsumerReader(p.kind, Readers(p.fn, p.kind, p.pt, p.op, FALSE)),
                                  FALSE))
\* a copy function compiled into a string of a fixed collation over a number bind gives its readers the number type
NotCopyStrRetyped ==
  ~(\E p \in plans : p.fn = "copy" /\ p.pt = "str" /\ p.op = "num"
                     /\ Readers(p.fn, p.kind, p.pt, p.op, FALSE).r2 = "num")
\* develop types NVL, IFNULL, COALESCE and NVL2 over such a value NULL (Cannot coerce ... to domain "*NULL*")
NotDevBranchNull ==
  ~(\E p \in plans : BranchDom(p.fn, p.kind, p.pt, p.op, TRUE) = "null" /\ ValType(p.fn, p.op, TRUE) # "null")
\* develop refuses the ticket's plan (the defect is reachable in develop's rules)
NotDevRefused ==
  ~(\E p \in plans : p.kind = "analytic" /\ Refused(Readers(p.fn, p.kind, p.pt, p.op, TRUE)))
=============================================================================
