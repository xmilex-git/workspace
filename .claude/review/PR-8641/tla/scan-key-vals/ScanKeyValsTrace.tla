------------------------- MODULE ScanKeyValsTrace -------------------------
(* Trace validation: is a run of the instrumented head build (792ba31e2 + TLATRACE, MAP.md "Trace validation") a
   behavior of ScanKeyVals?  One log per index scan (the events of one INDX_SCAN_ID, split by its id):
   Make (scan_get_index_oidset at curr_keyno == -1, before the keys are overwritten: the owned key values it is about
   to overwrite), Opened (after check_key_vals: key_cnt, owned values, owned values left above key_cnt), EndKeys (the
   end-of-keys clear: key_cnt, owned values before it), Reset / End / Switch (the caller), each followed by the Clear
   of scan_clear_index_key_vals (curr_keyno, key_cnt, owned values before it).  An owned value is a key1 or key2 with
   need_clear: a key's slot is owned when its values are, so a slot counts two.  Advance and Error are not logged. *)
EXTENDS ScanKeyVals, ScanKeyValsTraceData, Sequences

CONSTANTS TraceLog
VARIABLES i
TVars == <<vars, i>>

Ev == TraceLog[i + 1]
Ev2 == TraceLog[i + 2]
OwnedValues == 2 * Cardinality(Owned)

TInit == Init /\ i = 0

\* the values a Make finds owned are the ones a stopped pass left (the leak)
TMake == Ev.a = "Make" /\ cur = -1 /\ Ev.own = OwnedValues /\ UNCHANGED vars /\ i' = i + 1

TOpened ==
  /\ Ev.a = "Opened" /\ Ev.drop = 0
  /\ Open /\ kc' = Ev.k /\ 2 * Cardinality({j \in Keys : slot'[j] = "own"}) = Ev.own
  /\ i' = i + 1

TEndKeys == Ev.a = "EndKeys" /\ Ev.k = kc /\ Ev.own = OwnedValues /\ EndKeys /\ i' = i + 1

\* the caller's event and the clear it calls, as one step
ClearMatches == Ev2.a = "Clear" /\ Ev2.cur = cur /\ Ev2.own = OwnedValues /\ (cur >= 0 => Ev2.k = kc)
TReset == i + 2 <= Len(TraceLog) /\ Ev.a = "Reset" /\ ClearMatches /\ Reset /\ i' = i + 2
TEnd == i + 2 <= Len(TraceLog) /\ Ev.a = "End" /\ ClearMatches /\ End /\ i' = i + 2
TSwitch == i + 2 <= Len(TraceLog) /\ Ev.a = "Switch" /\ ClearMatches /\ Switch /\ i' = i + 2

\* not logged: a key range read to its end, an error exit, a MIN/MAX scan going backward, a scan started again
THidden == i < Len(TraceLog) /\ (Advance \/ Error \/ GoBackward \/ Start) /\ UNCHANGED i

TNext == (i < Len(TraceLog) /\ (TMake \/ TOpened \/ TEndKeys \/ TReset \/ TEnd \/ TSwitch)) \/ THidden
TSpec == TInit /\ [][TNext]_TVars
TraceNotDone == i < Len(TraceLog)
=============================================================================
