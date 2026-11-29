# 残余零字节停顿：根因定案 + FIELD-HOLD 修复（2026-11-29）

> 状态词：本文所有"已证"均注明证据类型（源码 / 单元仿真 / 板级）。板级读数在 §6，随 0x44 构建/烧板回填。
> 前序档案：`DIAG_0X42_0X43_20261128.md`（0x42 轮）、`STALL_INVESTIGATION.md` §6.8（0x3F/0x40 轮）。

## 1. 现象（承接）

- 8 连接并发（`.2`/port0/app_multi8）**每轮恰有一条连接零字节**（`status=2 got=0 wall=2.002`）：
  0x40 基线 4/2368、0x41 11/4800、0x3F 2/320、0x43 DIAG 轮 4 轮里 2 次（R107/R135 缺 slot6、R42/R120 缺 slot4）。
- 停滞轮签名【已证·板级·0x42/0x43】**4/4 轮**：
  - 活 TCB 阵列峰值 **7/8**（缺一个槽 ESTAB）；该槽本轮 **`add_run=0`**（无 state=1 写）；
  - 卡死的 app 实例号 **== 缺槽号**；W97 CDC 健康字干净（事件 FIFO 无丢弃、DP 锁定）；
  - 停滞连接对端**全程静默**（无 FIN/RST）；HLS 侧 `T_SYN_RCVD` 静默释放 ⇒ 无 DEL 事件。
- **无 `add_run=2`** ⇒ 排除"双 ADD 碰撞/槽复用"（0x42 轮的候选）。

## 2. 根因【已证·源码 + 单元仿真】

`rtl/slow_cfg_adp.v` 的 ADD 字段序列（7 字段：0 rcv_nxt … 5 state … 6 wscale）用
`tcb_idx` 驱动**呈现寄存器** `upd_sel/upd_val`，而 TCB 写口由 tx/rx/cfg/fc 四路仲裁，
`cfg_gnt` 可能为 0。**旧实现每拍无条件** `upd_sel <= tcb_idx; upd_val <= tcb_val_c;`：

- 当 `tcb_idx==6` 那拍呈现的是 **state（sel=5，val=1）**；
- 若该拍 `cfg_gnt=0`（TCB 写口被 tx/rx 占用），下一拍呈现值**滑到 sel=6（wscale）**；
- FSM 看到 `tcb_idx==6` 直接进 `S_TCB_LAST` 再写一次 wscale ⇒ **state=1 被静默跳过**，
  而 `ev_up` 照常发出（ev_up 由 wscale 落地拍触发）。

后果链：CAM 记录已写、`ev_up` 已发 ⇒ app 侧建会话、HLS 认为建连完成；
但**快路径该槽永远不是 ESTAB**（`c_state != ESTAB`）⇒ `tx_ready_calc` 恒 0
⇒ 该连接零字节；对端收 SYN-ACK 后只等数据，不发 FIN/RST ⇒ 无 `ev_down` ⇒
app 实例永久 `frm_wait`。并发触发面与 tx/rx 活跃度吻合（8 连同时传输时仲裁最忙）。

**单元门**（新）：`tb/tb_cfg_field_hold.v` + `sim/cfg_hold/run_tb_cfg_field_hold.bat`
（`call` + CRLF；探针见下）。

## 3. 修复（rtl/slow_cfg_adp.v，2 处，+14/−2）

1. `S_CAM`：预置首字段呈现 `upd_sel<=3'd0; upd_val<=w6;`
   —— 否则若进入 `S_TCB` 首拍就遇到 `cfg_gnt=0`，呈现寄存器会保持**上一条记录**的
   `sel=6`，授权回来后写错字段（同一缺陷的第二种触发面）。
2. `S_TCB` ADD 支：`upd_sel<=tcb_idx; upd_val<=tcb_val_c;` 移入 `if (cfg_gnt)` 内
   —— 呈现只在授权落地拍推进；`cfg_gnt=0` 时保持，state 不会滑走。

无背压时字段序列不变（0..6 各一次，实测见 §4 Case A）。

## 4. 单元门差分三件套【已证·xsim】

