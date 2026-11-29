# P11 APP8 时序攻坚：8×app 独立时钟域 + CDC（实施级设计件 v5）

- 日期：2026-10-29（v1–v4 同日；**v5 = 第三轮独立对抗审查 V4-01…V4-27 回灌 + 实施回写**）
- 状态：**设计件 v5（RTL 已实施；0x36 构建进行中；未上板）**。v5 已按四级审查逐条改字：
  ① `%TEMP%/bridge/xr12/REVIEW_APP8_CDC.md`（高 2 / 中 4 / 低 6）；
  ② 独立复审 #1 F1–F17（阻断 1 / 高 3 / 中 7 / 低 6）；
  ③ **独立复审 #2 H1–H5 / M1–M9 / L1–L4（高 5 / 中 9 / 低 4）**（v3 未通过；`REVIEW.md` §6）；
  ④ **独立复审 #3 V4-01…V4-27（阻断 1 / 高 6 / 中 9 / 低 11）** —— 处置见 **§11**。
  ⚠️ 第三轮裁定"v4 未闭合、不能进实施"；本轮按用户 2026-10-29 指令「逐个修复 → 上板验证」
  先修阻断/高 7 条（其中 V4-01 的 RTL 本已正确、§3 文字写反），**其余逐条落处置**后再构建。
- 上游：`../p11_app8_contract_20261027/NEXT_TIMING_STUDY.md`（研究件，方案 A）
- 触发：0x34 构建轮 = **1 次模块解析门失败（#1，无档案）+ 4 次时序门构建（#2–#5，均有 `FAILURE.md` 档案）**；
  最好 = `Congestion_SpreadLogic_high` **−0.205 / 5,162**；策略/布局搜索已关闭
- 目标：把 8×app（15,328 LUT / 5,956 FF）移出 `dp_clk` 的时序与拥塞竞争，使 DP 的 WNS 回到
  0x33 量级（+0.008），从而让 OCC A/B（本设计的 0x36/0x37）有可烧的位流
- 非目标：不改 8×12KB 合同、不改 `app_pattern`、不改 `win_pool_mgr`、不改 OCC 语义、
  不修 F6/F14/F18（见 `DESIGN_OCC_V6.md` §6.9）
- ⭐ **与上游方案 A 的偏离（v2 显式声明，L-3）**：① TX/RX FIFO 深 **512→256**（一帧 183 字已够）；
  ② 事件 FIFO 深 **8→16**（H-2 复位窗重放需要）；③ **不含 `app_multi8` pblock** ——
  理由 = build_fail2 实测 pblock 反噬（−0.644 / 13,282 vs −0.337 / 6,642）+ CDC 后 DP↔app
  已无时序关系，pblock 不再是收益前提；若 CDC 后 DP 仍差 0.0x ns，再把 pblock 作为
  **独立输入**评估（不是 v4 的一部分）。
- ⭐ **OCC A/B 取代声明（F16）**：原计划 0x34（OCC=0）/0x35（OCC=1）**从未产出可烧位流**
  （#2–#5 全部 TIMING_FAIL）⇒ **本设计把 A/B 改为 0x36/0x37**；`build_p7b_ku5p.tcl:88`
  的"1 = 0x35 修复臂"注释在实施时同步订正。

---

## 0. 一句话方案

新增 **`clk_app`（第二 MMCM，156.25 MHz，输入 = 现有 `clk_in_100`）**，把
`app_multi8`（含 mux/demux/close arb）整体搬进该域；DP↔app 之间只保留
**2 条 77-bit AXIS 异步 FIFO + 事件/close 小 FIFO + `app_tx_ready` 逐位 2FF +
统计快照握手**；`clk_app` 与 `dp_clk` 用 **`set_false_path` 双向**摘出时序（不改现有
`set_clock_groups`）；功能复位沿用“异步置位/同步释放”，CDC FIFO 两侧复位**都用板级
`reset_n`**（P6B 硬规则）。

---

## 1. 为什么不是在 `dp_clk` 里继续挤

| 输入（同一 RTL） | WNS | setup 端点 | 最差族 |
|---|---|---|---|
| ExtraTimingOpt | −0.337 | 6,642 | `u_tcp_tx2/u_fifo_b → u_tcb2/rcv_nxt CE` |
| + pblock（左下） | −0.644 | 13,282 | 同族（pblock 反噬） |
| Congestion_SpreadLogic_high | −0.205 | 5,162 | `u_tcp_tx/bank_rdy → app/tcb CE` |
| Performance_NetDelay_high | −0.886 | 14,630 | `u_tcp_tx/u_fifo_a → u_tcb/snd_nxt CE` |

- 0x33（2 app，同族 **+0.008**）→ 0x34（9 app）的边际 ≈ **0.345 ns / 7 app**。
- #4 的最差 10 条里，**同一根 `u_tcp_tx/bank_rdy_reg[1]_replica` 同时打 TCB 写使能与 app 的
  TX CE** —— 这正是 CDC 能**整族删除**的路径（跨域后 DP↔app 不再有时序关系）。
- 布局实验（pblock #3 / NetDelay #5）已证伪“换个摆法就能过”；剩下的只有**域隔离**或**降面积**。
- **档案口径（L-2）**：`build_fail1/` = #2（Extra）、`build_fail2/` = #3（pblock）、
  `build_fail3/` = #4（Spread）、`build_fail4/` = #5（NetDelay）；**#1 是模块解析门失败**
  （`app_close_arb8=0` 合法常数折叠被旧门误判；无位流、无时序报告、未归档），不计入上表。

---

## 2. 时钟方案（关键决策）

### 2.1 选定：第二 MMCM，输入 = 现有 `clk_in_100`

- 新模块 `rtl/app_clk_gen.v`：输入 `clk_in_100`（`clk_gen_p6b` 的 BUFG 输出，已有端口）、
  `rst_ext`；输出 `clk_app`（156.25 MHz）、`locked_app`、`rst_app`（**高有效**，异步置位/4 拍
  同步释放）。**包装层取反为 `app_rst_n`**（低有效，§4.1/§4.3 用后者；F13 统一极性命名）。
- 参数与 `clk_gen_p6b` 完全一致：`CLKFBOUT_MULT_F=12.500` / `DIVCLK_DIVIDE=1` /
  `CLKOUT0_DIVIDE_F=8.000` / `CLKIN1_PERIOD=10.000`。
- 为什么不是“同一 MMCM 的 CLKOUT1”：同源锁相、相位确定 ⇒ 不能诚实地当异步域。
- 为什么不是 `pcie_axi_aclk`（≈250 MHz）：数据面不应依赖 PCIe 链路/时钟；且 app 内部
  路径在 250 MHz 下要重新收时序（收益不确定）。
- 为什么不是直接用 `clk_in_100`（100 MHz）：mux 是 8 B/cycle ⇒ 聚合上限
  **6.4 Gbps**，丢掉 8 连接 10G 的产品目标。
- 为什么**不改 `clk_gen_p6b`**（2026-10-29 现核）：它是共享件 —— 构建主件 **1 处**
  （`board/wrapper_p4.v:990`）+ 专用单元门 **4 例**（`tb/tb_clk_gen_p6b.v:109/120/132/144`）
  + probe 工程 4 件（`board/ku5p_probe/clkgen_p6b/`）+ `sim/aliasgate/_selftest` 与
  `sim/f3_resync` 夹具副本；`_proj_10g/notes/` 下是历史副本（不编译）。
  ⚠️ **`sim/p6e_pcie/tb_p6e_pcie_counters.v` 与 `sim/f3_resync/tb_f3_resync.v` 只在注释里
  提到它、不是例化**（grep 命中 ≠ 例化）。本设计要求该文件**逐字节不变**；新模块只吃它已有的
  `clk_in_100` 输出 ⇒ **既有模块零改动、零回归**。

### 2.2 约束：只加 `set_false_path`，不动现有 `set_clock_groups`

新增 `board/ku5p_p7b_app8_cdc.xdc`（**只在该构建加入**，`used_in_synthesis false`）：

```tcl
# clk_app ↔ dp_clk：唯一跨域连接全部是 CDC（FIFO/2FF/handshake）⇒ 双向 false_path。
# ⚠️ 不写 set_clock_groups：clk_app 是 sys_clk_100 的 generated clock，若用
#    -include_generated_clocks 重组，会有“同一 clock 进两个 group”的风险。
# ⚠️ 必须是综合后的层次名（generate 块会被保留为实例名的一部分）：
set app_clk_c [get_clocks -of_objects [get_pins u_appclkgen/g_real.u_mmcm/CLKOUT0]]
set dp_clk_c  [get_clocks -of_objects [get_pins u_clkgen/g_hw.u_mmcm/CLKOUT0]]
set_false_path -from $app_clk_c -to $dp_clk_c
set_false_path -from $dp_clk_c  -to $app_clk_c
```

- ⛔ **0x36 构建 #1 失败（已归档 `build_fail1_0x36/`）**：XDC 初版用了源码级名字
  `u_*/u_mmcm/CLKOUT0`，综合后 MMCM 在 generate 块里 ⇒ `12-508` + `12-4739`，
  两条 `set_false_path` 被丢弃。实测名（synth DCP 查询 = `sta/query_mmcm.tcl`）=
  `u_appclkgen/g_real.u_mmcm/CLKOUT0` / `u_clkgen/g_hw.u_mmcm/CLKOUT0`；已改正并重建。
- 仍保留 `ku5p_p7b_cdc.xdc` 的四域 async group（clk_app 因是 sys_clk_100 的派生，
  自动留在第一组 ⇒ 对 pcie/gt 仍是 async）。
- **门（V4-08 订正：分类字符串是空判据）**：`P11_APP8_CDC_GATE` 的主判据 = **定向无路径见证**：
  `report_timing -from [get_clocks clk_app] -to [get_clocks dp_clk] -max_paths 1` **为空**
  （反向同理），**且** impl 日志无 `12-4739`。必须配**负对照**：同一构建先不加本 XDC（或临时注释）
  跑一次，证明该对确实会出现路径 ⇒ "空"才有判别力。`report_clock_interaction` 只作辅助/登记，
  **不得当唯一判据**（两钟同在 sys_clk_100 组时本来就是 "Timed (safe)"，丢约束也不报 unsafe）。
