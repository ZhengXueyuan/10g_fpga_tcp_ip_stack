# 板级 A/B 预注册：A13 残余 0x63 (FIX_O0) vs 0x6A (FIX_W1) vs 0x5C 基线（2026-12-21）

> 依据：`KIMI_TIMING_MARGIN_AND_PRODUCT_PLAN_20261220.md` §4.4（Phase 0C 判据/纪律）+ §8.8 C/D（方案 M 单变量 A/B + 预注册判读树）+ 用户 2026-12-20 授权 #2/#3（先 M 后 F；全局 WNS>0 ∧ setup/hold/PW=0/0/0 但 0.049 族门差几 ps 的位流可作**工程实验候选**；JTAG 1 MHz 易失烧写；QSPI 零写；默认回退 0x5C）。
> **本文件在任何烧板/测试之前写成并落盘（预注册冻结）；跑后不得改判据、不得改阈值、不得用补跑冲销失败。**

## 0. 问题与单变量设计

- 问题：在真实板级 `8× rcvbuf 2920 × 5 MB` 触发档上，`0x63`（`win_id` 归属修 = **FIX_O0**）的残余窗口类失败，是否被 **W1**（`tcp_rx` drain 写序换序 `snd_wnd` 先于 `snd_una`；= **FIX_W1** = 0x6A）消除？
- 单变量：`0x63` 与 `0x6A` 同基底（`30d72065`）、同 env/策略（`Performance_ExplorePostRoutePhysOpt` + `Flow_PerfOptimized_high`、`P11_CFG=c4`、`P11_APP8=1`、`P11_APP8_OCC=1`、`P11_APP8_CDC=1`、`P11_HLS_VARIANT=p11fix_fin_r1_r3b2`、`P11_INIT_LIVE=1`、`P11_DIAG_TX=1`、`P11_STA_MIN_NS=0.049`），唯一 RTL 差 = `rtl/tcp_rx.v` W1 4 处换序（+ 1 行注释）。两者 `BUILD_ID_V` 分别 0x63 / 0x6A。
- `0x5C` 是板级现役基线与 E0 阳性对照（A13 已知可复现形态：7/8 爬行）；但 `0x5C` 的 impl 策略是 `Performance_Auto_1`（与 0x63/0x6A 不同）⇒ **只作外部参考臂，不进单变量归因公式**（§8.8 A.2）。
- 若本轮之后补建 `BASE_O0`/`BASE_W1`（方案 F 剩余两格），按 §8.8 C 另立预注册。

## 1. 位流锚点（烧前逐项 `sha256sum` 复核，绝不重构建冒充）

| BID | 文件 | sha256 | 角色 |
|---|---|---|---|
| 0x5C | `bits/wrapper_p4_0x5C.bit` | `11e94eabd33fd63cd1d339ca719967452e3bc67d44072142d6bfc345a8bee3f7` | 基线 / 回退 / E0 对照 |
| 0x63 | `bits/wrapper_p4_0x63.bit` | `6f17a7d8c0121636d701ff2def81d5140f10e00bd83b68f366b92e0659de4495` | FIX_O0（工程实验候选，STA_FAMILY_FAIL） |
| 0x6A | `bits/wrapper_p4_0x6A.bit` | 以本轮构建完成时写入的 `bits/SHA256_0x6A.txt` 为准（构建归档 `MANIFEST.json` + `SHA256SUMS.txt` 锁定） | FIX_W1（工程实验候选，若亦为 STA_FAMILY_FAIL） |

全部 15,431,261 B。JTAG 1 MHz 易失；**QSPI 绝不写**。每次烧录后必须逐项核身份（打印值由操作者判读，不信脚本退出码）：
`BURN_OK (HIGH + DONE + path + freshness + no-ABORT)`、`BAR_COUNT=2`、`REG_0x00=0x50360001`、`REG_0x04=<目标BID>`、`REG_0x1B8=0xffffffff`、`ID_OK`、`ID_RC=0`、`WINDOW_SCAN_NFF=0`、`CARRIER_P1=1`、`CARRIER_P0=1`、`0x08(after)=0x00000000`。任何不符立即停止实验并回退。
（注：KIMI 计划 §8.8 D.1 写的 `0x184=0xffffffff` 是 NW=85 时代旧值；现役 NW=98 的未实现地址 = `0x20 + 4×98 = 0x1B8`，与 `p7b_snap.sh`/0x5C 轮次一致；本预注册以 `0x1B8` 为准。）

