--------------------------- MODULE BindCopyPositionTrace ---------------------------
(* Trace validation of PR 8891 (317b40eea9) against BindCopyPosition. Every event in TraceLog is a TLATRACE line
   the instrumented optdebug build /home/cubrid/optdebug/CUBRID-pr8891-instr (scratch worktree pr8891-instr, the
   PR head plus added lines only) wrote from csql -S runs.
   Logged events: MarkCopy, MarkPads (qo_reduce_equality_terms), Preset (pt_preset_hostvar_domain), Record
   (pt_record_host_var_bind_domain), WalkBegin, WalkEnd (pt_assign_host_var_positions), Assign
   (pt_assign_host_var_position: act = pads | copyderive | seen | read | needderive | untyped), Derive,
   DeriveMissing (pt_derive_host_var_position).
   The model holds one user position: an event of another position (pos # 0, user # 0; the multi-position
   statements a CTAS runs inside) belongs to another instance of the model and is skipped. A new compilation (a
   fresh parser) starts at its first Preset or Record before any walk (dfrom = 0) or at a first walk (assign = 1)
   after a walk ended; the values it binds (vals, their type vt) and whether it is the bind-domain retake (bd) are
   chosen there and fixed by its events. *)
EXTENDS BindCopyPosition, BindCopyPositionTraceData, Sequences

CONSTANT TraceLog
VARIABLES i, nm
TVars == <<vars, i, nm>>

\* DB_TYPE codes the build logs (dbtype_def.h): -1 a NULL domain, 0 NULL / UNKNOWN
DomOf(n) ==
  IF n = 1 THEN "int"
  ELSE IF n = 3 THEN "dbl"
  ELSE IF n = 4 THEN "str"
  ELSE IF n = 22 THEN "num"
  ELSE IF n = 25 THEN "char"
  ELSE IF n = 31 THEN "big"
  ELSE "unk"
VTT == {"int", "big", "num", "dbl", "str", "char"}
MaxMarks == 4

TInit ==
  /\ occ = [k \in Slots |-> NoOcc] /\ nocc = 1 /\ oi = 1 /\ lnum = 0 /\ later = "none" /\ vt = "int" /\ frac = FALSE
  /\ phase = "after" /\ sub = "decide" /\ j = 1 /\ comp = 1
  /\ flag = [k \in Slots |-> FALSE] /\ okind = [k \in Slots |-> "user"] /\ odom = [k \in Slots |-> "unk"]
  /\ pend = NoPend /\ expDom = "unk" /\ bindDom = "unk" /\ bd = FALSE /\ seen = FALSE /\ seenBy = "none"
  /\ presetBy = "none" /\ bindBy = "none" /\ derived = {} /\ assertFail = FALSE /\ laterNew = FALSE /\ vals = TRUE
  /\ i = 0 /\ nm = 0

