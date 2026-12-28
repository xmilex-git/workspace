/* the flag file holds N: the Nth malloc of heap_attrinfo_start_with_index () after a change of the file fails (137 columns * sizeof (int)) */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <execinfo.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
static void *(*real) (size_t);
static __thread int in;
static long seen, count;
void *malloc (size_t n)
{
  struct stat st;
  if (!real) real = dlsym (RTLD_NEXT, "malloc");
  if (!in && n >= 548 && n <= 548 + 64 && stat (FLAG, &st) == 0)
    {
      void *b[8]; int i, k, hit = 0; char **s, t[16] = "";
      long id = st.st_mtim.tv_sec * 1000000L + st.st_mtim.tv_nsec / 1000;
      in = 1; k = backtrace (b, 8); s = backtrace_symbols (b, k);
      for (i = 0; s && i < k; i++) hit |= strstr (s[i], "heap_attrinfo_start_with_index") != NULL;
      free (s);
      if (hit)
	{
	  int fd = open (FLAG, O_RDONLY); if (read (fd, t, 15) < 0) t[0] = 0; close (fd);
	  if (id != seen) { seen = id; count = 0; }
	  if (++count == atol (t)) { in = 0; errno = ENOMEM; return NULL; }
	}
      in = 0;
    }
  return real (n);
}
