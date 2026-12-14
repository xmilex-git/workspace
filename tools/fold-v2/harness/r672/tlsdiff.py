# gdb -batch -p <cub_server pid> -x tlsdiff.py  (env TLSDIFF_SYMS=<tsv: offset size name>, TLSDIFF_OUT=<file>,
#   TLSDIFF_MEMSZ=<TLS segment memsz>, TLSDIFF_ANCHOR=<symbol>:<offset>)
# The thread-held state a session leaves behind: at driver_session_run's entry the libcubrid TLS block of the
# session thread is copied; when the call returns, every TLS symbol whose bytes differ is appended to the output
# as "<session n> <tid> <offset> <size> <name>".  Census input for workspace #672 (session thread reuse).
import gdb, os

syms = []
with open(os.environ["TLSDIFF_SYMS"]) as f:
    for line in f:
        off, size, name = line.rstrip("\n").split("\t", 2)
        syms.append((int(off), int(size), name))
memsz = int(os.environ["TLSDIFF_MEMSZ"], 0)
anchor, anchor_off = os.environ["TLSDIFF_ANCHOR"].split(":")
anchor_off = int(anchor_off, 0)
out = open(os.environ["TLSDIFF_OUT"], "a", buffering=1)
count = [0]

def tls_block():
    addr = int(gdb.parse_and_eval("(unsigned long) &%s" % anchor))
    base = addr - anchor_off
    return base, bytes(gdb.selected_inferior().read_memory(base, memsz))

class End(gdb.FinishBreakpoint):
    def __init__(self, frame, snap, n):
        super().__init__(frame, internal=True)
        self.snap, self.n = snap, n
        self.silent = True
    def stop(self):
        base, now = tls_block()
        tid = gdb.selected_thread().ptid[1]
        diff = 0
        for off, size, name in syms:
            if size > 0 and now[off:off + size] != self.snap[off:off + size]:
                out.write("%d\t%d\t%d\t%d\t%s\n" % (self.n, tid, off, size, name))
                diff += 1
        out.write("%d\t%d\tEND\t%d\n" % (self.n, tid, diff))
        return False
    def out_of_scope(self):
        out.write("%d\t-\tOUT_OF_SCOPE\n" % self.n)

class Begin(gdb.Breakpoint):
    def stop(self):
        count[0] += 1
        base, snap = tls_block()
        End(gdb.newest_frame(), snap, count[0])
        return False

gdb.execute("set pagination off")
gdb.execute("set confirm off")
gdb.execute("handle SIGUSR1 SIGUSR2 SIGPIPE SIG34 SIG35 SIG36 nostop noprint pass")
Begin("cubconn::adoption::driver_session_run", internal=False).silent = True
print("READY", flush=True)
gdb.execute("continue")
