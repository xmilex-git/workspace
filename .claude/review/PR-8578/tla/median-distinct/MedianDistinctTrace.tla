------------------------- MODULE MedianDistinctTrace -------------------------
(* Trace validation: is a run of the instrumented head build (2f8106c5b + TLATRACE in
   result_handler<BUILDVALUE_OPT>::initialize_node, write, accumulate_node<PT_MEDIAN>, finalize_node,
   qdata_finalize_aggregate_list and pt_print_function, MAP.md "Trace validation") a behavior of
   MedianDistinct's operators?  A worker clone logs the list it opens for an aggregate (Open: function, DISTINCT,
   column type), every value it inserts as it is (Raw: operand type) or after the cast to the function domain
   (Cast: operand type, value type after the cast), and the tuples its DISTINCT list holds when finalize_node
   chains it (Merge).  The leader logs the tuples the interpolation read (Final).  The client logs every MEDIAN
   it prints (Print).  Type ids are DB_TYPE values, function ids FUNC_CODE values. *)
EXTENDS MedianDistinct, MedianDistinctTraceData, Sequences

CONSTANTS TraceLog
VARIABLES t,   \* events consumed
  ks           \* per (worker, function): the list's state
TVars == <<vars, t, ks>>

Ev == TraceLog[t + 1]
Keys == {<<TraceLog[i].p, TraceLog[i].f>> : i \in {j \in 1..Len(TraceLog) : TraceLog[j].a = "Open"}}
Idle == [s |-> "idle", lt |-> 0, opt |-> "all", cnt |-> 0, merged |-> 0]

Fn(c) == IF c = 972 THEN "median" ELSE IF c = 902 THEN "sum" ELSE "other"
Opt(x) == IF x = 1 THEN "distinct" ELSE "all"
TName(id) == IF id = 3 THEN "double" ELSE IF id = 12 THEN "date" ELSE IF id = 4 THEN "varchar" ELSE "int"
TypeId(tn) == IF tn = "double" THEN 3 ELSE IF tn = "date" THEN 12 ELSE -1

RECURSIVE SumMerged(_, _), SumCnt(_, _)
SumMerged(S, m) == IF S = {} THEN 0 ELSE LET k == CHOOSE x \in S : TRUE IN m[k].merged + SumMerged(S \ {k}, m)
SumCnt(S, m) == IF S = {} THEN 0 ELSE LET k == CHOOSE x \in S : TRUE IN m[k].cnt + SumCnt(S \ {k}, m)

\* one model state: the trace's events carry the aggregate, the run fixes nothing the model would choose
TInit ==
  /\ stage = "write" /\ f = "median" /\ opt = "distinct" /\ typ = "int" /\ bad = FALSE
  /\ asg = [i \in 1..N |-> "w1"] /\ written = {} /\ wl = [w \in Workers |-> {}] /\ peek = "int" /\ err = FALSE
  /\ res = {} /\ q2 = "none" /\ res2 = "none"
  /\ t = 0 /\ ks = [k \in Keys |-> Idle]

\* initialize_node: the clone's list is opened; a MEDIAN list is in the function domain
TOpen ==
  /\ Ev.a = "Open" /\ Fn(Ev.f) \in {"median", "sum"}
  /\ Fn(Ev.f) = "median" => Ev.lt \in {TypeId("double"), TypeId("date")}
  /\ ks' = [ks EXCEPT ![<<Ev.p, Ev.f>>] = [s |-> "open", lt |-> Ev.lt, opt |-> Opt(Ev.distinct), cnt |-> 0,
                                            merged |-> 0]]
  /\ UNCHANGED vars

\* Write through accumulate_node<PT_MEDIAN>: the head's branch for this aggregate is not the raw insert, and the
\* value it inserts is in the list's column domain (TypeMatch)
TCast ==
  /\ Ev.a = "Cast" /\ <<Ev.p, Ev.f>> \in Keys
  /\ LET k == <<Ev.p, Ev.f>> IN
     /\ ks[k].s = "open" /\ ks[k].lt = Ev.lt /\ ks[k].opt = Opt(Ev.distinct)
     /\ Fn(Ev.f) = "median" /\ ~RawB("median", Opt(Ev.distinct))
     /\ Ev.vout = TypeId(FD(TName(Ev.vin))) /\ Ev.vout = Ev.lt
     /\ ks' = [ks EXCEPT ![k].cnt = @ + 1]
  /\ UNCHANGED vars

\* Write through the raw DISTINCT insert: only a non-interpolation DISTINCT aggregate, in its operand's domain
TRaw ==
  /\ Ev.a = "Raw" /\ <<Ev.p, Ev.f>> \in Keys
  /\ LET k == <<Ev.p, Ev.f>> IN
     /\ ks[k].s = "open" /\ ks[k].lt = Ev.lt /\ ks[k].opt = Opt(Ev.distinct)
     /\ RawB(Fn(Ev.f), Opt(Ev.distinct))
     /\ Ev.vin = Ev.lt
     /\ ks' = [ks EXCEPT ![k].cnt = @ + 1]
  /\ UNCHANGED vars

\* finalize_node on a DISTINCT list: the list keeps one tuple a value (Ins), so no more than the rows written
TMerge ==
  /\ Ev.a = "Merge" /\ <<Ev.p, Ev.f>> \in Keys
  /\ LET k == <<Ev.p, Ev.f>> IN
     /\ ks[k].s = "open" /\ ks[k].opt = "distinct"
     /\ Ev.tuples <= ks[k].cnt
     /\ ks' = [ks EXCEPT ![k].s = "merged", ![k].merged = Ev.tuples]
  /\ UNCHANGED vars

\* Final: a DISTINCT MEDIAN reads the chained lists sorted distinct (no more values than tuples chained); a MEDIAN
\* without DISTINCT reads every row its workers inserted
TFinal ==
  /\ Ev.a = "Final" /\ Fn(Ev.f) = "median" /\ Ev.err = 0
  /\ LET mk == {k \in Keys : k[2] = Ev.f /\ ks[k].s = "merged"}
         ok == {k \in Keys : k[2] = Ev.f /\ ks[k].s = "open" /\ ks[k].opt = "all"}
     IN /\ IF Ev.distinct = 1 THEN mk # {} /\ 1 <= Ev.n /\ Ev.n <= SumMerged(mk, ks)
           ELSE ok # {} /\ Ev.n = SumCnt(ok, ks)
        /\ ks' = [k \in Keys |-> IF k \in mk \cup ok THEN Idle ELSE ks[k]]
  /\ UNCHANGED vars

\* pt_print_function: a DISTINCT MEDIAN prints a text no MEDIAN without DISTINCT prints (CacheKey)
TPrint ==
  /\ Ev.a = "Print" /\ Fn(Ev.f) = "median"
  /\ Ev.distinct = 1 => Key("distinct") # Key("all")
  /\ UNCHANGED <<vars, ks>>

Logged ==
  /\ t < Len(TraceLog)
  /\ t' = t + 1
  /\ (TOpen \/ TCast \/ TRaw \/ TMerge \/ TFinal \/ TPrint)

TSpec == TInit /\ [][Logged]_TVars
TraceNotDone == t < Len(TraceLog)
=============================================================================
