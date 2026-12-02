---------------------------- MODULE WidthBucket ----------------------------
(***************************************************************************)
(* PR 8478 (CBRD-28024) review model, head 47cf0d54b.  One call of         *)
(* db_width_bucket_calculate_numeric (arithmetic.c) for a BIGINT or        *)
(* NUMERIC operand: v1 the operand, v2..v3 the range, k the bucket count.  *)
(* Numbers are integers in units of the smallest NUMERIC step (scale 252): *)
(* a floating NUMERIC quotient below one unit rounds to 0 without an       *)
(* error.  A ratio of two such numbers is kept to FS (a power of ten)      *)
(* fractional steps, and the NUMERIC -> DOUBLE conversion before floor ()  *)
(* rounds to CS steps (CS < FS).  No concurrency: the function reads its   *)
(* four arguments and writes its result.                                   *)
(***************************************************************************)
EXTENDS Integers

\* apalache-type: MaxV Int
\* apalache-type: MaxK Int
\* apalache-type: FS Int
\* apalache-type: CS Int
\* apalache-type: Mutant Str
\* apalache-type: stage Str
\* apalache-type: v1 Int
\* apalache-type: v2 Int
\* apalache-type: v3 Int
\* apalache-type: k Int
\* apalache-type: res Int
\* apalache-type: err Bool
\* apalache-type: crash Bool
CONSTANTS MaxV, MaxK, FS, CS, Mutant
ASSUME MaxV \in Nat /\ MaxK \in Nat /\ MaxK >= 1 /\ FS \in Nat /\ CS \in Nat /\ CS >= 1 /\ FS >= CS
ASSUME Mutant \in {"none", "merge-base", "width", "desc-compare", "mul-first", "conv-truncate", "env-conv-low"}

VARIABLES stage,  \* "in": arguments read; "done": result written
  v1, v2, v3, k,  \* the arguments
  res,            \* the bucket (0 until done)
  err,            \* the function returned an error
  crash           \* a division by 0 trapped (SIGFPE)
vars == <<stage, v1, v2, v3, k, res, err, crash>>

\* the largest NUMERIC, in units: a subtraction of two arguments never passes it
MaxNum == 2 * MaxV

WidthFormula == Mutant \in {"merge-base", "width"}          \* floor ((v1-v2)/((v3-v2)/k)) + 1
DescCompareV2 == Mutant \in {"merge-base", "desc-compare"}  \* the end of a descending range tested as v2 <= v3
MulFirst == Mutant = "mul-first"                            \* floor ((v1-v2)*k/(v3-v2)) + 1
ConvTruncate == Mutant = "conv-truncate"                    \* the conversion truncates to CS steps
ConvLow == Mutant = "env-conv-low"                          \* the conversion gives one CS step below

\* a >= 0, b > 0: the quotient rounded half up
RoundDiv(a, b) == (2 * a + b) \div (2 * b)

\* numeric_coerce_num_to_double then floor: x in FS steps -> the integer below it
Floor(x) ==
  LET c == IF ConvTruncate THEN (x * CS) \div FS ELSE RoundDiv(x * CS, FS)
      c2 == IF ConvLow /\ c > 0 THEN c - 1 ELSE c
  IN c2 \div CS

\* the formula for n1 (the operand's distance from the start, 0 <= n1) and n2 (the range's width, 0 < n2)
\* @type: (Int, Int, Int) => {res: Int, err: Bool, crash: Bool};
Formula(n1, n2, kk) ==
  IF WidthFormula
  THEN LET w == RoundDiv(n2, kk)
       IN IF w = 0 THEN [res |-> 0, err |-> FALSE, crash |-> TRUE]
          ELSE [res |-> Floor(RoundDiv(n1 * FS, w)) + 1, err |-> FALSE, crash |-> FALSE]
  ELSE IF MulFirst
  THEN IF n1 * kk > MaxNum THEN [res |-> 0, err |-> TRUE, crash |-> FALSE]
       ELSE [res |-> Floor(RoundDiv(n1 * kk * FS, n2)) + 1, err |-> FALSE, crash |-> FALSE]
  ELSE [res |-> Floor(RoundDiv(n1 * FS, n2) * kk) + 1, err |-> FALSE, crash |-> FALSE]

