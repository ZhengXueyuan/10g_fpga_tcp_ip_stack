# 时序余量可信性与产品化重构总计划（含第一步只读 STA / CDC / xsim 研究）

> **日期**：2026-12-20（Asia/Shanghai）
> **作者**：kimi（应用户要求做路线评估、0x63 余量可信性研究与总计划落地）
> **性质**：主计划 + 第一步研究报告。**本件及 `kimi_step1_20261220/` 下文件全部为新建文件**；未修改任何既有 RTL / HLS / TB / 构建脚本 / 测试脚本 / 文档，未提交 git、未 push、未烧板、QSPI 零写。
> **代码基线**：HEAD = `84eeeb56d790ae3110669305ab50aa33b34c1f62`（开工时 `master...origin/master`；未用 `ls-remote` 重核远端）。`rtl/tcp_tx_frame.v`、`rtl/tcb.v`、`rtl/tcp_rx.v` 与 HEAD 一致；`board/wrapper_p4.v` 树内 `BUILD_ID_V = 0x69`（`wrapper_p4.v:6785`），**现树源码直接构建得到的是 0x69 标识，不是 0x5C 或 0x63**。
> **工作树纪律**：本仓开工时工作树已有大量开发组未提交改动/日志与未跟踪目录；本计划实施一律不得 `git add -A`、不得清理/还原/stash 他人改动，不得在未隔离目录直接改现有文件。
> **当前状态（2026-12-20 晚最新）**：**文档讨论定稿阶段，一切仿真门 / Vivado 构建 / 烧板暂停**（用户最新指令：“先不要开工，我们先把文档弄清楚”）。用户对 5 项决策问题的答复与产品语义已记录于 **§9** 与人读专项文档 **`PRODUCT_PROFILE_DECISIONS_20261220.md`**。此前 23:15 曾短暂启动的隔离前置门流水线已于收到叫停指令后立即终止并确认 EDA 进程清零（仅原树隔离克隆跑了约 50s 第 1 个基线子门的一部分，无完整结论、未做构建/烧板/commit/push）。
> **阅读导航**：§1 证据与位流身份卡 → §2 0x63 “是否贴极限”定量回答 → §3 时序 WNS 管不到的运行风险 → §4 总体路线与 Phase 0（0x63 板级实验预注册）→ §5 Phase 1 产品剖面精简 → §6 Phase 2 状态所有权/写口重构 → §7 时序门/约束/构建门重构与旧文档勘误 → **§8 第一步 xsim 与补充 STA 实证结果与路线修订（全实测汇总）**。
> **只想先看最重要新发现与下一步建议的人**：直接读 **§8.6（窗口对撕裂根因与 W1 换序修）→ §8.7（4 象限分解实测：归属修与 W1 是两条正交机制，`FIX_W1` 8/8 全过、单修各有短板，且 `FIX_O0` 残余停滞终态机理已被探针坐实）→ §8.8（修订后的首选板级路线：推荐最小单变量方案 M 只新建 1 件 `BOTH` 与现成 `0x63` 同策略 A/B；或严格同策略方案 F 新建 3 件补齐无策略混杂 2×2）**。不建议只烧 0x63 单件下结论（它的单元对应象限 `FIX_O0` 已证明会消 seq 洞但留窗口类残余）；若做板级对照，不再直接拿 `0x5C` 拼析因格（`0x5C` impl 策略是 `Auto_1`，与 `0x63` 的 `ExplorePostRoutePhysOpt` 不同，会混入策略变量）。

---

## 1. 证据身份卡与防张冠李戴规则

### 1.1 本计划引用的 0x63 / 0x5C 身份与位流锚点

| 项 | 0x5C（文档所载现役回退基线） | 0x63（A13 修复候选，全局过门、族门 FAIL） |
|---|---|---|
| 位流文件 | `_proj_10g/notes/p11_a1a4_20261206/bits/wrapper_p4_0x5C.bit` | 同目录 `bits/wrapper_p4_0x63.bit` |
| sha256（本轮实测 `sha256sum` 与锚文件一致） | `11e94eabd33fd63cd1d339ca719967452e3bc67d44072142d6bfc345a8bee3f7` | `6f17a7d8c0121636d701ff2def81d5140f10e00bd83b68f366b92e0659de4495` |
| 字节数 | 15,431,261 | 15,431,261 |
| 身份参数 | BID `0x0000005C` / NW=`98` / UNIMPL=`0x1B8` | BID `0x00000063` / NW=`98` / UNIMPL=`0x1B8` |
| W71/W72 字义 | bat 含 `P11_DIAG_TX=1`（`run_build_0x5C_a3ep.bat:16`）⇒ **W71/W72 是 port0 TX 诊断束** | bat 同样含 `P11_DIAG_TX=1`（`run_build_0x63_winid_exploreprpo.bat:16`）⇒ **W71/W72 同为 TX 诊断束，字义不变** |
| 其它观测几何 | `WIN_CAP_5=0x8000`（`wrapper_p4.v:504`）、`P11_APP8=1`、`P11_APP8_OCC=1`、`P11_APP8_CDC=1`、`P11_INIT_LIVE=1`、HLS `p11fix_fin_r1_r3b2` | 与 0x5C 完全相同 |
| RTL 差异 | 0x5C 基线（无 A13 `win_id` 归属修） | 0x5C + `3874e521` 的 `tcp_tx_frame` OVL 支 `win_id_d==s_axis_tid` 归属门（`tcp_tx_frame` 从 `3874e521~1` 到 HEAD 仅这一个提交，端口表零差异） |
| impl / synth 策略 | impl `Performance_Auto_1` + synth `Flow_PerfOptimized_high` | impl `Performance_ExplorePostRoutePhysOpt` + synth `Flow_PerfOptimized_high`（`run_build_0x63_winid_exploreprpo.bat:14,17`） |
| 全局 STA（Design Timing Summary 表） | WNS **+0.022** / WHS **+0.007** / setup·hold·PW 失败 **0/0/0**（`20261207_033029/p7b_ku5p_timing.rpt`） | WNS **+0.046** / WHS **+0.010** / setup·hold·PW 失败 **0/0/0**（`409,431` 端点，PW `127,408`；`20261219_205000_0x63/p7b_ku5p_timing.rpt`） |
| TCB 族门（`P11_STA_MIN_NS=0.049`） | `MIN=0.032` → `STA_FAMILY_FAIL`（差 17 ps；经用户裁定按注册偏差烧板） | `MIN=0.048` → `STA_FAMILY_FAIL`（差 1 ps；**未烧板**） |

**观测同步口径（按用户“几何没变也要报位流切换”规则）**：若 0x5C ↔ 0x63 切板，Tier A 位流档与状态说明需同步更新位流 BID/sha/角色（`0x63` = A13 工程实验件、`STA_FAMILY_FAIL` 未过族门、`P11_DIAG_TX=1` W71/W72 为 TX 诊断束）；**不需要改字义映射**（NW、UNIMPL、W71/W72 语义、WIN_CAP 与 0x5C 相同）。产品观测 Tier A 历史文件本计划不代改，只有实际发生板级位流切换并经用户授权时才按流程更新。

### 1.2 0x63 归档目录陷阱（已亲核，后人也已踩过）

- `p11_a1a4_20261206/build_0x63_stdout.log` 第 1–3 行写的是 `ARCHIVE_DONE 20261219_192818`，但该目录是 **0x62** 的报告（`p7b_ku5p_timing.rpt` 中 WNS = **−0.183** / setup 3,349）。
- **真正的 0x63 归档目录 = `_proj_10g/notes/p7b_build_archive/20261219_205000_0x63/`**：内含 `wrapper_p4_routed.dcp`、`p7b_ku5p_*.rpt`、`runme_*.log`、`p7b_ku5p_stdout.txt`，其 `SHA256SUMS.txt` 共 17 项本轮 `sha256sum -c` **全部 OK**，且在本轮只读 DCP 分析完成后再次复核仍全部 OK。
- `A13_FIX_WINID_DESIGN_20261219.md:100-102` 已记录过同类现象：“归档时间戳为构建起点，捕获构建前残留报告”。0x63 的 `build_0x63_stdout.log` 头部三行属于汇总包装脚本的拼接残留；正文后半段的 `P7B_WNS = 0.046 / P7B_WHS = 0.010 / P7B_VERDICT = STA_FAMILY_FAIL` 才是 0x63 本体读数。
- **位流 ↔ DCP 强绑定（本轮已证）**：在临时目录打开 `20261219_205000_0x63/wrapper_p4_routed.dcp` 执行 `write_bitstream`，产物与保全的 `bits/wrapper_p4_0x63.bit` 大小同为 15,431,261 B，`cmp` 全字节比对**仅差 7 个字节**（偏移 `109,110,116,118,119,121,122`，差值全部为 ASCII 数字 `'0'..'4'`，即文件头时间戳字符），可编程配置内容完全一致。⇒ 保全的 `0x63.bit` 确实来自这份 DCP（族门失败后 `.bit` 被改名隔离，原件 mtime 保持 20:44:26，后续拷入 `bits/`）。

**给开发组的硬规则**：引用任何构建归档前，必须核对 ① `p7b_ku5p_timing.rpt` Design Timing Summary WNS 与该 BID 记录一致；② `p7b_ku5p_stdout.txt` 的 `P11_STA_TCB_MIN` 一致；③ `sha256sum -c SHA256SUMS.txt` 全 OK；④ 若用 `bits/` 下的 rescued bit，核它与本归档 DCP 重出 bit 仅差头部时间戳（或核对 BID 内嵌常量）。

### 1.3 十臂策略扫描收束事实（复核后）

同 RTL（`0x5C + A13-FIX-WINID`）、只改 impl/synth 策略（详见 `A13_FIX_WINID_DESIGN_20261219.md:299-333` 及 `p7b_build_archive` 各轮报告）：

| BID | 策略要点 | 全局 WNS (ns) | setup fail 端点 | 门结论 |
|---|---|---:|---:|---|
| 0x60 | Auto_1 + PerfOptimized_high | −0.267 | 2,095 | TIMING_FAIL |
| 0x61 | Explore + PerfOptimized_high | 0.000 | 0 | TIMING_FAIL（严格 WNS>0 拒） |
| 0x62 | ExtraTimingOpt + PerfOptimized_high | −0.183 | 3,349 | TIMING_FAIL（归档 `20261219_192818`） |
| **0x63** | **ExplorePostRoutePhysOpt + PerfOptimized_high** | **+0.046** | **0** | 全局 PASS；**族 C 0.048 < 0.049** → STA_FAMILY_FAIL |
| 0x64 | Congestion_SpreadLogic_high + PerfOptimized_high | −0.343 | 6,543 | TIMING_FAIL |
| 0x65 | ExploreWithRemap + PerfOptimized_high | −0.169 | 1,849 | TIMING_FAIL |
| 0x66 | ExplorePostRoutePhysOpt + PerfThresholdCarry | +0.025 | 0 | 全局 PASS；族 D 0.044 < 0.049（归档 `20261220_031922`）→ STA_FAMILY_FAIL |
| 0x67 | ExplorePostRoutePhysOpt + AlternateRoutability | −0.097 | 1,525 | TIMING_FAIL |
| 0x68 | ExplorePostRoutePhysOpt + AreaOptimized_high | −0.951 | 13,563（全局表值） | TIMING_FAIL |
| 0x69 | ExplorePostRoutePhysOpt + 默认 synth（树内 BID） | −0.330 | 6,595 | TIMING_FAIL（位流隔离） |

⇒ 同一 RTL 的策略摆幅从 **+0.046 到 −0.951 ns（≈1.0 ns）**，说明布局/布线实现敏感度极大；**策略抽奖不是产品化时序方案**。0x63 的 TCB 族 13 项实测值为：A 0.235、B 0.060、C **0.048**、D 0.172、E 0.063、F 0.058、A2 0.125、B2 0.165、C2 0.113、D2 0.056、E2 0.170、F2 0.120、G2 0.121（源 `20261219_205000_0x63/p7b_ku5p_stdout.txt`；0x66 的 0.044 细项见 §8 或各归档原 stdout，本文不混引）。

---

## 2. 0x63 “是否过于接近极限、实际运行容易出错”定量回答

> 方法声明：以下分布数据由本轮在系统临时目录用 Vivado 2025.2 只读打开 `20261219_205000_0x63/wrapper_p4_routed.dcp` 实测得到（未改 DCP，事后归档 `SHA256SUMS` 仍全 OK）。查询用 `get_timing_paths -delay_type max|min -sort_by slack -nworst 1`（每端点取最坏 1 条路径、含多角分析），setup 上限 `<0.5 ns`、hold 上限 `<0.15 ns`，实测返回 9,516 / 66,687 条，均远低于 300,000 上限 ⇒ **未截断**。脚本与原始输出位置：临时目录 `C:\Users\zhxue\AppData\Local\Temp\kimi_0x63_margin\out\`（易失目录；关键数值已全部抄录到本节与 §3，后续正式复核可重跑 §7.6 的固化只读脚本）。

### 2.1 STA 本身已经建模了什么（先排除“时序报告是不是理想化”的疑问）

0x63 的 `report_timing_summary` 头部（`timing_summary_minmax.rpt` / 归档 `wrapper_p4_timing_summary_routed.rpt`）：

- **Enable Multi Corner Analysis = Yes**；Slow / Fast 两个 process corner 的 **Max Paths 与 Min Paths 全部 Analyze = Yes**；Pessimism Removal = Yes（Nearest Common Node）。
- 全局 WNS 最差路径类型 = `Setup (Max at Slow Process Corner)`；全局 WHS 最差路径类型 = `Hold (Min at Slow Process Corner)`，Hold Fast corner 最小余量 = **+0.012 ns**（Slow 为 +0.010）。
- 最差 setup 路径中 `Clock Uncertainty = 0.062 ns`（`TSJ = 0.071 ns`、`DJ = 0.101 ns`，`(TSJ²+DJ²)^0.5 / 2 + PE`），`Clock Path Skew = -0.128 ns`、CPR `-0.272 ns` **均已计入**。
- 器件 `xcku5p-ffvb676-1-e`（speed grade `-1`、温度等级 `E`），`Speed File: -1 PRODUCTION`。
- `check_timing`：`no_clock=0`、`constant_clock=0`、`unconstrained_internal_endpoints=0`、`combinational loops=0`、`multiple_clock=0`；仅有 `no_input_delay (3 ports)`、`no_output_delay (7 ports)`（详见 §3.4）。

⇒ **STA 不是忽略抖动、偏斜和 PVT 的单角估算**。在器件手册工作电压/温度范围内、时钟源抖动不超模型、无超出模型的瞬态电源跌落时，静态时序签核是正余量通过，不是“每拍按余量百分比掷骰子”。

### 2.2 setup 余量分布：不是“成堆端点压在几皮秒”，而是单点窄带集中在 TCB 写 CE

按端点最坏 setup slack（`-nworst 1`、已约束路径 `-no_report_unconstrained`）统计：

| setup slack 区间 (ns) | 端点数 | 主要去向（按宿引脚前缀分类，仅 `<0.5` 分解） |
|---|---:|---|
| `< 0`（违例） | **0** | — |
| `[0.00, 0.01)` | **0** | — |
| `[0.01, 0.02)` | **0** | — |
| `[0.02, 0.03)` | **0** | — |
| `[0.03, 0.05)` | **12** | 全部 `u_tcb*`（实测最小即 0.046，故 0.046–0.05 内 12 个） |
| `[0.05, 0.075)` | 360 | `u_tcb*` 272、`*retx*` 60、`app_ctrl*` 21、其它 7 |
| `[0.075, 0.1)` | 567 | `u_tcb*` 424、`*retx*` 44、`app_ctrl*` 41、其它 58 |
| `[0.1, 0.15)` | 1,020 | 合并见下 |
| `[0.15, 0.2)` | 928 | `[0.1,0.2)` 合计 1,948：其中 `u_tcb*` 1,315、`*retx*` 209、`app_ctrl*` 175、其它 249 |
| `[0.2, 0.3)` | 2,044 | `u_tcb*` / `u_tcp_tx*` / `app_ctrl*` / `retx*` 等 |
| `[0.3, 0.5)` | 4,574 | 同上 |
| 打印为 `0.5` 的边界样本（`lindex` 末桶） | 11 | `-slack_lesser_than 0.5` 按内部值命中、但 `get_property SLACK` 字符串三位小数四舍五入显示为 `0.5`（实际约 0.4995–0.5）的样本；分桶比较用字符串值 `<0.5` 落入末桶，不影响 `<0.05/<0.1` 各桶计数 |

**关键读数**：

1. **0 到 +0.03 ns 之间是“无人区”**（0 个端点）；最小余量 +0.046，且与次紧带之间是离散分布而非贴 0 的连续斜坡。
2. **`<0.1 ns` 共 939 个端点，全部归属高度集中**：
   - 宿侧：`u_tcb*` 708 个，其中 **CE（时钟使能）引脚 702 个，D（数据）引脚仅 6 个**！`u_tcb` 其余字段/引脚细分（CE `<0.1` 数 / 最小值）：
     `snd_una` 222 / 0.048，`snd_nxt` 175 / 0.050，`rcv_nxt` 128 / 0.056，`snd_wnd` 94 / 0.056，`rcv_wnd` 60 / 0.046，`wscale` 19 / 0.065，`state` 4 / 0.064。
     直接对 `u_tcb2?` 全部匹配 `/CE`、`/D` 引脚做 `-to` 查询（`tcb_all_reg`）亦得到：CE `<0.05` = 12、`<0.1` = 12+271+419 = **702**；D `<0.1` = 1+5 = **6**、D `<0.2` = **52**。两组独立查法结果完全一致。
   - 源侧（`<0.1 ns` 的 939 个端点按起点模块前两级归类）：`u_tcp_tx2/u_ackq` **522**（55.6%）、`u_tcp_tx/u_fifo_b` **343**（36.5%）——两者合计 **865 / 939 = 92.1%**；其余 `u_app_ctrl2/init_rd` 24、`u_tcp_tx/u_fifo_a` 16、`u_pcs/inst` 16、`u_classify/u_wf` 15、零星 3 个。`<0.05 ns` 的 12 个端点 100% 来自 `u_tcp_tx/u_fifo_b`（8）与 `u_tcp_tx2/u_ackq`（4）。
   - 注：`u_tcp_tx` 与 `u_tcp_tx2` 的子实例起点前缀分布不对称（一路大量落在 `u_fifo_b`、另一路大量落在 `u_ackq`）来自综合/物理优化层次归并与复制命名，不能按字面当成两栈结构不同；共性是 **两套 `tcp_tx_frame` 内部队列读指针/控制 → TCB CE 译码锥**。
3. **按目的时钟域分解**（Intra Clock Table + `<0.5` 样本）：

| 时钟域 | 标称周期 | 域内 WNS (ns) | 域内 WHS (ns) | `<0.5` 端点数 | 结论 |
|---|---:|---:|---:|---:|---|
| `g_hw.clk_out0`（DP `dp_clk`） | 6.400 ns（156.25 MHz） | **+0.046** | 0.010 | 9,124（占 95.9%） | 唯一贴 0.05 的域，且端点集中在 TCB CE |
| `pcie_axi_aclk` | 4.000 ns | **+0.158** | 0.010 | 297（全部 ≥0.158） | 宽裕，不贴极限 |
| `g_real.clk_out0`（APP8 `app_clk`） | 6.400 ns | **+0.588** | 0.019 | 0 | 很宽裕 |
| `rxoutclk_out[0]` | 6.400 ns | +0.079 | 0.011 | 32 | 次紧域，仍 ≥0.079 |
| `txoutclk_out[0]_1` | 6.400 ns | +0.122 | 0.011 | 39 | ≥0.122 |
| `txoutclk_out[0]` | 6.400 ns | +0.428 | 0.012 | 4 | 宽裕 |
| `rxoutclk_out[0]_1` | 6.400 ns | +0.470 | 0.010 | 20（均 ≥0.341） | 域内本身不贴，跨域另有 §3.1 问题 |

4. **HLS 宿端点余量**：在 `<0.5 ns` 的 9,516 个端点的目的模块分类里，**`u_hls` 出现次数 = 0**（即没有任何宿端点落在 `u_hls` 内的路径 slack <0.5 ns；0.3–0.5 带分类中同样无 `u_hls`）。`u_hls` 层级面积实测 = **32,060 LUT / 24,714 FF / 11 RAMB36 + 54 RAMB18 / 4 DSP**（占全设计 146,472 LUT 的 **21.9%**、108,907 FF 的 **22.7%**），它只在 hold 近 0 段出现（路由 hold 修复阈值，见下），**不是 setup 关键链**。⇒ “先重写 HLS 救 setup 时序”不对症；HLS 面积对布局/拥塞的间接背景作用另论（见 §5/§6），且 0x63 拥塞报告 initial router level-5 热点格子的 Cell 贡献为 `u_tcb(50%), u_tcp_tx(27%), u_app_ctrl(13%)`，未含 `u_hls`。

### 2.3 hold 余量分布：0.010 是工具 hold 修复的目标 floor，不是偶然贴线

hold `<0.15 ns` 端点分布（共 66,687 个）：

| hold slack 区间 (ns) | 端点数 | 备注 |
|---|---:|---|
| `< 0` / `[0, 0.005)` / `[0.005, 0.01)` | **0 / 0 / 0** | **没有任何端点低于 0.010 ns** |
| `[0.010, 0.015)` | 106 | 恰好紧挨 0.010 阈值 |
| `[0.015, 0.02)` | 222 | — |
| `[0.02, 0.03)` | 613 | — |
| `[0.03, 0.05)` | 3,912 | `u_hls` 1,362、pcie/xdma 1,094 等；其中 `u_tcb*` 仅 2 |
| `[0.05, 0.075)` | 19,538 | — |

- 各主时钟域域内 WHS：`g_hw.clk_out0` 0.010、`pcie_axi_aclk` 0.010、`rxoutclk_out[0]_1` 0.010、`rxoutclk_out[0]` 0.011、`txoutclk*` 0.011–0.012、`pcie_ref_clk` 0.013、`pipe_clk` 0.015、`g_real.clk_out0` **0.019**。全芯片各域最小 hold 几乎整齐停在 0.010–0.015 —— 这是 Vivado 布线后 hold 修复“修到略大于目标余量即停”的正常签名。
- 最差 hold 路径本身也都是 IP/流水短直连：`u_pcie_xdma` 内部 `tlp_stg1_dw_en → tlp_stg2_dw_en`（数据路径 0.172 ns）、`u_pcs` `data_out_1d → data_out_2d`（0.202 ns）、`u_hls` 流水线相邻寄存器（0.193 ns）。
- **TCB 的 hold 很干净**：对 `u_tcb` CE 引脚直接查 hold `<0.05` = **0 条**；D 引脚 `<0.05` 仅 **2 条**（最小 **0.047 ns**）。⇒ TCB 的墙是 **setup CE**，不是 hold。

### 2.4 对“接近极限导致实际运行容易出错”的分层结论

把“实际运行出错”拆成四种不同物理机制，结论各不相同（不能混成一句“时序太紧”或“时序过了就稳”）：

1. **在模型内因为 +0.046 setup / +0.010 hold 而周期性算错 —— 概率依据不成立（且 setup 分布无贴 0 悬崖）**。
   Slow/Fast 多角、抖动、skew/CPR 都已计入；setup 在 0–0.03 ns 无分布；其它时钟域域内余量全部 ≥0.079（PCIe 域 ≥0.158，APP8 域 ≥0.588）；hold 0.010 是工具修复阈值。0x63 纯 STA 指标（+0.046 / +0.010 / 族 0.048）**全面优于文档所载现役板件 0x5C（+0.022 / +0.007 / 族 0.032）**。若仅因“0.046 比 0.049 差 1 ps”认为 0x63 比 0x5C 危险，这个推理在物理上不成立（`0.049` 本身来自 0x4C 单样本族基线，不是器件/协议门限）。
2. **对后续改动/重建的“设计余量”太薄 —— 成立，而且很严重**。
   同 RTL 十臂 WNS 摆动 ≈1 ns；0x63 有 372 个 DP 端点 <0.075、923 个 DP 端点 <0.1，且集中在 `u_tcb` CE 锥。这意味着 **0x63 本身作为固定位流未必差，但它作为产品基线很脆**：后续每改一点逻辑，布局一扰动就可能掉回负余量，开发者被迫反复重掷构建骰子。这正是必须用“按剖面精简 + 结构重构”把余量从“抽出来的 +0.046”变成“结构性 +0.2/+0.5 且分布收敛”的原因。
3. **超出 STA 模型的板级物理应力（瞬态 PDN 跌落、超出模型的抖动、过温、IO 约束缺失）—— STA 余量不能证明，必须上板压力实证**。
   +0.046 ns 只有 6.4 ns 周期的 0.72%，对未建模的瞬态电压跌落（10G 双口突发 + PCIe Gen3 流量阶跃导致的 di/dt 压降）没有“额外预算”概念——余量 1.0 ns 也挡不住超规格的电源塌陷，余量 0.046 在标称模型内已够。正确做法是在**规定电压/温度范围内**做满载 di/dt 并发 + 温度拉偏/散热变化的压力矩阵并监测电压/温度/误码（见 §4 Phase 0 的压测扩展包 P4），绝不靠超频或超手册欠压“测极限”。
4. **被 false-path / clock-group / 异步复位 / CDC 拓扑绕开 STA 的地方 —— 这是比 +0.046 更值得立即担心的运行风险**。
   本轮 DCP 实测发现：**真实的 `TIMING-7` Critical `Timed (unsafe)` 跨域路径、W20/W21 观测撕裂、缺 `ASYNC_REG` 的握手位、LUT 驱动异步清零与跨域 `reset_n & hls_rst_n`、以及族门漏掉全局真实最差路径**。这些项在 `P7B_TIMING_GATE = PASS` 的情况下全部静默存在。详见 §3。

**对 0x63 的定位裁定建议（给用户的决策结论）**：

- **不改判历史、不放宽产品门**：0x63 按预注册规则仍是 `STA_FAMILY_FAIL`；现行产品放行规则也不因为 0.049 不是器件要求就回头追溯改写。
- **但 0x63 具备做“JTAG 易失工程实验”的充分 STA 条件**：全局 setup/hold/PW 0 违例、多角含抖动分析通过、余量分布无贴 0 悬崖、位流与 DCP 同源已证、纯 STA 全面优于当前在板 0x5C，且它比 0x5C 多的 A13 修复**已在 xsim 看到对干净起点 seq 空洞的显著抑制（详见 §8）**。
- **实验门 ≠ 产品门**：0x63 烧板实验只用于回答“`win_id` 归属修在板级 8×2920 上是否有效/有效多少、还有什么残余”；即使实验全绿，也不等于解决 §3 的非 WNS 风险，更不等于产品化时序已收口。产品放行须走 §5–§7 的剖面与结构方案 + §7 新门。

---

## 3. STA WNS 保护不到的运行风险（0x63 DCP 实测方法学 / CDC / 约束）

> 这一部分直接回答“为什么 WNS 全绿也可能在板上偶发不对”。以下每条都给出了实测来源、影响范围（数据通路 vs 观测 vs 控制/复位）和处置优先级，**不把所有 Critical/Warning 一刀切当致命，也不因为‘历史上一直这么跑’就当安全**。

### 3.1 【高 · 已证·DCP/源码】`TIMING-7` Critical：`u_mac_tx` 统计计数器跨钟塞进 RX 快照束（W20 / W21）

**实测证据链（逐 bit 对得上）**：

- `report_methodology`：`TIMING-7 Critical Warning` ×1 —— 原文：“The clocks `txoutclk_out[0]_1` and `rxoutclk_out[0]_1` are related (timed together) but they have no common node. **The design could fail in hardware.**”
- `report_clock_interaction` / 定向 `get_timing_paths`：从 `txoutclk_out[0]_1` 到 `rxoutclk_out[0]_1` 有 **64 条 `Timed (unsafe)` 路径（`No Common Node`）**（反向 `rx1→tx1`、ch0 `tx0→rx0`、`rx0→tx0` 均为 0 条）。这 64 条的表观 setup slack 为 **5.056–5.445 ns**（logic levels = 0，直连/布线），hold slack 最小 **0.022 ns** —— **这个正余量是假余量**：两钟同标称 6.4 ns，工具按同周期对齐沿计算，但发射钟（GT QPLL 派生 TX `tx_mii_clk`）与捕获钟（CDR 恢复 RX `rx_clk`）物理上无公共节点、相位随时间漂移，正 slack 不能保证相位扫过时安全。
- **两端单元**（`out2/unsafe_pairs.txt` 64/64 行全核）：
  - 源：`u_mac_tx/stat_abort_reg[0..31]/C` 与 `u_mac_tx/stat_frames_reg[0..31]/C`（合计 32+32 = 64 位）。
  - 宿：`u_snap_fe/hold_b_reg[192..223]`（`stat_abort` 32 位）与 `u_snap_fe/hold_b_reg[224..255]`（`stat_frames` 32 位）。实例对应验证：`stat_abort_reg[30]→hold_b_reg[222]`（`192+30=222`）、`stat_frames_reg[23]→hold_b_reg[247]`（`224+23=247`）。
- **源码映射**：`wrapper_p4.v:6620-6627` 的 `fe_src` 拼接中：
  - `mac_tx_frames, // W20 → fe[7]`（`fe_src` 位 `[255:224]`）；
  - `tx_stat_abort, // W21 → fe[6]`（`fe_src` 位 `[223:192]`）。
  - `u_snap_fe`（`wrapper_p4.v:6661-6670`）`.clk_b(gmii_clk)`，而 `gmii_clk = rx_clk_out_1`（`:974`，PCS **CDR 恢复接收钟**）。
  - 另一方面 `u_mac_tx`（`wrapper_p4.v:4799-4811`，`mac_tx_10g`）`.clk(tx_fe_clk)`，`tx_fe_clk = tx_mii_clk_1`（`:975`，PCS **QPLL0 发送钟**）——`wrapper_p4.v:555` 与 `:574-576` 注释自己写明二者“两域, 物理无关”。
- **长期性**：该 64 端点 `Timed (unsafe)` 行在 `p7b_build_archive` 从 `20261207_033029` 到 `20261220` 抽查/全查的 `p7b_ku5p_clkinteract.rpt` 中**每一轮都在**（§3 本次 grep 到 10+ 个 12 月归档均含同一行）——不是 0x63 或 A13 引入的新问题，而是长期潜伏的观测跨域接线/约束缺陷。
- **为什么所有现有门都漏掉它**：
  1. 构建硬门（`run_build_p7b_ku5p.bat:81-105`）不 grep `TIMING-7`、不解析 `p7b_ku5p_clkinteract.rpt`（`build_p7b_ku5p.tcl:919` 只生成报告不判定）；
  2. 全局 Design Timing Summary 里这 64 条 setup/hold 失败数为 0（表观余量大），不计违例；
  3. **`report_cdc` 也不报它**——`report_cdc` 只分析异步时钟/无公共周期时钟或用户用 false_path/clock_groups/max_delay 切掉的路径；而这 64 条被 XDC 当“同组同步相关时钟”**正常 timed**（不是 user ignored，也不是 async clock pair），所以 `cdc_details.rpt` 的 12,824 行里**没有 `txoutclk_out[0]_1 → rxoutclk_out[0]_1` 这张表**！

**为什么会把它们错误地变成 timed（XDC 根因）**：

`board/ku5p_p7b_cdc.xdc:36-39` 写的是：
```tcl
set_clock_groups -asynchronous \
    -group [get_clocks -include_generated_clocks sys_clk_100] \
    -group [get_clocks -include_generated_clocks pcie_axi_aclk] \
    -group [get_clocks -include_generated_clocks gtrefclk0]
```
第 39 行 `-include_generated_clocks gtrefclk0` 把 `gtrefclk0` 下所有生成时钟装进**同一个 group**——其中既含 `txoutclk_*` 也含 CDR 恢复钟 `rxoutclk_*`（时钟摘要里 `gtrefclk0 → qpll0clk_in → txoutclk_out[0]` 等均在同一派生树下）。**组内时钟之间的路径默认 timed**，于是物理无关的 TX 发钟与 RX 恢复钟成了“Timed (unsafe)”。同一文件 `:18-22` 的注释明明写着 `rxoutclk` 是 CDR 恢复、物理上与 `txoutclk` 无关，XDC 表达式却把它们归进了同一组——**注释意图与约束实现自相矛盾**。另外时钟摘要中同名钟成对出现（`txoutclk_out[0]` 与 `txoutclk_out[0]_1`、`rxoutclk_out[0]` 与 `rxoutclk_out[0]_1`）以及 `XDCC-7`（`ku5p_p7b_gt.xdc:30` 的 `create_clock -name gtrefclk0` 覆盖了 `pcs64.xdc:65` 的 scoped clock）也提醒时钟对象/派生关系需要先用 `report_clocks`/`report_clock_networks` 理清再改组（`report_clock_networks` 本轮已生成在临时 `out2/`）。

**影响定性（不夸大也不缩小）**：

- 受影响的是**观测快照字 W20（字节地址 `0x20+4*20 = 0x70`）与 W21（地址 `0x74`）**：`mac_tx_frames`（MAC TX 发帧计数）与 `tx_stat_abort`（MAC TX abort 计数）。历史板级判据经常用 **`W21=0` 作为无 MAC TX abort 的健康证据**——当真实 `stat_abort` 恒为 0 时，异步采样 0 仍是 0（所以常态判据碰巧没出事）；一旦 `stat_abort` 非零累加或多 bit 同时进位，**在 RX CDR 钟沿直接采 32 位异步总线会产生多 bit 撕裂**（采到的组合可能不是任何真实时刻的计数值，例如跳变瞬间高低位错配），`W20` 相邻快照之间也可能读出非单调跳变。`hold_b` 第一级本身的亚稳在 `snap_cdc` 保持握手期间有拍数收敛，随后相干转移到 `pcie_axi_aclk`，因此主要危害是**观测值失真/假报警/漏报**，**不是直接改坏 TCP 载荷或 seq**。⇒ 它与 A13 数据爬行根因分开记账，不冒充 A13 根因。

**修复方案（保持 `NW=98`、W20/W21 外部地址与字义不变、`axi_regs`/`snap_seq` 零改动）**：

1. **数据侧（治本）**：在 `fe_src` 的 W20/W21 两个槽位之前加一个小的 **2 字（64 位）束状数据 CDC 桥**（bundled-data MCP handshake）：
   - 在 `tx_fe_clk` 域把 `{mac_tx_frames, tx_stat_abort}` 锁存进保持寄存器 `tx_hold_w20/w21`（4 相位 req/ack 握手：源只在收到上次 `ack` 后更新保持值，保证数据稳定窗覆盖整个跨域采样）；
   - `req` toggle 经 2FF 同步进 `gmii_clk`；目标域确认 `req` 变化（此时数据总线已稳定 ≥2–3 个目标拍）后把两 32 位字锁存进目标寄存器，再驱动到 `fe_src` 的 `fe[7]`/`fe[6]` 槽；
   - `ack` 沿 2FF 返回 `tx_fe_clk` 后才允许下一次源锁存更新。
   - 代价 ≈ 百余 FF + 几个 XOR/2FF，面积可忽略；W20/W21 字地址、W41..W44、`NW` 全部不动。
