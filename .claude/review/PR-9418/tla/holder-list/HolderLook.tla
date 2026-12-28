---------------------------- MODULE HolderLook ----------------------------
(* Two threads of one transaction ask for the lock of one class C at CUBRID PR 9418, head d7f4b8f78. A request looks
   for the class in the hold list of the transaction (Look, under hold_mutex), and takes the resource mutex later
   (Res). When may Res trust the look and leave out the walk of the holders? The other transaction holds C in a mode
   that conflicts with some of the requests, and its end grants the waiters. See MAP.md. *)
EXTENDS Naturals, FiniteSets

CONSTANTS Threads, None, Kind, Ops, MaxOther, Mutant
ASSUME Kind \in {"solo", "gated", "system"}

VARIABLES pc, ents, owner, guest, other, nother, left, bad
vars == <<pc, ents, owner, guest, other, nother, left, bad>>
\* ents: the entries of the transaction on C, by the thread that made them, with the list they are on

Hold == {e \in ents : e.k = "hold"}
Wait == {e \in ents : e.k = "wait"}

Init == /\ pc = [t \in Threads |-> "idle"] /\ ents = {} /\ owner = None /\ guest = None
        /\ other = FALSE /\ nother = 0 /\ left = [t \in Threads |-> Ops] /\ bad = "none"

\* solo: logtb_exec_begin (), one request at a time. gated: lock_group::enter (), an owner, and a guest while the owner
\* sleeps. system: LOG_SYSTEM_TRAN_INDEX, nobody takes turns
Enter(t) ==
  /\ pc[t] = "idle" /\ left[t] > 0
  \* dead-ok: each cfg has one Kind; HolderLook, .solo and .system together reach the three branches
  /\ \/ Kind = "system" /\ UNCHANGED <<owner, guest>>
     \* dead-ok: Kind "system" takes no turns
     \/ Kind # "system" /\ owner = None /\ owner' = t /\ UNCHANGED guest
     \* dead-ok: only Kind "gated" has a guest
     \/ Kind = "gated" /\ owner # None /\ guest = None /\ pc[owner] = "asleep" /\ guest' = t /\ UNCHANGED owner
  /\ pc' = [pc EXCEPT ![t] = "look"] /\ left' = [left EXCEPT ![t] = @ - 1]
  /\ UNCHANGED <<ents, other, nother, bad>>

\* lock_find_class_entry ()
Look(t) == /\ pc[t] = "look"
           /\ pc' = [pc EXCEPT ![t] = IF Hold # {} THEN "in" ELSE "res"]
           /\ UNCHANGED <<ents, owner, guest, other, nother, left, bad>>

Trusts == CASE Mutant = "trust_system" -> Kind \in {"solo", "system"}
            [] Mutant = "trust_gated" -> Kind \in {"solo", "gated"}
            [] OTHER -> Kind = "solo"
\* the resource mutex: a holder already, or a new requester that is granted or queued. A request that would have to
\* wait where a waiter of the transaction is waits for that one and starts again (lock_join_existing_wait_train ())
Res(t) ==
  /\ pc[t] = "res"
  \* dead-ok: in Kind "solo" the look is trusted, or no turn is given up while a request is between Look and Res
  /\ \/ /\ ~Trusts /\ Hold # {}
        \* dead-ok: as above
        /\ pc' = [pc EXCEPT ![t] = "in"] /\ UNCHANGED ents
     \/ /\ Trusts \/ Hold = {}
        \* A1: a request that runs beside a sleeping one of its transaction does not get past the lock that one waits for
        /\ ~\E e \in Wait : pc[e.o] = "asleep"
        /\ ents' = ents \cup {[o |-> t, n |-> left[t], k |-> "hold"]}
        /\ pc' = [pc EXCEPT ![t] = "in"]
     \/ /\ Trusts \/ Hold = {}
        /\ other /\ Wait = {}
        /\ ents' = ents \cup {[o |-> t, n |-> left[t], k |-> "wait"]}
        /\ pc' = [pc EXCEPT ![t] = "asleep"]
     \/ /\ Trusts \/ Hold = {}
        /\ other /\ Wait # {}
        /\ pc' = [pc EXCEPT ![t] = "look"] /\ UNCHANGED ents
  /\ bad' = IF Trusts /\ Hold # {} THEN "second entry" ELSE bad
  /\ UNCHANGED <<owner, guest, other, nother, left>>

