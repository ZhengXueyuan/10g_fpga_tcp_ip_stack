#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Atomic, assertion-checked final fill of our own Step-1 plan/report document only.
Touches ONLY KIMI_TIMING_MARGIN_AND_PRODUCT_PLAN_20261220.md (a file we created this session).
"""
import os

HERE = os.path.dirname(os.path.abspath(__file__))
DOC = os.path.join(HERE, "..", "KIMI_TIMING_MARGIN_AND_PRODUCT_PLAN_20261220.md")
PO_TABLE = os.path.join(HERE, "raw", "generated_tables", "sec_8_7_po_table.md")

txt = open(DOC, encoding="utf-8").read()
if "### 8.7 " in txt and "### 8.8 " in txt:
    print("ALREADY_APPLIED_SKIP (doc already contains 8.7 and 8.8; nothing changed)")
    raise SystemExit(0)
po_tbl = open(PO_TABLE, encoding="utf-8").read().strip()

repls = []

# 1. Top quick-reader navigation
repls.append((
"> **只想先看最重要新发现与下一步建议的人**：直接读 **§8.6（`snd_una`/`snd_wnd` 窗口对撕裂根因与 W1 换序修：单测消除假开、官方回归零扰动）与 §8.8（4 象限分解实测证明“归属修与 W1 是两条独立机制、单修各有短板、叠加才全过”，以及推荐的 2×2 四件位流板级析因方案）**。若只计划做最小下一步：不要急着烧 0x63 单件下结论，优先按 §8.8 评估补齐 `W1-only` 与 `BOTH` 两个 JTAG 实验位流（仍须用户授权与预注册门）。",
"> **只想先看最重要新发现与下一步建议的人**：直接读 **§8.6（窗口对撕裂根因与 W1 换序修）→ §8.7（4 象限分解实测：归属修与 W1 是两条正交机制，`FIX_W1` 8/8 全过、单修各有短板，且 `FIX_O0` 残余停滞终态机理已被探针坐实）→ §8.8（修订后的首选板级路线：推荐最小单变量方案 M 只新建 1 件 `BOTH` 与现成 `0x63` 同策略 A/B；或严格同策略方案 F 新建 3 件补齐无策略混杂 2×2）**。不建议只烧 0x63 单件下结论（它的单元对应象限 `FIX_O0` 已证明会消 seq 洞但留窗口类残余）；若做板级对照，不再直接拿 `0x5C` 拼析因格（`0x5C` impl 策略是 `Auto_1`，与 `0x63` 的 `ExplorePostRoutePhysOpt` 不同，会混入策略变量）。"
))

# 2. Section 4.4 cross-reference hint
repls.append((
"> **⚠️ 后续新机理扩展提示**：本节是为“先烧现有 0x63 单件看 A13 归属修效果”准备的最小预注册方案，判据与互斥/回退纪律全部继续有效。但在完成本节撰写后的仿真研究中，我们新发现了 **`snd_una`/`snd_wnd` 窗口对非原子撕裂根因与 W1 保序修**（§8.6），若用户希望用 2 个新建小位流一次性分清两条机制在板上的比重与叠加效果，可采用 **§8.8 的 2×2 四象限板级析因扩展**（`0x5C` 与 `0x63` 复用现成位流，只新建 `W1-only` 和 `BOTH` 两件；也可先单烧 0x63 再按结果扩展）。无论选哪种，本节 §4.4 的机器判据表、tcpdump 丢包 INVALID 规则、互斥锁与回退 0x5C 流程都是必守基线。",
"> **⚠️ 后续新机理扩展提示（已按 §8.7 实测修订）**：本节 §4.4 的机器判据表（`board-a13` v2）、tcpdump 丢包判 INVALID、互斥锁、QSPI 零写与回退 `0x5C` 纪律**全部继续作为所有板级方案的强制基线**。但鉴于 §8.6–§8.7 已证明 `snd_una`/`snd_wnd` 窗口对撕裂是与 `win_id` 归属**相互独立、且在慢 RTO burst 下必须两修叠加才全过**的机制，**单独烧 `0x63` 只能验证 `FIX_O0`（0x63 单元等价逻辑）的已知部分效果，无法区分“W1 未上的预期残余”与“第三机制”**。更新后的首选板级路线见 **§8.8**（首选方案 M：新建 1 件与 `0x63` 同源码同策略、仅多 W1 的 `BOTH` 位流与 `0x63` 直接做单变量 A/B；备选方案 F：同策略 3 件新建位流补齐严格 2×2）。§4.4 下表仍可直接复用于每个被测位流。"
))

# 3. Section 3.3 LUT exact INIT and input nets
repls.append((
"""更合理的机理是：**复位表达式本身被综合成 LUT 并与其它逻辑共享/合并了单元命名**。直接证据：

- `u_cfg_demux`（`wrapper_p4.v:2994`）与 `u_slow_cfg`（`:3026`）的复位输入都是 **`reset_n & hls_rst_n`**（2 输入与门 = 天然一个 LUT2 驱动下游全部异步 CLR 脚；LUT `INIT=4'h8` 或 `4'hD` 取决于输入极性/取反合并——本轮临时 LUT 溯源脚本在打印 `INIT` 后因顶层端口驱动不是 `get_pins` 而报 `Common 17-55` 中止，**精确 LUT 输入网清单列入 §8 收尾补查项**，不凭猜测写死 `INIT` 输入对应关系）。
- `u_mac_rx` 的 `rx_mac_rst_n = rstn_rx_sr[2] & ~pcs_user_rx_reset_1`（`wrapper_p4.v:902`）同样是 2 输入组合 LUT 输出直接驱动 MAC 内全部寄存器 `CLR`。""",
"""更合理的机理（**DCP `INIT` 与输入网已实测坐实**，证据 `kimi_step1_20261220/raw/sta_extra/lut_summary_9.txt` 与原始 `lut_trace.txt`）：这些 LUT 绝大多数就是**复位源合并门本身**（复位表达式被综合成 LUT2 驱动下游异步 `CLR`），只有少数 FIFO 前缀名字的 LUT 输入段是内部逻辑网：

| LUT（methodology 名单实例名） | `REF` / 实测 `INIT` | 布尔功能（`I1`,`I0` 真值表） | 实测 `I0` 输入网（段上直接驱动） | 实测 `I1` 输入网（段上直接驱动） | 判读 |
|---|---|---|---|---|---|
| `u_slow_cfg/u_fifo/wptr[4]_i_3` | LUT2 / `4'h7` | NAND2 `~(I0 & I1)` | `u_slow_cfg/u_fifo/hls_rst_n`（`hls_rst_n`） | `u_slow_cfg/u_fifo/reset_n_IBUF`（外部 `reset_n` 的 IBUF 输出） | **`hls_rst_n` 与原始外部 `reset_n` 未经本域同步直接相与**，驱动 `u_cfg_demux/rec*` 等异步 `CLR`（物理实锤） |
| `u_slow_rx/dout[31]_i_2__11` | LUT2 / `4'h7` | NAND2 `~(I0 & I1)` | `u_slow_rx/reset_n_IBUF`（外部 `reset_n` IBUF） | `u_slow_rx/hls_rst_n`（`u_slow_rx/hls_rst_n_r_reg/Q`，FDPE） | 同上：`reset_n & hls_rst_n` 经 NAND 极性适配驱动 `CLR`（下游含 `u_slow_cfg2/w*`） |
| `u_clkgen/rel_sr[3]_i_1__0` | LUT2 / `4'h7` | NAND2 `~(I0 & I1)` | `u_clkgen/reset_n_IBUF` | `u_clkgen/g_hw.u_mmcm_0[0]`（驱动 `u_clkgen/g_hw.u_mmcm/LOCKED`） | `rel_sr` 时钟释放移位链复位 = `reset_n & MMCM_LOCKED` 合并 |
| `u_appclkgen/rel_sr[3]_i_1` | LUT2 / `4'h7` | NAND2 `~(I0 & I1)` | `u_appclkgen/g_real.u_mmcm_0[0]`（驱动 `u_mmcm/LOCKED`） | `u_appclkgen/reset_n_IBUF` | APP MMCM 的 `rel_sr` 复位释放链同样 = `reset_n & LOCKED` 合并 |
| `ch0_acc_bytes[31]_i_3` | LUT2 / `4'hD` | `~I0 \\| I1` = `~(I0 & ~I1)`（对应 CLR 有效高极性） | `rstn_rx_sr_0[2]`（`rstn_rx_sr_0_reg[2]/Q`，FDCE，`gmii_clk_0` 钟） | `pcs_user_rx_reset_0`（`u_pcs/user_rx_reset_0`，`pcs64` 输出） | 就是 `wrapper_p4.v:902` `rx_mac_rst_n = rstn_rx_sr[2] & ~pcs_user_rx_reset` 被反相吸收进 LUT 后驱动 `CLR` 的形态 |
| `u_mac_rx/u_fifo/crc[31]_i_2__2` / `u_mac_rx_ch0/...__1` / `u_mac_tx/u_fifo/wptr[4]_i_3__4` / `u_mac_tx_ch0/...__5`（4 颗） | LUT2 / `4'hD`、`4'hB`、`4'h7`、`4'h7` | 单颗 LUT2 | 本段网名为 `u_mac_rx/u_fifo/out[0]`、`dout_reg[75]_0[0]`、`rptr_reg[4]_0[0]`、`lopt` 等 | 同左（FIFO 内部节点网段） | 段内只见 `IN` pin、跨层级驱动段未由本查询展开，标【部分解析】；但这 4 颗名字里的 `crc/wptr` 同样**不是“CRC/写指针数据直接毛刺清计数器”的证据**（下述 RTL 无数据同步清零支） |

