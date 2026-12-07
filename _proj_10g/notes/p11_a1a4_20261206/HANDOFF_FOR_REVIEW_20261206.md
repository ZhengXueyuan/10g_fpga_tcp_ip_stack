# P11 A1–A4 交接件（2026-12-06 晚）—— 供独立 agent 组审查

> 读者 = **另一组 agent（只读审查 + 额外测试）**。本件是开发组工作记录，**不是**判据层裁定。
> 状态词：【已证】/【未判定】/【未定位】/【未测】。所有关键读数带 `文件:行` 或可复跑命令 + 输出件。
> 上一级总表 = `README_20261206.md`；各专题全文 = `A3_FINDINGS_20261206.md`、
> `A3_FIX_F7_DESIGN_20261206.md`、`A2_L1_20261206.md`；证据 = `A3_EVID_20261206/`、`build_*/`。

## 0. 一句话现状

- **树 = 产品 0x4C**（HEAD `af7b8cc8`；`board/wrapper_p4.v` BID `0x4C`、`WIN_CAP_5=0x8000`；
  `git status` 对 `rtl/ tb/ board/wrapper_p4.v` 干净）。两个实验补丁已落盘、`git apply --check` PASS：
  `RTL_R6PRIME_20261206.patch`（A1，sha `916b9173…`）· `RTL_A3F7_20261206.patch`（A3，sha `35dcf2ec…`）。
- **板 = 0x4C**（2026-12-06 11:26 新鲜 JTAG 烧录；`ID_OK`、`0x08=0`、nsa carrier=1；QSPI 零写入）。
  三个实验位流（0x58/0x59/0x5A）**全部被构建门隔离、从未烧板**。
- **A1/A3 的修复均已实现且 xsim/门全绿，但构建均被同一"TCB 写口族"拦**；
  **A2 的 L0/L1 两条路线均为负**；**A4 盆未复现（2-sink）/新增并发度 6 线索**。
- **未提交任何 git 变更**（用户未授权提交；本轮全部改动留在工作树/补丁件/notes）。

## 1. 环境与工具事实（本轮新增，供复核）

1. 对端已装 **tshark**（用户 2026-12-06 明确授权"直接安装"）。
2. `p7b_snap.sh` 的 `EXPECT_BID` 必须**8 位补零**（`0x0000004C`）：`norm()` 只做大小写归一，
   不补零 ⇒ 用 `0x4C` 会假红 `ID_FAIL`（本轮实际踩到）。
3. **A3 板级配方**（密集复现，零构建）：`arm_basin.sh <TAG> 1 0 2920 6 120 50000000`，
   `SINK_BIN=/tmp/p7b_biz/p7b_tcp_sink`、`SINK_EXTRA='--poll-ms 1000 --stall-n 3'`、
   `RING_C=64 RING_W=1`、`NW=98 EXPECT_BID=0x0000004C`，跑在 `ip netns exec nsa`。
   命中率：三跑分别 4/6、3/6、5/6 连接坏（坏 = `first_mismatch=0`、`mism≈got−got/256`）。
4. **会话切分**：板侧 ISS 固定 `0x12345678`（HLS `cid<<20` 的 cid=0），对端源端口不复用
   （56172/56174/56184/56194/56208/56220）；相邻连接在 5-tuple 上不可分 ⇒ 必须按**板侧 SYN-ACK**
   切会话（`a3sess.py` / `a3verdict.py`）。tshark 需 `-o tcp.relative_sequence_numbers:FALSE`。
5. 快照字映射（0x4C，**P11_DIAG_TX=1 / P11_DIAG_SLOT=0**，`board/build_ok` 日志 :183-204 可核）：
   - `W52 = {app_ev_cnt[15:0], app_estab_cnt[15:0]}`（`board/wrapper_p4.v:6242` 槽 13）；
     `app_ev_cnt = stat_ev_up[15:0]+stat_ev_down[15:0]`（`rtl/app_ctrl.v:845`；
     **是 up+down 之和，含孤儿 down**，不能区分事件类型/时序）。
   - `W73 = Σ app_pattern.stat_sw_apply`（`rtl/app_multi8.v:200-231` → CDC stats → `wrapper:6190`）。
   - `W72/W74 = Σ stat_sw_req / Σ stat_up_pend`（未被 P11_DIAG_SLOT 复用）。
   - ⚠️ `W71` 在 0x4C **不是** app 计数（`P11_DIAG_TX=1` ⇒ `tx_dbg_bundle`，`wrapper:6184`）。

## 2. A3 —— 机理定案与 F7（本件核心）

### 2.1 证据链（请重点复核）

1. 【已证·板级统计】串行 6 连：`ΔW52 上半 = 12 = 2×6`、`ΔW73 = 6 = 连接数`、
   `W72=W74=0` ⇒ **事件全达 app_ctrl；app 每连恰好应用一次换流；每次 ev_up 时实例 idle**。
   原始：`A3_EVID_20261206/basin_A3PC2_sink1.txt` 等 + 本轮 arm_basin 的 `SNAP_BEGIN/END` 段
   （摘录见 `A3_FINDINGS §2c`）。
2. 【已证·内容算术】坏连 `seq=ISS+1` 首段（1460 B）的 pattern 偏移 = **50,000,620 /
   50,002,080 / 50,003,540**（maxbytes=50 MB 跑）与 **49,001,980 / 49,003,440**（49 MB 跑），
   **全部 ≡0 (mod 1460)**；环地址模型的预测（`pattern[49,938,432]=607c4770…`、
   `pattern[50,003,968]=03391222…`、`pattern[16,777,216]=23ee6b7c…`）**全部不符**。
   复算方法 = GF(2) 64×64 转移矩阵幂（`pattern[k] = state_k[31:24]`，先取后推进）。
3. 【已证·pcap】坏连首段在 SYN-ACK 同刻发出（如 SESS2 `137018` t=0.925522 携 `af481ed4…`），
   app 的 SEED 首帧（`7f0b02e5…`）落在 `+1461`（22 µs 后）；干净连首段 = SEED 起点。
4. 结论：**陈旧字节 = app 旧相位续帧**（帧边界对齐、随会话停止点移动），不是环残字；
   §2d 的"环别名残字"结论**已作废**。机理（H1）= 旧会话尚未被帧器消费的载荷字（滞留
   `app_multi8_cdc u_tx`，**DEPTH_AXIS=256 ≈ 2 KiB**）在**新 ADD 之后**被接收：opener 在
   `[ADD 的 snd_nxt 写, cfg_up]` 窗口被收下并锁 `f_seq <= rb_snd_nxt`（已是新 ISS+1）
   ⇒ 旧 LFSR 内容以新连接 seq 上线 ⇒ 对端期望指针整条滑移。

### 2.2 机理的支撑点（请逐条挑刺）

- `s_axis_tready` 两子句（`rtl/tcp_tx_frame.v:741-745`）：`recv_first==1`（**帧首/opener**）受
  `!ack_pend_r && !svc && !ring_eval && !scan_now && !rx_flush && wnd_open && !tx_blk_sid`
  门控；`recv_first==0`（帧内载荷字）近无条件。