`tb_cfg_field_hold`：Case A 无背压（序列/值/ev_up）；Case B 在呈现 state 前一字段
（sel=4）起 `cfg_gnt` 停 3 拍（覆盖 state 呈现拍）；比对 7 个字段落值 + `ev_up` 次数。

| 臂 | RTL | Case A | Case B | TB |
|---|---|---|---|---|
| 预修复 | `git show HEAD:rtl/slow_cfg_adp.v`（`pre/slow_cfg_adp_prefix.v`） | `wr_cnt=1/1/1/1/1/1/1/0` evup=1 | `wr_cnt=1/1/1/1/1/0/2/0`、fld5=`DEADBEEF`、evup=2 | **FAIL（按预期）** |
| 修复后 | 工作树 | 逐字相同 | `wr_cnt=1/1/1/1/1/1/1/0`、fld5=1、evup=2 | **PASS** |

修复后 Case B 关键窗口（TR 迹）：
```
t=884000 sel=4 val=0000ffff gnt=1
t=892000 sel=5 val=00000001 gnt=0   <- state 呈现, 无授权
t=900000 sel=5 val=00000001 gnt=0   <- 保持
t=908000 sel=5 val=00000001 gnt=0   <- 保持
t=916000 sel=5 val=00000001 gnt=1   <- 授权回来, state=1 落地
t=924000 sel=6 val=00000000 gnt=1   <- wscale 落地
```
预修复同窗口：`sel=5 gnt=0` 后下一拍照样推进到 `sel=6 gnt=0` ⇒ state 丢失。

## 5. 回归与门修复（本轮附带）

- **P4 矩阵 #1（41 门，绑定 slow_cfg_adp 修复）**：37 绿 / 4 红 + DRIFT。
  4 红 = `p5_wrapper` / `p7b_chain` / `g6_p11_dual` / `biz_win`；DRIFT = `swc` 门把
  变异件（`m6_v1_eq.v` / `m6b_closing_drop.v` / `m7_guard_swpend.v`）再生成写回（陈旧件
  更新，非逻辑漂移）。
- **门修复 ①（wrapper_p4.v，编译面，P11_DUAL 网表逐位不变）**：
  - `slot_dead` 块裸引用 `ho_*_p1` / `scfg2_ev_*`（只在 `ifdef P11_DUAL` 的 port1 段声明）
    ⇒ 非 C4 构建 xvlog `10-2989` 未声明 ⇒ 自 R1 老化提交 `8ffeae34` 起
    `p5_wrapper` / `p7b_chain` / `g6_p11_dual` **整门编译失败**，且 `p11_negctl_cfg`
    的 11 个负控里 **6 个**（全部非 P11_DUAL 组合）被"错误原因提前失败"废掉。修 = 加守卫。
  - `cfg_add_hit/cfg_add_slot` 只在 `ifdef P11_DUAL` 分支声明、`else` 分支照样赋值
    ⇒ 非 C4 构建成隐式 1 位网（`cfg_add_slot[3]` 索引 `10-3186`）。修 = 声明移入 else 分支。
  - **实测**：5 门复跑全 `EXIT=0`。
- **门修复 ②（check_window.py 判据 6）**：0x42 起 DIAG_SLOT 映射把 W54..W75 的槽写成
  `ifdef/else` 两支，旧判据数**文本行数**（generate 12 + 显式 54 = 66 ≠ 54）⇒ biz_win 恒红。
  修 = 按**去重槽号覆盖**判（12..53 全覆盖；缺槽仍红；跨支重复为互斥编译、合法）。
- **P4 矩阵 #2（41 门，绑定最终树）**：结果回填于 §7。

## 6. 构建与板级（0x44）

- 构建：`P11_CFG=c4 P11_APP8=1 P11_APP8_OCC=0 P11_APP8_CDC=1 P11_HLS_VARIANT=p11fix_fin_r1
  P11_INIT_LIVE=1 P11_DIAG_TX=1 P11_DIAG_SLOT=1`，BID **0x44**（DIAG_PORT 映射：
  W55/56=u_tcb state、W57/58=u_tcb2 state、W59/60=两 cfg adp add/del、W73=demux、W74=inst、W75=st1/init）。
