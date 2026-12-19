#!/usr/bin/env python3
# a13_slice2.py pcap lo hi [port] -- with timestamps (us) and dt
import struct, sys
p = sys.argv[1]; lo = int(sys.argv[2]); hi = int(sys.argv[3])
cp = int(sys.argv[4]) if len(sys.argv) > 4 else None
f = open(p, 'rb'); gh = f.read(24)
en = '<' if gh[:4] in (b'\xd4\xc3\xb2\xa1', b'\x4d\x3c\xb2\xa1') else '>'
n = 0; prev = None
while True:
    ph = f.read(16)
    if len(ph) < 16: break
    ts_s, ts_u, incl, _ = struct.unpack(en + 'IIII', ph)
    d = f.read(incl)
    if len(d) < incl: break
    n += 1
    if not (lo <= n < hi): continue
    us = ts_s * 1000000 + ts_u
    if len(d) < 42 or struct.unpack('!H', d[12:14])[0] != 0x0800: continue
    ip = 14; ihl = (d[ip] & 0xF) * 4
    if d[ip + 9] != 6: continue
    iplen = struct.unpack('!H', d[ip + 2:ip + 4])[0]
    t = ip + ihl
    sport, dport, seq = struct.unpack('!HHI', d[t:t + 8])
    ack = struct.unpack('!I', d[t + 8:t + 12])[0]
    win = struct.unpack('!H', d[t + 14:t + 16])[0]
    doff = (d[t + 12] >> 4) * 4
    pl = iplen - ihl - doff
    if cp is not None and sport != cp and dport != cp: continue
    who = 'B' if sport == 8080 else 'P'
    dt = 0 if prev is None else us - prev
    prev = us
    print('%6d t=%.6f dt=%6d %s sp=%d dp=%d seq=%08x pl=%4d ack=%08x win=%5d' %
          (n, us / 1e6, dt, who, sport, dport, seq, pl, ack, win))
