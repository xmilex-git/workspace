---------------------------- MODULE LockHolders ----------------------------
(* The holder and waiter lists of one lock resource (LK_RES) at CUBRID PR 9418, head d7f4b8f78.
   One action is what a thread does while it holds res_mutex; Wake is a timeout, a deadlock victim or an interrupt,
   which ends a wait under the thread entry mutex alone. See MAP.md for the code of each step. *)
EXTENDS Naturals, Sequences, FiniteSets, TLC

CONSTANTS Trans, Modes, None, Mutant

VARIABLES s, err
vars == <<s, err>>

(* ---- lock_table.c ---- *)
AllModes == {"NULL", "SCHS", "IS", "S", "IX", "BU", "SIX", "X", "SCHM"}
Friends == [c \in AllModes |->
  CASE c = "NULL" -> AllModes
    [] c = "SCHS" -> AllModes \ {"SCHM"}
    [] c = "IS"   -> {"NULL", "SCHS", "IS", "S", "IX", "SIX"}
    [] c = "S"    -> {"NULL", "SCHS", "IS", "S"}
    [] c = "IX"   -> {"NULL", "SCHS", "IS", "IX"}
    [] c = "BU"   -> {"NULL", "SCHS", "BU"}
    [] c = "SIX"  -> {"NULL", "SCHS", "IS"}
    [] c = "X"    -> {"NULL", "SCHS"}
    [] OTHER      -> {"NULL"}]
Compat(r, c) == r \in Friends[c]
\* lock_Conv[requested][current]
ConvTab == [r \in AllModes |-> [c \in AllModes |->
  IF r = "SCHM" \/ c = "SCHM" THEN "SCHM"
  ELSE IF r = "NULL" THEN c
  ELSE IF c = "NULL" THEN r
  ELSE IF r = "SCHS" THEN c
  ELSE IF c = "SCHS" THEN r
  ELSE IF r = "X" \/ c = "X" THEN "X"
  ELSE IF r = "BU" THEN (IF c = "S" THEN "X" ELSE "BU")
  ELSE IF c = "BU" THEN "X"
  ELSE IF r = c THEN r
  ELSE IF r = "IS" THEN c
  ELSE IF c = "IS" THEN r
  ELSE "SIX"]]
Conv(r, c) == ConvTab[r][c]
Weak(m) == m \in {"SCHS", "IS", "IX"}                       \* lock_is_weak_mode ()

(* ---- the lists: s.h holders and s.w waiters in ->next order, s.p holder_prev, s.tg and s.tw the total modes,
        s.st what the thread of a transaction does ---- *)
Idx(h, t) == IF \E i \in 1..Len(h) : h[i].t = t THEN CHOOSE i \in 1..Len(h) : h[i].t = t ELSE 0
Holds(q, t) == Idx(q.h, t) # 0
Waits(q, t) == Idx(q.w, t) # 0
InsertAt(h, i, e) == SubSeq(h, 1, i - 1) \o <<e>> \o SubSeq(h, i, Len(h))
RemoveAt(h, i) == SubSeq(h, 1, i - 1) \o SubSeq(h, i + 1, Len(h))
Min(S) == CHOOSE x \in S : \A y \in S : x <= y

RECURSIVE FoldFrom(_, _, _, _)
FoldFrom(h, i, m, stop) ==                                  \* lock_fold_holder_modes ()
  IF i > Len(h) THEN m
  ELSE LET n == Conv(h[i].b, Conv(h[i].g, m))
       IN IF stop # "NULL" /\ n = stop THEN n ELSE FoldFrom(h, i + 1, n, stop)
FoldH(h) == FoldFrom(h, 1, "NULL", "NULL")

RECURSIVE FoldOthers(_, _, _, _)
FoldOthers(h, i, t, m) ==                                   \* the granted modes of every holder but t
  IF i > Len(h) THEN m ELSE FoldOthers(h, i + 1, t, IF h[i].t = t THEN m ELSE Conv(h[i].g, m))

