#!/bin/bash
# sx_multi_loop2.sh [N=300] [conns=8] [maxbytes=16777216] -- 0x40 residual zero-byte hunt,
#   corrected word map (2026-11-28).  Previous script read 0x11C/0x124 believing they were
#   W71/W73; they are actually W63 (frmwait_cyc) / W65 (mac_tx_idle).  Correct map:
#     W52 (0x0F0) = {app_ev_cnt[15:0], app_estab_cnt[15:0]}   <- ev_up event count high half
#     W53 (0x0F4) = app_ctrl.stat_init_ovf                    <- init-queue overflow (INIT_QD=4)
#     W63 (0x11C) = app_pattern.stat_frmwait_cyc              <- window/credit wait cycles
#     W65 (0x124) = mac_tx_10g.stat_tx_idle                   <- MAC TX idle cycles
#     W66 (0x128) = tcp_tx_frame.stat_winstall
#     W67 (0x12C) = tcp_tx_frame.stat_winstall_cap
#     W68 (0x130) = tcp_rx.stat_ack_adv
#     W69 (0x134) = tcp_tx_frame.o_win_at_winstall {inflight, win}
#     W71 (0x13C) = app_pattern.stat_up_ev                    <- ev_up received by app
#     W73 (0x144) = app_pattern.stat_sw_apply                 <- switch-apply cycles
#     W14/W15     = TCP fast-path TX frames/bytes
#   Zero-byte event = MULTI_CONN status=2 (STALL) or got<1000.
#   usage: bash sx_multi_loop2.sh [N] [conns] [maxbytes]
set -u
T=/home/a/xdma_test/dma_ip_drivers-patched/XDMA/linux-kernel/tools
B=/tmp/p7b_biz
N=${1:-300}
C=${2:-8}
MB=${3:-16777216}
STAMP=$(date +%Y%m%d_%H%M%S)
OUT=/home/a/p11_bench/sx40b_loop_$STAMP
mkdir -p "$OUT"
reg(){ $T/reg_rw /dev/xdma0_user "$1" w 2>/dev/null | tail -1 | sed 's/.*: *//'; }
snap(){ $T/reg_rw /dev/xdma0_user 0x18 w 1 >/dev/null 2>&1; sleep 0.03; }
u32(){ printf '%u' "$(( ${1:-0} & 0xffffffff ))"; }
d32(){ echo $(( ($1 - $2 + 4294967296) % 4294967296 )); }
rdall(){
  R52=$(u32 "$(reg 0x0F0)"); R53=$(u32 "$(reg 0x0F4)"); R63=$(u32 "$(reg 0x11C)")
  R65=$(u32 "$(reg 0x124)"); R66=$(u32 "$(reg 0x128)"); R67=$(u32 "$(reg 0x12C)")
  R68=$(u32 "$(reg 0x130)"); R69=$(u32 "$(reg 0x134)"); R71=$(u32 "$(reg 0x13C)")
  R73=$(u32 "$(reg 0x144)"); R14=$(u32 "$(reg 0x058)"); R15=$(u32 "$(reg 0x05C)")
}
echo "=== SX2_LOOP_BEGIN $STAMP N=$N conns=$C maxbytes=$MB dir=$OUT"
EV=0
for r in $(seq 1 "$N"); do
  snap; rdall
  A52=$R52; A53=$R53; A63=$R63; A65=$R65; A66=$R66; A67=$R67; A68=$R68; A69=$R69
  A71=$R71; A73=$R73; A14=$R14; A15=$R15
  T0=$(awk 'BEGIN{srand();print systime()}' 2>/dev/null || date +%s)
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
  # W52 split: high 16 = app_ev_cnt (cumulative ev_up events), low 16 = estab gauge
  echo "R$r rc=$rc ok=$okc/$C stall=$stall zero=$zero other=$other" \
       "dEv=$(( ((R52 >> 16) & 0xffff) - ((A52 >> 16) & 0xffff) ))" \
       "estab=$((R52 & 0xffff))" \
       "dInitOvf=$(d32 $R53 $A53) dFrmwait=$(d32 $R63 $A63) dTxIdle=$(d32 $R65 $A65)" \
       "dWinstall=$(d32 $R66 $A66) dWcap=$(d32 $R67 $A67) dAckAdv=$(d32 $R68 $A68)" \
       "Win69=$(printf '0x%08x' $R69) dupEv=$(d32 $R71 $A71) dSwApply=$(d32 $R73 $A73)" \
       "dW14=$(d32 $R14 $A14) dW15=$(d32 $R15 $A15)"
  if [ "$stall" -ne 0 ] || [ "$zero" -ne 0 ] || [ "$other" -ne 0 ]; then
    EV=$((EV+1))
    echo "R$r EVENT_DETAIL"
    grep "MULTI_CONN" "$OUT/r_$r.txt" | sed 's/^/  /'
  fi
  sleep 0.1
done
echo "=== SX2_LOOP_END rounds_with_events=$EV dir=$OUT ==="