- `f_seq` 在**帧首字接收拍**锁存（`rtl/tcp_tx_frame.v:1518-1545`，`if (accept && !drain_r) …
  if (recv_first) … f_seq[rx_bank] <= rb_snd_nxt;`）。
- `ack_seen_w[slot]` **只在 `scfg_ev_up` 清**（`board/wrapper_p4.v:3086-3091`），
  在 `[ADD snd_nxt 写, cfg_up]` 窗口内仍是旧会话的 1 ⇒ 启动门开。
- `cfg_up` = wscale（第 7 次授权）> `state=ESTAB`（第 6 次）> `snd_nxt`（第 2 次）
  （`rtl/slow_cfg_adp.v:191-224` 的 FIELD-HOLD 序）。
- 【未证·关键前提】旧 `ev_down` 与 ADD 各字段写的**到达拍相对时序**：本件只能证明"坏流 =
  旧相位续帧以新 seq 上线"，**不能**从 W52/W73（和为 12、app 换流 6 次）反推 ev_down 的拍点。
  需要 port0 ILA 或新增快照字（建议 `{cfg_new_slot, rb_state, acks_ok, start_data, drain_r,
  f_seq==ISS+1}` 的粘滞组合，1 字即可定性一次命中）。

### 2.3 F7 修复（已实施，补丁 = `RTL_A3F7_20261206.patch`）

- `rtl/slow_cfg_adp.v`：新增 `o_cfg_new/o_cfg_new_slot`（**ADD 记录 S_CAM 拍**脉冲；
  DEL 不产生；早于任何 TCB 字段写）。
- `rtl/tcp_tx_frame.v`（仅 OVL 体、仅 `DRAIN_EN=1`）：`ab_arm` 在 `cfg_new` 起臂、
  `cfg_up`（同槽）解除（兜底 65535 拍）；窗口内对该槽**在手未完成帧**复用 DRAIN
  （消费到 tlast、不写 FIFO/ring/seq）；帧已开始（`recv_first==0`）另转 `RX_FLUSH`
  冲已写前缀，且 `RX_FLUSH` 退出条件加 `!drain_r`。
- `board/wrapper_p4.v`：接线 + BID 0x59。
- 门：`p11_c4_elab / p11_c4_wrap / p7b_chain / txdrop50 / p5_wrapper / stallgate /
  gate4096 / dupstorm` 全部 **EXIT=0**（`a3f7_matrix.log`，`MATRIX_RC=0`）。
- 构建 0x59 = **TIMING_FAIL**（WNS −0.236，见 §4）。

### 2.4 F7 的已知风险（审查重点）

1. **多帧积压**：drain 只丢弃到**第一个 tlast**。若 CDC FIFO 中排队 >1 整帧旧数据，
   第二帧会以新 seq 上线。本轮观测的前缀 1460–2044 B ≈ 1–1.4 帧（FIFO 256 字），
   按窗口（rcvbuf 2920）+背压估计多帧不可能，但**未证**。
2. **多槽竞争**：臂窗口按 wall-clock 到 `cfg_up`；若帧器正忙于别的槽、该槽旧帧在 `cfg_up`
   之后才到读口，臂已解除 ⇒ 漏抓。
3. **port1**：`DRAIN_EN=0` ⇒ F7 在 port1 无效果（只承诺 port0/.2）。port1 同族行为未测。
4. **半关闭**：触发用 ADD（新连接）而非 DEL，故"对端半关闭、app 仍发"的合法数据不被丢；
   但若 HLS 对**同一存活连接**重发 ADD（重复 SYN 走 DEL+ADD 分支），F7 会丢弃该连在飞帧
   —— 需要核 `hls/src/layer_tcp.cpp:660-681` 的触发条件（**未核**）。
5. **两体**：默认体（无 `TCP_TX_OVL`）无本逻辑；同族风险未评估。

## 3. A1 —— R6'（4-bank URAM 环）

- 实现 = `RTL_R6PRIME_20261206.patch`（918 行）：`retx_ram` 改 4 bank（`{half,parity}`，
  `half=w[13]`、`parity=w[0]`，`RING_X2=1` ⇒ 128 KiB）；`retx_pool_shared`/`tcp_tx_frame` 16→17 位；
  `wrapper` `WIN_CAP_5 0x8000→0xF000`、BID 0x58。
- 单元门 `tb/tb_retx_ram.v`：A–G + H1 别名（LEG 别名/FIX 不）+ H2 跨 65,536 写 + H3 低 64 K
  逐字节全等，全 PASS。
- 综合：**URAM=33 / BRAM=73**（推断恢复，`build_0x58_R6P` 前的 synth_1 报告；无 8-6793/8-6841）。
- 构建 0x58：**WNS +0.040 / WHS +0.010**（全局反优于 0x4C 的 +0.014），但
  **`P11_STA_TCB_MIN = 0.040 < 预注册 0.049`（差 9 ps）⇒ STA_FAMILY_FAIL**；位流隔离
  `wrapper_p4.bit.STA_FAMILY_FAIL`（sha `e733c4f7…`），**未烧**。
- 判读：TCB 写口族在 0x4C 是 0.049、0x58 是 0.040 —— 纯放置敏感，非 R6' 逻辑新增锥
  （R6' 只在 retx_ram/存储侧）。

## 4. 共同拦路虎 = TCB 写口族（下一步攻击点）

- 0x59 最差路径（`build_0x59_F7/wrapper_p4_timing_summary_routed.rpt:13821-13950`）：
  `u_tcp_tx2/u_ackq/wptr_reg[5]/Q → u_tcb2/rcv_nxt_r_reg[3][22]/CE`，−0.236 ns，
  **16 级（LUT6×11/CARRY8×2/LUT3×2/LUT2×1），logic 1.830 ns / route 4.678 ns（72%）**。
  逐级上出现的宽带：`u_tcb2/f_ack_reg[1][4]_i_2_0`（fo=153）、`u_tcp_tx2/u_ackq/D[3]`（fo=105）、
  `fin_cnt_reg[2]`（fo=69）、`tcb2_sel[0]`（fo=52）、`rcv_nxt_r_reg[3][31]_0[0]`（fo=32）。
- 0x4C 同族 = **0.049**（未被改动扰动时的放置）；0x58 = 0.040；0x59 = −0.236；
  0x5A（pblock）= −1.172 / 13,275 端点（圈死 DP 簇的灾难，与 0x34 `p_app8` 同形）。
- **建议下一实验（0x5B，单变量、零语义）**：在 0x59 树（产品+F7）上，用一个约束件对上述
  宽网设 `set_property MAX_FANOUT`（例如 16/32），让 opt_design 复制驱动、缩短布线。
  预注册：WNS>0、三类端点 0/0/0、`P11_STA_TCB_MIN ≥ 0.049`；失败 ⇒ 按 A2 件 §4 走
  L2-A（win_pool 事件写口 1 拍 skid）/ L2-C（TCB 源复制）等结构项。
  ⚠️ 该建议尚未实施；网名是 0x59 网表的实现名（同输入确定 ⇒ 应可复现）。

## 5. A2 —— L0/L1 结果

- L0（0x56，Explore，产品 RTL 零改动）= **负**：WNS 0.000/DP 0.000（0x4C DP +0.044）⇒
  Explore 不买余量。
