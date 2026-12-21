#!/bin/bash
# a13_climb_8.sh -- A13 Round-1-like arm: 8 x rcvbuf 2920 x 5 MB, lane8, pcap -s 96.
set -u
B=/tmp/p7b_biz
D=/home/a/p11_bench/a13climb8_$(date +%Y%m%d_%H%M%S)
mkdir -p "$D"
echo "=== A13CLIMB8 BEGIN $(date) dir=$D ==="
NW=98 EXPECT_BID=0x00000073 UNIMPL_ADDR=0x1B8 bash $B/p7b_snap.sh id > "$D/id.txt" 2>&1; IDRC=$?; tail -2 "$D/id.txt"; echo "ID_RC=$IDRC"; [ "$IDRC" -eq 0 ] || { echo "ID_FAIL_ABORT"; exit 4; }
ip netns exec nsa tcpdump -i enp1s0f1np1 -s 96 -w "$D/a.pcap" "tcp port 8080" > "$D/tcpdump.log" 2>&1 &
TP=$!
sleep 1
ip netns exec nsa timeout 220 $B/p7b_tcp_sink_multi --host 192.168.100.2 --port 8080 \
  --conns 8 --maxbytes 5000000 --rcvbuf 2920 --seconds 90 --poll-ms 1000 --stall-n 3 --check lane8 \
  > "$D/sink.log" 2>&1
echo "SINK_RC=$?"
sleep 2
kill -INT $TP; wait $TP 2>/dev/null
grep -E "MULTI_SUM" "$D/sink.log"
grep -E "MULTI_CONN" "$D/sink.log" | head -8
tail -2 "$D/tcpdump.log"
python3 $B/a13_climb.py "$D/a.pcap" > "$D/climb.txt" 2>&1
grep -E "^conn|step_hist" "$D/climb.txt"
grep -E "ev0[0-9]" "$D/climb.txt" | head -40
echo "=== A13CLIMB8 END $(date) dir=$D ==="
