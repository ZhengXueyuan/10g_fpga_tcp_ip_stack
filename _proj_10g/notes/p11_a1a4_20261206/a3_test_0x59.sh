#!/bin/bash
# a3_test_0x59.sh -- A3 pre-registered board test on 0x59 (product 0x4C + F7).
#   Runs ON THE PEER as root; board must already be burned to 0x59.
#   Criteria (A3_FINDINGS §2e-3 / A3_FIX_F7_DESIGN §5):
#     P (primary) : SINK_SUM bad_conns==0 && fail_conns==0 on EVERY attempt
#     C1          : every session's segment(s) at seq=ISS+1 start with 7f0b02e5
#     sessions    : == conns (6)  [hard]
#   attempts = 3 x serial 6 conns x 50 MB (0 ms reconnect) with full pcap.
#   Also a functional sanity soak (8 conns x 12 GiB) + bad_dump-style note.
#   usage: PEER_PW=... python tools/peer_ssh.py --sudo 'bash /tmp/a3_test_0x59.sh'
set -u
B=/tmp/p7b_biz
OUT=/home/a/p11_bench/a3_0x59_$(date +%Y%m%d_%H%M%S)
mkdir -p "$OUT"
T=/home/a/xdma_test/dma_ip_drivers-patched/XDMA/linux-kernel/tools
ID() { NW=98 EXPECT_BID=0x00000059 UNIMPL_ADDR=0x1B8 bash $B/p7b_snap.sh id; }
echo "=== A3_TEST_0x59_BEGIN $(date) dir=$OUT ==="
echo "--- identity ---"; ID; echo "ID_RC=$?"
echo -n "BID_0x04="; $T/reg_rw /dev/xdma0_user 0x04 w 2>/dev/null | tail -1 | sed 's/.*: *//'
echo -n "SCRATCH_0x08="; $T/reg_rw /dev/xdma0_user 0x08 w 2>/dev/null | tail -1 | sed 's/.*: *//'
echo -n "CARRIER_NSA="; ip netns exec nsa cat /sys/class/net/enp1s0f1np1/carrier 2>&1

FAILS=0
for i in 1 2 3; do
  echo "--- attempt $i: serial 6 conns x 50 MB, 0 ms reconnect ---"
  ip netns exec nsa env SINK_BIN=$B/p7b_tcp_sink NW=98 EXPECT_BID=0x00000059 \
    KW='52 73' KW2='52 73' SINK_EXTRA='--poll-ms 1000 --stall-n 3' \
    RING_C=64 RING_W=1 RUN_TIMEOUT=200 \
    bash $B/arm_basin.sh A3V$i 1 0 2920 6 120 50000000 > "$OUT/a3v$i.log" 2>&1
  echo "ARM_RC=$?"
  cp /tmp/basin_A3V${i}_ctl.pcap "$OUT/a3v$i.pcap" 2>/dev/null
  cp /tmp/basin_A3V${i}_sink1.txt "$OUT/a3v$i.sink.txt" 2>/dev/null
  cp /tmp/basin_A3V${i}_snap.log "$OUT/a3v$i.snap.log" 2>/dev/null
  python3 /tmp/a3verdict.py "$OUT/a3v$i.pcap" "$OUT/a3v$i.sink.txt" 6 | tee "$OUT/a3v$i.verdict.txt"
  rc=${PIPESTATUS[0]}
  [ "$rc" -eq 0 ] || { echo "ATTEMPT_$i VERDICT_FAIL"; FAILS=$((FAILS+1)); }
done

echo "--- functional sanity soak: 8 conns x 12 GiB (F7 must not eat good frames) ---"
ip netns exec nsa timeout 400 $B/p7b_tcp_sink_multi --host 192.168.100.2 --port 8080 \
   --conns 8 --maxbytes 12884901888 --seconds 300 --poll-ms 1000 --stall-n 2 --check lane8 \
   > "$OUT/soak.log" 2>&1
echo "SOAK_RC=$?"
grep -E '^MULTI_(LIMITS|SUM)' "$OUT/soak.log"
grep -E '^MULTI_CONN' "$OUT/soak.log" | sed 's/^/  /'

echo "=== A3_TEST_0x59_END attempts_failed=$FAILS $(date) dir=$OUT ==="
[ "$FAILS" -eq 0 ] && echo "A3_0x59_ATTEMPTS_ALL_PASS"
