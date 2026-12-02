----------------------- MODULE OvfLeftoverTraceData -----------------------
(* Auto-generated from instrumented PR 8714 traces (file order preserved). *)
TraceMaxId == 1920

DirectTrace == <<
  [act |-> "Swap", oid |-> 1919, moved |-> 678, page |-> 1, purpose |-> 0, hit |-> 0, found |-> 0, pages_read |-> 0, keep_last |-> 0, has_next |-> 0, last_oid |-> 0, next_sep |-> 0, split_at |-> 0, num_objects |-> 0, sep_oid |-> 0],
  [act |-> "CrashAfterSwap", oid |-> 1919, moved |-> 678, page |-> 1, purpose |-> 0, hit |-> 0, found |-> 0, pages_read |-> 0, keep_last |-> 0, has_next |-> 0, last_oid |-> 0, next_sep |-> 0, split_at |-> 0, num_objects |-> 0, sep_oid |-> 0],
  [act |-> "LeftoverCheck", oid |-> 1919, moved |-> 0, page |-> 1, purpose |-> 10, hit |-> 1, found |-> 0, pages_read |-> 0, keep_last |-> 0, has_next |-> 0, last_oid |-> 0, next_sep |-> 0, split_at |-> 0, num_objects |-> 0, sep_oid |-> 0],
  [act |-> "KeyDumpSummary", oid |-> 678, moved |-> 0, page |-> 1, purpose |-> 0, hit |-> 0, found |-> 1, pages_read |-> 3, keep_last |-> 0, has_next |-> 0, last_oid |-> 677, next_sep |-> 679, split_at |-> 0, num_objects |-> 0, sep_oid |-> 0],
  [act |-> "DirLookup", oid |-> 1915, moved |-> 0, page |-> 4, purpose |-> 2, hit |-> 0, found |-> 1, pages_read |-> 3, keep_last |-> 0, has_next |-> 0, last_oid |-> 0, next_sep |-> 0, split_at |-> 0, num_objects |-> 0, sep_oid |-> 0],
  [act |-> "DirLookup", oid |-> 1915, moved |-> 0, page |-> 4, purpose |-> 9, hit |-> 0, found |-> 1, pages_read |-> 3, keep_last |-> 0, has_next |-> 0, last_oid |-> 0, next_sep |-> 0, split_at |-> 0, num_objects |-> 0, sep_oid |-> 0],
  [act |-> "LeftoverCheck", oid |-> 1915, moved |-> 0, page |-> 1, purpose |-> 10, hit |-> 0, found |-> 0, pages_read |-> 0, keep_last |-> 0, has_next |-> 0, last_oid |-> 0, next_sep |-> 0, split_at |-> 0, num_objects |-> 0, sep_oid |-> 0],
  [act |-> "DirLookup", oid |-> 1915, moved |-> 0, page |-> 4, purpose |-> 10, hit |-> 0, found |-> 0, pages_read |-> 3, keep_last |-> 0, has_next |-> 0, last_oid |-> 0, next_sep |-> 0, split_at |-> 0, num_objects |-> 0, sep_oid |-> 0]
>>

SplitTrace == <<
  [act |-> "Swap", oid |-> 1920, moved |-> 1917, page |-> 5, purpose |-> 0, hit |-> 0, found |-> 0, pages_read |-> 0, keep_last |-> 0, has_next |-> 0, last_oid |-> 0, next_sep |-> 0, split_at |-> 0, num_objects |-> 0, sep_oid |-> 0],
  [act |-> "CrashAfterSwap", oid |-> 1920, moved |-> 1917, page |-> 5, purpose |-> 0, hit |-> 0, found |-> 0, pages_read |-> 0, keep_last |-> 0, has_next |-> 0, last_oid |-> 0, next_sep |-> 0, split_at |-> 0, num_objects |-> 0, sep_oid |-> 0],
  [act |-> "SplitKeepLast", oid |-> 0, moved |-> 0, page |-> 5, purpose |-> 0, hit |-> 0, found |-> 0, pages_read |-> 0, keep_last |-> 1, has_next |-> 1, last_oid |-> 1920, next_sep |-> 1918, split_at |-> 339, num_objects |-> 678, sep_oid |-> 1916],
  [act |-> "SplitKeepLast", oid |-> 0, moved |-> 0, page |-> 5, purpose |-> 0, hit |-> 0, found |-> 0, pages_read |-> 0, keep_last |-> 1, has_next |-> 1, last_oid |-> 1920, next_sep |-> 1916, split_at |-> 339, num_objects |-> 678, sep_oid |-> 1631],
  [act |-> "LeftoverCheck", oid |-> 1920, moved |-> 0, page |-> 5, purpose |-> 10, hit |-> 1, found |-> 0, pages_read |-> 0, keep_last |-> 0, has_next |-> 0, last_oid |-> 0, next_sep |-> 0, split_at |-> 0, num_objects |-> 0, sep_oid |-> 0]
>>
=============================================================================
