#=============================================================================
# udp_hls_10g/hls/run_hls.tcl — 慢路径协议栈 (P4b 修改版) HLS 综合
# 与 udp_hls_eco/run_csynth_only.tcl 同模式 (vitis-run --mode hls --tcl);
# 只 csynth (老 tb 端口列表与新签名不匹配, 不进工程; 功能验证走 xsim 真 RTL)
#=============================================================================

open_project -reset slowstack_prj
# P11 P2-甲: 一个 canonical 网表 —— BOARD_IP_DUAL=1 (同时接受 IP_A/IP_B;
# 对 dst=IP_A 的回包行为与 DUAL=0 功能等价, 见 G8 csim 双二进制)。
# P11 P3 (2026-10-18): P3 网表 = MAX_TCP_CONN=8 + BOARD_IP_DUAL=1。
#   ⚠️ C1 (0x2A) / C3 (0x2D) 回归配置继续用**归档的旧网表** (MAX=3, 无 adv_wnd
#   端口) —— 本脚本产出的是 P3/C4 (0x2F) 用的新网表。旧网表在两处归档:
#   构建目录 hls_archive_single_ip/ (单 IP) 与 P2 构建目录 (双 IP)。
# P11 R2 (2026-11-06): -DP11_FIN_FIX=1 = 零数据连接的 FIN 优先（修槽泄漏）。
#   默认 0 = 旧行为；csim 双臂由 gates/csim/run_csim_p3.bat 的 FIN 参数控制。
# P11 R3 (2026-11-29): -DP11_R3_1B=1 = 2 深 TCP 控制帧 pending 队列 (R3-1a)
#   + pending 补做前移/同 pass 互斥门 (R3-1b)。csim 判据 = Arm B2 由 1/2 变 2/2
#   (gates/csim_r3/run_csim_r3.bat，R3=0 为旧行为对照)。默认 0 = 源码级 inert。
# P11 R3-2b (2026-11-29): -DP11_R3_2B=1 = FIN 精确 seq 校验（seq+plen == HLS rcv_nxt）。
#   混合数据连接的合法 FIN 会被拒（HLS 的 peer_seq 不随 fast 数据推进）⇒ 由 RST
#   无校验分支兜底（审阅 M-2② 明示口径）。csim = gates/csim_r3 的 FS1–FS4R 臂。
add_files src/udp_echo.cpp -cflags "-DBOARD_IP_DUAL=1 -DMAX_TCP_CONN=8 -DP11_FIN_FIX=1 -DP11_R3_1B=1 -DP11_R3_2B=1"
set_top udp_echo

open_solution -reset solution1
set_part {xc7k325tffg676-2}
create_clock -period 8 -name default

# Reset: async, active low
config_rtl -reset all -reset_async -reset_level low

puts "\n===== C SYNTHESIS ====="
csynth_design

puts "\n===== CSYNTH DONE ====="
exit
