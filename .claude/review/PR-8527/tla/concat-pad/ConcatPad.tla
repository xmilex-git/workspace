------------------------------ MODULE ConcatPad ------------------------------
(***************************************************************************)
(* PR 8527 (CBRD-28108) review model, head eac51e65a.  One FLOAT/DOUBLE ->  *)
(* CHAR(n) conversion (tp_value_convert_float_to_char,                     *)
(* tp_value_convert_double_to_char) and one concatenation of two strings  *)
(* (qstr_concatenate, called by db_string_concatenate).  A string is a     *)
(* record [fx, prec, len, size]: fixed-length or not, its precision, the   *)
(* characters it holds (pad characters present included) and its bytes.   *)
(* A fixed string may hold fewer than prec characters: the pad characters  *)
(* it lacks are written by qstr_concatenate.  ps is the byte size of one  *)
(* pad character in the result codeset (intl_pad_size: 1, EUC-KR 2).  No   *)
(* concurrency: one value, one thread.                                    *)
(***************************************************************************)
EXTENDS Integers

\* apalache-type: MaxLen Int
\* apalache-type: Mutant Str
\* apalache-type: stage Str
\* apalache-type: src Str
\* apalache-type: d Int
\* apalache-type: n Int
\* apalache-type: ps Int
\* apalache-type: a {fx: Bool, prec: Int, len: Int, size: Int}
\* apalache-type: b {fx: Bool, prec: Int, len: Int, size: Int}
\* apalache-type: conv {st: Str, v: {fx: Bool, prec: Int, len: Int, size: Int}}
\* apalache-type: out {rlen: Int, rsize: Int, written: Int, scans: Int}
CONSTANTS MaxLen, Mutant
ASSUME Mutant \in {"none", "merge-base", "no-missing-pad", "base-conv", "pad-as-one", "no-overflow-check",
                   "recount", "pad-as-two"}

VARIABLES stage,  \* "init" -> "conv" -> "cat" -> "done"
  src,            \* where the first operand comes from: "cast" (a FLOAT/DOUBLE cast) or "env" (another producer)
  d,              \* characters of the number string tp_ftoa_buffer / tp_dtoa_buffer made
  n,              \* the CHAR(n) precision of the cast
  ps,             \* pad character bytes of the codeset
  a, b,           \* the two operands of qstr_concatenate
  conv,           \* the conversion's status and value
  out             \* qstr_concatenate's result length, result size (the allocation minus NUL) and bytes written
vars == <<stage, src, d, n, ps, a, b, conv, out>>

HeadConv == Mutant \notin {"merge-base", "base-conv"}
HeadCat  == Mutant \notin {"merge-base", "no-missing-pad"}

Null == [fx |-> FALSE, prec |-> 0, len |-> 0, size |-> 0]
NoOut == [rlen |-> 0, rsize |-> 0, written |-> 0, scans |-> 0]

\* strings with nonpad characters of w bytes and pads pad characters of p bytes
\* @type: (Int) => Set({fx: Bool, prec: Int, len: Int, size: Int});
Strs(p) == {[fx |-> FALSE, prec |-> k, len |-> k, size |-> k * w] : k \in 0..MaxLen, w \in {1, 2}}
           \cup {[fx |-> TRUE, prec |-> pr, len |-> k + q, size |-> k * w + q * p] :
                   pr \in 0..MaxLen, k \in 0..MaxLen, q \in 0..MaxLen, w \in {1, 2}}
\* @type: ({fx: Bool, prec: Int, len: Int, size: Int}) => Bool;
ValidStr(s) == ~s.fx \/ s.len <= s.prec

\* tp_make_char_conversion -> db_char_string_coerce pads the digits to n with the codeset's pad character
Padded(dd, nn, p) == [fx |-> TRUE, prec |-> nn, len |-> nn, size |-> dd + (nn - dd) * p]
\* the conversion a NUMERIC or an INT gets (tp_make_char_conversion): the reference of C1
NumericConv(dd, nn, p) == IF nn < dd THEN [st |-> "overflow", v |-> Null] ELSE [st |-> "ok", v |-> Padded(dd, nn, p)]
\* the conversion of the head (tp_make_char_conversion) or of the merge-base (tp_ftoa_char: no pad)
FloatConv(dd, nn, p) ==
  IF nn < dd /\ Mutant # "no-overflow-check" THEN [st |-> "overflow", v |-> Null]
  ELSE IF HeadConv THEN [st |-> "ok", v |-> IF nn < dd THEN [fx |-> TRUE, prec |-> nn, len |-> nn, size |-> nn]
                                             ELSE Padded(dd, nn, p)]
  ELSE [st |-> "ok", v |-> [fx |-> TRUE, prec |-> nn, len |-> dd, size |-> dd]]

