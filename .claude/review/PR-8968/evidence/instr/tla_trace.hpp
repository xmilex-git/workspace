/* review-only TLA+ trace instrumentation (PR 8968); never committed */
#ifndef TLA_TRACE_HPP_
#define TLA_TRACE_HPP_
#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <cstdarg>
#include <mutex>
#include <unistd.h>

inline FILE *
tla_trace_file ()
{
  static FILE *fp = [] () -> FILE *
  {
    const char *p = getenv ("CUBRID_TLA_TRACE");
    return p != nullptr ? fopen (p, "a") : nullptr;
  } ();
  return fp;
}

inline std::atomic<unsigned long long> &tla_trace_seq () { static std::atomic<unsigned long long> s (0); return s; }
inline std::mutex &tla_trace_mutex () { static std::mutex m; return m; }

inline void tla_trace (const char *fmt, ...) __attribute__ ((format (printf, 1, 2)));
inline void
tla_trace (const char *fmt, ...)
{
  FILE *fp = tla_trace_file ();
  if (fp == nullptr)
    {
      return;
    }
  unsigned long long seq = tla_trace_seq ().fetch_add (1) + 1;
  char buf[512];
  va_list ap;
  va_start (ap, fmt);
  vsnprintf (buf, sizeof (buf), fmt, ap);
  va_end (ap);
  std::lock_guard<std::mutex> g (tla_trace_mutex ());
  fprintf (fp, "TLATRACE seq=%llu %s\n", seq, buf);
  fflush (fp);
}

/* a hook is armed while the file its env variable names exists */
inline bool
tla_armed (const char *env)
{
  const char *p = getenv (env);
  return p != nullptr && access (p, F_OK) == 0;
}

inline std::atomic<int> &tla_swap_flag () { static std::atomic<int> f (0); return f; }
inline std::atomic<int> &tla_read_flag () { static std::atomic<int> f (0); return f; }
inline std::atomic<int> &tla_clone_count () { static std::atomic<int> c (0); return c; }

/* poll until flag == want or timeout; returns true when reached */
inline bool
tla_wait_flag (std::atomic<int> &flag, int want, int timeout_ms)
{
  for (int i = 0; i < timeout_ms; i++)
    {
      if (flag.load () == want)
	{
	  return true;
	}
      usleep (1000);
    }
  return flag.load () == want;
}
#endif
