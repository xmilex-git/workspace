------------------------- MODULE PxCloneSourceTrace -------------------------
(* Trace validation: is a run of the instrumented PR 8968 head build (TLATRACE events,
   normalized to roles M, w1.., R, D and entries E1, E2 by norm_trace.py) a behavior of
   PxCloneSource? Each logged event is the action it names, by that process, with the
   logged outcome; the steps the build does not log (W_start, W_run, W_retire, M_open,
   M_late, M_prejoin, the exit of M_run, no-op steps of the other query kind, D's exit)
   may happen in between. Accepted iff TLC reaches i = Len(TraceLog). *)
EXTENDS PxCloneSource, PxCloneSourceTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]
Has(f) == f \in DOMAIN Ev

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ LET e == Ev IN
     \/ e.a = "Fix" /\ e.p = "M" /\ M_begin /\ kind = "cached" /\ qent' = e.ent
     \/ e.a = "SetInfo" /\ M_setinfo /\ (kind = "oneshot" <=> e.info = "I")
     \/ e.a = "Push" /\ M_run /\ ~pushed[e.w] /\ pushed'[e.w]
     \/ e.a = "Swap" /\ M_run /\ pphase = "idle" /\ pphase' = "swapped"
     \/ e.a = "Restore" /\ M_run /\ pphase = "swapped" /\ pphase' = "restored"
     \/ e.a = "PFree" /\ M_run /\ pphase = "restored" /\ pphase' = "idle"
     \/ e.a = "Join" /\ M_join
     \/ e.a = "Null" /\ M_null /\ kind = "oneshot"
     \/ e.a = "Free" /\ M_free /\ kind = "oneshot"
     \/ e.a = "Unfix" /\ e.p = "M" /\ M_unfix /\ kind = "cached" /\ qent = e.ent
        /\ (~alive'[e.ent] <=> e.del = 1)
     \/ e.a = "WFix" /\ W_clone(e.p) /\ kind = "cached" /\ held'[e.p] = e.ent
     \/ e.a = "WRead" /\ W_clone(e.p) /\ kind = "oneshot"
        /\ (IF e.info = "none" THEN nullDeref' ELSE src'[e.p] = e.info)
     \/ e.a \in {"WClone", "WCloneOne"} /\ W_get(e.p)
        /\ (e.a = "WClone" <=> kind = "cached") /\ (src'[e.p] = "err" <=> e.err = 1)
     \/ e.a = "Unfix" /\ e.p \in Workers /\ W_unfix(e.p) /\ held[e.p] = e.ent
        /\ (~alive'[e.ent] <=> e.del = 1)
     \/ e.a = "Pop" /\ W_pop(e.p)
     \/ e.a = "Fix" /\ e.p = "R" /\ (R_look \/ R_find \/ R_exec) /\ rHeld' = {e.ent}
     \/ e.a = "TBR" /\ R_tbr /\ e.ent = "E1"
     \/ e.a = "Insert" /\ R_insert /\ e.ent = "E2"
     \/ e.a = "Recompiled" /\ R_rec /\ e.ent = "E1"
     \/ e.a = "Unfix" /\ e.p = "R" /\ e.ent = "E1" /\ (R_lookun \/ R_unfix1) /\ (~alive'["E1"] <=> e.del = 1)
     \/ e.a = "Unfix" /\ e.p = "R" /\ e.ent = "E2" /\ (R_unfix2 \/ R_exun) /\ (~alive'["E2"] <=> e.del = 1)
     \/ e.a = "Mark" /\ D_loop /\ dLeft' < dLeft
        /\ (IF e.del = 1 THEN alive[e.ent] /\ ~alive'[e.ent] ELSE flag'[e.ent] = "deleted")

Hidden ==
  /\ UNCHANGED i
  /\ \/ \E w \in Workers : W_start(w) \/ W_run(w) \/ W_retire(w)
     \/ \E w \in Workers : W_unfix(w) /\ held[w] = "none"
     \/ \E w \in Workers : W_get(w) /\ kind = "oneshot" /\ src[w] # "I"
     \/ M_begin /\ kind = "oneshot"
     \/ M_open \/ M_late \/ M_prejoin
     \/ M_run /\ pphase' = pphase /\ pushed' = pushed
     \/ (M_null \/ M_free) /\ kind = "cached"
     \/ M_unfix /\ kind = "oneshot"
     \/ M_begin /\ kind = "cached" /\ pc'["M"] = "Done"
     \/ R_look /\ pc'["R"] = "R_find"
     \/ R_find /\ pc'["R"] = "Done"
     \/ R_exec /\ pc'["R"] = "Done"
     \/ D_loop /\ flag' = flag /\ alive' = alive

TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
