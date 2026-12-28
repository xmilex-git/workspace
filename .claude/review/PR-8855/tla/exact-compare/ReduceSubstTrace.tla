-------------------------- MODULE ReduceSubstTrace --------------------------
(* Replays TLATRACE events of an instrumented PR 8855 head ae6d98d4d9 build:
   Subst    one per 'attr = const' term the 3rd phase of qo_reduce_equality_terms () examines: the inputs,
            and the answers of qo_is_exact_compare_const, qo_is_compare_const_of_type and
            qo_can_substitute_compare_const (pure functions the logger calls beside the code's own call)
   DtSubst  the same for a derived table's constant column (no exactness gate in the code; exact=1 is a
            placeholder)
   Form     the branch the reduction took: copy / domcast / error / cast (dt=1 for a derived table's term)
   OrderCol a column ORDER BY item: dropped or not (PT_NAME_INFO_CONSTANT)
   Fk       qo_check_fk_ref_pk_in_child_spec () comparing a child constant (a substitution cast or not)
   Load takes the logged inputs (the unlogged ones: pos, sameprint, domsame, and a CAST-over-literal's
   value class, are free); the decision must give the logged answers.
   witness-trace-*.cfg expect violation TraceNotDone; reject-*.cfg expect pass. *)
EXTENDS ReduceSubst, Sequences, ReduceSubstTraceData

CONSTANT TraceLog

VARIABLES idx, tpc

tvars == <<vars, idx, tpc>>

TInit ==
  /\ idx = 1
  /\ tpc = "idle"
  /\ pc = "done" /\ attr = "integer" /\ prec = 0 /\ vnode = "value" /\ vtype = "integer"
  /\ hostok = FALSE /\ dom = "none" /\ rulecast = FALSE /\ exptype = "none" /\ vval = "exact"
  /\ pos = "other" /\ sameprint = FALSE /\ domsame = FALSE
  /\ exact = FALSE /\ cansub = FALSE /\ form = "none" /\ orderskip = FALSE /\ fkmatch = FALSE
  /\ keyseq = FALSE /\ keytext = "other"

Ev == TraceLog[idx]

\* the value classes a logged value class stands for: the logger computes none for a CAST over a literal
VvalsOf(e) ==
  IF e.vnode = "castlit" /\ e.vval = "na" /\ e.attr \in NumTypes /\ e.vtype # "null"
  THEN {"exact", "rounds", "overflow"} ELSE {e.vval}

Load ==
  /\ idx <= Len(TraceLog)
  /\ tpc = "idle"
  /\ Ev.a \in {"Subst", "DtSubst"}
  /\ \E v \in VvalsOf(Ev), ps \in {"arg2", "other"}, sp \in BOOLEAN, ds \in BOOLEAN :
       /\ Legal(Ev.attr, Ev.prec, Ev.vnode, Ev.vtype, Ev.hostok = 1, Ev.dom, Ev.rulecast = 1, Ev.exptype, v)
       /\ (v = "rounds" => ~ds)
       /\ attr' = Ev.attr /\ prec' = Ev.prec /\ vnode' = Ev.vnode /\ vtype' = Ev.vtype
       /\ hostok' = (Ev.hostok = 1) /\ dom' = Ev.dom /\ rulecast' = (Ev.rulecast = 1) /\ exptype' = Ev.exptype
       /\ vval' = v /\ pos' = ps /\ sameprint' = sp /\ domsame' = ds
  /\ pc' = "init"
  /\ tpc' = IF Ev.a = "Subst" THEN "decide" ELSE "dtdecide"
  /\ UNCHANGED <<outputs, idx>>

LoggedSubst ==
  /\ tpc = "decide"
  /\ Decide
  /\ exact' = (Ev.exact = 1)
  /\ cansub' = (Ev.cansub = 1)
  /\ OfType = (Ev.oftype = 1)
  /\ tpc' = IF form' # "none" THEN "form" ELSE "idle"
  /\ idx' = idx + 1

\* a derived table's column: the code substitutes when cansub holds, with no exactness test
LoggedDtSubst ==
  /\ tpc = "dtdecide"
  /\ CanSub = (Ev.cansub = 1)
  /\ OfType = (Ev.oftype = 1)
  /\ pc' = "done"
  /\ form' = FormOf(CanSub)
  /\ cansub' = CanSub
  /\ tpc' = IF CanSub THEN "dtform" ELSE "idle"
  /\ idx' = idx + 1
  /\ UNCHANGED <<inputs, exact, orderskip, fkmatch, keyseq, keytext>>

LoggedForm ==
  /\ idx <= Len(TraceLog)
  /\ tpc \in {"form", "dtform"}
  /\ Ev.a = "Form"
  /\ Ev.form = form
  /\ (Ev.dt = 1) = (tpc = "dtform")
  /\ tpc' = "idle"
  /\ idx' = idx + 1
  /\ UNCHANGED vars

\* hidden: a derived table's term whose other conditions (DO_NOT_AUTOPARAM, a kept cast) fail is not reduced
SkipDtForm ==
  /\ tpc = "dtform"
  /\ tpc' = "idle"
  /\ UNCHANGED <<vars, idx>>

LoggedOrderCol ==
  /\ idx <= Len(TraceLog)
  /\ tpc = "idle"
  /\ Ev.a = "OrderCol"
  /\ (Ev.skip = 1) = orderskip
  /\ idx' = idx + 1
  /\ UNCHANGED <<vars, tpc>>

\* a substitution cast never prints like the parent's constant; another child constant may or may not
LoggedFk ==
  /\ idx <= Len(TraceLog)
  /\ tpc = "idle"
  /\ Ev.a = "Fk"
  /\ (Ev.child = "cast" => (Ev.match = 1) = FkMatchOf("cast"))
  /\ idx' = idx + 1
  /\ UNCHANGED <<vars, tpc>>

TNext == Load \/ LoggedSubst \/ LoggedDtSubst \/ LoggedForm \/ SkipDtForm \/ LoggedOrderCol \/ LoggedFk

TSpec == TInit /\ [][TNext]_tvars

TraceNotDone == idx <= Len(TraceLog)
=============================================================================
