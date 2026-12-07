------------------------------ MODULE MasterAdopt ------------------------------
(* Map ticket #682 (ADR 0083 decision 7): a thin command tool names db@otherhost, connects to that host's
   cub_master, cub_master passes the socket to the cub_server over its connection with it, and the server adopts
   the socket as a fold session. A design model; MAP.md has the claims and the code each step is read from.

   One TCP connection has up to three references on the server host:
     mRef  cub_master's own descriptor (from accept until css_free_conn)
     qRef  the descriptor in flight in the master -> server UNIX socket (SCM_RIGHTS, not yet received)
     kFd   the descriptor the server's master connector received; sessFd once the session owns it
   The tool reads EOF only when all of them are gone.

   The master connector runs on the thread that later calls adoption stop() (css_init: connector.run returns,
   then cubconn::adoption::stop). The adoption of a received descriptor is done by that thread, so stop() never
   runs beside it.

   Constants:
     NC      connections
     NF      descriptor numbers of the server process (reused after close)
     Mutant  "none"
             | "helper_thread"      the adoption runs on a thread that outlives the connector loop
             | "double_close"       the connector closes the descriptor it handed to the session
             | "close_before_unreg" the session closes its descriptor before it leaves the registry
             | "no_close_on_refuse" the connector refuses a connection and forgets the descriptor
             | "master_keeps_copy"  cub_master does not close its own descriptor after passing it
             | "leak_seat"          a failed session start keeps the connection seat
             | "session_end"        the session's end is reported to a broker channel *)
EXTENDS Integers, FiniteSets

CONSTANTS NC, NF, Mutant

\* apalache-type: NC Int
\* apalache-type: NF Int
\* apalache-type: Mutant Str
\* apalache-type: fdOpen Int -> Bool
\* apalache-type: fdGen Int -> Int
\* apalache-type: ms Int -> Str
\* apalache-type: mRef Int -> Bool
\* apalache-type: qRef Int -> Bool
\* apalache-type: ss Int -> Str
\* apalache-type: kFd Int -> Int
\* apalache-type: kGen Int -> Int
\* apalache-type: sessFd Int -> Int
\* apalache-type: sessGen Int -> Int
\* apalache-type: inReg Int -> Bool
\* apalache-type: seat Int -> Bool
\* apalache-type: masterUp Bool
\* apalache-type: link Str
\* apalache-type: loop Str
\* apalache-type: stopPhase Str
\* apalache-type: finishers Int
\* apalache-type: badClose Bool
\* apalache-type: badShutdown Bool
\* apalache-type: managerUaf Bool
\* apalache-type: sessEnd Bool
\* apalache-type: reusedFd Bool
\* apalache-type: dropped Bool

VARIABLES fdOpen,   \* [1..NF -> BOOLEAN]: the server process's descriptor table
  fdGen,        \* [1..NF -> 0..NC]: incarnation of each descriptor number
  ms,           \* [1..NC -> "idle"|"held"|"sent"|"freed"|"rejected"]: cub_master's view of the connection
  mRef,         \* [1..NC -> BOOLEAN]: cub_master holds its descriptor
  qRef,         \* [1..NC -> BOOLEAN]: the descriptor is in flight to the server
  ss,           \* [1..NC -> "none"|"recv"|"seated"|"pre_reg"|"running"|"unreg"|"closed"|"done"]: the server's view
  kFd,          \* [1..NC -> 0..NF]: the connector's descriptor (0 = none)
  kGen,         \* [1..NC -> 0..NC]
  sessFd,       \* [1..NC -> 0..NF]: the session's descriptor (binding->client_fd)
  sessGen,      \* [1..NC -> 0..NC]
  inReg,        \* [1..NC -> BOOLEAN]: the session is in the adoption registry
  seat,         \* [1..NC -> BOOLEAN]: css_increment_num_conn is held for the connection
  masterUp,     \* the cub_master process runs
  link,         \* "up" | "down": the server's end of its connection with cub_master
  loop,         \* "run" | "exited": the master connector's loop
  stopPhase,    \* "run" | "reg_shut" | "wait_reg" | "wait_fin" | "freed": adoption stop()
  finishers,    \* m.active_finishers
  badClose,     \* ghost: close() of a closed or reused descriptor
  badShutdown,  \* ghost: shutdown() of a closed or reused descriptor
  managerUaf,   \* ghost: the adoption manager was used after stop() freed it
  sessEnd,      \* ghost: SESSION_END was sent for a session no broker counts
  reusedFd,     \* ghost (witness): a descriptor number was used a second time
  dropped       \* ghost (witness): a descriptor in flight was dropped with the connection to cub_master

vars == <<fdOpen, fdGen, ms, mRef, qRef, ss, kFd, kGen, sessFd, sessGen, inReg, seat, masterUp, link, loop,
          stopPhase, finishers, badClose, badShutdown, managerUaf, sessEnd, reusedFd, dropped>>

Conns == 1..NC
Fds == 1..NF

CInit ==
  /\ NC = 2
  /\ NF = 2
  /\ Mutant = "none"

TypeOK ==
  /\ fdOpen \in [Fds -> BOOLEAN]
  /\ fdGen \in [Fds -> 0..NC]
  /\ ms \in [Conns -> {"idle", "held", "sent", "freed", "rejected"}]
  /\ mRef \in [Conns -> BOOLEAN]
  /\ qRef \in [Conns -> BOOLEAN]
  /\ ss \in [Conns -> {"none", "recv", "seated", "pre_reg", "running", "unreg", "closed", "done"}]
  /\ kFd \in [Conns -> 0..NF]
  /\ kGen \in [Conns -> 0..NC]
  /\ sessFd \in [Conns -> 0..NF]
  /\ sessGen \in [Conns -> 0..NC]
  /\ inReg \in [Conns -> BOOLEAN]
  /\ seat \in [Conns -> BOOLEAN]
  /\ masterUp \in BOOLEAN
  /\ link \in {"up", "down"}
  /\ loop \in {"run", "exited"}
  /\ stopPhase \in {"run", "reg_shut", "wait_reg", "wait_fin", "freed"}
  /\ finishers \in 0..NC
  /\ badClose \in BOOLEAN
  /\ badShutdown \in BOOLEAN
  /\ managerUaf \in BOOLEAN
  /\ sessEnd \in BOOLEAN
  /\ reusedFd \in BOOLEAN
  /\ dropped \in BOOLEAN

Init ==
  /\ fdOpen = [f \in Fds |-> FALSE]
  /\ fdGen = [f \in Fds |-> 0]
  /\ ms = [c \in Conns |-> "idle"]
  /\ mRef = [c \in Conns |-> FALSE]
  /\ qRef = [c \in Conns |-> FALSE]
  /\ ss = [c \in Conns |-> "none"]
  /\ kFd = [c \in Conns |-> 0]
  /\ kGen = [c \in Conns |-> 0]
  /\ sessFd = [c \in Conns |-> 0]
  /\ sessGen = [c \in Conns |-> 0]
  /\ inReg = [c \in Conns |-> FALSE]
  /\ seat = [c \in Conns |-> FALSE]
  /\ masterUp = TRUE
  /\ link = "up"
  /\ loop = "run"
  /\ stopPhase = "run"
  /\ finishers = 0
  /\ badClose = FALSE
  /\ badShutdown = FALSE
  /\ managerUaf = FALSE
  /\ sessEnd = FALSE
  /\ reusedFd = FALSE
  /\ dropped = FALSE

\* the connector is between receiving a descriptor and handing it over or closing it
Busy == \E c \in Conns : ss[c] \in {"recv", "seated", "pre_reg"}
\* the thread that adopts still runs
AdoptOn == loop = "run" \/ Mutant = "helper_thread"

(* ---- the tool and cub_master ---- *)

\* the tool connects to cub_master's port and sends its request (master.c css_process_new_connection)
ToolConnect(c) ==
  /\ masterUp
  /\ ms[c] = "idle"
  /\ ms' = [ms EXCEPT ![c] = "held"]
  /\ mRef' = [mRef EXCEPT ![c] = TRUE]
  /\ UNCHANGED <<fdOpen, fdGen, qRef, ss, kFd, kGen, sessFd, sessGen, inReg, seat, masterUp, link, loop,
                 stopPhase, finishers, badClose, badShutdown, managerUaf, sessEnd, reusedFd, dropped>>

\* no such server, a hung server, HA deactivation, or a send to the server that fails: cub_master answers the
\* tool itself and closes (css_send_to_existing_server, css_reject_client_request)
MasterReject(c) ==
  /\ masterUp
  /\ ms[c] = "held"
  /\ ms' = [ms EXCEPT ![c] = "rejected"]
  /\ mRef' = [mRef EXCEPT ![c] = FALSE]
  /\ UNCHANGED <<fdOpen, fdGen, qRef, ss, kFd, kGen, sessFd, sessGen, inReg, seat, masterUp, link, loop,
                 stopPhase, finishers, badClose, badShutdown, managerUaf, sessEnd, reusedFd, dropped>>

\* css_transfer_fd: the request word and the SCM_RIGHTS message are in the server's socket
MasterTransfer(c) ==
  /\ masterUp
  /\ ms[c] = "held"
  /\ link = "up"
  /\ ms' = [ms EXCEPT ![c] = "sent"]
  /\ qRef' = [qRef EXCEPT ![c] = TRUE]
  /\ UNCHANGED <<fdOpen, fdGen, mRef, ss, kFd, kGen, sessFd, sessGen, inReg, seat, masterUp, link, loop,
                 stopPhase, finishers, badClose, badShutdown, managerUaf, sessEnd, reusedFd, dropped>>

\* css_free_conn after the transfer: cub_master's descriptor is closed
MasterFree(c) ==
  /\ masterUp
  /\ ms[c] = "sent"
  /\ ms' = [ms EXCEPT ![c] = "freed"]
  /\ mRef' = IF Mutant = "master_keeps_copy" THEN mRef ELSE [mRef EXCEPT ![c] = FALSE]
  /\ UNCHANGED <<fdOpen, fdGen, qRef, ss, kFd, kGen, sessFd, sessGen, inReg, seat, masterUp, link, loop,
                 stopPhase, finishers, badClose, badShutdown, managerUaf, sessEnd, reusedFd, dropped>>

\* cub_master dies: the kernel closes its descriptors; what it already sent stays in the server's socket
MasterCrash ==
  /\ masterUp
  /\ masterUp' = FALSE
  /\ mRef' = [c \in Conns |-> FALSE]
  /\ ms' = [c \in Conns |-> IF ms[c] = "held" THEN "rejected" ELSE IF ms[c] = "sent" THEN "freed" ELSE ms[c]]
  /\ UNCHANGED <<fdOpen, fdGen, qRef, ss, kFd, kGen, sessFd, sessGen, inReg, seat, link, loop,
                 stopPhase, finishers, badClose, badShutdown, managerUaf, sessEnd, reusedFd, dropped>>

MasterRestart ==
  /\ ~masterUp
  /\ masterUp' = TRUE
  /\ UNCHANGED <<fdOpen, fdGen, ms, mRef, qRef, ss, kFd, kGen, sessFd, sessGen, inReg, seat, link, loop,
                 stopPhase, finishers, badClose, badShutdown, managerUaf, sessEnd, reusedFd, dropped>>

(* ---- the server's master connector ---- *)

\* the connector closes its end (EOF or a reset from cub_master, a broken message): the kernel closes every
\* descriptor still in flight in that socket (master_connector.cpp dispose_master_connection)
LinkDown ==
  /\ loop = "run"
  /\ ~Busy
  /\ link = "up"
  /\ link' = "down"
  /\ qRef' = [c \in Conns |-> FALSE]
  /\ dropped' = (dropped \/ \E c \in Conns : qRef[c])
  /\ UNCHANGED <<fdOpen, fdGen, ms, mRef, ss, kFd, kGen, sessFd, sessGen, inReg, seat, masterUp, loop,
                 stopPhase, finishers, badClose, badShutdown, managerUaf, sessEnd, reusedFd>>

\* the server registers with cub_master again (try_to_reestablish_with_master)
LinkUp ==
  /\ loop = "run"
  /\ ~Busy
  /\ link = "down"
  /\ masterUp
  /\ link' = "up"
  /\ UNCHANGED <<fdOpen, fdGen, ms, mRef, qRef, ss, kFd, kGen, sessFd, sessGen, inReg, seat, masterUp, loop,
                 stopPhase, finishers, badClose, badShutdown, managerUaf, sessEnd, reusedFd, dropped>>

\* css_open_new_socket_from_master: recvmsg gives the connector a descriptor number of its own
RecvFd(c, f) ==
  /\ AdoptOn
  /\ link = "up"
  /\ qRef[c]
  /\ ~Busy
  /\ ~fdOpen[f]
  /\ fdGen[f] < NC
  /\ qRef' = [qRef EXCEPT ![c] = FALSE]
  /\ fdOpen' = [fdOpen EXCEPT ![f] = TRUE]
  /\ fdGen' = [fdGen EXCEPT ![f] = @ + 1]
  /\ reusedFd' = (reusedFd \/ fdGen[f] > 0)
  /\ kFd' = [kFd EXCEPT ![c] = f]
  /\ kGen' = [kGen EXCEPT ![c] = fdGen[f] + 1]
  /\ ss' = [ss EXCEPT ![c] = "recv"]
  /\ UNCHANGED <<ms, mRef, sessFd, sessGen, inReg, seat, masterUp, link, loop,
                 stopPhase, finishers, badClose, badShutdown, managerUaf, sessEnd, dropped>>

\* access_ip_control, a client type this path does not take, no seat left: a refusal frame, then close
RefuseEarly(c) ==
  /\ AdoptOn
  /\ ss[c] = "recv"
  /\ ss' = [ss EXCEPT ![c] = "done"]
  /\ LET f == kFd[c] g == kGen[c] IN
     IF Mutant = "no_close_on_refuse" THEN UNCHANGED <<badClose, fdOpen>>
     ELSE /\ badClose' = (badClose \/ ~fdOpen[f] \/ fdGen[f] # g)
          /\ fdOpen' = IF fdOpen[f] /\ fdGen[f] = g THEN [fdOpen EXCEPT ![f] = FALSE] ELSE fdOpen
  /\ kFd' = [kFd EXCEPT ![c] = 0]
  /\ kGen' = [kGen EXCEPT ![c] = 0]
  /\ UNCHANGED <<fdGen, ms, mRef, qRef, sessFd, sessGen, inReg, seat, masterUp, link, loop,
                 stopPhase, finishers, badShutdown, managerUaf, sessEnd, reusedFd, dropped>>

\* css_increment_num_conn by the client type cub_master read from the tool's request
TakeSeat(c) ==
  /\ AdoptOn
  /\ ss[c] = "recv"
  /\ ss' = [ss EXCEPT ![c] = "seated"]
  /\ seat' = [seat EXCEPT ![c] = TRUE]
  /\ UNCHANGED <<fdOpen, fdGen, ms, mRef, qRef, kFd, kGen, sessFd, sessGen, inReg, masterUp, link, loop,
                 stopPhase, finishers, badClose, badShutdown, managerUaf, sessEnd, reusedFd, dropped>>

\* the session's thread cannot be made: the seat goes back, a refusal frame, close
SpawnFail(c) ==
  /\ AdoptOn
  /\ ss[c] = "seated"
  /\ ss' = [ss EXCEPT ![c] = "done"]
  /\ seat' = IF Mutant = "leak_seat" THEN seat ELSE [seat EXCEPT ![c] = FALSE]
  /\ LET f == kFd[c] g == kGen[c] IN
     /\ badClose' = (badClose \/ ~fdOpen[f] \/ fdGen[f] # g)
     /\ fdOpen' = IF fdOpen[f] /\ fdGen[f] = g THEN [fdOpen EXCEPT ![f] = FALSE] ELSE fdOpen
  /\ kFd' = [kFd EXCEPT ![c] = 0]
  /\ kGen' = [kGen EXCEPT ![c] = 0]
  /\ UNCHANGED <<fdGen, ms, mRef, qRef, sessFd, sessGen, inReg, masterUp, link, loop,
                 stopPhase, finishers, badShutdown, managerUaf, sessEnd, reusedFd, dropped>>

\* the session's thread exists and waits; its kernel thread id is the session's token
Spawn(c) ==
  /\ AdoptOn
  /\ ss[c] = "seated"
  /\ ss' = [ss EXCEPT ![c] = "pre_reg"]
  /\ managerUaf' = (managerUaf \/ stopPhase = "freed")
  /\ UNCHANGED <<fdOpen, fdGen, ms, mRef, qRef, kFd, kGen, sessFd, sessGen, inReg, seat, masterUp, link, loop,
                 stopPhase, finishers, badClose, badShutdown, sessEnd, reusedFd, dropped>>

\* under m.registry_mutex: the session enters the registry with the descriptor, the connector forgets it, the
\* waiting thread is released
Commit(c) ==
  /\ AdoptOn
  /\ ss[c] = "pre_reg"
  /\ managerUaf' = (managerUaf \/ stopPhase = "freed")
  /\ ss' = [ss EXCEPT ![c] = "running"]
  /\ inReg' = [inReg EXCEPT ![c] = TRUE]
  /\ sessFd' = [sessFd EXCEPT ![c] = kFd[c]]
  /\ sessGen' = [sessGen EXCEPT ![c] = kGen[c]]
  /\ kFd' = IF Mutant = "double_close" THEN kFd ELSE [kFd EXCEPT ![c] = 0]
  /\ kGen' = IF Mutant = "double_close" THEN kGen ELSE [kGen EXCEPT ![c] = 0]
  /\ UNCHANGED <<fdOpen, fdGen, ms, mRef, qRef, seat, masterUp, link, loop,
                 stopPhase, finishers, badClose, badShutdown, sessEnd, reusedFd, dropped>>

\* mutant only: the connector closes the descriptor it kept
ConnCloseKept(c) ==
  /\ Mutant = "double_close"
  /\ kFd[c] # 0
  /\ ss[c] \in {"running", "unreg", "done"}
  /\ LET f == kFd[c] g == kGen[c] IN
     /\ badClose' = (badClose \/ ~fdOpen[f] \/ fdGen[f] # g)
     /\ fdOpen' = IF fdOpen[f] /\ fdGen[f] = g THEN [fdOpen EXCEPT ![f] = FALSE] ELSE fdOpen
  /\ kFd' = [kFd EXCEPT ![c] = 0]
  /\ kGen' = [kGen EXCEPT ![c] = 0]
  /\ UNCHANGED <<fdGen, ms, mRef, qRef, ss, sessFd, sessGen, inReg, seat, masterUp, link, loop,
                 stopPhase, finishers, badShutdown, managerUaf, sessEnd, reusedFd, dropped>>

(* ---- the session's thread ---- *)

\* the session ends for any reason (no connect frame in time, a refused login, the tool left, a request's end,
\* stop()'s shutdown): registry_session_finished erases it, css_free_conn gives the seat back
SessUnregister(c) ==
  /\ ss[c] = "running"
  /\ Mutant # "close_before_unreg"
  /\ managerUaf' = (managerUaf \/ stopPhase = "freed")
  /\ ss' = [ss EXCEPT ![c] = "unreg"]
  /\ inReg' = [inReg EXCEPT ![c] = FALSE]
  /\ seat' = [seat EXCEPT ![c] = FALSE]
  /\ finishers' = finishers + 1
  /\ sessEnd' = (sessEnd \/ Mutant = "session_end")
  /\ UNCHANGED <<fdOpen, fdGen, ms, mRef, qRef, kFd, kGen, sessFd, sessGen, masterUp, link, loop,
                 stopPhase, badClose, badShutdown, reusedFd, dropped>>

SessClose(c) ==
  /\ ss[c] = "unreg"
  /\ managerUaf' = (managerUaf \/ stopPhase = "freed")
  /\ finishers' = finishers - 1
  /\ LET f == sessFd[c] g == sessGen[c] IN
     /\ badClose' = (badClose \/ ~fdOpen[f] \/ fdGen[f] # g)
     /\ fdOpen' = IF fdOpen[f] /\ fdGen[f] = g THEN [fdOpen EXCEPT ![f] = FALSE] ELSE fdOpen
  /\ ss' = [ss EXCEPT ![c] = "done"]
  /\ sessFd' = [sessFd EXCEPT ![c] = 0]
  /\ sessGen' = [sessGen EXCEPT ![c] = 0]
  /\ UNCHANGED <<fdGen, ms, mRef, qRef, kFd, kGen, inReg, seat, masterUp, link, loop,
                 stopPhase, badShutdown, sessEnd, reusedFd, dropped>>

\* mutant only: close first, leave the registry later
SessCloseEarly(c) ==
  /\ Mutant = "close_before_unreg"
  /\ ss[c] = "running"
  /\ LET f == sessFd[c] g == sessGen[c] IN
     /\ badClose' = (badClose \/ ~fdOpen[f] \/ fdGen[f] # g)
     /\ fdOpen' = IF fdOpen[f] /\ fdGen[f] = g THEN [fdOpen EXCEPT ![f] = FALSE] ELSE fdOpen
  /\ ss' = [ss EXCEPT ![c] = "closed"]
  /\ UNCHANGED <<fdGen, ms, mRef, qRef, kFd, kGen, sessFd, sessGen, inReg, seat, masterUp, link, loop,
                 stopPhase, finishers, badShutdown, managerUaf, sessEnd, reusedFd, dropped>>

SessUnregLate(c) ==
  /\ Mutant = "close_before_unreg"
  /\ ss[c] = "closed"
  /\ managerUaf' = (managerUaf \/ stopPhase = "freed")
  /\ ss' = [ss EXCEPT ![c] = "done"]
  /\ inReg' = [inReg EXCEPT ![c] = FALSE]
  /\ seat' = [seat EXCEPT ![c] = FALSE]
  /\ sessFd' = [sessFd EXCEPT ![c] = 0]
  /\ sessGen' = [sessGen EXCEPT ![c] = 0]
  /\ UNCHANGED <<fdOpen, fdGen, ms, mRef, qRef, kFd, kGen, masterUp, link, loop,
                 stopPhase, finishers, badClose, badShutdown, sessEnd, reusedFd, dropped>>

(* ---- the connector's loop ends and the same thread stops the adoption manager ---- *)

\* m_stop: a shutdown request, or an HA server that lost cub_master. The loop ends between two events.
LoopExit ==
  /\ loop = "run"
  /\ ~Busy \/ Mutant = "helper_thread"
  /\ loop' = "exited"
  /\ UNCHANGED <<fdOpen, fdGen, ms, mRef, qRef, ss, kFd, kGen, sessFd, sessGen, inReg, seat, masterUp, link,
                 stopPhase, finishers, badClose, badShutdown, managerUaf, sessEnd, reusedFd, dropped>>

StopBegin ==
  /\ loop = "exited"
  /\ stopPhase = "run"
  /\ stopPhase' = "reg_shut"
  /\ UNCHANGED <<fdOpen, fdGen, ms, mRef, qRef, ss, kFd, kGen, sessFd, sessGen, inReg, seat, masterUp, link,
                 loop, finishers, badClose, badShutdown, managerUaf, sessEnd, reusedFd, dropped>>

\* under m.registry_mutex: shutdown() of every registered session's descriptor
StopShutRegistry ==
  /\ stopPhase = "reg_shut"
  /\ badShutdown' = (badShutdown \/ \E c \in Conns : inReg[c] /\ (sessFd[c] = 0 \/ ~fdOpen[sessFd[c]]
                                                                 \/ fdGen[sessFd[c]] # sessGen[c]))
  /\ stopPhase' = "wait_reg"
  /\ UNCHANGED <<fdOpen, fdGen, ms, mRef, qRef, ss, kFd, kGen, sessFd, sessGen, inReg, seat, masterUp, link,
                 loop, finishers, badClose, managerUaf, sessEnd, reusedFd, dropped>>

StopWaitReg ==
  /\ stopPhase = "wait_reg"
  /\ \A c \in Conns : ~inReg[c]
  /\ stopPhase' = "wait_fin"
  /\ UNCHANGED <<fdOpen, fdGen, ms, mRef, qRef, ss, kFd, kGen, sessFd, sessGen, inReg, seat, masterUp, link,
                 loop, finishers, badClose, badShutdown, managerUaf, sessEnd, reusedFd, dropped>>

StopWaitFinishers ==
  /\ stopPhase = "wait_fin"
  /\ finishers = 0
  /\ stopPhase' = "freed"
  /\ UNCHANGED <<fdOpen, fdGen, ms, mRef, qRef, ss, kFd, kGen, sessFd, sessGen, inReg, seat, masterUp, link,
                 loop, finishers, badClose, badShutdown, managerUaf, sessEnd, reusedFd, dropped>>

\* the server closes its connection with cub_master (or exits): descriptors still in flight are closed
ProcClose ==
  /\ stopPhase = "freed"
  /\ link = "up"
  /\ link' = "down"
  /\ qRef' = [c \in Conns |-> FALSE]
  /\ dropped' = (dropped \/ \E c \in Conns : qRef[c])
  /\ UNCHANGED <<fdOpen, fdGen, ms, mRef, ss, kFd, kGen, sessFd, sessGen, inReg, seat, masterUp, loop,
                 stopPhase, finishers, badClose, badShutdown, managerUaf, sessEnd, reusedFd>>

Next ==
  \/ (\E c \in Conns :
        \/ ToolConnect(c)
        \/ MasterReject(c)
        \/ MasterTransfer(c)
        \/ MasterFree(c)
        \/ RefuseEarly(c)
        \/ TakeSeat(c)
        \/ SpawnFail(c)
        \/ Spawn(c)
        \/ Commit(c)
        \/ ConnCloseKept(c)
        \/ SessUnregister(c)
        \/ SessClose(c)
        \/ SessCloseEarly(c)
        \/ SessUnregLate(c))
  \/ (\E c \in Conns, f \in Fds : RecvFd(c, f))
  \/ MasterCrash
  \/ MasterRestart
  \/ LinkDown
  \/ LinkUp
  \/ LoopExit
  \/ StopBegin
  \/ StopShutRegistry
  \/ StopWaitReg
  \/ StopWaitFinishers
  \/ ProcClose

Spec == Init /\ [][Next]_vars

(* ---- properties ---- *)

\* C1: a descriptor of the server has one owner
SingleFdOwner ==
  /\ \A c \in Conns : ~(kFd[c] # 0 /\ sessFd[c] # 0)
  /\ \A c1, c2 \in Conns : c1 # c2 =>
       /\ (kFd[c1] # 0 /\ kFd[c2] # 0 => kFd[c1] # kFd[c2])
       /\ (sessFd[c1] # 0 /\ sessFd[c2] # 0 => sessFd[c1] # sessFd[c2])
       /\ (kFd[c1] # 0 /\ sessFd[c2] # 0 => kFd[c1] # sessFd[c2])
\* C1: closed once, never used after its close or reuse
NoBadFdOp == ~badClose /\ ~badShutdown
\* C2: an open descriptor of the server has an owner who will close it
NoUnownedFd ==
  \A f \in Fds : fdOpen[f] => \E c \in Conns : (kFd[c] = f /\ kGen[c] = fdGen[f]) \/ (sessFd[c] = f /\ sessGen[c] = fdGen[f])
\* C2: cub_master keeps no descriptor of a connection it passed on or answered
MasterNoCopy == \A c \in Conns : ms[c] \in {"freed", "rejected"} => ~mRef[c]
\* C2: nothing in flight outlives the server's end of the connection
NoStrandedInFlight == link = "down" => \A c \in Conns : ~qRef[c]
\* C3: a seat belongs to a connection on its way to a session, or to its session
NoSeatLeak == \A c \in Conns : seat[c] => ss[c] \in {"seated", "pre_reg", "running", "closed"}
\* C4: stop() never frees the manager under an adoption or a session's end
NoManagerUaf == ~managerUaf
NoOrphanAtFree == stopPhase = "freed" => \A c \in Conns : ss[c] \in {"none", "done"} /\ ~seat[c] /\ ~inReg[c]
NoFdLeakAtFree == stopPhase = "freed" => \A f \in Fds : ~fdOpen[f]
\* C5: no broker is told of this session's end
NoSessionEnd == ~sessEnd

(* ---- witnesses ---- *)
NotStopWithSession == ~(stopPhase = "reg_shut" /\ \E c \in Conns : ss[c] = "running")
NotEndAfterReuse == ~(stopPhase = "freed" /\ link = "down" /\ reusedFd)
NotFdReused == ~reusedFd
NotDroppedInFlight == ~dropped
NotSessionOutlivesMaster == ~(~masterUp /\ \E c \in Conns : ss[c] = "running")
NotServedAfterReconnect == ~(dropped /\ link = "up" /\ \E c \in Conns : ss[c] = "running")

(* ---- inductive invariant ---- *)
ShapeConn ==
  \A c \in Conns :
    /\ (ss[c] \in {"none", "done"} => kFd[c] = 0 /\ sessFd[c] = 0 /\ ~inReg[c] /\ ~seat[c])
    /\ (ss[c] = "recv" => kFd[c] # 0 /\ sessFd[c] = 0 /\ ~inReg[c] /\ ~seat[c])
    /\ (ss[c] \in {"seated", "pre_reg"} => kFd[c] # 0 /\ sessFd[c] = 0 /\ ~inReg[c] /\ seat[c])
    /\ (ss[c] = "running" => kFd[c] = 0 /\ sessFd[c] # 0 /\ inReg[c] /\ seat[c])
    /\ (ss[c] = "unreg" => kFd[c] = 0 /\ sessFd[c] # 0 /\ ~inReg[c] /\ ~seat[c])
    /\ ss[c] # "closed"
    /\ (kFd[c] = 0 => kGen[c] = 0)
    /\ (sessFd[c] = 0 => sessGen[c] = 0)
    /\ (kFd[c] # 0 => fdOpen[kFd[c]] /\ fdGen[kFd[c]] = kGen[c])
    /\ (sessFd[c] # 0 => fdOpen[sessFd[c]] /\ fdGen[sessFd[c]] = sessGen[c])
ShapeMaster ==
  \A c \in Conns :
    /\ (mRef[c] <=> ms[c] \in {"held", "sent"})
    /\ (qRef[c] => ms[c] \in {"sent", "freed"} /\ ss[c] = "none")
    /\ (ss[c] # "none" => ms[c] \in {"sent", "freed"})
    /\ (~masterUp => ms[c] \notin {"held", "sent"})
ShapeLoop ==
  /\ Cardinality({c \in Conns : ss[c] \in {"recv", "seated", "pre_reg"}}) <= 1
  /\ (loop = "exited" => ~Busy)
  /\ (stopPhase # "run" => loop = "exited")
  /\ finishers = Cardinality({c \in Conns : ss[c] = "unreg"})
  /\ (stopPhase \in {"wait_fin", "freed"} => \A c \in Conns : ss[c] # "running")
  /\ (stopPhase = "freed" => finishers = 0)

IndInv ==
  /\ TypeOK
  /\ SingleFdOwner
  /\ NoBadFdOp
  /\ NoUnownedFd
  /\ MasterNoCopy
  /\ NoStrandedInFlight
  /\ NoSeatLeak
  /\ NoManagerUaf
  /\ NoOrphanAtFree
  /\ NoFdLeakAtFree
  /\ NoSessionEnd
  /\ ShapeConn
  /\ ShapeMaster
  /\ ShapeLoop
================================================================================
