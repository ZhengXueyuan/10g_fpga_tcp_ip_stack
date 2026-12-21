#!/bin/bash
# a13_climb_run.sh -- A13-climb round (runs ON THE PEER as root; board = fresh 0x5C).
#   Design: A13_CLIMB_DESIGN_20261219.md.  Arm: N=2 x rcvbuf 2920 x 5 MB, lane8.
#   tcpdump snaplen 96 (headers) -> a13_climb.py (new-max-excess step shape).
set -u
B=/tmp/p7b_biz
D=/home/a/p11_bench/a13climb_$(date +%Y%m%d_%H%M%S)
mkdir -p "$D"
echo "=== A13CLIMB_BEGIN $(date) dir=$D ==="
NW=98 EXPECT_BID=0x0000005C UNIMPL_ADDR=0x1B8 bash $B/p7b_snap.sh id > "$D/id.txt" 2>&1; IDRC=$?; cat "$D/id.txt"; echo "ID_RC=$IDRC"; [ "$IDRC" -eq 0 ] || { echo "ID_FAIL_ABORT"; exit 4; }
echo -n "CARRIER_P1="; ip netns exec nsa cat /sys/class/net/enp1s0f1np1/carrier
ip netns exec nsa tcpdump -i enp1s0f1np1 -s 96 -w "$D/a.pcap" "tcp port 8080" > "$D/tcpdump.log" 2>&1 &
TP=$!
sleep 1
ip netns exec nsa timeout 220 $B/p7b_tcp_sink_multi --host 192.168.100.2 --port 8080 \
  --conns 2 --maxbytes 5000000 --rcvbuf 2920 --seconds 120 --poll-ms 1000 --stall-n 2 --check lane8 \
  > "$D/sink.log" 2>&1
echo "SINK_RC=$?"
sleep 2
kill -INT $TP; wait $TP; echo "TD_RC=$?"; tail -2 "$D/tcpdump.log"
grep -E "MULTI_LIMITS|MULTI_SUM" "$D/sink.log"
grep -E "MULTI_CONN" "$D/sink.log" | head -4
python3 $B/a13_climb.py "$D/a.pcap" > "$D/climb.txt" 2>&1; echo "CLIMB_RC=$?"
cat "$D/climb.txt"
ls -la "$D/a.pcap"
echo "=== A13CLIMB_END $(date) dir=$D ==="