- L1-1（0x5A，产品+F7 + `ku5p_p11_a2pblock.xdc` 九实例硬放置 `CLOCKREGION_X0Y2:X1Y3`，
  无 CONTAIN_ROUTING）= **预注册负**：WNS **−1.172**、DP 组 13,275 setup 失败端点
  （TNS −7382）⇒ 圈死 DP 簇导致圈外绕行灾难；**硬 pblock 路线关闭**（含收紧版）。
- 施工件保留（默认关）：`board/ku5p_p11_a2pblock.xdc` + `build_p7b_ku5p.tcl` 的
  `P11_A2_PBLOCK` env 门控（无 env 时构建输入等价）。
- 下一方向 = 结构项（A2 件 §4：L2-A…L2-D；生死门 `txdrop50`+`p7b_chain`；
  **TCB 写口延拍 = 结构性禁止**，两次历史判死）。

## 6. A4 —— 慢盆

- 2-sink G1 配方（`a4_repro_0x4C.sh`）10 次新鲜烧录：**慢盆签名 0/10**（登记，不判证伪）。
- ⭐ **新线索**：6 并发 `p7b_tcp_sink_multi` 运行把 0x4C 带进慢盆（ss 逐秒
  `bytes_received` 增量 0.6–1.1 Mbps、`estab=1`、无 POLL_TIMEOUT；仅重烧清盆）。
  ⇒ 盆触发变量候选 = **并发度 6**；建议下一轮按"并发度阶梯"预注册（2/4/6/8 × N 次新烧）。
- 同配方（串行零 ms 重连）密集复现 A3（见 §2），可作 A3 修好后的板级回归。

## 7. 请审查组回答的问题（按优先级）

1. **A3 机理**：H1（CDC FIFO 旧载荷 + [ADD,cfg_up] 窗口 opener 被收 + f_seq 锁新值）是否
   与全部读数相容？还有没有别的机制能同时解释"1460 对齐、随停止点移动、首段在 SYN-ACK
   同刻发出、SEED 从 +1461 起"？特别是：`ev_down` 相对 ADD 的到达拍（§2.2 未证前提）
   若与之矛盾，能否用现有快照字/行为证据证伪？
2. **F7 安全**：§2.4 的五个风险里，哪些是阻断级？"多帧积压"能否用 rx 窗口 2920 + FIFO
   256 字 + app 背压做**结构性**证明？port1/半关闭是否必须一并覆盖？
3. **A1 的 TCB 门（0.040 vs 0.049，差 9 ps）**：预注册门"不低于 0x4C 基线"是否应改成
   带容差的口径（如 ≥0.030 且全局 WNS 不降）？这是**判据所有者**问题——请只给利弊，不代裁。
4. **§4 的 MAX_FANOUT 建议**：是否有更稳的零语义手段（如对 `u_tcp_tx2/u_ackq` 单独做
   小 pblock 共置、或 `set_property FANOUT_LIMIT`）？网名依赖是否可接受？
5. **证据完备性**：`A3_EVID_20261206/` 只存了 sink 日志与 pcap sha256（pcap 本体在对端
   `/tmp/a3pc2_copy.pcap` 等，体积 44 MB 未入库）——是否要求把 pcap 也入库？
   §2.1 第 1 条的 W52/W73 原始行只摘录在 `A3_FINDINGS §2c`，是否需要补原始快照环日志？
6. **审查过的替代假设**：H2（DRAIN 419 µs 阈值）已在剂量-响应（0/1 ms）下被推断为不
   主导，但**未做 419 µs 附近的细扫**（A3_FINDINGS §2e 的审查增补）——建议是否值得补
   （零构建，~20 分钟）。

## 8. 资产索引

| 件 | 内容 |
|---|---|
| `README_20261206.md` | 本轮总表 + 各节 |
| `A3_FINDINGS_20261206.md` | §2 复现 / §2b 剂量-响应 / §2c 统计 / §2d 旧结论（作废）/ §2e 定案 |
| `A3_FIX_F7_DESIGN_20261206.md` | F7 设计 + 对抗审查增补（门序订正/触发提前/port 范围/两体/判定加固） |
| `A2_L1_20261206.md` | L0/L1 记录 + §4 L2 列表 + §5 施工细则 + §6 L1-1 负结果 |
| `RTL_A3F7_20261206.patch`（sha 35dcf2ec…） | F7 完整实现（3 文件 202 行） |
| `RTL_R6PRIME_20261206.patch`（sha 916b9173…） | R6' 完整实现（5 文件 918 行） |
| `a3sess.py` / `a3verdict.py` | 会话切分 / 预注册判定（加固版；0x4C 负对照 FAIL 有效） |
| `a3_test_0x59.sh` | 修好构建后的板级测试（3×串行 6 连 + soak；已推对端 /tmp） |
| `build_0x58_R6P/`·`build_0x59_F7/`·`build_0x5A_A2L1/` | 三次失败构建的 timing/util/drc/runme/stdout + 隔离位流 sha |
| `A3_EVID_20261206/` | 三跑 sink 日志 + pcap sha256（pcap 本体在对端 /tmp） |

---

## 9. 审查回灌（2026-12-06 18:40 / 19:00，两组独立审查）

### 9.1 kimi-tl 正式审查（已提交 `3d28f4d5` → `REVIEW_KIMI_HANDOFF_20261206.md`）

**逐条亲核属实**：§1 事实表的全部结构声明、两补丁 sha、0x58/0x59/0x5A/0x56 的时序读数、
五组坏偏移 ≡0 (mod 1460)（并补充：**同 run 内逐连 +1460 连续**，34,247→34,248→34,249 /
33,563→33,564）、CDC FIFO 256 深、8 门逐条 EXIT=0。
**分级发现与处置**：
- **高-1【已证】多帧积压为真**：FIFO 2048 B > 一帧 1460 B ⇒"积压 ≤1 帧"结构性为假；
  实测坏前缀 **2044 B = 1460 + 584** 即"一帧+次帧头"；drain 一帧需 ≥183 拍而臂在
  cfg_up（~24 拍后）即解除 ⇒ 残余次帧必以新 seq 上线。**F7 v1 按现设计上线后 A3 会降
  但不归零**；若板级预注册写 `mism=0` 必然 FAIL。→ **F7 需 v2（见 §9.3）**。
- **高-2** 0x57（R6 v1）板测未在交接件披露（`A1_0x57_BOARD/meas_console.log`：
  8×12 GiB soak mism=0、bad_dump 128 KiB/1 MiB hits=0/12、UP300 bad_rounds=0；
  用 1 MiB/128 KiB rcvbuf，非 A3 的 2920 配方）。**补**：v1→R6′ 的替代理由 =
  v1 构建 TCB MIN 0.017（<0.049）+ URAM 推断退化为 BRAM 76%（`README §4`）；
  0x57 板测的地位 = **v1 功能验证（非产品、非 A3 配方）**，对 R6′ 只作同族存储结构的
  可行性背书，不作 A3 证据。
- **中-1** `build_0x5B_stdout.log` 名实不符（审查时只有 18:35 归档回执）——现已由运行中的
  0x5B 构建填充（MAX_FANOUT 实验，见 §9.3）。
