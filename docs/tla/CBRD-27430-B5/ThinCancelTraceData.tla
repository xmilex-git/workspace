-------------------------- MODULE ThinCancelTraceData --------------------------
(* Recorded from instrumented optdebug build of cas-fold-v2 6a06b1e675.
   Sources: traces/cancel-real.log, traces/cancel-spoof.log. *)

CancelReal == <<
  [a |-> "SendReq"],
  [a |-> "SrvStart"],
  [a |-> "Sigint"],
  [a |-> "CancelWakeSend"],
  [a |-> "CancelSend"],
  [a |-> "SrvHandleCancel", sid |-> 1, cancelled |-> 1],
  [a |-> "CancelEof"],
  [a |-> "SrvFinishInterrupted"],
  [a |-> "RecvFinal"],
  [a |-> "SendReq"],
  [a |-> "SrvStart"],
  [a |-> "SrvPartial"],
  [a |-> "Sigint"],
  [a |-> "CancelWakeSend"],
  [a |-> "CancelSend"],
  [a |-> "SrvHandleCancel", sid |-> 1, cancelled |-> 1],
  [a |-> "CancelEof"],
  [a |-> "SrvFinishInterrupted"],
  [a |-> "RecvPartial"],
  [a |-> "RecvFinal"],
  [a |-> "SendReq"],
  [a |-> "SrvStart"],
  [a |-> "SrvFinishNormal"],
  [a |-> "RecvFinal"]
>>

CancelSpoof == <<
  [a |-> "SendReq"],
  [a |-> "SrvStart"],
  [a |-> "SpoofCancel"],
  [a |-> "SrvHandleCancel", sid |-> 2, cancelled |-> 0],
  [a |-> "SrvFinishNormal"],
  [a |-> "RecvFinal"],
  [a |-> "SendReq"],
  [a |-> "SrvStart"],
  [a |-> "SrvFinishNormal"],
  [a |-> "RecvFinal"]
>>

BadWrongSidHit == <<
  [a |-> "SendReq"],
  [a |-> "SrvStart"],
  [a |-> "SpoofCancel"],
  [a |-> "SrvHandleCancel", sid |-> 2, cancelled |-> 1],
  [a |-> "SrvFinishNormal"],
  [a |-> "RecvFinal"],
  [a |-> "SendReq"],
  [a |-> "SrvStart"],
  [a |-> "SrvFinishNormal"],
  [a |-> "RecvFinal"]
>>

BadStaleInt == <<
  [a |-> "SendReq"],
  [a |-> "SrvStart"],
  [a |-> "Sigint"],
  [a |-> "CancelWakeSend"],
  [a |-> "CancelSend"],
  [a |-> "SrvHandleCancel", sid |-> 1, cancelled |-> 1],
  [a |-> "CancelEof"],
  [a |-> "SrvFinishInterrupted"],
  [a |-> "RecvFinal"],
  [a |-> "SendReq"],
  [a |-> "SrvStart"],
  [a |-> "SrvPartial"],
  [a |-> "Sigint"],
  [a |-> "CancelWakeSend"],
  [a |-> "CancelSend"],
  [a |-> "SrvHandleCancel", sid |-> 1, cancelled |-> 1],
  [a |-> "CancelEof"],
  [a |-> "SrvFinishInterrupted"],
  [a |-> "RecvPartial"],
  [a |-> "RecvFinal"],
  [a |-> "SendReq"],
  [a |-> "SrvStart"],
  [a |-> "SrvFinishInterrupted"],
  [a |-> "RecvFinal"]
>>
================================================================================
