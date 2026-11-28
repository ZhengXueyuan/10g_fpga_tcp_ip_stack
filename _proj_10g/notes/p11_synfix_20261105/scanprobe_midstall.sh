#!/bin/bash
# scanprobe_midstall.sh [N=60] -- repeat 8-simultaneous-connect rounds while sampling
#   app_ctrl's ESTAB gauge (W52 low16 = estab_cnt, combinational from c_state[0:15])
#   DURING the round.  Purpose: discriminate
#     (A) scan frozen (init_valid stuck) => c_state[K] stale 0 => estab gauge 0
#     (B) scan alive, TCB ESTAB            => gauge >= 1 during the stall
#   Also samples W63 (frmwait cycles) to locate the stall window in time.
#   usage: bash scanprobe_midstall.sh [N]
set -u
T=/home/a/xdma_test/dma_ip_drivers-patched/XDMA/linux-kernel/tools
B=/tmp/p7b_biz
N=${1:-60}
STAMP=$(date +%Y%m%d_%H%M%S)
OUT=/home/a/p11_bench/scanprobe_$STAMP
mkdir -p "$OUT"
reg(){ $T/reg_rw /dev/xdma0_user "$1" w 2>/dev/null | tail -1 | sed 's/.*: *//'; }
echo "=== SCANPROBE_BEGIN $STAMP N=$N dir=$OUT"
for r in $(seq 1 "$N"); do
  ip netns exec nsa timeout 30 "$B/p7b_tcp_sink_multi" --host 192.168.100.2 --port 8080 \
     --conns 8 --maxbytes 16777216 --seconds 20 --poll-ms 1000 --stall-n 2 --check lane8 \
     > "$OUT/r_$r.txt" 2>&1 &
  PID=$!
  : > "$OUT/s_$r.txt"
  for i in $(seq 1 30); do
    T0=$(date +%s.%N)
    # ⚠️ 快照窗口是锁存器：每次读前必须写 0x18=1 触发，否则读到上一代冻结值
    $T/reg_rw /dev/xdma0_user 0x18 w 1 >/dev/null 2>&1
    sleep 0.02
    W52=$(reg 0x0F0); W63=$(reg 0x11C); W51=$(reg 0x0EC); W97=$(reg 0x1A4)
    echo "$T0 $W52 $W63 $W51 $W97" >> "$OUT/s_$r.txt"
    sleep 0.05
  done
  wait $PID
  RC=$?
  # per-round verdict from the sink output
  ST=$(grep -c "status=2" "$OUT/r_$r.txt")
  echo "R$r rc=$RC stall_conns=$ST"
done
echo "=== SCANPROBE_END dir=$OUT ==="
