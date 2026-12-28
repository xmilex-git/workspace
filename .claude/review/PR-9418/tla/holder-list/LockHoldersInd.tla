-------------------------- MODULE LockHoldersInd --------------------------
(* The states of IndInv as an initial predicate, for the inductive check. A module of its own: TLC computes the
   constant sets here at the start of every cfg that sees them. *)
EXTENDS LockHolders

\* every IndInv state, built from what the conjuncts leave open: the lists and who is woken
Held == {Conv(a, b) : a, b \in Modes} \cup {m \in {"IS", "IX"} : \E d \in Demotions : d[2] = m /\ d[1] \in Modes}
Entries == {[t |-> t, g |-> g, b |-> b] : t \in Trans, g \in Held, b \in Held \cup {"NULL"}}
\* lists that already obey OneEntry, NoConflict, BlockedFirst and UpgradeOK
RECURSIVE HL(_)
HL(n) ==
  IF n = 0 THEN {<<>>}
  ELSE LET L == HL(n - 1)
           OkNext(l, e) == /\ \A i \in 1..Len(l) : l[i].t # e.t /\ Compat(l[i].g, e.g)
                           /\ (l # <<>> /\ l[Len(l)].b = "NULL") => e.b = "NULL"
                           /\ e.b # "NULL" => e.b # e.g /\ Conv(e.b, e.g) = e.b
       IN L \cup UNION {{Append(l, e) : e \in {x \in Entries : OkNext(l, x)}} : l \in {x \in L : Len(x) = n - 1}}
RECURSIVE WL(_)
WL(n) ==
  IF n = 0 THEN {<<>>}
  ELSE LET L == WL(n - 1)
       IN L \cup UNION {{Append(l, [t |-> t, b |-> m]) : t \in {x \in Trans : \A i \in 1..Len(l) : l[i].t # x}, m \in Modes} :
                        l \in {x \in L : Len(x) = n - 1}}
HLists == HL(Cardinality(Trans))
WLists == WL(Cardinality(Trans))
IndInit ==
  \E h \in HLists, w \in WLists, wk \in SUBSET Trans :
    /\ \A i \in 1..Len(h), j \in 1..Len(w) : h[i].t # w[j].t
    /\ LET q == [h |-> h, w |-> w]
           blocked == {t \in Trans : Waits(q, t) \/ (Holds(q, t) /\ h[Idx(h, t)].b # "NULL")}
       IN /\ wk \subseteq blocked
          /\ s = [h |-> h, w |-> w, tg |-> FoldH(h), tw |-> FoldW(w, 1, "NULL"),
                  p |-> [t \in Trans |-> LET i == Idx(h, t) IN IF i <= 1 THEN None ELSE h[i - 1].t],
                  st |-> [t \in Trans |-> IF t \in wk THEN "woken" ELSE IF t \in blocked THEN "wait" ELSE "run"]]
    /\ err = "none"
    /\ IndInv
=============================================================================
