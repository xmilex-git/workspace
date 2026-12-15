----------------------------- MODULE ApplySlots -----------------------------
(* The server's table of log applier states (server_support.c ha_Log_applier_state,
   css_notify_ha_log_applier_state) and the promotion it gates (css_check_ha_log_applier_done: a server asked
   to become active stays to-be-active until every applier said done), once an applier is a session inside the
   server whose group cub_master starts again after it ended (map ticket #669). A design model over today's
   table code. MAP.md has the claims. *)
EXTENDS Naturals, FiniteSets

CONSTANTS
    \* @type: Set(Str);
    Peers,
    \* @type: Int;
    N,            \* the number of peers: ha_Server_num_of_hosts
    \* @type: Int;
    MaxInc,
    \* @type: Str;
    Mutant

ASSUME N = Cardinality(Peers)

VARIABLES
    \* @type: Str;
    srv,     \* "standby", "to_be_active", "active"
    \* @type: Int -> {p: Str, i: Int, st: Str};
    slot,    \* a table entry: the client (peer p, incarnation i) and its state
    \* @type: Int;
    num,     \* ha_Log_applier_state_num
    \* @type: Str -> Str;
    app,     \* the applier group of a peer: "off", "run", "ending"
    \* @type: Str -> Int;
    inc,     \* its incarnation: a new session, so a new client id
    \* @type: Str -> Str;
    last,    \* la_Info.apply_state: what the applier last told the server
    \* @type: Set({p: Str, i: Int});
    late,    \* mutant: sessions whose group was declared ended before they unregistered
    \* @type: Bool;
    badPromote

vars == <<srv, slot, num, app, inc, last, late, badPromote>>

States == {"unreg", "working", "done", "recovering"}
Free == [p |-> "none", i |-> 0, st |-> "unreg"]

Init ==
    /\ srv = "standby"
    /\ slot = [k \in 1..N |-> Free]
    /\ num = 0
    /\ app = [p \in Peers |-> "off"] /\ inc = [p \in Peers |-> 0] /\ last = [p \in Peers |-> "unreg"]
    /\ late = {} /\ badPromote = FALSE

Mine(k, p, i) == slot[k].p = p /\ slot[k].i = i

\* css_notify_ha_log_applier_state, the table part: the first entry that is this client's or unregistered,
\* else a new entry while the table has room, else the notice is dropped.
\* Fix "own_first": this client's entry is looked for before an unregistered one is taken.
Hit(k, p, i) == IF Mutant = "old_loop" THEN Mine(k, p, i) \/ slot[k].st = "unreg"
                ELSE Mine(k, p, i) \/ (slot[k].st = "unreg" /\ ~\E j \in 1..N : j <= num /\ Mine(j, p, i))
Put(p, i, s) ==
    IF \E k \in 1..N : k <= num /\ Hit(k, p, i)
    THEN LET first == CHOOSE h \in 1..N : h <= num /\ Hit(h, p, i) /\ \A j \in 1..N : (j <= num /\ Hit(j, p, i)) => h <= j
         \* dead-ok: `LateUnreg` and the `Put`/`Promote` it expands, and the mutant branch of `AppEnd`: `ApplySlots.mutant-end-before-unre...
         IN /\ slot' = [slot EXCEPT ![first] = [p |-> p, i |-> i, st |-> s]]
            /\ num' = num
    ELSE IF num < N
    \* dead-ok: `LateUnreg` and the `Put`/`Promote` it expands, and the mutant branch of `AppEnd`: `ApplySlots.mutant-end-before-unre...
    THEN /\ slot' = [slot EXCEPT ![num + 1] = [p |-> p, i |-> i, st |-> s]]
         /\ num' = num + 1
    ELSE UNCHANGED <<slot, num>>

\* @type: (Int -> {p: Str, i: Int, st: Str}) => Bool;
AllDone(t) == \A k \in 1..N : t[k].st = "done"
\* every peer has an applier session that is still registered and whose last word is done
Caught == \A p \in Peers : app[p] \in {"run", "ending"} /\ last[p] = "done"