- **组成员断言（V4-27）**：`report_clocks`/`get_clocks -include_generated_clocks sys_clk_100`
  必须包含 `clk_app`；若自动派生关系不成立（clk_app 不在第一组），必须显式把它加进第一组并
  登记 —— 否则 app↔pcie/gt 会变成未约束的 Timed (unsafe)，而本 XDC 只覆盖 dp↔app。门里加一条
  `P11_APP8_CDC_CLKAPP_IN_GROUP = 1` 的硬判据。
- ⚠️ `set_false_path` 会摘掉**所有**该对时钟的路径 ⇒ 必须先做 **§3** 的边界普查，
  任何“没有同步器的跨域”都必须在实施前消灭。

---

## 3. 边界清单（CDC 的全部内容）

`app_multi8` 的对外接口（`rtl/app_multi8.v:16-79`）逐条处置：

| 信号 | 方向 | 位宽 | CDC 方案 | 说明 |
|---|---|---|---|---|
| `m_tdata/tkeep/tvalid/tready/tlast/tid` | app→DP | 77 | **`fifo_async` WIDTH=77 DEPTH=256 FWFT=1** | 一帧最大 1460 B = 183 字 < 256 ⇒ 整帧可入 |
| `rx_tdata/tkeep/tvalid/tready/tlast/tid` | DP→app | 77 | 同上 | DP 写侧受 `rx_stall` 门控（见 §4.4） |
| `ev_up/ev_down/ev_slot` | DP→app | 6 | **`fifo_async` WIDTH=6 DEPTH=16 FWFT=1** | 写 `(ev_up\|\|ev_down)`；读侧 `ev_up=!empty && dout_up && app_rst_n`（同沿门控，H1），每拍弹一个 |
| `close_req/close_id` | app→DP | 5 | **`fifo_async` WIDTH=5 DEPTH=16 FWFT=1** | 深度 16 > 最大 8 连接；溢出用 `drop_cl` 记 W97[3]（F1） |
| `app_tx_ready[15:0]` | DP→app | 16 | **逐位 2FF**（`ASYNC_REG`） | 电平；每连接独立，无跨位语义 |
| 统计 10×32 + `stat_close_pend_max[3:0]`（**hold**）+ `led[3:0]`（**独立 2FF**） | app→DP | — | **hold + toggle 握手**（见 §4.5） | 相干快照；LED 不进 hold；`close_pend_max` → W97[19:16]（L-4/L4） |
| `i_bad_frame[127:0]` | — | — | 常量 `0`（板级） | 不需要 CDC |
| `locked_app` | app→DP | 1 | **2FF**（`ASYNC_REG`） | W97[5] 当前值 / `app_alive` 判据（H2） |
| `app_rst_n` 沿 | app→DP | 1 | 2FF 后**下降沿检测** | W97[6]（armed，H5；H2） |
| 统计 `req`/`ack` toggle | DP↔app | 2 | **双向 2FF toggle**（`ASYNC_REG`） | §4.5 相干快照握手（H2） |
| `drop_cl`（close 丢失粘滞） | app→DP | 1 | app 域粘滞 → **2FF** | W97[3]（H2） |
| `dbg_inst_mismatch[255:0]` | app→DP | 256 | **app 域按槽 OR 归约 + 粘滞 → 2FF** | **不是空接**（V4-01）：`mm_sticky[i] = \|core_dbg_inst_mismatch[i*32+:32]`，2FF 到 DP 驱动 W97[15:8]（§4.6） |
| **空接端口 7 个** | — | — | 经 CDC 包装**保持空接** | `active` / `act_id` / `done` / `dbg_lfsr` / `stat_arb_frames` / `stat_rx_orphan_frames` / `stat_rx_orphan_bytes`（`stat_close_pend_max` 例外：接 W97，L-4；`dbg_inst_mismatch` 已改为上表的见证源，V4-01） |

**统计列表**（与快照/状态行现有消费点一致，共 10×32 + 4 位）：`stat_tx_bytes` ·
`stat_tx_frames` · `stat_rx_bytes` · `stat_mismatch` · `stat_frmwait_cyc` ·
`stat_bp_cyc` · `stat_up_ev` · `stat_sw_req` · `stat_sw_apply` · `stat_up_pend` ·
`stat_close_pend_max[3:0]`。

---

## 4. 实施结构

### 4.1 新模块 `rtl/app_multi8_cdc.v`

对外端口 = **DP 侧**（名字与现 `u_app` 完全一致，wrapper 只换例化名）：

```
dp_clk, dp_rst_n, reset_n,            // reset_n = 板级复位（CDC FIFO 两侧都用它）
app_clk, app_rst_n,                   // 来自 app_clk_gen
ev_up, ev_down, ev_slot[3:0],
m_tdata[63:0], m_tkeep[7:0], m_tvalid, m_tready, m_tlast, m_tid[3:0],
app_tx_ready[15:0],
close_req, close_id[3:0],
rx_tdata[63:0], rx_tkeep[7:0], rx_tvalid, rx_tready, rx_tlast, rx_tid[3:0],
rx_stall,                             // 0x08 bit2（DP 域，2FF 已在 wrapper）
stat_*（10×32 + close_pend_max[3:0]）, led[3:0],
cdc_status[31:0]                      // → W97（见 §4.6）
```
⚠️ **例化差异（V4-17，"只换例化名"只指数数据端口名）**：`i_bad_frame[127:0]` 在包装
**内部**恒 tie 0（板级恒 0，wrapper 不再传）；`active/act_id/done/dbg_lfsr/
stat_arb_frames/stat_rx_orphan_frames/stat_rx_orphan_bytes` 保持空接；**新增**的
`dp_clk/dp_rst_n/reset_n/app_clk/app_rst_n/locked_app/cdc_status` 是时钟/复位/见证端口。
`dbg_inst_mismatch` **不是空接**（V4-01，见 §3）。

内部：

```
u_core : app_multi8 (.clk(app_clk), .rst_n(app_rst_n), ...)
u_tx  : fifo_async #(WIDTH=77, DEPTH=256, FWFT=1)  // wr=app_clk, rd=dp_clk
u_rx  : fifo_async #(WIDTH=77, DEPTH=256, FWFT=1)  // wr=dp_clk, rd=app_clk
u_ev  : fifo_async #(WIDTH=6,  DEPTH=16,  FWFT=1)  // wr=dp_clk, rd=app_clk
u_cl  : fifo_async #(WIDTH=5,  DEPTH=16,  FWFT=1)  // wr=app_clk, rd=dp_clk
```
⚠️ **命名（L4）**：包装层内部接 `app_multi8` 核的信号必须改名（如 `core_m_tvalid/core_m_tready/
core_rx_*`），**不得与对外端口 `m_tvalid/m_tready/rx_*` 同名** —— 否则一个网被两个驱动源争用。

**TX 映射**：
```
wr_en = m_tvalid && !full;  din = {m_tkeep, m_tlast, m_tdata, m_tid}  // 77 bit
m_tready = !full
// 无 drop 计数器：wr_en 与握手接受式（valid && !full）**同式** ⇒ 结构上不丢字；
// `src && full` 对遵守反压的源只是 stall 计数，不是丢字（v4 收紧，见下）。
// DP 侧：
s_axis_tvalid = !empty;  {tkeep,tlast,tdata,tid} = dout;
rd_en = s_axis_tready && dp_rst_n;   // F8：DP 功能复位期间不得弹字
```
**RX 映射**：
```
wr_en = eco2_tvalid && !full && !rx_stall;  din = {eco2_tkeep, eco2_tlast, eco2_tdata, eco2_tid}
eco2_tready = !full && !rx_stall
// 同样不设 drop 计数器：wr_en 与握手接受式同式；`src && full` 是 stall 计数，不是丢字。
// app 侧：
app_rx_tvalid = !empty;  tready → rd_en
```
⚠️ **F1（阻断项修法，v4 再收紧）**：`fifo_async` 的 `ovf_pulse = wr_en && full` 在本设计里
**结构性恒 0**（`wr_en` 已带 `!full`）⇒ **不得把 `ovf_pulse` 当见证**。
- **事件 / close**（无 ready 的源）：`drop_ev` / `drop_cl` = `src_valid && full` 是**真实丢失**，
  在各自写域置粘滞（W97[2]/[3]）。
- **TX / RX**（有反压）：`src_valid && full` **不是丢字**（源会保持字等 `full` 落下）⇒
  **不设 drop 计数器**；不丢字由"`wr_en` 与握手接受式同式"保证，用**静态门**核对两条
  表达式，不用计数器（否则是 stall 计数/空判据）。
**事件映射（v2：H-2 复位窗语义 = 重放）**：
```
wr_en = (ev_up || ev_down) && !full;  din = {ev_up, ev_down, ev_slot}
drop_ev = (ev_up || ev_down) && full;     // DP 域（写侧）→ W97[2]：事件丢失
// app 侧（FWFT）：
rd_en = !empty && app_rst_n;              // H1：弹出与核处理同一沿
ev_up_app   = !empty && dout[5] && app_rst_n;
ev_down_app = !empty && dout[4] && app_rst_n;
ev_slot_app = dout[3:0];
```
- **复位窗语义 = ① 重放**（H-2 要求显式二选一）：
  - app 功能复位期间 `rd_en=0` ⇒ 事件留在 FIFO，不在复位期被空转弹掉；
  - 复位释放后按原顺序重放；**弹出与核的处理在同一沿**（`rd_en` 与 `ev_*` 同时受
    `app_rst_n` 门控）⇒ 释放沿**恰一次**、复位期 **0 次**（H1：v3 的 `app_rst_n_q`
    会造成"释放沿重复投递 / 断言沿静默丢事件"，已删）；
  - **边界**：重放只保证"复位窗内及之后"的事件不丢、顺序不变。**复位前已 ESTAB 的连接状态
    无法由事件流恢复**（app 状态已清零）⇒ 产品语义 = **该口全部连接重连**；板级该轮按
    W97[6] 作废（§7）。
  - **满的处置**：事件写侧无反压（`app_ctrl` 的事件输出没有 ready）⇒ 复位窗内 >16 事件会满；
    **`drop_ev = src_valid && full`** 置 W97[2]（故障见证，F1 修法）。一旦 [2] 置位 ⇒
    事件流不完整 ⇒ 同样"全部重连"（= 重烧后整机复位，F3），该臂作废。
  - **为什么不选 ② 丢弃（v1 现状）**：丢弃 = 静默脱同步、无见证、P9 互核恒等式断裂。
