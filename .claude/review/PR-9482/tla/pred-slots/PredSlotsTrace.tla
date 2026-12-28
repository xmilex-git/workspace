--------------------------- MODULE PredSlotsTrace ---------------------------
(* Trace validation: is a run of the PR's gha-ci optdebug build, recorded by uprobes at the atomic
   instructions of the slots, a behavior of PredSlots? pmap ties the id of a pred to the address that
   the build logged, so a take must give the pred that a put left there. *)
EXTENDS PredSlots, PredSlotsTraceData, Sequences

CONSTANT TraceLog
VARIABLES i, pmap
TVars == <<vars, i, pmap>>

TInit == Init /\ i = 0 /\ pmap = [p \in Preds |-> 0]
Ev == TraceLog[i + 1]
Keep == UNCHANGED pmap
\* the context has pred cp[s] and the build logged its address
Same(s) == Ev.pred = pmap[cp[s]]

TakeOk(s, slot) == IF Ev.pred = 0 THEN slot[ce[s]] = Nil
                                  ELSE slot[ce[s]] # Nil /\ pmap[slot[ce[s]]] = Ev.pred
FreeOk(slot) == IF Ev.pred = 0 THEN slot[de] = Nil ELSE slot[de] # Nil /\ pmap[slot[de]] = Ev.pred

\* A context of another slot pair fills the cache. The model has one pair, so only the entry appears.
XLoad ==
  /\ ht = Nil /\ ~cs /\ ~xl
  /\ LET e == CHOOSE x \in Entries : ~alive[x] IN
       /\ ht' = e
       /\ alive' = [alive EXCEPT ![e] = TRUE]
       /\ ever' = [ever EXCEPT ![e] = defver]
       /\ done' = [done EXCEPT ![e] = FALSE]
  /\ UNCHANGED <<pc, isl, xl, cs, dpc, de, nddl, defver, sl1, sl2, pst, pver, clean, ce, cp,
                 uaf, stale, dirty, alone, rework, kept>> /\ UNCHANGED tid /\ UNCHANGED pt

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ Ev.a = "Lookup" /\ S_lookup(Ev.p) /\ (Ev.hit = 1 <=> ht # Nil) /\ (Ev.lk = 1 <=> Ev.p \in isl) /\ Keep
     \/ Ev.a = "Load" /\ S_load(Ev.p) /\ (Ev.won = 1 <=> ht = Nil) /\ Keep
     \/ Ev.a = "Own" /\ S_check(Ev.p) /\ Ev.p \notin isl /\ Keep
     \/ Ev.a = "Take1" /\ S_take1(Ev.p) /\ TakeOk(Ev.p, sl1) /\ Keep
     \/ Ev.a = "Take2" /\ S_take2(Ev.p) /\ TakeOk(Ev.p, sl2) /\ Keep
     \/ Ev.a = "Unpack" /\ S_unpack(Ev.p) /\ pmap' = [pmap EXCEPT ![cp'[Ev.p]] = Ev.pred]
     \/ Ev.a = "Abort" /\ S_abort(Ev.p) /\ Keep
     \/ Ev.a = "Held" /\ S_ret(Ev.p) /\ Kept(Ev.p) /\ Same(Ev.p) /\ Keep
     \/ Ev.a = "Gone" /\ S_ret(Ev.p) /\ ~Kept(Ev.p) /\ Same(Ev.p) /\ Keep
     \/ Ev.a = "Clear" /\ (S_clear(Ev.p) \/ S_clearg(Ev.p)) /\ Same(Ev.p) /\ Keep
     \/ Ev.a = "Put1" /\ S_put1(Ev.p) /\ Same(Ev.p) /\ (Ev.ok = 1 <=> sl1[ce[Ev.p]] = Nil) /\ Keep
     \/ Ev.a = "Put2" /\ S_put2(Ev.p) /\ Same(Ev.p) /\ (Ev.ok = 1 <=> sl2[ce[Ev.p]] = Nil) /\ Keep
     \/ Ev.a = "Free" /\ (S_free(Ev.p) \/ S_freeg(Ev.p)) /\ Same(Ev.p) /\ Keep
     \/ Ev.a = "Rem" /\ D_rem /\ Keep
     \/ Ev.a = "F1" /\ D_f1 /\ FreeOk(sl1) /\ Keep
     \/ Ev.a = "F2" /\ D_f2 /\ FreeOk(sl2) /\ Keep
     \/ Ev.a = "Out" /\ D_out /\ Keep
     \/ Ev.a = "XLoad" /\ XLoad /\ Keep
\* Steps without a probe. Each one is taken only for the process of the next event, or it frees that event's way.
Hidden ==
  /\ i < Len(TraceLog) /\ UNCHANGED <<i, pmap>>
  /\ \/ Ev.a = "Lookup" /\ (S_lock(Ev.p) \/ S_nolock(Ev.p))
     \/ Ev.a = "Take1" /\ S_check(Ev.p)
     \/ Ev.a = "Unpack" /\ S_cap(Ev.p)
     \/ \E s \in Stmts : S_own(s)
     \/ Ev.a \in {"Held", "Gone"} /\ (S_use(Ev.p) \/ S_relock(Ev.p))
     \/ \E s \in Stmts : S_unlock(s)
     \/ D_fe \/ D_unlock
     \/ Ev.a = "Rem" /\ (D_lock \/ D_change)
TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