RECURSIVE FoldW(_, _, _)
FoldW(w, i, m) == IF i > Len(w) THEN m ELSE FoldW(w, i + 1, Conv(w[i].b, m))

\* lock_link_holder_after (): the entry e goes to place i
LinkAt(q, i, e) ==
  LET h2 == InsertAt(q.h, i, e)
      p1 == [q.p EXCEPT ![e.t] = IF i = 1 THEN None ELSE h2[i - 1].t]
      p2 == IF i < Len(h2) /\ Mutant # "link_no_next_prev" THEN [p1 EXCEPT ![h2[i + 1].t] = e.t] ELSE p1
  IN [q EXCEPT !.h = h2, !.p = p2]

\* lock_unlink_holder (): it goes by holder_prev, as the code does, so a wrong holder_prev loses entries
Unlink(q, t) ==
  LET i == Idx(q.h, t)
      rest == SubSeq(q.h, i + 1, Len(q.h))
      front == IF q.p[t] = None THEN <<>> ELSE SubSeq(q.h, 1, Idx(q.h, q.p[t]))
      p1 == IF rest # <<>> /\ Mutant # "unlink_no_next_prev" THEN [q.p EXCEPT ![rest[1].t] = q.p[t]] ELSE q.p
  IN [q EXCEPT !.h = front \o rest, !.p = [p1 EXCEPT ![t] = None]]

\* lock_is_linked_holder ()
IsLinked(q, t) ==
  IF q.p[t] # None
  THEN LET i == Idx(q.h, q.p[t]) IN i # 0 /\ i < Len(q.h) /\ q.h[i + 1].t = t
  ELSE q.h # <<>> /\ q.h[1].t = t

