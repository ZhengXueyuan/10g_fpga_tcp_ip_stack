# A13-FIX-WINID（2026-12-19）：`win_open` 采样归属校验（单变量 RTL 修）

> 依据：`A13_CRAWL_XSIM_20261219.md`（xsim 量化复现，ef26a4b0）——板级 8×2920 爬行的
> 「每步 +1460、连爬到 143–188 KiB、越过 64 KiB 环别名门槛」在 xsim 里由**注册 `win_open`
> 经共享 `rb_id` 的 1 拍采样偏斜**复现：conn0 82 步全 +1460 → 124,100 B；
> **168/168 次 `start_data` 皆"本 conn 窗关着且上一拍 `rb_id` 属别 conn（stale）"**。

## 机制（已证·xsim）

- `tcb.v:162-168`：`win_open <= (snd_nxt_r[win_id] − snd_una_r[win_id] < min(snd_wnd_r[win_id], WIN_CAP))`，
  `win_id = rb_id`（wrapper 连 `win_id(rb_id)`）⇒ **`win_open`(T) = f(rb_id(T−1))**（1 拍滞后）。
- `rb_id`（`tcp_tx_frame.v:747` mux）在 `svc / ring_eval / scan_now (scan_id 轮转) / probe_sel /
  ack_pend_r` 及**帧首/切换拍**会指向别 conn ⇒ `win_open` 是**别的 conn 的窗状态**。
- OVL 支 `start_data`（`:821`）与 `s_axis_tready` 的 S_IDLE 子句（`:766`）直接用 `wnd_open`
  而不校验归属 ⇒ 别 conn 窗开时，本 conn 窗关着也能放行 1 帧（漏放）；漏放帧落到 `snd_nxt` 之后
  被对端（小 rcvbuf）丢弃 ⇒ excess 每漏 1 帧 +1460，累积越 64 KiB 即环别名（数据损坏）。

## 修法（单变量，最小）

只改 `rtl/tcp_tx_frame.v` 的 **`ifdef TCP_TX_OVL` 支**（默认串行支不动 = 零回归；同族缺陷在串行支
的登记见"边界"）：

1. 新增 1 个 4 位寄存器（沿与 `win_open` 同拍：`rb_id` 在该沿被 tcb 用来算 `win_open`）：
   ```verilog
   reg [3:0] win_id_d;
   always @(posedge clk or negedge rst_n)
       if (!rst_n) win_id_d <= 4'd0;
       else        win_id_d <= rb_id;
   ```
2. 归属判据 + 合成门：
   ```verilog
   wire wnd_own_ok  = (win_id_d == s_axis_tid);
   wire wnd_open_ok = wnd_open && wnd_own_ok;
   ```
3. 两处消费换成 `wnd_open_ok`：`start_data`；`s_axis_tready` 的
   `（rx_state==RX_IDLE && recv_first && …）` 子句里的 `wnd_open`。
4. `stat_winstall_ev`（W66）追加 `&& wnd_own_ok` —— 保持其定义恒等式
   `stat_winstall_ev ⟺ (以 wnd_open:=1 代入 start_data) && !wnd_open`（修复后 start_data 含
   `wnd_own_ok`，W66 必须同含，否则 W66/W67 口径漂移）。
5. `ds_guard`（`probe_sel` 守卫）**不动**：它用 `wnd_open`（不含归属）⇒ 更保守（stale 拍
   `probe_sel` 多让路），只影响探询延迟，不影响正确性（代码自注的集合包含关系仍成立）。
6. 其它 `wnd_open` 消费点（`dbg_wnd_open` 走线、注释）不动。

行为效果：连接切换 / scan 旁路后的**首拍**不能再用旧样本开帧（`win_id_d != s_axis_tid` 时被挡），
下一拍 `rb_id == start_id` ⇒ `win_open` 属本 conn ⇒ 正确判定。代价 = 每次切换/旁路后最多 +1~2 拍
启动延迟（帧率影响可忽略）。仍保留既有的"TCB 写与 `win_open` 1 拍"（合法 ≤1 帧越窗，已登记）。

## 门（xsim，修前先验）

- **G1（主判据，新 TB）**：`tb/tb_a13_crawl.v` `INIT_EXC=3`，CY_MAX=1.2M：
  - 修前（基线，`A13_CRAWL_XSIM_20261219/xs_crawl14_1p2M.log`）：conn0 maxexc=124,100 / 82 步
    +1460 / closed=168 closed_stale=168。
  - **修后期望**：conn0 `closed=0`、`nev=1`（只剩注入的 4380 初值）、`maxexc=4380`、不爬；
    且**活性**：`starts>0`、`stat_frames` 增长、`snd_una` 前进（不能把门关死）。
