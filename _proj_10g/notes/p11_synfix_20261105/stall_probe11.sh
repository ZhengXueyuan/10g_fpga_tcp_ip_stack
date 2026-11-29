#!/bin/bash
# stall_probe11.sh [N=60] -- 0x45 (LEAN DIAG + FIELD-HOLD fix) mid-round sampling.
#   Per round: 8 concurrent 16 MB connections on port0 (.2) while sampling
#   W52/W54/W55/W56/W57/W58/W59/W60/W72/W74/W97 every ~16 ms (20 samples).
#   Mechanism-level criterion vs the 0x42/0x43 baseline:
#     pre-fix stall round  => max live u_tcb ESTAB slots = 7 (one slot never ESTAB)
#     healthy round        => max live = 8
#   0x45 word map: W55={fin,rst}_sent  W56=adp0 add/del  W57/58=u_tcb state[7:0]/[15:8]
#                 W59=stickies  W60=inst  W72=scan heartbeat  W74=init
#   Usage: bash stall_probe11.sh [N]
set -u
T=/home/a/xdma_test/dma_ip_drivers-patched/XDMA/linux-kernel/tools
B=/tmp/p7b_biz
N=${1:-60}
STAMP=$(date +%Y%m%d_%H%M%S)
OUT=/home/a/p11_bench/stallprobe11_$STAMP
mkdir -p "$OUT"
reg(){ $T/reg_rw /dev/xdma0_user "$1" w 2>/dev/null | tail -1 | sed 's/.*: *//'; }
snap(){ $T/reg_rw /dev/xdma0_user 0x18 w 1 >/dev/null 2>&1; sleep 0.004; }
estab_cnt(){ local lo=$1 hi=$2 n=0 i s; for i in 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
  if [ "$i" -lt 8 ]; then s=$(( (lo >> (4*i)) & 0xF )); else s=$(( (hi >> (4*(i-8))) & 0xF )); fi
  [ "$s" -eq 1 ] && n=$((n+1)); done; echo $n; }
echo "=== STALLPROBE11_BEGIN $STAMP N=$N dir=$OUT"
for r in $(seq 1 "$N"); do
  ip netns exec nsa timeout 30 "$B/p7b_tcp_sink_multi" --host 192.168.100.2 --port 8080 \
     --conns 8 --maxbytes 16777216 --seconds 20 --poll-ms 1000 --stall-n 2 --check lane8 \
     > "$OUT/m_$r.txt" 2>&1 &
  MPID=$!
  : > "$OUT/s_$r.txt"
  MAX0=0
  for i in $(seq 1 20); do
    T0=$(date +%s.%N)
    snap
    W52=$(reg 0x0F0); W54=$(reg 0x0F8); W55=$(reg 0x0FC); W56=$(reg 0x100)
    W57=$(reg 0x104); W58=$(reg 0x108); W59=$(reg 0x10C); W60=$(reg 0x110)
    W72=$(reg 0x140); W74=$(reg 0x148); W97=$(reg 0x1A4)
    echo "$T0 $W52 $W54 $W55 $W56 $W57 $W58 $W59 $W60 $W72 $W74 $W97" >> "$OUT/s_$r.txt"
    L0=$(estab_cnt $((W57)) $((W58)))
    [ "$L0" -gt "$MAX0" ] && MAX0=$L0
    sleep 0.012
  done
  wait $MPID 2>/dev/null
  ST=$(grep -c "status=2" "$OUT/m_$r.txt")
  ZB=$(grep "MULTI_CONN" "$OUT/m_$r.txt" | grep -c "got=0 ")
  echo "R$r multi_stall=$ST zero=$ZB maxlive0=$MAX0"
done
echo "=== STALLPROBE11_END dir=$OUT ==="
