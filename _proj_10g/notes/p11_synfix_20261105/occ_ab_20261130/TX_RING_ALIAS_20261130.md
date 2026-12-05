# TX 重传环 64 KiB 别名 ⇒ 下行内容损坏（2026-11-30，已定位机理；缓解方向 = 降低发窗帽，0x4C 未获通过时序门的位流）

> 触发场景：**对端上行（PC→板）活动**时，板→PC 下行图案流偶发**替换型**失配
> （长度守恒、之后重新对齐；板内上行校验 `W97[15:8]`/`W54` 全程为 0）。
> 这是**产品级数据完整性缺陷**（快路径 TX 侧），不是图案工具伪影。

## 1. 现象（已证·板级）

- 8 连耐力（300 轮 × 8 连 × 16 MiB 上行）：**40/300 轮有连接失配**（每轮 `ok=8/8`、
  stall=0；W97 干净）。
- 单连接可复现：40 轮 × 1 连 + 16 MiB 上行 ⇒ **22/40 轮**失配（162–492 B）。
- 2 连（只 conn0 上行）⇒ conn0 与 conn1 **都失配**（共享 TX 路径）；失配量 160–5673 B。
- **无上行时**：多数为 0（96 GiB soak ×1 / 600 轮 ×2 / control），但重烧后 6 次标准 soak
  有 3 次出现失配（328/980/655 B，first>0），且 **2026-11-30 07:1x 的无上行 `bad_dump`
  首跑即命中：`best_off − correct = 65,536`（24/24 字节，该跑 mism=5,560）** ⇒ 同族**已证**
  （此前“同族嫌疑”的措辞作废）。⇒ 上行是**强放大因子**（单连 22/40 轮），但不是唯一入口；
  本质条件 = 高在飞 + 任一次真实重传。
- **与相位错家族区分**：600 轮回归里 2–3 轮的内容失配全部是 `id=7 / first=0 /
  mism≈got（16.7 MB，整条流）` = 既有“app LFSR 跨会话”相位错，**不是本缺陷**
  （本缺陷 = `first>0`、小段 162–5673 B、之后重新对齐）。⚠️ 600 轮的判据
  （ok/stall/zero）**不含内容** ⇒ 当时的“全绿”对这两族都盲。

### 1.1 无上行标准 soak 的发生率（2026-11-30 07:1x，重烧后 0x4B，6 连跑）

- **3/6 次 8×12 GB soak 出现失配**（其余 3 次 0）：328 / 980 / 655 B，全部 `first>0`
  （7.89 / 10.25 / 10.70 GB，尾段），每条 1–6 个 **~164 B** 的小事件。
- 与相位错家族（`first=0`、整条流）**不同**；坏点形态（小段、164 B 粒度、重新对齐）与
  上行臂的坏块一致 ⇒ **同一缺陷，无须上行也能触发**。
- ⇒ **产品风险定量（10 跑收敛）**：8 连持续下行（12 GiB/连）**3/10 次（30%）**出现一条连接的
  数十字节~千字节级损坏。真实业务数据同样会被替换。

## 2. 机理（已证·坏字节转储 + 窗口扫描）

诊断工具 = `tools/p7b_bad_dump.cpp`（首次失配处打印实际/期望字节 + 在下行/上行流里做移位搜索）。

- **每个坏块都等于同一下行流在“正确位置 + 65,536 字节”处的图案**（24/24 字节命中；
  随机概率 2⁻¹⁹²），随后**重新对齐** ⇒ 不是相位滑移，是“读到环里被多写一圈覆盖的新数据”。
- **窗口扫描（每档 6 跑，1 连接 + 16 MiB 上行）**：

| 对端 SO_RCVBUF | 命中轮次 | 坏块来源偏移 − 正确偏移 |
|---|---|---|
| 65,536 | 0/6 | — |
| 98,304 | 0/6 | — |
| **131,072** | **6/6** | **全部 65,536** |
| 262,144 | 6/6 | 全部 65,536 |
| 1,048,576 | 4/6 | 全部 65,536 |

- ⇒ 触发条件 = **板侧发送在飞达到发窗帽 `WIN_CAP_5 = 0xF000 (61,440)`**。
- **算术**：`tcp_tx_frame` 的重传环 = **65,536 B/连接**（`retx_ram` 13 位字 idx = 8,192 字），
  ring 地址 = `seq[15:0]`。设计注释的在飞预算 = `(RING_CAP−1) + 4,095 = 65,534`（仅 **2 B**
  余量），且该注释**自承“现役帽 (0xF000) 下的对应量本轮未重算”**；而窗口门控用 **1 拍陈旧**的
  在飞值 ⇒ “可误开 1 拍（每次最多多放 1 帧）”。`61,440 + 4,096 = 65,536` ⇒ 环地址与
  “一圈之后”的写指针重合 ⇒ **重放读到 +65,536 处的新数据**；checksum 按读回的（坏）字节重算
  ⇒ 对端 TCP 校验通过、按缺失段接收 ⇒ 应用层看到替换型失配。
- 重传计数 `W55 = tcp_tx_frame.stat_retx` 与失配强相关：坏轮 `dW55` 均 >0；小窗档
  `dW55` 也可 >0 但无失配（在飞起不来、环不覆盖）⇒ **环覆盖是必要条件**。

## 3. 缓解方案（0x4C；本轮**未**得到通过时序门的位流，树态已恢复）

- **首选缓解 = `board/wrapper_p4.v` 的 `WIN_CAP_5`：`16'hF000` → `16'hD000`（61,440 → 53,248）**
  （臂 A：唯一零失败端点的构建输入）。该 localparam 单点下发 `tcb.WIN_CAP` /
  `tcp_tx_frame.RING_CAP` / `app_ctrl.WIN_CAP` 三处（同源契约自动保持）。
- 预算（plen_max 4,095 口径）：`53,247 + 4,095 = 57,342`（余 8,194）；
  双帧复合 `53,247 + 2×4,095 = 61,437 < 65,536`（余 4,099）。实测溢出量 = **一个 4,096 B 帧**
  （环碰撞偏移恒为 65,536）⇒ 单帧口径余 4,099 B 即覆盖。备选常量 0xE000（双帧复合仅余 3 B，
  仅当无法接受 0xD000 的时序时才考虑）。
- 代价：单连接最大发送在飞 61,440 → 53,248 B（−13%）。按本链路实测 `srtt 16–27 µs`
  （10G BDP ≈ 20–34 KB），53 KB 仍有 ≥1.5× BDP，吞吐不受限。
- ⛔ **真正的根治**（后续设计项）：在 RTL 里关掉“1 拍陈旧窗口误开 1 帧”的 OPEN 方向漏，
  或给重放加上“环安全跨度”守卫；本轮的帽值回退只是恢复设计原本假设的余量。

## 3b. 0x4C 构建进展（2026-11-30 03:00）

- **臂 A**（`run_build_0x4C.bat`：impl `Performance_Auto_1` + synth `Flow_PerfOptimized_high`）：
  **TIMING_FAIL @ 零界** —— `WNS = 0.000` / WHS +0.008 / **0 失败端点**，报告逐字
  "All user specified timing constraints are met"；门要求 `WNS > 0` 严格成立 ⇒ 隔离为
  `.TIMING_FAIL`（**禁烧**）。失败件归档 `build_fail_0x4C_auto1/`（timing/util/drc/clkinteract/stdout）。
  这是**门/舍入口径撞零**（0x4B 同 RTL 同策略 = +0.033；仅改了 `WIN_CAP_5` 一个常量 ⇒ 确定性
  网表位移，见 #64），不是结构性违例。
- **臂 B**（`run_build_0x4C_b.bat`：**只改一个变量** = impl `Performance_Explore`，综合策略不变；
  0x31 曾用该策略 PASS +0.031）：**WNS −0.239 / 3365 失败端点** ⇒ 归档 `build_fail_0x4C_b_explore/`。
- **臂 C**（`run_build_0x4C_c.bat`：impl `Performance_ExtraTimingOpt` + synth Flow_Perf）：
  **WNS −0.175 / 2431 失败端点** ⇒ 归档 `build_fail_0x4C_c_eto/`。
