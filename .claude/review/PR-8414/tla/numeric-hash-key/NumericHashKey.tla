--------------------------- MODULE NumericHashKey ---------------------------
(***************************************************************************)
(* PR 8414 (CBRD-27798) review model, head e604c3c69.  One key pair of a   *)
(* hash list scan (path "hls") or of a hash join (path "hj"), one build    *)
(* value and one probe value that compare equal: XASL generation decides   *)
(* the pair's conversions (pt_hash_key_domain, pt_decide_hash_list_keys;   *)
(* domain_decide_hash_join_key), the scan decides at open whether the pair *)
(* hashes in a floating NUMERIC (qdata_hash_scan_has_float_numeric_key),   *)
(* and the build and the probe hash their value.  A NUMERIC value is a     *)
(* record [f, c, s, p]: fixed or floating form, coefficient, scale, and    *)
(* the precision mht_get_hash_number reads (the domain's for a fixed       *)
(* value, the header's for a floating one).  MaxP stands for 40 digits,    *)
(* FixP for the 38 of a fixed NUMERIC.  No concurrency: the decisions are  *)
(* in the plan, the hash reads one value.                                  *)
(***************************************************************************)
EXTENDS Integers

\* apalache-type: Coefs Set(Int)
\* apalache-type: Scales Set(Int)
\* apalache-type: MaxP Int
\* apalache-type: FixP Int
\* apalache-type: ExactMax Int
\* apalache-type: SMax Int
\* apalache-type: Mutant Str
\* apalache-type: stage Str
\* apalache-type: path Str
\* apalache-type: dA {t: Str, s: Int}
\* apalache-type: dB {t: Str, s: Int}
\* apalache-type: va {f: Str, c: Int, s: Int, p: Int}
\* apalache-type: vb {f: Str, c: Int, s: Int, p: Int}
\* apalache-type: fits Bool
\* apalache-type: dec {on: Bool, ca: Str, cb: Str, ra: {t: Str, s: Int}, rb: {t: Str, s: Int}, cs: Int}
\* apalache-type: fk Bool
\* apalache-type: hA Int
\* apalache-type: hB Int
\* apalache-type: norm Int
CONSTANTS Coefs, Scales, MaxP, FixP, ExactMax, SMax, Mutant
ASSUME Mutant \in {"none", "merge-base", "no-fixed-to-float", "no-set-digits", "no-two-fixed", "probe-plain",
                   "always-float", "hj-no-digits", "env-hj-fixed-value"}

VARIABLES stage,  \* "init" -> "decided" -> "open" -> "built" -> "done"
  path,           \* "hls" | "hj"
  dA, dB,         \* the build and probe keys' domains before any conversion
  va, vb,         \* one build value and one probe value, equal as numbers
  fits,           \* the pair's common fixed NUMERIC has at most 38 digits
  dec,            \* the plan's decision for the pair
  fk,             \* hlsid.float_numeric_key (hls) / the input reads a floating key as it is (hj)
  hA, hB,         \* the hash of the build value and of the probe value
  norm            \* ghost: values hashed by qdata_hash_scan_float_numeric_value
vars == <<stage, path, dA, dB, va, vb, fits, dec, fk, hA, hB, norm>>

P10(n) == IF n <= 0 THEN 1 ELSE IF n = 1 THEN 10 ELSE IF n = 2 THEN 100 ELSE IF n = 3 THEN 1000
          ELSE IF n = 4 THEN 10000 ELSE IF n = 5 THEN 100000 ELSE IF n = 6 THEN 1000000
          ELSE IF n = 7 THEN 10000000 ELSE IF n = 8 THEN 100000000 ELSE 1000000000
Digits(c) == IF c < 10 THEN 1 ELSE IF c < 100 THEN 2 ELSE IF c < 1000 THEN 3 ELSE IF c < 10000 THEN 4
             ELSE IF c < 100000 THEN 5 ELSE IF c < 1000000 THEN 6 ELSE IF c < 10000000 THEN 7
             ELSE IF c < 100000000 THEN 8 ELSE 9
Min(a, b) == IF a < b THEN a ELSE b
Max(a, b) == IF a < b THEN b ELSE a

\* the number a value stands for, times 10^SMax
\* @type: ({f: Str, c: Int, s: Int, p: Int}) => Int;
Scaled(v) == v.c * P10(SMax - v.s)

\* float_numeric_normalize_for_hash, scale > 0: trailing zeros removed, at most the scale (the model's scales stop at 2)
Strip(c, s) == IF s >= 2 /\ c % 100 = 0 THEN c \div 100 ELSE IF s >= 1 /\ c % 10 = 0 THEN c \div 10 ELSE c

\* mht_get_hash_number of a NUMERIC: the digits it folds
\* @type: ({f: Str, c: Int, s: Int, p: Int}) => Int;
Mht(v) ==
  IF v.f # "float" \/ v.s = 0 \/ (v.p = MaxP /\ v.s < 0) THEN v.c
  ELSE IF v.c = 0 THEN 0
  ELSE IF v.s > 0 THEN Strip(v.c, v.s)
  ELSE v.c * P10(Min(-v.s, MaxP - v.p))

\* a DOUBLE key (merge-base): exact up to ExactMax (2^53); past it the same number written in two scales can round
\* to two DOUBLEs, taken here as always apart
\* @type: ({f: Str, c: Int, s: Int, p: Int}) => Int;
DblHash(v) == IF v.c <= ExactMax THEN Scaled(v) ELSE 1000000000 + v.c * 10 + (v.s + 5)

\* qdata_hash_scan_float_numeric_set_digits
\* @type: ({f: Str, c: Int, s: Int, p: Int}) => {f: Str, c: Int, s: Int, p: Int};
SetDigits(v) == IF v.f = "float" /\ v.s < 0 THEN [v EXCEPT !.p = Digits(v.c)] ELSE v
\* FIXED_TO_FLOAT_NUMERIC: the same digits, precision and scale as a floating value
\* @type: ({f: Str, c: Int, s: Int, p: Int}) => {f: Str, c: Int, s: Int, p: Int};
AsFloat(v) == IF v.f = "fixed" THEN [v EXCEPT !.f = "float"] ELSE v

\* qdata_hash_scan_float_numeric_value
\* @type: ({f: Str, c: Int, s: Int, p: Int}) => Int;
FloatKeyHash(v) ==
  LET v1 == IF Mutant = "no-fixed-to-float" THEN v ELSE AsFloat(v)
      v2 == IF Mutant = "no-set-digits" THEN v1 ELSE SetDigits(v1)
  IN Mht(v2)

IntDom == [t |-> "int", s |-> 0]
FloatDom == [t |-> "float", s |-> 0]
DoubleDom == [t |-> "double", s |-> 0]
Doms == {IntDom, FloatDom} \cup {[t |-> "fixed", s |-> s] : s \in Scales}

\* domain_resolve_hash_key: the pair's common domain
\* @type: ({t: Str, s: Int}, {t: Str, s: Int}, Bool) => {t: Str, s: Int};
Common(a, b, f) ==
  IF a = b THEN a
  ELSE IF a.t = "float" \/ b.t = "float" THEN FloatDom
  ELSE IF f THEN [t |-> "fixed", s |-> Max(a.s, b.s)]
  ELSE FloatDom

\* @type: ({t: Str, s: Int}, {t: Str, s: Int}) => Str;
ConvTo(d, com) == IF d = com THEN "none" ELSE com.t

\* pt_hash_key_domain + pt_decide_hash_list_keys (hls), domain_decide_hash_join_key (hj)
\* @type: (Str, {t: Str, s: Int}, {t: Str, s: Int}, Bool) => {on: Bool, ca: Str, cb: Str, ra: {t: Str, s: Int}, rb: {t: Str, s: Int}, cs: Int};
Decide(pth, a, b, f) ==
  LET com == Common(a, b, f)
      asIs == [on |-> TRUE, ca |-> "none", cb |-> "none", ra |-> a, rb |-> b, cs |-> 0]
      conv == [on |-> TRUE, ca |-> ConvTo(a, com), cb |-> ConvTo(b, com), ra |-> com, rb |-> com, cs |-> com.s]
      bothNumeric == a.t # "int" /\ b.t # "int"
      floating == a.t = "float" \/ b.t = "float"
  IN IF a = b THEN asIs
     ELSE IF pth = "hj" THEN conv
     ELSE IF Mutant = "merge-base" /\ com.t = "float"
     THEN IF floating
          THEN [on |-> TRUE, ca |-> "double", cb |-> "double", ra |-> DoubleDom, rb |-> DoubleDom, cs |-> 0]
          ELSE [asIs EXCEPT !.on = FALSE]
     ELSE IF com.t = "float" /\ bothNumeric THEN asIs
     ELSE conv

\* qdata_hash_scan_is_float_numeric_key over the keys' domains after the conversions
\* @type: ({t: Str, s: Int}, {t: Str, s: Int}) => Bool;
HeadFloatKey(ra, rb) ==
  \/ ra.t = "float" \/ rb.t = "float"
  \/ ra.t = "fixed" /\ rb.t = "fixed" /\ ra.s # rb.s
\* @type: ({t: Str, s: Int}, {t: Str, s: Int}) => Bool;
FloatKey(ra, rb) ==
  IF Mutant = "always-float" THEN TRUE
  ELSE IF Mutant = "no-two-fixed" THEN ra.t = "float" \/ rb.t = "float"
  ELSE HeadFloatKey(ra, rb)

\* the key value the hash reads: the row's value converted as the plan decided
\* @type: (Str, {f: Str, c: Int, s: Int, p: Int}, Str, Int) => {f: Str, c: Int, s: Int, p: Int};
KeyValue(pth, v, c, cs) ==
  IF c = "none" THEN v
  ELSE IF c = "fixed" THEN [f |-> "fixed", c |-> v.c * P10(cs - v.s), s |-> cs, p |-> FixP]
  ELSE IF c = "double" THEN [v EXCEPT !.f = "double"]
  ELSE IF v.f = "int" THEN [f |-> "float", c |-> v.c, s |-> 0, p |-> Digits(v.c)]
  \* a fixed value converted to floating keeps its domain's precision, unless a hash join converts a negative scale
  \* (DB_HJOIN_NUMERIC_PRECISION_DEFERRED counts the digits)
  ELSE IF pth = "hj" /\ v.s < 0 THEN [f |-> "float", c |-> v.c, s |-> v.s, p |-> Digits(v.c)]
  ELSE [v EXCEPT !.f = "float"]

\* @type: ({f: Str, c: Int, s: Int, p: Int}) => Bool;
IsNumeric(v) == v.f = "fixed" \/ v.f = "float"

\* the hash of one side: scan_build_hash_list_scan / scan_hash_probe_next (hls), hjoin_fetch_key + qdata_hash_scan_key (hj)
\* @type: (Str, {f: Str, c: Int, s: Int, p: Int}, Str, Int, {t: Str, s: Int}, Bool, Bool) => Int;
SideHash(pth, v, c, cs, rd, flag, isProbe) ==
  LET kv == KeyValue(pth, v, c, cs)
  IN IF kv.f = "double" THEN DblHash(kv)
     ELSE IF pth = "hls"
     THEN IF flag /\ IsNumeric(kv) /\ ~(isProbe /\ Mutant = "probe-plain") THEN FloatKeyHash(kv) ELSE Mht(kv)
     ELSE IF c = "none" /\ rd.t = "float" /\ flag /\ Mutant \notin {"hj-no-digits", "merge-base"} THEN Mht(SetDigits(kv)) ELSE Mht(kv)

\* @type: (Str, {f: Str, c: Int, s: Int, p: Int}, Str, Int, Bool, Bool) => Int;
SideNorm(pth, v, c, cs, flag, isProbe) ==
  IF pth = "hls" /\ flag /\ IsNumeric(KeyValue(pth, v, c, cs)) /\ ~(isProbe /\ Mutant = "probe-plain") THEN 1 ELSE 0

FixedCoefs == {c \in Coefs : Digits(c) <= FixP}
\* @type: (Int) => Set({f: Str, c: Int, s: Int, p: Int});
FixedVals(s) == {[f |-> "fixed", c |-> c, s |-> s, p |-> FixP] : c \in FixedCoefs}
\* a floating value of a negative scale may carry the precision of the fixed NUMERIC it came from
FloatVals ==
  {[f |-> "float", c |-> c, s |-> s, p |-> Digits(c)] : c \in Coefs, s \in Scales}
  \cup {[f |-> "float", c |-> c, s |-> s, p |-> FixP] : c \in FixedCoefs, s \in {x \in Scales : x < 0}}
AllFixedVals == {[f |-> "fixed", c |-> c, s |-> s, p |-> FixP] : c \in FixedCoefs, s \in Scales}
\* the values a key of a domain holds: a floating key of a hash list scan also holds fixed values (CONNECT BY PRIOR);
\* a hash join reads its key through the list column's floating domain
\* @type: (Str, {t: Str, s: Int}) => Set({f: Str, c: Int, s: Int, p: Int});
ValsOf(pth, d) ==
  IF d.t = "int" THEN {[f |-> "int", c |-> c, s |-> 0, p |-> Digits(c)] : c \in FixedCoefs}
  ELSE IF d.t = "fixed" THEN FixedVals(d.s)
  ELSE IF pth = "hls" \/ Mutant = "env-hj-fixed-value" THEN FloatVals \cup AllFixedVals
  ELSE FloatVals

\* the pair's values are equal, and a pair that fits converts within the fixed precision
InputOK ==
  /\ path \in {"hls", "hj"}
  /\ dA \in Doms /\ dB \in Doms
  /\ ~(dA.t = "int" /\ dB.t = "int")
  /\ va \in ValsOf(path, dA) /\ vb \in ValsOf(path, dB)
  /\ Scaled(va) = Scaled(vb)
  /\ fits \in BOOLEAN
  /\ fits => LET cs == Max(dA.s, dB.s)
             IN Digits(va.c * P10(cs - va.s)) <= FixP /\ Digits(vb.c * P10(cs - vb.s)) <= FixP

NoDec == [on |-> FALSE, ca |-> "none", cb |-> "none", ra |-> IntDom, rb |-> IntDom, cs |-> 0]

Init ==
  /\ stage = "init"
  /\ InputOK
  /\ dec = NoDec /\ fk = FALSE /\ hA = 0 /\ hB = 0 /\ norm = 0

DecideStep ==
  /\ stage = "init" /\ stage' = "decided"
  /\ dec' = Decide(path, dA, dB, fits)
  /\ UNCHANGED <<path, dA, dB, va, vb, fits, fk, hA, hB, norm>>

OpenStep ==
  /\ stage = "decided" /\ stage' = "open"
  /\ fk' = (dec.on /\ FloatKey(dec.ra, dec.rb))
  /\ UNCHANGED <<path, dA, dB, va, vb, fits, dec, hA, hB, norm>>

Build ==
  /\ stage = "open" /\ stage' = "built"
  /\ hA' = SideHash(path, va, dec.ca, dec.cs, dec.ra, fk, FALSE)
  /\ norm' = norm + SideNorm(path, va, dec.ca, dec.cs, fk, FALSE)
  /\ UNCHANGED <<path, dA, dB, va, vb, fits, dec, fk, hB>>

Probe ==
  /\ stage = "built" /\ stage' = "done"
  /\ hB' = SideHash(path, vb, dec.cb, dec.cs, dec.rb, fk, TRUE)
  /\ norm' = norm + SideNorm(path, vb, dec.cb, dec.cs, fk, TRUE)
  /\ UNCHANGED <<path, dA, dB, va, vb, fits, dec, fk, hA>>

\* the pair is done: the next row is another instance of the same steps
Finished == stage = "done" /\ UNCHANGED vars

Next == DecideStep \/ OpenStep \/ Build \/ Probe \/ Finished
Spec == Init /\ [][Next]_vars

DecSet == {NoDec} \cup {Decide(p, a, b, f) : p \in {"hls", "hj"}, a \in Doms, b \in Doms, f \in BOOLEAN}
Stages == {"init", "decided", "open", "built", "done"}
TypeOK ==
  /\ stage \in Stages
  /\ InputOK
  /\ dec \in DecSet
  /\ fk \in BOOLEAN /\ hA \in Int /\ hB \in Int /\ norm \in 0..2

\* C1, C3: equal values hash alike, so the probe finds the build's row
HashAgree == (stage = "done" /\ dec.on) => hA = hB
\* C2: a scan without a floating NUMERIC key pair hashes as qdata_hash_scan_key does
PlainCost == (stage \in {"built", "done"} /\ path = "hls" /\ ~HeadFloatKey(dec.ra, dec.rb)) => norm = 0
\* C4: every NUMERIC pair is hashed (two fixed NUMERICs past 38 digits, a CONNECT BY PRIOR pair)
Hashed == (stage # "init" /\ path = "hls") => dec.on

Decided == stage # "init" => dec = Decide(path, dA, dB, fits)
Undecided == stage = "init" => (dec = NoDec /\ fk = FALSE /\ hA = 0 /\ hB = 0 /\ norm = 0)
Opened == stage \in {"open", "built", "done"} => fk = (dec.on /\ FloatKey(dec.ra, dec.rb))
Unopened == stage = "decided" => (fk = FALSE /\ hA = 0 /\ hB = 0 /\ norm = 0)
BuiltOK == stage \in {"built", "done"} => hA = SideHash(path, va, dec.ca, dec.cs, dec.ra, fk, FALSE)
Unbuilt == stage = "open" => (hA = 0 /\ hB = 0 /\ norm = 0)
BuiltNorm == stage = "built" => (hB = 0 /\ norm = SideNorm(path, va, dec.ca, dec.cs, fk, FALSE))
ProbedOK == stage = "done" => (hB = SideHash(path, vb, dec.cb, dec.cs, dec.rb, fk, TRUE)
                               /\ norm = SideNorm(path, va, dec.ca, dec.cs, fk, FALSE)
                                         + SideNorm(path, vb, dec.cb, dec.cs, fk, TRUE))

IndInv ==
  /\ TypeOK
  /\ Decided
  /\ Undecided
  /\ Opened
  /\ Unopened
  /\ BuiltOK
  /\ Unbuilt
  /\ BuiltNorm
  /\ ProbedOK
  /\ HashAgree
  /\ PlainCost
  /\ Hashed

CInit ==
  /\ Coefs = {0, 1, 10, 15, 100, 150, 1000, 1500}
  /\ Scales = {-2, -1, 0, 1, 2}
  /\ MaxP = 4 /\ FixP = 3 /\ ExactMax = 99 /\ SMax = 2 /\ Mutant = "none"

\* constant values a cfg cannot write (negative numbers)
MainCoefs == {0, 1, 10, 15, 100, 150, 1000, 1500}
MainScales == {-2, -1, 0, 1, 2}
ScaleCoefs == {0, 1, 7, 10, 15, 70, 100, 150, 700, 1000, 1500, 7000}
ScaleScales == {-3, -2, -1, 0, 1, 2}

\* witnesses
NotMixedForms == ~(stage = "done" /\ path = "hls" /\ fk /\ va.f # vb.f /\ va.s # vb.s /\ va.c # 0)
NotStalePrecision == ~(stage = "done" /\ va.f = "float" /\ va.s < 0 /\ va.p # Digits(va.c) /\ va.c # 0)
NotUnfitFixedPair == ~(stage = "done" /\ path = "hls" /\ dA.t = "fixed" /\ dB.t = "fixed" /\ dA.s # dB.s /\ ~fits)
NotHjAsIsFloat == ~(stage = "done" /\ path = "hj" /\ fk /\ va.c # 0)
NotPlainScan == ~(stage = "done" /\ path = "hls" /\ ~fk /\ va.c # 0)
NotIntConverted == ~(stage = "done" /\ path = "hls" /\ dA.t = "int" /\ dec.ca = "float" /\ va.c # 0)
=============================================================================
