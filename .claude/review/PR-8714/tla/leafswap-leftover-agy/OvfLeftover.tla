---------------------------- MODULE OvfLeftover ----------------------------
(***************************************************************************)
(* PR 8714 (CBRD-28214) HEAD f1aa700021 verification model.                *)
(* Extends PR 8432 (CBRD-27973) OvfDirChain to verify replacing the        *)
(* miss-time overflow chain walk with:                                     *)
(*  1. btree_ovf_find_swap_leftover (): on removal purpose, check only     *)
(*     the last object of the already-fixed first overflow page (exact     *)
(*     OID + MVCC match) before directory search.                          *)
(*  2. btree_ovf_dir_grow_chain () + btree_ovf_dir_next_separator ():      *)
(*     when splitting the first data page (dir_page == head, dir_idx == 0) *)
(*     and last_oid > next_sep, keep the leftover at the end of the first  *)
(*     page (keep_last = TRUE, split_at = MIN(num/2, num - 2)).            *)
(*  3. Regular removal miss (e.g., vacuum of a rolled-back DELETE whose    *)
(*     delid was cleared): missWalkPages = 0 extra chain-walk pages.       *)
(***************************************************************************)
EXTENDS Naturals, Sequences, FiniteSets, TLC

CONSTANTS NOid, NVer, PageCap, DirCap, Mutant, CrashSwap, Compact, DFix

ASSUME NOid \in Nat \ {0} /\ NVer \in Nat \ {0}
ASSUME PageCap \in Nat /\ PageCap >= 2 /\ DirCap \in Nat /\ DirCap >= 2
ASSUME CrashSwap \in BOOLEAN /\ Compact \in BOOLEAN
ASSUME DFix \in {"leftover_end", "none", "walk"}
ASSUME Mutant \in {"none", "no_catch_all", "no_step_back", "no_set_sep",
                   "grow_right_any", "no_backoff", "adv_strict", "split_le",
                   "swap_keep", "no_keep_last", "no_min_split",
                   "no_compact_guard", "skip_next_dir"}

Obj == (1..NOid) \X (1..NVer)          \* <<OID, version>>: distinct versions model MVCC/reused OIDs
Oid(o) == o[1]
MaxPg == NOid * NVer
Pg == 1..MaxPg
NoPg == 0
Ent == [sep : 1..NOid, pg : Pg]

VARIABLES
  chain,         \* sequence of data page ids in next_vpid order
  data,          \* [Pg -> Seq(Obj)]: slot-1 record of each page
  hdr,           \* [Pg -> {"N", "H"}]: dir_vpid null or stamped
  dir,           \* directory pages in next order; dir[1] = head
  leaf,          \* objects in leaf record (at most 1 here)
  live,          \* ghost: active live/deleted-pending objects in the key
  stale,         \* ghost: objects left in chain by crash between swap halves
  pend,          \* <<o>> while swap's second half is pending
  missWalkPages, \* ghost: extra chain-walk pages fixed on a rolled-back DELETE vacuum miss (P83)
  bad,           \* ghost: structural/assertion/lookup failures
  seen           \* ghost: witness events

vars == <<chain, data, hdr, dir, leaf, live, stale, pend, missWalkPages, bad, seen>>
View == <<chain, data, hdr, dir, leaf, live, stale, pend, missWalkPages>>

Range(s) == {s[i] : i \in DOMAIN s}
InsertAt(s, i, e) == SubSeq(s, 1, i - 1) \o <<e>> \o SubSeq(s, i, Len(s))
RemoveAt(s, i) == SubSeq(s, 1, i - 1) \o SubSeq(s, i + 1, Len(s))
Last(s) == s[Len(s)]
IndexOf(s, e) == CHOOSE i \in DOMAIN s : s[i] = e

RECURSIVE FlatPages(_)
FlatPages(c) == IF c = <<>> THEN <<>> ELSE data[Head(c)] \o FlatPages(Tail(c))
RECURSIVE FlatSeq(_)
FlatSeq(ss) == IF ss = <<>> THEN <<>> ELSE Head(ss) \o FlatSeq(Tail(ss))
Flat == FlatPages(chain)
FlatDir == FlatSeq(dir)
ChainObjs == Range(Flat)

