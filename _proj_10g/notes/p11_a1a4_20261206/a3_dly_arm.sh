#!/bin/bash
# a3_dly_arm.sh -- A3 419us DLY fine scan: ONE arm = fresh 0x4C JTAG burn + identity gate +
#   one serial-6-conn sink run with --reconnect-delay-us DLY.
#   Recipe/criteria = A3_DLY_SCAN_DESIGN_20261207.md (incl. the 2026-12-07 22:57 protocol
#   revision: the sink only had integer ms, so a --reconnect-delay-us knob was added).
#   usage: PEER_PW=<pw> bash a3_dly_arm.sh <DLY_US> <TAG>
set -u
DLY=${1:?DLY_US}
TAG=${2:?TAG}
OUT=/d/repo/XCKU5PMini/udp_hls_10g/_proj_10g/notes/p11_a1a4_20261206/A3_DLY_20261207
mkdir -p "$OUT"
export MSYS_NO_PATHCONV=1 PYTHONIOENCODING=utf-8
PY=/c/Users/zhxue/anaconda3/python.exe
SSH="$PY D:/repo/XCKU5PMini/udp_hls_10g/tools/peer_ssh.py"
BURN=/d/repo/XCKU5PMini/udp_hls_10g/_proj_10g/notes/p11_synfix_20261105/burn_0x4C_board.sh
[ -n "${PEER_PW:-}" ] || { echo "FATAL: PEER_PW required"; exit 3; }
[ -f "$OUT/arms.tsv" ] || printf 'tag\tdly_us\tbad_conns\tmismatch_bytes\tfail_conns\tagg_Mbps\trun_rc\n' > "$OUT/arms.tsv"

echo "=== A3_DLY_ARM_BEGIN tag=$TAG dly_us=$DLY $(date) ==="

# --- 1) fresh burn 0x4C (each arm gets a fresh burn per pre-registration) ---
BURNLOG=$OUT/burn_${TAG}.log
bash "$BURN" > "$BURNLOG" 2>&1
BRC=$?
grep -E "^BURN_OK" "$BURNLOG" | tail -1
if [ "$BRC" -ne 0 ] || ! grep -q "^BURN_OK" "$BURNLOG"; then
  echo "ARM_${TAG} BURN_FAIL rc=$BRC => void"; tail -8 "$BURNLOG"; exit 4
fi

# --- 2) in-arm identity witness (same log dir as the run) ---
$SSH --sudo "NW=98 EXPECT_BID=0x0000004C UNIMPL_ADDR=0x1B8 bash /tmp/p7b_biz/p7b_snap.sh id" \
  > "$OUT/id_${TAG}.log" 2>&1
grep -aE "ID_OK|BID|MAGIC|UNIMPL" "$OUT/id_${TAG}.log" | head -6
if ! grep -q "ID_OK" "$OUT/id_${TAG}.log"; then
  echo "ARM_${TAG} ID_FAIL => void"; tail -6 "$OUT/id_${TAG}.log"; exit 5
fi

# --- 3) the run: serial 6 conns x 5 MB, rcvbuf 2920, lane8 check, DLY us ---
RUNLOG=$OUT/arm_${TAG}.log
$SSH --sudo "ip netns exec nsa timeout 200 /tmp/p7b_biz/p7b_tcp_sink --host 192.168.100.2 --port 8080 --conns 6 --maxbytes 5000000 --rcvbuf 2920 --check lane8 --poll-ms 1000 --stall-n 3 --reconnect-delay-us $DLY" \
  > "$RUNLOG" 2>&1
RRC=$?
grep -a "SINK_OPTS" "$RUNLOG" | tail -1
SUM=$(grep -a "SINK_SUM" "$RUNLOG" | tail -1)
echo "$SUM"
echo "RUN_RC=$RRC"
grep -a "SINK_CONN" "$RUNLOG" | sed 's/^/  /'

if [ -z "$SUM" ]; then
  echo "ARM_${TAG} NO_SINK_SUM => void"; tail -10 "$RUNLOG"; exit 6
fi
BAD=$(echo "$SUM" | grep -oE "bad_conns=[0-9]+" | cut -d= -f2)
MB=$(echo "$SUM" | grep -oE "mismatch_bytes=[0-9]+" | cut -d= -f2)
FAILC=$(echo "$SUM" | grep -oE "fail_conns=[0-9]+" | cut -d= -f2)
AGG=$(echo "$SUM" | grep -oE "agg_Mbps=[0-9.]+" | cut -d= -f2)
printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$TAG" "$DLY" "$BAD" "$MB" "$FAILC" "$AGG" "$RRC" >> "$OUT/arms.tsv"
echo "=== A3_DLY_ARM_END tag=$TAG dly_us=$DLY bad=$BAD mism_bytes=$MB fail=$FAILC agg=$AGG rc=$RRC $(date) ==="
