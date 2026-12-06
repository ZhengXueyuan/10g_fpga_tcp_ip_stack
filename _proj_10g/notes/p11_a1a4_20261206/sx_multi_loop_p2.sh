#!/bin/bash
# sx_multi_loop_p2.sh -- A3 criterion fix (2026-12-06)
#
# WHY v2: sx_multi_loop_p1.sh classified only MULTI_CONN status=2 (STALL) or
#   got<1000 as events.  A content mismatch (status=0, got==want, mism>0) was
#   silently counted as "ok" -- the 600-round "all green" was blind to the
#   content family (OPEN_ITEMS 0-100).  v2 makes content mism a FIRST-CLASS
#   event and auto-runs per-connection dump probes on a hit.
#
# A8 discipline: W51..W54 / W71..W74 are instrument-suspect on CDC builds
#   (0x4C is a CDC build) -> they are NOT used for the event decision here.
#   Evidence = sink per-connection bytes (MULTI_CONN got/want/mism/first) +
#   W97[15:8] (CDC health) + p7b_bad_dump_v2 dumps.
#
# Hit recipe (OPEN_ITEMS 0-55 / A32 "slow basin" precondition and 0-95 A3):
#   8 concurrent sink connections, 16 MiB each, poll-ms 1000, stall-n 2,
#   lane8 content check, single host 192.168.100.2 (nsa) by default.
#
# usage: bash sx_multi_loop_p2.sh [N=600] [conns=8] [maxbytes=16777216] [host=192.168.100.2] [netns=nsa]
set -u
T=/home/a/xdma_test/dma_ip_drivers-patched/XDMA/linux-kernel/tools
B=/tmp/p7b_biz
SINK_BIN=${SINK_BIN:-$B/p7b_tcp_sink_multi}
SINK_EXTRA=${SINK_EXTRA:-}
N=${1:-600}
C=${2:-8}
MB=${3:-16777216}
H=${4:-192.168.100.2}
NS=${5:-nsa}
STAMP=$(date +%Y%m%d_%H%M%S)
OUT=/home/a/p11_bench/a3p2_loop_$STAMP
mkdir -p "$OUT"
reg(){ $T/reg_rw /dev/xdma0_user "$1" w 2>/dev/null | tail -1 | sed 's/.*: *//'; }
snap(){ $T/reg_rw /dev/xdma0_user 0x18 w 1 >/dev/null 2>&1; sleep 0.03; }
u32(){ printf '%u' "$(( ${1:-0} & 0xffffffff ))"; }
EV=0
MISMEV=0
echo "=== A3P2_LOOP_BEGIN $STAMP N=$N conns=$C maxbytes=$MB host=$H netns=$NS dir=$OUT ==="
for r in $(seq 1 "$N"); do
  snap
  R97A=$(u32 "$(reg 0x1A4)")
  ip netns exec "$NS" timeout 40 "$SINK_BIN" --host "$H" --port 8080 \
     --conns "$C" --maxbytes "$MB" --seconds 20 --poll-ms 1000 --stall-n 2 --check lane8 $SINK_EXTRA \
     > "$OUT/r_$r.txt" 2>&1
  rc=$?
  snap
  R97B=$(u32 "$(reg 0x1A4)")
  okc=0; mismc=0; stall=0; zero=0; other=0; short=0; mism_total=0
  while IFS= read -r line; do
    case "$line" in
      MULTI_CONN*)
        st=$(printf '%s' "$line" | sed -n 's/.*status=\([0-9]*\).*/\1/p')
        got=$(printf '%s' "$line" | sed -n 's/.*got=\([0-9]*\).*/\1/p')
        want=$(printf '%s' "$line" | sed -n 's/.*want=\([0-9]*\).*/\1/p')
        mi=$(printf '%s' "$line" | sed -n 's/.*mism=\([0-9]*\).*/\1/p')
        fst=$(printf '%s' "$line" | sed -n 's/.*first=\(-\{0,1\}[0-9]*\).*/\1/p')
        cid=$(printf '%s' "$line" | sed -n 's/.*id=\([0-9]*\).*/\1/p')
        [ -n "$st" ] || st=9
        [ -n "$got" ] || got=0
        [ -n "$want" ] || want=$MB
        [ -n "$mi" ] || mi=0
        [ -n "$fst" ] || fst=-1
        echo "P2C r=$r id=$cid status=$st got=$got want=$want mism=$mi first=$fst" >> "$OUT/conn.tsv"
        # NOTE (2026-12-06): the sink loops while got < maxbytes, so the last
        # recv chunk OVERSHOOTS (observed +1..+21 KB).  `got == maxbytes` is
        # structurally unreachable => the sink's own ok/exit-code is a latent
        # tool artifact (the historical v1 loop papered over it with got>1000).
        # Criterion here: status=0, mism=0, overshoot within one 64 KB recv.
        over=$((got - want))
        if [ "$st" = "0" ] && [ "$mi" = "0" ] && [ "$over" -ge 0 ] && [ "$over" -lt 65536 ]; then
          okc=$((okc+1))
        fi
        if [ "$mi" -gt 0 ]; then
          mismc=$((mismc+1))
          mism_total=$((mism_total+mi))
          echo "A3_MISMATCH_EVENT round=$r id=$cid got=$got want=$want mism=$mi first=$fst"
        fi
        [ "$st" = "2" ] && stall=$((stall+1))
        [ "$got" -lt 1000 ] && zero=$((zero+1))
        if [ "$st" = "0" ] && { [ "$over" -lt 0 ] || [ "$over" -ge 65536 ]; }; then
          short=$((short+1))
          echo "A3_SHORT_EVENT round=$r id=$cid got=$got want=$want over=$over mism=$mi first=$fst"
        fi
        [ "$st" != "0" ] && [ "$st" != "2" ] && other=$((other+1))
        ;;
    esac
  done < "$OUT/r_$r.txt"
  d97=$(( (R97B - R97A + 4294967296) % 4294967296 ))
  echo "R$r rc=$rc ok=$okc/$C mism_conns=$mismc mism_bytes=$mism_total stall=$stall zero=$zero short=$short other=$other dW97=$d97"
  if [ "$mismc" -ne 0 ]; then
    EV=$((EV+1))
    MISMEV=$((MISMEV+1))
    cp "$OUT/r_$r.txt" "$OUT/EVENT_r$r.txt"
    grep 'MULTI_CONN' "$OUT/r_$r.txt" | sed 's/^/  /'
    echo "  POST w97=0x$(printf '%08x' "$R97B")"
    # Auto per-connection dump (fresh connection probes; diagnostic only).
    # --prev-bytes = that failing session's byte count => BADDMP_PREV searches
    # the tail of THAT stream (A3/H2 discriminator, guide 2026-12-06).
    n=0
    grep 'MULTI_CONN' "$OUT/r_$r.txt" | while IFS= read -r line; do
      mi=$(printf '%s' "$line" | sed -n 's/.*mism=\([0-9]*\).*/\1/p')
      [ "${mi:-0}" -gt 0 ] || continue
      got=$(printf '%s' "$line" | sed -n 's/.*got=\([0-9]*\).*/\1/p')
      cid=$(printf '%s' "$line" | sed -n 's/.*id=\([0-9]*\).*/\1/p')
      if [ "$n" -lt 4 ]; then
        ip netns exec "$NS" timeout 40 "$B/p7b_bad_dump_v2" --host "$H" --port 8080 \
           --maxbytes "$MB" --rcvbuf 1048576 --dump-len 512 \
           --win-down 8192 --win-up 16777216 \
           --prev-bytes "${got:-$MB}" --win-prev 1048576 \
           > "$OUT/dump_r${r}_c${cid}.txt" 2>&1
        echo "  DUMP r=$r c=$cid rc=$? file=dump_r${r}_c${cid}.txt"
      fi
      n=$((n+1))
    done
  elif [ "$okc" -ne "$C" ]; then
    EV=$((EV+1))
    echo "R$r EVENT_DETAIL (non-content)"
    grep 'MULTI_CONN' "$OUT/r_$r.txt" | sed 's/^/  /'
  fi
  sleep 0.05
done
echo "=== A3P2_LOOP_END rounds_with_events=$EV rounds_with_content_events=$MISMEV dir=$OUT ==="
