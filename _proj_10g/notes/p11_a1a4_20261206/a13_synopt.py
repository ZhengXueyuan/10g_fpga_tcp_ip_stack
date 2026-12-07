#!/usr/bin/env python3
# a13_synopt.py -- dump TCP options (esp. wscale/kind 3) of the peer's SYN packets.
import struct, sys
PEER = bytes([192, 168, 100, 1])
def main():
    f = open(sys.argv[1], 'rb')
    gh = f.read(24)
    en = '<' if gh[:4] in (b'\xd4\xc3\xb2\xa1', b'\x4d\x3c\xb2\xa1') else '>'
    n = 0
    while True:
        ph = f.read(16)
        if len(ph) < 16:
            break
        _, _, incl, _ = struct.unpack(en + 'IIII', ph)
        d = f.read(incl)
        if len(d) < incl:
            break
        if len(d) < 42 or struct.unpack('!H', d[12:14])[0] != 0x0800:
            continue
        ip = 14
        ihl = (d[ip] & 0xF) * 4
        if d[ip + 9] != 6 or d[ip + 12:ip + 16] != PEER:
            continue
        iplen = struct.unpack('!H', d[ip + 2:ip + 4])[0]
        if ip + iplen > len(d) or iplen < ihl + 20:
            continue
        t = ip + ihl
        sport, dport = struct.unpack('!HH', d[t:t + 4])
        doff = (d[t + 12] >> 4) * 4
        flags = d[t + 13]
        if not (flags & 0x02) or (flags & 0x10):
            continue                      # want pure SYN (no ACK)
        opts = d[t + 20: t + doff]
        i = 0; ws = None
        while i < len(opts):
            k = opts[i]
            if k == 0:
                break
            if k == 1:
                i += 1; continue
            if i + 1 >= len(opts):
                break
            ln = opts[i + 1]
            if ln < 2 or i + ln > len(opts):
                break
            if k == 3 and ln == 3:
                ws = opts[i + 2]
            i += ln
        n += 1
        print('SYN sport=%d dport=%d doff=%d opts=%s wscale=%s' %
              (sport, dport, doff, opts.hex(), ws))
        if n >= 16:
            break
    f.close()
    print('SYNS=%d' % n)
if __name__ == '__main__':
    main()