2. **约束侧（与数据桥配套，二选一配套而非互相替代）**：对 64 条 `tx_hold → gmii_clk 捕获寄存器` 数据总线加 **`set_max_delay -datapath_only`**（上限取握手数据稳定窗预算内并留有足够裕量，例如 ≤1 个 `gmii_clk` 周期 6.4 ns，按 UG949 束状数据 MCP 规则核算），把跨域总线偏斜显式纳入 STA 约束且不计 clock skew；随后 `report_timing -from tx_hold_reg -to fe_capture_reg -user_ignored` 定向核对该约束生效。
3. **时钟分组根治（独立轮次做，防扩大隐藏面）**：把 `ku5p_p7b_cdc.xdc` 的 `gtrefclk0` 大组拆开——各通道 TX `txoutclk` 与各自 CDR `rxoutclk` 各自归入独立异步组（不要简单删整行 `gtrefclk0` 了事：删了会把原本依赖组间异步豁免的大量 TX/RX↔其它域路径暴露成 timed）。**改组前必须先跑一次未切组路径的 CDC 普查**，确认新解除豁免的时钟对之间全部有真实同步器/FIFO 结构，改组后硬门要求 `Timed (unsafe) == 0` 且 `TIMING-7 == 0`。同时核对为什么存在 `txoutclk_out[0]` 与 `txoutclk_out[0]_1` 两套钟名对象（理清双 PCS GT 实例的 `txoutclk`/`rxoutclk` 引脚与 scoped XDC 的关系，处理 `XDCC-7`）。
4. **⛔ 明确禁止的伪修法**：只对 `txoutclk → rxoutclk` 加 `set_false_path` 把警告压掉——这样既不修 W20/W21 的撕裂采样，还会把同钟对之间其它可能裸奔的跨域路径一并掩盖。

### 3.2 【中 · 已证·DCP + 部分源码核】`report_cdc -details` 全量分解与分类处置

0x63 `report_cdc -details` 汇总（临时 `out/cdc_details.rpt`）：

| ID | 严重度 | 数量 | 官方描述 | 本轮分解与判断 |
|---|---|---:|---|---|
| CDC-1 | Critical | **5,243** | 1-bit unknown CDC circuitry | **4,824 条**在 `g_hw.clk_out0 → g_real.clk_out0`；其中 **4,797 条（99.4%）= `u_app/u_ev`→`u_app/u_core`（3,957）+ `u_app/u_rx`→`u_app/u_core`（840）**，即 `app_multi8_cdc` 内两个 FWFT LUTRAM FIFO 读出总线扇出到 8 个 app 消费者（LUTRAM 写钟被工具记为发射钟，经读译码到 D/CE，工具无法归类为 2FF 同步器）。其余：RX 域 `rxoutclk_out[0]_1→g_hw` 152、`rxoutclk_out[0]→g_hw` 120；`g_hw→txoutclk_out[0]` 73、`g_hw→txoutclk_out[0]_1` 73（这两组 73 条与 CDC-13 同源，为 `u_txcdc*/mem` LUTRAM 数据读出到 `u_mac_tx*/u_fifo` 的 FWFT FIFO 数据通路）；另有 `g_hw→rxoutclk_out[0]_1` 1 条（加上其它小项凑足 5,243 总数；`g_hw→g_real` 内除 `u_ev/u_rx` 外余 27 条为 `u_app/u_rx→u_app/u_rx` 27 条——按前缀统计已对上 3957+840+27=4824） |
| CDC-2 | Warning | 4 | 1-bit 同步但缺 `ASYNC_REG` | 4 条全部列出见下（握手/复位/测试控制位）——**应补属性，不该靠白名单豁免** |
| CDC-5 | Warning | 2 | 多 bit 同步缺 `ASYNC_REG` | 2 条列出见下（`mm_sticky` 观测位、`app_tx_ready_dp_r` 16 位每槽独立电平位）——补属性 |
| CDC-10 | Critical | 12 | 同步器前检测到组合逻辑 | 8 条 = `u_app/u_ev` LUTRAM → `up_lat_reg/CE`（FWFT `dout` 译码驱动 CE，`core_ev_up/down` 已核含 `!ev_empty`）；4 条 = PCS `<hidden>` → `pcs0_sig_sr/pcs0_st_sr/pcs_st_sr/pcs0_bad_sr` 等 PCS 状态位进本工程 2FF（`pcs*_sr` 均为状态/事件计数采样，需核其中有没有任何位被控制回路复用——若纯观测计数，属可解释项，记入白名单依据） |
| CDC-11 | Critical | 12 | 发射触发器到目的时钟存在扇出 | 4 条（含跨 `rxoutclk` 与 `dp_clk` 共 6 条中 XDMA 部分）= XDMA `user_reset_reg` → `u_snap_*/rstb_sync_reg[0]/CLR` 等（异步复位桥断言到复位同步器 CLR，属标准复位桥拓扑，前提 `user_reset` 扇出缓冲与释放同步成立）；其余 8 条为 PCS 状态 2FF 源扇出（同 CDC-10 的 PCS 采样链） |
| CDC-13 | Critical | 210 | 非 FD 原语上的 1-bit CDC | `u_mir/u_fifo` → `u_mir_buf/u_ram` 64 条（镜像 FIFO aux 2 字/拍握手到 URAM，仓内注释 `:6024-6034` 与 G12a..k 单元门覆盖的合同）+ `u_txcdc*` LUTRAM 数据到 `u_mac_tx` 的 FWFT 读出路径（异步 FIFO RAM 数据通路典型被标 non-FD） |
| CDC-15 | Warning | 6,916 | Clock-enable 控制 CDC | 大量为状态/统计 hold 快照（`st_hold → st_shadow` 等）与 CE 结构，需与 §6.3 设计件白名单逐类对账 |
| CDC-3 / 6 / 9 | Info | 85 / 16 / 16 | 带 `ASYNC_REG` 的正常同步/复位同步 | 正常健康项（`fifo_async.v:180-181` 灰码指针 2FF 有 `ASYNC_REG`） |

**全部 6 条 `CDC-2` / `CDC-5`（源 → 宿，均为缺 `ASYNC_REG`）**：

1. `u_appclkgen/rel_sr_reg[3]` → `u_app/app_rst_sync_reg[0]/D`（`g_real→g_hw`，False Path）——复位相关同步首级。
2. `u_app/st_ack_reg` → `u_app/st_ack_sync_reg[0]/D`（`g_real→g_hw`，False Path）——**stats 握手 ack 位**。
3. `u_app/st_req_reg` → `u_app/st_req_sync_reg[0]/D`（False Path）——**stats 握手 req 位**。
4. `u_pcie_regs/scratch_reg[2]` → `app_rx_stall_sr_reg[0]/D`（`pcie_axi_aclk→g_hw`，Asynch Clock Groups）——host 测试停读控制位（`wrapper_p4.v:5405-5410`）。
5. `u_app/mm_sticky_reg[7:0]` → `u_app/mm_sync0_reg[7:0]/D`（CDC-5 多 bit）——mismatch 粘滞状态观测位。
6. `u_app/app_tx_ready_dp_r_reg[15:0]` → `u_app/ready_sr_reg[15:0]/D`（CDC-5 多 bit）——每槽独立流控电平位（各位独立变化，多 bit 不要求字原子，但同步器 FF 本身需要 `ASYNC_REG` 保证 MTBF 布局）。

**对 `u_ev`/`u_rx` 4,797 条 FWFT LUTRAM CDC-1 的安全性判断（源码已核 + 边界）**：

- 已核 `app_multi8_cdc.v:215-230`：`u_ev` 为 `fifo_async #(.WIDTH(6), .FWFT(1))`，`ev_rd = !ev_empty && app_rst_n`，`core_ev_up = !ev_empty && ev_dout[5] && app_rst_n`，`core_ev_down = !ev_empty && ev_dout[4] && app_rst_n`（`core_ev_slot` 虽为裸 `ev_dout[3:0]`，但下游触发只在带 `!ev_empty` 的 `core_ev_up/down` 有效拍发生）；`fifo_async.v` 头注释与灰码不变式保证 `!empty` 期间 `mem[rbin]` 指向已写且未被覆盖的字。`app_pattern.v:874` 为 `if (ev_up) up_lat <= 1'b1;`（`up_lat` 触发条件即 `ev_up`）。
- 物理机制上这是**标准 FWFT LUTRAM 异步 FIFO 读出译码**：数据总线只有在 `app_clk` 域 `rbin` 地址推进（在捕获沿之后按 clk-to-out + LUTRAM 读延迟变化）时才切换，捕获保持时间由地址链而非 `dp_clk` 写时钟保证（因此被 false_path 切掉的物理 hold 实际由 FIFO 协议保证）。
- **但是两条纪律不能省**：① 正式把该类结构写进白名单前，要核对 `u_rx`（宽 77）消费者的每个 CE 同样由 `!rx_empty` 派生（`app_multi8_cdc.v:213` 已有 `core_rx_tvalid = !rx_empty`，还需核 `app_multi8` 内部 `rx` 消费门是否全部以 `core_rx_tvalid` 为前提——目前未逐行核完，标【待核】，不直接替整组 840 条盖章）；② `DESIGN.md` 的 `u_rx` 白名单写的是 `77` 位 FIFO，**不等于按位写 `77` 条 `report_cdc` 行就能匹配**——因为一条 LUTRAM 数据线扇出到几百个 D/CE 负载会产生数千条 `report_cdc` 行，白名单匹配规则必须按**源 RAM 实例模式 + 目标模块/信号类**写，且排除 `up_lat/rd` 控制 CE 之外的意外新扇出（见 §7.3 门设计）。

**构建门现状（已核源码）**：`app8_cdc` 设计件 `DESIGN.md:480-484,607-608` 明确要求 `report_cdc -details` 白名单门（“白名单外即 FAIL”），但在本仓 `board/build_p7b_ku5p.tcl` 和 `board/run_build_p7b_ku5p.bat` 中**没有 `report_cdc` 调用或白名单判定**（`board/` 下 `report_cdc` 只出现在旧 P6 系列脚本和 verify tcl 中；`p11_app8_cdc_20261029/` 下也没有找到可执行 `report_cdc` 白名单 gate 脚本 `.tcl/.py/.bat/.sh`）⇒ **该设计门停留在文档要求层面，未落到正式产品构建链**。这一事实本身列入 Phase 1 门前修复项。

### 3.3 【中 · 已证·methodology】`LUTAR-1`（24 条 LUT 驱动异步 CLR）与复位树跨域相与

methodology `LUTAR-1` 共 24 条，逐类归属：

- **自研逻辑相关 10 条**（本轮初判按实例前缀归类）：
  - #1：`ch0_acc_bytes[31]_i_3` → `ch0_rx_bytes` 等（64 个 CLR，对应 `wrapper_p4.v:1234-1238` `posedge gmii_clk_0 or negedge rx_mac_rst_n_0` 块）；
  - #4 / #5：`u_mac_rx/u_fifo/crc[31]_i_2__2` / `u_mac_rx_ch0/u_fifo/crc[31]_i_2__1` → `u_mac_rx` / `u_mac_rx_ch0` 内部数百寄存器 CLR（如 `stat_rx_words` / `stat_frames` / `term_pend` 等）；
  - #6 / #7：`u_mac_tx/u_fifo/wptr[4]_i_3__4` / `u_mac_tx_ch0/u_fifo/wptr[4]_i_3__5` → `u_mac_tx` / `u_mac_tx_ch0` 的 `stat_*`/`plen` 等 CLR；
  - #23：`u_slow_cfg/u_fifo/wptr[4]_i_3` → `u_cfg_demux/rec7_reg[...]` 等 CLR；
  - #24：`u_slow_rx/dout[31]_i_2__11` → `u_slow_cfg2/w7_reg[...]` 等 CLR；
  - #2 / #3：`u_appclkgen/rel_sr[3]_i_1`、`u_clkgen/rel_sr[3]_i_1__0` → 各自 `rel_sr_reg[0..3]/CLR`（时钟复位释放移位链）。
- **IP 内部 14 条**（#8–#22 等）：XDMA PCIe GT PHY/复位序列器和 PCS GT 内部 `reset_synchronizer_*`——厂商 IP 自身综合结构，不改 IP 内部 RTL，登记即可。

**重要纠偏（先纠正直觉误判）**：这些 LUT 的名字里带 `crc`/`wptr`/`dout` **不代表**“CRC 数据或写指针数据毛刺清了计数器”。本轮核了 RTL：

- `mac_rx_10g.v:337-361` 的 `stat_rx_words` 只有 `if (!rst_n) <= 0`，`else` 里只有自增 `stat_rx_words <= stat_rx_words + 1`，**没有数据相关的同步清零支**；
- `slow_cfg_demux.v:105-128` 的 `rec0..rec7` 同样只有 `negedge rst_n` 异步复位，数据支是捕获 `f_dout`。

更合理的机理（**DCP `INIT` 与输入网已实测坐实**，证据 `kimi_step1_20261220/raw/sta_extra/lut_summary_9.txt` 与原始 `lut_trace.txt`）：这些 LUT 绝大多数就是**复位源合并门本身**（复位表达式被综合成 LUT2 驱动下游异步 `CLR`），只有少数 FIFO 前缀名字的 LUT 输入段是内部逻辑网：

| LUT（methodology 名单实例名） | `REF` / 实测 `INIT` | 布尔功能（`I1`,`I0` 真值表） | 实测 `I0` 输入网（段上直接驱动） | 实测 `I1` 输入网（段上直接驱动） | 判读 |
|---|---|---|---|---|---|
| `u_slow_cfg/u_fifo/wptr[4]_i_3` | LUT2 / `4'h7` | NAND2 `~(I0 & I1)` | `u_slow_cfg/u_fifo/hls_rst_n`（`hls_rst_n`） | `u_slow_cfg/u_fifo/reset_n_IBUF`（外部 `reset_n` 的 IBUF 输出） | **`hls_rst_n` 与原始外部 `reset_n` 未经本域同步直接相与**，驱动 `u_cfg_demux/rec*` 等异步 `CLR`（物理实锤） |
| `u_slow_rx/dout[31]_i_2__11` | LUT2 / `4'h7` | NAND2 `~(I0 & I1)` | `u_slow_rx/reset_n_IBUF`（外部 `reset_n` IBUF） | `u_slow_rx/hls_rst_n`（`u_slow_rx/hls_rst_n_r_reg/Q`，FDPE） | 同上：`reset_n & hls_rst_n` 经 NAND 极性适配驱动 `CLR`（下游含 `u_slow_cfg2/w*`） |
| `u_clkgen/rel_sr[3]_i_1__0` | LUT2 / `4'h7` | NAND2 `~(I0 & I1)` | `u_clkgen/reset_n_IBUF` | `u_clkgen/g_hw.u_mmcm_0[0]`（驱动 `u_clkgen/g_hw.u_mmcm/LOCKED`） | `rel_sr` 时钟释放移位链复位 = `reset_n & MMCM_LOCKED` 合并 |
| `u_appclkgen/rel_sr[3]_i_1` | LUT2 / `4'h7` | NAND2 `~(I0 & I1)` | `u_appclkgen/g_real.u_mmcm_0[0]`（驱动 `u_mmcm/LOCKED`） | `u_appclkgen/reset_n_IBUF` | APP MMCM 的 `rel_sr` 复位释放链同样 = `reset_n & LOCKED` 合并 |
| `ch0_acc_bytes[31]_i_3` | LUT2 / `4'hD` | `~I0 \| I1` = `~(I0 & ~I1)`（对应 CLR 有效高极性） | `rstn_rx_sr_0[2]`（`rstn_rx_sr_0_reg[2]/Q`，FDCE，`gmii_clk_0` 钟） | `pcs_user_rx_reset_0`（`u_pcs/user_rx_reset_0`，`pcs64` 输出） | 就是 `wrapper_p4.v:902` `rx_mac_rst_n = rstn_rx_sr[2] & ~pcs_user_rx_reset` 被反相吸收进 LUT 后驱动 `CLR` 的形态 |
| `u_mac_rx/u_fifo/crc[31]_i_2__2` / `u_mac_rx_ch0/...__1` / `u_mac_tx/u_fifo/wptr[4]_i_3__4` / `u_mac_tx_ch0/...__5`（4 颗） | LUT2 / `4'hD`、`4'hB`、`4'h7`、`4'h7` | 单颗 LUT2 | 本段网名为 `u_mac_rx/u_fifo/out[0]`、`dout_reg[75]_0[0]`、`rptr_reg[4]_0[0]`、`lopt` 等 | 同左（FIFO 内部节点网段） | 段内只见 `IN` pin、跨层级驱动段未由本查询展开，标【部分解析】；但这 4 颗名字里的 `crc/wptr` 同样**不是“CRC/写指针数据直接毛刺清计数器”的证据**（下述 RTL 无数据同步清零支） |

注：部分 `I0/I1` 网段 `DRV` 打印为 `-` 是因为这些网段连的是层级端口引脚、驱动 pin 在另一层级网段上（`INIT` 与 `NET` 名本身由 `get_property` 直接从对象读取，准确无误；`reset_n_IBUF` 名字本身即 IBUF 输出网的铁证）。4 颗 `u_mac_*` FIFO 内部网 LUT 的跨层级源头留作 Phase 1 复位普查的顺带点，不影响下面关于 `reset_n`/`hls_rst_n`/`LOCKED`/`pcs_user_rx_reset` 的结论（这些关键源头已全部直接定位到）。

**风险到底在哪里（准确版）**：

1. LUT 输出直接驱动异步 `CLR` 时，如果 LUT 的**输入端彼此翻转时间接近且布尔输出出现静态 1 毛刺（hazard）**，CLR 上会出现窄脉冲——STA 的 setup/hold/recovery 检查**管不到时钟沿之间的毛刺**。Vivado `LUTAR-1` 原话正是：“The LUT may glitch and trigger an unexpected reset, even if it is a properly timed path.”
2. 对 `rx_mac_rst_n`（已由 `ch0_acc_bytes[31]_i_3` `INIT=4'hD` 坐实）：`I0 = rstn_rx_sr_0[2]`（`gmii_clk` 域 3FF 链输出，`:893-895`）、`I1 = pcs_user_rx_reset_0`（PCS `pcs64` 用户复位输出），组合函数对应有效低 `rst_n = I0 & ~I1`（`CLR = ~rst_n = ~I0 | I1`）。**先纠一个逻辑电子学常识**：单颗 LUT2 只有一级门延迟/一个 SRAM 真值表，不会像多级 SOP 那样因项间竞争产生经典静态冒险；真正风险在**两个异步输入源本身**——当 PCS 失锁/复位状态变化（`I1` 变）与 `rstn_rx_sr` 链释放/复位（`I0` 变）在时间上接近时：① 切换交叠期若 `I0` 先升而 `I1` 后升（或反向）会经过短暂 `rst_n` 翻转窗，造成复位撤销时刻在各 FF 间不一致（去同步释放）；② `pcs_user_rx_reset` 与 `rstn_rx_sr` 分属不同时钟域，相与结果直接送异步 `CLR` 使去撤销沿不受本域同步器约束。这属于**复位去同步契约问题**，而不是“单颗 LUT 内部数据冒险把正常计数器随机清掉”。
3. 对 `reset_n & hls_rst_n`（`u_cfg_demux` / `u_slow_cfg`）：已由 `INIT=4'h7` NAND2 + `reset_n_IBUF` 与 `hls_rst_n` 两个输入网**物理坐实**——`reset_n` 是外部原始异步输入脚（PCIe PERST#，J9，缺 `set_input_delay`，见 §3.4），未先在目标域同步就与 `hls_rst_n`（`hls_rst_n_r_reg` 看门狗寄存器）相与后异步清内部触发器。这与 `wrapper_p4.v:661-662` 自定纪律“`reset_n` 先各自 2FF 同步进本域，再在本域内相与，不能与 `reset_n` 组合”**直接不一致**。而且组合复位切换时（如看门狗 `hls_rst_n` 拉低/恢复与外部 `reset_n` 状态接近）还存在两源交叠窗口。
4. Recovery/Removal **精确 `-to` 全集查询实测**（`get_timing_paths -to` 全部 **64,305** 个 `/CLR|/PRE` 引脚，证据 `raw/sta_extra/recovery_removal_exact.txt` 与 `recovery_worst10_full.rpt`；另与旧 `timing_summary` 详路径段数值一致）：
   - **已受检的内部时钟源路径余量健康**：Recovery（`delay_type=max`，Max at Slow Process Corner，Path Group `**async_default**`）全局最小 **+0.177 ns**（`u_pcie_xdma/.../user_reset_reg/C → u_snap_fe/dout_a_reg[68]/CLR`，`pcie_axi_aclk` 同域；逻辑 0 级、纯高扇出 `fo=7458` 网线路由延时 3.551 ns 占数据延时 97.45%，已扣 Clock Uncertainty 0.046 ns；worst-20 全为该 `user_reset` 同域路径）。Removal（`delay_type=min`）全局最小 **+0.103 ns**（`pcie_axi_aclk` 内 `reg_cold_reset_reg[1]` → `reg_state_reg`），worst-20 其余在 **0.106–0.119 ns**（含 `pcie_ref_clk` GT 复位、`u_snap_fe/rstb_sync_reg[1]` `rxoutclk_out[0]_1` 域 +0.111、`u_txcdc_ch0/rd_rst_sync_reg[1]` `txoutclk_out[0]` 域 +0.113）。均远离 0。
   - **关键盲区坐实（比“余量小”严重得多的发现）**：用 `-from reset_n` 查外部端口出发的路径（max 与 min 各查一次，`-max_paths 200000` 未触及截断上限），两次各返回 **1,743 条路径，其中 `slack` 为字符串空值（无起点时钟、无法计算余量）的 = 1,743 条（100%），有数值余量的 = 0 条**！按终点时钟分布：`g_hw.clk_out0`（`dp_clk` 域）**1,560 条**、`rxoutclk_out[0]_1` 112、`pcie_axi_aclk` 41、`g_real.clk_out0` 12、`txoutclk_out[0]_1` 6、`txoutclk_out[0]` 5、`rxoutclk_out[0]` 5、`pcie_ref_clk` 2（证据 `raw/sta_extra/reset_n_and_rec_domains.txt` 顶部 `rn_max/rn_min` 汇总段；该文件底部 `DOM` 行是整域 setup/hold 交叉核对而非 recovery/removal，已在 `README_sta_extra.txt` 明确标注，勿混用）。加 `-user_ignored` 也只多出 PCIe IP 自身 false_path 覆盖的 2 个 `arststages_ff_reg` CLR。
     ⇒ **`reset_n` 撤销沿到 `dp_clk` 域 1,560 个寄存器 CLR 及 MAC/APP 域寄存器 CLR 的 recovery/removal 在 STA 中完全不受检**（因为 `reset_n` 是没有时钟关系的原始输入脚）。“Recovery/Removal 余量 +0.177/+0.103 很健康”这句话**只对内部时钟源复位成立，绝不能拿来给外部 `reset_n` 释放背书**！这从约束层面把 §3.3 的风险坐实为**确定性存在的未检路径面**，而非理论猜测。

**处置建议（纳入 Phase 1/2 的复位契约整改包，先仿真后构建）**：

- 统一复位契约硬规则：**异步断言、本目标时钟域同步释放（async-assert / sync-deassert）**；所有跨域复位源（外部 `reset_n`、PCIe/XDMA `user_reset`、PCS `user_*_reset`、HLS 看门狗 `hls_rst_n`）先各自 2FF（带 `ASYNC_REG`）同步进目标域，再用本域逻辑合成复位树；禁止 `reset_n & hls_rst_n` 直接当 `dp_clk` 域多个模块的原始异步复位输入。
- 改复位树属于敏感行为变更：先把同步复位/异步复位语义写进单元 TB（含 `reset` 在数据帧中途、ADD 记录中途断言/撤销），跑 `tb_cfg_field_hold`、cfg 8 词 FIFO 半记录错位门、MAC 帧统计守恒门，再进构建。
- 验证补强：为异步复位同步器增加 `ASYNC_REG` 属性后，对**同步链输出→同域 CLR**的 recovery/removal 做按目标时钟分组的硬门（至少把 `dp_clk`/`g_hw.clk_out0` 主域 min recovery/removal 纳入硬门报告），同时检查同步释放级数（≥2FF）覆盖首级释放亚稳态收敛时间；彻底整改后重新跑 `check_timing` 确认不再依赖 `reset_n` 原始 IO 直接驱动数据通路 CLR。

### 3.4 【低-中 · 已证·报告】IO 约束缺口与其它 methodology 项

- `check_timing -verbose` 逐端口名单已实测落盘（`raw/sta_extra/check_timing_verbose.rpt`），与先前猜测的类别完全吻合、现已精确到名字：
  - **`no_input_delay (3)` = `reset_n`、`sfp1_rx_los`、`sfp2_rx_los`**（HIGH）。3 个全是**异步复位/光模块失锁状态输入**，没有任何高速同步数据输入缺 input delay。`TIMING-18` 点名的 `reset_n` 相对 `gtrefclk0`、`pcie_ref_clk` 缺 input delay 只是后果表象；结合 §3.3 实测 `from reset_n` 1,743 条路径 `slack` 全空，正确处理是**在内部做各目标域 2FF `ASYNC_REG` 同步释放（async-assert / sync-deassert），使 STA 检查同步后的时钟域内释放关系**，而不是给 `reset_n` 伪设 `set_input_delay` 假装同步受控；`sfp*_rx_los` 同样应核其消费端有同步器（若没有则补同步，不用伪 IO delay 糊）。
  - **`no_output_delay (7)` = `led_d0`、`led_d1`、`led_d2`、`led_d3`、`sfp1_tx_dis`、`sfp2_tx_dis`、`uart_txd`**（HIGH）。7 个**全部**是 LED / SFP 光模块关断 / UART TX 慢速管理输出脚，**没有任何高速数据输出脚缺 output delay**。处置：显式加约束豁免或按慢速板级接口补真实约束（例如 `set_false_path -to [get_ports {led_* sfp*_tx_dis uart_txd}]` 或设真实 `set_output_delay`，纳入 XDC 审查），消除每轮 methodology `TIMING-18` 噪声，让真正的 IO 约束缺口露头。
- `ULMTCS-1` Warning：控制集 **4,405 个**（指南 7.5% 阈值以上，建议减少，UG949）。这与 TCB 写口 7 字段 × 16 槽分散译码 + 大量独立 `if` 复位/使能结构一致——支撑“按字段局部译码、减少控制集与 CE 扇出”的结构方向（§6 包 B）。
- `DPIR-2`（64 Warning，全在 `u_hls` `stats_report` 乘法器输入寄存器带异步复位，阻止合并进 DSP 寄存器）、`SYNTH-4`（19 浅 BRAM）、`SYNTH-6`（79 BRAM 时序次优提示）、`SYNTH-10`（4 宽乘法器）：属于面积/功耗/BRAM 布局效率类提示，**与当前 setup 墙无直接证据关联**；若未来做 HLS/BRAM 清理或 DSP 寄存器打包可顺手参考，不作为本轮时序攻关主线。
- `CLKC-56` Advisory：`u_appclkgen` MMCM 的 `CLKIN1` 由 `u_clkgen` 的 BUFG 驱动且无 MMCM LOC——两个 MMCM 串联/级联布局约束建议，当前 APP8 域内 WNS +0.588 很宽，不构成当前风险，登记即可。

### 3.5 【高 · 已证·源码】时序硬门与 TCB 族门覆盖漏洞

**族门最大实证漏洞（比“0.049 是否合理”更根本）**：

- `board/build_p7b_ku5p.tcl:1038`：`P11_STA_TCB_GATE` **只在 `$P11_CFG eq "c4"` 执行**，非 C4 一律 `SKIP`。
- 族门 13 组 pattern 列表在 `:1022-1035`：有 `A`（`u_fifo_a/rptr → rcv_wnd`）、`D`（`u_ackq/rptr → rcv_wnd`）、`C`（`fifo_b/rptr → snd_una`）、`F`（`fifo_b/rptr → snd_wnd`）等，末尾补了 **`G2`（`u_tcp_tx2/u_fifo_b/rptr → u_tcb2/rcv_wnd`），却没有对称的 `G1`（`u_tcp_tx/u_fifo_b/rptr → u_tcb/rcv_wnd`）**（注释 `:1017-1021` 说明当年为 0x32 stack2 漏查补了 `G2`，漏了对称补 stack1）。
- **0x63 实测结果**：
  - 全局 Design Timing Summary WNS = **0.046 ns**，宿主路径 = `u_tcp_tx/u_fifo_b/rptr_reg[4]/C → u_tcb/rcv_wnd_r_reg[14][15]/CE`（16 级，route 4.325 ns 占 70.647%，数据路径 6.122 ns）；
  - 族门报告的 `P11_STA_TCB_MIN` = **0.048 ns**（族 C，`fifo_b/rptr → snd_una`），且 13 族里没有任何一族的最小值等于 0.046。
  - ⇒ **族门报告的“TCB 族最小余量（0.048）”比全设计真实最小余量（0.046）还大**！数学上直接证明它漏掉了真实的全局最差 TCB 写路径——而且漏的正是没有 `G1` 的那条 `(u_fifo_b/rptr → rcv_wnd)`。如果 0x63 的 C 族是 0.049、这条漏网路径是 0.047，它甚至会在族门名义上 PASS！
- 另外还有两处逻辑脆弱点：
  - 只查 `-delay_type max`（`:1043`），**不查 TCB CE/D 的 hold 定向族**（虽然本轮 0x63 实测 TCB hold 干净，但门本身不保证下一版）；
  - `-max_paths 1`（`:1043`）只取该组 1 条路径，pin 存在性判据（`:1042`）检查 pins 非空，但不核**源/宿实例是否属于本配置应有的栈数**（C4 应查两套 TCB 全覆盖，非 C4 应查实际存在的栈）；`0.049` 阈值来自 bat 手设（默认 `:1013` 是 `0.0`），其数值源于 0x4C 单样本基线而非器件/协议需求。
- **正确的族门范式（§7 落地）**：放弃枚举源 `from` 模式清单，改为**按宿引脚全集直接查询**：取 `u_tcb*` 全部写寄存器的 `/CE` 引脚集合与 `/D` 引脚集合（加 `state`/`wscale`/`retx` 相关控制寄存器如需要单独分组报），直接 `get_timing_paths -to $pins -delay_type max|min` 取真实最小 slack 与失败端点。这样**任何源（FIFO rptr/wptr/ackq/扫描态/cfg/app_ctrl/未来新逻辑）到 TCB 写口的 setup 与 hold 路径 100% 被覆盖**，不会因漏写某个 `from` 模式而失明。同时保留按字段/按源分类的 top-N 报告供定位，但**硬门判据用全集最小值与失败数**，并按 C1–C4/profile 实际例化的 TCB 实例集合检查覆盖非空。

### 3.6 【高 · 已证·脚本源码】构建归档与烧板证据链工程缺陷

基于 `run_build_p7b_ku5p.bat:9-114` 全文亲核：

1. **只有 pre-build 归档，没有 post-build 归档**：第 9–70 行在 Vivado 启动（第 74 行）**之前**执行，把 `impl_1` 里**上一轮**的 DCP/报告拷进 `p7b_build_archive/<本次启动时刻 STAMP>`，注释写明的目的（防 `create_project -force` 抹掉上一轮）本身是合理的；但它带来两个必然后果：
   - 归档目录的时间戳是**下一轮的启动时刻**，目录内容属于**上一轮**；`build_0x63_stdout.log` 顶部 `ARCHIVE_DONE 20261219_192818` 指向的就是 0x62（WNS −0.183），而 `A13_FIX_WINID_DESIGN:100` 记录的 `20261219_132357` “抓到构建前残留报告”也是同一机制——**这不是偶发 bug，是脚本设计的固有语义，但日志文案 `ARCHIVE_DONE <stamp>` 没有任何“这是上一轮产物”的提示，严重误导读者**。
   - **本轮构建自己的 DCP/报告从不被本脚本在跑完后拷入不可变归档**，只留在共享可变的 `vivado_prj/.../impl_1/` 与 `board/p7b_ku5p_*.rpt` / `p7b_ku5p_stdout.txt` 中。若随后有另一轮构建启动（哪怕下一轮门失败、`P7B_REPORTS` 未执行完），旧 DCP 被 `create_project -force` 清掉、而 `board/p7b_ku5p_*.rpt` 可能部分更新，就造成**报告与 DCP 跨轮混配**。
2. **门隔离位流永不进入 pre-archive**：`:34` 与 `:52` 只检查 `wrapper_p4.bit`；时序/族门失败时位流已被改名成 `wrapper_p4.bit.TIMING_FAIL` / `.bit.STA_FAMILY_FAIL`（`build_p7b_ku5p.tcl:999,1065`），所以下一轮 pre-archive 打印 `ARCHIVE_REPORTS_ONLY` 且不拷隔离位流。下一轮 `create_project -force` 就把隔离位流物理删除（A13 文 `:99` “位流被门改名隔离（无 .bit）”正源于此；0x63/0x66 是被人工及时拷进 `bits/` 才保住的）。保留隔离位流对“审计到底哪个实现失败了”极重要，绝不能靠人工抢救。
3. **门解析只看报告子集与 log token**：`bat:82-99` 硬门已修好 `12-4739`、隐式网、6 个带 `]` 锚定的 DRC token、若干 verdict 名、rc 双判据，值得保留；但它不检查 `TIMING-7`、`Timed (unsafe)`、`report_cdc` 白名单、`LUTAR-1`、methodology Critical 汇总，也不核对 `impl_1/wrapper_p4_routed.dcp` 与 `board/p7b_ku5p_timing.rpt` 同属本次构建（例如比对 BID 常量/源哈希/网表时间戳）。
4. **烧板脚本的共享可变文件竞争（会直接影响 Phase 0 实验安全性）**：
   - `burn_0x63_board.sh:36` 与 `burn_0x5C_board.sh:36` 都先 `cp -f` 到**各自独立的** `burn/wrapper_p4_<BID>.bit`（不同 BID 文件名不冲突，这点好），但**第 46–50 行都调用同一个 `run_program_tcpreg.bat` 并读取同一个固定共享文件 `notes/p7b_biz_tcpreg/tcpreg_program_stdout.txt`**！虽然脚本做了 `mtime >= T0-5` 新鲜度检查，但如果两个会话在相近时间并发烧录，A 的 `run_program_tcpreg.bat` 可能覆盖 B 刚写完的 stdout（或 B 的 Vivado program 进程与 A 同时连 `localhost:3121`/`192.168.0.38:3121` 的 hw_server 抢同一根 JTAG 链）——**轻则误判 FAIL，重则烧错位流后按错误日志判成功**。
   - 另外工作树里 `board/wrapper_p4.v` 当前 `BUILD_ID_V=0x69`，若有人直接用默认构建脚本“重出 0x63”，出来的 bit 身份不是 0x63！所以烧板只许使用已按 sha256 锚定并做过 DCP 绑定的 `bits/wrapper_p4_0x63.bit`，**不许临时重构建冒充 0x63**。