FreePg == Pg \ Range(chain)
NewPg == CHOOSE p \in FreePg : \A q \in FreePg : p <= q

(* btree_insert_object_ordered_by_oid *)
RECURSIVE BSI(_, _, _, _, _)
BSI(s, x, lo, hi, mid) ==
  IF lo > hi THEN mid
  ELSE LET m == (lo + hi) \div 2
           mo == Oid(s[m + 1])
       IN IF x = mo THEN m
          ELSE IF x > mo THEN BSI(s, x, m + 1, hi, m + 1)
          ELSE BSI(s, x, lo, m - 1, m)
InsOrdered(s, o) == InsertAt(s, BSI(s, Oid(o), 0, Len(s) - 1, 0) + 1, o)

(* btree_find_oid_from_ovfl: exact OID + MVCC version match *)
InPage(o, p) ==
  LET s == data[p] IN
  IF s = <<>> THEN FALSE
  ELSE IF Oid(o) < Oid(s[1]) THEN FALSE
  ELSE IF s[1] = o THEN TRUE
  ELSE IF Oid(o) > Oid(Last(s)) THEN FALSE
  ELSE o \in Range(s)

(* btree_ovf_dir_locate *)
AdvOK(a, x) == IF Mutant = "adv_strict" THEN a < x ELSE a <= x
RECURSIVE Adv(_, _)
Adv(x, d) == IF d < Len(dir) /\ AdvOK(dir[d + 1][1].sep, x) THEN Adv(x, d + 1) ELSE d
RECURSIVE BS(_, _, _, _, _)
BS(x, d, lo, hi, idx) ==
  IF lo > hi THEN idx
  ELSE LET m == (lo + hi) \div 2
       IN IF ~(d = 1 /\ m = 0 /\ Mutant # "no_catch_all") /\ dir[d][m + 1].sep > x
          THEN BS(x, d, lo, m - 1, idx)
          ELSE BS(x, d, m + 1, hi, m)
Locate(x) == LET d == Adv(x, 1) IN <<d, BS(x, d, 0, Len(dir[d]) - 1, 0) + 1>>

(* btree_ovf_dir_find_oid directory search + backward step *)
RECURSIVE Walk(_, _, _, _)
Walk(o, d, i, st) ==
  LET p == dir[d][i].pg IN
  IF InPage(o, p) THEN <<p, st>>
  ELSE IF Oid(o) > Oid(data[p][1]) \/ Mutant = "no_step_back" THEN <<NoPg, st>>
  ELSE IF i > 1 THEN Walk(o, d, i - 1, TRUE)
  ELSE IF d = 1 THEN <<NoPg, st>>
  ELSE Walk(o, d - 1, Len(dir[d - 1]), TRUE)

FindDir(o) ==
  IF chain = <<>> THEN <<NoPg, FALSE>>
  ELSE IF hdr[chain[1]] = "N"
       THEN IF InPage(o, chain[1]) THEN <<chain[1], FALSE>> ELSE <<NoPg, FALSE>>
       ELSE LET l == Locate(Oid(o))
            IN Walk(o, l[1], l[2], FALSE)

(* btree_ovf_find_swap_leftover: checks ONLY the last object of first_ovf_page with exact OID + MVCC *)
LeftoverHit(o) ==
  /\ chain # <<>>
  /\ hdr[chain[1]] = "H"
  /\ data[chain[1]] # <<>>
  /\ Last(data[chain[1]]) = o

(* btree_ovf_dir_find_oid for removal purposes *)
Routed(o) == dir[Locate(Oid(o))[1]][Locate(Oid(o))[2]].pg
FindRemove(o) ==
  IF chain = <<>> THEN <<NoPg, FALSE>>
  ELSE IF hdr[chain[1]] = "N"
       THEN IF InPage(o, chain[1]) THEN <<chain[1], FALSE>> ELSE <<NoPg, FALSE>>
       ELSE IF DFix = "leftover_end" /\ LeftoverHit(o)
            THEN <<chain[1], TRUE>>
            ELSE LET f == FindDir(o) IN
                 IF f[1] # NoPg \/ DFix # "walk" THEN f
                 ELSE LET ri == IndexOf(chain, Routed(o))
                          hits == {j \in 1..(ri - 1) : InPage(o, chain[j])}
                      IN IF hits = {} THEN <<NoPg, FALSE>>
                         ELSE <<chain[CHOOSE j \in hits : \A m \in hits : j <= m], TRUE>>

(* btree_ovf_dir_next_separator *)
NextSep(d, i) ==
  IF i < Len(dir[d]) THEN <<TRUE, dir[d][i + 1].sep>>
  ELSE IF d < Len(dir) /\ Mutant # "skip_next_dir" THEN <<TRUE, dir[d + 1][1].sep>>
  ELSE <<FALSE, 0>>

(* directory helpers *)
DirPos(dd) == UNION {{<<d, i>> : i \in DOMAIN dd[d]} : d \in DOMAIN dd}
HasEnt(dd, p) == \E di \in DirPos(dd) : dd[di[1]][di[2]].pg = p
PosOf(dd, p) == CHOOSE di \in DirPos(dd) : dd[di[1]][di[2]].pg = p

DirInsert(dd, d, pos, e) ==
  IF Len(dd[d]) < DirCap THEN [dd EXCEPT ![d] = InsertAt(@, pos, e)]
  ELSE IF pos = Len(dd[d]) + 1 /\ d = Len(dd) THEN Append(dd, <<e>>)
  ELSE LET n == Len(dd[d])
           h == n \div 2
           lo == SubSeq(dd[d], 1, h)
           up == SubSeq(dd[d], h + 1, n)
       IN IF pos - 1 <= h
          THEN SubSeq(dd, 1, d - 1) \o <<InsertAt(lo, pos, e), up>> \o SubSeq(dd, d + 1, Len(dd))
          ELSE SubSeq(dd, 1, d - 1) \o <<lo, InsertAt(up, pos - h, e)>> \o SubSeq(dd, d + 1, Len(dd))
DirInsertEv(dd, d, pos) ==
  IF Len(dd[d]) < DirCap THEN {}
  ELSE IF pos = Len(dd[d]) + 1 /\ d = Len(dd) THEN {"dirtail"} ELSE {"dirsplit"}

DirRemove(dd, p) ==
  IF ~HasEnt(dd, p) THEN dd
  ELSE LET di == PosOf(dd, p)
           d == di[1]
       IN IF Len(dd[d]) > 1 THEN [dd EXCEPT ![d] = RemoveAt(@, di[2])]
          ELSE IF d = 1 THEN SubSeq(dd, 2, Len(dd))
          ELSE RemoveAt(dd, d)
DirRemoveBad(dd, p) ==
  IF ~HasEnt(dd, p) THEN {"dir_entry_missing"}
  ELSE LET di == PosOf(dd, p) IN
       IF Len(dd[di[1]]) = 1 /\ di[1] = 1 /\ Len(dd) = 1 THEN {"head_empty_no_next"} ELSE {}
DirRemoveEv(dd, p) ==
  IF HasEnt(dd, p) /\ Len(dd[PosOf(dd, p)[1]]) = 1
  THEN IF PosOf(dd, p)[1] = 1 THEN {"pullup"} ELSE {"dirunlink"} ELSE {}

SetSep(dd, p, ns) ==
  IF ~HasEnt(dd, p) THEN dd
  ELSE LET di == PosOf(dd, p) IN [dd EXCEPT ![di[1]][di[2]].sep = ns]
SetSepBad(dd, p, ns) ==
  IF ~HasEnt(dd, p) THEN {"dir_entry_missing"}
  ELSE LET di == PosOf(dd, p)
           d == di[1]
           i == di[2]
           es == dd[d]
       IN (IF i = 1 /\ d = 1 THEN {"setsep_catchall"} ELSE {})
          \cup (IF es[i].sep > ns THEN {"setsep_down"} ELSE {})
          \cup (IF i > 1 /\ ~(i = 2 /\ d = 1) /\ es[i - 1].sep > ns THEN {"setsep_prev"} ELSE {})
          \cup (IF i < Len(es) /\ ns > es[i + 1].sep THEN {"setsep_next"} ELSE {})

Idle == pend = <<>>

(* btree_overflow_remove_object *)
RemoveObjAt(ci, k, ev) ==
  LET p == chain[ci] IN
  IF Len(data[p]) = 1
  THEN /\ chain' = RemoveAt(chain, ci)
       /\ data' = [data EXCEPT ![p] = <<>>]
       /\ hdr' = [hdr EXCEPT ![p] = "N"]
       /\ IF hdr[p] = "H"
          THEN IF ci = 1 /\ Len(chain) = 1
               THEN dir' = <<>> /\ bad' = bad /\ seen' = seen \cup ev \cup {"destroy"}
               ELSE /\ dir' = DirRemove(dir, p)
                    /\ bad' = bad \cup DirRemoveBad(dir, p)
                    /\ seen' = seen \cup ev \cup {"pagefree"} \cup DirRemoveEv(dir, p)
          ELSE dir' = dir /\ bad' = bad /\ seen' = seen \cup ev
  ELSE /\ data' = [data EXCEPT ![p] = RemoveAt(@, k)]
       /\ seen' = seen \cup ev
       /\ UNCHANGED <<chain, hdr, dir, bad>>

(* btree_ovf_dir_grow_chain with PR 8714 keep_last guard *)
Grow(o, ci, d, i) ==
  LET t == chain[ci]
      s == data[t]
      n == Len(s)
      q == NewPg
      gr == ci = Len(chain) /\ (Mutant = "grow_right_any" \/ Oid(o) > Oid(Last(s)))
      ns == IF ~gr /\ d = 1 /\ i = 1 THEN NextSep(d, i) ELSE <<FALSE, 0>>
      keep == ~gr /\ Mutant # "no_keep_last" /\ ns[1] /\ Oid(Last(s)) > ns[2]
      half == n \div 2
      splitAt == IF keep /\ Mutant # "no_min_split"
                 THEN IF half < n - 2 THEN half ELSE n - 2
                 ELSE half
      sep == IF gr THEN Oid(o) ELSE Oid(s[splitAt + 1])
      lowS == IF gr THEN s
              ELSE IF keep THEN SubSeq(s, 1, splitAt) \o <<Last(s)>>
              ELSE SubSeq(s, 1, splitAt)
      upS == IF gr THEN <<o>>
             ELSE IF keep THEN SubSeq(s, splitAt + 1, n - 1)
             ELSE SubSeq(s, splitAt + 1, n)
      toLow == ~gr /\ (IF Mutant = "split_le" THEN Oid(o) <= sep ELSE Oid(o) < sep)
      e == [sep |-> sep, pg |-> q]
      evNext == IF keep /\ i = Len(dir[d]) THEN {"keep_last_nextdir"} ELSE {}
      evKeep == IF keep THEN {"keep_last"} ELSE {}
  IN /\ chain' = InsertAt(chain, ci + 1, q)
     /\ data' = [data EXCEPT ![t] = IF toLow THEN InsOrdered(lowS, o) ELSE lowS,
                             ![q] = IF gr \/ toLow THEN upS ELSE InsOrdered(upS, o)]
     /\ hdr' = [hdr EXCEPT ![t] = "H", ![q] = "H"]
     /\ dir' = IF d = 0 THEN <<<<[sep |-> Oid(s[1]), pg |-> t], e>>>> ELSE DirInsert(dir, d, i + 1, e)
     /\ seen' = seen \cup {IF gr THEN "growright" ELSE "split"} \cup evKeep \cup evNext
                     \cup (IF d = 0 THEN {"birth"} ELSE DirInsertEv(dir, d, i + 1))

