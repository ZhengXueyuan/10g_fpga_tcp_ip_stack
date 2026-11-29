#!/bin/bash
# stall_port0_0x4A.sh -- §0-81 复测：RX 停顿钩子打正确的端口（.2 = port0 = eco2 = app_multi8）
#
#   背景：0x36 轮的 occ_stallchk.sh 打的是 192.168.100.4（= port1 / ch0/J7 / app_pattern），
#   而 app_rx_stall 只门控 port0 的 eco2（ch1/J8/.2, app_multi8_cdc），W62 也只是 port0 的
#   u_tcp_echo 占用 ⇒ 旧用例结构性量不到（§0-81 候选⑤=测试打错端口）。
#
#   预注册判据（避免空判据）：
#     BASE 臂 (stall=0)：上传 1 MiB 全过（sent=1048576 unsent=0），W62 中位 ≈ 0；
#     STALL 臂 (0x08 bit2=1)：① W62 升起 > 0（预期 ≈ 12 KiB 一级）；② 发送端在停读期间
#        走不完（stall 期间 sent < 1048576 且 unsent>0）；③ 释放后 sent 补齐 1048576 / unsent=0
#        且 W62 回落到 0。
#   任一不成立 ⇒ 钩子仍未到 CDC 写门（继续查 ILA/新仪器）。
#
#   板上必须已烧 0x4A（BID 0x4A；本脚本只 JTAG 态寄存器读写，不烧录、不碰 QSPI）。
set -u
T=/home/a/xdma_test/dma_ip_drivers-patched/XDMA/linux-kernel/tools
B=/tmp/p7b_biz
D=/dev/xdma0_user
reg(){ $T/reg_rw $D "$1" w 2>/dev/null | tail -1 | sed 's/.*: *//'; }
snap(){ $T/reg_rw $D 0x18 w 1 >/dev/null 2>&1; sleep 0.05; }
kill_sinks(){ ps -eo pid,args | awk '/[p]7b_tcp_sink_multi/ {print $1}' | xargs -r kill -9; }

echo ID_BID=$(reg 0x04)
echo ID_08=$(reg 0x08)
kill_sinks; sleep 0.5
$T/reg_rw $D 0x08 w 0x0 >/dev/null; sleep 1

echo "=== ARM_BASE stall=0 ==="
snap; echo BASE_W62_pre=$(reg 0x118)
( ip netns exec nsa timeout 20 $B/p7b_tcp_sink_multi --host 192.168.100.2 --port 8080 \
    --conns 1 --maxbytes 4294967296 --seconds 8 --check seq \
    --send-conns 1 --send-bytes 1048576 --poll-ms 100 --stall-n 3 > /tmp/stall_base.txt 2>&1 ) &
SP=$!
sleep 3
snap; echo BASE_W62_mid=$(reg 0x118); echo BASE_W97_mid=$(reg 0x1A4)
sleep 6
wait $SP
snap; echo BASE_W62_post=$(reg 0x118)
echo BASE_OUT:; cat /tmp/stall_base.txt

echo "=== ARM_STALL stall=1 ==="
$T/reg_rw $D 0x08 w 0x4 >/dev/null
echo STALL_ON_READ=$(reg 0x08)
snap; echo ST_W62_pre=$(reg 0x118)
( ip netns exec nsa timeout 25 $B/p7b_tcp_sink_multi --host 192.168.100.2 --port 8080 \
    --conns 1 --maxbytes 4294967296 --seconds 15 --check seq \
    --send-conns 1 --send-bytes 1048576 --poll-ms 100 --stall-n 3 > /tmp/stall_on.txt 2>&1 ) &
SP=$!
sleep 3
snap; echo ST_W62_mid1=$(reg 0x118); echo ST_W97_mid1=$(reg 0x1A4)
sleep 2
snap; echo ST_W62_mid2=$(reg 0x118)
echo RELEASE_AT_5s
$T/reg_rw $D 0x08 w 0x0 >/dev/null
sleep 3
snap; echo ST_W62_rel=$(reg 0x118)
sleep 8
wait $SP
snap; echo ST_W62_post=$(reg 0x118)
echo ST_OUT:; cat /tmp/stall_on.txt
$T/reg_rw $D 0x08 w 0x0 >/dev/null
kill_sinks
echo DONE
