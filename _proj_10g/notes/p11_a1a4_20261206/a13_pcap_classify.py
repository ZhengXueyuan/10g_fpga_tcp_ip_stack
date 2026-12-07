#!/usr/bin/env python3
# a13_pcap_classify.py -- A13: classify each TCP connection's first pattern divergence
# from a tcpdump pcap (board 192.168.100.2 -> peer 192.168.100.1, port 8080).
#   Rule (p7b_pattern.h): xorshift64 (<<13, >>7, <<17), byte = s[31:24] taken BEFORE advancing,
#   SEED = 0x9E3779B97F4A7C15, every TCP connection restarts at offset 0 (app_pattern ev_up).
#   Classification at the first divergence i (window W=64):
#     restart : recv[i:] == exp[0:]           (app re-seeded mid-stream / stray ev_up)
#     rewind  : recv[i:] == exp[i-d:]         (ring replay / rollback by d bytes)
#     forward : recv[i:] == exp[i+d:]         (gap / dropped bytes)
#     other   : none of the above
#   usage: python3 a13_pcap_classify.py <pcap> [max_conns]
import struct, sys

SEED = 0x9E3779B97F4A7C15
M64 = (1 << 64) - 1
BOARD = bytes([192, 168, 100, 2])
DELTAS = [8, 16, 32, 64, 128, 256, 512, 584, 588, 1024, 1460, 2920, 4380, 4096, 5840, 8192]

def xs(s):
    s ^= (s << 13) & M64
    s ^= s >> 7
    s ^= (s << 17) & M64
    return s & M64

def gen_expected(n):
    s = SEED
    out = bytearray(n)
    for i in range(n):
        out[i] = (s >> 24) & 0xFF
        s = xs(s)
    return bytes(out)

MODE = 'receiver'   # 'receiver' = in-order acceptance (mirror the peer kernel); 'first' = first-arrival

class Conn:
    __slots__ = ('isn', 'buf', 'seen', 'pkts', 'dups', 'synack', 'rcv_nxt', 'dropped', 'copy_diff', 'first_copy_diff')
    def __init__(self):
        self.isn = None
        self.buf = bytearray()
        self.seen = bytearray()
        self.pkts = 0
        self.dups = 0
        self.synack = False
        self.rcv_nxt = None
        self.dropped = 0
        self.copy_diff = 0
        self.first_copy_diff = -1

def put(c, seq, pl):
    if c.isn is None:
        return
    if MODE == 'receiver':
        # Mirror the peer kernel: accept in-order data; drop everything else
        # (out-of-window copies are dropped even if they arrive first).
        nn = c.rcv_nxt
        rel = (seq - nn) & 0xFFFFFFFF
        if rel >= (1 << 31):
            rel -= (1 << 32)
        if rel == 0:
            c.buf.extend(pl)
            c.seen.extend(b'\x01' * len(pl))
            c.rcv_nxt = (seq + len(pl)) & 0xFFFFFFFF
        elif rel < 0 and rel + len(pl) > 0:
            skip = -rel
            c.buf.extend(pl[skip:])
            c.seen.extend(b'\x01' * (len(pl) - skip))
            c.rcv_nxt = (seq + len(pl)) & 0xFFFFFFFF
        else:
            c.dropped += 1
        return
    # first-arrival mode (wire-level, ignores the receiver window)
    off = (seq - c.isn) & 0xFFFFFFFF
    if off > (1 << 31) or off > (8 << 20):
        return
    end = off + len(pl)
    if end > (8 << 20):
        pl = pl[:((8 << 20) - off)]
        end = off + len(pl)
    if end > len(c.buf):
        grow = end - len(c.buf)
        c.buf.extend(b'\x00' * grow)
        c.seen.extend(b'\x00' * grow)
    seg = c.seen[off:end]
    if seg.find(b'\x00') < 0:
        c.dups += len(pl)          # fully duplicate (RTO replay) -- fast path
        if c.buf[off:end] != pl:   # copy-content stability check (must not be skipped!)
            for kk in range(len(pl)):
                if c.buf[off + kk] != pl[kk]:
                    c.copy_diff += 1
                    if c.first_copy_diff < 0:
                        c.first_copy_diff = off + kk
        return
    z = seg.find(b'\x00')
    if z:
        c.dups += z                # overlapping prefix
    # write the unseen remainder; scattered duplicates inside are handled per byte
    for k in range(z, len(pl)):
        p = off + k
        if c.seen[p]:
            c.dups += 1
            if c.buf[p] != pl[k]:
                c.copy_diff += 1
                if c.first_copy_diff < 0:
                    c.first_copy_diff = p
        else:
            c.buf[p] = pl[k]
            c.seen[p] = 1

