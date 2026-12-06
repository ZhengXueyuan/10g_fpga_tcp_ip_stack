#!/bin/bash
# a3_test_0x5D.sh -- A3-F7-v2 board test on 0x5D (0x5C RTL + Explore strategy).
#   Runs ON THE PEER as root; board must already be burned to 0x5D.
#   Criteria (A3_FIX_F7_V2_DESIGN_20261206.md section 5):
#     P (primary) : SINK_SUM bad_conns==0 && fail_conns==0 on EVERY attempt
#     C1          : every session's segment(s) at seq=ISS+1 start with 7f0b02e5
#     sessions    : == conns (6)  [hard]
#     W97 PRE     : W97[2]==0 (event-CDC drop sticky) and W97[3]==0 (close drop)
#                   after every attempt -- the epoch fail-safe's precondition witness
#   attempts = 3 x serial 6 conns x 50 MB (0 ms reconnect) with full pcap.
#   Also a functional sanity soak (8 conns x 12 GiB).
#   usage: PEER_PW=... python tools/peer_ssh.py --sudo 'bash /tmp/a3_test_0x5D.sh'
set -u
B=/tmp/p7b_biz
OUT=/home/a/p11_bench/a3_0x5D_$(date +%Y%m%d_%H%M%S)
mkdir -p "$OUT"
T=/home/a/xdma_test/dma_ip_drivers-patched/XDMA/linux-kernel/tools
ID() { NW=98 EXPECT_BID=0x0000005D UNIMPL_ADDR=0x1B8 bash $B/p7b_snap.sh id; }
echo "=== A3_TEST_0x5D_BEGIN $(date) dir=$OUT ==="
echo "--- identity ---"; ID; echo "ID_RC=$?"
echo -n "BID_0x04="; $T/reg_rw /dev/xdma0_user 0x04 w 2>/dev/null | tail -1 | sed 's/.*: *//'
echo -n "SCRATCH_0x08="; $T/reg_rw /dev/xdma0_user 0x08 w 2>/dev/null | tail -1 | sed 's/.*: *//'
echo -n "CARRIER_NSA="; ip netns exec nsa cat /sys/class/net/enp1s0f1np1/carrier 2>&1

# --- W97 witness: full snapshot, extract the last hex field of the W97 line ---
#     bit2 = drop_ev_sticky (app event FIFO drop) ; bit3 = close drop
W97CHK() {
  local tag=$1
  NW=98 EXPECT_BID=0x0000005D UNIMPL_ADDR=0x1B8 bash $B/p7b_snap.sh full "$tag" > "$OUT/w97_${tag}.log" 2>&1
  local line val ev cl
  line=$(grep -aE '^W97' "$OUT/w97_${tag}.log" | tail -1)
  val=$(echo "$line" | grep -oE '0x[0-9a-fA-F]{8}$' | tail -1)
  if [ -z "$val" ]; then echo "W97_${tag} PARSE_FAIL line=[$line]"; return 2; fi
  ev=$(( (val & 4) != 0 ))
  cl=$(( (val & 8) != 0 ))
  echo "W97_${tag}=$val drop_ev=$ev drop_cl=$cl"
  [ "$ev" -eq 0 ] && [ "$cl" -eq 0 ]
}

FAILS=0; WFAILS=0
for i in 1 2 3; do
  echo "--- attempt $i: serial 6 conns x 50 MB, 0 ms reconnect ---"
  ip netns exec nsa env SINK_BIN=$B/p7b_tcp_sink NW=98 EXPECT_BID=0x0000005D \
    KW='52 73' KW2='52 73' SINK_EXTRA='--poll-ms 1000 --stall-n 3' \
    RING_C=64 RING_W=1 RUN_TIMEOUT=200 \
    bash $B/arm_basin.sh A3F$i 1 0 2920 6 120 50000000 > "$OUT/a3e$i.log" 2>&1
  echo "ARM_RC=$?"
  cp /tmp/basin_A3F${i}_ctl.pcap "$OUT/a3e$i.pcap" 2>/dev/null
  cp /tmp/basin_A3F${i}_sink1.txt "$OUT/a3e$i.sink.txt" 2>/dev/null
  cp /tmp/basin_A3F${i}_snap.log "$OUT/a3e$i.snap.log" 2>/dev/null
  python3 /tmp/a3verdict.py "$OUT/a3e$i.pcap" "$OUT/a3e$i.sink.txt" 6 | tee "$OUT/a3e$i.verdict.txt"
  rc=${PIPESTATUS[0]}
  [ "$rc" -eq 0 ] || { echo "ATTEMPT_$i VERDICT_FAIL"; FAILS=$((FAILS+1)); }
  # epoch precondition witness (after the traffic)
  W97CHK "post$i" || { echo "ATTEMPT_$i W97_PRECOND_FAIL"; WFAILS=$((WFAILS+1)); }
done

echo "--- functional sanity soak: 8 conns x 12 GiB (epoch must not eat good frames) ---"
ip netns exec nsa timeout 400 $B/p7b_tcp_sink_multi --host 192.168.100.2 --port 8080 \
   --conns 8 --maxbytes 12884901888 --seconds 300 --poll-ms 1000 --stall-n 2 --check lane8 \
   > "$OUT/soak.log" 2>&1
echo "SOAK_RC=$?"
grep -E '^MULTI_(LIMITS|SUM)' "$OUT/soak.log"
grep -E '^MULTI_CONN' "$OUT/soak.log" | sed 's/^/  /'

echo "=== A3_TEST_0x5D_END attempts_failed=$FAILS w97_failed=$WFAILS $(date) dir=$OUT ==="
[ "$FAILS" -eq 0 ] && echo "A3_0x5D_ATTEMPTS_ALL_PASS"
[ "$WFAILS" -eq 0 ] && echo "A3_0x5D_W97_PRECOND_OK"