- **G2（既有门，零回归）**：`sim/p7b_stagec_tx/run_tx_ovl_gate.bat` 臂 A（默认支）与 B（OVL）
  → 均 `TB_TCP_TX_OVL: OK`（至少跑 A/B）。
- **G3（旁证）**：`tb_tcp_tx_ovl` 的 monitor 副本（`mk_mon.py`，wc 关窗插曲）修后
  `closed=0`（修前 24/24 stale）。
- **G4**：xvlog 无 ERROR；默认支（无 `TCP_TX_OVL`）编译等价（A 臂即覆盖）。

## 构建（0x60）

- 树 = 0x5C 产品 + 本修（单变量）；`BUILD_ID_V` 0x5C → **0x60**；`WIN_CAP_5` 保持 0x8000。
- env = `run_build_0x5C_a3ep.bat` 全套（P11_CFG=c4, APP8=1, APP8_OCC=1, APP8_CDC=1,
  HLS_VARIANT=p11fix_fin_r1_r3b2, IMPL=Performance_Auto_1, INIT_LIVE=1, DIAG_TX=1,
  SYNTH=Flow_PerfOptimized_high）；`P11_STA_MIN_NS=0.049`（0x5C 同一族门；0x5C 本身
  `STA_FAMILY_FAIL min=0.032` 经用户裁定按注册偏差烧板 ⇒ 0x60 若同样落在族门内 FAIL，
  **报读数待裁定**，全局门（WNS>0 ∧ setup/hold/PW 端点 0/0/0）是硬门）。
- 入口：`run_build_0x60_a13winid.bat`（拷贝 0x5C bat 改写 BID 注释）；只读构建，绝不烧 QSPI。

## 板级判据（构建通过后）

1. 烧 0x60（JTAG 1 MHz；sha256 前/后；身份门 BID 0x60 / NW=98 / UNIMPL 0x1B8）。
2. **A13 主判据**：`8×2920×5MB`（a13_climb8 同构）→ 期望 `MISMATCH=0`、无爬行
   （wall ~0.2 s，`max_exc ≤ 2920`）；2×2920 复跑 1 次。
3. **无伤害**：串行 A3 6 连 × 50 MB（DLY=0）`SINK_SUM mismatch_bytes=0`；`600R` 类 8×1 MB 窗
   （或 4×1 MB 简化）干净。

## 边界（登记）

- 「第一漏」的起点（干净跑 26,700 包后首次 excess>2 MSS）仍未从板级/结构上闭环；本修按
  "样本归属无效 ⇒ 不放行"把整类（stale 样本放行）消掉：修后 crawl 起始应结构性地不再发生
  （待板级 8×2920 验证）。
- 默认（串行）支同族缺陷不动（`else` 支 `:2194/:2260` 同样消费 `wnd_open`）；产品构建走 OVL。
- `win_open` "1 拍陈旧（TCB 写后）"仍存在（合法 ≤1 帧越窗）。
- 构建时序（DP 域 WNS 0.032–0.049 带）可能因新增比较器变差 → 构建门裁决。

## 构建结果（2026-12-19）

### 0x60（RTL 修复 + Performance_Auto_1）→ **TIMING_FAIL**

- 14:57 完成（13:23→14:57）。`P7B_WNS = −0.267 / WHS +0.010 / WPWS −0.267`；
  Design Timing Summary：`2095 Failing Endpoints, TNS −185.296`；DP 组 `g_hw.clk_out0` 全占。
- 最差路径：`u_tcp_tx2/ack_pend_r_reg/C → u_tcb2/rcv_nxt_r_reg[0][0]/CE`，19 级
  （CARRY8=4 / LUT6=7 / MUXF7=1），logic 2.206 ns / route 4.190 ns；路径中经过
  `u_tcp_tx2/.../win_id_d[1]_i_1`（rb_id 侧 LUT，新寄存器的扇出/归并）。
- 对比：0x5C（无本修）DP WNS `+0.022`（19 级，族 `u_fifo_a/rptr→snd_nxt_r/D`）；本树对
  小改动有 ±0.4–1.3 ns 的跨网表位移史 ⇒ 判为 **放置敏感 + 新增比较器/扇出** 叠加，
  未达"修法在结构上不可收口"的证据。位流被门改名隔离（无 .bit），未烧板。
