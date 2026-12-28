---------------------------- MODULE BindCopyPosition ----------------------------
(* PR 8891 (CBRD-28563) at 317b40eea9: one user position of a prepared statement, the bind copies
   qo_reduce_equality_terms puts where the column was, the type checking's preset and bind domain record of the
   position (pt_preset_hostvar_domain, pt_record_host_var_bind_domain), and the position decision of every
   occurrence (pt_assign_host_var_position, pt_derive_host_var_position) in the first translation, in the
   bind-domain retake compilation (pt_take_host_var_bind_domains) and in one later translation (MERGE's statement
   that XASL generation builds: "plain"; CTAS's INSERT translation with host_var_derive_later: "derive").

   All of it runs on the client in one thread: every step is a pure function of the parser's arrays.

   Occurrence (walk order of pt_assign_host_var_positions; the reduced equality comes after the copies the
   reduction left in the other terms, since qo_reduce_equality_terms appends the reduced term at the end):
     kind  "orig" the user's ? (it stays in the reduced equality, or in the derived table for a constant column),
           "copy" a copy of it the reduction made, "lcopy" a copy the later translation's own reduction makes,
           "none" an unused slot
     pads  a copy of an equality with a CHAR column (pads_to): it reads the column's CHAR(n) padded
     ctx   the expected domain its context gives it in type checking: "unk" none (a comparison with a number
           column, IS NULL, arithmetic, a select-list constant), "int" an INTEGER argument (SUBSTR position),
           "str" a string one (a string column comparison, a string function argument)
     rc    rule_cast: the context's rule converts the value's type (a string value into a number) or a string
           value's collation; its own domain is then NULL and it needs the rule's target
     tgt   the domain it needs when its own is NULL: the rule cast target, or the comparison rule of its mate
           (pt_bind_operand_target): "unk" none, "int", "dbl", "strenf" (a collation-enforcing string)
   The value's type vt: "int", "num" (NUMERIC or DOUBLE), "char" (a string); frac: a fraction (0.9).
   Domains: "unk" value-typed (no context cast), "strenf" (collation ENFORCE: not context typed), "int", "dbl",
   "num", "str", "char". *)
EXTENDS Naturals, FiniteSets

CONSTANTS NCopy, Mutant

\* apalache-type: NCopy Int
\* apalache-type: Mutant Str
\* apalache-type: occ Int -> { kind: Str, pads: Bool, ctx: Str, tgt: Str, rc: Bool }
\* apalache-type: nocc Int
\* apalache-type: oi Int
\* apalache-type: lnum Int
\* apalache-type: later Str
\* apalache-type: vt Str
\* apalache-type: frac Bool
\* apalache-type: phase Str
\* apalache-type: sub Str
\* apalache-type: j Int
\* apalache-type: comp Int
\* apalache-type: flag Int -> Bool
\* apalache-type: okind Int -> Str
\* apalache-type: odom Int -> Str
\* apalache-type: pend { p: Bool, d: Str, create: Bool }
\* apalache-type: expDom Str
\* apalache-type: bindDom Str
\* apalache-type: bd Bool
\* apalache-type: seen Bool
\* apalache-type: seenBy Str
\* apalache-type: presetBy Str
\* apalache-type: bindBy Str
\* apalache-type: derived Set(<<Bool, Str>>)
\* apalache-type: vals Bool
\* apalache-type: assertFail Bool
\* apalache-type: laterNew Bool

Mutants == {"none", "dev", "presetonly", "preset", "record", "seen", "devassign", "noderive", "later", "noown",
            "nopads", "noseen"}
ASSUME Mutant \in Mutants /\ NCopy \in Nat /\ NCopy >= 1

MaxOcc == NCopy + 2
Slots == 1..MaxOcc
VTypes == {"int", "num", "char"}
Doms == {"unk", "strenf", "int", "dbl", "num", "str", "char"}
\* pt_host_var_is_context_typed: NULL, UNKNOWN and a collation-enforcing domain are value-typed
\* @type: (Str) => Bool;
Typed(d) == d \notin {"unk", "strenf"}

\* @type: { kind: Str, pads: Bool, ctx: Str, tgt: Str, rc: Bool };
NoOcc == [kind |-> "none", pads |-> FALSE, ctx |-> "unk", tgt |-> "unk", rc |-> FALSE]
\* @type: { p: Bool, d: Str, create: Bool };
NoPend == [p |-> FALSE, d |-> "unk", create |-> FALSE]

(* The occurrences a statement can hold for a value of type v. A rule cast happens only for a string value: a
   number context (INTEGER argument, a comparison with a number) converts it, a string context of another
   collation enforces one. A copy whose rule target is the value's own type is not in this set (see MAP.md). *)
\* @type: (Str) => Set({ kind: Str, pads: Bool, ctx: Str, tgt: Str, rc: Bool });
OrigRecs(v) ==
  {[kind |-> "orig", pads |-> FALSE, ctx |-> "unk", tgt |-> IF v = "char" THEN "dbl" ELSE "unk", rc |-> v = "char"],
   [kind |-> "orig", pads |-> FALSE, ctx |-> "str", tgt |-> "unk", rc |-> FALSE]}
\* @type: (Str, Str) => Set({ kind: Str, pads: Bool, ctx: Str, tgt: Str, rc: Bool });
CopyRecs(k, v) ==
  {[kind |-> k, pads |-> FALSE, ctx |-> "unk", tgt |-> "unk", rc |-> FALSE],
   [kind |-> k, pads |-> FALSE, ctx |-> "int", tgt |-> IF v = "char" THEN "int" ELSE "unk", rc |-> v = "char"],
   [kind |-> k, pads |-> FALSE, ctx |-> "str", tgt |-> "unk", rc |-> FALSE]}
  \cup (IF v = "char" THEN {[kind |-> k, pads |-> FALSE, ctx |-> "unk", tgt |-> "dbl", rc |-> FALSE],
                            [kind |-> k, pads |-> FALSE, ctx |-> "str", tgt |-> "strenf", rc |-> TRUE]}
        ELSE {})
\* @type: { kind: Str, pads: Bool, ctx: Str, tgt: Str, rc: Bool };
PadsRec == [kind |-> "copy", pads |-> TRUE, ctx |-> "unk", tgt |-> "unk", rc |-> FALSE]
(* A later translation's own copy: MERGE's ("plain") lands with its INTEGER context (SUBSTR) or none; a string value
   there is refused by that translation's type checking (-621) before its walk, so it holds no rule cast. CTAS's
   INSERT translation ("derive") gives its copy no context domain (trace ctas-none: own=-1 at every later=1 node). *)
\* @type: (Str) => Set({ kind: Str, pads: Bool, ctx: Str, tgt: Str, rc: Bool });
LCopyRecs(lt) ==
  IF lt = "plain"
  THEN {[kind |-> "lcopy", pads |-> FALSE, ctx |-> c, tgt |-> "unk", rc |-> FALSE] : c \in {"unk", "int"}}
  ELSE {[kind |-> "lcopy", pads |-> FALSE, ctx |-> "unk", tgt |-> "unk", rc |-> FALSE]}

VARIABLES occ, nocc, oi, lnum, later, vt, frac,
          phase, sub, j, comp, flag, okind, odom, pend,
          expDom, bindDom, bd, seen, seenBy, presetBy, bindBy, derived, assertFail, laterNew, vals

stmt == <<occ, nocc, oi, lnum, later, vt, frac, vals>>
vars == <<occ, nocc, oi, lnum, later, vt, frac, phase, sub, j, comp, flag, okind, odom, pend,
          expDom, bindDom, bd, seen, seenBy, presetBy, bindBy, derived, assertFail, laterNew, vals>>

\* qo_reduce_equality_terms marks every copy of a user position that reads no CHAR(n) (bind_copy); develop marks none
\* @type: (Int) => Bool;
MarkOf(i) == occ[i].kind \in {"copy", "lcopy"} /\ ~occ[i].pads /\ Mutant # "dev"

Init ==
  /\ \E v \in VTypes, fr \in BOOLEAN, n \in 1..NCopy, op \in 1..(NCopy + 1), lt \in {"none", "plain", "derive"},
        ln \in 0..1, chr \in BOOLEAN :
       /\ fr => v = "num"
       /\ op <= n + 1
       /\ lt = "none" => ln = 0
       \* a CHAR column's equality: every copy reads its CHAR(n); a later translation reduces it no more
       \* (qo_bind_copy_domain gives no pad domain there)
       /\ chr => ln = 0
       /\ \E o \in OrigRecs(v), cs \in [1..NCopy -> CopyRecs("copy", v)], lc \in LCopyRecs(lt) :
            /\ chr => o.ctx = "str"
            /\ occ = [i \in Slots |->
                        IF i = op THEN o
                        ELSE IF i < op THEN (IF chr THEN PadsRec ELSE cs[i])
                        ELSE IF i <= n + 1 THEN (IF chr THEN PadsRec ELSE cs[i - 1])
                        ELSE IF i = n + 2 /\ ln = 1 THEN lc
                        ELSE NoOcc]
       /\ nocc = n + 1 /\ oi = op /\ lnum = ln /\ later = lt /\ vt = v /\ frac = fr
  /\ phase = "reduce" /\ sub = "decide" /\ j = 1 /\ comp = 1
  /\ flag = [i \in Slots |-> FALSE]
  /\ okind = [i \in Slots |-> "user"]
  /\ odom = [i \in Slots |-> "unk"]
  /\ pend = NoPend
  /\ expDom = "unk" /\ bindDom = "unk" /\ bd = FALSE /\ seen = FALSE /\ seenBy = "none"
  /\ presetBy = "none" /\ bindBy = "none"
  /\ derived = {} /\ assertFail = FALSE /\ laterNew = FALSE
  \* a compilation with the values bound (the plan's; a prepare without values makes none: trace spec only)
  /\ vals = TRUE

---------------------------------------------------------------------------
\* The reduction (qo_reduce_equality_terms, query_rewrite_term.c): one step marks every copy of the compilation.
Reduce ==
  /\ phase = "reduce"
  /\ flag' = [i \in Slots |-> i <= nocc /\ MarkOf(i)]
  /\ phase' = "type" /\ j' = 1
  /\ UNCHANGED <<stmt, sub, comp, okind, odom, pend, expDom, bindDom, bd, seen, seenBy, presetBy, bindBy, derived,
                 assertFail, laterNew>>

(* Type checking after the rewrites, one occurrence per step (type_checking.c). pt_preset_hostvar_domain writes the
   position's expected domain from a context that types the occurrence, then records the bind domain through
   pt_record_host_var_bind_domain; a collation rule cast (pt_collation_rule_cast) records it too. Both write only
   before the first walk (host_var_derived_from == NULL) and the record only while the position took no bind
   domain (PT_HOST_VAR_BIND_DOMAIN, the retake). The PR skips a bind copy in both. *)
\* @type: (Bool, { kind: Str, pads: Bool, ctx: Str, tgt: Str, rc: Bool }) => Bool;
PresetSkips(f, o) == o.pads \/ (f /\ Mutant \notin {"preset", "presetonly"})
\* @type: (Bool, { kind: Str, pads: Bool, ctx: Str, tgt: Str, rc: Bool }) => Bool;
PresetRecords(f, o) == ~PresetSkips(f, o) /\ ~bd /\ ~o.rc /\ (~f \/ Mutant = "preset")
\* @type: (Bool, { kind: Str, pads: Bool, ctx: Str, tgt: Str, rc: Bool }) => Bool;
CollRecords(f, o) == o.rc /\ o.tgt = "strenf" /\ ~bd /\ (~f \/ Mutant = "record")

TypeStep ==
  /\ phase = "type"
  /\ j <= nocc
  /\ LET o == occ[j]
         f == flag[j]
         \* only a context that types the node presets it (a comparison with a number column, IS NULL, a
         \* select-list constant do not: no Preset event for them in any recorded run)
         pre == o.ctx # "unk" /\ ~PresetSkips(f, o)
     IN /\ expDom' = IF ~pre THEN expDom ELSE o.ctx
        /\ presetBy' = IF pre /\ f THEN "copy" ELSE presetBy
        /\ bindDom' = IF pre /\ PresetRecords(f, o) THEN o.ctx ELSE IF CollRecords(f, o) THEN "strenf" ELSE bindDom
        /\ bindBy' = IF ((pre /\ PresetRecords(f, o)) \/ CollRecords(f, o)) /\ f THEN "copy" ELSE bindBy
  /\ j' = j + 1
  /\ UNCHANGED <<stmt, phase, sub, comp, flag, okind, odom, pend, bd, seen, seenBy, derived, assertFail, laterNew>>

TypeDone ==
  /\ phase = "type"
  /\ j > nocc
  /\ phase' = "walk" /\ j' = 1 /\ sub' = "decide"
  /\ UNCHANGED <<stmt, comp, flag, okind, odom, pend, expDom, bindDom, bd, seen, seenBy, presetBy, bindBy, derived,
                 assertFail, laterNew>>

---------------------------------------------------------------------------
(* pt_assign_host_var_position for occurrence j: "walk" is the first translation (walk->assign), "lwalk" the later
   one; dl is host_var_derive_later. *)
Asg == phase = "walk"
Dl == phase = "lwalk" /\ later = "derive"
Last == IF phase = "walk" THEN nocc ELSE nocc + lnum
\* @type: ({ kind: Str, pads: Bool, ctx: Str, tgt: Str, rc: Bool }) => Str;
OwnOf(o) == IF o.rc \/ o.pads THEN "unk" ELSE o.ctx
\* the PR's branch: a typed bind copy reads a derived position of its own domain (first translation or derive_later)
\* @type: (Bool, Str) => Bool;
CopyBranch(f, own) ==
  /\ f
  /\ Mutant \notin {"devassign", "noderive"}
  /\ (own # "unk" \/ Mutant = "noown")
  /\ (Asg \/ Dl \/ Mutant = "later")
\* the PR's guard on the first node: a bind copy never decides the user position
\* @type: (Bool) => Bool;
SeenOK(f) == (~f \/ Mutant \in {"seen", "devassign"}) /\ Mutant # "noseen"
\* the position: a context-typed expected domain, else the value's (host_var_compiled_domains); none without values
\* @type: (Str) => Str;
PosOf(e) == IF Typed(e) THEN e ELSE IF vals THEN vt ELSE "none"
\* @type: ({ kind: Str, pads: Bool, ctx: Str, tgt: Str, rc: Bool }) => Str;
NeedOf(o) == IF Asg /\ OwnOf(o) # "unk" THEN OwnOf(o) ELSE o.tgt

\* @type: (Str) => { p: Bool, d: Str, create: Bool };
Want2(d) == [p |-> FALSE, d |-> d, create |-> Asg \/ Dl]

(* The rest of the decision after the first-node rule (pt_assign_host_var_position below the seen block): no
   position yet (no values) leaves the node; a need the position does not match moves it to a derived position. *)
\* @type: ({ kind: Str, pads: Bool, ctx: Str, tgt: Str, rc: Bool }, Str) => { act: Str, pend: { p: Bool, d: Str, create: Bool }, e: Str, sn: Bool };
RestRes(o, e) ==
  LET need == NeedOf(o)
      pos == PosOf(e)
  IN IF pos = "none" THEN [act |-> "untyped", pend |-> NoPend, e |-> e, sn |-> FALSE]
     ELSE IF need = "unk" \/ need = pos THEN [act |-> "read", pend |-> NoPend, e |-> e, sn |-> FALSE]
     ELSE [act |-> "needderive", pend |-> Want2(need), e |-> e, sn |-> FALSE]

\* the decision's first part: the CHAR pad, the PR's bind copy branch, the first-node rule
\* @type: ({ kind: Str, pads: Bool, ctx: Str, tgt: Str, rc: Bool }, Bool) => { act: Str, pend: { p: Bool, d: Str, create: Bool }, e: Str, sn: Bool };
DecideRes(o, f0) ==
  LET f == f0 /\ Mutant # "devassign"
      own == OwnOf(o)
  IN IF o.pads /\ Mutant # "nopads" THEN [act |-> "pads", pend |-> [p |-> TRUE, d |-> "char", create |-> Asg \/ Dl], e |-> expDom, sn |-> FALSE]
     ELSE IF CopyBranch(f, own) THEN [act |-> "copyderive", pend |-> Want2(own), e |-> expDom, sn |-> FALSE]
     ELSE IF Asg /\ ~seen /\ SeenOK(f) THEN [act |-> "seen", pend |-> NoPend, e |-> IF bd THEN bindDom ELSE own, sn |-> TRUE]
     ELSE RestRes(o, expDom)

Advance ==
  /\ j' = j + 1
  /\ sub' = "decide"

\* a derived occurrence of the first translation is no user position any more (index >= host_var_count)
SkipDerived ==
  /\ phase \in {"walk", "lwalk"}
  /\ j <= Last
  /\ sub = "decide"
  /\ okind[j] = "derived"
  /\ Advance
  /\ UNCHANGED <<stmt, phase, comp, flag, okind, odom, pend, expDom, bindDom, bd, seen, seenBy, presetBy, bindBy,
                 derived, assertFail, laterNew>>

\* apply one decision result to occurrence j
\* @type: ({ act: Str, pend: { p: Bool, d: Str, create: Bool }, e: Str, sn: Bool }, Str) => Bool;
Apply(r, kind) ==
  /\ expDom' = r.e
  /\ seen' = (seen \/ r.sn)
  /\ seenBy' = IF r.sn THEN kind ELSE seenBy
  /\ pend' = r.pend
  /\ IF r.act \in {"pads", "copyderive", "needderive"} THEN (sub' = "derive" /\ UNCHANGED j)
     ELSE IF r.act = "seen" THEN (sub' = "rest" /\ UNCHANGED j)
     ELSE Advance

Decide ==
  /\ phase \in {"walk", "lwalk"}
  /\ j <= Last
  /\ sub = "decide"
  /\ okind[j] = "user"
  /\ Apply(DecideRes(occ[j], flag[j]), occ[j].kind)
  /\ UNCHANGED <<stmt, phase, comp, flag, okind, odom, bindDom, bd, presetBy, bindBy, derived, assertFail, laterNew>>

Rest ==
  /\ phase \in {"walk", "lwalk"}
  /\ sub = "rest"
  /\ Apply(RestRes(occ[j], expDom), occ[j].kind)
  /\ UNCHANGED <<stmt, phase, comp, flag, okind, odom, bindDom, bd, presetBy, bindBy, derived, assertFail, laterNew>>

(* pt_derive_host_var_position: an existing derived position of the user position with the same pads and domain is
   reused; else one is created when the translation may (create); else a later translation asserts (debug) and the
   occurrence keeps its user position. *)
Derive ==
  /\ phase \in {"walk", "lwalk"}
  /\ sub = "derive"
  /\ LET key == <<pend.p, pend.d>>
         ok == key \in derived \/ pend.create
     IN /\ derived' = IF ok THEN derived \cup {key} ELSE derived
        /\ okind' = IF ok THEN [okind EXCEPT ![j] = "derived"] ELSE okind
        /\ odom' = IF ok THEN [odom EXCEPT ![j] = pend.d] ELSE odom
        /\ flag' = IF ok THEN [flag EXCEPT ![j] = FALSE] ELSE flag
        /\ assertFail' = (assertFail \/ ~ok)
        /\ laterNew' = (laterNew \/ (phase = "lwalk" /\ key \notin derived /\ pend.create))
  /\ pend' = NoPend
  /\ Advance
  /\ UNCHANGED <<stmt, phase, comp, expDom, bindDom, bd, seen, seenBy, presetBy, bindBy>>

(* After the first translation's walk: when a recorded bind domain converts the value into another type than the
   plan has (pt_host_var_bind_domains_differ; a collation-enforcing one only a NULL), the statement compiles once
   more and the positions take the bind domains (pt_take_host_var_bind_domains, a fresh parser). *)
Planned == PosOf(expDom)
Differs == ~bd /\ bindDom \notin {"unk", "strenf"} /\ bindDom # Planned

WalkDone ==
  /\ phase = "walk"
  /\ j > nocc
  /\ IF Differs
     THEN /\ comp' = 2 /\ bd' = TRUE /\ phase' = "reduce"
          /\ expDom' = "unk" /\ seen' = FALSE /\ seenBy' = "none" /\ derived' = {}
          /\ okind' = [i \in Slots |-> "user"] /\ odom' = [i \in Slots |-> "unk"]
          /\ UNCHANGED <<flag, laterNew>>
     ELSE /\ phase' = IF later = "none" THEN "done" ELSE "lwalk"
          \* the later translation's own reduction marks its new copy
          /\ flag' = IF lnum = 1 THEN [flag EXCEPT ![nocc + 1] = MarkOf(nocc + 1)] ELSE flag
          /\ UNCHANGED <<comp, bd, expDom, seen, seenBy, derived, okind, odom, laterNew>>
  /\ j' = 1 /\ sub' = "decide"
  /\ UNCHANGED <<stmt, pend, bindDom, presetBy, bindBy, assertFail>>

LaterDone ==
  /\ phase = "lwalk"
  /\ j > Last
  /\ phase' = "done"
  /\ UNCHANGED <<stmt, sub, j, comp, flag, okind, odom, pend, expDom, bindDom, bd, seen, seenBy, presetBy, bindBy,
                 derived, assertFail, laterNew>>

Done ==
  /\ phase = "done"
  /\ UNCHANGED vars

Next == Reduce \/ TypeStep \/ TypeDone \/ SkipDerived \/ Decide \/ Rest \/ Derive \/ WalkDone \/ LaterDone \/ Done
Spec == Init /\ [][Next]_vars /\ WF_vars(Next)

---------------------------------------------------------------------------
\* What each occurrence reads once the values are bound: a derived position's domain (a NULL one reads the value as
\* the client sends it), or the user position's.
PosDom == PosOf(expDom)
\* @type: (Int) => Str;
ReadDom(i) == IF okind[i] = "derived" THEN (IF odom[i] = "unk" THEN vt ELSE odom[i]) ELSE PosDom
\* what the occurrence's context needs: its own domain, or its rule's target
\* @type: (Int) => Str;
Want(i) == IF OwnOf(occ[i]) # "unk" THEN OwnOf(occ[i]) ELSE occ[i].tgt
\* what the literal in the reduced equality's place is compared as: a string column's comparison casts it to the
\* string, a string value against a number column is converted by the comparison rule, a number is read as it is
OrigCorrect == IF occ[oi].ctx = "str" THEN "str" ELSE IF occ[oi].rc THEN "dbl" ELSE vt
Final == phase \in {"lwalk", "done"}

RecU == [kind : {"orig", "copy", "lcopy", "none"}, pads : BOOLEAN, ctx : {"unk", "int", "str"},
         tgt : {"unk", "int", "dbl", "strenf"}, rc : BOOLEAN]
TypeOK ==
  /\ occ \in [Slots -> RecU]
  /\ flag \in [Slots -> BOOLEAN]
  /\ okind \in [Slots -> {"user", "derived"}]
  /\ odom \in [Slots -> Doms]
  /\ pend \in [p : BOOLEAN, d : Doms, create : BOOLEAN]
  /\ derived \in SUBSET (BOOLEAN \X Doms)
  /\ vals \in BOOLEAN /\ bd \in BOOLEAN /\ seen \in BOOLEAN /\ assertFail \in BOOLEAN /\ laterNew \in BOOLEAN
  /\ nocc \in 1..(NCopy + 1)
  /\ oi \in Slots /\ oi <= nocc
  /\ lnum \in 0..1
  /\ later \in {"none", "plain", "derive"}
  /\ vt \in VTypes
  /\ frac \in BOOLEAN
  /\ phase \in {"reduce", "type", "walk", "lwalk", "done"}
  /\ sub \in {"decide", "rest", "derive"}
  /\ j \in 1..(MaxOcc + 1)
  /\ comp \in 1..2
  /\ expDom \in Doms /\ bindDom \in Doms
  /\ seenBy \in {"none", "orig", "copy", "lcopy"}
  /\ presetBy \in {"none", "copy"} /\ bindBy \in {"none", "copy"}

\* C1: the reduced equality reads the value as its own literal would be compared (the PR's TO-BE; JIRA Expected)
OrigReadsOwn == Final => ReadDom(oi) = OrigCorrect
\* C8: a fraction bound against a number column finds no rounded row (JIRA Expected Result: EXECUTE ... USING 0.9
\* returns no row)
NoRoundedRow == Final => ~(frac /\ occ[oi].ctx = "unk" /\ ReadDom(oi) \in {"int", "str"})
\* C2: a copy of the first translation whose context needs a domain reads the value in it
CopyReadsWant ==
  phase = "done" =>
    \A i \in Slots :
      (i <= nocc /\ occ[i].kind = "copy" /\ ~occ[i].pads /\ Want(i) # "unk") => ReadDom(i) = Want(i)
\* C2b: a copy whose context types it reads a derived position of that type, whatever the position's domain
\* (PR description: "문맥 형이 있으면 그 형의 파생 위치로 옮깁니다")
TypedCopyDerived ==
  phase = "done" =>
    \A i \in Slots :
      (i <= nocc /\ occ[i].kind = "copy" /\ ~occ[i].pads /\ OwnOf(occ[i]) # "unk")
      => (okind[i] = "derived" /\ odom[i] = OwnOf(occ[i]))
\* C3: a later translation never asks for a derived position it cannot make (debug assert in
\* pt_derive_host_var_position)
NoMissingDerived == ~assertFail
\* C4: a plain later translation (MERGE's) reads its copies at the user position as develop does, and makes no
\* derived position the sessions that hit the cache would not know
PlainLaterKeepsUser ==
  (phase = "done" /\ later = "plain") =>
    /\ ~laterNew
    /\ \A i \in Slots : occ[i].kind = "lcopy" => okind[i] = "user"
\* C5: a copy whose context needs nothing reads the user position, as develop's does
UntypedCopyReadsUser ==
  phase = "done" =>
    \A i \in Slots : (i <= nocc /\ occ[i].kind = "copy" /\ ~occ[i].pads /\ Want(i) = "unk") => okind[i] = "user"
\* C6: a CHAR column's copy reads the column's CHAR(n), padded
PadsReadChar ==
  Final => \A i \in Slots : (i <= nocc /\ occ[i].pads) => (okind[i] = "derived" /\ odom[i] = "char")
\* C7: a bind copy neither presets, records nor decides the user position (parse_tree.h bind_copy)
CopyNeverTypes == presetBy = "none" /\ bindBy = "none" /\ seenBy \in {"none", "orig"}
\* the position is decided once per compilation, by the first node of the first walk
DecidedOnce == Final => seen

---------------------------------------------------------------------------
\* Inductive invariant (Mutant = "none"): the state at every cursor is a function of the statement.
OrigCtxDom == IF occ[oi].ctx = "str" THEN "str" ELSE "unk"
\* what the decision gives occurrence i in the first translation (the walk's position is OrigCtxDom's throughout)
\* @type: (Int) => Str;
FirstGives(i) ==
  LET o == occ[i]
      need == IF OwnOf(o) # "unk" THEN OwnOf(o) ELSE o.tgt
  IN IF o.pads THEN "char"
     ELSE IF o.kind = "copy" /\ OwnOf(o) # "unk" THEN OwnOf(o)
     ELSE IF need = "unk" \/ need = PosOf(OrigCtxDom) THEN "user"
     ELSE need
\* what the later translation gives its new copy
\* @type: (Int) => Str;
LaterGives(i) == "user"
\* @type: (Int) => Str;
Gives(i) == IF occ[i].kind = "lcopy" THEN LaterGives(i) ELSE FirstGives(i)
\* occurrence i's decision is complete at the cursor
\* @type: (Int) => Bool;
DoneAt(i) ==
  \/ phase = "done"
  \/ (phase = "walk" /\ occ[i].kind # "lcopy" /\ i < j)
  \/ (phase = "lwalk" /\ (occ[i].kind # "lcopy" \/ i < j))

StmtOK ==
  /\ occ[oi].kind = "orig"
  /\ \A i \in Slots :
       /\ (i <= nocc /\ i # oi) => occ[i].kind = "copy"
       /\ i = nocc + 1 => (occ[i].kind = IF lnum = 1 THEN "lcopy" ELSE "none")
       /\ i > nocc + 1 => occ[i] = NoOcc
       /\ (i <= nocc /\ i # oi) => occ[i] \in CopyRecs("copy", vt) \cup {PadsRec}
       /\ (i <= nocc /\ i # oi /\ occ[i].pads) => \A k \in Slots : (k <= nocc /\ k # oi) => occ[k].pads
       /\ occ[i].kind = "lcopy" => occ[i] \in LCopyRecs(later)
  /\ occ[oi] \in OrigRecs(vt)
  /\ (\E i \in Slots : i <= nocc /\ occ[i].pads) => (occ[oi].ctx = "str" /\ lnum = 0)
  /\ later = "none" => lnum = 0
  /\ frac => vt = "num"
  /\ vals

CursorOK ==
  /\ phase = "reduce" => (j = 1 /\ sub = "decide" /\ comp = 1)
  /\ phase = "type" => (j <= nocc + 1 /\ sub = "decide")
  /\ phase = "walk" => j <= nocc + 1
  /\ phase = "lwalk" => j <= nocc + lnum + 1
  /\ (phase \in {"walk", "lwalk"} /\ sub # "decide") => (j <= Last /\ okind[j] = "user")
  /\ (phase \in {"walk", "lwalk"} /\ sub = "rest") => (phase = "walk" /\ j = oi)
  /\ phase = "done" => sub = "decide"

PendOK ==
  /\ sub # "derive" => pend = NoPend
  /\ sub = "derive" =>
       /\ pend.p = occ[j].pads
       /\ pend.create = (Asg \/ Dl)
       /\ pend.d = Gives(j)
       /\ pend.d # "user"

FlagOK ==
  \A i \in Slots :
    /\ (phase = "reduce" /\ comp = 1) => ~flag[i]
    /\ (phase \in {"type", "walk"} /\ i <= nocc) => (flag[i] = (MarkOf(i) /\ okind[i] = "user"))
    /\ (phase \in {"lwalk", "done"} /\ i <= nocc) => (flag[i] = (MarkOf(i) /\ okind[i] = "user"))
    /\ (phase \in {"lwalk", "done"} /\ i = nocc + 1 /\ lnum = 1) => (flag[i] = (MarkOf(i) /\ okind[i] = "user"))
    /\ (phase \in {"reduce", "type", "walk"} /\ i > nocc) => ~flag[i]

PositionOK ==
  /\ comp = 1 /\ ~bd
  /\ phase \in {"reduce", "type"} => (~seen /\ seenBy = "none" /\ derived = {})
  /\ phase = "reduce" => (expDom = "unk" /\ bindDom = "unk")
  /\ phase = "type" =>
       /\ expDom = IF oi < j THEN OrigCtxDom ELSE "unk"
       /\ bindDom = expDom
  /\ phase \in {"walk", "lwalk", "done"} =>
       /\ bindDom = OrigCtxDom
       /\ expDom = OrigCtxDom
       /\ seen = (phase # "walk" \/ oi < j \/ (oi = j /\ sub # "decide"))
       /\ seenBy = IF seen THEN "orig" ELSE "none"
  /\ presetBy = "none" /\ bindBy = "none"
  /\ ~assertFail
  /\ laterNew => later = "derive"

ReadsOK ==
  \A i \in Slots :
    /\ okind[i] \in {"user", "derived"}
    /\ odom[i] \in Doms
    /\ (phase \in {"reduce", "type"}) => (okind[i] = "user" /\ odom[i] = "unk")
    /\ (phase \in {"walk", "lwalk", "done"} /\ i <= nocc + lnum) =>
         IF DoneAt(i) /\ Gives(i) # "user"
         THEN okind[i] = "derived" /\ odom[i] = Gives(i)
         ELSE okind[i] = "user" /\ odom[i] = "unk"
    /\ i > nocc + lnum => (okind[i] = "user" /\ odom[i] = "unk")

DerivedOK ==
  /\ \A key \in derived : \E i \in Slots : okind[i] = "derived" /\ key = <<occ[i].pads, odom[i]>>
  /\ \A i \in Slots : okind[i] = "derived" => <<occ[i].pads, odom[i]>> \in derived

IndInv ==
  /\ TypeOK
  /\ StmtOK
  /\ CursorOK
  /\ PendOK
  /\ FlagOK
  /\ PositionOK
  /\ ReadsOK
  /\ DerivedOK
  /\ OrigReadsOwn
  /\ NoRoundedRow
  /\ CopyReadsWant
  /\ TypedCopyDerived
  /\ NoMissingDerived
  /\ PlainLaterKeepsUser
  /\ UntypedCopyReadsUser
  /\ PadsReadChar
  /\ CopyNeverTypes
  /\ DecidedOnce

\* Apalache's inductive check binds the constants here.
CInit ==
  /\ NCopy = 3
  /\ Mutant = "none"

---------------------------------------------------------------------------
\* Witnesses: outcomes that must be reachable.
\* the JIRA defect on develop: a fraction read as an INTEGER by the reduced equality
NotRoundedRow == ~(Final /\ frac /\ occ[oi].ctx = "unk" /\ ReadDom(oi) = "int")
\* a SUBSTR copy reads the value converted to INTEGER from a derived position (the PR's TO-BE for the copies)
NotCopyDerivedInt == ~(phase = "done" /\ \E i \in Slots : i <= nocc /\ occ[i].kind = "copy" /\ okind[i] = "derived" /\ odom[i] = "int")
\* a MERGE translation leaves its new SUBSTR copy at the user position
NotPlainLaterUser == ~(phase = "done" /\ later = "plain" /\ \E i \in Slots : occ[i].kind = "lcopy" /\ occ[i].ctx = "int" /\ okind[i] = "user")
\* the bind-domain retake compilation happens (develop with a copy's recorded domain)
NotRetake == ~(comp = 2)
\* a typed equality (a string column) decides a typed position read by an untyped copy
NotTypedPosition == ~(phase = "done" /\ Typed(expDom) /\ \E i \in Slots : i <= nocc /\ occ[i].kind = "copy" /\ okind[i] = "user")
=============================================================================