\* @type: ({fx: Bool, prec: Int, len: Int, size: Int}) => Int;
Logical(s) == IF s.fx THEN s.prec ELSE s.len
\* the merge-base's "if (sN_size == 0) sN_size = sN_logical_length"
\* @type: ({fx: Bool, prec: Int, len: Int, size: Int}) => Int;
BaseSize(s) == IF s.size = 0 THEN Logical(s) ELSE s.size
\* @type: ({fx: Bool, prec: Int, len: Int, size: Int}, {fx: Bool, prec: Int, len: Int, size: Int}) => Int;
Missing(x, y) == (Logical(x) - x.len) + (Logical(y) - y.len)
\* qstr_concatenate: the allocation it records as *result_size and the bytes its copies and pads write
\* @type: ({fx: Bool, prec: Int, len: Int, size: Int}, {fx: Bool, prec: Int, len: Int, size: Int}, Int) => {rlen: Int, rsize: Int, written: Int, scans: Int};
CatOf(x, y, p) ==
  LET rsize == IF ~HeadCat THEN BaseSize(x) + BaseSize(y)
               ELSE IF Mutant = "pad-as-one" THEN x.size + y.size + Missing(x, y)
               ELSE IF Mutant = "pad-as-two" THEN x.size + y.size + Missing(x, y) * 2
               ELSE x.size + y.size + Missing(x, y) * p
      scans == (IF x.fx /\ y.fx THEN 2 ELSE 0) + (IF Mutant = "recount" THEN 2 ELSE 0)
  IN [rlen |-> Logical(x) + Logical(y), rsize |-> rsize,
      written |-> x.size + y.size + Missing(x, y) * p, scans |-> scans]

Init ==
  /\ stage = "init" /\ src \in {"cast", "env"} /\ d \in 1..MaxLen /\ n \in 0..MaxLen /\ ps \in {1, 2}
  /\ a = Null /\ b \in {s \in Strs(ps) : ValidStr(s)} /\ conv = [st |-> "none", v |-> Null] /\ out = NoOut

\* tp_value_convert_{float,double}_to_char, or another producer of a fixed string (A1: the PR names B-tree
\* separator keys; any fixed string of the codeset)
Convert ==
  /\ stage = "init"
  /\ IF src = "cast"
       THEN /\ conv' = FloatConv(d, n, ps)
            /\ a' = conv'.v
            /\ stage' = IF conv'.st = "ok" THEN "conv" ELSE "done"
       ELSE /\ a' \in {s \in Strs(ps) : ValidStr(s) /\ s.fx}
            /\ conv' = conv
            /\ stage' = "conv"
  /\ UNCHANGED <<src, d, n, ps, b, out>>

\* db_string_concatenate -> qstr_concatenate (either operand order is the same arithmetic)
Concat ==
  /\ stage = "conv"
  /\ out' = CatOf(a, b, ps)
  /\ stage' = "done"
  /\ UNCHANGED <<src, d, n, ps, a, b, conv>>

Done == stage = "done" /\ UNCHANGED vars
Next == Convert \/ Concat \/ Done
Spec == Init /\ [][Next]_vars

----------------------------------------------------------------------------
\* C2: qstr_concatenate writes no byte past the bytes it allocated before the NUL
NoOverrun == stage = "done" /\ out # NoOut => out.written <= out.rsize
\* C3: the result's recorded size is the bytes written (no unwritten byte is part of the value)
SizeExact == stage = "done" /\ out # NoOut => out.rsize = out.written
\* C1: a FLOAT/DOUBLE cast to CHAR(n) is the value a NUMERIC cast gets: n characters padded with the codeset's pad
PadEquiv == src = "cast" /\ stage # "init" => conv = NumericConv(d, n, ps)
\* C4: the fix scans no string to count its bytes again (CBRD-24850): only the fixed branch's two partial counts
NoRecount == stage = "done" /\ out # NoOut => out.scans = (IF a.fx /\ b.fx THEN 2 ELSE 0)

StrAll == Strs(1) \cup Strs(2)
TypeOK ==
  /\ stage \in {"init", "conv", "done"}
  /\ src \in {"cast", "env"} /\ d \in 1..MaxLen /\ n \in 0..MaxLen /\ ps \in {1, 2}
  /\ a \in StrAll
  /\ b \in StrAll
  /\ conv \in [st : {"none", "ok", "overflow"}, v : StrAll]
  /\ out \in [rlen : 0..(2 * MaxLen), rsize : 0..(20 * MaxLen), written : 0..(20 * MaxLen), scans : 0..4]

\* stage conjuncts: what each stage holds
StageInit == stage = "init" => a = Null /\ out = NoOut /\ conv.st = "none"
StageConv == stage = "conv" => out = NoOut /\ ValidStr(a) /\ a.fx
                               /\ (src = "cast" => conv.st = "ok" /\ a = conv.v)
StageB == ValidStr(b)
StageCast == src = "cast" /\ stage = "done" /\ out # NoOut => conv.st = "ok" /\ a = conv.v

IndInv ==
  /\ TypeOK
  /\ StageInit
  /\ StageConv
  /\ StageB
  /\ StageCast
  /\ NoOverrun
  /\ SizeExact
  /\ PadEquiv
  /\ NoRecount

\* witnesses
NotUnpaddedFromEnv == ~(stage = "done" /\ src = "env" /\ a.len < a.prec /\ out # NoOut)
NotEucKrPad == ~(stage = "done" /\ ps = 2 /\ Missing(a, b) > 0)
NotOverflow == ~(conv.st = "overflow")
NotVarBranch == ~(stage = "done" /\ out # NoOut /\ ~(a.fx /\ b.fx))

CInit ==
  /\ MaxLen = 3
  /\ Mutant = "none"
=============================================================================
