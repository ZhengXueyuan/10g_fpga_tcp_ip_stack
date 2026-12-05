# REVIEW_xr16 —— TX 环别名根治迭代（守卫 v2 → R1 关闭 → R2′ 扫描形 → 策略扫终止）只读对抗审查

> 审查人：kimi-tl（只读；不下整体 PASS/FAIL；发现留"处置：＿＿"）
> 日期：2026-12-06
> 对象：`TX_RING_ALIAS_20261130.md` §3i–§3q（本目录）、`P7B_OPEN_ITEMS.md` §0-101、
> `WAKEUP_20261130.md` 2026-12-05 三个追加块（14:3x / 20:2x / 23:1x）。
> 转达口径：产品位流与观测几何不变（0x4C / 98 字 / UNIMPL 0x1B8）；0x4F–0x55 为未烧录实验构建
> （W57..W60 = 仪器语义，不可按产品读法引用）。

## 1. 结论面

文档的全部**关键事实声明经核对成立**（§3 表，23 条）；单元门 16/16 由本审查**独立重跑坐实**；
"板未重烧"经本审查 ssh 对端亲核成立。发现 **中 1 / 低 4**，全部在证据归档与措辞层，
不动摇"R1 关闭、R2′ 被 DP 时序饱和阻断、产品保持 0x4C"的结论链。

## 2. 独立复核动作（超出文档比对）

1. **单元门重跑**：`git show 77ab2ece:rtl/tcb.v`（R2′ v3 扫描口形）+ 仓内 `tb/tb_tcb_span.v`
   （HEAD 版 = 77ab2ece 版，其后无提交触碰）→ xvlog/xelab/xsim：**`ALL_OK checks=16 errors=0`**
   ⇒ §3m/§3q 的"16/16 PASS"成立。（v1 的 14/14 为历史声明，未重跑。）
2. **板态亲核**（ssh 192.168.0.38）：`lspci` = `10ee:9034`（QSPI 厂商设计）、
   `/dev/xdma0_user` 不存在 ⇒ §3q/WAKEUP 的"0x4C 位流不在板"成立；下次上板先重烧的登记是必要的。

## 3. 事实核（声明 ↔ 证据；全部成立）

