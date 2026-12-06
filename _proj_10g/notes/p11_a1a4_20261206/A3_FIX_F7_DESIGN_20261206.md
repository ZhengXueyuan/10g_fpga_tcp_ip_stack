# A3 修复设计 F7：会话边界帧中止（2026-12-06，设计件；**未实施**）

> 状态：【已证·板级+内容算术】机理；【未实施】修复；【未测】板级闭合。
> 本件为开发组设计记录；判据层裁定权在判据所有者。

## 0. 一句话

A3 的坏首段 = **旧会话尚未被帧器消费的载荷字（滞留在 app→DP CDC TX FIFO，
DEPTH_AXIS=256 ≈ 2 KiB）在新会话 ADD 之后被帧器接收**：帧首字接收拍锁存
`f_seq <= rb_snd_nxt`（已是新 ISS+1）⇒ 旧 LFSR 内容以新连接 seq 上线，
app 的 SEED 首帧被挤到 +1461，整条流相位滑移。修复 = **在新会话开始前把
该槽的"旧帧"整帧丢弃（消费到 tlast 不写）**，且必须在**帧首字被接收之前**生效。

## 1. 证据（详见 A3_FINDINGS §2c/§2e）

- 陈旧块 = app 旧相位续帧：pattern 偏移全部 1460 对齐，随 maxbytes 移动
  （50 MB → 50,000,620/50,002,080/50,003,540；49 MB → 49,001,980/49,003,440）。
- 陈旧前缀长度 1460–2044 B ≈ CDC FIFO 的积压量（256 字 = 2048 B）。
- app 清白：ΔW52=2×conns、ΔW73=conns、sw_req=up_pend=0。
- 坏连 SEED 首帧延迟 ≈22 µs = cfg_up 清 `ack_seen` 后等对端握手 ACK
  （`wrapper_p4.v:3086-3091`）。
- 窗口 = [ADD 的 snd_nxt 写（field 1）, cfg_up（field 6 授权）]；
  `state=ESTAB`（field 5）已令 `st_ok=1`，旧 `ack_seen=1` 令数据启动门开。

## 2. 缓冲归属（决定修复点）

| 缓冲 | 深度 | 跨 DEL 残留? | 说明 |
|---|---|---|---|
| app 呈交口 pw_valid | 1 字 | 换流拍被 `sw_apply` 撤（`pw_valid<=0`） | 不是来源 |
| `axis_pipe`（app↔CDC） | 1 深 | 可残留 1 字 | 太小，不足 1460 B |
| **app_multi8_cdc `u_tx`** | **256 深 ≈ 2 KiB** | **会**（无 flush 接口） | **主来源** |
| tcp_tx_frame RX bank/FIFO | 2 bank | 会（f_seq 已锁旧值） | 旧 seq ⇒ 对端丢弃，无内容风险 |

⇒ 主修复点 = **帧器侧在会话边界丢弃"旧帧"**（CDC FIFO 共享 8 槽，
禁止整体 flush；必须按 tid 过滤到 tlast）。

## 3. 触发信号选择

| 候选 | 时机 | 问题 |
|---|---|---|
| ev_down（DEL state=0 授权拍） | 早 | 半关闭场景可能误丢合法在飞数据；且 DEL 与 ADD 顺序/配对需证明 |
| ADD 的 `snd_nxt` 写拍（field 1） | **窗口开启点（最早）** | 需要新信号（slow_cfg_adp 当前只在 S_CAM/收尾有输出） |
| `state=ESTAB` 写拍（field 5） | 窗口内，仍早于帧首接收？ | 实测坏帧首字在 SYN-ACK 同刻被接收，此时 ESTAB 可能已写 ⇒ 需逐拍核 |
| cfg_up（field 6 授权 = 现成脉冲） | 晚 | 实测该实例的坏帧可能已完成接收/上线 ⇒ **太晚**（F6/F7-naive 的坑） |