- ⚠️ 事件是**脉冲**：读侧每拍弹一个，脉冲宽度 = 1 个 app 拍（与今天 DP 拍的单拍脉冲等价；
  app_pattern 的事件逻辑是边沿/条件采样，已在现有 TB 覆盖）。
- ⚠️ 同拍 `ev_up && ev_down` 是**结构性不可达**（`app_ctrl` 的 `o_ev_up/o_ev_down` 是
  if/else 互斥寄存器输出，M-3）⇒ 单字 `{up,down,slot}` 格式仍保留，但 TB 不写该不可达判据。
- 配套 TB：**C10**（复位窗 N≤16 事件 ⇒ 释放后全部按序重放；N=17 ⇒ W97[2] 置位）。

**close 映射**：
```
wr_en = close_req && !full;  din = {close_req, close_id}
drop_cl = close_req && full;                 // app 域 → W97[3]：close 丢失
// DP 侧：close_req_dp = !empty && dout[4]; close_id_dp = dout[3:0];
//         rd_en = !empty && dp_rst_n;         // F8：DP 复位期间不得弹掉 close
```
⚠️ 若 `full`，`close_req` 会丢 ⇒ 用 `drop_cl` 记 `cdc_status[3]`；深度 16 > 8 连接，
正常不可达满（app 在 reset 时另说，见 §6）。

### 4.2 复位策略（必须按 P6B 硬规则）

- **CDC FIFO 的 `wr_rst_n` / `rd_rst_n` 全部接板级 `reset_n`**（同一代）——
  与 `u_rxcdc/u_txcdc` 完全一致；`mmcm_locked` **绝不进 FIFO 复位**。
- `app_multi8` 的功能复位 = `app_rst_n`（`~locked_app | rst_ext` 的 4 拍同步释放）。
- `dp` 侧功能复位 = 现有 `dp_rst_n`。
- ⚠️ **残余（登记，不修；v4 按独立复审 F3/F8/M9 改写）**：`locked_app` 单独失锁 ⇒ app 功能复位
  而 FIFO 不复位（与 F-3 的 dp 失锁同类）：
  1. **RX**：FIFO 里的在飞字会在恢复后交给已复位的 app ⇒ 图案相位断一次；产品行为 =
     断线重连（M-2 的跨会话残留是它的"正常换流"版本，见 §8.1）。
  2. **TX 半帧（Q8/F3，结构性可达）**：若 app 在一帧中途复位，TX FIFO 里可能留下
     **无 `tlast` 的半帧**；消费者是 **`tcp_tx_frame` 的 `RX_IDLE` 活帧收字分支**（`TCP_TX_OVL`；`recv_first=1` 起，V4-10 订正）
     `rtl/tcp_tx_frame.v:1442-1477`；`S_RECV` 是串行分支 `:2681`，**板级不编译**）。
     **唯一出口 = `tlast`**；`len_over` 只决定 `tlast` 拍是收帧还是中止 ⇒ **无帧超时/abort**。
     后果：① wedge（等不到 tlast）；② 若复位后重放/新事件把**另一条连接**的帧接上，
     `f_conn/f_seq` 已在 `recv_first` 拍锁旧连接 ⇒ 合成为**旧 tid/旧 seq + 新载荷**的帧
     （长度 ≤1500 时 `len_over` 拦不住）⇒ **跨连接错帧**。触发条件 = app 复位时任一
     app_pattern 有在飞帧。**v4 处置 = 登记残余 + 硬规则**（观测到 [6] ⇒ 停流、作废、重烧）；
     有界恢复（`app_tx_abort` / `S_RECV` 按 `rst_req` 中止）**另开设计，不在 v4**。
  3. **DP 功能复位（F8，对称残余）**：`dp_rst_n` 期间 app 仍可写 TX FIFO，而 DP 读侧若不受
     门控会把字弹进复位中的 pipe / 把 close 弹掉 ⇒ 丢帧、漏关。**v4 处置 = 降低损失 + 见证，
     不是修复**：DP 侧读使能加 `dp_rst_n` 门控（§4.1 的 `rd_en=...&&dp_rst_n`）可阻止复位
     期间**新弹**字；但复位前已进入 `tcp_tx_frame` 的帧仍会丢、FIFO 剩余半帧仍可能被当新帧
     首字消费 ⇒ **半帧/丢帧仍会发生**。[20]（armed）只让该轮作废；**硬规则 = [20]=1 ⇒
     停流、作废、重烧重跑**。
  4. 板级读数必须按"该事件未发生"口径写（W97 的 `app_rst_seen` 粘滞位提供见证）。

### 4.3 `app_tx_ready` 逐位 2FF

```
// DP 侧先打一拍（F6）：app_ctrl 的 app_tx_ready 是组合减法+比较，直接跨域会带毛刺，
// 且 set_false_path 后它将完全不被时序分析；寄存后 DP 域仍有可分析的端点。
always @(posedge dp_clk or negedge dp_rst_n)
  if (!dp_rst_n) app_tx_ready_dp_r <= 16'd0;
  else           app_tx_ready_dp_r <= app_tx_ready;

// app 侧逐位 2FF（16 位 = 16 条独立链）：
reg [31:0] ready_sr;   // 2×16（F12：必须 32 位，16 位写法会截掉 src[15]）
always @(posedge app_clk or negedge app_rst_n)
  if (!app_rst_n) ready_sr <= 32'd0;
  else            ready_sr <= {ready_sr[15:0], app_tx_ready_dp_r};
assign app_tx_ready_app = ready_sr[31:16];
```
- 逐位（不是整字）同步；每位单独变化、互不依赖；延迟 = DP 1 拍 + app 2 拍。
- ⚠️ **位宽（F12）**：`ready_sr` 必须 32 位；16 位写法会把 `src[15]` 截掉。
- TB 必须用逐位 walk-1 验证 16 条链各自独立、无错位。

### 4.4 RX 停读钩子（测试专用）

- 保留 wrapper 里 `pcie_scratch[2]` 的 2FF（DP 域），但**只门控 CDC RX FIFO 的 DP 写侧**：
  `wr_en`/`eco2_tready` 都带 `!rx_stall`。
- **wrapper 编辑点（F10）**：现 `board/wrapper_p4.v:1596/1600` 在源头上把
  `app_rx_tvalid` 与 `eco2_tready` 都门了 `!app_rx_stall` ⇒ 必须改成：
  - `eco2_tvalid`（raw）进入 CDC 包装；stall 门**只在 CDC 包装的 RX 写侧**施加；
  - `eco2_tready` 由 CDC 包装回驱（`!full && !rx_stall`）；
  - 否则包装层里的 `&& !rx_stall` 是冗余，**变异 #2（只门 tready 不门 wr_en）行为无差别
    ⇒ 空变异**。
  - ⚠️ **只在 `ifdef P11_APP8_CDC` 内改**：非 CDC 的 `P11_APP8` 构建必须保留现有
    `eco2_tvalid && !app_rx_stall` / `app_rx_tready && !app_rx_stall`（否则 0x33 之后的
    非 CDC 构建会失去停读钩子，M5）。
- 目的仍是把 **echo FIFO（128 KB）** 灌满（W62 ≥ 12,288 的前件）；CDC FIFO 只装
  已从 echo FIFO 取出的字（≤ 256 字 = 2 KB），不影响 W62 语义。
- **停读不是瞬时（F15）**：停读后 app 仍会把 CDC RX FIFO 里已有的字消费完（**最多 ≤256 字
  = 2 KB**）才完全停住；若停读落在帧中，FIFO 里还可能有半帧。W62 前件不受影响（128 KB 缓冲），
  但板级判读不得把"停读"当成"立刻零消费"。

### 4.5 统计快照（相干性）

- app 域：10×32 + `close_pend_max[3:0]`（共 **324 位**）计数器；收到 req toggle 后，**一拍内**把全部字段锁进 `hold`，
  再翻 ack toggle。
- DP 域：每 1024 个 `dp_clk` 发一次 req toggle（≈6.55 µs 一次）；看到 ack 翻回后，
  把 `hold` 一起锁进 `shadow`（DP 域），快照/状态行读 `shadow`。
- 超时（如 4096 拍无 ack）⇒ 保持上次 `shadow`，置 `cdc_status[7]`（粘滞）。
- 成本：app 324 FF + DP 324 FF + 握手 ~30 FF；**LED 4 位走独立 2FF（不进 hold，F7）**；
  `close_pend_max` **随 hold/shadow 一起过 CDC**（不得 4 位直连）。
- 位语义（M-4）：**[4] 是当前位**（恢复后必须自清）；**[7] 是粘滞位**。**v4 取消"[7] 复位伴随
  豁免一次"**（M7）：[7] 已由 `app_alive` 门控，复位窗内不计数 ⇒ [7] 恒为故障见证（§7.1）。
- ⚠️ **不加新快照字也能工作**（读的是 DP 侧 shadow），但 W97 见 §4.6。

### 4.6 W97（CDC 健康字，板级验收必需）

新增 1 个快照字（**NW 97→98**，未实现地址 0x1B4→**0x1B8**）。

**落点（F7）**：W97 必须落 **`p7bdp` 束的槽 53**（`board/wrapper_p4.v:6195-6258` 的
`snap_dout_all`），`SNAP_P7BDP_NW` **53→54**（`:5036-5073` 的 localparam）；
`check_window.py` 的束宽等式与顶端槽号映射必须同步。

