# gdb -batch -p <pid> -x tlsvals.py (env TLSVALS_OUT=<file>, TLSVALS=<expr;expr;...>): at every return of
# driver_session_run, print each expression evaluated in the session thread (the values a reused thread would carry)
import gdb, os
exprs = [e for e in os.environ["TLSVALS"].split(";") if e]
out = open(os.environ["TLSVALS_OUT"], "a", buffering=1)
count = [0]
class End(gdb.FinishBreakpoint):
    def __init__(self, frame, n):
        super().__init__(frame, internal=True); self.n = n; self.silent = True
    def stop(self):
        for e in exprs:
            try: v = str(gdb.parse_and_eval(e)).replace("\n", " ")
            except gdb.error as x: v = "ERR " + str(x)
            out.write("%d\t%s\t%s\n" % (self.n, e, v[:300]))
        return False
class Begin(gdb.Breakpoint):
    def stop(self):
        count[0] += 1; End(gdb.newest_frame(), count[0]); return False
gdb.execute("set pagination off"); gdb.execute("set confirm off"); gdb.execute("set print elements 16")
gdb.execute("handle SIGUSR1 SIGUSR2 SIGPIPE SIG34 SIG35 SIG36 nostop noprint pass")
Begin("cubconn::adoption::driver_session_run").silent = True
print("READY", flush=True)
gdb.execute("continue")
