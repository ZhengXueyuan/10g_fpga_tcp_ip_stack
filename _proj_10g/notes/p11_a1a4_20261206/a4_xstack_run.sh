#!/bin/bash
# a4_xstack_run.sh -- A4 cross-stack basin localization (runs ON THE PEER as root;
#   board must already be freshly burned to 0x5C). Design = A4_XSTACK_DESIGN_20261208.md.
#   .2 = nsa (app_multi8 8-slot stack) ; .4 = nsb (single app_pattern stack).
#   Sequence: controls(.2,.4 5MB) -> press(.2 N=3 x 12GiB) -> probe P2(.2,50MB,150s) -> probe P4(.4,50MB,150s).
set -u
B=/tmp/p7b_biz
OUT=/home/a/p11_bench/xstack_$(date +%Y%m%d_%H%M%S)
mkdir -p "$OUT"
ID()  { NW=98 EXPECT_BID=0x0000005C UNIMPL_ADDR=0x1B8 bash $B/p7b_snap.sh id; }
SNAP(){ NW=98 EXPECT_BID=0x0000005C UNIMPL_ADDR=0x1B8 bash $B/p7b_snap.sh full "$1" > "$OUT/snap_$1.log" 2>&1; echo "SNAP_$1_RC=$?"; }
SINK2(){ ip netns exec nsa timeout "$1" $B/p7b_tcp_sink --host 192.168.100.2 --port 8080 --conns 1 \
           --maxbytes "$2" --rcvbuf 2920 --check lane8 --poll-ms 1000 --stall-n 3 > "$3" 2>&1; echo "SINK2_RC=$?" >> "$3"; }
SINK4(){ ip netns exec nsb timeout "$1" $B/p7b_tcp_sink --host 192.168.100.4 --port 8080 --conns 1 \
           --maxbytes "$2" --rcvbuf 2920 --check lane8 --poll-ms 1000 --stall-n 3 > "$3" 2>&1; echo "SINK4_RC=$?" >> "$3"; }
SUM(){ grep -a "SINK_SUM" "$1" | tail -1; }

echo "=== XSTACK_BEGIN $(date) dir=$OUT ==="
ID; echo "ID_RC=$?"
SNAP pre
echo "--- healthy control .2 (5MB) ---"; SINK2 60 5000000 "$OUT/ctl_p2.log"; SUM "$OUT/ctl_p2.log"
echo "--- healthy control .4 (5MB) ---"; SINK4 60 5000000 "$OUT/ctl_p4.log"; SUM "$OUT/ctl_p4.log"
SNAP after_ctl
echo "--- press: .2 N=3 x 12 GiB (A4 ladder entry recipe) ---"
ip netns exec nsa timeout 200 $B/p7b_tcp_sink_multi --host 192.168.100.2 --port 8080 \
  --conns 3 --maxbytes 12884901888 --seconds 120 --poll-ms 1000 --stall-n 2 --check lane8 \
  > "$OUT/press.log" 2>&1
echo "PRESS_RC=$?"
grep -aE "MULTI_(LIMITS|SUM)" "$OUT/press.log" | tail -3
SNAP post_press
echo "--- in-basin probe P2 (.2, 50MB, timeout 150; positive control: must crawl) ---"
SINK2 150 50000000 "$OUT/probe_p2.log"; SUM "$OUT/probe_p2.log"
grep -a "SINK_CONN" "$OUT/probe_p2.log" | tail -2
SNAP after_p2
echo "--- in-basin probe P4 (.4, 50MB, timeout 150; the question arm) ---"
SINK4 150 50000000 "$OUT/probe_p4.log"; SUM "$OUT/probe_p4.log"
grep -a "SINK_CONN" "$OUT/probe_p4.log" | tail -2
SNAP after_p4
echo "=== XSTACK_END $(date) dir=$OUT ==="
