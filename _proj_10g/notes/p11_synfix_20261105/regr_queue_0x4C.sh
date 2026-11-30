#!/bin/bash
# regr_queue_0x4C.sh -- 0x4C standard regression, serial queue (one board, one bench).
#   1) soak x10 : p7b_tcp_sink_multi, 8 conns x 12 GiB, --check lane8, no uplink
#   2) 600 rounds : sx_multi_loop_p1.sh 600 8 16777216 (production mapping)
#   3) ARM        : r1_board_accept_0x4C.sh (ID/B/B2/A/T/C)
#   4) c->d x3    : f2_disc6_0x45.sh cd 0 <tag>
# All scripts run ON THE PEER. Nothing here programs the FPGA / touches QSPI.
set -u
T=/home/a/xdma_test/dma_ip_drivers-patched/XDMA/linux-kernel/tools
B=/tmp/p7b_biz
P=/home/a/p11_bench
Q=$P/regr0x4C_$(date +%Y%m%d_%H%M%S)
mkdir -p "$Q"
reg(){ $T/reg_rw /dev/xdma0_user "$1" w 2>/dev/null | tail -1 | sed 's/.*: *//'; }
snap(){ $T/reg_rw /dev/xdma0_user 0x18 w 1 >/dev/null 2>&1; sleep 0.05; }
snap
echo "QUEUE_BEGIN $Q BID=$(reg 0x04) W97=$(reg 0x1A4) carrier=$(reg 0x08)"
$T/reg_rw /dev/xdma0_user 0x08 w 0x0 >/dev/null 2>&1

#---- 1) soak x10 -------------------------------------------------------------
SOAK_BAD=0
for k in $(seq 1 10); do
  ip netns exec nsa timeout 200 "$B/p7b_tcp_sink_multi" --host 192.168.100.2 --port 8080 \
     --conns 8 --maxbytes 12884901888 --seconds 200 --poll-ms 1000 --stall-n 2 --check lane8 \
     > "$Q/soak_$k.log" 2>&1
  rc=$?
  SUM=$(grep MULTI_SUM "$Q/soak_$k.log" | tail -1)
  snap; W97=$(reg 0x1A4)
  echo "SOAK k=$k rc=$rc W97=$W97 :: $SUM" | tee -a "$Q/soak_summary.txt"
  echo "$SUM" | grep -q "ok=8 " || SOAK_BAD=$((SOAK_BAD+1))
  echo "$SUM" | grep -q "mism=0 " || SOAK_BAD=$((SOAK_BAD+1))
done
echo "SOAK_DONE bad=$SOAK_BAD/10"

#---- 2) 600 rounds (production mapping) --------------------------------------
bash /tmp/sx_multi_loop_p1.sh 600 8 16777216 > "$Q/sx600.log" 2>&1
echo "SX600_DONE rc=$? :: $(tail -1 "$Q/sx600.log")"

#---- 3) ARM ------------------------------------------------------------------
bash /tmp/r1_board_accept_0x4C.sh > "$Q/arm.log" 2>&1
echo "ARM_DONE rc=$?"
grep -E "PASS|FAIL|first_success|latency" "$Q/arm.log" | tail -25 | sed 's/^/  ARM /'

#---- 4) c->d x3 --------------------------------------------------------------
for tag in c1 c2 c3; do
  bash /tmp/f2_disc6_0x45.sh cd 0 "$tag" > "$Q/cd_$tag.log" 2>&1
  echo "CD_$tag rc=$? :: $(grep -E 'DISC6_END|summary|OK=' "$Q/cd_$tag.log" | tail -2 | tr '\n' ' ')"
done
snap
echo "QUEUE_END W97=$(reg 0x1A4) carrier=$(reg 0x08) dir=$Q"
