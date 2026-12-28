------------------------- MODULE ArchiveHoldTrace -------------------------
(* Trace validation: is a run of the instrumented PR-head build (f2e1437476 plus TLATRACE lines, optdebug) a
   behavior of ArchiveHold?
   The archive purger's steps (P0, P13, P4..P6, R1, R3, R5, PEnd) are ArchiveHold's own actions, and the values they
   compute (the block and MVCCID read, the transaction each finder picks, the counts, the purge line, the copy,
   the dedup state, the abort check, the shutdown result) must equal the logged ones.
   The environment is replayed from the log: a transaction descriptor's change (Tx), an archive (Arch), a
   checkpoint's syscrashes archive (Syscr), keep_from_log_pageid (Vac) and the master's stores (MW12, MW0)
   set the model's variables to the logged values. tools/normalize.py maps archives, tran indices, MVCCIDs and
   trids to the model's numbers. Hidden: the purger's R1 for a slot with no job and its R3 when the limit check
   fails (the code logs neither: it does not call the functions), the end of a connection entry whose
   client has left (not logged). The start of a rollback (TRAN_UNACTIVE_ABORTED, logged only at log_complete) is put
   before the R1 that sees it by tools/normalize.py, from the state the run logs later for the same trid. The code logs R4 after the interrupt, still under TR_TABLE_CS: the model's R3 is
   the check and the interrupt, and R4 is read as a stutter of the purger whose logged client must be the one R1
   copied (C3 in the run). A Tx whose client id is the one of a
   session registered at another index is a loaddb worker (w = 1): no connection has its index. *)
EXTENDS ArchiveHold, ArchiveHoldTraceData, Sequences

CONSTANT TraceLog
VARIABLE i
TVars == <<vars, i>>

TInit == Init /\ i = 0
Ev == TraceLog[i + 1]
Ev2 == TraceLog[i + 2]

KindOf(e) == IF e.w = 1 THEN "work" ELSE IF e.rep = 1 THEN "repl" ELSE IF e.st # 1 THEN "prep" ELSE "ord"

TObs(e) ==
  LET x == e.p IN
  /\ x \in Idx
  /\ cl' = [cl EXCEPT ![x] = e.c] /\ tr' = [tr EXCEPT ![x] = e.t]
  /\ cc' = IF e.t = 0 THEN cc ELSE [cc EXCEPT ![x] = IF e.w = 1 THEN 0 ELSE e.c]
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
TMW12(e) == /\ bM' = e.m /\ bB' = e.b /\ vc' = Max(vc, e.b)
            /\ UNCHANGED <<vf, mpc, mOv, cvars, lvars, pvars, gvars>>
TMW0 == /\ bB' = 0 /\ bM' = 0
        /\ UNCHANGED <<vf, vc, mpc, mOv, cvars, lvars, pvars, gvars>>

NoteOk(n) == /\ n.a = "Note" /\ n.k = Job.k /\ n.t = Job.t /\ n.n = Job.n /\ n.rt = rT[Job.k] /\ n.rn = rN[Job.k]
LimitPassed == Lim > 0 /\ Job.n > Lim
ShutNow == cc[Job.i] # 0 /\ cc[Job.i] = nmC /\ ~closing[Job.i]
WorkerNow == SessionConn(nmC, Job.i)
Ev3 == TraceLog[i + 3]

Logged ==
  /\ i < Len(TraceLog)
  /\ \/ Ev.a = "Tx" /\ TObs(Ev) /\ i' = i + 1
     \/ Ev.a = "Arch" /\ TArch(Ev) /\ i' = i + 1
     \/ Ev.a = "Syscr" /\ TSyscr(Ev) /\ i' = i + 1
     \/ Ev.a = "Vac" /\ TVac(Ev) /\ i' = i + 1
     \/ Ev.a = "MW12" /\ TMW12(Ev) /\ i' = i + 1
     \/ Ev.a = "MW0" /\ TMW0 /\ i' = i + 1
     \/ Ev.a = "P0" /\ P0 /\ vfp' = Ev.vfp /\ i' = i + 1
     \/ Ev.a = "P13" /\ Ev.r # 0 /\ P13Go /\ Ev.rb = bB /\ Ev.kp = vfp /\ Ev.m = bM /\ Ev.r = bM /\ i' = i + 1
     \/ Ev.a = "P13" /\ Ev.r = 0 /\ P13Skip /\ Ev.rb = bB /\ Ev.kp = vfp /\ i' = i + 1
     \/ Ev.a = "P4" /\ P4 /\ bm = Ev.bm /\ si' = Ev.i /\ (Ev.i # 0 => sTr' = Ev.t) /\ i' = i + 1
     \/ Ev.a = "P5" /\ P5 /\ ui' = Ev.i /\ (Ev.i # 0 => (uTr' = Ev.t /\ uHd' = Ev.h)) /\ i' = i + 1
     \/ Ev.a = "P6" /\ Ev.early = 0 /\ P6 /\ cur = Ev.cur /\ del' = Ev.dl /\ NS = Ev.s /\ NU = Ev.u /\ i' = i + 1
     \/ /\ Ev.a = "R1" /\ Job.on /\ Ev.i = Job.i /\ Ev.t = Job.t /\ R1
        /\ (Ev.found = 1 <=> tr[Job.i] = Job.t)
        /\ IF Ev.found = 1
           THEN nmC' = Ev.c /\ nmA' = (Ev.ab = 1) /\ i + 2 <= Len(TraceLog) /\ NoteOk(Ev2) /\ i' = i + 2
           ELSE i' = i + 1
     \/ Ev.a = "R3" /\ LimitPassed /\ R3 /\ ((Ev.ok = 1) <=> AbortOk(Job)) /\ i' = i + 1
     \/ Ev.a = "R4" /\ pc = "r5" /\ Ev.i = Job.i /\ Ev.c = nmC /\ UNCHANGED vars /\ i' = i + 1
     \/ /\ Ev.a = "R5" /\ R5 /\ ((Ev.shut = 1) <=> ShutNow)
        /\ IF Ev.shut = 1
           THEN i + 2 <= Len(TraceLog) /\ Ev2.a = "Ab" /\ Ev2.t = Job.t /\ i' = i + 2
           ELSE /\ i + 2 <= Len(TraceLog) /\ Ev2.a = "R5w" /\ Ev2.i = Job.i
                /\ ((Ev2.ct # 0 /\ Ev2.ct # Job.i) <=> WorkerNow)
                /\ IF WorkerNow
                   THEN i + 3 <= Len(TraceLog) /\ Ev3.a = "Ab" /\ Ev3.t = Job.t /\ i' = i + 3
                   ELSE i' = i + 2
     \/ Ev.a = "PEnd" /\ PEnd /\ i' = i + 1

Hidden ==
  /\ \/ R1 /\ ~Job.on
     \/ R3 /\ ~LimitPassed
     \/ \E x \in Idx : ConnClose(x)
  /\ UNCHANGED i

TSpec == TInit /\ [][Logged \/ Hidden]_TVars

TraceNotDone == i < Len(TraceLog)
=============================================================================
