#!/bin/bash
# a1_meas_run.sh -- A1 TXRING-ALIAS measurement round (runs ON THE PEER as root; board = 0x5E).
#   Design = A1_MEAS_DESIGN_20261208.md (0x5F revision). Snapshot semantics:
#   W55=stat_retx, W56=snd_una, W57=retx_hi, W58=retx_active, W59=snd_nxt, W60=snd_wnd.
#   Phase A: press N=3x12GiB (enter basin) -> 1x2920 Python receiver + 1 s sampling.
#   Phase B (transient control): 2x2920 Python receiver + sampling, no press.
set -u
B=/tmp/p7b_biz
D=/home/a/p11_bench/a1meas_$(date +%Y%m%d_%H%M%S)
mkdir -p "$D"
ID(){ NW=98 EXPECT_BID=0x0000005F UNIMPL_ADDR=0x1B8 bash $B/p7b_snap.sh id; }
SNAP(){ NW=98 EXPECT_BID=0x0000005F UNIMPL_ADDR=0x1B8 bash $B/p7b_snap.sh full "$1" > "$D/snap_$1.log" 2>&1; }
SAMPLE(){ local tag=$1 n=$2; for i in $(seq 1 "$n"); do echo "SAMPLE $tag $i ts=$(date +%s.%N)" >> "$D/samples.txt"; SNAP "${tag}_$i"; sleep 0.5; done; }
echo "=== A1MEAS_BEGIN $(date) dir=$D ==="
ID; echo "ID_RC=$?"
SNAP pre
# ---------------- Phase A: basin + single-conn small-window probe ----------------
echo "--- press N=3 x 12 GiB ---"
ip netns exec nsa timeout 200 $B/p7b_tcp_sink_multi --host 192.168.100.2 --port 8080 \
  --conns 3 --maxbytes 12884901888 --seconds 120 --poll-ms 1000 --stall-n 2 --check lane8 \
  > "$D/press.log" 2>&1
echo "PRESS_RC=$?"; grep -a "MULTI_SUM" "$D/press.log" | tail -1
ip netns exec nsa tcpdump -i enp1s0f1np1 -s 0 -w "$D/a.pcap" "tcp port 8080" > "$D/tcpdump.log" 2>&1 & TP=$!
sleep 1
( ip netns exec nsa python3 $B/a13_pyrecv.py 1 2920 > "$D/recvA.log" 2>&1 ) & RP=$!
SAMPLE A 70
wait $RP; echo "RECV_A_DONE"; tail -2 "$D/recvA.log"
sleep 1; kill -INT $TP; wait $TP; echo "TD_RC=$?"; tail -2 "$D/tcpdump.log"
# ---------------- Phase B: transient N=2 x 2920 ----------------
( ip netns exec nsa python3 $B/a13_pyrecv.py 2 2920 > "$D/recvB.log" 2>&1 ) & RP=$!
SAMPLE B 40
wait $RP; echo "RECV_B_DONE"; tail -3 "$D/recvB.log"
echo "=== A1MEAS_END $(date) dir=$D ==="