\* @type: (Int) => {res: Int, err: Bool, crash: Bool};
Plain(r) == [res |-> r, err |-> FALSE, crash |-> FALSE]

\* db_width_bucket_calculate_numeric
\* @type: (Int, Int, Int, Int) => {res: Int, err: Bool, crash: Bool};
Outcome(a, b, c, kk) ==
  IF b <= c
  THEN IF a < b THEN Plain(0)
       ELSE IF c <= a THEN Plain(kk + 1)
       ELSE Formula(a - b, c - b, kk)
  ELSE IF b < a THEN Plain(0)
       ELSE IF (IF DescCompareV2 THEN b <= c ELSE a <= c) THEN Plain(kk + 1)
       ELSE Formula(b - a, b - c, kk)

\* the bucket WIDTH_BUCKET defines (the DOUBLE path's, db_width_bucket)
Exact(a, b, c, kk) ==
  IF b <= c
  THEN IF a < b THEN 0 ELSE IF c <= a THEN kk + 1 ELSE ((a - b) * kk) \div (c - b) + 1
  ELSE IF b < a THEN 0 ELSE IF a <= c THEN kk + 1 ELSE ((b - a) * kk) \div (b - c) + 1

Args == (-MaxV)..MaxV

Init ==
  /\ stage = "in"
  /\ v1 \in Args /\ v2 \in Args /\ v3 \in Args /\ k \in 1..MaxK
  /\ res = 0 /\ err = FALSE /\ crash = FALSE

Compute ==
  /\ stage = "in"
  /\ stage' = "done"
  /\ LET o == Outcome(v1, v2, v3, k)
     IN res' = o.res /\ err' = o.err /\ crash' = o.crash
  /\ UNCHANGED <<v1, v2, v3, k>>

\* the next row of the query calls the function again
Again ==
  /\ stage = "done" /\ ~crash
  /\ stage' = "in"
  /\ v1' \in Args /\ v2' \in Args /\ v3' \in Args /\ k' \in 1..MaxK
  /\ res' = 0 /\ err' = FALSE /\ crash' = FALSE

Next == Compute \/ Again
Spec == Init /\ [][Next]_vars

TypeOK ==
  /\ stage \in {"in", "done"}
  /\ v1 \in Args /\ v2 \in Args /\ v3 \in Args /\ k \in 1..MaxK
  /\ res \in Int /\ err \in BOOLEAN /\ crash \in BOOLEAN

\* C1: no call traps
NoCrash == ~crash
\* C2: the bucket is the defined one, without an error
ExactBucket == (stage = "done" /\ ~crash) => (~err /\ res = Exact(v1, v2, v3, k))
\* C3: an operand at or below the end of a descending range gets k + 1
DescBelow == (stage = "done" /\ ~crash /\ v2 > v3 /\ v1 <= v3) => (~err /\ res = k + 1)
\* C4: a call whose range is not empty raises no error
NoError == ~err

Written == stage = "done" => (res = Outcome(v1, v2, v3, k).res /\ err = Outcome(v1, v2, v3, k).err
                              /\ crash = Outcome(v1, v2, v3, k).crash)
Unwritten == stage = "in" => (res = 0 /\ ~err /\ ~crash)

IndInv ==
  /\ TypeOK
  /\ Written
  /\ Unwritten
  /\ NoCrash
  /\ ExactBucket
  /\ DescBelow
  /\ NoError

CInit == MaxV = 3 /\ MaxK = 4 /\ FS = 10000 /\ CS = 100 /\ Mutant = "none"

\* witnesses
NotInRange == ~(stage = "done" /\ v2 < v3 /\ v2 <= v1 /\ v1 < v3 /\ res > 1)
NotDescBelow == ~(stage = "done" /\ v2 > v3 /\ v1 < v3)
\* a boundary whose ratio is not exact (1/3 of the range, 3 buckets) still gets the upper bucket
NotInexactBoundary == ~(stage = "done" /\ v2 < v3 /\ v2 < v1 /\ v1 < v3 /\ ((v1 - v2) * k) % (v3 - v2) = 0
                        /\ ((v1 - v2) * FS) % (v3 - v2) # 0)
NotTinyWidth == ~(stage = "done" /\ v2 < v3 /\ v2 <= v1 /\ v1 < v3 /\ 2 * (v3 - v2) < k)
=============================================================================
