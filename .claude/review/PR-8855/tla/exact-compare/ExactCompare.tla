--------------------------- MODULE ExactCompare ---------------------------
(* qo_is_exact_compare_const () at PR 8855 head ae6d98d4d9 (query_rewrite_term.c; unchanged since r1 ec6a16d5fc but for
   DB_INTEGER_PRECISION / DB_BIGINT_PRECISION in place of 10 / 19), the decision
   that 'expr = val' fixes expr to one value.  Its two callers trust a TRUE answer:
   qo_is_constant_order_expr () drops the ORDER BY item, qo_reduce_equality_terms () replaces the
   column by the constant in the other terms.

   Inputs (Init picks every class): the expression type (type_enum), the NUMERIC precision
   (0 = no data_type), the constant node kind (PT_VALUE, PT_EXPR = a CAST wrapper, PT_HOST_VAR),
   its type_enum, whether it is an input host var with index >= 0, and the type of
   pt_host_var_position_domain () ("none" = NULL).  One step (Decide) computes the answer.
   Mutant = "base" is the merge-base b1c018bbcf function. *)
EXTENDS Naturals

CONSTANTS FltDig, DblDig, IntDig, BigDig, MaxNum, PrecSet, Mutant

\* apalache-type: FltDig Int
\* apalache-type: DblDig Int
\* apalache-type: IntDig Int
\* apalache-type: BigDig Int
\* apalache-type: MaxNum Int
\* apalache-type: PrecSet Set(Int)
\* apalache-type: Mutant Str
\* apalache-type: pc Str
\* apalache-type: expr Str
\* apalache-type: prec Int
\* apalache-type: vnode Str
\* apalache-type: vtype Str
\* apalache-type: hostok Bool
\* apalache-type: dom Str
\* apalache-type: res Bool

ASSUME Assm == /\ 0 < FltDig /\ FltDig < IntDig /\ IntDig <= DblDig /\ DblDig < BigDig /\ BigDig < MaxNum
               /\ PrecSet \subseteq 0..MaxNum
               /\ Mutant \in {"none", "base", "float_as_double", "no_flt_guard", "ignore_domain",
                              "untyped_exact", "bigint_15", "no_dt_numeric_zero", "string_inexact", "default_inexact", "stuck"}

VARIABLES pc, expr, prec, vnode, vtype, hostok, dom, res

vars == <<pc, expr, prec, vnode, vtype, hostok, dom, res>>

ExprTypes == {"smallint", "integer", "bigint", "numeric", "float", "double", "monetary", "varchar", "date"}
ValTypes == {"smallint", "integer", "bigint", "numeric", "float", "double", "monetary",
             "char", "varchar", "maybe", "null", "date"}
DomTypes == {"none", "smallint", "integer", "bigint", "numeric", "float", "double", "monetary",
             "char", "varchar", "null", "date"}
IntTypes == {"smallint", "integer", "bigint", "numeric"}
DblTypes == {"double", "monetary", "char", "varchar"}

\* the domain is looked up only for an input host var with index >= 0 (the trace logs dom only then)
HostTyped == vnode = "hostvar" /\ hostok /\ dom # "none"
EffType == IF HostTyped THEN dom ELSE vtype
Counted == expr \in {"integer", "bigint", "numeric"}

Digits ==
  IF expr = "integer" THEN IntDig
  ELSE IF expr = "bigint" THEN (IF Mutant = "bigint_15" THEN DblDig ELSE BigDig)
  ELSE IF expr = "numeric" THEN (IF prec = 0 THEN (IF Mutant = "no_dt_numeric_zero" THEN 0 ELSE MaxNum) ELSE prec)
  ELSE 0

\* digits an expression value can have (the claims read this, never the mutated Digits)
TrueDigits ==
  IF expr = "integer" THEN IntDig
  ELSE IF expr = "bigint" THEN BigDig
  ELSE IF expr = "numeric" THEN (IF prec = 0 THEN MaxNum ELSE prec)
  ELSE 0

