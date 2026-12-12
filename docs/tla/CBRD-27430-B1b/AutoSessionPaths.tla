--------------------------- MODULE AutoSessionPaths ---------------------------
(* Path generation only (cubrid-unit-test, "When the code cannot follow a path"): AutoSession narrowed to the
   interleavings the code's threads can produce. The checked model stays AutoSession. *)
EXTENDS AutoSession

\* handle_yield_try passes over the registry in one hold of registry_mutex, in the registry's order: the pass is one
\* run of steps, and it starts when at most one session is idle, so its answer does not hang on the order
YieldTryAtomic ==
  /\ \A d \in D : cpc[d] = "tcas" => rset'[d] # rset[d]
  /\ \A d \in D : (cpc[d] = "idle" /\ cpc'[d] = "tcas") => Cardinality({u \in Reg(d) : st[u] = "idle"}) <= 1

\* handle_reset marks and yields every binding of the broker in one hold of registry_mutex
ResetAtomic == \A d \in D : cpc[d] \in {"rmark", "rcas"} => cpc'[d] # cpc[d]

\* a connection starts inside a transaction (con_status IN_TRAN): its session marks itself idle (registry_auto_ready)
\* only after a request ended outside one
FirstTopDirty == \A t \in T : (pc[t] = "top" /\ pc'[t] # "top" /\ clean'[t]) => reqs[t] > 0

\* the server's channel thread serves the HANDOFF after the control messages queued before it: a job is admitted
\* when its server's queue holds none (the IDLE_WATCH 0 of the admission itself is served at once)
AdmitAfterQueue == (slotsUsed' > slotsUsed) => qn[db[job]] = 0

\* the end of the stream is read as a request header: registry_auto_begin_request takes the session from idle, and no
\* YIELD_TRY or reset yields it on its way out
ExitNotYielded == \A t \in T : (pc[t] = "exit" /\ st[t] # "yielded") => st'[t] # "yielded"

Followable == YieldTryAtomic /\ ResetAtomic /\ FirstTopDirty /\ AdmitAfterQueue /\ ExitNotYielded
=============================================================================
