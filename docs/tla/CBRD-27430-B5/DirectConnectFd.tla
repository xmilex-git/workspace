------------------------------ MODULE DirectConnectFd ------------------------------
(* CBRD-27430 B5: DIRECT_CONNECT descriptor ownership, registry handoff, and server stop()
   (src/connection/adoption.cpp, src/connection/driver_session.cpp).

   A local same-uid csql connects to the server's adoption AF_UNIX socket and sends
   DIRECT_CONNECT. The control channel turns its own accepted fd into the session thread's
   driver connection:
     - Before commit, the channel owns ch.fd (and closes it on exit).
     - At commit (holding ch.send_mutex -> m.registry_mutex, re-checking m.stopping),
       the server inserts the session into m.registry with binding->client_fd = fd (direct = true)
       and clears ch.fd = -1 atomically, then releases the waiting session thread (whose gettid
       is the token, ADR 0064).
     - On any failure or stopping = TRUE, ch.fd stays owned by the channel, which sends
       HANDOFF_REJECT and closes ch.fd on exit; num_conn is decremented and the waiting
       session thread exits without touching the fd.
     - When the session finishes, it erases its registry entry BEFORE closing client_fd,
       never emits SESSION_END (direct = true), and decrements num_conn.
     - stop() sets stopping = TRUE, shuts down live ch.fds (under send_mutex), shuts down
       registered sessions (under registry_mutex), waits for registry empty and
       active_finishers = 0, joins all channel threads, and deletes manager.

   Claims:
     C2a (SingleFdOwner): No open fd is ever owned by two entities simultaneously, and no live
         connection loses its owner while still open.
     C2b (NoBadFdOp): Neither close() nor shutdown() ever operates on a closed or OS-reused fd.
     C2c (NoManagerUaf): stop() never frees manager while a channel or session finisher can still
         access it.
     C2d (NoDirectSessionEnd): A direct session never emits SESSION_END and never leaks num_conn.

   Constants:
     NC      number of connection slots
     NF      number of OS fd slots (reused after close)
     Mutant  "none"
             | "old_transfer_before_reg" (cdb9da11e: clears ch.fd before registry_mutex, no stopping recheck)
             | "no_stop_recheck"         (clears ch.fd atomically but omits stopping check under registry_mutex)
             | "double_close"            (channel closes fd even after ownership transfer)
             | "close_before_unreg"      (session closes client_fd before registry_session_finished)
             | "direct_session_end"      (registry_session_finished sends SESSION_END for direct session)
             | "leak_num_conn"           (forgets css_decrement_num_conn on reject/spawn failure) *)
EXTENDS Integers, FiniteSets

CONSTANTS NC, NF, Mutant

\* apalache-type: NC Int
\* apalache-type: NF Int
\* apalache-type: Mutant Str
\* apalache-type: fdOpen Int -> Bool
\* apalache-type: fdGen Int -> Int
\* apalache-type: chState Int -> Str
\* apalache-type: chFd Int -> Int
\* apalache-type: chGen Int -> Int
\* apalache-type: chOrigFd Int -> Int
\* apalache-type: chOrigGen Int -> Int
\* apalache-type: sessState Int -> Str
\* apalache-type: sessFd Int -> Int
\* apalache-type: sessGen Int -> Int
\* apalache-type: inReg Int -> Bool
\* apalache-type: connTaken Int -> Bool
\* apalache-type: stopping Bool
\* apalache-type: stopPhase Str
\* apalache-type: finishers Int
\* apalache-type: badClose Bool
\* apalache-type: badShutdown Bool
\* apalache-type: managerUaf Bool
\* apalache-type: directSessEnd Bool
\* apalache-type: reusedFd Bool