- **中-2** A3 密集复现三跑的数据出处：**采自 0x4C 位流（2026-12-06 11:26 JTAG 烧录，
  BID 0x4C，烧后 `ID_OK`）**；A3PC2/A3MB/A3MB49 均在同一烧录上串行完成。
- **中-3** 同 cid 复用 ⇒ **ISS 相同** ⇒ 旧数据 seq 落在新连接合法 seq 空间 ⇒ 对端静默接收
  ——这是"为什么表现为内容错而非断连"的深层原因。**已补入机理**（见 §2.1 末）。
- 低-1 BRAM=73 为 **synth 口径**；placed = RAMB36E2×82 + RAMB18E2×54（勿与 0x4C 的
  placed 109 直接比）。低-2 `MATRIX_RC=0` 字面不在日志，应引"8 门逐条 EXIT=0"。
  低-3 行号漂移 ±6~40（以 HEAD `af7b8cc8` 为准；当前树因 F7 补丁另下移 +11）。

### 9.2 独立 Explore 审查 agent（同轮，只读）—— 与本件一致 + 新增

- 独立复算：xorshift 图案五组偏移、`A3_HIT_20261206/r_109.txt` 的 SDMP_ACTUAL
  （16,798,760→`38541d1a…`、16,785,620→`80f02f01…`，24/24）、环模型三预测——全部命中。
- **新增阻断项（kimi 未列）**：`ab_hit_mid` 与 `accept && tlast` **同拍**时，
  drain 块的 `else if (drain_r)` 分支未求值（drain_r 旧值 0），tlast 被 RX 支消费
  （非阻塞后写赢 → RX_FIN），而 drain_r 被同拍置 1 后再无 tlast 可清 ⇒ **drain_r 卡死**，
  下一帧（可能是新 SEED 帧）被吞到其 tlast ⇒ 新损坏模式。**F7 v1 必须修**（修法见 §9.3）。
- 更正：0x4C 与 0x58 的 TCB 最小族**不是同一族**（0x4C = D2=0.049；0x58 = B2=0.040，
  `build_0x58_R6P/p7b_ku5p_stdout.txt:6905,6929`）⇒ "同族 0.049→0.040"表述作废；
  应以逐族表登记。0x59 的 TCB 探针根本没跑（TIMING_FAIL 先触发）。
- 更正：0x59 报告前 10 条违例路径 = **3× `u_tcb2/rcv_nxt_r` CE + 7× `u_retx_pool` 写使能**
  = **两条链**（port1 ackq→tcb2 / port0 ackq→retx_pool），不是"一条链"。
  `ku5p_p11_tcbfanout.xdc` 已覆盖两条链的 14 条宽网（文字描述现已按两条链改）。
- 资产索引补：`A3_HIT_20261206/`（16 MiB dump 原件）、`A1_0x57_BOARD/`（0x57 板测）。
- 证据自包含要求：pcap 会话切片 + §2c 的 SNAP 原文入库（下一轮前置）。

### 9.3 由此确定的下一步

1. **F7 v2 设计**（取代 v1，v1 视为原型/反例）：见 `A3_FIX_F7_V2_DESIGN_20261206.md` ——
   核心 = **CDC 条目加 1 位"每槽会话 epoch"**，帧器按 epoch 丢弃旧会话的全部字
   （不分帧、不依赖 tlast、天然覆盖多帧与多槽），并在 cfg_up 对进行中帧做 RX_FLUSH；
   同时修掉同拍 tlast 的 drain 卡死（v2 不再用 drain-to-tlast，按字丢弃）。
2. 0x5B（MAX_FANOUT，运行中）结果只回答"布线杠杆是否有效"；无论结果如何，A3 的板级
   验收等 v2 构建。
3. 0x58 的 9 ps：登记为"**跨族、单样本、无 A/B**"，判据所有者裁定前不重掷。
4. A3 的 419 µs 细扫（DLY∈{0,0.1,…,1.0} ms × 3）作为下一轮零构建前置。

### 9.4 0x5B（MAX_FANOUT）执行结果（20:05）—— 实验无效（约束未被 honor）

- 构建 0x5B（0x59 树 + `ku5p_p11_tcbfanout.xdc`；`P11_TCB_FANOUT=1` 已注入）：
  **WNS −0.236 / WHS +0.007 / TIMING_FAIL**；位流隔离 sha `c4036317…`。
- **与 0x59 逐项相同**：最差路径同一条、Data Path 6.508 ns（logic 1.830/route 4.678）、
  placed LUT 145,606 / FF 108,807 / BRAM 109 / URAM 17 ⇒ **零复制单元**；
  phys_opt 逐条 "Did not re-place instance …"。
- 判读：`set_property MAX_FANOUT` 是**综合属性语义**，在 impl 阶段不生效 ⇒ **杠杆未被测试**
  （不得记"复制无效"）。合法实现 = (a) 流程侧 `phys_opt_design -force_replication_on_nets`
  （需 per-step Tcl hook / 手工流程），或 (b) RTL 具名信号 `(* max_fanout *)`。
- 处置：MAX_FANOUT 方向 = **未测**，与 L2-A/L2-C 并列进下一轮候选池；**优先级低于
  F7 v2 与结构项**（`A2_L1_20261206.md §7.1`）。

### 9.5 本轮收尾状态（20:10）

- 树 = **产品 0x4C**（BID 0x4C / WIN_CAP_5 0x8000；F7/R6' 均只以补丁形式存在，工作树已还原）；
  板 = **0x4C**（11:26 烧录；期间未再烧板）；0x58/0x59/0x5A/0x5B 四个位流全部隔离、从未烧。
- 下一轮按序：① F7 v2 实施 + 单元 TB `tb_a3_epoch`（含负对照与两体等价）→ 构建（BID 0x5C）
  → 板级 `a3verdict`；② 若构建仍被 TCB 写口族拦 ⇒ 先做结构项（A2 件 §4 的 L2-A/L2-C）
  再重放；③ 0x58 的 9 ps 由判据所有者裁定（跨族/单样本/无 A/B，见 HANDOFF §9.2）；
  ④ A3 的 419 µs 细扫（零构建）作为 v2 板级前置。

## 9.6 本轮追加（2026-12-06 22:55）：F7 v2 实施 + 单元门 + 41 门矩阵 + 构建 0x5C 结果

> 供另一组 agent 复审。实施记录 = `A3_FIX_F7_V2_IMPL_20261206.md`；
> 设计件 = `A3_FIX_F7_V2_DESIGN_20261206.md`（v1 仍作废）。

### 9.6.1 实施（已在树中，未提交）

- `rtl/app_multi8.v`：每实例 `ep_gi`（evu 拍翻转）；TX 打包 77→78；`m_epoch` 端口。
- `rtl/app_multi8_cdc.v`：`u_tx` WIDTH 78；`m_epoch` 端口。
- `rtl/tcp_tx_frame.v`：`s_axis_ep` 端口 + `EPOCH_EN` 参数（默认 0）；OVL 支内
  `ep_expected[15:0]`（cfg_up 翻转）+ `ep_ok` 逐字门控（tready 强制收 / 写路径全禁）
  + **cfg_up 后置块冲洗进行中旧帧**（RX case 之后，后写赢 ⇒ 同拍 tlast opener 也丢）。
