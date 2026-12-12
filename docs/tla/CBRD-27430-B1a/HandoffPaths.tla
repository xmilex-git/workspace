---------------------------- MODULE HandoffPaths ----------------------------
(* Path generation only (cubrid-unit-test, "When the code cannot follow a path"): the cfgs here are Handoff's with the
   constants the engine's path tests can drive (no server crash: a process boundary). The code's thread structure is
   in Handoff's Next (CodeOrder). *)
EXTENDS Handoff
=============================================================================