| 位 | 语义 | 域 / 见证类别 |
|---|---|---|
| 0 | **`st_req`**（stats 请求 toggle，每 1024 `dp_clk` 翻一次，~6.55 µs；原保留 0）—— §0-80 H1 判别仪器；**不是故障位**，判据 = 两次触发快照间应翻转 | DP 域寄存器；观测 |
| 1 | **`st_ack_sync[1]`**（app 侧 stats ack 的 DP 同步值；原保留 0）—— §0-80 H2 判别仪器；正常应跟随 [0]（有界滞后） | DP 域寄存器；观测 |
| 2 | 事件 FIFO 写被丢弃（`drop_ev`，事件丢失） | **DP 域**（写侧，F5）；**故障** |
| 3 | close FIFO 写被丢弃（`drop_cl`，close 丢失） | app 域 → 2FF；**故障** |
| 4 | 统计 stale（当前；生成规则见下） | DP；**当前位** |
| 5 | `locked_app` 同步值（当前） | DP；**当前位** |
| 6 | `app_rst_seen`（**armed** 后 app 复位曾发生） | DP；**复位见证** |
| 7 | 统计握手超时（**app_alive 门控**） | DP；**故障** |
| 15:8 | **per-slot（自 app 复位起）mismatch 出现过**（粘滞；**不是 per-connection**，V4-26）：bit 8+i = app 实例 i 的 `dbg_inst_mismatch[i*32 +:32] != 0` | app 域粘滞 → 2FF；**观测**（H3） |
| 19:16 | `stat_close_pend_max[3:0]`（随 stats hold/shadow 过 CDC） | app→DP；观测 |
| 20 | `dp_rst_seen`（**armed** 后 DP 功能复位曾发生） | DP；**复位见证**（F8） |
| 31:21 | **CDC RX FIFO 写域占用** `dbg_occ_w`（9 位，零扩到 11 位）—— **采样时刻的实时值，非粘滞**（V4-02） | DP 域；**活动性观测**（**不是残留长度见证**；残留长度无直接仪器，见 §8.1） |

- **[4] 的生成规则（V4-12，与 RTL 逐字一致）**：`[4] = st_stale` = **当前一轮** stats 请求
  发出后等到 ack 超过 **4096 个 `dp_clk`**（`st_to` 计满）；`[7] = st_to_sticky` = 曾发生过
  超时。**"一帧" = 一次主机快照读（`snap_req`）**；判据里的"连续两帧为 1"要求两次读之间
  ≥ 一个 1024 拍刷新周期（否则同一个 stale 事件会被读两次，是重复计数）。
- **F1 修法（阻断；v4 收紧）**：**不使用 `fifo_async.ovf_pulse`** —— 它与本设计的
  `wr_en = src && !full` 互斥（`ovf_pulse = wr_en && full ≡ 0`）⇒ 恒 0。仅**事件/close**
  （无 ready 的源）设 `drop_ev` / `drop_cl`（W97[2]/[3]），在各自写域置粘滞；**TX/RX 不设
  计数器** —— `src && full` 是 stall 计数、不是丢字，其不丢字由握手同式 + 静态门保证（§4.1）。
- **F2 修法（可执行性）**：
  - **arming 与复位域（H5 写死；V4-09 扩到同步链）**：arming 计数器与 [6]/[20] 的粘滞位
    **只由板级 `reset_n` 复位**（`reset_n` 异步置位 / DP 域同步释放），**不得**接
    `app_rst_n` / `dp_rst_n`；**同一句覆盖全部同步链与 prev/history 寄存器** ——
    `app_rst_sync` / `locked_sync` / `arm_cnt` / `app_rst_prev` / `app_rst_seen` /
    `dp_rst_prev` / `dp_rst_seen` / `drop_ev_sticky` / `drop_cl_sticky` / `drop_cl_sync` /
    `mm_sticky` / `mm_sync0/mm_sync` / `led_sync0/led_sync` 一律用 `reset_n` 派生的域同步
    复位（RTL = `rstn_dp_board` / `rstn_app_board`）。**若 prev 寄存器被 `dp_rst_n` 清零，
    断言沿上 prev=0 ⇒ [20] 结构性恒 0**（[6] 同理）—— 这是本条要钉死的失效形态。
    arming 计数 = `reset_n` 释放后 ≥1024 个 `dp_clk` 拍。
  - **沿检测（H5 写死）**：`[6]` = 对 `app_rst_n` 的 **DP 同步值**做 **1→0 下降沿**检测
    （armed 后）；`[20]` = 对 `dp_rst_n` 做 1→0 下降沿检测（armed 后）。**不是低电平采样**
    —— 否则 MMCM 锁定（几十–数百 µs ≫ 6.55 µs）期间就会置位，基线永不满足。
  - **无 clear 位**：不新增寄存器。**硬规则 = 观测到 [6]=1 / [20]=1 / [5]=0 ⇒ 立即停流、
    该轮作废、必须重烧重跑**（重烧 = 整机复位 = 连接全部拆除；这也是"全部重连"的
    **执行机制**，F3）。**删除 v2 的"无法重跑则重开窗"分支**（粘滞位无法回 0，该分支必败）。
  - **[7] 门控**：超时计数器仅在 `app_alive`（`app_rst_n` DP 同步 + armed）时计数 ⇒ app 复位
    窗内不会置 [7]；[7] 只表示"app 活着但不响应"。**v4 删除 §4.5 的"[7] 复位伴随豁免一次"**
    （与 §7.1 冲突，M7）。
- ⚠️ **判据分层（H-1 / M-4）**：故障见证 = **[2]/[3]、[7]**；复位见证 = [6]、[20]；
  当前位 = [4]/[5]。板级判据 = §7.1；不得再写"任何粘滞位 = FAIL"。
- 成本 ≈ 96 FF/字（`snap_cdc.hold_b` 32 + `dout_a` 32 + `snap_words_r` 32）+ drop/arming
  ≈ 30 FF + `app_tx_ready` DP 寄存器 16 FF。
- **读侧必须链式同步（F7 扩）**：
  - `apply_readside ... --bid 0x36`（NW 98 / UNIMPL 0x1B8）；`p7b_snap.sh` 用
    `NW=98 UNIMPL_ADDR=0x1B8`；
  - **MIR 四字随 NW 平移**：NW=97 时 `MIR_STATUS=0x1A4 … MIR_DMA_CNT=0x1B0`；NW=98 时
    **全部 +4 = 0x1A8 … 0x1B4**（v2 只写了 UNIMPL，漏了这四格）；
  - `_proj_pcie/p7b_biz/p7b_mir_dump.cpp:157` 仍硬编码 NW=71 代的
    `0x13C/0x140/0x144/0x148` ⇒ **本批不用/重指**，不得照跑；
  - `tb_biz_win` 的 `NW` 是 localparam ⇒ **一个二进制只能验一套几何**；本批要求
    `+define+NW=98` 参数化（或编译两份变体），否则"两种几何都过"是空话。

---

## 5. 实施清单（逐文件）

### 5.1 新增

| 文件 | 内容 |
|---|---|
| `rtl/app_clk_gen.v` | 第二 MMCM + BUFG + `locked`/复位同步；`SIM_BYPASS` 参数供 TB |
| `rtl/app_multi8_cdc.v` | §4.1 的 CDC 包装（含统计握手、W97 状态） |
| `board/ku5p_p7b_app8_cdc.xdc` | §2.2 的两条 `set_false_path`（只在该构建加入） |
| `sim/p11_app8_cdc/run_tb_app_cdc.bat` 等 | 单元门（§6） |

### 5.2 修改

| 文件 | 改动 |
|---|---|
| `board/wrapper_p4.v` | `P11_APP8` 分支里：`ifdef P11_APP8_CDC` ⇒ 例化 `u_appclkgen` + `app_multi8_cdc`；`else` ⇒ 现有 `app_multi8`（**逐字保留**）。**`:1596/1600` 的 `rx_stall` 双门改为"raw `eco2_tvalid` 进包装、tready 由包装回驱"**（F10）。快照：W97 → **`p7bdp` 槽 53 / `SNAP_P7BDP_NW 53→54`**；`NW` 97→98（宏分支，见 §5.3） |
| `board/build_p7b_ku5p.tcl` | 新 env `P11_APP8_CDC`（默认 0；=1 需 `P11_APP8=1 && P11_DUAL && DP_156MHZ && P7B_10G` —— **F13：`clk_in_100` 在 `ifdef P7B_10G` 内**）；加 define；加 CDC XDC；快照几何检查（W97）；模块解析硬门加 `app_clk_gen`/`app_multi8_cdc`；**`P7B_SNAP_TOP5_CDC` 的 `top_hi` 在 CDC 构建 = 53**（V4-05/V4-15，已实施）；**顺手修 `:88` 的陈旧注释"1 = 0x35 修复臂"（F16）** |
| `_proj_10g/p7b_chain/sim/check_snap_top5_wired.py` | **TOPN 14→15（槽 53..39）**；文本解析器不认 `ifdef` ⇒ 必须加 `--cdc on|off`（或按 `P11_APP8_CDC` 出现自动切）并两套各跑一次，否则 CDC 构建矩阵红/非 CDC 构建假绿（V4-05/V4-16） |
| `_proj_10g/notes/p7b_biz_win/check_window.py` | `nnew_top` 31→32 / `np11_top` 14→15；同上加几何参数（V4-05/V4-16） |
| `_proj_10g/notes/p7b_readside_bid1c_20261011/apply_readside_bid1c.py` | **STAGES 加 0x36/0x37 条目（BID → NW=98 / UNIMPL=0x1B8）**；否则 `--bid 0x36` 在 `:1609` 硬退出（V4-14） |
| `_proj_10g/notes/p7b_biz_win/tb_biz_win.v` | **`NW` 与 `BUILD_ID_V`/期望 BID 都改为 `+define+` 参数化**（`NW`/`BID`；或两份变体）—— 0x36/0x37 的 BID 不是 0x34（F7/L2） |
| `_proj_pcie/p7b_biz/p7b_mir_dump.cpp` | 现硬编码 NW=71 代地址（`:157`）；**本批不用/重指**（F7） |
| `board/ku5p_p7b_app8_cdc.xdc` | 仅 CDC 构建加入，`used_in_synthesis false` |
| 读侧 20 文件 | NW 98 / UNIMPL 0x1B8 / W97 标签 |

### 5.3 快照几何的取舍

