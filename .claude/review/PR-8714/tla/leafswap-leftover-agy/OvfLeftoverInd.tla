--------------------------- MODULE OvfLeftoverInd ---------------------------
(***************************************************************************)
(* Inductive model of PR 8714 (CBRD-28214) leaf swap leftover + keep_last  *)
(* splits + compaction guard + zero miss-walk cost over fixed Pages 1..4   *)
(* and symbolic unbounded MaxOid >= 1 (checked via Apalache OvfLeftoverIndA*)
(* and finite-domain TLC).                                                 *)
(***************************************************************************)
EXTENDS Integers, FiniteSets

CONSTANTS MaxOid
\* apalache-type: MaxOid Int

ASSUME MaxOid \in Int /\ MaxOid >= 1

MaxP == 4
Pages == {1, 2, 3, 4}

VARIABLES np,
          hasDir,
          cont,
          sep,
          leaf,
          leftover,
          pendSwap,
          missWalk,
          candOid

\* apalache-type: np Int
\* apalache-type: hasDir Bool
\* apalache-type: cont Int -> Set(Int)
\* apalache-type: sep Int -> Int
\* apalache-type: leaf Int
\* apalache-type: leftover Int
\* apalache-type: pendSwap Bool
\* apalache-type: missWalk Int
\* apalache-type: candOid Int

vars == <<np, hasDir, cont, sep, leaf, leftover, pendSwap, missWalk, candOid>>

(* ShiftR/ShiftL are inlined per field type so Snowcat infers Int->Set(Int) vs Int->Int cleanly *)

Fresh(o) ==
  /\ 1 <= o /\ o <= MaxOid
  /\ o # leaf
  /\ o # leftover
  /\ \A p \in Pages : o \notin cont[p]

Owns(r, o) ==
  /\ r \in Pages /\ r <= np
  /\ r = 1 \/ sep[r] <= o
  /\ IF r < np THEN o < sep[r + 1] ELSE TRUE

Idle == ~pendSwap

Init ==
  /\ np = 0
  /\ hasDir = FALSE
  /\ cont = [p \in Pages |-> {}]
  /\ sep = [p \in Pages |-> 0]
  /\ leaf = 0
  /\ leftover = 0
  /\ pendSwap = FALSE
  /\ missWalk = 0
  /\ candOid \in 1..MaxOid

InitLeaf ==
  /\ Idle
  /\ np = 0 /\ leaf = 0
  /\ Fresh(candOid)
  /\ leaf' = candOid
  /\ UNCHANGED <<np, hasDir, cont, sep, leftover, pendSwap, missWalk>>

RemoveLeafOnly ==
  /\ Idle
  /\ np = 0 /\ leaf # 0
  /\ leaf' = 0
  /\ UNCHANGED <<np, hasDir, cont, sep, leftover, pendSwap, missWalk>>

AddFirst ==
  /\ Idle
  /\ np = 0 /\ leaf # 0
  /\ Fresh(candOid)
  /\ np' = 1
  /\ hasDir' = FALSE
  /\ cont' = [cont EXCEPT ![1] = {candOid}]
  /\ UNCHANGED <<sep, leaf, leftover, pendSwap, missWalk>>

Ins(r) ==
  /\ Idle
  /\ np >= 1
  /\ Fresh(candOid)
  /\ Owns(r, candOid)
  /\ IF r = 1 /\ leftover # 0 /\ candOid > leftover
     THEN /\ cont' = [cont EXCEPT ![1] = (@ \cup {leftover, candOid})]
          /\ leftover' = 0
     ELSE /\ cont' = [cont EXCEPT ![r] = @ \cup {candOid}]
          /\ leftover' = leftover
  /\ UNCHANGED <<np, hasDir, sep, leaf, pendSwap, missWalk>>

