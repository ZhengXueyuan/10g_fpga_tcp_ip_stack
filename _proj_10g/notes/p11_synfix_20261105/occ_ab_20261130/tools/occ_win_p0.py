#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""occ_win_p0.py -- per-flow TCP window from a pcap whose source is 192.168.100.2.

usage: occ_win_p0.py <pcap> [last_k]

For every (sport,dport) TCP flow emitted by the board (.2) prints:
  all=<frames> data=<payload frames> ackonly=<ack frames>
  win_last_data=<window of the last payload frame>
  win_last_any=<window of the last frame of any kind>
  win_min_lastK / win_max_lastK over the last K frames (default 8, any kind)
The board's ACKs (including window updates) and data frames both carry its
advertised receive window in the same field, so "any" covers the window-update
case where the peer cannot send a probe (window already 0).
"""
import struct, sys, collections

SRC = "192.168.100.2"


def main():
    path = sys.argv[1]
    K = int(sys.argv[2]) if len(sys.argv) > 2 else 8
    data = open(path, "rb").read()
    if len(data) < 24:
        print("EMPTY " + path)
        return 2
    magic = data[:4]
    if magic == b"\xd4\xc3\xb2\xa1":
        endian = "<"
    elif magic == b"\xa1\xb2\xc3\xd4":
        endian = ">"
    else:
        print("BAD_MAGIC " + magic.hex())
        return 2
    linktype = struct.unpack(endian + "I", data[20:24])[0]
    off = 24
    flows = collections.defaultdict(list)   # (sport,dport) -> [(ts, win, plen)]
    n = 0
    while off + 16 <= len(data):
        ts, tu, incl, orig = struct.unpack(endian + "IIII", data[off:off + 16])
        off += 16
        pkt = data[off:off + incl]
        off += incl
        n += 1
        if len(pkt) < 34:
            continue
        if linktype == 1:              # Ethernet
            ipoff = 14
            etype = struct.unpack(">H", pkt[12:14])[0]
            while etype == 0x8100:
                etype = struct.unpack(">H", pkt[ipoff + 2:ipoff + 4])[0]
                ipoff += 4
        elif linktype == 113:          # Linux cooked v1
            etype = struct.unpack(">H", pkt[14:16])[0]
            ipoff = 16
        elif linktype == 276:          # Linux cooked v2
            etype = struct.unpack(">H", pkt[0:2])[0]
            ipoff = 20
        else:
            continue
        if etype != 0x0800:
            continue
        ip = pkt[ipoff:]
        if len(ip) < 20 or ip[9] != 6:
            continue
        ihl = (ip[0] & 0xF) * 4
        tot = struct.unpack(">H", ip[2:4])[0]
        src = ".".join(str(b) for b in ip[12:16])
        if src != SRC:
            continue
        tcp = ip[ihl:]
        if len(tcp) < 20:
            continue
        sport, dport = struct.unpack(">HH", tcp[:4])
        doff = (tcp[12] >> 4) * 4
        win = struct.unpack(">H", tcp[14:16])[0]
        plen = tot - ihl - doff
        flows[(sport, dport)].append((ts + tu / 1e6, win, plen))

    print("PCAP %s linktype=%d packets=%d flows=%d" % (path, linktype, n, len(flows)))
    for k in sorted(flows):
        v = flows[k]
        data_fr = [x for x in v if x[2] > 0]
        ack_fr = [x for x in v if x[2] <= 0]
        lastk = [x[1] for x in v[-K:]]
        w_last_data = data_fr[-1][1] if data_fr else -1
        print("FLOW sport=%d dport=%d all=%d data=%d ackonly=%d "
              "win_last_data=%d win_last_any=%d win_min_lastK=%d win_max_lastK=%d"
              % (k[0], k[1], len(v), len(data_fr), len(ack_fr),
                 w_last_data, v[-1][1], min(lastk), max(lastk)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
