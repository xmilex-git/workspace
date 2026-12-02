-------------------------- MODULE CollectionDomain --------------------------
(* PR 8625 (CBRD-28066), head da38099a7 (second review round; the first round's model is ../collection-domain):
   the element domains of a collection constructor at XASL generation (pt_function_to_regu ->
   pt_decide_collection_domain, pt_reader_domain), the plan's load check (stx_domain_is_decided), the server domain
   cache (tp_domain_find_set, tp_is_domain_cached, tp_domain_coll_flags_match), how the constructed value is stored
   (a value whose type is not among the element domains is stored without its type and read in another's; with no
   element domain every value keeps its own), and the collation coercion of a SUBSETEQ operand
   (pt_coerce_node_collation).
   A decision table: Init picks every input class, one step compiles, loads and runs, the invariants state the
   expected outcome per class. *)
EXTENDS Naturals, FiniteSets, Sequences

\* apalache-type: Mutant Str
\* apalache-type: Shapes Set({kind: Str, ops: Seq(Str), inner: Seq(Str), reader: Bool, cached: Str, bindty: Str, coll: Str})
\* apalache-type: shape {kind: Str, ops: Seq(Str), inner: Seq(Str), reader: Bool, cached: Str, bindty: Str, coll: Str}
\* apalache-type: phase Str
\* apalache-type: loaded Bool
\* apalache-type: flagsOk Bool
\* apalache-type: storeOk Bool
\* apalache-type: assertOk Bool
\* apalache-type: rebuilt Bool
\* apalache-type: emptied Bool
\* apalache-type: hitSame Bool

\* Mutant: "none" (head da38099a7) | "merge-base" (2e67e1d94) | "prev-head" (cc1a69380, the first review round) |
\* "no-maybe-rule" (51c5b00a1 alone: every table column, a MAYBE operand still left out) | "no-nested" |
\* "no-reader" | "keep-undecided" | "cache-top-only" | "coerce-numeric" (before da38099a7)
CONSTANTS Shapes, \* the statements: constructor kind and operand classes
  Mutant

VARIABLES shape,   \* the statement's constructor
  phase,           \* "start" | "done"
  loaded,          \* the plan passed the load check
  flagsOk,         \* the cache handed the loader a domain whose flags equal the probe's
  storeOk,         \* every value the constructor produced reads back as itself
  assertOk,        \* no debug assert in the collation coercion of a SUBSETEQ operand
  rebuilt,         \* ghost: pt_decide_collection_domain rebuilt the element list (witness)
  emptied,         \* ghost: the constructor lists no element domain (witness)
  hitSame          \* ghost: the cache returned another plan's entry with the same flags (witness)

vars == <<shape, phase, loaded, flagsOk, storeOk, assertOk, rebuilt, emptied, hitSame>>

(* operand classes: "int" an INTEGER column or literal; "str" a VARCHAR column or literal; "nvl" NVL(?, 'x') and its
   siblings: type checking left its collation to the values (ENFORCE / LEAVE), XASL generation decides it
   (pt_decide_function_collation); "bind" a bare host variable or (- ?) (MAYBE, left out of the set's data type by
   pt_add_type_to_set; its value is of the bound type bindty) *)
\* @type: (Str) => {ty: Str, fl: Str};
ParseDom(c) == IF c = "int" THEN [ty |-> "int", fl |-> "normal"]
               ELSE IF c = "str" THEN [ty |-> "str", fl |-> "normal"]
               ELSE IF c = "nvl" THEN [ty |-> "str", fl |-> "leave"]
               ELSE IF c = "row" THEN [ty |-> "seq", fl |-> "leave"]
               ELSE IF c = "rowd" THEN [ty |-> "seq", fl |-> "normal"]
               ELSE [ty |-> "var", fl |-> "normal"]
\* @type: (Str) => {ty: Str, fl: Str};
\* a nested constructor ("row": its elements left undecided by type checking) is decided before its parent
XaslDom(c) == IF c = "nvl" THEN [ty |-> "str", fl |-> "normal"]
              ELSE IF c = "row" THEN [ty |-> "seq", fl |-> "normal"] ELSE ParseDom(c)
\* @type: (Str, Str) => Str;
ValTy(c, bt) == IF c = "int" THEN "int" ELSE IF c = "bind" THEN bt ELSE IF c \in {"row", "rowd"} THEN "seq" ELSE "str"
\* @type: ({ty: Str, fl: Str}) => Bool;
Decided(d) == d.ty # "var" /\ d.fl = "normal"
\* @type: (Seq(Str)) => Set(Int);
Idx(s) == {k \in 1..3 : k <= Len(s)}

\* pt_add_type_to_set: the elements' data types, flags included, MAYBE left out
\* @type: (Seq(Str)) => Set({ty: Str, fl: Str});
ParseEls(s) == {ParseDom(s[k]) : k \in {j \in Idx(s) : ParseDom(s[j]).ty # "var"}}
\* the element-list mask the instrumented build logs: 1 INTEGER, 2 string, 4 string left to the values, 8 variable,
\* 16 decided collection, 32 undecided collection
\* @type: ({ty: Str, fl: Str}) => Int;
Bit(e) == IF e.ty = "int" THEN 1 ELSE IF e.ty = "str" THEN (IF e.fl = "normal" THEN 2 ELSE 4)
          ELSE IF e.ty = "seq" THEN (IF e.fl = "normal" THEN 16 ELSE 32) ELSE 8
\* @type: (Set({ty: Str, fl: Str})) => Int;
Mask(E) == LET Has(b) == IF \E e \in E : Bit(e) = b THEN b ELSE 0
           IN Has(1) + Has(2) + Has(4) + Has(8) + Has(16) + Has(32)
\* @type: (Set({ty: Str, fl: Str})) => Bool;
AllDecided(E) == \A e \in E : Decided(e)

\* head: an operand whose type the value decides (MAYBE) or whose XASL domain is undecided lists no element domain
\* @type: (Seq(Str)) => Bool;
AnyOpen(s) == \E k \in Idx(s) : s[k] = "bind" \/ ~Decided(XaslDom(s[k]))

(* pt_decide_collection_domain on a literal constructor (F_SET, F_MULTISET, F_SEQUENCE: IN lists, = ANY {}, row
   values, SET{}).  Head: an open operand (AnyOpen) -> no element domain; otherwise a decided domain stays and an
   undecided one lists its operands' decided domains.  prev-head / no-maybe-rule: a decided domain stays, an undecided
   one lists its decided operands (an undecided operand left out).  Merge-base: the parse tree's domain as it is. *)
\* @type: (Seq(Str)) => Set({ty: Str, fl: Str});
LitEls(s) ==
  IF Mutant = "merge-base" THEN ParseEls(s)
  ELSE IF Mutant \notin {"prev-head", "no-maybe-rule", "keep-undecided"} /\ AnyOpen(s) THEN {}
  ELSE IF AllDecided(ParseEls(s)) THEN ParseEls(s)
  ELSE {XaslDom(s[k]) : k \in {j \in Idx(s) : Mutant = "keep-undecided" \/ Decided(XaslDom(s[j]))}}

\* a table set (F_TABLE_*): head and no-maybe-rule read every output column (domain_list_column_of); prev-head the
\* subquery regu, whose domain is its first column
\* @type: (Seq(Str)) => Set({ty: Str, fl: Str});
TableEls(s) ==
  IF Mutant = "merge-base" THEN ParseEls(s)
  ELSE IF Mutant = "prev-head"
       THEN IF AllDecided(ParseEls(s)) THEN ParseEls(s) ELSE IF Decided(XaslDom(s[1])) THEN {XaslDom(s[1])} ELSE {}
  ELSE IF Mutant = "no-maybe-rule"
       THEN IF AllDecided(ParseEls(s)) THEN ParseEls(s)
            ELSE IF \A k \in Idx(s) : Decided(XaslDom(s[k])) THEN {XaslDom(s[k]) : k \in Idx(s)} ELSE {}
  ELSE IF AnyOpen(s) THEN {}
  ELSE IF AllDecided(ParseEls(s)) THEN ParseEls(s)
  ELSE {XaslDom(s[k]) : k \in Idx(s)}

\* the domains a plan carries for the constructor: the top constructor, a nested row (kind "row": the row's own
\* regu, decided before the outer one), and a derived table's reader of the column
\* @type: ({kind: Str, ops: Seq(Str), inner: Seq(Str), reader: Bool, cached: Str, bindty: Str, coll: Str}) => Set({ty: Str, fl: Str});
TopEls(sh) == IF sh.kind = "table" THEN TableEls(sh.ops) ELSE LitEls(sh.ops)
\* @type: ({kind: Str, ops: Seq(Str), inner: Seq(Str), reader: Bool, cached: Str, bindty: Str, coll: Str}) => Bool;
InnerLoads(sh) ==
  sh.kind # "row" \/ (IF Mutant = "no-nested" THEN AllDecided(ParseEls(sh.inner)) ELSE AllDecided(LitEls(sh.inner)))
\* pt_reader_domain: a reader whose parse tree domain is undecided takes the decided producer's domain
\* @type: ({kind: Str, ops: Seq(Str), inner: Seq(Str), reader: Bool, cached: Str, bindty: Str, coll: Str}) => Bool;
ReaderLoads(sh) ==
  \/ ~sh.reader
  \/ IF Mutant \in {"merge-base", "no-reader"} THEN AllDecided(ParseEls(sh.ops)) ELSE AllDecided(TopEls(sh))

(* the server's domain cache at load (or_unpack_domain -> tp_domain_find_set): another plan's entry of the same
   types is there with flags "same" or "other" (an undecided twin); head compares every element's collation flag,
   the CBRD-27016 check only the top level, the merge-base find_set none *)
\* @type: ({kind: Str, ops: Seq(Str), inner: Seq(Str), reader: Bool, cached: Str, bindty: Str, coll: Str}) => Bool;
CacheGivesOther(sh) ==
  /\ sh.cached = "other"
  /\ \/ Mutant = "merge-base"
     \/ (Mutant = "cache-top-only" /\ sh.kind = "row")

\* a value whose type is among the element domains, or a set with no element domain, reads back as itself; another
\* value is stored without its type and read in an element domain's (SET{?, 1} with 2.5 -> {1, 67240217})
\* @type: ({kind: Str, ops: Seq(Str), inner: Seq(Str), reader: Bool, cached: Str, bindty: Str, coll: Str}) => Bool;
StoredRight(sh) ==
  LET E == TopEls(sh)
      V == {ValTy(sh.ops[k], sh.bindty) : k \in Idx(sh.ops)}
  IN E = {} \/ (\A v \in V : \E e \in E : v = e.ty)

\* pt_coerce_node_collation on an element of a SUBSETEQ operand: a NUMERIC literal carries its precision in a data
\* type; head returns a value without a collation as it is, the earlier code asserted on it (debug)
\* @type: ({kind: Str, ops: Seq(Str), inner: Seq(Str), reader: Bool, cached: Str, bindty: Str, coll: Str}) => Bool;
CoerceOk(sh) == ~(sh.coll = "num" /\ Mutant \in {"merge-base", "prev-head", "coerce-numeric"})

Init ==
  /\ shape \in Shapes
  /\ phase = "start" /\ loaded = FALSE /\ flagsOk = TRUE /\ storeOk = TRUE /\ assertOk = TRUE
  /\ rebuilt = FALSE /\ emptied = FALSE /\ hitSame = FALSE

\* compile (XASL generation), load (stx_map_stream_to_xasl with the cache), run
Run ==
  /\ phase = "start"
  /\ LET plan == AllDecided(TopEls(shape)) /\ InnerLoads(shape) /\ ReaderLoads(shape)
         other == CacheGivesOther(shape)
     IN /\ loaded' = (plan /\ ~other)
        /\ flagsOk' = ~other
        /\ storeOk' = (plan /\ ~other => StoredRight(shape))
        /\ assertOk' = CoerceOk(shape)
        /\ rebuilt' = (Mutant # "merge-base" /\ TopEls(shape) # ParseEls(shape.ops))
        /\ emptied' = (TopEls(shape) = {})
        /\ hitSame' = (shape.cached = "same")
  /\ phase' = "done"
  /\ UNCHANGED shape

Next == Run \/ (phase = "done" /\ UNCHANGED vars)
Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
Classes == {"int", "str", "nvl", "bind"}
\* sequences of one or two operand classes
\* @type: Set(Seq(Str));
Ops == {<<c>> : c \in Classes} \cup {<<c, d>> : c \in Classes, d \in Classes}
\* @type: Set(Seq(Str));
Ops3 == Ops \cup {<<c, d, e>> : c \in Classes, d \in Classes, e \in Classes}
ScaleShapes == [kind : {"lit", "table", "row"}, ops : Ops3, inner : Ops, reader : BOOLEAN, cached : {"none", "same", "other"},
                bindty : {"int", "str", "num"}, coll : {"none", "str", "num"}]
AllShapes == [kind : {"lit", "table", "row"}, ops : Ops, inner : Ops, reader : BOOLEAN, cached : {"none", "same", "other"},
              bindty : {"int", "str", "num"}, coll : {"none", "str", "num"}]

TypeOK == phase \in {"start", "done"} /\ loaded \in BOOLEAN /\ flagsOk \in BOOLEAN /\ storeOk \in BOOLEAN
          /\ assertOk \in BOOLEAN /\ rebuilt \in BOOLEAN /\ emptied \in BOOLEAN /\ hitSame \in BOOLEAN
          /\ shape \in Shapes

\* C1 (JIRA Expected Result; PR body TO-BE): every such plan loads (no ER_QPROC_DOMAIN_UNRESOLVED, no debug assert)
AllLoad == phase = "done" => loaded
\* C2 (PR body 원인 2): the cache never hands one plan's element domains to a plan whose element flags differ
CacheFlags == phase = "done" => flagsOk
\* C3 (PR body "결과는 CBRD-27817 이전과 같습니다"; author's reply 2026-11-20: every column of a table set keeps its
\* type) and C4 (594d76feb: a MAYBE or undecided operand lists no element domain, so each value keeps its own): every
\* value of every constructor reads back as itself, the shapes develop read wrong included
StoreRight == phase = "done" => storeOk
\* C5 (da38099a7): a SUBSETEQ that applies a collation to a set holding a NUMERIC literal does not assert
NoAssert == phase = "done" => assertOk
NotRebuilt == ~rebuilt
NotEmptied == ~emptied
NotHitSame == ~hitSame

IndInv ==
  /\ TypeOK
  /\ AllLoad
  /\ CacheFlags
  /\ StoreRight
  /\ NoAssert
  /\ (phase = "start" => (~loaded /\ flagsOk /\ storeOk /\ assertOk))

\* one shape: the trace spec checks the logged rules, not the shape enumeration
\* @type: Set({kind: Str, ops: Seq(Str), inner: Seq(Str), reader: Bool, cached: Str, bindty: Str, coll: Str});
CIShapes == {[kind |-> "lit", ops |-> <<"int">>, inner |-> <<"int">>, reader |-> FALSE, cached |-> "none", bindty |-> "int", coll |-> "none"]}

CInit == Shapes = {[kind |-> "lit", ops |-> <<"bind", "int">>, inner |-> <<"int">>, reader |-> TRUE, cached |-> "other", bindty |-> "num", coll |-> "num"],
                   [kind |-> "table", ops |-> <<"int", "nvl">>, inner |-> <<"nvl", "int">>, reader |-> FALSE, cached |-> "other", bindty |-> "int", coll |-> "none"]}
         /\ Mutant = "none"
=============================================================================
