#!/bin/bash
# stall_probe.sh [N=80] -- discriminate "app_ctrl scan frozen" vs "TCB not ESTAB"
#   during the residual zero-byte stall (2026-11-28).
#
#   Per round: 8 simultaneous 16MB connections (multi sink) in the background;
#   after 0.6 s (the 7 healthy ones are done by ~0.1 s, a stalled one still has 0
#   bytes), open ONE fresh connection (single sink, 256KB).  The 7 finished
#   connections' TCBs were DEL'd, so the probe gets a free slot.
#
#   Interpretation:
#     probe OK + multi stall persists  => scan alive; the stalled slot/TCB is the issue
#     probe OK + multi stall recovers  => the probe's ADD/ev_up unblocked app_ctrl
#                                         (init-queue / scan-freeze family)
#     probe STALL                      => app_ctrl-wide freeze
#
#   usage: bash stall_probe.sh [N]
set -u
T=/home/a/xdma_test/dma_ip_drivers-patched/XDMA/linux-kernel/tools
B=/tmp/p7b_biz
N=${1:-80}
STAMP=$(date +%Y%m%d_%H%M%S)
OUT=/home/a/p11_bench/stallprobe_$STAMP
mkdir -p "$OUT"
reg(){ $T/reg_rw /dev/xdma0_user "$1" w 2>/dev/null | tail -1 | sed 's/.*: *//'; }
snap(){ $T/reg_rw /dev/xdma0_user 0x18 w 1 >/dev/null 2>&1; sleep 0.02; }
echo "=== STALLPROBE_BEGIN $STAMP N=$N dir=$OUT"
for r in $(seq 1 "$N"); do
  ip netns exec nsa timeout 30 "$B/p7b_tcp_sink_multi" --host 192.168.100.2 --port 8080 \
     --conns 8 --maxbytes 16777216 --seconds 20 --poll-ms 1000 --stall-n 2 --check lane8 \
     > "$OUT/m_$r.txt" 2>&1 &
  MPID=$!
  sleep 0.6
  ip netns exec nsa timeout 15 "$B/p7b_tcp_sink" --host 192.168.100.2 --port 8080 \
     --conns 1 --maxbytes 262144 --seconds 5 --poll-ms 300 --stall-n 2 \
     --check lane8 --no-pin > "$OUT/p_$r.txt" 2>&1
  PRC=$?
  wait $MPID
  MST=$(grep -c "status=2" "$OUT/m_$r.txt")
  POK=$(grep -c "SINK_CONN 0 OK" "$OUT/p_$r.txt")
  PST=$(grep -c "SINK_CONN 0 STALL" "$OUT/p_$r.txt")
  # stall count AFTER the probe ran == did the stalled conn recover?
  echo "R$r multi_stall=$MST probe_ok=$POK probe_stall=$PST prc=$PRC"
done
echo "=== STALLPROBE_END dir=$OUT ==="
