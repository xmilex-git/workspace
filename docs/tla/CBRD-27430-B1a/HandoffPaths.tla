---------------------------- MODULE HandoffPaths ----------------------------
(* Path generation only (cubrid-unit-test, "When the code cannot follow a path"): Handoff narrowed to the
   interleavings the code's threads can produce. The checked model stays Handoff; the cfgs whose paths the engine's
   path tests follow run Spec with ACTION_CONSTRAINT Followable. *)
EXTENDS Handoff

\* handle_cancel checks the binding and interrupts under the binding mutex: no step comes between its lookup and its
\* interrupt
CancelAtomic ==
  (\E c \in Conns : sCh[c].hpc = "c_int" /\ sCh[c].cs # 0)
    => \E c \in Conns : sCh[c].hpc = "c_int" /\ sCh[c].cs # 0 /\ sCh'[c].cs = 0

\* a handoff whose ACK did not go out is undone by the channel thread itself (handle_handoff): its channel reads
\* nothing more until the session's sign-off and close are done
Undone(c) == {s \in Jobs : ~sess[s].acked /\ sess[s].conn = c /\ sess[s].inc = sInc
                           /\ sess[s].st \in {"clean", "torn", "fin1", "fin2", "fin3"}}
UndoInChannel ==
  \A c \in Conns : Undone(c) # {} =>
    /\ sCh'[c].hpc = sCh[c].hpc
    /\ (sCh'[c].st = sCh[c].st \/ (sCh'[c].st = "dead" /\ ~sUp'))
    /\ Len(b2s'[c]) >= Len(b2s[c])

\* channel_get_or_dial takes the table's channel only while it is not dead (a killed channel is dialed anew)
LiveChannel == ~(dpc = "getch" /\ published # 0 /\ bCh[published].shut /\ dch' = published /\ dpc' # "getch")

\* channel_request holds the channel's request_mutex from its send to its reply: a CANCEL and the dispatch's HELLO,
\* RESYNC or HANDOFF on one channel do not overlap
CancelPending(c) == (\E i \in 1..Len(b2s[c]) : b2s[c][i].op = "CANCEL") \/ sCh[c].hpc = "c_int"
DispatchPending(c) == dpc \in {"hello", "resync", "wait"} /\ dch = c
RequestSerial ==
  /\ ~(cpc = "send" /\ CancelCh # 0 /\ DispatchPending(CancelCh) /\ b2s'[CancelCh] # b2s[CancelCh])
  /\ ~(dpc = "send" /\ dpc' = "wait" /\ CancelPending(dch))
  /\ ~(dpc = "hello" /\ dpc' = "resync" /\ CancelPending(dch))

\* a session logs in (registry_set_tran_index) before it reads its driver: it ends after its login
LoginFirst == \A s \in Jobs : (sess[s].st = "run" /\ ~sess[s].logged) => sess'[s].st \in {"run", "dead"}

Followable == CancelAtomic /\ UndoInChannel /\ LiveChannel /\ RequestSerial /\ LoginFirst
\* no_pin is a cancel whose lookup and interrupt are apart: its path keeps the rest
FollowableNoPin == UndoInChannel /\ LiveChannel /\ RequestSerial /\ LoginFirst
=============================================================================
