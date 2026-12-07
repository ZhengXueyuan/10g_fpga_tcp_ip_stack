# A3 419 µs 细扫（DLY 边界扫描，预注册 2026-12-07 22:55，**跑前登记**）

> 目的 = 回答 H2："A3 的触发窗口是否就是 `tcp_tx_frame` 的 419 µs DRAIN_EN 阈值
> （65,536 拍 @156.25 MHz）"——kimi 审查 Q6 建议的零构建项。
> 载体 = **预修复 0x4C 位流**（`bits/wrapper_p4_0x4C.bit`，sha `21b8eb3b…73af7`；
> A3 缺陷在该位流上可复现）；修复后 0x5C 上缺陷不出现，测不到 H2。

## 配方（与 A3_FINDINGS §2b-1 剂量-响应同）

- 单 sink、**串行** 6 连、`--maxbytes 5000000 --rcvbuf 2920 --check lane8
  --poll-ms 1000 --stall-n 3 --reconnect-delay-ms DLY`。
- 每臂 = **新鲜 JTAG 重烧 0x4C**（burn_0x4C_board.sh；HIGH + BID 0x4c + NFF=0 后开跑）。
- 臂 = DLY ∈ {**0.2, 0.35, 0.419, 0.5, 1.0** ms × 3 rep} + **正对照 DLY=0 × 2**
  （正对照必须给出 bad_conns>0，否则本轮"缺陷缺席 ⇒ 空判据"）。

## 预注册判读

- 每臂读数 = `SINK_SUM bad_conns`（主）与 `mismatch_bytes`；另记 SINK_CONN 逐连。
- **H2 支持**：bad_conns>0 的臂全部 < 0.419 ms 且 = 0 的臂全部 ≥ 0.419 ms
  （边界落在 419 µs ± 一个 DLY 档内）。
- **H2 不支持**：边界明显 ≠ 419 µs（例如 <0.35 已清零或 0.5 仍坏）⇒ 登记边界实测值，
  与 419 µs 无关。
- 正对照失败（DLY=0 不给 bad_conns>0）⇒ 本轮作废（缺陷未复现，判据无判别力）。
- 收尾：最后一臂后重烧 **0x5C**（板留产品修复态）。

## 成本

- 17 臂 ×（烧录 ~2.5 min + 跑 ~2 s + 解析）≈ **50–60 min**。

### 协议修订（2026-12-07 22:57，**跑前登记；0 臂已跑**）

- **发现**：`p7b_tcp_sink` 原只有 `--reconnect-delay-ms`，且解析是 `atoi`
  ⇒ 传 `0.2/0.35/0.419/0.5` 会被**静默截成 0**（与 DLY=0 正对照同臂）
  ⇒ 按原样执行，本扫描将退化成 17 个正对照、对 H2 零判别力。
- **修订**：给 sink 加 **`--reconnect-delay-us N`**（微秒；总睡眠 = ms×1000+us；缺省 0 =
  行为逐字不变），并把 ms/us 两项改为**严格整数解析**（非整数/负数 ⇒ exit 2，
  不再静默回落）。源 = `_proj_pcie/p7b_biz/p7b_tcp_sink.cpp`（只增选项与校验，
  默认路径不动）；对端重编后 `p7b_tcp_sink` md5 **`48f32b481b70fd2a4761d22a6ac09b1f`**
  （旧 `32acac96…`）；验证 = `--selftest` OK / `--selftest-equiv` PASS(10/0) /
  `--reconnect-delay-ms 0.419` ⇒ exit 2 / `--reconnect-delay-us -5` ⇒ exit 2 /
  见证行 `SINK_OPTS … reconnect_delay_us=419`（`--conns 0` 空跑）。
- **臂值改按 µs 执行**（其余一字不变）：DLY_us ∈ {**200, 350, 419, 500, 1000**}
  × 3 rep + **0** × 2 正对照。判读仍按"边界是否落在 419 µs ± 一档"。
- 口径注：工具在 `close()` 后 `usleep`，故**实际 close→下次 connect 间隔 = DLY + 关闭/建连
  固定开销**（后者未单独测）；本扫描的 DLY 是这一间隔的**下界参数**，与 §2b-1
  的 ms 剂量-响应同一语义（0 → 5/6 坏、1 ms → 0/6）。
