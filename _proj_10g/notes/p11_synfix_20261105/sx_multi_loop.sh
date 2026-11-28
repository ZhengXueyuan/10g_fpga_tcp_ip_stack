#!/bin/bash
# sx_multi_loop.sh [N=200] [conns=8] [maxbytes=16777216] -- 0x40 concurrent-connect stress
#   with per-round board counters (2026-11-28).
#
#   Per round: snapshot -> 8 simultaneous connects (p7b_tcp_sink_multi) -> snapshot.
#   Logged deltas:
#     W52 & 0xFFFF = established count (low 16)
#     W71 app_stat_up_ev   (app 实收 ev_up)      <-- discriminator: lost ev_up shows +7 for 8 conns
#     W72 app_stat_sw_req  (收尾请求数)
#     W73 app_stat_sw_apply(换流应用数)
#     W74 app_stat_up_pend (A3 登记数)
#     W14/W15 = TCP fast-path TX frames/bytes
#   Zero-byte event = connection with got<1000 or status=2 (STALL).
#
#   usage: bash sx_multi_loop.sh [N] [conns] [maxbytes]
set -u
T=/home/a/xdma_test/dma_ip_drivers-patched/XDMA/linux-kernel/tools
B=/tmp/p7b_biz
N=${1:-200}
C=${2:-8}
MB=${3:-16777216}
STAMP=$(date +%Y%m%d_%H%M%S)
OUT=/home/a/p11_bench/sx40_loop_$STAMP
mkdir -p "$OUT"
reg(){ $T/reg_rw /dev/xdma0_user "$1" w 2>/dev/null | tail -1 | sed 's/.*: *//'; }
snap(){ $T/reg_rw /dev/xdma0_user 0x18 w 1 >/dev/null 2>&1; sleep 0.03; }
u32(){ printf '%u' "$(( ${1:-0} & 0xffffffff ))"; }
d32(){ echo $(( ($1 - $2 + 4294967296) % 4294967296 )); }

echo "=== SX_LOOP_BEGIN $STAMP N=$N conns=$C maxbytes=$MB dir=$OUT"
EV=0
for r in $(seq 1 "$N"); do
  snap
  A52=$(u32 "$(reg 0xF0)"); A71=$(u32 "$(reg 0x11C)"); A72=$(u32 "$(reg 0x120)")
  A73=$(u32 "$(reg 0x124)"); A74=$(u32 "$(reg 0x128)")
  A14=$(u32 "$(reg 0x58)");  A15=$(u32 "$(reg 0x5C)")
  ip netns exec nsa timeout 40 "$B/p7b_tcp_sink_multi" --host 192.168.100.2 --port 8080 \
     --conns "$C" --maxbytes "$MB" --seconds 20 --poll-ms 1000 --stall-n 2 --check lane8 \
     > "$OUT/r_$r.txt" 2>&1
  rc=$?
  snap
  B52=$(u32 "$(reg 0xF0)"); B71=$(u32 "$(reg 0x11C)"); B72=$(u32 "$(reg 0x120)")
  B73=$(u32 "$(reg 0x124)"); B74=$(u32 "$(reg 0x128)")
  B14=$(u32 "$(reg 0x58)");  B15=$(u32 "$(reg 0x5C)")
  okc=0; stall=0; zero=0; other=0
  while IFS= read -r line; do
    case "$line" in
      MULTI_CONN*)
        st=$(printf '%s' "$line" | sed -n 's/.*status=\([0-9]*\).*/\1/p')
        got=$(printf '%s' "$line" | sed -n 's/.*got=\([0-9]*\).*/\1/p')
        [ -n "$st" ] || st=9; [ -n "$got" ] || got=0
        if [ "$st" = "0" ] && [ "$got" -gt 1000 ]; then okc=$((okc+1)); fi
        [ "$st" = "2" ] && stall=$((stall+1))
        [ "$got" -lt 1000 ] && zero=$((zero+1))
        [ "$st" != "0" ] && [ "$st" != "2" ] && other=$((other+1))
        ;;
    esac
  done < "$OUT/r_$r.txt"
  echo "R$r rc=$rc ok=$okc/$C stall=$stall zero=$zero other=$other" \
       "dW52estab=$(( (B52 & 0xffff) - (A52 & 0xffff) )) dW71=$(d32 $B71 $A71)" \
       "dW72=$(d32 $B72 $A72) dW73=$(d32 $B73 $A73) dW74=$(d32 $B74 $A74)" \
       "dW14=$(d32 $B14 $A14) dW15=$(d32 $B15 $A15)"
  if [ "$stall" -ne 0 ] || [ "$zero" -ne 0 ] || [ "$other" -ne 0 ]; then
    EV=$((EV+1))
    echo "R$r EVENT_DETAIL"
    grep "MULTI_CONN" "$OUT/r_$r.txt" | sed 's/^/  /'
  fi
  sleep 0.1
done
echo "=== SX_LOOP_END rounds_with_events=$EV dir=$OUT ==="
