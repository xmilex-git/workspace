----------------------------- MODULE RemoteChannel -----------------------------
(* Map ticket #682: what the first frame of a remote adoption channel may do (ADR 0083 decision 47). A tool's
   session runs a request and holds a connection seat; a second connection from the tool's host arrives through
   cub_master as a channel, and its first frame decides: DIRECT_CONNECT (a new session, which needs a seat),
   CANCEL (handle_cancel: no seat), a broker's op (not taken), or nothing within the time limit. A design model;
   MAP.md has the claims.

   Constants:
     Seats   connection seats of the tool's client type; the running session holds one
     Mutant  "none"
             | "cancel_takes_seat"  a cancel connection takes a seat like a session
             | "broker_ops"         a remote channel takes the ops of a broker's channel
             | "seat_before_frame"  the seat is taken when the descriptor arrives, before the first frame
             | "cancel_by_token"    a cancel that carries no session id is taken (the session's protocol does
                                    not require one), as on the local socket where a broker checked the peer *)
EXTENDS Naturals

CONSTANTS
    \* @type: Int;
    Seats,
    \* @type: Str;
    Mutant

VARIABLES
    \* @type: Int;
    free,       \* seats nobody holds
    \* @type: Bool;
    exec,       \* the session runs a request
    \* @type: Bool;
    interrupted,\* the request's transaction was interrupted
    \* @type: Str;
    frame,      \* "wait" | "connect" | "cancel" | "tokencancel" | "broker" | "timeout": the channel's first frame
                \* ("tokencancel": a CANCEL that names the session by its token alone)
    \* @type: Bool;
    chSeat,     \* the channel's connection holds a seat
    \* @type: Str;
    outcome,    \* "pending" | "session" | "cancelled" | "exceeded" | "closed" | "broker_op"
    \* @type: Bool;
    hit         \* ghost: a cancel reached the request while it ran

vars == <<free, exec, interrupted, frame, chSeat, outcome, hit>>

TypeOK ==
    /\ free \in 0..Seats
    /\ exec \in BOOLEAN /\ interrupted \in BOOLEAN /\ chSeat \in BOOLEAN /\ hit \in BOOLEAN
    /\ frame \in {"wait", "connect", "cancel", "tokencancel", "broker", "timeout"}
    /\ outcome \in {"pending", "session", "cancelled", "exceeded", "closed", "broker_op"}

Init ==
    /\ free = Seats - 1
    /\ exec = TRUE
    /\ interrupted = FALSE
    /\ frame = "wait"
    /\ chSeat = FALSE
    /\ outcome = "pending"
    /\ hit = FALSE

\* mutant only: the seat is taken with the descriptor
EarlySeat ==
    /\ Mutant = "seat_before_frame"
    /\ frame = "wait" /\ ~chSeat /\ free > 0
    \* dead-ok: `EarlySeat`: `RemoteChannel.mutant-seat-before-frame` only
    /\ chSeat' = TRUE /\ free' = free - 1
    /\ UNCHANGED <<exec, interrupted, frame, outcome, hit>>

\* the first frame arrives, or the time limit passes
Frame(k) ==
    /\ frame = "wait"
    /\ frame' = k
    /\ UNCHANGED <<free, exec, interrupted, chSeat, outcome, hit>>

\* handle_direct_connect: the seat, then the session
Connect ==
    /\ frame = "connect" /\ outcome = "pending"
    \* dead-ok: `Connect` with the seat already held: `RemoteChannel.mutant-seat-before-frame` only
    /\ IF chSeat THEN outcome' = "session" /\ UNCHANGED <<free, chSeat>>
       ELSE IF free > 0 THEN outcome' = "session" /\ free' = free - 1 /\ chSeat' = TRUE
       ELSE outcome' = "exceeded" /\ UNCHANGED <<free, chSeat>>
    /\ UNCHANGED <<exec, interrupted, frame, hit>>