**0x6A 烧录前置门**：仅当本轮构建归档 `MANIFEST.json` 的 `classification ∈ {EXPERIMENT_CANDIDATE, PRODUCT_GATE_PASS}`（且 `P7B_TIMING_GATE = PASS`、`P7B_TIMING_SETUP_FAIL/HOLD_FAIL/PW_FAIL = 0/0/0`、`P7B_WNS > 0`）才允许烧录；**全局 WNS≤0 / TIMING_FAIL 的位流不在用户授权内，禁止烧**。`bits/wrapper_p4_0x6A.bit` 由构建归档的 `wrapper_p4.bit`（或 `wrapper_p4.bit.STA_FAMILY_FAIL`）拷入并写 `bits/SHA256_0x6A.txt`（记录归档件 sha 与拷入件 sha 一致）。

## 2. 机器判据（统一 `kimi_step1_20261220/kimi_a13_verdict.py board-a13`，退出码 0=PASS / 1=FAIL / 2=INVALID）

- 调用（本地，绝不经管道读 rc）：
  `python kimi_a13_verdict.py board-a13 --sink <out>/sink.log --climb <out>/climb.txt --tcpdump <out>/tcpdump.log --conns {8,2} --want 5000000 --max-exc 2920` → `verdict_rc` + `verdict.log`。
- `PASS` 必须全部满足（脚本已实现）：tcpdump 0 丢包且 captured>0；`MULTI_CONN` 恰 N 行 id=0..N-1；每行 `status==0 && err==0 && mism==0 && want==5000000 && 0<=got-want<65536`；`MULTI_SUM mism/stall/eof_short==0`；climb 行数==N、`segs>0`、`max_exc<=2920`、端口集合==lport 集合。
- `INVALID`（exit 2）不计 PASS/FAIL 分母，整轮重测并记录原因；同一测试点连续 2 次 INVALID 或总 INVALID >5 → 停实验、回退 0x5C、报台架故障。
- **粘滞 FAIL（per-arm）**：某一位流任何一轮判 FAIL（exit 1）立即冻结该轮全部原始证据（run.log/verdict.log/sink/climb/tcpdump/pcap sha）；**该位流本阶段**记 FAIL，不因该位流后续轮次跑通而冲销。`0x63`（FIX_O0 对照臂）出现 FAIL 是已知病态的**阳性对照信号**，不构成本轮实验失败；`0x6A` 出现 FAIL 才代表本次实验的负结果（按判读树处理）；`0x5C` 为外部参考基线，不适用粘滞规则。
- **驱动错误（exit 3 / verdict_class=DRIVER_ERROR，如预检工具哈希不符、ID_OK/ID_BID 不符、climb 结构异常、verdict 输出格式异常、取文件失败）不是 DUT 判词**：不计入 PASS/FAIL/INVALID 分母；修好台架重测并登记。
- **每轮驱动** `exec_20261221/board_round.py` 在开跑前做台架预检（`/tmp/p7b_biz/a13_climb.py` sha == 仓内 `a13_climb.py`；`/tmp/p7b_biz/p7b_tcp_sink_multi` md5 == `4a972aa194b08e50026bc6c580c3c7d8`；`/tmp/p7b_snap.sh` 与 `/tmp/p7b_biz/p7b_snap.sh` 均在位），并在取回后硬核 `id.txt` 的 `ID_OK` + `ID_BID`（== `--bid`）与 `climb.txt` 首行 `PCAP packets=… conns=…` 结构；任一不符判驱动错误（exit 3），不出 DUT 判词。
- 明确作废的假字段：`MULTI_SUM ok`、`MULTI_SUM err`、sink 进程 rc、包装 `.sh` rc（全部忽略）。
- `max_exc<=2920` 仅用于 `rcvbuf=2920` 臂（`2×2920` 与 `8×2920` 均适用）。

## 3. 执行矩阵（Stage A 主轮：每臂同参同轮数）

**臂**（顺序固定，降低时间漂移）：先烧 `0x5C` → 烧 `0x63` → 烧 `0x6A` → 收尾回退 `0x5C`。每臂均 **fresh burn**（含 `0x5C`：按“每次测量前必重烧”纪律，防慢盆/残留态；锁内执行 `burn_0x5C_board.sh` 并核身份）。

