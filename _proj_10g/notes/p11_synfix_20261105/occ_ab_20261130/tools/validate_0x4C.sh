#!/bin/bash
# validate_0x4C.sh -- TX ring alias mitigation check (0x4C vs 0x4B baseline)
set -u
H=0
echo "=== VALIDATE_BEGIN $(date +%Y%m%d_%H%M%S)"
R=/home/a/xdma_test/dma_ip_drivers-patched/XDMA/linux-kernel/tools
$R/reg_rw /dev/xdma0_user 0x18 w 1 >/dev/null 2>&1; sleep 0.05
echo "BID=$($R/reg_rw /dev/xdma0_user 0x04 w 2>/dev/null | tail -1 | sed 's/.*: *//')"
for RB in 131072 1048576; do
  hits=0; to=0
  for k in $(seq 1 12); do
    ip netns exec nsa timeout 40 /tmp/p7b_bad_dump --send-bytes 16777216 --maxbytes 134217728 \
        --rcvbuf $RB --win-down 200000 --win-up 200000 > /tmp/v_${RB}_$k.txt 2>&1
    if grep -q "BADDMP at" /tmp/v_${RB}_$k.txt; then hits=$((hits+1));
      echo "HIT rb=$RB k=$k $(grep -E 'BADDMP at|BADDMP_DOWN' /tmp/v_${RB}_$k.txt | tr '\n' ' ')"
    fi
    grep -q "BADDMP_END" /tmp/v_${RB}_$k.txt || to=$((to+1))
  done
  echo "RCVBUF=$RB hits=$hits timeouts=$to (want hits=0)"
done
echo "=== VALIDATE_END"
