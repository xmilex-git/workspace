---------------------------- MODULE ReduceSubst ----------------------------
(* The per-term decision of qo_reduce_equality_terms () at PR 8855 head ae6d98d4d9
   (query_rewrite_term.c) for a column compared with a constant, 'attr = val': whether the
   column is replaced by the constant in the other terms, and in which form.

   exact   qo_is_exact_compare_const (attr, val)            (the r1 decision, ExactCompare.tla)
   oftype  qo_is_compare_const_of_type (attr, val)
   cansub  qo_can_substitute_compare_const (attr, val)
   form    none     the term is left as it is
           copy     the constant node is copied into the other terms as it is
           domcast  a NUMERIC/string column: the literal is cast to the column's domain and
                    folded (tp_value_cast_force, develop code)
           error    the same path when the literal does not convert: PT_ERRORmf2, the statement
                    fails to compile (develop behavior, assumption A3)
           cast     the literal wrapped as cast (<literal> as <column type>), not folded, its
                    literal auto-parameterized at an arg2 position (qo_cast_compare_const)
   Consumers read the form:
   orderskip  a column ORDER BY item is dropped (query_rewrite_select.c qo_reduce_order_by:
              PT_NAME_INFO_CONSTANT, which only the substitution sets)
   fkmatch    qo_check_fk_ref_pk_in_child_spec () finds the child's constant equal to the parent's
              (printed strings), so the parent table is removed
   keys       two statements that differ only in the literal get one XASL cache key

   Inputs (Init picks every class).  Mutant = "base" is the merge-base 9f39f237da function;
   Mutant = "fix" is the candidate fix of holes H2 and H3. *)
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
\* apalache-type: attr Str
\* apalache-type: prec Int
\* apalache-type: vnode Str
\* apalache-type: vtype Str
\* apalache-type: hostok Bool
\* apalache-type: dom Str
\* apalache-type: rulecast Bool
\* apalache-type: exptype Str
\* apalache-type: vval Str
\* apalache-type: pos Str
\* apalache-type: sameprint Bool
\* apalache-type: domsame Bool
\* apalache-type: exact Bool
\* apalache-type: cansub Bool
\* apalache-type: form Str
\* apalache-type: orderskip Bool
\* apalache-type: fkmatch Bool
\* apalache-type: keyseq Bool
\* apalache-type: keytext Str

ASSUME Assm == /\ 0 < FltDig /\ FltDig < IntDig /\ IntDig <= DblDig /\ DblDig < BigDig /\ BigDig < MaxNum
               /\ PrecSet \subseteq 0..MaxNum
               /\ Mutant \in {"none", "base", "no_cast", "no_castable", "cast_nonliteral", "no_discrete",
                              "no_rulecast", "refuse_literal", "fold", "no_autoparam", "no_exact_gate",
                              "skip_always", "fk_strip", "stuck", "fix"}

VARIABLES pc, attr, prec, vnode, vtype, hostok, dom, rulecast, exptype, vval, pos, sameprint, domsame,
          exact, cansub, form, orderskip, fkmatch, keyseq, keytext

inputs == <<attr, prec, vnode, vtype, hostok, dom, rulecast, exptype, vval, pos, sameprint, domsame>>
outputs == <<exact, cansub, form, orderskip, fkmatch, keyseq, keytext>>
vars == <<pc, inputs, outputs>>

AttrTypes == {"smallint", "integer", "bigint", "numeric", "float", "double", "monetary", "varchar"}
ValTypes == {"smallint", "integer", "bigint", "numeric", "float", "double", "monetary",
             "char", "varchar", "null", "date", "maybe"}
DomTypes == {"none", "smallint", "integer", "bigint", "numeric", "float", "double", "monetary",
             "char", "varchar", "null", "date"}
VNodes == {"value", "param", "castlit", "casthv", "hostvar"}
VVals == {"exact", "rounds", "overflow", "na"}
IntTypes == {"smallint", "integer", "bigint", "numeric"}
DblTypes == {"double", "monetary", "char", "varchar"}
Discrete == {"smallint", "integer", "bigint"}
\* PT_IS_NUMERIC_TYPE without LOGICAL
NumTypes == {"smallint", "integer", "bigint", "numeric", "float", "double", "monetary"}
\* PT_IS_PARAMETERIZED_TYPE among the column types
Param == attr \in {"numeric", "varchar"}
\* a literal whose value the compiler knows (PT_VALUE, a session variable, a CAST over a literal)
Literal == vnode \in {"value", "castlit"}