\* head: switch on the expression type, the FLT_DIG guard, val_type from the position domain, switch on val_type
Head ==
  IF ~Counted THEN TRUE
  ELSE IF Mutant # "no_flt_guard" /\ Digits <= FltDig THEN TRUE
  ELSE LET t == IF Mutant = "ignore_domain" THEN vtype ELSE EffType
       IN IF t \in IntTypes THEN TRUE
          ELSE IF t = "float" THEN (IF Mutant = "float_as_double" THEN Digits <= DblDig ELSE FALSE)
          ELSE IF t \in DblTypes THEN (IF Mutant = "string_inexact" /\ t \in {"char", "varchar"}
                                       THEN FALSE ELSE Digits <= DblDig)
          ELSE IF Mutant = "untyped_exact" THEN Digits <= DblDig
          ELSE IF Mutant = "default_inexact" THEN FALSE
          ELSE vnode # "hostvar" /\ Digits <= DblDig

\* merge-base: only BIGINT/NUMERIC look at the constant; NUMERIC p <= DBL_DIG exact; a typed host var
\* is exact only for an integer or NUMERIC domain; else the constant's type_enum
Base ==
  IF expr \notin {"bigint", "numeric"} THEN TRUE
  ELSE IF expr = "numeric" /\ prec # 0 /\ prec <= DblDig THEN TRUE
  ELSE IF HostTyped THEN dom \in IntTypes
  ELSE vtype \in IntTypes

Decision == IF Mutant = "base" THEN Base ELSE Head

TypeOK ==
  /\ pc \in {"init", "done"}
  /\ expr \in ExprTypes
  /\ prec \in 0..MaxNum
  /\ vnode \in {"value", "expr", "hostvar", "name"}
  /\ vtype \in ValTypes
  /\ hostok \in BOOLEAN
  /\ dom \in DomTypes
  /\ res \in BOOLEAN

CInit ==
  /\ FltDig \in 1..20 /\ DblDig \in 1..40 /\ IntDig \in 1..40 /\ BigDig \in 1..40 /\ MaxNum \in 1..60
  /\ 0 < FltDig /\ FltDig < IntDig /\ IntDig <= DblDig /\ DblDig < BigDig /\ BigDig < MaxNum
  /\ PrecSet = {0}
  /\ Mutant = "none"

Init ==
  /\ pc = "init"
  /\ expr \in ExprTypes
  /\ prec \in IF expr = "numeric" THEN PrecSet ELSE {0}
  /\ vnode \in {"value", "expr", "hostvar", "name"}
  \* a host var node keeps PT_TYPE_MAYBE; a value, a session variable (PT_NAME) or a CAST carries its own type
  /\ vtype \in IF vnode = "hostvar" THEN {"maybe"} ELSE ValTypes \ {"maybe"}
  /\ hostok \in IF vnode = "hostvar" THEN BOOLEAN ELSE {FALSE}
  /\ dom \in IF hostok THEN DomTypes ELSE {"none"}
  /\ res = FALSE