注：部分 `I0/I1` 网段 `DRV` 打印为 `-` 是因为这些网段连的是层级端口引脚、驱动 pin 在另一层级网段上（`INIT` 与 `NET` 名本身由 `get_property` 直接从对象读取，准确无误；`reset_n_IBUF` 名字本身即 IBUF 输出网的铁证）。4 颗 `u_mac_*` FIFO 内部网 LUT 的跨层级源头留作 Phase 1 复位普查的顺带点，不影响下面关于 `reset_n`/`hls_rst_n`/`LOCKED`/`pcs_user_rx_reset` 的结论（这些关键源头已全部直接定位到）。"""
))

# 4. Section 3.3 point 2 update with measured INIT
repls.append((
"2. 对 `rx_mac_rst_n`：`rstn_rx_sr[2]` 是 `gmii_clk` 域 3FF 链输出（`:893-895`），`pcs_user_rx_reset_1` 来自 PCS 用户复位（RX 核钟域）——当 PCS 失锁/复位状态变化时，`~pcs_user_rx_reset_1` 异步撤销/断言与 `rstn_rx_sr[2]` 相与；两输入在复位事件附近可能先后变化，若极性切换重叠出现 hazard 窗口，理论上有 CLR 毛刺风险（实际 INIT 极性是否可能产生正毛刺需以补查的 `INIT` + 输入网为准——若函数是单调下降沿安全形态则毛刺风险下降）。",
"2. 对 `rx_mac_rst_n`（已由 `ch0_acc_bytes[31]_i_3` `INIT=4'hD` 坐实）：`I0 = rstn_rx_sr_0[2]`（`gmii_clk` 域 3FF 链输出，`:893-895`）、`I1 = pcs_user_rx_reset_0`（PCS `pcs64` 用户复位输出），组合函数对应有效低 `rst_n = I0 & ~I1`（`CLR = ~rst_n = ~I0 | I1`）。**先纠一个逻辑电子学常识**：单颗 LUT2 只有一级门延迟/一个 SRAM 真值表，不会像多级 SOP 那样因项间竞争产生经典静态冒险；真正风险在**两个异步输入源本身**——当 PCS 失锁/复位状态变化（`I1` 变）与 `rstn_rx_sr` 链释放/复位（`I0` 变）在时间上接近时：① 切换交叠期若 `I0` 先升而 `I1` 后升（或反向）会经过短暂 `rst_n` 翻转窗，造成复位撤销时刻在各 FF 间不一致（去同步释放）；② `pcs_user_rx_reset` 与 `rstn_rx_sr` 分属不同时钟域，相与结果直接送异步 `CLR` 使去撤销沿不受本域同步器约束。这属于**复位去同步契约问题**，而不是“单颗 LUT 内部数据冒险把正常计数器随机清掉”。"))

# 5. Section 3.3 points 3-4 update with exact recovery/removal and reset_n untimed proof
repls.append((
"""3. 对 `reset_n & hls_rst_n`（`u_cfg_demux` / `u_slow_cfg`）：**`reset_n` 是外部原始异步输入脚（PCIe PERST#，J9），未先在 `dp_clk` 域同步就与 `hls_rst_n`（`dp_clk` 域看门狗，`u_slow_rx` 时钟 = `dp_clk`，`wrapper_p4.v:4155-4157`）相与后异步清 `dp_clk` 触发器**。这与同一文件 `:661-662` 给自己定的纪律“`reset_n` 先各自 2FF 同步进本域，再在本域内相与，不能与 `reset_n` 组合（会产生跨域组合复位）”**直接不一致**。后果点：外部 `reset_n` 撤销沿若不受本域同步约束，CLR 释放的 recovery/removal 依赖外部 IO 到达时间（而 `reset_n` 还缺输入延迟约束，见 §3.4），且 `hls_rst_n` 看门狗触发复位期间若 `reset_n` 抖动会出现组合复位行为。
4. Recovery/Removal 现状数值（0x63 `report_timing_summary` 详路径段统计，覆盖各组最差项）：
   - Recovery (Max at Slow) 最小 **+0.177 ns**（报告详路径中另有 Fast corner 项；Slow 详路径最小 0.177）；
   - Removal (Min at Fast / Slow) 最小 **+0.103 / +0.120 ns**；
   均远离 0 ⇒ **已受检的 recovery/removal 路径本身余量健康**；问题是**没被覆盖的跨域/外部 IO 复位路径**与**沿间 CLR 毛刺**，而不是已检路径余量不够。""",
"""3. 对 `reset_n & hls_rst_n`（`u_cfg_demux` / `u_slow_cfg`）：已由 `INIT=4'h7` NAND2 + `reset_n_IBUF` 与 `hls_rst_n` 两个输入网**物理坐实**——`reset_n` 是外部原始异步输入脚（PCIe PERST#，J9，缺 `set_input_delay`，见 §3.4），未先在目标域同步就与 `hls_rst_n`（`hls_rst_n_r_reg` 看门狗寄存器）相与后异步清内部触发器。这与 `wrapper_p4.v:661-662` 自定纪律“`reset_n` 先各自 2FF 同步进本域，再在本域内相与，不能与 `reset_n` 组合”**直接不一致**。而且组合复位切换时（如看门狗 `hls_rst_n` 拉低/恢复与外部 `reset_n` 状态接近）还存在两源交叠窗口。
4. Recovery/Removal **精确 `-to` 全集查询实测**（`get_timing_paths -to` 全部 **64,305** 个 `/CLR|/PRE` 引脚，证据 `raw/sta_extra/recovery_removal_exact.txt` 与 `recovery_worst10_full.rpt`；另与旧 `timing_summary` 详路径段数值一致）：
   - **已受检的内部时钟源路径余量健康**：Recovery（`delay_type=max`，Max at Slow Process Corner，Path Group `**async_default**`）全局最小 **+0.177 ns**（`u_pcie_xdma/.../user_reset_reg/C → u_snap_fe/dout_a_reg[68]/CLR`，`pcie_axi_aclk` 同域；逻辑 0 级、纯高扇出 `fo=7458` 网线路由延时 3.551 ns 占数据延时 97.45%，已扣 Clock Uncertainty 0.046 ns；worst-20 全为该 `user_reset` 同域路径）。Removal（`delay_type=min`）全局最小 **+0.103 ns**（`pcie_axi_aclk` 内 `reg_cold_reset_reg[1]` → `reg_state_reg`），worst-20 其余在 **0.106–0.119 ns**（含 `pcie_ref_clk` GT 复位、`u_snap_fe/rstb_sync_reg[1]` `rxoutclk_out[0]_1` 域 +0.111、`u_txcdc_ch0/rd_rst_sync_reg[1]` `txoutclk_out[0]` 域 +0.113）。均远离 0。
   - **关键盲区坐实（比“余量小”严重得多的发现）**：用 `-from reset_n` 查外部端口出发的路径（max 与 min 各查一次，`-max_paths 200000` 未触及截断上限），两次各返回 **1,743 条路径，其中 `slack` 为字符串空值（无起点时钟、无法计算余量）的 = 1,743 条（100%），有数值余量的 = 0 条**！按终点时钟分布：`g_hw.clk_out0`（`dp_clk` 域）**1,560 条**、`rxoutclk_out[0]_1` 112、`pcie_axi_aclk` 41、`g_real.clk_out0` 12、`txoutclk_out[0]_1` 6、`txoutclk_out[0]` 5、`rxoutclk_out[0]` 5、`pcie_ref_clk` 2（证据 `raw/sta_extra/reset_n_and_rec_domains.txt` 顶部 `rn_max/rn_min` 汇总段；该文件底部 `DOM` 行是整域 setup/hold 交叉核对而非 recovery/removal，已在 `README_sta_extra.txt` 明确标注，勿混用）。加 `-user_ignored` 也只多出 PCIe IP 自身 false_path 覆盖的 2 个 `arststages_ff_reg` CLR。
     ⇒ **`reset_n` 撤销沿到 `dp_clk` 域 1,560 个寄存器 CLR 及 MAC/APP 域寄存器 CLR 的 recovery/removal 在 STA 中完全不受检**（因为 `reset_n` 是没有时钟关系的原始输入脚）。“Recovery/Removal 余量 +0.177/+0.103 很健康”这句话**只对内部时钟源复位成立，绝不能拿来给外部 `reset_n` 释放背书**！这从约束层面把 §3.3 的风险坐实为**确定性存在的未检路径面**，而非理论猜测。"""))

# 6. Section 3.3 last bullet (remove "补查" pending wording)
repls.append((
"- 补查 `lut_trace`（端口安全版）确认前 10 条 LUT 的 `INIT` 与真实输入网，按“是否可产生断言态毛刺 / recovery 是否受检”逐条销项（§8 收尾附结果）。",
"- 验证补强：为异步复位同步器增加 `ASYNC_REG` 属性后，对**同步链输出→同域 CLR**的 recovery/removal 做按目标时钟分组的硬门（至少把 `dp_clk`/`g_hw.clk_out0` 主域 min recovery/removal 纳入硬门报告），同时检查同步释放级数（≥2FF）覆盖首级释放亚稳态收敛时间；彻底整改后重新跑 `check_timing` 确认不再依赖 `reset_n` 原始 IO 直接驱动数据通路 CLR。"))

# 7. Section 3.4 exact port names
repls.append((
"- `check_timing` 报告 `no_input_delay (3)`、`no_output_delay (7)`（HIGH）；`TIMING-18` 明确指出：**`reset_n` 相对 `gtrefclk0`、`pcie_ref_clk` 缺 input delay**。UART TX / LED / `sfp_tx_dis` 等慢速输出脚若无输出延迟属常见可豁免项，但应逐个列名核对（不要只留计数 3/7）。对于参与异步复位释放的 `reset_n`，正确处理是**不在 IO 上伪设同步 input delay 假装受控，而是按 §3.3 在内部做本域同步释放**，再对其余需要跨芯片时序的 IO 补真实板级约束。",
"- `check_timing -verbose` 逐端口名单已实测落盘（`raw/sta_extra/check_timing_verbose.rpt`），与先前猜测的类别完全吻合、现已精确到名字：\n  - **`no_input_delay (3)` = `reset_n`、`sfp1_rx_los`、`sfp2_rx_los`**（HIGH）。3 个全是**异步复位/光模块失锁状态输入**，没有任何高速同步数据输入缺 input delay。`TIMING-18` 点名的 `reset_n` 相对 `gtrefclk0`、`pcie_ref_clk` 缺 input delay 只是后果表象；结合 §3.3 实测 `from reset_n` 1,743 条路径 `slack` 全空，正确处理是**在内部做各目标域 2FF `ASYNC_REG` 同步释放（async-assert / sync-deassert），使 STA 检查同步后的时钟域内释放关系**，而不是给 `reset_n` 伪设 `set_input_delay` 假装同步受控；`sfp*_rx_los` 同样应核其消费端有同步器（若没有则补同步，不用伪 IO delay 糊）。\n  - **`no_output_delay (7)` = `led_d0`、`led_d1`、`led_d2`、`led_d3`、`sfp1_tx_dis`、`sfp2_tx_dis`、`uart_txd`**（HIGH）。7 个**全部**是 LED / SFP 光模块关断 / UART TX 慢速管理输出脚，**没有任何高速数据输出脚缺 output delay**。处置：显式加约束豁免或按慢速板级接口补真实约束（例如 `set_false_path -to [get_ports {led_* sfp*_tx_dis uart_txd}]` 或设真实 `set_output_delay`，纳入 XDC 审查），消除每轮 methodology `TIMING-18` 噪声，让真正的 IO 约束缺口露头。"))

# 8. Section 8.6 intro pointer
repls.append((
"> 这一节是独立于 A13 `win_id` 归属修之外的**新机理主线**。它的单测与官方回归已经全部跑完并取得严格机器 PASS（`RC=0`），4 象限分解（归属修 × 写序）正在/稍后汇总于 §8.7。**建议所有阅读者先看这一节再决定下一刀改什么**。",
"> 这一节是独立于 A13 `win_id` 归属修之外的**新机理主线**。它的单测与官方回归已经全部跑完并取得严格机器 PASS（`RC=0`），4 象限分解（归属修 × 写序）也已完成（32/32 轮串行 `RC=0`，结果与四象限结论见 §8.7，修订后的板级路线见 §8.8）。**建议所有阅读者先看这一节与 §8.7 再决定下一刀改什么**。"))

# 9. Section 8.6 F 2x2 paragraph -> strategy-pure / single-variable correction + xsim answer on W1-only
repls.append((
"""- **最干净、最有信息量的下一步板级设计 = 2×2 析因矩阵（见 §8.8 汇总详案）**：
  把 `{无归属修, 有归属修}` × `{无 W1, 有 W1}` 四个象限做成 4 个位流（其中 `0x5C`、`0x63` **已经存在且 sha 已核**，只需新建 **2 个**小构建 `W1-only`（`0x5C`+W1）和 `BOTH`（`0x63`+W1）），在**同一台架、同一预注册判据、同一互斥锁下**做 A/B 对照：
  - 若 **W1-only 在板上也接近或达到 BOTH 的效果**：说明板级 A13 主因就是窗口对撕裂（`win_id` 补丁甚至可以省掉，省去它引入的比较器扇出与布局扰动——这可能让**时序也跟着变好**！因为 `win_id_d` 相关逻辑在 0x63 路径上存在，而 W1 不加 TX 侧比较器）；
  - 若 **BOTH 显著优于任一单修**：证明两条机制在板上都独立存在、互补叠加，产品应同时带两者（并进入 Phase 1/2 把窗口对与上下文做成结构性原子/向量机制，而不长期靠分散补丁）；
  - 若 **两者在板上都不彻底**：说明板上还有第三机制（如 `estab_en`/配置半记录、retx ring 别名、`tcp_rx` `pend` 更新内容语义、板级 C2H/队列背压等），用预注册的失败形态分类与首漏 pcap 分支继续定位，不再盲猜。
