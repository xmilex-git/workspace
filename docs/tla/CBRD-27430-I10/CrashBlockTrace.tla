--------------------------- MODULE CrashBlockTrace ---------------------------
(* Trace validation: is a run an instrumented build recorded a behavior of CrashBlock? The run spans server
   lifetimes: it starts with the database's record empty and the server down, and each event names the action and
   the model thread (p, 1..NT; 0 for the server or the operator), with the outcome the code logged:
     Boot b=<build> blk=<bitmask of the refused statements>   cas_crash_block_load
     Start s=<statement> r=<1 refused, 0 not>                 fn_prepare_internal / fn_execute_batch check
     Enter, Exit                                              enter_server / exit_server of a thread with a statement
     Finish                                                   cas_server_crash_sql_end of a published statement
     Fault                                                    crash_handler / abort_handler entered (a fault of its own)
     Write w=<1 a line written, 0 none>                       er_crash_block_record after the hook
     Reset                                                    er_crash_set_default after SIG_DFL
     Return                                                   the handler returns (the process ends)
     Kill, Delete s=<statement>, Upgrade                      the run's script: kill -9, the lines removed, a build
   traces/convert.py numbers the threads, the statements (by hash) and the builds by first appearance. A fault under
   the default action ends the process with no handler and is not logged: the runs make one fault per lifetime.
   Accepted iff TLC reaches i = Len(TraceLog). *)
EXTENDS CrashBlock, CrashBlockTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

\* the record is empty and the server is down before the run's first boot
TInitDown ==
  /\ up = FALSE
  /\ pc = [t \in T |-> "idle"]
  /\ st = [t \in T |-> 0]
  /\ attr = [t \in T |-> FALSE]
  /\ disp = "hnd"
  /\ rec = [s \in S |-> [b \in B |-> 0]]
  /\ fc = [s \in S |-> [b \in B |-> 0]]
  /\ build = 1
  /\ blocked = {}
  /\ need = FALSE
  /\ wrote = FALSE
  /\ lost = FALSE
  /\ deaths = 0
  /\ refused = {}
  /\ lines = 0
  /\ dflBy = "none"
  /\ lostOwn = FALSE
  /\ i = 0

Ev == TraceLog[i + 1]

Bit(m, k) == (m \div (2 ^ (k - 1))) % 2 = 1

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "Boot"    /\ build = Ev.b /\ Boot /\ blocked' = {s \in S : Bit(Ev.blk, s)}
     \/ Ev.a = "Start"   /\ Start(Ev.p, Ev.s) /\ ((Ev.r = 1) <=> (Ev.s \in blocked))
     \/ Ev.a = "Enter"   /\ Enter(Ev.p)
     \/ Ev.a = "Exit"    /\ Exit(Ev.p)
     \/ Ev.a = "Finish"  /\ Finish(Ev.p)
     \/ Ev.a = "Fault"   /\ disp = "hnd" /\ Fault(Ev.p)
     \/ Ev.a = "Write"   /\ Write(Ev.p) /\ ((Ev.w = 1) <=> (lines' = lines + 1))
     \/ Ev.a = "Reset"   /\ Reset(Ev.p)
     \/ Ev.a = "Return"  /\ Return(Ev.p)
     \/ Ev.a = "Kill"    /\ Kill
     \/ Ev.a = "Delete"  /\ Delete(Ev.s)
     \/ Ev.a = "Upgrade" /\ Upgrade

TSpec == TInitDown /\ [][Logged]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
