# Python: mmap, mlock and numa_maps have to be used from one process
# hold-code-node.py <install dir> <node>: puts the code of <install>/lib/libcubrid.so on one NUMA node and locks it there until killed
# prints "... held by N of N" when it is ready; several processes share the lock because of the 8 MB memlock limit
import ctypes,os,re,subprocess,sys,time
if not os.environ.get('CODE_NODE_BOUND'):
    os.environ['CODE_NODE_BOUND']='1'; os.execvp('numactl',['numactl',f'--membind={sys.argv[2]}',f'--cpunodebind={sys.argv[2]}',sys.executable,'-I']+sys.argv)
name,node=os.path.basename(sys.argv[1].rstrip('/')),int(sys.argv[2]); p=os.path.realpath(sys.argv[1]+'/lib/libcubrid.so'); STEP=7<<20
load=next(l.split() for l in subprocess.check_output(['readelf','-lW',p],text=True).splitlines() if l.split()[:1]==['LOAD'] and ' E ' in l)
TEXT=(int(load[1],16)+int(load[4],16)+4095)&~4095
libc=ctypes.CDLL(None,use_errno=True); libc.mmap.restype=ctypes.c_void_p; libc.mmap.argtypes=[ctypes.c_void_p,ctypes.c_size_t]+[ctypes.c_int]*3+[ctypes.c_long]; libc.mlock.argtypes=[ctypes.c_void_p,ctypes.c_size_t]
f=os.open(p,os.O_RDONLY)
for t in range(5):
    os.fsync(f); os.posix_fadvise(f,0,0,os.POSIX_FADV_DONTNEED); os.lseek(f,0,0)
    while os.read(f,1<<20): pass
    a=libc.mmap(None,TEXT,5,1,f,0); s=ctypes.create_string_buffer(TEXT); ctypes.memmove(s,a,TEXT); n=[0,0]
    for l in open('/proc/self/numa_maps'):
        if l.startswith('%x '%a):
            for k,v in re.findall(r' N([01])=(\d+)',l): n[int(k)]+=int(v)
    if n[1-node]==0: break
    libc.munmap(ctypes.c_void_p(a),ctypes.c_size_t(TEXT))
if n[1-node]: sys.exit(f'{name}: not on node {node}: {n}')
kids=[]; me=os.getpid()
for off in range(0,TEXT,STEP):
    k=os.fork()
    if k==0:
        if libc.mlock(a+off,min(STEP,TEXT-off)): os._exit(1)
        while os.getppid()==me: time.sleep(1)
        os._exit(0)
    kids.append(k)
time.sleep(1); bad=[k for k in kids if os.waitpid(k,os.WNOHANG)[0]]
print(f'{name} code N0={n[0]} N1={n[1]} held by {len(kids)-len(bad)} of {len(kids)}',flush=True)
while True: time.sleep(5)