**对应的整改项（纳入 Phase 0B / §7，本次未改脚本）**：

- 新增统一的**板级互斥锁与台账包装器**：本地锁（例如 `D:/repo/XCKU5PMini/udp_hls_10g/.board_lock/` 原子 mkdir + 写 PID/会话/时间戳/用途）+ 对端锁（`/tmp/p11_board_bench.lock`），进入前检查无其它 `vivado/hw_server program/xsim/burn` 流程占用；所有 burn 与测试脚本在锁内串行执行；每次烧录把 `tcpreg_program_stdout.txt` 在本进程内**先复制到本轮私有目录再做全部解析**（或给烧录脚本传私有输出路径参数），所有原始证据落本轮独立目录并出 `SHA256SUMS.txt`。
- 构建后自归档（以后改 `run_build_p7b_ku5p.bat`/`build_p7b_ku5p.tcl` 时实施）：每轮无论 PASS 还是 FAIL，都在本进程内把当轮 DCP、全部报告、隔离位流（以 `.QUARANTINED.timing` / `.QUARANTINED.family` 明确后缀单独存放，禁止与可烧 `.bit` 同目录混淆）、环境变量/宏清单、git HEAD、源哈希写入**以 BID + 随机唯一 run-id 命名的不可变目录**，出 `SHA256SUMS.txt` 与 `MANIFEST.json`；保留 pre-archive 仅作异常崩溃兜底，但把打印改为 `PRE_ARCHIVE_PREV_BUILD dir=... prev_wns=...` 明确标出它属于上一轮。

---

## 4. 总体路线与 Phase 0：先做判据与实验裁决，再动结构

### 4.1 路线裁定与四条总原则（已与用户对齐，防后续会话失忆）

1. **路线选型 = “重构框架 + 按产品剖面精简”，本仓保留为基准与差分 oracle**；新产品线在新目录/独立分支/新 worktree 中按剖面独立构建与优化（具体目录/分支形式待用户指定；**当前脏主工作树不直接动**）。不推荐：整栈彻底重写（丢协议边界知识、HLS csim 资产、PCS/MAC/PCIe 联调成果，风险最大）；也不推荐：只做零星代码修补/策略抽奖（十臂已证同 RTL 摆动 ~1 ns，治标不治本）。
2. **现在不优先重写 HLS `u_hls`**：实测 `u_hls` 占 21.9% LUT / 22.7% FF，但**没有宿端点 setup slack <0.5 ns**，不在 0x63 setup 最差链、也不在 level-5 拥塞热点 Cell 贡献里（§2.2）。它在布局面积上是大块背景，但不是 TCB CE 锥的直接来源。是否在新产品核里用软核/精简 RTL 替代 HLS 慢握手，放到 Phase 1 独立 A/B 评估（看净收益与握手回归成本），不与第一刀结构重构捆绑。
3. **先判据、后实验、再重构**：任何碰 TCB 写口、窗口门、复位、CDC、槽数的改动，先过机器判据化的仿真门（修前能红、修后绿、负控会抓）与既有回归，再谈构建；烧板必须有授权、互斥锁、sha/BID 核验与回退预案。QSPI 一律零写（全部 JTAG 1 MHz 易失）。
4. **保留硬门历史判词**：0x63 的 `STA_FAMILY_FAIL` 不追溯改判；现行 `0.049` 族门在其适用轮次不放宽。但**新代码线的下一版产品放行门必须重构**（§7），改成能真正覆盖全部 TCB 写路径、CDC 拓扑与时钟交互的门——这是“把坏门修好”与“放宽坏门”的本质区别。

### 4.2 分阶段路线图总览与授权矩阵

| 阶段 | 内容 | 本轮状态（2026-12-20） | 所需用户授权级别 | 出口硬判据（DoD） |
|---|---|---|---|---|
| **Phase 0A** | 0x63 DCP 只读 STA/CDC/methodology 余量审计、证据绑定核查、面积/写者盘点 | **本轮已完成**（结果在 §1–§3、§5） | 只读（已具备） | 数据可复算、sha/DCP 绑定一致、归档 17 项 sha 校验 OK |
| **Phase 0B** | 机器判据工具、参数化研究 TB、单因子/候选根因 xsim 研究、测试脚本假绿排查 | **本轮进行中/部分完成**（§8 汇总最终读数） | 本地只读 + 临时目录 xsim（不碰板） | 判据脚本自测全过；关键 xsim 判据有机器退出码；结果如实入档 |
| **Phase 0C** | **0x63 工程实验 JTAG 易失烧录** + E0–E3 A13/活性回归 + 可选 E4 压力 | **未做（等用户授权烧板）** | **用户明确授权烧板** + 台架独占确认 | 预注册判据（§4.4）机器判 PASS；或 FAIL 时拿到可归因证据并安全回 0x5C |
| **Phase 1** | 产品 profile 拆分、`NCONN` 与时间常数解耦、C2/镜像真相处理、观测/CDC/复位卫生修复、构建后自归档与 §7 新门 v1 | **计划已落地（§5、§7），未改码** | 授权改代码（在指定隔离目录/分支）+ 构建授权 | 各 profile 仿真门绿、profile 专属负控红；至少目标 profile 全局时序与完整 TCB/CDC 门通过；面积与余量实测归档 |
| **Phase 2** | 状态所有权与写口重构（窗口上下文属主、按字段写口/队列、cfg 版本 commit、`tcp_rx` pending 契约、单实现 `tcp_tx_frame`） | **设计方向已细化到源码级（§6），未改码** | 授权改 RTL（隔离新核）+ 仿真/构建 | 逐小包过 txdrop50/p7b_chain/OVL/A13/随机多连接参考模型；再做目标 profile 时序收敛（余量目标见 §7.2） |
| **Phase 3** | 多实现分布与板级压力定型、产品基线交接、基准仓对照手册 | 未做 | 构建 + 多次板级实验授权 | 多独立构建实现分布 + 压力/热/长稳矩阵达标（§7.5）；文档/Tier A 同步 |

**授权矩阵（防后续 agent 拿本计划当“自动全许可”）**：
- **已默认可做**：只读查文件/git/DCP、在系统临时目录跑分析脚本或 xsim（前提是不与其它 Vivado 并行）、写本计划指定的新建研究/文档文件。
- **需用户逐项授权后才做**：烧板/JTAG 编程/PCIe remove-rescan、改既有 RTL/HLS/TB/构建/烧板脚本、全量 Vivado 构建、git commit/push、改 Tier A 人读观测文档（仅在用户要求同步文档或发生授权位流切换时按流程做）。
- **绝对禁止**：写 QSPI；未经互斥确认并发烧板/并发跑压测；`git add -A` 或清理他人未提交改动；把工程实验位流当产品放行件烧 QSPI。

---

### 4.3 Phase 0B：已落地的机器判据工具与测试脚本的“假牙”清单

#### A. 本轮新建的独立判据工具（未改任何旧脚本）

位置：`_proj_10g/notes/p11_a1a4_20261206/kimi_step1_20261220/kimi_a13_verdict.py`（纯标准库 Python 3，Windows/对端 Linux 通用）。

子命令与统一退出码：**`0=PASS`、`1=FAIL`（DUT 行为不满足预注册判据）、`2=INVALID`（文件缺失/解析不出必要字段或 tcpdump 有内核丢包，pcap 不可信需重测）**。

- `board-a13 --sink <sink.log> --climb <climb.txt> --tcpdump <tcpdump.log> --conns N [--want 5000000] [--max-exc 2920]`：实现 §4.4 全部板级 A13 机器判据与 `lport` 交叉对账。
- `xsim-param --log <xs.log> [--min-prog N]`：解析 `tb_a13_param.v` 输出，**独立复核** `closed_stale`、`hole_all`（`INIT_EXC==0` 时）、`hole_late`、`prog >= min_prog`、`stat_frames` 与 TB 自身 verdict，不信 TB 单方面打印的 PASS。
- `xsim-crawl --log <xs.log>`：解析旧 `tb_a13_crawl.v` 的 `A13_CRAWL` 行，给原 G1 格式日志提供机器判据（默认 `closed_stale=0, maxexc<=4380, step1460=0, starts>0, stat_frames>0`）。
- `self-test`：合成正反例 + 真实仓库 fixture 自测（本轮已实跑 `SELF_RC=0`：合成 PASS / `mism>0` FAIL / `max_exc` 超限 FAIL / tcpdump 丢包 INVALID / 漏连接 FAIL / 端口串配 FAIL 全部符合预期；真实 `A13_CLIMB_20261219` 失败板级日志判 `FAIL`（`max_exc` 143k–188k），真实 `g1_crawl15_fixed.log` 判 `PASS`）。

**调用纪律（写进脚本 docstring 与操作手册）**：
1. **禁止 `python kimi_a13_verdict.py ... | tail` 后读 `$?`**（管道退出码变成 `tail` 的 0）。正确做法：先把输出重定向到本轮 `verdict.log`，保存 `RC=$?`，再 `cat verdict.log` 并用 `$RC` 分支。
2. 不要只看脚本的 `PASS/FAIL` 文字行而不看退出码；三态语义必须区分——**INVALID 是“本轮测量无效、修台架重测”，绝不计入 PASS 也不计入 DUT FAIL 分母，但连续 INVALID ≥2 次必须停止并排查台架**。

#### B. 现有测试/板级脚本里已核实的“假牙/假绿/盲区”（后续改脚本时的修复清单，本次未改旧文件）

1. `p7b_tcp_sink_multi` 正常跑也 `MULTI_SUM ok=0 err=8` 且进程 exit 1（`A3_FINDINGS_20261206.md:24-29`：循环 `while (got < maxbytes)` 最后一次 `recv` 整块过冲 ⇒ `got==maxbytes` 不可达）。⇒ **判据用每条 `MULTI_CONN` 的 `status==0 && mism==0 && 0<=got-want<65536`**，不能要求 `ok==conns` 或 `SINK_RC==0`。
2. `A3_FINDINGS:20-22`：`MULTI_SUM status` / `got<1000` 对**内容失配（`mism>0` 但 `status=0`）**是盲的；`A13_CLIMB_20261219/sink_8x2920.log` 里 7 条连接 `status=0` 却 `mism` 百万级 —— 必须逐行检查 `mism==0`。
3. `a13_climb_8_0x63.sh`、`a13_climb_2_0x63.sh`（及同族 0x64–0x69 脚本）：末尾是 `grep/cat/ls/echo`，**无论失配、停滞、爬行，脚本退出码都可以是 0**；且只 `grep` 打印，没有自动判 PASS/FAIL。⇒ 外层必须由 `kimi_a13_verdict.py` 读文件判退出码。
4. `climb.txt` 盲区：`a13_climb.py` 只对 `pl>0` 且被捕获到的板→端数据段建 `nseg` 记录——**一条完全零字节/未发出有效载荷的连接在 `climb.txt` 里根本没有行**！如果只查“已有行 `max_exc<=2920`”，零字节连接会静默逃过爬行检查。⇒ `board-a13` 强制 `climb` 行数 == `--conns` 且端口集合 == `MULTI_CONN` 的 `lport` 集合。
5. `tcpdump` 丢包盲区：`a13_climb.py` 的 `right = ack + win` 来自**最后捕获到的对端 ACK**；若 `tcpdump` 内核丢包漏了一个窗口更新 ACK，`right` 偏旧 → `exc` 虚高 → **假爬行报警**；漏板数据段也可能漏看异常。⇒ `tcpdump dropped>0` 一律判 `INVALID`（不判 DUT FAIL）。
6. `a3_test_0x63.sh`：脚本内 `a3verdict.py` 返回码进了 `FAILS`，但脚本末尾两行是 `[ "$FAILS" -eq 0 ] && echo ...` 和 `[ "$WFAILS" -eq 0 ] && echo ...` —— **当 attempts 失败而最后一次 `WFAILS==0` 时，最后一行条件为真，整个脚本 exit 0**！⇒ 外层必须解析 `ATTEMPTS` 汇总/verdict 文件，或重封装为显式 `[ "$FAILS" -eq 0 ] && [ "$WFAILS" -eq 0 ]` 退出码门（新包装脚本里做，不改旧文件）。
7. `tb/tb_a13_crawl.v:21,37,28`：
   - `Verdict is printed ... read them by eye`（无自动判）；
   - `NCONN=4`、`INIT_EXC=3` 是 **`localparam`**（外部 `-generic_top` 也改不了 `localparam`），所以默认激励**永远带着人为注入的 3 MSS 初值空洞、只测 4 连接**；
   - `closed` 计数（`u_dw >= u_cap`）包含 `dw=0, cap=0`（在飞为 0、对端窗为 0 时的 RTO/重传触发），而原设计件 G1 期望写 `closed=0`——修后实测每槽 `closed=3` 全是 `dw=0 cap=0`（`g1_crawl15_fixed.log` 前 12 行 `CLOSED-START` 可见），并非 stale 归属漏放；
   - 原 TB `m_axis_tready` 恒 1、`PERSIST_EN=0`（产品 wrapper 是 `.PERSIST_EN(1'b1)`，`wrapper_p4.v:3142`）、源严格轮流 `src_rr`、`RTO_LIM=16`（≈4096 拍 ≈26 µs）与板产品 `RTO_LIM=12207`（≈20 ms，`tcp_tx_frame.v:263`）差 ~750 倍、且无逐连接活性判据。⇒ 新研究用 `tb_a13_param.v`（§8 给参数与实测矩阵），**原 TB 文件不改动**，避免与开发组正在用的门冲突；后续正式收编新 TB 进 `gates/` 由开发组在授权轮做。
8. `tb_a13_param.v` 本身在本轮研究中也迭代了工具链细节（记录以防复跑混乱）：① Vivado 2025.2 Windows 启动器对命令行 `-d NAME=VAL` 会把 `=` 后值拆成独立文件参数（报 `Can not find file: 4`），**必须用 `-f opts.f` 文件内写 `-d NAME=VAL`**（已在最小用例实测验证，并记录在 `run_xsim_ab.py` docstring）；② 多 `always` 块同时在 `cyc==CY_MAX` 执行 `$finish` 会抢占其它块的 `$display`（首轮 `A13_PARAM_TXWR` 因此漏打，已改为独立 `cyc==CY_MAX+2` 才 `$finish`）；③ 首轮 `A13_MIN_PROG` 宏漏传导致 TB 内部默认 50k 与外部阈值不一致（已在正式干净重跑统一为 `8×RCVBUF = 23,360` 并双处同传）。前两轮未形成有效统一矩阵的日志分别留档在 `raw/xsim_attempt1_cli_invalid/`、`raw/xsim_attempt2_stopped_for_print/` 与 `raw/xsim_run1_macro_unwired/`，**正式引用只认 `raw/xsim/` 的干净重跑结果**。

---

### 4.4 Phase 0C：0x63 JTAG 工程实验预注册方案（待用户授权后执行；现在不烧）

> **⚠️ 后续新机理扩展提示（已按 §8.7 实测修订）**：本节 §4.4 的机器判据表（`board-a13` v2）、tcpdump 丢包判 INVALID、互斥锁、QSPI 零写与回退 `0x5C` 纪律**全部继续作为所有板级方案的强制基线**。但鉴于 §8.6–§8.7 已证明 `snd_una`/`snd_wnd` 窗口对撕裂是与 `win_id` 归属**相互独立、且在慢 RTO burst 下必须两修叠加才全过**的机制，**单独烧 `0x63` 只能验证 `FIX_O0`（0x63 单元等价逻辑）的已知部分效果，无法区分“W1 未上的预期残余”与“第三机制”**。更新后的首选板级路线见 **§8.8**（首选方案 M：新建 1 件与 `0x63` 同源码同策略、仅多 W1 的 `BOTH` 位流与 `0x63` 直接做单变量 A/B；备选方案 F：同策略 3 件新建位流补齐严格 2×2）。§4.4 下表仍可直接复用于每个被测位流。

> **实验身份声明**：0x63 是 `STA_FAMILY_FAIL` 的**工程实验位流**，本实验不赋予它产品资格；目的 = 检验 A13-FIX-WINID 在真实板级 8×2920 上的效果、测残余形态、做在器件规格内的压力观察。全部 JTAG 1 MHz 易失，**QSPI 零写**。

#### 0C-0 进入前置硬条件（缺一项 REFUSE，不凑合开跑）

1. **用户明确授权烧板 0x63**（并知道失败回退到 0x5C 也属于本次授权动作）。
2. **双端互斥锁 + 跨会话确认**：
   - 本机原子 `mkdir .board_lock_p11`（失败即说明有人持锁，禁止强进），锁内写会话名/PID/时间戳/用途；对端 `/tmp/p11_board_bench.lock` 同理。
   - 用可用通信渠道（如 bridge 或开发组队列）询问是否有其他会话正在或即将用板/构建；确认无其它 `vivado`（除只读分析外最好都停）/仿真/压测进程。锁持有期间禁止其它会话烧板。
   - 若发现锁文件存在：核持锁 PID 与心跳；只有确认持锁进程已死且经用户同意后，才删陈旧锁并记录。
3. **现场状态核查（烧前保存到 raw）**：对端 `192.168.0.38` 在线、`hw_server` active、`02:00.0` PCIe 链路与 BAR、`/dev/xdma0_user`、当前 BID（`reg_rw` 读 `0x04`）、`nsa/nsb` netns 地址、双 carrier=1、`/tmp/p7b_biz/` 二进制 md5（记录 `p7b_tcp_sink_multi` md5，与已知良好值对账）、`p7b_snap.sh` 存在、对端 `a13_climb.py` sha256 与仓内 `_proj_10g/notes/p11_a1a4_20261206/a13_climb.py` 一致（不一致先记录差异原因，换用已核对 sha 的本轮上传副本到本轮私有目录执行，不直接覆盖公共 `/tmp/p7b_biz`）。
4. **位流与回退双锚点**：烧前本地 `sha256sum` 复核 `wrapper_p4_0x63.bit` = `6f17a7d8c012…` 与 `wrapper_p4_0x5C.bit` = `11e94eabd33f…`；确认两份 `.bit` 均 15,431,261 B；`bash -n burn_0x63_board.sh burn_0x5C_board.sh` 语法检查通过。两份烧录脚本内部均用共享 `tcpreg_program_stdout.txt`（`burn_0x63_board.sh:46-50`）——**靠互斥锁保证同一时刻只有一份烧录脚本在跑**，且每次脚本结束后**立即**把该共享 stdout 拷贝进本轮独立 `raw/burn_step_<k>.log` 再核对 mtime/路径/`TCPREG_PROG_DONE`。
5. **判据脚本部署**：`kimi_a13_verdict.py` 与 `a13_climb.py` 放到对端本轮私有目录（如 `/home/a/p11_bench/kimi_step1_0x63/`），记录 sha256；在台上先用历史已知好/坏日志各跑一遍判据自检（或对合成样例跑 `--self-test`），确认对端 `python3` 版本兼容（脚本只用 Python 3.6+ 标准库）。

#### 0C-1 预注册机器判据（冻结；跑后不得改数凑 PASS）

每轮产物在 peer 独立目录生成，拉回或本地保存 `sink.log`、`a.pcap`（或 peer 保存 + sha256 + 本地拉 climb/tcpdump/摘要）、`climb.txt`、`tcpdump.log`、板侧 `p7b_snap` 快照。判据执行 `kimi_a13_verdict.py board-a13`，判据明细：

| 类别 | PASS 必须全部满足 | 否则归类 |
|---|---|---|
| 抓包有效性 | `tcpdump` 有 `packets captured` >0 且 `0 packets dropped by kernel` | 不满足 → **INVALID（exit 2）** |
| sink 基本完整性 | 有 `MULTI_SUM`；`MULTI_CONN` 行数恰为 N，id 集合恰为 `0..N-1` 且无重复；`MULTI_SUM` 的 `conns==N`（若有该字段） | 不满足 → **FAIL（exit 1）**（连接缺失/零字节或 sink 异常） |
| 内容逐字节正确 | 每条 `MULTI_CONN`：`mism==0`，且 `MULTI_SUM mism==0` | 不满足 → **FAIL** |
| 流量完成与活性 | 每条 `MULTI_CONN`：`status==0 && err==0 && want==5000000 && 0 <= got-want < 65536`；`MULTI_SUM stall==0 && eof_short==0` | 不满足 → **FAIL** |
| 非爬行（本 `rcvbuf=2920` 臂专用） | `climb.txt` 连接行数恰为 N；每行 `segs>0`；每行 **`max_exc <= 2920`**；`climb` 的 `A->B` 中 `B` 集合 == `MULTI_CONN` 的 `lport` 集合 | 不满足 → **FAIL**（`climb` 少行/端口不符按 FAIL 抓“零数据隐形连接”） |
| 明确不作判据的假牙 | `MULTI_SUM ok`（正常跑恒 0）、`MULTI_SUM err`（正常跑恒 N）、sink 进程 `exit`（正常跑为 1）、包装 `.sh` 的退出码 | 忽略这些假字段，只看上面各项 |
| 板侧观测与快照规则 | 每次烧录后身份门：BID 精确匹配、`NW=98`、`UNIMPL=0x1B8`、全窗口 `0xffffffff` 计数 `WINDOW_SCAN_NFF=0`、双 BAR、`0x08` 释放后回读 0、双 carrier=1。流量前后读 `W97`（要求 `W97[2]==0`（event CDC drop sticky）、`W97[3]==0`（close drop）作为 epoch/配置前置证人，若非 0 判 FAIL/记录） | 身份/BID/NW/UNIMPL/NFF 不符 → 立即停止实验并进入恢复/回退流程（不继续跑流量） |

- `max_exc <= 2920` 的依据与边界：同轮未爬行槽实测 `max_exc=2920`（`n_newmax=4`），爬行槽 `143,080–188,340`（`climb.txt_8x2920.txt`）；2920 = 2×1460 正好是该 `rcvbuf=2920` 窗下未爬行连接上限。若某轮 `max_exc` 在 `(0, 2920]` 且无 `mism` 且全连接完成，算 PASS，同时记录 `max(max_exc)` 分布作趋势观察。**其它 `rcvbuf`（如 16KB/48KB）臂不得套用 2920**，其越窗判据要按该臂 BDP/窗帽另立预注册阈值（或主用 `mism==0` + 无重复 `+MSS` 阶梯）。
- **粘滞判 FAIL 原则**：矩阵中任何一轮判 `FAIL`（exit 1），立即冻结该轮全部原始证据（pcap、日志、前后快照），整个实验阶段记 `FAIL`；**不因后续轮次又跑通而冲销**（防“多跑几轮总有一轮绿”）。`INVALID` 轮次记录原因并整轮重测，累计 INVALID 次数写进报告；同一测试点连续 2 次 INVALID 或总 INVALID >5 次 → 停止实验、回退 0x5C、报台架故障。

#### 0C-2 执行矩阵（预注册样本量与统计口径）

| 阶段 | 板位流/状态 | 激励与轮次 | 判据与产出 | 通过含义与局限 |
|---|---|---|---|---|
| **E0 台架自检 / 基线参考** | 先核当前板 BID；若当前是 0x5C，直接在 0x5C 跑；若不是 0x5C，先在锁内烧 0x5C（走完整回退核验） | `8×2920×5MB`（同 `a13_climb_8` 参数）×3 轮 | 判据链路与采包链路必须能正常工作（E0 允许出现 A13 FAIL——那恰证明台架能抓到病；若 E0 全是 INVALID 则说明采集/工具链坏，**禁止进入 0x63 测试**） | 给同台架 0x5C 对照参考；0x5C 短窗 0 命中不排除其潜在病（A13 有状态依赖），如实记录 |
| **E1 新鲜 JTAG 状态臂** | **5 次独立 JTAG 烧录 0x63**（每次完整烧录 → PCIe remove/rescan → 身份/NFF/carrier 门），每次记录实际 BID/sha 与烧录日志 sha | 每次烧录后连续跑：`2×2920×5MB` ×3 轮（参数同 `a13_climb_2`：`stall-n=2`）→ `8×2920×5MB` ×10 轮（参数同 `a13_climb_8`：`stall-n=3`）。**登记两脚本 `--stall-n` 不同（2 vs 3）这一历史差异** | 5×3=15 轮 2 连（30 条连接）、5×10=50 轮 8 连（**400 条 8 连连接样本**）逐轮判 PASS/FAIL/INVALID；汇总 `max_exc` 最大值/分位、逐轮 wall 与 `mism` | 测的是**该固定位流跨上电/复位/PCIe 重枚举/槽初始状态的相位方差**，不是多布局方差。若 50 轮 8 连全 PASS：按 rule-of-three，95% 置信下“每轮事件率上界 ≈ 3/50 = 6%”（**不许写“已根除”**）；若 0 失败还想证事件率 <1%，需 8 连 ≥300 轮零失败（见 E1-ext） |
| **E1-ext 残余率压低臂（可选，建议做）** | 沿用 E1 中某一次健康的 0x63 JTAG 状态（或重新烧一次，固定状态写明） | 追加 `8×2920×5MB` 至累计 **≥600 轮 8 连 0 FAIL**（400→600 轮视 E1 实测耗时决定预算：单轮墙钟含抓包/脚本开销实测后登记，超预算则停在实测轮数并如实写 rule-of-three 上界 `3/N`） | 每轮 `board-a13` 判据；若出现任何 FAIL，记录失败轮号与形态后**不必机械跑满**（已证残余非零，转根因分支） | 若 600 轮全 PASS：95% 置信每轮失败率上界 **<0.5%**（`3/600`），比“50 轮全绿”强得多 |
| **E2 跨会话长稳累积臂** | 固定同一 0x63 JTAG 状态**不重烧**（专门抓跨会话残留/槽复用/配额泄漏累积） | 连续 `8×2920×5MB` **100 轮**（800 条连接）；每 10 轮做一次完整快照与 W97 检查 | 同判据 + `W97[2]/[3]` 恒 0 + 连接槽状态释放（快照可读的 estab/state 字轮间回到基线） | 抓“单轮干净但多轮换流后劣化”的状态依赖家族（含 §0-83/A3 邻近机制） |
| **E3 无伤害回归**（E1/E2 全 PASS 后才进入） | 同一 0x63 | ① A3 串行 `6 连×50MB, DLY=0` ×3（`a3_test_0x63` 激励 + 外核解析，不信其尾行 exit 0）；② soak `8×12 GiB` ×1；③ 既有 ARM A/B/B2/T/C 与 c→d（若 peer 工具在位，先记录 md5 与脚本版本） | ① `status==0 && mism==0`、每会话首数据段 `seq=ISS+1` 起头 `7f0b02e5`、session 数==6、W97[2]/[3]==0；② soak 用 `MULTI_CONN` v2 + `MULTI_SUM mism=0` | 证明 A13 修复没有把门关死或破坏 epoch/换流逻辑；具体未跑到的既有项显式标【未测】 |
| **E4 物理/环境压力扩展（在器件规格内）**（E3 全 PASS 或用户指定执行） | 同一 0x63（或按用户裁定） | **E4a di/dt 并发突发**：大流量下行突发 + PCIe C2H 连续读取 + 周期 link/流量阶跃与 `8×2920` 交替 ×若干轮；**E4b 热应力**：先核实当前镜像可用的温度读出途径（查现有 SYSMONE/XADC 映射或板载监控，未核实前**不指定猜测寄存器地址**；无读出则用外部测温/环境记录），在安全结温上限内（按 `ds922` 该 `-1-e` 器件规格留 ≥10°C 安全边）调整散热条件做对照长流 | `mism=0`、无失锁（PCS `block_lock`/LOS 事件异常）、PCIe `LnkSta` 无降速/AER 新增错误、sink 无 stall；记录环境/结温（若可读）与电压轨（若可读） | 检验超静态模型的板级瞬态/温度敏感性；**绝不超频、绝不超手册调压、绝不逼近器件极限温度** |

#### 0C-3 实验中止与回退（强制收尾动作，无论 PASS/FAIL/超时/中断）

1. 中止条件：出现 ① 位流身份/BID 错、NFF≠0、carrier 掉且重协商无效；② `board-a13` FAIL 达到预注册停样条件；③ PCIe/XDMA 连续恢复失败；④ 温度/链路异常超出安全线。
2. 立即停流量：杀本轮启动的 sink/tcpdump（只杀本轮记录的 PID/目录，不动他人进程）、确认无残留进程占用 `8080` 端口。
3. **回退 0x5C**：在互斥锁内执行 `burn_0x5C_board.sh`，核验 DONE=HIGH、BID=`0x5C`、NW=98、UNIMPL=`0x1B8`、NFF=0、双 carrier=1、`0x08=0`、QSPI 未写。若 PCIe 恢复失败按脚本根端口 remove+rescan 流程处理并保存 dmesg。
4. **报告与 Tier A 同步**：所有本轮证据收进本地新建目录 `_proj_10g/notes/p11_a1a4_20261206/board_exp_0x63_<时间戳>/`（含 `SHA256SUMS.txt`、机器 verdict 原文、PASS/FAIL/INVALID 计数、rule-of-three 置信上界、未做项清单）。只要板上位流曾与实验前不同（哪怕最后已回 0x5C），也记录切换链（如 `0x5C → 0x63(实验) → 0x5C`）与结束时刻板态；若用户裁定**保留非 0x5C 在板**，立即按“几何没变也要报位流切换”刷新 Tier A 位流档（若本轮内跑过用户明确授权的人读文档同步请求，则只改用户指定文件，其它人读文档留给对应负责方）。
5. 释放互斥锁（删除锁内本进程标记文件后 `rmdir`），并向用户报告“可继续 Phase 1”或“先解残余根因”的建议。

#### 0C-4 若 0x63 仍失败的根因分支树（先定位，不直接跳到“重写 HLS”）

按实测失败形态分流（pcap + sink + 快照联合分类）：

- **形态 A：仍有 `+1460` 阶梯爬行 / `max_exc` 超 2920，但无大面积 `mism`** → 查 OVL 支其它绕过归属的窗口/发送入口：`tcp_tx_frame.v` 里 `ds_guard` 用未带归属的 `wnd_open`（`:40-41` 设计自留，虽逻辑上只影响 `probe_sel` 让路，但需核 `PERSIST_EN=1` 下探询段本身是否会被对端算作有效新数据或引发非预期重传）；核 `win_open` 在 TCB 写后仍有 1 拍陈旧窗（设计自留“合法 ≤1 帧越窗”在 `RING_CAP=0x8000`（32KB）与 64KB 物理环边界之间还有多少余量——**注意 0x5C/0x63 的 `WIN_CAP_5` 是 `0x8000`=32,768 B**，而 `tcb.v:155-160` 注释有旧 `0xF000` 时代残留文字；`WIN_CAP=32KB` 与物理 64KB ring 的别名余量计算要按现役 32KB 重算）。在 xsim 用 `tb_a13_param` 增大 `CY_MAX`/换 seed 复现并抓首个 `hole` 前 50 拍内部 `rb_id`/`win_id_d`/`start_id` 波形。
- **形态 B：无 `max_exc` 超帽，但有单连接零字节/短字节（`got` 停在低位或 `climb` 缺连接）** → 这是活性/流控/槽状态问题而非窗口误开：
  - 优先查 §8 新 TB 在随机突发+反压臂已经观察到的“非 seq 空洞型吞吐塌缩/停滞”信号（§8 给诊断定位结果），对照板上失败连接的 pcap 看它卡在哪：对端没收到数据（板 TX 没发）vs 板发了坏帧/CRC 错被丢 vs 对端发了 ACK 但板 `snd_una` 没推进（`tcp_rx` 更新链）vs HLS `state` 未 ESTAB/被清（查 `add_run`/state 写历史）。
  - 核 `slow_cfg_adp` 之后的状态写（R1 slot_dead、R3 pending/epoch、FIN/RST seq 校验、app `frm_wait` 换流恢复）与 HLS 事件下发延迟。
- **形态 C：内容 `mism>0`（含 `first=0` 整条流相位错）或百字节级尾部失配** → 归 A3/epoch/换流/persist 残留家族（参考 `A3_FINDINGS_20261206.md`），与 A13 窗口归属分开判；保存 `first` 偏移与 pcap 原始 24B 匹配窗口，**不混进 A13 窗口判据下结论**。
- **形态 D：E4 压力下才出现误码/CRC/链路掉/偶发错，而常温稳态流量全 PASS** → 转物理余量/电源/热/约束盲区分支：结合 §3 的 W20/W21（注意 W20/W21 本身跨域采样不可作精确判据）、`TIMING-7`、时钟分组、复位树与板供电/温度测量联合定位，**不要直接归因 HLS 代码**。

---

## 5. Phase 1：按产品剖面精简与参数化（不改协议快路径核心语义的一轮先收面积与结构复杂度）

### 5.1 为什么 Phase 1 先做“剖面精简 + 一致参数化”

- 用户的产品定位是“**设计/功能基准仓**”，下游产品只用其中一部分功能（用户 2026-12-06 明确的四种形态）。当前 C4 是一个位流背了**两套完整 TCP 栈 + HLS 慢栈 + 共享池/共享重传 + 8 个演示 app + 镜像/DMA/调试/UART**（LUT 146,472 / FF 108,907），迫使每个产品都背其它子系统的布局、扇出和时序债。
- 0x63 的面积和拥塞证据显示：setup 关键锥集中在 `u_tcp_tx`/`u_tcp_tx2` 与 `u_tcb`/`u_tcb2` 之间，拥塞热点贡献主要是 `u_tcb(50%)+u_tcp_tx(27%)+u_app_ctrl(13%)`。精简掉产品不需要的第二套栈、无效写者、演示 app/调试逻辑与冗余连接槽，**直接削减竞争同一物理区域的逻辑、控制集与网线扇出**，比在全功能位流上继续抽策略或重写无关 HLS 更有效、更贴近产品真实需求。

### 5.2 0x63 实测面积基线与“哪些是大头”

来源：0x63 routed DCP `report_utilization -hierarchical`（分层表逐行读数；全顶层合计 LUT 146,472、Logic LUT 130,669、LUTRAM 15,760、FF 108,907、RAMB36 82、RAMB18 54、**URAM 17**、DSP 4）。注意 Vivado 分层 `Total LUTs` 在跨边界合并后有少量重复/归属差，表中数字用于**识别各实例量级与裁剪方向**，不保证手工相加严格等于顶层。