**结论**：触发必须来自 **ADD 记录的开始**（slow_cfg_adp 的 S_CAM 拍 + is_add），
新增一对输出 `o_cfg_new/o_cfg_new_slot`（1 拍脉冲）到 tcp_tx_frame；沿用现有
`cfg_up` 做其他清位不变。

## 4. 修复动作（tcp_tx_frame）

新增输入 `cfg_new/cfg_new_id`（ADD 记录 S_CAM 拍）。在该拍：

1. **臂值**：`abort_arm <= 1'b1; abort_slot <= cfg_new_id;`（1 位 + 4 位寄存器）。
2. **立即丢弃路径**（两种在手形态）：
   - `RX_IDLE && recv_first && s_axis_tvalid && (s_axis_tid==abort_slot)`
     ⇒ `drain_r<=1`（复用 DRAIN：消费到 tlast、不写 FIFO/ring/seq）；
   - `RX_IDLE && !recv_first && (f_conn[rx_bank]==abort_slot)`
     ⇒ `drain_r<=1` **且** `rx_state<=RX_FLUSH`（冲掉已写前缀）；
   - `RX_FLUSH` 的退出条件改为 `fifo_empty_rx && !drain_r`（等 tlast 消费完再回 IDLE）。
3. **多帧积压**：drain 在**第一个 tlast** 停止。若 CDC FIFO 里有多整帧旧数据
   （>2 帧），首帧之后仍会残留。⇒ 追加判据：drain 结束后若 `s_axis_tvalid` 且
   `s_axis_tid==abort_slot` 且该字是**新帧首字**，无法区分新旧 ⇒ **限制**：
   在 `abort_arm` 有效期内，对 `abort_slot` 的帧首字**再 drain 一帧**，直到
   观察到一次"帧首+0 载荷 opener"（`tkeep==0 && !tlast`）为止 —— ⚠️ **此判据
   需 xsim 验证**（app 的每次换流首帧必为 0 载荷 opener，`sw_apply` 置 `op_pend`）。
4. **解除**：`abort_arm` 在 (a) 观察到 abort_slot 的 0 载荷 opener 之后，
   或 (b) 超时 N 拍（建议 8192 ≈ 52 µs，覆盖 CDC FIFO 排空）后清 0。

## 5. 预注册验证

1. **单元 xsim**（新 TB `tb_a3_cfgnew`）：模拟 [旧帧 2 帧在排队] + `cfg_new` 脉冲
   + 新会话首帧（0 载荷 opener + SEED 载荷）⇒ 断言：旧帧 0 字节注入 ring/TX；
   新帧从新 `snd_nxt` 起、内容 = 注入的 SEED 流；`drain` 不吞新帧。
   负对照：`cfg_new` 摘除 ⇒ 旧帧上线（复现）。
2. **全链门**：`p7b_chain`/`p5_wrapper`/`txdrop50` 全绿（cfg_new 默认 0 时逐位等价）。
3. **构建**：BID 0x59（或 0x5A，取决于是否与 A2-L1 同批）；门槛同 0x58
   （WNS>0 / 0/0/0 / P11_STA_TCB_MIN ≥0.049）。
4. **板级**：`a3verdict.py` 串行 6 连 ×3 ⇒ PASS；负对照 = 0x4C pcap（FAIL）。
5. **回归**：soak（8 连 ×12 GiB mism=0）、bad_dump、上行 300 轮、A2 检查。

## 6. 风险与未决

- **半关闭误丢**：若 DEL 代表对端半关闭而 app 仍可发，F7 丢弃旧帧会丢合法数据。
  缓解：触发用 ADD（新连接）而非 DEL ⇒ 新连接开始时旧会话数据已注定不可达。
- **多帧积压的终止判据**（§4.3）需 xsim 定；若不好判，备选 = 在 CDC FIFO 条目
  加 1 位会话 epoch（宽度 77→78），帧器丢弃 epoch≠当前槽 epoch 的字直到 tlast
  （更结构化，但要改 CDC 两侧与带宽）。