**每臂**（fresh burn 后）：
1. `climb8` × **3 轮**：`a13_climb_8_<BID>.sh`（8 连 × rcvbuf 2920 × 5 MB，`--seconds 90 --poll-ms 1000 --stall-n 3 --check lane8`，tcpdump `-s 96`，`timeout 220`）→ verdict `--conns 8`。
2. `climb2` × **3 轮**：`a13_climb_2_<BID>.sh`（2 连 × 2920 × 5 MB，`--seconds 120 --poll-ms 1000 --stall-n 2 --check lane8`）→ verdict `--conns 2`。
3. 每轮证据目录 `board_exp_w1_20261221/<BID>/<kind>_<idx>_<stamp>/`：`put.log`、`run.log`、`sink.log`、`climb.txt`、`tcpdump.log`、`verdict.log`、`pcap_info.txt`（sha256+size，pcap 本体留对端 `/home/a/p11_bench/`，只记路径+sha）、`round_result.json`。
4. 每臂前后各一次板级快照/见证：烧录日志（`burn/BURN_<BID>_*.txt`）、`p7b_snap.sh full`（`W97` 见证：要求 `W97[2]==0 && W97[3]==0`，否则记 FAIL/记录）。

**Stage A 判读（预注册）**：
- 若 `0x6A` 3/3+3/3 全 PASS 且 `0x63` 出现 ≥1 轮 FAIL（且非 INVALID）⇒ **支持板上 W1 对残余有效**；进入 Stage B 扩样（见下）。
- 若 `0x63` 与 `0x6A` 都全 PASS 于 Stage A ⇒ 预注册升级：两臂各追加 `climb8` 至累计 **≥10 轮**（含 Stage A 3 轮）以尝试区分；若仍全 PASS，如实写“本轮剂量下未观测到差异”，并按 rule-of-three 给上界（3/N）。
- 若 `0x6A` 也出现 FAIL（mism 或 max_exc 超帽 或 stall）⇒ 板上 A13 家族残余不止这两条机制（或 W1 板级无效），转 §8.8 D.3 失败分支（用首漏 pcap + 失败连接 TCB 快照定位；不再盲试构建策略）。
- 若 `0x5C` Stage A 反而全 PASS 而历史 7/8 爬行未复现 ⇒ 记“本台架状态未复现阳性对照”，对 `0x63/0x6A` 的结论降级为“本构型未观测到（无判别力）”，不夸大。

**Stage B 扩展（按 Stage A 结果自动适用；判据/阈值不变）**：
- 若 Stage A 中 `0x63` 出现 ≥1 轮 FAIL 而 `0x6A` 全 PASS ⇒ 对 `0x6A` 追加 fresh burn（每次 `climb8` ×10 轮，最多 4 次新鲜烧录；另可做同一烧录不重烧的 E2 50 轮）。累计后若全 PASS，按 rule-of-three 报告 95% 上界 `3/N`（N = 累计 8 连轮数）。
- 若 Stage A 中 `0x63` 与 `0x6A` 均全 PASS ⇒ 两臂各追加 `climb8` 至累计 ≥10 轮（含 Stage A 3 轮）；若仍全 PASS，如实写“本轮剂量下未观测到差异”并给 `3/N` 上界。
- 若 `0x6A` 在 Stage A 出现 FAIL ⇒ 不扩样，按 §8.8 D.3 失败分支处理（保存首漏 pcap 索引/失败连接分布/快照，不再盲试策略）。
- 每轮登记形态：失败连接数/总连接数、失败轮数/总轮数、`max_exc` 最大值、首漏 pcap 包号（`climb.txt` 首条 new-max 事件 `evNN pkt=`）。
- 扩展臂每次跑前在同一锁内重新核身份与 `W97`。

**Stage C 无伤害回归（Stage A 主结果出来后，时间允许时对 0x6A 至少 1 次）**：
- `a3_test_0x6A.sh`（3 次 `A3E` 6 连×50MB + soak `8×12 GiB`）判 `A3_0x6A_ATTEMPTS_ALL_PASS` + `A3_0x6A_W97_PRECOND_OK`（外层解析，不信脚本 rc）。

## 4. 安全 / 互斥 / 回退