- W97 只在 CDC 构建有意义。若把 NW 从 97 改成 98 编进**所有**构建，会让 0x34 老位流的
  读侧失效（地址错位）。⇒ **两种方案二选一，必须在实施前定**：
  - **A（推荐）**：**四处同时**由 `P11_APP8_CDC` 宏控制 —— `SNAP_NW`（97/98）、
    `SNAP_P7BDP_NW`（53/54）、`p7bdp_din[53*32 +: 32]` 的 assign、`snap_dout_all` 的槽 53 项；
    读侧按 BID 区分（0x34/0x35 = 97；0x36/0x37 = 98）。风险 = 宏分支的几何必须两套都过门。
  - **B**：CDC 构建沿用 97，W97 只上 LED/不观测；板级验收少一个见证（不推荐）。
- 本设计取 **A**，并把“两种几何都过 `tb_biz_win`/`check_window`”列为门；零回归门必须查
  **CDC=0 ⇒ NW=97 / SNAP_P7BDP_NW=53 / 无槽 53 项**（M6）。

---

## 6. 验证计划（施工前/后都要）

### 6.1 单元 TB（新）

| # | 用例 | 判据 |
|---|---|---|
| C1 | TX 流：随机 `tready`，跨帧 `tlast/tid/tkeep`，长短帧混合 | 逐字等价、帧边界不破、无丢/重 |
| C2 | RX 流：同上，含 `rx_stall` 注入 | 停读后 app **至多再消费 ≤256 字**（CDC FIFO 既有内容），之后零新字；echo 侧 tready=0；恢复后从剩余字逐字续（F15/M1） |
| C3 | 事件：8 槽 up/down 随机、背靠背、FIFO **近满但未满**（同拍 up+down 不写判据；若真满则 W97[2] 置位属预期） | 顺序保持、不丢、每事件恰一拍 |
| C4 | close：8 连接逐个 close、背靠背 | 顺序/ID 保持；**W97[3]=0**（`ovf=0` 是空判据，M2） |
| C4b | **close 满**：阻塞 close FIFO 读侧（或直接注入）17 个 close | **W97[3]=1**；变异 9 必须使本臂红（M2） |
| C5 | `app_tx_ready`：逐位翻转、跨域延迟 **3 拍**（DP 寄存 1 + app 2FF，V4-19 与 §4.3 统一） | 无毛刺、每位独立 |
| C6 | 统计：计数器每拍变化 + req/ack 握手 | 同一次 `shadow` 的所有字段来自**同一 app 拍**（用斜坡编码检验）；超时置 stale |
| C7 | 复位：两域独立复位/偏斜释放/FIFO 两侧同 `reset_n`；**H5 三态**：① `reset_n` 释放后功能复位仍低 >1024 拍 ⇒ [6]=[20]=0；② armed 后功能复位 ⇒ [6]/[20]=1；③ 功能复位在 arming 前释放 ⇒ 不置 | 无陈旧字重现、无死锁；H5 三态逐条 |
| C8 | 时钟比：156.25/156.25（随机相位）、156.25/100 | 全部判据仍成立（验证不依赖 1:1） |
| C9 | 数据/事件交叠：±1~2 拍偏斜 **+ 两个方向的 ≥FIFO 深度长偏斜**（事件先于数据 / 数据先于事件） | 事件顺序不丢、数据逐字、无死锁 |
| C10 | app 复位窗事件重放：N≤16 ⇒ 释放后全部按序；N=17 ⇒ W97[2]；**断言相位**：复位拉低落在 app 沿前/沿后各一次 | 复位期 **0 次 pop**（观测点 = **CDC 事件 FIFO 的层次探针 `dbg_rbin`/`rd_en`**，不是核内计数器 —— 核在复位里计数恒 0 = 空判据，V4-13）；释放后每事件**恰 1 次**；`ev_down` 投递用 TB 对 core 的 `closing/active` 层次探针直接见证。⚠️ **异步断言沿可丢 1 事件**（`app_rst_n` 当 `rd_en` 门控的固有余量）⇒ 由 [6] 作废覆盖，登记不修（V4-13） |
| C11 | 跨会话 RX 残留：快关快开 + FIFO 预填；**用 W97[15:8] 每连接标志 + [31:21] 占用** | ① [31:21] 是**采样时刻实时占用**：只作**活动性见证**（跑流时 >0），**不设"≤256"判据**（构造性恒真，V4-02）；② 换流槽的 [15:8] 位**允许**置 1 且该连接余下**持续（≈255/256）失配**（预期，排除内容判据）；③ **未换流槽的位必须相对本臂基线（delta）为 0**（不是绝对 0 —— `mm_sticky` 自 app 复位起粘滞，V4-26）；④ **残留长度本身无直接仪器**（实时值不可回看；登记为未测，V4-02） |

### 6.2 变异门（每个必须红）

1. TX FIFO `wr_en` 去掉 `!full`；2. RX 的 `rx_stall` **只门 tready 不门 wr_en**
（施加点 = CDC 包装 RX 写侧，F10 后才有判别力）；3. 事件 FIFO 丢 `ev_slot`；4. close FIFO
丢 `close_id`；5. **`app_tx_ready` 同步去掉一级（单 FF）或去掉 `ASYNC_REG`**（F11：
"整字 2FF"与逐位 2FF 硬件等价，不能当变异）；6. 统计不做 hold（直连）；7. 统计握手无超时；
8. `set_false_path` 只写一个方向（静态门）；9. **`drop_ev/drop_cl` 改回 `ovf_pulse`**
（F1、**V4-03 订正**：该变异使 W97[2]/[3] 结构性恒 0 ⇒ **C10 的 N=17 与 C4b 都必须红/FAIL**；
若"不红"说明判据无牙，必须修门）；10. **TX/RX 的
`wr_en` 与握手接受式改成不同表达式**（静态门必须红）；11. **源保持契约**：把 `app_pattern` 的
`pw_data/pw_valid` 在 `!m_tready` 时改成不保持（或 TB 强制），**core 侧（`u_app_cdc/u_core` 的
`m_*`）显式 prev 寄存器断言**必须红（M8；**V4-04**：断言点必须在 app 侧 mux→FIFO 写侧，
外层 `m_*` 是 CDC FIFO 读侧、`rd_en=0` 时天然保持 ⇒ 那里的断言是空判据；且本仓 xvlog 默认
不带 `-sv`、`$stable` 全仓 0 命中 ⇒ **用显式 prev 寄存器，不引入 SV 依赖**）。

### 6.3 集成/结构门

- **真 wrapper 全链门（H4，新增）**：`P11_APP8_CDC=1 + P11_APP8=1 + P11_DUAL=1 + P7B_10G=1`
  例化**真 wrapper_p4**，覆盖：TCP app TX/RX 图案逐字节、事件/close 投递、`app_tx_ready`
  生效、`rx_stall` 停读、W97 读回；并入矩阵第 44 门。**这是坑 8 的硬要求**（模块级 TB 绿
  ≠ wrapper 分支正确）。
- **源保持契约（M8；V4-04 订正）**：全链门用**显式 prev 寄存器**（`$stable` 在非 `-sv`
  xvlog 下不可用，全仓 0 先例）：
  **TX 断言点在 `u_app_cdc/u_core` 的 `m_*`（层次探针）** —— `core_m_tvalid && !core_m_tready
  ⇒ 本拍与上拍 {tdata,tkeep,tlast,tid} 相同`（外层 `app_tx_*` 是 CDC FIFO 读侧，FWFT 在
  `rd_en=0` 时天然保持 ⇒ 在外层断言恒真、无判别力）；RX 源（`eco2_*`）在 DP 侧写口断言，
  位置正确。
- `tb_app_multi8` 现有 A/B/C/D 用例在 **CDC 包装**下复跑（时钟比 1:1 + 相位偏移）。
- 结构检查（Tcl/脚本）：
  - `u_app` 的 clock pin = `clk_app`，reset = `app_rst_n`；
  - `u_appclkgen` 存在且 `u_mmcm` 参数 = 156.25；`clk_in_100` 连接在 `P7B_10G` 宏下（F13）；
  - **`P11_APP8_CDC=0` 构建零回归（M5/M6）**：`u_appclkgen` 0 cell、`u_app.clk=dp_clk`、
    `u_app_cdc` 0 cell；`NW=97` / `SNAP_P7BDP_NW=53` / `snap_dout_all` 无槽 53 项；且
    **`wrapper_p4.v:1596/1600` 仍是 `eco2_tvalid && !app_rx_stall` / `app_rx_tready && !app_rx_stall`**
    （CDC 修改必须在 `ifdef P11_APP8_CDC` 内）；加一次 `P11_APP8_CDC=0` 的 `tb_p5_wrapper`
    功能回归。
  - **`report_cdc -details` 落盘 + 白名单（V4-11：按 §3 行逐项列出，白名单外即 FAIL）**：
    `u_tx` 77 · `u_rx` 77 · `u_ev` 6 · `u_cl` 5 · `app_tx_ready` 16 · **stats hold 324**
    （10×32 + close_pend_max）· `led` 4 · `locked_app` 1 · `app_rst_n` 1 · stats `req`/`ack` 2
    （toggle）· `drop_cl` 1 · **`mm_sync` 8**（per-slot 粘滞）。**不列 TX/RX drop**（不存在，M3）；
    白名单里的每一项都必须给出 `report_cdc` 的匹配模式（实例/网名），**不得用"其它都算白"这种写法**。
  - **配对期望表（M4）**：`clk_app↔dp_clk` = **False Path**；`clk_app↔pcie_axi_aclk`、
    `clk_app↔gtrefclk0 派生` = **Asynchronous**；`clk_app↔sys_clk_100` = **同组 Timed (safe)
    或无路径**（生成关系，不得判 async）。只对前两类判 Asynchronous/False Path。
  - `set_false_path` 的承载见证 = `report_cdc`/`report_timing` 中该对无时序路径 + 无 `12-4739`；
    **不得把报告的分类字符串当唯一判据**（F9）。
- 常驻矩阵：新门入册（第 42/43/44 门）。

### 6.4 构建门与综合确认

`P7B_TIMING_GATE`（WNS>0 ∧ 0/0/0）· `P11_STA_TCB_GATE` · DRC · `P7B_SNAP_TOP5_CDC` ·
**`P11_APP8_CDC_GATE`**（§6.3 的结构/CDC 检查）。

