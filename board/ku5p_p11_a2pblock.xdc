# ku5p_p11_a2pblock.xdc -- A2 L1-1 预注册件（2026-12-06，**尚未接入构建**）
#
# 目的 = DP 域（g_hw.clk_out0）时序加固 L1-1：把 0x4C 的 DP 主锥家族 9 个实例
# 硬放进相邻两块 clock region，缩短跨区布线。判据/回退见 A2_L1_20261206.md §3
# （主判据 DP 组 WNS >= +0.150；回退 = DP<+0.10 或 WHS<=0 或既有族降>0.10）。
#
# 容量（L1-0 查询，0x4C routed dcp）：9 实例 = 31,084 LUT / 21,645 FF / 0 BRAM；
# 候选区 CLOCKREGION_X0Y2:X1Y3 ≈ 5.4 万 LUT / 10.75 万 FF ⇒ 58% / 20%。
# 明确排除：u_retx_pool（16 URAM）、u_app（已有独立 pblock SLICE_X0Y0:X49Y79，不得重叠）。
#
# ⚠️ 接入方式（需改 board/build_p7b_ku5p.tcl：条件 add_files + used_in_synthesis false），
#    并 bump BID（R6' 已用 0x58 ⇒ L1-1 取 0x59/0x5A，取决于 A3-F6 是否先行构建）。
# ⚠️ 不置 CONTAIN_ROUTING（预注册条款）；单变量 = 只加本 pblock。
# ⚠️ 实例名必须与 P11_APP8=1 + C4 产品的顶层网表一致（L1-0 已按 0x4C dcp 逐名核过）；
#    get_cells 不加 -quiet（名字错要响亮失败，不许静默漏装）。
create_pblock p_dp_a2
resize_pblock p_dp_a2 -add {CLOCKREGION_X0Y2:CLOCKREGION_X1Y3}
add_cells_to_pblock p_dp_a2 [get_cells {u_tcb u_tcb2 u_tcp_tx u_tcp_tx2 u_app_ctrl u_app_ctrl2 u_slow_cfg u_slow_cfg2 u_win_pool}]