- **时序策略联动**：如果 W1-only 在板级功能上有效且其 STA 余量优于 0x63（因为去掉了 `win_id_d` 比较器路径或减轻了 `tx`/`rx` 争用拍），这可能是**功能和时序双赢**的切口；但十臂已教过我们布局扰动不可预设方向，所以一切按构建门实测、不提前承诺 WNS。""",
"""- **关于“能不能只上 W1、省掉 `win_id` 归属修”——xsim 4 象限已经先给出强否定证据（详见 §8.7）**：
  在 `BASE_W1`（无归属修 + W1 换序）下，8 组配置有 **5 组仍 FAIL**：`clean8_burst_p0_s101` / `clean8_burst_p1_s303` 仍出现 `hole_late = 621 / 698` 与 `wrong_sample` 跨槽误开，`brto_clean_burst` 三臂更出现 `hole_late = 947` 与 `maxexc` 数十万字节跳变。原因是 W1 只管同连接 `{snd_una, snd_wnd}` 配对一致性，**管不到 `win_open` 样本被拿错连接（`rb_id` 复用偏斜）**。因此**产品主线默认应带“归属修 + W1”两者**，而不是把 W1 当作省掉归属修的理由（板级是否完全复现该格局由 §8.8 的 A/B 实验裁决，但先验权重已明确倒向两者都要）。
- **板级 A/B / 析因方案已按“策略不混杂”原则修订（详案见 §8.8，取代本小节旧版“0x5C/0x63 直接拼 2×2、只新建 2 件”的说法）**：
  - 亲核 `run_build_0x5C_a3ep.bat` 与 `run_build_0x63_winid_exploreprpo.bat`：两者除 `P11_IMPL_STRATEGY`（`0x5C` = `Performance_Auto_1`，`0x63` = `Performance_ExplorePostRoutePhysOpt`）外**其它 env 全同**（含 `Flow_PerfOptimized_high` 综合策略、`p11fix_fin_r1_r3b2` HLS 变体、`P11_DIAG_TX=1`、`WIN_CAP_5=0x8000`），RTL 差 `win_id` 补丁（`git diff 04015279 30d72065 -- rtl/ board/wrapper_p4.v` 仅 `rtl/tcp_tx_frame.v` +15/−4 与 `wrapper_p4.v` BID 行）。因此**直接拿现成 `0x5C` 当“无归属修”格去拼 2×2 会混入 impl 策略变量**，不再作为首选析因格（`0x5C` 仍可作外部历史基线参考）。
  - **首选方案 M（最小单变量、1 件新构建）**：只新建 1 件 `BOTH`（`0x63` 源 + `tcp_rx.v` W1，策略/env 与 `0x63` 逐字相同），在板上与现成 `0x63`（同策略、同 `P11_DIAG_TX` 观测字义，仅差 W1 单变量）直接 A/B。
  - **完整方案 F（严格同策略 2×2 析因、3 件新构建）**：四格全部固定 `0x63` 策略/env，`FIX_O0` 复用现成 `0x63`，新建同策略 `BASE_O0`（`0x63` 源 `tcp_tx_frame` 退回 `3874e521~1` blob）、`BASE_W1`（BASE `tcp_tx_frame` + W1 `tcp_rx`）、`FIX_W1`（0x63 `tcp_tx_frame` + W1 `tcp_rx`）三件。
  - 时序联动预期仍保持谨慎：W1 在 `tcp_rx` 侧改顺序，不新增 TX 侧比较器，理论上不加深 TX `win_open` 锥；但十臂已证明布局扰动方向不可预设，一切以隔离环境实测门读数为准。"""))

for i, (o, n) in enumerate(repls):
    c = txt.count(o)
    assert c == 1, "replacement %d anchor count=%d (expected 1); head=%r" % (i, c, o[:80])
    txt = txt.replace(o, n, 1)

sec87_88 = """
---

### 8.7 4 象限分解实测结果与 `FIX_O0` 残余停滞终态探针（全部跑完，`RC=0`）

> **证据级别**：【已证 · 单元 xsim（32 轮）+ 终态寄存器探针复跑】。
> **正式数据集目录**：`kimi_step1_20261220/raw/xsim_pairorder/`（`results.json` 32 条、`summary.tsv`、32 份 `*.xs.log`、`run.log` 末尾 `PAIR_ORDER_V2_ALL_DONE count=32`，顶层脚本日志 `raw_pair_order_v2.log` 末尾 `PO_V2_RC=0`）。
> **生成脚本**：`run_pair_order_sim.py`（正式修正版）、`gen_po_table.py`（生成下表 `raw/generated_tables/sec_8_7_po_table.md`）。

