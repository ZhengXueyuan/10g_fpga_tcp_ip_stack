#!/usr/bin/env python3
# a13_rounds.py pcap conn_port lo hi -- tag every board frame as NEW-MAX/REPLAY and
# print per-burst summary (burst = board frames w/o peer ACK in between, same conn).
import struct, sys
p = sys.argv[1]; cp = int(sys.argv[2]); lo = int(sys.argv[3]); hi = int(sys.argv[4])
f = open(p, 'rb'); gh = f.read(24)
en = '<' if gh[:4] in (b'\xd4\xc3\xb2\xa1', b'\x4d\x3c\xb2\xa1') else '>'
n = 0; maxseq = None; burst = []; peer_ack = None; peer_win = None
def flush(burst, peer_ack, peer_win):
    if not burst: return
    nnew = sum(1 for x in burst if x[1] == 'N')
    nrep = len(burst) - nnew
    seqs = [x[0] for x in burst]
    print('BURST pkt=%d..%d frames=%d new=%d replay=%d seq=%08x..%08x pe_ack=%s pe_win=%s' %
          (burst[0][2], burst[-1][2], len(burst), nnew, nrep, min(seqs), max(seqs),
           ('%08x' % peer_ack) if peer_ack is not None else '-', peer_win))
while True:
    ph = f.read(16)
    if len(ph) < 16: break
    _, _, incl, _ = struct.unpack(en + 'IIII', ph)
    d = f.read(incl)
    if len(d) < incl: break
    n += 1
    if n < lo: continue
    if n >= hi: break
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
    if dport == cp and sport == 8080:
        if maxseq is None:
            tag = 'N'; maxseq = seq + pl
        elif seq == maxseq:
            tag = 'N'; maxseq = seq + pl
        elif seq + pl <= maxseq:
            tag = 'R'
        else:
            tag = '?%d' % (seq - maxseq); maxseq = seq + pl
        burst.append((seq, tag, n))
    elif sport == cp and dport == 8080 and pl == 0:
        flush(burst, peer_ack, peer_win); burst = []
        peer_ack = ack; peer_win = win
flush(burst, peer_ack, peer_win)