| 实例 | 模块 | LUT | FF | 其它存储/资源 | 功能属性与裁剪提示（详下） |
|---|---|---:|---:|---|---|
| `u_hls` | `udp_echo`（HLS 慢栈） | **32,060** | 24,714 | 11 RAMB36 + 54 RAMB18、4 DSP | 慢握手/ARP/ICMP/TCP 控制；不在 setup 关键链（宿端点 <0.5ns=0）；面积最大，是否软核化放独立 A/B |
| `u_app` | `app_multi8_cdc`（含 8×`app_pattern`） | **15,471** | 6,486 | — | 演示图案源/校验器；产品换真实业务 app 时整体替换，非协议栈必需 |
| `u_pcie_xdma` | `xdma_0` | 12,179 | 16,776 | 36 RAMB36 | PCIe 通道本身必需（形态 4 若真无 host PCIe 才可裁，但形态 4 独立 TCP server 也要数据出口，按需求定） |
| `u_tcp_tx` | `tcp_tx_frame` | 10,190 | 4,966 | — | 栈 0 发送器（含重传/控制/扫描，关键路径宿主） |
| `u_tcp_tx2` | `tcp_tx_frame` | 7,375 | 4,111 | — | 栈 1 发送器（非 `P11_DUAL` 配置本就不例化） |
| `u_tcp_echo` | `tcp_echo`（RX frame_fifo/占用/缓冲） | 7,129 | 648（LUTRAM 3,344） | **32 RAMB36** | **不是纯测试件**：RX 载荷缓冲与流控占用源，禁止按名删（§5.3） |
| `u_tcp_echo2` | `tcp_echo` | 5,171 | 474（LUTRAM 3,088） | — | 口 1 RX 缓冲（C4 每口 `D=16384` = 128KB，`wrapper_p4.v:2741-2745`） |
| `u_app_ctrl` / `u_app_ctrl2` | `app_ctrl` | 3,825 / 3,667 | 3,416 / 3,216 | — | TCP 流控闭环/窗口信用/事件/超时/orphan/FIN·RST 控制（非纯图案件，裁剪须接管其职责） |
| `u_tcp_rx` / `u_tcp_rx2` | `tcp_rx` | 3,548 / 667 | 915 / 502 | — | TCP 接收解析器（两套不对称优化后大小） |
| `u_dbg_line` | `dbg_line_tx` | 3,407 | 957 | — | UART 调试行输出；profile 裁观测输出链时可裁/简化，但须处理其读取的 echo 边存读口与快照引用（tie 常量） |
| `u_pcs` | `pcs64` | 3,357 | 4,914 | — | PCS IP（GT/PCS 前端，数据面必需） |
| `u_retx_pool` | `retx_pool_shared`（8×`retx_ram`） | 2,214 | 1,652 | **URAM 16**（不是 BRAM18） | C4 共享 8 槽重传环；非 C4 走内部 retx 不例化本模块 |
| `u_tcb` / `u_tcb2` | `tcb`（N=16 写死未传参） | 2,103 / 2,163 | 2,209 / 2,177 | — | TCB 触发器阵列 + 组合/注册读 mux + CE 译码（时序墙所在） |
| `u_mac_tx` / `u_mac_tx_ch0` | `mac_tx_10g` | 1,942 / 1,975 | 499 / 273 | — | MAC TX（各自时钟域；W20/W21 在 `u_mac_tx`） |
| `u_mac_rx` / `u_mac_rx_ch0` | `mac_rx_10g` | 1,524 / 1,606 | 714 / 410 | — | MAC RX |
| `u_cam` / `u_cam2` | `tcp_cam`（N=16） | 1,093 / 1,099 | 2,304 / 2,304 | — | 4 元组并行 CAM（16 项，配置合同只用 0..7） |
| `u_win_pool` | `win_pool_mgr` | 1,121 | 585 | — | C4 共享配额管理器（非 C4 不例化） |
| `u_app_udp` / `u_app_udp2` | `app_udp_pattern` | 1,676 / 1,184 | 753 / 321 | — | UDP 演示 app |
| `u_mir` + `u_mir_buf` + `u_mir_axis` | 载荷镜像 → PCIe C2H | 1,271 + 133 + 119 | — | 1 URAM | **观测/有损镜像链**（详见 §5.4 与形态 1 的无损 PCIe 需求区分） |
| `u_snap_*` 系列（6 个 `snap_cdc` + `snap_seq`） | 相干快照 CDC | 各 5–10 LUT | 合计约 **6,876 FF** | — | 单实例 LUT 很小，但保持阵列 FF 多、采样线网多；建议保留 NW 而精简被采样内部逻辑（§5.5） |

补充两个直接可核的面积事实：
- `u_app` 内 8 个 `app_pattern` 子实例各约 1.6–2.1k LUT（`1,625 / 2,126 / 1,625 / 1,898 / 1,637 / 1,638 / 1,914 / 1,628`），合计约 14.1k LUT——**这是测试激励/校验器，不是协议栈**。
- TCB `u_tcb` 实例化**没有传 `.N`**（`wrapper_p4.v:2850,3455`），用默认 `N=16`（`tcb.v:9`）；而配置链 `slow_cfg_demux` 硬丢 `slot>=8`（`slow_cfg_demux.v:141-145`）⇒ **槽 8..15 永远无法通过 cfg 配成有效连接，却被扫描、读 mux、写地址译码、CAM 比较器一起综合进硬件**（16 项 CAM 也是 `N=16` 未传参，`wrapper_p4.v:2826,3503`）。全链路实际合同是 **0..7（每口/全局映射依 C 配置）**，硬件却在跑 0..15 的槽位宽度——这是白捡的精简空间，但必须按 §5.6 把整条 16 槽链一起改对。

### 5.3 三条“禁止按名字删模块”红线（本轮源码亲核）

1. **禁止直接删 `tcp_echo`（`u_tcp_echo`/`u_tcp_echo2`）**：名字和头部注释写“echo（测试件）”，但在当前 `APP_MODE` 拓扑里它是：
   - `tcp_rx` 之后的 **RX 帧缓冲（`frame_fifo`，C4 每口 128KB）**；
   - **每连接占用读口**（`i_occ_rd_id`/`o_occ_rd` 给 `app_ctrl` 信用池与 `win_pool_mgr` 占用输入，`wrapper_p4.v:2778-2780,4105`）；
   - 其输出 `eco2_*` 直接送 `u_app` RX 口（`:1864-1869`），并别名成 `app_rx_*` 供 `u_mir` 采样到 PCIe C2H（`:1624-1636,6002-6005`）；
   - 而 `tcp_tx_frame` 的载荷源 `txin_*` 来自 `u_app` 经 `u_app_pipe`（`:1645-1658,1999-2009`）。
   ⇒ 如果产品形态只需要“TCP 收载荷 → 板内处理 → PCIe 给 PC”（不回显、不走 `app_pattern`），正确做法是**用面向产品的 RX 载荷缓冲/队列模块替换 `tcp_echo` 的位置**，保持：帧边界/坏帧回卷或丢弃语义、按连接占用字节计数与信用窗闭环（或明确改为静态大窗 + 硬件流控无超额承诺的新模型，并重写 `app_ctrl`/`tcp_rx` 的 `rcv_wnd` 契约）、向 PCIe 的有序输出与真实反压。**绝不能在删掉它的同时让 `app_ctrl` 继续按旧信用池公式算 `occ`**。
2. **禁止裸删 `app_ctrl` 或把它当图案测试件**：它承担事件 FIFO、TCB 轮扫、窗口信用/通告窗调整（`fc` 写 `rcv_wnd`）、FIN/关闭超时（`state=0` 与 RST）、orphan 回收（`app_ctrl.v:3-10,66-85`）。
   - 当 profile **保留 FPGA 内 TCP** 时：`app_ctrl` 或其等价职责模块必须存在；即使新控制设计把慢超时交给软核，窗口信用/占用闭环要么保留在硬件要么有严格协议保证，不能让 `rcv_wnd` 无人更新导致对端按旧大窗猛灌冲爆 FIFO。
   - 当 profile **把 TCP 整体裁掉（纯 UDP 或 TCP 全部交 host 栈）** 时：`app_ctrl` 连同 `tcp_rx`/`tcp_tx_frame`/`tcb`/`tcp_cam`/`tcp_echo` 一起裁，并同步清理 `win_pool_mgr`/`retx_pool_shared`/`slow_cfg_*`/`u_hls` 的相互依赖与快照输入 tie-off（全部显式常量占位，参照 wrapper 现有 `else` 常量表哲学）。
3. **可以安全替换的是“业务 app 消费者/发生器接口”**：`app_pattern`/`app_multi8`/`app_udp_pattern` 是演示 app。在新核里把“连接事件 + 可发信用/窗口 + TX/RX 字节流”定义成清晰的 app 接口契约，profile 通过**例化不同子模块**接入产品逻辑或测试图案（基准回归仍可用 `app_pattern` 做差分测试，但建议测试 app 移到独立 profile 的验证顶层或编译宏只包 wrapper 实例选择，不进 `rtl/tcp_*` 核心文件）。

### 5.4 现有 C1–C4 骨架的真实能力与 PCIe C2H 能力边界（避免高估现成资产）

1. **C1–C4 宏定义与 HLS 配对**（`build_p7b_ku5p.tcl:46-62`、`p11_build_cfg.tcl:76-83`）：
   - C1：`P11_CFG_C1`（无 `SFP2_MODE_A/B`、无 `DUAL_SFP_A`、无 `P11_DUAL`），默认 HLS 变体 `c1`（`0x2A` 单 IP 归档，**`MAX_TCP_CONN=3`**，无 `i_tcp_adv_wnd`）；
   - C2：`P11_CFG_C2 + SFP2_MODE_B`，默认 HLS 变体也是 `c1`；
   - C3：`P11_CFG_C3 + SFP2_MODE_A + DUAL_SFP_A`（无 `P11_DUAL`），默认 HLS `p2_dual_max3`；
   - C4：再加 `P11_DUAL`，默认 HLS `p3_dual_max8`（现行 0x5C/0x63 均显式指定 `P11_HLS_VARIANT=p11fix_fin_r1_r3b2`）。
   - **`P11_APP8` / `P11_APP8_OCC` / `P11_APP8_CDC` 都被构建脚本硬性限制只能在 C4 使用**（`build_p7b_ku5p.tcl:76-80,101-105,124-129`）。⇒ 新 profile 若要“单栈 + 每连接 OCC 信用记账”，有两种选择：① 沿用 C4 宏开双栈再裁第二栈（破坏 C4 语义，**不推荐**，违背防分叉原则）；② 在 profile 构建配置里**新增 profile 宏（如 `P_PROFILE_*`）允许单栈实例化 `app_multi8_cdc` 或产品等效多连接流控模块**，或解耦 `OCC`/`APP8` 与 `P11_DUAL` 的绑定并把硬门改成“profile 合同配对检查”（后者更干净，但要改 `wrapper_p4.v` 相关 `ifdef` 结构与 `p11_build_cfg.tcl` 检查——属授权改码工作，放进隔离新核/新分支做，不在本仓主树直接改）。
2. **C2 不是现成的“第二口镜像”**：如 §前核实，`SFP2_MODE_B` 在 `wrapper_p4.v` 中只有互斥硬门、`SFP2_MODE_B_SEL` 参数位与 `W78[31]` 模式位（`:5824`），**没有第二口镜像转发数据通路**；非 `DUAL_SFP_A` 时 `u_mac_tx_ch0` 在 `ifdef DUAL_SFP_A` 下不例化（`:4824`），`u_pcs` 虽有 ch1 GT 引脚，但其 TX MI 数据/控制源在 C2 下并非镜像转发流。P3 总设计 `README_FOR_TL.md:76,129` 明确写了“**不做乙·镜像转发（C2 deferred）**”。⇒ 形态 1 的第二口镜像**要作为新建模块/支路列入计划与工作量**。
3. **PCIe C2H 现状是“观测镜像链”，不是天然无损业务 DMA**：当前到 XDMA `s_axis_c2h` 的链路是 `u_mir`（`app_rx_mirror`，对源 snoop 只读采样，`mir_s_tready` 只读不驱动源，`wrapper_p4.v:6002-6015`）→ `u_mir_buf`（32KB URAM，`mir_uram_fifo`）→ `u_mir_axis`（16B/拍成形）→ XDMA C2H（`:6041-6106`）。源满时通过不拉 `dma_req` 让镜像 FIFO 涨满、丢字节记在 `W70`（`drop_bytes`）——**设计上就允许在 host 读取不及时丢镜像字节**。且 `MIR_CTRL` 默认 `en=0/cap_en=0`、源选择 `mir_src_sel` 默认 0（UDP），要主机写寄存器开启并选 TCP 源（`mir_ctrl[2]=1`）。
   ⇒ 若产品形态 1/3 要求**业务载荷可靠送到 PC 软件**（丢包不可接受或必须可计数重传），新 profile 必须提供**正式业务数据通道**（从 RX 缓冲/处理器带真实 `tready` 反压进入 C2H 流或 XDMA MM/H2C-C2H DMA 描述符通道，配足够深度缓冲并回馈 TCP 接收窗口或 UDP 显式丢包计数）；不能直接把 `W70` 观测镜像链改名为“无损业务 DMA”。若产品允许“尽力投递 + host 侧序号检丢”，也要把最大可持续吞吐、允许丢包率与 `W70`/丢包计数判据写进 profile 合同。

### 5.5 四个产品形态（用户 2026-12-06 定义）的推荐剖面架构

| Profile（对应用户形态） | 保留的快路径与职责 | 裁掉/不例化的部分（在各自 profile 宏下由实例选择实现） | 控制/慢路径归属与关键设计点 | 时序墙预期与主要风险 |
|---|---|---|---|---|
| **F1-A：单口收 1 条 TCP 流 + 若干 UDP，板上选流处理后 PCIe 上 PC；另一 SFP 纯镜像** | 单口 10G RX MAC/CDC + `rx_classify`/`udp_split` + **精简 TCP RX 半栈**：`tcp_rx` 保留解析/`rcv_nxt`/校验，窗口通告按真实产品缓冲占用计算；**纯接收端不需要 `tcp_tx_frame` 的数据 ring 重传引擎**——只保留一个轻量 **ACK/控制帧发送器**（发纯 ACK、dup-ACK、窗口更新 ACK、必要 RST/FIN 应答；建连握手若由慢路径/软核完成，四元组/`rcv_nxt`/窗参下发到 RX 上下文）；UDP 目标流直接进产品处理器；输出经**独占的无损业务 C2H** 上 PC（**用户已锁定：不向业务源反压，在“从驱动出来之前”线速不丢包**，靠预投递大缓冲吸收停顿，合同见 §9.2 与专项文档 §2；现成有损 snoop 链 `u_mir` 不可充当） | 业务数据 `tcp_tx_frame` 全量发送器、`retx_pool_shared`、大 ring 重传 RAM、共享 `win_pool_mgr`（单口内部信用或小池即可）、第二套 TCP 栈 `u_tcp_tx2/u_tcb2/u_tcp_rx2/u_cam2/u_app_ctrl2`、`u_hls`（若握手也下软核/外部则省 3.2 万 LUT；若保留 HLS 做握手则走慢钟域/异步 cfg，见下）、8× 演示 `app_pattern`（换成产品 app）、`dbg_line_tx`（非产品 UART 需求时） | **最大红利**：纯接收 TCP 不用 `tcp_tx_frame` 后，造成灾难的 `tx_upd_wr` 深 CARRY8 写锥、ring 别名、重放/svc/scan 争 `rb_id` **整组消失**；TCP 窗口只需 `rcv_wnd`（由 `tcp_rx`/fc 写）与对端窗 `snd_wnd` 仅用于本地窗口记录，写者矩阵大幅收窄。第二口镜像为新建独立 L1/L2 tap→FIFO→TX MAC 支路（不进 TCP 栈）；**用户 2026-12-20 已锁定镜像出口 = 第二口 TX 外发**（源方向默认参数与整帧丢弃合同细化见 §9.3 及专项文档 §3） | **时序墙基本消失或大幅减轻**；主要剩余风险 = ① 新轻量 ACK 发生器与 `tcp_rx`/握手 seq 一致性（FIN/seq 校验、ACK 号边界）；② F1 业务 C2H 通道独占与缓冲深度核算（不反压上游业务/光口，靠预投递 host 内存大 ring + 片上弹性 FIFO 吸收停顿，保证驱动出来前不丢；绝不靠静默溢出丢字节，合同见专项文档 §2）；③ 第二口线速镜像缓冲跨钟与丢帧策略 |
| **F1-B / F2：单口与服务器 TCP，少数报文要快，控制消息和多数数据给 CPU（板上软核或 host）** | 极窄硬件 fast-path：少量明确规则命中的报文做快速接收直通/快速模板发送；快流上下文 1–4 槽（`NCONN` 小）；其余报文通过 **慢路径/软件通道**交给 CPU 协议栈 | 若软件栈接管大多数 TCP 控制/重传/乱序，**不要把 HLS 复杂慢栈塞进快路径时序域**；HLS 慢栈可裁或放到较低频独立钟域（见下）；通用 16 槽共享扫描/全连接 TCB 大 mux 裁成 `NCONN=2..4` | 推荐 **partial-offload（硬快路径过滤 + 软慢路径协议栈）**：硬件只加速用户指定的几类确定性报文（模板组帧 + 每流少量 seq/ack 状态），软件栈处理握手、重传、复杂控制。若复用现有 `tcp_tx_frame` 只做 2 槽裁剪，也必须先过 §6 写口/读口属主门；若新建极简 fast-path 模块，需写清与软件栈之间** seq/ACK 状态交接协议（谁拥有 seq 推进权、切换栅栏）**——这是 TOE partial offload 最容易出 bug 的地方 | 面积/锥规模大幅缩小；风险集中在**软硬状态交接竞态与同流报文乱序**（必须有明确 owner/epoch，不能硬件软件同时对同一连接自由发数据推进 `snd_nxt`） |
| **F3：只收 UDP，板上处理某类数据（解压/校对等）后交 CPU；零星 TCP 走 host 正常协议栈** | 单口 MAC/RX CDC + UDP 解析/过滤（`rx_classify` UDP 支 + `udp_split` 或专用流过滤器）+ 产品处理流水线（解压/校对等，IP 核或自研 RTL）+ 业务 PCIe C2H 到 CPU | **整套 FPGA TCP 快路径、TCB、CAM、`app_ctrl`、`tcp_echo`、共享池、`win_pool`、`retx`、TCP HLS 慢栈、`app_pattern` 全部不例化**（若零星 TCP 不在 FPGA 内处理，见右侧拓扑前提） | **关键前提待用户确认（§10 Q2）**：“零星 TCP 走 host 协议栈”是否意味着**外部服务器仍然连到同一个 SFP+ 物理口**？若是同一根光纤：host 协议栈看不到光口（光口在 FPGA 上），FPGA 必须把非目标 TCP/ARP/ICMP 流量**完整透传/封装转发给 host**（例如第二条 PCIe C2H 通道 + host 侧虚拟网卡/TUN 驱动，或转给板载/对端另一物理网口），同时把 host 发出的 TCP 包从 PCIe 送回 FPGA 光口发出（还要避免与板上 UDP 快路径争端口/ARP/MAC 冲突）；若零星 TCP 本来就走在 host 自己的另一张网卡上，则 FPGA 可**纯 UDP-only**，上述整块直接归零 | **若纯 UDP-only：TCB 时序墙完全归零**（连 TCB 都不存在），剩余时序由 UDP 流水线/解压模块与 PCIe/CDC 决定，极易做干净；若需同口 TCP 透传 host，则增加一条**普通 L2 转发管道**（对时序远比 TCP 状态机友好，主要是线速 FIFO/仲裁）；**同 SFP+ 的 FPGA 资源/时序开销定量与 H1/H2/H3 路线对比已完成（见 §9.4 与专项文档 §4：FPGA 增量仅约 3k–6k LUT、时序风险小，主要工作在 host 侧用户态 TAP 桥）** |
| **F4：脱离 host 独立 TCP server，轻量并发极速下发客户端**（注：FPGA 仍需配置管理/数据出口或本地自治，脱离 host 指运行期不依赖 PC 软件接管协议） | 完整 TX+RX TCP、每连接 retx 缓冲与 RTO/persist（TX 重传是 server 主功能，不能省重传逻辑本身）、`app_ctrl`/等效超时与流控、按产品并发数定 `NCONN`（如 8 或 16） | 按并发上限裁 TCB/CAM/retx 槽（如轻量并发 = 4/8 槽，不开 16 空闲槽）；裁第二口非业务逻辑（若 server 只用 1 口对外）、裁无关测试图案发生器（换成轻量产品响应生成器）；镜像/大 debug 输出按需 | 这是四形态里**最不能靠删半栈取巧**的形态：TX `snd_nxt`、重传 ring、窗口门 `win_open` 都是核心。因此 **F4 直接受益于 Phase 2 的写口与窗口属主重构**（包 A + 包 B）；若轻量数据窗较小，可按最大在飞收窄 retx ring 容量并同步缩地址宽与重算 `RING_CAP` 别名安全界（必须重证 `max_inflight + max_plen < ring_phys_size` 等安全不等式，不能沿用 `tcb.v:154-160` 过期注释的纸面公式） | 只有 F4 保留较重 TCB 写锥——故 F4 应排在 **Phase 2 包 A/B 完成之后**收口时序；不要试图在旧架构上把 F4 硬抽到高余量 |

补充 **HLS/慢路径搬出 `dp_clk`（`g_hw.clk_out0`）的取舍**（回应旧 guide L2 与“慢路径慢点无所谓”）：
- 现状 `u_hls.ap_clk = dp_clk`（`wrapper_p4.v:4219-4222`）。把 `u_hls` + 慢 cfg 链移到慢钟（如 MMCM 同 VCO=1250 MHz 分频得到 78.125/62.5 MHz，`clk_gen_p6b.v:20` VCO 参数实测在文档区间内）能减少 `g_hw.clk_out0` 域的寄存器/网线数量、降低布局拥塞，并缩短 `g_hw` 时钟树的非关键负载；但**`u_hls` 的 `cfg` 写 TCB 在现有共享单写口下已经不是主要 setup 族**（0x63 的 `<0.1 ns` 源里 `u_slow_cfg` 为 0 个前 15，而 92% 来自 TX 队列指针）——所以**慢路径搬钟是“减背景面积/拥塞 + 解耦配置域”的中期卫生措施，不是第一刀救 setup 的灵丹**。
- 若做搬钟：HLS `ap_clk` 换域后，`slow_rx_adp`（看门狗 `hls_rst_n`）、`slow_tx_adp`（HLS TX 回数据面）、cfg 8 词命令 FIFO 都要过异步 FIFO（`fifo_async`）或握手 CDC，复位必须各域同步释放；`slow_cfg_adp` 的 `cfg_gnt` 跨域不能直接组合回传。工作量和验证成本不小，建议在 Phase 1 的 profile 面积/拥塞仍高、或 F2/F4 需要把慢控制彻底隔离时再单独立项做（不放进第一刀）。

### 5.6 `NCONN` 参数化与“裁槽不改超时时间”红线（旧 guide“传参即可”的证伪）

旧 `KIMI_DP_TIMING_GUIDE_20261206.md:72-74` 写“`tcb.v` 已是参数化 N，wrapper 显式传参即可，改动小”——**错误且危险**。仓内 16 槽不是只在 `tcb` 参数里，它写死在端口位宽、内部数组、扫描回绕、位图掩码和**时间常数公式**里：

1. **端口与内部数组写死 16/4-bit**：
   - `tcb.v`：`N` 只改数组 `[0:N-1]`，但 `ra_id/rb_id/win_id/rc_id/upd_id` 全是 `[3:0]`（`:24,33,48,57,77`），`dbg_state_all` 固定 `[63:0]`（`:67`；generate `for dsi<N` 在 `N<16` 时只驱动 `[4N-1:0]`，**高 64−4N 位未驱动**）；数组下标若出现 `>=N` 的 4 位值会越界。
   - `tcp_cam.v:7`：`N=16` 参数存在，但 `cfg_addr/q_id/rd_id` 固定 4 位，CAM 比较器数量随 N 缩，读口 mux/地址高位要一起处理。
   - `app_ctrl.v`：端口 `app_tx_ready`、`fin_req`、`rst_req`、`fin_sent`、`rst_sent`、十余个 `dbg_*_mask` 全是 `[15:0]`（`:43,417-483`）；内部 `redge/winq/wu_mark/fc_wq/fin_to/st_pend/.../c_*` 全是 `[0:15]` 或 `[15:0]`（`:578-707`）；`scan_tick` 与扫描 id 4 位到 `4'd15` 一轮。
   - `tcp_tx_frame.v`：端口 `fin_req/rst_req [15:0]`（`:62-63` 等）、内部大量 `[0:15]`/`[15:0]` 状态（全文件 `16/4'd15` 相关匹配上百处，含窗口数据 16 位常量——所以不能盲目全局替换字面 16，必须按信号语义逐项改）；4 位 `scan_id` 回绕 `4'd15`。
   - 固定 8 槽的 C4 专用件：`slow_cfg_demux` 丢 `slot>=8`（`:141-145`）、`retx_pool_shared` 固定 8 槽、`win_pool_mgr` 固定 8 槽配额逻辑、`app_multi8` 固定 8 实例。若 profile 的 `NCONN` 不是 8（如 2 或 4），`cid` 全局编号合同与槽属主映射必须明确（是全局 `0..NCONN-1`，还是每口独立 `0..n_per_port-1`——C4 原本 `cid` 是全局 8 位图语义、每口 TCB 槽号映射由 `cfg` 决定，改 `NCONN` 前必须先写一页“槽号/cid 恒等映射合同”，避免把全局 cid 和每口局部槽号混成一回事！）。

2. **最危险的隐藏耦合：扫描周期决定超时墙钟！**
   - `app_ctrl` 和 `tcp_tx_frame` 大量超时/计数单位是“**扫描一轮的拍数**”：16 槽 × 16 tick = **256 拍/轮**（`app_ctrl.v:78-85` 自注 256 拍 = 1.6384 µs，`FIN_TO_LIM` 按 256 拍折算 400 ms；`tcp_tx_frame.v:2106-2107` 明写 `RTO 时间 = RTO_LIM × 256 拍`）。
   - **若只把扫描槽数从 16 改成 4（一轮变成 64 拍）而参数 `FIN_TO_LIM`/`RTO_LIM` 数值不动，则板上 RTO 从 20 ms 直接缩成 5 ms，关闭超时从 400 ms 缩成 100 ms！** 这会制造大量莫名其妙的重传风暴与超时误杀，而且静态时序 STA 完全看不出来！
   - **根治方案（强烈推荐，优于按槽数重算常数）**：把**超时计时与槽扫描解耦**——增加独立的固定周期 `tick_1us`/`tick_ms`（或由 `dp_clk` 固定分频产生，如 156.25 拍 = 1 µs 的时钟使能脉冲），超时计数器用真实时钟使能计数，扫描只是后台刷新状态缓存（扫描 2/4/8/16 槽只影响缓存刷新延迟，不影响超时墙钟）。`RTO_LIM`/`PS_BASE`/`FIN_TO_LIM` 等参数全部统一改成**微秒/毫秒或时钟周期单位**并在注释与 TB 里标明单位（废除“扫描访问次数 ×256”这种依赖槽数的量纲）。若因基准回归兼容暂不改计时基准，则**每 profile 必须按其扫描轮拍数显式换算 `RTO_LIM`、`PS_BASE/PS_MAX`、`FIN_TO_LIM`、orphan tick 参数，并在 TB 里用计数器实测断言 RTO 墙钟误差 <1%**（写入 profile DoD，不许口头换算完就算）。

3. **统一参数化实施规范（Phase 1 包 P-Param）**：
   - 定义单一真值源参数（例如 `NCONN` 与 `SCAN_DIV`），`ID_W = $clog2(NCONN)`（`NCONN=1` 特判为 1 或支持最小 2），模块内部槽索引与数组循环全部以 `NCONN` 为界；
   - 所有跨模块端口位图（`fin_req/rst_req/app_tx_ready/fin_sent/rst_sent` 等）宽度参数化或统一保持 `[15:0]` 外部诊断视图 + 内部按 `NCONN` 裁剪（**建议对外/跨模块控制位图统一用参数 `NCONN` 位宽并在 wrapper 边界显式连接，诊断寄存器读出保持固定字宽、未用槽位恒 0**，避免 4 位/8 位端口拼接隐式补零告警 `VRFC 10-3091`——构建 bat 已经硬卡 `actual bit length ... differs`，所以所有位宽适配必须显式）； 
   - 每个 `id` 索引数组的写入口加 `id < NCONN` 静态/动态守卫（或证明所有源 `id` 位宽天然 `< NCONN`），`dbg_state_all` 等固定 64 位调试总线补 `for` 默认值 `64'd0` 后只驱动 `0..NCONN-1`；
   - 先过 `xvlog/xelab` 全配置组合（含 NCONN=2/4/8）与 width 告警负控，再跑功能门。

### 5.7 观测几何与构建矩阵纪律（Phase 1）

- **profile 用独立 BID 段与 `P11_PROFILE` 构建硬门**：沿用 P3 的 `P11_CFG_ENFORCE=1` 互斥模式（恰一个 profile 宏，冲突组合例化不存在模块使 elaboration 硬失败），`p11_build_cfg.tcl` 增加 profile→宏→HLS 网表/端口配对检查（例如无 HLS profile 必须确认 wrapper 不引用 `u_hls` 信号、配对检查不再强制要求 HLS `udp_echo.v`——`build_p7b_ku5p.tcl:173-179` 现在无条件定位 HLS 网表目录，纯 UDP/无 HLS profile 要把这段检查也参数化跳过，并同步调整 `HLS_SRC_HASH`/`HLS_NET_HASH` 门判据为 `P11_NO_HLS=1` 明确分支，不能留下“硬跳网表哈希检查”的默认后门）。
- **观测字策略**：Phase 1 首版建议 **`NW` 与快照字地址保持该 profile 既定值，未例化模块对应的快照输入显式 tie 常量**（`0` 或带 profile ID 常量），把省面积放在**不生成被采样的计算/存储逻辑**而不是砍快照字数——这样 `p7b_snap.sh`、身份检查 `NW/UNIMPL`、板级脚本只需改 `EXPECT_BID`（外加 profile ID 字校验），减少一次同时改五处几何出错的风险。`W71/W72` 等 `P11_DIAG_TX` 复用位继续保持该 profile 明确字义并在 BID 注释写清。凡删掉了某个被依赖的统计源（如产品不需要图案 mismatch 计数），保留字地址但钉 0 并在 profile 观测文档里写明“该字在此 profile 恒 0（模块未例化）”，防止后人误读为“测试没出错”。
- **回归与基准隔离**：现有 C1–C4 默认构建行为在本仓基准线保持不变（作为 Phase 2 重构的差分对照）；新 profile 在新核目录/隔离分支中加配置与实例分支，配 `p11_negctl` 同款负控（错配 profile 宏、错配 HLS 网表、缺端口必须硬失败）。

---

## 6. Phase 2：状态所有权与 TCB 写口/窗口重构（打墙本身，按小包隔离验证）

> **⚠️ 重要增补指针（2026-12-20 实证后更新）**：本节包 A–D 写于窗口对撕裂机理被实证之前。随后本轮在 xsim 实证发现 **`snd_una`/`snd_wnd` 非原子先后写导致的窗口对撕裂是 A13 家族的另一条独立根因（甚至可能是主根因之一）**，并找到了**零端口改动、4 处表达式换序的 W1 修复**（先写 `snd_wnd` 后写 `snd_una`）——单测消除假开、官方 `tcp_rx` 回归逐字节零扰动。阅读本节做优先级排序时请先看 **§8.6（W1 机理/单测/官方回归）与 §8.7–§8.8（4 象限分解与修订后的首选行动）**；本节包 A/B（每槽 `win_open_vec`、按字段写口）仍是中长期彻底结构化方向，但近期不必为了动 A13 先上大重构，可先走 **W1 + `win_id` 修的 2×2 小板级析因验证**。

> 前提：Phase 1 的剖面精简与 `NCONN`/时间常数解耦先落地，减少同时存在的实例与变量。以下包 A–D 均在**新产品核/隔离分支**实施，每个小包单变量、自带仿真门与负控，过了才合下一个；**严禁把 A/B/C/D 一次全揉进一次大构建后看总 WNS**（那样绿了不知道谁立功、红了无法回退单点）。

### 6.1 结构性病因复盘：专用 `win` 读口的隔离当年就被共享 `rb_id` 破坏了

看代码注释与实现的对照，比看十臂 WNS 更能说明为什么会反复在同一族上翻车：

1. `tcb.v:40-56` 当年专门增加 `win_id/win_open` 口，注释写明设计意图：把 TX 数据门控的窗口读从组合读口分离，并特别注明 **`rc` 轮扫口与 `win` 门控口分离的原因 = “外来扫描会污染帧首决策”**。
2. 但在 wrapper 里，`u_tcb` 的 `.win_id` 直接连了 **`rb_id`**（`board/wrapper_p4.v:2869,2876`），同时 `u_cam` 的 `rd_id`（`cam_rd_id`）在 `tcp_tx_frame.v:761` 被 `assign cam_rd_id = rb_id` 也绑到同一个 `rb_id`。
3. 而 `tcp_tx_frame` 内部的 `rb_id` 是一个**多业务复用 mux**（OVL 支 `tcp_tx_frame.v:758-760`）：
   `svc ? svc_id : ring_eval ? retx_id_r : scan_now ? scan_id : probe_sel ? ps_stage_conn : (rx_state == RX_IDLE) ? start_id : f_conn[rx_bank]`。
   ⇒ `rb_id` 在任意一拍可能是 RTO 服务槽、ring 重放槽、**扫描槽 `scan_id`**、persist 探询槽、帧首选槽 `start_id` 或 bank 内帧连接 `f_conn`。而 `win_open` 是 `tcb` 内部 **1 拍注册输出**（`tcb.v:161-167`：`win_open` 在时钟沿取 `win_id` 对应槽的 `snd_nxt/snd_una/snd_wnd` 算门）⇒ **`win_open` 在拍 T 属于 `rb_id(T−1)`**，在拍 T 消费 `start_data`/`s_axis_tready` 时，消费对象（`start_id`/`s_axis_tid`）却可能已经不是 `rb_id(T−1)` 那个连接！
4. **前科对照（同一结构病的反复发作）**：
   - 0x3E/0x3F 的“扫描借 `rb_id` 导致 `st_ok` 归属错/排水不触发”——`tcp_tx_frame.v:797-815` 一带注释自证；
   - A13 的“扫描/svc/旁路借 `rb_id` 导致 `win_open` 跨槽误开”——`win_id_d` 补丁（`3874e521`）只是在消费端补了一个“上一拍 `rb_id` 等于 `s_axis_tid`”的比对器，**没有消除共享地址复用本身**（补丁后串行支仍未修，scan/retx/probe 的 `rb_id` 复用还在，未来任何新消费者若直接读 `rb_*`/`cam_rd_*`/`win_open` 还可能再犯同族错）。
   - `win_id_d` 补丁还带来连锁测量/验证成本：新比较器扇出参与布局后 0x60/0x61/0x62 等十臂时序大幅摆动；0x63 全局最差链上也能看到 `win_id_d[0]_i_3__0` 等 LUT 出现在中间段（`top50_setup_full.rpt` 路径行 76–82）——虽然它不是唯一深源，但证明补丁逻辑嵌进了已有的高扇出锥里。

