#!/usr/bin/env python3
# instrument.py <scratch worktree>: TLATRACE events for docs/tla/CBRD-27430-slot (SlotLend), map ticket #685.
# Adds lines only. Events go to $CUBRID_TLA_TRACE_FILE, each written inside the step it records (the core mutex
# or the entry lock named in MAP.md), seq from one atomic counter. p = the thread entry's index.
#   Enter out=take|queue            enter_request's core mutex section
#   Acq out=take|queue              a slot taken back after a lock wait (WakeLock's last two branches)
#   WakeGiven                       the waiter returns with the slot it was handed
#   WakeRetry out=take|queue        the waiter was woken without a slot: it takes a free one or queues again
#   Poke w=<waiter> out=woken|gone  release_slot wakes a young request waiter for the slot it left in the pool
#   WakeIntr has=0|1 [rel=..]       the waiter returns interrupted
#   LockWait held=0|1               thread_prepare_suspension, a lock wait of a thread inside a request
#   WakeLock out=kept|timeout|noholder [rel=..]
#   LeaveTake has=0|1, LeaveRel mine=0|1 rel=..
#   Give w=<waiter> out=given|passed
#   PopHand rel=..                  release_slot entered by the daemon, or its loop after a give that passed
#   Steal, Expand rel=.., Shrink k=<slots destroyed>
#   rel=destroy|pop|wake|store|none, with w=<waiter> for pop (a give follows) and wake (a Poke follows)
# Knob: CUBRID_TLA_NO_EXPAND=1 — no stall slot for a waiting request (the model's MaxStall = 0).
import sys
W = sys.argv[1]

def edit(path, edits):
    s = open(W + '/' + path).read()
    for kind, a, add in edits:
        assert s.count(a) == 1, (path, s.count(a), a[:70])
        s = s.replace(a, a + add if kind == 'after' else add + a)
    open(W + '/' + path, 'w').write(s)

edit('src/thread/concurrency_slot.hpp', [
 ('before', '''namespace cubthread
{
  // concurrency_slot_subscriber, concurrency_slot_publisher
''', '''/* TLATRACE: evidence tooling of docs/tla/CBRD-27430-slot */
extern void tla_trace (const char *fmt, ...);
extern void tla_ctx_set (const char *act, int p, const char *extra);
extern bool tla_ctx_take_unused (void);
extern thread_local bool tla_In_request;
extern thread_local bool tla_Wl_released;

'''),
])

