#!/bin/bash
set -u
B=/tmp/p7b_biz
N=$1; TAG=$2
MB=${3:-12884901888}
OUT=/home/a/p11_bench/a4ladder_${TAG}
mkdir -p "$OUT"
ID() { NW=98 EXPECT_BID=0x0000005C UNIMPL_ADDR=0x1B8 bash $B/p7b_snap.sh id; }
echo "=== ARM N=$N TAG=$TAG $(date) ==="
ID; echo "ID_RC=$?"
echo -n "CARRIER="; ip netns exec nsa cat /sys/class/net/enp1s0f1np1/carrier
echo "--- press N=$N concurrent, 1 GiB each, 45 s ---"
ip netns exec nsa timeout 220 $B/p7b_tcp_sink_multi --host 192.168.100.2 --port 8080 \
  --conns $N --maxbytes $MB --seconds 120 --poll-ms 1000 --stall-n 2 --check lane8 \
  > "$OUT/press.log" 2>&1
echo "PRESS_RC=$?"
grep -E "MULTI_SUM" "$OUT/press.log"
echo "--- probe: 1 conn x 50 MB rcvbuf 2920 ---"
ip netns exec nsa env SINK_BIN=$B/p7b_tcp_sink NW=98 EXPECT_BID=0x0000005C \
  KW='52 73' KW2='52 73' SINK_EXTRA='--poll-ms 1000 --stall-n 3' \
  RING_C=16 RING_W=1 RUN_TIMEOUT=120 \
  bash $B/arm_basin.sh P${N}_${TAG} 1 0 2920 1 60 50000000 > "$OUT/probe.log" 2>&1
echo "PROBE_RC=$?"
grep -E "SINK_SUM" "$OUT/probe.log" | tail -1
grep -E "SINK_CONN" "$OUT/probe.log" | tail -2
echo "=== ARM_END N=$N TAG=$TAG $(date) ==="
