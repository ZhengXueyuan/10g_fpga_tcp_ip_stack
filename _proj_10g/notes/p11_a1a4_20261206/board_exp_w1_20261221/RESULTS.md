# 板级 A/B 结果：A13 残余 0x63 (FIX_O0) vs 0x73 (FIX_W1 臂) vs 0x5C 基线（2026-12-21）

> 预注册：`PREREG.md`（sha256 `4d9d445b376c6daff616538a43d586396494490cfaad6b9d1152948172f9306e`）+ AMENDMENT-1（0x6A 未过全局时序门 → FIX_W1 臂改用 0x73，登记策略混杂）/ AMENDMENT-2（驱动 ID_BID 比较 bug 修复）/ AMENDMENT-3（`VALID_BIDS` 加 0x73/0x74）。冻结哈希 `PREREG_SHA256.txt` 在跑后复核 14/14 `OK`（`sha256sum -c`）。
> 判据脚本：`../kimi_step1_20261220/kimi_a13_verdict.py board-a13`（sha256 `f877b98d62bbd22682a0fe4482d7466f20f77f32d456204879c61ed10ee7d93c`），驱动 `../exec_20261221/board_round.py`（sha256 `54bdbc549d0f2ed3dcbebe6b198bfb0df7a0b449467c61963baf0ffa0c7022b5`）。
> 本文件只汇总 `0x5C/`、`0x63/`、`0x73/` 下的原始件；每轮目录含 `put.log/run.log/sink.log/climb.txt/tcpdump.log/verdict.log/pcap_info.txt/round_result.json/preflight.log` 等。pcap 本体留对端 `/home/a/p11_bench/`，sha256/大小记于 `round_result.json`。

## 0. 结论摘要（严格状态词）

- 【已证】阳性对照 `0x5C`：climb8（8 连×rcvbuf 2920×5 MB）**3/3 轮 FAIL**（mism 16,828,137 / 17,940,578 / 33,430,101 B；max_exc 200,020 / 201,480 / 207,320 B > cap 2,920；坏连接 6/8、7/8、7/8）；climb2 **3/3 PASS**（max_exc 1460，mism 0）。⇒ 判据链路在本会话**有牙**。
- 【已证】`0x63`（FIX_O0）：climb8 **15/15 轮 PASS**（120 连接；mism 全 0；max_exc 0 或 1460）；climb2 3/3 PASS（max_exc 1460）。
- 【已证】`0x73`（FIX_W1 + ExploreWithRemap/PerfThresholdCarry）：climb8 **15/15 轮 PASS**（120 连接；mism 全 0；max_exc 全 0）；climb2 3/3 PASS（max_exc 0）。
- 【已证】按预注册判读树（两 FIX 臂 Stage A 全 PASS → 升级至累计 ≥10 轮 climb8，仍全 PASS）：**本轮剂量下未观测到 `0x63` 与 `0x73` 之间的差异**。rule-of-three 95% 上界：climb8 每轮 `3/15 ≈ 20%`（n=15 精确值 1−0.05^(1/15)=18.1%）；每连接 `3/120 ≈ 2.5%`。climb2 仅 3 轮（6 连接）⇒ 只能说"3 轮未观测到失败"，不能给出有意义的界。上述上界仅对**本轮剂量（8 连×2920×5 MB）**成立，不是对更小/更大剂量或 E0–E3 全矩阵的结论。
- 【未判定】W1 的**纯单变量板级效应**：`0x73` 与 `0x63` 同时差 (i) RTL（`rtl/tcp_rx.v` W1 4 处换序）与 (ii) impl/synth 策略（ExploreWithRemap+PerfThresholdCarry vs ExplorePostRoutePhysOpt+PerfOptimized_high），**不是纯单变量归因**（AMENDMENT-1 已登记）；W1 的单变量证据目前只有 xsim 4 象限（BASE_O0 0/8 · BASE_W1 3/8 · FIX_O0 5/8 · FIX_W1 8/8）。
- 【未测】Stage C（`a3_test_0x6A.sh` 6 连×50 MB ×3 + soak 8×12 GiB）；§4.4 完整 E0–E3（5 次新鲜烧录 ×10 轮、E2 100 轮）；同策略纯 `FIX_O0` 对照臂（0x75，未建）；方案 F 两格（BASE_O0/BASE_W1）；0x74 未烧板。
- 【已证】收尾已回退 `0x5C`（BID `0x5c`，`ID_OK`，`WINDOW_SCAN_NFF=0`，`CARRIER_P1/P0=1`，`0x08=0`，`W97=0x20`）。全程 JTAG 1 MHz 易失烧录，**QSPI 零写入**。