- ⛔ **试 #1（`Performance_Auto_1`）= TIMING_FAIL【已证·构建】**：WNS **−0.478** / WHS +0.010 /
  setup 失败 **6444**（DP 域 `g_hw.clk_out0`，总端点 239,855）；最差族
  `u_tcp_tx2/u_fifo_b/rptr_reg[1]_replica/C → u_tcb2/wscale_r_reg[9][0]/CE`（0x30 轮的
  C4 双快路径同域族；0x31 曾用 `Performance_Explore` 把**同一族** −0.418 → +0.031）。
  拥塞级 5（与 0x43 同）、rip-up 9 轮（0x43 = 7 轮）。位流被重命名 `.TIMING_FAIL`
  （sha256 `f9d08bc4…`），**禁烧**；取证 = `build_fail_0x44_auto1/`（stdout + routed 报告 + 失效位流）。
- ⛔ **试 #2（`Performance_Explore`，RTL/宏/BID 全同）= TIMING_FAIL【已证·构建】**：
  WNS **−1.031** / WHS +0.003 / DP 失败 **13,068** 端点；最差族
  `u_tcp_tx2/u_ackq/wptr_reg[1] → u_tcb2/wscale_r_reg[1][1]/CE`（与试 #1 **同族**）。
  ⇒ 两个策略都死在同一族；**"换策略"这条杠杆不成立**（与 0x31 的先例不同输入）。
  位流 `.TIMING_FAIL` **禁烧**；⚠️ 该失效位流本体**未保留**（构建目录被 0x45 构建的
  `create_project -force` 清空）—— 报告全档 = `p7b_build_archive/20261129_044734/`
  （routed timing/util/drc/dcp + stdout + SHA256SUMS）。
- **根因假设（【推断】，用于选下一构建）**：0x44 相对 0x43 的 RTL 增量里，唯一**新增
  对 `u_tcb2` 的组合读** = W57/58（u_tcb2 全槽 state 阵列）。它给 u_tcb2 的 16×4 位
  状态寄存器加了新的高扇出负载 ⇒ 布局把 u_tcb2 拉离 u_tcp_tx2 ⇒ 本就贴边的
  `u_tcp_tx2 → u_tcb2/wscale CE` 族（0x30/0x31 的既知贴边族）跨线。
- **改用 0x45（LEAN DIAG，BID 0x45）= 构建中**（`run_build_0x45.bat`，2026-11-29 04:49 起，
  `Performance_Auto_1` = 0x43 通过档）：
  - 映射回到 0x43 布局（u_tcb(port0) 状态阵列 W57/58、掩码 W54、stickies W59、inst W60、
    心跳 W72、act_id W73、init W74、st1 W75），**删掉 u_tcb2/adp1/demux 三个新读数**；
  - **W56 := {adp0 add[15:0], adp0 del[15:0]}**（替换已证伪的 add_run）—— 这是本专题
    唯一新增的机制仪器：每轮 `Δadd==8 ∧ Δdel==8` 即"每条连接的 ADD 记录都落地"。
  - 板级主判据（600 轮零字节统计）不依赖 0x44 的全量映射；W55 = {fin,rst}_sent 掩码保留。
- ⭐⭐ **L4（生产映射 + 修复，BID 0x46）= 构建 PASS【已证·构建】**：**WNS +0.046 /
  WHS +0.010 / 三类端点 0/0/0**（DP 域 239,816 端点 0 失败）；位流
  `4a946de07b5d4be840eeb6aae6349426e56f5b82c1f2ef5468eeac23e870aaaf`（15,431,261 B）；
  归档 `bits/wrapper_p4_0x46.bit` + `bits/SHA256_0x46.txt`；`P11_DIAG_SLOT=0`（生产映射）。
