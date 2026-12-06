# A3 修复设计 F7 v2：每槽会话 epoch（2026-12-06 19:05，设计件，**未实施**）

> 状态：【已证】v1 的两处阻断缺陷（多帧积压 / 同拍 tlast 卡死，见
> `REVIEW_KIMI_HANDOFF_20261206.md` 高-1 与 HANDOFF §9.2）；【未实施】v2；
> 【未测】板级。v1（`RTL_A3F7_20261206.patch`）保留为原型/反例，不用于产品。

## 0. 一句话

给 app→DP 的每条 AXIS 字加 **1 位"每槽会话 epoch"**：app 侧在 ev_up 时翻转，
DP 侧在 cfg_up 时翻转；帧器**按字丢弃 epoch 不匹配的字**（不写 FIFO/ring/seq），
并在 cfg_up 对进行中帧做 RX_FLUSH。多帧积压、多槽交织、tlast 边界全部结构性消失
（丢弃判据与帧边界无关），也不再需要 drain-to-tlast / 臂窗口。

## 1. 为什么 v1 不够（先钉死反例）

- **多帧积压**：CDC `u_tx` 深 256 字 = 2048 B > 一帧 1460 B ⇒ 必然可容"1 整帧 + 次帧头"；
  实测坏前缀 **2044 B = 1460 + 584**。v1 的 drain 只到第一个 tlast，臂在 cfg_up（~24 拍）
  即解除 ⇒ 次帧残余必以新 seq 上线。**若不改，A3 必残留（≤584 B 型）**。
- **同拍 tlast 卡死**：`ab_hit_mid` 与 `accept && tlast` 同拍时，drain_r 置 1 但 tlast 已被
  RX 支消费 ⇒ drain_r 无 tlast 可清 ⇒ 吞掉下一帧（可能是新 SEED 首帧）。
- **多槽**：v1 的臂/窗口按墙钟到 cfg_up；帧器忙别的槽时漏抓。
- v2 的判据 = **逐字比较会话身份**，上述三条同时消失。

## 2. 架构

```
 app 域 (app_clk)                      DP 域 (dp_clk)
 app_multi8                            app_multi8_cdc u_tx (77→78b)        tcp_tx_frame
 ┌─────────────────────┐               ┌──────────────────────┐          ┌────────────────────┐
 │ 8 × app_pattern      │  s_data[77]   │ fifo_async WIDTH=78  │ 元组+ep  │ s_axis_ep 输入     │
 │ ev_up(k) ─┐          │──────────────▶│ DEPTH=256 FWFT       │─────────▶│ ep_expected[0:15]  │
 │ ep_reg[0:7] (1b/槽)  │ {keep,last,   │                      │          │  (cfg_up 翻转)     │
 │  tag = ep_reg[tid]   │  data,tid,ep} │                      │          │ 逐字 ep_ok 门控    │
 └─────────────────────┘               └──────────────────────┘          └────────────────────┘
```

- **app 侧**：`rtl/app_multi8.v` 新增 `ep_reg[0:7]`（1 位/槽），在 `ev_up && ev_slot==k` 时
  翻转（与 app_pattern 收到的同一事件、同一拍）；mux 输出的每个字附带
  `ep = ep_reg[word.tid]`（mux 已有 tid 选择，纯并行取位）。
- **CDC**：`rtl/app_multi8_cdc.v` 的 `u_tx` 宽度 **77→78**（+1 位 epoch）；`s_axis` 端口相应
  加 `m_axis_ep`（ND 侧原始 `eco2_*` 束同样加 1 位；不经 `u_tx` 的旁路若存在按同法）。
- **DP 侧（帧器）**：`rtl/tcp_tx_frame.v` 新增 `input s_axis_ep` + `parameter EPOCH_EN=1'b0`；
  `ep_expected[0:15]`（1 位/槽，复位 0），在 `cfg_up && cfg_up_id==k` 时翻转；
  `wire ep_ok = (s_axis_ep == ep_expected[s_axis_tid]);`
  - `s_axis_tready` 增加：`!ep_ok` 时**无条件收字**（消费丢弃，等价于"按字 drain"）；
  - 接收写路径 `if (accept && !drain_r)` **增加 `&& ep_ok`**（不写 FIFO/ring/seq/计数）；
  - `cfg_up` 时若该槽有**进行中帧**（`RX_IDLE && !recv_first && f_conn[rx_bank]==cfg_up_id`）
    ⇒ 转 `RX_FLUSH`（与 v1 同款；冲已写前缀）。RX_FLUSH 退出只等 `fifo_empty_rx`
    （**不再要 `!drain_r`**——v2 不用 drain-to-tlast）。
  - **删除 v1 的 `ab_arm/ab_slot/ab_to/ab_hit_*/drain_r` 扩展**（v2 不用墙钟臂）；
    既有 419 µs DRAIN_EN 机制原样保留（与 epoch 无冲突：drain_r 仍是它自己的）。
  - `EPOCH_EN=0`（默认）⇒ 全部折叠：`ep_ok` 恒 1、`ep_expected` 无负载 ⇒ 默认构建/既有 TB
    逐位等价（新端口在默认构建里是不用的输入）。

## 3. 时序/语义论证（逐条）

