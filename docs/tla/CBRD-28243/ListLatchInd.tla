---------------------------- MODULE ListLatchInd ----------------------------
(* Apalache's inductive check of ListLatch's IndInv. IndInit draws every variable with Gen and keeps the states
   IndInv admits; NEXT is ListLatch's Next. The role set and the number of pages stay fixed (2 workers, 3 tuple
   pages and the continuation page); the rows of a page and the jumps of a probe range over every natural. *)
EXTENDS ListLatch, Apalache

CInit ==
  /\ Workers = {"w1", "w2"} /\ NPage = 3 /\ Rows \in Nat /\ Rows >= 1 /\ MaxJump \in Nat
  /\ Kinds = {"join_seq", "join_jump", "subq_seq"} /\ HasOvf = TRUE /\ MainHolds = TRUE /\ Faults = TRUE
  /\ ModeReset = "R" /\ ModeSubq = "R" /\ ModeOvf = "R" /\ ModeMain = "R"

IndInit ==
  /\ pc = Gen(4) /\ cnt = Gen(4) /\ pmode = Gen(4) /\ wantP = Gen(4) /\ wantM = Gen(4) /\ wantC = Gen(4)
  /\ qpos = Gen(4) /\ resume = Gen(4) /\ nextp = Gen(1) /\ outer = Gen(4) /\ cur = Gen(4) /\ tgt = Gen(4)
  /\ row = Gen(4) /\ reset = Gen(4) /\ kind = Gen(4) /\ jumps = Gen(4) /\ ovfUsed = Gen(4) /\ ret = Gen(4)
  /\ DOMAIN pc = Threads /\ DOMAIN cnt = Threads /\ DOMAIN pmode = Pages /\ DOMAIN wantP = Threads
  /\ DOMAIN wantM = Threads /\ DOMAIN wantC = Threads /\ DOMAIN qpos = Threads /\ DOMAIN resume = Threads
  /\ DOMAIN outer = Threads /\ DOMAIN cur = Threads /\ DOMAIN tgt = Threads /\ DOMAIN row = Threads
  /\ DOMAIN reset = Threads /\ DOMAIN kind = Threads /\ DOMAIN jumps = Threads /\ DOMAIN ovfUsed = Threads
  /\ DOMAIN ret = Threads
  /\ \A t \in Threads : DOMAIN cnt[t] = Pages
  /\ IndInv
=============================================================================
