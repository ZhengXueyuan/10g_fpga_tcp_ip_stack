#!/usr/bin/env python3
# a13_climb.py -- shape of the window excess over time, per connection.
#   For each board->peer data segment: exc = (seq+plen) - (last_peer_ack + last_peer_win)
#   (same accounting as a13_wndcheck.py).
#   Reports, per connection:
#     - nsegs(conn), nacks(conn), max_exc
#     - all "new max excess" events: (pkt#, seq, plen, ack, win, exc, step=exc-prev_max,
#       dack = ack - prev_event_ack)
#     - histogram of step sizes (in MSS units = 1460)
# Usage: python3 a13_climb.py a.pcap
import struct, sys
from collections import Counter

PEER = bytes([192, 168, 100, 1])
BOARD = bytes([192, 168, 100, 2])
MSS = 1460


def main():
    path = sys.argv[1]
    f = open(path, 'rb')
    gh = f.read(24)
    en = '<' if gh[:4] in (b'\xd4\xc3\xb2\xa1', b'\x4d\x3c\xb2\xa1') else '>'
    ack = {}          # (board_sport, board_dport) -> (ackno, win)
    nacks = {}
    nseg = {}
    mx = {}           # k -> current max exc
    ev = {}           # k -> list of new-max events
    steps = {}        # k -> Counter of step sizes
    npkt = 0
    while True:
        ph = f.read(16)
        if len(ph) < 16:
            break
        _, _, incl, _ = struct.unpack(en + 'IIII', ph)
        d = f.read(incl)
        if len(d) < incl:
            break
        npkt += 1
        if len(d) < 42 or struct.unpack('!H', d[12:14])[0] != 0x0800:
            continue
        ip = 14
        ihl = (d[ip] & 0xF) * 4
        if d[ip + 9] != 6:
            continue
        src = d[ip + 12:ip + 16]
        iplen = struct.unpack('!H', d[ip + 2:ip + 4])[0]
        if iplen < ihl + 20:
            continue
        t = ip + ihl
        if t + 20 > len(d):
            continue
        sport, dport, seq = struct.unpack('!HHI', d[t:t + 8])
        ackno = struct.unpack('!I', d[t + 8:t + 12])[0]
        win = struct.unpack('!H', d[t + 14:t + 16])[0]
        doff = (d[t + 12] >> 4) * 4
        flags = d[t + 13]
        if src == PEER and (flags & 0x10):
            k = (dport, sport)
            ack[k] = (ackno, win)
            nacks[k] = nacks.get(k, 0) + 1
        elif src == BOARD and (flags & 0x10) and (t + doff <= len(d)):
            pl = iplen - ihl - doff   # protocol-true payload length (snaplen may truncate bytes)
            if pl <= 0:
                continue
            k = (sport, dport)
            nseg[k] = nseg.get(k, 0) + 1
            a = ack.get(k)
            if a is None:
                continue
            right = (a[0] + a[1]) & 0xFFFFFFFF
            exc = (seq + pl - right) & 0xFFFFFFFF
            if exc >= (1 << 31):
                exc -= (1 << 32)
            prev = mx.get(k)
            if prev is None or exc > prev:
                if k not in ev:
                    ev[k] = []
                    steps[k] = Counter()
                dstep = None if prev is None else exc - prev
                ev[k].append((npkt, seq, pl, a[0], a[1], exc, dstep))
                if dstep is not None:
                    steps[k][dstep] += 1
                mx[k] = exc
    f.close()
    print('PCAP packets=%d conns=%d' % (npkt, len(nseg)))
    for k in sorted(nseg):
        e = ev.get(k, [])
        st = steps.get(k, Counter())
        print('conn %d->%d segs=%d acks=%d max_exc=%d n_newmax=%d' %
              (k[0], k[1], nseg[k], nacks.get(k, 0), mx.get(k, -10**9), len(e)))
        # step histogram (top 8 by count)
        hs = ', '.join('%d:x%d' % (s, c) for s, c in st.most_common(8))
        print('    step_hist: %s' % (hs if hs else '(none)'))
        for j, (np_, sq, ln, ak, wn, ex_, ds) in enumerate(e[:40]):
            print('    ev%02d pkt=%d seq=%08x len=%d ack=%08x win=%d exc=%d step=%s' %
                  (j, np_, sq, ln, ak, wn, ex_, ('-' if ds is None else str(ds))))
        if len(e) > 40:
            print('    ... (%d more events, last exc=%d)' % (len(e) - 40, e[-1][5]))


if __name__ == '__main__':
    main()