#### A. 实验设计与防错硬校验（为什么这批数据可信）

1. **四个象限的定义与物理含义**：
   - 归属维 `BASE` vs `FIX`：DUT `tcp_tx_frame.v` 取自 git blob——`BASE` = `3874e521~1:rtl/tcp_tx_frame.v`（无 `win_id_d` 归属修的 A13 前基线），`FIX` = `HEAD:rtl/tcp_tx_frame.v`（含 `3874e521` 的 `win_id_d == s_axis_tid` 归属修；与 `0x63` 位流在该文件上**完全相同**——已核 `git diff 30d72065 HEAD -- rtl/tcp_tx_frame.v` 为空，见 §8.8 A）。两点之间该文件端口零差异（只用 `ifdef` 内部信号，TB 端口表不变）。
   - 写序维 `O0` vs `W1`：作用于 **TB 内模仿 `tcp_rx` / peer TCB 写入器的 2 步写字段顺序**（`tb_a13_param.v` 里的 `tb_upd_sel`/`tb_upd_val`）——`O0` 为原序 `sel 2 (snd_una) → sel 4 (snd_wnd)`（对应原版真实 `tcp_rx` drain `drn=2→3`），`W1` 为换序 `sel 4 (snd_wnd) → sel 2 (snd_una)`（对应 W1 修后真实 `tcp_rx` drain `drn=2→3` 的新字段映射）。
     *注意区分*：W1 在真实硬件中改的是 **`rtl/tcp_rx.v`**；在本 4 象限单元矩阵中为了和 `tb_a13_crawl` 系 TB 对齐、保持单一控制变量，W1 施加在 **TB 的 TCB 写字器**上（写进同一个 `tcb`、同一套 `TX > peer` 写口仲裁 `tb_gnt = !sel_tx`，`max_tx_run=1` 下等效于 RX/peer 写被 TX 写插入阻挡的物理过程）。真实 `rtl/tcp_rx.v` W1 已由 §8.6 C/D 的真实模块单测与官方回归单独证明。
   - 宏实现纪律：`` `ifdef A13_WND_FIRST `` 只在 `W1` 象限用裸 `-d A13_WND_FIRST` 定义，`O0` **完全不定义该宏**（首轮误传 `A13_WND_FIRST=0` 导致 `ifdef` 为真的教训已记入 §8.1 第 3 条，误标批次单独隔离在 `raw/xsim_pairorder_attempt1_ifdef_bug/`，未混入本数据集）。
2. **配置集合（8 组 × 4 象限 = 32 轮，串行执行）**：
   - `RTO_LIM = 16`（快 RTO 档）的 `clean8_rr_p0`、`clean8_burst_p0_s101`、`clean8_burst_p1_s303`（其中 `clean8_burst_*` 带 `src_mode=1` 随机同连接突发、`tready_mode=1` 随机反压、`ack_jit=1500`、`drain_jit=2000`）；
   - `RTO_LIM = 12207`（**20 ms @156.25 MHz 真实尺度慢 RTO 档**，`rto=12207` 次访问 × 16 tick × 16 conn = 至少 3.125M 拍一次 RTO）的 `brto_clean_rr_p0/p1` 与 `brto_clean_burst_p0/p1` 及新增 `brto_clean_burst_p1_ps64`（`persist` 0/1 与 `PS_BASE/PS_MAX` 参数对照）。所有臂 `CY_MAX` = 快档 1.2M 拍 / 慢档 4.2M 拍，`A13_MIN_PROG` 宏与外部 `kimi_a13_verdict.py` 判据统一传 `8×2920 = 23,360`。
3. **对照锚点硬相等断言（防“以为改了 A、实际改了 B”）**：脚本在每轮跑完后，把所有与已归档干净 30 轮矩阵重叠的 `O0` 轮（`BASE_O0` 与 `FIX_O0`）的四项核心指标元组 `(stat_frames, max_hole_late, max_hole_all, min_prog)` 与 `raw/xsim/results.json` 逐项硬比，**不等即写中止 JSON 并抛异常停止全批**。最终结果：**7 个重叠配置臂 × 2 个 O0 象限 = 14 项 `anchor_match` 全为 `True`**（`brto_clean_burst_p1_ps64` 为本批新增臂，不在原 30 轮归档中，故其 2 个 O0 项无归档锚点可比，明确标 `ABSENT` 而非伪造 True）。32 轮 `INVALID` 数 = **0**。

#### B. 四象限完整结果表（`f=stat_frames`，`mp=min_prog`，`hl=max_hole_late`）

""" + po_tbl + """

补充关键观测（从各轮 `xs.log` 的 `A13_PARAM CONN` 与 `A13_PARAM SUMMARY` 行直接读取）：

- **`FIX_W1` 8 个臂不仅 `status=PASS`，而且 `hole_all` 也全为 `0`（8/8 臂 `hole_all=0`、`closed_stale` 全 0）**；`BASE_O0` 8 个臂全 `FAIL`（0/8 PASS）。`INVALID` 全表为 0。
- **单修各自的失败区清晰不重叠**：
  - `FIX_O0`（≈0x63 的 TX 逻辑）失败 **3 臂**：恰好是 `brto_clean_burst_p0`、`brto_clean_burst_p1`、`brto_clean_burst_p1_ps64`（慢 RTO 20 ms + burst 源 + `tready` 反压 + ACK/drain 抖动），三臂数值完全一样（`f=38, mp=2920, hl=0, ha=0`）——**seq 洞全消，但吞吐近乎冻结**。
  - `BASE_W1`（仅 W1 换序、无归属修）失败 **5 臂**：`clean8_burst_p0_s101`（`f=3446, mp=84680, hl=621`）、`clean8_burst_p1_s303`（`f=3439, mp=90520, hl=698`）、以及 `brto_clean_burst` 三臂（`f=4878, mp=2920, hl=947`）。抓 `CONN` 行可见 `BASE_W1 brto_clean_burst_p0` 的 `conn=4,6,7` 有 **`wrong_sample` = 509/475/408**、**`closed_stale` = 509/475/408**、`maxexc`（历史 `snd_nxt-prcv` 最大超出）高达 **743,140 / 693,500 / 597,140 B**——**跨连接窗口样本被误用导致的错帧/跳序极其剧烈**（与 `FIX_O0` 的 `wrong_sample=0, closed_stale=0` 形成鲜明对照）。而 `FIX_O0` 的 `wrong_sample` 与 `closed_stale` 全 0（归属修确实根治了样本错配）。
- **`brto_clean_rr` 与 `clean8_rr` 象限格局为 `[FAIL, PASS, PASS, PASS]`**：W1 单独即可过且 `mp` 最高（`brto_clean_rr` 上 `BASE_W1`/`FIX_W1` `mp=1,579,720`，`FIX_O0` `mp=404,420` 也 PASS 但流量少很多），归属修叠加在这两臂上无负面影响。

#### C. `FIX_O0` 在 `brto_clean_burst` 只发 38 帧的真相（终态寄存器探针实证，不靠猜）

为了把 §8.5 当时标注“次级未完全拆解”的 `FIX_O0` 残余停滞彻底弄清，本轮补跑了 `probe_fixo0_end.py`（脚本在本研究目录，输出 `raw/fixo0_end_probe/probe_summary.txt`、`probe_meta.json`、`xs_full.log`）：在**完全隔离的临时目录**重跑同一 `FIX_O0__brto_clean_burst_p0` 配置并在结束拍打印 TCB 与 TB peer 全量终态寄存器。结果 **8 条 `CONN` 行与归档运行逐字节完全相同**（`conn_lines_bit_identical_to_archived=True`，`f=38` 复现）——探针没有改变 DUT 行为。（诚实备注：探针里两个辅助时间戳计数器 `last_sel4_c`/`last_tcb_wr_c` 因插入位置落在 TB 写器 `!w_busy` 分支内而只记了部分事件，这两个计数字段不作证据使用；下述引用的全部是 `cyc=CY_MAX` 直接读取的寄存器值。）

`cyc = 4,200,000` 时的实测终态：

- 源与帧器状态（`END_SRC`）：
  `s_tid=0  s_tvalid=1  s_tready=0  start_id=0  rb_id=0  ack_pend_r=0  svc=0  ring_eval=0  scan_now=0  rx_state=0(RX_IDLE)  recv_first=1  win_open=0  win_id_d=0  wnd_open_ok=0  start_data=0  fifo_full=0  bank_rdy=00  tx_blk_sid=0  drain_r=0  ep_ok=1`。
- 8 条连接的共同窗口状态（`END_CONN` 汇总）：
  **全部 8 条连接 `snd_wnd = 1460`、`pa_winq = 1460`、`pbuf = 1460`、`pa_dirty = 0`、`dly_cnt = 0`、`drain_cnt = 0`、`state = 1 (ESTAB)`**！其中：
  - **conn 0、3、6**：`inflight = snd_nxt − snd_una = 1460`（且 `snd_una == prcv`、`snd_nxt = prcv + 1460`）——对端缓冲 `pbuf=1460`（只装了一半，本可再收 1460 B），TCB 在飞也是 1460，于是 **`win_diff(1460) < win_cap(1460)` 不成立 ⇒ `win_open=0`（窗口满关）**；
  - **conn 1、2、4、5、7**：`inflight = 0`（`snd_nxt == snd_una == prcv`），`snd_wnd = 1460`——**这 5 条连接的窗口门其实是开着的（`0 < 1460`）**！

把以上事实串成完整因果链（每一步都有源码锚点或寄存器读数支撑）：

1. **窗口收缩期发出超出对端缓冲右沿的 1 帧**：对端把 `pbuf` 填到 `RCVBUF=2920` 时通告 `win=0`（`pa_winq=0`），排空 1 MSS 后 `pbuf` 回 1460、`pa_winq` 回 1460。由于 `O0` 顺序先写 `snd_una` 后写 `snd_wnd`，在“`ack` 推进但 `win` 收缩”的 ACK 更新过程中，TCB 中间态出现“**新的小在飞 `inflight` + 旧的较大 `snd_wnd`**”（§8.6 已用 `WIN TEAR` 铁证此组合必产生 1–13 拍 `win_open=1` 假开窗）。DUT 借这扇假窗启动（`starts` 计到了这帧，`snd_nxt` 当场 `+1460`）并发出一个 1460 B 帧；若它到达对端时正撞上对端 `pbuf` 仍为 2920 或右沿不容纳的窗口期，TB 对端按规则走 `else` 分支**丢弃该段、只重复 ACK 旧 `prcv` 并回 `RCVBUF - pbuf` 窗口**（`tb_a13_param.v:472-478`）。
2. **留下永久性的“1 MSS 幽灵在飞 / 非零满窗”状态**：被丢的那 1460 B 永远得不到覆盖它的 ACK，于是该连接长期停在 **`snd_nxt = prcv + 1460`、`snd_una = prcv` ⇒ `inflight = 1460`，而对端恢复后通告 `snd_wnd = 1460`** —— 恰好 **`inflight == snd_wnd`**，`win_open` 因严格小于 `1460 < 1460` 为 0 而关闭。注意终态 `maxexc`（历史峰值）是 1460 或 2920 的历史记录，`hole_all=0` 说明线上没出现 `seq > prcv` 的跳号帧（这是超右沿拒收/容量拒收形态，不是跳号洞）。
3. **为什么 `persist=0`、`persist=1` 和 `ps_base=64` 三档结果逐位一模一样**：
   - `tcp_tx_frame.v:910` 与 `:1464-1470` 的 **persist 武装条件 `ps_arm` 硬性要求 `rb_snd_wnd == 0`**；而卡死时 `snd_wnd = 1460 ≠ 0` ⇒ **persist 计时器从不武装、从不发零窗探询**！所以 `p0`（`PERSIST_EN=0`）、`p1`（`PERSIST_EN=1`）和 `ps64`（改 persist 退避参数）在数值上 100% 相同——这不是仿真 bug，而是**卡死形态不是零窗（`win=0`），是 `infl == wnd = 1460` 的非零满窗**。
   - 同时 **RTO 计时条件**（`:1452`）`scan_estab && (rb_snd_wnd != 0 && rb_snd_nxt != rb_snd_una)` 在 conn 0/3/6 上是成立的（`wnd=1460≠0` 且 `nxt≠una`），所以 RTO 计时器在走；**但时间尺度决定了它来不及救**：`scan_tick` 每 16 拍一次、`scan_id` 每 `scan_now` 加 1（`:613,1497`），一条连接每 `16 tick × 16 槽 = 256` 拍才被访问一次（且 `scan_now` 还受 `rx_idle && !ack_pend_r && !svc && !ring_eval && !rx_flush` 门控，繁忙时更稀，`tcp_tx_frame.v:671-673`），`RTO_LIM = 12,207` 次访问 ⇒ **单次 RTO 超时至少 `12,207 × 256 = 3,124,992` 拍（≈20 ms @156.25 MHz），在 ACK 频繁占用下还要拉长**。整段仿真总长只有 `4,200,000` 拍（**≈26.88 ms @156.25 MHz**），而各连接在仿真中段（百万拍量级内）就已经陆续进入残余态，**到最后一次 TCB 窗口更新后，剩余仿真时间连 1 次完整慢 RTO 周期都不够**（全场 `stat_retx` 仅 `1` 次）。这定量解释了为什么 `stat_retx≈0`、不是靠重传救不回来，而是**慢 RTO 的物理周期 ≈ 整个仿真窗的 3/4，尾段停摆根本等不到 RTO**。
4. **为什么其它 5 条窗口开着的连接也不发数据——单一共享 `s_axis` 的队头阻塞（HOL）**：单元 TB 只有**一条** 64 位 AXIS 源总线给全部 8 条连接送帧（`s_tid` 选中一条连接后，只要 `s_tvalid=1` 且 `s_tready=0` 就不可撤换，`s_tid` 一直挂在队头那条连接上）。终态 `s_tid = 0` 恰好停在窗口已关死的 conn 0 上 ⇒ **conn 0 一条连接的非零满窗卡死了整条共享源总线**，把 `infl=0, snd_wnd=1460` 本可继续发的 conn 1/2/4/5/7 一起饿住（它们 `starts` 停在 2~11 不是自身窗口关了，而是源总线轮不到它们）。

**为什么 W1（先写 `snd_wnd` 后写 `snd_una`）能从源头斩断这条链**：
- 当对端通告“窗口收缩/右沿不扩”的 ACK 时，W1 先把 **`snd_wnd` 写小**（`w_new`），此时 `snd_una` 还是旧值（`inflight` 仍按旧的大在飞算）⇒ `G(u_old, w_new)` **立刻变紧甚至关窗**；随后把 `snd_una` 推进到 `u_new` 时，`snd_wnd` 已经是收缩后的新值 ⇒ 窗口门是**单调收敛到终态门值**的（§8.6 B 定理 `G(u_old,w_new) ≤ G(u_new,w_new)`）。
- 于是 DUT **不会在窗口收缩期间被假开窗诱导发出超右沿帧**，也就不会产生“被对端丢掉、永不 ACK 的 1 MSS 幽灵在飞”，自然不需要等 20 ms RTO 救援（`FIX_W1` 三臂 `stat_retx=0`、每连接 `mp` 达 141k–210 KB、`starts` 97–144、`maxexc` 仅历史启动段 1460/2920 而无 `wrong_sample`/`closed_stale`）。

**与两条机制的独立性总结**：
- 归属修（`FIX`）消除的是 **`rb_id` 跨槽样本错配**（`wrong_sample`、`closed_stale`、跳号 `hole` 与大 `maxexc`）；
- W1 消除的是 **同槽 `{snd_una, snd_wnd}` 配对撕裂导致的过渡假开窗与越窗丢段**（`infl` 幽灵偏移与随后的 `infl==wnd` 窗口锁闭）；
- 两条机制互不替代：`BASE_W1` 在 burst 臂仍被 `rb_id` 错配打出大 seq 洞（`hl=621/698/947`）；`FIX_O0` 在慢 RTO burst 臂仍被撕裂窗打出非零满窗锁闭（`f=38`）；**只有 `FIX_W1` 同时关上两扇门（8/8 PASS，`hole_all=0`）**。

#### D. 4 象限与探针的模型边界（防止把单元结论直接等同于板级发生率）

1. **共享源 HOL 放大效应是 TB 拓扑相关的**：单元里 1 条 `s_axis` 喂 8 条连接，1 条连接窗口锁闭会把其余 7 条一起堵死。真实 wrapper 中 `app_multi8` / HLS app 到 `tcp_tx_frame.s_axis` 的组织（是否每连接独立队列、选路仲裁是否跳过窗闭槽）决定板上是否同样发生跨连接连带饿死——**但单连接自身的 `infl` 幽灵偏移与窗闭本身是在真实 `tcb` + `tcp_tx_frame` 上发生的，不依赖 TB 源模型**。板上 A/B 必须分连接看零字节/停顿分布（不能只看端口总吞吐——端口吞吐可能因 HOL 或旁路其它连接而表现不同）。
2. **TB peer 缓冲排空是简化规则**：`pbuf` 只有恰满 `RCVBUF=2920`（`pbuf+p_plen == RCVBUF`）才触发一次 1 MSS 延迟排空（`tb_a13_param.v:468,485-494`），排空后停在 `pbuf=1460` 不再继续排空，直到下一帧再填满。真实 Linux 对端会连续 SACK/ACK/排空窗口并伴随更复杂的 `win` 轨迹，因此**单元里卡死连接的比例（5/8 或 3/8）与 `mp` 数值不可直接外推为板级失败率**；可外推的是**硬件机制本身（撕裂假开窗、跨槽样本误用）已被寄存器级与线上帧级双重证实存在且被对应修法消除**。
3. **单元编译宏与产品差异**：单元 `tb_a13_param` 未定义 `APP_MODE`（`P11_DEFS` 里板构建有 `APP_MODE=1`，`build_p7b_ku5p.tcl:52`），因此单元里 `st_ok`/`scan_estab` 编译为常量 `1`（`tcp_tx_frame.v:631-636`）。本 TB 在 init 时把所有槽 `tcb.state_r` 设为 `4'd1` 且不改 state（`:381`），对这些全程 ESTAB 的槽 `st_ok=1` 与产品门一致；但产品里非 ESTAB/配置中槽的状态门交互仍须 wrapper 级仿真门覆盖（§8.8 B）。
4. **真实 `tcp_rx` W1 的三字段顺序细节**：真实 `tcp_rx` drain 写 3 个字段而非 TB peer 写器的 2 个——W1 后是 `rcv_nxt (drn=1, sel=0) → snd_wnd (drn=2, sel=4) → snd_una (drn=3, sel=2)`。`rcv_nxt` **不进入 `win_open` 公式**（`tcb.v:162` 只用 `snd_nxt/snd_una/snd_wnd`），所以先写 `rcv_nxt` 不引入 `{u,w}` 配对撕裂；从写 `snd_wnd` 那一沿之后到写 `snd_una` 之前的所有拍（无论被 TX 写插多少拍），TCB 窗口对状态都严格是 `(u_old, w_new)`，单调保序定理完整成立。