- 归档：`p7b_build_archive/20261219_132357`（reports-only；注：该归档时间戳为构建起点，
  捕获的是构建前残留报告）→ 实际 0x60 报告在 `board/p7b_ku5p_*.rpt`（14:56–14:57）与
  `vivado_prj/.../impl_1/wrapper_p4_timing_summary_routed.rpt`。

### 下一步：0x61 = 同 RTL + `P11_IMPL_STRATEGY=Performance_Explore`（单变量策略臂，0x31 先例）

- 只改 impl 策略（RTL/宏/其他 env 逐字同 0x60）；BID 0x60→**0x61**。
- 预注册判据：全局门 `WNS>0 ∧ setup/hold/PW 端点 0/0/0`；族门 `P11_STA_MIN_NS=0.049`
  照打（若同 0x5C 落族内 FAIL 则报用户裁定）。
- 若 0x61 仍 TIMING_FAIL：候选回落手段（未执行，择优）：(a) 换策略臂
  （`Performance_ExtraTimingOpt` / `Congestion_SpreadLogic_high` 0x34 先例 −0.205→改善）；
  (b) RTL 减负版：把归属比较移出 `start_data/tready` 锥（例如改在 tcb 内做
  `win_open_own <= (win_id==win_own_id) && (win_diff<cap)` 的注册判定，需新增 tcb 端口与
  wrapper 连线）；(c) 把 `win_id_d` 改由非 `rb_id` 节点采样以降低 rb_id 扇出。

### 0x61（同 RTL + Performance_Explore）→ **WNS 0.000 / 0 失败端点 / 约束 MET，但被严格门判 TIMING_FAIL**

- 16:20 完成（约 1.5 h）。Design Timing Summary：`WNS 0.000 / TNS 0.000 / setup 失败端点 0 /
  hold 0 / PW 0`（409,431 端点），`All user specified timing constraints are met`。
- 最差路径（0.000，MET）：`u_tcp_tx2/FSM_onehot_rx_state_reg[3]/C → u_app_ctrl2/orph_cnt_reg[2][1]/CE`，
  **18 级**（`CARRY8=2 LUT2=3 LUT3=1 LUT4=2 LUT5=4 LUT6=5 MUXF7=1`；logic 1.937 / route 4.233 ns，
  数据路径 6.170 ns），宿为 `orph_cnt_reg[2][1]/CE`（`app_ctrl.v:1718` 的 `una_adv` 清位）。
  路径贯穿 `u_tcp_tx2/FSM → u_ackq(scan_id) → rb_id mux（网名 `u_fifo_b/win_id_d[2]_i_2`，
  rb_id mux 的新负载）→ tcb2 f_seq/rd1_slot_d1 → u_tcp_tx2/rcv_nxt 比较 → u_ackq/drn →
  u_tcp_rx2/a2_una_adv → u_app_ctrl2/orph_cnt CE`（**已不是 0x60 的 win_id/TCB 写口族**）。
  注：报告在 `p7b_build_archive/20261219_162102/`（该目录是 0x62 开工前 16:21:02 按
  "开工前归档"规则拷走的 **0x61** 报告；0x60 的报告在 `20261219_145958/`）。
- **门界**：硬门是 `wns_gate > 0.0`（表值 3 位小数打印 `0.000`）⇒ 判 FAIL、位流改名隔离
  （`.TIMING_FAIL`，未烧）。即"实测 0 失败端点、约束全满足，但表值不严格 >0"。
  `P7B_TIMING_WNS_DB = 0.000` 与表值一致（无 MISMATCH）⇒ DB slack 也在 ±1e-6 内，非"表值截断假象"。
  位流 `.TIMING_FAIL` 随 0x62 开工被 `create_project -force` 清掉（未归档，无位流在盘）。
- 处置：再走一条策略臂 0x62（`Performance_ExtraTimingOpt`，单变量）；若仍 ≤0 则提请用户裁定
  0x61 边界（0 端点 MET 但 WNS 打印 0.000）能否按门界放行。

### 0x62（同 RTL + Performance_ExtraTimingOpt）第一次运行 = **进程被外部终止（无结果）**，已原样重跑

- 首次 16:21:02 起跑；16:40:05 impl 会话起（`vivado_prj/.../impl_1/vivado.jou`），`opt_design`
  成功（12 s）；16:42:5x `Command: place_design -directive ExtraTimingOpt`，**16:43:06 进程退出
  `1073807364 = 0x40010004`**（`runme.log`/`wrapper_p4.vdi` 末行停在 `Releasing license: Implementation`，
  未进 Placer Task）⇒ **不是策略名无效、也不是时序失败**（此前按 313 B stdout 误判"early exit"）。
