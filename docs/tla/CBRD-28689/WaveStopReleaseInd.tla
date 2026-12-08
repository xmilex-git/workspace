--------------------- MODULE WaveStopReleaseInd ---------------------
(* Apalache's inductive check of WaveStopRelease's IndInv for the recommended option (Fix "revert_barrier", Mutant
   "none"): two workers, one leader, one writer (C2..C4 are properties of each worker; three workers run in TLC's
   scale cfg); any number of probe records, rows, waves, writer operations, any LIMIT range and fault budget, every
   subset of the faults and the inner kinds. Apalache only. *)
EXTENDS WaveStopRelease, Apalache

\* the role sets and the options are fixed; the integer bounds stay open
CInit ==
  /\ Workers = {"a", "b"} /\ Leaders = {"l"} /\ Writers = {"u"}
  /\ NRec \in Nat /\ NRec >= 1 /\ NRows \in Nat /\ NRows >= 1 /\ NWaves \in Nat /\ NWaves >= 1
  /\ LimitMin \in Nat /\ LimitMin >= 1 /\ LimitMax \in Nat /\ LimitMax >= LimitMin
  /\ MaxW \in Nat /\ MaxW >= 0 /\ MaxFault \in Nat /\ MaxFault >= 0
  /\ InnerKinds \in SUBSET {"index_keep", "heap_fixed"} /\ InnerKinds # {}
  /\ Faults \in SUBSET {"error", "timeout"}
  /\ Fix = "revert_barrier" /\ Mutant = "none"

IndInit ==
  /\ pc = Gen(4) /\ hold = Gen(4) /\ pmode = Gen(1) /\ wantM = Gen(4) /\ qpos = Gen(4) /\ resume = Gen(4)
  /\ kind = Gen(1) /\ limit = Gen(1) /\ r = Gen(2) /\ recLeft = Gen(1) /\ drawn = Gen(1)
  /\ irq = Gen(1) /\ pending = Gen(1) /\ gen = Gen(1) /\ myGen = Gen(2) /\ stageDone = Gen(1) /\ wavesLeft = Gen(1)
  /\ ops = Gen(1) /\ faults = Gen(1)
  /\ IndInv
=============================================================================
