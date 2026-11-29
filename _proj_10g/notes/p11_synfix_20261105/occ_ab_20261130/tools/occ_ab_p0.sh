#!/bin/bash
# occ_ab_p0.sh -- OCC A/B board arm orchestrator (peer side, root).
#   usage: occ_ab_p0.sh <expected_bid_hex> <tag>
#   Requires /tmp/occ_ab_p0.py and /tmp/occ_win_p0.py (deployed with --put).
set -u
EXP=${1:?expected bid, e.g. 0x4A}
TAG=${2:-arm}
T=/home/a/xdma_test/dma_ip_drivers-patched/XDMA/linux-kernel/tools
D=/dev/xdma0_user
ps -eo pid,args | awk '/[p]7b_tcp_sink_multi/ {print $1}' | xargs -r kill -9
sleep 0.5
$T/reg_rw $D 0x08 w 0x0 >/dev/null 2>&1
sleep 0.3
exec > >(tee /tmp/occ_ab_${TAG}.txt) 2>&1
echo "=== OCC_AB_BEGIN tag=$TAG expect=$EXP $(date +%s.%N) ==="
ip netns exec nsa python3 /tmp/occ_ab_p0.py "$EXP" 1048576
RC=$?
echo "CLIENT_RC=$RC"
for P in base stall probe; do
  echo "--- pcap_$P ---"
  python3 /tmp/occ_win_p0.py /tmp/occ_ab_p0_$P.pcap 8
done
$T/reg_rw $D 0x08 w 0x0 >/dev/null 2>&1
echo "=== OCC_AB_END tag=$TAG $(date +%s.%N) ==="
exit $RC