\* the same input classes as a predicate, for the trace spec's Load
Legal(ex, pr, vn, vt, ho, dm) ==
  /\ ex \in ExprTypes
  /\ pr >= 0 /\ pr <= MaxNum /\ (ex # "numeric" => pr = 0)
  /\ vn \in {"value", "expr", "hostvar", "name"}
  /\ vt \in (IF vn = "hostvar" THEN {"maybe"} ELSE ValTypes \ {"maybe"})
  /\ ho \in (IF vn = "hostvar" THEN BOOLEAN ELSE {FALSE})
  /\ dm \in (IF ho THEN DomTypes ELSE {"none"})

Decide ==
  /\ pc = "init"
  /\ Mutant # "stuck"
  /\ res' = Decision
  /\ pc' = "done"
  /\ UNCHANGED <<expr, prec, vnode, vtype, hostok, dom>>

Done == pc = "done" /\ UNCHANGED vars

Next == Decide \/ Done

Spec == Init /\ [][Next]_vars /\ WF_vars(Decide)

----------------------------------------------------------------------------
(* Claims (MAP.md) *)

\* digits the comparison type keeps; an integer or NUMERIC constant compares exactly; an untyped host var
\* may compare in any type, FLOAT the least precise (FLT_DIG); a constant of another type (DATE, NULL)
\* compares in DOUBLE at worst (assumption A1, MAP.md)
Kept ==
  IF vnode = "hostvar" /\ ~HostTyped THEN FltDig
  ELSE IF EffType \in IntTypes THEN MaxNum
  ELSE IF EffType = "float" THEN FltDig
  ELSE DblDig

\* C1: TRUE only if the comparison type keeps every digit of an INT/BIGINT/NUMERIC expression
C1_Sound == (pc = "done" /\ res /\ Counted) => TrueDigits <= Kept

\* C2: the classes the PR says keep the optimization stay TRUE
KeepClass ==
  \/ ~Counted
  \/ (expr = "numeric" /\ prec # 0 /\ prec <= FltDig)
  \/ EffType \in IntTypes
  \/ (EffType \in DblTypes /\ (expr = "integer" \/ (expr = "numeric" /\ prec # 0 /\ prec <= DblDig)))
C2_Keep == (pc = "done" /\ KeepClass) => res
\* C3: the answer changes from the merge-base only in the classes of the PR's table
IntOrNum(hi) == expr = "integer" \/ (expr = "numeric" /\ prec # 0 /\ prec <= hi)
ChangedClass ==
  \/ (IntOrNum(DblDig) /\ ~(expr = "numeric" /\ prec <= FltDig) /\ EffType = "float")
  \/ (IntOrNum(DblDig) /\ ~(expr = "numeric" /\ prec <= FltDig) /\ vnode = "hostvar" /\ ~HostTyped)
\* A2 (MAP.md): a host var typed DATE fails the statement ("Cannot coerce"), one typed NULL matches no row;
\* the answer cannot change what the user sees there
Degenerate == HostTyped /\ dom \in {"date", "null"}
C3_OnlyListed == (pc = "done" /\ ~ChangedClass /\ ~Degenerate) => res = Base

LegalState == Legal(expr, prec, vnode, vtype, hostok, dom)

\* C5 (r1) is superseded by ReduceSubst.tla C5_SubstReadsColumn: the head fixes the FLOAT/DOUBLE column case in the
\* substitution (a cast to the column type), not in this decision (MAP.md)

ReachesDone == <>(pc = "done")

\* cfg substitutions (a cfg cannot write a set of numbers)
Precs == {0, 1, 5, 6, 7, 10, 15, 16, 38}
PrecsScale == 0..38

IndInv ==
  /\ TypeOK
  /\ LegalState
  /\ (pc = "init" => res = FALSE)
  /\ (pc = "done" => res = Decision)
  /\ C1_Sound
  /\ C2_Keep
  /\ C3_OnlyListed

\* witnesses
NotIntFloatInexact == ~(pc = "done" /\ expr = "integer" /\ EffType = "float" /\ ~res)
NotShortNumFloatExact == ~(pc = "done" /\ expr = "numeric" /\ prec = FltDig /\ EffType = "float" /\ res)
NotIntDoubleExact == ~(pc = "done" /\ expr = "integer" /\ EffType = "double" /\ res)
NotUntypedHostInexact == ~(pc = "done" /\ expr = "integer" /\ vnode = "hostvar" /\ ~HostTyped /\ ~res)
NotTypedIntHostExact == ~(pc = "done" /\ expr = "integer" /\ HostTyped /\ dom = "integer" /\ res)
NotBigintDoubleInexact == ~(pc = "done" /\ expr = "bigint" /\ EffType = "double" /\ ~res)
NotDegenerateDiffers == ~(pc = "done" /\ Degenerate /\ res # Base)
NotFloatBindInexact == ~(pc = "done" /\ expr = "integer" /\ HostTyped /\ dom = "float" /\ ~res)
=============================================================================
