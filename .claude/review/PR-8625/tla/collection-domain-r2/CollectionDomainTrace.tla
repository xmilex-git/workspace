------------------------ MODULE CollectionDomainTrace ------------------------
(* Trace validation: is a run of the instrumented head build (da38099a7 + TLATRACE, MAP.md "Trace validation") a
   behavior of CollectionDomain's rules?  SA mode, one process: the compile logs, for every collection constructor
   pt_function_to_regu makes (after pt_decide_collection_domain), its kind (lit, or table for the F_TABLE_ functions),
   the class of up to three operands (op1..op3: int, str, nvl, bind = a MAYBE operand, oth = another type), their XASL
   domain bits (x1..x3; a table set: the subquery's output columns), whether the parse tree domain was decided (pd),
   and the element mask before (bef) and after (out).  Masks: 1 INTEGER, 2 string, 4 string left to the values,
   8 variable, 16 decided collection, 32 undecided collection, 64 another decided type.  The load logs every load
   check (undecided domains counted) and every collection domain tp_domain_find_set found in its cache. *)
EXTENDS CollectionDomain, CollectionDomainTraceData

CONSTANTS TraceLog
VARIABLES i
TVars == <<vars, i>>

Ev == TraceLog[i + 1]
DecBit(b) == b \in {1, 2, 16, 64}
Op(k) == IF k = 1 THEN Ev.op1 ELSE IF k = 2 THEN Ev.op2 ELSE Ev.op3
X(k) == IF k = 1 THEN Ev.x1 ELSE IF k = 2 THEN Ev.x2 ELSE Ev.x3
\* the operand bits are single bits: their OR is the sum of the distinct decided ones
OrX == LET S == {X(k) : k \in {j \in 1..3 : j <= Ev.n}}
       IN (IF 1 \in S THEN 1 ELSE 0) + (IF 2 \in S THEN 2 ELSE 0) + (IF 16 \in S THEN 16 ELSE 0) + (IF 64 \in S THEN 64 ELSE 0)
\* AnyOpen of the spec: a MAYBE operand, or one whose XASL domain is undecided
Open == \E k \in 1..3 : k <= Ev.n /\ (Op(k) = "bind" \/ ~DecBit(X(k)))

TInit == Init /\ i = 0

\* pt_decide_collection_domain (LitEls / TableEls): an open operand -> no element domain; otherwise a decided domain
\* stays, an undecided one lists every operand's (a table set: every column's) decided domain
TDecide ==
  /\ Ev.a = "Decide"
  /\ IF Open THEN Ev.out = 0 ELSE IF Ev.pd = 1 THEN Ev.out = Ev.bef ELSE Ev.out = OrX
\* C1: the plan loads
TLoad == Ev.a = "Load" /\ Ev.n = 0
\* C2: a cached collection domain the loader gets carries the probe's flags
TFind == Ev.a = "Find" /\ Ev.same = 1

TNext == i < Len(TraceLog) /\ (TDecide \/ TLoad \/ TFind) /\ i' = i + 1 /\ UNCHANGED vars
TSpec == TInit /\ [][TNext]_TVars
TraceNotDone == i < Len(TraceLog)
=============================================================================
