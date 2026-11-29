#!/bin/bash
# diag_selftest_0x43.sh -- positive controls for 0x43 DIAG_INST instruments.
set -u
T=/home/a/xdma_test/dma_ip_drivers-patched/XDMA/linux-kernel/tools
B=/tmp/p7b_biz
reg(){ $T/reg_rw /dev/xdma0_user "$1" w 2>/dev/null | tail -1 | sed 's/.*: *//'; }
snapw(){ $T/reg_rw /dev/xdma0_user 0x18 w 1 >/dev/null 2>&1; sleep 0.01; }
echo "=== DIAGSELFTEST43_BEGIN $(date +%Y%m%d_%H%M%S)"
echo "--- A. idle baseline ---"
snapw; echo "W54=$(reg 0x0F8) W56=$(reg 0x100) W57=$(reg 0x104) W58=$(reg 0x108) W59=$(reg 0x10C) W60=$(reg 0x110) W72=$(reg 0x140) W73=$(reg 0x144) W75=$(reg 0x14C)"
echo "--- B. single connection 16MB ---"
ip netns exec nsa timeout 20 "$B/p7b_tcp_sink" --host 192.168.100.2 --port 8080 \
   --conns 1 --maxbytes 16777216 --seconds 10 --poll-ms 500 --stall-n 2 \
   --check lane8 --no-pin > /tmp/diag43_c.txt 2>&1 &
P=$!
for i in $(seq 1 14); do
  T0=$(date +%s.%N); snapw
  echo "S$i $T0 W52=$(reg 0x0F0) W54=$(reg 0x0F8) W56=$(reg 0x100) W57=$(reg 0x104) W58=$(reg 0x108) W59=$(reg 0x10C) W60=$(reg 0x110) W71=$(reg 0x13C) W73=$(reg 0x144) W75=$(reg 0x14C)"
  sleep 0.02
done
wait $P 2>/dev/null
echo "--- C result ---"; grep -E "SINK_CONN|SINK_SUM" /tmp/diag43_c.txt | sed 's/ first_mismatch.*mism_bytes=/ mism=/'
echo "=== DIAGSELFTEST43_END ==="