SplitKeepLast(B, m) ==
  /\ Idle
  /\ hasDir /\ np \in {2, 3}
  /\ leftover # 0 /\ leftover > sep[2]
  /\ Fresh(candOid) /\ Owns(1, candOid)
  /\ B \subseteq cont[1] /\ B # {} /\ m \in B
  /\ \A b \in B : m <= b
  /\ \A a \in cont[1] \ B, b \in B : a < b
  /\ LET lo == candOid < m
         p1Set == IF lo THEN (cont[1] \ B) \cup {candOid} ELSE cont[1] \ B
         p2Set == IF lo THEN B ELSE B \cup {candOid}
     IN /\ np' = np + 1
        /\ hasDir' = TRUE
        /\ cont' = [i \in Pages |-> IF i = 1 THEN p1Set
                                     ELSE IF i = 2 THEN p2Set
                                     ELSE IF i - 1 <= np THEN cont[i - 1]
                                     ELSE {}]
        /\ sep' = [i \in Pages |-> IF i <= 1 THEN sep[i]
                                    ELSE IF i = 2 THEN m
                                    ELSE IF i - 1 <= np THEN sep[i - 1]
                                    ELSE 0]
        /\ UNCHANGED <<leaf, leftover, pendSwap, missWalk>>

SplitNormal(r, B, m) ==
  /\ Idle
  /\ np \in {1, 2, 3} /\ r \in Pages /\ r <= np
  /\ Fresh(candOid) /\ Owns(r, candOid)
  /\ ~(r = 1 /\ hasDir /\ np >= 2 /\ leftover # 0 /\ leftover > sep[2])
  /\ LET S == IF r = 1 /\ leftover # 0 THEN cont[1] \cup {leftover} ELSE cont[r]
     IN /\ B \subseteq S /\ B # {} /\ (S \ B) # {} /\ m \in B
        /\ \A b \in B : m <= b
        /\ \A a \in S \ B, b \in B : a < b
        /\ LET lo == candOid < m
               p1Set == IF lo THEN (S \ B) \cup {candOid} ELSE S \ B
               p2Set == IF lo THEN B ELSE B \cup {candOid}
           IN /\ np' = np + 1
              /\ hasDir' = TRUE
              /\ cont' = [i \in Pages |-> IF i < r THEN cont[i]
                                           ELSE IF i = r THEN p1Set
                                           ELSE IF i = r + 1 THEN p2Set
                                           ELSE IF i - 1 <= np THEN cont[i - 1]
                                           ELSE {}]
              /\ sep' = [i \in Pages |-> IF i <= r THEN sep[i]
                                          ELSE IF i = r + 1 THEN m
                                          ELSE IF i - 1 <= np THEN sep[i - 1]
                                          ELSE 0]
              /\ leftover' = IF r = 1 THEN 0 ELSE leftover
              /\ UNCHANGED <<leaf, pendSwap, missWalk>>