VARIABLES fdOpen,        \* [1..NF -> BOOLEAN]: OS kernel open state
  fdGen,         \* [1..NF -> 0..NC]: incarnation counter per OS fd
  chState,       \* [1..NC -> "unused"|"open"|"pre_reg"|"transferred"|"exited"|"joined"]
  chFd,          \* [1..NC -> 0..NF]: current ch->fd (0 = -1)
  chGen,         \* [1..NC -> 0..NC]: incarnation of chFd (0 when chFd = 0)
  chOrigFd,      \* [1..NC -> 0..NF]: local variable client_fd saved by handle_direct_connect
  chOrigGen,     \* [1..NC -> 0..NC]: incarnation of chOrigFd
  sessState,     \* [1..NC -> "none"|"waiting"|"running"|"unreg"|"closed"|"done"]
  sessFd,        \* [1..NC -> 0..NF]: client_fd owned by session thread (0 = none)
  sessGen,       \* [1..NC -> 0..NC]: incarnation of sessFd
  inReg,         \* [1..NC -> BOOLEAN]: whether session c is in m.registry
  connTaken,     \* [1..NC -> BOOLEAN]: whether css_increment_num_conn is held for slot c
  stopping,      \* m.stopping
  stopPhase,     \* "run" | "ch_shut" | "reg_shut" | "wait_reg" | "wait_fin" | "join_ch" | "freed"
  finishers,     \* m.active_finishers (0..NC)
  badClose,      \* ghost: closed an already-closed or reused fd
  badShutdown,   \* ghost: shutdown() hit an already-closed or reused fd
  managerUaf,    \* ghost: accessed manager after stopPhase = "freed"
  directSessEnd, \* ghost: emitted SESSION_END for a direct session
  reusedFd       \* ghost: OS reused a previously closed fd

vars == <<fdOpen, fdGen, chState, chFd, chGen, chOrigFd, chOrigGen,
          sessState, sessFd, sessGen, inReg, connTaken, stopping, stopPhase,
          finishers, badClose, badShutdown, managerUaf, directSessEnd, reusedFd>>

Slots == 1..NC
Fds == 1..NF

CInit ==
  /\ NC = 2
  /\ NF = 2
  /\ Mutant = "none"

TypeOK ==
  /\ fdOpen \in [Fds -> BOOLEAN]
  /\ fdGen \in [Fds -> 0..NC]
  /\ chState \in [Slots -> {"unused", "open", "pre_reg", "transferred", "exited", "joined"}]
  /\ chFd \in [Slots -> 0..NF]
  /\ chGen \in [Slots -> 0..NC]
  /\ chOrigFd \in [Slots -> 0..NF]
  /\ chOrigGen \in [Slots -> 0..NC]
  /\ sessState \in [Slots -> {"none", "waiting", "running", "unreg", "closed", "done"}]
  /\ sessFd \in [Slots -> 0..NF]
  /\ sessGen \in [Slots -> 0..NC]
  /\ inReg \in [Slots -> BOOLEAN]
  /\ connTaken \in [Slots -> BOOLEAN]
  /\ stopping \in BOOLEAN
  /\ stopPhase \in {"run", "ch_shut", "reg_shut", "wait_reg", "wait_fin", "join_ch", "freed"}
  /\ finishers \in 0..NC
  /\ badClose \in BOOLEAN
  /\ badShutdown \in BOOLEAN
  /\ managerUaf \in BOOLEAN
  /\ directSessEnd \in BOOLEAN
  /\ reusedFd \in BOOLEAN

Init ==
  /\ fdOpen = [f \in Fds |-> FALSE]
  /\ fdGen = [f \in Fds |-> 0]
  /\ chState = [c \in Slots |-> "unused"]
  /\ chFd = [c \in Slots |-> 0]
  /\ chGen = [c \in Slots |-> 0]
  /\ chOrigFd = [c \in Slots |-> 0]
  /\ chOrigGen = [c \in Slots |-> 0]
  /\ sessState = [c \in Slots |-> "none"]
  /\ sessFd = [c \in Slots |-> 0]
  /\ sessGen = [c \in Slots |-> 0]
  /\ inReg = [c \in Slots |-> FALSE]
  /\ connTaken = [c \in Slots |-> FALSE]
  /\ stopping = FALSE
  /\ stopPhase = "run"
  /\ finishers = 0
  /\ badClose = FALSE
  /\ badShutdown = FALSE
  /\ managerUaf = FALSE
  /\ directSessEnd = FALSE
  /\ reusedFd = FALSE