1. **为什么 app 的新字不会被误丢**：app 实例只在自己看到 ev_up（经事件 CDC FIFO）后才
   重播种、才产出新会话字；`ep_reg` 与实例收事件**同拍**翻转 ⇒ 新字必带新 epoch。
   DP 侧的 `ep_expected` 在 cfg_up（= 同一个 scfg_ev_up，DP 域当拍）翻转，**早于**
   app 见到事件数拍（CDC 事件 FIFO 的 2FF 延迟）⇒ 新字到达时 DP 已在等新 epoch。✓
2. **为什么旧字必被丢**：旧会话的全部字在 DEL 前已写入 u_tx（app 在 ev_down 后 idle）；
   DP 侧 cfg_up 翻转后，凡旧 epoch 字一律被"收下不写"。旧字排在新字之前（FIFO 序 +
   新字要等 ev_up 过 CDC + app 重播和生成）⇒ 丢弃逐字进行、不依赖帧边界。✓
3. **为什么多帧/多槽都对**：判据是"字自带会话身份 vs 该槽期望身份"，与帧数、tlast 间距、
   臂窗口、其他槽的积压完全无关；其他槽的字按各自 tid 比对各自的 ep_expected。✓
4. **进行中帧**：cfg_up 前已开始（旧 epoch 起始、f_seq 旧值）的帧，其后续字是新旧边界
   的另一半——cfg_up 的 RX_FLUSH 把它冲掉（其 f_seq 是旧值，即使漏冲也对端丢弃，无害）。
   cfg_up 之后由新 epoch 字起的新帧干净。✓
5. **ev_up 丢失的退化**：若事件 CDC 丢了该槽的 ev_up，app 不翻转（旧 epoch 继续），
   DP 已翻转 ⇒ 该槽全部字被丢 ⇒ **连接零数据（fail-safe、可观测**，W97[2] 会置位）。
   比 v1 的"旧数据上线"安全。⚠️ 但这是 A7 静默类缺陷的另一种形态——需在板级判据里
   把"W97[2]=0"作为前置见证。
6. **零回归**：`EPOCH_EN=0` 时 `ep_ok=1`、无新寄存器的负载 ⇒ 默认构建（1G / 既有 TB /
   non-APP8）逐位等价；APP8 产品构建传 `EPOCH_EN=1`。

## 4. 实施清单（文件级）

| 文件 | 改动 |
|---|---|
| `rtl/app_multi8.v` | `ep_reg[0:7]` + ev_up 翻转；s_data 77→78（附 ep）；端口 `m_epoch`（或并入 s_data）；N 槽 tid 取位 |
| `rtl/app_multi8_cdc.v` | `u_tx` WIDTH 77→78；DP 侧 `core_m_ep` 引出；app 侧输入束 +1 位；W97 不变 |
| `rtl/tcp_tx_frame.v` | `s_axis_ep` 输入 + `EPOCH_EN` 参数；`ep_expected[0:15]`（cfg_up 翻转）；`ep_ok` 门控（tready + 写路径）；cfg_up 的进行中帧 RX_FLUSH；**移除 v1 的 ab_*** |
| `board/wrapper_p4.v` | 接线（CDC ↔ 帧器 epoch）；`EPOCH_EN(1)`；BID 0x5C（0x5B 保留给 MAX_FANOUT 实验） |
| 单元 TB（新） | `tb_a3_epoch`：①旧 2 帧（1460+584）+ cfg_up + 新帧 ⇒ 旧 0 字节写、新帧逐字节对；②epoch 翻转撞帧中 ⇒ RX_FLUSH 后新帧干净；③同拍 tlast 场景 ⇒ 无卡死；④`EPOCH_EN=0` 等价（负对照=摘除 epoch ⇒ 旧帧上线，复现） |
| 全链门 | `p7b_chain`/`p5_wrapper`/`txdrop50`/`p11_c4_elab`/`p11_c4_wrap` + 既有 8 门 |

## 5. 预注册判据

- 构建：`WNS>0` ∧ 三类端点 `0/0/0` ∧ `P11_STA_TCB_MIN ≥ 0.049`（若仍被拦，先解决族，
  见 0x5B/ L2）。
- 板级：`a3_test_0x59.sh` 模板（BID 换 0x5C）3×串行 6 连 × (`a3verdict` PASS)；
  soak（8 连 ×12 GiB mism=0）；W97 全程 `[2]=0`（事件 CDC 无丢）作为前置见证。
- 负对照：同 RTL + `EPOCH_EN=0` 的 ifdef 臂（同基准 A/B）——不是 0x4C（差 RTL）。

## 6. 风险与未决

- CDC 宽度 +1 与 app 域新寄存器：面积/时序影响小，但需重新过综合/时序门。
- `ep_reg` 翻转依赖 app 侧收到 ev_up：事件 CDC 丢事件 ⇒ 该槽静默（fail-safe，见 §3.5）。
- `s_axis_ep` 在 `EPOCH_EN=0` 的构建里悬空：包装层须显式 tie 0（不依赖 Z 的 if 语义）。
- 默认体（无 TCP_TX_OVL）不加 epoch（产品用 OVL 体）；若未来默认体也要用，按同法。
