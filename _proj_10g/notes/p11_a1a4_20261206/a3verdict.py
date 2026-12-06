#!/usr/bin/env python3
# a3verdict.py -- pre-registered A3 verdict on one run (HARDENED 2026-12-06 12:45
#   after the adversarial review: sessions==conns, ALL +1 segments checked,
#   SINK_SUM is the primary criterion, pcap is corroborating).
#
#   usage: python3 a3verdict.py <pcap-copy> <sink-log> [expect_conns=6] [first_hex=7f0b02e5]
#
# Primary criterion (P): sink log SINK_SUM bad_conns==0 and fail_conns==0.
# Corroborating (C1): for EVERY TCP session (split at the board's SYN+ACK):
#   every data segment at seq == ISS+1 must start with the SEED-stream head
#   (0x7f0b02e5).  A session is bad if ANY +1 segment does not.
# Corroborating (C2): no first-segment at +1 may start with the two historically
#   observed stale blocks (af481ed4..., bff8e1dc...) -- informational only
#   (the blocks move with maxbytes; C1 is the general detector).
# Hard check: the number of sessions seen must equal expect_conns (a missing
#   SYN+ACK would merge two connections into one session => false green).
import subprocess, sys, re

pc = sys.argv[1]
sl = sys.argv[2]
nconn = int(sys.argv[3]) if len(sys.argv) > 3 else 6
first_hex = (sys.argv[4] if len(sys.argv) > 4 else "7f0b02e5").lower()
STALE = ("af481ed4", "bff8e1dc")

cmd = ["tshark", "-r", "-",
       "-o", "tcp.relative_sequence_numbers:FALSE",
       "-Y", "ip.addr==192.168.100.2 && tcp.port==8080 && (tcp.flags.syn==1 || tcp.len>0)",
       "-T", "fields", "-e", "frame.number", "-e", "frame.time_relative",
       "-e", "ip.src", "-e", "tcp.flags", "-e", "tcp.seq", "-e", "tcp.len", "-e", "tcp.payload"]
p = subprocess.run(cmd, stdin=open(pc, "rb"), capture_output=True)
out = p.stdout.decode(errors="replace")

sess = -1
iss = []
segs = []
for line in out.splitlines():
    f = line.split("\t")
    if len(f) < 6:
        continue
    fr, t, src, fl, seq, ln = f[0], f[1], f[2], f[3], f[4], f[5]
    pay = f[6] if len(f) > 6 and f[6] else ""
    flags = int(fl, 16) if fl else 0
    if (flags & 0x02) and (flags & 0x10) and src == "192.168.100.2":
        sess += 1
        iss.append(int(seq))
        segs.append([])
        continue
    if int(ln or 0) > 0 and sess >= 0:
        segs[sess].append((int(seq), int(ln), pay.lower()))

n = len(iss)
c1_bad = []     # sessions where any +1 segment is not SEED
c1_no = []      # sessions with no +1 segment at all
c2_hits = []
for i in range(n):
    base = iss[i]
    plus1 = [(seq, ln, pay) for (seq, ln, pay) in segs[i] if seq == base + 1]
    if not plus1:
        c1_no.append(i)
        continue
    for seq, ln, pay in plus1:
        if not pay.startswith(first_hex):
            c1_bad.append((i, pay[:16]))
    for seq, ln, pay in segs[i]:
        for st in STALE:
            if pay.startswith(st):
                c2_hits.append((i, seq - base, st))

bad = fail = None
last_sum = None
try:
    for line in open(sl, errors="replace"):
        if line.startswith("SINK_SUM"):
            last_sum = line.rstrip()
            m = re.search(r"bad_conns=(\d+)", line); bad = int(m.group(1)) if m else None
            m = re.search(r"fail_conns=(\d+)", line); fail = int(m.group(1)) if m else None
except OSError:
    pass

sess_ok = (n == nconn)
p_ok = (bad == 0) and (fail == 0)
c1_ok = (not c1_bad) and (not c1_no)
ok = sess_ok and p_ok and c1_ok

print("A3_SESSIONS=%d (expect %d) %s" % (n, nconn, "OK" if sess_ok else "MISMATCH"))
print("A3_C1_BAD=%d %s" % (len(c1_bad), c1_bad[:8]))
print("A3_C1_NO_PLUS1=%d %s" % (len(c1_no), c1_no[:8]))
print("A3_C2_STALE_HITS=%d %s (informational)" % (len(c2_hits), c2_hits[:8]))
print("A3_SINK bad_conns=%s fail_conns=%s" % (bad, fail))
print("A3_SINK_SUM_LINE %s" % (last_sum or "MISSING"))
print("A3_VERDICT %s" % ("PASS" if ok else "FAIL"))
sys.exit(0 if ok else 1)