| # | 声明（出处） | 证据 | 结果 |
|---|---|---|---|
| 1 | 0x4F = TIMING_FAIL −0.669 / TNS −1958.339 / 7,239/410,109 / WHS +0.010（§3j） | `build_fail_0x4F_guardv2/TIMING_VERDICT.txt` + `wrapper_p4_timing_summary_routed.rpt`（−0.669/−1958.339/7,239/410,109） | ✓ |
| 2 | 0x4F 最差族 = stack2 TCB 写口（`u_tcp_tx2/u_ackq/wptr_reg[5]→u_tcb2/*`）、布线 217,210/217,210、~70 min（§3j） | 同 VERDICT | ✓ |
| 3 | 0x4F 隔离位流盘上无副本（§3j ⚠️ 被误触发重复构建清掉） | 归档目录无 `.bit`（一致；重复构建事件本身无独立证据，见 §5） | ✓（一致） |
| 4 | 守卫 v2 补丁 sha `1cc00a9f…5bc8` / 396 行（§3j） | 实测 sha256 / wc：逐字一致 | ✓ |
| 5 | v2 结构：svc 拍打拍 `{span_whi,span_una,span_inwin,span_pend}`；下一拍 reg-to-reg 比较；`ring_start/replay_jump/ring_restore/fin_repush` 全部 `&& !span_pend`；`if (ring_eval && !span_pend)` 包块且 ring_eval 保持 1；`RING_SAFE=61,440`；两分支同款（§3i） | `RTL_TXRING_GUARDV2_20261205.patch` 逐点命中（含两分支各一份） | ✓ |
| 6 | R1 功能不充分：真在飞 >65,536 时环前缀在 svc 前已被 `snd_una+65,536` 覆盖，钳 `ring_hi` 不能恢复（§3i） | 推理链成立（环按 `seq[15:0]` 寻址，xr15 已核）；W57=65,700 为真在飞越环直接证据的解读与 svc rewind 语义自洽 | ✓（推理） |
| 7 | R4 口径订正：W60 = 门采样值（注册、可能属别连接），非真在飞（§3i） | 与 `win_id=rb_id` 被 svc/scan/ack 借走的机制一致（xr15 已核 wrapper 接线） | ✓ |
| 8 | 0x50 synth 检查点中止：新锥 `recv_first_reg/C → u_tcb/span_ok_r_reg[*]/D` −1.713 / 31 级（§3l） | `build_abort_0x50_synthsta/SYNTH_STA_NOTE.txt` 逐字一致 | ✓ |
| 9 | 0x51 = −0.598 / −2811.107 / 9,336 / 409,748；最差 `u_tcp_tx/u_fifo_b/rptr_reg[2]→u_tcb/{snd_una,snd_nxt}_r/CE`（§3m） | 见中-1：该报告实物存在但**错放在 0x52 目录**；读数本身与报告逐字一致 | ✓（读数） |
| 10 | 0x52 = −0.297 / −691.847 / 5,337 / 410,864；最差 `u_app_ctrl2/init_q_reg[0][3]→orph_cnt_reg[15][*]/CE`（§3n） | `build_fail_0x52_drcloop/wrapper_p4_timing_summary_routed.rpt` + stdout 布线后 physopt 终值（−0.297/−691.847）双证；stdout `BUILD_ID_V bound to: 82`=0x52 | ✓ |
| 11 | 0x52 bitgen 被 DRC LUTLP-1 组合环拦（net `u_tcp_tx2/u_ackq/retx_id_r_reg[3]`；cells `f_seq/f_wnd/plen`）（§3n） | stdout:7981–7995 ERROR 原文一致；`write_bitstream failed` ⇒ 流程未到 P7B_REPORTS | ✓ |
| 12 | 0x53 = −0.718 / −2889.322 / 9,926；bitgen 通过（环消除）；最差 `u_tcp_tx/u_fifo_a/wptr_reg[6]_replica→u_tcb/snd_nxt_r_reg[13]/CE`（§3o） | `build_fail_0x53_guardv3/` VERDICT + `p7b_ku5p_timing.rpt`（−0.718/−2889.322/9,926/409,785） | ✓ |
| 13 | 0x54 = −0.004 / −0.062 / 仅 23 端点 / WHS +0.004；失败族 `u_tcb2/snd_una_r[4]` CE、`tick_cnt→u_retx_pool/we_e_r`、`orph_cnt[8]`（§3p） | `build_fail_0x54_neartie/` VERDICT + `p7b_ku5p_timing.rpt`（−0.004/−0.062/23/409,813）；`u_tcb2/snd_una_r_reg[4]`、`wptr_reg[4]_replica` 在报告路径中 | ✓ |
| 14 | 0x55 = −0.436 / −1703.812 / 8,151（§3q） | `build_fail_0x55_eto/` VERDICT + `p7b_ku5p_timing.rpt`（−0.436/−1703.812/8,151/409,821） | ✓ |
| 15 | 策略扫表三行（0x53 Auto_1 / 0x54 Explore / 0x55 ETO）（§3q） | 同 12/13/14 | ✓ |
| 16 | 0x4C 基线 TCB 十二族读数与 MIN = +0.049（§3m） | `build_ok_0x4C/p7b_ku5p_stdout.txt`：A 0.065/B 0.219/C 0.130/D 0.317/E 0.214/F 0.124/A2 0.142/B2 0.056/C2 0.114/D2 0.049/E2 0.059/F2 0.106/G2 0.100，MIN 0.049 | ✓ 逐字 |
| 17 | 0x4C DP 时钟组余量 +0.044；全局 +0.014 在 pcie_axi_aclk 域（§3o/§3q） | `build_ok_0x4C/p7b_ku5p_timing.rpt`：per-clock 表 g_hw.clk_out0 = 0.044、pcie_axi_aclk = 0.014；总表 0.014/410,560 | ✓ |
| 18 | R2′ 补丁 sha `bf203693…a8db` / 355 行；含读口 D / scanner / `SPAN_GUARD_EN` 默认 0 / ds_guard 断环（§3q） | 实测 sha/行数一致；补丁内容逐点命中（`R2_SPAN_K=32'd56916`、`span_ok_w[sp_scan]`、`sd_id/sd_snd_nxt/sd_snd_una`、`wnd_open = EN ? (win_open && span_ok) : win_open`、ds_guard 改用 `win_open` 及环注释） | ✓ |
| 19 | 算术：SPAN_K 59,940 = 61,440−1,500；不变式 H ≤ una+61,448（余 4,088）；R2_SPAN_K 56,916 = 61,440−3×1,508（余 4,096）（§3k/§3m） | 复算一致 | ✓ |
| 20 | 单元门 `tb_tcb_span` 16/16（scanner 语义）（§3m/§3q） | **本审查独立重跑**：`ALL_OK checks=16 errors=0` | ✓ |
| 21 | 树 = 产品 0x4C（三文件 = 4466cc02；`WIN_CAP_5=0x8000`；BID 0x4C）（§3q） | `git diff 4466cc02 HEAD -- rtl/tcb.v rtl/tcp_tx_frame.v board/wrapper_p4.v` 为空；工作树净；wrapper :504/:6760 实测 | ✓ |
| 22 | 0x33 曾以 `Performance_ExtraTimingOpt` +0.008 过门（§3p） | `p11_e1a_design_20261027/build2/READINGS.txt`（0x33 / ETO / WNS +0.008 / GATE PASS） | ✓ |
| 23 | 板未重烧（10ee:9034 / 无 xdma0_user）（§3q/WAKEUP） | 本审查 ssh 亲核一致 | ✓ |