\* ---- qo_is_exact_compare_const () at head (ExactCompare.tla Head, Mutant none) ----
HostTyped == vnode = "hostvar" /\ hostok /\ dom # "none"
EffType == IF HostTyped THEN dom ELSE vtype
Counted == attr \in {"integer", "bigint", "numeric"}
Digits ==
  IF attr = "integer" THEN IntDig
  ELSE IF attr = "bigint" THEN BigDig
  ELSE IF attr = "numeric" THEN (IF prec = 0 THEN MaxNum ELSE prec)
  ELSE 0
ExactHead ==
  IF ~Counted THEN TRUE
  ELSE IF Digits <= FltDig THEN TRUE
  ELSE IF EffType \in IntTypes THEN TRUE
  ELSE IF EffType = "float" THEN FALSE
  ELSE IF EffType \in DblTypes THEN Digits <= DblDig
  ELSE vnode # "hostvar" /\ Digits <= DblDig
\* merge-base function
ExactBase ==
  IF attr \notin {"bigint", "numeric"} THEN TRUE
  ELSE IF attr = "numeric" /\ prec # 0 /\ prec <= DblDig THEN TRUE
  ELSE IF HostTyped THEN dom \in IntTypes
  ELSE vtype \in IntTypes

\* ---- qo_is_compare_const_of_type () ----
\* a host var whose expected domain is a comparison type rule's target reads that domain (rule_cast)
ReadType(useRule) == IF useRule /\ vnode = "hostvar" /\ rulecast THEN exptype ELSE EffType
OfTypeWith(useRule, discrete) ==
  LET vt == ReadType(useRule) IN
  \/ attr \notin NumTypes
  \/ vt = attr
  \/ vt = "null"
  \/ (discrete /\ attr \in Discrete /\ vt \in Discrete)
