------------------------ MODULE NumericHashKeyTrace ------------------------
(* Trace validation: is a run of the instrumented head build (e604c3c69 + TLATRACE in scan_open_list_scan,
   scan_build_hash_list_scan, scan_hash_probe_next, qdata_hash_scan_key_float_numeric,
   qdata_hash_scan_float_numeric_value, hjoin_fetch_key and stx_build_hashjoin_proc, MAP.md "Trace validation") a
   behavior of NumericHashKey's operators?  A scan logs its key pair's domains after the plan's conversions (KeyDom)
   and its flag (Open); every NUMERIC value of a floating key logs its form, coefficient, scale and precision (NVal)
   and the precision and hash mht_get_hash_number got (NHash); every key logs its hash (Hash).  A hash join logs its
   inputs' flags (HjFlag) and every floating key value read as it is, before (HjDigits) and after (HjHash) its digits
   are counted.  The build's 32-bit hash is compared through seen: two values the model normalizes to the same digits
   must have logged the same hash, in whatever scan or join they were read. *)
EXTENDS NumericHashKey, NumericHashKeyTraceData, Sequences

CONSTANTS TraceLog
VARIABLES t,   \* events consumed
  pend,        \* the value of the last NVal / HjDigits
  havePend,    \* a value is pending its NHash / HjHash
  lastH,       \* the hash of the last key value ("x0" for a NULL)
  seen         \* [n |-> the digits the model's hash folds, h |-> the hash the build logged]
TVars == <<vars, t, pend, havePend, lastH, seen>>

Ev == TraceLog[t + 1]
NoVal == [f |-> "int", c |-> 0, s |-> 0, p |-> 1]

\* a key's domain as the scan sees it: DB_TYPE_NUMERIC = 22 with precision 40 is floating
EvDom(ty, pr, sc) == IF ty = 22 THEN (IF pr = MaxP THEN FloatDom ELSE [t |-> "fixed", s |-> sc]) ELSE IntDom

TInit ==
  /\ stage = "init" /\ path = "hls" /\ dA = FloatDom /\ dB = FloatDom /\ va = NoVal /\ vb = NoVal /\ fits = FALSE
  /\ dec = NoDec /\ fk = FALSE /\ hA = 0 /\ hB = 0 /\ norm = 0
  /\ t = 0 /\ pend = NoVal /\ havePend = FALSE /\ lastH = "x0" /\ seen = {}

Agrees(n, h) == \A r \in seen : r.n = n => r.h = h

KeyDom ==
  /\ Ev.a = "KeyDom" /\ Ev.i = 0
  /\ stage' = "decided" /\ path' = "hls"
  /\ dec' = [on |-> TRUE, ca |-> "none", cb |-> "none", ra |-> EvDom(Ev.bt, Ev.bp, Ev.bs),
             rb |-> EvDom(Ev.pt, Ev.pp, Ev.ps), cs |-> 0]
  /\ UNCHANGED <<dA, dB, va, vb, fits, fk, hA, hB, norm, pend, havePend, lastH, seen>>

Open ==
  /\ Ev.a = "Open" /\ Ev.n = 1 /\ stage = "decided"
  /\ stage' = "open"
  /\ fk' = FloatKey(dec.ra, dec.rb)
  /\ fk' = (Ev.fk = 1)
  /\ UNCHANGED <<path, dA, dB, va, vb, fits, dec, hA, hB, norm, pend, havePend, lastH, seen>>

NVal ==
  /\ Ev.a = "NVal" /\ path = "hls" /\ fk /\ ~havePend
  /\ pend' = [f |-> IF Ev.fixed = 1 THEN "fixed" ELSE "float", c |-> Ev.coef, s |-> Ev.s, p |-> Ev.p0]
  /\ pend'.s <= 2
  /\ havePend' = TRUE
  /\ UNCHANGED <<vars, lastH, seen>>

NHash ==
  /\ Ev.a = "NHash" /\ havePend
  /\ SetDigits(AsFloat(pend)).p = Ev.p1
  /\ Agrees(FloatKeyHash(pend), Ev.h)
  /\ seen' = seen \cup {[n |-> FloatKeyHash(pend), h |-> Ev.h]}
  /\ lastH' = Ev.h /\ havePend' = FALSE
  /\ UNCHANGED <<vars, pend>>

Other ==
  /\ Ev.a = "Other" /\ Ev.null = 1 /\ fk
  /\ lastH' = "x0"
  /\ UNCHANGED <<vars, pend, havePend, seen>>

Plain ==
  /\ Ev.a = "Plain" /\ ~HeadFloatKey(dec.ra, dec.rb)
  /\ UNCHANGED <<vars, pend, havePend, lastH, seen>>

Hash ==
  /\ Ev.a = "Hash" /\ path = "hls" /\ stage \in {"open", "built", "done"} /\ ~havePend
  /\ fk = (Ev.fk = 1)
  /\ fk => Ev.h = lastH
  /\ stage' = IF Ev.side = "build" THEN "built" ELSE "done"
  /\ UNCHANGED <<path, dA, dB, va, vb, fits, dec, fk, hA, hB, norm, pend, havePend, lastH, seen>>

HjFlag ==
  /\ Ev.a = "HjFlag"
  /\ path' = "hj" /\ stage' = "open" /\ fk' = (Ev.outer = 1 \/ Ev.inner = 1)
  /\ UNCHANGED <<dA, dB, va, vb, fits, dec, hA, hB, norm, pend, havePend, lastH, seen>>

HjDigits ==
  /\ Ev.a = "HjDigits" /\ path = "hj" /\ fk /\ ~havePend
  /\ pend' = [f |-> "float", c |-> Ev.coef, s |-> Ev.s, p |-> Ev.p0]
  /\ pend'.s <= 2
  /\ havePend' = TRUE
  /\ UNCHANGED <<vars, lastH, seen>>

HjHash ==
  /\ Ev.a = "HjHash" /\ path = "hj" /\ havePend
  /\ SetDigits(pend).p = Ev.p1
  /\ Agrees(Mht(SetDigits(pend)), Ev.h)
  /\ seen' = seen \cup {[n |-> Mht(SetDigits(pend)), h |-> Ev.h]}
  /\ lastH' = Ev.h /\ havePend' = FALSE
  /\ UNCHANGED <<vars, pend>>

Logged ==
  /\ t < Len(TraceLog)
  /\ t' = t + 1
  /\ (KeyDom \/ Open \/ NVal \/ NHash \/ Other \/ Plain \/ Hash \/ HjFlag \/ HjDigits \/ HjHash)

TSpec == TInit /\ [][Logged]_TVars
TraceNotDone == t < Len(TraceLog)
=============================================================================
