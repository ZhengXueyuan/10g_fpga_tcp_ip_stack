#!/usr/bin/env python3
# a3sess.py -- split a pcap into TCP sessions at board SYN-ACKs and print the
# first data segments of each session.  Board = 192.168.100.2:8080, peer =
# 192.168.100.1:<ephemeral>.  The board uses a FIXED ISS (0x12345678) and the
# peer may reuse ephemeral ports => consecutive connections merge into one
# tshark stream; the SYN+ACK is the only reliable session boundary.
#
# usage: python3 a3sess.py <pcap-copy> [ndata=4]
import subprocess, sys

path = sys.argv[1] if len(sys.argv) > 1 else "/tmp/a3pc2_copy.pcap"
nd = int(sys.argv[2]) if len(sys.argv) > 2 else 4
cmd = ["tshark", "-r", "-",
       "-o", "tcp.relative_sequence_numbers:FALSE",
       "-Y", "ip.addr==192.168.100.2 && tcp.port==8080 && (tcp.flags.syn==1 || tcp.len>0)",
       "-T", "fields", "-e", "frame.number", "-e", "frame.time_relative",
       "-e", "ip.src", "-e", "tcp.srcport", "-e", "tcp.flags",
       "-e", "tcp.seq", "-e", "tcp.len", "-e", "tcp.payload"]
p = subprocess.run(cmd, stdin=open(path, "rb"), capture_output=True)
out = p.stdout.decode(errors="replace")

sess = -1
data = []
synacks = []
for line in out.splitlines():
    f = line.split("\t")
    if len(f) < 7:
        continue
    fr, t, src, sport, fl, seq, ln = f[0], f[1], f[2], f[3], f[4], f[5], f[6]
    pay = f[7] if len(f) > 7 else ""
    flags = int(fl, 16) if fl else 0
    is_syn = bool(flags & 0x02)
    is_ack = bool(flags & 0x10)
    if is_syn and is_ack and src == "192.168.100.2":
        sess += 1
        data.append([])
        synacks.append((fr, t, int(seq)))
        continue
    if int(ln or 0) > 0 and sess >= 0 and len(data[sess]) < nd:
        data[sess].append((fr, t, int(seq), int(ln), pay[:120]))

print("SESSIONS=%d" % len(synacks))
for i, (fr, t, sq) in enumerate(synacks):
    print("SESS %d synack_frame=%s t=%s iss=%d(0x%08x)" % (i, fr, t, sq, sq & 0xFFFFFFFF))
    for fr2, t2, sq2, ln2, pay2 in data[i]:
        print("   frame=%s t=%s seq=%d(+%d) len=%d pay=%s" %
              (fr2, t2, sq2, sq2 - sq, ln2, pay2))
p2 = subprocess.run(["md5sum", path], capture_output=True, text=True)
sys.stderr.write(p2.stdout)