edit('src/thread/concurrency_slot.cpp', [
 ('before', '''namespace cubthread
{
  //////////////////////////////////////////////////////////////////////////
  // concurrency_slot_subscriber
''', r'''/* TLATRACE: evidence tooling of docs/tla/CBRD-27430-slot, events into $CUBRID_TLA_TRACE_FILE */
#include <stdarg.h>
thread_local bool tla_In_request = false;
thread_local bool tla_Wl_released = false;
static thread_local const char *tla_Ctx_act = NULL;
static thread_local int tla_Ctx_p = -1;
static thread_local const char *tla_Ctx_extra = "";
void
tla_trace (const char *fmt, ...)
{
  static std::mutex mtx;
  static unsigned long long seq = 0;
  static FILE *fp = NULL;
  char body[512];
  va_list ap;
  const char *path = getenv ("CUBRID_TLA_TRACE_FILE");

  if (path == NULL)
    {
      return;
    }
  va_start (ap, fmt);
  vsnprintf (body, sizeof (body), fmt, ap);
  va_end (ap);
  std::lock_guard<std::mutex> guard (mtx);
  if (fp == NULL)
    {
      fp = fopen (path, "a");
    }
  if (fp != NULL)
    {
      fprintf (fp, "TLATRACE seq=%llu %s\n", ++seq, body);
      fflush (fp);
    }
}

void
tla_ctx_set (const char *act, int p, const char *extra)
{
  tla_Ctx_act = act;
  tla_Ctx_p = p;
  tla_Ctx_extra = extra;
}

bool
tla_ctx_take_unused (void)
{
  bool unused = tla_Ctx_act != NULL;
  tla_Ctx_act = NULL;
  return unused;
}

/* the first decision of release_slot () belongs to the caller's step, a later one is the loop's (PopHand) */
static void
tla_rel (const char *rel, int w)
{
  char who[64];

  if (tla_Ctx_act != NULL)
    {
      snprintf (who, sizeof (who), "a=%s p=%d %s", tla_Ctx_act, tla_Ctx_p, tla_Ctx_extra);
      tla_Ctx_act = NULL;
    }
  else
    {
      snprintf (who, sizeof (who), "a=PopHand p=-1");
    }
  if (w >= 0)
    {
      tla_trace ("%s rel=%s w=%d", who, rel, w);
    }
  else
    {
      tla_trace ("%s rel=%s", who, rel);
    }
}

'''),
 ('after', '''	    assert (thread_p->m_slot->get_owner_pool () && thread_p->m_slot->get_holder_pool ());

	    check_surplus_slots ();
''', '''	    tla_trace ("a=%s p=%d out=take", retry ? "WakeRetry" : is_request ? "Enter" : "Acq", thread_p->index);
'''),
 ('before', '''	ulock.unlock ();

	saved_status = thread_p->resume_status;
''', '''	tla_trace ("a=%s p=%d out=queue", retry ? "WakeRetry" : is_request ? "Enter" : "Acq", thread_p->index);
'''),
 ('after', '''    if (thread_p->resume_status == THREAD_CONCURRENCY_SLOT_RESUMED)
      {
	assert (thread_p->m_slot);
''', '''	tla_trace ("a=WakeGiven p=%d", thread_p->index);
'''),
 ('after', '''    if (thread_p->m_slot)
      {
	// I was handed over the slot and just after interrupted
''', '''	tla_ctx_set ("WakeIntr", thread_p->index, "has=1");
'''),
 ('before', '''    // remove myself from the waiter list
''', '''    tla_trace ("a=WakeIntr p=%d has=0", thread_p->index);
'''),
 ('after', '''    if (slot->m_owner_pool == this && m_target_count < m_slot_count)
      {
	slot.reset ();

	m_slot_count--;
''', '''	tla_rel ("destroy", -1);
'''),
 ('after', '''    slot = give_to_waiter (std::move (slot), ulock, handoff);
    if (slot)
      {
	m_available_slots.emplace (std::move (slot));
''', '''	tla_rel ("store", -1);
'''),
 ('before', '''    thread_p->m_slot = try_acquire_slot (ulock);
    if (!thread_p->m_slot)
      {
	thread_p->m_slot = acquire_temporary_slot (ulock);
      }
''', '''    std::size_t tla_count = m_slot_count;
'''),
 ('after', '''    thread_p->m_slot = try_acquire_slot (ulock);
    if (!thread_p->m_slot)
      {
	thread_p->m_slot = acquire_temporary_slot (ulock);
      }
''', '''    if (tla_In_request)
      {
	tla_trace ("a=Acq p=%d out=%s", thread_p->index, m_slot_count > tla_count ? "temp" : "take");
      }
'''),
 ('before', '''	ulock.unlock ();
	UNIT_TEST_STEP ("rel.popped");
	waiter->lock ();
''', '''	tla_rel (wake_only ? "wake" : "pop", waiter->index);
'''),
 ('before', '''	    thread_wakeup_already_had_mutex (waiter, THREAD_CONCURRENCY_SLOT_RESUMED);
''', '''	    tla_trace ("a=%s p=-1 w=%d out=%s", wake_only ? "Poke" : "Give", waiter->index, wake_only ? "woken" : "given");
'''),
 ('after', '''	// already INTERRUPTED
''', '''	tla_trace ("a=%s p=-1 w=%d out=%s", wake_only ? "Poke" : "Give", waiter->index, wake_only ? "gone" : "passed");
'''),
 ('after', '''      m_request_entries.push_back (thread_p);
''', '''      tla_In_request = true;
'''),
 ('before', '''    thread_p->m_slot = nullptr;
    thread_p->unlock ();
    UNIT_TEST_STEP ("leave.took");

    {
      std::unique_lock<std::mutex> ulock (*m_mutex);

      // shortcut''', '''    tla_trace ("a=LeaveTake p=%d has=%d", thread_p->index, slot ? 1 : 0);
    tla_In_request = false;
'''),
 ('after', '''      ++m_completed_request_count;
''', '''      if (slot && slot->m_owner_pool == this)
	{
	  tla_ctx_set ("LeaveRel", thread_p->index, "mine=1");
	}
      else
	{
	  tla_trace ("a=LeaveRel p=%d mine=%d rel=%s", thread_p->index, slot ? 1 : 0, slot ? "borrowed" : "none");
	}
'''),
 ('after', '''	slots.emplace_back (std::move (thread_ref.m_slot));
	thread_ref.m_slot = nullptr;
''', '''	tla_trace ("a=Steal p=%d", thread_ref.index);
'''),
])