(* btree_ovf_dir_append_object *)
AppendOvf(o) ==
  LET f == chain[1] IN
  IF hdr[f] = "N"
  THEN IF Len(data[f]) < PageCap
       THEN data' = [data EXCEPT ![f] = InsOrdered(@, o)] /\ UNCHANGED <<chain, hdr, dir, seen>>
       ELSE Grow(o, 1, 0, 0)
  ELSE LET l == Locate(Oid(o))
           t == dir[l[1]][l[2]].pg
       IN IF Len(data[t]) < PageCap
          THEN data' = [data EXCEPT ![t] = InsOrdered(@, o)] /\ UNCHANGED <<chain, hdr, dir, seen>>
          ELSE Grow(o, IndexOf(chain, t), l[1], l[2])

Insert(o) ==
  /\ Idle
  /\ o \notin live \cup stale
  /\ live' = live \cup {o}
  /\ IF leaf = {}
     THEN leaf' = {o} /\ UNCHANGED <<chain, data, hdr, dir, seen>>
     ELSE IF chain = <<>>
          THEN LET q == NewPg IN
               /\ chain' = <<q>>
               /\ data' = [data EXCEPT ![q] = <<o>>]
               /\ hdr' = [hdr EXCEPT ![q] = "N"]
               /\ UNCHANGED <<dir, seen>>
          ELSE AppendOvf(o)
  /\ leaf # {} => leaf' = leaf
  /\ UNCHANGED <<stale, pend, missWalkPages, bad>>

