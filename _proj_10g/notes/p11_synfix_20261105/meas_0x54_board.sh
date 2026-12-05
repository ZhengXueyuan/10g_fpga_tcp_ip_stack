#!/bin/bash
# meas_0x4D_board.sh -- 0x54 (R2-prime sender-side span gate build) TX-ring-alias instrument readout.
#   Runs ON THE PEER. Board must already be burned to 0x54.
#   W57..W60 semantics IN THIS BUILD (measurement override; NOT 0x4C semantics):
#     W57 = span_max      max(ring_delta) @ ring_start
#     W58 = whi_skip      (upd_wr_data && retx_active) count
#     W59 = ringovf       ring_eval && ring_ovf rising-edge count
#     W60 = inflight_max  max(win_inflight) @ start_data
#     W55 = stat_retx (unchanged) / W97 = CDC health (unchanged)
#   Sections: IDLE (reset witness) -> optional soak ($3=soak) -> N stress runs.
#   usage: bash meas_0x4D_board.sh [N=12] [rcvbuf=1048576] [mode=hits|soak] [soak_MB=12884901888]
set -u
T=/home/a/xdma_test/dma_ip_drivers-patched/XDMA/linux-kernel/tools
B=/tmp/p7b_biz
N=${1:-12}; RB=${2:-1048576}; MODE=${3:-hits}; SMG=${4:-12884901888}
STAMP=$(date +%Y%m%d_%H%M%S); OUT=/home/a/p11_bench/meas0x4D_$STAMP; mkdir -p "$OUT"
reg(){ $T/reg_rw /dev/xdma0_user "$1" w 2>/dev/null | tail -1 | sed 's/.*: *//'; }
# Trigger (0x18<-1) and POLL done (0x1c bit1). The first version of this script
# forgot the trigger in rdall() and read an untriggered all-zero page (2026-12-01).
snap(){ $T/reg_rw /dev/xdma0_user 0x18 w 0x1 >/dev/null 2>&1
  local s=""
  for i in $(seq 1 400); do s=$(reg 0x1c); [ -n "$s" ] || continue
      [ $(( s & 2 )) -ne 0 ] && break; sleep 0.002; done
  [ -n "$s" ] && [ $(( s & 2 )) -ne 0 ] || echo "SNAP_DONE_FAIL s=$s"; }
rdall(){ snap; echo "gen=$(( ($(reg 0x1c) >> 16) & 0xffff )) W55=$(reg 0xFC) W57=$(reg 0x104) W58=$(reg 0x108) W59=$(reg 0x10C) W60=$(reg 0x110) W97=$(reg 0x1A4)"; }
echo "=== MEAS_BEGIN $STAMP BID=$(reg 0x04) N=$N RB=$RB MODE=$MODE dir=$OUT"
echo "IDLE $(rdall)"

if [ "$MODE" = "soak" ]; then
  ip netns exec nsa timeout 200 "$B/p7b_tcp_sink_multi" --host 192.168.100.2 --port 8080 \
     --conns 8 --maxbytes "$SMG" --seconds 200 --poll-ms 1000 --stall-n 2 --check lane8 \
     > "$OUT/soak.log" 2>&1
  echo "SOAK_SUM $(grep MULTI_SUM "$OUT/soak.log" | tail -1)"
  echo "POST_SOAK $(rdall)"
fi

HITS=0
for k in $(seq 1 "$N"); do
  ip netns exec nsa timeout 40 "$B/p7b_bad_dump" --send-bytes 16777216 --maxbytes 134217728 \
      --rcvbuf "$RB" --win-down 200000 --win-up 200000 > "$OUT/r_$k.txt" 2>&1
  hit=$(grep -c "BADDMP at" "$OUT/r_$k.txt")
  [ "$hit" != "0" ] && HITS=$((HITS+1))
  echo "RUN k=$k hit=$hit $(rdall) $(grep BADDMP_END "$OUT/r_$k.txt")"
  grep -E "BADDMP at|BADDMP_DOWN|BADDMP_UP" "$OUT/r_$k.txt" | sed 's/^/  /'
done
echo "=== MEAS_END hits=$HITS/$N dir=$OUT $(date +%Y%m%d_%H%M%S)"