## 1. 烧录链与身份（`burn_console*.log` / `burn_log*.txt`；0x6A 未烧）

| # | 时刻 (BURN_BEGIN, 2026-12-21) | 位流 | sha256 前缀 | ID_BID / ID_RC | NFF / BAR / carrier / 0x08 | 证据 |
|---|---|---|---|---|---|---|
| 1 | 08:32:44 | 0x5C #1 | `11e94eab…3f7` | `0x0000005c` / 0 | 0 / 2 / 1,1 / 0 | `0x5C/burn_console.log`, `burn_log.txt` |
| 2 | 08:41:35 | 0x63 #1 (Stage A) | `6f17a7d8…495` | `0x00000063` / 0 | 0 / 2 / 1,1 / 0 | `0x63/burn_console.log`, `burn_log_stageA.txt` |
| 3 | 08:45:47 | 0x73 | `6c3b5162…1d0` | `0x00000073` / 0 | 0 / 2 / 1,1 / 0 | `0x73/burn_console.log`, `burn_log.txt` |
| 4 | 08:53:08 | 0x63 #2 (Stage B) | `6f17a7d8…495` | `0x00000063` / 0 | 0 / 2 / 1,1 / 0 | `0x63/burn_console_stageB.log`, `burn_log.txt` |
| 5 | 08:58:49 | 0x5C 回退 | `11e94eab…3f7` | `0x0000005c` / 0 | 0 / 2 / 1,1 / 0 | `0x5C/burn_console_rollback.log`, `burn_log_rollback.txt` |

- 位流 sha256 全值（均由 `sha256sum` 复核，烧录日志 `burn_log*.txt` 打印 `WANT=GOT`，`SHA_OK`）：
  - 0x5C `11e94eabd33fd63cd1d339ca719967452e3bc67d44072142d6bfc345a8bee3f7`
  - 0x63 `6f17a7d8c0121636d701ff2def81d5140f10e00bd83b68f366b92e0659de4495`
  - 0x73 `6c3b516258c3f50288e24ba41d382c87a4d7c77e121cec4eb82339cee6bb31d0`
- 每次烧录后均核：`End of startup status: HIGH`、`BAR_COUNT=2`、`REG_0x04=<BID>`、`REG_0x1B8=0xffffffff`、`ID_OK`、`ID_RC=0`、`WINDOW_SCAN_NFF=0`、`CARRIER_P1=1`、`CARRIER_P0=1`、`SCRATCH_0x08(after)=0x00000000`。
- 板级切换链：`0x5C → 0x63 → 0x73 → 0x63 (Stage B 重烧) → 0x5C (回退)`。
- W97 见证（每臂前后快照；要求 `W97[2]==0 && W97[3]==0` 且 `nff=0`，全部满足）：

| 快照 | W97 | W97[2]/W97[3] | nff |
|---|---|---|---|
| `0x5C/snap_postburn.txt` | `0x00000023` | 0 / 0 | 0 |
| `0x5C/snap_posttests.txt` | `0x00000020` | 0 / 0 | 0 |
| `0x63/snap_postburn_stageA.txt` | `0x00000020` | 0 / 0 | 0 |
| `0x63/snap_posttests.txt`（Stage A 后） | `0x00000023` | 0 / 0 | 0 |
| `0x73/snap_postburn.txt` | `0x00000020` | 0 / 0 | 0 |
| `0x73/snap_posttests_stageA.txt` | `0x00000023` | 0 / 0 | 0 |
| `0x73/snap_posttests_stageB.txt` | `0x00000020` | 0 / 0 | 0 |
| `0x63/snap_postburn.txt`（Stage B 烧后；内容标签 `postburn_0x63B`） | `0x00000023` | 0 / 0 | 0 |
| `0x63/snap_posttests_stageB.txt` | `0x00000020` | 0 / 0 | 0 |
| `0x5C/snap_rollback.txt` | `0x00000020` | 0 / 0 | 0 |

