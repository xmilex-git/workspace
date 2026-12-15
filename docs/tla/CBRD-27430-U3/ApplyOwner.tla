----------------------------- MODULE ApplyOwner -----------------------------
(* Which log applier may apply to the database (la_lock_dbname, fileio_lock_la_dbname) once the appliers of
   the peers are thread groups of one cub_server (map ticket #669, ADR 0083 decision 40). The owner record is
   the content of $CUBRID/var/APPLYLOGDB/<db> (the owner's copy-log path); the processes excluded each other
   between the check of the record and its write by an fcntl lock on that file, which does not exclude two
   threads of one process. A design model. MAP.md has the claims. *)
EXTENDS Naturals, FiniteSets

CONSTANTS
    \* @type: Set(Str);
    Peers,
    \* @type: Int;
    MaxEnd,
    \* @type: Str;
    Mutant

VARIABLES
    \* @type: Str;
    rec,     \* the owner record in the lock file: a peer, or "none"; it outlives the group and the server
    \* @type: Str -> Str;
    pc,      \* an applier: "off", "idle", "check", "write", "hold", "clear", "release"
    \* @type: Str;
    mtx,     \* the server's mutex around the record: a peer, or "free"
    \* @type: Int;
    nEnd,
    \* @type: Bool;
    stolen,  \* ghost: an applier wrote itself over another peer's record
    \* @type: Set(Str);
    ev

vars == <<rec, pc, mtx, nEnd, stolen, ev>>

Holds(p) == pc[p] \in {"hold", "clear", "release"}       \* la_Info.db_lockf_vdes != NULL_VOLDES

Init ==
    /\ rec = "none" /\ pc = [p \in Peers |-> "off"] /\ mtx = "free" /\ nEnd = 0 /\ stolen = FALSE /\ ev = {}

\* the group starts (HaGroup's ServerRecv of a start)
Start(p) ==
    /\ pc[p] = "off" /\ pc' = [pc EXCEPT ![p] = "idle"]
    /\ UNCHANGED <<rec, mtx, nEnd, stolen, ev>>

\* la_lock_dbname before a committed transaction is applied: enter the section
LockEnter(p) ==
    /\ pc[p] = "idle"
    \* dead-ok: the branch of `ApplyOwner.mutant-no-mutex` only
    /\ IF Mutant = "no_mutex" THEN UNCHANGED mtx ELSE mtx = "free" /\ mtx' = p
    /\ pc' = [pc EXCEPT ![p] = "check"]
    /\ UNCHANGED <<rec, nEnd, stolen, ev>>

\* fileio_lock_la_dbname: read the record; another peer's record refuses (the caller sleeps and tries again)
LockCheck(p) ==
    /\ pc[p] = "check"
    /\ IF rec \in {"none", p} \/ Mutant = "no_owner_check"
       THEN pc' = [pc EXCEPT ![p] = "write"] /\ UNCHANGED <<mtx, ev>>
       ELSE /\ pc' = [pc EXCEPT ![p] = "idle"]
            /\ mtx' = IF mtx = p THEN "free" ELSE mtx
            /\ ev' = ev \cup {"refused"}
    /\ UNCHANGED <<rec, nEnd, stolen>>

\* fileio_lock_la_dbname: write the record; the applier holds the database from here
LockWrite(p) ==
    /\ pc[p] = "write"
    /\ stolen' = (stolen \/ rec \notin {"none", p})
    /\ rec' = p
    /\ mtx' = IF mtx = p THEN "free" ELSE mtx
    /\ pc' = [pc EXCEPT ![p] = "hold"]
    /\ ev' = ev \cup (IF nEnd > 0 /\ rec = p THEN {"retaken"} ELSE {}) \cup (IF "cleared" \in ev THEN {"handover"} ELSE {})
    /\ UNCHANGED nEnd

\* la_unlock_dbname (clear_owner): the peer is not active any more and its log is applied
UnlockEnter(p) ==
    /\ pc[p] = "hold"
    \* dead-ok: the branch of `ApplyOwner.mutant-no-mutex` only
    /\ IF Mutant = "no_mutex" THEN UNCHANGED mtx ELSE mtx = "free" /\ mtx' = p
    /\ pc' = [pc EXCEPT ![p] = "clear"]
    /\ UNCHANGED <<rec, nEnd, stolen, ev>>

UnlockClear(p) ==
    /\ pc[p] = "clear"
    /\ rec' = "none"
    /\ pc' = [pc EXCEPT ![p] = "release"]
    /\ ev' = ev \cup {"cleared"}
    /\ UNCHANGED <<mtx, nEnd, stolen>>

UnlockRelease(p) ==
    /\ pc[p] = "release"
    /\ mtx' = IF mtx = p THEN "free" ELSE mtx
    /\ pc' = [pc EXCEPT ![p] = "idle"]
    /\ UNCHANGED <<rec, nEnd, stolen, ev>>

\* the group ends (an error, a stop, the memory limit) outside the sections: the record stays, as it did when
\* the process died
GroupEnd(p) ==
    /\ pc[p] \in {"idle", "hold"} /\ nEnd < MaxEnd
    /\ pc' = [pc EXCEPT ![p] = "off"]
    /\ nEnd' = nEnd + 1
    /\ UNCHANGED <<rec, mtx, stolen, ev>>

\* the server dies at any step: the record is whatever the file holds
ServerCrash ==
    /\ nEnd < MaxEnd
    /\ pc' = [p \in Peers |-> "off"] /\ mtx' = "free"
    /\ nEnd' = nEnd + 1
    /\ UNCHANGED <<rec, stolen, ev>>

Next ==
    \/ \E p \in Peers : Start(p) \/ LockEnter(p) \/ LockCheck(p) \/ LockWrite(p)
                        \/ UnlockEnter(p) \/ UnlockClear(p) \/ UnlockRelease(p) \/ GroupEnd(p)
    \/ ServerCrash

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ rec \in Peers \cup {"none"}
    /\ pc \in [Peers -> {"off", "idle", "check", "write", "hold", "clear", "release"}]
    /\ mtx \in Peers \cup {"free"}
    /\ nEnd \in 0..MaxEnd /\ stolen \in BOOLEAN
    /\ ev \in SUBSET {"refused", "cleared", "handover", "retaken"}

\* A1: two appliers never hold the database at once
OneHolder == Cardinality({p \in Peers : Holds(p)}) <= 1
\* A2: an applier never takes the database while the record names another peer
NoSteal == ~stolen

MutexShape == \A p \in Peers : (mtx = p) => pc[p] \in {"check", "write", "clear", "release"}
HolderIsRecord == \A p \in Peers : pc[p] = "hold" => rec = p

IndInv ==
    /\ TypeOK
    /\ OneHolder
    /\ NoSteal
    /\ MutexShape
    /\ HolderIsRecord
    /\ \A p \in Peers : pc[p] \in {"check", "write", "clear", "release"} => mtx = p
    /\ \A p \in Peers : pc[p] = "write" => rec \in {"none", p}
    /\ \A p \in Peers : pc[p] = "clear" => rec = p

NotHandover == "handover" \notin ev
NotRetaken == "retaken" \notin ev
NotRefused == "refused" \notin ev

CInit == Peers = {"p1", "p2"} /\ MaxEnd = 2 /\ Mutant = "none"
=============================================================================
