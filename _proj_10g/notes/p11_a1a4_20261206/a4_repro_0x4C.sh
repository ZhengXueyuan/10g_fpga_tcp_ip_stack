#!/bin/bash
# a4_repro_0x4C.sh -- A4 slow-basin reproduction attempt on 0x4C (2026-12-06)
#
# Recipe = G1 from p9_slowbasin_gc_20261017/tools/arm_basin.sh:
#   2 sinks / stagger 0.4 s / rcvbuf 2920 / 6 conns each / seconds 120 /
#   maxbytes 50,000,000 / poll-ms 1000 / stall-n 3 / check lane8.
# Each attempt starts from a FRESH JTAG burn of 0x4C (the state is
# session-level; OPEN_ITEMS 0-55 says only a re-burn clears it).
#
# Per attempt: burn -> identity gate -> G1 run -> fetch both sink logs.
# Reproduction signature (from A32 / 0-55): sink2 conn0 = 0 bytes and/or
# connections locked at ~1.55 Mbps crawl after the 0.4 s alignment.
# A run with no such signature is registered as "not reproduced on 0x4C",
# NOT as "falsified" (the guide's wording).
#
# usage: PEER_PW=... bash a4_repro_0x4C.sh [N=10]
set -u
ROOT=/d/repo/XCKU5PMini/udp_hls_10g
OUT=$ROOT/_proj_10g/notes/p11_a1a4_20261206/a4_repro_$(date +%Y%m%d_%H%M%S)
mkdir -p "$OUT"
N=${1:-10}
PY=/c/Users/zhxue/anaconda3/python.exe
# peer_ssh.py MUST be addressed with a WINDOWS path: a /d/... argument is parsed
# by the Windows Python as D:\d\... (the 2026-12-06 A4 attempt-1 failure).
ROOTW=D:/repo/XCKU5PMini/udp_hls_10g
SSH="$PY $ROOTW/tools/peer_ssh.py"
BURN=$ROOT/_proj_10g/notes/p11_synfix_20261105/burn_0x4C_board.sh
export MSYS_NO_PATHCONV=1 PYTHONIOENCODING=utf-8
[ -n "${PEER_PW:-}" ] || { echo "FATAL: PEER_PW required"; exit 3; }
[ -f "$BURN" ] || { echo "FATAL: missing $BURN"; exit 3; }
echo "=== A4_REPRO_BEGIN $(date) N=$N dir=$OUT"

for i in $(seq 1 "$N"); do
  echo "--- attempt $i: fresh burn of 0x4C ---"
  PEER_PW="$PEER_PW" bash "$BURN" > "$OUT/burn_$i.log" 2>&1
  brc=$?
  bok=$(grep -c '^BURN_OK' "$OUT/burn_$i.log" || true)
  echo "ATTEMPT $i BURN rc=$brc BURN_OK=$bok"
  if [ "$brc" -ne 0 ] || [ "$bok" -eq 0 ]; then
    echo "ATTEMPT $i BURN_FAIL -- retry once after 20 s"
    sleep 20
    PEER_PW="$PEER_PW" bash "$BURN" > "$OUT/burn_${i}_retry.log" 2>&1
    brc=$?
    bok=$(grep -c '^BURN_OK' "$OUT/burn_${i}_retry.log" || true)
    echo "ATTEMPT $i BURN_RETRY rc=$brc BURN_OK=$bok"
    if [ "$brc" -ne 0 ] || [ "$bok" -eq 0 ]; then
      echo "ATTEMPT $i ABORT"
      break
    fi
  fi

  echo "--- attempt $i: G1 run (2 sinks, stagger 0.4, rcvbuf 2920) ---"
  PEER_PW="$PEER_PW" $SSH --timeout 400 --sudo \
    "ip netns exec nsa env SINK_BIN=/tmp/p7b_biz/p7b_tcp_sink NW=98 EXPECT_BID=0x4C SINK_EXTRA='--poll-ms 1000 --stall-n 3' RING_C=32 RING_W=2 bash /tmp/p7b_biz/arm_basin.sh G1_$i 2 0.4 2920 6 120 50000000" \
    > "$OUT/G1_$i.log" 2>&1
  rrc=$?
  PEER_PW="$PEER_PW" $SSH --sudo "cat /tmp/basin_G1_${i}_sink1.txt /tmp/basin_G1_${i}_sink2.txt" > "$OUT/sink_$i.txt" 2>&1
  echo "ATTEMPT $i RUN rc=$rrc log=$OUT/G1_$i.log"
  grep -E '^SINK_(CONN|SUM|CHECK|LIMITS|OPTS)' "$OUT/sink_$i.txt" | sed 's/^/  /'
  echo "  EVENT_SCAN: $(grep -cE 'SINK_CONN.*(STALL|ERR)|first_mismatch=[0-9]|FAIL_CONNECT' "$OUT/sink_$i.txt" || true) non-clean line(s)"
done
echo "=== A4_REPRO_END $(date) dir=$OUT"