- `p7b_build_archive/20261219_162102` 是这次开工前归档的 **0x61** 报告（见上）。
- 处置：本轮（17:14 起）**原样重跑** `run_build_0x62_winid_extiming.bat`（树 = HEAD `d4e9a8ec`，
  BID 0x62 未动）。

### 0x62 重跑完成（18:57）→ **TIMING_FAIL：WNS −0.183 / setup 失败 3349**

- Design Timing Summary：`WNS −0.183 / TNS −263.823 / setup 失败端点 3349 / 409,463 端点`；
  `WHS +0.007 / hold 0 / PW 0`。最差路径：`u_tcp_tx/u_fifo_b/rptr_reg[5]/C →
  u_tcb/snd_nxt_r_reg[10][5]/CE`，16 级，logic 1.594 / route 4.738 ns（数据 6.332 ns），
  **回到 TCB 写口族**（0x61 Explore 把该族收回，ExtraTimingOpt 又把它推回最差）。
- 指令序列（`vivado_prj/p7b_ku5p_prj.runs/impl_1/runme.log`）：`opt_design`（默认）→
  `place_design -directive ExtraTimingOpt` → `phys_opt_design -directive Explore` →
  `route_design -directive NoTimingRelaxation`。
- 位流被门改名隔离：`vivado_prj/.../impl_1/wrapper_p4.bit.TIMING_FAIL`（未烧）；
  报告在 build 结束时仍在 `impl_1/`（下次开工前归档会自动拷到 `20261219_19xxxx/`）。
- ⇒ 三策略臂（同 RTL）：**Auto_1 −0.267/2095 · Explore 0.000/0 · ExtraTimingOpt −0.183/3349**
  ⇒ **Explore 仍是最好的已知输入**。

### 0x61 DCP 定向复核（`q61*.tcl` / `q5c_cmp.tcl` / `q5c_path.tcl`，只读开 archived routed DCP）

- **0x61 TCB 族门实测**（`board/p11_sta_tcb_probe.tcl`，`P11_STA_MIN_NS=0.049`）：
  `P11_STA_TCB_MIN = 0.027`（min 落 `C2/F2/G2`，0.027–0.029；`A..F` 0.065–0.160）
  ⇒ 与 0x5C 的 `0.032` 同属 **已登记偏差带**（<0.049），若全局门过仍会 `STA_FAMILY_FAIL`。
- **0x5C vs 0x61 端点族对照**（同端点最差 slack）：
  - 0x5C 的 top 端点（`u_tcb2/snd_nxt_r_reg[2][24]/D` 等）在 0x61 变成 0.587–0.616；
  - 0x61 的 0.000–0.004 端点族（`u_tcp_tx{,2}/FSM_onehot_rx_state → u_tcb*/…/CE` /
    `u_app_ctrl2/orph_cnt/CE`）在 0x5C 为 0.168–0.381。
  ⇒ **整体是放置/布线重排（族换位）**，不是新比较器直接进关键锥：
  0x61 最差路径里的 `u_fifo_b/win_id_d[2]_i_2` 是 **rb_id mux 的 LUT**（新寄存器 `win_id_d`
  给 rb_id mux 多挂了 4 个 D 负载，综合把它改名/重分），比较器 `wnd_own_ok` 不在该路径上。
  该族在 0x5C 的 slack 也只有 0.17–0.38 ⇒ 设计 DP 域本就在 ~0.0x 边缘（0x5C 全局仅 +0.022）。

### 0x63（同 RTL + Performance_ExplorePostRoutePhysOpt）= 下一策略臂（BID 0x63）

- 单变量：仅 `P11_IMPL_STRATEGY` 0x61 的 `Performance_Explore` → `Performance_ExplorePostRoutePhysOpt`
  （策略名在 `C:/AMDDesignTools/2025.2/Vivado/strategies/VDI2025.psg` 核实存在）。
  预期 = Explore 流程 + 布线后 phys_opt（针对 0x61 的 0.000 边界补正余量）。
- 入口：`run_build_0x63_winid_exploreprpo.bat`（其余 env 同 0x62：P11_CFG=c4/APP8/OCC/CDC、
  HLS=p11fix_fin_r1_r3b2、INIT_LIVE=1、DIAG_TX=1、SYNTH=Flow_PerfOptimized_high、P11_STA_MIN_NS=0.049）。
- 预注册判据同前：全局 `WNS>0 ∧ setup/hold/PW 0/0/0`；族门 0.049 照打、FAIL 则报读数待裁定。
- 若 0x63 仍不过：候选 = `Congestion_SpreadLogic_high`（0x34 先例改善臂）或 RTL 减负/回落，
  再不行则提请用户裁定"0x61 边界（WNS 0.000/0 端点/约束 MET）能否按门界放行"。

