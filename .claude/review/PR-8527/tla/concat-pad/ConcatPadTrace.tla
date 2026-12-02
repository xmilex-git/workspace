--------------------------- MODULE ConcatPadTrace ---------------------------
(* Trace validation: is a run of the instrumented head build (eac51e65a + TLATRACE in
   tp_value_convert_float_to_char, tp_value_convert_double_to_char and both result branches of
   qstr_concatenate, MAP.md "Trace validation") a behavior of ConcatPad's operators?  A conversion logs the
   number string's length (Digits), then the target precision, the status (0 DOMAIN_COMPATIBLE, 2
   DOMAIN_OVERFLOW) and the value's characters and bytes (Conv); the pad byte size of the cast's codeset is left
   open (1 or 2).  A concatenation logs both operands (fixed or not, characters, bytes, precision), the codeset's
   pad size, and the result length, the bytes it allocated before the NUL and the bytes its copies and pads wrote
   (Cat). *)
EXTENDS ConcatPad, ConcatPadTraceData, Sequences

CONSTANTS TraceLog
VARIABLES t,   \* events consumed
  pd           \* the digits of the last Digits event (0: none pending)
TVars == <<vars, t, pd>>

Ev == TraceLog[t + 1]

TInit ==
  /\ stage = "init" /\ src = "cast" /\ d = 1 /\ n = 0 /\ ps = 1 /\ a = Null /\ b = Null
  /\ conv = [st |-> "none", v |-> Null] /\ out = NoOut
  /\ t = 0 /\ pd = 0

TDigits ==
  /\ Ev.a = "Digits" /\ pd = 0 /\ Ev.len > 0
  /\ pd' = Ev.len
  /\ UNCHANGED vars

\* Convert with src = "cast": the head's conversion is the NUMERIC one and the log shows it
TConv ==
  /\ Ev.a = "Conv" /\ pd > 0
  /\ \E p \in {1, 2} :
       LET c == FloatConv(pd, Ev.prec, p) IN
       /\ c = NumericConv(pd, Ev.prec, p)
       /\ IF c.st = "ok" THEN Ev.st = 0 /\ c.v.len = Ev.outlen /\ c.v.size = Ev.outsize
          ELSE Ev.st = 2 /\ Ev.outlen = -1
       /\ conv' = c /\ ps' = p
  /\ src' = "cast" /\ d' = pd /\ n' = Ev.prec /\ a' = conv'.v /\ out' = NoOut
  /\ stage' = IF conv'.st = "ok" THEN "conv" ELSE "done"
  /\ pd' = 0
  /\ UNCHANGED b

\* Concat over the two logged operands: the head's arithmetic gives the logged allocation and writes, and the
\* writes fit the allocation (C2) and are the recorded size (C3)
TCat ==
  /\ Ev.a = "Cat" /\ pd = 0
  /\ LET x == [fx |-> Ev.f1 = 1, prec |-> IF Ev.f1 = 1 THEN Ev.p1 ELSE Ev.l1, len |-> Ev.l1, size |-> Ev.z1]
         y == [fx |-> Ev.f2 = 1, prec |-> IF Ev.f2 = 1 THEN Ev.p2 ELSE Ev.l2, len |-> Ev.l2, size |-> Ev.z2]
         o == CatOf(x, y, Ev.ps)
     IN /\ ValidStr(x) /\ ValidStr(y)
        /\ (Ev.br = "ff") = (x.fx /\ y.fx)
        /\ o.rlen = Ev.rlen /\ o.rsize = Ev.rsize /\ o.written = Ev.written
        /\ o.written <= o.rsize /\ o.rsize = o.written
        \* the cast value of the conversion just logged reaches qstr_concatenate as it was made
        /\ stage = "conv" =>
             /\ x.fx /\ x.prec = n => x = conv.v /\ Ev.ps = ps
             /\ y.fx /\ y.prec = n => y = conv.v /\ Ev.ps = ps
        /\ a' = x /\ b' = y /\ out' = o /\ ps' = Ev.ps
  /\ stage' = "done"
  /\ UNCHANGED <<src, d, n, conv, pd>>

Logged ==
  /\ t < Len(TraceLog)
  /\ t' = t + 1
  /\ (TDigits \/ TConv \/ TCat)

TSpec == TInit /\ [][Logged]_TVars
TraceNotDone == t < Len(TraceLog)
=============================================================================