(* btree_replace_first_oid_with_ovfl_oid: always swaps with last object of chain[1] *)
LeafDel(o) ==
  IF chain = <<>>
  THEN leaf' = {} /\ UNCHANGED <<chain, data, hdr, dir, pend, bad, seen>>
  ELSE LET p1 == chain[1]
           lst == Last(data[p1])
           sev == {"swap"}
       IN /\ leaf' = {lst}
          /\ IF CrashSwap
             THEN /\ data' = [data EXCEPT ![p1] = InsOrdered(SubSeq(@, 1, Len(@) - 1), o)]
                  /\ pend' = <<o>>
                  /\ seen' = seen \cup sev
                  /\ UNCHANGED <<chain, hdr, dir, bad>>
             ELSE IF Mutant = "swap_keep"
             THEN /\ seen' = seen \cup sev
                  /\ UNCHANGED <<chain, data, hdr, dir, pend, bad>>
             ELSE /\ RemoveObjAt(1, Len(data[p1]), sev)
                  /\ UNCHANGED pend

Remove(o) ==
  /\ Idle
  /\ o \in live
  /\ IF o \in leaf
     THEN LeafDel(o) /\ live' = live \ {o} /\ UNCHANGED <<stale, missWalkPages>>
     ELSE LET f == FindRemove(o) IN
          IF f[1] = NoPg
          THEN /\ bad' = bad \cup {"unknown_key"}
               /\ UNCHANGED <<chain, data, hdr, dir, leaf, live, stale, pend, missWalkPages, seen>>
          ELSE /\ RemoveObjAt(IndexOf(chain, f[1]), IndexOf(data[f[1]], o),
                                IF f[2] THEN {"stepback"} ELSE {})
               /\ live' = live \ {o}
               /\ UNCHANGED <<leaf, stale, pend, missWalkPages>>

