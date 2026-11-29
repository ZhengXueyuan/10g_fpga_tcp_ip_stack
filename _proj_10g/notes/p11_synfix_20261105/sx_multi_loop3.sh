#!/bin/bash
# sx_multi_loop3.sh [N=300] [conns=8] [maxbytes=16777216] -- 0x45 (LEAN DIAG +
#   FIELD-HOLD fix) residual zero-byte hunt with per-round board counters.
#
#   Word map (0x45; 98-word window, UNIMPL 0x1B8):
#     W52 (0x0F0) = {app_ev_cnt[15:0], app_estab_cnt[15:0]}
#     W54 (0x0F8) = {estab_mask[15:0], wnd_zero_mask[15:0]}
#     W55 (0x0FC) = {fin_sent_mask[15:0], rst_sent_mask[15:0]}
#     W56 (0x100) = {adp0 add[15:0], adp0 del[15:0]}   <- cfg ADD/DEL record count
#     W57 (0x104) = u_tcb state[7:0]   (slot0..7, 4 bit each)
#     W58 (0x108) = u_tcb state[15:8]
#     W59 (0x10C) = {st0_aft1[15:0], st0_fc[15:0]}
#     W60 (0x110) = {inst active[7:0], inst fw[7:0], inst closing[7:0], 8'b0}
#     W72 (0x140) = {scan_id, 4'b0, scan_round[23:0]}
#     W73 (0x144) = act_id[31:0]
#     W74 (0x148) = {16'b0, init_state[15:0]}
#     W75 (0x14C) = {st1_seen[15:0], 16'b0}
#     W97 (0x1A4) = CDC health word
#   Zero-byte event = MULTI_CONN status=2 (STALL) or got<1000.
#   usage: bash sx_multi_loop3.sh [N] [conns] [maxbytes]
set -u
T=/home/a/xdma_test/dma_ip_drivers-patched/XDMA/linux-kernel/tools
B=/tmp/p7b_biz
N=${1:-300}
C=${2:-8}
MB=${3:-16777216}
STAMP=$(date +%Y%m%d_%H%M%S)
OUT=/home/a/p11_bench/sx45_loop_$STAMP
mkdir -p "$OUT"
reg(){ $T/reg_rw /dev/xdma0_user "$1" w 2>/dev/null | tail -1 | sed 's/.*: *//'; }
snap(){ $T/reg_rw /dev/xdma0_user 0x18 w 1 >/dev/null 2>&1; sleep 0.03; }
u32(){ printf '%u' "$(( ${1:-0} & 0xffffffff ))"; }
d32(){ echo $(( ($1 - $2 + 4294967296) % 4294967296 )); }
rdall(){
  R52=$(u32 "$(reg 0x0F0)"); R54=$(u32 "$(reg 0x0F8)")
  R55=$(u32 "$(reg 0x0FC)"); R56=$(u32 "$(reg 0x100)")
  R57=$(u32 "$(reg 0x104)"); R58=$(u32 "$(reg 0x108)")
  R59=$(u32 "$(reg 0x10C)"); R60=$(u32 "$(reg 0x110)")
  R72=$(u32 "$(reg 0x140)"); R73=$(u32 "$(reg 0x144)")
  R74=$(u32 "$(reg 0x148)"); R75=$(u32 "$(reg 0x14C)")
  R97=$(u32 "$(reg 0x1A4)")
}
estab_cnt(){ local lo=$1 hi=$2 n=0 i s; for i in 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
  if [ "$i" -lt 8 ]; then s=$(( (lo >> (4*i)) & 0xF )); else s=$(( (hi >> (4*(i-8))) & 0xF )); fi
  [ "$s" -eq 1 ] && n=$((n+1)); done; echo $n; }
echo "=== SX3_LOOP_BEGIN $STAMP N=$N conns=$C maxbytes=$MB dir=$OUT ==="
EV=0
for r in $(seq 1 "$N"); do
  snap; rdall
  A52=$R52; A56=$R56; A72=$R72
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
  dAdd0=$(d32 $((R56 >> 16)) $((A56 >> 16)))
  dDel0=$(d32 $((R56 & 0xFFFF)) $((A56 & 0xFFFF)))
  dScan=$(d32 $((R72 & 0xFFFFFF)) $((A72 & 0xFFFFFF)))
  echo "R$r rc=$rc ok=$okc/$C stall=$stall zero=$zero other=$other" \
       "dEv=$dEv dAdd0=$dAdd0 dDel0=$dDel0" \
       "live0=$(estab_cnt "$R57" "$R58")" \
       "emask=0x$(( (R54 >> 16) & 0xFFFF ))" \
       "instA=0x$(( R60 >> 24 )) instFW=0x$(( (R60 >> 16) & 0xFF ))" \
       "dScan=$dScan st1=0x$(( R75 >> 16 ))" \
       "W97=0x$(printf '%08x' "$R97")"
  if [ "$stall" -ne 0 ] || [ "$zero" -ne 0 ] || [ "$other" -ne 0 ]; then
    EV=$((EV+1))
    echo "R$r EVENT_DETAIL"
    grep "MULTI_CONN" "$OUT/r_$r.txt" | sed 's/^/  /'
    echo "  POST w54=0x$(printf '%08x' "$R54") w57=0x$(printf '%08x' "$R57")" \
         "w58=0x$(printf '%08x' "$R58") w56=0x$(printf '%08x' "$R56")" \
         "w59=0x$(printf '%08x' "$R59") w60=0x$(printf '%08x' "$R60")" \
         "w73=0x$(printf '%08x' "$R73") w97=0x$(printf '%08x' "$R97")"
  fi
  sleep 0.05
done
echo "=== SX3_LOOP_END rounds_with_events=$EV dir=$OUT ==="