### 0x63 结果（20:44 完成）→ **全局时序门 PASS（WNS +0.046 / 0 失败端点）；TCB 族门 FAIL（MIN 0.048 < 0.049，差 1 ps）→ STA_FAMILY_FAIL（位流隔离，待裁定）**

- Design Timing Summary：`WNS +0.046 / TNS 0.000 / setup 失败端点 0 / hold 0 / PW 0`（409,431 端点）；
  `WHS +0.010`；`All user specified timing constraints are met`；`P7B_TIMING_GATE = PASS`
  （`P7B_TIMING_WNS_DB = 0.046` 与表值一致，无 MISMATCH）。
- 最差 DP 路径：`u_tcp_tx/u_fifo_b/rptr_reg[4]/C → u_tcb/rcv_wnd_r_reg[14][15]/CE`，16 级
  （`CARRY8=2 LUT3=2 LUT4=2 LUT5=1 LUT6=7 MUXF7=1 MUXF8=1`），logic 1.797 / route 4.325 ns（数据 6.122 ns）。
- 指令序列（`runme_impl_1.log`）：`opt_design -directive Explore` → `place_design -directive Explore` →
  `phys_opt_design -directive Explore` → `route_design -directive Explore -tns_cleanup` →
  **布线后 `phys_opt_design -directive Explore`**；布线后 Intermediate `WNS −0.300 / TNS −133.356`
  → 布后 phys_opt 后 Estimated `WNS +0.046 / TNS 0.000`（这一步是本臂相对 0x61 多出的）。
- 族门（`P11_STA_MIN_NS=0.049`）：`P11_STA_TCB_MIN = 0.048`（`C = 0.048`；B 0.060 / F 0.058 /
  E 0.063 / D 0.172 / A 0.235；A2 0.125 / B2 0.165 / C2 0.113 / D2 0.056 / E2 0.170 / F2 0.120 / G2 0.121）
  ⇒ `P11_STA_TCB_GATE = FAIL (min=0.048 < 0.049)` ⇒ 位流改名隔离
  `wrapper_p4.bit.STA_FAMILY_FAIL`（15,431,261 B，sha256 `6f17a7d8c0121636d701ff2def81d5140f10e00bd83b68f366b92e0659de4495`）。
- 已保全：位流 ± sha 锚 → `bits/wrapper_p4_0x63.bit` / `bits/SHA256_0x63.txt`；
  报告（含 routed dcp）→ `p7b_build_archive/20261219_205000_0x63/`（SHA256SUMS.txt）；
  板测脚本已备：`burn_0x63_board.sh`（JTAG 1 MHz，绝不写 QSPI）、`a13_climb_8_0x63.sh`、`a13_climb_2_0x63.sh`、
  `a3_test_0x63.sh`（已推对端 /tmp；`p7b_tcp_sink` 已在 peer 重编，md5 `48f32b48…`）。
- 口径：全局硬门已过（WNS +0.046 = 0.72% 周期，0/0/0）；**族门差 1 ps**，与 0x5C 的 0.032（−17 ps）、
  0x58 的 0.040（−9 ps）同属预注册偏差带（0x4C 基线 0.049）。
- **用户裁定（2026-12-19 20:5x）**：**不放宽族门，换策略臂再构建**（未烧 0x63；板现态仍为 0x5C）。
  ⇒ 下一臂 **0x64 = 同 RTL + `P11_IMPL_STRATEGY=Congestion_SpreadLogic_high`**（0x34 先例改善臂），
  BID 0x64；入口 `run_build_0x64_winid_spreadhigh.bat`；env 其余同 0x63；判据同前
  （全局 `WNS>0 ∧ 0/0/0` ∧ TCB 族 `P11_STA_MIN_NS=0.049`）。

### 0x64 结果（23:05 完成）→ **TIMING_FAIL：WNS −0.343 / setup 失败 6543**

- Design Timing Summary：`WNS −0.343 / TNS −955.162 / setup 失败端点 6543 / 409,486 端点`；
  `WHS +0.002 / hold 0 / PW 0`。最差路径：`u_tcp_tx2/u_fifo_b/wptr_reg[1]/C →
  u_tcb2/rcv_nxt_r_reg[0][12]/D`，16 级，logic 1.741 / route 4.863 ns（数据 6.604 ns）。
