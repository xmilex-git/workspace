#!/usr/bin/env python3
# instrument.py <scratch worktree> — adds the TLATRACE events of docs/tla/CBRD-27430-I10/CrashBlockTrace.tla to a
# scratch worktree of the I10 commit (never a commit of its own).  Only adds lines.  The server writes the events to
# $CUBRID_TLA_TRACE_FILE (opened at boot, O_APPEND); seq starts at the boot's time in microseconds, so the events of
# successive server processes order by seq.  Events: Boot, Start, Enter, Exit, Finish, Fault, Write, Reset, Return.
import sys

ws = sys.argv[1]


def edit(path, old, new, count=1):
    p = ws + "/" + path
    s = open(p).read()
    assert s.count(old) == count, (path, old[:80], s.count(old))
    open(p, "w").write(s.replace(old, new))


S = "src/broker/cas_server_support.cpp"
# the trace writer and its helpers
edit(S, "static void cas_server_crash_block_boot (void);\n", """static void cas_server_crash_block_boot (void);
static int tla_fd = -1;
static std::atomic<unsigned long long> tla_seq { 0 };
static thread_local bool tla_wrote = false;
extern "C++" void tla_trace (const char *fmt, ...);
void
tla_trace (const char *fmt, ...)
{
  if (tla_fd < 0)
    {
      return;
    }
  char line[1024];
  int n = snprintf (line, sizeof (line), "TLATRACE seq=%llu ", tla_seq.fetch_add (1));
  va_list ap;
  va_start (ap, fmt);
  n += vsnprintf (line + n, sizeof (line) - n - 1, fmt, ap);
  va_end (ap);
  if (n > (int) sizeof (line) - 2)
    {
      n = (int) sizeof (line) - 2;
    }
  line[n++] = '\\n';
  (void) write (tla_fd, line, (std::size_t) n);
}
extern "C++" long tla_tid (void);
long
tla_tid (void)
{
  return (long) syscall (SYS_gettid);
}
extern "C++" bool tla_take_wrote (void);
bool
tla_take_wrote (void)
{
  const bool w = tla_wrote;
  tla_wrote = false;
  return w;
}
extern "C++" bool tla_busy (void);
static std::uint64_t cas_crash_block_hash (std::uint64_t hash, const char *bytes, std::size_t size);
static void cas_crash_block_hex (std::uint64_t hash, char *text);
""")
edit(S, "#include <semaphore.h>\n", "#include <semaphore.h>\n#include <stdarg.h>\n#include <sys/syscall.h>\n")
# Boot: at the end of the load
edit(S, """  cas_Block_fd = open (cas_Block_path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0600);
}
""", """  cas_Block_fd = open (cas_Block_path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0600);
  {
    std::string blk;
    for (const cas_block_entry &e : cas_Block_table)
      {
	char hex[17] = { 0 };
	cas_crash_block_hex (e.hash, hex);
	blk += (blk.empty () ? "" : ",") + std::string (hex);
      }
    tla_trace ("a=Boot p=0 b=%s blk=%s", cas_Block_build, blk.c_str ());
  }
}
""")
edit(S, """  cas_Block_build_size = std::strlen (cas_Block_build);
  snprintf (cas_Block_path, sizeof (cas_Block_path), "%s%c%s_crash_block", log_Path, PATH_SEPARATOR, log_Prefix);
""", """  cas_Block_build_size = std::strlen (cas_Block_build);
  snprintf (cas_Block_path, sizeof (cas_Block_path), "%s%c%s_crash_block", log_Path, PATH_SEPARATOR, log_Prefix);
  if (getenv ("CUBRID_TLA_TRACE_FILE") != NULL)
    {
      struct timespec now;
      clock_gettime (CLOCK_REALTIME, &now);
      tla_seq = (unsigned long long) now.tv_sec * 1000000ULL + (unsigned long long) now.tv_nsec / 1000ULL;
      tla_fd = open (getenv ("CUBRID_TLA_TRACE_FILE"), O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0600);
    }
""")
# Start: a refusal at the check (r=1), or the statement published (r=0: prepare after its check, execute and
# execute_array of a prepared statement, execute_batch after its check)
edit(S, """  char hex[17] = { 0 };
  cas_crash_block_hex (entry->hash, hex);
  er_set (ER_ERROR_SEVERITY, ARG_FILE_LINE, ER_CRASH_BLOCKED_STATEMENT, 3, hex, entry->count, cas_Block_path);
  return true;
""", """  char hex[17] = { 0 };
  cas_crash_block_hex (entry->hash, hex);
  tla_trace ("a=Start p=%ld s=%s r=1", tla_tid (), hex);
  er_set (ER_ERROR_SEVERITY, ARG_FILE_LINE, ER_CRASH_BLOCKED_STATEMENT, 3, hex, entry->count, cas_Block_path);
  return true;
""")
edit(S, """  slot->sql_size.store (sql_size, std::memory_order_release);
  UNIT_TEST_STEP ("crash.len");
""", """  slot->sql_size.store (sql_size, std::memory_order_release);
  {
    char tla_hex[17] = { 0 };
    const std::size_t tla_size = framed ? (std::size_t) sql_size : strnlen (sql, (std::size_t) sql_size);
    cas_crash_block_hex (cas_crash_block_hash (14695981039346656037ULL, sql, tla_size), tla_hex);
    tla_trace ("a=Start p=%ld s=%s r=0", tla_tid (), tla_hex);
  }
  UNIT_TEST_STEP ("crash.len");
""")
# Write: the line's outcome
edit(S, """  (void) write (fd, line, (std::size_t) size);
  (void) fsync (fd);
}
""", """  (void) write (fd, line, (std::size_t) size);
  (void) fsync (fd);
  tla_wrote = true;
}
""")
# Finish: a published statement withdrawn
edit(S, """  cas_crash_slot *slot = cas_Crash_slot;

  if (slot != nullptr)
    {
      slot->sql_size.store (0, std::memory_order_release);""", """  cas_crash_slot *slot = cas_Crash_slot;

  if (slot != nullptr && slot->sql_size.load () > 0)
    {
      tla_trace ("a=Finish p=%ld", tla_tid ());
    }
  if (slot != nullptr)
    {
      slot->sql_size.store (0, std::memory_order_release);""")