\* lock_position_holder_entry (), the Upgrader Positioning Rule
Position(q, e) ==
  LET h == q.h
      free == {i \in 1..Len(h) : h[i].b = "NULL"}
      ta == {i \in 1..Len(h) : h[i].b # "NULL" /\ Compat(e.b, h[i].b)}
      tb == {i \in 1..Len(h) : h[i].b # "NULL" /\ Compat(e.b, h[i].g) /\ ~Compat(h[i].b, e.g)}
      place == IF e.b = "NULL" THEN (IF free = {} THEN Len(h) + 1 ELSE Min(free))
               ELSE IF ta # {} THEN Min(ta)
               ELSE IF tb # {} THEN Min(tb)
               ELSE IF free # {} THEN Min(free)
               ELSE Len(h) + 1
  IN LinkAt(q, place, e)

\* lock_grant_blocked_holder (): k entries at the head were passed over
RECURSIVE GrantHolders(_, _)
GrantHolders(q, k) ==
  LET i == k + 1
      e == q.h[i]
      mode == IF Mutant = "suffix_only" THEN FoldOthers(q.h, i + 1, e.t, "NULL") ELSE FoldOthers(q.h, 1, e.t, "NULL")
      run == {j \in i..Len(q.h) : \A n \in i..j : q.h[n].b # "NULL"}
      last == CHOOSE j \in run : \A n \in run : n <= j
      g == [t |-> e.t, g |-> e.b, b |-> "NULL"]
      q1 == IF last # i
            THEN LET u == Unlink(q, e.t) IN LinkAt(u, last, g)
            ELSE [q EXCEPT !.h[i] = g]
  IN IF i > Len(q.h) THEN q
     ELSE IF e.b = "NULL" THEN q
     ELSE IF ~Compat(e.b, mode) THEN q
     ELSE IF q.st[e.t] = "wait" THEN GrantHolders([q1 EXCEPT !.st[e.t] = "run"], k)
     ELSE GrantHolders(q, i)

GrantOneWaiter(q, i) ==
  LET e == q.w[i]
      q1 == Position([q EXCEPT !.w = RemoveAt(q.w, i)], [t |-> e.t, g |-> e.b, b |-> "NULL"])
  IN [q1 EXCEPT !.tg = Conv(e.b, q.tg), !.st[e.t] = "run"]

\* lock_grant_blocked_waiter ()
RECURSIVE GrantWaiters(_, _, _)
GrantWaiters(q, k, changed) ==
  LET i == k + 1
      done == IF changed THEN [q EXCEPT !.tw = FoldW(q.w, 1, "NULL")] ELSE q
  IN IF i > Len(q.w) THEN done
     ELSE IF ~Compat(q.w[i].b, q.tg) THEN done
     ELSE IF q.st[q.w[i].t] = "wait" THEN GrantWaiters(GrantOneWaiter(q, i), k, TRUE)
     ELSE GrantWaiters(q, i, changed)

\* lock_grant_blocked_waiter_partial ()
RECURSIVE GrantPartial(_, _, _)
GrantPartial(q, k, mode) ==
  LET i == k + 1
      c == q.w[i].b
  IN IF i > Len(q.w) THEN [q EXCEPT !.tw = mode]
     ELSE IF ~Compat(c, mode) THEN [q EXCEPT !.tw = FoldW(q.w, 1, "NULL")]
     ELSE IF ~Compat(c, q.tg) THEN GrantPartial(q, i, Conv(c, mode))
     ELSE IF q.st[q.w[i].t] = "wait" THEN GrantPartial(GrantOneWaiter(q, i), k, mode)
     ELSE GrantPartial(q, i, Conv(c, mode))

GrantAll(q) == GrantWaiters(GrantHolders(q, 0), 0, FALSE)

(* ---- steps ---- *)
Init == /\ s = [h |-> <<>>, w |-> <<>>, p |-> [t \in Trans |-> None], tg |-> "NULL", tw |-> "NULL",
                st |-> [t \in Trans |-> "run"]]
        /\ err = "none"

\* LK_S_NEW_REQUESTER, granted (also the first holder of a new resource)
GrantNew(t, m) ==
  /\ s.st[t] = "run" /\ ~Holds(s, t) /\ ~Waits(s, t)
  /\ Compat(m, s.tw) /\ Compat(m, s.tg)
  /\ s' = [Position(s, [t |-> t, g |-> m, b |-> "NULL"]) EXCEPT !.tg = Conv(m, s.tg)]
  /\ UNCHANGED err

\* LK_S_NEW_REQUESTER, not granted: the last of the waiters
BlockNew(t, m) ==
  /\ s.st[t] = "run" /\ ~Holds(s, t) /\ ~Waits(s, t)
  /\ ~(Compat(m, s.tw) /\ Compat(m, s.tg))
  /\ s' = [s EXCEPT !.w = Append(s.w, [t |-> t, b |-> m]), !.tw = Conv(m, s.tw), !.st[t] = "wait"]
  /\ UNCHANGED err

\* LK_S_EXISTING_HOLDER: the shortcut of the PR, or the walk
NewMode(t, m) == Conv(m, s.h[Idx(s.h, t)].g)
Shortcut(n) ==
  CASE Mutant = "conv_any_total" -> Compat(n, s.tg)
    [] Mutant = "conv_new_weak_only" -> Weak(n)
    [] OTHER -> Weak(n) /\ Weak(s.tg)
WalkSaysYes(t, n) == Compat(n, FoldOthers(s.h, 1, t, "NULL"))
Convert(t, m) ==
  /\ s.st[t] = "run" /\ Holds(s, t)
  /\ LET i == Idx(s.h, t)
         n == NewMode(t, m)
     IN /\ n # s.h[i].g
        /\ Shortcut(n) \/ WalkSaysYes(t, n)
        /\ s' = [s EXCEPT !.h[i].g = n, !.tg = Conv(m, s.tg)]
        /\ err' = IF Shortcut(n) /\ ~WalkSaysYes(t, n) THEN "conv" ELSE err

BlockConvert(t, m) ==
  /\ s.st[t] = "run" /\ Holds(s, t)
  /\ LET i == Idx(s.h, t)
         n == NewMode(t, m)
         u == Unlink(s, t)
     IN /\ n # s.h[i].g
        /\ ~Shortcut(n) /\ ~WalkSaysYes(t, n)
        /\ s' = [Position(u, [t |-> t, g |-> s.h[i].g, b |-> n]) EXCEPT !.tg = Conv(m, s.tg), !.st[t] = "wait"]
  /\ UNCHANGED err

\* a wait that ends without a grant: lock_resume () with a state other than LOCK_RESUMED
Wake(t) == /\ s.st[t] = "wait"
           /\ s' = [s EXCEPT !.st[t] = "woken"]
           /\ UNCHANGED err

\* the new total of lock_internal_unlock_entry (); left is the mode the entry had in it, "NA" if the entry stays
TotalAfter(h, tg, left) ==
  IF h = <<>> THEN "NULL"
  ELSE IF ~Weak(tg) THEN FoldH(h)
  ELSE IF Mutant = "keep_equal" THEN tg
  ELSE IF Mutant = "stop_at_first" THEN Conv(h[1].b, h[1].g)
  ELSE IF left = "NA" \/ left = tg THEN FoldFrom(h, 1, "NULL", tg)
  ELSE tg

Leave(q, t, left) ==
  LET tot == TotalAfter(q.h, q.tg, left)
      q1 == [q EXCEPT !.tg = tot]
  IN /\ s' = (IF q1.h = <<>> /\ q1.w = <<>> THEN q1
              ELSE IF Mutant = "no_regrant" /\ left = "NA" THEN q1
              ELSE GrantAll(q1))
     /\ err' = IF tot # FoldH(q.h) THEN "total" ELSE err

\* lock_internal_unlock_entry () of a holder whose conversion ended without a grant: the entry stays
CleanHolder(t) ==
  /\ s.st[t] = "woken" /\ IsLinked(s, t)
  /\ LET e == s.h[Idx(s.h, t)]
         u == Unlink(s, t)
         q == Position(u, [t |-> t, g |-> e.g, b |-> "NULL"])
         left == IF Mutant = "stays_as_left" THEN Conv(e.b, e.g) ELSE "NA"
     IN Leave([q EXCEPT !.st[t] = "run"], t, left)

\* the same function, a waiter: the entry goes
CleanWaiter(t) ==
  /\ s.st[t] = "woken" /\ ~IsLinked(s, t) /\ Waits(s, t)
  /\ LET i == Idx(s.w, t)
         q == [s EXCEPT !.w = RemoveAt(s.w, i), !.st[t] = "run"]
     IN s' = IF i < Len(s.w) THEN GrantPartial(q, i - 1, FoldW(SubSeq(q.w, 1, i - 1), 1, "NULL"))
             ELSE [q EXCEPT !.tw = FoldW(q.w, 1, "NULL")]
  /\ UNCHANGED err

\* the end of the transaction, or of a lock it gives back
Release(t) ==
  /\ s.st[t] = "run" /\ IsLinked(s, t)
  /\ LET e == s.h[Idx(s.h, t)] IN Leave(Unlink(s, t), t, Conv(e.b, e.g))

\* lock_internal_demote_class_lock (): the online index (SCH_M to IX) and a 2PC prepare (S to IS, SIX to IX)
Demotions == {<<"SCHM", "IX">>, <<"S", "IS">>, <<"SIX", "IX">>}
Demote(t, m) ==
  /\ s.st[t] = "run" /\ Holds(s, t)
  /\ LET i == Idx(s.h, t)
         h2 == [s.h EXCEPT ![i].g = m]
     IN /\ <<s.h[i].g, m>> \in Demotions
        /\ s' = GrantAll([s EXCEPT !.h = h2, !.tg = FoldH(h2)])
  /\ UNCHANGED err

Next == \E t \in Trans :
          \/ \E m \in Modes : GrantNew(t, m) \/ BlockNew(t, m) \/ Convert(t, m) \/ BlockConvert(t, m)
          \/ Wake(t) \/ CleanHolder(t) \/ CleanWaiter(t) \/ Release(t)
          \/ \E m \in {"IX", "IS"} : Demote(t, m)
Spec == Init /\ [][Next]_vars
Symm == Permutations(Trans)                                 \* no step looks at which transaction it is

(* ---- properties ---- *)
AnyWoken == \E t \in Trans : s.st[t] = "woken"
\* C1
NoConflict == \A i, j \in 1..Len(s.h) : i # j => Compat(s.h[i].g, s.h[j].g)
\* C2, C3: what the debug build asserts
ShortcutsAgree == err = "none"
\* C2: a weak total is the fold; any total shows every holder that a request conflicts with
TotalExactWhenWeak == (Weak(s.tg) \/ Weak(FoldH(s.h))) => s.tg = FoldH(s.h)
\* C4
PrevOK == \A t \in Trans : s.p[t] = (LET i == Idx(s.h, t) IN IF i <= 1 THEN None ELSE s.h[i - 1].t)
LinkedOK == \A t \in Trans : IsLinked(s, t) <=> Holds(s, t)
\* C5: with no cleanup to come, whoever is first in line really conflicts
NoLostGrant ==
  ~AnyWoken =>
    /\ (s.h # <<>> => (s.h[1].b # "NULL" => ~Compat(s.h[1].b, FoldOthers(s.h, 1, s.h[1].t, "NULL"))))
    /\ (s.w # <<>> => ~Compat(s.w[1].b, s.tg))
OneEntry == /\ \A i, j \in 1..Len(s.h) : i # j => s.h[i].t # s.h[j].t
            /\ \A i, j \in 1..Len(s.w) : i # j => s.w[i].t # s.w[j].t
            /\ \A i \in 1..Len(s.h), j \in 1..Len(s.w) : s.h[i].t # s.w[j].t
StateOK == \A t \in Trans :
             s.st[t] \in {"wait", "woken"} <=> (Waits(s, t) \/ (Holds(s, t) /\ s.h[Idx(s.h, t)].b # "NULL"))

(* ---- inductive invariant, for the modes without BU, whose lock_conv () is a join ---- *)
BlockedFirst == \A i, j \in 1..Len(s.h) : i < j /\ s.h[j].b # "NULL" => s.h[i].b # "NULL"
UpgradeOK == \A i \in 1..Len(s.h) : s.h[i].b # "NULL" => s.h[i].b # s.h[i].g /\ Conv(s.h[i].b, s.h[i].g) = s.h[i].b
TotalsExact == s.tg = FoldH(s.h) /\ s.tw = FoldW(s.w, 1, "NULL")
\* C5, also with cleanups to come: a request asleep at the head of its list conflicts. One behind a woken request may
\* be free to go: that one's own cleanup grants it.
HeadSettled ==
  /\ s.h # <<>> => (s.h[1].b # "NULL" /\ s.st[s.h[1].t] = "wait" => ~Compat(s.h[1].b, FoldOthers(s.h, 1, s.h[1].t, "NULL")))
  /\ s.w # <<>> => (s.st[s.w[1].t] = "wait" => ~Compat(s.w[1].b, s.tg))
IndInv == /\ NoConflict /\ ShortcutsAgree /\ TotalsExact /\ PrevOK /\ OneEntry /\ StateOK /\ BlockedFirst
          /\ UpgradeOK /\ HeadSettled

(* ---- witnesses ---- *)
\* a request passed over in front of one that then waits for its granted mode
NotPassedOver == ~\E i \in 1..Len(s.h) : /\ i > 1 /\ s.h[i].b # "NULL" /\ s.st[s.h[i].t] = "wait"
                                         /\ s.h[1].b # "NULL" /\ s.st[s.h[1].t] = "woken"
                                         /\ ~Compat(s.h[i].b, s.h[1].g)
                                         /\ Compat(s.h[i].b, FoldOthers(s.h, i + 1, s.h[i].t, "NULL"))
NotTwoBlocked == ~\E i \in 1..Len(s.h) : i > 1 /\ s.h[i].b # "NULL"
=============================================================================