- 指令序列：`opt_design`（默认）→ `place_design -directive AltSpreadLogic_high` →
  `phys_opt_design -directive AggressiveExplore` → `route_design -directive AlternateCLBRouting`；
  布后 Estimated WNS −0.372 / TNS −1142.512 / WHS +0.010 → 终 −0.343 / 6543。
- 位流改名隔离 `.TIMING_FAIL`（未烧）；报告已归档 `p7b_build_archive/20261219_230821/`（0x65 开工前归档）。
- 五策略臂汇总（同 RTL）：**Auto_1 −0.267/2095 · Explore 0.000/0 · ExtraTimingOpt −0.183/3349 ·
  ExplorePostRoutePhysOpt +0.046/0（全局 PASS，族门 0.048<0.049）· Congestion_SpreadLogic_high −0.343/6543**
  ⇒ **0x63 仍是最好的已知输入**。

### 0x65 = 同 RTL + `Performance_ExploreWithRemap`（BID 0x65，沿 0x63 胜出族继续）

- 动机：`VDI2025.psg` 里 `Performance_ExploreWithRemap` 的描述 = "Similar to Performance_ExplorePostRoutePhysOpt,
  but enables opt_design with ExploreWithRemap directive" ⇒ **= 0x63 全流程 + opt_design directive 6**（单变量）。
  0x63 的全局门已过（+0.046/0/0/0），只差族门 1 ps（C: 0.048 vs 0.049；同一源寄存器 rptr[4] 的
  rcv_wnd 端点 0.046 是全局 WNS）⇒ 用小步 remap 微调网表/布局，期望把这一族抬过 0.049。
- 入口：`run_build_0x65_winid_explorewithremap.bat`；env 其余同 0x63；判据同前
  （`WNS>0 ∧ 0/0/0` ∧ TCB 族 0.049）。
- 若 0x65 仍不过：下一候选（单变量新输入）= `Performance_RefinePlacement` / `Performance_SpreadSLLs` /
  `Performance_Auto_2` 等；或在 0x63 的 RTL 上找 RTL 减负（不碰 TCB 写拍序）——但注意 0x63 的全局 WNS
  路径与族 C 同源（u_tcp_tx/u_fifo_b/rptr_reg[4]），是既有族 `u_fifo_* → u_tcb/*/CE`，不是 A13-FIX-WINID 新逻辑。

### 0x65 结果（00:37 完成）→ **TIMING_FAIL：WNS −0.169 / setup 失败 1849**

- Design Timing Summary：`WNS −0.169 / TNS −126.671 / setup 失败端点 1849 / 409,460 端点`；
  `WHS +0.003 / hold 0 / PW 0`。最差路径：`u_tcp_tx2/u_ackq/wptr_reg[2]/C →
  u_tcb2/snd_nxt_r_reg[7][27]/CE`，18 级，logic 1.951 / route 4.444 ns（数据 6.395 ns）。
- 指令序列：`opt_design -directive ExploreWithRemap` → `place_design -directive Explore` →
  `phys_opt_design -directive Explore`（预布估计 +0.007）→ `route_design -directive NoTimingRelaxation -tns_cleanup`
  （布后 Estimated WNS −0.195 / TNS −230.448 / WHS +0.002）→ 布后 `phys_opt_design -directive Explore`
  → 终 −0.169 / 1849。位流改名隔离 `.TIMING_FAIL`（未烧）；报告在 impl_1，下轮开工前归档。

### 策略臂汇总（同 RTL = 0x5C + A13-FIX-WINID；单一变量 = `P11_IMPL_STRATEGY`）

| BID | 策略 | WNS | setup fail | 门结论 | 备注 |
|---|---|---|---|---|---|
| 0x60 | Performance_Auto_1 | −0.267 | 2095 | TIMING_FAIL | |
| 0x61 | Performance_Explore | 0.000 | 0 | TIMING_FAIL（严格 `>0`） | 0 端点 MET；族探针 0.027 |
| 0x62 | Performance_ExtraTimingOpt | −0.183 | 3349 | TIMING_FAIL | 首次跑被外部终止（无结果），重跑得此值 |
| **0x63** | **Performance_ExplorePostRoutePhysOpt** | **+0.046** | **0** | **全局 PASS**；TCB 族 `0.048 < 0.049` ⇒ STA_FAMILY_FAIL | WHS +0.010；位流已保全 bits/wrapper_p4_0x63.bit（sha 6f17a7d8…） |
| 0x64 | Congestion_SpreadLogic_high | −0.343 | 6543 | TIMING_FAIL | |
| 0x65 | Performance_ExploreWithRemap | −0.169 | 1849 | TIMING_FAIL | |