- 本地锁 `D:/repo/XCKU5PMini/udp_hls_10g/.board_lock_p11`（原子 `mkdir`；写入会话/PID/时间/用途）；对端锁 `/tmp/p11_board_bench.lock`（经 peer_ssh 创建）。无锁不烧不跑。结束删除己方锁。每臂开始时创建、全部臂与回退结束后释放；锁状态写入当臂报告。
- 每臂 burn 后与每臂测试后运行 `NW=98 EXPECT_BID=<BID> UNIMPL_ADDR=0x1B8 bash /tmp/p7b_biz/p7b_snap.sh full <tag>`，存为 `<臂>/snap_after_<tag>.txt`；要求 `W97[2]==0 && W97[3]==0` 且 `nff=0`（`W97` 见证），否则记 FAIL/记录。
- 烧录与测试前确认无其他 `vivado/xsim/program/tcpdump/p7b_tcp_sink` 冲突进程；`xsim` 与 `Vivado` 绝不并行（本阶段 pregate/build 已完成）。
- 密码只以 `PEER_PW=...` 命令前缀 / 子进程 env 注入，**绝不落盘/入日志/入 JSON/入 commit**。
- 每次烧录后立即把共享 `notes/p7b_biz_tcpreg/tcpreg_program_stdout.txt` 复制进本轮私有目录再解析。
- **收尾默认回退 `0x5C`**（除非用户另有裁定）并核 `REG_0x04=0x0000005c`、NFF=0、carrier=1、`0x08=0`；记录板级切换链 `0x5C → 0x63 → 0x6A → 0x5C` 与时刻。
- 板级位流切换（即使几何 NW=98/UNIMPL=0x1B8 不变）按“几何没变也要报位流切换”纪律在总结里显著登记；Tier A 人读更新待用户指示（kimi 复审流程）。

## 4b. 预注册冻结哈希

开烧前对以下文件取 sha256，写入同目录 `PREREG_SHA256.txt`：本 `PREREG.md`、`exec_20261221/board_round.py`、`kimi_step1_20261220/kimi_a13_verdict.py`、`burn_0x{5C,63,6A}_board.sh`、`a13_climb_{8,2}_0x{5C,63,6A}.sh`、`a3_test_0x6A.sh`、`a13_climb.py`。**冻结后任何脚本改动 ⇒ 本预注册作废并另立新预注册**（跑后不得改数凑 PASS）。

## 5. 预注册边界声明

- 本预注册样本量（Stage A 每臂 6 轮：3×8 连 + 3×2 连）**不是** §4.4 完整 E0–E3（那需要 5 次新鲜烧录 × 10 轮 + 100 轮 + A3/soak）；Stage A 未出现的失败并不证明根除（rule-of-three 上界 3/N 仅对已跑的轮数/连接数成立）。未跑项一律标【未测】。
- `0x63`/`0x6A` 若为 `STA_FAMILY_FAIL`：均为**工程实验位流**（非产品放行件），全局 STA 门已过（WNS>0 / setup·hold·PW 0/0/0）。本实验不改变 0x63 的历史判词，也不构成任何产品时序收口。
- 板级 8×2920 的历史病理形态（A13_CLIMB_20261219：7/8 连爬行、step_hist +1460、max_exc 143k–188k、mism 百万级）是阳性对照预期；若 `0x5C` 复现该形态，判据链路自证有牙。


## AMENDMENT-1（2026-12-21 08:25：0x6A 未过全局时序门 → FIX_W1 臂改用 0x73；登记策略混杂）