- `board/wrapper_p4.v`：`txin_ep` / `app2_pack[77:0]` / `u_app_pipe W=78` /
  `APP_EPOCH_EN` localparam / `u_tcp_tx` 接 epoch / `u_tcp_tx2` 显式 tie 0 / BID **0x5C**。

### 9.6.2 门（全部 EXIT=0 / PASS）

- 新单元 TB `tb/tb_a3_epoch.v`（门 = `sim/a3epoch/run_tb_a3_epoch.bat`）：
  **正臂 `A3_EPOCH PASS`**（leak=0、新帧 seq=NEW_ISS 逐字节命中、同拍 tlast 不卡死）；
  **负对照 `A3_EPOCH_NEGCTL PASS`**（EPOCH_EN=0 复现 A3：旧内容以新 seq 上线 +
  新流整段后移 2×1460）。
- 既有 `tb_tcp_tx_ovl`（J1..J10）在带新端口/参数的 DUT 上重跑 ⇒ `TB_TCP_TX_OVL: OK`
  （EPOCH_EN=0 等价，门 = `sim/a3epoch/run_tb_tcp_tx_ovl_regress.bat`）。
- **41/41 门矩阵 EXIT=0** / `VERDICT: FROZEN`（403 文件逐字相同，
  `DIGEST_ALL(content)=b63499a6…`，`GIT_HEAD=3d28f4d5`）。
- 两个构建配置 elaboration：`P11_C4_ELAB PASS`（非 APP8；APP8+CDC 各一次）。

### 9.6.3 构建 0x5C（BID 0x5C，产品 env 单变量替换）

- **全局：WNS +0.022 / WHS +0.007 / setup·hold·PW 端点 `0/0/0`（410,885）/ DRC 0E0C；
  LUT 146,224 / FF 108,922 / BRAM 109 / URAM 17**（vs 0x4C：+511 LUT / +129 FF）。
- **预注册 TCB 族门 = FAIL：MIN 0.032 < 0.049**。逐族 0x4C→0x5C：
  A .065→.073 · B .219→.051 · C .130→**.032** · D .317→.146 · E .214→.056 ·
  F .124→.037 · A2 .142→**.035** · B2 .056→.043 · C2 .114→.073 · D2 .049→.164 ·
  E2 .059→.044 · F2 .106→.078。
- **判读【已证·STA 定向】**：失败族 route 主导（C: 16 级 / logic 1.579 / route 4.633 =
  74.6%；E: 69.8% route）；`report_high_fanout_nets >40` 在这些实例内 **0 条**
  （路径上唯一宽网 `u_tcb/f_seq_reg[1][22]_0` fo=90）⇒ "复制缩扇出"杠杆只覆盖
  单段，L2-C 需先定向设计。
- **位流隔离**：`wrapper_p4.bit.STA_FAMILY_FAIL` sha256 `11e94eab…bee3f7`（未烧）。
- 新鲜证据 = `build_0x5C_A3EP/`（timing/util/drc/stdout + SHA256SUMS）。
  ⚠️ `p7b_build_archive/20261206_205858/` = 构建前的上一轮快照（脚本按 lesson #54
  在 `create_project -force` 之前归档），**不是 0x5C 读数**。

### 9.6.4 状态与下一手

- A3：修复的**单元/结构层【已证】**；**板级【未测】**（被族门拦）。
- 按 §9.5 ② 预注册：下一手 = 结构项（L2-A/L2-C）再重放；同时把族门是否按 0x58
  先例裁定（全局 0/0/0、差 17 ps、跨族比较）提交判据所有者。
- 已备：`run_build_0x5C_a3ep.bat`、`burn_0x5C_board.sh`、`a3_test_0x5C.sh`
  （含 W97[2]/[3] 前置见证）；台架资产在对端 `/tmp/p7b_biz` 完好、板仍在 0x4C。

### 9.6.5 判据所有者裁定（2026-12-07）

- 用户逐字裁定：**"裁定放宽，烧 0x5C 做 A3 板测"**（注册偏差：TCB 族 MIN 0.032 < 0.049，
  −17 ps；依据 = 全局端点 0/0/0 + WNS +0.022/WHS +0.007 + DRC 0E0C + 失败族 route 主导且
  不在 epoch 逻辑锥上；板测 = JTAG 易失，可回 0x4C）。
- 位流锚 = `bits/wrapper_p4_0x5C.bit` sha256
  `11e94eabd33fd63cd1d339ca719967452e3bc67d44072142d6bfc345a8bee3f7`（源 = 隔离件，内容未改）。
- 族问题保持开放（产品级）：结构轮（L2-C 定向复制 / flow hook / F7 v3 移门到 CDC）
  未做，本轮不改判为已解决。

### 9.6.6 板级结果（2026-12-07）—— **A3 板级 PASS（3/3 轮）**

- 板 = 0x5C（JTAG 1 MHz，两次烧录：首烧 + 清慢盆重烧；QSPI 零写入；HIGH + DONE；
  BID 0x5c / NW 98 / UNIMPL 0x1b8 / NFF=0 / P0=P1=1）。
- 三轮全 PASS：每轮 6 连接 × 50,000,620 B 检查，`bad_conns=0 fail_conns=0
  mismatch_bytes=0`、`C1_BAD=0`、`SESSIONS=6/6`；W97 前置 `drop_ev=0 drop_cl=0`
  （post1/2/3 = 0x23/0x20/0x20；快照 nff=0）。
- 对照（预修复 0x4C，`A3_EVID_20261206/`，同配方族）：`bad_conns=5/6`、
  `mismatch_bytes≈244–249 MB`（三跑）⇒ 修复前后 **5/6 → 0/18**、~249 MB → 0 B。
- soak 8×12 GiB：103,079,267,280 B、逐连 `mism=0 first=-1`、≈9.36 Gbps ⇒ 不吃好帧。
- 证据 = `A3_EVID_0x5C_20261207/`；pcap sha = 其 `PCAP_SHA256.txt`（原件在对端）。
- ⚠️ soak 后板入慢盆（重烧即清）⇒ 下一轮测量先重烧。板现态 = **0x5C**。
- 口径：A3 = **板级已证实（行为层 + 逐字节内容判据）**；族门偏差 + L2 仍为产品级开放项。

## 9.7 本轮夜间追加（2026-12-07 03:35）：A4 并发度阶梯 + A8 观测面复核 + 0x5D 族臂

### 9.7.1 A4 慢盆：触发变量 = 并发数 ≥3（【已证·本轮判别实验】）

- 设计/判据 = `A4_LADDER_DESIGN_20261207.md`（含两条事前协议修订）；证据 =
  `A4_LADDER_20261207/`（9 臂 press/probe 日志 + SHA256SUMS）。
- 每臂 = 新鲜重烧 0x5C → 加压（N 并发 × 每连 GiB，rcvbuf 1 MB）→ 探针
  （1 连 × 50 MB × rcvbuf 2920）。