### 6.2 包 A：窗口状态读取与帧首上下文属主化（消除跨槽串样）

**包 A1（首选第一步，直接消除 `win_open` 标量跨槽串样）**：把“全芯片 1 个标量 `win_open` 寄存器”改为**每槽独立的注册窗口状态向量 `win_open_vec[NCONN]`**（或等价每槽并行门位）：

- 在 `tcb`（新核内）对每个槽 `c` 同时计算并注册：
  `win_open_vec[c] <= (snd_nxt_r[c] - snd_una_r[c]) < min(snd_wnd_r[c], WIN_CAP)`（32 位回绕安全减法同原 `win_diff`）。
- 关键性质：**所有槽的 `win_open_vec[c]` 在同一个时钟沿并行更新**。消费方用**本帧本地连接号**（如 `s_axis_tid` 或帧首锁存的 `frame_conn`）选位 `win_open_vec[conn]` 时，任意一拍 `t` 读到的都是**沿 `t` 刚算出的、严格属于 `conn` 自己的窗口状态**，与 `rb_id` 上一拍被扫描/服务 mux 指到哪里**完全无关**！
- 这从结构上消掉了：
  1. “`win_open` 属于 `rb_id(T−1)`”的地址相位配对要求（不再需要 `win_id_d == s_axis_tid` 事后比对，也没有因扫描旁路切换多等 1 拍的启动延迟/窗口状态漂移）；
  2. `win_open` 标量采样被无关地址污染的这一整类 A13 根因（对 `closed_stale` 机制是结构性清零，而不是靠某一拍比较门碰巧挡住）。
- 面积代价与权衡（如实预估，实施后 synth 实测）：
  - 需要 `N` 个 32 位减法+比较器（替代 1 个共享减法+比较器）。按 UltraScale 32 位 CARRY8 比较器量级粗估每槽几十 LUT（N=8 时增量约数百 LUT 量级），换来少掉 `rb_id` 到窗口门的动态地址依赖与配对 mux；与 `u_tcb` 整体 2.1k LUT 比是合理交易。
  - 若希望进一步省面积，可做 **2–4 组分组并行 `win_open` 组寄存**（把扫描/服务与数据消费分到不同组），但分组就又引入了组间归属规则——**能直接每槽向量就别省这几百 LUT 换复杂归属规则**，因为我们要的就是“结构简单到不可能串槽”。
- `tcp_tx_frame` 消费侧同步统一：
  - `s_axis_tready`、`start_data`（以及 persist `ds_guard` 若要一致语义则一起审——persist 探询的目标是探询槽 `ps_stage_conn`，若用 `win_open_vec` 应按**探询目标 conn** 读对应位或按探询设计显式不看窗，不要再借未归属标量）改为读 `win_open_vec[s_axis_tid]`（帧首上下文锁定后则读本地锁存连接）；
  - `stat_winstall_ev`（W66）定义同步核对，保持其内部恒等式不自相矛盾（0x63 沿用的恒等式要求与 `start_data` 同门变化，`3874e521` 提交信息里也强调了 W66 必须同步改）。

**包 A2（第二步，帧首上下文锁存 + TX 本地序号/epoch 一致性）**：在 A1 消除跨槽 `win_open` 串样后，进一步把“一帧从开始到发出的上下文”锁在本地：

- 帧首决定启动某连接 `c` 的那一拍，把 `{frame_conn, frame_epoch, frame_snd_nxt0, frame_snd_una0, frame_snd_wnd0}` 锁进 TX 帧上下文寄存器；整帧组装与发送期间，组帧头字段（端口/IP/seq 基准）与窗口门判断都以**本地锁存上下文 + 本帧已发字节数**为准，不在帧中回头组合读会随 `rb_id` 变化的 `rb_*`/`cam_rd_*` 总线。
- **解绑 `cam_rd_id` 与 `rb_id`**：CAM 读回 `rd_dmac/rd_sip/rd_dip/rd_sport/rd_dport` 只由**帧上下文 `frame_conn`**（或在帧头读取拍显式锁存的 `{cam_req_conn}` 寄存地址及同拍匹配数据）驱动，禁止后台 `scan_now`/`svc`/`ring_eval` 在一帧组帧中途改变帧头字段来源。
- 后台扫描/RTO/重传评估若仍需读 TCB，显式走带 `{req_valid, req_conn, req_tag}` 的请求接口，响应携带同一 `tag`（或响应拍直接锁存进对应后台状态机寄存器），任何消费者**不许靠“我上一拍把 `rb_id` 拨过去了”的隐式约定**认领数据。
- 会话 epoch（现有 A3-F7-v2 机制）与槽复用继续沿用：任何跨拍返回的数据/事件都校验 epoch，旧 epoch 样本一律丢弃（不清零 epoch 计数语义，与现有产品契约一致）。

### 6.3 包 B：TCB 写口重构（直接打 0x63 的 setup 墙）

#### A. 字段 × 写者真值表（逐行源码核准，取代旧 guide 错表）

先核 `tcb.v:5` 编号定义：`0=rcv_nxt, 1=snd_nxt, 2=snd_una, 3=rcv_wnd, 4=snd_wnd, 5=state, 6=wscale`（`tcb.v:100-107` 一一对应写数组）。

| sel | 字段 | TX (`tcp_tx_frame`) | RX (`tcp_rx`) | cfg ADD (`slow_cfg_adp`) | cfg DEL (`slow_cfg_adp`) | fc (`app_ctrl`) | 本字段合法写者集与字段内相对优先级（沿用原 wrapper `tx > rx > scfg > fc` 限制到写者集） |
|---:|---|---|---|---|---|---|---|
| 0 | `rcv_nxt` | 不写 | **写**（`drn=1→sel 0`，`tcp_rx.v:489`） | **写**（值 `w6`，`slow_cfg_adp.v:92`） | 不写 | 不写 | **{RX, cfg}**：RX > cfg |
| 1 | `snd_nxt` | **写**（**唯一字段**，`upd_sel=3'd1` 常量：`tcp_tx_frame.v:742,2251`） | 不写 | **写**（值 `w7`） | 不写 | 不写 | **{TX, cfg}**：TX > cfg |
| 2 | `snd_una` | 不写 | **写**（`drn=2→sel 2`） | **写**（初值 `w7`） | 不写 | 不写 | **{RX, cfg}**：RX > cfg |
| 3 | `rcv_wnd` | 不写 | **不写**（RX 写的是 sel 4 `snd_wnd`，不写本字段！） | **写**（`RCV_WND_INIT`） | 不写 | **写**（`fc_sel_r=3` 窗口纠偏，`app_ctrl.v:976,1242`） | **{cfg, fc}**：cfg > fc |
| 4 | `snd_wnd` | 不写 | **写**（`drn=3→sel 4`，值 `wnd_ws` 对端通告窗缩放，`tcp_rx.v:479-491`） | **写**（值 `w5[15:0]`，`slow_cfg_adp.v:99`） | 不写 | 不写 | **{RX, cfg}**：RX > cfg |
| 5 | `state` | **不写**（纠正旧 guide“state 被 tx 写”） | **不写** | **写**（`state=1`，`:100`） | **写**（`state=0`，`:177-182`） | **写**（`fc_sel_r=5`，超时/orphan 写 `state=0`，`app_ctrl.v:1809,1850-1862`） | **{cfg, fc}**：cfg > fc（与原 wrapper `scfg` 优先于 `fc` 一致） |
| 6 | `wscale` | 不写 | 不写 | **写**（`S_TCB_LAST`，值 `w0[19:16]`，`:101,214-224`） | 不写（DEL 只写 `state=0`） | 不写 | **{cfg} 唯一写者，无需仲裁** |

补充核实各写源请求信号的物理来源（决定包 B1 后 CE 链有多短）：
- `slow_cfg_adp` 的 `upd_wr/upd_sel/upd_id/upd_val` 全是 `output reg`（`slow_cfg_adp.v:39-42`）——**直接来自触发器**。
- `tcp_rx` 的 `upd_wr` = `((drn==1)&&pend_rcv) || ((drn==2)&&pend_una) || ((drn==3)&&pend_wnd)`（`tcp_rx.v:486`），`drn` 是 2 位寄存器、`pend_*` 是单触发器 —— **2 级门以内**；`upd_sel` 是 `drn` 的三值常量 mux，`upd_val` 是 `drn` 选择三个值寄存器之一。
- `app_ctrl` 的 `fc_upd_wr` = `fc_v && (!ORPHAN_EN || ...)`（`app_ctrl.v:972-974`），`fc_v`/`ev_up`/`ev_down`/`fc_id_r` 均为寄存器，组合部分只是一个槽号相等比较与两三项与或（ORPHAN_EN=0 时常数折叠到 `fc_v`）；`fc_sel_r` 是寄存器。
- **只有 `tcp_tx_frame` 的 `tx_upd_wr`** 是由多业务深组合条件合成（`tcp_tx_frame.v:729-734`）：`upd_wr_data`（`rx_state==RX_FIN && fin_cnt==0`）与 `upd_wr_ctrl`（`start_ack && !probe_sel && (aq_syn|aq_fin|aq_rst)`）与 `upd_wr_rew`（`svc_rewind || replay_jump || ring_restore`）相或。

#### B. 为什么单写口使 TX 深锥漏进所有字段 CE（以及为什么只做“CE 预译码”不够）

`wrapper_p4.v:2897-2913` 的全局四级 mux：`sel_tx = tx_upd_wr`，`tcb_wr = sel_tx || sel_rx || ...`，`tcb_sel`/`tcb_id`/`tcb_val` 全部由 `sel_tx/sel_rx/scfg_upd_wr` 链式选择后送进 `u_tcb`；`tcb.v:98-108` 内部再 `else if (upd_wr) case (upd_sel)`。

⇒ 对 `rcv_wnd`（f=3）的 CE：逻辑上必须包含“没有被更高优先级源抢占写口”即 **`!sel_tx`（=`!tx_upd_wr`）与 `!sel_rx`**。**即使 `tx_upd_sel` 是常量 1（`tx` 只写 `snd_nxt`），`tx_upd_wr` 这个脉冲本身仍在阻塞其它所有字段的写使能**——因为它代表“全局唯一写口这一拍被 TX 占用”。
因此，任何试图保留“全 TCB 每拍最多写 1 个字段”前提的纯译码重写（CE 预译码、把 `case` 写成 one-hot 等）**都无法在布尔上消除 `tx_upd_wr → 其它字段 CE` 这条路径**；它们只能减少几级门，消不掉跨模块扇出和依赖本身。

0x63 全局最差路径（§2.2 / `top50_setup_full.rpt` 首条）正是这条机理的完整呈现：
`u_tcp_tx/u_fifo_b/rptr_reg[4]` → `hold_b` 读 mux → `dfu_b`（网 fo=81）→ `win_id_d` 相关 LUT → `f_seq` 比较 LUT（网 fo=75）→ `rb_snd_una` 相关 CARRY8/MUXF7/MUXF8 → `stat_retx` 逻辑 → `ev_up_reg_rep_0`（fo=67）→ **`tx_upd_wr` 扇出网（fo=45）** → wrapper/`tcb_wr`/`rcv_wnd` 选择译码多级 LUT → `u_tcb/rcv_wnd_r_reg[14][15]/CE`。全程 16 级，数据路径 6.122 ns 中**布线 4.325 ns（70.65%）**、逻辑 1.797 ns；物理位置从 `SLICE_X73Y129` 跳到 `X75Y142` 再跳 `X71Y160` 再跳 `X69Y174` —— 高扇出复制寄存器跨模块散开，布线距离远、绕行多。

#### C. 包 B1（首选）：按字段独立写口（7 条字段写通道）+ 字段内局部两写者仲裁

结构（在新核 `tcb` / wrapper 连接层实现）：

1. 每个字段 `f` 拥有独立的写使能 `we_f`、写地址 `id_f`、写数据 `val_f`，写各自独立的字段数组 `field_r`；不再经过全局共享的 `tcb_sel` 与 4 级 `tcb_id/tcb_val` mux。
2. 每个字段最多两个写者（§6.3A 表），局部仲裁规则：
   - F0（`rcv_nxt`）、F2（`snd_una`）、F4（`snd_wnd`）：请求 `req_rx_f`（`rx_upd_wr && rx_sel==f`）与 `req_cfg_f`（`scfg_upd_wr && scfg_sel==f`），RX 优先：
     `we_f = req_rx_f || req_cfg_f`，`id_f = req_rx_f ? rx_id : scfg_id`，`val_f = req_rx_f ? rx_val : scfg_val`。
   - F1（`snd_nxt`）：请求 `tx_upd_wr`（TX 恒写此字段）与 `req_cfg_f1`，TX 优先：
     `we_f1 = tx_upd_wr || req_cfg_f1`，`id_f1 = tx_upd_wr ? tx_id : scfg_id`，`val_f1 = tx_upd_wr ? tx_val : scfg_val`。
   - F3（`rcv_wnd`）与 F5（`state`）：请求来自 `cfg`（`req_cfg_f`）与 `fc`（`fc_upd_wr && (fc_sel==f)`；`fc_upd_wr` 保持 `app_ctrl.v:972` 原撤销门表达式不动），`cfg` 优先。
   - F6（`wscale`）：`we_f6 = scfg_upd_wr && (scfg_sel==6)`，`id_f6 = scfg_id`，`val_f6 = scfg_val`——**无 mux 直连寄存器源**。
3. 回给各源的 `gnt`（握手接口不变，源模块内部逻辑原则上不改）：
   - **TX**：原设计 TX 最高优先、没有 stall（只要 `tx_upd_wr=1` 必在当拍写进 TCB）。包 B1 中 F1 的 `we_f1` 与数据源选择在 `tx_upd_wr=1` 时无条件选 TX ⇒ **TX 每次 `upd_wr=1` 仍在同一拍、向同一 id 写入同一 `snd_nxt` 值，行为逐拍等价**。
   - **RX**：原 wrapper `rx_upd_gnt = sel_rx = !sel_tx && rx_upd_wr`；包 B1 中 RX 只与同字段 `cfg` 竞争且 RX > cfg ⇒ `rx_upd_gnt = rx_upd_wr`（只要 RX 请求写就被接收）——`tcp_rx` 的 `upd_wr/upd_gnt` 握手接口完全兼容，变化是 **RX 写不再被 TX 的无关写阻塞（更早落盘）**。
   - **cfg (`slow_cfg_adp`)**：`cfg_gnt` = 由**寄存器 `scfg_upd_sel`** 选择的对应字段“cfg 本拍是否获胜”信号：
     `cfg_wins_f = req_cfg_f && !(更高优先写者在该字段请求)`（F6 无对手则恒 `req_cfg_f`；F1 为 `!tx_upd_wr`；F0/F2/F4 为 `!req_rx_f`；F3/F5 对 fc 是 cfg 优先所以 `cfg_wins_f = req_cfg_f` 恒成立！），`cfg_gnt = cfg_wins[scfg_upd_sel]`。
     注意 `cfg_gnt` 输入到 `slow_cfg_adp` 的 `cfg_gnt` 口仍是电平授权，源端状态机（`S_TCB` 只在 `cfg_gnt` 时推进 `tcb_idx`/`upd_sel`、`S_TCB_LAST` 在 `cfg_gnt` 时发 `ev_up`，`slow_cfg_adp.v:198-223`）**一行逻辑都不用改**！而且 `cfg_wins` 由 `scfg_upd_sel`（reg）与浅请求信号局部译码，不再是 wrapper 四级全局 mux。
   - **fc (`app_ctrl`)**：`fc_gnt = fc 在其当前字段获胜`（`fc` 只在 cfg 同字段请求时让路）→ `app_ctrl` 已有的“按 `fc_gnt` 且按 `fc_sel_r` 清对应 pend”硬化逻辑（`app_ctrl.v:1840-1851`）原样工作。

**相对原单写口架构改变了什么（必须如实列出并验证）**：

- **不变的部分**：TX 的每次写请求内容与落盘拍逐拍不变；cfg 内部的 ADD 字段呈现顺序、每字段写入值、`wscale` 最后写、`wscale` 落地后 `ev_up` 的先后因果不变；同字段内各写者相对优先级不变；任何时刻每个物理字段寄存器 `field_r[i]` 每拍最多只被一个源写（无多驱动冲突）。
- **会变的三点时序（属有意结构变化，需回归背书，不宣称整网逐位等价）**：
  1. **RX 字段更新提前**：原来 RX 写会被 TX 占用共享写口的拍推迟；现在 RX 只被同字段 cfg 挡（cfg 通常 ADD/DEL 慢过程，稳态数据流中 `scfg_upd_wr` 很少），所以 `snd_una/rcv_nxt/snd_wnd` 在 TX 高负载时**更及时地**写进 TCB（方向是减少 ACK/窗口滞后积压，预期改善 `win_open`/RTO 判定新鲜度；但 `tcp_rx` 后续读 `ra_*` 的拍点看到的是更新后的值，相关单元 TB 若有精确拍数假设须复核）。
  2. **cfg/fc 写落地时机放宽**：原 cfg/fc 会被 TX/RX **其它字段**的写一并阻塞；现在只被**同字段**高优先写者阻塞。`cfg`/`fc` 写完成平均更早 → `ev_up`/`ev_down` 可能比原设计略早到达（对建连延迟通常是好事，但所有对 `ev_up` 拍数有硬编码等待假设的 TB/逻辑要检查——仓内已知 `app_ctrl` 与 `tcp_tx_frame` 用事件脉冲本身而非固定拍数，门控上更稳）。
  3. **跨字段不再串行成前后两拍**：同一连接的 `snd_nxt`（TX）与 `snd_una`（RX）若同拍请求，原来分两拍写（中间隔一拍只有一项更新的中间态），现在同沿一起更新。对 `tcb` 注册窗口门 `win_diff = snd_nxt - snd_una` 来说，**跳过中间撕裂态通常减少一拍虚假窗口差**；但 `win_open` 的精确翻转拍可能与原版差 1 拍，需用 `txdrop50`/`p7b_chain`/OVL/A13/随机多连接参考模型验证窗口行为不越安全界。
- **面积与扇出收益预期**：`tcb_val` 32 位数据不再广播进全部 7 个字段的 D 选择逻辑（各字段 `val_f` 只驱动本字段宽度与槽数），`we_f` 分散到 7 组窄地址译码，消除 `tcb_sel` 四级跨模块 mux 与 `!sel_tx` 对 6 个字段的全局扇出。预期大幅削减控制集分散度（对应 `ULMTCS-1`）与 CE 锥布线；**具体余量以构建后全集 `-to` STA 实测为准（§7），不预先写死 WNS 数字**。

#### D. 包 B2：治 `tx_upd_wr` 源头深锥（若 B1 后 F1 `snd_nxt` 链仍紧则叠加）

包 B1 把 `tx_upd_wr` 的扇出影响从 7 个字段缩到只剩 `snd_nxt` 一个字段，但 `tx_upd_wr` 自身的组合源锥（`upd_wr_data | upd_wr_ctrl | upd_wr_rew` 前的 `start_ack`/`svc_rewind`/`replay_jump`/`ring_restore` 判定与 `CARRY8` 比较）仍可能让 F1 局部路径不够宽余。包 B2 在源头做两件事：

1. **互斥断言 + 互斥 `case` 重构（零拍延迟、零语义变化候选）**：
   - 代码注释 `:395` 自述“数据写要求 `RX_FIN`，控制/回卷要求 `rx_idle`”，即 `upd_wr_data`、`upd_wr_ctrl`、`upd_wr_rew` 三个写来源**应当互斥**；`:735-737` 也注释了 `ring_restore` 拍各源互斥关系。
   - 但在多轮历史补丁（`ring_restore`/`svc_rewind`/`replay_jump`/`probe_sel`）叠加后，表达式是长布尔 OR 链，综合器未必证明得了各支互斥（`start_ack`/`replay_jump`/`ring_delta` 等内部还可能共享多级 mux）。
   - 做法：先在 xsim 加 **SVA/逐拍立即断言**统计三个写源两两同时为 1 的次数，并用故障注入/定向场景尝试构造重叠（覆盖 RTO 回卷与帧尾同拍、重放边界与 ACK 控制同拍等）：
     - 若证明严格互斥：把 `upd_wr`/`upd_id`/`upd_val` 改写成**显式互斥 `casez`（one-hot 优先或并行 case）**，删掉重复覆盖用的多级兜底 mux（例如 `upd_id` 那串 4 层嵌套三元 `:739-741`），用并行 one-hot 选择缩短逻辑级数，且**不改任何一拍的输出值**（可用形式/随机等价 TB 对比改写前后 `upd_*` 输出逐拍相等——因为输入条件未变，输出等价可以 100% 机器验证！）。
     - 若发现某两支**并不互斥**（注释撒谎）：那本身就是一颗定时炸弹（现在 `upd_id` 嵌套三元优先级和 `upd_val` 优先级可能还不一致——**检查 `upd_id`、`upd_sel`、`upd_val` 的选择优先级是否完全一致**！看 `:739-745`：`upd_id` 顺序为 `upd_wr_data` → `upd_wr_ctrl` → `(replay_jump||ring_restore)` → `svc_id`；`upd_val` 顺序为 `upd_wr_data` → `upd_wr_ctrl` → `(replay_jump||ring_restore)` → `rb_snd_una` —— 这三个表达式的分支优先级必须逐支一致；做逐项核对与断言，发现不一致就是潜在错写 bug）。这一步**在任何时序重构前都值得先做**，纯静态审查 + 仿真断言即可，成本极低。
2. **提交影子寄存器对齐（若仍需截断组合链）**：
   - **为什么不能简单在 `upd_*` 输出插一拍寄存器**：0x30 轮已两次实测失败（统一延一拍写 ⇒ txdrop50 差 4,380 B / 7,300 B 与帧数差；写序反转与相位晚一拍）。原因不是“寄存器不好”，而是**上游状态机/FIFO 指针按原拍推进、TCB 里的 `snd_nxt` 晚一拍，而后续逻辑继续从 TCB/旧 `rb_snd_nxt` 读 seq**。
   - 正确做法（事务提交语义）：引入 **TX 本地每连接（或当前活动连接）的 `snd_nxt` 影子寄存器/高水位缓存**，使得 `tcp_tx_frame` 内部所有读取“当前已推进 `snd_nxt`”的地方都读**本地已提交影子值（含在途未落 TCB 的写）**；写请求在一个明确的状态转移沿锁存进 `{tx_wr_v, tx_wr_id, tx_wr_val}` 寄存器送 TCB（这些寄存器 Q 直接驱动 F1 CE/地址/值，切断源深锥），同时影子寄存器在同一沿更新为新值，保证 `read-your-own-write`；只有当 TCB 已接收该写（B1 下 TX 永远当拍接收）后影子与 TCB 才收敛一致，影子失效条件（cfg 写 `snd_nxt` 改变该槽值，如 ADD 初始化/重连）必须同步刷新影子或作废标记！
   - **cfg 写 `snd_nxt` 与 TX 影子的交互是生死点**：cfg ADD 会写 `snd_nxt` 初值（字段 1）。因此影子缓存必须带 **每槽有效位/tag** 并在 cfg 写该槽 `snd_nxt` 的同一拍**作废或同步更新影子**（最好简单到：**不缓存跨拍的通用影子数组，只缓存当前活动帧连接的当前会话上下文**，遇 `cfg` 写非当前上下文或 `ev_up/ev_down` 时按规则装载/清空；或采用 per-slot `snd_nxt` 直接由 TX 属主持有、cfg 通过命令接口向 TX 提交初值请求由 TX 统一写 `snd_nxt` —— **单写者属主方案 `snd_nxt` 只由 TX 写、cfg 初值经 TX 内部初始化端口注入**，那就连 TX/cfg 对 `snd_nxt` 的仲裁都不需要了！）。

  💡 **顺势引出一个更干净的长期目标——`snd_nxt` 单写者化（包 B2′）**：
  - 看写者表：`snd_nxt` 的写者只有 TX 与 cfg ADD（`state` 的发布也在 cfg）。如果让 **`snd_nxt` 的物理 TCB 写口只归 TX 一个写者**，`slow_cfg_adp` 不直接写 TCB 的 `snd_nxt`，而是把 ADD 初值随配置命令发给 TX 的槽初始化端口（TX 在自己的控制拍把 `snd_nxt` 初始化到 TCB 并回 `init_done`/`gnt`），则：
    * `snd_nxt` 写 CE 只依赖 TX 本地属主信号（无跨模块 `cfg` 竞争 mux）；
    * `tcp_rx` 的 `rcv_nxt/snd_una/snd_wnd` 归 RX 属主口写、cfg 初值也经对应属主接口下发（RX 本地初始化），**cfg 从“直接抢 TCB 写口的外部写者”变成“向各字段属主发配置命令的客户端”**！
  - 这就是真正的 **TCB 字段所有权重构（single-writer ownership per field）**：每个字段物理上只有一个写端口、一个写者状态机（cfg 的 ADD/DEL 变成向属主发送初始化/状态迁移命令并等 `done` 应答），wrapper 的四级优先级写 mux 和 `cfg_gnt` 跨源竞争彻底消失；同字段跨源写序问题转化为显式的命令—应答协议（自带版本/epoch，天然解决“cfg 写一半与数据面写交错”的隐患）。
  - 代价与工作量（如实评估）：需要给 `tcp_tx_frame` 增加 cfg `snd_nxt` 初始化请求/应答接口、给 `tcp_rx`（或 `tcb` RX 属主写口）增加 cfg `rcv_nxt/snd_una/snd_wnd` 初值下发通道，`slow_cfg_adp` 改为“发字段命令→等 ack→下一字段”或“发整包 init record→属主本地展开写→回 init_done”。这比 B1 改动大，但**语义最干净、最彻底消灭跨源写竞争和 cfg 半记录暴露窗口**，与包 D 的原子发布天然一体。
  - **推荐实施顺序**：先做 **B1（按字段写口局部仲裁，源接口基本不动，低风险拿大头面积/扇出收益）**；若目标 profile 时序已达标且稳定，B2′/B3 作为后续可选演进，不为了“看起来彻底”硬推大改；若 B1 后 F1 `snd_nxt` 或 `snd_una` 仍有跨源残余紧链，再上 **B2′（属主单写者 + cfg 命令初始化）**。

#### E. 包 B3（后备方案）：写请求队列化前端（仅在 B1/B2 不够时考虑）

把各写源请求推进小深度 FIFO（`req_valid/req_ready` 握手，源在 `req_ready=1` 入队即推进，TCB 提交机从 FIFO 头取命令写）。能把 TCB 写端输入全部变成 FIFO 输出寄存器，物理隔离最彻底；但源推进早于 TCB 落盘若干拍，会制造**在途写的读一致性问题**（`tcp_rx`/`tcp_tx_frame`/`app_ctrl` 组合读 TCB 时可能看不到自己刚入队的写）。除非配套实现 per-slot/per-field 读旁路（forwarding）或读屏障并做随机参考模型验证，否则**极易重蹈 0x30“数据延拍、读旧值”覆辙**。因此列明为后备，不进前两批施工。

### 6.4 包 C：`tcp_rx` pending 契约（最小保险 + B1 协同消除跨帧重叠）

- **最小保险修（`RX-FIXID`，约 5–6 行，零端口变化）**：把 `tcp_rx` 单一 `pend_id`（`tcp_rx.v:244,488,508,534-546`）拆为 `pend_rcv_id`、`pend_una_id`、`pend_wnd_id` 三个 4 位寄存器，分别只在各自字段的值锁存 `if` 块里更新，`upd_id` 按 `drn` 选择对应字段 id，复位分别清 0。
  - 性质：**单连接（或同 `pend` 全属同连接）下三 id 恒等 ⇒ 行为逐拍不变**（§8 用 `RX_COMMIT` 全序列比对实证）；跨连接若上游 `upd_gnt` 被异常长挡，也不会把 A 字段的值写到 B 槽（只退化为同字段同 id 合并/覆盖）。
- **与 B1 的协同结构红利**：包 B1 后 RX 的 `rx_upd_gnt` 不再被 TX 写请求阻塞（只与本字段 cfg 竞争，稳态几乎恒能每拍推进），`tcp_rx` drain FSM（`tcp_rx.v:551-563`）执行：
  `fend` 拍 `drn<=1` → `t+1`（`drn=1` 处理 `pend_rcv`，有写则当拍清）→ `t+2`（`drn=2`）→ `t+3`（`drn=3`）→ `t+4` 后 `drn=0` 且全部 `pend_*` 已清。
  即 **B1 下从 `fend` 起最坏约 4 拍内 drain 清零完成**；而合法背靠背 60B 纯 ACK 帧的 `fend` 间隔在 8 拍量级（最小 `fend` 间隔实测/源码核算后写精确下界，当前 8 拍帧间隔对应 `fend` 间隔 8 拍）⇒ **下一帧 `fend` 到达时上一帧 `pend_*` 已清零**，跨帧 pending 重叠与 `pend_id` 复用在结构上消失！
  - **验证方式（写进包 C 的 DoD）**：在 `tb_rx_pend` / 多连接随机 TB 加逐拍 assertion：
    1. `fend` 拍断言 `pend_rcv==0 && pend_una==0 && pend_wnd==0`（在 B1 全开无阻塞前提下）；
    2. `upd_wr && upd_gnt` 拍的 `(upd_id, upd_sel, upd_val)` 与该字段最近一次未消费 `fend` 锁存事件的 `{conn_id_l, 对应值}` 完全一致（scoreboard 队列核对，零错配、零漏写——同帧重复条件 coalesce 只允许在“同 id 未写新值”时按规则覆盖，需把规则写成精确参考模型再断言）。
- 若 assertion 在某些合法激励下失败（例如 `cfg` 同字段写占用了个别拍使 drain 多延 1–2 拍），仍由 per-field `pend_id` 保证不写错槽；若要做到绝对不丢同字段跨帧事件，再把 `pend` 从“每字段单值寄存器”升级为**每槽 pending 位图 + 最新值数组**（面积代价大：`16×32×3` FF ≈ 1.5k FF，通常不值得，先用 assertion 证明可达性再决定）。

### 6.5 包 D：配置提交原子发布（`ev_up` 门控快路径服务）与单实现收束

1. **原子发布 `estab_en`（commit-publish，不改 `slow_cfg_adp` 字段顺序）**：
   - 现状风险：`slow_cfg_adp` 的 ADD 序列在 sel=5 就写 `state=1`（ESTAB），sel=6 的 `wscale` 还要等后续 `cfg_gnt` 才写（`slow_cfg_adp.v:91-101,198-224`），`ev_up` 在 `wscale` 的 `cfg_gnt` 拍（NBA 后一拍可见）才发出。也就是说 TCB 里的 `state` 会比“ADD 全部字段就绪（`ev_up`）”**提前若干拍**变成 1。期间后台扫描（`tcp_tx_frame` `scan_estab` 查 `rb_state`/`c_state`）若扫到该槽，可能把还没配完 `wscale` 的连接当 ESTAB 提前服务/装 RTO。
   - 首选小改（在 TX 侧加本地服务许可位图，不动 cfg 序列）：
     - 在 `tcp_tx_frame` 增加 `reg [N-1:0] estab_en` 位图：复位清 0；收到 **`ev_up` 提交事件脉冲（`cfg_up`/`cfg_up_id`，或 `scfg_ev_up` 通路，沿用 wrapper 已有 `cfg_up`/`cfg_up_id` 端口——`tcp_tx_frame` 已经有 `input wire cfg_up, cfg_up_id`（`tcp_tx_frame.v:64` 一带）且当前用于清 FIN/RST 标志！直接复用该端口，零新增端口！）** 时把 `estab_en[cfg_up_id] <= 1`；收到对应槽关闭/拆链信号（`DEL` 落地事件 / `ev_down` 通路，若 `cfg_up` 口只送 ADD 完成，则增加一个窄 `cfg_down`/`cfg_down_id` 或复用现有 state 清 0 的已核信号——实施时核对 `cfg_up` 端口的驱动源：wrapper `:3173` `.cfg_up(scfg_ev_up), .cfg_up_id(scfg_ev_slot)`，确认 DEL 侧可用 `scfg_ev_down`/`scfg_ev_down` slot 脉冲同步清位）时清 0。
     - 数据面服务门（`scan_estab` 门、数据帧 `start` 允许条件）除查 TCB `state`（或替代之）外，统一加 `estab_en[c]` 与 `epoch` 匹配。`estab_en` 是**本地触发器向量**，扇出清晰、读无跨模块组合链，还顺带减轻 TCB `rb_state` 读口负担！
   - **背靠背 DEL→ADD 窗口（历史 `:64-69` 注释专门警告过 70 拍间隔落入 256 拍扫描间隔内导致 `fin_sent_r` 残留）**：
     `estab_en` 的清位必须在 **DEL 提交拍/拆除开始拍** 立即生效（不等慢扫描看到 `state==0`），并且新会话 `ev_up` 置位时同时清掉该槽旧会话残留标志（现有 `cfg_up` 已在清 `fin_sent/rst_sent`，可同拍清理旧会话相关 latch/上下文 tag 并递增或匹配新 epoch）——保证 `DEL→ADD` 间隔无论 20 拍、70 拍还是 200 拍都不会继承上一会话的窗口/重传上下文。用定向 TB 扫间隔参数（10、30、70、150、300 拍）+ 随机槽号断言验证。
   - 备选（改 `slow_cfg_adp` 字段顺序把 `state` 放最后写）：会把 `upd_sel` 与 `tcb_idx` 的恒等映射改成显式 `case` 映射，需同步改 `tb_cfg_field_hold` 等测试期望字段序列，侵入面比 `estab_en` 方案大——**优先选 `estab_en` 提交位图方案**。

2. **单实现收束 `tcp_tx_frame`（消除 OVL/else 双文本漂移）**：
   - 现状：`rtl/tcp_tx_frame.v` 共 3,017 行，`ifdef TCP_TX_OVL` 大分支与 `else` 大分支两套实现（注释纯行占比约 37%），A13 只修了 OVL 支，串行支明确留洞（`A13_FIX_WINID_DESIGN:84`）；产品构建 `build_p7b_ku5p.tcl:44` 定义 `TCP_TX_OVL=1`，但大量单元 TB 默认支也在编译运行，维护双份实现已多次出现“修一边漏另一边”。
   - 新核策略：**只保留一份以现役产品 OVL 行为为准的规范实现**，用普通 `parameter`（或子模块参数）表达少量配置差异（如 `EPOCH_EN`、`PERSIST_EN`、`DRAIN_EN` 本来就是参数——沿用参数化，不再用 `ifdef` 复制整个模块体）。若过渡期为证明新规范实现与旧 OVL 支行为兼容，在验证环境里同时编译旧文件（从 git 归档 tag/目录只读引用）与新文件（改模块名后缀 `_v2` 放新目录）做**同激励差分 TB**，比对 `m_axis` 全部拍（`tdata/tkeep/tlast/tuser` 或 `tid`）、`upd_*`、状态/统计关键输出——先证明差分兼容或在有意的差异点逐项登记预期差异（例如有意消除的窗口串样差异），再切换新核构建指向规范实现。绝不继续维护两份各自演化的全文拷贝。
   - 顺带清理注释与常量契约：`tcb.v:13-18,154-160` 里历史 `0xBFFE`/`0xF000` 帽值与旧“53244”在飞注释已与现役 `WIN_CAP_5=0x8000`（`wrapper_p4.v:504`）不符，新核文件头统一写清当前真值来源与重算后的 `max_inflight + max_frame_bytes < ring_phys_size` 安全不等式（`RING_CAP` 同时传给 `tcb` 与 `tcp_tx_frame` 由单一 `localparam` 下发这一做法保留并推广到所有共享几何参数）。

