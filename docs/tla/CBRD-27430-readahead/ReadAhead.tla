----------------------------- MODULE ReadAhead -----------------------------
(* CBRD-27430 #726: a folded driver session reads a request's header and body with one read.

   One session thread serves connections 1..NC one after another (the thread a session thread entry keeps from one
   session to the next).  On each connection a driver sends requests 1..NR; request r is HS header units and Body[r]
   body units, and a request in Tool is followed by AS answer units the driver sends only after the request's run
   asked for them (cas_csql's prompt), which the run reads straight from the socket.  A unit is 4 bytes in the code's
   unit-test build, where the read-ahead holds CAP units. Faults enables the error ends of a read (Fail); the witness
   and mutant cfgs, whose counterexamples are the path tests' paths, turn it off (the path test drives no error of the
   code, cubrid-unit-test P24).

   read_buffer () first hands out what an earlier read brought past the bytes asked for (the read-ahead, bq units
   of connection bc).  Only when it is empty does it poll the socket, and the session's wake descriptor when the
   session waits for a request outside a transaction; then one read of up to CAP units for a read smaller than CAP,
   or a read of exactly what is asked for a larger one.  A yield (the seat scan's or a reset's compare-and-swap idle
   -> yielded with the wake) ends the wait as CHANGE CLIENT, and registry_auto_begin_request () refuses a header
   read after the yield.  The connection's end empties the read-ahead (net_session_reset at the thread's reset).

   Stream positions are counted from the start of the request the session works on (snt units the driver sent, rd
   units read out of the socket, got units handed to the protocol), so a reply moves the origin.

   Mutant:
     "none"
     "over_serve"      a read from the read-ahead takes everything it holds, hands out only what was asked
     "no_reset"        the connection's end leaves the read-ahead as it is
     "poll_first"      read_buffer polls before it looks at the read-ahead
     "no_begin_check"  a header read after the yield runs (registry_auto_begin_request not consulted)
     "no_ahead"        every read asks for exactly what the caller asked (develop's read) *)
EXTENDS Naturals, FiniteSets

CONSTANTS NC, NR, HS, Body, CAP, Tool, AS, InTran, Pipe, Faults, Mutant

\* apalache-type: NC Int
\* apalache-type: NR Int
\* apalache-type: HS Int
\* apalache-type: Body Int -> Int
\* apalache-type: CAP Int
\* apalache-type: Tool Set(Int)
\* apalache-type: AS Int
\* apalache-type: InTran Set(Int)
\* apalache-type: Pipe Bool
\* apalache-type: Faults Bool
\* apalache-type: Mutant Str
\* apalache-type: c Int
\* apalache-type: pc Str
\* apalache-type: stage Str
\* apalache-type: r Int
\* apalache-type: want Int
\* apalache-type: bq Int
\* apalache-type: bc Int
\* apalache-type: snt Int
\* apalache-type: rd Int
\* apalache-type: got Int
\* apalache-type: st Str
\* apalache-type: wake Bool
\* apalache-type: outTran Bool
\* apalache-type: cm Int
\* apalache-type: cpart Str
\* apalache-type: cu Int
\* apalache-type: replied Int
\* apalache-type: prompted Int
\* apalache-type: closed Bool
\* apalache-type: np Int
\* apalache-type: nr Int
\* apalache-type: whole Bool
\* apalache-type: endKind Str

VARIABLES c, pc, stage, r, want, bq, bc, snt, rd, got, st, wake, outTran,
          cm, cpart, cu, replied, prompted, closed, np, nr, whole, endKind

vars == <<c, pc, stage, r, want, bq, bc, snt, rd, got, st, wake, outTran,
          cm, cpart, cu, replied, prompted, closed, np, nr, whole, endKind>>

Min(a, b) == IF a < b THEN a ELSE b

\* units of request x and of the answer that follows it
S(x) == IF x >= 1 /\ x <= NR THEN HS + Body[x] ELSE 0
A(x) == IF x \in Tool THEN AS ELSE 0

\* the session waits on its wake descriptor too: a header read outside a transaction (new_req_sock_fd)
WakeFd == stage = "h" /\ outTran

\* a connection's start: nothing sent, the first request read inside a transaction (con_status IN_TRAN)
ConnInit ==
  /\ pc' = "top" /\ stage' = "h" /\ r' = 1 /\ want' = 0
  /\ snt' = 0 /\ rd' = 0 /\ got' = 0
  /\ st' = "busy" /\ wake' = FALSE /\ outTran' = FALSE
  /\ cm' = 1 /\ cpart' = "req" /\ cu' = 0 /\ replied' = 0 /\ prompted' = 0 /\ closed' = FALSE
  /\ np' = 0 /\ nr' = 0 /\ whole' = FALSE /\ endKind' = "none"

Init ==
  /\ c = 1 /\ bq = 0 /\ bc = 1
  /\ pc = "top" /\ stage = "h" /\ r = 1 /\ want = 0
  /\ snt = 0 /\ rd = 0 /\ got = 0
  /\ st = "busy" /\ wake = FALSE /\ outTran = FALSE
  /\ cm = 1 /\ cpart = "req" /\ cu = 0 /\ replied = 0 /\ prompted = 0 /\ closed = FALSE
  /\ np = 0 /\ nr = 0 /\ whole = FALSE /\ endKind = "none"

-----------------------------------------------------------------------------
\* the session thread

\* request_loop's top: registry_auto_ready () marks a session outside a transaction idle; the header read begins
Top ==
  /\ pc = "top"
  /\ st' = IF outTran THEN "idle" ELSE st
  /\ pc' = "read" /\ stage' = "h" /\ want' = HS
  /\ np' = 0 /\ nr' = 0 /\ whole' = FALSE
  /\ UNCHANGED <<c, r, bq, bc, snt, rd, got, wake, outTran, cm, cpart, cu, replied, prompted, closed, endKind>>

AfterRead(w) == IF w > 0 THEN "read" ELSE IF stage = "h" THEN "begin" ELSE "exec"

\* read_buffer () hands out what the read-ahead holds, no system call
Serve ==
  /\ pc = "read" /\ bq > 0 /\ Mutant # "poll_first"
  /\ LET k == Min(want, bq) IN
       /\ got' = got + (IF Mutant = "over_serve" THEN bq ELSE k)
       /\ bq' = IF Mutant = "over_serve" THEN 0 ELSE bq - k
       /\ want' = want - k
       /\ pc' = AfterRead(want - k)
  /\ UNCHANGED <<c, stage, r, bc, snt, rd, st, wake, outTran, cm, cpart, cu, replied, prompted, closed,
                 np, nr, whole, endKind>>

\* read_buffer () finds the read-ahead empty and polls; the request's first poll notes whether the whole request,
\* small enough for one read, is in the socket already
EnterPoll ==
  /\ pc = "read" /\ (bq = 0 \/ Mutant = "poll_first")
  /\ pc' = "poll" /\ np' = np + 1
  /\ whole' = IF stage = "h" /\ want = HS /\ np = 0 /\ nr = 0 THEN r <= NR /\ snt - rd >= S(r) /\ S(r) <= CAP ELSE whole
  /\ UNCHANGED <<c, stage, r, want, bq, bc, snt, rd, got, st, wake, outTran, cm, cpart, cu, replied, prompted,
                 closed, nr, endKind>>

\* the poll returns the wake descriptor, which read_buffer () looks at first: a yield ends the wait (CHANGE CLIENT)
PollWake ==
  /\ pc = "poll" /\ WakeFd /\ wake
  /\ wake' = FALSE
  /\ IF st = "yielded"
       THEN pc' = "end" /\ endKind' = "change" /\ np' = np
       \* dead-ok: a wake is written only after a yield's compare-and-swap (wake_session after yield_idle_session or handle_reset, adoption.cpp), so the code's retry for a session not yielded is not reached here
       ELSE pc' = "poll" /\ endKind' = endKind /\ np' = np + 1
  /\ UNCHANGED <<c, stage, r, want, bq, bc, snt, rd, got, st, outTran, cm, cpart, cu, replied, prompted, closed,
                 nr, whole>>

\* the poll returns the socket readable: one read, of up to CAP units into the read-ahead for a read smaller than CAP,
\* else of exactly what is asked into the caller's memory
PollData ==
  /\ pc = "poll" /\ snt > rd /\ ~(WakeFd /\ wake)
  /\ IF bq > 0
       THEN LET k == Min(want, bq) IN
              \* dead-ok: bq > 0 at a poll only under the mutant poll_first; read_buffer () hands out the read-ahead before it polls
              /\ got' = got + k /\ bq' = bq - k /\ want' = want - k /\ pc' = AfterRead(want - k)
              /\ UNCHANGED <<rd, bc, nr>>
       ELSE /\ nr' = nr + 1
            /\ IF want < CAP /\ Mutant # "no_ahead"
                 THEN LET n == Min(CAP, snt - rd)
                          k == Min(want, n) IN
                        /\ rd' = rd + n /\ got' = got + k /\ bq' = n - k /\ bc' = c /\ want' = want - k
                        /\ pc' = AfterRead(want - k)
                 ELSE LET n == Min(want, snt - rd) IN
                        /\ rd' = rd + n /\ got' = got + n /\ want' = want - n /\ pc' = AfterRead(want - n)
                        /\ UNCHANGED <<bq, bc>>
  /\ UNCHANGED <<c, stage, r, snt, st, wake, outTran, cm, cpart, cu, replied, prompted, closed, np, whole,
                 endKind>>

\* the peer closed and everything it sent is read: the read returns 0
PollEof ==
  /\ pc = "poll" /\ closed /\ snt = rd /\ ~(WakeFd /\ wake)
  /\ pc' = "end" /\ endKind' = "eof"
  /\ UNCHANGED <<c, stage, r, want, bq, bc, snt, rd, got, st, wake, outTran, cm, cpart, cu, replied, prompted,
                 closed, np, nr, whole>>

\* net_error_flag, a shutdown, a poll error, a session timeout, an interrupt of cas_csql's read: the connection ends
Fail ==
  /\ Faults /\ pc \in {"read", "poll", "ans"}
  /\ pc' = "end" /\ endKind' = "fail"
  /\ UNCHANGED <<c, stage, r, want, bq, bc, snt, rd, got, st, wake, outTran, cm, cpart, cu, replied, prompted,
                 closed, np, nr, whole>>

\* registry_auto_begin_request (): idle -> busy, or the session was yielded and the connection ends as CHANGE CLIENT
Begin ==
  /\ pc = "begin"
  /\ IF st = "yielded" /\ Mutant # "no_begin_check"
       THEN /\ pc' = "end" /\ endKind' = "change"
            /\ UNCHANGED <<st, stage, want>>
       ELSE /\ st' = IF st = "idle" THEN "busy" ELSE st
            /\ stage' = "b" /\ want' = Body[r]
            /\ pc' = IF Body[r] = 0 THEN "exec" ELSE "read"
            /\ endKind' = endKind
  /\ UNCHANGED <<c, r, bq, bc, snt, rd, got, wake, outTran, cm, cpart, cu, replied, prompted, closed, np, nr,
                 whole>>

\* the reply ends the request: the origin of the positions moves to the next request
Reply ==
  /\ replied' = r /\ outTran' = (r \notin InTran) /\ r' = r + 1 /\ pc' = "top"
  /\ snt' = snt - got /\ rd' = rd - got /\ got' = 0

\* cas_process_request runs the function; a Tool request asks the driver (cas_csql's prompt)
Exec ==
  /\ pc = "exec"
  /\ IF r \in Tool
       THEN /\ prompted' = r /\ pc' = "ans" /\ want' = AS
            /\ UNCHANGED <<replied, outTran, r, snt, rd, got>>
       ELSE /\ Reply /\ UNCHANGED <<prompted, want>>
  /\ UNCHANGED <<c, stage, bq, bc, st, wake, cm, cpart, cu, closed, np, nr, whole, endKind>>

\* cas_csql's own poll and recv on the connection's socket, past read_buffer ()
AnsRead ==
  /\ pc = "ans" /\ snt > rd
  /\ LET n == Min(want, snt - rd) IN
       IF want - n = 0
         THEN /\ replied' = r /\ outTran' = (r \notin InTran) /\ r' = r + 1 /\ pc' = "top"
              /\ snt' = snt - (got + n) /\ rd' = 0 /\ got' = 0 /\ want' = 0
         ELSE /\ rd' = rd + n /\ got' = got + n /\ want' = want - n
              /\ UNCHANGED <<replied, outTran, r, pc, snt>>
  /\ UNCHANGED <<c, stage, bq, bc, st, wake, cm, cpart, cu, prompted, closed, np, nr, whole, endKind>>

AnsEof ==
  /\ pc = "ans" /\ closed /\ snt = rd
  /\ pc' = "end" /\ endKind' = "eof"
  /\ UNCHANGED <<c, stage, r, want, bq, bc, snt, rd, got, st, wake, outTran, cm, cpart, cu, replied, prompted,
                 closed, np, nr, whole>>

\* the connection's end, then the thread's reset (net_session_reset): the next connection on the thread
Reset ==
  /\ pc = "end"
  /\ c' = c + 1
  /\ bq' = IF Mutant = "no_reset" THEN bq ELSE 0
  /\ bc' = bc
  /\ IF c = NC
       THEN /\ pc' = "done"
            /\ UNCHANGED <<stage, r, want, snt, rd, got, st, wake, outTran, cm, cpart, cu, replied, prompted,
                           closed, np, nr, whole, endKind>>
       ELSE ConnInit

Done == pc = "done" /\ UNCHANGED vars

-----------------------------------------------------------------------------
\* the driver: a request after the previous one's reply, or (Pipe) right after it unless that one is a Tool request,
\* one request ahead at most; an answer after the prompt; a close at any time

Live == pc \notin {"end", "done"}

MayReq == cm = 1 \/ replied >= cm - 1 \/ (Pipe /\ (cm - 1) \notin Tool /\ replied >= cm - 2)

SendReq ==
  /\ Live /\ ~closed /\ cpart = "req" /\ cm <= NR /\ MayReq
  /\ \E k \in 1..(S(cm) - cu) :
       /\ snt' = snt + k
       /\ IF cu + k < S(cm)
            THEN cu' = cu + k /\ UNCHANGED <<cm, cpart>>
            ELSE IF cm \in Tool
                   THEN cpart' = "ans" /\ cu' = 0 /\ UNCHANGED cm
                   ELSE cm' = cm + 1 /\ cu' = 0 /\ UNCHANGED cpart
  /\ UNCHANGED <<c, pc, stage, r, want, bq, bc, rd, got, st, wake, outTran, replied, prompted, closed, np, nr,
                 whole, endKind>>

SendAns ==
  /\ Live /\ ~closed /\ cpart = "ans" /\ prompted = cm
  /\ \E k \in 1..(AS - cu) :
       /\ snt' = snt + k
       /\ IF cu + k < AS
            THEN cu' = cu + k /\ UNCHANGED <<cm, cpart>>
            ELSE cm' = cm + 1 /\ cpart' = "req" /\ cu' = 0
  /\ UNCHANGED <<c, pc, stage, r, want, bq, bc, rd, got, st, wake, outTran, replied, prompted, closed, np, nr,
                 whole, endKind>>

ClientClose ==
  /\ Live /\ ~closed
  /\ closed' = TRUE
  /\ UNCHANGED <<c, pc, stage, r, want, bq, bc, snt, rd, got, st, wake, outTran, cm, cpart, cu, replied,
                 prompted, np, nr, whole, endKind>>

-----------------------------------------------------------------------------
\* a yield: a broker reset's compare-and-swap idle -> yielded and wake_session's eventfd write, one pass of
\* handle_reset over the registry (the seat scan's yield_idle_session has a step between the two, which ends the
\* wait the same way: begin_request refuses what the session reads before the wake)

Yield ==
  /\ Live /\ st = "idle"
  /\ st' = "yielded" /\ wake' = TRUE
  /\ UNCHANGED <<c, pc, stage, r, want, bq, bc, snt, rd, got, outTran, cm, cpart, cu, replied, prompted, closed,
                 np, nr, whole, endKind>>

Next ==
  \/ Top \/ Serve \/ EnterPoll \/ PollWake \/ PollData \/ PollEof \/ Fail \/ Begin \/ Exec \/ AnsRead \/ AnsEof
  \/ Reset \/ Done
  \/ SendReq \/ SendAns \/ ClientClose
  \/ Yield

Spec == Init /\ [][Next]_vars

-----------------------------------------------------------------------------
\* properties

TypeOK ==
  /\ c \in 1..(NC + 1)
  /\ pc \in {"top", "read", "poll", "begin", "exec", "ans", "end", "done"}
  /\ stage \in {"h", "b"}
  /\ r \in 1..(NR + 1)
  /\ want \in Nat /\ bq \in Nat /\ bc \in 1..NC /\ snt \in Nat /\ rd \in Nat /\ got \in Nat
  /\ st \in {"busy", "idle", "yielded"}
  /\ wake \in BOOLEAN /\ outTran \in BOOLEAN
  /\ cm \in 1..(NR + 1) /\ cpart \in {"req", "ans"} /\ cu \in Nat
  /\ replied \in 0..NR /\ prompted \in 0..NR /\ closed \in BOOLEAN
  /\ np \in Nat /\ nr \in Nat /\ whole \in BOOLEAN
  /\ endKind \in {"none", "change", "eof", "fail"}

\* C1: every read hands out exactly the units asked for, the next ones of the connection's stream; cas_csql's read
\* straight from the socket finds nothing of the stream left in the read-ahead
Delivered ==
  /\ pc = "top" => got = 0
  /\ (pc \in {"read", "poll"} /\ stage = "h") => got + want = HS
  /\ (pc \in {"read", "poll"} /\ stage = "b") => got + want = S(r)
  /\ pc = "begin" => got = HS
  /\ pc = "exec" => got = S(r)
  /\ pc = "ans" => got + want = S(r) + AS

AnsInOrder == pc = "ans" => bq = 0

\* C2: the read-ahead holds only units of the connection the thread serves
NoCarry == bq > 0 => bc = c

\* C3: the thread never waits in poll while the read-ahead holds units
NoPollWhileBuffered == pc = "poll" => bq = 0

\* C4: a request whose header was read after the yield is not run
NoExecAfterYield == pc = "exec" => st # "yielded"

\* C5: a request small enough for one read and whole in the socket at its first poll costs one poll and one read
CostOneRead == (pc = "exec" /\ whole) => (np = 1 /\ nr = 1)

-----------------------------------------------------------------------------
\* the inductive invariant (Apalache, ReadAheadInd)

TypeInd ==
  /\ c >= 1 /\ c <= NC + 1
  /\ pc \in {"top", "read", "poll", "begin", "exec", "ans", "end", "done"}
  /\ stage \in {"h", "b"}
  /\ r >= 1 /\ r <= NR + 1
  /\ want >= 0 /\ bq >= 0 /\ bc >= 1 /\ bc <= NC /\ snt >= 0 /\ rd >= 0 /\ got >= 0
  /\ st \in {"busy", "idle", "yielded"}
  /\ cm >= 1 /\ cm <= NR + 1 /\ cpart \in {"req", "ans"} /\ cu >= 0
  /\ replied >= 0 /\ replied <= NR /\ prompted >= 0 /\ prompted <= NR
  /\ np >= 0 /\ nr >= 0
  /\ endKind \in {"none", "change", "eof", "fail"}

\* the request the session works on is the one after the last reply; a session past its last connection is idle
Progress ==
  /\ pc \in {"top", "read", "poll", "begin", "exec", "ans"} => replied = r - 1
  /\ (pc \in {"begin", "exec", "ans"} \/ (pc \in {"read", "poll"} /\ stage = "b")) => r <= NR
  /\ pc \in {"begin", "exec", "ans"} => (want = 0 \/ pc = "ans")
  /\ (pc \in {"read", "poll"} /\ stage = "b") => want > 0
  /\ (pc \in {"read", "poll"} /\ stage = "h") => want > 0
  /\ pc = "exec" => stage = "b"
  /\ pc = "ans" => r \in Tool /\ want > 0
  /\ (pc = "done") <=> (c = NC + 1)

\* where the driver is, from where the session is: at most one request ahead, and never past a Tool request
\* before its prompt (cm = r + 2: the request ahead is all sent)
ClientShape ==
  /\ cm >= r /\ cm <= r + 2
  /\ cm = r + 2 => (cpart = "req" /\ cu = 0 /\ Pipe /\ r \notin Tool /\ (r + 1) \notin Tool)
  /\ cpart = "ans" => cm \in Tool /\ cu < AS
  /\ cpart = "req" => cu < S(cm) \/ (cm = NR + 1 /\ cu = 0)
  /\ cm = NR + 1 => cpart = "req" /\ cu = 0
  /\ (cpart = "ans" /\ prompted # cm) => cu = 0
  /\ (cm = r + 1 /\ r \in Tool) => pc \in {"ans", "end", "done"}
  /\ (cm = r + 1 /\ (cu > 0 \/ cpart = "ans")) => (Pipe /\ r \notin Tool)
  /\ prompted <= r
  /\ (prompted = r /\ r <= NR) => pc \in {"ans", "end", "done"}
  /\ pc = "ans" => prompted = r /\ cm \in {r, r + 1}
  /\ pc = "ans" => (cm = r => cpart = "ans")
  /\ ~(pc = "ans" /\ cm = r + 1 /\ cpart = "ans")

\* what the driver sent, counted from the start of the session's request
CRel ==
  IF cm = r
    THEN IF cpart = "req" THEN cu ELSE S(r) + cu
    ELSE IF cm = r + 1
      THEN S(r) + A(r) + (IF cpart = "req" THEN cu ELSE S(r + 1) + cu)
      ELSE S(r) + S(r + 1)

SentRel == pc \notin {"done"} => snt = CRel

\* everything read out of the socket was handed out or waits in the read-ahead
Acct ==
  /\ pc # "done" => got + bq = rd
  /\ rd <= snt
  /\ pc = "ans" => rd = got

\* the read-ahead is empty at a Tool request's run: the driver sent nothing past the request
ToolDrained == (pc \in {"read", "poll", "begin", "exec"} /\ r \in Tool) => (cm = r /\ (cpart = "ans" => cu = 0))

YieldShape ==
  /\ st = "idle" => (outTran /\ pc \in {"read", "poll", "begin", "end", "done"} /\ stage = "h")
  /\ st = "yielded" => (outTran /\ pc \in {"read", "poll", "begin", "end", "done"} /\ stage = "h")
  /\ wake => st = "yielded"

WholeShape ==
  /\ (whole /\ pc \notin {"top", "end", "done"}) => (r <= NR /\ S(r) <= CAP /\ np = 1 /\ nr <= 1)
  /\ (whole /\ nr = 1 /\ pc \in {"read", "poll"}) => stage = "b"
  /\ (whole /\ nr = 0 /\ pc \notin {"top", "end", "done"}) => (pc = "poll" /\ stage = "h" /\ got = 0 /\ bq = 0 /\ snt - rd >= S(r))
  /\ (whole /\ nr = 1 /\ pc \notin {"top", "end", "done", "ans"}) => (got + bq >= S(r) /\ pc # "poll")
  /\ (pc \in {"read", "poll", "begin", "exec"} /\ np = 0 /\ nr = 0) => ~whole

IndInv ==
  /\ TypeInd
  /\ Progress
  /\ ClientShape
  /\ SentRel
  /\ Acct
  /\ ToolDrained
  /\ YieldShape
  /\ WholeShape
  /\ Delivered
  /\ AnsInOrder
  /\ NoCarry
  /\ NoPollWhileBuffered
  /\ NoExecAfterYield
  /\ CostOneRead

CInit ==
  /\ NC = 2 /\ NR = 2 /\ Body = [x \in 1..2 |-> IF x = 1 THEN 3 ELSE 5] /\ Tool = {2} /\ InTran = {1}
  /\ HS \in Nat /\ HS >= 1 /\ CAP \in Nat /\ CAP > HS /\ AS \in Nat /\ AS >= 1 /\ Pipe \in BOOLEAN /\ Faults \in BOOLEAN
  /\ Mutant = "none"

-----------------------------------------------------------------------------
\* constants of the cfgs (P19)
BodyMain == [x \in 1..2 |-> IF x = 1 THEN 3 ELSE 5]
BodyScale == [x \in 1..3 |-> IF x = 3 THEN 5 ELSE 3]
BodyTrace == [x \in 1..3 |-> IF x = 2 THEN 5 ELSE 3]

\* witnesses
NotPipelined == ~(pc = "begin" /\ np + nr = 0)
NotYieldBuffered == ~(pc = "end" /\ endKind = "change" /\ stage = "h" /\ want = 0 /\ np + nr = 0)
NotSplitHeader == ~(pc = "begin" /\ nr >= 2)
NotBigBody == ~(pc = "exec" /\ Body[r] >= CAP)
NotWhole == ~(pc = "exec" /\ whole)
NotSecondConn == ~(pc = "exec" /\ c = 2)
NotEofMid == ~(pc = "end" /\ endKind = "eof" /\ got > 0)
NotEndBuffered == ~(pc = "end" /\ bq > 0)
NotToolAfterPipe == ~(pc = "ans" /\ np + nr = 0)
=============================================================================