\* handle_cancel under the session's binding mutex: the interrupt is set only while a request runs
Cancel ==
    /\ frame = "cancel" /\ outcome = "pending"
    /\ IF Mutant = "cancel_takes_seat" /\ ~chSeat /\ free = 0
       \* dead-ok: the branch of `RemoteChannel.mutant-cancel-takes-seat` only
       THEN outcome' = "exceeded" /\ UNCHANGED <<interrupted, hit>>
       ELSE outcome' = "cancelled" /\ interrupted' = (interrupted \/ exec) /\ hit' = (hit \/ exec)
    /\ UNCHANGED <<free, exec, frame, chSeat>>

\* a cancel without the session id: anyone who saw the session's token (a thread id) could send it
TokenCancel ==
    /\ frame = "tokencancel" /\ outcome = "pending"
    /\ IF Mutant = "cancel_by_token"
       \* dead-ok: the branch of `RemoteChannel.mutant-cancel-by-token` only
       THEN outcome' = "cancelled" /\ interrupted' = (interrupted \/ exec) /\ hit' = (hit \/ exec)
       ELSE outcome' = "closed" /\ UNCHANGED <<interrupted, hit>>
    /\ UNCHANGED <<free, exec, frame, chSeat>>

\* an op of a broker's channel (HELLO, HANDOFF, RESYNC, YIELD_TRY, RESET, SESSION_CONFIG ...)
Broker ==
    /\ frame = "broker" /\ outcome = "pending"
    /\ outcome' = IF Mutant = "broker_ops" THEN "broker_op" ELSE "closed"
    /\ free' = IF chSeat THEN free + 1 ELSE free
    /\ chSeat' = FALSE
    /\ UNCHANGED <<exec, interrupted, frame, hit>>

Timeout ==
    /\ frame = "timeout" /\ outcome = "pending"
    /\ outcome' = "closed"
    /\ free' = IF chSeat THEN free + 1 ELSE free
    /\ chSeat' = FALSE
    /\ UNCHANGED <<exec, interrupted, frame, hit>>

\* the session's request ends (registry_request_end clears the interrupt)
RequestEnd ==
    /\ exec
    /\ exec' = FALSE
    /\ interrupted' = FALSE
    /\ UNCHANGED <<free, frame, chSeat, outcome, hit>>

Next ==
    \/ EarlySeat
    \/ (\E k \in {"connect", "cancel", "tokencancel", "broker", "timeout"} : Frame(k))
    \/ Connect \/ Cancel \/ TokenCancel \/ Broker \/ Timeout \/ RequestEnd
Spec == Init /\ [][Next]_vars

\* R1 (ADR 0083 decision 8): a cancel is answered whatever the seats are
CancelNeedsNoSeat == frame = "cancel" => outcome # "exceeded"
\* R2: a remote channel runs no op of a broker's channel
NoBrokerOp == outcome # "broker_op"
\* R3: a connection holds a seat only after its DIRECT_CONNECT frame
NoSeatBeforeFrame == chSeat => frame = "connect"
\* R4: from another host only a cancel that carries the session's id interrupts it
CancelNeedsSessionId == frame = "tokencancel" => ~hit /\ outcome # "cancelled"
\* R1 (B5 C1): no interrupt is left on a session that runs nothing
IdleNotInterrupted == interrupted => exec

IndInv ==
    /\ TypeOK
    /\ CancelNeedsNoSeat
    /\ NoBrokerOp
    /\ NoSeatBeforeFrame
    /\ IdleNotInterrupted
    /\ CancelNeedsSessionId
    /\ (hit => frame = "cancel")
    /\ (outcome = "session" => chSeat)
    /\ (outcome \in {"cancelled", "exceeded", "closed"} => ~chSeat)
    /\ (outcome # "pending" => frame # "wait")
    /\ (frame \in {"wait", "cancel", "tokencancel", "broker", "timeout"} => ~chSeat)
    /\ free + (IF chSeat THEN 1 ELSE 0) = Seats - 1

\* witnesses
NotCancelHitFullSeats == ~(hit /\ free = 0)
NotSecondSession == outcome # "session"
NotExceeded == outcome # "exceeded"

CInit == Seats \in 1..3 /\ Mutant = "none"
================================================================================