(* accept_thread_run accepts a new local connection while not stopping. *)
Accept(c, f) ==
  /\ stopPhase = "run"
  /\ ~stopping
  /\ chState[c] = "unused"
  /\ ~fdOpen[f]
  /\ fdGen[f] < NC
  /\ fdOpen' = [fdOpen EXCEPT ![f] = TRUE]
  /\ fdGen' = [fdGen EXCEPT ![f] = @ + 1]
  /\ reusedFd' = (reusedFd \/ fdGen[f] > 0)
  /\ chState' = [chState EXCEPT ![c] = "open"]
  /\ chFd' = [chFd EXCEPT ![c] = f]
  /\ chGen' = [chGen EXCEPT ![c] = fdGen[f] + 1]
  /\ UNCHANGED <<chOrigFd, chOrigGen, sessState, sessFd, sessGen, inReg, connTaken,
                 stopping, stopPhase, finishers, badClose, badShutdown, managerUaf, directSessEnd>>

(* DIRECT_CONNECT rejected early (bad cred / bad client_type / dbname mismatch / clients_exceeded):
   channel keeps fd ownership and exits later. *)
DirectRejectEarly(c) ==
  /\ chState[c] = "open"
  /\ chFd[c] # 0
  /\ chState' = [chState EXCEPT ![c] = "exited"]
  /\ LET f == chFd[c] g == chGen[c] IN
     /\ badClose' = (badClose \/ ~fdOpen[f] \/ fdGen[f] # g)
     /\ fdOpen' = IF fdOpen[f] /\ fdGen[f] = g THEN [fdOpen EXCEPT ![f] = FALSE] ELSE fdOpen
  /\ chFd' = [chFd EXCEPT ![c] = 0]
  /\ chGen' = [chGen EXCEPT ![c] = 0]
  /\ UNCHANGED <<fdGen, chOrigFd, chOrigGen, sessState, sessFd, sessGen, inReg, connTaken,
                 stopping, stopPhase, finishers, badShutdown, managerUaf, directSessEnd, reusedFd>>

(* DIRECT_CONNECT takes css_increment_num_conn and spawns waiting session_thread_run (gettid).
   In old_transfer_before_reg mutant, it clears ch.fd = -1 HERE before registry_mutex. *)
DirectPrep(c) ==
  /\ chState[c] = "open"
  /\ chFd[c] # 0
  /\ ~stopping
  /\ chState' = [chState EXCEPT ![c] = "pre_reg"]
  /\ connTaken' = [connTaken EXCEPT ![c] = TRUE]
  /\ sessState' = [sessState EXCEPT ![c] = "waiting"]
  /\ chOrigFd' = [chOrigFd EXCEPT ![c] = chFd[c]]
  /\ chOrigGen' = [chOrigGen EXCEPT ![c] = chGen[c]]
  /\ chFd' = IF Mutant = "old_transfer_before_reg" THEN [chFd EXCEPT ![c] = 0] ELSE chFd
  /\ chGen' = IF Mutant = "old_transfer_before_reg" THEN [chGen EXCEPT ![c] = 0] ELSE chGen
  /\ UNCHANGED <<fdOpen, fdGen, sessFd, sessGen, inReg, stopping, stopPhase,
                 finishers, badClose, badShutdown, managerUaf, directSessEnd, reusedFd>>

(* DIRECT_CONNECT fails spawn / stopping recheck under send_mutex -> registry_mutex:
   releases waiting thread with NULL, decrements num_conn (unless leak_num_conn),
   leaves ch.fd owned by channel (or restores it). *)