**L-1 综合确认（v2 新增）**：`fifo_async` 是双时钟 + 组合读（FWFT），**只能推断为分布式
RAM**（`rtl/fifo_async.v:98/100` 自注：双时钟 LUTRAM 推断**未过综合验证**）⇒ 0x36 构建
必须在 synth 后核对：
- **LUTRAM 计数**落在估算带（≈ **+1,080 LUT**）；cell 类型只作 INFO 打印 —— UltraScale
  合法分布式 RAM 还有 `RAM32X1D` / `RAM128X1D` / `RAM256X1S`，白名单过窄会假红（F14）；
- **FF 增量 < 200/条**；若出现 ≥1k FF 阵列（触发器推断）⇒ **立即停构建、重评估**
  （77×256 触发器阵列 = 19,712 FF/FIFO，超阈值 50×）；
- BRAM 不因此增加（BRAM 109 不变）。

### 6.5 不变量（L-6）

1. **app 复位期间 RX 侧持续排空**：`app_pattern` 复位态 `rxs=0` ⇒ `rx_tready=1` ⇒ CDC RX FIFO
   继续排空 ⇒ 复位后不留下 RX 积压（与 M-2 的跨会话残留不同）。
   ⛔ 任何改动 `rxs` 复位值、或在包装层用 `app_rst_n` 门 `rx_tready` 的改动，都必须重新评估
   M-2 与复位窗行为（v4 的 W97 已不设 RX drop 位，F1 收紧）。
2. **FIFO 只认板级 `reset_n`**（§4.2）；不得把 `app_rst_n` / `dp_rst_n` / `locked` 接进新的
   CDC FIFO 复位。
3. **`app_tx_ready` 必须在 DP 侧先寄存一拍，再进 app 侧逐位 2FF**（F6）；
   **不得把组合信号直接跨域**（"整字 2FF"与逐位 2FF 等价，F11 —— 它不能当变异）。
4. **drop 见证**：`W97[2]/[3]`（事件/close）只能用各自写域的 `drop_* = src_valid && full`
   （F1）；**不得用 `fifo_async.ovf_pulse`**（与本设计的 `wr_en` 互斥，恒 0）。
   **TX/RX 不设 drop 计数器**：`src && full` 是 stall 计数，不是丢字；由 `wr_en` 与握手
   接受式同式 + 静态门保证（变异 10）。
5. **复位见证 arming（H5）**：`[6]`/`[20]` 的 arming 计数器与粘滞位**只由板级 `reset_n` 复位**
   （不接 `app_rst_n`/`dp_rst_n`）；armed = `reset_n` 释放后 ≥1024 `dp_clk` 拍；沿检测 =
   **1→0 下降沿**（不是低电平采样）；**无 clear 位**；观测到即停流/作废/重烧（F2）。
6. **事件读侧门控（H1）**：`rd_en` 与 `ev_up_app/ev_down_app` 必须**同时**受 `app_rst_n` 门控；
   不得用"延迟 1 拍"的寄存器（会造成释放沿重复投递 / 断言沿静默丢事件）。
7. **源保持契约（M8）**：TX/RX 的"无丢字"依赖上游在 `valid && !ready` 时保持数据；由真
   wrapper 全链门的 `$stable` 断言持续证明，不得只靠表达式同式的静态检查。

---

## 7. 构建与板级顺序

1. **0x36**（可直接复制的 env 行；**V4-06 订正 —— 缺 `P11_CFG=c4` 会立即
   `P11_APP8_REQUIRES_C4` 退出**，且策略必须显式给，默认是 `Performance_Explore`）：
   ```
   P11_CFG=c4 P11_APP8=1 P11_APP8_OCC=0 P11_APP8_CDC=1 P11_IMPL_STRATEGY=Performance_ExtraTimingOpt
   ```
   （落地件 = `run_build_0x36.bat`；BID = 0x36）。**若失败，只允许一次重试且必须用
   `Congestion_SpreadLogic_high`**（不得引入第三种策略；L-5）。
2. 0x36 过门 ⇒ **0x37**：同 CDC + `P11_APP8_OCC=1`（其余同上一行，BID = 0x37）。
3. 板级 A/B（0x36 vs 0x37）按 `DESIGN_OCC_V6.md` §6.6 的协议（端口映射：port0/J7 =
   板 .4 ← nsb .101），W97 判据按 **§7.1**（复位见证 vs 故障见证；**不再用"任何粘滞位 = FAIL"**）。
   > ⛔ **2026-11-29 订正**：本行的端口映射与 RTL 相反 —— RTL 的 **p0 = ch1/J8 = `.2`（nsa）**
   > （`wrapper_p4.v:306-307/:1352-1363/:1840`），`.4`/J7 是 p1/`app_pattern`。`app_rx_stall`
   > 只门控 p0；旧用例打 `.4` 导致 §0-81"钩子无效"的误判。正确用例 = `stall_port0_0x4A.sh`
   > （打 `.2`）；0x4A 复测 W62=13,456 B ⇒ 钩子有效。见 `../p11_synfix_20261105/S081_STALL_HOOK_PORT0_20261129.md`。
4. 通过后：8×12KB 合同、第 9 连接拒绝、F1（TCB rcv_wnd=12KB）、F6/F14/F18 的观测项。

### 7.1 W97 板级判据（v4；H-1 / F1 / F2 / M-4 / H5）

| 类别 | 位 | 处置 |
|---|---|---|
| **故障见证**（粘滞） | [2] 事件 drop · [3] close drop · [7] 统计超时 | 有效臂内增量必须 **0**，否则 **FAIL** |
| **复位见证**（粘滞） | [6] `app_rst_seen` · [20] `dp_rst_seen` | **硬规则：任一为 1 ⇒ 立即停流、该轮作废、必须重烧重跑**（不记 PASS/FAIL；**无"重开窗"分支**） |
| **当前位** | [4] 统计 stale · [5] `app_locked` | [4] 恢复后必须自清；**"连续两帧" = 两次主机快照读、且两次之间 ≥ 一个 1024 拍刷新周期**（同一次 stale 事件被读两次不算）⇒ FAIL；[5] 每次读数必须 1（=0 ⇒ 作废 + 重烧） |

> **[15:8]（per-slot mismatch 粘滞）与 [31:21]（RX FIFO 实时占用）是观测位，不是故障见证**；
> 用于 §8.1 的换流臂判据（H3）。[31:21] 的 "≤DEPTH" 由构造保证、**不得当判据**（V4-02）。
>
> **优先级（V4-18）**：`[6]=1` 或 `[20]=1` ⇒ **本臂作废**，此时 `[2]/[3]` **不参与 FAIL 判定**
> （复位窗内 drop 属预期）；只有 `[6]=[20]=0` 时 `[2]/[3]` 才是故障见证。

**每臂流程**：
1. 开跑前基线（重烧后）：`[2]=[3]=0 ∧ [7]=0 ∧ [6]=0 ∧ [20]=0 ∧ [5]=1`（[0]/[1] 恒 0）。
   **arming + 下降沿检测保证上电/重烧不置 [6]/[20]**（H5：MMCM 锁定期即使超过 arming，
   也只有低电平、没有 1→0 沿 ⇒ 不置）。
2. 跑中任一帧 `[6]=1` / `[20]=1` / `[5]=0` ⇒ **立即停流、本臂作废、重烧重跑**
   （重烧 = 整机复位 = 连接全部拆除 ⇒ 这就是"全部重连"的执行机制）。
3. 有效臂：`[2]/[3]` 增量 = 0、`[7]` = 0、`[4]` 不得连续两帧为 1。
4. 报告必须写：W97 基线/终值逐位、是否发生 app/DP 复位、作废轮次（如有）。

---

## 8. 预期与风险

**预期收益**：DP 的 app CE 族（#4 的最差 10 条）整族消失 ⇒ WNS 回到 0x33 量级
（+0.008 附近）。**不是保证**：8×app 的 15k LUT 仍在 die 上占面积，DP 的 TCB 族
（0x31 +0.031 / 0x33 +0.008）仍可能只剩 0.0x ns。

**新增成本（v2 入账；L-1）**：两条 77×256 FWFT 双时钟 FIFO = **分布式 RAM，约 +1,080 LUT**
（`fifo_async` 组合读 ⇒ 不能进 BRAM）→ 另加 dp_clk 侧 77 位读口布线；事件/close 小 FIFO +
2FF + 统计 hold/shadow ≈ **+700 FF / 少量 LUT**；MMCM+BUFG 1 组；W97 ≈ +96 FF。
**BRAM 109 不变**（不恶化也不改善）。

**风险（按严重度）**：
1. **DP 仍差 0.0x–0.1 ns**：backstop = 0x36 用 `Congestion_SpreadLogic_high` 再试一次；
   仍不过 ⇒ 转方案 B（图案引擎共享，降面积 ~9k LUT）。
2. **CDC 漏网**：任何未经同步器的跨域都会被 `set_false_path` 摘掉 ⇒ **边界普查 + 结构门**
   是硬前置；审查必须逐条核对 §3 清单。
3. **统计握手在 app 复位时 stale**：v4 改为 **[7] alive 门控**（复位窗内不计数）+ [4]
   当前位自愈；复位本身由 [6]/[20] 见证，硬规则 = 重烧（§7.1）。
4. **app 时钟失锁 = 相位断一次**（F-3 同类）：登记，不做修复；W97[5]/[6] 见证。
5. **latency 基线漂移**：CDC 增加 TX/RX 各 1–2 拍 + 同步延迟（≈20–30 ns）。E1a 的
   p50/p99（2.46–3.27 µs）**不可与 0x33 直接比较**，必须重新标基线。
6. **W97 几何**：NW 97→98 与读侧 20 文件同步；两套几何都要过门（§5.3-A）。
7. **第二 MMCM 资源/时钟质量**：KU5P MMCM 数量足够（审查现核 **1/4 已用 ⇒ 剩 3**）；
   输入走 BUFG，MMCM 输入路径需在 STA 里确认。
8. **TX 半帧（Q8/F3，结构性可达）**：消费者是 **`tcp_tx_frame` 的 `RX_IDLE` 活帧收字分支**（`TCP_TX_OVL`；V4-10 订正）
   （`TCP_TX_OVL` 分支；不是 `S_RECV`，也不是 tcp_echo），**唯一出口 = `tlast`**；
   app 一帧中途复位 ⇒ 半帧残留 ⇒ **wedge 或跨连接错帧**（旧 tid/seq + 新载荷）。
   **v4 = 登记残余 + 硬规则**（[6] ⇒ 停流/作废/重烧）；有界恢复（`app_tx_abort`）另开设计，
   **不在 v4**。
