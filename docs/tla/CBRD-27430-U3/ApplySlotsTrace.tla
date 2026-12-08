------------------------- MODULE ApplySlotsTrace -------------------------
(* Trace validation of ApplySlots against the applier state table of an instrumented server (TLATRACE lines of
   css_notify_ha_log_applier_state and css_change_ha_server_state, and of the applier's session). A session
   tells "unregistered" when it registers too, before it has an entry: the model has no step for that, so the
   event changes nothing here; the same notice after the applier's end is AppUnreg. *)
EXTENDS ApplySlots, ApplySlotsTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]

\* css_ha_server_state_string
SrvOf(s) == IF s = "to-be-active" THEN "to_be_active" ELSE s

Logged ==
    /\ i < Len(TraceLog)
    /\ i' = i + 1
    /\ \/ Ev.a = "AppStart" /\ AppStart(Ev.p)
       \/ Ev.a = "AppEnd" /\ AppEnd(Ev.p)
       \/ Ev.a = "Notify" /\ Ev.s # "unregistered" /\ AppNotify(Ev.p, Ev.s) /\ srv' = SrvOf(Ev.srv)
       \/ /\ Ev.a = "Notify" /\ Ev.s = "unregistered"
          /\ IF app[Ev.p] = "ending" THEN AppUnreg(Ev.p) /\ srv' = SrvOf(Ev.srv) ELSE UNCHANGED vars
       \/ Ev.a = "NotifySame" /\ UNCHANGED vars
       \/ Ev.a = "ChangeState" /\ Ev.from = "standby" /\ Ev.req = "active" /\ ToBeActive /\ srv' = SrvOf(Ev.srv)
       \/ Ev.a = "ChangeState" /\ ~(Ev.from = "standby" /\ Ev.req = "active") /\ srv = SrvOf(Ev.srv) /\ UNCHANGED vars

TSpec == TInit /\ [][Logged]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
