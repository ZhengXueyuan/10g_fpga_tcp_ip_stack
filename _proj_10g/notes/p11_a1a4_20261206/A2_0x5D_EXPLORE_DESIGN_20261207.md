# 0x5D：0x5C + 实现策略 Explore（预注册，2026-12-07 02:50，**构建前登记**）

> 动机：0x5C 全局 WNS +0.022 / 端点 0/0/0 / DRC 0E0C，但 TCB 族 MIN 0.032 < 0.049
> （route 主导 74.6%，实例内无 >40 扇出网 ⇒ 复制杠杆覆盖有限）。族差 17 ps 属
> **放置/布线档次**问题；历史上同一族在 **0x31 轮**由 `Performance_Explore` 从
> Auto 的失败面救回（0x2F/0x30 家族 −0.418 → 0x31 +0.031 通过）⇒ "策略"是对该
> 族有先例机理的**声明式构建输入**，不是盲目重试。

## 单变量

- **RTL 与 0x5C 完全相同**，唯一改动 = 每次构建必 bump 的 `BUILD_ID_V`（0x5C→**0x5D**）。
- 构建 env = `run_build_0x5C_a3ep.bat` 全套，唯一变化 = `P11_IMPL_STRATEGY=Performance_Explore`
  （0x5C 用 `Performance_Auto_1`）。
- 构建入口 = `run_build_0x5D_explore.bat`（新文件，env 同上单行替换）。

## 预注册判据（与 0x5C 同）

- `WNS > 0` ∧ setup/hold/PW 端点 `0/0/0` ∧ `P11_STA_TCB_MIN ≥ 0.049`。
- do-no-harm：任一既有族相对 0x5C 的 slack **降幅 > 0.10 ns** ⇒ 判负（登记，不烧）。
- 过门 ⇒ 烧板（`burn_0x5D_board.sh` 模板）+ **重跑 A3 板测**（3×6 连 + soak）再判；
  不过门 ⇒ 本方向关闭、转 L2 结构项（A2_L1 §4）。

## 只做一次

- 本臂为**单次**实验：不因结果调策略重跑（"重跑到过为止"禁止）。
- 结果落 `build_0x5D_EXPLORE/`（timing/util/drc/stdout + 族表）。

## 执行结果（2026-12-07 04:55）—— **TIMING_FAIL（预注册判负）**

- 构建 0x5D（BID 0x5D，策略 Explore）：**`WNS = -0.246` / WHS +0.010 / setup 失败
  端点 3,746（TNS −390.273）/ hold·PW 0/0**；最差路径 =
  `u_tcp_tx2/u_ackq/rptr_reg[1]/C → u_tcb2/snd_wnd_r_reg[1][12]/CE`（TCB 族，又一次）。
- 对照 0x5C（Auto_1）：WNS **+0.022** / 端点 0/0/0 / 族 MIN 0.032。
- 判读：**策略方向判负**（Explore 在本 RTL 上把 TCB 族推得更差；不是"族门差 17 ps"，
  是全局转负 + 3,746 端点）。按预注册：**方向关闭、不重试**；转 L2 结构项。
  证据 = `build_0x5D_EXPLORE/`（timing/util/drc/stdout + SHA256SUMS）。
- 备注：0x5D 未产出位流（timing gate 在 bitgen 前拦下 / ARCHIVE_REPORTS_ONLY）。
- 收尾：树回 **0x5C**（`git checkout -- board/wrapper_p4.v`）；板回 0x5C。