- ⭐⭐ **0x46 板级（2026-11-29 13:00 起）【已证·板级】**：
  - **烧板身份**：BID `0x46` / magic `0x50360001` / marker `0xdeadbeef` /
    UNIMPL `0x1B8`=SLVERR / **NFF=0**（98 字）/ 2 BAR / LnkSta x4 / 两 carrier=1 /
    `0x08=0`；QSPI 零写入。
  - **主判据（`sx_multi_loop_p1.sh 600 8`，600 轮 × 8 连 = 4800 连接）**：
    **stall=0 / zero=0 / 600 轮全部 8/8**（`rounds_with_events=0`）。
    历史对照（同台架同构型）：0x41 600 轮 **11** 次停顿（`DIAG_0X42_0X43` §1）、
    0x40 600 轮 **11** 次（`sx40b_loop_20261128_195848`）、0x3F 320 连接 2 次。
  - **副产品（区分于主判据，如实登记）**：同一 4800 连接里 **2 条 `mism>0` 且
    `first=0`**（R500/R524 的 id=6；相位错、非数据损坏——与 #93 同型）。
    **这是既存现象且显著改善**：0x40 同构型 600 轮 = **16 条 mism>0 + 11 次 stall**；
    0x40b 300 轮 = 10 条 + 4 次。⇒ 本修复不引入该现象，且其频率降 8×；**未收口**，
    按新条目登记（候选 = app LFSR 跨会话 resume 相位）。
  - **ARM 套件（`r1_board_accept_0x46.sh 6.0`）全 PASS**：ARM A `dW6=8/dW7=8`
    （老化后 8 个新 SYN 全回 SYN-ACK）；ARM B 活连接空闲 6 s 后仍收 65,536 B；
    ARM B2 8 连同步空闲 6 s **8/8 恢复**；ARM T 首次成功 **2.24 s**（设计 ~3.44 s）；
    ARM C 跨端口 **12/12 + 6/6**。
  - **c→d ×3 与 soak（8×12 GB）**：见下（回填）。
  - **第二次 600 轮（可重复性）**：`sx_multi_loop_p1.sh 600 8` → **4800 连接 /
    0 停滞 / 0 零字节 / 5 条相位错（全 first=0）**。⇒ **两次合计 9600 连接 0 停滞**
    （修复前同台架 4800 连接 ~4–11 次停顿）。
  - **c→d ×3（不同 TAG c1/c2/c3）= 48/48 OK、0 status=2、0 mism**
    （`/tmp/f2_0x46_cd3.log` + 对端 `c?_c_*.txt`/`c?_d_*.txt` 各 24 文件）。
  - **Soak（8 连 × 12 GB，96 GB）×2 = 0 停滞 / agg 9.37–9.38 Gbps**：
    第 1 跑 7/8 `mism=0`，id=7 在 ~12.49 GB 处 **164 B** 失配；第 2 跑 7/8 `mism=0`，
    id=1 在 ~11.15 GB 处 **163 B** 失配 ⇒ **百字节级尾部失配可重复（2/2 跑，每跑 1/8 条）**，
    位置不同（11.15 / 12.49 GB）。【已登记·未定位】；0x40 历史 soak 是一次单跑 mism=0
    （n=1，不能判"新回归"）；候选 = 深流数据面稀有事件或 lane8 校验器边界，
    判别需 0x46 上重复 soak / 0x40 同构型对照二选一（未做）。
  - **相位错专项（既存现象，未收口）**：两次 600 轮共 7/9600（first=0，整条流相位错）；
    0x40 基线 = 16/4800 + 11 次 stall；0x40b 300 轮 = 10/2400 + 4 次。
    ⇒ 频率显著低于 0x40（约 1/7–1/5），且**与修复无因果关系候选**（修复只碰 ADD 记录
    落地；相位错是 app LFSR 跨会话/换流 resume 的起始相位问题，§A7/§0-94 家族）。
