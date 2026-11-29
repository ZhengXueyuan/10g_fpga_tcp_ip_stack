#!/bin/bash
# stall_probe10.sh [N=120] -- 0x43 DIAG_INST stall hunt.
#   W52 ev/estab | W54 estab|wnd0 | W56 add_run(2b/slot) | W57/58 live TCB state
#   W59 st0_aft1|st0_fc | W60 inst{active,fw,closing} | W71 tx bundle
#   W72 scan_id|scan_round | W73 inst act_id | W74 init_state | W75 st1_seen | W97 health
set -u
T=/home/a/xdma_test/dma_ip_drivers-patched/XDMA/linux-kernel/tools
B=/tmp/p7b_biz
N=${1:-120}
STAMP=$(date +%Y%m%d_%H%M%S)
OUT=/home/a/p11_bench/stallprobe10_$STAMP
mkdir -p "$OUT"
reg(){ $T/reg_rw /dev/xdma0_user "$1" w 2>/dev/null | tail -1 | sed 's/.*: *//'; }
echo "=== STALLPROBE10_BEGIN $STAMP N=$N dir=$OUT"
for r in $(seq 1 "$N"); do
  ip netns exec nsa timeout 30 "$B/p7b_tcp_sink_multi" --host 192.168.100.2 --port 8080 \
     --conns 8 --maxbytes 16777216 --seconds 20 --poll-ms 1000 --stall-n 2 --check lane8 \
     > "$OUT/m_$r.txt" 2>&1 &
  MPID=$!
  : > "$OUT/s_$r.txt"
  for i in $(seq 1 20); do
    T0=$(date +%s.%N)
    $T/reg_rw /dev/xdma0_user 0x18 w 1 >/dev/null 2>&1
    sleep 0.004
    W52=$(reg 0x0F0); W54=$(reg 0x0F8); W56=$(reg 0x100); W57=$(reg 0x104); W58=$(reg 0x108)
    W59=$(reg 0x10C); W60=$(reg 0x110); W71=$(reg 0x13C); W72=$(reg 0x140); W73=$(reg 0x144)
    W74=$(reg 0x148); W75=$(reg 0x14C); W97=$(reg 0x1A4)
    echo "$T0 $W52 $W54 $W56 $W57 $W58 $W59 $W60 $W71 $W72 $W73 $W74 $W75 $W97" >> "$OUT/s_$r.txt"
    sleep 0.012
  done
  wait $MPID 2>/dev/null
  ST=$(grep -c "status=2" "$OUT/m_$r.txt")
  echo "R$r multi_stall=$ST"
done
echo "=== STALLPROBE10_END dir=$OUT ==="