- 结果：**N=2 三档剂量（2/24/48 GiB）探针全部健康（794.6/860.9/850.7 Mbps）；
  N=3 两跑均入盆（超时/爬行 ≈1.1 Mbps）；N=4/6/8 均入盆**。
- **总剂量/时长不是充分变量**：N=4 × 24 GiB/21.9 s 入盆 vs N=2 × 48 GiB/47 s 健康
  （同总剂量、同时长，仅并发数不同）⇒ 触发变量 = 并发连接数 **≥3**；
  上一轮"6 并发"候选被精化为 3。盆内机理与物理位置仍【未定位】。
- 收尾纪律：阶梯结束时板在盆内 ⇒ 收工前必须重烧清盆。

### 9.7.2 A8 观测面复核（订正 2026-12-07 05:05）：不是"恒 0"，是 **0x3B 重映射 + 标签陈旧**

- 0x5C 上用 `KW='51 52 53 54 71 72 73 74'` 做了一次 890 点捕获（6 串行连接）：
  W52 恒 `0x924a0001` = `{app_ev_cnt=37,450, app_estab_cnt=1}`；W51=0 =
  `{16'd0, app_tx_ready}`（空闲）；W53/W54=0 = `app_init_ovf/app_mismatch`；
  W71 在变 = `tx_dbg_bundle`（`P11_DIAG_TX=1`）；W72/W73/W74 = `sw_req/sw_apply/up_pend`。
- **根因 = `wrapper_p4.v:6266-6268` 自 0x3B（2026-11-04）无条件把 W51/W52/W53 重映射为
  DIAG3B 诊断字**；0x36（10-29）早于它 ⇒ "恒 0"是历史观测，不是现役映射。
  A3 取证用的 W52/W73 **真实语义**（`{ev_cnt,estab}` / `sw_apply`）与 A3_FINDINGS 的
  ΔW52=2×连接数解释一致；A3 主判据是 sink 逐字节日志，不依赖标签。
- **真缺陷在读数侧**：`p7b_snap.sh` 标签表陈旧（仍写 app_tx_bytes/frames）⇒ 按标签
  引用会误读；产品窗口**已无 app_tx_bytes/frames**（仅 UART 状态行）。标签修正 =
  人读层变更 ⇒ 需 kimi 复审后才算 A8 收口。详见 `A8_W52W73_0x5C_20261207.md`。

### 9.7.3 0x5D 族臂（进行中）

- 预注册 = `A2_0x5D_EXPLORE_DESIGN_20261207.md`：0x5C RTL + 唯一变量
  `P11_IMPL_STRATEGY=Performance_Explore`（BID 0x5D）；判据 = WNS>0 ∧ 端点 0/0/0 ∧
  `P11_STA_TCB_MIN ≥ 0.049` ∧ 任一既有族降幅 ≤0.10。
- 过门 ⇒ 烧板并重跑 A3 板测（`a3_test_0x5D.sh` 已备）；不过门 ⇒ 方向关闭、转 L2 结构项。

### 9.7.4 0x5D 族臂结果（2026-12-07 04:55）—— **TIMING_FAIL，策略方向关闭**

- 0x5D = 0x5C RTL + 唯一变量 `P11_IMPL_STRATEGY=Performance_Explore`（BID 0x5D）。
- **WNS −0.246 / WHS +0.010 / setup 失败端点 3,746（TNS −390.273）/ hold·PW 0/0**；
  最差路径 = `u_tcp_tx2/u_ackq/rptr_reg[1]/C → u_tcb2/snd_wnd_r_reg[1][12]/CE`（TCB 族）。
- 对照 0x5C（Auto_1）= +0.022 / 0/0/0 / 族 MIN 0.032 ⇒ **Explore 把该族推得更差**。
- 按预注册：方向关闭、不重试（不是"差 17 ps 的族门"，是全局转负 + 3,746 端点）。
  证据 = `build_0x5D_EXPLORE/`。树已回 0x5C（`git checkout -- board/wrapper_p4.v`）。
- ⇒ A2 族臂的下一步只剩 **L2 结构项**（L2-A/L2-C/L2-D 按 A2_L1 §4 顺序；L2-C-lite
  的复制杠杆已由 0x5B（约束惰性）+ 0x5C（无 >40 扇出网）双重限制，需先定向设计）。

## 9.8 夜间收尾追加（2026-12-07 05:10）

### 9.8.1 A3 600 轮回归（修正判据版）在 0x5C = **0 事件**

- `sx_multi_loop_p2.sh 600 8 16777216`（600 轮 × 8 并发 × 16 MiB，lane8 内容校验，
  内容失配为一等事件）：**rounds_with_events=0 / content_events=0**；4,800/4,800
  连接 `status=0 mism=0 first=-1`；W97 逐轮差 ∈ {0,±2,±3}（仅 [0]/[1] 翻转位，
  `[2]/[3]/[15:8]` 未置位）。证据 = `A3_600R_20261207/`（conn.tsv + SHA256SUMS；
  原件 = 对端 `a3p2_loop_20261207_045432/`，无 EVENT_/dump_ 文件）。
- 本轮未入慢盆（128 MiB/轮剂量远低于 A4 阶梯入盆剂量，与 A4 结论相容）。

### 9.8.2 顺带数据点（不是收口）

- **A12（8 连并发建立）**：600 轮 × 8 连 = 4,800 条连接全部建立并完成、8/8/轮
  ⇒ 现役 0x5C 台架上"8 连并发建立"行为清白（原缺陷机理仍未复核）。
- **A5（HLS 槽表泄漏）**：同一烧录内 4,800 条连接后仍 8/8/轮 ⇒ 未见 §0-85 形态；
  原缺陷构型（数十次连接/强杀后 idle 8 并发 5/8）未复跑 ⇒ 【未判定】维持。

### 9.8.3 本轮夜间产出汇总（A1–A4 相关）

- A4：触发变量 = **并发数 ≥3**（阶梯 9 臂 + 2 对照，见 §9.7.1 / `A4_LADDER_*`）。
- A8：**已解释** = 0x3B 起 W51–W53 被无条件重映射为诊断字；`p7b_snap.sh` 标签陈旧
  （人读层修正需 kimi 复审后才能收口，见 §9.7.2 / `A8_W52W73_0x5C_20261207.md`）。
- A2 族臂：0x5D（Explore）= TIMING_FAIL（−0.246），方向关闭（§9.7.4）。
- A3：板级 3/3 PASS（§9.6.6）+ 600 轮 0 事件（§9.8.1）；单元负对照见 §9.6.2。
- 板现态：0x5C（收工前重烧确认）；树 = 0x5C（0x5D 的 BID 已回退）。

### 9.8.4 A4 扩展（2026-12-07 05:25）：剂量下限 ≤12 GiB，并发主导

- 追加 3 臂（各新鲜烧录）：**E1 = N=3 × 18 GiB 入盆**；**E2 = N=4 × 12 GiB 入盆**；
  **E3 = N=2 × 48 GiB 健康（921.0 Mbps，重复 V2H）**。
- 最终模型：**触发变量 = 并发数 N≥3**；N≥3 的剂量下限 ≤12 GiB；N=2 在 2/24/48/48 GiB
  四跑全部健康。总剂量/时长不是充分变量。证据已并入 `A4_LADDER_20261207/`
  （12 臂 × press/probe + SHA256SUMS）。
