------------------------------ MODULE MasterAdopt ------------------------------
(* Map ticket #682 (ADR 0083 decision 7): a thin command tool names db@otherhost, connects to that host's
   cub_master, cub_master passes the socket to the cub_server over its connection with it, and the server adopts
   the socket as a fold session. A design model; MAP.md has the claims and the code each step is read from.

   One TCP connection has up to three references on the server host:
     mRef  cub_master's own descriptor (from accept until css_free_conn)
     qRef  the descriptor in flight in the master -> server UNIX socket (SCM_RIGHTS, not yet received)
     chFd  the descriptor of the channel the server made of it; sessFd once the session owns it
   The tool reads EOF only when all of them are gone.

   The server's master connector receives the descriptor and enters it as a channel of the adoption manager, the
   way the accept thread enters a local connection. The channel's thread reads the first frame: a DIRECT_CONNECT
   becomes a session by the order docs/tla/CBRD-27430-B5 DirectConnectFd verified (the channel owns the
   descriptor until, under ch.send_mutex -> m.registry_mutex with stopping read again, the registry entry takes
   it); a CANCEL is answered and the channel closes. The connector runs on the thread that later calls adoption
   stop() (css_init: connector.run returns, then cubconn::adoption::stop), so a channel is never entered beside
   stop(); stop() shuts the channels down and joins their threads.

   Constants:
     NC      connections
     NF      descriptor numbers of the server process (reused after close)
     Mutant  "none"
             | "late_insert"        a descriptor is entered as a channel by a thread that outlives the connector loop
             | "no_stop_recheck"    the registry entry is made without reading stopping again
             | "no_join"            stop() frees the manager without joining the channel threads
             | "double_close"       the channel closes the descriptor it handed to the session
             | "close_before_unreg" the session closes its descriptor before it leaves the registry
             | "no_close_on_refuse" a channel that refuses its connection forgets the descriptor
             | "master_keeps_copy"  cub_master does not close its own descriptor after passing it
             | "leak_seat"          a session start that is undone keeps the connection seat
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
\* apalache-type: chFd Int -> Int
\* apalache-type: chGen Int -> Int
\* apalache-type: chSt Int -> Str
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
\* apalache-type: late Bool

VARIABLES fdOpen,   \* [1..NF -> BOOLEAN]: the server process's descriptor table
  fdGen,        \* [1..NF -> 0..NC]: incarnation of each descriptor number
  ms,           \* [1..NC -> "idle"|"held"|"sent"|"freed"|"rejected"]: cub_master's view of the connection
  mRef,         \* [1..NC -> BOOLEAN]: cub_master holds its descriptor
  qRef,         \* [1..NC -> BOOLEAN]: the descriptor is in flight to the server
  ss,           \* [1..NC -> "none"|"chan"|"pre_reg"|"running"|"unreg"|"off"|"closed"|"done"]: the server's view
  chSt,         \* [1..NC -> "none"|"live"|"xfer"|"exited"|"joined"]: the channel's thread
  chFd,         \* [1..NC -> 0..NF]: the channel's descriptor (0 = -1)
  chGen,        \* [1..NC -> 0..NC]
  sessFd,       \* [1..NC -> 0..NF]: the session's descriptor (binding->client_fd)
  sessGen,      \* [1..NC -> 0..NC]
  inReg,        \* [1..NC -> BOOLEAN]: the session is in the adoption registry
  seat,         \* [1..NC -> BOOLEAN]: css_increment_num_conn is held for the connection
  masterUp,     \* the cub_master process runs
  link,         \* "up" | "down": the server's end of its connection with cub_master
  loop,         \* "run" | "exited": the master connector's loop
  stopPhase,    \* "run" | "ch_shut" | "reg_shut" | "wait_reg" | "wait_fin" | "join_ch" | "freed": adoption stop()
  finishers,    \* m.active_finishers
  badClose,     \* ghost: close() of a closed or reused descriptor
  badShutdown,  \* ghost: shutdown() of a closed or reused descriptor
  managerUaf,   \* ghost: the adoption manager was used after stop() freed it
  sessEnd,      \* ghost: SESSION_END was sent for a session no broker counts
  late,         \* ghost: a channel or a session appeared after stop() walked the table it belongs to
  reusedFd,     \* ghost (witness): a descriptor number was used a second time
  dropped       \* ghost (witness): a descriptor in flight was dropped with the connection to cub_master

vars == <<fdOpen, fdGen, ms, mRef, qRef, ss, chSt, chFd, chGen, sessFd, sessGen, inReg, seat, masterUp, link, loop,
          stopPhase, finishers, badClose, badShutdown, managerUaf, sessEnd, late, reusedFd, dropped>>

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
  /\ ss \in [Conns -> {"none", "chan", "pre_reg", "running", "unreg", "off", "closed", "done"}]
  /\ chSt \in [Conns -> {"none", "live", "xfer", "exited", "joined"}]
  /\ chFd \in [Conns -> 0..NF]
  /\ chGen \in [Conns -> 0..NC]
  /\ sessFd \in [Conns -> 0..NF]
  /\ sessGen \in [Conns -> 0..NC]
  /\ inReg \in [Conns -> BOOLEAN]
  /\ seat \in [Conns -> BOOLEAN]
  /\ masterUp \in BOOLEAN
  /\ link \in {"up", "down"}
  /\ loop \in {"run", "exited"}
  /\ stopPhase \in {"run", "ch_shut", "reg_shut", "wait_reg", "wait_fin", "join_ch", "freed"}
  /\ finishers \in 0..NC
  /\ badClose \in BOOLEAN
  /\ badShutdown \in BOOLEAN
  /\ managerUaf \in BOOLEAN
  /\ sessEnd \in BOOLEAN
  /\ late \in BOOLEAN
  /\ reusedFd \in BOOLEAN
  /\ dropped \in BOOLEAN

Init ==
  /\ fdOpen = [f \in Fds |-> FALSE]
  /\ fdGen = [f \in Fds |-> 0]
  /\ ms = [c \in Conns |-> "idle"]
  /\ mRef = [c \in Conns |-> FALSE]
  /\ qRef = [c \in Conns |-> FALSE]
  /\ ss = [c \in Conns |-> "none"]
  /\ chSt = [c \in Conns |-> "none"]
  /\ chFd = [c \in Conns |-> 0]
  /\ chGen = [c \in Conns |-> 0]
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
  /\ late = FALSE
  /\ reusedFd = FALSE
  /\ dropped = FALSE

Stopping == stopPhase # "run"
\* the thread that enters channels still runs
InsertOn == loop = "run" \/ Mutant = "late_insert"
Touch == managerUaf \/ stopPhase = "freed"

(* ---- the tool and cub_master ---- *)

\* the tool connects to cub_master's port and sends its request (master.c css_process_new_connection)
ToolConnect(c) ==
  /\ masterUp
  /\ ms[c] = "idle"
  /\ ms' = [ms EXCEPT ![c] = "held"]
  /\ mRef' = [mRef EXCEPT ![c] = TRUE]
  /\ UNCHANGED <<fdOpen, fdGen, qRef, ss, chSt, chFd, chGen, sessFd, sessGen, inReg, seat, masterUp, link, loop,
                 stopPhase, finishers, badClose, badShutdown, managerUaf, sessEnd, late, reusedFd, dropped>>

\* no such server, a hung server, HA deactivation, or a send to the server that fails: cub_master answers the
\* tool itself and closes (css_send_to_existing_server, css_reject_client_request)
MasterReject(c) ==
  /\ masterUp
  /\ ms[c] = "held"
  /\ ms' = [ms EXCEPT ![c] = "rejected"]
  /\ mRef' = [mRef EXCEPT ![c] = FALSE]
  /\ UNCHANGED <<fdOpen, fdGen, qRef, ss, chSt, chFd, chGen, sessFd, sessGen, inReg, seat, masterUp, link, loop,
                 stopPhase, finishers, badClose, badShutdown, managerUaf, sessEnd, late, reusedFd, dropped>>

\* css_transfer_fd: the request word and the SCM_RIGHTS message are in the server's socket
MasterTransfer(c) ==
  /\ masterUp
  /\ ms[c] = "held"
  /\ link = "up"
  /\ ms' = [ms EXCEPT ![c] = "sent"]
  /\ qRef' = [qRef EXCEPT ![c] = TRUE]
  /\ UNCHANGED <<fdOpen, fdGen, mRef, ss, chSt, chFd, chGen, sessFd, sessGen, inReg, seat, masterUp, link, loop,
                 stopPhase, finishers, badClose, badShutdown, managerUaf, sessEnd, late, reusedFd, dropped>>

\* css_free_conn after the transfer: cub_master's descriptor is closed
MasterFree(c) ==
  /\ masterUp
  /\ ms[c] = "sent"
  /\ ms' = [ms EXCEPT ![c] = "freed"]
  /\ mRef' = IF Mutant = "master_keeps_copy" THEN mRef ELSE [mRef EXCEPT ![c] = FALSE]
  /\ UNCHANGED <<fdOpen, fdGen, qRef, ss, chSt, chFd, chGen, sessFd, sessGen, inReg, seat, masterUp, link, loop,
                 stopPhase, finishers, badClose, badShutdown, managerUaf, sessEnd, late, reusedFd, dropped>>

\* cub_master dies: the kernel closes its descriptors; what it already sent stays in the server's socket
MasterCrash ==
  /\ masterUp
  /\ masterUp' = FALSE
  /\ mRef' = [c \in Conns |-> FALSE]
  /\ ms' = [c \in Conns |-> IF ms[c] = "held" THEN "rejected" ELSE IF ms[c] = "sent" THEN "freed" ELSE ms[c]]
  /\ UNCHANGED <<fdOpen, fdGen, qRef, ss, chSt, chFd, chGen, sessFd, sessGen, inReg, seat, link, loop,
                 stopPhase, finishers, badClose, badShutdown, managerUaf, sessEnd, late, reusedFd, dropped>>

MasterRestart ==
  /\ ~masterUp
  /\ masterUp' = TRUE
  /\ UNCHANGED <<fdOpen, fdGen, ms, mRef, qRef, ss, chSt, chFd, chGen, sessFd, sessGen, inReg, seat, link, loop,
                 stopPhase, finishers, badClose, badShutdown, managerUaf, sessEnd, late, reusedFd, dropped>>

(* ---- the server's master connector ---- *)

\* the connector closes its end (EOF or a reset from cub_master, a broken message): the kernel closes every
\* descriptor still in flight in that socket (master_connector.cpp dispose_master_connection)
LinkDown ==
  /\ loop = "run"
  /\ link = "up"
  /\ link' = "down"
  /\ qRef' = [c \in Conns |-> FALSE]
  /\ dropped' = (dropped \/ \E c \in Conns : qRef[c])
  /\ UNCHANGED <<fdOpen, fdGen, ms, mRef, ss, chSt, chFd, chGen, sessFd, sessGen, inReg, seat, masterUp, loop,
                 stopPhase, finishers, badClose, badShutdown, managerUaf, sessEnd, late, reusedFd>>

\* the server registers with cub_master again (try_to_reestablish_with_master)
LinkUp ==
  /\ loop = "run"
  /\ link = "down"
  /\ masterUp
  /\ link' = "up"
  /\ UNCHANGED <<fdOpen, fdGen, ms, mRef, qRef, ss, chSt, chFd, chGen, sessFd, sessGen, inReg, seat, masterUp,
                 loop, stopPhase, finishers, badClose, badShutdown, managerUaf, sessEnd, late, reusedFd, dropped>>

\* css_open_new_socket_from_master gives the connector a descriptor number of its own; in the same call it enters
\* the descriptor as a channel under m.channels_mutex and starts the channel's thread
RecvInsert(c, f) ==
  /\ InsertOn
  /\ link = "up"
  /\ qRef[c]
  /\ ~fdOpen[f]
  /\ fdGen[f] < NC
  /\ qRef' = [qRef EXCEPT ![c] = FALSE]
  /\ fdOpen' = [fdOpen EXCEPT ![f] = TRUE]
  /\ fdGen' = [fdGen EXCEPT ![f] = @ + 1]
  /\ reusedFd' = (reusedFd \/ fdGen[f] > 0)
  /\ chFd' = [chFd EXCEPT ![c] = f]
  /\ chGen' = [chGen EXCEPT ![c] = fdGen[f] + 1]
  /\ ss' = [ss EXCEPT ![c] = "chan"]
  /\ chSt' = [chSt EXCEPT ![c] = "live"]
  /\ managerUaf' = Touch
  /\ late' = (late \/ stopPhase \notin {"run", "ch_shut"})
  /\ UNCHANGED <<ms, mRef, sessFd, sessGen, inReg, seat, masterUp, link, loop,
                 stopPhase, finishers, badClose, badShutdown, sessEnd, dropped>>

\* the connector cannot enter the descriptor (access_ip_control, the channel table is full, no memory): close.
\* The descriptor never had another owner.
RecvRefuse(c, f) ==
  /\ InsertOn
  /\ link = "up"
  /\ qRef[c]
  /\ ~fdOpen[f]
  /\ qRef' = [qRef EXCEPT ![c] = FALSE]
  /\ ss' = [ss EXCEPT ![c] = "done"]
  /\ UNCHANGED <<fdOpen, fdGen, ms, mRef, chSt, chFd, chGen, sessFd, sessGen, inReg, seat, masterUp, link, loop,
                 stopPhase, finishers, badClose, badShutdown, managerUaf, sessEnd, late, reusedFd, dropped>>

(* ---- the channel's thread (adoption.cpp channel_thread_run) ---- *)

\* the channel ends without a session: no first frame in time, a frame this channel does not take, a refused
\* DIRECT_CONNECT (a refusal frame first), an answered CANCEL, stop()'s shutdown. It closes under ch.send_mutex.
ChanEnd(c) ==
  /\ ss[c] = "chan"
  /\ ss' = [ss EXCEPT ![c] = "done"]
  /\ chSt' = [chSt EXCEPT ![c] = "exited"]
  /\ managerUaf' = Touch
  /\ LET f == chFd[c] g == chGen[c] IN
     IF Mutant = "no_close_on_refuse" THEN UNCHANGED <<badClose, fdOpen>>
     ELSE /\ badClose' = (badClose \/ ~fdOpen[f] \/ fdGen[f] # g)
          /\ fdOpen' = IF fdOpen[f] /\ fdGen[f] = g THEN [fdOpen EXCEPT ![f] = FALSE] ELSE fdOpen
  /\ chFd' = [chFd EXCEPT ![c] = 0]
  /\ chGen' = [chGen EXCEPT ![c] = 0]
  /\ UNCHANGED <<fdGen, ms, mRef, qRef, sessFd, sessGen, inReg, seat, masterUp, link, loop,
                 stopPhase, finishers, badShutdown, sessEnd, late, reusedFd, dropped>>

\* handle_direct_connect up to the waiting session thread: the admission by address and client type, the seat
\* (css_increment_num_conn), the session's thread made and waiting
Prep(c) ==
  /\ ss[c] = "chan"
  /\ ss' = [ss EXCEPT ![c] = "pre_reg"]
  /\ seat' = [seat EXCEPT ![c] = TRUE]
  /\ managerUaf' = Touch
  /\ UNCHANGED <<fdOpen, fdGen, ms, mRef, qRef, chSt, chFd, chGen, sessFd, sessGen, inReg, masterUp, link, loop,
                 stopPhase, finishers, badClose, badShutdown, sessEnd, late, reusedFd, dropped>>

\* the start is undone (stopping read again under the mutexes, or the descriptor is gone): the waiting thread
\* leaves, the seat goes back, a refusal frame, and the channel closes as it ends
AbortPrep(c) ==
  /\ ss[c] = "pre_reg"
  /\ ss' = [ss EXCEPT ![c] = "done"]
  /\ chSt' = [chSt EXCEPT ![c] = "exited"]
  /\ seat' = IF Mutant = "leak_seat" THEN seat ELSE [seat EXCEPT ![c] = FALSE]
  /\ managerUaf' = Touch
  /\ LET f == chFd[c] g == chGen[c] IN
     /\ badClose' = (badClose \/ ~fdOpen[f] \/ fdGen[f] # g)
     /\ fdOpen' = IF fdOpen[f] /\ fdGen[f] = g THEN [fdOpen EXCEPT ![f] = FALSE] ELSE fdOpen
  /\ chFd' = [chFd EXCEPT ![c] = 0]
  /\ chGen' = [chGen EXCEPT ![c] = 0]
  /\ UNCHANGED <<fdGen, ms, mRef, qRef, sessFd, sessGen, inReg, masterUp, link, loop,
                 stopPhase, finishers, badShutdown, sessEnd, late, reusedFd, dropped>>

\* under ch.send_mutex -> m.registry_mutex, stopping read again: the registry entry takes the descriptor, the
\* channel forgets it (ch.fd = -1), the waiting thread is released
Commit(c) ==
  /\ ss[c] = "pre_reg"
  \* stopping is read again under m.registry_mutex, which stop() takes for its walk of the registry: the entry
  \* is made before that walk or not at all
  /\ stopPhase \in {"run", "ch_shut", "reg_shut"} \/ Mutant = "no_stop_recheck"
  /\ managerUaf' = Touch
  /\ late' = (late \/ stopPhase \notin {"run", "ch_shut", "reg_shut"})
  /\ ss' = [ss EXCEPT ![c] = "running"]
  /\ chSt' = [chSt EXCEPT ![c] = "xfer"]
  /\ inReg' = [inReg EXCEPT ![c] = TRUE]
  /\ sessFd' = [sessFd EXCEPT ![c] = chFd[c]]
  /\ sessGen' = [sessGen EXCEPT ![c] = chGen[c]]
  /\ chFd' = IF Mutant = "double_close" THEN chFd ELSE [chFd EXCEPT ![c] = 0]
  /\ chGen' = IF Mutant = "double_close" THEN chGen ELSE [chGen EXCEPT ![c] = 0]
  /\ UNCHANGED <<fdOpen, fdGen, ms, mRef, qRef, seat, masterUp, link, loop,
                 stopPhase, finishers, badClose, badShutdown, sessEnd, reusedFd, dropped>>

\* the channel's thread ends after the handover; ch.fd is -1, so it closes nothing
ChanExit(c) ==
  /\ chSt[c] = "xfer"
  /\ chSt' = [chSt EXCEPT ![c] = "exited"]
  /\ managerUaf' = Touch
  /\ LET f == chFd[c] g == chGen[c] IN
     IF f = 0 THEN UNCHANGED <<badClose, fdOpen>>
     ELSE /\ badClose' = (badClose \/ ~fdOpen[f] \/ fdGen[f] # g)
          /\ fdOpen' = IF fdOpen[f] /\ fdGen[f] = g THEN [fdOpen EXCEPT ![f] = FALSE] ELSE fdOpen
  /\ chFd' = [chFd EXCEPT ![c] = 0]
  /\ chGen' = [chGen EXCEPT ![c] = 0]
  /\ UNCHANGED <<fdGen, ms, mRef, qRef, ss, sessFd, sessGen, inReg, seat, masterUp, link, loop,
                 stopPhase, finishers, badShutdown, sessEnd, late, reusedFd, dropped>>

(* ---- the session's thread ---- *)

\* the session ends for any reason (a refused login, the tool left, a request's end, stop()'s shutdown):
\* registry_session_finished erases it, css_free_conn gives the seat back
SessUnregister(c) ==
  /\ ss[c] = "running"
  /\ Mutant # "close_before_unreg"
  /\ managerUaf' = Touch
  /\ ss' = [ss EXCEPT ![c] = "unreg"]
  /\ inReg' = [inReg EXCEPT ![c] = FALSE]
  /\ seat' = [seat EXCEPT ![c] = FALSE]
  /\ finishers' = finishers + 1
  /\ sessEnd' = (sessEnd \/ Mutant = "session_end")
  /\ UNCHANGED <<fdOpen, fdGen, ms, mRef, qRef, chSt, chFd, chGen, sessFd, sessGen, masterUp, link, loop,
                 stopPhase, badClose, badShutdown, late, reusedFd, dropped>>

\* registry_session_finished is done with the manager (active_finishers goes back down)
SessSignOff(c) ==
  /\ ss[c] = "unreg"
  /\ managerUaf' = Touch
  /\ finishers' = finishers - 1
  /\ ss' = [ss EXCEPT ![c] = "off"]
  /\ UNCHANGED <<fdOpen, fdGen, ms, mRef, qRef, chSt, chFd, chGen, sessFd, sessGen, inReg, seat, masterUp, link,
                 loop, stopPhase, badClose, badShutdown, sessEnd, late, reusedFd, dropped>>

\* close (params.client_fd): the session's thread alone, after its sign-off; it reads nothing of the manager
SessClose(c) ==
  /\ ss[c] = "off"
  /\ LET f == sessFd[c] g == sessGen[c] IN
     /\ badClose' = (badClose \/ ~fdOpen[f] \/ fdGen[f] # g)
     /\ fdOpen' = IF fdOpen[f] /\ fdGen[f] = g THEN [fdOpen EXCEPT ![f] = FALSE] ELSE fdOpen
  /\ ss' = [ss EXCEPT ![c] = "done"]
  /\ sessFd' = [sessFd EXCEPT ![c] = 0]
  /\ sessGen' = [sessGen EXCEPT ![c] = 0]
  /\ UNCHANGED <<fdGen, ms, mRef, qRef, chSt, chFd, chGen, inReg, seat, masterUp, link, loop,
                 stopPhase, finishers, badShutdown, managerUaf, sessEnd, late, reusedFd, dropped>>

\* mutant only: close first, leave the registry later
SessCloseEarly(c) ==
  /\ Mutant = "close_before_unreg"
  /\ ss[c] = "running"
  /\ LET f == sessFd[c] g == sessGen[c] IN
     /\ badClose' = (badClose \/ ~fdOpen[f] \/ fdGen[f] # g)
     /\ fdOpen' = IF fdOpen[f] /\ fdGen[f] = g THEN [fdOpen EXCEPT ![f] = FALSE] ELSE fdOpen
  /\ ss' = [ss EXCEPT ![c] = "closed"]
  /\ UNCHANGED <<fdGen, ms, mRef, qRef, chSt, chFd, chGen, sessFd, sessGen, inReg, seat, masterUp, link, loop,
                 stopPhase, finishers, badShutdown, managerUaf, sessEnd, late, reusedFd, dropped>>

SessUnregLate(c) ==
  /\ Mutant = "close_before_unreg"
  /\ ss[c] = "closed"
  /\ managerUaf' = Touch
  /\ ss' = [ss EXCEPT ![c] = "done"]
  /\ inReg' = [inReg EXCEPT ![c] = FALSE]
  /\ seat' = [seat EXCEPT ![c] = FALSE]
  /\ sessFd' = [sessFd EXCEPT ![c] = 0]
  /\ sessGen' = [sessGen EXCEPT ![c] = 0]
  /\ UNCHANGED <<fdOpen, fdGen, ms, mRef, qRef, chSt, chFd, chGen, masterUp, link, loop,
                 stopPhase, finishers, badClose, badShutdown, sessEnd, late, reusedFd, dropped>>

(* ---- the connector's loop ends and the same thread stops the adoption manager ---- *)

\* m_stop: a shutdown request, or an HA server that lost cub_master
LoopExit ==
  /\ loop = "run"
  /\ loop' = "exited"
  /\ UNCHANGED <<fdOpen, fdGen, ms, mRef, qRef, ss, chSt, chFd, chGen, sessFd, sessGen, inReg, seat, masterUp,
                 link, stopPhase, finishers, badClose, badShutdown, managerUaf, sessEnd, late, reusedFd, dropped>>

StopU == UNCHANGED <<fdOpen, fdGen, ms, mRef, qRef, ss, chFd, chGen, sessFd, sessGen, inReg, seat, masterUp, link,
                     loop, finishers, badClose, managerUaf, sessEnd, late, reusedFd, dropped>>

\* m->stopping = true
StopBegin ==
  /\ loop = "exited"
  /\ stopPhase = "run"
  /\ stopPhase' = "ch_shut"
  /\ UNCHANGED <<chSt, badShutdown>>
  /\ StopU

\* under m.channels_mutex and each ch.send_mutex: shutdown() of every live channel's descriptor
StopShutChannels ==
  /\ stopPhase = "ch_shut"
  /\ badShutdown' = (badShutdown \/ \E c \in Conns : chFd[c] # 0 /\ (~fdOpen[chFd[c]] \/ fdGen[chFd[c]] # chGen[c]))
  /\ stopPhase' = "reg_shut"
  /\ UNCHANGED chSt
  /\ StopU

\* under m.registry_mutex: shutdown() of every registered session's descriptor
StopShutRegistry ==
  /\ stopPhase = "reg_shut"
  /\ badShutdown' = (badShutdown \/ \E c \in Conns : inReg[c] /\ (sessFd[c] = 0 \/ ~fdOpen[sessFd[c]]
                                                                 \/ fdGen[sessFd[c]] # sessGen[c]))
  /\ stopPhase' = "wait_reg"
  /\ UNCHANGED chSt
  /\ StopU

StopWaitReg ==
  /\ stopPhase = "wait_reg"
  /\ \A c \in Conns : ~inReg[c]
  /\ stopPhase' = "wait_fin"
  /\ UNCHANGED <<chSt, badShutdown>>
  /\ StopU

StopWaitFinishers ==
  /\ stopPhase = "wait_fin"
  /\ finishers = 0
  /\ stopPhase' = "join_ch"
  /\ UNCHANGED <<chSt, badShutdown>>
  /\ StopU

\* join every channel thread, then delete the manager
StopJoinFree ==
  /\ stopPhase = "join_ch"
  /\ Mutant = "no_join" \/ \A c \in Conns : chSt[c] \in {"none", "exited", "joined"}
  /\ chSt' = [c \in Conns |-> IF chSt[c] = "exited" THEN "joined" ELSE chSt[c]]
  /\ stopPhase' = "freed"
  /\ UNCHANGED badShutdown
  /\ StopU

\* the server closes its connection with cub_master (or exits): descriptors still in flight are closed
ProcClose ==
  /\ stopPhase = "freed"
  /\ link = "up"
  /\ link' = "down"
  /\ qRef' = [c \in Conns |-> FALSE]
  /\ dropped' = (dropped \/ \E c \in Conns : qRef[c])
  /\ UNCHANGED <<fdOpen, fdGen, ms, mRef, ss, chSt, chFd, chGen, sessFd, sessGen, inReg, seat, masterUp, loop,
                 stopPhase, finishers, badClose, badShutdown, managerUaf, sessEnd, late, reusedFd>>

Next ==
  \/ (\E c \in Conns :
        \/ ToolConnect(c)
        \/ MasterReject(c)
        \/ MasterTransfer(c)
        \/ MasterFree(c)
        \/ ChanEnd(c)
        \/ Prep(c)
        \/ AbortPrep(c)
        \/ Commit(c)
        \/ ChanExit(c)
        \/ SessUnregister(c)
        \/ SessSignOff(c)
        \/ SessClose(c)
        \/ SessCloseEarly(c)
        \/ SessUnregLate(c))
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

Spec == Init /\ [][Next]_vars

(* ---- properties ---- *)

\* C1: a descriptor of the server has one owner
SingleFdOwner ==
  /\ \A c \in Conns : ~(chFd[c] # 0 /\ sessFd[c] # 0)
  /\ \A c1, c2 \in Conns : c1 # c2 =>
       /\ (chFd[c1] # 0 /\ chFd[c2] # 0 => chFd[c1] # chFd[c2])
       /\ (sessFd[c1] # 0 /\ sessFd[c2] # 0 => sessFd[c1] # sessFd[c2])
       /\ (chFd[c1] # 0 /\ sessFd[c2] # 0 => chFd[c1] # sessFd[c2])
\* C1: closed once, never used after its close or reuse
NoBadFdOp == ~badClose /\ ~badShutdown
\* C2: an open descriptor of the server has an owner who will close it
NoUnownedFd ==
  \A f \in Fds : fdOpen[f] => \E c \in Conns : (chFd[c] = f /\ chGen[c] = fdGen[f]) \/ (sessFd[c] = f /\ sessGen[c] = fdGen[f])
\* C2: cub_master keeps no descriptor of a connection it passed on or answered
MasterNoCopy == \A c \in Conns : ms[c] \in {"freed", "rejected"} => ~mRef[c]
\* C2: nothing in flight outlives the server's end of the connection
NoStrandedInFlight == link = "down" => \A c \in Conns : ~qRef[c]
\* C3: a seat belongs to a connection on its way to a session, or to its session
NoSeatLeak == \A c \in Conns : seat[c] => ss[c] \in {"pre_reg", "running", "closed"}
\* C4: stop() never frees the manager under a channel, an adoption or a session's end
NoManagerUaf == ~managerUaf
\* C4: no channel and no session appears behind stop()'s walk of its table (it would never be shut down)
NoLateArrival == ~late
NoOrphanAtFree == stopPhase = "freed" => \A c \in Conns : ss[c] \in {"none", "off", "done"} /\ ~seat[c] /\ ~inReg[c]
\* C2: what is still open when the manager is freed is the descriptor of a session that signed off and closes it next
NoFdLeakAtFree ==
  stopPhase = "freed" => \A f \in Fds : fdOpen[f] => \E c \in Conns : ss[c] = "off" /\ sessFd[c] = f
\* C5: no broker is told of this session's end
NoSessionEnd == ~sessEnd

(* ---- witnesses ---- *)
NotStopWithSession == ~(stopPhase = "reg_shut" /\ \E c \in Conns : ss[c] = "running")
NotStopWithChannel == ~(stopPhase = "ch_shut" /\ \E c \in Conns : ss[c] = "pre_reg")
NotEndAfterReuse == ~(stopPhase = "freed" /\ link = "down" /\ reusedFd /\ \A f \in Fds : ~fdOpen[f])
NotCloseAfterFree == ~(stopPhase = "freed" /\ \E c \in Conns : ss[c] = "off")
NotFdReused == ~reusedFd
NotDroppedInFlight == ~dropped
NotSessionOutlivesMaster == ~(~masterUp /\ \E c \in Conns : ss[c] = "running")
NotServedAfterReconnect == ~(dropped /\ link = "up" /\ \E c \in Conns : ss[c] = "running")

(* ---- inductive invariant ---- *)
ShapeConn ==
  \A c \in Conns :
    /\ (ss[c] \in {"none", "done"} => chFd[c] = 0 /\ sessFd[c] = 0 /\ ~inReg[c] /\ ~seat[c])
    /\ (ss[c] = "none" => chSt[c] = "none")
    /\ (ss[c] = "done" => chSt[c] \in {"none", "xfer", "exited", "joined"})
    /\ (ss[c] = "chan" => chSt[c] = "live" /\ chFd[c] # 0 /\ sessFd[c] = 0 /\ ~inReg[c] /\ ~seat[c])
    /\ (ss[c] = "pre_reg" => chSt[c] = "live" /\ chFd[c] # 0 /\ sessFd[c] = 0 /\ ~inReg[c] /\ seat[c])
    /\ (ss[c] = "running" => chFd[c] = 0 /\ sessFd[c] # 0 /\ inReg[c] /\ seat[c])
    /\ (ss[c] \in {"unreg", "off"} => chFd[c] = 0 /\ sessFd[c] # 0 /\ ~inReg[c] /\ ~seat[c])
    /\ (ss[c] \in {"running", "unreg", "off"} => chSt[c] \in {"xfer", "exited", "joined"})
    /\ (chSt[c] = "live" => ss[c] \in {"chan", "pre_reg"})
    /\ ss[c] # "closed"
    /\ (chFd[c] = 0 => chGen[c] = 0)
    /\ (sessFd[c] = 0 => sessGen[c] = 0)
    /\ (chFd[c] # 0 => fdOpen[chFd[c]] /\ fdGen[chFd[c]] = chGen[c])
    /\ (sessFd[c] # 0 => fdOpen[sessFd[c]] /\ fdGen[sessFd[c]] = sessGen[c])
ShapeMaster ==
  \A c \in Conns :
    /\ (mRef[c] <=> ms[c] \in {"held", "sent"})
    /\ (qRef[c] => ms[c] \in {"sent", "freed"} /\ ss[c] = "none")
    /\ (ss[c] # "none" => ms[c] \in {"sent", "freed"})
    /\ (~masterUp => ms[c] \notin {"held", "sent"})
ShapeStop ==
  /\ (stopPhase # "run" => loop = "exited")
  /\ finishers = Cardinality({c \in Conns : ss[c] = "unreg"})
  /\ (stopPhase \in {"wait_fin", "join_ch", "freed"} => \A c \in Conns : ss[c] # "running")
  /\ (stopPhase \in {"join_ch", "freed"} => finishers = 0)
  /\ (stopPhase = "freed" => \A c \in Conns : chSt[c] \in {"none", "joined"})
  /\ (\A c \in Conns : chSt[c] = "joined" => stopPhase = "freed")

IndInv ==
  /\ TypeOK
  /\ SingleFdOwner
  /\ NoBadFdOp
  /\ NoUnownedFd
  /\ MasterNoCopy
  /\ NoStrandedInFlight
  /\ NoSeatLeak
  /\ NoManagerUaf
  /\ NoLateArrival
  /\ NoOrphanAtFree
  /\ NoFdLeakAtFree
  /\ NoSessionEnd
  /\ ShapeConn
  /\ ShapeMaster
  /\ ShapeStop
================================================================================
