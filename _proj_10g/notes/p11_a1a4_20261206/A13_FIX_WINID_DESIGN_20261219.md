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
  16 级，route 4.233 ns（**已不是 0x60 的 win_id/TCB 写口族** ⇒ Explore 下该族收回）。
- **门界**：硬门是 `wns_gate > 0.0`（表值 3 位小数打印 `0.000`）⇒ 判 FAIL、位流改名隔离
  （`.TIMING_FAIL`，未烧）。即"实测 0 失败端点、约束全满足，但表值不严格 >0"。
- 处置：再走一条策略臂 0x62（`Performance_ExtraTimingOpt`，单变量）；若仍 ≤0 则提请用户裁定
  0x61 边界（0 端点 MET 但 WNS 打印 0.000）能否按门界放行。