# the thread has a published statement (Enter / Exit are logged only then)
edit(S, "static void\ncas_server_crash_block_boot (void)\n{", """bool
tla_busy (void)
{
  return cas_Crash_slot != nullptr && cas_Crash_slot->sql_size.load () > 0;
}

static void
cas_server_crash_block_boot (void)
{""")

N = "src/communication/network_interface_cl.c"
edit(N, "static THREAD_ENTRY *\nenter_server (int request)\n{", """extern void tla_trace (const char *fmt, ...);
extern long tla_tid (void);
extern bool tla_busy (void);

static THREAD_ENTRY *
enter_server (int request)
{""")
edit(N, """  if (fold_request_depth++ == 0)
    {""", """  if (fold_request_depth == 0 && tla_busy ())
    {
      tla_trace ("a=Enter p=%ld", tla_tid ());
    }
  if (fold_request_depth++ == 0)
    {""")
edit(N, """  --fold_request_depth;
  if (outermost)
    {""", """  --fold_request_depth;
  if (outermost && tla_busy ())
    {
      tla_trace ("a=Exit p=%ld", tla_tid ());
    }
  if (outermost)
    {""")

E = "src/base/error_manager.c"
edit(E, """void
er_crash_block_record (int sig, const siginfo_t * info)
{
  if (er_Crash_block_hook != NULL && info != NULL
      && (info->si_code > 0 || (sig == SIGABRT && info->si_code == SI_TKILL && info->si_pid == getpid ())))
    {
      (*er_Crash_block_hook) ();
    }
""", """extern void tla_trace (const char *fmt, ...);
extern long tla_tid (void);
extern bool tla_take_wrote (void);
thread_local bool tla_own = false;
void
er_crash_block_record (int sig, const siginfo_t * info)
{
  if (er_Crash_block_hook != NULL && info != NULL
      && (info->si_code > 0 || (sig == SIGABRT && info->si_code == SI_TKILL && info->si_pid == getpid ())))
    {
      tla_own = true;
#if defined (SERVER_MODE)
      tla_trace ("a=Fault p=%ld", tla_tid ());
#endif
      (*er_Crash_block_hook) ();
#if defined (SERVER_MODE)
      tla_trace ("a=Write p=%ld w=%d", tla_tid (), tla_take_wrote () ? 1 : 0);
#endif
    }
""")
edit(E, """  UNIT_TEST_STEP ("block.reset");
  return NO_ERROR;
}""", """#if defined (SERVER_MODE)
  if (tla_own)
    {
      tla_trace ("a=Reset p=%ld", tla_tid ());
    }
#endif
  UNIT_TEST_STEP ("block.reset");
  return NO_ERROR;
}""")

V = "src/executables/server.c"
edit(V, """  er_print_crash_callstack (signo);
}

#if !defined (NDEBUG)""", """  er_print_crash_callstack (signo);
  if (tla_own)
    {
      tla_trace ("a=Return p=%ld", tla_tid ());
    }
}

#if !defined (NDEBUG)""")
edit(V, """  er_print_crash_callstack (signo);
  /* abort the server itself */
  (void) os_set_signal_handler (signo, SIG_DFL);
""", """  er_print_crash_callstack (signo);
  /* abort the server itself */
  (void) os_set_signal_handler (signo, SIG_DFL);
  if (tla_own)
    {
      tla_trace ("a=Reset p=%ld", tla_tid ());
      tla_trace ("a=Return p=%ld", tla_tid ());
    }
""")
edit(V, "static void\ncrash_handler (int signo, siginfo_t * siginfo, void *dummyp)\n{", """extern void tla_trace (const char *fmt, ...);
extern long tla_tid (void);
extern thread_local bool tla_own;

static void
crash_handler (int signo, siginfo_t * siginfo, void *dummyp)
{""")
print("instrumented", ws)