## 2. 结果（判词 = `kimi_a13_verdict.py` 退出码；`round_result.json` 的 `verdict_class`）

### 2.1 climb8（8 连 × rcvbuf 2920 × 5 MB；`--want 5000000 --max-exc 2920 --conns 8`）

| 臂 | 轮数 | PASS | FAIL | 失败轮明细 | max_exc 最大值 (B) | mism 最大值 (B) |
|---|---|---|---|---|---|---|
| 0x5C | 3 | 0 | 3 | r1: 6/8 连接坏, max_exc 200020, mism 16,828,137；r2: 7/8 坏, max_exc 201480, mism 17,940,578；r3: 7/8 坏, max_exc 207320, mism 33,430,101 | 207,320 | 33,430,101 |
| 0x63 | 15 | 15 | 0 | —（r1–r3 = Stage A；r4–r15 = Stage B，burn #4） | 1,460（r6/r13/r15；其余 0） | 0 |
| 0x73 | 15 | 15 | 0 | —（r1–r3 = Stage A；r4–r15 = Stage B，同一烧录 burn #3） | 0 | 0 |

- 0x5C 三轮坏连接的首个超帽事件 `step=4380`（= 3×1460），首漏 pcap 包号（该连接 `evNN pkt=`）：r1 29,272–30,732；r2 25,387–28,744；r3 7,110–7,303（各轮所有坏连接的首超帽事件）。
- 0x5C 三轮 `MULTI_SUM`：`conns=8 err=8 bytes=40004000 mism=16828137/17940578/33430101`，wall 55.3/56.1/58.2 s。
- 0x63 / 0x73 全部 PASS 轮 `MULTI_SUM ... mism=0`、`bytes=40004000`（8×5,000,000 B）；`climb.txt` 每连接 `max_exc<=2920`，`tcpdump 0 丢包`、`captured>0`。

### 2.2 climb2（2 连 × rcvbuf 2920 × 5 MB；`--want 5000000 --max-exc 2920 --conns 2`）

| 臂 | 轮数 | PASS | FAIL | max_exc (B) | mism (B) |
|---|---|---|---|---|---|
| 0x5C | 3 | 3 | 0 | 1460, 1460, 1460 | 0 |
| 0x63 | 3 | 3 | 0 | 1460, 1460, 1460 | 0 |
| 0x73 | 3 | 3 | 0 | 0, 0, 0 | 0 |

### 2.3 假字段与驱动错误（不计入 DUT 判词）

- `MULTI_SUM ok` / `MULTI_SUM err` / sink 进程 rc / 包装 `.sh` rc 均为 PREREG §2 已登记假字段，本表不采用。例：0x63 climb8 r1 的 `MULTI_SUM ... ok=0 ... err=8 ... mism=0` 为 PASS 轮。
- `0x5C/climb8_r1_driverbug_idpadding/`：AMENDMENT-2 登记的首轮调用（`board_round.py` 对 `ID_BID 0x0000005c` 与请求 `0x5C` 做字符串比较 → `DRIVER_ID_FAIL` exit 3，**未出 DUT 判词**）。底层 raw 数据保留（其 sink mism=12,267,117、climb max_exc=191,260，形态与 0x5C 病理一致），按预注册**不计入分母**；修复后重测记 `climb8_r1`。
- `0x73` 调用时 `board_round.py --bid` 允许表缺 0x73 曾报 argparse 错误（AMENDMENT-3；exit 3，无 DUT 判词，未产生轮目录）。

## 3. 判读（按 PREREG §3 + AMENDMENT-1）

