# ku5p_p11_tcbfanout.xdc -- L2-C-lite（2026-12-06）：TCB 写口族宽网 MAX_FANOUT
#
# 目的：0x59（产品+F7）TIMING_FAIL（WNS −0.236）的 10 个违例端点**全部**在
#   "ackq 指针 → TCB/retx 写使能"这条 16 级深链上，且 route 占 72%
#   （build_0x59_F7/wrapper_p4_timing_summary_routed.rpt:13821-13950 / :14206+）。
#   同逻辑在 0x4C 产品上也是 16 级（A 0.065 / B 0.219 / C 0.130 / D 0.317，
#   p11_synfix_20261105/build_ok_0x4C/p7b_ku5p_stdout.txt:6194-6210）⇒ 差距纯在
#   放置/布线。本件对两条最差路径上的**宽扇出网**设 MAX_FANOUT，令 opt_design
#   复制驱动、缩短这些网的布线（零语义：全是同一值的等价副本）。
#
# 网名 = 0x59 网表（同 RTL 同策略确定性复现）的实现名；本件只在
#   `P11_TCB_FANOUT=1` 的构建里加载，且必须与 F7 树一起用（否则名字不存在，会硬失败）。
# 预注册判据（构建前登记）：WNS>0 · setup/hold/PW 端点 0/0/0 · P11_STA_TCB_MIN ≥ 0.049。
# 失败 ⇒ 本路线关闭，转 L2-A（win_pool 事件写口 1 拍 skid）/ 结构项。

# ---- port1 最差路径（u_tcp_tx2/u_ackq/wptr_reg[5] → u_tcb2/rcv_nxt_r_reg[3][22]/CE）----
set_property MAX_FANOUT 32 [get_nets {u_tcp_tx2/u_ackq/D[3]}]
set_property MAX_FANOUT 32 [get_nets {u_tcb2/f_ack_reg[1][4]_i_2_0}]
set_property MAX_FANOUT 32 [get_nets {u_tcp_tx2/u_ackq/fin_cnt_reg[2]}]
set_property MAX_FANOUT 32 [get_nets {u_tcp_tx2/u_ackq/tcb2_sel[0]}]
set_property MAX_FANOUT 32 [get_nets {u_tcb2/rcv_nxt_r_reg[3][31]_0[0]}]
set_property MAX_FANOUT 32 [get_nets {u_tcb2/rb2_snd_una[8]}]
set_property MAX_FANOUT 32 [get_nets {u_tcp_rx2/rcv_nxt_r_reg[15][31]_7}]

# ---- port0 最差路径（u_tcp_tx/u_ackq/wptr_reg[2] → u_retx_pool/g_slot[2].u_ram/we_o_r_reg[5]/D）----
set_property MAX_FANOUT 32 [get_nets {u_tcb/ctrl_seq_reg[18]_i_4_1}]
set_property MAX_FANOUT 32 [get_nets {u_tcp_tx/u_ackq/hold_b_reg[1004][1]}]
set_property MAX_FANOUT 32 [get_nets {u_tcp_tx/u_ackq/grant_port_reg[2]}]
set_property MAX_FANOUT 32 [get_nets {u_app_pipe2/g_slot[2].wseq_s[2]}]
set_property MAX_FANOUT 32 [get_nets {u_tcp_tx/u_ackq/wptr_reg_n_52_[2]}]
set_property MAX_FANOUT 32 [get_nets {u_tcp_tx/u_ackq/tx_ext_wr_en}]
set_property MAX_FANOUT 32 [get_nets {u_tcp_tx/u_ackq/tick_cnt_reg[3]}]
