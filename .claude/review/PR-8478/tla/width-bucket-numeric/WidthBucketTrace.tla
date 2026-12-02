-------------------------- MODULE WidthBucketTrace --------------------------
(* Trace validation: is a run of the instrumented head build (47cf0d54b + TLATRACE after the call of
   db_width_bucket_calculate_numeric in db_width_bucket, MAP.md "Trace validation") a behavior of WidthBucket?
   An event carries the four arguments in units (CUBRID_TLA_WB_UNIT_EXP: 252 for the runs at the smallest NUMERIC,
   0 for integers), the error flag and the bucket the function wrote.  One event is Again then Compute. *)
EXTENDS WidthBucket, WidthBucketTraceData, Sequences

CONSTANTS TraceLog
VARIABLE t
TVars == <<vars, t>>

TInit ==
  /\ stage = "done" /\ v1 = 0 /\ v2 = 0 /\ v3 = 0 /\ k = 1
  /\ res = Outcome(0, 0, 0, 1).res /\ err = FALSE /\ crash = FALSE
  /\ t = 0

Logged ==
  /\ t < Len(TraceLog)
  /\ LET e == TraceLog[t + 1]
         o == Outcome(e.v1, e.v2, e.v3, e.k)
     IN /\ e.a = "Wb"
        /\ ~o.crash /\ o.res = e.res /\ o.err = (e.err = 1)
        /\ stage' = "done" /\ v1' = e.v1 /\ v2' = e.v2 /\ v3' = e.v3 /\ k' = e.k
        /\ res' = o.res /\ err' = o.err /\ crash' = o.crash
  /\ t' = t + 1

TSpec == TInit /\ [][Logged]_TVars
TraceNotDone == t < Len(TraceLog)
=============================================================================