GrowRight ==
  /\ Idle
  /\ np \in {1, 2, 3}
  /\ Fresh(candOid)
  /\ \A p \in Pages : p <= np => \A a \in cont[p] : a < candOid
  /\ (np = 1 /\ leftover # 0) => leftover < candOid
  /\ np' = np + 1
  /\ hasDir' = TRUE
  /\ cont' = IF np = 1 /\ leftover # 0
             THEN [cont EXCEPT ![1] = cont[1] \cup {leftover}, ![2] = {candOid}]
             ELSE [cont EXCEPT ![np + 1] = {candOid}]
  /\ sep' = [sep EXCEPT ![np + 1] = candOid]
  /\ leftover' = IF np = 1 THEN 0 ELSE leftover
  /\ UNCHANGED <<leaf, pendSwap, missWalk>>

SwapWithLeftover(crashWin) ==
  /\ Idle
  /\ np >= 1 /\ leaf # 0 /\ leftover # 0
  /\ crashWin \in BOOLEAN
  /\ leaf' = leftover
  /\ IF \A a \in cont[1] : a < leaf
     THEN IF crashWin
          THEN /\ leftover' = leaf
               /\ pendSwap' = TRUE
               /\ UNCHANGED <<np, hasDir, cont, sep, missWalk>>
          ELSE /\ leftover' = 0
               /\ pendSwap' = FALSE
               /\ IF cont[1] = {}
                  THEN /\ np' = np - 1
                       /\ hasDir' = (np > 1)
                       /\ cont' = [i \in Pages |-> IF i < np THEN cont[i + 1] ELSE {}]
                       /\ sep' = [i \in Pages |-> IF i = 1 THEN 0 ELSE IF i < np THEN sep[i + 1] ELSE 0]
                  ELSE UNCHANGED <<np, hasDir, cont, sep>>
               /\ UNCHANGED missWalk
     ELSE /\ leftover' = 0
          /\ pendSwap' = FALSE
          /\ cont' = [cont EXCEPT ![1] = IF crashWin THEN cont[1] \cup {leaf} ELSE cont[1]]
          /\ UNCHANGED <<np, hasDir, sep, missWalk>>

SwapFromCont(lst, crashWin) ==
  /\ Idle
  /\ np >= 1 /\ leaf # 0 /\ leftover = 0
  /\ lst \in cont[1] /\ \A a \in cont[1] : a <= lst
  /\ crashWin \in BOOLEAN
  /\ LET rem1 == cont[1] \ {lst} IN
     /\ leaf' = lst
     /\ IF \A a \in rem1 : a < leaf
        THEN IF crashWin
             THEN /\ leftover' = leaf
                  /\ pendSwap' = TRUE
                  /\ cont' = [cont EXCEPT ![1] = rem1]
                  /\ UNCHANGED <<np, hasDir, sep, missWalk>>
             ELSE /\ leftover' = 0
                  /\ pendSwap' = FALSE
                  /\ IF rem1 = {}
                     THEN /\ np' = np - 1
                          /\ hasDir' = (np > 1)
                          /\ cont' = [i \in Pages |-> IF i < np THEN cont[i + 1] ELSE {}]
                          /\ sep' = [i \in Pages |-> IF i = 1 THEN 0 ELSE IF i < np THEN sep[i + 1] ELSE 0]
                     ELSE /\ cont' = [cont EXCEPT ![1] = rem1]
                          /\ UNCHANGED <<np, hasDir, sep>>
                  /\ UNCHANGED missWalk
        ELSE /\ leftover' = 0
             /\ pendSwap' = FALSE
             /\ cont' = [cont EXCEPT ![1] = IF crashWin THEN rem1 \cup {leaf} ELSE rem1]
             /\ UNCHANGED <<np, hasDir, sep, missWalk>>

SwapDone ==
  /\ pendSwap
  /\ leftover # 0
  /\ pendSwap' = FALSE
  /\ leftover' = 0
  /\ IF cont[1] = {}
     THEN /\ np' = np - 1
          /\ hasDir' = (np > 1)
          /\ cont' = [i \in Pages |-> IF i < np THEN cont[i + 1] ELSE {}]
          /\ sep' = [i \in Pages |-> IF i = 1 THEN 0 ELSE IF i < np THEN sep[i + 1] ELSE 0]
     ELSE UNCHANGED <<np, hasDir, cont, sep>>
  /\ UNCHANGED <<leaf, missWalk>>

CrashRecover ==
  /\ pendSwap
  /\ pendSwap' = FALSE
  /\ UNCHANGED <<np, hasDir, cont, sep, leaf, leftover, missWalk>>

RetryLeftover ==
  /\ Idle
  /\ np >= 1 /\ leftover # 0
  /\ leftover' = 0
  /\ IF cont[1] = {}
     THEN /\ np' = np - 1
          /\ hasDir' = (np > 1)
          /\ cont' = [i \in Pages |-> IF i < np THEN cont[i + 1] ELSE {}]
          /\ sep' = [i \in Pages |-> IF i = 1 THEN 0 ELSE IF i < np THEN sep[i + 1] ELSE 0]
     ELSE UNCHANGED <<np, hasDir, cont, sep>>
  /\ UNCHANGED <<leaf, pendSwap, missWalk>>

RemoveCont(r, o) ==
  /\ Idle
  /\ r \in Pages /\ r <= np /\ o \in cont[r]
  /\ LET rem == cont[r] \ {o} IN
     IF rem = {} /\ ~(r = 1 /\ leftover # 0)
     THEN /\ np' = np - 1
          /\ hasDir' = (hasDir /\ np > 1)
          /\ cont' = [i \in Pages |-> IF i < r THEN cont[i]
                                       ELSE IF i < np THEN cont[i + 1]
                                       ELSE {}]
          /\ sep' = [i \in Pages |-> IF i = 1 THEN 0
                                      ELSE IF i < r THEN sep[i]
                                      ELSE IF i < np THEN sep[i + 1]
                                      ELSE 0]
     ELSE /\ cont' = [cont EXCEPT ![r] = rem]
          /\ UNCHANGED <<np, hasDir, sep>>
  /\ UNCHANGED <<leaf, leftover, pendSwap, missWalk>>