Ev == TraceLog[i + 1]
Has(f) == f \in DOMAIN Ev
Mine == ~((Has("pos") /\ Ev.pos # 0) \/ (Has("user") /\ Ev.user # 0))

Fixed == UNCHANGED <<occ, nocc, oi, lnum, frac, j, comp, flag, okind, odom, presetBy, bindBy, laterNew>>

\* a fresh parser: its values, their type and the retake are chosen; the position starts undecided
\* b2: the bind domain a non-retake parser starts with ("unk"), or the one its first event records
Fresh(e2, b2) ==
  /\ \E v \in BOOLEAN, t \in VTT, r \in BOOLEAN :
       /\ vals' = v /\ vt' = t /\ bd' = r
       \* the retake parser holds the first compilation's bind domains and records no more
       /\ bindDom' = IF r THEN bindDom ELSE b2
  /\ expDom' = e2
  /\ seen' = FALSE /\ seenBy' = "none" /\ derived' = {} /\ sub' = "decide" /\ pend' = NoPend
  /\ assertFail' = assertFail
  /\ nm' = 0

Keep == UNCHANGED <<vals, vt, bd, bindDom, expDom, seen, seenBy, derived, sub, pend, assertFail, nm>>

\* the occurrence an Assign event describes
\* @type: { kind: Str, pads: Bool, ctx: Str, tgt: Str, rc: Bool };
EvOcc ==
  [kind |-> IF Ev.copy = 1 THEN "copy" ELSE "orig", pads |-> Ev.pads = 1, ctx |-> DomOf(Ev.own),
   tgt |-> IF Has("need") THEN DomOf(Ev.need) ELSE "unk", rc |-> Ev.rc = 1]

\* the logged outcome matches the decision result r
Matches(r) ==
  /\ r.act = Ev.act
  /\ r.act = "seen" => (DomOf(Ev.pdom) = r.e /\ (Ev.bd = 1) = bd)
  /\ r.act \in {"read", "needderive"} => (PosOf(r.e) = DomOf(Ev.posdom) /\ NeedOf(EvOcc) = DomOf(Ev.need))
  /\ r.act = "untyped" => PosOf(r.e) = "none"

ApplyT(r) ==
  /\ expDom' = r.e
  /\ seen' = (seen \/ r.sn)
  /\ seenBy' = IF r.sn THEN EvOcc.kind ELSE seenBy
  /\ pend' = r.pend
  /\ sub' = IF r.act \in {"pads", "copyderive", "needderive"} THEN "derive"
            ELSE IF r.act = "seen" THEN "rest" ELSE "decide"

Logged ==
  /\ i < Len(TraceLog)
  /\ i' = i + 1
  /\ \/ /\ ~Mine
        /\ UNCHANGED vars /\ UNCHANGED nm
     \/ /\ Mine
        /\ Ev.a \in {"MarkCopy", "MarkPads"}
        /\ nm < MaxMarks
        /\ nm' = nm + 1
        /\ UNCHANGED vars
     \/ /\ Mine
        /\ Ev.a = "Preset"
        /\ LET w == Ev.auto = 0 /\ Ev.pads = 0 /\ Ev.copy = 0 /\ Ev.dfrom = 0
           IN IF phase = "after" /\ Ev.dfrom = 0
              THEN /\ Fresh(IF w THEN DomOf(Ev.dom) ELSE "unk", "unk")
                   /\ phase' = "type"
                   /\ UNCHANGED later
              ELSE /\ expDom' = IF w THEN DomOf(Ev.dom) ELSE expDom
                   /\ UNCHANGED <<vals, vt, bd, bindDom, seen, seenBy, derived, sub, pend, assertFail, nm, phase, later>>
        /\ Fixed
     \/ /\ Mine
        /\ Ev.a = "Record"
        /\ LET w == Ev.auto = 0 /\ Ev.pads = 0 /\ Ev.copy = 0 /\ Ev.dfrom = 0 /\ Ev.rc = 0
           IN IF phase = "after" /\ Ev.dfrom = 0
              THEN /\ Fresh("unk", IF w THEN DomOf(Ev.dom) ELSE "unk")
                   /\ phase' = "type"
                   /\ UNCHANGED later
              ELSE /\ bindDom' = IF w /\ ~bd THEN DomOf(Ev.dom) ELSE bindDom
                   /\ UNCHANGED <<vals, vt, bd, expDom, seen, seenBy, derived, sub, pend, assertFail, nm, phase, later>>
        /\ Fixed
     \/ /\ Ev.a = "WalkBegin"
        /\ IF Ev.assign = 1
           THEN /\ IF phase = "after" THEN Fresh("unk", "unk") ELSE Keep
                /\ phase' = "walk"
                /\ UNCHANGED later
           ELSE /\ phase = "after"
                /\ phase' = "lwalk"
                /\ later' = IF Ev.later = 1 THEN "derive" ELSE "plain"
                /\ Keep
        /\ Fixed
     \/ /\ Ev.a = "WalkEnd"
        /\ phase \in {"walk", "lwalk"}
        /\ sub = "decide"
        /\ phase' = "after"
        /\ UNCHANGED <<later>> /\ Keep /\ Fixed
     \/ /\ Mine
        /\ Ev.a = "Assign"
        /\ phase \in {"walk", "lwalk"}
        /\ sub \in {"decide", "rest"}
        /\ LET r == IF sub = "decide" THEN DecideRes(EvOcc, Ev.copy = 1) ELSE RestRes(EvOcc, expDom)
           IN /\ Matches(r)
              /\ ApplyT(r)
        /\ UNCHANGED <<vals, vt, bd, bindDom, derived, assertFail, nm, phase, later>>
        /\ Fixed
     \/ /\ Mine
        /\ Ev.a \in {"Derive", "DeriveMissing"}
        /\ phase \in {"walk", "lwalk"}
        /\ sub = "derive"
        /\ LET key == <<Ev.pads = 1, DomOf(Ev.dom)>>
           IN /\ key = <<pend.p, pend.d>>
              /\ IF Ev.a = "Derive"
                 THEN /\ (Ev.new = 1) = (key \notin derived)
                      /\ (key \in derived \/ pend.create)
                      /\ derived' = derived \cup {key}
                      /\ UNCHANGED assertFail
                 ELSE /\ key \notin derived /\ ~pend.create
                      /\ assertFail' = TRUE
                      /\ UNCHANGED derived
        /\ sub' = "decide" /\ pend' = NoPend
        /\ UNCHANGED <<vals, vt, bd, bindDom, expDom, seen, seenBy, nm, phase, later>>
        /\ Fixed

TSpec == TInit /\ [][Logged]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