- ⭐⭐ **0x48（DIAG_LEAN + 综合策略维度）= 第二个通过位流，提供机制级证据【已证·构建+板级】**：
  - 输入 = 0x45 RTL（lean DIAG：W56 = adp0 add/del）+ **synth `Flow_PerfOptimized_high`** +
    impl `Performance_Auto_1`，BID 0x48；构建 **WNS +0.108 / WHS +0.010 / 端点 0/0/0**；
    位流 sha256 `4b94eaf7f53eff4acbc2f2f7c081c79793eda23453ecb26fb8480f440b02b77b`。
    （⇒ **综合策略是有效的新杠杆**：同一 RTL 在 impl 策略全红之后，换 synth 策略即过门。）
  - 板级（BID 0x48 / NFF=0 / carriers 1；`sx_multi_loop3.sh 300 8`）：**300 轮 / 2400 连接
    0 停滞 / 0 零字节 / 0 失配**；**`dAdd0=8` 在 300/300 轮精确成立**（每条连接的 cfg
    ADD 记录都落地）；**每轮末 `live0=0`/`emask=0`**（全部槽释放）；`dScan` 心跳 ~120k/轮；
    `dDel0 = dEv − 8`（与 `dbg_ev_cnt = ev_up + ev_down` 的口径逐轮自洽）。
  - ⚠️ 一张诊断读数的异常：`st1=0x255`（W75 高半，粘滞 state=1 槽位 = {0,2,4,6,8}）——
    与 0x43 期的 `0x00ff` 不同；**不影响本判据**（dAdd/live/行为三面已闭合），按
    "诊断仪器口径待查"登记（候选 = 本构建的 sticky 采样与 0x43 的采样点差异 / cid 分配）。
  - 烧完 0x48 后**已烧回产品 0x46**（BID 0x46 / NFF=0 / carriers 1/1）——板现态 = **0x46**。
- ⛔ **0x45 试 #1（`Performance_Auto_1`，= 0x43 的通过档）= TIMING_FAIL【已证·构建】**：
  WNS **−0.498** / WHS +0.010 / DP 失败 **8438** 端点；最差族
  `u_tcp_tx/u_fifo_b/rptr_reg[3] → u_tcb/snd_nxt_r_reg[2][10]/CE`（21 级 / route 4.43 ns）
  ⇒ 与 0x44 两跑**同族**（tx→TCB 写 CE）。取证 = `build_fail_0x45_auto1/`（失效位流 sha `db4f85e8…`）。
- ⭐ **时序"抽签"证据（同族跨构建）**：0x40 **−0.395 FAIL** → 0x41 **+0.010 OK**（RTL 只差
  INIT_LIVE）→ 0x42 +0.015 → 0x43 +0.045 → 0x44/−0.478、−1.031 → 0x45/−0.498。
  ⇒ 该族（tx→TCB 写口 CE）的余量 ~0，**±0.5 ns 的构建间摆动是常态**（0x31 亦有
  −0.418 → +0.031 的换策略记录）。**不能据此把本刀判成"修复引起回归"**；也**不能**
  用单次 FAIL 判定 RTL。
- **策略阶梯 + 并行 lane（用户 2026-11-29 指示"多路并行、有效即采纳"；同输入⇒位级复现
  ⇒ 每条 lane 必须是不同输入）**。0x45 RTL 的已测档（全部 TIMING_FAIL）：
  | 档 | 输入 | WNS | 备注 |
  |---|---|---|---|
  | #1 | Performance_Auto_1（主线） | **−0.498** | 0x43 的通过档也不灵 |
  | #2 | Congestion_SpreadLogic_low（主线） | **−0.209** | 六档最好；9 轮 rip-up |
  | #3 | Performance_ExtraTimingOpt（主线） | **−0.202** | 与 #2 并列最好 |
  | #4 | Performance_NetDelay_high（并行 L1/主线） | **−0.295** | |
  | #5 | Congestion_SpreadLogic_high（并行 L2/`_builds/b45_slh`） | **−0.469** | |
  | #6 | Performance_ExplorePostRoutePhysOpt（并行 L3/`_builds/b45_prpo`） | **−0.510** | |
  | #L4 | **生产映射（无 P11_DIAG_SLOT）+ Auto_1，BID 0x46**（`_builds/b45_prod`） | 运行中 | 另一条 RTL 路线（0x41 生产档 +0.010） |
  | #L5 | **对照：修复回退（HEAD slow_cfg_adp）+ lean 映射 + Auto_1，BID 0x47**（`_builds/b45_ctrl`） | 运行中 | 判"修复是否触发"（非产品） |
  | #L6 | **综合策略维度：0x45 RTL + synth `Flow_PerfOptimized_high` + impl Auto_1，BID 0x48**（`_builds/b45_syn1`） | 运行中 | 改变**网表**本身（另一会话只试过 impl 策略） |
