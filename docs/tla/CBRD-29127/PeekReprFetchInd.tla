--------------------------- MODULE PeekReprFetchInd ---------------------------
(* Apalache's inductive check of PeekReprFetch's IndInv on the settled design.
   CInit fixes the role sets (three rows, two representations) and the design's
   constants, and leaves MaxEnv over every natural and EvalReads, Cacheable,
   LastCached, NeedsVec, ProjReads, Undecodable ({} | {A}), FI (none | miss) and Faults over both values.
   IndInit draws every variable with Gen; IndInv bounds them.
   Checked by Apalache only (EXTENDS Apalache). *)
EXTENDS PeekReprFetch, Apalache

CInit ==
  /\ N = 3 /\ ReprSet = {"L", "A"} /\ Paths = {"row", "batch"}
  /\ InCall = "producer" /\ RowCheck = "frame_lsa" /\ BatchFix = "hit" /\ EvalCheck = FALSE
  /\ EvalReads \in BOOLEAN /\ PlanFilter = TRUE /\ Cacheable \in BOOLEAN /\ LastCached \in BOOLEAN
  /\ NeedsVec \in BOOLEAN /\ ProjReads \in BOOLEAN /\ Undecodable \in {{}, {"A"}} /\ FI \in {"none", "miss"}
  /\ Faults \in BOOLEAN /\ Decache = FALSE /\ MaxEnv \in Nat /\ Mutant = "none"

IndInit ==
  /\ path = Gen(1) /\ repr = Gen(3) /\ qual = Gen(3)
  /\ frame = Gen(1) /\ lsa = Gen(1) /\ fixed = Gen(1) /\ flag = Gen(1) /\ envLeft = Gen(1)
  /\ ccache = Gen(2) /\ acache = Gen(2) /\ plan = Gen(2) /\ learnStop = Gen(1) /\ pins = Gen(2)
  /\ pc = Gen(1) /\ r = Gen(1) /\ j = Gen(1) /\ coll = Gen(1) /\ cs = Gen(1) /\ rowStart = Gen(1) /\ sel = Gen(3)
  /\ ptr = Gen(3) /\ ref = Gen(1) /\ mode = Gen(1) /\ vptr = Gen(2) /\ vecp = Gen(1) /\ rd = Gen(1)
  /\ emitted = Gen(3) /\ chunkEmitted = Gen(1) /\ stale = Gen(1) /\ copies = Gen(1) /\ fetches = Gen(1)
  /\ badRestart = Gen(1) /\ fbAfterEmit = Gen(1) /\ aborted = Gen(1)
  /\ IndInv
=============================================================================
