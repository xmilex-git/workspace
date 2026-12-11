------------------------- MODULE MasterAdoptPaths -------------------------
(* Path generation only (cubrid-unit-test, "When the code cannot follow a path"). MasterAdopt lets a session start
   commit until stop() has walked the registry (stopPhase in run, ch_shut, reg_shut): the claims need no more than
   that. The code is narrower: handle_direct_connect reads m.stopping again under ch.send_mutex -> m.registry_mutex
   and refuses once it is set, which StopBegin does. This module is MasterAdopt with Commit only before the stop
   (save under Mutant = "no_stop_recheck", whose defect is that read): the witness cfgs whose paths the engine's path
   tests follow run it (MasterAdoptPaths.<cfg>), the checked model stays MasterAdopt. The restriction is in the next-state relation, not an ACTION_CONSTRAINT: TLC checks an invariant on a successor an action constraint
   refuses, so a refused Commit could still end a path. *)
EXTENDS MasterAdopt

\* Commit, before the stop begins; tla2path names the step CommitP
CommitP(c) == Commit(c) /\ (stopPhase = "run" \/ Mutant = "no_stop_recheck")

\* MasterAdopt's Next with CommitP for Commit, written out so that TLC names each step by its action
NextP ==
  \/ (\E c \in Conns :
        \/ ToolConnect(c)
        \/ MasterReject(c)
        \/ MasterTransfer(c)
        \/ MasterFree(c)
        \/ ChanEnd(c)
        \/ Prep(c)
        \/ AbortPrep(c)
        \/ CommitP(c)
        \/ ChanExit(c)
        \/ SessUnregister(c)
        \/ SessSignOff(c)
        \/ SessClose(c))
  \/ (\E c \in Conns, f \in Fds : RecvInsert(c, f) \/ RecvRefuse(c, f))
  \/ MasterCrash
  \/ MasterRestart
  \/ LinkDown
  \/ LinkUp
  \/ LoopExit
  \/ StopBegin
  \/ StopShutChannels
  \/ StopShutRegistry
  \/ StopWaitReg
  \/ StopWaitFinishers
  \/ StopJoinFree
  \/ ProcClose

SpecP == Init /\ [][NextP]_vars
=============================================================================
