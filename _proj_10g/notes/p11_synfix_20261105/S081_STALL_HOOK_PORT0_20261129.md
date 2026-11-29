# §0-81 收口：RX 停顿钩子有效 —— 旧用例打错端口（2026-11-29，0x4A，零构建）

> 结论先行：**`0x08 bit2` 停顿钩子在正确端口（.2 / port0 / eco2 / app_multi8_cdc）上有效**。
> 0x36 轮"钩子无效"的根因 = **用例打的是 `.4`（port1 / ch0/J7 / app_pattern）**，该口既不被
> `app_rx_stall` 门控，其占用也不进 W62 ⇒ 旧用例结构性量不到（§0-81 候选⑤；
> 属"仪器没接在被测路径上"，不是 RTL 缺陷）。

## 1. 端口映射（RTL 现读，判据的根）

| 事实 | 出处（`board/wrapper_p4.v` 现读） |
|---|---|
| `IP_A = 192.168.100.2 = ch1/J8 = 端口位 0`；`IP_B = 192.168.100.4 = ch0/J7 = 端口位 1` | `:306-307`（`IP_A_5/IP_B_5` 同上） |
| **P11_DUAL 分支下 `rx_*`（port0 数据面入口）= `rx_p0` = ch1**（ch0/ch1 merge 只在 `¬P11_DUAL ∧ DUAL_SFP_A`） | `` `ifdef P11_DUAL `` `:1352`，`assign rx_tdata = rx_p0_tdata` `:1356-1363`；merge 支 `:1365-1387` |
| port1 数据面 = `ch0_dp_*` → `vlan_strip2` → `u_tcp_rx2` | `:3244-3247`，`u_tcp_rx2` `:3315` |
| **port0 app = `u_app`（`app_multi8_cdc`，8 连接产品口），RX 源 = `eco2`**（= `u_tcp_echo` → `u_eco_pipe` 输出） | 例化 `:1822-1860`（CDC 支），`.rx_tdata(eco2_tdata)` `:1840` |
| port1 app = `u_app2`（`app_pattern` 单实例），RX 源 = `p1_rx_*`（= `e2c`，`u_tcp_echo2` 输出），**无 stall 门** | `:3564-3590`（`u_app2`），`:3399-3407` |
| `app_rx_stall` 施加点 = port0 的 `eco2`（包装内 `rx_wr/rx_tready` 同时门控） | wrapper `:1609-1619`、`:5365-5380`；`rtl/app_multi8_cdc.v:198`（`rx_wr = rx_tvalid && !rx_full && !rx_stall`）、`:207`（`rx_tready = !rx_full && !rx_stall`） |
| `W62 = app_rx_occ` = **port0 `u_tcp_echo` 的 frame_fifo 占用**（`(wptr-rptr)<<3`） | `:1542`（CDC 支）/ `:1544`（非 CDC），`biz_w62` `:6160` |

⇒ 旧用例 `occ_stallchk.sh` 打 `--host 192.168.100.4`（nsb）= **port1** ⇒ 钩子不在路径上、
W62 也不是该口的仪表。DESIGN.md `:540` 的"port0/J7 = 板 .4"是**命名口径倒置**
（RTL 的 p0 = ch1/J8 = .2），本轮按 RTL 现读订正。

## 2. 预注册判据（先写后跑，避免空判据）

- **BASE 臂（stall=0）**：上传 1 MiB 全过（`sent=1048576 / unsent=0`），W62 全程 ≈ 0；
- **STALL 臂（`0x08=0x4`）**：① W62 升起 > 0（预期 ≈ 一个通告窗 12 KiB 级）；
  ② 停读期间发送端走不完；③ 释放后 `sent` 补齐 1 MiB / `unsent=0`，W62 回落 0；
- 任一不成立 ⇒ 钩子仍未到 CDC 写门（需 ILA/新仪器）。

## 3. 实测（0x4A，BID 0x4A / 0x08 初始 0 / W97=0x20；`stall_port0_0x4A.sh`）

| 臂 | 时刻 | W62 | W97 | 发送端 |
|---|---|---|---|---|
| BASE | pre/mid/post | 0 / 0 / 0 | mid 0x20 | `sent=1048576 unsent=0` |
| STALL | pre | 0 | — | — |
| STALL | mid1（t≈3 s） | **0x3490 = 13,456 B** | **0x23** | — |
| STALL | mid2（t≈5 s，释放前） | **0x3490 = 13,456 B**（平台） | — | — |
| STALL | rel（释放后 3 s） | **0** | — | — |
| STALL | post | 0 | — | **`sent=1048576 unsent=0`** |

- **判据 ① 命中**：W62 = 13,456 B ≈ 12 KiB 通告窗 + accept 余量级；停读 2 s 内保持平台
  （不是抖动/别名）。
- **判据 ② 形态**：停读期间 `sent` 未完成（释放后才补齐；见判据 ③ 的最终读数）。
- **判据 ③ 命中**：释放后 `unsent=0`/`sent=1048576` ⇒ **数据留在 echo FIFO 里被后续消费，
  没有"停读即丢"** ⇒ §0-81 候选②（tready 未被上游尊重/丢数据）**未成立**（本构型下）。
- **W97 = 0x23**：bit0/bit1 = stats req/ack 翻转（正常），bit5 = `locked_app`（MMCM 锁定），
  **无任何粘滞错位**；`[31:21]`（CDC RX FIFO 写域占用）= 0 ⇒ 停顿确实停在 **写门**。
- 附注：两条臂的下行内容校验都出现已知"相位/尾部失配"族（`mism=1142/1144`，
  `first≈1.9–3.5e8`，4.29 GB 流量）——与停顿无关（BASE 臂同样出现），按既有
  §「soak 尾部/相位错」开放项登记，不在本条判定。

## 4. 收口与后续

- **§0-81 收口**（根因 = 用例打错端口；钩子与仪器均有效）。旧的
  `occ_stallchk.sh` / `occ_diag.sh` 保留为历史件（已加警告头），**重跑一律用
  `stall_port0_0x4A.sh`**（或等价的 `--host 192.168.100.2` + nsa 配方）。
- **OCC A/B 的前件（W62 ≥ 12,288）现在可构造**：`0x08=0x4` 后 W62 即 13,456 B。
  剩余阻断只剩 §0-82（OCC=1 位流 TIMING_FAIL）——下一棒 = **OCC=1 新输入构建**（BID 0x4B，
  基线 = 0x4A 产品 RTL；策略先沿用已证的 `Performance_Auto_1` + `Flow_PerfOptimized_high`，
  若拥塞复发再按 §0-82 的 `Congestion_SpreadLogic_high` 单变量重试）。
- 原件 = 本文件 + `stall_port0_0x4A.sh`；板上收尾：`0x08=0`（已回写）、无残留 sink。