(* Rolled-back DELETE vacuum miss on an existing chain object whose delete_mvccid was cleared:
   lookup is by delid match on a removal purpose, so neither LeftoverCheck nor DirLookup hits;
   on DFix="walk" (merge-base 8e052e99c) it walks pages 1..(ri-1) under write latches. *)
RemoveMiss(o) ==
  /\ Idle
  /\ o \in ChainObjs \ stale
  /\ hdr[chain[1]] = "H"
  /\ LET ri == IndexOf(chain, Routed(o))
         w == IF DFix = "walk" /\ ri > 1 THEN ri - 1 ELSE 0
     IN /\ missWalkPages' = w
        /\ seen' = seen \cup (IF ri > 1 /\ w = 0 THEN {"miss_past_first"} ELSE {})
        /\ UNCHANGED <<chain, data, hdr, dir, leaf, live, stale, pend, bad>>

SwapDone ==
  /\ pend # <<>>
  /\ RemoveObjAt(1, IndexOf(data[chain[1]], pend[1]), {})
  /\ pend' = <<>>
  /\ UNCHANGED <<leaf, live, stale, missWalkPages>>

CrashRecover ==
  /\ pend # <<>>
  /\ pend' = <<>>
  /\ stale' = stale \cup {pend[1]}
  /\ seen' = seen \cup {"crash"}
  /\ UNCHANGED <<chain, data, hdr, dir, leaf, live, missWalkPages, bad>>

