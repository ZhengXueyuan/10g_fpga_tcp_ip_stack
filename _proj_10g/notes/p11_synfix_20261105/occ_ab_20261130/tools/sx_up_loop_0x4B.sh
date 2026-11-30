#!/bin/bash
set -u
T=/home/a/xdma_test/dma_ip_drivers-patched/XDMA/linux-kernel/tools
B=/tmp/p7b_biz
N=${1:-300}
reg(){ $T/reg_rw /dev/xdma0_user "$1" w 2>/dev/null | tail -1 | sed 's/.*: *//'; }
snap(){ $T/reg_rw /dev/xdma0_user 0x18 w 1 >/dev/null 2>&1; sleep 0.03; }
echo "=== UP_LOOP_BEGIN $(date +%Y%m%d_%H%M%S) N=$N"
BAD=0
for r in $(seq 1 "$N"); do
  ip netns exec nsa timeout 30 "$B/p7b_tcp_sink_multi" --host 192.168.100.2 --port 8080 \
     --conns 8 --maxbytes 134217728 --seconds 20 --poll-ms 1000 --stall-n 2 --check lane8 \
     --send-conns 8 --send-bytes 16777216 > /tmp/up_r_$r.txt 2>&1
  okc=0; bad=0; sent=0; uns=0
  while IFS= read -r line; do
    case "$line" in
      MULTI_CONN*)
        st=$(printf '%s' "$line" | sed -n 's/.*status=\([0-9]*\).*/\1/p')
        got=$(printf '%s' "$line" | sed -n 's/.*got=\([0-9]*\).*/\1/p')
        mi=$(printf '%s' "$line" | sed -n 's/.*mism=\([0-9]*\).*/\1/p')
        sn=$(printf '%s' "$line" | sed -n 's/.*sent=\([0-9]*\).*/\1/p')
        un=$(printf '%s' "$line" | sed -n 's/.*unsent=\([0-9]*\).*/\1/p')
        [ "$st" = "0" ] && [ "$got" -gt 1000 ] && okc=$((okc+1))
        [ "$mi" != "0" ] && bad=$((bad+1))
        sent=$((sent+sn)); uns=$((uns+un))
        ;;
    esac
  done < /tmp/up_r_$r.txt
  snap; W97=$(reg 0x1A4)
  W97N=$(( W97 & 0x0000FF00 ))     # per-instance mismatch sticky [15:8]
  if [ "$okc" != "8" ] || [ "$bad" != "0" ] || [ "$uns" != "0" ] || [ "$W97N" != "0" ]; then
    BAD=$((BAD+1)); echo "R$r ok=$okc bad=$bad sent=$sent unsent=$uns W97=$W97"
  else
    [ $((r % 50)) -eq 0 ] && echo "R$r ok=8 bad=0 sent=$sent unsent=0 W97=$W97"
  fi
  rm -f /tmp/up_r_$r.txt
done
echo "=== UP_LOOP_END bad_rounds=$BAD N=$N $(date +%Y%m%d_%H%M%S)"