def classify(stream, exp, i):
    W = 64
    got = stream[i:i + W]
    if len(got) < W:
        return ('short', 0)
    if got == exp[0:W]:
        return ('restart', 0)
    for d in DELTAS:
        j = i - d
        if j >= 0 and got == exp[j:j + W]:
            return ('rewind', d)
    for d in DELTAS:
        j = i + d
        if got == exp[j:j + W]:
            return ('forward', d)
    return ('other', 0)

def main():
    path = sys.argv[1]
    conns = {}
    f = open(path, 'rb')
    gh = f.read(24)
    if len(gh) < 24:
        raise SystemExit('short header')
    magic = gh[:4]
    if magic in (b'\xd4\xc3\xb2\xa1', b'\x4d\x3c\xb2\xa1'):
        en = '<'
    elif magic in (b'\xa1\xb2\xc3\xd4', b'\xa1\xb2\x3c\x4d'):
        en = '>'
    else:
        raise SystemExit('bad pcap magic %r' % magic)
    linktype = struct.unpack(en + 'I', gh[20:24])[0]
    if linktype != 1:
        raise SystemExit('linktype %d not ethernet' % linktype)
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
        if len(d) < 42:
            continue
        if struct.unpack('!H', d[12:14])[0] != 0x0800:
            continue
        ip = 14
        ihl = (d[ip] & 0xF) * 4
        if d[ip + 9] != 6:
            continue
        if d[ip + 12:ip + 16] != BOARD:
            continue
        t = ip + ihl
        if len(d) < t + 20:
            continue
        iplen = struct.unpack('!H', d[ip + 2:ip + 4])[0]
        if ip + iplen > len(d) or iplen < ihl + 20:
            continue
        sport, dport, seq = struct.unpack('!HHI', d[t:t + 8])
        doff = (d[t + 12] >> 4) * 4
        flags = d[t + 13]
        pl = d[t + doff: ip + iplen]
        c = conns.get((sport, dport))
        if c is None:
            c = Conn()
            conns[(sport, dport)] = c
        if (flags & 0x12) == 0x12 and not c.synack:
            c.isn = (seq + 1) & 0xFFFFFFFF
            c.rcv_nxt = c.isn
            c.synack = True
            continue
        if pl:
            c.pkts += 1
            put(c, seq, pl)
    f.close()
    print('PCAP packets=%d conns=%d' % (npkt, len(conns)))
    # expected stream generated once (all connections restart at offset 0)
    maxlen = 0
    for c in conns.values():
        if c.isn is None:
            continue
        n = 0
        while n < len(c.seen) and c.seen[n]:
            n += 1
        if n > maxlen:
            maxlen = n
    exp = gen_expected(maxlen + 1) if maxlen else b''
    print('EXPECTED_MAXLEN=%d' % maxlen)
    hist = {}
    for key in sorted(conns):
        c = conns[key]
        if c.isn is None:
            print('conn %d->%d NO_SYNACK pkts=%d' % (key[0], key[1], c.pkts))
            continue
        if MODE == 'receiver':
            n = len(c.buf)
        else:
            n = 0
            while n < len(c.seen) and c.seen[n]:
                n += 1
        st = bytes(c.buf[:n])
        dm = 'clean'
        i = -1
        for k in range(n):
            if st[k] != exp[k]:
                i = k
                break
        det = ''
        if i >= 0:
            cls, d = classify(st, exp, i)
            dm = '%s%+d' % (cls, d) if d else cls
            hist[dm] = hist.get(dm, 0) + 1
            det = ('\n    first_div=%d exp=%s got=%s' %
                   (i, exp[i:i + 16].hex(), st[i:i + 16].hex()))
        else:
            hist['clean'] = hist.get('clean', 0) + 1
        print('conn %d->%d isn=%08x contig=%d pkt=%d dupbytes=%d dropped=%d copy_diff=%d first_copy_diff=%d class=%s%s' %
              (key[0], key[1], c.isn, n, c.pkts, c.dups, c.dropped, c.copy_diff, c.first_copy_diff, dm, det))
    print('HISTOGRAM ' + ' '.join('%s=%d' % (k, v) for k, v in sorted(hist.items())))

if __name__ == '__main__':
    if len(sys.argv) > 2:
        MODE = sys.argv[2]
    main()
