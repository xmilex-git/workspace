# TLATRACE events for DbaReserveTrace, into a scratch worktree's connection_sr.c (adds lines only).
# usage: instrument.py <worktree>
import sys
W = sys.argv[1]
p = W + '/src/connection/connection_sr.c'
s = open(p).read()
def ins_after(anchor, text, cnt=1):
    global s
    assert s.count(anchor) == cnt, (anchor[:60], s.count(anchor))
    s = s.replace(anchor, anchor + text)
def ins_before(anchor, text, cnt=1):
    global s
    assert s.count(anchor) == cnt, (anchor[:60], s.count(anchor))
    s = s.replace(anchor, text + anchor)

# the writer: one file per server process, every event written under css_Conn_rule_lock
ins_after('static pthread_mutex_t css_Conn_rule_lock = PTHREAD_MUTEX_INITIALIZER;\n', '''
static FILE *tla671_file = NULL;
static unsigned long tla671_seq = 0;
static void
tla671 (const char *fmt, ...)
{
  const char *path = getenv ("CUBRID_TLA_TRACE");
  char name[PATH_MAX];
  va_list ap;
  if (path == NULL)
    {
      return;
    }
  if (tla671_file == NULL)
    {
      snprintf (name, sizeof (name), "%s.%d", path, (int) getpid ());
      tla671_file = fopen (name, "a");
      if (tla671_file == NULL)
	{
	  return;
	}
    }
  fprintf (tla671_file, "TLATRACE seq=%lu p=- ", ++tla671_seq);
  va_start (ap, fmt);
  vfprintf (tla671_file, fmt, ap);
  va_end (ap);
  fprintf (tla671_file, " cn=%d ca=%d crc=%d ck=%d\\n", css_Conn_rules[0].num_curr_conn,
	   css_Conn_rules[1].num_curr_conn, css_Conn_rules[3].num_curr_conn, tla671_admitted ());
  fflush (tla671_file);
}
''')
# css_Dba_reserve_admitted is defined later in the file: read it through a function defined after it
ins_before('static FILE *tla671_file = NULL;', 'static int tla671_admitted (void);\n')
ins_after('static int css_Dba_reserve_admitted = 0;\n', '''static int
tla671_admitted (void)
{
  return css_Dba_reserve_admitted;
}
''')
# Rel of a RULE seat: inside css_decrement_num_conn's section
ins_after('''	  pthread_mutex_lock (&css_Conn_rule_lock);
	  css_decrement_num_conn_internal (&css_Conn_rules[i]);
''', '''	  tla671 ("a=Rel ct=%s seat=rule", i == 1 ? "admin" : "normal");
''')
# Admit
ins_before('''	  break;
	}
    }
  pthread_mutex_unlock (&css_Conn_rule_lock);

  return error;
}

/*
 * css_decrement_num_conn_fold()''', '''	  tla671 ("a=Admit ct=%s out=%s", i == 1 ? "admin" : "normal",
		  error != NO_ERROR ? "refused" : *seat == CSS_FOLD_SEAT_DBA_RESERVE ? "res" : i == 1 ? "admin" : "normal");
''')
# Rel of a reserve seat
ins_before('''  pthread_mutex_unlock (&css_Conn_rule_lock);
}

/*
 * css_settle_fold_seat()''', '''  tla671 ("a=Rel ct=normal seat=res");
''')
# Login: the early return, then the decision
ins_after('''  if (*seat != CSS_FOLD_SEAT_DBA_RESERVE || is_dba)
    {
''', '''      if (*seat == CSS_FOLD_SEAT_DBA_RESERVE)
	{
	  pthread_mutex_lock (&css_Conn_rule_lock);
	  tla671 ("a=Login dba=1 out=kept");
	  pthread_mutex_unlock (&css_Conn_rule_lock);
	}
''')
ins_before('''  pthread_mutex_unlock (&css_Conn_rule_lock);

  return error;
}

/*
 * css_free_conn()''', '''  tla671 ("a=Login dba=0 out=%s", error != NO_ERROR ? "cut" : "moved");
''')
if '#include <stdarg.h>' not in s:
    s = '#include <stdarg.h>\n' + s
open(p, 'w').write(s)
print('instrumented', p)