- `TCP_TX_OVL` 与默认两体都存在 cfg_up 块；本修只针对 OVL 体的 RX 引擎
  （默认体无 ping-pong，但同族风险需单独评估）。
- 0x4C 的 `WIN_CAP_5=0x8000` 与 R6'/0x58 的 `0xF000` 不同；A3 配方 rcvbuf=2920
  远低于两者 ⇒ 对 A3 判定无影响，但报告须登记。

## 7. 对抗审查增补（2026-12-06 12:15，独立 agent；已并入本文口径）

1. **`s_axis_tready` 门序订正**（本文 §1/§2 的旧表述写反）：
   - `recv_first==1`（**帧首/opener**）走第二子句：受 `!ack_pend_r && !svc && !ring_eval &&
     !scan_now && !rx_flush && wnd_open && !tx_blk_sid`（含 `st_ok=ESTAB && acks_ok`）门控；
   - `recv_first==0`（帧内载荷字）走第一子句，近无条件。
   ⇒ 因果 = 窗口内 `st_ok=1`（ESTAB 已写）+ `acks_ok=1`（旧会话的 `ack_seen` 未清）
   让 **opener 被收下并锁 `f_seq=ISS+1`**，随后载荷字（近无条件）整帧涌入。
   锚点 = `rtl/tcp_tx_frame.v:741-745` / `:802-810` / `:1518-1545`。
2. **触发必须早于窗口起点**：窗口起点 = ADD 的 `snd_nxt` 写（field 1），cfg_up 在其后
   ≥1 个授权（可差数十~数百拍）⇒ **F7 触发用 ADD 记录 S_CAM 拍的新脉冲
   `cfg_new/cfg_new_id`**（slow_cfg_adp 新增输出，早于全部字段写）。
   已交棒 `RX_FIN/bank_rdy` 的帧：其 opener 在 ADD 之前被收下 ⇒ `f_seq` 是**旧 snd_nxt**
   ⇒ 对端新连接丢弃（无害）⇒ 不需要作废 bank。**只有 opener 在 cfg_new 之后被收下的帧
   有危险**，而 cfg_new 臂的 drain 恰好覆盖它。
3. **port 范围**：`DRAIN_EN` 仅 port0=1（`wrapper_p4.v:3129`；port1=0 于 `:3635`）⇒
   F7 v1 **只承诺 port0（.2 产品口）**；port1 同族若要做需先开 DRAIN_EN 并单独验证。
4. **两体同改**：OVL 体（RX_IDLE/RX_RING/RX_FIN/RX_FLUSH + bank_rdy）与默认体
   （S_IDLE/S_RECV/flush_pend）须各自给出等价证明 + xsim 两臂
   （cfg_new 落在 RX_FIN 后 / TX 已启动后）。
5. **判定工具加固（前置条件）**：`a3verdict.py` 在 F7 验收前必须修：
   (i) `sessions == conns` 硬断言（缺 SYN-ACK ⇒ 会话合并要报错而不是假绿）；
   (ii) 同一会话在 seq=ISS+1 的**所有**段全部检查（不只取最长）；
   (iii) 主判据 = `SINK_SUM bad_conns==0`，pcap 判读为副证；
   (iv) 按"每次运行"分组解析 SINK_SUM（本轮一跑一日志，暂不触发）。
6. **负对照升级**：F7 的归因 A/B = 同一 RTL 树 + 一个 ifdef（F7 开/关）⇒
   0x4C（旧机制）只作症状负控，不承担 F7 归因。
7. **未证前提（必须用 ILA/快照字回答）**：旧 ev_down 与 ADD 的 `snd_nxt` 写/ESTAB 的
   **到达拍相对时序**。建议新增快照字：`{cfg_new_slot, rb_state, acks_ok, start_data,
   drain_r, f_seq==ISS+1}` 的粘滞组合（1 字足够定性一次命中）。
