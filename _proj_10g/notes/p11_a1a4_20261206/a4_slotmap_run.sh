#!/bin/bash
# a4_slotmap_run.sh -- A4 basin: per-slot vs stack-global discriminant (runs ON PEER as root;
#   board must already be freshly burned to 0x5C). Design = A4_SLOTMAP_DESIGN_20261208.md.
#   Control: 8 concurrent x 5MB rcvbuf-2920 must be 8/8 clean. Press .2 N=3 x 12GiB.
#   Probe: 8 concurrent x 20MB rcvbuf-2920; all-slow => global, some-slow => slot-level.
set -u
B=/tmp/p7b_biz
OUT=/home/a/p11_bench/slotmap_$(date +%Y%m%d_%H%M%S)
mkdir -p "$OUT"
ID()  { NW=98 EXPECT_BID=0x0000005C UNIMPL_ADDR=0x1B8 bash $B/p7b_snap.sh id; }
SNAP(){ NW=98 EXPECT_BID=0x0000005C UNIMPL_ADDR=0x1B8 bash $B/p7b_snap.sh full "$1" > "$OUT/snap_$1.log" 2>&1; echo "SNAP_$1_RC=$?"; }
M8(){ ip netns exec nsa timeout "$1" $B/p7b_tcp_sink_multi --host 192.168.100.2 --port 8080 \
        --conns 8 --maxbytes "$2" --rcvbuf 2920 --poll-ms 1000 --stall-n 3 --check lane8 \
        > "$3" 2>&1; echo "M8_RC=$?" >> "$3"; }

echo "=== SLOTMAP_BEGIN $(date) dir=$OUT ==="
ID; echo "ID_RC=$?"
SNAP pre
echo "--- control: 8 concurrent x 5MB rcvbuf 2920 (must be 8/8 clean) ---"
M8 90 5000000 "$OUT/ctl.log"
grep -a "MULTI_SUM" "$OUT/ctl.log" | tail -1
grep -a "MULTI_CONN" "$OUT/ctl.log" | sed 's/^/  /'
echo "--- press: .2 N=3 x 12 GiB ---"
ip netns exec nsa timeout 200 $B/p7b_tcp_sink_multi --host 192.168.100.2 --port 8080 \
  --conns 3 --maxbytes 12884901888 --seconds 120 --poll-ms 1000 --stall-n 2 --check lane8 \
  > "$OUT/press.log" 2>&1
echo "PRESS_RC=$?"
grep -a "MULTI_SUM" "$OUT/press.log" | tail -1
SNAP post_press
echo "--- in-basin probe: 8 concurrent x 20MB rcvbuf 2920 (timeout 150) ---"
M8 150 20000000 "$OUT/probe8.log"
grep -a "MULTI_SUM" "$OUT/probe8.log" | tail -1
grep -a "MULTI_CONN" "$OUT/probe8.log" | sed 's/^/  /'
SNAP after_probe
echo "=== SLOTMAP_END $(date) dir=$OUT ==="
