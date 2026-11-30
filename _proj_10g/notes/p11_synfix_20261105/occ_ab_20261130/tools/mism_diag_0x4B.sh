#!/bin/bash
# mism_diag_0x4B.sh <arm: up|ctl> <N>
set -u
ARM=${1:-up}; N=${2:-40}; C=${3:-8}
T=/home/a/xdma_test/dma_ip_drivers-patched/XDMA/linux-kernel/tools
B=/tmp/p7b_biz
reg(){ $T/reg_rw /dev/xdma0_user "$1" w 2>/dev/null | tail -1 | sed 's/.*: *//'; }
snap(){ $T/reg_rw /dev/xdma0_user 0x18 w 1 >/dev/null 2>&1; sleep 0.03; }
if [ "$ARM" = "up" ]; then SEND="--send-conns $C --send-bytes 16777216"; else SEND=""; fi
echo "=== MISMDIAG_BEGIN arm=$ARM N=$N conns=$C $(date +%Y%m%d_%H%M%S) send='$SEND'"
BADROUNDS=0; BADCONNS=0
for r in $(seq 1 "$N"); do
  ip netns exec nsa timeout 30 "$B/p7b_tcp_sink_multi" --host 192.168.100.2 --port 8080 \
     --conns $C --maxbytes 134217728 --seconds 20 --poll-ms 1000 --stall-n 2 --check lane8 \
     $SEND > /tmp/md_$r.txt 2>&1
  nbad=0
  while IFS= read -r line; do
    case "$line" in
      MULTI_CONN*)
        mi=$(printf '%s' "$line" | sed -n 's/.*mism=\([0-9]*\).*/\1/p')
        if [ -n "$mi" ] && [ "$mi" != "0" ]; then
          id=$(printf '%s' "$line" | sed -n 's/.*id=\([0-9]*\).*/\1/p')
          fm=$(printf '%s' "$line" | sed -n 's/.*first=\([-0-9]*\).*/\1/p')
          got=$(printf '%s' "$line" | sed -n 's/.*got=\([0-9]*\).*/\1/p')
          echo "BAD r=$r id=$id mism=$mi first=$fm got=$got"
          nbad=$((nbad+1))
        fi ;;
    esac
  done < /tmp/md_$r.txt
  if [ "$nbad" != "0" ]; then BADROUNDS=$((BADROUNDS+1)); BADCONNS=$((BADCONNS+nbad)); fi
  snap; W97=$(reg 0x1A4)
  [ $((r % 10)) -eq 0 ] && echo "R$r bad_conns=$nbad W97=$W97"
  rm -f /tmp/md_$r.txt
done
echo "=== MISMDIAG_END arm=$ARM bad_rounds=$BADROUNDS bad_conns=$BADCONNS N=$N"
