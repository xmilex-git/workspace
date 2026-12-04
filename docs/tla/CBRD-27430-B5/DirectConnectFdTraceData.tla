----------------------- MODULE DirectConnectFdTraceData ------------------------
(* Recorded from the instrumented optdebug build of cas-fold-v2 (MAP.md, Trace validation).
   Source: traces/fd-lifecycle.log. *)

FdLifecycle == <<
  [a |-> "Accept", c |-> 1, f |-> 1],
  [a |-> "DirectRejectEarly", c |-> 1],
  [a |-> "Accept", c |-> 2, f |-> 2],
  [a |-> "DirectPrep", c |-> 2],
  [a |-> "DirectCommit", c |-> 2],
  [a |-> "ChannelExitAfterTransfer", c |-> 2],
  [a |-> "SessUnregister", c |-> 2, dse |-> 0],
  [a |-> "SessFinishClose", c |-> 2],
  [a |-> "Accept", c |-> 3, f |-> 1],
  [a |-> "DirectPrep", c |-> 3],
  [a |-> "DirectCommit", c |-> 3],
  [a |-> "ChannelExitAfterTransfer", c |-> 3],
  [a |-> "StopBegin"],
  [a |-> "StopShutChannels"],
  [a |-> "StopShutRegistry"],
  [a |-> "SessUnregister", c |-> 3, dse |-> 0],
  [a |-> "SessFinishClose", c |-> 3],
  [a |-> "StopWaitReg"],
  [a |-> "StopWaitFinishers"],
  [a |-> "StopJoinChannels"]
>>

BadCloseBeforeUnreg == <<
  [a |-> "Accept", c |-> 1, f |-> 1],
  [a |-> "DirectRejectEarly", c |-> 1],
  [a |-> "Accept", c |-> 2, f |-> 2],
  [a |-> "DirectPrep", c |-> 2],
  [a |-> "DirectCommit", c |-> 2],
  [a |-> "ChannelExitAfterTransfer", c |-> 2],
  [a |-> "SessFinishClose", c |-> 2],
  [a |-> "SessUnregister", c |-> 2, dse |-> 0],
  [a |-> "Accept", c |-> 3, f |-> 1],
  [a |-> "DirectPrep", c |-> 3],
  [a |-> "DirectCommit", c |-> 3],
  [a |-> "ChannelExitAfterTransfer", c |-> 3],
  [a |-> "StopBegin"],
  [a |-> "StopShutChannels"],
  [a |-> "StopShutRegistry"],
  [a |-> "SessUnregister", c |-> 3, dse |-> 0],
  [a |-> "SessFinishClose", c |-> 3],
  [a |-> "StopWaitReg"],
  [a |-> "StopWaitFinishers"],
  [a |-> "StopJoinChannels"]
>>

BadDirectSessEnd == <<
  [a |-> "Accept", c |-> 1, f |-> 1],
  [a |-> "DirectRejectEarly", c |-> 1],
  [a |-> "Accept", c |-> 2, f |-> 2],
  [a |-> "DirectPrep", c |-> 2],
  [a |-> "DirectCommit", c |-> 2],
  [a |-> "ChannelExitAfterTransfer", c |-> 2],
  [a |-> "SessUnregister", c |-> 2, dse |-> 1],
  [a |-> "SessFinishClose", c |-> 2],
  [a |-> "Accept", c |-> 3, f |-> 1],
  [a |-> "DirectPrep", c |-> 3],
  [a |-> "DirectCommit", c |-> 3],
  [a |-> "ChannelExitAfterTransfer", c |-> 3],
  [a |-> "StopBegin"],
  [a |-> "StopShutChannels"],
  [a |-> "StopShutRegistry"],
  [a |-> "SessUnregister", c |-> 3, dse |-> 0],
  [a |-> "SessFinishClose", c |-> 3],
  [a |-> "StopWaitReg"],
  [a |-> "StopWaitFinishers"],
  [a |-> "StopJoinChannels"]
>>
================================================================================