Retry(o) ==
  /\ Idle
  /\ o \in stale
  /\ stale' = stale \ {o}
  /\ IF o \in leaf
     THEN LeafDel(o) /\ UNCHANGED <<live, missWalkPages>>
     ELSE LET f == FindRemove(o) IN
          IF f[1] = NoPg
          THEN /\ bad' = bad \cup {"crash_swap_lost"}
               /\ UNCHANGED <<chain, data, hdr, dir, leaf, live, pend, missWalkPages, seen>>
          ELSE /\ RemoveObjAt(IndexOf(chain, f[1]), IndexOf(data[f[1]], o),
                                IF LeftoverHit(o) /\ f[1] = chain[1] THEN {"retry", "leftover_hit"} ELSE {"retry"})
               /\ UNCHANGED <<leaf, live, pend, missWalkPages>>

(* btree_ovf_compact_pull + btree_ovf_compact_chain guard (line 16025) *)
PullAt(ci, n) ==
  LET l == chain[ci]
      r == chain[ci + 1]
      ls == data[l]
      rs == data[r]
  IN /\ n <= Len(rs)
     /\ Len(ls) + n <= PageCap
     /\ Mutant = "no_compact_guard" \/ ~(Oid(Last(ls)) > Oid(rs[1]))
     /\ IF n < Len(rs)
        THEN /\ Mutant = "no_backoff" \/ Oid(rs[n]) < Oid(rs[n + 1])
             /\ data' = [data EXCEPT ![l] = ls \o SubSeq(rs, 1, n), ![r] = SubSeq(rs, n + 1, Len(rs))]
             /\ dir' = IF Mutant = "no_set_sep" THEN dir ELSE SetSep(dir, r, Oid(rs[n + 1]))
             /\ bad' = bad \cup SetSepBad(dir, r, Oid(rs[n + 1]))
             /\ seen' = seen \cup {"partial"} \cup (IF \E x \in stale : x \in Range(ls) THEN {"compact_with_leftover"} ELSE {})
             /\ UNCHANGED <<chain, hdr>>
        ELSE /\ data' = [data EXCEPT ![l] = ls \o rs, ![r] = <<>>]
             /\ chain' = RemoveAt(chain, ci + 1)
             /\ hdr' = [hdr EXCEPT ![r] = "N"]
             /\ dir' = DirRemove(dir, r)
             /\ bad' = bad \cup DirRemoveBad(dir, r)
             /\ seen' = seen \cup {"merge"} \cup DirRemoveEv(dir, r)
                            \cup (IF \E x \in stale : x \in Range(ls) THEN {"compact_with_leftover"} ELSE {})
     /\ UNCHANGED <<leaf, live, stale, pend, missWalkPages>>

Pull ==
  /\ Compact
  /\ Idle
  /\ Len(chain) >= 2
  /\ hdr[chain[1]] = "H"
  /\ \E ci \in 1..(Len(chain) - 1), n \in 1..PageCap : PullAt(ci, n)

Init ==
  /\ chain = <<>>
  /\ data = [p \in Pg |-> <<>>]
  /\ hdr = [p \in Pg |-> "N"]
  /\ dir = <<>>
  /\ leaf = {}
  /\ live = {}
  /\ stale = {}
  /\ pend = <<>>
  /\ missWalkPages = 0
  /\ bad = {}
  /\ seen = {}

Next == \/ \E o \in Obj : Insert(o) \/ Remove(o) \/ RemoveMiss(o) \/ Retry(o)
        \/ Pull
        \/ SwapDone
        \/ CrashRecover

