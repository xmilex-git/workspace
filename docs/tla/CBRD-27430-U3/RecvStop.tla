------------------------------ MODULE RecvStop ------------------------------
(* A log receiver told to stop while it waits for its peer's log (workspace #702). The receiver is a thread group
   of the cub_server (ADR 0083): a stop request sets the group's flag and shuts the receiver's socket down, which
   ends the recv the receiver waits in (server_support.c css_ha_group_request_stop). The receiver takes a broken
   exchange as the death of the peer's server and writes HA_SERVER_STATE_DEAD into the header of the copy log
   (log_writer.c logwr_get_log_pages), which the log applier of the same server reads: on "dead" at the end of the
   log it reports done, clears the owner record and sleeps 60 seconds (log_applier.c la_apply_log_file,
   la_unlock_dbname). MAP.md has the claims. *)
EXTENDS Naturals

CONSTANTS
    \* @type: Int;
    MaxStops,     \* stop requests of the receiver's group (each followed by a start)
    \* @type: Int;
    MaxRows,      \* rows the master commits
    \* @type: Bool;
    Errors,       \* the receiver may end on an error of its own (RecvErrors); FALSE in the cfgs whose counterexample
                  \* is a path of the path tests, which cannot make the receiver's own files fail
    \* @type: Str;
    Mutant        \* "none", "no_check" (the code before #702), "shutdown_first" (socket shut before the flag)

VARIABLES
    \* @type: Bool;
    stop,         \* group->stop of the receiver's group
    \* @type: Str;
    sock,         \* the receiver's socket: "open", "shut" (by the stop request), "lost" (the peer's server died)
    \* @type: Str;
    rpc,          \* the receiver: "loop" (between two exchanges), "wait" (in recv), "write" (an answer in hand), "failed" (recv returned without an answer), "ended"
    \* @type: Bool;
    peerAlive,    \* the server of the peer
    \* @type: Str;
    hdr,          \* ha_server_state in the header of the copy log: "active", "dead"
    \* @type: Str;
    apc,          \* the applier: "working", "sleep" (done reported, the 60 seconds of la_unlock_dbname)
    \* @type: Int;
    stops,        \* stop requests so far
    \* @type: Int;
    sent,         \* rows the master committed
    \* @type: Int;
    copied,       \* rows in the copy log
    \* @type: Int;
    applied,      \* rows the applier applied
    \* @type: Bool;
    hold,         \* the receiver has a header page of its peer in hand (logwr_Gl.loghdr_pgptr): what it can flush
    \* @type: Bool;
    halfStop,     \* mutant shutdown_first: the socket is shut, the flag not yet set
    \* @type: Bool;
    falseDead,    \* ghost: the header says "dead" and was written so over an exchange the peer did not break
    \* @type: Bool;
    falseSleep    \* ghost: the applier went into the sleep of a dead source on such a header

vars == <<stop, sock, rpc, peerAlive, hdr, apc, stops, sent, copied, applied, halfStop, falseDead, falseSleep, hold>>

Init ==
    /\ stop = FALSE /\ sock = "open" /\ rpc = "wait" /\ peerAlive = TRUE /\ hdr = "active" /\ apc = "working"
    /\ stops = 0 /\ sent = 0 /\ copied = 0 /\ applied = 0 /\ halfStop = FALSE
    /\ falseDead = FALSE /\ falseSleep = FALSE /\ hold = FALSE