### 6.6 关于 `retx_ram` / `tcb` 存储介质（BRAM/URAM/LUTRAM）的边界（中期选项，非首刀）

用户此前关心过能否用 BRAM/URAM 省面积而不伤延迟。结合本轮 DCP 事实给一个不踩坑的结论：

- **当前 URAM/BRAM 用量与位置**：0x63 全芯片 **RAMB36=82、RAMB18=54、URAM=17**。URAM 仅 17 块（`u_retx_pool` 占 16 + `u_mir_buf` 占 1），URAM 余量还很充足；BRAM36 大头在 `u_pcie_xdma`（36）与 `u_tcp_echo`（32，`u_tcp_echo2` 在本表 0 RAMB36 但大量 LUTRAM——综合映射不对称值得在 Phase 1 用 C1 配置单独核）。
- **`u_retx_pool`（16 URAM）在非 C4 单栈 profile 本来就不例化**；单栈内部 retx ring 若用 BRAM/URAM 而非 FF/LUTRAM，要看 `retx_ram` 实际推断形态（C4 共享池 `retx_ram #(.N(1))` 映射到 URAM288，每槽 2 URAM；其他配置形态可能映射 BRAM36 或分布式 RAM，Phase 1 各 profile synth 后出存储介质报告再定）。
- **TCB 本身（`u_tcb`+`u_tcb2` ≈ 4.4k FF、4.3k LUT）不是面积大头，它的价值是时序墙位置而非存储容量**。把 TCB 搬进 BRAM 能消 CE 阵列、并把布局聚到 BRAM 列，但：
  - `tcb` 现有 **4 个读口**（`ra` RX 组合读、`rb` TX 组合读、`win` 注册读、`rc` 轮扫组合读）+ 写口；真双口 BRAM 供不起 4 个独立读口，必须做**读口多副本（每读口一组 BRAM 副本，写广播到全部副本）**，写广播会把写扇出与一致性再次复杂化；且所有组合读口（`ra/rb/rc`）变同步读 **+1 拍延迟**，波及 `tcp_rx` `w5` 判读、`tcp_tx_frame` `rb_snd_*` 多处组合比较与扫描逻辑——这正是旧 guide L3d 也标了“中高”风险的原因。
  - 因此 **Phase 2 首选仍是 B1（每字段写口局部化的寄存器阵列）**：保留现有组合/1 拍读口语义（读口契约几乎不动），先把写侧 CE 锥治住；把 TCB-as-BRAM 多副本方案留到 B1 后仍因物理阵列布局导致紧链时的中期备选，并单独立项做读时序影响分析。

### 6.7 Phase 2 每个小包必须过的仿真生死门（预注册，少一门不合入）

任何触碰窗口门、TCB 写口、`tcp_rx` pending、`slow_cfg_adp`/`ev_up` 发布的小包，在构建前必须先过：

1. **定向单元门（新增机器判据 TB，负控修前必红）**：
   - A13 参数化矩阵（`tb_a13_param` 或收编后的正式版）：`anchor`、干净起点 `NCONN=8` RR/burst/sparse 多 seed、板级真 RTO 臂，以及 §8 诊断定位后的新回归臂；判据含 `hole`/`closed_stale`/`seq` 守恒与按源机会校正的活性判据。
   - `tcp_rx` pending 定向门（`tb_rx_pend_xconn` 收编版）：跨连接 `upd_gnt` 饥饿场景不错写槽、单连接提交序列等价（与对应基线版本按预期契约比对）；B1 后 `fend` 无旧 `pend` 重叠断言通过。
   - `tb_cfg_field_hold`（cfg ADD 字段呈现保持）与 FIELD-HOLD 负控（还原 bug 必须 FAIL）。
2. **既有核心回归**（沿用仓内已跑通的命令入口，机器判退出码 + 日志 OK 签名）：
   - `txdrop50`（0x30 写序错配的照妖镜：字节差 4,380/7,300 B 就是靠它抓的）、`p5_wrapper`、`p7b_chain`、OVL 门（`sim/p7b_stagec_tx/run_tx_ovl_gate.bat` 臂 A/B —— 注意若改动 OVL `win_open` 行为，检查 `tb_tcp_tx_ovl.v` 里是否有依赖“扫描偏斜造成已知误开”的旧期望阈值，像 `3874e521` 提交把 T5 阈值 20→1 那样的测试同步必须在提交信息里显式说明理由，不许静默改阈值糊弄）。
   - 全量仿真矩阵（现仓 41 项或更新后矩阵）+ **所有 profile 的 C 配置编译/elaboration 正负控**（非 C4 分支引用未声明 wire、宏拼错等历史坑必须重跑）。
3. **行为等价/差异台账**：每个小包写清“哪些信号/拍点预期逐拍不变（附 TB 逐拍比对证明），哪些是设计上有意的变化（列清单）”。凡声称“纯重构零语义变化”却拿不出差分 TB 证明的，一律按行为变更走完整回归。

---

## 7. 时序门、约束、构建与发布流程重构（防下一次“全局绿/族门盲/归档串轮”）

### 7.1 两种门分开命名、分开文档，永不混用

- **产品放行门（Product Release Gate）**：用于决定一个位流能否作为产品基线发布/烧入长期固件（含未来 QSPI 产品件）。门槛严格，含余量目标、全集写口覆盖、时钟交互/CDC/复位门、多实现分布稳健性与板级压力验证。
- **工程实验门（Engineering Experiment Gate）**：允许对“全局 STA 已过、但未过产品自定义余量族门”的位流（如 0x63）在**用户明确授权 + 双端互斥锁 + 预注册测试判据 + 可回退基线**下做 JTAG 易失烧录，回答特定科学/工程问题。烧录脚本与归档目录必须打上显眼标签（例如 `EXP_ONLY__STA_FAMILY_FAIL`），`README`/`MANIFEST` 与汇报中每次都写明“实验件，未过产品放行门”。**禁止把工程实验门通过写成“产品位流通过”**，也禁止为了让实验件过门而临时调低 `P11_STA_MIN_NS` 后把日志里的 `P7B_VERDICT=OK` 截出来宣传（`P7B_VERDICT=OK` 只代表脚本内设定的阈值过了——参数一改它就说 OK，这就是 0x2F 时代 `-6.456 ns` 也能拿 OK 的同类教训：`build_p7b_ku5p.tcl:942-943` 注释自己记录过这个坑！）。

### 7.2 产品放行时序余量门（候选数值，需用户/TL 预注册确认后用于新轮次）

1. **基本全局 STA 硬门（保留现有正确部分）**：Design Timing Summary 表值 `WNS > 0`、`setup_fail == 0`、`hold_fail == 0`、`PW_fail == 0`（保留 `build_p7b_ku5p.tcl:945-994` 解析 Design Timing Summary 12 列表而不是第一段 `Setup:` 的做法，以及 `bat` 的 rc+文本双判据）。增加 **DP 时钟组 `g_hw.clk_out0` 单列 WNS 门**：不得只看全局表（0x4C 时代全局 WNS 在 `pcie_axi_aclk` 而 DP 是另一值的历史教训）——直接对 `-group [get_clocks ...]` 或按路径 group 属性查 `g_hw.clk_out0` 域 WNS 并打印。
2. **候选余量预算目标（工程预算值，不是 AMD 器件强制值；预注册进新 profile 的门，不追溯旧轮）**：
   - **全局 WNS ≥ +0.10 ns**（6.4 ns 周期的 ~1.6%），**DP 组 `g_hw.clk_out0` WNS ≥ +0.15 ns**（约 2.3%，沿用旧 guide `:122` 与 handoff P0 已定过的 DP 目标方向）；
   - **全局 WHS ≥ +0.03 ns**（脱离 hold 修复阈值 0.010 的纯贴线区；0x63 当前 0.010 是工具阈值 floor，若后续结构改动让布线少做边缘 hold 修复，WHS 目标促使 router 或布局留出更稳的 hold 间隔；若实践中 Vivado hold fix 始终修到 ~0.010–0.02，则评估 hold 目标按 `min hold ≥ 0.02` 或保持 0 违例 + 关键 TCB CE hold ≥0.05 定向要求——**先用 2–3 轮实测校准这个候选值再锁进硬门**，不硬套造成无意义 fail）；
   - **近零余量端点带控制**：例如要求 setup slack `<0.05 ns` 端点数 = 0（0x63 有 12 个），`<0.10 ns` 端点数低于预注册上限并全部落在非 TCB CE 域；每轮固定报告 `<0.05 / <0.1 / <0.2` 三档端点数作趋势指标（沿用本轮 `setup_hist` 方法）。
3. **TCB 写口全集门（替换 13 组手写 `from` 族清单，修掉“族 min 0.048 > 全局 WNS 0.046”盲区）**：
   - 直接收集本配置实际存在的所有 TCB 写目标寄存器：
     * `u_tcb` / `u_tcb2`（新核按实例名列表显式枚举并断言数量 == profile 合同栈数）中 7 个字段阵列对应的寄存器单元 pins：`/CE`（时钟使能）与 `/D`（数据输入）；
     * 需要时可把重传/游标直接写使能关键寄存器（如 `retx` 相关 `we`）另列分组，但 TCB 7 字段 CE+D 是必查全集。
   - 对 `/CE` 集合与 `/D` 集合分别运行 `get_timing_paths -to $pins -delay_type max`（setup）与 `-delay_type min`（hold），硬判：
     * pins 数非空且等于预期理论数（例如 N 槽 TCB 每字段位数总和 × 实例数 —— 用 `llength` 与配置参数算期望值比对，若含 physopt 复制出的额外寄存器使 pin 数变化，则断言 `>= 理论基数` 且打印差值，绝不允许 `0 pins` 静默 PASS）；
     * `setup` 最小 slack ≥ 预注册 TCB 写余量阈值（建议候选 **≥ +0.10 ns** 起步，随 profile 实测标定）且违例端点 = 0；
     * `hold` 最小 slack ≥ 预注册阈值（候选 **≥ +0.03 ns**）且违例端点 = 0；
     * **交叉一致性断言**：该全集查询得到的最小 setup slack **必须 ≤（等于容差内）全局 `g_hw.clk_out0` 域最小 TCB 写路径 slack**——更重要的是每轮固定打印 `全局 WNS` 与 `TCB_CE_MIN`/`TCB_D_MIN` 并列，若出现 `全局 WNS < TCB_MIN - 0.001`（像 0x63 的 0.046 vs 0.048）就直接标 `COVERAGE_GAP_SUSPECT` 报警并列出全局 WNS 路径宿主！这道自检能自动抓住任何未来再漏模式的 bug。
   - 同时输出按字段（`rcv_nxt/snd_nxt/snd_una/rcv_wnd/snd_wnd/state/wscale`）和按源模块分类的 top-5 最差路径清单（附源/宿全名、级数、logic/route 延迟与比例、关键高扇出网 fo 值），方便一失败就能定位到字段和写者，不用另写临时 Tcl。

### 7.3 时钟交互、约束完整性、CDC 与复位硬门（补上 §3 的盲区）

1. **时钟交互门（硬卡 `Timed (unsafe) == 0`）**：
   - 构建脚本已生成 `p7b_ku5p_clkinteract.rpt`（`build_p7b_ku5p.tcl:919`）却从不读它。在 `build_p7b_ku5p.tcl` 内用 Tcl 直接生成机器可读判定或解析该报告：
     * 统计报告中标 **`Timed (unsafe)`** 的行/时钟对，硬门要求 **= 0**；
     * 统计 `No Common Node` 且非 `False Path`/`Clock Groups`/`Ignored` 的时钟对（即 §3.1 那类被误当同步的异步钟），硬门要求 **= 0**；
     * 对 `Timed` 跨时钟路径（Inter Clock Table 中列出的非 false 对，如 0x63 有 3 对 GT/PIPE 相关时钟，WNS 5.056/2.857/2.841）做**精确时钟对集合白名单**比对：只允许预注册列出的已知相关时钟对（带周期/来源说明），**出现任何新增 timed 跨钟对即 FAIL**——这样未来再有模块把异步信号误接到另一钟域导致形成新的 timed pair，构建当场就红。
   - 负控必测：在测试副本 XDC 中删掉一条应有的异步分组（模拟 `gtrefclk0` 误并组或漏分组），确认新门以对应签名 FAIL。
2. **Methodology Critical 硬门**：`report_methodology` 当前只被 Vivado 在 bitstream 流程里自动生成报告文件（`wrapper_p4_methodology_drc_routed.rpt`），构建门从不读。显式在脚本里 `report_methodology -file ...` 并用 Tcl `get_methodology_violations`（或解析报告头计数表）统计 **`Severity == "Critical Warning"` 的 violation 数**：
   - 目标 = **0**（先修掉 `TIMING-7` 后，`TIMING-7` 自然归零）；
   - 若个别规则确属厂商 IP 已知误报需要 waiver，必须**在 XDC/脚本中用 `create_waiver` 或版本化精确白名单（rule ID + 具体实例/端口对象全名 + 理由 + 审批准日期）显式列出**，并按 waiver 文件 SHA 入 manifest；**禁止用 `report_methodology -no_waivers` 之外的含糊 grep 放行**。同时对关键 Warning（如 `LUTAR-1` 自研域、`TIMING-9/10`）设白名单集合门（白名单外 = 0）。

3. **`report_cdc -details` 白名单硬门真正落地**（兑现 `app8_cdc/DESIGN.md:480,607` 写了但没进 `build` 的门）：
   - 在 `build_p7b_ku5p.tcl`（impl 完成后、bitstream 放行判定前）运行 `report_cdc -details -file <run私有路径>`，由 Tcl 或调 Python 解析器（独立 `.py` 脚本，bat 检查其退出码）做判定；
   - **白名单条目结构**：`{规则ID, 适用 profile, 源实例/glob 模式（限定深度、禁全通配）, 目的实例/引脚模式, 允许的 CDC 类别集合（如 LUTRAM FWFT data / 2FF ASYNC_REG / handshake MCP），允许时钟对集合，期望最小/最大计数界，设计文档锚点}`。
   - **判定规则**：
     * 报告里每一条非 Info/已豁免行（或所有行都分类，白名单外的全部列出）必须能唯一归入一条白名单规则，否则计 `UNMATCHED_CDC` —— `UNMATCHED_CDC > 0` 即 FAIL；
     * **白名单每条规则的命中数必须落在 `[min,max]` 区间内**：命中 0 条也 FAIL（`WHITELIST_STALE_OR_EMPTY`）——防“改了实例名导致白名单空匹配、实际路径已变成别的形态”的静默失效；计数大幅超出 `max` 也 FAIL（`WHITELIST_EXPLODED_FANOUT`）——防一根控制线新多出几千扇出被宽白名单吞掉；
     * `CDC-2` 与 `CDC-5`（缺 `ASYNC_REG`）原则上**不允许进长期白名单**——先按 §3.2 清单补 `(* ASYNC_REG = "TRUE" *)` 把 6 条修到 0；在修复前的过渡轮若必须跑，临时白名单必须带显式 issue 编号与清理截止轮次，且打印 `TEMP_WAIVER_ACTIVE` 醒目警告；
     * 对 LUTRAM FWFT 数据通路类（`u_ev/u_rx/u_txcdc` RAM 读出到消费者），白名单模式限定到**具体 RAM 实例数组与已核的消费者寄存器/CE 范围**（如只允许到 `u_core` 的数据/状态寄存器 D 与已审 CE，若发现 RAM 读出连到新的控制状态机未审 CE 则不计入宽白名单——用目的信号名后缀白名单收紧，例如只允许 `*_data*/dout` 或明确审过的寄存器名，把 `up_lat` 等单独列明并附 `!empty` 门证据）。本轮对 `u_rx` 840 条目的 CE 构成还没逐行核完（§3.2 标【待核】），**在核完 `u_rx` 与 `app_multi8` 消费门之前，不能把全部 4,797 条一次性写进生产白名单**。
   - **负控必测**：① 在网表副本中插入一条未白名单的裸跨域线 → 门必须 FAIL；② 把白名单里某个 RAM 实例名改错 → 必须报 `WHITELIST_STALE_OR_EMPTY` FAIL。

4. **约束完整性与时钟对象卫生**：
   - 保留 `bat:82` 的 `12-4739`（约束空对象被静默丢弃）硬门与 DRC `12-4739`/隐式网门；
   - `check_timing` 的 `no_input_delay/no_output_delay` 端口名清单与预注册集合做**精确集合比对**（不只比数量 3/7——改两个端口互换数量不变也能漏）：列出 3 个无 input delay 与 7 个无 output delay 的具体端口名（本轮报告在临时 `timing_summary_minmax.rpt` 前 115 行只给了计数，端口名在 verbose 列表里——§8 收尾用只读小查询打印端口名清单补档），白名单按端口名逐个说明理由（UART/LED/SFP 控制/异步复位内部同步后豁免），新增无约束 IO 即 FAIL。
   - 处理 `XDCC-7`（`gtrefclk0` scoped clock 被覆盖）与同名 `_1` 双时钟对象：明确 `pcs64` IP 自带 `pcs64.xdc` 与本工程 `ku5p_p7b_gt.xdc:30` 的重叠关系——要么不在 `ku5p_p7b_gt.xdc` 重复 `create_clock`（改为显式 `set_property` 或引用 IP 已建时钟对象做组约束），要么确认覆盖是有意为之并去掉 IP 内冲突/用 waiver 显式说明；目标是消除“同一物理引脚两个 clock 对象名带 `_1`、约束作用域混乱”的土壤（但注意改 `gtrefclk0` 定义方式会影响 `-include_generated_clocks gtrefclk0` 的匹配结果——**必须与 §3.1 时钟分组改造同一轮做全时钟网络 diff**，不可单独随手删一行 `create_clock`！）。

### 7.4 构建归档、位流隔离与并行安全（修 §3.6 三个结构坑）

针对 `run_build_p7b_ku5p.bat` 与 `build_p7b_ku5p.tcl` 的未来修改方案（**本计划本轮不改它们**，由授权轮在隔离分支/或经用户批准的本仓脚本修改实施）：

1. **统一出口归档函数（消灭提前裸 `exit 1`）**：
   - 在 `build_p7b_ku5p.tcl` 写一个 `proc p7b_finish_and_archive {ok verdict detail} ...`，所有 PASS 和 FAIL 分支（`:1003,1069` 等 `TIMING_FAIL`/`STA_FAMILY_FAIL` 以及前面的 `SYNTH_FAIL`/配置错等能归档处）统一调用它：
     ① 创建本轮唯一不可变目录 `_proj_10g/notes/p7b_build_archive/<BID>_<yyyymmdd_hhmmss>_<runid>/`（**目录名直接含 `BID`**，不再只是时间戳！）；
     ② 若时序/族门失败，把 `impl_1/wrapper_p4.bit` 移入（或拷入）该目录下的 `quarantined/wrapper_p4_<BID>.QUARANTINED.bit` 并从 `impl_1` 删除普通 `.bit` 以防误烧（保留 quarantined 原件永不丢）；
     ③ 拷贝当轮 `wrapper_p4_routed.dcp`、`synth.dcp`、`board/p7b_ku5p_*.rpt`、`impl_1` 关键报告、`runme*.log`、本轮 `build.log` 到该目录；
     ④ 写 `MANIFEST.json`（字段见下）与全文件 `SHA256SUMS.txt`；
     ⑤ 打印 `P7B_VERDICT = <verdict>`、`P7B_ARCHIVE_DIR = <本轮真目录>`、`P7B_BIT_SHA256 = <本论 bit/quarantine sha>`，再 `exit 0` 或 `exit 1`。
2. **`MANIFEST.json` 必填字段（事后任何 agent 一看就知道这份归档是什么）**：
   `archive_kind`（`post_build_self` vs 旧的 `pre_build_prev`）、`bid`、`build_tag`（期望 BID）、`git_head`、`git_dirty_summary`（关键源文件 sha256 列表，比 git dirty 布尔更硬）、`verilog_defs`、`P11_env`（`P11_CFG`/策略/`P11_STA_MIN_NS`/`P11_HLS_VARIANT` 等全录）、`hls_variant_dir` 与网表哈希、`routed_dcp_sha256`、`bit_sha256`（若过 bit 生成）、`quarantined`（布尔）、`timing`（全局 WNS/WHS/三失败数、DP 组 WNS、全 TCB CE/D min、各字段 min）、`clock_gates`（`timed_unsafe_pairs`、`no_common_timed_pairs`、新 timed pair 白名单差集）、`cdc_gate`（白名单通过/失败计数、临时 waiver 数）、`methodology_critical_count`、`archive_time`。
3. **pre-archive 保留但不再冒充本论结果**：
   - `bat` 的 pre-build 抢救块保留（防止 Vivado 崩溃没走到 `p7b_finish_and_archive` 导致上一轮 DCP 被 `create_project -force` 抹掉），但输出文案改为 **`PRE_ARCHIVE_PREV_BUILD_PREVIOUS_ROUND = 1` / `PRE_ARCHIVE_SAVED_DIR = ...` / `NOTE_THIS_IS_PREVIOUS_RUN_NOT_CURRENT_BUILD`**；归档子目录名改为 `prev_<stamp>_<源报告BID若可解析>` 或 manifest 标 `archive_kind="pre_build_prev"`。
   - 外部 `run_build_0xXX.bat` 重定向日志时，把 pre-archive 输出单独重定向到 `<BID>_pre_archive.log`，正式构建 stdout 单独存 `<BID>_build.log`（或在汇总行显式区分），不再把 pre-archive 的 `ARCHIVE_DONE` 混在正文最前面误导读者。`run_build_p7b_ku5p.bat` 末尾仍以本轮 `P7B_VERDICT`、rc、隔离位流存在状态出统一的 `BITSTREAM-OK` 或 `BUILD-GATE-FAIL`（现有 `:105-114` 保留并加 `MANIFEST.json` 存在检查）。
4. **构建互斥锁与目录隔离**：
   - `run_build_p7b_ku5p.bat` 使用固定工程名 `p7b_ku5p_prj` 和固定 `board/p7b_ku5p_*` 文件 ⇒ **必须加本机构建互斥锁**（bat 或包装 Python 脚本原子锁），防止两个人同时 `call run_build_p7b_ku5p.bat` 互相 `create_project -force` 清空对方工程、覆盖 `p7b_ku5p_stdout.txt`。
   - 若开发组确需**多 lane 并行构建**（此前 0x44–0x48 或策略 lane 提过并行）：**每条 lane 必须在完全独立的目录/worktree 里跑**（各自独立的 `vivado_prj` 路径、独立 `board/` 报告目录或各自 checkout，且不要共享同一个 `build_p7b_ku5p.tcl` 里的 `script_dir` 输出路径——因为 `build_p7b_ku5p.tcl:948` 把 `p7b_ku5p_timing.rpt` 写进 `script_dir`（`board/`）！共享同一个 `board/` 目录跑并行构建，**即使 `vivado_prj` 不同，也会在 `board/p7b_ku5p_timing.rpt`、`board/p7b_ku5p_stdout.txt` 上互相覆盖**！）。这条是一个**极重要的新发现细节**：构建 tcl 把报告写在 `${script_dir}`（`board/`）下（`build_p7b_ku5p.tcl:948,916-918`），所以只改 `-project` 路径**不能**隔离并行构建输出——并行 lane 必须用独立 `script_dir` 副本（独立目录放 tcl/xdc）或改造 tcl 支持 `P7B_REPORT_DIR` 环境变量指定独立输出目录（推荐后者：加一个 `P7B_OUT_DIR` 环境变量，默认保持 `${script_dir}` 行为不变，所有 `report_* -file` 与 `ts_report` 读取统一用 `out_dir`——未来授权改码时一次性把 `:916-918,948` 统一到 `out_dir`，并在 bat `:44-65,73-103` 同步引用 `P7B_OUT_DIR`，单变量改完测串行默认路径逐字不变再开并行）。同时遵守本仓纪律：**xsim 与 Vivado 不并行**，以及机器 CPU/内存预算内控制并发度（本机 64GB RAM 实测充足，但多 Vivado route 各吃多核会互相拖慢并改变 physopt 多线程非确定性风险——**构建确定性要求 `general.maxThreads` 固定并写入 manifest**：本轮 DCP 打开时 Vivado 提示 `general.maxThreads` 与 checkpoint 非默认值不一致，说明原构建脚本/工程显式设过非默认线程数，查 `runme` 或构建 tcl 里 `maxThreads` 设置并在文档/manifest 固定它——多线程 physopt/route 线程数不同可能影响确定性复现，这也是为什么“同输入位级复现”必须连同工具版本与线程参数一起记录！）。
   - 验证增量知识：顺带查一下 `maxThreads` 在哪里设（实施/审查时一条 grep `maxThreads` 核实并记录到 manifest），别把“同 RTL 同策略”漏掉线程参数这个隐含输入。

### 7.5 替代“策略抽奖与大 pblock”的收敛方法学

1. **主攻顺序**：剖面精简（Phase 1，砍不需要的实例与槽数/宽度）→ 写口/窗口属主结构（Phase 2 包 B1/A1）→ 再按上述新门测时序与余量分布。**每一步都在无硬 pblock、干净约束下测真实结构收益**，不再用策略臂硬盖结构病。
2. **pblock 负先例明确归档（纠正旧 guide L0-1）**：
   - 旧 `KIMI_DP_TIMING_GUIDE_20261206.md:50,110` 把“pblock 圈 TCP 簇”列为 L0 首选；但后续实测：
     * `ku5p_p7b_app8.xdc`（`P11_APP8_PBLOCK`）在 0x34 实测 WNS **−0.644**（vs 无 pblock −0.337，`build_p7b_ku5p.tcl:535-542` 注释记录）→ 默认关闭；
     * `ku5p_p11_a2pblock.xdc` / 0x5A 硬圈实验 WNS **−1.172**、DP setup 失败 **13,275**（`A2_L1_20261206.md:99-114`，圈外逻辑绕行更差）→ `P11_A2_PBLOCK` 默认也关（`build_p7b_ku5p.tcl:559-563`）。
   - 结论：**默认不圈大 pblock**。只有在新核结构定型后，若某个明确的小簇（例如单个 `tcb` 字段寄存器行与其紧邻 CE 译码，或 URAM/BRAM 列固定资源）需要物理约束辅助局部性，才做**单变量小范围 pblock 实验**，跑预注册判据（对比无 pblock 的 WNS/族 min/失败端点数/布线长度），失败即关。
3. **扇出与复制控制**：优先用 RTL 显式结构或稳定的综合属性（对跨模块宽控制信号拆分成有语义的局部寄存器副本），少依赖写死内部综合网名的 `MAX_FANOUT` XDC（如 `ku5p_p11_tcbfanout.xdc` 绑死 0x59 特定网名，换 RTL/策略后名字不存在或含义漂移，文件头 `:11-12` 自己也警告“必须与 F7 树一起用”）。任何保留的网表名 XDC 必须有“对象数量/名称非空 + 无 `12-4739`”检查（现有 bat 的 `12-4739` 门覆盖了空 `get_nets` 类告警，但还要确认 `get_nets` 拿到正确对象而非错配别的网）。
4. **增量布局/布线（Incremental Implementation）作为精修工具而非救命稻草**：
   - 当新核已有**高余量基线 DCP** 后，对后续小 RTL 修（如改 1 个寄存器使能/小状态位）可试验以该基线 DCP 为参考的增量布局/布线，复用大部分摆放以减少全局重掷抖动。
   - **诚实边界**：本轮未在本工程实测 Vivado 2025.2 增量编译接入与收益；实施前先查本机 Vivado 帮助与 UG904 核实非工程/工程模式对应命令与适用条件（增量通常要求参考 DCP 与当前网表变化比例在工具支持范围，且往往更适合非工程 `opt/place/route` 自定义流或工程 incremental 属性——本仓 `build_p7b_ku5p.tcl` 用的是 `create_project` + `launch_runs impl_1` 工程流，接入增量需要设置 impl run 的 incremental checkpoint 属性并单独验证确定性）。先在 2–3 个小改动样本上对比“全量 vs 增量”的 WNS/TCB min 分布，证明确有收益再进流程；不能假设增量一定提升余量。
5. **综合 directive 的副作用实测评估**：0x5C 与 0x63 都用 `Flow_PerfOptimized_high`。该 directive 偏性能控制集优化，而 methodology 同时有 `ULMTCS-1`（4,405 控制集超指南）和自研多组 `LUTAR-1`。后续在 Phase 1 profile 上做一次单变量对比（默认 synth directive vs `Flow_PerfOptimized_high`），同时记录：WNS/全 TCB min、控制集数、LUT/FF/BRAM 面积、`LUTAR-1` 条数——用数据决定产品 profile 的合成 directive，不盲从标签名。

### 7.6 旧文档与注释勘误/取代清单（本计划不改旧文件，集中在这里声明取代关系，防后人照旧件施工）

| # | 旧位置 | 旧表述/问题 | 本计划取代结论与依据 |
|---|---|---|---|
| 1 | `_proj_10g/notes/KIMI_DP_TIMING_GUIDE_20261206.md:50,110,125` | L0-1 推荐 pblock 圈 TCP 簇，§6 把 pblock 放第一优先级 | **取代为默认无硬 pblock**；0x34（`build_p7b_ku5p.tcl:535-542`）与 0x5A（`A2_L1_20261206.md:99-114`）pblock 实测均为大幅恶化负先例（§7.5） |
| 2 | 同件 `:72-74,95`（§2 配套与 3c） | “`tcb.v` 已是参数化 N，wrapper 显式传参即可，改动小” | **证伪取代**：槽数写死在端口位宽（`tcb.v`/`app_ctrl.v`/`tcp_tx_frame.v`/`tcp_cam.v`）、`[0:15]` 数组、扫描 `4'd15` 回绕、`slow_cfg_demux`/`retx_pool` 槽上限；且超时/RTO 公式含 `×256` 扫描轮拍数，裁槽不改时间常数会把 RTO 缩短数倍（§5.6） |
| 3 | 同件 `:93`（L3a 写者分区表）与 `:134-135` | 写“`snd_nxt/snd_una → TX`”、“`state` 被 `rx/cfg/tx` 都写”等，并自注未逐字段核对 | **以本计划 §6.3A 核准矩阵为准**：TX 只写 `snd_nxt`（sel 1）；RX 写 `rcv_nxt/snd_una/snd_wnd`（sel 0/2/4，**不写 `rcv_wnd`**）；`rcv_wnd`（sel 3）只有 cfg+fc；`state`（sel 5）只有 cfg+fc（TX/RX 都不写）；`wscale` 只有 cfg |
| 4 | `A13_FIX_WINID_DESIGN_20261219.md:53,59` | G1 修后期望写死 `closed=0`，且 TB 靠肉眼读 | **判据修正**：修后 `closed=3` 全是 `dw=0,cap=0` 的 RTO/重传触发（`closed_stale=0`），并非 stale 漏放；机器判据应查 `closed_stale=0`、`step1460/maxexc` 不爬、活性（`kimi_a13_verdict.py xsim-crawl` 已落地） |
| 5 | 同件 `:81-83` | “「第一漏」的起点（干净跑…）仍未从板级/结构上闭环；本修按样本归属无效不放行…（待板级验证）” | **xsim 模型层已大幅补强、板级仍未证**：原 TB 因 `NCONN=4`/`INIT_EXC=3` localparam 未覆盖干净起点 8 连；放开到 `NCONN=8, INIT_EXC=0` 后修前在干净起点复现 `CLOSED_STALE`→`+1460` seq 空洞与连接落后，FIX 在 9 组干净起点臂全过（详 §8）；但 FIX 在特定“随机突发+`tready` 反压+20ms RTO”组合臂仍出现活性/吞吐异常（§8 给诊断与定性），**因此板级 8×2920 实验（Phase 0C）不可省** |
| 6 | 同件 `:100`“归档时间戳为构建起点，捕获构建前残留报告”；`build_0x63_stdout.log:1-3` 指到 `20261219_192818` | 现象记录正确但未解释机制；`20261219_192818` 是 0x62 报告 | **机制已查明**：`run_build_p7b_ku5p.bat:9-70` 是**下一轮构建前的上一轮抢救归档**，不是本轮构建后归档（§3.6）。真 0x63 归档为 `20261219_205000_0x63`（17 项 SHA 全 OK）；`wrapper_p4_0x63.bit` 与该 DCP 重出 bit 仅差 7 个头部时间戳字节，同源已证（§1.2） |
| 7 | `tcb.v:13-18,154-160` 注释；部分旧设计文 | 写现役帽 `0xF000`/历史 `0xBFFE`、旧在飞安全数 | **以单一参数真值源 `WIN_CAP_5`（当前 `wrapper_p4.v:504` = `0x8000` = 32,768 B）为准**，新核按该值与物理 ring 尺寸重算安全不等式并清理过期注释 |
| 8 | `ku5p_p7b_cdc.xdc:18-22` vs `:36-39` | 注释说 CDR 恢复钟 `rxoutclk` 与 `txoutclk` 物理无关；XDC 却把含 `rxoutclk`/`txoutclk` 的全部 `gtrefclk0` 生成钟放进同一 clock group | **实现与注释冲突**：导致 `txoutclk_out[0]_1 → rxoutclk_out[0]_1` 64 条 `Timed (unsafe)`（W20/W21 跨域采样，§3.1）。改组须先普查跨钟路径并配 `Timed(unsafe)==0` 门，不许直接加 `false_path` 糊住 |
| 9 | `app8_cdc/DESIGN.md:480,607` | 规定 `report_cdc -details` 白名单门且“白名单外即 FAIL” | **设计有要求、正式构建未落地**：`build_p7b_ku5p.tcl` 与 bat 中无 `report_cdc` 判定；按 §7.3 落地并配正/负控 |

---

## 8. 第一步实证结果汇总（xsim / 官方回归 / 判据自测）

> 本节只写**实际运行完成并留有原始日志/JSON** 的结果；每条结论标明证据级别与边界。所有仿真都在系统临时目录执行（不在 `sim/` 或仓库工程目录编译/运行），只把小型 `xs.log`、汇总 JSON/TSV 与 verdict 存回新建目录 `p11_a1a4_20261206/kimi_step1_20261220/raw/`。**本节早期方法试错（xvlog `-d` 语法坑、宏 `ifdef` 语义坑、测试脚本比较格式坑）全部单独留档并写明，绝不与正式数据集混算**；正式结论所引用的数据集路径在每小节开头写明。

### 8.1 研究工具链踩坑与防复踩记录（诚实留档，方便后人复跑）