⇒ **0x63 仍是唯一过全局门的输入**（族门差 1 ps：0.048 vs 0.049；预注册判据为硬门，未放宽）。
- 0x64 报告归档 = `p7b_build_archive/20261219_230821/`（0x65 开工前归档；0x65 报告在 impl_1 待下轮归档）。
- **用户裁定（2026-12-20 01:40）**：**试 0x63 impl + 换 synth 策略** ⇒
  **0x66 = 同 RTL + `P11_IMPL_STRATEGY=Performance_ExplorePostRoutePhysOpt`（与 0x63 同）+
  `P11_SYNTH_STRATEGY=Flow_PerfThresholdCarry`**（原 `Flow_PerfOptimized_high`；名字在
  `VDS2025.psg` 核实存在）；BID 0x66；入口 `run_build_0x66_winid_exploreprpo_synthtcarry.bat`。
  单变量新输入（synth 策略），判据同前（`WNS>0 ∧ 0/0/0` ∧ TCB 族 0.049）。

### 0x66 结果（03:17 完成）→ **全局时序门 PASS（WNS +0.025 / 0 端点）；TCB 族门 FAIL（MIN 0.044，族 D，差 5 ps）→ STA_FAMILY_FAIL**

- synth_design directive 确认：`FewerCarryChains -keep_equivalent_registers -resource_sharing off -no_lc`
  （`P11_SYNTH_STRATEGY = Flow_PerfThresholdCarry`，stdout:931/966）。
- Design Timing Summary：`WNS +0.025 / TNS 0.000 / setup 失败端点 0 / hold 0 / PW 0`（411,223 端点）；
  WHS +0.010；`P7B_TIMING_GATE = PASS`。
- 最差 DP 路径：`u_app_ctrl2/init_q_reg[0][2]/C → u_app_ctrl2/orph_cnt_reg[0][3]/CE`，22 级
  （CARRY8=5 LUT2=4 LUT3=2 LUT4=1 LUT5=1 LUT6=7 MUXF7=1 MUXF8=1），logic 2.124 / route 4.093 ns。
- 族表（相对 0x63 大幅改善，**只有 D 塌**）：A 0.104 · B 0.235 · C 0.243 · **D 0.044**
  （`u_tcp_tx/u_ackq/rptr_reg[2]/C → u_tcb/rcv_wnd_r_reg[4][0]/CE`，17 级）· E 0.258 · F 0.184 ·
  A2 0.197 · B2 0.250 · C2 0.118 · D2 0.257 · E2 0.263 · F2 0.184 · G2 0.143 ⇒ `P11_STA_TCB_MIN = 0.044`
  ⇒ `FAIL (min=0.044 < 0.049)` ⇒ 位流隔离 `wrapper_p4.bit.STA_FAMILY_FAIL`
  （sha256 `ef9dc178ee033a38dc1e061bd7acf916fb38826ae2f53c6d685eae74adde3a90`），已保全
  `bits/wrapper_p4_0x66.bit` + `bits/SHA256_0x66.txt`；报告在 impl_1，下轮开工前归档。

### 0x67 结果（04:45 完成）→ **TIMING_FAIL：WNS −0.097 / setup 失败 1525**

- synth 策略 `Flow_AlternateRoutability`（NoCombineLuts/ShregMinSize=10/Directive 3）。
- Design Timing Summary：`WNS −0.097 / TNS −64.835 / setup 失败端点 1525 / 409,893 端点`；
  `WHS +0.004 / hold 0 / PW 0`。最差路径：`u_tcp_tx/u_fifo_b/rptr_reg[5]/C →
  u_tcb/snd_wnd_r_reg[10][3]/CE`，20 级，logic 1.595 / route 4.710 ns（数据 6.305 ns）。
- 指令序列：opt Explore → place Explore → phys_opt Explore → route Explore -tns_cleanup →
  布后 phys_opt Explore（多次 "WNS did not improve"）。位流改名隔离 `.TIMING_FAIL`（未烧）；
  报告在 impl_1，下轮开工前归档。

### 0x68 结果（06:20 完成）→ **TIMING_FAIL：WNS −0.951 / setup 失败 13,563（DP 组 13,341）**

- synth 策略 `Flow_AreaOptimized_high`（control-set 阈值/ternary adder/比较器 carry 阈值/area mux）。
- Design Timing Summary（表）：`WNS −0.951 / TNS −6247.780 / setup 失败 13,563 / 410,576 端点`
  （DP 组 `g_hw.clk_out0`: 13,341 失败）；`WHS +0.002 / hold 0 / PW 0`。
  最差路径：`u_tcp_tx/u_fifo_b/wptr_reg[5]/C → u_tcb/rcv_nxt_r_reg[0][15]/CE`，17 级，
  logic 1.587 / route 5.521 ns（数据 7.108 ns）。
