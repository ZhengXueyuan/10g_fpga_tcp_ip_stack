#!/usr/bin/env python3
# a13_wndcheck.py -- does the board honor the peer's advertised window?
#   For each board->peer data segment: excess = (seq+len) - (peer_ack + peer_win),
#   using the most recent peer ACK (src=192.168.100.1) seen so far.
#   Reports max excess per connection (and a histogram bucket count). If max_excess
#   reaches >=64KiB, the board sends far beyond the peer's window => the ring write
#   span can exceed the ring (the A1 alias condition).
import struct, sys

PEER = bytes([192, 168, 100, 1])
BOARD = bytes([192, 168, 100, 2])

def main():
    path = sys.argv[1]
    f = open(path, 'rb')
    gh = f.read(24)
    en = '<' if gh[:4] in (b'\xd4\xc3\xb2\xa1', b'\x4d\x3c\xb2\xa1') else '>'
    ack = {}          # peer 4-tuple -> (ack, win)
    top = {}          # board tuple -> [(excess, seq, len, ack, win, npkt)]
    mx = {}           # board tuple -> max excess
    nseg = {}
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
        if ip + iplen > len(d) or iplen < ihl + 20:
            continue
        t = ip + ihl
        sport, dport, seq = struct.unpack('!HHI', d[t:t + 8])
        ackno = struct.unpack('!I', d[t + 8:t + 12])[0]
        win   = struct.unpack('!H', d[t + 14:t + 16])[0]
        doff = (d[t + 12] >> 4) * 4
        flags = d[t + 13]
        pl = d[t + doff: ip + iplen]
        if src == PEER and (flags & 0x10):      # peer ACK -> record window for the reverse tuple
            ack[(dport, sport)] = (ackno, win)
        elif src == BOARD and pl:
            k = (sport, dport)
            nseg[k] = nseg.get(k, 0) + 1
            a = ack.get(k)
            if a:
                right = (a[0] + a[1]) & 0xFFFFFFFF
                exc = (seq + len(pl) - right) & 0xFFFFFFFF
                if exc >= (1 << 31):
                    exc -= (1 << 32)
                if k not in mx or exc > mx[k]:
                    mx[k] = exc
                if exc > 100000:
                    lst = top.setdefault(k, [])
                    if len(lst) < 6:
                        lst.append((exc, seq, len(pl), a[0], a[1], npkt))
    f.close()
    print('PCAP packets=%d conns=%d' % (npkt, len(nseg)))
    for k in sorted(nseg):
        print('conn %d->%d segs=%d max_excess=%d (win-violation beyond peer ack+win)' %
              (k[0], k[1], nseg[k], mx.get(k, -10**9)))
        for (exc, seq, ln, ak, wn, np_) in top.get(k, []):
            print('    exc=%d seq=%08x len=%d peer_ack=%08x win=%d at_pkt=%d' %
                  (exc, seq, ln, ak, wn, np_))

if __name__ == '__main__':
    main()
