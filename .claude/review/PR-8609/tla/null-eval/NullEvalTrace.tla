---------------------------- MODULE NullEvalTrace ----------------------------
(* Trace validation: is a run of the instrumented head build (9be024bb5 + TLATRACE, MAP.md "Trace validation") a
   behavior of NullEval's rules?  The client (csql -S) logs, at every qo_expr_rejects_null () call, the term as the
   model's grammar (t the target column, c any other column or host variable, k1 a constant, nul NULL; lt stands for
   <>, <, <=, >, >=; in for IN and a RANGE of equalities) and the set of truth values qo_null_eval_list () returned.
   Each step accepts the event only if the model's abstract evaluation AE gives the same set, and the set covers every
   value the term takes in three-valued logic with the target column NULL. *)
EXTENDS NullEval, NullEvalTraceData

CONSTANTS TraceLog
VARIABLE i
TVars == <<vars, i>>
Ev == TraceLog[i + 1]

TInit == term = Leaf("t") /\ phase = "start" /\ sound = TRUE /\ rejects = FALSE /\ i = 0
TStep ==
  /\ i < Len(TraceLog)
  /\ AE(Ev.t) = Ev.m
  /\ \A env \in Envs : Covers(Ev.m, CE(Ev.t, env))
  /\ i' = i + 1
  /\ UNCHANGED vars
TSpec == TInit /\ [][TStep]_TVars
TraceNotDone == i < Len(TraceLog)
=============================================================================