另：0x4F routed dcp 归档在 `_proj_10g/notes/p7b_build_archive/20261205_141744/`（含
`wrapper_p4_routed.dcp`）✓；WAKEUP 三个追加块与 §3j–§3q 数字互洽 ✓；§0-101 行末格与 §3q 一致 ✓。

## 4. 发现

### 中-1 `build_fail_0x52_drcloop/p7b_ku5p_timing.rpt` 实为 **0x51** 的布线后报告（归档错位）

- 该文件 Design Timing Summary = **−0.598 / −2811.107 / 9,336 / 409,748**，最差路径
  `u_tcp_tx/u_fifo_b/rptr_reg[2]/C → u_tcb/snd_una_r_reg[12][21]/CE` —— 与 §3m 给 **0x51** 的
  读数/最差族逐字相同；而 0x52 的真实读数（−0.297/−691.847/5,337/410,864）由同目录
  `wrapper_p4_timing_summary_routed.rpt` 与 stdout post-physopt 终值双证（事实核 #10）。
- 机理（已核流程）：0x52 的 impl_1 在 write_bitstream 被 DRC LUTLP-1 拦下
  （stdout:7981–7995）⇒ `wait_on_runs` 报错、tcl 未走到 `P7B_REPORTS`
  （`board/build_p7b_ku5p.tcl:893` 的 `report_timing_summary` 未执行）⇒ `board/` 下留存的是
  0x51 的旧报告，归档时一并拷入。
- 副作用：**0x51 无独立归档目录**（§3o 注"0x51 = 见 §3m"），其唯一时序证据以错误标签存放在
  0x52 目录；后来者按文件名取数会把 −0.598 当成 0x52。文档 §3n 的 0x52 读数本身**正确**（双证在案），
  故不定高。
- 处置：＿＿（建议：该文件改名/加注为 0x51 报告或移入新建的 `build_fail_0x51_r2prime_v2/`；
  并在 0x52 目录留一行说明）

### 低-1 0x4F 两份归档报告 TNS 不一致（−1958.339 vs −1958.469）

- `TIMING_VERDICT.txt` 与文档 §3j 引 −1958.339 = `wrapper_p4_timing_summary_routed.rpt`；
  同目录 `p7b_ku5p_timing.rpt` = −1958.469（WNS −0.669、端点 7,239/410,109 两者相同）。
  差 0.13 ns，疑为报告生成点不同（run 内 post-route 报告 vs tcl `open_run` 后重报）。
  建议注明权威件，免后来者误判为两次构建。处置：＿＿

### 低-2 "0x52↔0x53 之间 TCB 族摆动 ~0.76 ns" 的 0x52 侧读数未入档

- §3o 的摆动量需要 0x52 的 TCB 族松弛 ≈ +0.04 作起点；但 0x52 的真实报告
  （`wrapper_p4_timing_summary_routed.rpt`）只有汇总表、无分族路径，stdout 亦无
  `P11_STA_TCB_*` 行 ⇒ 0x52 的 TCB 族值无处可核。0.76 只能由 **0x4C 基线 MIN +0.049 →
  0x53 −0.718**（=0.767）推得；措辞把"对 0x4C 基线"写成了"0x52↔0x53 两网表间"。
  结论方向不受影响（0x53 vs 0x4C 同族对比、0x54 近门 −0.004 独立支持"放置敏感 / DP 饱和"）。
  处置：＿＿

### 低-3 OPEN_ITEMS §0-101 行标题停留在中间态

- 标题"…R2′ 发送侧跨度门**在构建**"与第三格"R2′（0x50）实施"是 12-05 14:30 的中间态；
  行末格已收口（策略扫终止、产品保持 0x4C、板未重烧）。建议标题改为
  "…R1 关闭 → R2′ 实现/单测通过、被 DP 时序饱和阻断（留档）"。处置：＿＿

### 低-4 TX_RING_ALIAS 文档的归档引用未限定路径

- 文档在本目录（`occ_ab_20261130/`），但 §3j–§3q 引用的 `build_fail_0x4F_guardv2/`、
  `build_fail_0x5{2,3,4,5}_*/`、`build_abort_0x50_synthsta/`、`bits/wrapper_p4_0x4C.bit`
  与两个 patch 均在**上一级** `p11_synfix_20261105/`；§5 原件节也未收 0x4F–0x55 归档与补丁。
  按文档相对路径找不到。处置：＿＿

## 5. 边界与未做

- 未重跑任何构建、未上板；审查全程只读（唯一执行动作 = §2 的单元仿真重跑与 ssh 只读命令）。
- §3j"0x4F 隔离位流被一次误触发的重复构建清掉"：盘上无副本与声明一致，但重复构建事件本身
  无独立证据（不影响结论——该位流本就禁烧）。
- v1 单元门 14/14（0x50 时代）为历史声明，未重跑（已被 v3 的 16/16 取代）。
- §3i 的 R1 功能不充分论证与 R4 口径订正属**推理链**（事实核 #6/#7）：前提（环寻址、rb_id 借走）
  均已在 xr15/本轮核实，推理本身本审查认可，但它不是板级直接测量。