edit('src/thread/thread_entry.cpp', [
 ('after', '''	case THREAD_LOCK_SUSPENDED:
	  // this entry belongs to an elastic worker pool
	  holder = static_cast<void *> (thread_p->m_slot->get_holder_pool ());
	  assert (holder);
	  thread_p->start_waiting ();
''', '''	  if (tla_In_request)
	    {
	      tla_trace ("a=LockWait p=%d held=1", thread_p->index);
	    }
'''),
 ('before', '''#endif

  // trace
  if (thread_p->event_stats.trace_slow_query == true)
    {
      switch (suspended_reason)
	{
	case THREAD_LOCK_SUSPENDED:
	case THREAD_PGBUF_SUSPENDED:
	  start_time = thread_clock_type::now ();''', '''  else if (suspended_reason == THREAD_LOCK_SUSPENDED && tla_In_request)
    {
      tla_trace ("a=LockWait p=%d held=0", thread_p->index);
    }
'''),
 ('after', '''	  if (thread_p->m_slot)
	    {
	      // 0. Interrupted & the entry still holds its slot (wait time < threshold)
''', '''	      tla_ctx_set ("WakeLock", thread_p->index, "out=timeout");
	      tla_Wl_released = true;
'''),
 ('after', '''	  if (thread_p->m_slot)
	    {
	      // 1. the entry still holds its slot (wait time < threshold)
	      thread_p->stop_waiting ();
''', '''	      if (tla_In_request)
		{
		  tla_trace ("a=WakeLock p=%d out=kept", thread_p->index);
		}
'''),
 ('before', '''#endif

  thread_p->m_status = status;
  thread_p->stop_wait_clock ();
}''', '''  if (suspended_reason == THREAD_LOCK_SUSPENDED && tla_In_request)
    {
      if (holder == nullptr)
	{
	  tla_trace ("a=WakeLock p=%d out=noholder", thread_p->index);
	}
      else if ((timedout || thread_p->resume_status == THREAD_RESUME_DUE_TO_INTERRUPT
		|| thread_p->resume_status == THREAD_RESUME_DUE_TO_SHUTDOWN) && !tla_Wl_released)
	{
	  /* the slot was already gone: no release_slot () wrote the event */
	  tla_trace ("a=WakeLock p=%d out=timeout rel=none", thread_p->index);
	}
      tla_Wl_released = false;
    }
'''),
])

edit('src/thread/thread_worker_pool_elastic.hpp', [
 ('before', '''	++m_stall_slot_count;
	added_stall_slot = true;
''', '''	if (getenv ("CUBRID_TLA_NO_EXPAND") != NULL)
	  {
	    return false;
	  }
	tla_ctx_set ("Expand", -1, "");
'''),
 ('after', '''	++m_stall_slot_count;
	added_stall_slot = true;
	m_slots.adjust_concurrency (get_target_slot_count (), ulock);
''', '''	if (tla_ctx_take_unused ())
	  {
	    tla_trace ("a=Expand p=-1 rel=none");
	  }
'''),
 ('after', '''	return false;
      }

    --m_stall_slot_count;
    m_slots.adjust_concurrency (get_target_slot_count (), ulock);
''', '''    {
      UINT64 tla_total = 0, tla_target = 0;
      INT64 tla_busy = 0;
      m_slots.get_runtime_stats (tla_total, tla_target, tla_busy);
      tla_trace ("a=Shrink p=-1 total=%llu", (unsigned long long) tla_total);
    }
'''),
])

# the tracer's own thread-locals are no session's state (the fold's session-end TLS check)
edit('src/connection/driver_session.cpp', [
 ('after', '''        "cas_default_lock_timeout", "cas_default_ansi_quotes", "cas_default_no_backslash_escapes",
''', '''        "tla_In_request", "tla_Wl_released", "tla_Ctx_act", "tla_Ctx_p", "tla_Ctx_extra",
'''),
])