1. 阳性对照：`0x5C` climb8 3/3 FAIL，形态符合历史 A13_CLIMB_20261219（多连接爬行、mism 百万–千万级、max_exc 137–142 MSS 级）⇒ 本会话台架与判据有牙；`0x5C` climb2 3/3 PASS（与历史一致：2 连非判别剂）。
2. `0x63` 与 `0x73` 的 Stage A 均全 PASS ⇒ 触发预注册升级：两臂各把 climb8 追加至累计 15 轮（≥10）。两臂仍全 PASS ⇒ 按预注册如实写 **“本轮剂量下未观测到差异”**，并给 rule-of-three 上界（见 §0）。
3. 混杂登记（AMENDMENT-1）：`0x73` 与 `0x63` 同时差 W1 RTL 与 impl/synth 策略 ⇒ 本轮**不能**把 `0x73` 的全 PASS 归因给 W1 单变量；W1 的单变量证据目前只有 xsim 4 象限。`0x5C → 0x63`（win_id 归属修 + 策略）与 `0x5C → 0x73`（win_id 归属修 + W1 + 策略）在本剂量下均把 climb8 失配/超窗压到 0（15/15 vs 3/3 FAIL）；本轮没有把 win_id 与策略拆开的对照臂，纯单变量板级归因【未判定】（若要纯单变量归因 W1，需另建同策略 `FIX_O0` 对照臂如 0x75，另行预注册）。
4. `0x63` climb8 3 轮 max_exc=1460（= 1 MSS，远低于 cap 2920）与全轮 mism=0：按判据仍 PASS；`0x73` 全轮 max_exc=0。

## 4. 安全 / 回退 / 现场

- 锁：本地 `D:/repo/XCKU5PMini/udp_hls_10g/.board_lock_p11` + 对端 `/tmp/p11_board_bench.lock`，烧/测全程持有，结束后删除并已核（本地/对端均无残留）。
- 烧录方式：JTAG 1 MHz 易失烧录；**QSPI 零写入**。
- 回退：默认回退 `0x5C` 已执行并核验（§1 第 5 行；`0x5C/snap_rollback.txt`：`REG_0x04=0x0000005c`、NFF=0、carrier=1、`0x08=0`、W97=0x20）。板上现态 = `0x5C`。
- 位流切换显著登记（“几何没变也要报位流切换”）：实验期间板烧过 `0x63` 与 `0x73`（均 NW=98 / UNIMPL=0x1B8 / 几何不变），收尾已切回 `0x5C`；二者仅作工程实验位流，未改产品现役口径。**Tier A / 人读层是否更新待用户指示（kimi 复审流程）**。

## 5. 文件清单 / 复算

- 预注册与修订：`PREREG.md`（含 AMENDMENT-1/2/3）、`PREREG_SHA256.txt`。
- 每臂：`burn_console*.log`、`burn_log*.txt`、`burn_stdout_copy.txt`、`snap_*.txt`、`climb8_r*/`、`climb2_r*/`（各含 `round_result.json`、`verdict.log`、`sink.log`、`climb.txt`、`tcpdump.log`、`id.txt`、`pcap_info.txt` 等）与 `*.driver.out`。
- 预注册冻结校验（在 `_proj_10g/notes/p11_a1a4_20261206/` 下执行）：`sha256sum -c board_exp_w1_20261221/PREREG_SHA256.txt` → 14/14 OK。
- 单轮复算：`python kimi_step1_20261220/kimi_a13_verdict.py board-a13 --sink <round>/sink.log --climb <round>/climb.txt --tcpdump <round>/tcpdump.log --conns 8 --want 5000000 --max-exc 2920`（climb2 用 `--conns 2`）。
- 构建/预门原始件：`../exec_20261221/raw/`（汇总 `../exec_20261221/W1_PREGATE_BUILD_SUMMARY.md`）。

## 6. 未测 / 未判定（不许当已答）

- 【未测】Stage C 无伤害回归：`a3_test_0x6A.sh`（3 次 6 连×50 MB + soak 8×12 GiB）未跑（脚本按原 0x6A 命名；若重跑需先按 0x73 适配并预注册）。
- 【未测】§4.4 完整 E0–E3：本预注册只跑 Stage A/B（每臂 1 次新鲜烧录 + 0x63 1 次 Stage B 重烧；`climb8` 共 15 轮/臂，非 5×10 轮；无 E2 100 轮）。
- 【未测】同策略纯 `FIX_O0` 对照（0x75 = 0x63 RTL + ExploreWithRemap/PerfThresholdCarry）；方案 F 两格（BASE_O0/BASE_W1）；0x74 板级。
- 【未判定】W1 纯单变量板级归因（见 §3-3）。
- 【未测】其他剂量/构型（不同 rcvbuf、soak、大窗 1 MB 等）上的 0x63/0x73 行为。
