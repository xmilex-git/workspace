----------------------------- MODULE CopyLogFd ------------------------------
(* The descriptors of the copy logs once the log receivers are threads of the cub_server (map ticket #669,
   ADR 0083 decision 40). copylogdb mounts its copy log as a volume numbered like an active log
   (log_writer.c: fileio_mount, fileio_format with LOG_DBLOG_ACTIVE_VOLID), which in its own process is the only
   volume of that number. In the server the volume cache already holds the server's own active log under that
   number, and a system volume is looked up by number in a list (file_io.c fileio_cache,
   fileio_get_volume_descriptor). A design model. MAP.md has the claims. *)
EXTENDS Naturals, FiniteSets

CONSTANTS
    \* @type: Set(Str);
    Peers,
    \* @type: Str;
    Mutant

VARIABLES
    \* @type: Set(Str);
    cached,   \* whose log is in the volume cache under the active log's number: "own", or a peer (its copy log)
    \* @type: Set(Str);
    open,     \* the receivers that have their copy log open
    \* @type: Bool;
    wrong     \* ghost: a lookup of the active log by number was given a copy log's descriptor

vars == <<cached, open, wrong>>

Init == cached = {"own"} /\ open = {} /\ wrong = FALSE

\* logwr_initialize: the receiver opens its copy log
ReceiverOpen(p) ==
    /\ p \notin open
    /\ open' = open \cup {p}
    /\ cached' = IF Mutant = "volume_cache" THEN cached \cup {p} ELSE cached      \* fileio_mount caches it
    /\ UNCHANGED wrong

\* logwr_finalize, or the group ends
ReceiverClose(p) ==
    /\ p \in open
    /\ open' = open \ {p}
    /\ cached' = cached \ {p}
    /\ UNCHANGED wrong

\* the server looks its active log up by number (fileio_get_volume_descriptor, fileio_get_volume_label, the
\* walk of fileio_synchronize_all): any entry of that number may answer
ServerLookup ==
    /\ \E e \in cached : wrong' = (wrong \/ e # "own")
    /\ UNCHANGED <<cached, open>>

Next == (\E p \in Peers : ReceiverOpen(p) \/ ReceiverClose(p)) \/ ServerLookup
Spec == Init /\ [][Next]_vars

TypeOK == cached \in SUBSET (Peers \cup {"own"}) /\ open \in SUBSET Peers /\ wrong \in BOOLEAN

\* F1: the server's lookup of its own active log is never answered with a copy log
OwnLogOnly == ~wrong

IndInv == TypeOK /\ OwnLogOnly /\ cached = {"own"}

NotBothOpen == open # Peers
CInit == Peers = {"p1", "p2"} /\ Mutant = "none"
=============================================================================
