------------------------- MODULE StatusRowsPaths -------------------------
(* Path generation only (cubrid-unit-test, "When the code cannot follow a path"). StatusRows lets the sessions be
   registered in any order of their tokens: the claims need no more than that. The code is narrower: a session's
   token is the kernel id of the thread handle_handoff makes for it, and the kernel gives a new thread a larger id
   than the threads made before it until its ids wrap, so a session made later has the larger token; and the HANDOFF
   that registers it waits for the broker's channel while a listing's request is on it. This module is
   StatusRows whose SNew takes the sessions in the order of their tokens: the cfgs whose paths the engine's path tests
   follow run it (StatusRowsPaths.<cfg>), the checked model stays StatusRows. The mutant no_sort's scan is ordered
   too (RRowP). The restriction is in the next-state
   relation, not an ACTION_CONSTRAINT (an invariant is checked on a successor an action constraint refuses). *)
EXTENDS StatusRows

\* SNew, once every session of a smaller token is registered, and not while the listing waits for a reply: the
\* HANDOFF goes on the broker's channel to the server, which carries one request and its reply at a time
\* (channel_request's request_mutex); tla2path names the step SNewP
SNewP(s) == SNew(s) /\ (\A o \in S : o < s => ph[o] # "none") /\ lpc \notin {"ask", "got"}

\* the mutant no_sort as the planted code has it: the page is the first rows of the scan, not any rows. The scan's
\* order is the test's (bridge_adoption_status_scan); with no_sort it goes from the largest token down, so a page the
\* mutant's RReply takes that is not the smallest is the page the planted code takes
RRowP(s) == RRow(s) /\ (Mutant = "no_sort" => \A o \in todo : o <= s)

\* StatusRows' Next with SNewP for SNew and RRowP for RRow, written out so that TLC names each step by its action
NextP ==
  \/ \E s \in S : SNewP(s) \/ SFirst(s) \/ SBegin(s) \/ SSql(s) \/ SEnd(s) \/ SAgain(s) \/ SGone(s)
  \/ RBegin \/ RUnlock \/ RReply \/ \E s \in S : RRowP(s)
  \/ LBegin \/ LTake \/ LTimeout

SpecP == Init /\ [][NextP]_vars
=============================================================================
