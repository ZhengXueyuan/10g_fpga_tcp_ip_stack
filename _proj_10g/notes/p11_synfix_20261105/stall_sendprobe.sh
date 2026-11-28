#!/bin/bash
# stall_sendprobe.sh [N=100] [send_bytes=4096] -- does a stalled connection's TCB accept data?
#   Each of the 8 connections sends send_bytes right after connect (multi sink
#   --send-conns 8).  For a stalled connection (status=2, got=0):
#     sent==send_bytes && unsent==0  => fast path ACKed the data (TCB exists & ESTAB)
#     unsent>0 / retransmissions     => data dropped (TCB missing or not ESTAB)
#   usage: bash stall_sendprobe.sh [N] [send_bytes]
set -u
B=/tmp/p7b_biz
N=${1:-100}
SB=${2:-4096}
STAMP=$(date +%Y%m%d_%H%M%S)
OUT=/home/a/p11_bench/stallsend_$STAMP
mkdir -p "$OUT"
echo "=== STALLSEND_BEGIN $STAMP N=$N send_bytes=$SB dir=$OUT"
for r in $(seq 1 "$N"); do
  ip netns exec nsa timeout 30 "$B/p7b_tcp_sink_multi" --host 192.168.100.2 --port 8080 \
     --conns 8 --maxbytes 16777216 --seconds 20 --poll-ms 1000 --stall-n 2 --check lane8 \
     --send-conns 8 --send-bytes "$SB" > "$OUT/m_$r.txt" 2>&1
  ST=$(grep -c "status=2" "$OUT/m_$r.txt")
  echo "R$r stall=$ST"
  if [ "$ST" != "0" ]; then
    echo "R$r DETAIL"
    grep "status=2" "$OUT/m_$r.txt" | sed 's/^/  /'
  fi
done
echo "=== STALLSEND_END dir=$OUT ==="
