#!/bin/bash
# retx_corr_0x4B.sh <N> <conns> : per-round dW55 (stat_retx) vs downlink mism
set -u
N=${1:-20}; C=${2:-1}
T=/home/a/xdma_test/dma_ip_drivers-patched/XDMA/linux-kernel/tools
B=/tmp/p7b_biz
reg(){ $T/reg_rw /dev/xdma0_user "$1" w 2>/dev/null | tail -1 | sed 's/.*: *//'; }
snap(){ $T/reg_rw /dev/xdma0_user 0x18 w 1 >/dev/null 2>&1; sleep 0.03; }
u(){ printf '%u' "$(( ${1:-0} & 0xffffffff ))"; }
d(){ echo $(( ($1 - $2 + 4294967296) % 4294967296 )); }
echo "=== RETXCORR_BEGIN N=$N conns=$C $(date +%Y%m%d_%H%M%S)"
for r in $(seq 1 "$N"); do
  snap; A55=$(u "$(reg 0xFC)"); A54=$(u "$(reg 0xF8)")
  ip netns exec nsa timeout 30 "$B/p7b_tcp_sink_multi" --host 192.168.100.2 --port 8080 \
     --conns "$C" --maxbytes 134217728 --seconds 20 --poll-ms 1000 --stall-n 2 --check lane8 \
     --send-conns "$C" --send-bytes 16777216 > /tmp/rc_$r.txt 2>&1
  snap; B55=$(u "$(reg 0xFC)"); B54=$(u "$(reg 0xF8)")
  nbad=0; mt=0
  while IFS= read -r line; do
    case "$line" in
      MULTI_CONN*)
        mi=$(printf '%s' "$line" | sed -n 's/.*mism=\([0-9]*\).*/\1/p')
        if [ -n "$mi" ] && [ "$mi" != "0" ]; then nbad=$((nbad+1)); mt=$((mt+mi)); fi ;;
    esac
  done < /tmp/rc_$r.txt
  rm -f /tmp/rc_$r.txt
  echo "R$r bad=$nbad mismsum=$mt dW55=$(d "$B55" "$A55") dW54=$(d "$B54" "$A54")"
done
echo "=== RETXCORR_END"
