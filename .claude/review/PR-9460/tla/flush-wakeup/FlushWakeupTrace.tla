-------------------------- MODULE FlushWakeupTrace --------------------------
(* Is a run that the instrumented build of the PR head recorded a behavior of
   FlushWakeup? Each event is the action it names, by that thread, with the
   logged value. Hidden: steps that the build does not log. *)
EXTENDS FlushWakeup, FlushWakeupTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>
TInit == Init /\ i = 0
\* TLC evaluates this definition one time, but a constant that a cfg replaces at each use
Log == TraceLog
Ev == Log[i + 1]
B(x) == x = 1
p == Ev.p

Logged ==
  /\ i < Len(Log) /\ i' = i + 1 /\ UNCHANGED hw
  /\ \/ Ev.a = "D_top"    /\ D_top /\ stop = B(Ev.stop)
     \/ Ev.a = "D_exec"   /\ D_exec /\ up = B(Ev.up) /\ req = B(Ev.req)
     \/ Ev.a = "D_bc"     /\ D_bc
     \/ Ev.a = "D_pstop"  /\ D_pstop /\ stop = B(Ev.stop)
     \/ Ev.a = "D_setup"  /\ (D_setup \/ D_late) /\ req = B(Ev.req)
     \/ Ev.a = "D_goto"   /\ D_goto
     \/ Ev.a = "D_hwstop" /\ D_hwstop /\ stop = B(Ev.stop)
     \/ Ev.a = "D_hwreq"  /\ D_hwreq /\ req = B(Ev.req)
     \/ Ev.a = "D_run"    /\ D_run /\ (status = "AWAKE") = B(Ev.awakened)
     \/ Ev.a = "K_req"    /\ K_req(p)
     \/ Ev.a = "K_read"   /\ K_read(p) /\ (Seen = "SLEEP") = B(Ev.asleep)
     \/ Ev.a = "K_awake"  /\ K_lock(p) /\ (status = "SLEEP") = B(Ev.woke)
     \/ Ev.a = "C_while"  /\ C_while(p) /\ need[p] = B(Ev.need)
     \/ Ev.a = "C_check"  /\ C_check(p) /\ need[p] = B(Ev.need)
     \/ Ev.a = "C_wait"   /\ C_wait(p)
     \/ Ev.a = "C_woke"   /\ C_woke(p)
     \/ Ev.a = "S_stop"   /\ StopNow
     \/ Ev.a = "S_join"   /\ S_join

\* a hidden step of a thread runs directly before the next event that needs it: fewer interleavings, no lost behavior
Hidden ==
  /\ i < Len(Log) /\ UNCHANGED <<i, hw>>
  /\ \/ D_flush \/ D_lock \/ D_enter \/ D_woke
     \/ Boot /\ Ev.a = "D_exec" /\ Ev.up = 1
     \/ Boot /\ Ev.a = "C_while"
     \/ D_timeout /\ Ev.a = "D_run" /\ Ev.awakened = 0
     \/ \E w \in Wakers : K_notify(w) \/ O_end(w)
     \/ Ev.a = "C_while" /\ C_append(p)
     \/ Ev.a = "C_woke" /\ Ev.timeout = 1 /\ C_timeout(p)
     \/ Ev.a \in {"C_while", "C_check"} /\ Ev.need = 0 /\ OtherFlush
TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(Log)
=============================================================================