9. **LUTRAM 推断（L-1）**：若综合把 77×256 FIFO 推成触发器阵列，面积/时序会炸 ⇒ 由 §6.4 的
   综合确认门拦截（≥1k FF 阵列即停）。
10. **drop 见证的牙（F1）**：W97[2]/[3] 依赖 `drop_ev/drop_cl = src_valid && full`；变异 9
    （改回 `ovf_pulse`）必须使见证恒 0、C10 的 N=17 不红；TX/RX 由握手同式 + 静态门保证
    （变异 10）。
11. **CDC 门白名单维护（F9）**：`report_cdc -details` 白名单必须随任何新跨域信号同步；
    白名单外即 FAIL，避免新增 CDC 静默漏检。

### 8.1 跨会话 RX 残留（M-2；登记残余）

- **现象**：`ev_down → ev_up`（同槽快速重连）时 CDC RX FIFO 不冲刷；最多 **256 个旧会话字**
  （2 KB）会在新会话头后交给 app ⇒ 以新会话 SEED 判读 ⇒ `stat_mismatch` 污染 / 该连接 RX 错位。
- **对比**：今天同域路径在飞 ≤1–2 字；CDC 后上限 = 256 字，是**新增**风险（不是既存缺陷的放大）。
- **判据口径（F4 + H3 订正）**：
  - **OCC A/B 两臂（8 连接建立后不换流）**：`stat_mismatch` 必须 **0**；W97[15:8] 必须 **0**。
  - **换流/重连臂**：**不得用聚合 `stat_mismatch` 作逐连接判据**（8 实例聚合，分不清槽）。
    改用 W97：
    ① **占用见证** = W97[31:21]（CDC RX FIFO 写域**实时**占用）：只证明"RX 通路在动/曾接近满"，
       **不是残留长度**（实时值读不到历史峰值；"≤256"是构造性恒真，V4-02）⇒ **残留长度 = 未测**，
       登记在案；
    ② **每连接标志** W97[15:8]：换流槽的位**允许置 1**（该连接余下字节**持续（≈255/256）失配**
       属预期 —— LFSR 无重同步，`rtl/app_pattern.v:790-792/1116-1146`），该连接的 RX 内容结果
       **整体排除**；**未换流槽的位必须 0**；
    ③ 不允许把"一次性/窄窗"当判据（v3 的"≤2048 B 后不增长"不可达，F4）。
- **单元门**：C11（快关快开 + FIFO 预填，判据 = 上面三条）。
- **根治（不在 v4）**：`ev_up` 时冲刷 RX FIFO / 丢到新会话首帧边界（`fifo_async` 无 flush
  端口 ⇒ 需新增 flush 逻辑）；下一轮评估。

---

## 9. 待审查裁定的开放问题

| # | 问题 | 本设计倾向 |
|---|---|---|
| Q1 | `set_false_path` vs 重组 `set_clock_groups` | **false_path**（不动既有四域分组） |
| Q2 | W97 与 NW 97→98 是否本批做 | **做**（板级验收需要 CDC 见证；方案 A） |
| Q3 | 第二 MMCM 输入用 `clk_in_100` 是否可接受 | **可**（不改 `clk_gen_p6b`） |
| Q4 | TX/RX FIFO 深度 256 是否够 | 够（一帧 183 字）；**不能升 512**：双时钟 FWFT 只能 LUTRAM，加深 = LUT 线性翻倍（L-1） |
| Q5 | app 复位时 TX/RX FIFO 是否要与功能复位同代 | **不**（P6B 硬规则：FIFO 只认 `reset_n`） |
| Q6 | 统计握手周期 1024 拍 / 超时 4096 拍 | 倾向值；可按快照节奏调 |
| Q7 | 0x36 的 BID/位流命名与读侧链 | 0x36/0x37；`--bid 0x36` |
| Q8 | **TX 半帧**（v2 自核；独立复审 F3 改判）：消费者 = `tcp_tx_frame` 的 **`RX_IDLE` 活帧收字分支**（`TCP_TX_OVL`；V4-10 订正），后果 = wedge **或跨连接错帧** | **【已判定 · 结构性可达】**（触发 = app 复位时任一 app 有在飞帧）；v4 登记残余 + 硬规则（[6] ⇒ 重烧）；有界恢复另开 `app_tx_abort`（不在 v4） |

> **xr12 审查意见（v2 记录）**：Q1–Q7 **全部同意设计倾向、无需用户裁定**；Q4 的 "BRAM 允许"
> 前提已按 L-1 删除。Q8 已由独立复审 F3 改判为"结构性可达"（见上）。

---

## 10. 施工完成定义（DoD）

- [ ] **v1 审查（xr12）+ 独立复审 F1–F17 / H1–H5·M1–M9·L1–L4 逐条处置落库（`REVIEW.md`）+ **v4 复审通过****
- [ ] 新模块 + 门 + 变异全绿；`P11_APP8_CDC=0` 零回归结构门全绿
- [ ] **§6.4 LUTRAM 综合确认门**：LUTRAM 计数落在估算带、无 ≥1k FF 阵列
- [ ] 0x36 全构建 `P7B_TIMING_GATE` PASS（WNS>0 ∧ 0/0/0），归档（含 dcp）
- [ ] 0x37 同策略 PASS
- [ ] 板级：身份（BID/NW/UNIMPL/2BAR/x4/carrier）、**W97 按 §7.1**（故障见证 0；
      [6]=[20]=0；[5]=1）、8×12KB、OCC A/B（0x36 vs 0x37）、第 9 连接拒绝、F1
- [ ] **局限登记（F17）**：无 0x34/0x35 非 CDC 8-app 位流（均未过时序门）⇒ 板级**无法**把
      功能差异归因给 CDC；只能拿 0x33（2 app）做"没把系统打死"的冒烟前后对照，**不得**
      写成"CDC 等价已板级证明"
- [ ] 文档：README/OPEN_ITEMS/台账/审查队列同步；所有读数带文件:行

---

## 11. 第三轮独立对抗审查 V4-01…V4-27 处置（v5）

审查报告：独立 Claude 审查 agent（只读，2026-10-29，约 19 min / 87 次工具调用；
对象 = v4 606 行 + `REVIEW.md` §5/§6 + 现读 RTL/wrapper/build tcl/门脚本）。
一句裁定原文：**"v4 条款未闭合，不能进实施：需修 27 条（阻断 1 / 高 6 / 中 9 / 低 11）"**。

处置原则：① **阻断/高 7 条全部落字或落码**，其中 V4-01 的 RTL 本已正确（是 §3 文字写反）；
② 中/低逐条给出"改什么 / 落到哪 / 或为何登记不改"；③ **不把"审查过了"当验收** ——
构建/门/板级的判据仍按各自所有者裁定。