DirectAbortPrep(c) ==
  /\ chState[c] = "pre_reg"
  /\ (stopping \/ TRUE) \* models either stopping=TRUE or resource/spawn failure
  /\ Mutant # "no_stop_recheck" \/ ~stopping
  /\ Mutant # "old_transfer_before_reg" \/ ~stopping
  /\ managerUaf' = (managerUaf \/ stopPhase = "freed")
  /\ chState' = [chState EXCEPT ![c] = "exited"]
  /\ sessState' = [sessState EXCEPT ![c] = "done"]
  /\ connTaken' = IF Mutant = "leak_num_conn" THEN connTaken ELSE [connTaken EXCEPT ![c] = FALSE]
  /\ LET f == chOrigFd[c] g == chOrigGen[c] IN
     /\ badClose' = (badClose \/ ~fdOpen[f] \/ fdGen[f] # g)
     /\ fdOpen' = IF fdOpen[f] /\ fdGen[f] = g THEN [fdOpen EXCEPT ![f] = FALSE] ELSE fdOpen
  /\ chFd' = [chFd EXCEPT ![c] = 0]
  /\ chGen' = [chGen EXCEPT ![c] = 0]
  /\ chOrigFd' = [chOrigFd EXCEPT ![c] = 0]
  /\ chOrigGen' = [chOrigGen EXCEPT ![c] = 0]
  /\ UNCHANGED <<fdGen, sessFd, sessGen, inReg, stopping, stopPhase,
                 finishers, badShutdown, directSessEnd, reusedFd>>

(* DIRECT_CONNECT commits under ch.send_mutex -> m.registry_mutex:
   Checks ~stopping (unless old_transfer_before_reg or no_stop_recheck), inserts into m.registry,
   clears ch.fd = -1, and releases session_thread_run with fd ownership. *)
DirectCommit(c) ==
  /\ chState[c] = "pre_reg"
  /\ (~stopping \/ Mutant \in {"old_transfer_before_reg", "no_stop_recheck"})
  /\ managerUaf' = (managerUaf \/ stopPhase = "freed")
  /\ chState' = [chState EXCEPT ![c] = "transferred"]
  /\ chFd' = [chFd EXCEPT ![c] = 0]
  /\ chGen' = [chGen EXCEPT ![c] = 0]
  /\ sessState' = [sessState EXCEPT ![c] = "running"]
  /\ sessFd' = [sessFd EXCEPT ![c] = chOrigFd[c]]
  /\ sessGen' = [sessGen EXCEPT ![c] = chOrigGen[c]]
  /\ inReg' = [inReg EXCEPT ![c] = TRUE]
  /\ UNCHANGED <<fdOpen, fdGen, chOrigFd, chOrigGen, connTaken, stopping, stopPhase,
                 finishers, badClose, badShutdown, directSessEnd, reusedFd>>

(* Channel thread exits after transferring fd ownership (ch->fd == -1, must NOT close fd).
   double_close mutant erroneously closes chOrigFd! *)
ChannelExitAfterTransfer(c) ==
  /\ chState[c] = "transferred"
  /\ chState' = [chState EXCEPT ![c] = "exited"]
  /\ IF Mutant = "double_close" THEN
       LET f == chOrigFd[c] g == chOrigGen[c] IN
       /\ badClose' = (badClose \/ ~fdOpen[f] \/ fdGen[f] # g)
       /\ fdOpen' = IF fdOpen[f] /\ fdGen[f] = g THEN [fdOpen EXCEPT ![f] = FALSE] ELSE fdOpen
     ELSE
       UNCHANGED <<badClose, fdOpen>>
  /\ chOrigFd' = [chOrigFd EXCEPT ![c] = 0]
  /\ chOrigGen' = [chOrigGen EXCEPT ![c] = 0]
  /\ UNCHANGED <<fdGen, chFd, chGen, sessState, sessFd, sessGen, inReg, connTaken,
                 stopping, stopPhase, finishers, badShutdown, managerUaf, directSessEnd, reusedFd>>

(* Session thread normal retirement:
   1. registry_session_finished: active_finishers++, erase from registry, direct => no SESSION_END, active_finishers--.
   2. close(client_fd).
   Mutant close_before_unreg reverses 1 and 2! *)