- 盆内机理/物理位置仍【未定位】。

## 9.9 夜间续跑（2026-12-07 23:03–23:53）：A3 419 µs DLY 细扫 —— H2 支持

- 预注册 = `A3_DLY_SCAN_DESIGN_20261207.md`（22:55；跑前修订 22:57：台架原只有整数 ms 的
  `--reconnect-delay-ms`（atoi），0.2/0.35/0.419/0.5 ms 会被**静默截成 0** ⇒ 全部退化成正
  对照。给 `p7b_tcp_sink` 加 `--reconnect-delay-us`（缺省 0 = 行为不变；ms/us 两项改严格
  整数解析，非整数/负数 exit 2），对端重编 md5 `48f32b48…`，selftest/equiv PASS）。
- 17 臂（0x4C 每臂新鲜烧录 + 在臂 ID_OK）：**DLY=0 → bad 5,4；200 µs → 5,4,4；
  350 µs → 1,1,0；419 µs → 0,0,0；500/1000 µs → 0,0,0**。
- **边界区间 (350, 419] µs；首个 3/3 全净档 = 419 µs = 65,536 拍 @156.25 MHz（419.43 µs）
  = `tcp_tx_frame` DRAIN_EN 阈值 ⇒ H2 支持**。剂量-响应单调（≈72% → 11% → 0/18）。
- 字面条款边界：预注册"=0 的臂全部 ≥0.419 ms"被 **D350c（0/6，350 µs）** 破；按档级
  （3 rep 全净）读则 419 为首个灭绝档。两读均登记，裁定权在判据所有者。
- 环境事故（已登记、不影响判据）：对端重启后 netns 误按 11-28 换线版重建（首个正对照臂
  6/6 FAIL_CONNECT，作废）；用板侧 RX 计数判别（ping .2 从 `enp1s0f0np0` 发出 ⇒ 板
  ch0/J7 的 W79/W80 **+3 帧/+180 B**）证明线序为 **11-08 原拓扑** ⇒ nsa=`enp1s0f1np1`
  后 ping 2/2 通。另：`burn_*_board.sh` 内部身份门引用 `/tmp/p7b_snap.sh`（重启后不存在
  ⇒ ID_RC=127）；BURN_OK 不依赖它、且每臂都有独立 ID_OK 门 ⇒ 证据链完整；已补副本。
- 证据 = `A3_DLY_20261207/`（README + arms.tsv + 18×(arm/burn/id) + 收尾重烧日志 +
  SHA256SUMS 57 件，`sha256sum -c` 全过）。板留 **0x5C**（重烧 BURN_OK + 独立 ID_OK，
  `0x08=0`，双 carrier=1）。

## 9.10 kimi 审查（`3d28f4d5`，基线 `af7b8cc8`）逐条处置（2026-12-08 00:35–01:0x）

> 基线 `af7b8cc8` **早于** F7 v2 实施（`04015279`）⇒ 审查对 F7 的判读针对 **v1
> 的 drain+arm**；v2 的替代机制与新增定向门见高-1。

### 高-1（F7 多帧积压残余）—— v2 结构性覆盖 + 定向门实证；v1 判读成立

- **同意 v1 判读**：CDC FIFO 2048 B > 一帧 1460 B、drain ≥183 拍 vs 臂在 cfg_up ~24 拍
  解除 ⇒ v1 必残留 ≤584 B 型。这不是理论风险（2044 B 坏前缀 = 1460+584 是实证）。
- **v2 的替代机制**：每字会话 epoch（`app_multi8.v:181` 打包 `{ep_gi,...}`）+ 帧器逐字门
  （`tcp_tx_frame.v` `ep_ok`，不匹配即收下丢掉）+ cfg_up 冲洗。多帧积压**不依赖 drain
  长度**：旧字无论几帧、tlast 间距如何，均带旧 epoch ⇒ 无条件丢。
- **v2 自身的新缝隙（审查未及）**：epoch 在**事件到达拍**翻转，而重播种在 `sw_apply`
  （可能更晚，经 `sw_pend`/closing）；源码链 = `app_pattern.v:888-915`（E6/E7 同拍
  sw_pend+closing）· `:516-520`（E9 `drop_pw` 丢呈交口残字）· `:833-874`（重播种清
  `stg/wc_buf/carry`）。
- **新定向门（本轮新增）**：`tb/tb_a3_epoch_app.v` + `sim/a3epoch/run_tb_a3_epoch_app.bat`。
  最坏场景（m_tready=0 时同槽 ev_down→ev_up，呈交口有旧字挂起）：
  **`A3_EPOCH_APP PASS n1=150 n2=40 old_after=0`** —— 事件后 40 个 epoch-0 载荷字逐字 ==
  会话 1 前缀（W0..W39，重播种从 SEED 起），零泄漏、零旧 epoch 交付。既有帧器门 pos 臂
  复跑 `A3-EPOCH POS PASS`。证据 = `A3_EPOCH_APP_GATE_20261208/`。
- **结论**：v2 下 kimi 的残余路径不成立（结构 + 定向门 + 板级 3/3 + 600R 0 事件 + 8 连
  soak）。kimi 推荐的 occupancy-drain 在 v2 下**非必需**（保留为防御性选项）。
  边界：新门只覆盖 slot 0（实例同构）；未建模帧器 cfg_up 时序（既有门覆盖）；
  "两次 ev_up 无 ev_down"未测。
- **Q1（FIN→新 SYN 间隔）**：已在 0x4C 上直接测量（`A3_DLY_*`）：触发边界
  **(350, 419] µs**、419 µs = 首个 3/3 全净档 = 65,536 拍 @156.25 MHz（DRAIN_EN 阈值）
  ⇒ H2 支持。比 pcap 估计更直接。

### 高-2（0x57 板级未提）—— 补段

- **R6（v1）** = retx 环 64→128 KiB（`retx_ram.RING_X2=1`，BRAM）；补丁
  `RTL_R6_20261206.patch`（sha `35dcf2ec…`）；位流 **0x57 = validation-only**（TCB 族
  MIN 0.017 ⇒ 不作产品候选）。**板级实测（12-06 04:04–04:14）**：BD128K rcvbuf=131072
  **hits=0/12**、UP300 **bad_rounds=0**、soak 通过、身份 BID 0x57/NW 98/NFF=0/双 carrier
  （`A1_0x57_BOARD/meas_console.log`、`soak.log`、`up300.log`）。
- **v1 未发现缺陷**；v1→R6′ 的动机 = **BRAM 容量优化**（BRAM 报告：`retx_ram` 256 tile =
  总量 348 的 73%、唯一可迁 URAM 块 ⇒ 348→92 tile），不是功能修复。
- **R6′（4-bank 迁 URAM）= 0x58**：构建门 **FAIL 9 ps**（全局 WNS +0.040，但 TCB 族
  MIN 0.040 < 预注册 0.049；位流隔离 `*.STA_FAMILY_FAIL`，sha `e733c4f7…`）⇒ 未烧板、
  未采纳；补丁 `RTL_R6PRIME_20261206.patch`（sha `916b9173…`）在盘，树回产品 0x4C。