OtherTakes == /\ ~other /\ Hold = {} /\ nother < MaxOther
              /\ other' = TRUE /\ nother' = nother + 1
              /\ UNCHANGED <<pc, ents, owner, guest, left, bad>>
\* the other transaction ends: whoever sleeps is granted by its thread
OtherEnds ==
  /\ other /\ other' = FALSE
  /\ ents' = {IF e.k = "wait" /\ pc[e.o] = "asleep" THEN [e EXCEPT !.k = "hold"] ELSE e : e \in ents}
  /\ pc' = [t \in Threads |-> IF pc[t] = "asleep" THEN "in" ELSE pc[t]]
  /\ UNCHANGED <<owner, guest, nother, left, bad>>

Wake(t) == /\ pc[t] = "asleep" /\ pc' = [pc EXCEPT ![t] = "woken"]
           /\ UNCHANGED <<ents, owner, guest, other, nother, left, bad>>
\* a deadlock victim lets the other requests of its transaction finish first (lock_suspend_internal ()), and comes back
StepOut(t) ==
  /\ pc[t] = "woken" /\ Kind # "system"
  /\ guest = None \/ guest = t
  \* dead-ok: the system transaction has no turn to give up
  /\ owner' = (IF owner = t THEN None ELSE owner) /\ guest' = (IF guest = t THEN None ELSE guest)
  /\ pc' = [pc EXCEPT ![t] = "out"]
  /\ UNCHANGED <<ents, other, nother, left, bad>>
\* dead-ok: the system transaction has no turn to take back
StepBack(t) == /\ pc[t] = "out" /\ owner = None /\ owner' = t
               /\ pc' = [pc EXCEPT ![t] = "woken2"]
               /\ UNCHANGED <<ents, guest, other, nother, left, bad>>
\* lock_internal_unlock_entry () for the wait that ended: which entry does it take out?
Clean(t) ==
  /\ pc[t] \in {"woken", "woken2"}
  /\ LET mine == {e \in Wait : e.o = t}
         out == IF Mutant = "unlock_by_tran" /\ Hold # {} THEN Hold ELSE mine
     IN /\ ents' = ents \ out
        /\ bad' = IF out # mine THEN "other entry" ELSE bad
  /\ pc' = [pc EXCEPT ![t] = "in"]
  /\ UNCHANGED <<owner, guest, other, nother, left>>
\* the owner waits for its guest (lock_group::wait_for_guest ())
Leave(t) ==
  /\ pc[t] = "in" /\ (owner = t => guest = None)
  /\ owner' = (IF owner = t THEN None ELSE owner) /\ guest' = (IF guest = t THEN None ELSE guest)
  /\ pc' = [pc EXCEPT ![t] = "idle"]
  /\ UNCHANGED <<ents, other, nother, left, bad>>
\* a lock given back, or the end of the transaction
GiveBack == /\ \A t \in Threads : pc[t] = "idle"
            /\ Hold # {} /\ ents' = ents \ Hold
            /\ UNCHANGED <<pc, owner, guest, other, nother, left, bad>>
Finished == /\ \A t \in Threads : pc[t] = "idle" /\ left[t] = 0
            /\ Hold = {} /\ ~other /\ nother = MaxOther /\ UNCHANGED vars

Next == \/ \E t \in Threads : Enter(t) \/ Look(t) \/ Res(t) \/ Wake(t) \/ StepOut(t) \/ StepBack(t) \/ Clean(t) \/ Leave(t)
        \/ OtherTakes \/ OtherEnds \/ GiveBack \/ Finished
Spec == Init /\ [][Next]_vars

\* C6
OneHolderEntry == Cardinality(Hold) <= 1 /\ bad # "second entry"
\* C7
OwnEntryOut == bad # "other entry"
NoOrphan == \A e \in Wait : pc[e.o] \in {"asleep", "woken", "out", "woken2"}
\* witnesses: a class granted to one thread between the look and the resource mutex of the other; a victim's wait beside
\* a holder entry of its transaction
NotGrantedBetween == ~\E t \in Threads : pc[t] = "res" /\ Hold # {}
NotBeside == ~(Wait # {} /\ Hold # {})
=============================================================================