1. **`xvlog` 值宏传参坑（Vivado 2025.2 Windows）**：命令行写 `-d NAME=VAL`（`xvlog.bat` 经 `cmd` 调用）会被启动器在 `=` 处拆开，报 `ERROR: [XSIM 43-4316] Can not find file: 4`（`P7B_TL_LEDGER` 曾记录此坑）。实测 `-dFOO=4` 又被当成未识别的长选项 `--dFOO`；**可用形式是 `-f opts.f`，文件内逐行写 `-d NAME=VAL` 与源文件路径**（已用最小用例实测 `rc=0`）。
2. **`$finish` 调度竞态**：多个 `always` 块同时满足 `cyc == CY_MAX` 时，先执行 `$finish` 的块会终止仿真，导致其它块的 `$display` 不输出。修法：所有汇总打印在 `CY_MAX` 完成，`$finish` 延后到 `cyc == CY_MAX + 2`。
3. **`ifdef` 与“值为 0 的宏”**：`` `ifdef MACRO `` 只看宏是否**被定义**，传 `-d MACRO=0` 时 `ifdef` 仍为真。4 象限实验首轮因此在 `O0` 象限误传 `A13_WND_FIRST=0` 导致 `O0` 实际走了 `W1` 分支；**被我设置的对照臂一致性检查当场抓住**（`BASE_O0` 读数与已归档 `BASE` 不一致）。正式重跑改为**`O0` 完全不定义该宏**，并加入硬性自动断言：所有 `O0` 象限的四项核心指标元组必须与已归档干净矩阵**逐项相等**，不等立即中止。第一轮误标数据单独留在 `raw/xsim_pairorder_attempt1_ifdef_bug/`。
4. **Python 在 Windows 的编码细节**：含中文的 `.py` 用 Write 写成 UTF-8 文件直接运行（默认 UTF-8），不用 `python - <<PY` stdin（stdin 默认按 GBK 解码导致中文字面量乱码）；`git show` 内容用 `subprocess.run(..., stdout=PIPE)` 字节读取（`text/universal_newlines` 默认 locale GBK 会在 UTF-8 中文注释上抛 `UnicodeDecodeError`）；比对十六进制打印字段用 `int(s, 16)`（`%08x` 对 16 位信号补成 8 位十六进制字符），比较工作树与 git blob 内容注意 CRLF/LF 规范化。修正后各脚本均取得 `RC=0` 并完整复核。

### 8.2 判据脚本与自测状态

- `kimi_a13_verdict.py`：`self-test` 通过（`SELF_RC=0`），覆盖合成 PASS、`mism>0` 漏判陷阱修复、爬行 `max_exc` 超限、tcpdump 丢包判 INVALID(exit 2)、`climb` 漏连接判 FAIL、端口交叉不匹配判 FAIL；并对真实历史日志判词正确：`A13_CLIMB_20261219`（`mism` 百万级、`max_exc` 143k–188k）判 **FAIL**，`g1_crawl15_fixed.log` 判 **PASS**（`rows=4, stat_frames=1232, tot_starts=1204, max_exc=4380, closed_stale=0`）。
- `kimi_a13_verdict.py` 还被 `run_xsim_ab.py` 直接作为 xsim 参数矩阵的外部独立判据调用（不信任 TB 单方面 PASS）。

### 8.3 干净重跑 30 轮 A13 参数化 A/B 矩阵（正式数据集：`kimi_step1_20261220/raw/xsim/`）

**方法与单变量边界**：
- DUT A/B 单变量精确：`BASE = git blob 3874e521~1:rtl/tcp_tx_frame.v`（197,362 B），`FIX = git blob HEAD:rtl/tcp_tx_frame.v`（198,139 B）——`git log 3874e521~1..HEAD -- rtl/tcp_tx_frame.v` 确认两点间只有 `3874e521`（A13 `win_id` 归属修）一个提交，端口表零差异（工作树 `tcp_tx_frame.v`/`tcb.v`/`tcp_rx.v` 均 `git diff --quiet HEAD` rc=0 内容干净，CRLF 仅换行差异不影响从 git blob 取出的编译文件）。共享文件 `tcb.v / fifo_sync.v / checksum16.v / retx_ram.v` 同一批编译，哈希全记录在 `raw/xsim/meta.json`。
- TB = 新建参数化 `tb_a13_param.v`（不修改原 `tb/tb_a13_crawl.v`）。关键参数：`RING_CAP(WIN_CAP)=0x8000`、`WIN_INIT=2920`（2 MSS）、`RCVBUF=2920`、`ACK_DLY=1500`、`DRAIN_DLY=2000`、`PERSIST_EN` 按臂设定。修正了原 TB 的四处盲区：① 无丢包链路上直接监测**线侧 seq 空洞 `f_seq > prcv`（`hole_all` 全程、`hole_late` 结算后 `cyc>=20,000`）**；② `closed` 拆出 `closed_stale`（归属错）、`cls_infl`（`dw>0`）与 `cls_dw0`（`dw=0,cap=0` 的 RTO/重传触发）；③ 加**逐连接活性**（`prcv` 相对初始 ISN 的前进量 `prog`，统一阈值 `MIN_PROG = 8×2920 = 23,360 B` 同时传给 TB 宏与外部脚本，防 TB 默认阈值与外部判据不一致）；④ 当打开 `tready` 反压时，帧解析严格按 `m_tvalid && m_tready` 计拍（原 TB 只在 `tready` 恒 1 下写 `if (m_tvalid)`）。每条日志同时跑 `kimi_a13_verdict.py xsim-param` 独立复核。
- 快 RTO 层：`RTO_LIM=16`（标称 ≈4,096 拍 ≈26 µs，沿用原 TB 缩放），`CY_MAX=1.2M` 拍。板级真 RTO 层（`brto`）：`RTO_LIM=12207`（板 `DP_156MHZ` 默认，≈20 ms，`tcp_tx_frame.v:263`），`CY_MAX=4.2M` 拍（≈26.9 ms）。`PERSIST_EN=1` 的快层臂为让退避多档在短仿真内走到，显式把 `PS_BASE=64 / PS_MAX=1024`（单位 = 扫描 tick ≈256 拍，`tcp_tx_frame.v:341,480-489`；**首档 probe 间隔 `Reload(0)=RTO_LIM` 不取 `PS_BASE`**——源码亲证首档用 `RTO_LIM`）。每轮机器判 PASS 条件 = `closed_stale=0`、`hole_late=0`、（`INIT_EXC=0` 时 `hole_all=0`）、`stat_frames>0`、每连接 `prog>=23,360`。

| 配置臂（统一活性阈值 `MIN_PROG=23,360`） | BASE 判词 | BASE frames / hole_late / min_prog | FIX 判词 | FIX frames / hole_late / min_prog | FIX hole_all / closed_stale |
|---|---|---|---|---|---|
| `anchor_i3_rr_p0`（原 G1 参数 `INIT_EXC=3,N=4`） | FAIL | 4316 / 3627 / 127020 | PASS | 1232 / 0 / 443840 | 0 / 0 |
| `clean8_rr_p0`（干净起点 8 连 RR，persist 0，快 RTO） | FAIL | 5610 / 1229 / 46720 | PASS | 2471 / 0 / 449680 | 0 / 0 |
| `clean8_rr_p1`（干净起点 8 连 RR，persist 1 快阶梯，快 RTO） | FAIL | 5610 / 1229 / 46720 | PASS | 2471 / 0 / 449680 | 0 / 0 |
| `clean8_burst_p0_s101` | FAIL | 3430 / 803 / 80300 | PASS | 518 / 0 / 45260 | 0 / 0 |
| `clean8_burst_p1_s101` | FAIL | 3430 / 803 / 80300 | PASS | 518 / 0 / 45260 | 0 / 0 |
| `clean8_burst_p0_s202` | FAIL | 3451 / 863 / 81760 | PASS | 529 / 0 / 51100 | 0 / 0 |
| `clean8_burst_p1_s202` | FAIL | 3451 / 863 / 81760 | PASS | 529 / 0 / 51100 | 0 / 0 |
| `clean8_burst_p0_s303` | FAIL | 3469 / 1430 / 73000 | PASS | 572 / 0 / 46720 | 0 / 0 |
| `clean8_burst_p1_s303` | FAIL | 3469 / 1430 / 73000 | PASS | 572 / 0 / 46720 | 0 / 0 |
| `hot8_burst_p0_s777`（热点偏置源） | FAIL | 3578 / 3288 / 11680 | **FAIL（见下②）** | 422 / 0 / 20440 | 0 / 0 |
| `clean8_sparse_p1_s888`（稀疏源 persist 1 快阶梯） | FAIL | 3350 / 658 / 93440 | PASS | 510 / 0 / 40880 | 0 / 0 |
| `brto_clean_rr_p0`（板级 20ms RTO，RR，persist 0） | FAIL | 7008 / 871 / 2920 | PASS | 2222 / 0 / 404420 | 0 / 0 |
| `brto_clean_rr_p1`（板级 20ms RTO，RR，persist 1） | FAIL | 7008 / 871 / 2920 | PASS | 2222 / 0 / 404420 | 0 / 0 |
| `brto_clean_burst_p0`（板级 20ms RTO + 随机源 + `tready` 停顿 + 抖动） | FAIL | 520 / 75 / 4380 | **FAIL（见下③）** | 38 / 0 / 2920 | 0 / 0 |
| `brto_clean_burst_p1`（同上，persist 1） | FAIL | 520 / 75 / 4380 | **FAIL（见下③）** | 38 / 0 / 2920 | 0 / 0 |

（表头 `frames / hole_late / min_prog` 中 `frames` 为 `stat_frames`；`FIX` 两列另给 `hole_all` 与 `closed_stale` 合计，均 0/0。逐行原始文件在 `raw/xsim/*.xs.log`，汇总 `summary.tsv` / `results.json`。）

**逐条结论与边界**：

1. **15 臂中 12 臂为“BASE FAIL / FIX PASS”，1 臂热点臂 BASE FAIL / FIX 判 FAIL 但非 DUT 故障（见②），2 臂板级真 RTO 随机组合臂两版都 FAIL（见③）**。
   - 原 G1 锚点参数下新 TB 复现了已知修前/修后行为（BASE 爬行 `hole_late=3627`；FIX `maxexc=4380`、活性与归档 G1 吻合），证明新 TB 与旧 G1 机制一致。
2. **干净起点第一漏在单元模型层被明确复现并被归属修消除**：
   - 在全部 **10 组干净起点快 RTO 臂**（`clean8_rr_p0/p1`、6 组 `clean8_burst_*`、`hot8_burst_p0_s777`、`clean8_sparse_p1_s888`，`INIT_EXC=0`）上：**BASE 10/10 判 FAIL，全部出现线侧 seq 洞（`hole_late` 为 658–3288，伴随 `closed_stale`）；FIX 在全部 10 臂上都做到 `hole_all=0、hole_late=0、closed_stale=0`**！其中 9 组在统一活性代理阈值下直接 PASS，唯一未过绝对阈值线的 `hot8` 经逐连接核实为源份额偏斜代理指标敏感（见下②），而非 DUT 故障。
   - 典型修前序列（`BASE__clean8_rr_p0.xs.log`）：`cyc=10175 CLOSED_STALE c=0 rb_d=4 dw=1460 cap=1460`（conn0 窗已满，上一拍 `rb_id` 是 conn4）→ `cyc=10554 HOLE c=0 seq=1234111c prcv=12340b68 gap=1460`（对端收到比 `prcv` 高 1 MSS 的 seq 空洞段），随后 `gap` 呈 `1460 → 2920` 阶梯。
   - 在 **2 组板级真 20 ms RTO 的 RR 臂**（`brto_clean_rr_p0/p1`）：BASE 除爬行外还出现 `min_prog=2920`（有连接只前进 2 MSS），FIX `min_prog=404,420`、全部连接正常推进。
   - ⇒ 原设计件“干净起点第一漏未复现”在 **xsim 单元模型层已被填补**（受模型限制仍非板级已证：本 TB 用快/缩放 peer writer、不含真实 `tcp_rx` 输入解析器、单一 `s_axis` 源而非板上 `axis_frame_mux8` 的 app 队列仲裁细节，外推板级须靠 Phase 0C）。
3. **`hot8_burst_p0_s777` 的 FIX `FAIL` 属活性代理指标对源份额敏感（非 DUT 故障）**：该臂 `SRC_MODE=2` 故意让 conn0 占约一半源帧（conn0 `starts=193`、`prog=281,780`），其余连接 `starts` 14–27、`prog` 20,440–39,420。核查逐连接字段：**8 条连接全部 `snd_nxt == prcv`**（DUT 序号推进到的位置与对端连续收到位置完全相等；conn0 `prcv` 还比 `snd_una` 高正常在飞待 ACK 的 1 MSS），`hole_all=0`、`closed_stale=0`、`starts` 全部非零 ⇒ **DUT 已发出的字节全部送达，没有卡死或丢失**；`prog` 最小值 20,440（14 MSS）只是源分给该连接的帧少，略低于统一 8 窗阈值 23,360。⇒ **判据改进项**：后续活性判据不要只看绝对 `prog` 字节数（受源份额偏斜影响），应改为“排空尾窗后 `snd_nxt - prcv` 残差 = 0 + 按源实际提供的帧数核对完成率/未推进超时”。
4. **关键否定性结果（排除 `tx_upd_wr` 簇阻塞解释候选 A）**：30/30 轮中 `tx_upd_wr` 的**最长连续高电平 `max_tx_run` 全部 = 1 拍**；7 拍滑窗内最多高电平拍数 `max_ones7` 在 **FIX 全部 15 臂 = 1**（BASE 为 1–2）。而 `tcp_rx` 跨连接 `pend_id` 错写（§8.4 场景 0）要求 A 的 `pend_una` 在 `drn=2` 被 `upd_gnt`（= `!tx_upd_wr`）挡住活到下一帧 `fend`（最小 `fend` 间隔约 8 拍，需 ~7 拍连续被 TX 写占用）——**实测上限 1 拍，差约一个数量级 ⇒ 候选 A 在真实 `tx_upd_wr` 写占用下不可达**。历史 `A13_CLIMB_DESIGN:19-22` 排除候选 A 的方向正确，本数据补上了它缺的实测密度指标。
5. **剩余真正需要解释的 FIX 失败臂 = `brto_clean_burst_p0/p1`**（两轮稳定复现）：FIX 已把 `hole_all/hole_late/closed_stale` 全压到 0，但全实例 4.2M 拍只发出 **38 帧**，`min_prog=2920`。引出 §8.4 的单因子消融与机理诊断（指向**窗口对撕裂**，见 §8.6 独立单测铁证）。

### 8.4 候选 A（`tcp_rx` 单 `pend_id`）定向单元 A/B：隐患为真、防御修法有效，但在真实写占用下不可达

数据集：`kimi_step1_20261220/raw/xsim_rxpend/verdict.txt` / `verdict.json`（`RX_PEND_RC=0`，`ALL_EXPECTATIONS_MET=1`）。DUT 为 git blob `HEAD:rtl/tcp_rx.v`（ORIG）与**仅在临时目录对其打补丁的 per-field `pend_id` 版**（FIXID，拆成 `pend_rcv_id/pend_una_id/pend_wnd_id` 各自锁存、按 `drn` 选 `upd_id`，仓库 `rtl/tcp_rx.v` 未改），配真实 `tcb` 与 `tcp_cam`、wrapper 同优先级 `TX > RX > cfg` 写仲裁与可控 `tx_block` 占用模拟器。

| 场景 | 检查项 | 实测结果 |
|---|---|---|
| 场景 0：A 推进 ACK 未落盘期间来 B 的 **`ack_ok` 但不推进 ACK 的纯 ACK**（B `pend_una` 条件不成立，但 `ackok_l` 支把 `pend_id` 改成 B），随后放开写口 | ORIG 是否复现预测跨槽污染 | **精确复现（True）**：`RX_COMMIT` = `cyc97: id=5(B), sel=2(snd_una), val=0x20001000(A的ack)` 与 `cyc98: id=5, sel=4(snd_wnd), val=0x3333`。终态 `una_A=0x20000000`（**A 丢了自己的 ACK 推进**）、`una_B=0x20001000`（**B 的 `snd_una` 被写成 A 的 ACK 值**）、`swnd_B=0x3333`；`PROTOCOL_OK=0`。两臂 `stat_pass=2`、`drop_ipcsum=0`（两帧刺激全部合法接收） |
| 同上 | FIXID（per-field `pend_id`）是否修复 | **通过（True）**：`RX_COMMIT` = `cyc97: id=2(A), sel=2, val=0x20001000`（A 的 ACK 写回 A 自己的 `snd_una`）与 `cyc98: id=5(B), sel=4, val=0x3333`（B 的窗写回 B）。终态 `una_A=0x20001000, una_B=0x30000000, swnd_B=0x3333`；`PROTOCOL_OK=1` |
| 场景 1：B 也是推进 ACK（同字段未落盘遇新值） | 两版同字段合并语义是否一致 | **一致（True）**：两版 `RX_FINAL` 相同、`PROTOCOL_OK=1`（B 最新 `ack` 覆盖 1 深 pending 字段落到 B 自己 id；A 旧 pending 值被合并丢失，A 的 `snd_una` 停在较旧保守值）——证明 5 行修法**只消跨 id 错写，不改变单字段值覆盖语义** |
| 场景 2：纯单连接 80 个混合 ACK + LFSR 随机 `tx_block`（约 56% 拍阻塞） | 单连接提交序列是否逐拍等价 | **逐拍完全一致（True）**：两版 **66 条 `RX_COMMIT` 的 `(cyc,id,sel,val)` 元组序列完全相同**（`len>50` 断言防虚空比较），终态 TCB 字段也一致 |

**工程结论**：`tcp_rx.v:103` 注释自承的“`pend_id` 假设三个 pend 同一连接”是真实逻辑假设缺口（一旦上游写口被持续长挡确有跨槽污染后果），**per-field `pend_id` 5 行修复在定向测试中对 FIXID 有效且单连接零扰动**；但结合 §8.3 实测 `tx_upd_wr` 最长连续仅 **1 拍**，该场景在真实 `tcp_tx_frame` 写占用下**不可达**——因此建议把它定位为**低成本防御性卫生搭车项（可选）**，而不是 A13 根因，更不应为了它单独立大构建拖延主线。

### 8.5 单因子消融与帧级诊断：残余停滞不是 `tready` 反压，也不是 seq 洞，而是“窗口容量拒收 + 幽灵在飞”

数据集：`kimi_step1_20261220/raw/xsim_diag/results.json` 与 `*.xs.log`（14 轮全部完成，`run_diag_stall.py`）。诊断 TB 由 `tb_a13_param.v` 文本注入纯观测块生成到临时文件（不改仓库 TB），记录 DUT `m_axis` 帧计数/字节数与 IP 头长度一致性（`len_mm`）、`seq` 高 4 位所属连接与目的端口映射一致性（`xseq_mm`）、对端接收/拒收原因分类、`m_axis` 与源 `s_axis` 在 `tready`/`s_tready` 拉低时的数据稳定性违规（`m_stab/s_stab`）以及结束拍 DUT/peer 全状态。

表注：`FIX stat_frames / peer_ok / rej_hole / rej_rcap` 中 `stat_frames` 为 DUT 内部帧计数、`peer_ok` 为对端按序且容量足够接收的帧数（`dm_frames` 与 `stat_frames` 差 1 属 `tready` 边界帧解析计数瞬间差，见原始行 `DIAG_FRAMES`；所有臂 `rej_dport=0, rej_plen0=0`）。

| 消融臂（`RTO_LIM=12207` 除标注外，`NCONN=8, INIT_EXC=0`） | 变量说明 | FIX `stat_frames` / `peer_ok` / `rej_hole` / `rej_rcap` | FIX `len_mm`/`xseq_mm`/`m_stab`/`s_stab` | FIX `min_prog` / `hole_late` | BASE `hole_late` / `min_prog` |
|---|---|---|---|---|---|
| `diag_rr_base` | RR 源，无 tready 停顿，无抖动（对照） | 2222 / 2218 / 0 / 4 | 0/0/0/0 | 404420 / 0 | 871 / 2920 |
| `diag_rr_tready` | RR 源 + tready 成串停顿（仅反压变量） | 8202 / 8203 / 0 / 0 | 0/0/0/0 | 1496500 / 0 | 0 / 1496500 |
| `diag_rr_jit` | RR 源 + ACK/DRAIN 抖动（仅抖动变量） | 108 / 105 / 0 / 3 | 0/0/0/0 | 17520 / 0 | 994 / 7300 |
| `diag_src1_only` | 随机源 SRC_MODE=1（仅源模式变量） | 20 / 15 / 0 / 5 | 0/0/0/0 | 0 / 0 | 31 / 4380 |
| `diag_all_p0` | 随机源 + tready 停顿 + 抖动，persist=0（组合臂） | 38 / 34 / 0 / 4 | 0/0/0/0 | 2920 / 0 | 75 / 4380 |
| `diag_all_p1` | 随机源 + tready 停顿 + 抖动，persist=1 | 38 / 34 / 0 / 4 | 0/0/0/0 | 2920 / 0 | 75 / 4380 |
| `diag_all_fastRTO_p0` | 组合臂但快 RTO（`RTO_LIM=16`，CY_MAX=1.2M） | 536 / 416 / 0 / 101 | 0/0/0/0 | 55480 / 0 | 751 / 77380 |

**诊断读数给出的事实链（铁证）**：

1. **AXI-Stream 稳定性与帧长/帧头完全健康**：所有诊断臂 `m_stab_viol=0`、`s_stab_viol=0`（DUT 输出与 TB 源在反压拉低期间都严格保持数据/keep/last 稳定，无违规）；所有臂 `len_mm=0`（实际发出帧字节数与 IP `total_len` 全部相符）、`xseq_mm=0`（帧内 `seq` 与端口所属连接号无一混槽）、`rej_dport=0`、`rej_plen0=0`。`diag_rr_tready` 甚至两版都得到 `8202` 帧、`peer_ok=8203`、`min_prog=1,496,500 B`（约 1.5 MB）且 `hole_late=0` ⇒ **`tready` 反压本身完全不是故障源**，排除“加 `tready` 反压导致 DUT 发流坏/卡”。
2. **触发条件是非严格周期源/ACK 时序**：只把源从严格 RR 改成随机选连接+随机间隔（`diag_src1_only`，`tready` 恒 1、零抖动）FIX 就从 2,222 帧塌到 **20 帧**（`peer_ok` 15，还有 5 帧 `rej_rcap`），甚至某连接 `prog=0`；只加 ACK/drain 抖动（`diag_rr_jit`）FIX 也降到 **108 帧**。
3. **停滞终态不是 TX 内部死锁，而是“对端不 ACK 这 1 MSS 导致的窗口假闭”**：读这些 FIX 实例的 `DIAG_DUT` 与 `DIAG_CONN`：
   - DUT 全局完全空闲：`rx_state=0 (RX_IDLE)`、`bank_rdy=00`、`fifo_full=0`、`ack_pend=0`、`retx_active=0`；对端写入模型也空闲（`pa_dirty=0, dly=0, drain=0`）。
   - 受阻连接统一呈现：**`snd_una == prcv`（对端连续接收游标停在 U）、`snd_nxt = U + 1460`（DUT 已把序号推进过 1 MSS）、`infl = snd_nxt − snd_una = 1460`、`snd_wnd = 1460`**（例如 `diag_all_p0` 的 conn 0/3/6 均如此）⇒ `tcb` 窗口门 `(snd_nxt−snd_una) < min(snd_wnd, WIN_CAP)` 变成 **`1460 < 1460` = 假** → `win_open` 恒关 → 不再发新数据（`starts` 停在 2–11），只能等慢 RTO（20 ms RTO 在 26.9 ms 窗内 `stat_retx` 只有 1）。
   - 那多出来的 1460 B（`snd_nxt − prcv = 1460`）去哪了？`DIAG_FRAMES` 给出答案：**它不是 `seq > prcv` 的乱序洞（`rej_hole=0`），而是 `seq == prcv` 的按序段被对端以“缓冲/窗口容量不足”拒绝（`rej_rcap = 3–5`）**！
   - 机理闭环：DUT 在某次窗口状态下发出了一段**按 `seq` 序看是下一段、但超出了对端当时实际可用窗口/缓冲边沿**的载荷 → 对端按 TCP 窗口规则丢弃并只重复 ACK 旧 `prcv` → DUT 的 `snd_nxt` 在发出时已 `+1460`，而 `snd_una` 永远收不到这 1 MSS 的 ACK → **`snd_nxt − snd_una` 多出 1 MSS 幽灵在飞**；当 `snd_wnd` 恰好 = 1460 时，`1460 < 1460` 把窗口门永久关死（即使对端排空一部分缓冲把 `snd_wnd` 停在 1460 也打不开），只能靠 20 ms RTO 回卷重传解救。
4. **为什么 DUT 会在 `snd_wnd` 未真正允许时发出这 1460 B？—— 指向 `snd_una`/`snd_wnd` 非原子先后写的窗口撕裂**（下一节独立定向实验证明）：
   `tcb` 的 `win_open` 同时依赖 `snd_una` 和 `snd_wnd`，而本 TB 的对端 TCB 写入器（照抄原 `tb_a13_crawl.v:348-377` 的两步写序）先写 **`snd_una`（`sel=2`）**、隔至少 1 拍再写 **`snd_wnd`（`sel=4`）**——这与**真实 `tcp_rx` 的 drain 顺序 `drn=2(sel 2 snd_una) → drn=3(sel 4 snd_wnd)`**（`tcp_rx.v:489,551-563`）**完全同构**。当对端发来“`ack` 推进 +1460 同时 `win` 收缩 −1460（右沿 `ack+win` 不变）”的常规数据 ACK 时，第一步写完 `snd_una` 后、第二步 `snd_wnd` 尚未写入（若再被 `tx` 写插入挡住还会拉长多拍），TCB 里就是“**新的小 `inflight` + 旧的大 `snd_wnd`**”组合 → `win_open` 算出一个**虚假多出的 1 MSS 窗口空间**并放行 1 帧 → 对端窗右沿没变所以丢弃它 → 幽灵在飞与后续爬行/窗闭。`win_id_d` 归属修**只管样本属于哪个连接，管不到同连接这两个字段被分两拍写造成的撕裂**，所以它把 `hole_late` 和 `closed_stale` 消干净了，却消不掉这类撕裂窗口产生的按序越窗段与残余停滞！

**模型边界声明（防止把模型现象夸大到板级）**：本单元模型的 peer 接收器在 `pbuf+p_plen > RCVBUF` 时丢弃段并重复 ACK（符合超窗段不被接收的 TCP 原则）；其 app drain 调度沿用原 TB“缓冲满 2920 后只触发一次排 1 MSS”的简化规则（因此稳态 `snd_wnd` 常停在 1460，而非真实 Linux 连续排空/复杂窗口轨迹）。所以**“20 帧/38 帧极端塌缩的具体频率与持续时间”是模型相关表现，不能直接等同板级发生率**；但下一节证明的**窗口对撕裂导致 `win_open` 假开脉冲**本身是在 `tcb` 寄存器级直接测量的硬件行为，与 peer 模型怎么排缓冲无关，并且对应到板级就是越窗风险与 RTO 级停顿源——需要 Phase 0C 在板级定量验证其在真实 `tcp_rx` 更新节奏下的实际贡献。

### 8.6 窗口对 `{snd_una, snd_wnd}` 非原子撕裂：独立单元证明、单调保序定理与 W1/W2 修法（本轮最高优先级新发现）

> 这一节是独立于 A13 `win_id` 归属修之外的**新机理主线**。它的单测与官方回归已经全部跑完并取得严格机器 PASS（`RC=0`），4 象限分解（归属修 × 写序）也已完成（32/32 轮串行 `RC=0`，结果与四象限结论见 §8.7，修订后的板级路线见 §8.8）。**建议所有阅读者先看这一节与 §8.7 再决定下一刀改什么**。

#### A. 机理与精确代码锚点

1. **窗口门依赖一对必须一致的字段**：`tcb.v:161-164` 的窗口开判据为
   `win_diff = snd_nxt_r[win_id] - snd_una_r[win_id]`（未确认在飞量）、`win_cap = min(snd_wnd_r[win_id], WIN_CAP)`、`win_open <= (win_diff < win_cap)`（注册 1 拍输出）。
   对端新通告的右沿为 `R = ack + win`。板内映射关系是 `snd_una` 跟随对端 `ack`（由 RX 写 `sel=2`），`snd_wnd` 跟随对端 `win`（按 `wscale` 缩放后由 RX 写 `sel=4`）。只有 **`snd_una` 和 `snd_wnd` 来自同一次窗口更新（同对端 ACK 快照）** 时，`snd_una + snd_wnd`（有效通告右沿）才是对的。
2. **写入端把这对值拆成了两次先后写**：
   - 板上真实 `tcp_rx` drain FSM（`tcp_rx.v:486-491,551-563`）：`drn=1` 写 `rcv_nxt`（`sel=0`）→ `drn=2` 写 `snd_una`（`sel=2`）→ `drn=3` 写 `snd_wnd`（`sel=4`）→ `drn=0`。每次 `drn` 推进都要求对应 `pend` 已写被授权（`upd_gnt`）或该字段无 pending，而 wrapper `rx_upd_gnt = !sel_tx && rx_upd_wr`（`wrapper_p4.v:2898-2899`）使 **RX 每一步都可能被 TX 写请求 `tx_upd_wr` 插入阻塞任意拍**。因此 `snd_una` 与 `snd_wnd` 之间至少隔 **1 拍**，高负载时可能隔 **多拍甚至十几拍**。
   - 结果：当对端发来一次常规的数据 ACK——**`ack` 增加（如 +1460）、`win` 缩小（如 −1460，右沿 `ack+win` 保持不变）**——在第一步 `snd_una` 已写新值、第二步 `snd_wnd` 还没写进 TCB 的中间态里：
     * `inflight = snd_nxt - snd_una_new` **已经减小了**（看起来腾出空间）；
     * `win_cap = min(snd_wnd_old, ...)` **还是旧的较大窗口**；
     * 于是 `win_open` 看到 **`+1460 B` 凭空多出来的窗口余量**并翻成 1（再经 1 拍寄存输出），哪怕对端真实的窗口右沿根本没有变（甚至真实窗已是 0）！
   - 一旦 `start_data` 在这拍用错误的 `win_open` 放行一帧：DUT 本地 `snd_nxt` 推进了（如 +1460），但报文超过对端右沿被对端丢弃 → 对端 `ack` 永不覆盖这 1460 B → **`snd_nxt − snd_una` 留下 1 MSS “幽灵在飞”**：轻则把窗口门关死到必须等慢 RTO（§8.5 观察到的 `1460 < 1460` 卡闭终态），重则后续在 ACK/窗更新与重传交错下反复产生 **`+1460` 步长的 excess 阶梯或停滞**。注意这类帧的 `seq` 可以等于当前 `prcv`（对端按序接收游标），所以**不一定表现为 `f_seq > prcv` 的 seq 洞，而是 `rej_rcap`（超容量/右沿拒收）**——这正是 FIX 把 `hole` 清零后仍可能出现非 stale 残余的原因，也解释了为什么 `win_id_d` 无法消除它（`win_id_d` 只核对“窗口样本属于哪个连接”，完全不检查“`snd_una` 与 `snd_wnd` 是不是同一次更新的配对值”）。
   - 即便**完全没有 TX 争用**，两拍顺序写之间也天然隔 1 拍，因此必然存在撕裂窗口（下述单测 `bp=0` 实证）。

#### B. 单调保序定理（W1 为什么只需换顺序就能保证“绝不假开”）

定义窗口开谓词（忽略 `WIN_CAP` 常量上限或把它并入 `w` 后形式不变）：
`G(u, w) = [ (snd_nxt − u) < w ]`，其中 `u = snd_una`、`w = snd_wnd`（在当前采样状态 `snd_nxt` 下）。
- **`G` 对 `u` 单调非减**：`u` 增大 ⇒ `snd_nxt − u`（在飞差）减小 ⇒ 更容易满足 `< w` ⇒ 更容易为 1。
- **`G` 对 `w` 也单调非减**：`w` 增大 ⇒ 更容易满足 `<` ⇒ 更容易为 1。

再看流量期 `snd_una` 的单调性：`tcp_rx` 只在 `ack_adv_l`（`ack_ok && ack32 != ra_snd_una`，其中 `ack_ok` 要求 `ack32` 落在 `[ra_snd_una, ack_hi]` 内，`tcp_rx.v:342-344`）成立时更新 `pend_una_val <= ack32_l` ⇒ 写入值 **`ack32 > ra_snd_una`（`u_new ≥ u_old` 严格单调不减）**。（CFG ADD 对 `snd_una` 的初值写在建连配置阶段，配合 `state`/`estab_en` 门控不在流量窗服务期发生——见包 D 的原子发布配合。）

W1 做法：**把 `tcp_rx` 的 drain 顺序由 `(rcv_nxt → snd_una → snd_wnd)` 改为 `(rcv_nxt → snd_wnd → snd_una)`**（先写窗口 `w_new`，后写在飞基线 `u_new`）。则两写之间唯一的中间 TCB 数组状态是 **`(u_old, w_new)`**。因为 `u_old ≤ u_new` 且 `G` 对 `u` 单调非减：

> **`G(u_old, w_new) ≤ G(u_new, w_new)`（目标终态门值）对任意 `w_new` 恒成立。**

推论（极强的安全性保证）：
- **对任意对端窗口变化方向（窗缩 `w_new<w_old`、窗扩 `w_new>w_old`）都成立**：目标终态若是关窗（`G_new=0`），中间态门值 `≤ 0` ⇒ **中间态绝不假开**；目标终态若是开窗（`G_new=1`），中间态最多是**保守地晚开几拍**，绝不早开。
- **与中间被 TX/其它高优先写者穿插多久无关**：不等式约束的是**每次数组写后的状态快照本身**，哪怕第一步写 `w_new` 之后隔了 50 拍才轮到最后写 `u_new`，这 50 拍里的 TCB 数组状态始终是 `(u_old, w_new)`，其门值始终 `≤ G_new`！（对比原顺序的中间态 `(u_new, w_old)`，只要 `w_old > w_new` 就可能严格大于目标门值。）
- **代价与边界（如实说明）**：
  1. `tcb` 的 `win_open` 本身是**寄存 1 拍输出**（`tcb.v:163-167`）——数组在第 N 沿更新后，`win_open` 在第 N+1 沿才采样新数组，所以数组更新前原有的旧 `win_open` 值仍保留 1 拍流水滞后（项目早已把这类“1 拍旧值”登记为设计内的有界在飞余量，见 `tcb.v:149` 与 `A13` 设计 `:46,85`）。W1 消除的是**字段撕裂额外造成的假开**，不声称消除所有物理流水滞后；配套的物理安全余量仍由 `RING_CAP/WIN_CAP` 保证（现役 `WIN_CAP_5=0x8000` = 32 KB 对物理 64 KB/连接 ring 有约 32 KB 余量，远大于 1–2 MSS 滞后量，实施时仍按 §6.5 复核确切安全不等式）。
  2. 窗口重开时 W1 可能让开窗晚 1–2 拍（保守方向，只增加极小延迟、不影响窗口安全），需实测确认吞吐无损。
  3. 若 `snd_nxt` 自身在两写之间被 TX 并发推进，那是发送侧真实状态变化（不是撕裂）；W1 解决的是**同一次 RX 窗口更新的 `u,w` 配对撕裂**。

#### C. W1 定向单元 A/B 铁证（`WIN TEAR`：`ALL_EXPECTATIONS_MET=True, RC=0`）

测试设计（`tb_win_tear.v` + `run_win_tear.py`，存 `raw/xsim_win_tear/`）：真实 `tcp_rx`（`SNDWND_GUARD=1`）+ 真实 `tcb` + 真实 `tcp_cam`，wrapper 同优先级 `TX>RX>cfg` 写仲裁。单连接窗口初始设为**恰好满**（`snd_una=0x20000000`、`snd_nxt=0x200005B4`、`snd_wnd=1460` ⇒ `inflight=1460=cap` ⇒ `win_open=0`），对端发一个 60B 纯 ACK：`ack = snd_nxt`（把 `snd_una` 推进 +1460）且 **`win = 0`（目标窗 = 0，终态 `win_open` 必须为 0）**。跑 8 组外部 `tx_block` 波形（由 `cyc - t0_cyc` 纯函数决定，使两版面对**完全相同的 `tx_block` 波形和完全相同的 `fend` 时刻**），在消费方（`start_data` 类逻辑）实际采样的 posedge 沿统计 `win_open==1` 的拍数。因为初态和目标态窗口都是关（0），**任何一次 `win_open==1` 都是无可辩驳的假开窗**。

| 干扰档 bp | `tx_block` 波形简述（偏移基于 `t0_cyc`） | ORIG（原序 `snd_una→snd_wnd`）假开拍数 | ORDER-FIX（W1 先 `snd_wnd` 后 `snd_una`）假开拍数 | 两版终态 TCB 是否一致 |
|---|---|---:|---:|---|
| 0 | **零争用**（`tx_block` 恒 0） | **1** | **0** | 一致（`una=0x200005b4`, `wnd=0`） |
| 1 | `off 3..5` 阻挡 | **4** | **0** | 一致 |
| 2 | `off 2..3` 阻挡 | **1** | **0** | 一致 |
| 3 | `off 3..14` 长阻挡（12 拍） | **13** | **0** | 一致 |
| 4 | 周期 `off%3==0`（至 30） | **2** | **0** | 一致 |
| 5 | 两段阻挡（`5..9` 与 `12..20`） | **1** | **0** | 一致 |
| 6 | LCG 伪随机块（至 35） | **1** | **0** | 一致 |
| 7 | 两段（`2..4` 与 `10..18`） | **1** | **0** | 一致 |

- 原始采样证据行（`verdict.json` 内 `orig_false_samples`）：
  - `WT_FALSE_SAMPLE bp=0 off=4 una=200005b4 nxt=200005b4 wnd=00000000` —— **bp0 零争用下，在 `off=4` 采样沿 `win_open` 仍报 1，此刻 TCB 里 `snd_una` 已是新值、`snd_wnd` 甚至已经写成 0**；这个 1 正是前一边沿用“新 `snd_una` + 旧 `snd_wnd`（1460）”撕裂组合算出来寄存下来的假开（正是 A 节数学预测的那 1 拍）！
  - `WT_FALSE_SAMPLE bp=1 off=4 ... wnd=000005b4` 与 `off=5` —— bp1 下直接抓拍到中间态 TCB 字段值本身就是“新 `una` + 旧 `wnd=0x5B4(1460)`”，连假开 4 拍。
- 两版每个 trial 的 `stat_pass` 都恰好逐轮 +1（`1,2,…,8`）、`drop_ipcsum=0`，且 **8 档终态 TCB `snd_una=0x200005b4`、`snd_wnd=0` 在两版间 100% 相同**（`final_wnd` 字符串打印为 `00000000` 系 `%08x` 零填充，数值均为 0）。⇒ **W1 只削掉过渡假开窗，不改变稳态写入结果**。

#### D. W1 在仓库官方 `tcp_rx` 回归上的兼容性实证（`ALL_COMPAT_PASS=true, RC=0`）

担心换 `drn` 字段顺序会破坏 P4b-7-P6 sticky pending、SNDWND 守卫或 RFC SEQ 旧契约是合理的。本轮在**临时目录**用官方激励生成器 `tools/gen_stim_tcp_rx.py`、官方 `tb/tb_tcp_rx.v` 与官方模型判据跑了 `sim/p3sim_rfc/run_rfcseq_gate.bat` 中的 **ARM AO（零扰动基线）与 ARM A（`-d SEQRF_TAIL`）**，跳过原 `.bat` 里绑死旧文件字节的 `A_SHA` 文本守卫（因为 ORDER-FIX 故意是不同文件哈希），但**严格执行官方全部响应字节 SHA 守卫与字符串/模型判据**（脚本 `run_w1_regress.py`，结果 `raw/w1_regress/summary.json`）：

| 官方检查项 | ORIG（基线对照） | ORDER-FIX（W1 换序） | 结论 |
|---|---|---|---|
| ARM AO `nostall` 响应 `resp_tcp_rx.memh` sha256 | `7c95315f…f80` = **官方冻结值** | `7c95315f…f80` = **官方冻结值** | **与官方冻结基线逐字节一致** |
| ARM AO `STALL` 响应 `resp_tcp_rx_stall.memh` sha256 | `7c95315f…f80` = **官方冻结值** | `7c95315f…f80` = **官方冻结值** | 同上 |
| ARM AO `HARD` 响应 `resp_tcp_rx_hard.memh` sha256 | `2d96e7cc…453ee` = **官方冻结值** | `2d96e7cc…453ee` = **官方冻结值** | 同上 |
| ARM AO 官方 Python 模型 `check fixed nostall,stall` | `rc=0`（297 行 OK） | `rc=0`（297 行 OK） | 两版都过官方模型 |
| ARM A（`-d SEQRF_TAIL`）三模式 `RFSEQ ALL PASS` + `SNDWND ALL PASS`、无 `[FAIL]` | 全部满足 | 全部满足 | 两版都过官方 TB 判据 |
| ARM A 官方 Python 模型 `check fixed nostall,stall` | `rc=0`（316 行 OK） | `rc=0`（316 行 OK） | 两版都过 |
| ARM A 三模式响应文件 sha256 | `1ccf62ed…` / `1ccf62ed…` / `dbc574…` | `1ccf62ed…` / `1ccf62ed…` / `dbc574…` | **ORIG 与 ORDER-FIX 逐字节相同** |

⇒ 在官方 `tb_tcp_rx` 激励（含 P4b-7-P6 `gnt_hold` 抢占窗内 4 帧 sticky drain 定向段、`SNDWND` 三腿、`RFSEQ` 尾部腿，3 种模式 `nostall/STALL/HARD`）上，**W1 与原版输出响应逐字节完全相同**。这既验证了 W1 的安全性，也验证了本次临时跑测环境准确复现了官方基线（ORIG 臂三项 SHA 精确命中官方常量）。

#### E. W1 的实现细节、前置检查与升级版 W2（原子对写口）

**W1 最小补丁内容**（只改 `rtl/tcp_rx.v` 的 4 个表达式/分支块，不新增任何端口，不增加存储；本轮在临时副本上实测的就是这段变换）：

| 位置（HEAD `rtl/tcp_rx.v` 行号） | 原文 | W1 改为 |
|---|---|---|
| `:486-487` `upd_wr` | `((drn == 2'd1) && pend_rcv) \|\| ((drn == 2'd2) && pend_una) \|\| ((drn == 2'd3) && pend_wnd)` | `drn==2` 对应 `pend_wnd`、`drn==3` 对应 `pend_una`（即两项交换） |
| `:489` `upd_sel` | `(drn==1) ? 3'd0 : (drn==2) ? 3'd2 : 3'd4` | `(drn==1) ? 3'd0 : (drn==2) ? 3'd4 : 3'd2`（`2` 选 `snd_wnd` 的 sel 4） |
| `:490-491` `upd_val` | `drn==2` 取 `pend_una_val`，`drn==3` 取 `{16'b0, pend_wnd_val}` | `drn==2` 取 `{16'b0, pend_wnd_val}`，`drn==3` 取 `pend_una_val`（成对同步交换，防值/字段错位） |
| `:556-563` `case (drn)` 的 `2'd2` / `2'd3` 两支 | `2'd2` 清 `pend_una` 推进 3；`2'd3` 清 `pend_wnd` 回 0 | `2'd2` 清 `pend_wnd` 推进 3；`2'd3` 清 `pend_una` 回 0（`if (upd_gnt)` 清位条件结构不变） |

同时建议把文件头 `:96` 与 `:103` 附近关于 drain 顺序/单 `pend_id` 的注释同步更新（注释改动在正式授权改码轮一起做；注释不改不影响功能，但按纪律要同步文档注释）。

**W1 之外的正交保险（包 C 的 per-field `pend_id`）**：W1 改变了 `drn` 字段映射但不改 pending 标志逻辑；`pend_id` 5 行拆分与 W1 完全正交，可叠加（若叠加需把 per-field id 选择也按新 `drn` 顺序对应 `drn==2→pend_wnd_id`、`drn==3→pend_una_id`——否则会把新顺序和旧 id mux 配错！这一点**必须在补丁审查 checklist 里标红**：若 W1 与 per-field `pend_id` 同轮上，两个改动都要改 `drn==2/3` 的选择表，合成时以 W1 的新字段顺序为准核对 `upd_sel/upd_val/upd_id` 三者一致）。为保持**单变量纪律**，建议第一轮只单独上 W1（不叠加 `pend_id`），验证干净后再考虑要不要保险叠加。

**W1 上产品前还必须补过的门（本轮未跑，列入 DoD，不可因单测与官测通过就跳步）**：
1. **wrapper/全链仿真门**：`txdrop50`、`p7b_chain`、OVL 门、P4b-7-P6 wrapper 级 `P4b7 DIRECTED` 相关门、当前 41 项仿真矩阵与 `p11_negctl` 配置负控（注意其中部分门用真实 `tcp_rx` 进 wrapper，时序/吞吐可能受 RX `snd_una` 晚 1 拍落地影响，必须实测确认；本轮已 grep 确认 `tb/` 和 `wrapper_p4.v` 中**没有外部层次引用 `u_tcp_rx.drn` / `u_tcp_rx2.drn`**，所以改 `drn` 字段映射没有外部直接读 `drn` 编码的耦合点）。
2. **新核注意 OVL/串行一致性**：W1 在 `tcp_rx` 模块内（`tcp_rx` 没有 OVL/else 双分支——改一处即对 OVL 和串行 TX 同时生效），这点比 `tcp_tx_frame` 友好；同时 `udp` 或其它独立模块若有自建 TCB `snd_una/snd_wnd` 写序列需 grep 全仓确认还有没有别处按 `sel 2 → sel 4` 顺序写同一对字段（实施前一条 grep `upd_sel`/`tcb_sel` 写来源核查写者清单即可覆盖）。
3. **W2（若未来做 B1 按字段写口重构时的更彻底形式）：把 `{snd_una, snd_wnd}` 合并成一个 48 位原子对写口**——RX 一次 48 位同拍写两字段，连 W1 的“`w` 先新、`u` 后新”保守过渡拍也省掉，直接把两字段更新变成物理原子操作；`rcv_nxt` 仍在另一拍独立写（`rcv_nxt` 不与 `snd_una/snd_wnd` 出现在同一 `win_open` 公式里，无窗口撕裂问题）。cfg ADD 初值也通过同一对写口下发。W1 则是**今天就能在现有单写口 wrapper 上零端口改动落地的最小版**。

#### F. 新增优先级修订说明（对前文 §4/§6 的明确增补与覆盖关系）

前文的 Phase 2 设计（§6 包 A/B/C/D）是在尚未发现“窗口对撕裂”前写的，依然成立但**优先级需要调整**：

- **新优先级第 1 梯队（极小改动、机理与兼容性已初步实证）**：
  - **W1（`tcp_rx` 写序保序：`snd_wnd` 先于 `snd_una`）** —— 4 处表达式换序、零端口变化、单测消除假开、官方 `tcp_rx` 回归零扰动。
  - A13 现有的 `win_id` 归属修（`0x63` 的 OVL `win_id_d` 补丁）——已有位流 0x63 在手（JTAG 实验可用），它修的是**另一条真实存在的地址复用偏斜机制**（`closed_stale` 在 xsim 里确实存在、FIX 确实清零了它，0x63 十臂也已证明其 `start`/`tready` 门能压住 stale 样本），不应因为发现了 W1 就否定它；**两条机制都可能独立造成 A13 家族现象，正确问题是“它们在真实板级各占多少、叠加后是否清净”**。
- **关于“能不能只上 W1、省掉 `win_id` 归属修”——xsim 4 象限已经先给出强否定证据（详见 §8.7）**：
  在 `BASE_W1`（无归属修 + W1 换序）下，8 组配置有 **5 组仍 FAIL**：`clean8_burst_p0_s101` / `clean8_burst_p1_s303` 仍出现 `hole_late = 621 / 698` 与 `wrong_sample` 跨槽误开，`brto_clean_burst` 三臂更出现 `hole_late = 947` 与 `maxexc` 数十万字节跳变。原因是 W1 只管同连接 `{snd_una, snd_wnd}` 配对一致性，**管不到 `win_open` 样本被拿错连接（`rb_id` 复用偏斜）**。因此**产品主线默认应带“归属修 + W1”两者**，而不是把 W1 当作省掉归属修的理由（板级是否完全复现该格局由 §8.8 的 A/B 实验裁决，但先验权重已明确倒向两者都要）。
- **板级 A/B / 析因方案已按“策略不混杂”原则修订（详案见 §8.8，取代本小节旧版“0x5C/0x63 直接拼 2×2、只新建 2 件”的说法）**：
  - 亲核 `run_build_0x5C_a3ep.bat` 与 `run_build_0x63_winid_exploreprpo.bat`：两者除 `P11_IMPL_STRATEGY`（`0x5C` = `Performance_Auto_1`，`0x63` = `Performance_ExplorePostRoutePhysOpt`）外**其它 env 全同**（含 `Flow_PerfOptimized_high` 综合策略、`p11fix_fin_r1_r3b2` HLS 变体、`P11_DIAG_TX=1`、`WIN_CAP_5=0x8000`），RTL 差 `win_id` 补丁（`git diff 04015279 30d72065 -- rtl/ board/wrapper_p4.v` 仅 `rtl/tcp_tx_frame.v` +15/−4 与 `wrapper_p4.v` BID 行）。因此**直接拿现成 `0x5C` 当“无归属修”格去拼 2×2 会混入 impl 策略变量**，不再作为首选析因格（`0x5C` 仍可作外部历史基线参考）。
  - **首选方案 M（最小单变量、1 件新构建）**：只新建 1 件 `BOTH`（`0x63` 源 + `tcp_rx.v` W1，策略/env 与 `0x63` 逐字相同），在板上与现成 `0x63`（同策略、同 `P11_DIAG_TX` 观测字义，仅差 W1 单变量）直接 A/B。
  - **完整方案 F（严格同策略 2×2 析因、3 件新构建）**：四格全部固定 `0x63` 策略/env，`FIX_O0` 复用现成 `0x63`，新建同策略 `BASE_O0`（`0x63` 源 `tcp_tx_frame` 退回 `3874e521~1` blob）、`BASE_W1`（BASE `tcp_tx_frame` + W1 `tcp_rx`）、`FIX_W1`（0x63 `tcp_tx_frame` + W1 `tcp_rx`）三件。
  - 时序联动预期仍保持谨慎：W1 在 `tcp_rx` 侧改顺序，不新增 TX 侧比较器，理论上不加深 TX `win_open` 锥；但十臂已证明布局扰动方向不可预设，一切以隔离环境实测门读数为准。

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

| 配置臂 | `BASE_O0`（无归属修+原序） | `BASE_W1`（仅 W1 换序） | `FIX_O0`（仅归属修，=0x63 单元逻辑） | `FIX_W1`（两修叠加） | 象限格局解读 |
|---|---|---|---|---|---|
| `brto_clean_rr_p0` | `FAIL` f=7008 mp=2920 hl=871 | `PASS` f=8658 mp=1579720 hl=0 | `PASS` f=2222 mp=404420 hl=0 | `PASS` f=8658 mp=1579720 hl=0 | W1 单独即可，归属修叠加无害/等价 |
| `brto_clean_rr_p1` | `FAIL` f=7008 mp=2920 hl=871 | `PASS` f=8658 mp=1579720 hl=0 | `PASS` f=2222 mp=404420 hl=0 | `PASS` f=8658 mp=1579720 hl=0 | W1 单独即可，归属修叠加无害/等价 |
| `brto_clean_burst_p0` | `FAIL` f=520 mp=4380 hl=75 | `FAIL` f=4878 mp=2920 hl=947 | `FAIL` f=38 mp=2920 hl=0 | `PASS` f=905 mp=141620 hl=0 | **单修全 FAIL、仅两修叠加 PASS（强协同象限）** |
| `brto_clean_burst_p1` | `FAIL` f=520 mp=4380 hl=75 | `FAIL` f=4878 mp=2920 hl=947 | `FAIL` f=38 mp=2920 hl=0 | `PASS` f=905 mp=141620 hl=0 | **单修全 FAIL、仅两修叠加 PASS（强协同象限）** |
| `brto_clean_burst_p1_ps64` | `FAIL` f=520 mp=4380 hl=75 | `FAIL` f=4878 mp=2920 hl=947 | `FAIL` f=38 mp=2920 hl=0 | `PASS` f=905 mp=141620 hl=0 | **单修全 FAIL、仅两修叠加 PASS（强协同象限）** |
| `clean8_rr_p0` | `FAIL` f=5610 mp=46720 hl=1229 | `PASS` f=2480 mp=452600 hl=0 | `PASS` f=2471 mp=449680 hl=0 | `PASS` f=2480 mp=452600 hl=0 | W1 单独即可，归属修叠加无害/等价 |
| `clean8_burst_p0_s101` | `FAIL` f=3430 mp=80300 hl=803 | `FAIL` f=3446 mp=84680 hl=621 | `PASS` f=518 mp=45260 hl=0 | `PASS` f=445 mp=58400 hl=0 | **仅归属修（及叠加）PASS；单 W1 仍 FAIL（归属修主导）** |
| `clean8_burst_p1_s303` | `FAIL` f=3469 mp=73000 hl=1430 | `FAIL` f=3439 mp=90520 hl=698 | `PASS` f=572 mp=46720 hl=0 | `PASS` f=439 mp=55480 hl=0 | **仅归属修（及叠加）PASS；单 W1 仍 FAIL（归属修主导）** |

各象限 `status` 统计（PASS/FAIL/INVALID，共 8 组配置 × 4 象限 = 32 轮）：

| 象限 | 含义 | PASS 数 | FAIL 数 | INVALID 数 |
|---|---|---:|---:|---:|
| `BASE_O0` | 无 `win_id` 归属修 + 原 `snd_una→snd_wnd` 写序 | 0 | 8 | 0 |
| `BASE_W1` | 无归属修 + 仅 W1 `snd_wnd→snd_una` 换序 | 3 | 5 | 0 |
| `FIX_O0` | 仅 `win_id` 归属修 + 原写序（对应 0x63 TX 逻辑） | 5 | 3 | 0 |
| `FIX_W1` | `win_id` 归属修 + W1 换序叠加 | 8 | 0 | 0 |

- `O0` 象限（`BASE_O0` 与 `FIX_O0`）与已归档干净 30 轮矩阵逐项指标 `(stat_frames, hole_late, hole_all, min_prog)` 硬相等校验：覆盖 14 项（7 个重叠配置臂 × 2 个 O0 象限；`brto_clean_burst_p1_ps64` 为本轮新增臂、不在原 30 轮归档中故无锚点可比），`anchor_match` 全为 True = **True**。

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
  - 在隔离副本里跑任何仿真 `.bat` 前，先 grep 该 bat 及其调用的子脚本是否含 `XCKU5PMini` 或 `D:\\repo`；若有，**只在隔离副本内**把这些路径字符串替换为隔离根目录（或像本轮 `run_w1_regress.py` 那样写独立 Python runner，直接调 `xvlog/xelab/xsim` 并传隔离副本绝对路径）。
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

#### F. 决策项状态更新（2026-12-20 晚用户已作答；随后按“先不要开工”指令冻结执行）

> **本节下方原 5 问及答复细节保留作历史记录；用户的实际答复、当前冻结状态与产品语义定稿以 §9 及专项文档 `PRODUCT_PROFILE_DECISIONS_20261220.md` 为准。** 在用户确认文档并明确说“开始执行”之前，任何仿真门、构建、烧板均不启动。

1. **是否授权运行 W1 前置仿真生死门（§8.8 B 第 A 道门）**：建议在 `D:/p11_isolated/...`（主仓外目录）用 `git archive` 建隔离副本跑，主仓工作树零改动、零写 `sim/`。请用户确认允许在 `D:` 盘创建该隔离目录并调用 xsim（运行前仍检查全机无其它 EDA 进程冲突）。
2. **选哪个构建方案并是否授权 Vivado 构建**：**方案 M**（新建 1 件 `BOTH`，约 1–1.5 h 串行构建，与现成 `0x63` 做单变量 A/B——推荐）还是**方案 F**（新建 3 件补齐同策略 2×2，约 3–4.5 h 串行构建）？同时确认构建产物的**时序放行口径**（严格只收全局 WNS>0 ∧ 0/0/0 ∧ 0.049 族门的位流用于后续；还是授权把“全局 WNS>0 ∧ 0/0/0 但族门差几 ps”的隔离位流保留归档并另列“实验候选”，供下一步烧板授权时一并裁定）。
3. **是否授权 JTAG 易失烧板实验**：确认实验位流集（如 `0x63` 与新 `BOTH`，外带 `0x5C` 基线/回退），授权 JTAG 1 MHz 易失烧录（**QSPI 零写**）、板级互斥锁、实验后**默认烧回 `0x5C`**；若拟烧任何 `.STA_FAMILY_FAIL` 隔离位流（含现成 `0x63` 本身——它当年也是没过 0.049 族门的，用户当时裁定“不放宽”指不作产品放行），请明确给予**仅限本次 JTAG 工程实验的临时裁定**（实验门，不写入产品放行结论）。
4. **本计划与研究产物是否提交入库（git commit / push）**：目前主文档 `KIMI_TIMING_MARGIN_AND_PRODUCT_PLAN_20261220.md` 和 `kimi_step1_20261220/` 研究目录（脚本 + 正式 `raw/` 证据 + 自测/复核脚本）**全部未跟踪、未 `git add`、未 commit、未 push**，主仓 58 个他人跟踪改动与核心 RTL/脚本完全未动（`verify_research.py` 实测 mtime 晚于 19:00 的跟踪改动文件 = 0）。若用户要入库，我们只会**显式逐路径 `git add` 这两个新路径**（绝不用 `git add -A`），并在提交前复核不含 `.bit` 大文件（位流本体按仓规不入库，归档目录里我们也没拷 `.bit`，只存引用 sha）。TEMP 下的 DCP 重出 `.bit`（15 MB）和临时副本不提交。
5. **产品剖面语义的 3 个待确认问题（不阻塞本轮时序/A13 裁决，但决定 Phase 1 精简怎么裁才安全）**：
   - **F1 PCIe C2H 载荷是否必须无损**：板上现成的 `u_mir`（`app_rx_mirror`）经核是**有损 snoop 镜像**而非无损业务 DMA 通道（§5.4）——F1“处理完经 PCIe 发 PC 软件”若要求字节级无损到达（TCP 业务流通常要求无损），需走/新建可靠队列与背压通道，不能直接拿 snoop 口当无损业务口用；请确认 F1 对丢字容忍度与峰值带宽目标。
   - **F2 第二个 SFP+ 口“纯做流量镜像”的方向**：是 **(a) 把业务口 RX（或 TX/RX 选定方向）的流量 tap 后从第二口 TX 转发给外部抓包/监测设备**，还是 **(b) 把第二口 RX 收到的流量镜像到别处 / 送给 host**？两种方向的端口 MAC/CDC/缓冲占用完全不同（现有 C2 `mirror` 骨架与 `u_mir` 各偏哪一种需按选定方向对齐）。
   - **F3 “零星 TCP 由 host 机正常协议栈处理”是否共用同一根 SFP+ 物理光纤**：若 host 协议栈与板上极简快路径**共用同一个 SFP+ 口/同一根光纤**，FPGA 必须按目的 MAC/IP/端口把零星控制类/非目标 TCP 流 **L2 透传/转发到 host（经 PCIe 网卡接口或另一通道）并把 host 回包注回线上**（涉及 ARP/MAC/MTU 与不抢快路径连接五元组的隔离规则）；若 host 走**自己另一块独立网卡**，则 FPGA 无需做 L2 分流桥，只需保证两类流量网络拓扑隔离。请确认是“共链路分流”还是“独立网卡各走各的”。

---

## 9. 用户裁定记录与产品剖面合同锁定（2026-12-20 最终定稿）

> **本节与专项人读文档 `PRODUCT_PROFILE_DECISIONS_20261220.md` 一致，为当前产品语义与授权状态的最终依据**（专项文档包含完整接口合同、缓冲容量/带宽核算、驱动机制核查与验收矩阵；本节做准确摘要并记录状态）。若本节与本文更早章节中的开放问题/旧假设有出入，**以本节与专项文档为准**。

### 9.1 产品语义最终锁定（用户已拍板，无遗留方向性疑问）

1. **F1（PCIe 载荷上 PC）**——用户原话：“PCIE只要未超过线速就要求无损”，随后明确补充：**“不反压。FPGA -> 驱动 -> (缓存) -> 用户程序读取，至少在从驱动出来前要线速不丢包。”**
   - **不反压**：不向业务源/光口/上游业务管道施加因 PCIe 或 host 读取慢引起的反压（**不靠缩 TCP `rcv_wnd` 窗口反压上游来保不丢**；本文档早期版本中“用 TCP 窗口闭环反压保无损”的写法已作废删除）。FPGA→XDMA 的 AXI-Stream 接口本身仍严格守 `tvalid/tready` 握手（`tready=0` 拍保持信号稳定，不强发丢拍）——**停顿靠足够深的缓冲吸收，不靠上游反压、也不靠丢字节**。
   - **硬无损边界 = “从驱动出来之前”**：即 `FPGA → PCIe DMA → host 驱动 DMA 缓冲` 这一段，在合同规定的线速与持续包络内必须**零丢字节、零错字节、严格保序**（`mism=0`、字节数守恒、业务队列 `overflow=0`、驱动前丢失字节计数 = 0）。
   - **“驱动出来之后” `(缓存) -> 用户程序读取`** 不在“至少之前”的硬承诺内，但默认仍配用户态大 ring 尽量保不丢，并把 `user_space_lost_or_overrun` 与前段 `pre_driver_lost` **分开计数、分开判词**，绝不混淆。
   - **为什么物理上做得到**：PCIe Gen3 x4 128-bit @250 MHz 接口峰值 4.0 GB/s（`pcie_axi_aclk` period=4.000 ns 实测），链路有效载荷带宽 ~3 GB/s 量级，而 10G 物理线速才 **1.25 GB/s**——**稳态平均带宽 PCIe 远大于光口输入，不丢的难点只是驱动补 buffer/调度停顿的瞬时背压**。片上 BRAM/URAM 总池很小（全片 URAM 64 块=2.25 MB、RAMB36 480 块≈2.1 MB，分给业务几 MB 只能吸 ~2–3 ms），所以主缓冲放在 **驱动侧预挂的大容量 host 内存 DMA 缓冲池 / 常驻 ring（如 64–256 MB，可吸 ~50–200 ms 线速停顿）**，片上只配 1–4 MB URAM/BRAM 弹性 FIFO 吸 PCIe 微抖动。若现 `u_mir` 有损观测镜像占着唯一 C2H_0 流通道，**F1 默认裁掉/停用 `u_mir` 使 C2H_0 专供无损业务**（XDMA IP `num_queues=1` 不改，避开 `XDMA_ST_CFG_FAIL` 配置门）。
   - 两条 host 落地路线（均不改 XDMA IP）：**U1**（不改 `xdma.ko`，用 `io_uring` 或多预读线程池保持 ≥K 个大 `read` 预投递在飞，补 buffer 由绑核专用提交线程立即完成，不等业务处理——**待验证项**：patched `cdev_sgdma` 并发 read 聚合吞吐与队列深度，开工后先小测）；**U2**（内核态常驻 C2H 描述符环 + DMA 完成立即内核态补挂 + `mmap` 零拷贝到用户态，最稳产品形态）。**可选增强**：若要求 host 极端卡顿数百 ms 以上也不反压不丢，再评估启用板上 **1 GB DDR4**（`MT40A512M16LY-062E`，当前位流未用 DDR4）做 256–512 MB 板内大环（带宽与 MIG 成本核算、严禁抄厂商 K7 DDR3/UCF 套壳引脚等纪律见专项文档 §2.3）。
   - **成帧合同**：不逐 64 B 小帧打 `tlast`（避免 14.88 Mpps 触发每帧描述符速率墙），采用连续字节流 + `[seq,len]` 记录头（或小帧聚合成 ≥4 KB DMA 块）；非末拍 `tkeep` 全 1、末拍 packed LSB、禁 `tlast` 配全 0 `tkeep`（PG195）；字节序首测逐字节对账。C2H 若需独占则不与 `u_mir` 共用流。

2. **F2（第二口纯做流量镜像）**——用户原话：“镜像是指通过第二口 TX 外发”，补充裁定：**“不反压。”**
   - 镜像出口 = **第二口 SFP+ TX**；**不反压业务主路**（业务绝对优先，镜像队列满时**整帧丢弃并精确计 `mirror_drop_frames`**，绝不反压业务、绝不吐半帧/坏 FCS 帧）；只镜像源侧完好帧，坏帧单独计数。镜像源默认 **`port0 RX`**（参数 `MIRROR_SRC` 可选 `RX/TX/RX+TX`）。
   - 源码事实：现有 `C2` 宏**没有**这条转发数据通路（C2 镜像 deferred；非 `DUAL_SFP_A` 下 `u_mac_tx_ch0` 不例化），须在 F2 profile 显式新建独立 tap→整帧队列→Gray 指针跨钟 FIFO→第二口 MAC TX 支路，FCS 处理按 `mac_tx_10g` 接口约定核对后写死。

3. **F3（零星 TCP 走同一根 SFP+ 交 host 正常协议栈）**——用户选定 **H2**。
   - 架构：**同一根 SFP+ → FPGA 轻量 L2 桥 → 复用现有 XDMA AXIS（H2C 线现成已引出仅当前恒 `tready=1` 丢弃、C2H 流送 host 帧）→ host 用户态桥守护进程 ↔ `/dev/net/tun` 的 `tapX`（二层 TAP）→ Linux 正常 TCP 栈**。无内核驱动开发、XDMA IP 不改。
   - FPGA 增量仅约 **3k–6k LUT（器件的 ~1.4%–2.8%）+ 2–8 BRAM36（或 1–2 URAM）+ 0 DSP**；本地无 TCP 栈 ⇒ TCP/UDP 按 `proto` 分流与同 IP 天然正交、无 TCB 时序墙，桥走预仲裁锁帧 mux（1 级数据 mux + skid）与标准 CDC FIFO，时序风险小；出口本地优先只帧间隙放行 host 帧，最坏额外排队 ≈1 帧（MTU 约 1.23 µs，限 ≤512B 则 ≈0.43 µs）。host 用户态桥多几十～几百 µs，定位 kbps～数百 Mbps 零星流。
   - F3 零星流量包率低，送 TAP 的 C2H 帧可直接**逐帧 `tlast` + `tkeep` 还原帧长**（一帧一 DMA 记录最直观，无 F1 小包描述符墙）。
   - 默认 MAC/ARP/ICMP 规则：TAP MAC 配为光口 MAC `M_port`、IP 配为 `IP_pub`；单播 TCP 给 TAP、规则命中 UDP 给本地、ICMP 归 host（ping 单份应答）；ARP 广播同时送本地 snoop 学习与 host TAP，但 **ARP 应答统一只由 host 内核在 TAP 上发**（FPGA 不做第二个 ARP 应答器，本地邻居表靠 snoop 学习）；约束 host 不在 TAP 上跑业务 UDP。4 条防抢答负控与 F1/F3 组合时 C2H 通道复用边界详见专项文档 §4。

### 9.2 授权记录与当前执行冻结状态

- **已记录的用户授权**（#1–#4 继续有效，但受“先不要开工”统一冻结）：
  1. 可主仓外建隔离目录跑 W1 前置仿真门（不动主仓文件）；
  2. 先方案 M 后方案 F；全局时序满足（WNS>0、setup/hold/PW 0/0/0）但仅旧 0.049 族门差几 ps 的位流可作**工程实验候选**（全局 WNS≤0 不自动算候选）；
  3. 可 JTAG 1 MHz **易失**烧写（含 `0x63` 实验候选烧录；QSPI 零写，默认实验后回退 `0x5C` 或按用户指定保留并同步 Tier A）；
  4. 文档与计划补充完后**全部提交**（仅显式提交我们自己的文档与研究件，绝不 `git add -A`、不裹入他人 58 个未提交改动、不提交 `.bit`/`.dcp`）。
- **冻结解除条件**：只有用户明确下达开工/恢复执行指令后，才启动 W1 前置仿真门、M/F 构建与板级实验。
- **烧板阶段运行时前提（已亲核 peer 环境）**：远端 SSH 用已有密钥免密登录用户 `a`，但 `sudo -n` 免密不可用、`/dev/xdma0_user` 权限为 `crw------- root root`、PCIe remove/rescan 与 `ip netns exec` 都需 root ⇒ 执行烧板前需用户在会话环境中注入 `PEER_PW`（**密码不落盘**，只进子进程内存 env，绝不写文件/日志/JSON/commit）。板级互斥锁、烧后身份四元组核验、默认回退 `0x5C` 纪律不变。

### 9.3 半成品隔离克隆与中止流水线的留档说明

- 被叫停的流水线 `w1_gate_and_M_pipeline.py`（保留在研究目录备查，以后重跑会自动用新时间戳目录、不复用半成品）当时留下的主仓外克隆位于 `D:\p11_isolated\w1_gate_orig_20261220_231509` 与 `w1_gate_w1_20261220_231509`，其中 `rfcseq_orig` 只跑了约 50 秒片段（无 `rc` 返回、无完整 verdict），**不作为任何门证据**。
- 当时写入本研究 `raw/` 下的半成品状态/片段日志已集中移入 `kimi_step1_20261220/raw/aborted_pregate_attempt_231509/` 并附 `README_ABORTED.txt` 说明，与正式 Step-1 实验数据完全隔离，防止后人把中止片段误当测试结果。