Spec == Init /\ [][Next]_vars

TypeOK ==
  /\ chain \in Seq(Pg)
  /\ data \in [Pg -> Seq(Obj)]
  /\ hdr \in [Pg -> {"N", "H"}]
  /\ dir \in Seq(Seq(Ent))
  /\ leaf \subseteq Obj /\ Cardinality(leaf) <= 1
  /\ live \subseteq Obj /\ stale \subseteq Obj
  /\ pend \in Seq(Obj) /\ Len(pend) <= 1
  /\ missWalkPages \in Nat

Shape ==
  /\ Len(chain) = Cardinality(Range(chain))
  /\ \A k \in DOMAIN chain : Len(data[chain[k]]) \in 1..PageCap
  /\ \A p \in FreePg : data[p] = <<>>
  /\ chain # <<>> => leaf # {}
  /\ \A d \in DOMAIN dir : Len(dir[d]) \in 1..DirCap

Sorted == Idle => \A i, j \in DOMAIN Flat : i < j => Oid(Flat[i]) <= Oid(Flat[j])
SortedButPending == Idle => \A i, j \in DOMAIN Flat :
                      i < j /\ Flat[i] \notin stale /\ Flat[j] \notin stale => Oid(Flat[i]) <= Oid(Flat[j])

RetryFindable == Idle => \A o \in stale : o \in leaf \/ LET f == FindRemove(o) IN f[1] # NoPg /\ o \in Range(data[f[1]])

(* Every non-leaf crash-left object not found by FindDir sits at the end of page 1 until retried or moved to leaf *)
LeftoverAtFirstEnd ==
  Idle => \A o \in stale :
    (o \notin leaf /\ FindDir(o)[1] = NoPg) =>
      (chain # <<>> /\ hdr[chain[1]] = "H" /\ data[chain[1]] # <<>> /\ Last(data[chain[1]]) = o)

DirMatch ==
  /\ chain = <<>> => dir = <<>>
  /\ chain # <<>> => \A k \in DOMAIN chain : hdr[chain[k]] = IF dir = <<>> THEN "N" ELSE "H"
  /\ dir = <<>> => Len(chain) <= 1
  /\ dir # <<>> => Len(FlatDir) = Len(chain) /\ \A k \in DOMAIN chain : FlatDir[k].pg = chain[k]

DirSorted == \A a, b \in 2..Len(FlatDir) : a < b => FlatDir[a].sep <= FlatDir[b].sep

Routable == Idle => \A k \in DOMAIN chain : \A j \in DOMAIN data[chain[k]] :
              data[chain[k]][j] \notin stale => FindDir(data[chain[k]][j])[1] = chain[k]

Content ==
  Idle => /\ Len(Flat) = Cardinality(ChainObjs)
          /\ leaf \cap ChainObjs = {}
          /\ ChainObjs \cup leaf = live \cup stale

MissCostBound == missWalkPages = 0
NoBad == bad = {}

Safety == Shape /\ Sorted /\ DirMatch /\ DirSorted /\ Routable /\ Content /\ MissCostBound /\ NoBad

AbsSep(k) == IF dir = <<>> \/ k > Len(FlatDir) THEN 0 ELSE FlatDir[k].sep
Order == INSTANCE OvfOrder WITH
           MaxP <- MaxPg,
           Obj <- Obj,
           OidVals <- 0..NOid,
           np <- Len(chain),
           cont <- [r \in 1..MaxPg |-> IF r <= Len(chain) THEN Range(data[chain[r]]) ELSE {}],
           sep <- [r \in 1..MaxPg |-> IF r <= Len(chain) THEN AbsSep(r) ELSE 0]
OrderSpec == Order!Spec

(* Witnesses (expected violated) *)
NotEv(e) == e \notin seen
NoLeftoverHit == NotEv("leftover_hit")
NoKeepLast == NotEv("keep_last")
NoKeepLastNextDir == NotEv("keep_last_nextdir")
NoMissPastFirst == NotEv("miss_past_first")
NoCompactWithLeftover == NotEv("compact_with_leftover")
=============================================================================