- **臂 D**（`run_build_0x4C_d.bat`：常量换 **0xE000**，策略回到已证组合 Auto_1 + Flow_Perf）：
  **WNS −0.978 / 11,720 失败端点** ⇒ 归档 `build_fail_0x4C_d_e000/`。
- ⇒ 四臂对比：**0xD000 + Auto_1 是唯一“零失败端点”的输入**（WNS 0.000 撞门限），
  其余策略/常量输入都是整族违例（2–12k 端点）—— 策略换向在本树上不是抽签，是坏输入。
- **08:00 收尾决定**：距截止不足以再做一轮构建+验证 ⇒ **树态恢复 `WIN_CAP_5=0xF000` /
  `BUILD_ID_V=0x4B`（HEAD 与板上产品位流一致）**；缓解/根治排下一轮。下一轮候选见
  OPEN_ITEMS §0-100：① 0xC000+Auto_1；② 用户裁定臂 A 的 0.000 位流（0 失败端点）；
  ③ 根治（关 1 拍陈旧窗 OPEN 漏 / 重放环安全跨度守卫）。

## 3c. 运行时规避（已证·板级；可与 RTL 修复并行使用）

- **对端 SO_RCVBUF ≤ 64 KB** ⇒ 对端通告窗低于板侧 `WIN_CAP`，在飞不触帽 ⇒ 环不覆盖。
- 8 连 + 每连 4 MiB 上行、每连 16 MiB 下行、100 轮：**rcvbuf 64 KB ⇒ 0/100 轮失配**；
  同构型 rcvbuf 1 MB ⇒ **13/60 轮**（22%）。
- **代价（单连 1 GiB 下行、无上行）**：rcvbuf 64 KB = **7,553 Mbps**（wall 1.137 s）vs
  rcvbuf 1 MB = **8,822 Mbps**（wall 0.974 s）⇒ 约 **−14%**（仍高于 6.8 Gbps 达标界）。
- **完整负载验证（8×12 GB soak、无上行、rcvbuf 64 KB，2 跑）**：两跑 `mism=0`（正确性成立），
  但**第 2 跑 conn0 只到 7.86 GB / 419 Mbps（150 s 截止，status=2）**，其余 7 条正常
  （agg 5,229.6 Mbps）；第 1 跑 8/8 完成、agg 9,321.5 Mbps。⇒ **规避的正确性有效（2/2），
  但吞吐/停滞可靠性未建立（1/2 显著退化）**——只能当临时演示旋钮，不能替代修复。
- 适用：演示/正确性优先的部署可先用该 knob；根治仍见 §3/§3b。

## 3d. 机理未答点 + 下一轮仪器（写进 §0-100）

- **已证**：坏块恒 = 流 +65,536（环大小）⇒ 重放读到的环地址已被"一圈之后"的数据覆盖。
- **未答**：为什么在 `WIN_CAP=61,440` 的帽下，写指针能到 **+65,536**（差 4,096 B）。
  候选：
  ① 窗口门 `win_open` 用 **1 拍注册** 的在飞值（`tcp_tx_frame.v:271` 注释："每次最多多放
     1 帧"），但一帧 = 1,460/1,500 B，凑不出 4,096；
  ② 环写指针是否被**重放本身**再写（若重放也写环，指针会额外前进）；
  ③ app/帧器是否存在 4,096 B 级别的段（`PLEN_MAX=1500` 与注释 "plen_max 4095" 不一致）。
- **下一轮第一件仪器（一次构建，NW+1）**：每连接 **在飞水位最大值** `max(snd_nxt−snd_una)`
  （或 `max(ring_wptr − snd_una)`）—— 直接量出碰撞前的真实在飞，回答 65,536 从哪来。
  有了它再决定根治形态（关 OPEN 漏 / 环安全跨度守卫 / 仅常量）。
