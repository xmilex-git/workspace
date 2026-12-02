-------------------------- MODULE OvfLeftoverInd --------------------------
(***************************************************************************)
(* Apalache-checked inductive invariant of PR 8714 (CBRD-28214):           *)
(* Abstract summary of an overflow chain with up to MaxP data pages and    *)
(* unbounded integer OIDs (Int).  Each page r \in 1..np keeps its regular  *)
(* OID interval [pMin[r], pMax[r]] (for page 1, the non-leftover objects;  *)
(* p1HasReg = FALSE when page 1 holds ONLY the leftover) and its separator *)
(* sep[r] (for r >= 2).  Page 1 may additionally carry at most one         *)
(* crash-leftover object loOid > sep[2] at the end of page 1 (hasLo).      *)
(*                                                                         *)
(* Apalache checks IndInv /\ Next => IndInv' over ALL integer OIDs         *)
(* (unbounded OID domain) for MaxP = 4 pages.                              *)
(***************************************************************************)
EXTENDS Integers, Apalache

\* apalache-type: MaxP Int
CONSTANTS MaxP

\* apalache-type: np Int
\* apalache-type: pMin Int -> Int
\* apalache-type: pMax Int -> Int
\* apalache-type: sep Int -> Int
\* apalache-type: p1HasReg Bool
\* apalache-type: hasLo Bool
\* apalache-type: loOid Int
VARIABLES np, pMin, pMax, sep, p1HasReg, hasLo, loOid

Pages == 1..MaxP

\* Effective maximum OID of page 1 (its last object)
P1Last == IF hasLo THEN loOid ELSE pMax[1]

\* Helper: shift a 1..MaxP Int->Int map right at r (insert new at r+1)
\* @type: (Int -> Int, Int, Int) => (Int -> Int);
ShiftR(f, r, v) ==
  [i \in Pages |-> IF i <= r THEN f[i]
                   ELSE IF i = r + 1 THEN v
                   ELSE IF i - 1 <= np THEN f[i - 1]
                   ELSE 0]

\* Helper: shift a 1..MaxP Int->Int map left at r (remove r)
\* @type: (Int -> Int, Int) => (Int -> Int);
ShiftL(f, r) ==
  [i \in Pages |-> IF i < r THEN f[i]
                   ELSE IF i < np THEN f[i + 1]
                   ELSE 0]

CInit == MaxP = 4

Init ==
  /\ np = 0
  /\ pMin = [i \in Pages |-> 0]
  /\ pMax = [i \in Pages |-> 0]
  /\ sep = [i \in Pages |-> 0]
  /\ p1HasReg = FALSE
  /\ hasLo = FALSE
  /\ loOid = 0

\* 1. Create first overflow page with one object x
AddFirst ==
  \E x \in Int :
    /\ np = 0
    /\ np' = 1
    /\ pMin' = [pMin EXCEPT ![1] = x]
    /\ pMax' = [pMax EXCEPT ![1] = x]
    /\ sep' = [sep EXCEPT ![1] = x]
    /\ p1HasReg' = TRUE
    /\ hasLo' = FALSE
    /\ loOid' = 0

\* 2. Routed insert of x into page 1 (x < sep[2] when np >= 2)
InsertP1 ==
  \E x \in Int :
    /\ np >= 1
    /\ (np >= 2 => x < sep[2])
    /\ np' = np
    /\ pMin' = [pMin EXCEPT ![1] = IF ~p1HasReg \/ x < pMin[1] THEN x ELSE pMin[1]]
    /\ pMax' = [pMax EXCEPT ![1] = IF ~p1HasReg \/ x > pMax[1] THEN x ELSE pMax[1]]
    /\ p1HasReg' = TRUE
    /\ UNCHANGED <<sep, hasLo, loOid>>

\* 3. Routed insert of x into page r >= 2 (sep[r] <= x and (r < np => x < sep[r+1]))
InsertOther ==
  \E r \in Pages, x \in Int :
    /\ r >= 2 /\ r <= np
    /\ sep[r] <= x
    /\ (r < np => x < sep[r + 1])
    /\ pMin' = [pMin EXCEPT ![r] = IF x < pMin[r] THEN x ELSE pMin[r]]
    /\ pMax' = [pMax EXCEPT ![r] = IF x > pMax[r] THEN x ELSE pMax[r]]
    /\ UNCHANGED <<np, sep, p1HasReg, hasLo, loOid>>

\* 4. Grow right on rightmost page (np >= 1, x > last object of page np)
GrowRight ==
  \E x \in Int :
    /\ np >= 1 /\ np < MaxP
    /\ (IF np = 1 THEN x > P1Last ELSE x > pMax[np])
    /\ np' = np + 1
    /\ pMin' = [pMin EXCEPT ![np + 1] = x]
    /\ pMax' = [pMax EXCEPT ![np + 1] = x]
    /\ sep' = [sep EXCEPT ![np + 1] = x]
    /\ UNCHANGED <<p1HasReg, hasLo, loOid>>

\* 5. Split page 1 with PR 8714 keep_last guard (btree_ovf_dir_grow_chain):
\*    - when hasLo (so np >= 2 and loOid > sep[2]), keep_last = TRUE:
\*      loOid stays at end of page 1; upper regular objects [qMin, qMax] move to new page 2 with sep = qMin.
\*      x (< sep[2]) goes to page 1 if x < qMin else to new page 2.
\*    - when ~hasLo: normal split of page 1 into [lMin, lMax] and [qMin, qMax] with lMax <= qMin.
SplitP1KeepLast ==
  \E x, lMin, lMax, qMin, qMax \in Int :
    /\ np >= 2 /\ np < MaxP
    /\ hasLo /\ p1HasReg
    /\ x < sep[2]
    /\ pMin[1] <= qMin /\ qMin <= qMax /\ qMax <= pMax[1]
    /\ \E keepReg \in BOOLEAN :
         /\ (keepReg => (lMin = pMin[1] /\ lMin <= lMax /\ lMax <= qMin))
         /\ np' = np + 1
         /\ LET toLow == x < qMin
                newP1HasReg == keepReg \/ toLow
                newP1Min == IF toLow /\ (~keepReg \/ x < lMin) THEN x ELSE lMin
                newP1Max == IF toLow /\ (~keepReg \/ x > lMax) THEN x ELSE lMax
                newQMin == IF ~toLow /\ x < qMin THEN x ELSE qMin
                newQMax == IF ~toLow /\ x > qMax THEN x ELSE qMax
            IN /\ p1HasReg' = newP1HasReg
               /\ pMin' = ShiftR([pMin EXCEPT ![1] = IF newP1HasReg THEN newP1Min ELSE 0], 1, newQMin)
               /\ pMax' = ShiftR([pMax EXCEPT ![1] = IF newP1HasReg THEN newP1Max ELSE 0], 1, newQMax)
               /\ sep' = ShiftR(sep, 1, qMin)
               /\ UNCHANGED <<hasLo, loOid>>

SplitP1NoLeftover ==
  \E x, lMax, qMin \in Int :
    /\ np >= 1 /\ np < MaxP
    /\ ~hasLo /\ p1HasReg
    /\ (np >= 2 => x < sep[2])
    /\ pMin[1] <= lMax /\ lMax <= qMin /\ qMin <= pMax[1]
    /\ np' = np + 1
    /\ LET toLow == x < qMin
           newP1Min == IF toLow /\ x < pMin[1] THEN x ELSE pMin[1]
           newP1Max == IF toLow /\ x > lMax THEN x ELSE lMax
           newQMin == IF ~toLow /\ x < qMin THEN x ELSE qMin
           newQMax == IF ~toLow /\ x > pMax[1] THEN x ELSE pMax[1]
       IN /\ pMin' = ShiftR([pMin EXCEPT ![1] = newP1Min], 1, newQMin)
          /\ pMax' = ShiftR([pMax EXCEPT ![1] = newP1Max], 1, newQMax)
          /\ sep' = ShiftR(sep, 1, qMin)
          /\ UNCHANGED <<p1HasReg, hasLo, loOid>>

\* 6. Split page r >= 2
SplitOther ==
  \E r \in Pages, x, lMax, qMin \in Int :
    /\ r >= 2 /\ r <= np /\ np < MaxP
    /\ sep[r] <= x
    /\ (r < np => x < sep[r + 1])
    /\ pMin[r] <= lMax /\ lMax <= qMin /\ qMin <= pMax[r]
    /\ np' = np + 1
    /\ LET toLow == x < qMin
           newRMin == IF toLow /\ x < pMin[r] THEN x ELSE pMin[r]
           newRMax == IF toLow /\ x > lMax THEN x ELSE lMax
           newQMin == IF ~toLow /\ x < qMin THEN x ELSE qMin
           newQMax == IF ~toLow /\ x > pMax[r] THEN x ELSE pMax[r]
       IN /\ pMin' = ShiftR([pMin EXCEPT ![r] = newRMin], r, newQMin)
          /\ pMax' = ShiftR([pMax EXCEPT ![r] = newRMax], r, newQMax)
          /\ sep' = ShiftR(sep, r, qMin)
          /\ UNCHANGED <<p1HasReg, hasLo, loOid>>

\* 7. Leaf swap (step 1 + crash): removes P1Last (moves it to leaf) and inserts arbitrary d into page 1.
\*    If np >= 2 and d > sep[2], d becomes the new leftover at the end of page 1;
\*    otherwise d is a regular object in page 1 (hasLo' = FALSE).
LeafSwapCrash ==
  \E d, remMax \in Int :
    /\ np >= 1
    /\ IF hasLo
       THEN \* P1Last was the old leftover; removing it leaves the regular objects unchanged
            IF np >= 2 /\ d > sep[2]
            THEN /\ hasLo' = TRUE /\ loOid' = d
                 /\ UNCHANGED <<np, pMin, pMax, sep, p1HasReg>>
            ELSE /\ hasLo' = FALSE /\ loOid' = 0
                 /\ p1HasReg' = TRUE
                 /\ pMin' = [pMin EXCEPT ![1] = IF ~p1HasReg \/ d < pMin[1] THEN d ELSE pMin[1]]
                 /\ pMax' = [pMax EXCEPT ![1] = IF ~p1HasReg \/ d > pMax[1] THEN d ELSE pMax[1]]
                 /\ UNCHANGED <<np, sep>>
       ELSE \* P1Last was pMax[1]; removing it either leaves page 1 empty or shrinks pMax[1] to remMax
            \E hadOther \in BOOLEAN :
              /\ (hadOther => (pMin[1] <= remMax /\ remMax <= pMax[1]))
              /\ IF np >= 2 /\ d > sep[2]
                 THEN /\ hasLo' = TRUE /\ loOid' = d
                      /\ p1HasReg' = hadOther
                      /\ pMin' = [pMin EXCEPT ![1] = IF hadOther THEN pMin[1] ELSE 0]
                      /\ pMax' = [pMax EXCEPT ![1] = IF hadOther THEN remMax ELSE 0]
                      /\ UNCHANGED <<np, sep>>
                 ELSE /\ hasLo' = FALSE /\ loOid' = 0
                      /\ p1HasReg' = TRUE
                      /\ pMin' = [pMin EXCEPT ![1] = IF ~hadOther \/ d < pMin[1] THEN d ELSE pMin[1]]
                      /\ pMax' = [pMax EXCEPT ![1] = IF ~hadOther \/ d > remMax THEN d ELSE remMax]
                      /\ UNCHANGED <<np, sep>>

\* 8. Retry removes the leftover from page 1 (found by btree_ovf_find_swap_leftover)
RetryRemoveLo ==
  /\ np >= 1 /\ hasLo
  /\ IF p1HasReg
     THEN /\ hasLo' = FALSE /\ loOid' = 0
          /\ UNCHANGED <<np, pMin, pMax, sep, p1HasReg>>
     ELSE \* page 1 held only the leftover -> page 1 is freed, page 2 becomes new page 1
          /\ np' = np - 1
          /\ pMin' = ShiftL(pMin, 1)
          /\ pMax' = ShiftL(pMax, 1)
          /\ sep' = ShiftL(sep, 1)
          /\ p1HasReg' = (np >= 2)
          /\ hasLo' = FALSE /\ loOid' = 0

\* 9. Remove a regular object (keeping page non-empty, or freeing the page)
RemoveRegStay ==
  \E r \in Pages, newMin, newMax \in Int :
    /\ r <= np
    /\ (r = 1 => p1HasReg)
    /\ pMin[r] <= newMin /\ newMin <= newMax /\ newMax <= pMax[r]
    /\ pMin' = [pMin EXCEPT ![r] = newMin]
    /\ pMax' = [pMax EXCEPT ![r] = newMax]
    /\ UNCHANGED <<np, sep, p1HasReg, hasLo, loOid>>

RemoveP1RegEmpty ==
  /\ np >= 1 /\ p1HasReg
  /\ IF hasLo
     THEN /\ p1HasReg' = FALSE
          /\ pMin' = [pMin EXCEPT ![1] = 0]
          /\ pMax' = [pMax EXCEPT ![1] = 0]
          /\ UNCHANGED <<np, sep, hasLo, loOid>>
     ELSE /\ np' = np - 1
          /\ pMin' = ShiftL(pMin, 1)
          /\ pMax' = ShiftL(pMax, 1)
          /\ sep' = ShiftL(sep, 1)
          /\ p1HasReg' = (np >= 2)
          /\ hasLo' = FALSE /\ loOid' = 0

RemoveOtherPage ==
  \E r \in Pages :
    /\ r >= 2 /\ r <= np
    /\ np' = np - 1
    /\ sep' = ShiftL(sep, r)
    /\ \* If page 2 was removed and hasLo was TRUE, loOid may now be <= new sep[2] (or np' = 1),
       \* in which case it ceases to be an out-of-order leftover and joins page 1's regular objects.
       IF r = 2 /\ hasLo /\ (np' < 2 \/ loOid <= sep'[2])
       THEN /\ hasLo' = FALSE /\ loOid' = 0
            /\ p1HasReg' = TRUE
            /\ pMin' = [ShiftL(pMin, r) EXCEPT ![1] = IF ~p1HasReg \/ loOid < pMin[1] THEN loOid ELSE pMin[1]]
            /\ pMax' = [ShiftL(pMax, r) EXCEPT ![1] = IF ~p1HasReg \/ loOid > pMax[1] THEN loOid ELSE pMax[1]]
       ELSE /\ pMin' = ShiftL(pMin, r)
            /\ pMax' = ShiftL(pMax, r)
            /\ UNCHANGED <<p1HasReg, hasLo, loOid>>

\* 10. COMPACT partial pull / full merge with CBRD-27973 guard (P1Last <= pMin[2] when r = 1)
CompactRedist ==
  \E r \in Pages, movedMax, newMin \in Int :
    /\ r >= 1 /\ r < np
    /\ (r = 1 => P1Last <= pMin[2])
    /\ pMin[r + 1] <= movedMax /\ movedMax < newMin /\ newMin <= pMax[r + 1]
    /\ sep' = [sep EXCEPT ![r + 1] = newMin]
    /\ IF r = 1
       THEN \* movedMax >= pMin[2] >= P1Last, and newMin > movedMax >= loOid -> loOid becomes regular!
            /\ p1HasReg' = TRUE
            /\ hasLo' = FALSE /\ loOid' = 0
            /\ pMin' = [pMin EXCEPT ![1] = IF p1HasReg THEN pMin[1] ELSE loOid, ![2] = newMin]
            /\ pMax' = [pMax EXCEPT ![1] = movedMax]
            /\ UNCHANGED np
       ELSE /\ pMin' = [pMin EXCEPT ![r + 1] = newMin]
            /\ pMax' = [pMax EXCEPT ![r] = movedMax]
            /\ UNCHANGED <<np, p1HasReg, hasLo, loOid>>

CompactMerge ==
  \E r \in Pages :
    /\ r >= 1 /\ r < np
    /\ (r = 1 => P1Last <= pMin[2])
    /\ np' = np - 1
    /\ sep' = ShiftL(sep, r + 1)
    /\ IF r = 1
       THEN \* page 2 merged into page 1; since loOid <= pMin[2] <= pMax[2] <= sep[3], loOid becomes regular!
            /\ p1HasReg' = TRUE
            /\ hasLo' = FALSE /\ loOid' = 0
            /\ pMin' = ShiftL([pMin EXCEPT ![1] = IF p1HasReg THEN pMin[1] ELSE loOid], 2)
            /\ pMax' = ShiftL([pMax EXCEPT ![1] = pMax[2]], 2)
       ELSE /\ pMin' = ShiftL(pMin, r + 1)
            /\ pMax' = ShiftL([pMax EXCEPT ![r] = pMax[r + 1]], r + 1)
            /\ UNCHANGED <<p1HasReg, hasLo, loOid>>

Next ==
  \/ AddFirst
  \/ InsertP1
  \/ InsertOther
  \/ GrowRight
  \/ SplitP1KeepLast
  \/ SplitP1NoLeftover
  \/ SplitOther
  \/ LeafSwapCrash
  \/ RetryRemoveLo
  \/ RemoveRegStay
  \/ RemoveP1RegEmpty
  \/ RemoveOtherPage
  \/ CompactRedist
  \/ CompactMerge

Spec == Init /\ [][Next]_<<np, pMin, pMax, sep, p1HasReg, hasLo, loOid>>

(***************************************************************************)
(* Inductive Invariant (each conjunct named for apalache-split)            *)
(***************************************************************************)
InvNpRange == np \in 0..MaxP
InvP1NonEmpty == (np >= 1 => (p1HasReg \/ hasLo)) /\ (np = 0 => (~p1HasReg /\ ~hasLo))
InvLoNeedsTwoPages == hasLo => np >= 2
InvLoAboveSep2 == hasLo => loOid > sep[2]
InvLoAboveP1Reg == (hasLo /\ p1HasReg) => pMax[1] < loOid
InvP1RegBounds == p1HasReg => (pMin[1] <= pMax[1] /\ (np >= 2 => pMax[1] <= sep[2]))
InvOtherBounds == \A r \in Pages : (r >= 2 /\ r <= np) => (sep[r] <= pMin[r] /\ pMin[r] <= pMax[r])
InvOtherUpper == \A r \in Pages : (r >= 2 /\ r < np) => pMax[r] <= sep[r + 1]
InvSepMono == \A r1 \in Pages : \A r2 \in Pages : (2 <= r1 /\ r1 < r2 /\ r2 <= np) => sep[r1] <= sep[r2]
InvUnusedZero == \A r \in Pages : r > np => (pMin[r] = 0 /\ pMax[r] = 0 /\ sep[r] = 0)
InvNoRegZero == (~p1HasReg) => (pMin[1] = 0 /\ pMax[1] = 0)
InvNoLoZero == (~hasLo) => loOid = 0

\* Safety claims as conjuncts of IndInv (cubrid-tla P64):
\* C1/C2: leftover is strictly the max (last) object of page 1 and uniquely above sep[2]
InvLeftoverFindable == hasLo => (loOid > sep[2] /\ (p1HasReg => pMax[1] < loOid))
\* C2/C3: all regular objects across pages 1..np are globally OID-ordered and routable
InvRegularOrdered ==
  /\ (p1HasReg /\ np >= 2 => pMax[1] <= pMin[2])
  /\ \A r \in Pages : (r >= 2 /\ r < np) => pMax[r] <= pMin[r + 1]

IndInv ==
  /\ InvNpRange
  /\ InvP1NonEmpty
  /\ InvLoNeedsTwoPages
  /\ InvLoAboveSep2
  /\ InvLoAboveP1Reg
  /\ InvP1RegBounds
  /\ InvOtherBounds
  /\ InvOtherUpper
  /\ InvSepMono
  /\ InvUnusedZero
  /\ InvNoRegZero
  /\ InvNoLoZero
  /\ InvLeftoverFindable
  /\ InvRegularOrdered

\* Apalache IndInit: draw bounded maps with Gen
IndInit ==
  /\ np \in 0..MaxP
  /\ pMin = Gen(MaxP)
  /\ pMax = Gen(MaxP)
  /\ sep = Gen(MaxP)
  /\ DOMAIN pMin = Pages
  /\ DOMAIN pMax = Pages
  /\ DOMAIN sep = Pages
  /\ p1HasReg \in BOOLEAN
  /\ hasLo \in BOOLEAN
  /\ loOid \in Int
  /\ IndInv
=============================================================================