---

### 8.8 修订后的首选行动路线与请用户拍板的授权菜单

> 本节是给下一轮（及后续接手会话）的**可直接执行的决策入口**。所有构建、改 RTL、wrapper 级正式仿真批、烧板动作**本轮均未执行**，严格等待用户逐项授权。

#### A. 源码、策略与观测几何的精确锚点（已逐项 `git`/脚本亲核，防张冠李戴）

1. **`0x63` 与 `0x5C` 的精确源码提交与差异面**：
   - `0x5C` 源码提交 = **`04015279`**（2026-12-07 02:42:37，`wrapper_p4.v:6785` `BUILD_ID_V = 32'h0000005C`），位流 sha256 `11e94eab…f7`（§1 已锚定），构建脚本 `p11_a1a4_20261206/run_build_0x5C_a3ep.bat`。
   - `0x63` 源码提交 = **`30d72065`**（2026-12-19 **19:27:21** 提交设 `BUILD_ID_V = 32'h00000063`；构建日志 pre-archive 时间戳 `20261219_192818` = 19:28:18 启动，时间严丝合缝；`20261219_205000_0x63` 目录是 20:50 下一轮启动时的 pre-archive），位流 sha256 `6f17a7d8…95`，构建脚本 `p11_a1a4_20261206/run_build_0x63_winid_exploreprpo.bat`。
   - `0x5C` → `0x63` 的全部 RTL/wrapper 差异（`git diff 04015279 30d72065 -- rtl/ board/wrapper_p4.v`）= **仅 `rtl/tcp_tx_frame.v`（+15/−4，`win_id_d` 归属修）与 `wrapper_p4.v` BID 一行**。`0x63`（`30d72065`）与当前 `HEAD`（`84eeeb56`）在 `rtl/`、`board/build_p7b_ku5p.tcl`、`board/run_build_p7b_ku5p.bat` 上**零差异**，`board/wrapper_p4.v` 仅差 BID 一行（`0x63`→`0x69`）——即**当前 HEAD 的 RTL 就是 `0x63` 的 RTL**（但没有 `0x63` 的 BID，绝不能直接构建 HEAD 冒充 `0x63`）。
   - `0x63` 与 `0x5C` 的构建 env **唯一差异** = `P11_IMPL_STRATEGY`（`0x63` 用 `Performance_ExplorePostRoutePhysOpt`，`0x5C` 用 `Performance_Auto_1`）；综合策略均为 `Flow_PerfOptimized_high`，`P11_CFG=c4`、`P11_APP8=1`、`P11_APP8_OCC=1`、`P11_APP8_CDC=1`、`P11_HLS_VARIANT=p11fix_fin_r1_r3b2`（179 个文件已全部跟踪在 git 中，路径 `_proj_10g/notes/p11_synfix_20261105/hls_archive_p11fix_fin_r1_r3b2`）、`P11_INIT_LIVE=1`、`P11_DIAG_TX=1`、`P11_STA_MIN_NS=0.049` 完全相同，`WIN_CAP_5=0x8000` 也相同。因此两件 bat 下 **W71/W72 同为 TX 诊断束（`P11_DIAG_TX=1`）字义不变**（§1），快照 NW=98 / UNIMPL=0x1B8 不变。
