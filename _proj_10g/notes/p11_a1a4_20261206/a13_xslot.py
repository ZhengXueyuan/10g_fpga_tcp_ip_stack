#!/usr/bin/env python3
# a13_xslot.py -- cross-slot discrimination for the 100KiB seq-ahead segments.
#   For each board segment whose seq is >100KiB beyond ITS OWN connection's peer ack+win,
#   check whether the seq instead lies within a same-ISS sibling connection's window
#   (peer_ack .. peer_ack+win). If yes => the fingerprint of cross-slot seq attribution
#   (the framer/TCB used another session's send pointer).
import struct, sys
PEER = bytes([192, 168, 100, 1]); BOARD = bytes([192, 168, 100, 2])
def main():
    f = open(sys.argv[1], 'rb'); gh = f.read(24)
    en = '<' if gh[:4] in (b'\xd4\xc3\xb2\xa1', b'\x4d\x3c\xb2\xa1') else '>'
    isn = {}; ack = {}; segs = {}; hit = {}; miss = {}
    npkt = 0
    while True:
        ph = f.read(16)
        if len(ph) < 16: break
        _, _, incl, _ = struct.unpack(en + 'IIII', ph)
        d = f.read(incl)
        if len(d) < incl: break
        npkt += 1
        if len(d) < 42 or struct.unpack('!H', d[12:14])[0] != 0x0800: continue
        ip = 14; ihl = (d[ip] & 0xF) * 4
        if d[ip + 9] != 6: continue
        src = d[ip + 12:ip + 16]
        iplen = struct.unpack('!H', d[ip + 2:ip + 4])[0]
        if ip + iplen > len(d) or iplen < ihl + 20: continue
        t = ip + ihl
        sport, dport, seq = struct.unpack('!HHI', d[t:t + 8])
        flags = d[t + 13]; doff = (d[t + 12] >> 4) * 4
        ackno = struct.unpack('!I', d[t + 8:t + 12])[0]
        win = struct.unpack('!H', d[t + 14:t + 16])[0]
        pl = d[t + doff: ip + iplen]
        if src == BOARD and pl:
            k = (sport, dport)
            a = ack.get(k)
            if a and k in isn:
                right = (a[0] + a[1]) & 0xFFFFFFFF
                exc = (seq + len(pl) - right) & 0xFFFFFFFF
                if exc >= (1 << 31): exc -= (1 << 32)
                if exc > 100000:
                    segs[k] = segs.get(k, 0) + 1
                    ok = False
                    for s in ack:
                        if s == k or isn.get(s) != isn.get(k): continue
                        sa = ack[s]
                        rel = (seq - (sa[0] + sa[1])) & 0xFFFFFFFF
                        if rel < (1 << 31) and rel <= 32768 + 2048:
                            ok = True; break
                    if ok: hit[k] = hit.get(k, 0) + 1
                    else: miss[k] = miss.get(k, 0) + 1
        elif src == BOARD and (flags & 0x12) == 0x12 and (sport, dport) not in isn:
            isn[(sport, dport)] = (seq + 1) & 0xFFFFFFFF
        elif src == PEER and (flags & 0x10):
            ack[(dport, sport)] = (ackno, win)
    f.close()
    print('PCAP packets=%d conns=%d isn=%s' % (npkt, len(isn), {('%d' % k[0]): ('%08x' % v) for k, v in isn.items()}))
    for k in sorted(segs):
        print('conn %d->%d big_segs=%d in_sibling_window=%d none=%d' %
              (k[0], k[1], segs[k], hit.get(k, 0), miss.get(k, 0)))
if __name__ == '__main__':
    main()
