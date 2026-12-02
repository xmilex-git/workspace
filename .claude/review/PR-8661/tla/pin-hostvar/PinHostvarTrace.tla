------------------------- MODULE PinHostvarTrace -------------------------
(* Trace validation: is a run of the instrumented head build (7ef968e660 + TLATRACE, MAP.md "Trace validation") a
   behavior of PinHostvar's rules?  Events: Mark (expr_scan_pred_build () pinned a host variable leaf), Prepare
   (expr_scan_pred_prepare () walks the pinned leaves before a batch loads its constants), Use (the row path reads a
   pinned leaf, expr_scan_side_value ()), Conv (expr_pred_pin_hostvar () converted: leaf, query id, NULL bind), Hit
   (it returned at once: leaf, query id), Reset (expr_pred_pin_reset () at the final clear).  The rules are PinNext's:
   a Hit only on a valid pin of the same query id, a Conv only where no such pin is held (C3: one per execution),
   a Reset turns the pin off (C2). *)
EXTENDS PinHostvar, PinHostvarTraceData, Sequences

CONSTANTS TraceLog
VARIABLES i, valid, stamp
TVars == <<vars, i, valid, stamp>>

Has(k, f) == f \in DOMAIN TraceLog[k]
Leaves == {TraceLog[k].leaf : k \in {j \in DOMAIN TraceLog : Has(j, "leaf")}}
Ev == TraceLog[i + 1]

TInit == Init /\ i = 0 /\ valid = [l \in Leaves |-> FALSE] /\ stamp = [l \in Leaves |-> 0]

TStutter == Ev.a \in {"Mark", "Prepare", "Use"} /\ UNCHANGED <<valid, stamp>>
TConv == Ev.a = "Conv" /\ ~(valid[Ev.leaf] /\ stamp[Ev.leaf] = Ev.stamp)
         /\ valid' = [valid EXCEPT ![Ev.leaf] = (Ev.stamp # 0)] /\ stamp' = [stamp EXCEPT ![Ev.leaf] = Ev.stamp]
THit == Ev.a = "Hit" /\ valid[Ev.leaf] /\ stamp[Ev.leaf] = Ev.stamp /\ UNCHANGED <<valid, stamp>>
TReset == Ev.a = "Reset" /\ valid' = [valid EXCEPT ![Ev.leaf] = FALSE] /\ UNCHANGED stamp

TNext == i < Len(TraceLog) /\ (TStutter \/ TConv \/ THit \/ TReset) /\ i' = i + 1 /\ UNCHANGED vars
TSpec == TInit /\ [][TNext]_TVars
TraceNotDone == i < Len(TraceLog)
=============================================================================
