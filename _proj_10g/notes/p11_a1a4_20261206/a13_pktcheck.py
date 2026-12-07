#!/usr/bin/env python3
# a13_pktcheck.py -- per-PACKET pattern check (no assembly): for every board->peer data
# segment, compare payload bytes against pattern at (seq - isn). Reports the first
# mismatching packet per connection (offset, len, +65536 alias test).
import struct, sys

SEED = 0x9E3779B97F4A7C15
M64 = (1 << 64) - 1
BOARD = bytes([192, 168, 100, 2])

def xs(s):
    s ^= (s << 13) & M64
    s ^= s >> 7
    s ^= (s << 17) & M64
    return s & M64

def gen(n):
    s = SEED
    out = bytearray(n)
    for i in range(n):
        out[i] = (s >> 24) & 0xFF
        s = xs(s)
    return bytes(out)

def main():
    path = sys.argv[1]
    f = open(path, 'rb')
    gh = f.read(24)
    en = '<' if gh[:4] in (b'\xd4\xc3\xb2\xa1', b'\x4d\x3c\xb2\xa1') else '>'
    isns = {}
    bad = {}
    segs = {}
    first = {}
    npkt = 0
    exp = None
    maxoff = 0
    # pass 1: read all packets into a compact list (seq, payload) per conn + SYN-ACK isn
    pk = []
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
        if d[ip + 9] != 6 or d[ip + 12:ip + 16] != BOARD:
            continue
        t = ip + ihl
        iplen = struct.unpack('!H', d[ip + 2:ip + 4])[0]
        if ip + iplen > len(d) or iplen < ihl + 20:
            continue
        sport, dport, seq = struct.unpack('!HHI', d[t:t + 8])
        doff = (d[t + 12] >> 4) * 4
        flags = d[t + 13]
        pl = d[t + doff: ip + iplen]
        k = (sport, dport)
        if (flags & 0x12) == 0x12 and k not in isns:
            isns[k] = (seq + 1) & 0xFFFFFFFF
            continue
        if pl:
            pk.append((k, seq, pl))
    f.close()
    # exp size
    for k, seq, pl in pk:
        if k in isns:
            off = (seq - isns[k]) & 0xFFFFFFFF
            if off < (1 << 31):
                e = off + len(pl)
                if e > maxoff:
                    maxoff = e
    exp = gen(maxoff + 8)
    print('PCAP packets=%d data_segs=%d conns=%d exp=%d' % (npkt, len(pk), len(isns), maxoff))
    hist = {}
    for k, seq, pl in pk:
        if k not in isns:
            continue
        off = (seq - isns[k]) & 0xFFFFFFFF
        if off >= (1 << 31):
            continue
        e = exp[off:off + len(pl)]
        if e != pl:
            b = bad.get(k, 0)
            bad[k] = b + 1
            pos = exp.find(bytes(pl[:16])) if len(pl) >= 16 else -1
            dlt = (pos - off) if pos >= 0 else -1
            h = hist.setdefault(k, {})
            h[dlt] = h.get(dlt, 0) + 1
            if k not in first:
                first[k] = (off, len(pl), pl[:16].hex(), e[:16].hex(), pos)
    for k in sorted(isns):
        if k in bad:
            off, ln, got, want, pos = first[k]
            top = sorted(hist.get(k, {}).items(), key=lambda x: -x[1])[:5]
            print('conn %d->%d isn=%08x BADPKTS=%d first_off=%d len=%d got=%s want=%s global_pos=%d delta=%d hist=%s' %
                  (k[0], k[1], isns[k], bad[k], off, ln, got, want, pos, (pos - off) if pos >= 0 else -1, top))
        else:
            print('conn %d->%d isn=%08x BADPKTS=0' % (k[0], k[1], isns[k]))

if __name__ == '__main__':
    main()