- **证据效力声明**：0x57 板测 = R6 功能（环别名修复）的板级背书；**不**为 R6′ 的 URAM
  存储结构/时序背书（R6′ 未上板，且构建门已拦）。

### 中-1（build_0x5B_stdout.log 名实不符）—— 已解 + 说明

- 现文件内容 = **0x5B 真构建（12-06 20:05）的 stdout**（WNS −0.236，与 0x59 逐项相同
  = 约束惰性的结论）。审查看到的 3 行回执是 18:35 的早期 "只归档未构建" 状态，已被
  覆盖。说明件 = `build_0x5B_NOTE.md`（含历史两状态）。

### 中-2 / 中-3 —— 已补进 `A3_FINDINGS_20261206.md` 末尾追加段

- 中-2：密集三跑（4/6、3/6、5/6）出处 = 0x4C（烧录锚 12-06 00:51）+ 板史链补全；
  pcap 本体因对端重启丢 /tmp（登记）。
- 中-3：机理链补环 = 同 cid 复用 ⇒ ISS 相同 ⇒ 旧 seq 天然合法 ⇒ 内容错而非断连。

### Q3（族门裁定）/ Q4（MAX_FANOUT）/ Q5（证据入库）

- **Q3**：本轮维持 `P11_STA_TCB_GATE = FAIL`（0x5C 的族 C 0.032 < 0.049 是真实回退：
  0x4C 基线 MIN=0.049 在 D2 族，0x5C 的 D2=0.164、族 C=0.032 ⇒ worst 换位但族 C 确有
  ≥17 ps 回退）。下一构建若再碰该族，预注册可采用**分布门**（基线多 seed 均值 −
  max(3σ, 30 ps) + 结构判据并列）。
- **Q4**：同意"网名依赖不可常驻"；`set_property MAX_FANOUT` 在 impl 惰性（0x5B 实证）；
  合法路线 = RTL `(* max_fanout *)` 具名网（综合期生效）或 flow 侧
  `phys_opt_design -force_replication_on_nets`。族 C 16 级含 CARRY8×2 ⇒ 扇出是止血，
  写者分区才是治病（与 Q4 审查意见一致）。
- **Q5**：本轮起所有板级原件（sink 日志 + pcap 切片 + 快照原始段）**拉回仓库**；
  `A3_EVID_20261206` 的 pcap 本体已因对端重启丢失（只剩 sha），登记为不可恢复。
  新增证据目录（`A3_DLY_20261207/`、`A4_XSTACK_20261208/`、`A4_LADDER_20261207/`）均含
  全量原件 + SHA256SUMS。
- **Q6**：DLY 细扫已执行（17 臂、含 0×2 正对照；结果见 `A3_DLY_*`）。

## 9.11 夜间重大发现（2026-12-08 00:3x–02:2x）：A1 TX 环别名在 8×2920 工况下**真实复发**（线上数据损坏）

> 来源 = 在 A4 槽级判别轮撞见"8 并发 × rcvbuf 2920 偶发爬行+相位型失配"，随后用
> pcap 逐包 + 独立接收器闭环定案。板 = 0x5C（每次新鲜烧录）。

- **现象**：干净 0x5C 上 `p7b_tcp_sink_multi --conns 8 --maxbytes 5 MB --rcvbuf 2920`
  反复出现 1–7/8 条连接爬行（0.7–8 Mbps）且内容失配（mism 5.8–27.7 MB）；跑后单连
  2920 探针 1062.9 Mbps clean ⇒ **瞬态、非慢盆**；600R（8 并发 × **1 MB** 窗）0 事件。
- **定案证据（同一轮 pcap 613 MB，tcpdump 0 dropped；`a13py_005742/`）**：
  1. 独立 Python 接收器 4/8 失配，**每次失配字节 = 图案[first + 65,536]**（全局搜索）；
  2. 逐包核对：同 4 条连接存在大量坏包，**delta 直方图 = {+65,536, +131,072}**
     （如 conn 34180：87,402 包 @+64 KiB、37,416 包 @+128 KiB）；
  3. 坏包首偏移与接收器 first 逐个相同；副本一致性 copy_diff = 2.5M–179M B。
- **机理**：TX 重传环按地址回绕（重放读址 ≡ 写址 mod 65,536）⇒ 重放读回**更晚 64/128 KiB**
  的同地址内容 ⇒ 接收方在窗口内按 seq 接受坏副本 ⇒ 交付流损坏。与 A1 测量轮
  （0x4D-M 重放跨度 65,700 = 65,536+164）同族；本工况出现 **2 环**。
- **产品含义（重要）**：`WIN_CAP_5 = 0x8000`（32 KiB）只约束发送窗、不约束"生产−已确认"
  跨度；本读数证明该跨度可 ≥128 KiB ⇒ **0x4C/0x5C 的 α 缓解不足**；R6（128 KiB 环）
  也只会把阈值推到 128 KiB（本工况已越）⇒ **根治 = 跨度钳位（R2′/0x4E/guard v2）
  或生产侧限速**，A1 重新升为产品级阻断项。
- **订正登记（方法学）**：本节初版曾据我方分析器把失配误判为"sink 假阳性"——根因 =
  ① 未按 IP 总长截断（以太网填充零当载荷）；② copy_diff 快速路径比较补丁未生效。
  修正后逐包证据推翻。教训：**"排除台架"的结论必须用独立工具路径 + 逐包核对**，
  解析器本身也要有正控（本轮以"已知好连接"与"单连 clean"作正控才发现）。
- 工具入库：`a13_pcap_classify.py` / `a13_pktcheck.py` / `a13_pyrecv.py`；
  预注册 = `A13_8X2920_DESIGN_20261208.md`（Round 1 已执行；Round 2 触发轴阶梯未跑）。

### 9.11b A13 触发轴与盆内联测（2026-12-08 02:4x–03:0x）

- **触发 = N ≥ 2 × rcvbuf ≤ 2920**（1 MSS 区）：2×2920 两跑 2/2 坏；4×2920 两跑 4/4；
  8×2920 5/8、4/8；**8×8760 两跑 0/8、2×4380 两跑 0/2、2×5840 0/2、2×8760 0/2、
  8×1 MB 0/8**。⇒ 不是 8 连特例；窗宽边界在 2920–4380 之间（2 MSS 及以上干净）。
- **盆内联测**：press N=3×12 GiB 入盆后，**单连 2920 探针 51.3 s 爬行且 mism=944,492，
  delta = +65,536** ⇒ **慢盆的爬行同样携带环别名（数据损坏）**。A4 的探针轮当时只判
  "超时/爬行"、未做内容判据 ⇒ 盆内内容损坏是**本轮新增证据**（A4 结论升级：慢盆不只
  是性能态）。
- 产品口径：任何"对端有效窗 ≈1 MSS × 并发 ≥2"的构型都可能静默损坏内容（环别名），
  这是 0x4C/0x5C 的**产品级数据完整性缺陷**；根治 = 跨度钳位 / 生产限速（A1 线重开）。
- 板收尾：重烧 0x5C（清盆）并核 ID（见 `A13_EVID_20261208/final_reburn.log`）。
