------------------------------- MODULE TdeKeys -------------------------------
(* The tde utility's key file work inside the server (util_sv_tde, map ticket #667): several tools' sessions and
   one backup in the same process. The tool's process used to hold a file lock on the key file and its own
   descriptor; in the server a mutex keeps the sessions apart and each opens a descriptor of its own, because
   the volume cache (fileio_mount) would hand out the descriptor a running backup holds. MAP.md has the claims. *)
EXTENDS Naturals, FiniteSets

CONSTANTS
    \* @type: Set(Str);
    Tde,
    \* @type: Set(Int);
    Slots,
    \* @type: Str;
    Mutant

VARIABLES
    \* @type: Str;
    lock,      \* who holds util_Sv_tde_mutex, "none"
    \* @type: Set(Int);
    keys,      \* the slots of the key file that hold a key
    \* @type: Str -> Str;
    tpc,       \* a tde session: "start", "locked", "opened", "picked", "written", "done", "refused"
    \* @type: Str -> Int;
    pick,      \* the free slot the session read
    \* @type: Str -> Bool;
    shared,    \* the session works on the backup's descriptor (mutant only)
    \* @type: Str;
    bpc,       \* the backup: "idle", "mounted", "read", "done"
    \* @type: Str;
    bfd,       \* the backup's descriptor of the key file: "none", "open", "closed"
    \* @type: Bool;
    lost,      \* ghost: a key was written over another one
    \* @type: Bool;
    badRead    \* ghost: the backup read through a descriptor that was closed under it

vars == <<lock, keys, tpc, pick, shared, bpc, bfd, lost, badRead>>

Free(s) == s \in Slots /\ s \notin keys
\* tde_add_mk: the first slot without a key
FirstFree == CHOOSE s \in Slots : Free(s) /\ \A r \in Slots : Free(r) => s <= r

Init ==
    /\ lock = "none" /\ keys = {}
    /\ tpc = [t \in Tde |-> "start"]
    /\ pick = [t \in Tde |-> 0]
    /\ shared = [t \in Tde |-> FALSE]
    /\ bpc = "idle" /\ bfd = "none" /\ lost = FALSE /\ badRead = FALSE

\* pthread_mutex_trylock: a second utility is refused (ER_IO_MOUNT_LOCKED), it does not wait
TryLock(t) ==
    /\ tpc[t] = "start"
    /\ IF Mutant = "no_mutex"
       \* dead-ok: `no_mutex` branch of `TryLock`: `mutant-no-mutex` only
       THEN tpc' = [tpc EXCEPT ![t] = "locked"] /\ UNCHANGED lock
       ELSE IF lock = "none"
            THEN lock' = t /\ tpc' = [tpc EXCEPT ![t] = "locked"]
            ELSE tpc' = [tpc EXCEPT ![t] = "refused"] /\ UNCHANGED lock
    /\ UNCHANGED <<keys, pick, shared, bpc, bfd, lost, badRead>>

\* fileio_open: a descriptor of the session's own
Open(t) ==
    /\ tpc[t] = "locked"
    /\ shared' = [shared EXCEPT ![t] = (Mutant = "volume_cache" /\ bfd = "open")]
    /\ tpc' = [tpc EXCEPT ![t] = "opened"]
    /\ UNCHANGED <<lock, keys, pick, bpc, bfd, lost, badRead>>

\* tde_add_mk reads the file for a free slot ...
Pick(t) ==
    /\ tpc[t] = "opened"
    /\ \E s \in Slots : Free(s)
    /\ pick' = [pick EXCEPT ![t] = FirstFree]
    /\ tpc' = [tpc EXCEPT ![t] = "picked"]
    /\ UNCHANGED <<lock, keys, shared, bpc, bfd, lost, badRead>>

\* ... and writes the key into it
Write(t) ==
    /\ tpc[t] = "picked"
    /\ lost' = (lost \/ pick[t] \in keys)
    /\ keys' = keys \cup {pick[t]}
    /\ tpc' = [tpc EXCEPT ![t] = "written"]
    /\ UNCHANGED <<lock, pick, shared, bpc, bfd, badRead>>

\* fileio_close, pthread_mutex_unlock
Close(t) ==
    /\ tpc[t] = "written"
    /\ bfd' = IF shared[t] /\ bfd = "open" THEN "closed" ELSE bfd
    /\ lock' = IF lock = t THEN "none" ELSE lock
    /\ tpc' = [tpc EXCEPT ![t] = "done"]
    /\ UNCHANGED <<keys, pick, shared, bpc, lost, badRead>>

\* logpb_backup: fileio_mount of the key file, the copy, fileio_dismount
BackupMount ==
    /\ bpc = "idle" /\ bpc' = "mounted" /\ bfd' = "open"
    /\ UNCHANGED <<lock, keys, tpc, pick, shared, lost, badRead>>
BackupRead ==
    /\ bpc = "mounted" /\ bpc' = "read"
    /\ badRead' = (badRead \/ bfd = "closed")
    /\ UNCHANGED <<lock, keys, tpc, pick, shared, bfd, lost>>
BackupDismount ==
    /\ bpc = "read" /\ bpc' = "done" /\ bfd' = "none"
    /\ UNCHANGED <<lock, keys, tpc, pick, shared, lost, badRead>>

Terminated ==
    /\ bpc = "done" /\ \A t \in Tde : tpc[t] \in {"done", "refused"}
    /\ UNCHANGED vars

Next ==
    \/ BackupMount \/ BackupRead \/ BackupDismount \/ Terminated
    \/ \E t \in Tde : TryLock(t) \/ Open(t) \/ Pick(t) \/ Write(t) \/ Close(t)

Spec == Init /\ [][Next]_vars

-------------------------------------------------------------------------------
InCritical(t) == tpc[t] \in {"locked", "opened", "picked", "written"}

TypeOK ==
    /\ lock \in Tde \cup {"none"}
    /\ keys \in SUBSET Slots
    /\ tpc \in [Tde -> {"start", "locked", "opened", "picked", "written", "done", "refused"}]
    /\ pick \in [Tde -> Slots \cup {0}]
    /\ shared \in [Tde -> BOOLEAN]
    /\ bpc \in {"idle", "mounted", "read", "done"}
    /\ bfd \in {"none", "open", "closed"}
    /\ lost \in BOOLEAN
    /\ badRead \in BOOLEAN

\* K1: every key a utility generated is in a slot of its own
NoLostKey == ~lost
\* K2: a tde utility never closes the descriptor a backup reads the key file through
BackupReadsOpen == ~badRead

\* well-formedness the inductive check needs
LockShape ==
    /\ \A t \in Tde : InCritical(t) <=> lock = t
    /\ \A t \in Tde : tpc[t] = "picked" => (pick[t] \in Slots /\ pick[t] \notin keys)
    /\ \A t \in Tde : ~shared[t]
    /\ bfd # "closed"
    /\ (bpc \in {"mounted", "read"}) <=> (bfd = "open")

IndInv ==
    /\ TypeOK
    /\ NoLostKey
    /\ BackupReadsOpen
    /\ LockShape

\* witnesses
NotRefused == \A t \in Tde : tpc[t] # "refused"
NotAllDone == ~(\A t \in Tde : tpc[t] = "done")
NotDuringBackup == ~(bpc = "mounted" /\ \E t \in Tde : tpc[t] = "written")

\* @type: () => Bool;
CInit == Tde = {"t1", "t2"} /\ Slots = {1, 2, 3} /\ Mutant = "none"
===============================================================================
