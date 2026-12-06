#!/bin/bash
# meas_0x57_board.sh -- R6 (BID 0x57) board criteria (2026-12-06).
#   Runs ON THE PEER as root.  Board must already be burned to 0x57.
#   Pre-registered criteria (guide 2026-12-06 / handoff 3k):
#     (a) identity: BID 0x57 / NW 98 / UNIMPL 0x1B8 / NFF=0
#     (b) soak: 8 conns x 12 GiB, check lane8 -> mism=0, 8/8, agg >= 8.5 Gbps
#         (negative control = 0x4D-M historical 1,961 mismatched bytes at cap 0xF000)
#     (c) bad_dump: >=12 runs at rcvbuf 1 MiB + >=12 at 128 KiB -> hits=0 each
#     (d) 300-round uplink endurance -> bad_rounds=0
#   ⚠️ W57..W60 in this PRODUCT build are retx_hi / retx_active / slow-* ovf
#      (NOT the 0x4D-M instrument semantics).  span_max needs
#      RTL_TXRING_MEAS_FIX_20261201.patch; it is NOT in this build and is
#      registered as deferred (do not read W57 as span_max here).
#   usage: bash meas_0x57_board.sh
set -u
T=/home/a/xdma_test/dma_ip_drivers-patched/XDMA/linux-kernel/tools
B=/tmp/p7b_biz
D=/dev/xdma0_user
STAMP=$(date +%Y%m%d_%H%M%S)
OUT=/home/a/p11_bench/meas0x57_$STAMP
mkdir -p "$OUT"
reg(){ $T/reg_rw $D "$1" w 2>/dev/null | tail -1 | sed 's/.*: *//'; }
snap(){ $T/reg_rw $D 0x18 w 0x1 >/dev/null 2>&1; sleep 0.03; }
echo "=== MEAS_0x57_BEGIN $STAMP dir=$OUT ==="

echo "--- identity ---"
NW=98 EXPECT_BID=0x57 UNIMPL_ADDR=0x1B8 bash $B/p7b_snap.sh id; echo "ID_RC=$?"
echo -n "BID_0x04="; reg 0x04
echo -n "SCRATCH_0x08="; reg 0x08
echo -n "CARRIER_NSA="; ip netns exec nsa cat /sys/class/net/enp1s0f1np1/carrier 2>&1
echo -n "CARRIER_NSB="; ip netns exec nsb cat /sys/class/net/enp1s0f0np0/carrier 2>&1

echo "--- (b) soak: 8 conns x 12 GiB, lane8 ---"
ip netns exec nsa timeout 400 "$B/p7b_tcp_sink_multi" --host 192.168.100.2 --port 8080 \
   --conns 8 --maxbytes 12884901888 --seconds 300 --poll-ms 1000 --stall-n 2 --check lane8 \
   > "$OUT/soak.log" 2>&1
echo "SOAK_RC=$?"
grep -E '^MULTI_(LIMITS|SUM)' "$OUT/soak.log"
grep -E '^MULTI_CONN' "$OUT/soak.log" | sed 's/^/  /'

echo "--- (c1) bad_dump x12 rcvbuf=1MiB ---"
HITS1=0
for k in $(seq 1 12); do
  ip netns exec nsa timeout 40 "$B/p7b_bad_dump" --send-bytes 16777216 --maxbytes 134217728 \
     --rcvbuf 1048576 --win-down 200000 --win-up 200000 > "$OUT/bd_1M_$k.txt" 2>&1
  hit=$(grep -c 'BADDMP at' "$OUT/bd_1M_$k.txt")
  HITS1=$((HITS1+hit))
  echo "  BD1M k=$k hit=$hit $(grep 'BADDMP_END' "$OUT/bd_1M_$k.txt")"
done
echo "BAD_DUMP_SUM rcvbuf=1048576 hits=$HITS1/12"

echo "--- (c2) bad_dump x12 rcvbuf=128KiB ---"
HITS2=0
for k in $(seq 1 12); do
  ip netns exec nsa timeout 40 "$B/p7b_bad_dump" --send-bytes 16777216 --maxbytes 134217728 \
     --rcvbuf 131072 --win-down 200000 --win-up 200000 > "$OUT/bd_128K_$k.txt" 2>&1
  hit=$(grep -c 'BADDMP at' "$OUT/bd_128K_$k.txt")
  HITS2=$((HITS2+hit))
  echo "  BD128K k=$k hit=$hit $(grep 'BADDMP_END' "$OUT/bd_128K_$k.txt")"
done
echo "BAD_DUMP_SUM rcvbuf=131072 hits=$HITS2/12"

echo "--- (d) 300-round uplink endurance ---"
bash /tmp/sx_up_loop_0x4B.sh 300 > "$OUT/up300.log" 2>&1
echo "UP300_RC=$?"
tail -3 "$OUT/up300.log"
grep -E '^UP_LOOP_(BEGIN|END)' "$OUT/up300.log"

echo "--- final product-semantics words (W55 retx / W57 retx_hi / W58 active / W97) ---"
snap
echo "W55=$(reg 0xFC) W57=$(reg 0x104) W58=$(reg 0x108) W97=$(reg 0x1A4)"
echo "--- state ---"
echo -n "SCRATCH_0x08="; reg 0x08
echo -n "CARRIER_NSA="; ip netns exec nsa cat /sys/class/net/enp1s0f1np1/carrier 2>&1
echo "=== MEAS_0x57_END $STAMP dir=$OUT ==="