\* the head's answer, the claims read it
TrueOfType == OfTypeWith(TRUE, TRUE)
OfType == OfTypeWith(Mutant # "no_rulecast", Mutant # "no_discrete")

\* ---- qo_can_substitute_compare_const () ----
Castable == vnode = "value" /\ (Mutant = "no_castable" \/ vval # "overflow")
CanSub ==
  \/ OfType
  \/ (Param /\ vnode \in {"value", "param"})
  \/ (~Param /\ Mutant # "refuse_literal" /\ Castable)
  \/ (~Param /\ Mutant = "cast_nonliteral" /\ vnode # "value")
  \/ (Mutant = "fix" /\ vnode = "castlit" /\ vval # "overflow")

Subst ==
  IF Mutant = "base" THEN ExactBase
  ELSE IF Mutant = "no_exact_gate" THEN CanSub
  ELSE ExactHead /\ CanSub

\* the domain path for a NUMERIC/string column is develop code, the same in every variant
\* (the fix folds a CAST over a literal into the column's domain like a literal)
ParamForm ==
  IF vnode \in {"value", "param"} THEN (IF vval = "overflow" THEN "error" ELSE "domcast")
  ELSE IF Mutant = "fix" /\ vnode = "castlit" /\ ~OfType THEN "domcast"
  ELSE "copy"
FormOf(s) ==
  IF ~s THEN "none"
  ELSE IF Param THEN ParamForm
  ELSE IF Mutant \in {"base", "no_cast"} \/ OfType THEN "copy"
  ELSE "cast"
BaseParamForm == IF vnode \in {"value", "param"} THEN (IF vval = "overflow" THEN "error" ELSE "domcast") ELSE "copy"
BaseForm == IF ~ExactBase THEN "none" ELSE IF Param THEN BaseParamForm ELSE "copy"

\* a column ORDER BY item is dropped only through PT_NAME_INFO_CONSTANT, set by the substitution;
\* the candidate fix drops it whenever the equality fixes the column
OrderSkipOf(s) ==
  IF Mutant = "skip_always" THEN TRUE
  ELSE IF Mutant = "fix" THEN ExactHead
  ELSE s

\* the child's constant prints like the parent's: a copy does; a folded domain cast does when the literal's
\* text is the value printed in the column's domain (domsame); a cast never does, unless the matcher accepts
\* a substitution cast (fk_strip: any). The fix compares values where both are known and the column type keeps
\* the parent's value (a cast or domain cast of an exact value)
FkMatchOf(f) ==
  IF f = "copy" THEN TRUE
  ELSE IF Mutant = "fix" /\ f \in {"cast", "domcast"} /\ vval = "exact" THEN TRUE
  ELSE IF f = "domcast" THEN domsame
  ELSE IF f = "cast" THEN Mutant = "fk_strip"
  ELSE FALSE
BaseFkMatch == FkMatchOf(BaseForm)

\* the XASL cache key text the substituted constant contributes, for a statement shape whose literal it is:
\* "param" (auto-parameterized: the value is read when the plan runs), "littext" (the literal as written),
\* "valprint" (the converted value printed: FLOAT keeps 7 digits), "other" (no literal of this term)
KeyOf(f) ==
  IF f = "cast" THEN
       (IF Mutant = "fold" THEN "valprint"
        ELSE IF pos = "arg2" /\ Mutant # "no_autoparam" THEN "param" ELSE "littext")
  ELSE IF f = "copy" /\ vnode = "value" THEN (IF pos = "arg2" THEN "param" ELSE "littext")
  ELSE "other"
\* two statements that differ only in the literal (distinct literals; sameprint: their values convert to one
\* printed value) get the same key
KeysEqualOf(k) == k = "param" \/ (k = "valprint" /\ sameprint)

TypeOK ==
  /\ pc \in {"init", "done"}
  /\ attr \in AttrTypes
  /\ prec \in 0..MaxNum
  /\ vnode \in VNodes
  /\ vtype \in ValTypes
  /\ hostok \in BOOLEAN
  /\ dom \in DomTypes
  /\ rulecast \in BOOLEAN
  /\ exptype \in DomTypes
  /\ vval \in VVals
  /\ pos \in {"arg2", "other"}
  /\ sameprint \in BOOLEAN
  /\ domsame \in BOOLEAN
  /\ exact \in BOOLEAN
  /\ cansub \in BOOLEAN
  /\ form \in {"none", "copy", "domcast", "error", "cast"}
  /\ orderskip \in BOOLEAN
  /\ fkmatch \in BOOLEAN
  /\ keyseq \in BOOLEAN
  /\ keytext \in {"param", "littext", "valprint", "other"}

\* the legal input classes, as a predicate (Init and the trace spec's Load)
Legal(at, pr, vn, vt, ho, dm, rc, et, vv) ==
  /\ at \in AttrTypes
  /\ pr >= 0 /\ pr <= MaxNum /\ (at # "numeric" => pr = 0)
  /\ vn \in VNodes
  \* a host var node keeps PT_TYPE_MAYBE; a value, a session variable or a CAST carries its own type
  /\ vt \in (IF vn = "hostvar" THEN {"maybe"} ELSE ValTypes \ {"maybe"})
  /\ ho \in (IF vn = "hostvar" THEN BOOLEAN ELSE {FALSE})
  /\ dm \in (IF ho THEN DomTypes ELSE {"none"})
  /\ rc \in (IF vn = "hostvar" THEN BOOLEAN ELSE {FALSE})
  /\ et \in (IF rc THEN DomTypes \ {"none"} ELSE {"none"})
  \* the value class of a known numeric literal in the column type; a NULL or a non-literal has none
  /\ vv \in (IF vn \in {"value", "castlit"} /\ at \in NumTypes /\ vt # "null"
             THEN {"exact", "rounds", "overflow"} ELSE {"na"})

CInit ==
  /\ FltDig \in 1..20 /\ DblDig \in 1..40 /\ IntDig \in 1..40 /\ BigDig \in 1..40 /\ MaxNum \in 1..60
  /\ 0 < FltDig /\ FltDig < IntDig /\ IntDig <= DblDig /\ DblDig < BigDig /\ BigDig < MaxNum
  /\ PrecSet = {0}
  /\ Mutant = "none"

CInitFix ==
  /\ FltDig \in 1..20 /\ DblDig \in 1..40 /\ IntDig \in 1..40 /\ BigDig \in 1..40 /\ MaxNum \in 1..60
  /\ 0 < FltDig /\ FltDig < IntDig /\ IntDig <= DblDig /\ DblDig < BigDig /\ BigDig < MaxNum
  /\ PrecSet = {0}
  /\ Mutant = "fix"

Init ==
  /\ pc = "init"
  /\ attr \in AttrTypes
  /\ prec \in IF attr = "numeric" THEN PrecSet ELSE {0}
  /\ vnode \in VNodes
  /\ vtype \in IF vnode = "hostvar" THEN {"maybe"} ELSE ValTypes \ {"maybe"}
  /\ hostok \in IF vnode = "hostvar" THEN BOOLEAN ELSE {FALSE}
  /\ dom \in IF hostok THEN DomTypes ELSE {"none"}
  /\ rulecast \in IF vnode = "hostvar" THEN BOOLEAN ELSE {FALSE}
  /\ exptype \in IF rulecast THEN DomTypes \ {"none"} ELSE {"none"}
  /\ vval \in IF vnode \in {"value", "castlit"} /\ attr \in NumTypes /\ vtype # "null"
              THEN {"exact", "rounds", "overflow"} ELSE {"na"}
  /\ pos \in {"arg2", "other"}
  /\ sameprint \in BOOLEAN
  \* a value the domain cast rounds prints otherwise
  /\ domsame \in IF vval = "rounds" THEN {FALSE} ELSE BOOLEAN
  /\ exact = FALSE /\ cansub = FALSE /\ form = "none" /\ orderskip = FALSE /\ fkmatch = FALSE
  /\ keyseq = FALSE /\ keytext = "other"

Decide ==
  /\ pc = "init"
  /\ Mutant # "stuck"
  /\ LET s == Subst
         f == FormOf(s)
         k == KeyOf(f)
     IN /\ exact' = ExactHead
        /\ cansub' = CanSub
        /\ form' = f
        /\ orderskip' = OrderSkipOf(s)
        /\ fkmatch' = FkMatchOf(f)
        /\ keytext' = k
        /\ keyseq' = KeysEqualOf(k)
  /\ pc' = "done"
  /\ UNCHANGED inputs

Done == pc = "done" /\ UNCHANGED vars

Next == Decide \/ Done

Spec == Init /\ [][Next]_vars /\ WF_vars(Decide)

----------------------------------------------------------------------------
(* Claims (MAP.md) *)

Fin == pc = "done"
Subst_ == form # "none"

\* C5': a substitution happens only when the equality fixes the column, and the other terms read the value
\* in the column's type: a copy only of a constant read in that type (the integer family counts as one),
\* else a cast to the column's type or domain
C5_SubstReadsColumn ==
  Fin /\ Subst_ => /\ exact
                   /\ (form \in {"cast", "domcast", "error"} \/ TrueOfType)

\* C6: a column ORDER BY item is dropped only when the equality fixes the column (C6a), and whenever it does (C6b)
C6a_SkipOnlyIfExact == Fin /\ orderskip => exact
\* (a literal the column type cannot hold matches no row, so its ORDER BY item is moot: assumption A5, MAP.md)
C6b_SkipWhenExact == Fin /\ exact /\ form # "error" /\ vval # "overflow" => orderskip

\* C7: the parent table is removed where develop removed it and the column type keeps the constant's value,
\* and never through a cast that changes the value
C7_FkKept == Fin /\ BaseFkMatch /\ exact /\ vval = "exact" => fkmatch
C7_FkNeverRounded == Fin /\ fkmatch => ~(form = "cast" /\ vval # "exact")

\* C8: the inserted cast never fails when the plan runs: only a literal whose value converts is cast
C8_CastConverts == Fin /\ form = "cast" => Literal /\ vval # "overflow"

\* C9: statements that differ only in the literal share a plan only when the plan reads the value at run
\* time (C9a), and they share it wherever develop shared it (C9b: develop copied the literal to an arg2
\* position, where auto-parameterization made it a host variable)
C9a_SharedKeyReadsValue == Fin /\ keyseq => keytext = "param"
C9b_ShareAsDevelop == Fin /\ Subst_ /\ vnode = "value" /\ pos = "arg2" /\ BaseForm = "copy" => keyseq

\* C11: a constant read in the column's type is still copied as it is (integer family included); a host var
\* whose comparison rule reads it in the column's type still substitutes
C11_OfTypeCopied == Fin /\ Subst_ /\ TrueOfType /\ ~Param => form = "copy"
C11b_RuleCastHostSubst ==
  Fin /\ exact /\ vnode = "hostvar" /\ rulecast /\ exptype = attr => Subst_

\* C12: a literal of another type that converts keeps the substitution (f = 1000, d = 0.1)
C12_LiteralKept == Fin /\ exact /\ vnode = "value" /\ vval # "overflow" /\ attr \in NumTypes => Subst_

ReachesDone == <>(pc = "done")

LegalState == Legal(attr, prec, vnode, vtype, hostok, dom, rulecast, exptype, vval)

\* cfg substitutions
Precs == {0, 1, 5, 6, 7, 10, 15, 16, 38}
PrecsScale == 0..38

IndInv ==
  /\ TypeOK
  /\ LegalState
  /\ (pc = "init" => form = "none" /\ ~exact /\ ~cansub /\ ~orderskip /\ ~fkmatch /\ ~keyseq)
  /\ (pc = "done" => /\ exact = ExactHead /\ cansub = CanSub /\ form = FormOf(Subst)
                     /\ orderskip = OrderSkipOf(Subst) /\ fkmatch = FkMatchOf(form)
                     /\ keytext = KeyOf(form) /\ keyseq = KeysEqualOf(keytext))
  /\ C5_SubstReadsColumn
  /\ C6a_SkipOnlyIfExact
  /\ C6b_SkipWhenExact
  /\ C7_FkKept
  /\ C7_FkNeverRounded
  /\ C8_CastConverts
  /\ C9a_SharedKeyReadsValue
  /\ C9b_ShareAsDevelop
  /\ C11_OfTypeCopied
  /\ C11b_RuleCastHostSubst
  /\ C12_LiteralKept

\* IndInv without the claims the head violates (H2: C6b, H3: C7_FkKept), for the code's inductive check of the rest
IndInvHeld ==
  /\ TypeOK
  /\ LegalState
  /\ (pc = "init" => form = "none" /\ ~exact /\ ~cansub /\ ~orderskip /\ ~fkmatch /\ ~keyseq)
  /\ (pc = "done" => /\ exact = ExactHead /\ cansub = CanSub /\ form = FormOf(Subst)
                     /\ orderskip = OrderSkipOf(Subst) /\ fkmatch = FkMatchOf(form)
                     /\ keytext = KeyOf(form) /\ keyseq = KeysEqualOf(keytext))
  /\ C5_SubstReadsColumn
  /\ C6a_SkipOnlyIfExact
  /\ C7_FkNeverRounded
  /\ C8_CastConverts
  /\ C9a_SharedKeyReadsValue
  /\ C9b_ShareAsDevelop
  /\ C11_OfTypeCopied
  /\ C11b_RuleCastHostSubst
  /\ C12_LiteralKept

\* witnesses
NotFloatIntCast == ~(Fin /\ attr = "float" /\ vnode = "value" /\ vtype = "integer" /\ form = "cast")
NotIntDoubleCast == ~(Fin /\ attr = "integer" /\ vnode = "value" /\ vtype = "double" /\ form = "cast")
NotIntCastNumNone == ~(Fin /\ attr = "integer" /\ vnode = "castlit" /\ vtype = "numeric" /\ exact /\ form = "none")
NotNumericDomcast == ~(Fin /\ attr = "numeric" /\ vnode = "value" /\ vtype = "double" /\ form = "domcast")
NotHostOfTypeCopy == ~(Fin /\ vnode = "hostvar" /\ HostTyped /\ dom = attr /\ attr = "float" /\ form = "copy")
NotOverflowNone == ~(Fin /\ attr = "integer" /\ vnode = "value" /\ vval = "overflow" /\ vtype = "double" /\ form = "none")
NotOrderLost == ~(Fin /\ exact /\ ~orderskip)
NotFkLost == ~(Fin /\ BaseFkMatch /\ exact /\ vval = "exact" /\ ~fkmatch)
NotNumericError == ~(Fin /\ attr = "numeric" /\ form = "error")
NotArg2Share == ~(Fin /\ form = "cast" /\ pos = "arg2" /\ keyseq)
=============================================================================
