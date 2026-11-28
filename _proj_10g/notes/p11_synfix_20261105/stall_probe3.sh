#!/bin/bash
# stall_probe3.sh [N=40] -- post-burn stall hunt (2026-11-28).
#   Aggressive sampler (triggered snapshot, 4 words incl. init_ovf) + one live probe
#   connection at ~0.6 s, 8 simultaneous 16MB connections per round.
#   Purpose: catch the zero-byte stall inside the post-burn high-rate window and read
#     W52 estab gauge (scan liveness), W53 init_ovf, W51 tx_ready.
#   usage: bash stall_probe3.sh [N]
set -u
T=/home/a/xdma_test/dma_ip_drivers-patched/XDMA/linux-kernel/tools
B=/tmp/p7b_biz
N=${1:-40}
STAMP=$(date +%Y%m%d_%H%M%S)
OUT=/home/a/p11_bench/stallprobe3_$STAMP
mkdir -p "$OUT"
reg(){ $T/reg_rw /dev/xdma0_user "$1" w 2>/dev/null | tail -1 | sed 's/.*: *//'; }
echo "=== STALLPROBE3_BEGIN $STAMP N=$N dir=$OUT"
for r in $(seq 1 "$N"); do
  ip netns exec nsa timeout 30 "$B/p7b_tcp_sink_multi" --host 192.168.100.2 --port 8080 \
     --conns 8 --maxbytes 16777216 --seconds 20 --poll-ms 1000 --stall-n 2 --check lane8 \
     > "$OUT/m_$r.txt" 2>&1 &
  MPID=$!
  : > "$OUT/s_$r.txt"
  PPID2=""
  for i in $(seq 1 22); do
    T0=$(date +%s.%N)
    $T/reg_rw /dev/xdma0_user 0x18 w 1 >/dev/null 2>&1
    sleep 0.01
    W52=$(reg 0x0F0); W53=$(reg 0x0F4); W63=$(reg 0x11C); W51=$(reg 0x0EC)
    echo "$T0 $W52 $W53 $W63 $W51" >> "$OUT/s_$r.txt"
    if [ "$i" -eq 6 ]; then
      ip netns exec nsa timeout 15 "$B/p7b_tcp_sink" --host 192.168.100.2 --port 8080 \
         --conns 1 --maxbytes 1048576 --seconds 5 --poll-ms 300 --stall-n 2 \
         --check lane8 --no-pin > "$OUT/p_$r.txt" 2>&1 &
      PPID2=$!
    fi
    sleep 0.03
  done
  wait $MPID 2>/dev/null
  [ -n "${PPID2:-}" ] && wait $PPID2 2>/dev/null
  ST=$(grep -c "status=2" "$OUT/m_$r.txt")
  POK=$(grep -c "SINK_CONN 0 OK" "$OUT/p_$r.txt" 2>/dev/null || echo 0)
  echo "R$r multi_stall=$ST probe_ok=$POK"
done
echo "=== STALLPROBE3_END dir=$OUT ==="
