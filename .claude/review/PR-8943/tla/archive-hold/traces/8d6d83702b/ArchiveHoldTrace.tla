------------------------- MODULE ArchiveHoldTrace -------------------------
(* Trace validation: is a run of the instrumented PR-head build (8d6d83702b plus TLATRACE lines, optdebug,
   libcubrid.so.11.5 sha256 753b4e06...) a behavior of ArchiveHold?
   The archive purger's steps (P0..P6, R1, R3, R4, R5, PEnd) are ArchiveHold's own actions, and the values they
   compute (the block and MVCCID read, the transaction each finder picks, the counts, the purge line, the copy,
   the dedup state, the abort check, the shutdown result) must equal the logged ones.
   The environment is replayed from the log: a transaction descriptor's change (Tx), an archive (Arch), a
   checkpoint's syscrashes archive (Syscr), keep_from_log_pageid (Vac) and the master's stores (MW1, MW2, MW0)
   set the model's variables to the logged values. tools/normalize.py maps archives, tran indices, MVCCIDs and
   trids to the model's numbers. Hidden: the purger's R1 for a slot with no job and its R3 when the limit check
   fails (the code logs neither: it does not call the functions), and the end of a connection entry whose
   client has left (not logged). *)
EXTENDS ArchiveHold, ArchiveHoldTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]
Ev2 == TraceLog[i + 2]

KindOf(e) == IF e.rep = 1 THEN "repl" ELSE IF e.st # 1 THEN "prep" ELSE "ord"

TObs(e) ==
  LET x == e.p IN
  /\ x \in Idx
  /\ cl' = [cl EXCEPT ![x] = e.c] /\ tr' = [tr EXCEPT ![x] = e.t]
  /\ cc' = IF e.t = 0 THEN cc ELSE [cc EXCEPT ![x] = e.c]
  /\ own' = [own EXCEPT ![x] = e.o] /\ low' = [low EXCEPT ![x] = e.l] /\ hd' = [hd EXCEPT ![x] = e.h]
  /\ kd' = [kd EXCEPT ![x] = KindOf(e)]
  /\ closing' = IF e.t # 0 /\ tr[x] = 0 THEN [closing EXCEPT ![x] = FALSE] ELSE closing
  /\ intr' = IF e.t # tr[x] THEN [intr EXCEPT ![x] = FALSE] ELSE intr
  /\ inh' = [inh EXCEPT ![x] = (e.l # 0 /\ e.o = 0 /\ \E j \in Idx : j # x /\ tr[j] # 0 /\ own[j] = e.l)]
  /\ UNCHANGED <<ncid, ntr, lvars, vvars, pvars, gvars>>

TArch(e) == /\ e.cur = cur + 1 /\ cur' = e.cur
            /\ UNCHANGED <<nid, del, nw, syscr, cvars, vvars, pvars, gvars>>
TSyscr(e) == /\ syscr' = e.sc
             /\ UNCHANGED <<nid, cur, del, nw, cvars, vvars, pvars, gvars>>
TVac(e) == /\ vf <= e.vf /\ vf' = e.vf /\ vc' = Max(vc, e.vf)
           /\ UNCHANGED <<bB, bM, mpc, mOv, cvars, lvars, pvars, gvars>>
TMW1(e) == /\ bM' = e.m
           /\ UNCHANGED <<vf, vc, bB, mpc, mOv, cvars, lvars, pvars, gvars>>
TMW2(e) == /\ bB' = e.b /\ vc' = Max(vc, e.b)
           /\ UNCHANGED <<vf, bM, mpc, mOv, cvars, lvars, pvars, gvars>>
TMW0 == /\ bB' = 0
        /\ UNCHANGED <<vf, vc, bM, mpc, mOv, cvars, lvars, pvars, gvars>>

NoteOk(n) == /\ n.a = "Note" /\ n.k = Job.k /\ n.t = Job.t /\ n.n = Job.n /\ n.rt = rT[Job.k] /\ n.rn = rN[Job.k]
LimitPassed == Lim > 0 /\ Job.n > Lim
ShutNow == cc[Job.i] # 0 /\ cc[Job.i] = nmC /\ ~closing[Job.i]

Logged ==
  /\ i < Len(TraceLog)
  /\ \/ Ev.a = "Tx" /\ TObs(Ev) /\ i' = i + 1
     \/ Ev.a = "Arch" /\ TArch(Ev) /\ i' = i + 1
     \/ Ev.a = "Syscr" /\ TSyscr(Ev) /\ i' = i + 1
     \/ Ev.a = "Vac" /\ TVac(Ev) /\ i' = i + 1
     \/ Ev.a = "MW1" /\ TMW1(Ev) /\ i' = i + 1
     \/ Ev.a = "MW2" /\ TMW2(Ev) /\ i' = i + 1
     \/ Ev.a = "MW0" /\ TMW0 /\ i' = i + 1
     \/ Ev.a = "P0" /\ P0 /\ vfp' = Ev.vfp /\ i' = i + 1
     \/ Ev.a = "P1" /\ P1 /\ rb' = Ev.rb /\ i' = i + 1
     \/ Ev.a = "P2" /\ Ev.eq = 1 /\ P2Go /\ i' = i + 1
     \/ Ev.a = "P2" /\ Ev.eq = 0 /\ P2Skip /\ i' = i + 1
     \/ Ev.a = "P3" /\ P3 /\ bm' = Ev.m /\ i' = i + 1
     \/ Ev.a = "P4" /\ P4 /\ bm = Ev.bm /\ si' = Ev.i /\ (Ev.i # 0 => sTr' = Ev.t) /\ i' = i + 1
     \/ Ev.a = "P5" /\ P5 /\ ui' = Ev.i /\ (Ev.i # 0 => (uTr' = Ev.t /\ uHd' = Ev.h)) /\ i' = i + 1
     \/ Ev.a = "P6" /\ Ev.early = 0 /\ P6 /\ cur = Ev.cur /\ del' = Ev.dl /\ NS = Ev.s /\ NU = Ev.u /\ i' = i + 1
     \/ /\ Ev.a = "R1" /\ Job.on /\ Ev.i = Job.i /\ Ev.t = Job.t /\ R1
        /\ (Ev.found = 1 <=> tr[Job.i] = Job.t)
        /\ IF Ev.found = 1
           THEN nmC' = Ev.c /\ nmA' = (Ev.ab = 1) /\ i + 2 <= Len(TraceLog) /\ NoteOk(Ev2) /\ i' = i + 2
           ELSE i' = i + 1
     \/ Ev.a = "R3" /\ LimitPassed /\ R3 /\ ((Ev.ok = 1) <=> AbortOk(Job)) /\ i' = i + 1
     \/ Ev.a = "R4" /\ R4 /\ Ev.t = tr[Job.i] /\ i' = i + 1
     \/ /\ Ev.a = "R5" /\ R5 /\ ((Ev.shut = 1) <=> ShutNow)
        /\ IF Ev.shut = 1 THEN i + 2 <= Len(TraceLog) /\ Ev2.a = "Ab" /\ Ev2.t = Job.t /\ i' = i + 2 ELSE i' = i + 1
     \/ Ev.a = "PEnd" /\ PEnd /\ i' = i + 1

Hidden ==
  /\ \/ R1 /\ ~Job.on
     \/ R3 /\ ~LimitPassed
     \/ \E x \in Idx : ConnClose(x)
  /\ UNCHANGED i

TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
