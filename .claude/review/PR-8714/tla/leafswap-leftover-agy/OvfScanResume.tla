--------------------------- MODULE OvfScanResume ---------------------------
(***************************************************************************)
(* PR 8714 (CBRD-28214) range scan resume alongside leaf swap leftover,    *)
(* keep_last splits, and COMPACT.                                          *)
(***************************************************************************)
EXTENDS OvfLeftover

CONSTANTS SMutant

ASSUME SMutant \in {"none", "anchor_processed", "stop_empty", "resume_blocked"}

VARIABLES
  spc,     \* "idle" | "susp" (OID buffer full, no latch held) | "done"
  vis,     \* ghost: snapshot-visible objects (at most 1 version per OID)
  ret,     \* objects returned by the scan
  dup,     \* ghost: duplicate return flag
  anchor   \* bts->O_last_oid: OID of last visible chain object accepted, 0 = NULL

svars == <<spc, vis, ret, dup, anchor>>
allvars == <<vars, svars>>
SView == <<View, svars>>

OneVersionPerOid(S) == \A a, b \in S : Oid(a) = Oid(b) => a = b

RECURSIVE Span(_, _, _)
Span(ci, k, cj) ==
  IF ci > cj THEN <<>>
  ELSE SubSeq(data[chain[ci]], k, Len(data[chain[ci]])) \o Span(ci + 1, 1, cj)

ChainIter(V, ci, k, base) ==
  \E cj \in ci..Len(chain) :
    LET seg == Span(ci, k, cj)
        acc == SelectSeq(seg, LAMBDA o : o \in V)
        stop == cj < Len(chain)
        last == IF SMutant = "anchor_processed" THEN Oid(Last(seg))
                ELSE IF acc = <<>> THEN anchor ELSE Oid(Last(acc))
    IN /\ stop => (acc # <<>> \/ SMutant = "stop_empty")
       /\ ret' = base \cup Range(acc)
       /\ dup' = (dup \/ Range(acc) \cap base # {} \/ Len(acc) # Cardinality(Range(acc)))
       /\ anchor' = last
       /\ spc' = IF stop THEN "susp" ELSE "done"

KeyIter(V) ==
  LET lacc == leaf \cap V IN
  IF chain = <<>>
  THEN /\ ret' = ret \cup lacc
       /\ dup' = (dup \/ lacc \cap ret # {})
       /\ anchor' = 0 /\ spc' = "done"
  ELSE /\ anchor = 0
       /\ ChainIter(V, 1, 1, ret \cup lacc)

SStart ==
  /\ spc = "idle"
  /\ Idle
  /\ leaf # {}
  /\ \E V \in SUBSET live :
       /\ OneVersionPerOid(V)
       /\ vis' = V
       /\ KeyIter(V)
  /\ UNCHANGED vars

RECURSIVE FwdFrom(_)
FwdFrom(ci) ==
  IF ci > Len(chain) THEN <<0, 0>>
  ELSE IF Oid(Last(data[chain[ci]])) > anchor
       THEN <<ci, CHOOSE x \in DOMAIN data[chain[ci]] :
                     Oid(data[chain[ci]][x]) > anchor /\ \A y \in 1..(x - 1) : ~(Oid(data[chain[ci]][y]) > anchor)>>
       ELSE FwdFrom(ci + 1)

ResumePoint ==
  IF chain = <<>> THEN <<0, 0>>
  ELSE IF anchor = 0 THEN <<1, 1>>
  ELSE IF hdr[chain[1]] = "N" THEN FwdFrom(1)
  ELSE FwdFrom(IndexOf(chain, dir[Locate(anchor)[1]][Locate(anchor)[2]].pg))

SResume ==
  /\ spc = "susp"
  /\ Idle
  /\ SMutant = "resume_blocked" => leaf = {}
  /\ LET rp == ResumePoint IN
     IF rp[1] = 0
     THEN /\ spc' = "done"
          /\ UNCHANGED <<vars, vis, ret, dup, anchor>>
     ELSE /\ ChainIter(vis, rp[1], rp[2], ret)
          /\ UNCHANGED <<vars, vis>>

Env ==
  /\ spc # "done"
  /\ \/ \E o \in Obj : Insert(o)
     \/ \E o \in Obj \ vis : Remove(o)
     \/ \E o \in Obj : RemoveMiss(o)
     \/ \E o \in Obj : Retry(o)
     \/ ((spc = "idle" \/ leaf \subseteq vis) /\ Pull)
     \/ SwapDone
     \/ CrashRecover
  /\ UNCHANGED svars

SEnd == spc = "done" /\ UNCHANGED allvars

SInit == Init /\ spc = "idle" /\ vis = {} /\ ret = {} /\ dup = FALSE /\ anchor = 0

SNext == SStart \/ SResume \/ Env \/ SEnd

SSpec == SInit /\ [][SNext]_allvars /\ WF_allvars(SResume)

NoDup == ~dup
ExactlyOnce == spc = "done" => ret = vis
ScanFinishes == (spc = "susp") ~> (spc = "done")
NoKeepLastWhileSusp == ~(spc = "susp" /\ "keep_last" \in seen)
=============================================================================