SessUnregister(c) ==
  /\ sessState[c] = "running"
  /\ Mutant # "close_before_unreg"
  /\ managerUaf' = (managerUaf \/ stopPhase = "freed")
  /\ inReg' = [inReg EXCEPT ![c] = FALSE]
  /\ connTaken' = [connTaken EXCEPT ![c] = FALSE]
  /\ sessState' = [sessState EXCEPT ![c] = "unreg"]
  /\ finishers' = finishers + 1
  /\ directSessEnd' = (directSessEnd \/ Mutant = "direct_session_end")
  /\ UNCHANGED <<fdOpen, fdGen, chState, chFd, chGen, chOrigFd, chOrigGen,
                 sessFd, sessGen, stopping, stopPhase, badClose, badShutdown, reusedFd>>

SessFinishClose(c) ==
  /\ sessState[c] = "unreg"
  /\ managerUaf' = (managerUaf \/ stopPhase = "freed")
  /\ finishers' = finishers - 1
  /\ LET f == sessFd[c] g == sessGen[c] IN
     /\ badClose' = (badClose \/ ~fdOpen[f] \/ fdGen[f] # g)
     /\ fdOpen' = IF fdOpen[f] /\ fdGen[f] = g THEN [fdOpen EXCEPT ![f] = FALSE] ELSE fdOpen
  /\ sessState' = [sessState EXCEPT ![c] = "done"]
  /\ sessFd' = [sessFd EXCEPT ![c] = 0]
  /\ sessGen' = [sessGen EXCEPT ![c] = 0]
  /\ UNCHANGED <<fdGen, chState, chFd, chGen, chOrigFd, chOrigGen,
                 inReg, connTaken, stopping, stopPhase, badShutdown, directSessEnd, reusedFd>>

(* Mutant-only steps for close_before_unreg *)
SessCloseEarly(c) ==
  /\ Mutant = "close_before_unreg"
  /\ sessState[c] = "running"
  /\ LET f == sessFd[c] g == sessGen[c] IN
     /\ badClose' = (badClose \/ ~fdOpen[f] \/ fdGen[f] # g)
     /\ fdOpen' = IF fdOpen[f] /\ fdGen[f] = g THEN [fdOpen EXCEPT ![f] = FALSE] ELSE fdOpen
  /\ sessState' = [sessState EXCEPT ![c] = "closed"]
  /\ UNCHANGED <<fdGen, chState, chFd, chGen, chOrigFd, chOrigGen,
                 sessFd, sessGen, inReg, connTaken, stopping, stopPhase,
                 finishers, badShutdown, managerUaf, directSessEnd, reusedFd>>

SessUnregLate(c) ==
  /\ Mutant = "close_before_unreg"
  /\ sessState[c] = "closed"
  /\ managerUaf' = (managerUaf \/ stopPhase = "freed")
  /\ inReg' = [inReg EXCEPT ![c] = FALSE]
  /\ connTaken' = [connTaken EXCEPT ![c] = FALSE]
  /\ sessState' = [sessState EXCEPT ![c] = "done"]
  /\ sessFd' = [sessFd EXCEPT ![c] = 0]
  /\ sessGen' = [sessGen EXCEPT ![c] = 0]
  /\ UNCHANGED <<fdOpen, fdGen, chState, chFd, chGen, chOrigFd, chOrigGen,
                 stopping, stopPhase, finishers, badClose, badShutdown, directSessEnd, reusedFd>>

(* stop() sequence in adoption.cpp *)
StopBegin ==
  /\ stopPhase = "run"
  /\ stopping' = TRUE
  /\ stopPhase' = "ch_shut"
  /\ UNCHANGED <<fdOpen, fdGen, chState, chFd, chGen, chOrigFd, chOrigGen,
                 sessState, sessFd, sessGen, inReg, connTaken, finishers,
                 badClose, badShutdown, managerUaf, directSessEnd, reusedFd>>

StopShutChannels ==
  /\ stopPhase = "ch_shut"
  /\ badShutdown' = (badShutdown \/ \E c \in Slots : chFd[c] # 0 /\ (~fdOpen[chFd[c]] \/ fdGen[chFd[c]] # chGen[c]))
  /\ stopPhase' = "reg_shut"
  /\ UNCHANGED <<fdOpen, fdGen, chState, chFd, chGen, chOrigFd, chOrigGen,
                 sessState, sessFd, sessGen, inReg, connTaken, stopping, finishers,
                 badClose, managerUaf, directSessEnd, reusedFd>>

