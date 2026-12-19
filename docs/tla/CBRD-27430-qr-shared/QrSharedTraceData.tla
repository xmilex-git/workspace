---- MODULE QrSharedTraceData ----
\* Recorded from query_replace.c via test_qr_shared_paths --record

SharedStrike == <<
  [a |-> "Observe", s |-> 1, gen |-> 1, seq |-> 0, ref |-> 0, stale |-> 0, streak |-> 0, dis |-> 0, freed |-> 0],
  [a |-> "Acquire", s |-> 1, gen |-> 1, seq |-> 0, ref |-> 1, stale |-> 0, streak |-> 0, dis |-> 0, freed |-> 0],
  [a |-> "Observe", s |-> 2, gen |-> 1, seq |-> 0, ref |-> 0, stale |-> 0, streak |-> 0, dis |-> 0, freed |-> 0],
  [a |-> "Acquire", s |-> 2, gen |-> 1, seq |-> 0, ref |-> 2, stale |-> 0, streak |-> 0, dis |-> 0, freed |-> 0],
  [a |-> "RecordStrikeAtomic", s |-> 1, gen |-> 0, seq |-> 0, ref |-> 0, stale |-> 0, streak |-> 1, dis |-> 0, freed |-> 0],
  [a |-> "RecordStrikeAtomic", s |-> 2, gen |-> 0, seq |-> 0, ref |-> 0, stale |-> 0, streak |-> 2, dis |-> 1, freed |-> 0],
  [a |-> "IsDisabled", s |-> 1, gen |-> 0, seq |-> 0, ref |-> 0, stale |-> 0, streak |-> 0, dis |-> 1, freed |-> 0],
  [a |-> "Release", s |-> 1, gen |-> 0, seq |-> 0, ref |-> 1, stale |-> 0, streak |-> 0, dis |-> 0, freed |-> 0],
  [a |-> "Release", s |-> 2, gen |-> 0, seq |-> 0, ref |-> 0, stale |-> 0, streak |-> 0, dis |-> 0, freed |-> 0]
>>

SharedStrikeBadRef == <<
  [a |-> "Observe", s |-> 1, gen |-> 1, seq |-> 0, ref |-> 0, stale |-> 0, streak |-> 0, dis |-> 0, freed |-> 0],
  [a |-> "Acquire", s |-> 1, gen |-> 1, seq |-> 0, ref |-> 1, stale |-> 0, streak |-> 0, dis |-> 0, freed |-> 0],
  [a |-> "Observe", s |-> 2, gen |-> 1, seq |-> 0, ref |-> 0, stale |-> 0, streak |-> 0, dis |-> 0, freed |-> 0],
  [a |-> "Acquire", s |-> 2, gen |-> 1, seq |-> 0, ref |-> 2, stale |-> 0, streak |-> 0, dis |-> 0, freed |-> 0],
  [a |-> "RecordStrikeAtomic", s |-> 1, gen |-> 0, seq |-> 0, ref |-> 0, stale |-> 0, streak |-> 1, dis |-> 0, freed |-> 0],
  [a |-> "RecordStrikeAtomic", s |-> 2, gen |-> 0, seq |-> 0, ref |-> 0, stale |-> 0, streak |-> 2, dis |-> 1, freed |-> 0],
  [a |-> "IsDisabled", s |-> 1, gen |-> 0, seq |-> 0, ref |-> 0, stale |-> 0, streak |-> 0, dis |-> 1, freed |-> 0],
  [a |-> "Release", s |-> 2, gen |-> 0, seq |-> 0, ref |-> 0, stale |-> 0, streak |-> 0, dis |-> 0, freed |-> 0]
>>

====