\* cub_master's stop of the group: the flag and the shutdown of the socket in one section of the group's mutex
StopRequest ==
    /\ rpc # "ended" /\ ~stop /\ ~halfStop /\ stops < MaxStops
    /\ stops' = stops + 1
    /\ IF Mutant = "shutdown_first"
       \* dead-ok: the two sections of `RecvStop.mutant-shutdown-first` only (`StopRequest`'s first branch, `StopFlagLate`)
       THEN /\ halfStop' = TRUE
            /\ sock' = IF sock = "open" THEN "shut" ELSE sock
            /\ UNCHANGED stop
       ELSE /\ stop' = TRUE
            /\ sock' = IF sock = "open" THEN "shut" ELSE sock
            /\ UNCHANGED halfStop
    /\ UNCHANGED <<rpc, peerAlive, hdr, apc, sent, copied, applied, falseDead, falseSleep, hold>>

\* mutant shutdown_first: the flag in a second step
StopFlagLate ==
    /\ halfStop
    \* dead-ok: the two sections of `RecvStop.mutant-shutdown-first` only (`StopRequest`'s first branch, `StopFlagLate`)
    /\ stop' = TRUE /\ halfStop' = FALSE
    /\ UNCHANGED <<sock, rpc, peerAlive, hdr, apc, stops, sent, copied, applied, falseDead, falseSleep, hold>>

\* the server of the peer dies: the receiver's socket is closed from the other side
PeerDies ==
    /\ peerAlive
    /\ peerAlive' = FALSE
    /\ sock' = IF sock = "open" THEN "lost" ELSE sock
    /\ UNCHANGED <<stop, rpc, hdr, apc, stops, sent, copied, applied, halfStop, falseDead, falseSleep, hold>>

\* the server of the peer is started again: the connection it had is gone
PeerRevives ==
    /\ ~peerAlive
    /\ peerAlive' = TRUE
    /\ UNCHANGED <<stop, sock, rpc, hdr, apc, stops, sent, copied, applied, halfStop, falseDead, falseSleep, hold>>

\* the master commits a row
MasterCommits ==
    /\ peerAlive /\ sent < MaxRows
    /\ sent' = sent + 1
    /\ UNCHANGED <<stop, sock, rpc, peerAlive, hdr, apc, stops, copied, applied, halfStop, falseDead, falseSleep, hold>>

\* logwr_get_log_pages: the peer answers with its header and pages
RecvGot ==
    /\ rpc = "wait" /\ sock = "open" /\ peerAlive
    /\ rpc' = "write" /\ hold' = TRUE
    /\ UNCHANGED <<stop, sock, peerAlive, hdr, apc, stops, sent, copied, applied, halfStop, falseDead, falseSleep>>

\* logwr_write_log_pages: the receiver writes them, the header last (logwr_flush_header_page)
RecvWrites ==
    /\ rpc = "write"
    /\ rpc' = "loop" /\ copied' = sent /\ hdr' = "active" /\ falseDead' = FALSE
    /\ UNCHANGED <<stop, sock, peerAlive, apc, stops, sent, applied, halfStop, falseSleep, hold>>

\* any other end of the receiver (an error of its own files, a page the peer no longer has): nothing is written
RecvErrors ==
    /\ Errors /\ rpc = "wait"
    /\ rpc' = "ended"
    /\ UNCHANGED <<stop, sock, peerAlive, hdr, apc, stops, sent, copied, applied, halfStop, falseDead, falseSleep, hold>>

\* the receiver's loop reads the flag between two exchanges (logwr_copy_log_file: while (!logwr_need_shutdown)):
\* told to stop, it ends with ER_HA_LW_STOPPED_BY_SIGNAL and goes into no recv
RecvSeesStop ==
    /\ rpc = "loop" /\ stop
    /\ rpc' = "ended"
    /\ UNCHANGED <<stop, sock, peerAlive, hdr, apc, stops, sent, copied, applied, halfStop, falseDead, falseSleep, hold>>

\* not told to stop, it asks its peer for the next pages and waits for the answer (logwr_get_log_pages)
RecvAsks ==
    /\ rpc = "loop" /\ ~stop
    /\ rpc' = "wait"
    /\ UNCHANGED <<stop, sock, peerAlive, hdr, apc, stops, sent, copied, applied, halfStop, falseDead, falseSleep, hold>>

\* recv returns without an answer: the socket was shut down or the peer is gone
RecvFails ==
    /\ rpc = "wait" /\ sock # "open"
    /\ rpc' = "failed"
    /\ UNCHANGED <<stop, sock, peerAlive, hdr, apc, stops, sent, copied, applied, halfStop, falseDead, falseSleep, hold>>

\* logwr_peer_lost and what follows: under a stop request the exchange says nothing about the peer; otherwise the
\* peer's server is dead, which the header of the copy log says from then on (logwr_flush_header_page), when the
\* receiver has a header page to write: one that got no pages since its connect writes nothing
RecvClassifies ==
    /\ rpc = "failed"
    /\ rpc' = "ended"
    /\ IF (stop /\ Mutant # "no_check") \/ ~hold
       THEN UNCHANGED <<hdr, falseDead>>
       ELSE hdr' = "dead" /\ falseDead' = (sock # "lost")
    /\ UNCHANGED <<stop, sock, peerAlive, apc, stops, sent, copied, applied, halfStop, falseSleep, hold>>

\* cub_master starts the group again after it ended (a stopped one by the user's start, a failed one by itself):
\* a new group, whose connect to the peer's server went through (a group that cannot connect ends and writes
\* nothing: logwr_peer_connect, ER_NET_CANT_CONNECT_SERVER)
RecvStarts ==
    /\ rpc = "ended" /\ ~halfStop /\ peerAlive
    /\ rpc' = "wait" /\ stop' = FALSE
    /\ sock' = "open" /\ hold' = FALSE
    /\ UNCHANGED <<peerAlive, hdr, apc, stops, sent, copied, applied, halfStop, falseDead, falseSleep>>

\* la_apply_log_file: a row of the copy log is applied
ApplierApplies ==
    /\ apc = "working" /\ applied < copied
    /\ applied' = applied + 1
    /\ UNCHANGED <<stop, sock, rpc, peerAlive, hdr, apc, stops, sent, copied, halfStop, falseDead, falseSleep, hold>>

\* la_change_state at the end of the log with a dead source: done, the owner record cleared, 60 seconds of sleep
ApplierSeesDead ==
    /\ apc = "working" /\ hdr = "dead" /\ applied = copied
    /\ apc' = "sleep" /\ falseSleep' = falseDead
    /\ UNCHANGED <<stop, sock, rpc, peerAlive, hdr, stops, sent, copied, applied, halfStop, falseDead, hold>>

ApplierWakes ==
    /\ apc = "sleep"
    /\ apc' = "working" /\ falseSleep' = FALSE
    /\ UNCHANGED <<stop, sock, rpc, peerAlive, hdr, stops, sent, copied, applied, halfStop, falseDead, hold>>

Next ==
    \/ StopRequest \/ StopFlagLate \/ PeerDies \/ PeerRevives \/ MasterCommits \/ RecvGot \/ RecvWrites \/ RecvAsks \/ RecvErrors \/ RecvSeesStop \/ RecvFails
    \/ RecvClassifies \/ RecvStarts \/ ApplierApplies \/ ApplierSeesDead \/ ApplierWakes
Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ stop \in BOOLEAN /\ sock \in {"open", "shut", "lost"} /\ rpc \in {"loop", "wait", "write", "failed", "ended"}
    /\ peerAlive \in BOOLEAN /\ hdr \in {"active", "dead"} /\ apc \in {"working", "sleep"}
    /\ stops \in 0..MaxStops /\ sent \in 0..MaxRows /\ copied \in 0..MaxRows /\ applied \in 0..MaxRows
    /\ halfStop \in BOOLEAN /\ falseDead \in BOOLEAN /\ falseSleep \in BOOLEAN /\ hold \in BOOLEAN

\* C1: the header of the copy log says "dead" only after an exchange the peer's server broke
DeadOnlyWhenPeerDied == ~falseDead

\* C2: the applier is in the sleep of a dead source only on such a header
ApplierSleepsOnlyOnDeath == ~falseSleep

\* what makes C1 inductive: a socket this server shut is under the flag, and a failed recv has a socket that is
\* not open
ShutUnderFlag == sock = "shut" => stop
FailedHasCause == rpc = "failed" => sock # "open"
WriteHolds == rpc = "write" => hold
GhostOnDead == falseDead => hdr = "dead"
NoHalfStop == ~halfStop
Counted == applied <= copied /\ copied <= sent

IndInv ==
    /\ TypeOK
    /\ DeadOnlyWhenPeerDied
    /\ ApplierSleepsOnlyOnDeath
    /\ ShutUnderFlag
    /\ FailedHasCause
    /\ WriteHolds
    /\ GhostOnDead
    /\ NoHalfStop
    /\ Counted

\* witnesses
NotStoppedInWait == ~(rpc = "ended" /\ stop /\ sock = "shut" /\ hdr = "active" /\ peerAlive)
NotRowAfterRestart == ~(stops >= 1 /\ ~stop /\ rpc \in {"loop", "wait"} /\ applied = MaxRows /\ apc = "working" /\ peerAlive)
NotDeadWritten == hdr # "dead"
NotApplierSleeps == apc # "sleep"
NotStopOfLostPeer == ~(rpc = "ended" /\ stop /\ ~peerAlive /\ hdr = "active")
NotActiveAfterDead == ~(hdr = "active" /\ stops = 0 /\ sent = 1 /\ copied = 1 /\ apc = "sleep")

CInit == MaxStops \in 1..3 /\ MaxRows \in 1..3 /\ Errors \in BOOLEAN /\ Mutant = "none"
=============================================================================
