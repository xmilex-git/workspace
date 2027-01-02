--------------------------- MODULE EmergencySlot ---------------------------
(* The one connection that shared_memory_limit lets work at any amount (connection_sr.c g_css_emergency_dba_conn).

   A DBA login takes the slot over from whoever has it. A DBA that is logged in takes it when it is free, or from one that
   connected before it. Room is there or not at any step: a login can pass and the first lock after it be refused. A
   connection gives it back when it ends, and the daemon takes it back when there is room: it reads the holder first, and
   exchanges the pointer later. A connection entry is used again by another client. *)
EXTENDS Integers
CONSTANTS
  \* @type: Set(Str);
  Conns,
  \* @type: Str;
  Mutant
VARIABLES
  \* @type: Str;
  slot,
  \* @type: Str -> Str;
  st,
  \* @type: Str -> Str;
  kind,
  \* @type: Bool;
  room,
  \* @type: Str;
  seen,
  \* @type: Bool;
  denied,
  \* @type: Set(<<Str, Str>>);
  newer
vars == <<slot, st, kind, room, seen, denied, newer>>

Init == /\ slot = "none" /\ st = [c \in Conns |-> "closed"] /\ kind = [c \in Conns |-> "user"] /\ room = TRUE
        /\ seen = "none" /\ denied = FALSE /\ newer = {}

Open(c) == /\ st[c] = "closed" /\ st' = [st EXCEPT ![c] = "open"]
           /\ \E k \in {"dba", "user", "cdc"} : kind' = [kind EXCEPT ![c] = k]
           /\ newer' = {p \in newer : p[1] # c /\ p[2] # c} \union {<<c, d>> : d \in Conns \ {c}}
           /\ UNCHANGED <<slot, room, seen, denied>>

\* the gate of the registration request; the admission check is a step of its own (Check)
Register(c) ==
  /\ st[c] = "open" /\ kind[c] # "cdc"
  /\ IF room THEN st' = [st EXCEPT ![c] = "check"] /\ UNCHANGED <<slot, denied>>
     ELSE IF kind[c] = "dba" /\ (slot = "none" \/ Mutant # "no_takeover")
       THEN slot' = c /\ st' = [st EXCEPT ![c] = "check"] /\ UNCHANGED denied
       ELSE /\ denied' = (denied \/ kind[c] = "dba") /\ UNCHANGED <<slot, st>>
  /\ UNCHANGED <<kind, room, seen, newer>>
Check(c) == st[c] = "check" /\ st' = [st EXCEPT ![c] = "in"] /\ UNCHANGED <<slot, kind, room, seen, denied, newer>>

\* c connected after every other DBA that is there
IsLastDba(c) == \A d \in Conns \ {c} : st[d] \in {"check", "in"} /\ kind[d] = "dba" => <<c, d>> \in newer
\* an allocation that the limit refuses, in a request of a DBA
Refused(c) ==
  /\ ~room /\ st[c] = "in" /\ kind[c] = "dba" /\ slot # c
  /\ IF slot = "none" \/ (<<c, slot>> \in newer /\ Mutant \notin {"no_takeover", "login_only"})
     THEN slot' = c /\ UNCHANGED denied
     ELSE denied' = (denied \/ IsLastDba(c)) /\ UNCHANGED slot
  /\ UNCHANGED <<st, kind, room, seen, newer>>
\* the same in a request of a CDC client, which never registers
RefusedCdc(c) == /\ ~room /\ slot = "none" /\ st[c] = "open" /\ kind[c] = "cdc" /\ Mutant = "cdc_claims"
                 \* dead-ok: only the mutant cdc_claims comes here
                 /\ slot' = c /\ UNCHANGED <<st, kind, room, seen, denied, newer>>

Close(c) == /\ st[c] \in {"open", "in"} /\ st' = [st EXCEPT ![c] = "closed"]
            /\ slot' = (IF slot = c /\ Mutant # "no_release" THEN "none" ELSE slot)
            /\ UNCHANGED <<kind, room, seen, denied, newer>>

Room == room' = ~room /\ UNCHANGED <<slot, st, kind, seen, denied, newer>>
Look == Mutant # "no_take_back" /\ seen = "none" /\ slot # "none" /\ room /\ seen' = slot /\ UNCHANGED <<slot, st, kind, room, denied, newer>>
TakeBack == /\ seen # "none" /\ slot' = (IF slot = seen THEN "none" ELSE slot) /\ seen' = "none"
            /\ UNCHANGED <<st, kind, room, denied, newer>>

Next == Room \/ Look \/ TakeBack \/ \E c \in Conns : Open(c) \/ Register(c) \/ Check(c) \/ Refused(c) \/ RefusedCdc(c) \/ Close(c)
Spec == Init /\ [][Next]_vars /\ WF_vars(Look) /\ WF_vars(TakeBack)

\* E1: neither a DBA login nor the DBA that connected last is refused for the slot
E1_DbaGetsIn == ~denied
\* E2: only a DBA that is there has the slot
E2_HolderIsDba == slot # "none" => (st[slot] \in {"check", "in"} /\ kind[slot] = "dba")
\* E3: with room that stays, no connection keeps the slot
E3_GoesBack == []([]room => <>(slot = "none"))

IndInv ==
  /\ slot \in Conns \union {"none"} /\ seen \in Conns \union {"none"} /\ room \in BOOLEAN /\ denied \in BOOLEAN
  /\ st \in [Conns -> {"closed", "open", "check", "in"}] /\ kind \in [Conns -> {"dba", "user", "cdc"}]
  /\ newer \in SUBSET (Conns \X Conns)
  /\ \A c \in Conns : <<c, c>> \notin newer
  /\ \A c, d \in Conns : st[c] # "closed" /\ st[d] # "closed" /\ c # d => (<<c, d>> \in newer \/ <<d, c>> \in newer)
  /\ E1_DbaGetsIn /\ E2_HolderIsDba
CInit == Conns = {"c1", "c2", "c3"} /\ Mutant = "none"

\* one login takes the slot from another connection that is logged in
W1_NoTakeover == ~(\E a, b \in Conns : a # b /\ st[a] = "in" /\ kind[a] = "dba" /\ st[b] = "check" /\ slot = b /\ ~room)
\* the daemon takes the slot from a login that came after its look
W2_NoLateTakeBack == ~(seen # "none" /\ slot = seen /\ st[seen] = "check" /\ ~room)
=============================================================================
