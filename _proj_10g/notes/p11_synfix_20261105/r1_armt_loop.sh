#!/bin/bash
# r1_armt_loop.sh [N] [maxbytes] [poke_ms] -- repeat the ARM T recipe N times (2026-11-28).
#
#   Each iteration: 8 raw SYNs fill the half-open table -> probe real TCP connections every
#   ~0.1 s until one succeeds.  A probe that CONNECTS but receives 0 bytes for 2 s is the
#   residual "zero-byte" event recorded once in the 0x40 acceptance run (ARM T first probe).
#
#   Zero-byte detection = `SINK_CONN 0 STALL` (poll 1000 ms x stall-n 2, got=0).
#   poke_ms = 0 keeps the original semantics; >0 enables the sink's P11 diag poke.
#   Environment counters (W71..W74 switch-gate, W52 estab) are sampled around each event.
#
#   usage: bash r1_armt_loop.sh [N=20] [maxbytes=1048576] [poke_ms=0]
set -u
T=/home/a/xdma_test/dma_ip_drivers-patched/XDMA/linux-kernel/tools
B=/tmp/p7b_biz
N=${1:-20}
MB=${2:-1048576}
POKE=${3:-0}
STAMP=$(date +%Y%m%d_%H%M%S)
OUT=/home/a/p11_bench/armt_loop_$STAMP
mkdir -p "$OUT"
reg(){ $T/reg_rw /dev/xdma0_user "$1" w 2>/dev/null | tail -1 | sed 's/.*: *//'; }
snap(){ $T/reg_rw /dev/xdma0_user 0x18 w 1 >/dev/null 2>&1; sleep 0.05; }
u32(){ printf '%u' "$(( $1 & 0xffffffff ))"; }

echo "=== ARMT_LOOP_BEGIN $STAMP N=$N maxbytes=$MB poke_ms=$POKE dir=$OUT"
EV=0
for it in $(seq 1 "$N"); do
  BASE=$((50000 + it*10))
  snap
  W6A=$(u32 $(reg 0x38)); W7A=$(u32 $(reg 0x3C)); W52A=$(u32 $(reg 0xF0))
  W71A=$(u32 $(reg 0x11C)); W73A=$(u32 $(reg 0x124)); W74A=$(u32 $(reg 0x128))
  bash /tmp/raw_probe_table.sh 8 "$BASE" > "$OUT/fill_$it.txt" 2>&1
  snap; W6B=$(u32 $(reg 0x38)); W7B=$(u32 $(reg 0x3C)); W52B=$(u32 $(reg 0xF0))
  echo "IT$it FILL dW6=$((W6B-W6A)) dW7=$((W7B-W7A)) estab=$((W52B & 0xFFFF))"
  T0=$(date +%s.%N)
  RES="none"; LAT=""
  for i in $(seq 1 60); do
    ip netns exec nsa timeout 20 "$B/p7b_tcp_sink" --host 192.168.100.2 --port 8080 \
       --conns 1 --maxbytes "$MB" --seconds 10 --poll-ms 1000 --stall-n 2 \
       --abort-rst --check lane8 --no-pin --poke-ms "$POKE" > "$OUT/probe_${it}_$i.txt" 2>&1
    if grep -q "SINK_CONN 0 OK" "$OUT/probe_${it}_$i.txt"; then
      RES=OK
      LAT=$(awk -v a="$T0" -v b="$(date +%s.%N)" 'BEGIN{printf "%.2f", b-a}')
      break
    fi
    if grep -q "SINK_CONN 0 STALL" "$OUT/probe_${it}_$i.txt"; then
      RES=STALL0; EV=$((EV+1))
      LAT=$(awk -v a="$T0" -v b="$(date +%s.%N)" 'BEGIN{printf "%.2f", b-a}')
      snap
      W71B=$(u32 $(reg 0x11C)); W73B=$(u32 $(reg 0x124)); W74B=$(u32 $(reg 0x128)); W52C=$(u32 $(reg 0xF0))
      echo "IT$it EVENT STALL probe=$i at=${LAT}s dW71=$((W71B-W71A)) dW73=$((W73B-W73A)) dW74=$((W74B-W74A)) estab_after=$((W52C & 0xFFFF))"
      cp "$OUT/probe_${it}_$i.txt" "$OUT/EVENT_${it}_$i.txt"
      break
    fi
    if grep -q "SINK_CONN 0 FAIL_CONNECT" "$OUT/probe_${it}_$i.txt"; then
      continue
    fi
    RES=OTHER; EV=$((EV+1))
    echo "IT$it OTHER probe=$i: $(grep -m1 'SINK_CONN 0' "$OUT/probe_${it}_$i.txt")"
    cp "$OUT/probe_${it}_$i.txt" "$OUT/EVENT_${it}_$i.txt"
    break
  done
  echo "IT$it RESULT=$RES latency=${LAT:-none}"
done
echo "=== ARMT_LOOP_END events=$EV dir=$OUT ==="
