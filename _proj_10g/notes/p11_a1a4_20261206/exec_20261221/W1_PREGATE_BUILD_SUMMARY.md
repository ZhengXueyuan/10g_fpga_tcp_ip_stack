# W1 预门 + W1 构建策略扫描汇总（P11 / A13 残余，2026-12-21）

> 本文件汇总 `exec_20261221/` 的执行结果（数据来自同目录 `raw/` 原始件）。
> 板级 A/B 的预注册/修订与结果见 `../board_exp_w1_20261221/PREREG.md` 与 `../board_exp_w1_20261221/RESULTS.md`。

## 0. 基底与改动

- 基底 commit：`30d720656f6c87a8465af189197ba6edda8d83c2`（A13-FIX-WINID 0x63-ready 树）。
- **W1**（`rtl/tcp_rx.v` drain 写序换序：`snd_wnd` 先于 `snd_una`；4 处表达式 + 1 行注释）：
  - W1 文件 sha256（CRLF）= `fcc1575249eb87a81a3ca67350cdd053d76afb0a6a76e618b77e736d6890b744`
  - ORIG 文件 sha256 = `793761589de8089325c9f2f94986a696e1b198b978bfef341f370d0975a2b9f1`
- 隔离 clone（主仓外）：`D:\p11_isolated\w1_gate_{orig,w1}_20261220_234351`
  （`git clone --no-local --no-checkout` + `core.autocrlf true` + `checkout --detach 30d72065` + 拷入 gitignored `hls/slowstack_prj/solution1/syn/verilog`）。
- 预门驱动 = `w1_pregate.py`；独立判读 = `pregate_decision.py`（只读 raw 日志复算 → `raw/w1_pregate/pregate_decision.json/.md`）；swc 修正复跑 = `swc_fix_rerun.py`。

## 1. 预门结果（`raw/w1_pregate/pregate_decision.json` → `proceed_to_M = True`）

| 门 | ORIG | W1 | 判读 |
|---|---|---|---|
| rfcseq | PASS (rc0, 80.6 s) | PASS (rc0, 79.1 s) | 双过 |
| cfg_hold | PASS (rc0) | PASS (rc0) | 双过 |
| sndwnd | PASS (rc0, 42.5 s) | PASS (rc0, 42.9 s) | 双过 |
| p3sim | rc=1 | rc=1 | 已知 hard LINE-63 失配；响应 memh 与冻结值逐位相同（def/stall `7c95315f2f0761ca02a4a8c1c6845d030a5487434936ff9b23e14e33c36a7f80`；hard `2d96e7cc175027c6b8eb242efaefd36abbcfaa56dce8972f4c13b14e2db453ee`）⇒ 签名不变，非回归 |
| tx_ovl | rc=1（MUTGEN FAIL 9） | rc=1（MUTGEN FAIL 9） | **WAIVED_BASELINE_GATE_BROKEN（NOT PASS）**：门基线坏（锚点过期；主仓 HEAD `--dry-run` 同 9 锚点失败；门不编译 `tcp_rx.v`）。机器核对 = `pregate_decision.json` 的 `tx_ovl_waiver`（rc 相等、console 模 clone 路径逐字相等、源 sha 相等、两臂 tracked 差仅 `rtl/tcp_rx.v` + `sim/p3sim_rfc/run_rfcseq_gate.bat` 的 A_SHA 行、gate bat 无 tcp_rx 引用、主仓 dry-run 同 9 锚点） |
| 41 门矩阵 | 41 门，failed=1（`swc`） | 41 门，failed=1（`swc`） | clone autocrlf 把 `sim/p9_swc_gate/head_app_pattern.v` 变 CRLF（sha `e0c47428…` ≠ 期望 LF `811a84e4…`）⇒ `swc_fix_rerun.py` 在两 clone 从 HEAD blob 恢复 LF 原件并复跑：ORIG/W1 各 rc0 + `P9-SWC-GATE: PASS`（53.3 / 52.7 s）⇒ 双过（覆盖表） |
| sentinel | 0 命中 | 0 命中 | — |

## 2. W1 构建策略扫描（单一变量 = impl/synth 策略；BID 逐档 bump）

公共 env（每档 `MANIFEST.json` 的 `env_from_bat` 逐字相同）：`P11_CFG=c4`、`P11_APP8=1`、`P11_APP8_OCC=1`、`P11_APP8_CDC=1`、`P11_HLS_VARIANT=p11fix_fin_r1_r3b2`、`P11_INIT_LIVE=1`、`P11_DIAG_TX=1`、`P11_STA_MIN_NS=0.049`。
RTL = `30d72065` + W1（`rtl/tcp_rx.v`，sha 见 §0）+ `board/wrapper_p4.v` BID 行；每档 `changed_files_vs_30d72065` = `board/wrapper_p4.v`、`rtl/tcp_rx.v`。
构建均走隔离 clone 内未修改的 `board/run_build_p7b_ku5p.bat`（0x72 例外：clone 的 `board/build_p7b_ku5p.tcl` 仅插入 env 门控的 `P11_INCR_DCP` 块，见下）。