- 位流改名隔离 `.TIMING_FAIL`（未烧）；报告在 impl_1，下轮开工前归档。
- ⇒ **synth 策略维度试了四档**：PerfOptimized_high (=0x63，最好，族 0.048) / PerfThresholdCarry (0x66，族 0.044) /
  AlternateRoutability (0x67, −0.097) / AreaOptimized_high (0x68, −0.951)。

### 九臂汇总（同 RTL = 0x5C + A13-FIX-WINID；单变量 = impl/synth 策略）

| BID | impl 策略 | synth 策略 | WNS | setup fail | 门结论 |
|---|---|---|---|---|---|
| 0x60 | Auto_1 | PerfOptimized_high | −0.267 | 2095 | TIMING_FAIL |
| 0x61 | Explore | PerfOptimized_high | 0.000 | 0 | TIMING_FAIL（严格 >0） |
| 0x62 | ExtraTimingOpt | PerfOptimized_high | −0.183 | 3349 | TIMING_FAIL |
| **0x63** | **ExplorePostRoutePhysOpt** | **PerfOptimized_high** | **+0.046** | **0** | **全局 PASS；族 0.048 < 0.049（1 ps）⇒ STA_FAMILY_FAIL** |
| 0x64 | Congestion_SpreadLogic_high | PerfOptimized_high | −0.343 | 6543 | TIMING_FAIL |
| 0x65 | ExploreWithRemap | PerfOptimized_high | −0.169 | 1849 | TIMING_FAIL |
| **0x66** | **ExplorePostRoutePhysOpt** | **PerfThresholdCarry** | **+0.025** | **0** | **全局 PASS；族 D 0.044 < 0.049（5 ps）⇒ STA_FAMILY_FAIL** |
| 0x67 | ExplorePostRoutePhysOpt | AlternateRoutability | −0.097 | 1525 | TIMING_FAIL |
| 0x68 | ExplorePostRoutePhysOpt | AreaOptimized_high | −0.951 | 13341 | TIMING_FAIL |

⇒ 九臂里**两个过全局门**（0x63 / 0x66），都倒在 TCB 族门（0.048 / 0.044 vs 0.049）。未放宽任何门、未烧板；
板现态 = 0x5C（2026-12-19 12:22 烧录）。0x63/0x66 位流已保全在 `bits/`（sha 锚各 `SHA256_0x63/0x66.txt`）。

- **用户裁定（2026-12-20 10:58）**：**继续试策略臂** ⇒
  **0x69 = 同 RTL + `Performance_ExplorePostRoutePhysOpt` impl + 默认 synth 策略**
  （bat 里 `set P11_SYNTH_STRATEGY=` 留空 ⇒ build tcl 跳过 `set_property strategy` ⇒
  `Vivado Synthesis Defaults`；synth 维度未试过的第五档）；BID 0x69；
  入口 `run_build_0x69_winid_exploreprpo_synthdef.bat`；判据同前。

### 0x69 结果（12:51 完成）→ **TIMING_FAIL：WNS −0.330 / setup 失败 6595**

- 默认 synth（`synth_design` 无 directive）；impl 同 0x63。
- Design Timing Summary：`WNS −0.330 / setup 失败 6595`；`WHS +0.003 / hold 0 / PW 0`；
  `P7B_TIMING_GATE = FAIL`。位流改名隔离 `.TIMING_FAIL`（未烧）；报告在 impl_1，下轮开工前归档。
- **十臂（0x60–0x69）策略扫描结束**：仅 0x63（全局 +0.046，族 0.048 差 1 ps）与 0x66
  （全局 +0.025，族 D 0.044 差 5 ps）过全局门；均未过 TCB 族门。未放宽任何门、未烧板；板 = 0x5C。
- **用户中途指示（2026-12-20 ~11:4x）**：「**实在不行就把hls部分重写了**」
  ⇒ 策略维度收束，转 HLS（`u_hls` = udp_echo 慢路径）重写方向。
  体量（0x34 util_hier，现构型近似）：`u_hls` 27,942 LUT / 23,181 FF / 11 RAMB36 + 54 RAMB18
  = 全身 ≈20% LUT / 21% FF；**不在任何 setup 关键路径上**（0x63 报告里 u_hls 只出现在
  hold 0.010 路径）；route 报拥塞级 5（32×32）。重写目标 = 减面积/拥塞（+ 可顺手修 A5/A7/A9/A10）。
