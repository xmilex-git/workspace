------------------------- MODULE MethodFoldPaths -------------------------
(* Path generation only (cubrid-unit-test, "When the code cannot follow a path"). MethodFold lets one dispatch do up
   to MaxOps ops (a query, a failing query, a transaction end) before it returns; method_dispatch handles one
   callback request, and a routine raises one dispatch per request (MAP.md, TNext). The outcomes are the same, the
   step is wider than the code's. This module is MethodFold with one op per dispatch frame: the witness and mutant
   cfgs whose paths the engine's path tests follow run it (MethodFoldPaths.<cfg>), the checked model stays
   MethodFold. The restriction is a conjunct of the next-state relation, not an ACTION_CONSTRAINT: TLC checks an
   invariant on a successor an action constraint refuses, so a refused op could still end a path.
   The second restriction: a callback's query runs a cached plan. Its statement is a prepared one (callback_handler::
   prepare, then execute), so qmgr_process_query takes a clone of the XASL cache and installs no unpack info
   (uxi = "nil"); the one-shot stream of MethodFold (uxi = "nested") needs a server with the plan cache off. *)
EXTENDS MethodFold

VARIABLE did   \* did[s][k]: the dispatch frame of session s at depth k has done its op (history)

\* an op of a dispatch (TQuery1, TErr, TCommit); TNext counts an op too, outside a dispatch
OpIn(s) == sp[s] = "disp" /\ ops'[s] > ops[s]

InitP == Init7 /\ did = [s \in Sess |-> [k \in 1..MaxDepth |-> FALSE]]

NextP ==
  /\ Next7
  /\ \A s \in Sess : OpIn(s) => ~did[s][dep[s]]
  /\ \A s \in Sess : uxi'[s] # "nested"
  /\ did' = [s \in Sess |-> [k \in 1..MaxDepth |->
               IF dep'[s] > dep[s] /\ k = dep'[s] THEN FALSE
               ELSE IF OpIn(s) /\ k = dep[s] THEN TRUE
               ELSE did[s][k]]]

SpecP == InitP /\ [][NextP]_<<all, did>>
=============================================================================
