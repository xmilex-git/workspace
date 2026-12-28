-------------------------- MODULE HolderLookTrace --------------------------
(* Trace validation of HolderLook: the looks, the entries and the releases of one transaction on one class, with the
   worker thread that ran each request. Hidden: the turn (Enter, Leave) and what the other transactions do. *)
EXTENDS HolderLook, HolderLookTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>
TraceThreads == {TraceLog[k].th : k \in 1..Len(TraceLog)}
TInit == Init /\ i = 0
Ev == TraceLog[i + 1]
Logged ==
  /\ i < Len(TraceLog) /\ i' = i + 1
  /\ \/ Ev.a = "Look" /\ Look(Ev.th) /\ (Ev.x = "found" <=> Hold # {})
     \/ Ev.a = "Grant" /\ Res(Ev.th) /\ \E e \in ents' \ ents : e.k = "hold"
     \/ Ev.a = "Block" /\ Res(Ev.th) /\ \E e \in ents' \ ents : e.k = "wait"
     \/ Ev.a = "Wake" /\ \E t \in Threads : Wake(t)
     \/ Ev.a = "CleanW" /\ Clean(Ev.th)
     \/ Ev.a = "Release" /\ GiveBack
Hidden == /\ UNCHANGED i
          /\ \/ i < Len(TraceLog) /\ Ev.a = "Look" /\ Enter(Ev.th)
             \/ \E t \in Threads : Leave(t)
             \/ OtherTakes \/ OtherEnds
TSpec == TInit /\ [][Logged \/ Hidden]_TVars
TraceNotDone == i < Len(TraceLog)
=============================================================================
