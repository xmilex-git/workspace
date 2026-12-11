------------------------ MODULE AdmissionPushPaths ------------------------
(* Path generation only (cubrid-unit-test, "When the code cannot follow a path"). AdmissionPush lets the broker dial
   two servers at once: the claims need no more than that. The code is narrower: channel_get_or_dial holds the
   manager's dial_mutex from its first lookup to the publication, so a dial starts only when no other is between
   Dial and Publish. This module is AdmissionPush with that Dial: the cfgs whose paths the engine's path tests follow
   run it (AdmissionPushPaths.<cfg>), the checked model stays AdmissionPush. The restriction is in the next-state
   relation, not an ACTION_CONSTRAINT (an invariant is checked on a successor an action constraint refuses). *)
EXTENDS AdmissionPush

\* Dial, while no other channel of the broker is being dialed; tla2path names the step DialP
DialP(s) == Dial(s) /\ \A o \in Servers \ {s} : ch[o] \in {"none", "pub"}

\* AdmissionPush's Next with DialP for Dial, written out so that TLC names each step by its action
NextP ==
  \/ Sys
  \/ \E s \in Servers, t \in Changers : Write(s, t)
  \/ \E s \in Servers : DialP(s) \/ HelloAck(s) \/ Publish(s) \/ ChanDie(s) \/ Stop(s) \/ Notice(s) \/ Start(s)
  \/ \E c \in Clients : Park(c) \/ ParkNoChan(c) \/ Admit(c) \/ Retry(c)

SpecP == Init /\ [][NextP]_vars
=============================================================================