\* css_check_ha_log_applier_done after the table changed, in the same critical section
Promote(caughtAfter) ==
    IF AllDone(slot') /\ srv = "to_be_active"
    \* dead-ok: `LateUnreg` and the `Put`/`Promote` it expands, and the mutant branch of `AppEnd`: `ApplySlots.mutant-end-before-unre...
    THEN srv' = "active" /\ badPromote' = (badPromote \/ ~caughtAfter)
    ELSE UNCHANGED <<srv, badPromote>>

AppStart(p) ==
    /\ app[p] = "off" /\ inc[p] < MaxInc
    /\ app' = [app EXCEPT ![p] = "run"]
    /\ inc' = [inc EXCEPT ![p] = @ + 1]
    /\ last' = [last EXCEPT ![p] = "unreg"]
    /\ UNCHANGED <<srv, slot, num, late, badPromote>>

\* la_change_state: boot_notify_ha_log_applier_state, then la_Info.apply_state
AppNotify(p, s) ==
    /\ app[p] = "run" /\ s \in States \ {"unreg"} /\ s # last[p]
    /\ Put(p, inc[p], s)
    /\ last' = [last EXCEPT ![p] = s]
    /\ Promote(\A q \in Peers : app[q] \in {"run", "ending"} /\ last'[q] = "done")
    /\ UNCHANGED <<app, inc, late>>

\* the group ends: its session unregisters (boot_sr.c: css_notify_ha_log_applier_state UNREGISTERED), and only
\* then the group is gone from the server's group table, so cub_master can start the next one
AppEnd(p) ==
    /\ app[p] = "run"
    /\ IF Mutant = "end_before_unreg"
       \* dead-ok: `LateUnreg` and the `Put`/`Promote` it expands, and the mutant branch of `AppEnd`: `ApplySlots.mutant-end-before-unre...
       THEN app' = [app EXCEPT ![p] = "off"] /\ late' = late \cup {[p |-> p, i |-> inc[p]]}
       ELSE app' = [app EXCEPT ![p] = "ending"] /\ UNCHANGED late
    /\ UNCHANGED <<srv, slot, num, inc, last, badPromote>>

AppUnreg(p) ==
    /\ app[p] = "ending"
    /\ Put(p, inc[p], "unreg")
    /\ app' = [app EXCEPT ![p] = "off"]
    /\ Promote(FALSE)
    /\ UNCHANGED <<inc, last, late>>

LateUnreg(c) ==
    /\ c \in late
    /\ Put(c.p, c.i, "unreg")
    \* dead-ok: `LateUnreg` and the `Put`/`Promote` it expands, and the mutant branch of `AppEnd`: `ApplySlots.mutant-end-before-unre...
    /\ late' = late \ {c}
    /\ Promote(FALSE)
    \* dead-ok: `LateUnreg` and the `Put`/`Promote` it expands, and the mutant branch of `AppEnd`: `ApplySlots.mutant-end-before-unre...
    /\ UNCHANGED <<app, inc, last>>

LateUnregAny == \E c \in late : LateUnreg(c)

\* cub_master's change-mode request: css_change_ha_server_state (ACTIVE)
ToBeActive ==
    /\ srv = "standby"
    /\ IF AllDone(slot)
       THEN srv' = "active" /\ badPromote' = (badPromote \/ ~Caught)
       ELSE srv' = "to_be_active" /\ UNCHANGED badPromote
    /\ UNCHANGED <<slot, num, app, inc, last, late>>

\* every applier used its incarnations and is off: nothing more happens
Terminated == (\A p \in Peers : app[p] = "off" /\ inc[p] = MaxInc) /\ late = {} /\ srv # "standby" /\ UNCHANGED vars

Next ==
    \/ \E p \in Peers : AppStart(p) \/ AppEnd(p) \/ AppUnreg(p) \/ \E s \in States : AppNotify(p, s)
    \/ LateUnregAny
    \/ ToBeActive
    \/ Terminated

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ srv \in {"standby", "to_be_active", "active"}
    /\ slot \in [1..N -> [p : Peers \cup {"none"}, i : 0..MaxInc, st : States]]
    /\ num \in 0..N
    /\ app \in [Peers -> {"off", "run", "ending"}]
    /\ inc \in [Peers -> 0..MaxInc]
    /\ last \in [Peers -> States]
    /\ late \in SUBSET [p : Peers, i : 1..MaxInc]
    /\ badPromote \in BOOLEAN

\* S1: the server becomes active only when every peer has a registered applier session whose last word is done
PromoteAfterApply == ~badPromote
\* S2: what a running applier last said is in the table
NoLostState ==
    \A p \in Peers : app[p] = "run" /\ last[p] # "unreg" =>
        \E k \in 1..N : k <= num /\ Mine(k, p, inc[p]) /\ slot[k].st = last[p]
\* S3: a table entry that is not unregistered is the last word of a live applier, and there is one per applier
NoStaleSlot ==
    /\ \A k \in 1..N : slot[k].st # "unreg" =>
          slot[k].p \in Peers /\ app[slot[k].p] \in {"run", "ending"} /\ slot[k].i = inc[slot[k].p]
          /\ slot[k].st = last[slot[k].p]
    /\ \A k, j \in 1..N : k # j /\ slot[k].st # "unreg" /\ slot[j].st # "unreg" => slot[k].p # slot[j].p

SlotRange == \A k \in 1..N : k > num => slot[k] = Free
NoLate == Mutant = "none" => late = {}
UniqueClient ==
    \A k, j \in 1..N : (k # j /\ slot[k].p # "none") => ~(slot[k].p = slot[j].p /\ slot[k].i = slot[j].i)
IncShape ==
    /\ \A p \in Peers : app[p] # "off" => inc[p] >= 1
    /\ \A k \in 1..N : IF slot[k].p = "none" THEN slot[k] = Free ELSE slot[k].i >= 1 /\ slot[k].i <= inc[slot[k].p]

IndInv ==
    /\ TypeOK
    /\ PromoteAfterApply
    /\ NoLostState
    /\ NoStaleSlot
    /\ SlotRange
    /\ NoLate
    /\ UniqueClient
    /\ IncShape

CInit == Peers = {"p1", "p2"} /\ N = 2 /\ MaxInc = 2 /\ Mutant = "none"

NotPromotedAfterRestart == ~(srv = "active" /\ \E p \in Peers : inc[p] >= 2)
NotWaited == ~(srv = "to_be_active" /\ \E p \in Peers : app[p] = "off" /\ inc[p] >= 1)
=============================================================================
