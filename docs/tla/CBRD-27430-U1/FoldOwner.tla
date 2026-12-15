------------------------------ MODULE FoldOwner ------------------------------
(* Who owns the server's flashback session (log_extract_owner_*, flashback.c) when the owner can be the session
   of a thin command tool, whose connection entry has no socket (map ticket #667, CBRD-27430 U1).
   SockA and SockB are client connections on two socket numbers (a number is reused by a later connection),
   Sess are sessions of thin command tools. MAP.md has the claims and the refinement map. *)
EXTENDS Naturals, FiniteSets

CONSTANTS
    \* @type: Set(Str);
    SockA,
    \* @type: Set(Str);
    SockB,
    \* @type: Set(Str);
    Sess,
    \* @type: Str;
    Mutant

VARIABLES
    \* @type: Str -> Str;
    st,       \* a connection entry: "new", "open", "closed"
    \* @type: Str -> Str;
    pc,       \* where the connection's request thread is
    \* @type: Str;
    ownerFd,  \* the owner's socket number: "none" for no socket
    \* @type: Str;
    ownerId,  \* the owner's client id: "none" for no session
    \* @type: Bool;
    busy,     \* one of the owner's requests is being served
    \* @type: Str;
    range,    \* ghost: whose range the session state holds, "none" when cleared
    \* @type: Set(Str);
    holds,    \* ghost: the connections whose client was given a summary and has not finished
    \* @type: Set(Str);
    done      \* ghost: the connections that read their log infos to the end

vars == <<st, pc, ownerFd, ownerId, busy, range, holds, done>>

Sock == SockA \cup SockB
Conn == Sock \cup Sess

\* the socket number of a connection entry right now: a session has none, a closed entry has none
FdOf(c) == IF c \in Sess \/ st[c] # "open" THEN "none" ELSE IF c \in SockA THEN "fdA" ELSE "fdB"

\* log_extract_owner_is_owner_locked
IsOwner(c) ==
    /\ IF Mutant = "old_is_owner" THEN ownerFd # "none" ELSE ownerId # "none"
    /\ FdOf(c) = ownerFd
    /\ c = ownerId

\* log_extract_owner_is_alive
Alive ==
    IF Mutant = "old_is_alive"
    THEN ownerFd # "none" /\ \E c \in Sock : st[c] = "open" /\ FdOf(c) = ownerFd /\ c = ownerId
    ELSE /\ ownerId # "none"
         /\ \/ ownerFd = "none"
            \/ \E c \in Sock : st[c] = "open" /\ FdOf(c) = ownerFd /\ c = ownerId

\* flashback_reset_if_owner
ResetIfOwner(c) ==
    IF IsOwner(c)
    THEN ownerFd' = "none" /\ ownerId' = "none" /\ busy' = FALSE /\ range' = "none"
    ELSE UNCHANGED <<ownerFd, ownerId, busy, range>>

Init ==
    /\ st = [c \in Conn |-> "new"]
    /\ pc = [c \in Conn |-> "idle"]
    /\ ownerFd = "none" /\ ownerId = "none" /\ busy = FALSE /\ range = "none"
    /\ holds = {} /\ done = {}

\* a client connects: its socket number is free
SockOpen(c) ==
    /\ c \in Sock /\ st[c] = "new"
    /\ \A d \in Sock : (d \in SockA <=> c \in SockA) => st[d] # "open"
    /\ st' = [st EXCEPT ![c] = "open"]
    /\ UNCHANGED <<pc, ownerFd, ownerId, busy, range, holds, done>>

\* css_shutdown_conn: the socket number and the status go together, whatever the connection's request is doing
SockClose(c) ==
    /\ c \in Sock /\ st[c] = "open"
    /\ st' = [st EXCEPT ![c] = "closed"]
    /\ holds' = holds \ {c}
    /\ UNCHANGED <<pc, ownerFd, ownerId, busy, range, done>>

SessOpen(c) ==
    /\ c \in Sess /\ st[c] = "new"
    /\ st' = [st EXCEPT ![c] = "open"]
    /\ UNCHANGED <<pc, ownerFd, ownerId, busy, range, holds, done>>

\* the session's thread, between two requests: util_server_session_end
SessEndReset(c) ==
    /\ c \in Sess /\ st[c] = "open" /\ pc[c] = "idle"
    /\ IF Mutant = "no_reset_at_session_end"
       \* dead-ok: the branch of `mutant-no-reset-at-session-end` only
       THEN UNCHANGED <<ownerFd, ownerId, busy, range>>
       ELSE ResetIfOwner(c)
    /\ pc' = [pc EXCEPT ![c] = "ending"]
    /\ holds' = holds \ {c}
    /\ UNCHANGED <<st, done>>

\* css_free_conn of the session's entry
SessEndFree(c) ==
    /\ c \in Sess /\ pc[c] = "ending"
    /\ st' = [st EXCEPT ![c] = "closed"]
    /\ pc' = [pc EXCEPT ![c] = "idle"]
    /\ UNCHANGED <<ownerFd, ownerId, busy, range, holds, done>>

\* GET_SUMMARY: log_extract_owner_claim without takeover
SumClaim(c) ==
    /\ pc[c] = "idle" /\ st[c] = "open"
    /\ IF Alive
       THEN /\ UNCHANGED <<ownerFd, ownerId, busy>>      \* ER_FLASHBACK_DUPLICATED_REQUEST, the session is left
            /\ pc' = pc
       ELSE /\ ownerFd' = FdOf(c) /\ ownerId' = c /\ busy' = TRUE
            /\ pc' = [pc EXCEPT ![c] = "sum_clear"]
    /\ UNCHANGED <<st, range, holds, done>>

\* the same claim by a request whose client connection closed under it
SumClaimClosed(c) ==
    /\ c \in Sock /\ pc[c] = "claiming" /\ st[c] = "closed"
    /\ IF Alive
       THEN /\ UNCHANGED <<ownerFd, ownerId, busy>>
            /\ pc' = [pc EXCEPT ![c] = "idle"]
       ELSE /\ IF Mutant = "no_closed_check_at_claim"
               \* dead-ok: the branch of `mutant-no-closed-check-at-claim` only
               THEN ownerFd' = "none" /\ ownerId' = c /\ busy' = TRUE
               ELSE ownerFd' = "none" /\ ownerId' = "none" /\ busy' = FALSE
            /\ pc' = [pc EXCEPT ![c] = "sum_clear"]
    /\ UNCHANGED <<st, range, holds, done>>

\* a request that was received but has not reached the claim yet (the connection may close meanwhile)
SumReceive(c) ==
    /\ c \in Sock /\ pc[c] = "idle" /\ st[c] = "open"
    /\ pc' = [pc EXCEPT ![c] = "claiming"]
    /\ UNCHANGED <<st, ownerFd, ownerId, busy, range, holds, done>>

SumClaimLate(c) ==
    /\ c \in Sock /\ pc[c] = "claiming" /\ st[c] = "open"
    /\ IF Alive
       THEN /\ UNCHANGED <<ownerFd, ownerId, busy>>
            /\ pc' = [pc EXCEPT ![c] = "idle"]
       ELSE /\ ownerFd' = FdOf(c) /\ ownerId' = c /\ busy' = TRUE
            /\ pc' = [pc EXCEPT ![c] = "sum_clear"]
    /\ UNCHANGED <<st, range, holds, done>>

\* flashback_initialize, second lock section: the new owner forgets the old session's state
SumClear(c) ==
    /\ pc[c] = "sum_clear"
    /\ range' = IF IsOwner(c) THEN "none" ELSE range
    /\ pc' = [pc EXCEPT ![c] = "sum_range"]
    /\ UNCHANGED <<st, ownerFd, ownerId, busy, holds, done>>

\* flashback_set_session_range, flashback_set_min_log_pageid_to_keep
SumRange(c) ==
    /\ pc[c] = "sum_range"
    /\ range' = IF IsOwner(c) THEN c ELSE range
    /\ pc' = [pc EXCEPT ![c] = "sum_end"]
    /\ UNCHANGED <<st, ownerFd, ownerId, busy, holds, done>>

\* an error before the summary is made (a class, the time, memory): the session is dropped
SumFail(c) ==
    /\ pc[c] \in {"sum_range", "sum_end"}
    /\ ResetIfOwner(c)
    /\ pc' = [pc EXCEPT ![c] = "idle"]
    /\ UNCHANGED <<st, holds, done>>

\* flashback_end_request, then the summary reaches the client
SumEnd(c) ==
    /\ pc[c] = "sum_end"
    /\ busy' = IF IsOwner(c) THEN FALSE ELSE busy
    /\ holds' = IF st[c] = "open" THEN holds \cup {c} ELSE holds
    /\ pc' = [pc EXCEPT ![c] = "idle"]
    /\ UNCHANGED <<st, ownerFd, ownerId, range, done>>

\* GET_LOGINFO: log_extract_owner_begin_request
LogBegin(c) ==
    /\ pc[c] = "idle" /\ st[c] = "open"
    /\ IF IsOwner(c) /\ ~busy
       THEN busy' = TRUE /\ pc' = [pc EXCEPT ![c] = "log"]
       ELSE UNCHANGED <<busy, pc>>                       \* refused, the session is left as it is
    /\ UNCHANGED <<st, ownerFd, ownerId, range, holds, done>>

\* the log infos are not finished: flashback_set_issued_lsa, flashback_end_request
LogMore(c) ==
    /\ pc[c] = "log"
    /\ busy' = IF IsOwner(c) THEN FALSE ELSE busy
    /\ pc' = [pc EXCEPT ![c] = "idle"]
    /\ UNCHANGED <<st, ownerFd, ownerId, range, holds, done>>

\* the last log infos, or an error: flashback_reset_if_owner
LogFinish(c) ==
    /\ pc[c] = "log"
    /\ ResetIfOwner(c)
    /\ holds' = holds \ {c}
    /\ done' = IF st[c] = "open" THEN done \cup {c} ELSE done
    /\ pc' = [pc EXCEPT ![c] = "idle"]
    /\ UNCHANGED st

\* every connection is gone: nothing more happens
Terminated == (\A c \in Conn : st[c] = "closed" /\ pc[c] = "idle") /\ UNCHANGED vars

Next ==
    \/ Terminated
    \/ \E c \in Conn :
          \/ SockOpen(c) \/ SockClose(c) \/ SessOpen(c) \/ SessEndReset(c) \/ SessEndFree(c)
          \/ SumClaim(c) \/ SumReceive(c) \/ SumClaimLate(c) \/ SumClaimClosed(c)
          \/ SumClear(c) \/ SumRange(c) \/ SumFail(c) \/ SumEnd(c)
          \/ LogBegin(c) \/ LogMore(c) \/ LogFinish(c)

Spec == Init /\ [][Next]_vars

-------------------------------------------------------------------------------
PcValues == {"idle", "claiming", "sum_clear", "sum_range", "sum_end", "log", "ending"}

TypeOK ==
    /\ st \in [Conn -> {"new", "open", "closed"}]
    /\ pc \in [Conn -> PcValues]
    /\ ownerFd \in {"none", "fdA", "fdB"}
    /\ ownerId \in Conn \cup {"none"}
    /\ busy \in BOOLEAN
    /\ range \in Conn \cup {"none"}
    /\ holds \in SUBSET Conn
    /\ done \in SUBSET Conn

\* C1: two live connections never both have a flashback session
OneSession == \A c \in holds : \A d \in holds : (st[c] = "open" /\ st[d] = "open") => c = d

\* C2: an owner without a socket is the session of a tool that has not ended
NoOrphanOwner == (ownerId # "none" /\ ownerFd = "none") => (ownerId \in Sess /\ st[ownerId] = "open")

\* C3: the connection that was given the summary owns the session until it finishes
HolderOwns == \A c \in holds : st[c] = "open" => IsOwner(c)

\* well-formedness the inductive check needs
OwnerShape ==
    /\ (ownerId = "none") => (ownerFd = "none" /\ ~busy)
    /\ (ownerFd = "fdA") => ownerId \in SockA
    /\ (ownerFd = "fdB") => ownerId \in SockB
PcShape ==
    /\ \A c \in Sess : pc[c] # "claiming"
    /\ \A c \in Sock : pc[c] # "ending"
    /\ \A c \in Conn : st[c] = "new" => pc[c] = "idle"
    /\ \A c \in Sess : (st[c] = "closed" => pc[c] = "idle") /\ (pc[c] # "idle" => st[c] = "open")
    /\ \A c \in holds : st[c] = "open" /\ pc[c] \in {"idle", "log", "claiming"}
    /\ \A c \in Sess : pc[c] \in {"sum_clear", "sum_range", "sum_end", "log"} => ownerId = c
    /\ \A c \in Sess : pc[c] = "ending" => ownerId # c
    /\ \A c \in SockA : \A d \in SockA : (st[c] = "open" /\ st[d] = "open") => c = d
    /\ \A c \in SockB : \A d \in SockB : (st[c] = "open" /\ st[d] = "open") => c = d
    /\ \A c \in Sock : (st[c] = "open" /\ pc[c] \in {"sum_clear", "sum_range", "sum_end", "log"})
                          => (ownerId = c /\ ownerFd = FdOf(c))
    /\ \A c \in Sock : (ownerId = c /\ st[c] = "closed") => ownerFd # "none"

IndInv ==
    /\ TypeOK
    /\ OneSession
    /\ NoOrphanOwner
    /\ HolderOwns
    /\ OwnerShape
    /\ PcShape

\* witnesses
NotSessDone == done \cap Sess = {}
NotRefused == ~(\E c \in Conn : pc[c] = "idle" /\ st[c] = "open" /\ Alive /\ ownerId # c /\ ownerId \in Sess)
NotRecoveredAfterDeath ==
    ~(\E c \in Sock, d \in Conn : c # d /\ st[c] = "closed" /\ pc[c] = "idle" /\ ownerId = d /\ d \in holds)

\* @type: () => Bool;
CInit ==
    /\ SockA = {"a1", "a2"} /\ SockB = {"b1"} /\ Sess = {"s1", "s2"} /\ Mutant = "none"
===============================================================================
