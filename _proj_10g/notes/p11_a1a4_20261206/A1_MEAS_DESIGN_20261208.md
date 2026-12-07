# A1 TXRING-ALIAS 测量轮（预注册，2026-12-08 05:3x，**构建前登记**）

> 背景：A13（`A4_8X2920_20261208.md`）证明产品 0x5C 在 **N≥2 × 1 MSS 窗** 的爬行态下
> 重放携带 **+65,536 / +131,072** 的错位载荷（线上数据损坏），且盆内单连小窗同样中招。
> 既有 `wnd_open` 门按 `min(snd_wnd, WIN_CAP=0x8000)` 本应把在飞压到 ≤32 KiB+1 帧 ⇒
> 与"跨度 ≥128 KiB"矛盾——**必须量出运行时到底是哪个量越界**，才能选对修法/放置。
> 复用 0x4D-M 测量轮的四个仪器（`RTL_TXRING_MEAS_FIX_20261201.patch` 的 o_meas_* 部分，
> **不含** RING_SAFE 钳位）。

## 构建（0x5E，测量专用，严禁产品化）

- 树 = 0x5C 产品 + `tcp_tx_frame` 四仪器 + wrapper 接 W57..W60（原语义 retx_hi /
  retx_active / slow_tx_ovf / slow_rx_ovf ⇒ 本构建不可读）；
- **WIN_CAP_5 保持产品 0x8000**（测 A13 真实工况；不恢复 0xF000）；
- BID = **0x5E**；gate = 全局时序（`P11_STA_MIN_NS=0.0`；族 C 0.032<0.049 的已注册偏差不变，
  族表仍打印存档）；
- 入口 = `run_build_0x5E_a1instr.bat`；测毕 **树必须 git restore 回 0x5C**。

## 仪器语义（逐字见 tcp_tx_frame 端口注）

- **W57 = span_max = max(ring_delta @ ring_start)**，`ring_delta = ring_hi − rb_snd_nxt`
  ⇒ **重放跨度上界**（0x4D-M 在 cap 0xF000 下实测 65,700 = 65,536+164）。
- **W58 = whi_skip** = 活帧完成而 `whi_r` 被跳过的次数（会话越顶的辅证）。
- **W59 = ringovf** = `ring_eval && ring_ovf` 上升沿次数。
- **W60 = inflight_max** = `max(win_inflight) @ start_data`（门控样本；0x4D-M 实测 61,320）。

## 预注册判读（板级，烧 0x5E）

1. **入盆**（press N=3×12 GiB）+ **单连 2920 探针**（Python 接收器，5 MB；判"爬行 + 失配"，
   失配 delta 若为 +65,536 ⇒ 本轮有效）。
2. 探针期间以 ~1 s 采样 W55/W57/W58/W59/W60 全序列。
3. 判据（按预注册能力，不需新裁定）：
   - **H-SPAN**：探针下 `W57 ≥ 65,536`（且 W60 ≤ ~37 KiB）⇒ 越界量 = 重放跨度本身
     ⇒ R2′/跨度钳位是对症的；A1 修法回到 R2′ 部署（前置 DP 加固）。
   - **H-NOSPAN**：`W57 < 65,536` 而线上别名仍发生 ⇒ 别名不来自 `ring_delta`
     ⇒ R2′ 无效，改查 ring 写游标/replay 游标（需下一轮仪器）。
   - 旁证：W58/W59 是否为非 0（会话越顶/环 ovf 发生的直接计数）。
4. 对照（同烧录）：N=2×2920 瞬态构型（不带 press）复跑一轮同采样。
5. 收尾：重烧 0x5C（产品修复态）并 `git restore` 树。

## 边界

- 仪器只在 `TCP_TX_OVL` 支实现（板级构建已开）；串行支恒 0。
- W56-W60 语义变更 ⇒ 本构建的读侧按上表；**不得**用旧标签解读。
- 测量构建的时序门 = 全局；若全局也 FAIL ⇒ 构建作废，登记。