- 顺序建议：仪器测量 → 定性 → 根治设计 → 门 → 构建 → bad_dump 0 命中 + 耐力/回归。
- **新增线索（2026-11-30 07:1x）**：坏块粒度恒为 **~164 B**（328=2×164、655≈4×164、980≈6×163；
  且坏块整段 = 流 +65,536 处的内容）⇒ 疑似**重放会话首段长度** `ring_delta = ring_hi − snd_nxt`
  恰好 = 洞大小（`plen_preset = min(1460, ring_delta)`，`tcp_tx_frame.v:923`）—— 即"小的补洞
  重放"读到被覆盖的环地址。若成立，根治的自然落点 = **重放前校验环安全跨度**（`ring_hi −
  replay_seq < 65,536 − plen_max`），或把"小洞重放"与"整窗重放"分流处理。


## 3e. 2026-11-30 晚（23:07）：预注册参数阶梯（按建议执行 ②）

- **用户裁定（2026-11-30 23:10）**：**先 ② 后 ③；① 只作实验用途、不作产品**。
- **背景**：臂 A（0xD000）结构干净（0 失败端点）但 WNS 0.000 撞门；换策略是坏输入
  （B/C/D 整族违例）。⇒ 改走**常量阶梯**（工程量最小的有效变量）。
- **事前准则（先写后跑）**：
  - 档位 = **C000(49,152) → A000(40,960) → 8000(32,768)**，顺序固定；
  - 每档都满足环预算 `cap−1 + 2×4,095 < 65,536`（余量 8,195 / 16,387 / 24,579 B，
    实测溢出量 = 一个 4,096 B 帧 ⇒ 单帧口径更宽）；
  - **取第一个 `WNS>0` 且 setup/hold/PW 端点 `0/0/0` 的档**；三档全不过 ⇒ 停（转根治），
    不再增加档位、不重跑同输入；
  - 每档 = 一次独立构建（不同常量 ⇒ 不同输入），同策略组合 Auto_1 + Flow_Perf。
- **状态（2026-12-01 03:4x 收口）**：rung 1（C000）**FAIL** = −0.958 / 10,226 端点（`build_fail_0x4C_e1_c000/`）；rung 2（A000）**FAIL** = −0.469 / 家族违例（`build_fail_0x4C_e2_a000/`）；**rung 3（8000）= PASS** —— **WNS +0.014 / WHS +0.010 / setup·hold·PW 端点 0/0/0**（TCB 定向门 PASS），按事前准则**取该档为 0x4C**；位流 sha256 `21b8eb3b48b7c36e599f673088b2824f9143b9f60d6e2d0351a40b687a873af7`（15,431,261 B），归档 `build_ok_0x4C/` + `bits/SHA256_0x4C.txt`；**已 JTAG 烧板**（BID 0x4C / Region0 1M / Region1 64K / NFF=0 / 双 carrier=1 / `0x08=0`）。⚠️ 阶梯到此**停止**（准则 = 取第一个合格档，不加档、不重跑）；③ 根治**备而不用**（§3f 保留）。⚠️ `wrapper_p4.v` 的 `BUILD_ID_V` 注释行在 rung3 构建后**纯注释订正**（C000→8000、rung1/2 读数），常量本身构建时即为 0x8000。
- **板级主验证（2026-12-01 03:45–04:13，0x4C）**：
  - `bad_dump` **24 跑（rcvbuf 131,072 / 1,048,576 各 12）⇒ hits=0 / timeouts=0**（0x4B 基线 = 6/6、4/6）；
  - 8 连上行耐力 **300 轮 ⇒ `bad_rounds=0`**（0x4B 基线 = 40/300；单连基线 22/40）；
  - 标准 soak **×10（8 连 × 12 GiB，无上行，`--check lane8`）⇒ 10/10 `mism=0`**、
    8/8 连接 `status=0 / first=-1 / stall=0`、agg **8,907–9,453 Mbps**（0x4B 基线 = 3/10 命中）；
    每跑 `W97` ∈ {0x20, 0x23}（干净）；
  - **追加 soak ×10（2026-12-01 07:0x，同一协议、同一台架）⇒ 10/10 `mism=0`**（agg 8,961–9,390 Mbps）
    ⇒ **0x4C 标准 soak 合计 20/20 `mism=0`**（`raw/0x4C_soak_extra10_20261201.log`）；
    **同日对照 = 测量版 0x4D-M 同协议 soak 1/1 命中（mism=1,961）** —— 同环境、不同帽，
    把"0x8000 帽使缺陷消失"钉成同会话可比较的证据；
  - **600 轮 × 8 连（`sx_multi_loop_p1.sh`，生产映射）⇒ `rounds_with_events=0`**（rc=0）；
  - **ARM（`r1_board_accept_0x4C.sh`）全 PASS**：B / B2 8/8 / A `dW7=8` / T latency 2.28 s（设计 3.44）/
    C 12/12 + 6/6。⚠️ 第一次 ARM 跑报 `ARM_A_AGING FAIL dW7=0` 与 `T latency 0.03 s`，根因 =
    **peer `/tmp` 被清空、`raw_probe_table.sh` 等 raw-SYN 工具缺失**（fill 未注入，dW6=0）——
    补齐工具（含重建的 `raw_probe_table_p1.sh` / `raw_syn_table_probe_p1.py` / `raw_syn_burst_p1.py`，
    p1 原件曾只存在于 peer /tmp）后重跑全 PASS；**该 FAIL 是工具伪影、不是板回归**；
  - **c→d ×3（`f2_disc6_0x45.sh cd 0 <tag>`）⇒ 48/48 连接 `SINK_CONN 0 OK` / `mism_bytes=0` /
    `first_mismatch=-1`**（16 连接/跑 ×3）。
  - 收尾快照 **W97=0x20、`0x08=0`**（干净；BID 全程 = 0x4C）。
  - **独立复跑（同一 0x4C，04:14–04:20，原始件 `raw/0x4C_validate_final.log` /
    `raw/0x4C_up300_final.log`）**：`bad_dump` 24/24 `hits=0`、耐力 **300/300 `bad_rounds=0`**
    ⇒ 两项主判据 **n=2 独立跑**均 0 命中（0x4B 基线 6/6、4/6 与 40/300）。
- ⇒ **0x4C 通过全部验证，转正产品位流**（0x4B 基线的全部回归项在 0x4C 上复现且 TX-ring 缺陷消失）。
  ⭐ **OCC 停读判别已在 0x4C 上复跑（2026-12-01 06:45，`raw/OCC_0x4C_{r1,stall_win,probe_win}.txt`）**：
  `W62_STALL = 12,304`（前件成立）、8/8 连接；**stall pcap：conn0 窗 = 0，conn1..7 全 12,288**；
  **probe pcap：0 / 12,280**（1 B 探针发出并被 ACK）；⇒ OCC=1 判别与 0x4B 同口径复现。
  ⚠️ 垃圾探针会把 app 实例 mismatch 粘滞位置起（W97[15:8]=0xff）⇒ 已重烧清洗（现态 W97=0x23，
  [15:8]=0；`0x08=0`、双 carrier=1）。
  - ⚠️ **工具伪影已排除**：早前一次 300 轮报 `bad_rounds=300` 且 W97[8]/W54 爆，根因 = 我方
    `p7b_bad_dump` 的**部分发送 bug**（`send()` 部分返回时余字节被丢弃 ⇒ 上传流出现空洞 ⇒
    板内 app RX 校验器相位错位，W54 每跑 +16.5 MB）。已按 **ppos-续发**修复并重编（peer
    `/tmp/p7b_bad_dump`），修复后 4 连预跑与 24 跑正式验证的 W97/W54 全部干净 ⇒ 该伪影不计入 0x4C 判定。
- **通过后的验证计划**（在 0x4B 基线上对照）：
  1. `bad_dump`：rcvbuf 131,072 / 1,048,576 各 ≥12 跑（1 连 + 16 MiB 上行）⇒ 期望 **0 命中**
     （0x4B 基线 = 6/6、4/6）；
  2. 8 连上行耐力 300 轮 ⇒ 期望 `bad=0`（0x4B 基线 40/300 轮）；
  3. 标准 soak ×6~10（无上行）⇒ 期望 0 失配（0x4B 基线 3/10）；
  4. 标准回归：600 轮、ARM、c→d。
  5. 全绿 ⇒ 0x4C 转正产品位流（OCC=1 + 安全发窗帽）。

## 3f. ③ 根治设计草案（阶梯失败时执行；先仪器、后改动）

### 3f.1 仪器（第一刀，必需）
- **NW+1 快照字**：每连接 `max(snd_nxt − snd_una)` 水位（8 连 × 32 位 → 选最大值即可；
  或直接 `max(ring_wptr − snd_una)`）。目的 = 直接量出碰撞前真实在飞，回答"帽 61,440 下
  为何写指针到 +65,536（差 4,096）"。
- 采集条件：`tcp_tx_frame` 内已有 `rb_snd_nxt/rb_snd_una` 读口（同拍），最大值寄存 + 清口
  （复位/新会话）。**纯观测**，不进门控路径（同 W67 的手法：只喂计数器 CE）。
- 判据：在 bad_dump 命中跑里读该字；若 = 65,536+x 则证实在飞越过帽；若 ≤61,440 则说明
  别名来自"环写指针 ≠ 在飞"（候选：重放写环 / 4,096 段）。

### 3f.1b RTL 证据（2026-12-01 02:2x 现读）
- **重放不写环**：`rtl/tcp_tx_frame.v:933` `wr_tap = accept && !drain_r && (s_axis_tkeep != 0) && !len_bad`
  —— 环写口只由 **app 输入帧的接受**驱动；重放走 `fdin_ring` → 发送 FIFO（`:926/:929`），
  **不回写环**。⇒ 环写游标 `tap_seq` = app 已接受数据字节（帧首由 `rb_snd_nxt` 重同步，`:936`）。
- ⇒ "坏块 = 流 +65,536" 要求**环写游标曾到过 replayed_seq + 65,536**。在 TCB 在飞帽
  61,440 下这不应发生 ⇒ 候选：① ①拍陈旧窗漏（`wnd_open` 注册值，最多多放 1 帧）；
  ② **环游标与 TCB 在飞发生分叉**（例如 `tap_seq` 在 start 重同步点与 `rb_snd_nxt` 的
  1 拍陈旧差、或帧中止/收尾路径的残字节）。仪器应同时量 `max(tap_seq − rb_snd_una)`
  与 `max(rb_snd_nxt − rb_snd_una)`，两者分叉即定位到 ②。
- **据此改守卫口径（R2′）**：启动门守卫用**环游标**而不是 TCB 在飞：
  `(tap_seq − rb_snd_una) + plen <= 65,536 − margin`（`tap_seq` 是环的权威写位置；
  对 ② 也有效）。代价 = 32 位减法 + 比较（start_data 门，非数据路径）。
- **另一候选（现成仪器可查）**：重放上界 `ring_hi`（= `whi_r[conn]` 在 svc 拍锁存）若**陈旧/偏大**，
  `ring_delta = ring_hi − rb_snd_nxt` 会把重放跨度推到 >65,536 ⇒ 环别名。
  板侧已有 **W57 = `tx_retx_hi`（回卷重放上界，会话中有效）** 与 **W58 = retx_active**，
  并可读 W55（retx 次数）—— 在 bad_dump 命中跑里同窗采样这三个字即可判别
  （若 W57 相对相邻快照跳变 ≫ 窗口 ⇒ 锁定此候选）。
  ⚠️ 该路线的根治 = `whi_r`/`ring_hi` 的装载与钳位复核（0x1C 刀的历史面），不是启动门守卫。

### 3f.2 改动候选（按优先级）
- **R2（首选）= 帧启动"环安全跨度"守卫**：`start_data` 门追加
  `(rb_snd_nxt − rb_snd_una) + plen <= RING_SAFE`，其中 `RING_SAFE = 65,536 − GUARD`
  （GUARD ≥ 4,096 + 余量）。位置 = `tcp_tx_frame.v` 的 S_IDLE 启动门（与 `wnd_open`
  同门位），输入用已有的 `rb_*` 读口（同拍现读，非 1 拍陈旧）。
  - 预期代价：32 位减法 + 比较（~3–4 级），落在启动门而非数据路径；需定向 STA 核
    `start_data` 锥。
  - 行为：在飞接近安全界时**暂缓新帧**（不是丢帧）；窗回落后自然恢复。
- **R1（备选）= 关闭 1 拍陈旧窗**：`tcb.win_open` 改组合现算。风险 = 该门当初为时序而
  寄存（`tcp_tx_frame.v:97-101` 注释），组合化可能吃掉 DP 余量 ⇒ 只作 R2 不奏效时的备选。
- **R3（最后）= 重放侧约束**：`ring_start` 前判 `ring_hi − rb_snd_nxt <= RING_SAFE_SPAN`；
  ⛔ 单独使用不闭合（洞可能在该跨度外，跳过重放只会把问题推给 RTO）⇒ 只作 R2 的补充。

### 3f.3 门与验收（③ 全链）
1. 单元 TB（新）：驱动 `snd_una/snd_nxt` 差 = 安全界−1 / 界 / 界+（含 4,096 帧），断言
   - 界内：帧照常启动；
   - 界外：不启动（tready 可收但不成帧 / 或启动门保持），`stat` 计数 +1；
   - 变异：去掉守卫 ⇒ TB 必红（有牙）。
2. 幽灵臂：全链 TB 里构造"高在飞 + 重放"，断言环地址不再跨圈（或至少守卫使在飞不越界）。
3. 构建门：WNS>0 且 0/0/0；定向 STA `start_data` 锥不加深。
4. 板级：bad_dump 0/12 × {128 KB, 1 MB}；soak 0/10；耐力 0/300；600 轮 + ARM + c→d。
5. 若 R2 的时序也过不去 ⇒ 回退到"常量阶梯最后一档"或请用户裁定。

## 4. 验证计划（0x4C）

1. `bad_dump`：rcvbuf 131,072 / 1,048,576 各 ≥12 跑（1 连 + 16 MiB 上行）⇒ 期望 **0 命中**
   （0x4B 基线 = 6/6、4/6 命中）。
2. 8 连上行耐力 300 轮 ⇒ 期望 `bad=0`（0x4B 基线 = 40/300 轮）。
3. 标准回归：600 轮 × 8 连、ARM、c→d、soak（0x4B 基线全绿）。
4. OCC A/B 复跑（0x4C vs 0x4B？OCC 语义不变；只需确认 0x4C 上 OCC=1 判别仍成立）。

## 5. 原件

- 工具：`tools/p7b_bad_dump.cpp`（源码）· `/tmp/p7b_bad_dump`（peer 二进制）。
- 日志：`raw/RETXALIAS_*`（本轮窗口扫描/坏块转储）· `raw/up_endurance_0x4B.log`（300 轮耐力）。
- 相关：`OCC_AB_0X4A_0X4B_20261130.md`（OCC A/B；本缺陷与 OCC 无关，0x4A 上同样出现过的
  1142/1144 B 失配即本族）。

## 3g. 2026-12-01 04:2x：③ 根治第一步 —— 测量版 0x4D（**预注册，先写后跑**）

- **用户裁定**：`先2后3` ⇒ ② 已收口（0x4C 转正产品，见 §3e）；本节 = ③ 的仪器阶段
  （§3f 的"先仪器、后改动"）。
- **测量版 0x4D-M（非产品）**：RTL = 0x4B 同一功能网表（`WIN_CAP_5`恢复 `0xF000` 以复现缺陷）
  + `tcp_tx_frame` 新增 4 个纯观测仪器，**复用 W57..W60 四个现成快照槽**（零几何变更：
  NW 仍 98 / UNIMPL `0x1B8`；P11_DIAG_SLOT 未定义时生效）：
  | 字 | 原语义（本构建不可读） | 测量版语义 |
  |---|---|---|
  | W57 (0x104) | `o_retx_hi` | **span_max** = `max(ring_delta)` @ `ring_start`（重放跨度上界；`!ring_ovf` 前置，已先打拍再比较） |
  | W58 (0x108) | `o_retx_active` | **whi_skip** = `(upd_wr_data && retx_active)` 次数（活帧完成但 `whi_r` 被跳过的次数） |
  | W59 (0x10C) | slow_tx ovf（恒 0） | **ringovf** = `ring_eval && ring_ovf` 上升沿次数 |
  | W60 (0x110) | slow_rx ovf（恒 0） | **inflight_max** = `start_data` 拍 `win_inflight` 的最大值（16 位） |
  仪器只驱动计数器 CE，不驱动任何功能门；事件/操作数先打一拍，比较在寄存器之间（避免新长锥）。
- **板级协议**：烧 0x4D-M ⇒ ① 空载读数必须全 0（复位见证）；② 标准 soak 1 次（8×12 GiB、
  无上行）⇒ 期望 `span_max ≤ 32,768+1500`、`ringovf=0`、`whi_skip` 可 >0（仅登记）；③
  `p7b_bad_dump --send-bytes 16777216 --rcvbuf 1048576` 最多 12 跑（0x4B 基线 = 4/6 命中），
  每跑后读 `W97 + W55 + W57..W60`；命中跑 = `BADDMP at`。
- **预注册判据（先写后跑；命中跑上判）**：
  - **R1（重放跨度）**：若 `W57 > 65,536 − 1,460 = 64,076` ⇒ **重放范围超环**成立
    （`ring_hi`/`whi` 路径为充分因）⇒ 根治 = `ring_hi` 在 svc/ring_start 处夹到
    `rb_snd_una + RING_SAFE`（R3 型守卫）。
  - **R2（越顶路径）**：若 `W59 > 0` ⇒ `ring_ovf` 会话实际发生 ⇒ 根治必须处理该路径
    （`ring_restore` 在 ovf 下被 `!ring_ovf` 结构性挡住 ⇒ `snd_nxt` 停在 snd_una；
    修 = 越顶时恢复 `snd_nxt := retx_hi`（或等价的安全重基））。
  - **R3（whi 跳过）**：若 `W58 > 0` 且 R1/R2 同时成立 ⇒ 机制 = 活帧完成时 `whi_r` 未随
    `snd_nxt` 前进（`!retx_active` 门）⇒ `ring_hi` 选到陈旧低水位；修 = 允许活帧完成在
    `retx_active` 期间推进 `whi_r`（需证明重放帧不会走 `upd_wr_data`）。
  - **R4（在飞真越界）**：若 `W60 ≥ 65,536` ⇒ 在飞确实越过环容量 ⇒ 根治 = 启动门环安全跨度
    守卫（R2′，用环游标 `tap_seq − rb_snd_una` + `PLEN_MAX`）。
  - **R5（无候选）**：若命中跑上 R1–R4 全部不成立（`W57 ≤ 64,076 ∧ W59=0 ∧ W58=0 ∧
    W60 < 65,536`）⇒ 四候选均不足 ⇒ 仪器面不够，下一版补 `max(tap_seq − rb_snd_una)` 与
    `max(ring_hi − rb_snd_una @svc)` 两个直接量（需 +2 字几何）。
- **读数纪律**：每跑读前必须先 `0x18←1` 触发快照；W57..W60 是**测量版语义**，引用时必须带
  本节表；0x4C 产品位流上这四个槽的读数（retx_hi/active/ovf/ovf）**不能**与本节混用。
- **状态**：构建 0x4D-M 在飞（2026-12-01 04:19 起）。读数与裁定见 §3h（待填）。

## 3h. 2026-12-01 05:2x：0x4D-M 测量结果（**R1 成立**）+ 0x4E 根治预注册

- **构建 0x4D-M**：`P7B_VERDICT = OK`；**WNS +0.014 / WHS +0.010 / WPWS 0.000 / 端点 0/0/0**；
  TCB 定向门 PASS；sha256 `b760a7dd38516614d22e32b1e9a735a8bf6958862bd793b1cfe07458fb14b643`
  （15,431,261 B）；已 JTAG 烧板（BID 0x4D / NW 98 / NFF=0 / 双 carrier=1 / QSPI 零写入）。
- ⚠️ **读数协议故障（工具侧，已修）**：首跑 `meas_0x4D_board.sh` 的 `rdall` **没有先调 `snap()`**
  ⇒ 12 跑 + 1 soak 全部读的是"从未触发"的初始快照页（全 0）。**修法 = 先 `0x18←1` 并轮询
  `0x1c` bit1 (done)** 再读（`p7b_snap.sh` 的 `trig()` 同款）。⇒ 首跑打印的 W55..W60 全 0
  一律作废；**累计计数器在修复读数后仍有效**（max/事件计数器自复位累加）。
- **0x4D-M 读数（触发后、soak + 12 次压力跑之后的累计值）**：
  `W55=0x1293 (4,755)` · **`W57=0x000100a4 (65,700)`** · `W58=0x4dc0 (19,904)` ·
  `W59=0x0` · **`W60=0xef88 (61,320)`** · `W97=0x23`。
- **soak 负对照（同时段）**：`MULTI_SUM conns=8 ... mism=1961 agg_Mbps=9251.3` —— **缺陷在
  0x4D-M 上复现**（0x4C 同构型 10/10 `mism=0`）；12 次 `bad_dump` 压力跑本轮 `hits=0/12`
  （同环境 0x4B 历史基线 4/6 ⇒ 压力跑的命中率本轮不可用；**soak 是本轮的有效触发器**）。
- **按 §3g 预注册判据**：
  - **R1 成立（重放跨度超环）**：`W57 = 65,700 > 65,536`，**超出恰 164 B** —— 与 §3d 的
    "坏块粒度 ~164 B"（328=2×164、655≈4×164、980≈6×163）**逐数吻合**；且 24/24 坏块内容
    = 流 +65,536 ⇒ **重放读到"一圈之后"的数据**。**这是测量而非推断。**
  - **R3 成立（whi 跳过可达）**：`W58 = 19,904 > 0`（活帧完成时 `retx_active=1` ⇒ `whi_r`
    未随 `snd_nxt` 前进；它是"陈旧低水位"方向，**不是**跨度超界的直接原因 ⇒ 登记为
    配套项/性能项，待查）。
  - **R2 不成立**：`W59 = 0`（`ring_ovf` 会话未发生）。
  - **R4 不成立**：`W60 = 61,320 < 65,536`（门采样在飞从未越环；帽子按采样值工作）。
  - ⇒ **跨度超环 ≠ 门采样在飞超环** ⇒ 两者之间有一个**未建模的放大器**。结构线索（源码现读）：
    `tcb.win_open` 是**注册**输出且 `win_id = rb_id`（`wrapper_p4.v:.win_id(rb_id)`）⇒
    `rb_id` 被 `svc/ring_eval/scan_now/probe_sel/ack_pend` **借走**的那些拍，`win_open` 采样的是
    **别的连接**的在飞（空闲槽 = 在飞 0 ⇒ 门开）。`tcp_tx_frame.v` 的 RING_CAP 注释自己写了
    "连接切换 (scan/svc/ack 旁路 rb_id) 同效"，但把它量化为"每次最多多放 1 帧"——**实测表明
    累计可越过环容量**（真在飞可逼近对端通告窗 65,535，whi 随之前进）。
- **根治（0x4E，预注册）**：`tcp_tx_frame` 两分支同款 **`ring_hi` 跨度钳位**，
  `RING_SAFE = 61,440`（65,536 − 4,096）：
  ① 跨度 `whi − snd_una ≤ RING_SAFE` ⇒ 原样用 `whi`；
  ② `whi ≤ snd_nxt` 但跨度超界 ⇒ `ring_hi := snd_una + RING_SAFE`（只重放安全前缀；
     前缀被 ACK 后下一次会话跨度收窄，逐次覆盖尾部）；
  ③ `whi > snd_nxt`（回绕保护）⇒ `ring_hi := snd_nxt`（delta 0，本会话不重放）。
  - **成功判据（先写后跑）**：构建 WNS>0 / 端点 0/0/0；烧板后
    **(a) `W57 (span_max) ≤ 61,440`**（直接见证钳位生效；负对照 = 0x4D-M 的 65,700）；
    **(b) 标准 soak `mism=0`**（负对照 = 0x4D-M 的 1,961）；**(c) 12 次压力跑 `hits=0`**；
    **(d) 吞吐不退化**（soak agg ≥ 8.5 Gbps）。任一不满足 ⇒ 记录并停在实验面。
  - **若 (a) 成立但 (b) 仍有失配** ⇒ R1 不足（候选 = §3h 的 R3/live-frame 写环），转下一刀。
- **状态**：0x4E 构建在飞（2026-12-01 05:4x 起）。
- **0x4E 构建结果（2026-12-01 06:38）= TIMING_FAIL**：**WNS −0.241 / TNS −368.464 /
  setup 失败端点 3,541 / 411,100**；WHS +0.009 / hold 0 / PW 0。**最差族 = 既存
  `u_tcp_tx/u_fifo_b/wptr_reg[1] → u_tcb/{rcv_nxt,snd_nxt}_r_reg[*]/CE`**（DP 组
  `g_hw.clk_out0`；16 级，布线 72%）—— **不是新比较器本身**（同基准、无守卫的 0x4D-M
  = +0.014），而是守卫改动引起的整体放置位移把**0x30 同族**（当年 −0.418、0x31 用
  `Performance_Explore` 救回）再次推负。位流已隔离 `*.TIMING_FAIL`（**未烧**），
  报告归档 `build_fail_0x4E_rootfix/`（含 `TIMING_VERDICT.txt`）。
- **按预注册：停**（不加臂、不重跑同输入）。**晚间续接 = 守卫 v2（时序友好形）**：
  svc 拍只把 `{whi_r[svc_id], rb_snd_una}` 打进寄存器（`span_ev/span_whi/span_una`）；
  **下一拍再做 reg-to-reg 比较**（`span_bad`），并把 `ring_hi` 的第二写
  （`<= span_una + RING_SAFE`）与该拍绑定；同时 `ring_start` 在检查挂起拍（1 拍）
  用 `span_ok_r` 门住。目标 = 把比较器从 svc 拍长锥移到**两个寄存器之间**，
  语义不变（①安全⇒原样 ②超界⇒安全前缀 ③whi>snd_nxt⇒不重放）。
  届时先跑一次定向 STA（`ring_hi`/TCB CE 族）再全构建；如仍落 0x30 同族 ⇒ 备选
  `Performance_Explore`（历史 0x31 成功、0x4C-rungB 失败，按预注册单变量臂判）。
- **本轮收尾状态（2026-12-01 06:4x）**：**树已恢复到产品 0x4C**（`WIN_CAP_5=0x8000` /
  `BUILD_ID_V=0x4C` / 无仪器）；**板已重烧 0x4C**（BID 0x4C / NFF=0 / 双 carrier=1）。
  测量/根治的 RTL 改动存档 = `RTL_TXRING_MEAS_FIX_20261201.patch`（含两分支仪器 +
  跨度守卫 + wrapper 仪器接线/BID/cap 改动；重建 0x4D-M 需先打此补丁）。
  原始件：`build_meas_0x4D/`（PASS, WNS +0.014, sha `b760a7dd…14b643`）·
  `build_fail_0x4E_rootfix/` · `bits/SHA256_0x4D.txt` · `meas_0x4D_board.sh` ·
  peer `meas0x4D_20261201_052304/`（soak.log + r_1..12.txt）。

## 3i. 2026-12-05：守卫 v2（两拍流水）实现 + **预注册解读**（先写后跑）

- **构建 0x4F**（`run_build_0x4F_guardv2.bat`；env 同 0x4E：c4 / APP8 / OCC=1 / CDC=1 /
  `p11fix_fin_r1_r3b2` / impl `Performance_Auto_1` / synth `Flow_PerfOptimized_high` /
  `P11_DIAG_TX=1`；`P11_DIAG_SLOT` 未定义 ⇒ W57..W60 = 测量仪器）。
  - 配置 = 0x4C 产品 RTL + **守卫 v2** + **WIN_CAP_5 恢复 0xF000**（缺陷可复现档）+
    W57..W60 仪器；BID **0x4F**。⛔ 非产品（产品仍 0x4C）。
- **v2 实现**（两分支同款；`rtl/tcp_tx_frame.v`）：
  1. svc 拍（`svc_x`/`svc`）只打拍操作数：`span_whi <= whi_r[svc_id]`、`span_una <= rb_snd_una`、
     `span_inwin <= (whi ≤ snd_nxt 且 whi ≥ snd_una，均回绕安全序)`、`span_pend <= 1`；
     `ring_hi` 第一写保持 HEAD 原式（whi ≤ snd_nxt ? whi : snd_nxt）。
  2. **下一拍**（`span_pend=1`）在寄存器之间比较：`span_bad_nxt = span_inwin &&
     (span_whi − span_una > RING_SAFE)`；真 ⇒ 第二写 `ring_hi <= span_una + RING_SAFE`。
     同拍 `span_pend` 清 0（若同拍又起新会话 = 仅 retx_deny 路径 ⇒ 让新的第一写胜出）。
  3. `span_pend` 拍整块让位：`ring_start`/`replay_jump`/`ring_restore`/`fin_repush` 全部
     `&& !span_pend`，`if (ring_eval && !span_pend)` 包住 FSM 的 ring 启动/排空块 ——
     **ring_eval 本身保持 1**（start_data/scan 等仍被挡，不打开新数据帧的口子）。
  4. 仪器保持 0x4D-M 语义；`ring_start` 已被 `!span_pend` 门住 ⇒ `span_max` 只记录
     **定稿后**的跨度（悬起拍的不定稿 delta 不会污染判据 (a)）。
- **预注册判据（沿用 §3h；先写后跑）**：(a) `W57 ≤ 61,440`；(b) 标准 soak `mism=0`；
  (c) 12 次压力跑 `hits=0`；(d) soak agg ≥ 8.5 Gbps。负对照 = 0x4D-M（span 65,700 / soak
  mism=1,961）。
- ⛔ **预注册解读（本轮新写的关键分析，板测前登记录）**：**环上界钳位只限制重放的"尾"，
  不能恢复"头"**。若真在飞 `W = whi − snd_una > 65,536`，则环里 seq 地址 `snd_una[15:0]`
  的最新写者 = `snd_una + 65,536`（§2 已证坏块 ≡ 流 +65,536）⇒ 重放首段的前 `W − 65,536`
  字节**在 svc 之前就已被覆盖**，与 `ring_hi` 取多大无关。因此：
  - (a) 应 **PASS**（钳位生效时 `ring_delta == RING_SAFE` 逐位可读）；
  - (b) 若本轮仍出现 `W > 65,536` 的会话 ⇒ **按本分析应仍失配**（首段前缀坏）；
    ⇒ 依 §3h 决策树 = **R1 不足**，下一刀 = **发送侧跨度门**（见下），不是再调 RING_SAFE。
  - 若 (b) 反而 PASS ⇒ 说明实际触发路径与上述模型不符（本轮分析被证伪），按结果重新归因。
- ⛔ **R4 的口径订正（本轮分析）**：§3g 的 R4 用 **W60 = gate 采样在飞** < 65,536 判"在飞
  未越界"——**那是门自己的样本（注册值、可能属于别的连接），不是真在飞**。**W57 = 65,700
  > 65,536 本身就是真在飞越过环容量的证据**（`whi == snd_nxt` 于正常发送；svc 后 rewind
  至 `snd_una` ⇒ `ring_delta = W`）。⇒ R4 的"不成立"是**仪器口径产物**，不是事实。
- **下一刀候选（R2′，发送侧跨度门）**：在帧启动拍（`start_data`）用**当拍** `rb_*`
  （该拍 `rb_id == start_id` 由 `!ack_pend_r/!svc/!ring_eval/!scan_now` 结构性保证）判
  `(rb_snd_nxt − rb_snd_una) + PLEN_MAX ≤ RING_SAFE`，不满足则不启动（tready 同门，坑 10）。
  **时序风险**：这正是 P6 曾用"注册 win_open"切断的 `rb_* → 比较 → tready → retx_ram WEA/ADDR`
  族；直接加会把算术放回该锥。**首选结构 = 在 `tcb.v` 里维护每连接注册位
  `wopen_r[conn]`**（在 snd_nxt/snd_una/snd_wnd 写事件处按该连接的**新值**重算，含跨度帽
  `min(snd_wnd, WIN_CAP, RING_SAFE−PLEN_MAX+1)`），读口按 `rb_id` 只做 **1 位 mux** ⇒
  门不再依赖"上一拍 rb_id 采样"（这才是旁路的根因：scan_now/ack_pend 拍 `rb_id ≠ start_id`）。
  设计需单独审查（改 tcb 影响两口/TB 镜像）。

## 3j. 2026-12-05 14:2x：0x4F（守卫 v2）构建 = **TIMING_FAIL** ⇒ R1 钳位路线关闭

- **0x4F 构建**（v2 两拍流水 + W57..W60 仪器 + cap 0xF000）：`write_bitstream Complete` 但
  时序门 **FAIL**：**WNS −0.669 / TNS −1958.339 / setup 失败端点 7,239 / 410,109**；
  WHS +0.010 / hold 0 / PW 0；布线 217,210/217,210 全通、0 错；router 跑满 6 轮全局迭代
  （elapsed ~70 min 才进 timing-driven 阶段）。位流被门隔离（`.TIMING_FAIL`，**未烧**；
  ⚠️ 该隔离件随后被一次**误触发的重复构建**（同一 bat 的第二个调用）的 `create_project -force`
  清掉，盘上已无副本 —— 反正禁烧）。
- **最差族 = `u_tcp_tx2/u_ackq/wptr_reg[5] → u_tcb2/{snd_nxt,rcv_nxt,snd_wnd}_r_reg[*]/{CE,D}`**
  —— 与 0x4E 同一**既存脆弱族**（0x30/0x4E 是 stack1）。v2 把比较器改成 reg-to-reg
  **并没有救回该族**；本构建比 v1（0x4E −0.241/3,541）**更差**（−0.669/7,239）。
- ⇒ **按预注册停**（不重跑同输入、不加臂）。结合 §3i 的功能分析
  （环上界钳位不能恢复已被覆盖的前缀）：**R1 路线（ring_hi 钳位）关闭** —— 既不足够、
  又两次撞既存时序族。
- 归档：`build_fail_0x4F_guardv2/`（TIMING_VERDICT.txt + 全部报告 + 完整 stdout；
  routed dcp 在 `_proj_10g/notes/p7b_build_archive/20261205_141744/`）。
  RTL 改动存档 = `RTL_TXRING_GUARDV2_20261205.patch`（sha256 `1cc00a9f…5bc8`，396 行）。
- **树已恢复产品 0x4C**（`WIN_CAP_5=0x8000` / `BID=0x4C` / 无仪器/无守卫），板未动。

## 3k. 2026-12-05：下一刀 **R2′（发送侧环跨度门）** 设计与预注册（先写后跑）

- **根因闭环**：数据损坏的必要条件 = **真在飞越过环容量**（`snd_nxt − snd_una > 65,536`
  ⇒ `snd_una` 的环地址已被 `snd_una+65,536` 覆盖）。W57 = 65,700 直接证明它发生过。
  ⇒ 唯一结构性修复 = **在发送侧保证 `snd_nxt − snd_una` 永远不逼近环容量**（不是重放侧钳位）。
- **实现（不改 `tcb` 的阵列写逻辑；只加 16 FF + 一个写事件比较）**：
  1. `rtl/tcb.v`：新参数 `SPAN_K = 59,940`（= RING_SAFE 61,440 − PLEN_MAX 1,500）；
     新输出 `rb_span_ok`；`reg [N-1:0] span_ok_r`（复位 0）。在既有更新 always 的
     `sel=1 (snd_nxt)` / `sel=2 (snd_una)` 两支里更新：
     `sel1: span_ok_r[id] <= (upd_val <= snd_una_r[id] + SPAN_K)`；
     `sel2: span_ok_r[id] <= (snd_nxt_r[id] <= upd_val + SPAN_K)`。
     读口 `assign rb_span_ok = span_ok_r[rb_id]` = **1 位 mux、零算术**。
     ⇒ **无采样陈旧性**：位永远属于 `rb_id` 那条连接（修掉 `win_id=rb_id` 被 scan/ack/svc
     借走造成的旁路）；且只在两个谓词操作数写入时更新（无扫描盲窗）。
  2. `rtl/tcp_tx_frame.v`：新参数 `SPAN_GUARD_EN`（**默认 0** ⇒ 默认构建/各 TB 行为逐字不变）、
     新输入 `span_ok`；两分支 `wire wnd_open = SPAN_GUARD_EN ? (win_open && span_ok) : win_open;`
     （`start_data` / `s_axis_tready` / `ds_guard` 同门继承 —— 坑 10 不破）。
  3. `board/wrapper_p4.v`：`u_tcb/.rb_span_ok→tcb_span_ok`、`u_tcb2→tcb2_span_ok`；
     `u_tcp_tx`/`u_tcp_tx2` 接 `.SPAN_GUARD_EN(1'b1)` + `.span_ok(...)`；
     验证配置 **cap 0xF000** + W57..W60 仪器（同 0x4D-M 语义）；BID **0x50**。⛔ 非产品。
- **不变式（证明）**：门只在新帧启动拍检查**该连接**的 `span_ok_r`，即最近一次
  `snd_nxt/snd_una` 写事件后的 `snd_nxt ≤ snd_una + SPAN_K`。帧启动后该帧最多写
  `PLEN_MAX(+8 abort)` 字节 ⇒ 环写指针上界 `H ≤ snd_nxt + 1508 ≤ snd_una + 61,448`
  `< snd_una + 65,536`（余 4,088 B）⇒ **任何未 ACK 字节都不会被环写覆盖**。
  `snd_nxt` 只在帧完成（RX_FIN）时推进、且同事件更新 `span_ok_r` ⇒ 无窗口外增长。
- **预注册判据（先写后跑）**：
  (a) **标准 soak（8×12 GiB，cap 0xF000）`mism=0`** —— 负对照 = 0x4D-M 同构型 `mism=1961`；
  (b) `bad_dump` 12 跑（16 MiB 上行、rcvbuf 1 MB）**`hits=0`**；
  (c) soak `agg ≥ 8.5 Gbps`、8/8 连接完成（门不得造成停滞/吞吐塌陷）；
  (d) 仪器 `W57 (span_max) ≤ 61,440`（真在在飞上界；负对照 0x4D-M = 65,700）。
  - 若构建 TIMING_FAIL ⇒ 单变量臂：① `Performance_Explore`（0x31 曾成功）；
    ② 去仪器（若怀疑仪器参与）；③ 扫描器变体（tcb 新读口 + 16 拍轮扫，避开写口）。
  - 若 (a)(b)(c) 过而 (d) 不过 ⇒ 仪器语义与门不同源，先复查仪器再下结论。

## 3l. 2026-12-05 14:4x：0x50 在 synth 检查点中止（新锥 −1.713/31 级）→ R2′ v2（事件打拍 + 阵列重算）→ 0x51

- **0x50（R2′ v1：比较器直接挂 `upd_val`）**：synth 检查点 STA 实测**新锥成为全局最差** —
  `u_tcp_tx/recv_first_reg/C → u_tcb/span_ok_r_reg[*]/D`，**slack −1.713 ns / logic 31 级**
  ⇒ 正是既存 TCB 写口族被我们的比较器**延长**（`upd_val` 是 wrapper 写口 mux 的组合值）。
  **在 impl 启动后立即停**（未等布线；log = `build_abort_0x50_synthsta/`；无位流）。
- **R2′ v2（= 0x51）**：tcb 写口 case **恢复逐字原样**（写锥不变）；只新增：
  - `span_ev_d <= upd_wr && (sel==1 || sel==2)`、`span_id_d <= upd_id`（事件打拍, 1 拍）；
  - 下一拍 `span_ok_r[span_id_d] <= snd_nxt_r[span_id_d] <= snd_una_r[span_id_d] + SPAN_K`
    —— 此时阵列寄存器**已含本次写的新值** ⇒ 谓词两端都是寄存器（mux→加常数→比较，~4–6 级）；
  - 其余 (rb_span_ok 1 位 mux / SPAN_GUARD_EN / wrapper 接线) 与 v1 相同。
  - 单元门 `tb/tb_tcb_span.v` 更新为"写后一拍检查"：**14/14 PASS**（复位/边界 K 与 K+1/
    una 推进/rewind/32 位回绕/每连接隔离）。
- **BID 0x51**；0x50 标为"synth 检查点弃用（无位流、未烧）"。预注册判据沿用 §3k。

## 3m. 2026-12-05 16:2x：0x51（事件打拍形）也 TIMING_FAIL → 判定 = **TCB 写口族不可再挂任何负载** → v3 = tcb 读口 D + wrapper 16 拍轮扫（0x52）

- **0x51（R2′ v2：`span_ev_d`/`span_id_d` 事件打拍 + 下一拍阵列重算）**：
  布线后 **TIMING_FAIL**：WNS **−0.598** / TNS −2811.107 / **setup 失败 9,336 / 409,748**；
  WHS +0.008 / hold 0 / PW 0；布线全通/0 错。最差族 = `u_tcp_tx/u_fifo_b/rptr_reg[2] →
  u_tcb/{snd_una,snd_nxt}_r_reg[*]/CE`（stack1 TCB 写口族）。
- **归因（与 0x4C 基线同族余量对照，已证·构建）**：0x4C 的 `P11_STA_TCB_*` 十二族最小 =
  **A +0.065 / B +0.219 / C +0.130 / D +0.317 / E +0.214 / F +0.124 / A2 +0.142 /
  B2 +0.056 / C2 +0.114 / D2 +0.049 / E2 +0.059 / F2 +0.106 / G2 +0.100 ⇒ MIN +0.049**。
  0x51 的 `span_ev_d <= upd_wr && (sel==1||sel==2)`、`span_id_d <= upd_id` 给
  **upd_wr/upd_sel/upd_id 三个 CE 锥输入网直接加负载** ⇒ 该族 −0.598（相对 0x4C 恶化 0.65）。
  0x50 的 synth 新锥 −1.713/31 级是同一件事的更严重形态（比较器挂在 `upd_val` 上）。
  ⇒ **结论：TCB 写口网络（upd_wr/upd_sel/upd_id/upd_val）不能再挂任何逻辑**。
- **v3（0x52）**：
  - `rtl/tcb.v`：**恢复原文**（写口 case 逐字不变）+ 新增**只读扫描口 D**：
    `sd_id` → `sd_snd_nxt` / `sd_snd_una`（与 ra/rb/rc 同构的组合读 mux）。
  - `board/wrapper_p4.v`：per-stack 16 拍轮扫（port0/port1 各一套）：
    `sp_scan <= sp_scan+1; span_ok_w[sp_scan] <= (sd_snd_nxt <= sd_snd_una + R2_SPAN_K);`
    门 = `span_ok_w[rb_id]`（1 位 mux）。**写口零负载**。
  - `R2_SPAN_K = 56,916` = 61,440 − 3×1,508：扫描值最多滞后 16 拍（≤2 帧完成，每帧
    ≤1,508 B 含 abort 余量）+ 本帧启动 ≤1,508 B ⇒ 环写指针 `H ≤ snd_una + 61,440
    < snd_una + 65,536`（余 4,096 B）。空连接 (nxt=una=0) 扫描后 span_ok=1 是**正确**的
    （环安全；窗口门 `win_open` 仍由 snd_wnd=0 关闭）。
  - `tb/tb_tcb_span.v` 重写为 **scanner 语义**：**16/16 PASS**（复位瞬间 0 / 空连接开 /
    边界 K 与 K+1 / una 推进重开 / rewind / 32 位回绕 / 每连接隔离 / 读口回读）。
  - BID **0x52**；构建在飞（2026-12-05 16:2x）。
- ⚠️ 提交面注记：`901c6859` 已提交的 tcb 是 **v1 直接比较器形**（时序敌对）；0x52 的
  tcb = 原版 + 读口 D（本轮完成后另行提交）。

## 3n. 2026-12-05 17:5x：0x52（读口 D 扫描形）= 布线 −0.297 但 **bitgen DRC 组合环**（已定位并修）→ 0x53

- **0x52 布线时序**（reports 已生成，无位流）：WNS **−0.297** / TNS −691.847 / setup 失败
  5,337 / 410,864；WHS +0.010 / hold 0 / PW 0。最差族 = **`u_app_ctrl2/init_q_reg[0][3] →
  u_app_ctrl2/orph_cnt_reg[15][*]/CE`**（app_ctrl2 既存族）—— **scanner 形已把失败从 TCB
  写口族移开**（相对 0x51 的 −0.598/9,336 明显更好），但 DP 域整体饱和（0x4C 基线 +0.014）。
- **致命项 = DRC LUTLP-1 组合环**（write_bitstream 被拦、bitgen 未跑）：
  `rb_id → span_ok_w[rb_id] → wnd_open → ds_guard → probe_sel → rb_id`（4 LUT 环；
  DRC 点名 net `u_tcp_tx2/u_ackq/retx_id_r_reg[3]`，cell = u_fifo_a/f_seq/f_wnd + u_ackq/plen）。
  为什么 0x51 没炸：0x51 的 `span_ok` 在 tcb 内 (span_ok_r mux) —— 同一逻辑同理会成环，
  但 DRC/优化在那一网表未报（机理未逐一追；**不改变结论**：门按 rb_id 组合选择时不得
  回灌 rb_id 选择链）。
- **修法（0x53）**：`ds_guard` 改用**注册的 `win_open`**（探针仲裁不需要跨度门；span_ok=0
  = 数据帧暂缓，此时允许探针安全）。环断开；数据门 (`start_data`/`tready`) 仍用
  `wnd_open = win_open && span_ok`。`SPAN_GUARD_EN=0` 时逐字不变。
- 归档 = `build_fail_0x52_drcloop/`（VERDICT + 全部报告 + runme）；BID 0x53 构建在飞。

## 3o. 2026-12-05 20:0x：0x53（环修复）bitgen 通过、时序仍 FAIL；放置摆动 0.76 ns ⇒ 启动 0x54（Performance_Explore 单变量臂）

- **0x53 = TIMING_FAIL**：WNS **−0.718** / TNS −2889.322 / setup 失败 **9,926**；WHS +0.010 /
  hold 0 / PW 0。**write_bitstream 成功**（ds_guard 改用注册 `win_open` 后 DRC LUTLP-1
  消除 —— 组合环修复有效）。最差族 = **TCB 写口 CE 族**（`u_tcp_tx/u_fifo_a/wptr_reg[6]_replica →
  u_tcb/snd_nxt_r_reg[13][*]/CE`）。
- **关键观测（放置敏感度实测）**：0x52（scanner，ds_guard 仍用 `wnd_open`）布线 −0.297、
  最差族 = `u_app_ctrl2/orph_cnt`；0x53（同 scanner + 只改 ds_guard 一个操作数 + BID）
  最差族换成 TCB 写口且恶化到 −0.718 ⇒ **两个几乎相同的网表之间，TCB 族摆动 ~0.76 ns**。
  0x4C 产品 DP 域组余量 = **+0.044**（全局 +0.014 在 pcie_axi_aclk 域）⇒ **DP 域已饱和，
  任何 DP 改动的成败主要取决于放置运气**。
- **下一步（预注册单变量臂）= 0x54**：RTL 与 0x53 相同（仅 BID bump），impl 策略
  `Performance_Auto_1 → Performance_Explore`（synth 策略不变；0x31 曾用同臂把
  −0.418 救到 +0.031）。BID 0x54，构建在飞（2026-12-05 20:1x）。
  - 若 0x54 PASS ⇒ 烧板 + 按 §3k 判据 (a)–(d)（R2′ 功能验证；cap 0xF000）。
  - 若 0x54 FAIL ⇒ 结论 = 本树/本流程下 R2′ 无法在 0x4C 余量上部署；产品保持 0x4C
    （cap 0x8000 缓解，20/20 soak 等证据在案），R2′ 以补丁/设计件形式留档，
    另立"DP 域时序加固轮"（TCB 写口 / app_ctrl 族）后再接。
- 归档 = `build_fail_0x53_guardv3/`；0x52 = `build_fail_0x52_drcloop/`；0x51 = 见 §3m。

## 3p. 2026-12-05 22:0x：0x54（Explore）**只差 4 ps / 23 端点**；按预注册再做唯一一个 ETO 臂（0x55），此后停止扫策略

- **0x54 = TIMING_FAIL（近门）**：**WNS −0.004 / TNS −0.062 / setup 失败仅 23 / ~409.7k**；
  WHS +0.004 / hold 0 / PW 0；bitgen 已完成 → 被门隔离为 `*.TIMING_FAIL`（**未烧**）。
  失败端点族（全部 −0.004）：`u_tcp_tx2/u_fifo_b/wptr[4]_replica → u_tcb2/snd_una_r[4][*]/CE`、
  `u_tcp_tx/tick_cnt[1] → u_retx_pool/.../we_e_r/D` 与 `u_app_ctrl/orph_cnt[8][*]/CE`
  —— 都是既存族，R2′ 新逻辑不在这些路径上。Explore 把同一 RTL 从 Auto_1 的 −0.718 拉到 −0.004。
- **0x55（在飞）= 同 RTL + impl `Performance_ExtraTimingOpt`**（单变量；0x33 曾以它 +0.008 过门）。
  **预注册：本臂为该输入的最后一臂** —— 若仍 FAIL 则停止策略扫，结论 = 本树/本流程下 R2′ 无法
  在 0x4C 余量上部署；产品保持 0x4C，R2′ 以补丁留档，另立 DP 域时序加固轮（TCB 写口 /
  app_ctrl 族 / tick_cnt 锥）。若 PASS ⇒ 烧板 + §3k 判据 (a)–(d)。
- 归档 = `build_fail_0x54_neartie/`（VERDICT + 报告）。

## 3q. 2026-12-05 23:0x：0x55（ETO）FAIL ⇒ **策略扫终止**；R2′ 收口为"已实现/已单测，受 DP 时序饱和阻断"，产品保持 0x4C

- **0x55 = TIMING_FAIL**：WNS **−0.436 / TNS −1703.812 / setup 失败 8,151**；hold 0 / PW 0。
- **策略扫（同一 R2′ 输入：cap 0xF000 + 仪器）**：
  | 臂 | impl 策略 | WNS | 失败端点 | 备注 |
  |---|---|---|---|---|
  | 0x53 | `Performance_Auto_1` | −0.718 | 9,926 | 最差族 TCB 写口 |
  | **0x54** | `Performance_Explore` | **−0.004** | **23** | 近门（差 4 ps）；族 = TCB2 写口 + tick_cnt→orph_cnt |
  | 0x55 | `Performance_ExtraTimingOpt` | −0.436 | 8,151 | — |
  ⇒ **最佳臂仍不过 `WNS>0` 严格门**；按 §3p 预注册**终止策略扫**（不再加臂）。
- **结论（本树/本流程）**：0x4C 产品位流的 DP 时钟组余量只有 **+0.044 ns**（全局 +0.014 在
  pcie_axi_aclk 域）；R2′ 的任何实现形（写口比较器 / 事件打拍 / 读口扫描）都会吃掉这点余量，
  且 TCB 写口族/ app_ctrl 族对放置的敏感度 ≥0.7 ns ⇒ **R2′ 不能在本树上部署**。
- **收口动作**：
  1. **产品保持 0x4C**（`WIN_CAP_5=0x8000` / BID 0x4C；20/20 soak `mism=0`、bad_dump 24/24、
     耐力 300/300 —— 缓解的经验证据不变）。
  2. **R2′ 完整实现留档**：`RTL_TXRING_R2PRIME_20261205.patch`（sha256 `bf203693…a8db`，
     355 行；含 tcb 读口 D、tcp_tx_frame `span_ok`/`SPAN_GUARD_EN`/`ds_guard` 断环、
     wrapper scanner/仪器/0xF000 配置）。**单元门 `tb/tb_tcb_span.v` 16/16 PASS**（scanner 语义）。
  3. **树已恢复产品 0x4C**（rtl/board 三文件 = 4466cc02 产品态）。
  4. **下一轮（另行立项）= DP 域时序加固**：目标族 = TCB 写口 CE（A–G2 十二族）、
     `app_ctrl/orph_cnt`、`tick_cnt → u_retx_pool/we_e_r`；目标 = DP 组余量 ≥ +0.15 ns，
     之后 R2′ 可直接重放本补丁再验证 cap 0xF000。
- ⚠️ **板上现态**：对端 2026-12-05 重启后**未重新烧录**；`lspci` 见 10ee:9034（QSPI 厂商
  设计），`/dev/xdma0_user` 不存在 ⇒ **0x4C 产品位流不在板上**，下次上板第一步 = 重烧
  `bits/wrapper_p4_0x4C.bit` 并核 sha/BID（QSPI 从未写入）。
