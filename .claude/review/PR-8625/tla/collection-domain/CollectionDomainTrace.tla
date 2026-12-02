------------------------ MODULE CollectionDomainTrace ------------------------
(* Trace validation: is a run of the instrumented head build (cc1a69380 + TLATRACE, MAP.md "Trace validation") a
   behavior of CollectionDomain's rules?  The client (csql) logs, for every collection constructor pt_function_to_regu
   makes (after pt_decide_collection_domain): its kind (lit, or table for the F_TABLE_ functions), whether the parse tree domain
   was decided (pd), the element mask before (bef) and after (out), and the XASL domain bit of up to three operands
   (x1..x3; a table set: its subquery's output columns).  Masks: 1 INTEGER, 2 string, 4 string left to the values,
   8 variable, 16 decided collection, 32 undecided collection, 64 another type.  The server logs every load check
   (undecided domains counted) and every collection domain tp_domain_find_set found in its cache. *)
EXTENDS CollectionDomain, CollectionDomainTraceData

CONSTANTS TraceLog
VARIABLES i, h1
TVars == <<vars, i, h1>>

Ev == TraceLog[i + 1]
DecBit(b) == b \in {1, 2, 16, 64}
\* the operand bits are single bits: their OR is the sum of the distinct decided ones
OrDec(a, b, c) == LET S == {x \in {a, b, c} : DecBit(x)} IN
                  (IF 1 \in S THEN 1 ELSE 0) + (IF 2 \in S THEN 2 ELSE 0) + (IF 16 \in S THEN 16 ELSE 0) + (IF 64 \in S THEN 64 ELSE 0)

TInit == Init /\ i = 0 /\ h1 = FALSE

(* pt_decide_collection_domain, as LitEls / TableEls state it: a decided domain stays; otherwise a literal
   constructor keeps its decided operands' domains and a table set its subquery regu's, the first column's *)
TDecide ==
  /\ Ev.a = "Decide"
  /\ IF Ev.pd = 1 THEN Ev.out = Ev.bef
     ELSE IF Ev.kind = "table" THEN Ev.out = (IF DecBit(Ev.x1) THEN Ev.x1 ELSE 0)
     ELSE Ev.out = OrDec(Ev.x1, Ev.x2, Ev.x3)
  \* H1 in the run: a table set whose later column's decided type is not among the kept element domains
  /\ h1' = (h1 \/ (Ev.kind = "table" /\ Ev.pd = 0 /\ Ev.n >= 2 /\ DecBit(Ev.x2) /\ Ev.x2 # Ev.x1))
\* C1: the plan loads
TLoad == Ev.a = "Load" /\ Ev.n = 0 /\ UNCHANGED h1
\* C2: a cached collection domain the loader gets carries the probe's flags
TFind == Ev.a = "Find" /\ Ev.same = 1 /\ UNCHANGED h1

TNext == i < Len(TraceLog) /\ (TDecide \/ TLoad \/ TFind) /\ i' = i + 1 /\ UNCHANGED vars
TSpec == TInit /\ [][TNext]_TVars
TraceNotDone == i < Len(TraceLog)
NoH1 == ~h1
=============================================================================
