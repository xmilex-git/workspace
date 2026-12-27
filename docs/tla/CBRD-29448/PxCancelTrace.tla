---------------------------- MODULE PxCancelTrace ----------------------------
(* Trace validation: is a run that an instrumented build recorded a behavior of PxCancel?
   The build logs the opening and the close of a section, the setting of the interrupt by a cancel, the first look of
   each worker that found it, and the clear. Looks that found nothing are not logged (Hidden). *)
EXTENDS PxCancel, PxCancelTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

Log == TraceLog
TInit == Init /\ i = 0
Ev == Log[i + 1]
Found(w) == res[w] = "run" /\ res'[w] = "intr"
Logged ==
  /\ i < Len(Log)
  /\ i' = i + 1
  /\ \/ Ev.a = "Open" /\ Ev.p = Opener /\ O_open /\ sections' = Ev.sections
     \/ Ev.a = "Cancel" /\ pc[Nest] = "Done" /\ U_cancel /\ intr'
     \/ Ev.a = "Found" /\ \E w \in Workers \ {Nest} : w = Ev.p /\ W_look(w) /\ Found(w) /\ sections = Ev.sections
     \/ Ev.a = "Close" /\ O_close /\ sections' = Ev.sections /\ (kept <=> Ev.kept = 1) /\ (intr <=> Ev.intr = 1)
                       /\ (Ev.err = -4 => err' = "intr") /\ (Ev.err = -539 => err' = "real")
                       /\ (Ev.err = 0 => err' = "none") /\ (Ev.cleared = 1 <=> (intr /\ ~intr'))
NestDone == pc[Nest] = "Done"
\* The recorded runs open one section: the nested job, which they do not have, runs to its end first.
Hidden == /\ UNCHANGED i
          /\ \/ ~NestDone /\ (N_start \/ N_open \/ N_join \/ N_clear \/ N_close \/ N_report \/ \E w \in Inner : I_start(w) \/ I_look(w))
             \/ NestDone /\ \E w \in Workers \ {Nest} : W_start(w) \/ (W_look(w) /\ ~Found(w))
             \/ O_wait \/ (NestDone /\ (O_join \/ O_take))
TSpec == TInit /\ [][Logged \/ Hidden]_TVars
TraceNotDone == i < Len(Log)
=============================================================================