| BID | impl | synth | WNS / WHS / WPWS (ns) | setup/hold/PW 失败 | TCB 族 min (ns) | P7B_VERDICT | classification |
|---|---|---|---|---|---|---|---|
| 0x6A | Performance_ExplorePostRoutePhysOpt | Flow_PerfOptimized_high | −0.229 / +0.001 / −0.229 | 3816 / 0 / 0 | —（未过全局门） | TIMING_FAIL | GLOBAL_TIMING_FAIL_OR_BUILD_FAIL |
| 0x6D | Performance_ExplorePostRoutePhysOpt | Flow_PerfThresholdCarry | −0.718 / +0.010 / −0.718 | 6797 / 0 / 0 | — | TIMING_FAIL | GLOBAL_TIMING_FAIL_OR_BUILD_FAIL |
| 0x6E | Performance_Explore | Flow_PerfOptimized_high | −0.349 / +0.010 / −0.349 | 4855 / 0 / 0 | — | TIMING_FAIL | GLOBAL_TIMING_FAIL_OR_BUILD_FAIL |
| 0x6F | Performance_ExploreWithRemap | Flow_PerfOptimized_high | −0.030 / +0.000 / −0.030 | 189 / 0 / 0 | — | TIMING_FAIL | GLOBAL_TIMING_FAIL_OR_BUILD_FAIL |
| 0x72 | Performance_ExplorePostRoutePhysOpt + 增量实现（参考 `ref_0x63_routed.dcp`，RuntimeOptimized） | Flow_PerfOptimized_high | −0.524 / +0.002 / −0.524 | 3932 / 0 / 0 | — | TIMING_FAIL | GLOBAL_TIMING_FAIL_OR_BUILD_FAIL |
| **0x73** | **Performance_ExploreWithRemap** | **Flow_PerfThresholdCarry** | **+0.027 / +0.007 / +0.007** | **0 / 0 / 0** | **0.058（族 A2）** | **OK** | **PRODUCT_GATE_PASS** |
| 0x74 | Performance_ExploreWithRemap | Flow_AlternateRoutability | +0.001 / +0.010 / +0.001 | 0 / 0 / 0 | 0.025 | STA_FAMILY_FAIL | EXPERIMENT_CANDIDATE |

补充：

- 0x6A 即预注册原定的 FIX_W1 臂；按用户授权“全局 WNS≤0 不烧”，**未烧板**（归档位流 `wrapper_p4.bit.TIMING_FAIL`）。
- 0x6A 的 TCB 全口径探针（`raw/build_M/tcb_probe/`，DCP = `artifacts/M_0x6A_20261221_005705/wrapper_p4_routed.dcp`）：TCB CE min −0.278（2,258 个 CE + 243 个 D 失败端点；最差 `u_tcp_tx2/u_fifo_b/wptr_reg[3]/C → u_tcb2/snd_una_r_reg[7][18]/CE`，20 级）；该 DCP 是 postroute physopt 之前的中间 DCP（最终报告 −0.229 为 postroute physopt 后值，Δ +0.049）。
- 0x72（增量）：`read_checkpoint -directive RuntimeOptimized -incremental D:/p11_isolated/ref_0x63_routed.dcp`（参考设计 WNS +0.046 / WHS +0.010）；报告 `wrapper_p4_incremental_reuse_*.rpt`：place 后 Cells 当前复用 99.41%，routed 后 Cells 99.39% / Nets 96.55% / Pins 90.01%；Target WNS 0.0；place 后 physopt WNS +0.026 → route 估计 −0.783（中间 −0.865）→ post-route physopt −0.524。结论：增量实现未救回 W1 的时序（**路线判无效**）。
- 0x73 最终位流：15,431,261 B，sha256 `6c3b516258c3f50288e24ba41d382c87a4d7c77e121cec4eb82339cee6bb31d0`；已拷入 `bits/wrapper_p4_0x73.bit` + `bits/SHA256_0x73.txt`（`.bit` 不进库，按仓规；SHA 文本入库）。
- 0x74 为另一 EXPERIMENT_CANDIDATE（全局过、族门 0.025 < 0.049），**未烧板、未进本轮预注册矩阵**。
- 0x70 / 0x71 批处理已备（`run_build_0x70_…` = ExplorePostRoutePhysOpt + Flow_AlternateRoutability；`run_build_0x71_…` = Performance_ExtraTimingOpt），**未构建、无结果**。

### 2.1 0x73 全 TCB 探针（`raw/build_M6/tcb_probe/`，DCP = `artifacts/build_M6_0x73_20261221_065918/wrapper_p4_postroute_physopt.dcp`）

- 覆盖：2 栈（`u_tcb` / `u_tcb2`）× 16 槽 × 7 字段，CE 4,352 + D 4,352 = 8,704 pins（`delta_pins=0`，`TCB_FULLSET_VERDICT = COMPLETE`）。
- TCB CE setup min **0.047**（`u_tcp_tx2/u_fifo_a/rptr_reg[0]/C → u_tcb2/snd_una_r_reg[1][21]/CE`，19 级；0 失败端点）；TCB D setup min **0.061**；hold min 0.080。
- 全局 WNS = **+0.027**（非 TCB：`u_mac_tx/cw_len_reg[0]/C → u_pcs/.../is_valid_ctrl_no_error_reg[1]/D`，16 级）；全局 hold min +0.007；DP 组 WNS +0.041（非 TCB：`u_app_ctrl2/init_wait_reg[4]/C → u_app_ctrl2/orph_cnt_reg[13][1]/CE`）。
- `COVERAGE_GAP_SUSPECT = 1`：13 族门登记 min 0.058（族 A2）vs 全口径 TCB min 0.047（差 0.011）⇒ **族门对全 TCB pin 集有盲区**（已登记；不影响 0x73 过门）。
