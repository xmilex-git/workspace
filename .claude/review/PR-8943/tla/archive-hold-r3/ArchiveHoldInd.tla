---------------------------- MODULE ArchiveHoldInd ----------------------------
(* Apalache's inductive check of ArchiveHold!IndInv: IndInit draws every variable (functions and records with
   Gen, then their domains as predicates, P71) and keeps the states IndInv holds on. *)
EXTENDS ArchiveHold, Apalache

IndInit ==
  /\ cl = Gen(N) /\ kd = Gen(N) /\ cc = Gen(N) /\ closing = Gen(N) /\ tr = Gen(N)
  /\ own = Gen(N) /\ low = Gen(N) /\ hd = Gen(N) /\ intr = Gen(N) /\ inh = Gen(N)
  /\ st = Gen(N) /\ hs = Gen(N) /\ nhs \in 1..(MaxTr + 1) /\ abSlot = Gen(2) /\ abHd = Gen(MaxTr)
  /\ wk \in BOOLEAN /\ lft \in 0..MaxArv /\ slotLost \in BOOLEAN
  /\ nw = Gen(MaxArv) /\ rT = Gen(2) /\ rN = Gen(2) /\ lastN = Gen(MaxTr) /\ lastK = Gen(MaxTr)
  /\ js = Gen(1) /\ ju = Gen(1)
  /\ ncid \in 1..(MaxCid + 1) /\ ntr \in 1..(MaxTr + 1) /\ nid \in 1..(MaxId + 1)
  /\ cur \in 1..MaxArv /\ del \in 1..MaxArv /\ syscr \in 1..MaxArv
  /\ vf \in 1..MaxArv /\ vc \in 1..MaxArv /\ bB \in 0..MaxArv /\ bM \in 0..(MaxId + 1)
  /\ mpc \in {"idle", "w0", "w12", "w1", "w2"} /\ mOv \in 0..(MaxId + 1)
  /\ pc \in {"idle", "p13", "p1", "p2", "p3", "p4", "p5", "p6", "r1", "r3", "r4", "r5", "end"}
  /\ vfp \in 0..MaxArv /\ rb \in 0..MaxArv /\ bm \in 0..(MaxId + 1) /\ si \in 0..N /\ sTr \in 0..MaxTr
  /\ sMv \in 0..(MaxId + 1) /\ ui \in 0..N /\ uTr \in 0..MaxTr /\ uHd \in 0..MaxArv
  /\ slot \in Slots /\ nmC \in 0..MaxCid /\ nmA \in BOOLEAN /\ res \in BOOLEAN /\ hitOk \in BOOLEAN /\ hitW \in BOOLEAN
  /\ noted \in SUBSET (1..MaxTr) /\ ab \in SUBSET (1..MaxTr) /\ abK \in SUBSET Slots
  /\ precDrop \in BOOLEAN /\ lagSkip \in BOOLEAN /\ badHolder \in BOOLEAN /\ badNew \in BOOLEAN
  /\ badConn \in BOOLEAN /\ badKind \in BOOLEAN /\ bad1435 \in BOOLEAN /\ silent \in BOOLEAN
  /\ badReader \in BOOLEAN /\ badOne \in BOOLEAN /\ badTie \in BOOLEAN /\ badMax \in BOOLEAN /\ dup \in BOOLEAN
  /\ badOrder \in BOOLEAN /\ ranAt \in 0..MaxArv
  /\ IndInv
=============================================================================