### 修订（2026-12-08 03:2x，跑后登记）：0x5E 构建 TIMING_FAIL ⇒ 改 0x5F（纯 wrapper 观测）

- **0x5E（framer 内四仪器）构建 = TIMING_FAIL**：WNS **−1.093** / WHS +0.007 / setup 失败
  **11,352** 端点；最差 = 既有 TCB 写口族
  `u_tcp_tx/u_fifo_b/rptr → u_tcb/state_r_reg[6][1]/CE`（route 73.8%）。仪器加入再次触发该族
  的放置敏感（与 0x52↔0x53 的 ~0.76 ns 摆动同族）。⇒ 按预注册**作废**，未出位流。
- **0x5F（替代）= 纯 wrapper 级观测，`tcp_tx_frame` 零改动**：
  - **W56 = rb_snd_una**（stack1 TCB 读口 B 实时值，ACK 驱动）；
  - **W59 = rb_snd_nxt**（同一读口 = 帧器发送指针）；
  - **W60 = {16'd0, rb_snd_wnd}**（同一读口 = 缩放后的发送窗）；
  - W55/W57/W58 保持（stat_retx / retx_hi / retx_active）。
  - 源全是 wrapper **现成网线**（`:2571`），只加快照 mux 负载（+1 load/位），无新组合逻辑。
  - BID **0x5F**；cap 产品 0x8000；gate = 全局时序（MIN_NS=0.0）。
- **新增判据（0x5F）**：盆内单连 2920 探针同时抓 pcap + 采样 W56/W59/W60。
  对齐"板侧 snd_una（W56）"与"对端 ack 时间线（pcap）"：
  - **若 W56 ≈ 对端 ack**（差 ≪ 32 KiB）而线上 seq 仍领先 ~100 KiB ⇒ 门/指针在**帧器侧**
    与 TCB 脱节（跨槽 mux/写口滞后），查 rb_id/retx_id 一致性。
  - **若 W56 领先对端 ack ~68 KiB** ⇒ TCB 的 snd_una 被非对端 ACK 源推进
    （跨槽 ACK 写入 / 会话 ID 混叠），查 ACK drain 的 pend_id 归属。

### 0x5F 构建结果（2026-12-08 05:40）—— **TIMING_FAIL，测量路线封存**

- **0x5F（纯 wrapper 观测）= TIMING_FAIL**：`WNS −0.135 / WHS +0.008`，setup 失败端点若干
  （最差族仍为既有 TCB 写口/放置敏感族）。⇒ 两次测量构建（0x5E framer 内 / 0x5F wrapper 级）
  均被该树的放置敏感击穿 ⇒ **本轮测量不执行**；树已回退 0x5C。
- **零构建补充判别（a13_xslot.py，同轮 pcap）**：把"比自身窗领先 >100 KiB"的坏段逐一
  比对**同 ISS 兄弟连接**的窗口（`peer_ack+win .. +32K`）：命中率仅
  **1,021/24,306 · 756/12,068 · 737/73,415 · 0/295（0.4–8.6%）** ⇒
  **"借用兄弟连接发送指针"（跨槽 seq 归属）不成立**（仅剩巧合率）。
- 结论：候选①的形态不是"整段借用兄弟 snd_nxt"，而是更细的 **snd_una 推进源异常**
  （需要运行时 W56 才能定）。测量构建的替代路径（下一轮）：
  (a) 在 0x5C 树上用**策略臂**重试 0x5F（单变量、预注册；0x31 有先例）；
  (b) 或把仪器放进 app 域（g_real 余量 +0.818）经轻 CDC 回 DP——避开 TCB 族；
  (c) 或先在 xsim 上以 8 会话并发刺激复现 snd_una 异常（零构建、但需要可观测的 TB 改造）。
