
### 2026-12-06 20:10 追加（审查轮 + F7 v1 否决 + v2 设计 + 0x5B）

- **两组独立审查**：kimi-tl 正式审查已提交（commit `3d28f4d5` →
  `REVIEW_KIMI_HANDOFF_20261206.md`，2 高/3 中/3 低，6 问全答）；开发组另派只读 agent
  独立复算（图案偏移、SDMP、W 字映射全部命中）。两组**汇合判定 F7 v1 不可上板**：
  ①多帧积压（CDC FIFO 2048 B > 一帧 1460 B；实测坏前缀 2044=1460+584）——drain 只丢第一帧；
  ②`ab_hit_mid` 同拍 tlast 使 `drain_r` 卡死（无 tlast 可清 → 吞下一帧）。
- **F7 v2 设计已落盘** = `A3_FIX_F7_V2_DESIGN_20261206.md`（每槽会话 epoch：app 侧 ev_up
  翻转、DP 侧 cfg_up 翻转，帧器按字丢弃 epoch 不匹配字 + cfg_up 对进行中帧 RX_FLUSH；
  结构性消除多帧/多槽/tlast 边界；EPOCH_EN 默认 0 保零回归）。**未实施**。
- **0x5B（MAX_FANOUT）= 实验无效**：`set_property MAX_FANOUT` 是综合属性、impl 不 honor
  ⇒ 网表与 0x59 逐项相同（LUT 145,606/FF 108,807/最差路径同一条/WNS −0.236）。
  合法实现 = `phys_opt_design -force_replication_on_nets`（流程 hook）或 RTL 具名信号属性；
  该杠杆记为**未测**，优先级低于 v2 与结构项。
- **0x58 的 9 ps 更正**：0x4C 最小族 D2=0.049 vs 0x58 最小族 B2=0.040——**跨族**，
  "同族 0.049→0.040"表述作废；0x59 的 TCB 探针根本没跑（TIMING_FAIL 先触发）。
  0x59 前 10 违例 = 3×u_tcb2/rcv_nxt CE + 7×u_retx_pool WE = **两条链**。
- **收尾态**：树=产品 0x4C（BID 0x4C；F7/R6' 仅补丁）；板=0x4C（11:26 烧录，未再烧）；
  四个失败位流（0x58/0x59/0x5A/0x5B）全隔离、从未烧板；0x57 板测 = v1 功能验证（非产品/
  非 A3 配方）。下一轮 = F7 v2 实施 + `tb_a3_epoch` + 构建 0x5C + 板级；若 TCB 族仍拦 ⇒
  先结构项（L2-A/L2-C）。
- 交接件入口 = `HANDOFF_FOR_REVIEW_20261206.md`（含 §9 审查回灌、§9.4 0x5B、§9.5 收尾）。