- 📚 **另一会话在 0x40 上的 16 次失败构建（`build_fail_0x40_a…r`）已被本轮复核**：覆盖
  SpreadLogic low/medium/high、NetDelay high/low、Explore、ExtraTimingOpt、ExploreWithRemap、
  RefinePlacement、WLBlockPlacement、ExplorePostRoutePhysOpt、Flow_RunPostRoutePhysOpt
  —— **唯一通过过的策略是 `Performance_Auto_1`**（0x40-refine +0.021 / 0x41 +0.010 /
  0x42 +0.015 / 0x43 +0.045）。⇒ "换 impl 策略"这一维已基本穷尽（本刀 7 档全红；
  最好 −0.202），下一步主力 = **RTL 变体（L4/L5）+ 综合策略（L6）**。
- ⚠️ **六档全红（最好 −0.202）** ⇒ 该输入（fix + lean 映射）确实比 0x43 难收敛；#L5 对照与
  #L4 生产映射两条 RTL lane 是下一步判决点。
- **并列结论（2026-11-29 13:25）**：#L4（生产映射 + Auto_1）**PASS +0.046**（产品 0x46）；
  #L6（lean DIAG + synth `Flow_PerfOptimized_high` + Auto_1）**PASS +0.108**（0x48，机制级取证）；
  #L5 对照（修复回退 + lean 映射 + Auto_1）**= TIMING_FAIL −0.154**（2026-11-29 14:02；
  已核 `rtl/slow_cfg_adp.v` 0 处 FIELD-HOLD 标记 ⇒ 修复确实不在场；失效位流 sha `653fd8ca…`）。
  ⇒ **修复不是时序失败的充分原因**（无修复的同一 DIAG_LEAN 输入在 Auto_1 下也 −0.154），
  修复使其再差 ~0.34 ns；**两条通过路线都是"换输入"（生产映射 / 综合策略），不是"等运气"**。
  **#L7（synth `Flow_AlternateRoutability`）已备未启动** —— 0x48 已证明综合策略杠杆有效，L7 价值降为"第二样本"。
  ⇒ **两个 PASS 分属两条不同维度（RTL 映射 / 综合策略），互证修复可收敛**。
- 烧板：`burn_0x44_board.sh`（QSPI 零写入；1 MHz；sha/BID/身份门/NFF=0/两 carrier）。
- 零字节统计（`sx_multi_loop3.sh 600 8`，每轮 8 连 × 16 MB）：**回填** `rounds_with_events`。
  判据：`stall=0 ∧ zero=0`；副判据：每轮 `dAdd0=8 ∧ dDel0=8`（ADD 记录逐条落地）。
- 机制读数（`stall_probe11.sh`，轮内 20 点采样）：**回填** `maxlive0` 是否恒 8。
- ARM A/B/B2/T/C（`r1_board_accept_0x44.sh`）：**回填**。

## 7. 矩阵 #2 结果【已证·构建级】

- `sim/p4sim/matrix_p4dfix.log`（2026-11-29 00:23:49 起，work `work_20261129_002349`）：
  **41/41 门 EXIT=0 / `gates failed: 0`**；
  **`VERDICT: FROZEN`** —— 403 文件逐字节一致，
  `DIGEST_ALL(content)=37f92d9c663c4b8a727cd86eb7134c9e34dd27ead0c4c43d7d0a4b754e3f2a40`，
  `DIGEST_COMPILE=89425e05…61bbb`（258 文件），GIT_HEAD `1e52e65a`（+工作树改动，见指纹件
  `P4_MATRIX_FINGERPRINT_20261129_002349_{before,after}.txt` 的 MODIFIED 清单）。
- 前一跑（23:42）的 4 红 + DRIFT 已按 §5 逐条修复/解释；本跑无 DRIFT。
  （DRIFT 成因存档：`swc` 门 `mk_mut_swc.py` 会把 3 个变异件按当前 `app_pattern.v`
  再生成并**写回工作区**；陈旧件在跑动中被更新 ⇒ before/after 指纹不同。再跑即稳定。）
- ⚠️ 人为登记：矩阵指纹只覆盖 258 个编译件 + 157 个额外件；本次改动的 `tb/tb_cfg_field_hold.v`
  与 `sim/cfg_hold/*` 属**新增件**，不在常驻矩阵的清单里（同 §0-50 的"指纹宇宙缺口"家族）；
  它们的常驻化待下次门维护（本条为登记，不是已收口）。