2. **为什么 `0x5C` 不直接拿来拼 2×2**：`0x5C` 与 `0x63` 同时差“`win_id` 归属修”和“impl 策略（`Auto_1` vs `ExplorePostRoutePhysOpt`）”两件事。若用 `0x5C` 作 `BASE_O0`、`0x63` 作 `FIX_O0` 去算归属修主效应，会把 impl 策略差异一起算进归属修里（十臂已证明同 RTL 换策略 WNS 可从 −0.951 摆到 +0.046，功能布局扰动同理不可忽略）。另外 `0x5C` 家族门 min `0.032` 当年差 17 ps 是用户裁定放宽烧板的，`0x63` 家族门 min `0.048` 差 1 ps 是用户裁定“不放宽”的——两件的原始放行身份也不同。

#### B. 动手前必过的两道前置门（先仿真、后构建、再烧板，顺序不可颠倒）

**第 A 道门：W1 的 wrapper / 全链仿真生死门（在隔离目录跑，严禁污染主树与他人文件）**

- **隔离方法（已核脚本自定位能力）**：用 `git archive <base_commit> | tar -x -C D:/p11_isolated/<runid>` 把指定提交导出到**主仓目录之外**的全新目录（**不要用 `git worktree`** 以免在主仓 `.git/worktrees` 写管理文件；也不要直接改主工作树）。`git archive` 包含全部跟踪 RTL/TB/`sim/`/`tools/`/`board/`/`hls/src` 和 179 文件 HLS 网表变体归档；`build_p7b_ku5p.tcl` 用 `create_ip` 从本机 Vivado 2025.2 catalog 现建 IP（不依赖 gitignored IP 缓存），`run_build_p7b_ku5p.bat` 与 `build_p7b_ku5p.tcl` 均用 `%~dp0` / `[info script]` 自定位到导出副本内部（报告、工程、pre-archive 全写副本内部）。在副本里改 `rtl/tcp_rx.v`（打 W1 4 处替换，严格按 §8.6 E 表 + 同步头注释）**完全不碰主仓文件**。
- **防“假隔离”硬校验（重要，本轮 grep 实测抓出的坑）**：`sim/` 下有 **44 个 `.bat` 文件硬编码了 `XCKU5PMini` / 主仓绝对路径**（例如 `sim/f4sim/*.bat`、`sim/fifoasync/*.bat`、`sim/p4sim/*.bat` 等），直接从副本调用原 `.bat` 可能**静默去编/写主仓文件**！因此：
  - 在隔离副本里跑任何仿真 `.bat` 前，先 grep 该 bat 及其调用的子脚本是否含 `XCKU5PMini` 或 `D:\\\\repo`；若有，**只在隔离副本内**把这些路径字符串替换为隔离根目录（或像本轮 `run_w1_regress.py` 那样写独立 Python runner，直接调 `xvlog/xelab/xsim` 并传隔离副本绝对路径）。
  - **编译来源哨兵检查**：每轮 gate 解析 `xv.log`/`xelab` 日志或 `-f` 清单里的每个源文件绝对路径，断言**没有任何源文件路径指向主仓 `D:/repo/XCKU5PMini/udp_hls_10g/`**（命中即判该 gate INVALID 并中止，绝不采信 PASS）。
- **必跑清单（W1 补丁 vs 同环境 ORIG 对照两臂）**：
  1. 官方 `tb_tcp_rx` 全部模式与守卫（`run_w1_regress.py` 已在裸模块级跑过 AO/A 全 PASS，这里补 wrapper 集成下的 8 实例/双实例相互作用）；
  2. `txdrop50`、`p7b_chain`、OVL A/B 门（`sim/p7b_stagec_tx/run_tx_ovl_gate.bat` 在清理路径后于副本内运行）、`tb_cfg_field_hold`、P4b-7-P6 wrapper 级 `P4b7 DIRECTED` 相关门；
  3. 现役 41 项仿真矩阵与 `p11_negctl` 配置负控（至少覆盖与 `tcp_rx`/`app`/`slow_cfg` 交互的项；全 41 项能跑则全跑，未跑项如实列出，绝不写“41/41 过”除非真跑完 41/41）。
  - **判据预注册**：ORIG 与 W1 两臂在同一隔离环境同跑；W1 不得新增 FAIL、不得引入 `mism`/`hole`/死锁；若某项原本就是 FAIL，先证明 ORIG 同签名 FAIL 并如实登记为既有基线，不混入 W1 收益也不隐瞒。

**第 B 道门：构建门策略预注册（特别是已知的 0.049 家族门会触发 `.bit.STA_FAMILY_FAIL` 隔离改名的问题）**

