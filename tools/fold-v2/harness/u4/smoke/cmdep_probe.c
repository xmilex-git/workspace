/* cmdep_probe <libcmdep.so> <db> — workspace #670 (U4): the CUBRID Manager database tasks of libcmdep end with an error
 * naming the ticket that moves them to CCI (#718), with no SA boot. Prints "<task> <return> <message>" per task. */
#include <dlfcn.h>
#include <stdio.h>

typedef void *(*nv_create_f) (int, const char *, const char *, const char *, const char *);
typedef int (*nv_add_f) (void *, const char *, const char *);
typedef void (*nv_destroy_f) (void *);
typedef int (*task_f) (void *, void *, char *);

int
main (int argc, char **argv)
{
  static const char *tasks[] = { "cm_tsDBMTUserLogin", "cm_ts_userinfo", "cm_ts_class_info", "cm_ts_optimizedb" };
  void *h = dlopen (argv[1], RTLD_NOW | RTLD_LOCAL);
  if (h == NULL)
    {
      printf ("dlopen %s\n", dlerror ());
      return 2;
    }
  nv_create_f nv_create = (nv_create_f) dlsym (h, "nv_create");
  nv_add_f nv_add_nvp = (nv_add_f) dlsym (h, "nv_add_nvp");
  nv_destroy_f nv_destroy = (nv_destroy_f) dlsym (h, "nv_destroy");
  for (unsigned i = 0; i < sizeof (tasks) / sizeof (tasks[0]); i++)
    {
      task_f task = (task_f) dlsym (h, tasks[i]);
      void *in = nv_create (5, NULL, "\n", ":", "\n"), *out = nv_create (5, NULL, "\n", ":", "\n");
      char err[5000] = "";
      nv_add_nvp (in, "dbname", argv[2]);
      nv_add_nvp (in, "_DBNAME", argv[2]);
      nv_add_nvp (in, "dbuser", "dba");
      nv_add_nvp (in, "_DBID", "dba");
      nv_add_nvp (in, "dbpasswd", "");
      nv_add_nvp (in, "_DBPASSWD", "");
      nv_add_nvp (in, "classname", "db_root");
      printf ("%s %d %s\n", tasks[i], task (in, out, err), err);
      nv_destroy (in);
      nv_destroy (out);
    }
  dlclose (h);
  return 0;
}