RemoveMiss ==
  /\ Idle /\ hasDir
  /\ missWalk' = 0
  /\ UNCHANGED <<np, hasDir, cont, sep, leaf, leftover, pendSwap>>

CompactMerge(r) ==
  /\ Idle /\ hasDir /\ r \in {1, 2, 3} /\ r < np
  /\ (r = 1 /\ leftover # 0) => \A x \in cont[2] : leftover < x
  /\ np' = np - 1
  /\ LET merged == IF r = 1 /\ leftover # 0
                   THEN cont[1] \cup {leftover} \cup cont[2]
                   ELSE cont[r] \cup cont[r + 1]
     IN cont' = [i \in Pages |-> IF i < r THEN cont[i]
                                  ELSE IF i = r THEN merged
                                  ELSE IF i < np THEN cont[i + 1]
                                  ELSE {}]
  /\ sep' = [i \in Pages |-> IF i = 1 THEN 0
                              ELSE IF i < r + 1 THEN sep[i]
                              ELSE IF i < np THEN sep[i + 1]
                              ELSE 0]
  /\ leftover' = IF r = 1 THEN 0 ELSE leftover
  /\ UNCHANGED <<hasDir, leaf, pendSwap, missWalk>>

CompactRedist(r, M, m) ==
  /\ Idle /\ hasDir /\ r \in {1, 2, 3} /\ r < np
  /\ (r = 1 /\ leftover # 0) => \A x \in cont[2] : leftover < x
  /\ M \subseteq cont[r + 1] /\ M # {}
  /\ m \in cont[r + 1] \ M
  /\ \A x \in cont[r + 1] \ M : m <= x
  /\ \A a \in M, x \in cont[r + 1] \ M : a < x
  /\ LET newL == IF r = 1 /\ leftover # 0
                 THEN cont[1] \cup {leftover} \cup M
                 ELSE cont[r] \cup M
     IN cont' = [cont EXCEPT ![r] = newL, ![r + 1] = cont[r + 1] \ M]
  /\ sep' = [sep EXCEPT ![r + 1] = m]
  /\ leftover' = IF r = 1 THEN 0 ELSE leftover
  /\ UNCHANGED <<np, hasDir, leaf, pendSwap, missWalk>>

NextStep ==
  \/ InitLeaf
  \/ RemoveLeafOnly
  \/ AddFirst
  \/ \E r \in Pages : Ins(r)
  \/ \E B \in SUBSET cont[1] : \E m \in B : SplitKeepLast(B, m)
  \/ \E r \in Pages : \E B \in SUBSET (cont[r] \cup (IF r = 1 /\ leftover # 0 THEN {leftover} ELSE {})) : \E m \in B : SplitNormal(r, B, m)
  \/ GrowRight
  \/ \E cw \in BOOLEAN : SwapWithLeftover(cw)
  \/ \E lst \in cont[1], cw \in BOOLEAN : SwapFromCont(lst, cw)
  \/ SwapDone
  \/ CrashRecover
  \/ RetryLeftover
  \/ \E r \in Pages : \E o \in cont[r] : RemoveCont(r, o)
  \/ RemoveMiss
  \/ \E r \in {1, 2, 3} : CompactMerge(r)
  \/ \E r \in {1, 2, 3} : \E M \in SUBSET cont[r + 1] : \E m \in cont[r + 1] \ M : CompactRedist(r, M, m)

TypeOK ==
  /\ np \in {0, 1, 2, 3, 4}
  /\ hasDir \in BOOLEAN
  /\ DOMAIN cont = Pages
  /\ \A r \in Pages : \A x \in cont[r] : 1 <= x /\ x <= MaxOid
  /\ DOMAIN sep = Pages
  /\ \A r \in Pages : 0 <= sep[r] /\ sep[r] <= MaxOid
  /\ 0 <= leaf /\ leaf <= MaxOid
  /\ 0 <= leftover /\ leftover <= MaxOid
  /\ pendSwap \in BOOLEAN
  /\ missWalk = 0
  /\ 1 <= candOid /\ candOid <= MaxOid

Inv_Shape ==
  /\ np = 0 => (~hasDir /\ leftover = 0 /\ ~pendSwap /\ cont[1] = {})
  /\ np >= 1 => (leaf # 0 /\ (cont[1] # {} \/ leftover # 0))
  /\ np >= 2 => hasDir
  /\ ~hasDir => np <= 1
  /\ pendSwap => (np >= 1 /\ leftover # 0)
  /\ \A r \in Pages : (r >= 2 /\ r <= np) => cont[r] # {}
  /\ \A r \in Pages : r > np => (cont[r] = {} /\ sep[r] = 0)
  /\ sep[1] = 0
  /\ \A r \in Pages : (r >= 2 /\ r <= np) => (1 <= sep[r] /\ sep[r] <= MaxOid)

Inv_Disjoint ==
  /\ \A r1, r2 \in Pages : r1 # r2 => cont[r1] \cap cont[r2] = {}
  /\ \A r \in Pages : leaf \notin cont[r] /\ leftover \notin cont[r]
  /\ leaf # 0 => leaf # leftover

Inv_Order ==
  /\ \A r1, r2 \in Pages : (r1 < r2 /\ r2 <= np) => \A a \in cont[r1], b \in cont[r2] : a < b
  /\ \A r \in Pages : (r >= 2 /\ r <= np) => \A a \in cont[r] : sep[r] <= a
  /\ \A r \in Pages : r + 1 <= np => \A a \in cont[r] : a <= sep[r + 1]

Inv_SepBounds ==
  \A r1, r2 \in Pages : (2 <= r1 /\ r1 < r2 /\ r2 <= np) => sep[r1] <= sep[r2]

Inv_LeftoverEnd ==
  leftover # 0 => \A a \in cont[1] : a < leftover

Inv_Routable ==
  /\ \A r \in Pages : (r >= 2 /\ r <= np) => \A a \in cont[r] : sep[r] <= a
  /\ \A r \in Pages : (1 <= r /\ r < np) => \A a \in cont[r] : a <= sep[r + 1]
  /\ (hasDir /\ np >= 2 /\ leftover # 0 /\ leftover > sep[2]) => \A a \in cont[1] : a < leftover

Inv_MissBound ==
  missWalk = 0

IndInv ==
  /\ TypeOK
  /\ Inv_Shape
  /\ Inv_Disjoint
  /\ Inv_Order
  /\ Inv_SepBounds
  /\ Inv_LeftoverEnd
  /\ Inv_Routable
  /\ Inv_MissBound

NextTLC == \E c \in 1..MaxOid : candOid' = c /\ NextStep
SpecTLC == Init /\ [][NextTLC]_vars
=============================================================================