- **客观事实提醒**：`P11_STA_MIN_NS=0.049` 在 `0x5C`（0.032）和 `0x63`（0.048）上都触发了 `STA_FAMILY_FAIL` 改名；十臂里也只有部分臂全局 WNS 为正。因此新建 W1 位流**很可能全局 WNS>0 而家族门 <0.049，被脚本改名为 `wrapper_p4.bit.STA_FAMILY_FAIL` 而不生成普通 `wrapper_p4.bit`**（`bat:112` 随后报 `NO-BITSTREAM` 或 `STA_FAMILY_FAIL`，这是脚本既有行为，不是构建崩溃）。
- **执行纪律（写死在跑前脚本里，防误删与防冒充产品门）**：
  1. 每个新构建都在**独立的 `git archive` 目录**里单独跑（一目录只跑一轮，跑完立即归档，绝不让下一轮 `create_project -force` 清掉上一轮的 DCP 或被改名隔离的位流——修 §3.6 的流程坑，不靠人工抢救）。
  2. 构建命令一返回（**无论 PASS 还是 TIMING_FAIL / STA_FAMILY_FAIL**），立刻在本进程内把该目录 `impl_1/` 下的 `wrapper_p4_routed.dcp`、`wrapper_p4*.bit*`（**含 `.TIMING_FAIL` / `.STA_FAMILY_FAIL` 改名件**）以及隔离目录 `board/p7b_ku5p_*.rpt`、`p7b_ku5p_stdout.txt`、`vivado_prj/.../runme*.log` 拷入本轮私有不可变证据目录，写 `SHA256SUMS.txt` 与 `MANIFEST.json`（记录 base commit、改动文件 sha256、`BUILD_ID_V`、`P11_*` 全部 env、HLS_NET_HASH、Vivado `maxThreads`、运行时长、WNS/WHS/失败端点数、族门 13 项读数 + 新增的全集 `u_tcb*` `/CE`、`/D` `-to` 查询 min slack）。
  3. **产品放行门 vs 工程实验门严格分开命名**：
     - **产品放行门**保持用户已裁定的严格标准（`WNS>0 ∧ setup/hold/PW=0/0/0` + 用户确认的 TCB 余量标准，不放宽）；
     - **JTAG 易失工程实验门**：若某件位流全局 `WNS>0 / 0/0/0` 但仅 TCB 族门差几皮秒（如 `0x63` 本身差 1 ps），是否允许用于**不碰 QSPI、可掉电即恢复、默认实验完烧回 `0x5C`** 的 JTAG 诊断烧录，**必须由用户在烧板前显式书面/消息裁定**（正如 `0x5C` 当年由用户裁定烧板、`0x63` 由用户裁定不放宽）——我们**不擅自放宽任何门，也不把实验烧录称为“时序已收口”**。
     - 每格同时记录“全集 TCB `/CE` `/D` `-to` min slack”（§3.5 证明现有 13 族门漏了 `G1` 会把 `0.048` 报得比真实 `0.046` 高），报告里两个数字并列，绝不用偏大的 0.048 掩盖 0.046。

#### C. 两个可选构建方案（都需用户授权构建；均不碰主仓、不自动 push）

**方案 M（最小成本、强单变量 W1 A/B —— 本轮最推荐先做）**

- **目标问题**：在已经确认 `win_id` 归属修方向（`0x63` 现役候选 TX 逻辑）的前提下，**单加 W1 在真实板级是否消除残余窗口类停顿/零字节，且不损吞吐、不引入新失配**。
- **只新建 1 件位流 `BOTH`（建议占位 BID `0x6A`，分配前再 grep 最新树/台账/其它会话确认未用）**：
  - 基底 = `0x63` 的精确提交 **`30d72065`**（与现成 `0x63` 同源码、同 env、同 impl 策略 `Performance_ExplorePostRoutePhysOpt`、同综合策略 `Flow_PerfOptimized_high`、同 HLS 变体 `p11fix_fin_r1_r3b2`、`P11_DIAG_TX=1`）；
  - **唯一 RTL 改动** = `rtl/tcp_rx.v` 打 W1 4 处换序（§8.6 E 表，不改 `pend_id` 逻辑以保持单变量纯净）；
  - `board/wrapper_p4.v` 仅把 `BUILD_ID_V` 改为新 BID（如 `0x6A`）——其它行不动（保留 `P11_DIAG_TX` 对应 W71/W72 字义，与 `0x63` 完全一致；NW 仍 98 / UNIMPL `0x1B8`）。
- **对照位流（均已存在、sha 已核，零构建成本）**：
  - **`0x63`（= 同策略同源码仅差 W1 的 `FIX_O0` 对照）**：这是方案 M 的**主对照臂**，与 `BOTH` 构成**严格单变量（有/无 W1）A/B**；`0x63` 当前未在板（文档载板现役为 `0x5C`），通过 JTAG 易失烧录加载。
  - `0x5C`（板现役基线，无归属修无 W1）：作**外部参考臂**（注明它 impl 策略是 `Auto_1` 而非纯同策略象限，只用于对照历史基线水平，不进单变量归因公式）。
- **工作量预算**：构建 **1 件** + 仿真生死门 + 板测。
  - 从归档 `runme_*.log` 实测 31 次构建的核心阶段（synth+place+route+bit）耗时：**中位 59.8 分钟（范围 44.0–136.2 分钟）**，`0x63` 自身约 **55.8 分钟**。加 IP 生成、前置 hash、报告与自归档，按 **1–1.5 小时/件串行构建**排预算（方案 M 纯构建约 **1–1.5 h**，板测另计；不并行构建以免争用 `maxThreads`/CPU 重演“三路争用拖慢”）。

**方案 F（严格同策略完整 2×2 析因 —— 当用户想一次性定量归属修与 W1 各自权重时选）**

- **四格全部固定 `0x63` 策略与 env**（`Performance_ExplorePostRoutePhysOpt` + `Flow_PerfOptimized_high` + 其它 env 全同）：

| 象限 | `tcp_tx_frame.v` | `tcp_rx.v` | 位流来源 | 新建 BID 建议（占位，分配前重核） |
|---|---|---|---|---|
| `BASE_O0` | `3874e521~1` blob（无归属修） | 原版 `O0` | **新建** | 如 `0x6C`（任选 3 个未用号） |
| `BASE_W1` | `3874e521~1` blob（无归属修） | W1 换序 | **新建** | 如 `0x6B` |
| `FIX_O0` | `30d72065`（含归属修，= `0x63`） | 原版 `O0` | **复用现成 `0x63`**（sha `6f17a7d8…`） | 已是 `0x63` |
| `FIX_W1` | `30d72065`（含归属修） | W1 换序 | **新建**（与方案 M 的 `BOTH` 是同一件！） | 如 `0x6A` |

  （注：方案 F 里的 `FIX_W1` 与方案 M 的 `BOTH` 完全等价——若先做方案 M 建了 `BOTH` 并在板级显示有价值，后续想补全 2×2 只需再建 `BASE_O0` 和 `BASE_W1` **2 件**即可升级成方案 F，前期投入零浪费。）
- **工作量预算**：新建 **3 件**位流，串行构建约 **3–4.5 小时**（每件 1–1.5 h）+ 四格板级测试时间（`0x63` 格也要在**同一轮台架会话内重测**，不能直接引用历史 `0x63` 读数充当本轮象限——因为板环境/netns/IRQ/对端协议栈状态会变，同会话同判据才可比）。
- **两格 `O0` 源码核对纪律**：`BASE_*` 只把 `board/wrapper_p4.v` 的 BID 改掉、把 `rtl/tcp_tx_frame.v` 换成 `git show 3874e521~1:rtl/tcp_tx_frame.v` 的精确字节（校验 sha256 等于 `git rev-parse 3874e521~1:rtl/tcp_tx_frame.v` 对应 blob 哈希），其余文件保持 `30d72065` 原样——这样四格间 `tcp_rx` 与 `tcp_tx_frame` 两因子正交干净。

#### D. 板级实验执行规范（方案 M / F 共用；复用 §4.4 判据并补 A13 专项探针）

1. **硬件与链路安全底线**（逐条继承 §3.6/§4.4）：
   - **JTAG 1 MHz 易失烧录，QSPI 全程零写**（断电即回厂商 QSPI 设计）；每次烧录确认 `BUILD_ID_V` 读数 == 目标 BID、`DONE=HIGH`、2 BAR / `0x184=0xffffffff` 等身份检查后才开始测试，身份不符立即判 INVALID 并停止（防拿错 bit 跑出假数据）。
   - **板级互斥锁**（本地原子目录锁 + 对端 `/tmp/p11_board_bench.lock`）+ 开跑前检查 `Get-Process` 无他人 `vivado/xsim/program` 与本板操作冲突；不与任何 Vivado 构建并行跑 xsim；烧录 stdout 立即复制到本轮私有目录再解析（防共享 `tcpreg_program_stdout.txt` 竞争）。
   - 默认每格结束或全部结束后**烧回 `0x5C`** 并确认板上 `BUILD_ID_V=0x5C`、无残留 sink/测试进程。若用户裁定让某实验位流留在板上，按“**几何没变也要报位流切换**”纪律同步 Tier A 位流档与字义说明（即使 NW 仍 98、UNIMPL 仍 `0x1B8`；若 `P11_DIAG_TX` 与 `0x63` 相同则 W71/W72 仍 TX 诊断束，切回产品映射位流时另报字义恢复）。
