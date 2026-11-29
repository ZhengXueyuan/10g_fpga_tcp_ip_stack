#!/bin/bash
# sx_multi_loop_p1.sh [N=300] [conns=8] [maxbytes=16777216] -- PRODUCTION mapping
#   (0x46: P11_DIAG_SLOT=0, P11_DIAG_TX=1) residual zero-byte hunt.
#   Word map (98-word window, UNIMPL 0x1B8):
#     W52 (0x0F0) = {app_ev_cnt[15:0], app_estab_cnt[15:0]}   (DIAG3B, unconditional)
#     W53 (0x0F4) = app_init_ovf
#     W63 (0x11C) = app_pattern.stat_frmwait_cyc
#     W65 (0x124) = mac_tx_10g.stat_tx_idle
#     W66/67/68/69 = winstall / winstall_cap / ack_adv / win_at_winstall
#     W71 (0x13C) = DIAG_TX tx bundle (NOT stat_up_ev in this build)
#     W72 (0x140) = app_pattern.stat_sw_req   (DIAG_SLOT off)
#     W73 (0x144) = app_pattern.stat_sw_apply
#     W74 (0x148) = app_pattern.stat_up_pend
#     W75 (0x14C) = app_ctrl.stat_orphan
#     W97 (0x1A4) = CDC health
#   Zero-byte event = MULTI_CONN status=2 (STALL) or got<1000.
#   usage: bash sx_multi_loop_p1.sh [N] [conns] [maxbytes]
set -u
T=/home/a/xdma_test/dma_ip_drivers-patched/XDMA/linux-kernel/tools
B=/tmp/p7b_biz
N=${1:-300}
C=${2:-8}
MB=${3:-16777216}
STAMP=$(date +%Y%m%d_%H%M%S)
OUT=/home/a/p11_bench/sx46_loop_$STAMP
mkdir -p "$OUT"
reg(){ $T/reg_rw /dev/xdma0_user "$1" w 2>/dev/null | tail -1 | sed 's/.*: *//'; }
snap(){ $T/reg_rw /dev/xdma0_user 0x18 w 1 >/dev/null 2>&1; sleep 0.03; }
u32(){ printf '%u' "$(( ${1:-0} & 0xffffffff ))"; }
d32(){ echo $(( ($1 - $2 + 4294967296) % 4294967296 )); }
rdall(){
  R52=$(u32 "$(reg 0x0F0)"); R53=$(u32 "$(reg 0x0F4)"); R63=$(u32 "$(reg 0x11C)")
  R65=$(u32 "$(reg 0x124)"); R66=$(u32 "$(reg 0x128)"); R67=$(u32 "$(reg 0x12C)")
  R68=$(u32 "$(reg 0x130)"); R69=$(u32 "$(reg 0x134)")
  R71=$(u32 "$(reg 0x13C)"); R97=$(u32 "$(reg 0x1A4)")
}
echo "=== SX4_LOOP_BEGIN $STAMP N=$N conns=$C maxbytes=$MB dir=$OUT ==="
EV=0
for r in $(seq 1 "$N"); do
  snap; rdall
  A52=$R52
  ip netns exec nsa timeout 40 "$B/p7b_tcp_sink_multi" --host 192.168.100.2 --port 8080 \
     --conns "$C" --maxbytes "$MB" --seconds 20 --poll-ms 1000 --stall-n 2 --check lane8 \
     > "$OUT/r_$r.txt" 2>&1
  rc=$?
  snap; rdall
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
  dEv=$(d32 $((R52 >> 16)) $((A52 >> 16)))
  echo "R$r rc=$rc ok=$okc/$C stall=$stall zero=$zero other=$other" \
       "dEv=$dEv estab=$(( R52 & 0xFFFF ))" \
       "W97=0x$(printf '%08x' "$R97")" \
       "W71=0x$(printf '%08x' "$R71")"
  if [ "$stall" -ne 0 ] || [ "$zero" -ne 0 ] || [ "$other" -ne 0 ]; then
    EV=$((EV+1))
    echo "R$r EVENT_DETAIL"
    grep "MULTI_CONN" "$OUT/r_$r.txt" | sed 's/^/  /'
    echo "  POST w52=0x$(printf '%08x' "$R52") w53=0x$(printf '%08x' "$R53")" \
         "w63=0x$(printf '%08x' "$R63") w65=0x$(printf '%08x' "$R65")" \
         "w66=0x$(printf '%08x' "$R66") w67=0x$(printf '%08x' "$R67")" \
         "w68=0x$(printf '%08x' "$R68") w69=0x$(printf '%08x' "$R69")" \
         "w71=0x$(printf '%08x' "$R71") w97=0x$(printf '%08x' "$R97")"
  fi
  sleep 0.05
done
echo "=== SX4_LOOP_END rounds_with_events=$EV dir=$OUT ==="