StopShutRegistry ==
  /\ stopPhase = "reg_shut"
  /\ badShutdown' = (badShutdown \/ \E c \in Slots : inReg[c] /\ (~fdOpen[sessFd[c]] \/ fdGen[sessFd[c]] # sessGen[c]))
  /\ stopPhase' = "wait_reg"
  /\ UNCHANGED <<fdOpen, fdGen, chState, chFd, chGen, chOrigFd, chOrigGen,
                 sessState, sessFd, sessGen, inReg, connTaken, stopping, finishers,
                 badClose, managerUaf, directSessEnd, reusedFd>>

StopWaitReg ==
  /\ stopPhase = "wait_reg"
  /\ \A c \in Slots : ~inReg[c]
  /\ stopPhase' = "wait_fin"
  /\ UNCHANGED <<fdOpen, fdGen, chState, chFd, chGen, chOrigFd, chOrigGen,
                 sessState, sessFd, sessGen, inReg, connTaken, stopping, finishers,
                 badClose, badShutdown, managerUaf, directSessEnd, reusedFd>>

StopWaitFinishers ==
  /\ stopPhase = "wait_fin"
  /\ finishers = 0
  /\ stopPhase' = "join_ch"
  /\ UNCHANGED <<fdOpen, fdGen, chState, chFd, chGen, chOrigFd, chOrigGen,
                 sessState, sessFd, sessGen, inReg, connTaken, stopping, finishers,
                 badClose, badShutdown, managerUaf, directSessEnd, reusedFd>>

StopJoinChannels ==
  /\ stopPhase = "join_ch"
  /\ \A c \in Slots : chState[c] \in {"unused", "exited", "joined"}
  /\ chState' = [c \in Slots |-> IF chState[c] = "exited" THEN "joined" ELSE chState[c]]
  /\ stopPhase' = "freed"
  /\ UNCHANGED <<fdOpen, fdGen, chFd, chGen, chOrigFd, chOrigGen,
                 sessState, sessFd, sessGen, inReg, connTaken, stopping, finishers,
                 badClose, badShutdown, managerUaf, directSessEnd, reusedFd>>

Next ==
  \/ (\E c \in Slots, f \in Fds : Accept(c, f))
  \/ (\E c \in Slots :
        \/ DirectRejectEarly(c)
        \/ DirectPrep(c)
        \/ DirectAbortPrep(c)
        \/ DirectCommit(c)
        \/ ChannelExitAfterTransfer(c)
        \/ SessUnregister(c)
        \/ SessFinishClose(c)
        \/ SessCloseEarly(c)
        \/ SessUnregLate(c))
  \/ StopBegin
  \/ StopShutChannels
  \/ StopShutRegistry
  \/ StopWaitReg
  \/ StopWaitFinishers
  \/ StopJoinChannels

Spec == Init /\ [][Next]_vars