| ID | 级别 | 审查发现（摘要） | 处置 | 落点 |
|---|---|---|---|---|
| V4-01 | **阻断** | §3 把 `dbg_inst_mismatch` 列入"空接"，§4.6 却拿它做 W97[15:8] ⇒ 若按 §3 实施，W97[15:8] 恒 0 = 空判据 | **RTL 本已接**：`mm_sticky[i] <= \|core_dbg_inst_mismatch[i*32+:32]`，2FF 到 DP（`rtl/app_multi8_cdc.v:313-345`）⇒ **改 §3 文字**（空接 8→7，新增该行） | §3；RTL 已符合 |
| V4-02 | 高 | W97[31:21] = 实时占用，"≤256" 构造性恒真 ⇒ C11-①/§8.1-① 空判据 | 判据改为**活动性见证**（跑流时 >0）；**残留长度 = 未测**（实时值读不到历史峰值）；RTL 不改（实时采样是有用的健康位） | §4.6 表、§6.1 C11、§8.1 ① |
| V4-03 | 高 | 变异 9 期望写反（§6.1 说必须红 / §6.2 说都不红） | 统一为 **C10 N=17 与 C4b 都必须红**；"不红" = 判据无牙，必须修门 | §6.2-9 |
| V4-04 | 高 | M8 的 `$stable` 在 CDC FIFO **读侧**（恒真）；且全仓 xvlog 不带 `-sv`、`$stable` 0 命中 | 断言改到 **`u_app_cdc/u_core` 的 core 侧 `m_*`**，用**显式 prev 寄存器**；RX 侧位置不变 | §6.2-11、§6.3 |
| V4-05 | 高 | 槽 53 的三处几何门未列：`check_snap_top5_wired.py` TOPN=14、build tcl `top_hi=52`、`check_window.py` nnew_top=31 | **build tcl `top_hi` 在 CDC 构建 = 53（已实施）**；另两件列入 §5.2 修改清单（构建后实施，属门脚本、非位流输入） | build tcl 已改；§5.2 |
| V4-06 | 高 | 0x36/0x37 配方缺 `P11_CFG=c4`（`P11_DUAL` 是脚本内部派生量）⇒ 按字面执行立即 `P11_APP8_REQUIRES_C4` | §7 改为**可复制的完整 env 行**；落地件 `run_build_0x36.bat`（已用该行） | §7-1/2；`run_build_0x36.bat` |
| V4-07 | 高 | P8 镜像（`u_mir`, dp_clk）snoop `app_rx_*`；CDC 后若这些名字变 app 侧会产生未列出的裸 CDC / 镜像断 | **RTL 修复**：CDC 分支里 `app_rx_tvalid/tready` 仍是 **DP 侧**（`= eco2_tvalid && !app_rx_stall` / `= eco2_tready`），app 侧一律 `core_rx_*`；原"未用"声明删除 | `board/wrapper_p4.v:1596-1603` |
| V4-08 | 中 | "dp↔app 不再是 Timed (unsafe)" 是空判据（两钟同组本来就是 Timed (safe)） | 主判据改 **`report_timing -from clk_app -to dp_clk` 为空 + 无 12-4739**，并要求**去掉 XDC 的负对照**；`report_clock_interaction` 只作辅助 | §2.2 |
| V4-09 | 中 | H5 只写了粘滞位复位域，未覆盖**同步链/prev/history** | §4.6 写死全部 `reset_n` 派生复位；并写明"prev 若被 `dp_rst_n` 清零 ⇒ [20] 结构性恒 0"的失效形态。RTL 已符合 | §4.6 F2 条 |
| V4-10 | 中 | `RX_RECV` 不存在；并行分支是 **`RX_IDLE`**（`recv_first=1`） | 全文 `RX_RECV` → `RX_IDLE` 活帧收字分支（含 §9 Q8；REVIEW.md M9 同步订正） | DESIGN §4/§8/§9；REVIEW §6 |
| V4-11 | 中 | 白名单漏 324 位 stats hold / led / mm_sync | §6.3 按 §3 逐项列出 12 类，并要求每项给 `report_cdc` 匹配模式 | §6.3 |
| V4-12 | 中 | W97[4] 无生成规则/阈值；"连续两帧"未定义"帧" | 写死 `[4]=st_stale`（当前请求等 ack > 4096 dp_clk）；"一帧" = 一次主机快照读；两次读需 ≥1 个 1024 拍刷新周期 | §4.6、§7.1 |
| V4-13 | 中 | H1 异步断言沿可丢 1 事件；C10 的 "0 pop" 观测点若用核内计数器 = 空判据 | 登记"断言沿可丢 1 事件，由 [6] 作废覆盖"；C10 观测点改 **CDC 事件 FIFO 的 `dbg_rbin`/`rd_en` 层次探针**；`ev_down` 投递用 core `closing/active` 层次探针见证 | §6.1 C10 |
| V4-14 | 中 | `apply_readside_bid1c.py` 的 STAGES 无 0x36/0x37 ⇒ `--bid 0x36` 硬退出 | 列入 §5.2（构建后实施：加 STAGES 条目 NW=98 / UNIMPL=0x1B8 并跑 `--assert`） | §5.2 |
| V4-15 | 中 | 新件导入/模块存在门缺口（漏导 `app_clk_gen` = 安静黑盒，无门） | 文件清单本已含两件（`:284`）；**模块门新增 `app_clk_gen`/`app_multi8_cdc` ≥1 且非黑盒（已实施）** | build tcl 已改 |
| V4-16 | 中 | 文本解析门不认 `ifdef` ⇒ "两套几何都过"无执行约定 | §5.2 要求 `check_window.py`/`check_snap_top5_wired.py` 加 `--cdc on|off`（或几何参数）两套各跑；不保留"一套解析器验两套" | §5.2 |
| V4-17 | 低 | §4.1 端口表漏 `i_bad_frame` 与空接项，"只换例化名"不成立 | §4.1 增"例化差异"段：`i_bad_frame` 内部 tie 0、7 个空接、新增时钟/复位/见证端口 | §4.1 |
| V4-18 | 低 | [2]/[3] 与复位窗分层冲突 | §7.1 增优先级：`[6]=1` 或 `[20]=1` ⇒ 本臂作废，`[2]/[3]` 不参与 FAIL | §7.1 |
| V4-19 | 低 | C5 "2 拍" vs §4.3 "DP 1 + app 2" | 统一为 **3 拍** | §6.1 C5 |
| V4-20 | 低 | arming 从 reset_n 释放起算，启动 lock 抖动会作废整臂 | **登记不改**：`rst_app = ~locked | ext` ⇒ app 在未锁期间一直在复位；启动期 lock 晚于 armed 只产生 0→1 **释放**沿（不置 [6]）；只有"armed 后 lock 抖动"会置 [6] ⇒ 该轮作废重烧（保守，不产生假 PASS） | §4.6（本条） |
| V4-21 | 低 | L-1 无数值带/基线/归属 | 登记：LUTRAM 估算 **600–1400 LUT**（2×(77×256) FWFT 单元门先例 + 控制），基线 = 0x33 综合 LUTRAM 6.66%；0x36 构建报告逐项归属（两条 FIFO / MMCM / stats / W97） | §6.4（构建后落数） |
| V4-22 | 低 | "矩阵第 42/43/44 门"未定义 | 定义：**42 = 单元 TB（`tb_app_multi8_cdc`）** · **43 = CDC 静态/report_cdc + 几何门** · **44 = 真 wrapper 全链门（H4）**；注册点 = `sim/p4gates/run_matrix_p4dfix.bat` + manifest | 本条 |
| V4-23 | 低 | 连续模式下 app 不产生 close_req ⇒ C4/C4b 无注入点 | TB 在 **core 侧 force `i_req`**（`u_app_cdc/u_core/u_close/i_req`）或给 `app_multi8_cdc` 加 TB-only 注入端口；C4b 的 17 个 close 由 force 推 | §6.1 C4/C4b |
| V4-24 | 低 | W97 ≈96 FF 未与已知全局 WNS 宿主（快照阵列异步复位族）对账 | 列为 **0x36 构建第一观察对象**；若 WNS 宿主换到该族，按预登记 backstop 处理（不改功能） | §6.4 / 构建报告 |
| V4-25 | 低 | stats 走 hold/shadow 后更新率变 1024 拍，`app_status_uart` 与 W51–W54 判据语义变 | 登记：**stats 每 1024 dp_clk 刷新**；终点读数必须 ≥1 个刷新周期后再判，任何 ΔW53 类逐字节记账要加此前件（`app_status_uart` 输入 = DP shadow，安全） | §4.5/§7.1 |
| V4-26 | 低 | [15:8] 实为 per-slot since reset，不是 per-connection | §3/§4.6 改称 **per-slot (since app reset)**；"未换流槽必须 0"改为**相对本臂基线的 delta = 0** | §3、§4.6、§8.1 |
| V4-27 | 低 | "clk_app 自动留在 sys_clk_100 第一组"是承重假设 | §2.2 增**组成员断言**（`get_clocks -include_generated_clocks sys_clk_100` 必须含 clk_app）；不成立则显式加组并登记 | §2.2 |

### 11.1 本轮实施回写（RTL/构建件）

| 件 | 状态 | 备注 |
|---|---|---|
| `rtl/app_clk_gen.v` | **新增** | MMCME4_BASE 100×12.5/8 = 156.25 MHz；`rst_app = ~locked | ext`，异步置位/4 拍同步释放；`SIM_BYPASS` 供 TB |
| `rtl/app_multi8_cdc.v` | **新增** | 4×`fifo_async`（TX/RX 77×256 FWFT；ev 6×16；cl 5×16，两侧复位 = `reset_n`）；stats 324-bit hold/toggle（1024 拍刷新 / 4096 拍超时）；W97；**`mm_sync`/`led_sync` 本轮修为真 2FF**（原注释写 2FF、代码只有 1 级） |
| `rtl/app_multi8.v` | 改 | `led` 宽度修正（`app_pattern.led` 是 [3:0]，输出端口不能接拼接）——单元门实测 |
| `board/wrapper_p4.v` | 改 | `P11_APP8_CDC` 分支（`u_appclkgen` + `u_app_cdc`）；RX 别名保持 DP 侧（V4-07）；`NW 97→98` / `SNAP_P7BDP_NW 53→54` / 槽 53 = W97；`BUILD_ID_V = 0x36` |
| `board/build_p7b_ku5p.tcl` | 改 | env 门 `P11_APP8_CDC`（默认 0；=1 需 APP8+c4+DP156+P7B10G）；导入两新件；CDC XDC（`used_in_synthesis false`）；**`top_hi=53`**；**模块门加两新件** |
| `board/ku5p_p7b_app8_cdc.xdc` | **新增** | 双向 `set_false_path`（`u_appclkgen/u_mmcm/CLKOUT0` ↔ `u_clkgen/u_mmcm/CLKOUT0`） |
| `tb/tb_app_multi8_cdc.v` + `run_tb_app_multi8_cdc.bat` | **新增** | A/B/C 原单域门 + D/D3：DP 6.4 ns / app 6.23 ns **相位漂移**；`TB_APP8_CDC_PASS`（XSIM_RC=0） |
| `run_build_0x36.bat` | **新增** | `P11_CFG=c4 P11_APP8=1 P11_APP8_OCC=0 P11_APP8_CDC=1 P11_IMPL_STRATEGY=Performance_ExtraTimingOpt` |
| C4 全链 elaborate | **PASS** | `compile/run_elab_c4_cdc.bat`（含 `P11_APP8_CDC`）→ `P11_C4_ELAB PASS` |

### 11.2 仍未闭合（不许当已完成）

1. **H4 真 wrapper 全链门（第 44 门）未写**：`$stable`→显式 prev、core 侧 TX 保持、镜像字节对账、
   close force 注入（V4-04/13/17/23）都还没落成可跑的 TB。**在它绿之前，"CDC 不影响功能"只有
   单元门 + elaborate 证据**。
2. **几何文本门未改**（V4-05/16）：`check_snap_top5_wired.py` / `check_window.py` 仍按 14 槽解析；
   构建后必须改并两套各跑，否则矩阵 `p7b_chain` 会红（这也是预期的"门抓到改动"）。
3. **读侧工具未加 0x36/0x37**（V4-14）：板上读快照前必须加 STAGES 条目，否则 `--bid 0x36` 硬退出。
4. **矩阵 42/43/44 未注册**（V4-22）。
5. **板级判据按 §7.1（v5）执行**，其中 [31:21] 只作活动性、[15:8] 用 delta、[4] 的"帧"定义 =
   一次快照读且间隔 ≥1024 拍；残留长度**未测**（V4-02）。
6. **V4-20 的启动 lock 抖动**：已论证为"保守作废"而非假 PASS，登记不修。
7. **实施结果回写（2026-10-29）**：0x36 构建 + 板级已做（`README_FOR_TL.md` / `BOARD_0X36_REPORT.md`）；
   **0x37（OCC=1）构建 = TIMING_FAIL**（WNS −0.629、拥塞级 5、最差 `u_tcp2→u_app2/stg`；
   `build_fail2_0x37/`，本轮不重试）；**OCC A/B 未执行**（RX 停顿钩子无效，`P7B_OPEN_ITEMS §0-81`）；
   **app 统计字恒 0 未定位**（`§0-80`）。
