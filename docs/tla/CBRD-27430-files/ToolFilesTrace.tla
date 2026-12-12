---------------------------- MODULE ToolFilesTrace ----------------------------
(* Trace validation: is a remote loaddb / unloaddb request that the instrumented build recorded a behavior of
   ToolFiles? The build logs every step a thread takes on the session's connection, under the wire's mutex: the
   mutex taken for a frame of a kind (Begin), the frame started or refused on a connection that was given up
   (Head), the frame sent, failed or given up (Body, AbandonSend), the answer read, lost or given up (Wait, Eof,
   Abandon), and the request's end with whether the session is closed after it (SEndR).

   Not logged: the utility's own steps between two frames (which file operation comes next, the write queue, the
   writer's start and join), the tool's process (it does an operation, it dies), the interrupt, and the steps of
   the final frame, which the dispatcher sends after the utility's threads were joined. They fire unseen between
   two logged steps. The log names the thread of every frame, its kind and its outcome, so what stays open is how
   many blocks are queued and when the tool answers. *)
EXTENDS ToolFiles, ToolFilesTraceData, Sequences

CONSTANT TraceLog
\* @type: Bool;
CONSTANT Interrupted	\* the run was interrupted (a stop, killtran): a hidden Interrupt is one of its steps
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "Begin" /\ kind[Ev.p] = Ev.k /\ Begin(Ev.p)
     \/ Ev.a = "Head" /\ kind[Ev.p] # "end" /\ Head(Ev.p) /\ ((Ev.out = "mid") <=> (w'[Ev.p] = "mid"))
     \/ Ev.a = "Body" /\ kind[Ev.p] # "end" /\ Body(Ev.p) /\ ((Ev.out = "sent") <=> (res'[Ev.p] # "fail"))
     \/ Ev.a = "AbandonSend" /\ AbandonSend(Ev.p)
     \/ Ev.a = "Wait" /\ Wait(Ev.p) /\ ((Ev.res = "ok") <=> (res'[Ev.p] = "ok"))
     \/ Ev.a = "Eof" /\ Eof(Ev.p)
     \/ Ev.a = "Abandon" /\ Abandon(Ev.p)
     \/ Ev.a = "SEndR" /\ SEndR /\ ((Ev.closed = 1) <=> closed')

\* the final frame is the dispatcher's write, after the utility's threads were joined
EndFrame == kind["S"] = "end" /\ (Begin("S") \/ Head("S") \/ Body("S"))

Hidden ==
  /\ UNCHANGED i
  /\ \/ SOpen \/ SOpenIntr \/ SOpenR \/ SPreOp \/ SPreOpR \/ SPostOp \/ SPostOpR \/ SStart \/ SStartIntr \/ SRunEnq \/ SEnq \/ SRunOut
     \/ SRunLog \/ SLogR \/ SRunIntr \/ SRunTerm \/ SJoin \/ SClose \/ SCloseR \/ SEnd
     \/ WProg
     \/ EndFrame
     \/ ToolDo \/ ToolDie \/ Hangup \/ (Interrupted /\ Interrupt)

TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(TraceLog)
===============================================================================
