#!/bin/bash
# stall_probe2.sh [N=80] -- scan-liveness discriminator v2 (2026-11-28).
#   Per round: 8 simultaneous connections (multi sink) + a live ONE-connection probe
#   launched at ~0.6 s, while sampling W52 (estab gauge = combinational count of
#   c_state==ESTAB in app_ctrl) every ~0.1 s.
#     gauge becomes >=1 while the probe is transferring  => scan is LIVE
#       (the probe's TCB reached the shadow => stalled slot's TCB/state is the issue)
#     gauge stays 0 while the probe transfers             => scan FROZEN
#       (the probe ran on a stale ESTAB shadow; the stalled slot's stale shadow was 0)
#   usage: bash stall_probe2.sh [N]
set -u
T=/home/a/xdma_test/dma_ip_drivers-patched/XDMA/linux-kernel/tools
B=/tmp/p7b_biz
N=${1:-80}
STAMP=$(date +%Y%m%d_%H%M%S)
OUT=/home/a/p11_bench/stallprobe2_$STAMP
mkdir -p "$OUT"
reg(){ $T/reg_rw /dev/xdma0_user "$1" w 2>/dev/null | tail -1 | sed 's/.*: *//'; }
echo "=== STALLPROBE2_BEGIN $STAMP N=$N dir=$OUT"
for r in $(seq 1 "$N"); do
  ip netns exec nsa timeout 30 "$B/p7b_tcp_sink_multi" --host 192.168.100.2 --port 8080 \
     --conns 8 --maxbytes 16777216 --seconds 20 --poll-ms 1000 --stall-n 2 --check lane8 \
     > "$OUT/m_$r.txt" 2>&1 &
  MPID=$!
  : > "$OUT/s_$r.txt"
  PPID2=""
  for i in $(seq 1 26); do
    T0=$(date +%s.%N)
    $T/reg_rw /dev/xdma0_user 0x18 w 1 >/dev/null 2>&1
    sleep 0.02
    W52=$(reg 0x0F0); W63=$(reg 0x11C)
    echo "$T0 $W52 $W63" >> "$OUT/s_$r.txt"
    if [ "$i" -eq 6 ]; then
      # launch the one-conn probe at ~0.6 s (background) while sampling continues
      ip netns exec nsa timeout 15 "$B/p7b_tcp_sink" --host 192.168.100.2 --port 8080 \
         --conns 1 --maxbytes 1048576 --seconds 5 --poll-ms 300 --stall-n 2 \
         --check lane8 --no-pin > "$OUT/p_$r.txt" 2>&1 &
      PPID2=$!
    fi
    sleep 0.05
  done
  wait $MPID 2>/dev/null
  [ -n "${PPID2:-}" ] && wait $PPID2 2>/dev/null
  ST=$(grep -c "status=2" "$OUT/m_$r.txt")
  POK=$(grep -c "SINK_CONN 0 OK" "$OUT/p_$r.txt" 2>/dev/null || echo 0)
  echo "R$r multi_stall=$ST probe_ok=$POK"
done
echo "=== STALLPROBE2_END dir=$OUT ==="
