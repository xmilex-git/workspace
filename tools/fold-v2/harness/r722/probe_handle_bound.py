#!/usr/bin/env python3
# probe_handle_bound.py <port> <db>: OBS lines (no verdict) for cas_handle.c hm_srv_handle_free_all (false) lowering
# max_handle_id to the index of the last surviving holdable handle (not index + 1). Run against a broker with
# STATEMENT_POOLING=OFF. Two holdable SELECT handles are opened in one transaction, then:
#   A: COMMIT, then ROLLBACK (the commit keeps both holdable handles; the rollback should free both)
#   B: ROLLBACK only (control: no commit before it)
# and each handle is FETCHed afterwards. A freed handle answers an error; a handle the rollback missed answers rows.
import os, struct, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "stream"))
from probe_stream_full import CasConn, arg

CAS_FC_PREPARE, CAS_FC_EXECUTE, CAS_FC_FETCH, CAS_FC_CLOSE_REQ_HANDLE = 2, 3, 8, 6
HOLDABLE = 0x08
port, db = int(sys.argv[1]), sys.argv[2]


def obs(name, text):
    print("OBS %s: %s" % (name, text), flush=True)


def rc(reply):
    return struct.unpack(">i", reply[0:4])[0]


def err(c, reply):
    ind, code, _ = c.parse_err(reply)
    return "ok" if ind == 0 else "err(%d,%d)" % (ind, code)


def prepare(c, sql, flag):
    body = struct.pack(">b", CAS_FC_PREPARE) + arg(sql.encode() + b"\x00") + arg(bytes([flag])) + arg(bytes([0]))
    _, reply = c.raw_req(body, "prepare")
    return rc(reply), err(c, reply)


def execute(c, h):
    body = (struct.pack(">b", CAS_FC_EXECUTE) + arg(struct.pack(">i", h)) + arg(bytes([0])) + arg(struct.pack(">i", 0))
            + arg(struct.pack(">i", 0)) + arg(b"") + arg(bytes([1])) + arg(bytes([0])) + arg(bytes([0]))
            + arg(struct.pack(">ii", 0, 0)) + arg(struct.pack(">i", 0)))
    _, reply = c.raw_req(body, "execute")
    return err(c, reply)


def fetch(c, h):
    body = (struct.pack(">b", CAS_FC_FETCH) + arg(struct.pack(">i", h)) + arg(struct.pack(">i", 1))
            + arg(struct.pack(">i", 5)) + arg(bytes([0])) + arg(struct.pack(">i", 0)))
    _, reply = c.raw_req(body, "fetch")
    return err(c, reply)


def scenario(name, commit_first):
    c = CasConn(port, db, "dba", "")
    c.end_tran(True)
    hs = []
    for _ in range(2):
        h, e = prepare(c, "select * from db_class", HOLDABLE)
        hs.append(h)
        obs(name + " prepare", "h=%d %s execute=%s" % (h, e, execute(c, h)))
    if commit_first:
        obs(name + " commit", str(c.end_tran(True)[1]))
        for h in hs:  # the commit keeps a holdable handle: each answers rows here
            obs(name + " fetch after commit", "h=%d %s" % (h, fetch(c, h)))
    obs(name + " rollback", str(c.end_tran(False)[1]))
    for h in hs:
        obs(name + " fetch after", "h=%d %s" % (h, fetch(c, h)))
    h, e = prepare(c, "select 1", 0)
    obs(name + " next prepare", "h=%d %s" % (h, e))
    c.close()


scenario("A commit+rollback", True)
scenario("B rollback only", False)


# C: a later connection (same CAS when MAX_NUM_APPL_SERVER=1) fetches handle 2 of connection A
c = CasConn(port, db, "dba", "")
obs("C next connection fetch h=2", fetch(c, 2))
c.close()
