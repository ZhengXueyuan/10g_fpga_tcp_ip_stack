#!/usr/bin/env python3
# a13_pyrecv.py -- independent 8-connection receiver (rcvbuf 2920) with pattern check.
# Decision experiment for A13: does an independent receiver see the multi-sink's
# mismatches in the 8x2920 crawl regime?
import socket, threading, time, sys
SEED = 0x9E3779B97F4A7C15
M64 = (1 << 64) - 1
def xs(s):
    s ^= (s << 13) & M64
    s ^= s >> 7
    s ^= (s << 17) & M64
    return s & M64
N = 5_000_000
NCONN = int(sys.argv[1]) if len(sys.argv) > 1 else 8
RCVB = int(sys.argv[2]) if len(sys.argv) > 2 else 2920
exp = bytearray(N + 65536)
s = SEED
for i in range(len(exp)):
    exp[i] = (s >> 24) & 0xFF
    s = xs(s)
exp = bytes(exp)
res = []
def worker(i):
    try:
        so = socket.socket()
        so.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, RCVB)
        so.settimeout(120)
        t0 = time.time()
        so.connect(('192.168.100.2', 8080))
        got = 0; mis = 0; first = -1; diag = ''
        last_prog = 0.0
        while got < N:
            b = so.recv(min(65536, N - got))
            if not b:
                break
            e = exp[got:got + len(b)]
            if b != e:
                for k in range(len(b)):
                    if b[k] != e[k]:
                        mis += 1
                        if first < 0:
                            first = got + k
                            fi = k
                            lo = max(0, fi - 16)
                            hi = min(len(b), fi + 48)
                            w = bytes(b[fi:hi])
                            cls = 'other'; dd = 0
                            for dlt in (8,16,32,64,128,256,512,584,588,1024,1460,2920,4380,4096,5840,8192):
                                j = got + k - dlt
                                if j >= 0 and w[:32] == exp[j:j+32]:
                                    cls = 'rewind'; dd = dlt; break
                            if cls == 'other':
                                for dlt in (8,16,32,64,128,256,512,584,588,1024,1460,2920,4380,4096,5840,8192):
                                    j = got + k + dlt
                                    if w[:32] == exp[j:j+32]:
                                        cls = 'forward'; dd = dlt; break
                            if cls == 'other' and w[:32] == exp[0:32]:
                                cls = 'restart'
                            pos = exp.find(bytes(w[:16]))
                            diag = 'class=%s%+d got=%d first=%d chunk=%d recv=%s exp=%s global_pos=%d' % (cls, dd, got, got + k, len(b), w[:16].hex(), exp[got+k:got+k+16].hex(), pos)
            got += len(b)
            tt = time.time() - t0
            if tt - last_prog >= 1.0:
                last_prog = tt
                print('PROG i=%d off=%d t=%.2f mis=%d' % (i, got, tt, mis), flush=True)
        so.close()
        res.append((i, got, mis, first, round(time.time() - t0, 3), diag))
    except Exception as ex:
        res.append((i, -1, -1, -1, str(ex)))
th = [threading.Thread(target=worker, args=(i,)) for i in range(NCONN)]
[t.start() for t in th]
[t.join() for t in th]
for r in sorted(res):
    print('PYRECV', r)
bad = sum(1 for r in res if len(r) > 2 and isinstance(r[2], int) and r[2] > 0)
print('PYRECV_DONE n=%d bad_conns=%d N=%d rcvbuf=%d' % (len(res), bad, NCONN, RCVB))
