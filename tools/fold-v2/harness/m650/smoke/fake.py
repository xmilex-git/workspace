#!/usr/bin/env python3
"""fake.py <logfile> <port>:<form>... - endpoints that answer a CUBRID driver's connect in one fixed way.
Forms: ack-10017 (the code where the driver waits for the header's ack), ack-close (close there),
db-10017 / db-677 (ack 0, then a CAS / DBMS error in the connect reply), db-close (ack 0, close after db_info),
log (close at once: an altHost that only records it was dialed).  One line per connection: "<port> <form>"."""
import socket, struct, sys, threading

def recvn(c, n):
    b = b''
    while len(b) < n:
        try:
            d = c.recv(n - len(b))
        except socket.timeout:
            break
        if not d:
            break
        b += d
    return b

def reply(indicator, code, msg):
    body = struct.pack('>ii', indicator, code) + msg.encode() + b'\0'
    return struct.pack('>i', len(body)) + bytes([0, 0xff, 0xff, 0xff]) + body

def serve(port, form, log):
    s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    s.bind(('127.0.0.1', port)); s.listen(16)
    while True:
        c, _ = s.accept(); c.settimeout(2)
        with open(log, 'a') as f:
            f.write('%d %s\n' % (port, form))
        try:
            if form != 'log':
                recvn(c, 10)
                if form == 'ack-10017':
                    c.sendall(struct.pack('>i', -10017))
                elif form.startswith('db-'):
                    c.sendall(struct.pack('>i', 0)); recvn(c, 628)
                    if form == 'db-10017':
                        c.sendall(reply(-1, -10017, 'refused'))
                    elif form == 'db-677':
                        c.sendall(reply(-2, -677, "Failed to connect to database server, 'x', on the following host(s): localhost"))
        except OSError:
            pass
        c.close()

log = sys.argv[1]
for a in sys.argv[2:]:
    p, form = a.split(':')
    threading.Thread(target=serve, args=(int(p), form, log), daemon=True).start()
threading.Event().wait()