(* Safety properties *)
SingleFdOwner ==
  /\ \A c \in Slots : ~(chFd[c] # 0 /\ sessFd[c] # 0)
  /\ \A c1, c2 \in Slots : c1 # c2 =>
       /\ (chFd[c1] # 0 /\ chFd[c2] # 0 => chFd[c1] # chFd[c2])
       /\ (sessFd[c1] # 0 /\ sessFd[c2] # 0 => sessFd[c1] # sessFd[c2])
       /\ (chFd[c1] # 0 /\ sessFd[c2] # 0 => chFd[c1] # sessFd[c2])

NoBadFdOp == ~badClose /\ ~badShutdown
NoManagerUaf == ~managerUaf
NoDirectSessionEnd == ~directSessEnd
NoOrphanSessionAtFree == (stopPhase = "freed" => \A c \in Slots : sessState[c] \in {"none", "done"} /\ ~connTaken[c])
NoFdLeakAtFree == (stopPhase = "freed" => \A f \in Fds : ~fdOpen[f])

(* Witness invariants *)
NotCommitAndStop == ~(stopPhase = "freed" /\ \E c \in Slots : sessState[c] = "done" /\ chState[c] = "joined")
NotFdReused == ~reusedFd

(* Inductive invariant *)
IndInv ==
  /\ TypeOK
  /\ SingleFdOwner
  /\ NoBadFdOp
  /\ NoManagerUaf
  /\ NoDirectSessionEnd
  /\ NoOrphanSessionAtFree
  /\ NoFdLeakAtFree
  /\ (stopPhase = "run" <=> ~stopping)
  /\ (\A c \in Slots :
        /\ (chState[c] = "unused" => chFd[c] = 0 /\ chGen[c] = 0 /\ chOrigFd[c] = 0 /\ chOrigGen[c] = 0 /\ sessState[c] = "none" /\ sessFd[c] = 0 /\ sessGen[c] = 0 /\ ~inReg[c] /\ ~connTaken[c])
        /\ (chState[c] = "open" => chFd[c] # 0 /\ fdOpen[chFd[c]] /\ fdGen[chFd[c]] = chGen[c] /\ chOrigFd[c] = 0 /\ chOrigGen[c] = 0 /\ sessState[c] = "none" /\ sessFd[c] = 0 /\ ~inReg[c] /\ ~connTaken[c])
        /\ (chState[c] = "pre_reg" => chFd[c] # 0 /\ chFd[c] = chOrigFd[c] /\ chGen[c] = chOrigGen[c] /\ fdOpen[chFd[c]] /\ fdGen[chFd[c]] = chGen[c] /\ sessState[c] = "waiting" /\ sessFd[c] = 0 /\ ~inReg[c] /\ connTaken[c])
        /\ (chState[c] = "transferred" => chFd[c] = 0 /\ chGen[c] = 0 /\ chOrigFd[c] # 0 /\ sessState[c] \in {"running", "unreg", "done"})
        /\ (chState[c] \in {"exited", "joined"} => chFd[c] = 0 /\ chGen[c] = 0 /\ chOrigFd[c] = 0 /\ chOrigGen[c] = 0 /\ sessState[c] \in {"none", "running", "unreg", "done"})
        /\ (sessState[c] = "running" => inReg[c] /\ connTaken[c] /\ sessFd[c] # 0 /\ fdOpen[sessFd[c]] /\ fdGen[sessFd[c]] = sessGen[c])
        /\ (sessState[c] = "unreg" => ~inReg[c] /\ ~connTaken[c] /\ sessFd[c] # 0 /\ fdOpen[sessFd[c]] /\ fdGen[sessFd[c]] = sessGen[c])
        /\ (sessState[c] \in {"none", "waiting", "done"} => ~inReg[c] /\ sessFd[c] = 0 /\ sessGen[c] = 0)
        /\ (connTaken[c] <=> sessState[c] \in {"waiting", "running"})
        /\ (sessState[c] # "closed")
        /\ (inReg[c] => sessState[c] = "running")
        /\ (chFd[c] # 0 => fdOpen[chFd[c]] /\ fdGen[chFd[c]] = chGen[c])
        /\ (sessFd[c] # 0 => fdOpen[sessFd[c]] /\ fdGen[sessFd[c]] = sessGen[c]))
  /\ (\A f \in Fds : fdOpen[f] => \E c \in Slots : (chFd[c] = f /\ chGen[c] = fdGen[f]) \/ (sessFd[c] = f /\ sessGen[c] = fdGen[f]))
  /\ (finishers = Cardinality({c \in Slots : sessState[c] = "unreg"}))
  /\ (stopPhase \in {"wait_fin", "join_ch", "freed"} => \A c \in Slots : ~inReg[c] /\ sessState[c] # "running")
  /\ (stopPhase \in {"join_ch", "freed"} => finishers = 0 /\ \A c \in Slots : sessState[c] \in {"none", "waiting", "done"})
  /\ (stopPhase = "freed" => \A c \in Slots : chState[c] \in {"unused", "joined"})
================================================================================