- **0x6A**（W1 RTL；impl `Performance_ExplorePostRoutePhysOpt` + synth `Flow_PerfOptimized_high`，与 0x63 同策略）构建：**全局时序门 FAIL**（WNS −0.229 / setup 3,816 / hold 0 / PW 0）；按用户授权“全局 WNS≤0 不算实验候选”**不烧板**（归档 `D:\p11_isolatedrtifacts\M_0x6A_20261221_005705\`，隔离位流 `wrapper_p4.bit.TIMING_FAIL`）。
- 同 RTL（W1）策略臂序列（单一变量 = impl/synth 策略）：0x6D（+synth `Flow_PerfThresholdCarry`）FAIL −0.718/6797；0x6E（impl `Performance_Explore`+`Flow_PerfOptimized_high`）FAIL −0.349/4855；0x6F（impl `Performance_ExploreWithRemap`+`Flow_PerfOptimized_high`）FAIL −0.030/189；0x72（增量实现，参考 0x63 routed.dcp）FAIL −0.524（place 复用 99.41% / post-place physopt +0.026，增量 route 掉到 −0.579、post-route physopt 仅回 −0.524）；**0x73（impl `Performance_ExploreWithRemap` + synth `Flow_PerfThresholdCarry`）→ 全门 PASS**：WNS **+0.027** / WHS +0.007 / setup·hold·PW 失败 **0/0/0**；`P11_STA_TCB_MIN = 0.058 ≥ 0.049`（TCB 族门 PASS）；`P7B_VERDICT = OK`；干净位流 `wrapper_p4.bit` 15,431,261 B sha256 **`6c3b516258c3f50288e24ba41d382c87a4d7c77e121cec4eb82339cee6bb31d0`**（已拷入 `bits/wrapper_p4_0x73.bit` + `bits/SHA256_0x73.txt`；构建归档 `D:\p11_isolatedrtifactsuild_M6_0x73_20261221_065918\`）。env 与 0x63 除 impl/synth 策略与 BID 外逐字相同（P11_CFG=c4 / APP8·OCC·CDC=1 / HLS p11fix_fin_r1_r3b2 / INIT_LIVE=1 / DIAG_TX=1 / STA_MIN_NS=0.049）；RTL = 30d72065 基底 + `rtl/tcp_rx.v` W1（sha `fcc15752…`）+ `board/wrapper_p4.v` BID 行（`changed_files_vs_30d72065` 仅此两件）。0x74（同 impl + synth `Flow_AlternateRoutability`）在飞，结果另记。
- **板级 FIX_W1 臂改用 `0x73`**（替换未通过的 0x6A）。三臂 sha 锚点：0x5C `11e94eab…f7`；0x63 `6f17a7d8…95`；0x73 `6c3b5162…d0`。
- **混杂登记（必须如实写）**：0x73 与 0x63 同时差 (i) RTL：`rtl/tcp_rx.v` 的 W1 4 处换序；(ii) impl/synth 策略（`Performance_ExploreWithRemap`+`Flow_PerfThresholdCarry` vs `Performance_ExplorePostRoutePhysOpt`+`Flow_PerfOptimized_high`）。因此板级 `0x73 vs 0x63` 差异**不是纯单变量归因**（W1 的单变量证据只有 xsim 4 象限）；`0x63 vs 0x5C` 差 win_id 归属修 + 策略；`0x73 vs 0x5C` 差 win_id 归修 + W1 + 策略。三臂均为各自过全局时序门的独立实现（0x73 全门 PASS 含族门；0x63 仅族门 0.048 差 1 ps），用于板级行为对照与判读树。
- 判读（在 §3 判读树之上按混杂修正）：若 `0x73` 在 8×2920 触发档全 PASS 而 `0x63` 出现 FAIL ⇒ 与 xsim “W1 消残余”方向一致，但含策略混杂（若要纯单变量归因，需另建同策略 `FIX_O0` 对照臂，如 0x75 = 0x63 RTL + ExploreWithRemap+PerfThresholdCarry，另行预注册）；若 `0x63` 也全 PASS ⇒ 剂量不足；若 `0x73` FAIL ⇒ 板上 A13 残余仍有第三机制。

## AMENDMENT-2（2026-12-21 08:37：驱动 ID_BID 零填充比较 bug 修复；该轮无 DUT 判词）

- 首轮 0x5C climb8 调用 `board_round.py` 时，驱动对 `ID_BID 0x0000005c` 与请求 `0x5C` 做了字符串比较（缺 int 归一化）→ 误判 `DRIVER_ID_FAIL`（exit 3，**未出 DUT 判词**；底层 round 其实已完整跑完并取回数据，存档于 `0x5C/climb8_r1_driverbug_idpadding/` 供审计）。
- 修复：`_parse_id_text` 改 `int(got,16) == int(bid,16)`。重新冻结哈希见 `PREREG_SHA256.txt`（仅 `board_round.py` 一项哈希随修复变化；判据/阈值/矩阵未变）。重测该轮记为 `climb8_r1`。

## AMENDMENT-3（2026-12-21 08:47：驱动 `--bid` 允许表加入 0x73（及 0x74））

- `board_round.py` 的 `VALID_BIDS` 原为 (0x5C,0x63,0x6A)，AMENDMENT-1 把 FIX_W1 臂换成 0x73 后需同步允许表；否则报 argparse 参数错误（exit 3，无 DUT 判词）。已加 0x73（及未用的 0x74）。判据/阈值/矩阵未变；`PREREG_SHA256.txt` 仅 `board_round.py` 一项随改。
