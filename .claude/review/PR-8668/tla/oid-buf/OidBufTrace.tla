---------------------------- MODULE OidBufTrace ----------------------------
(* Trace validation: is a run of the instrumented head build (342186c9ca + TLATRACE, MAP.md "Trace validation") a
   behavior of OidBuf's rules, on the real numbers (OIDs; MinCapR = two 16K pages = 4096 OIDs)?  Events:
   Init (scan_initialize () pushed a buffer), Alloc (oc = ISCAN_OID_BUFFER_COUNT read once, need =
   capacity_needed), Pop (the reuse list's head c and keep, or c = 0 for an empty list), New (scan_alloc_oid_list ()),
   Limit (max_oid_cnt and capacity the scan gets), Iter (btree_range_scan () starts an iteration, n = 0; part = the key
   is partially processed), Resume (the partial key goes on), Key (a key start: d = 0 go after the count check (cnt =
   leaf and first overflow OIDs), d = 3 go with an empty buffer, d = 1 the new end, d = 2 the count end), Leaf (l
   OIDs in the leaf record, v saved), Ovf (an overflow page of c OIDs: h = 1 the hard stop, h = 0 v saved), KeyDone,
   Free (scan_free_iscan_oid_buf_list (): kept = back on the list).  The pool is the real LIFO list. *)
EXTENDS OidBuf, OidBufTraceData, Sequences

CONSTANTS TraceLog, MinCapR
VARIABLES i, stack, ph, toc, tneed, tcap, tmx, tn, ended, partial, keys
TVars == <<vars, i, stack, ph, toc, tneed, tcap, tmx, tn, ended, partial, keys>>
Ev == TraceLog[i + 1]

TInit == Init /\ i = 0 /\ stack = <<>> /\ ph = "idle" /\ toc = 0 /\ tneed = 0 /\ tcap = 0 /\ tmx = 0 /\ tn = 0
         /\ ended = FALSE /\ partial = FALSE /\ keys = 0

TBoot == Ev.a = "Init" /\ ph = "idle" /\ Ev.cap >= MinCapR /\ stack' = <<Ev.cap>> \o stack
         /\ UNCHANGED <<ph, toc, tneed, tcap, tmx, tn, ended, partial, keys>>
TAlloc == Ev.a = "Alloc" /\ ph = "idle" /\ Ev.need = Max(MinCapR, Ev.oc) /\ toc' = Ev.oc /\ tneed' = Ev.need
          /\ ph' = "alloc" /\ UNCHANGED <<stack, tcap, tmx, tn, ended, partial, keys>>
TPop == Ev.a = "Pop" /\ ph = "alloc"
        /\ (IF Ev.c = 0
           THEN stack = <<>> /\ Ev.keep = 0 /\ ph' = "new" /\ UNCHANGED <<stack, tcap>>
           ELSE /\ stack # <<>> /\ Head(stack) = Ev.c /\ stack' = Tail(stack)
                /\ Ev.keep = (IF Ev.c >= tneed THEN 1 ELSE 0)
                /\ IF Ev.keep = 1 THEN ph' = "limit" /\ tcap' = Ev.c ELSE ph' = "new" /\ UNCHANGED tcap)
        /\ UNCHANGED <<toc, tneed, tmx, tn, ended, partial, keys>>
TNew == Ev.a = "New" /\ ph = "new" /\ Ev.cap >= MinCapR /\ tcap' = Ev.cap /\ ph' = "limit"
        /\ UNCHANGED <<stack, toc, tneed, tmx, tn, ended, partial, keys>>
\* C1 and C3: the limit is what the parameter asked, cut to the capacity
TLimit == Ev.a = "Limit" /\ ph = "limit" /\ Ev.cap = tcap /\ Ev.mx = Min(toc, tcap) /\ Ev.mx <= Ev.cap
          /\ tmx' = Ev.mx /\ ph' = "scan" /\ tn' = 0
          /\ UNCHANGED <<stack, toc, tneed, tcap, ended, partial, keys>>
TIter == Ev.a = "Iter" /\ ph = "scan" /\ Ev.part = (IF partial THEN 1 ELSE 0) /\ tn' = 0 /\ ended' = FALSE
         /\ UNCHANGED <<stack, ph, toc, tneed, tcap, tmx, partial, keys>>
TResume == Ev.a = "Resume" /\ ph = "scan" /\ partial /\ ~ended /\ Ev.n = tn /\ partial' = FALSE
           /\ UNCHANGED <<stack, ph, toc, tneed, tcap, tmx, tn, ended, keys>>
\* the key start rules of btree_range_scan_select_visible_oids () at the head
TKey == Ev.a = "Key" /\ ph = "scan" /\ ~ended /\ ~partial /\ Ev.n = tn /\ Ev.mx = tmx
        /\ (CASE Ev.d = 1 -> tn > 0 /\ tn > tmx /\ ended' = TRUE
             [] Ev.d = 2 -> tn > 0 /\ tn <= tmx /\ tn + Ev.cnt > tmx /\ ended' = TRUE
             [] Ev.d = 0 -> tn > 0 /\ tn <= tmx /\ tn + Ev.cnt <= tmx /\ tn + Ev.cnt <= tcap /\ UNCHANGED ended
             [] Ev.d = 3 -> tn = 0 /\ UNCHANGED ended
             [] OTHER -> FALSE)
        /\ UNCHANGED <<stack, ph, toc, tneed, tcap, tmx, tn, partial, keys>>
\* C2: never more OIDs than the buffer holds
TLeaf == Ev.a = "Leaf" /\ ph = "scan" /\ ~ended /\ ~partial /\ Ev.v <= Ev.l /\ tn + Ev.v <= tcap /\ tn' = tn + Ev.v
         /\ UNCHANGED <<stack, ph, toc, tneed, tcap, tmx, ended, partial, keys>>
\* C2 and C6: an overflow page is read whole within the capacity, or stops the iteration with OIDs in the buffer
TOvf == Ev.a = "Ovf" /\ ph = "scan" /\ ~ended /\ ~partial
        /\ (IF Ev.h = 1
           THEN Ev.n = tn /\ Ev.cap = tcap /\ tn + Ev.c > tcap /\ tn > 0 /\ ended' = TRUE /\ partial' = TRUE
                /\ UNCHANGED tn
           ELSE tn + Ev.c <= tcap /\ Ev.v <= Ev.c /\ tn' = tn + Ev.v /\ UNCHANGED <<ended, partial>>)
        /\ UNCHANGED <<stack, ph, toc, tneed, tcap, tmx, keys>>
TKeyDone == Ev.a = "KeyDone" /\ ph = "scan" /\ ~ended /\ ~partial /\ keys' = keys + 1
            /\ UNCHANGED <<stack, ph, toc, tneed, tcap, tmx, tn, ended, partial>>
TFree == Ev.a = "Free" /\ ph = "scan" /\ Ev.cap = tcap
         /\ (IF Ev.kept = 1 THEN stack' = <<Ev.cap>> \o stack ELSE UNCHANGED stack)
         /\ ph' = "idle" /\ tcap' = 0 /\ tmx' = 0 /\ tn' = 0 /\ ended' = FALSE /\ partial' = FALSE
         /\ UNCHANGED <<toc, tneed, keys>>

TNext == /\ i < Len(TraceLog)
         /\ (TBoot \/ TAlloc \/ TPop \/ TNew \/ TLimit \/ TIter \/ TResume \/ TKey \/ TLeaf \/ TOvf \/ TKeyDone \/ TFree)
         /\ i' = i + 1 /\ UNCHANGED vars
TSpec == TInit /\ [][TNext]_TVars
TraceNotDone == i < Len(TraceLog)
=============================================================================
