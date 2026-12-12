-------------------------- MODULE CrashSqlPaths --------------------------
(* Path generation only (cubrid-unit-test, "When the code cannot follow a path"). CrashSql lets the handler's copy of
   a length with a pointer of no valid statement read other bytes or fail: the claims need no more than that. The
   code is narrower when the node has no pointer yet (a null sql): the system call fails, and nothing is read. This
   module is CrashSql whose copy of a null pointer fails: the cfgs whose paths the engine's path tests follow run it
   (CrashSqlPaths.<cfg>), the checked model stays CrashSql. The restriction is in the next-state relation, not an
   ACTION_CONSTRAINT (an invariant is checked on a successor an action constraint refuses). *)
EXTENDS CrashSql

\* HCopy, failing on a node that has no pointer; tla2path names the step HCopyP
HCopyP == HCopy /\ (hp = 0 => otext'[hcur] = Unreadable)

\* CrashSql's Next with HCopyP for HCopy, written out so that TLC names each step by its action
NextP ==
  \/ Finished
  \/ \E s \in S, n \in N : AcquireCas(s, n) \/ AcquireLoad(s, n) \/ AllocNew(s, n)
  \/ \E s \in S : AcquireStore(s) \/ Push(s) \/ Identify(s) \/ Begin(s) \/ PubPtr(s) \/ PubLen(s) \/ Clear(s)
                  \/ Free(s) \/ Forget(s) \/ Release(s)
  \/ \E c \in 0..NS : Crash(c)
  \/ HPick \/ HInUse \/ HLen \/ HPtr \/ HCopyP

SpecP == Init /\ [][NextP]_vars
=============================================================================