2. **机器判据（统一调用 `kimi_step1_20261220/kimi_a13_verdict.py board-a13`，退出码 `0=PASS, 1=FAIL, 2=INVALID`）**：
   - 沿用 §4.4 预注册表：`MULTI_CONN` 输出解析、`mism == 0`（硬要求，任何字节失配直接 FAIL）、`max_exc <= 2920` 仅施加于 `rcvbuf=2920` 臂（BDP/正常大缓冲臂用预注册对应门限，不张冠李戴）、连接数与 `lport` 对账防漏连接静默（`0x63` 历史“7/8 爬行漏 1 条也算过”的假牙已修）、`tcpdump` 0 丢包（抓包工具自身丢包判 `INVALID` 而非 PASS）、连接数与载荷分档明确登记。
   - **每个被测位流跑完全相同的一组子矩阵 E0–E3**（同参数、同轮数、同持续时间、同种子/脚本版本，例如：E0 8×MSS 轻载冒烟 N 轮；E1 8×2920 多连接并发建连/爬行敏感档；E2 慢速/长连接 + 并发多流与端口间交叉档；E3 停流重连 / `c→d` / 错开建连剂量档——具体命令行参数在授权后写进当轮 `PREREG.md` 冻结哈希，再开烧第一格）。每格记录实测发生率（`发生连接数/总连接数`、`发生轮数/总轮数`、首停位置与首漏 pcap 索引），不只记“过了/没过”。
   - **四格顺序控制与伪随机化**：为避免台架温度/对端状态随时间漂移造成假象，方案 F 四格按 **`0x63` → `FIX_W1` → `BASE_W1` → `BASE_O0` 或平衡拉丁方顺序**执行，每格测完可选回到 `0x63` 做一次短锚点复测（若锚点漂移超预注册阈值，判当批环境 INVALID 并暂停排查，不硬比数字）。
3. **结果判读树（预注册解释规则，防止事后编故事）**：
   - **若 `BOTH`/`FIX_W1` 在板上显著优于 `0x63`/`FIX_O0` 且接近 0 残余** ⇒ 板上 A13 家族残余主因包含窗口对撕裂，W1 与归属修形成有效组合；随后进入“转正评估”（再过完整回归、评估 §8.6 E 里 `pend_id` 是否另立轮次叠加、以及长期用 W2 原子对写/包 B1 结构化替代时序换序约定）。
   - **若 `0x63` 残余在单连接低并发下就接近 0、只在 8 路并发特定触发轴残留，而 `BOTH` 未改善** ⇒ 说明板上主导残余不是这两类窗口/归属问题，转向 P11 交接件其它未证假设（如 `estab_en` 发布、`retx_ram` 环别名边界、C2H/队列背压或 `app` 实例交互），用首漏 pcap + 失败连接 TCB 快照（`infl/snd_wnd/snd_nxt/snd_una/state` 直接读出，正如我们单元终态探针思路搬到板快照字或诊断构建）定位，**不再盲试构建策略**。
   - **若 `BASE_*` 在板上比 `FIX_*` 更差（像单元里 `hole` 大开）** ⇒ 支持 `win_id` 归属修在板级同样是真实正收益，保留归属修。

#### E. 与长期 Phase 1 / Phase 2 重构的关系（短期实验不绑架长期架构方向）

- 方案 M/F 的目的是**用最小构建代价实证 A13 家族两条机理在真实板上的权重并拿到一个可用的双机制基线位流**，它**不取代**前面已经对齐的总体规划：
  - **Phase 1（§5）按产品剖面精简**：把其它产品用不到的配置/端口/app 功能按剖面裁掉（同时守住 `NCONN` 与 RTO 扫描周期红线、三条禁止按名删模块红线、NW 保留策略），直接缩小面积、扇出和状态空间；
  - **Phase 2（§6）状态所有权与写口重构**：W1 本质上是靠“写字段先后顺序约定”保证窗口对保序（零成本、今天可上，但语义上依赖 drain 顺序不被后来者改坏）；**在新核/产品化重构里，对应的结构性正解是 W2（`{snd_una, snd_wnd}` 48 位原子对写口，一次同拍写两字段）或包 B1 按字段局部写口 + 每槽 `win_open_vec`（包 A）**，从硬件结构上让撕裂**不可能发生**，而不是长期靠软件/RTL 维护者记住“必须先写哪个字段”。`win_id` 归属问题在新核里对应“帧首上下文属主化 / 每槽窗口向量直接按 `s_axis_tid` 索引采样（而非借共享 `rb_id` 口再验票）”。
- **STA 之外的非 WNS 卫生项（§3）按独立队列排期，不塞进 W1 单变量实验里混淆因果**：包括 W20/W21（`u_mac_tx` 统计→RX 快照束 `TIMING-7` 64 条 `Timed (unsafe)`）加 `tx_fe_clk` 保持锁存 + req/ack 握手 CDC 桥（保持字地址与 NW 不变）、`gtrefclk0` 时钟组拆分前先做全设计 CDC 普查、6 处 `ASYNC_REG` 补齐、`reset_n`/`hls_rst_n` 各域 async-assert/sync-deassert 复位契约整改、族门改全集 `/CE` `/D` `-to` 查询 + CDC 白名单门真正接入正式构建脚本 + post-build 自归档与隔离位流持久保存。这些在授权前一律不动现有文件。

#### F. 现在需要用户拍板的 5 项决策（本轮到此为止，未获授权不越界）

1. **是否授权运行 W1 前置仿真生死门（§8.8 B 第 A 道门）**：建议在 `D:/p11_isolated/...`（主仓外目录）用 `git archive` 建隔离副本跑，主仓工作树零改动、零写 `sim/`。请用户确认允许在 `D:` 盘创建该隔离目录并调用 xsim（运行前仍检查全机无其它 EDA 进程冲突）。
2. **选哪个构建方案并是否授权 Vivado 构建**：**方案 M**（新建 1 件 `BOTH`，约 1–1.5 h 串行构建，与现成 `0x63` 做单变量 A/B——推荐）还是**方案 F**（新建 3 件补齐同策略 2×2，约 3–4.5 h 串行构建）？同时确认构建产物的**时序放行口径**（严格只收全局 WNS>0 ∧ 0/0/0 ∧ 0.049 族门的位流用于后续；还是授权把“全局 WNS>0 ∧ 0/0/0 但族门差几 ps”的隔离位流保留归档并另列“实验候选”，供下一步烧板授权时一并裁定）。
3. **是否授权 JTAG 易失烧板实验**：确认实验位流集（如 `0x63` 与新 `BOTH`，外带 `0x5C` 基线/回退），授权 JTAG 1 MHz 易失烧录（**QSPI 零写**）、板级互斥锁、实验后**默认烧回 `0x5C`**；若拟烧任何 `.STA_FAMILY_FAIL` 隔离位流（含现成 `0x63` 本身——它当年也是没过 0.049 族门的，用户当时裁定“不放宽”指不作产品放行），请明确给予**仅限本次 JTAG 工程实验的临时裁定**（实验门，不写入产品放行结论）。
4. **本计划与研究产物是否提交入库（git commit / push）**：目前主文档 `KIMI_TIMING_MARGIN_AND_PRODUCT_PLAN_20261220.md` 和 `kimi_step1_20261220/` 研究目录（脚本 + 正式 `raw/` 证据 + 自测/复核脚本）**全部未跟踪、未 `git add`、未 commit、未 push**，主仓 58 个他人跟踪改动与核心 RTL/脚本完全未动（`verify_research.py` 实测 mtime 晚于 19:00 的跟踪改动文件 = 0）。若用户要入库，我们只会**显式逐路径 `git add` 这两个新路径**（绝不用 `git add -A`），并在提交前复核不含 `.bit` 大文件（位流本体按仓规不入库，归档目录里我们也没拷 `.bit`，只存引用 sha）。TEMP 下的 DCP 重出 `.bit`（15 MB）和临时副本不提交。
5. **产品剖面语义的 3 个待确认问题（不阻塞本轮时序/A13 裁决，但决定 Phase 1 精简怎么裁才安全）**：
   - **F1 PCIe C2H 载荷是否必须无损**：板上现成的 `u_mir`（`app_rx_mirror`）经核是**有损 snoop 镜像**而非无损业务 DMA 通道（§5.4）——F1“处理完经 PCIe 发 PC 软件”若要求字节级无损到达（TCP 业务流通常要求无损），需走/新建可靠队列与背压通道，不能直接拿 snoop 口当无损业务口用；请确认 F1 对丢字容忍度与峰值带宽目标。
   - **F2 第二个 SFP+ 口“纯做流量镜像”的方向**：是 **(a) 把业务口 RX（或 TX/RX 选定方向）的流量 tap 后从第二口 TX 转发给外部抓包/监测设备**，还是 **(b) 把第二口 RX 收到的流量镜像到别处 / 送给 host**？两种方向的端口 MAC/CDC/缓冲占用完全不同（现有 C2 `mirror` 骨架与 `u_mir` 各偏哪一种需按选定方向对齐）。
   - **F3 “零星 TCP 由 host 机正常协议栈处理”是否共用同一根 SFP+ 物理光纤**：若 host 协议栈与板上极简快路径**共用同一个 SFP+ 口/同一根光纤**，FPGA 必须按目的 MAC/IP/端口把零星控制类/非目标 TCP 流 **L2 透传/转发到 host（经 PCIe 网卡接口或另一通道）并把 host 回包注回线上**（涉及 ARP/MAC/MTU 与不抢快路径连接五元组的隔离规则）；若 host 走**自己另一块独立网卡**，则 FPGA 无需做 L2 分流桥，只需保证两类流量网络拓扑隔离。请确认是“共链路分流”还是“独立网卡各走各的”。
"""

assert "补查" not in txt
assert "正在/稍后汇总" not in txt
txt_new = txt + sec87_88
assert "### 8.7 " in txt_new and "### 8.8 " in txt_new
with open(DOC, "w", encoding="utf-8", newline="\n") as f:
    f.write(txt_new)
print("DOC_UPDATED_OK lines=%d bytes=%d replacements=%d" % (
    len(txt_new.splitlines()), len(txt_new.encode("utf-8")), len(repls)))
