# A13-climb：越窗形态判别轮（预注册，2026-12-19，跑前登记）

> 背景：对端 2026-12-19 12:1x 重新在线（`up 0 min`）；重建台架（推送 `/tmp/p7b_snap.sh`、
> `/tmp/p7b_biz` 工具与 `p7b_tcp_sink_multi`（`g++ -O3 -pthread`，63,824 B，
> md5 `4a972aa194b08e50026bc6c580c3c7d8`）、`env_10g_1108.sh` 11-08 拓扑 netns）；
> **重烧 0x5C 成功**（BID 0x5C / NW=98 / UNIMPL=0x1B8 / NFF=0 / 两 carrier=1；
> PCIe 经根端口升级恢复；burn 日志 `burn/BURN_0x5C_20261219_*.txt`）。
>
> 本轮问题（**零构建**，用现役 0x5C 位流）：A13 的"越窗发送"（excess = seq+len −
> (peer_ack+win)，爬行连接 max 115,340–182,500 B，事件现场 100,740 = 69×1460）是
> **怎么涨上去的**？两个源码级候选：
>
> - **候选 A（tcp_rx single `pend_id` 跨槽污染）**：`rtl/tcp_rx.v:103` 自注"三个 pend 同一
>   连接（单连接数据面；多连接需逐字段 pend_id）"。若一帧（conn B）的 `fend` 落在 conn A
>   的 `pend_una` 尚未被 drain 的窗内（fend 间隔 1–2 拍，或 drain 被 `tx_upd_wr` 挡 ≥4 拍），
>   `pend_id` 被覆盖成 B → A 的 ack 被写进 B 的 `snd_una`。`ISS = 0x12345678|(cid<<20)`
>   只区分 4 组（cid 0–3 同 ISS、4–7 同 ISS；本轮 A13 8 连的 ISN 实测正是 0x12345679
>   ×4 + 0x12745679 ×4）⇒ 同组兄弟的 ack 落在同一序号空间、值"合法"。
>   **定时分析（2026-12-19 零板）**：drain 无阻塞时 3 拍清完（drn 1→2→3→0）；60B 纯 ACK
>   帧 8 字 / 54B 无填充 7 字 ⇒ fend 间隔 ≥7 拍；`tx_upd_wr` 三源（`upd_wr_data` RX_FIN
>   fin_cnt==0 一拍 / `upd_wr_ctrl` start_ack 一拍 / `upd_wr_rew` 三源各一拍）⇒ 不能连挡
>   ≥4 拍。⇒ **候选 A 在 wire-paced 纯 ACK 流下不可达**（除非有 4+ 拍连续 tx 写——未找到机制）。
>   **特征**：单次**跳变**（snd_una 被一次写成兄弟 ack 值 ⇒ excess 直接跳到
>   兄弟 ack − 本 conn peer_ack，一次跨多 MSS）。
> - **候选 B（tcp_tx_frame/tcb 注册 `win_open` 经共享 `rb_id` 的 1 拍偏斜）**：
>   `tcb.v:162-167` 的 `win_open <= f(snd_nxt_r[win_id]-snd_una_r[win_id], snd_wnd_r[win_id])`
>   而 `win_id = rb_id`（`wrapper:2876`），`rb_id` 在 svc/ring_eval/scan_now/probe/ack_pend
>   旁路与**帧间 / 连接切换**拍会指向别 conn（`tcp_tx_frame.v:277-283` 自注"1 拍陈旧性 …
>   连接切换 (scan/svc/ack 旁路 rb_id) 同效"，但只给了"每次最多多放 1 帧、
>   最坏在飞 = (RING_CAP−1)+plen_max < 64 KiB"的**单次**上界）；**单连接结构性安全**
>   （scan_id 扫到的就是自己）；**N≥2** 时"presented conn 窗关 + 上一拍 rb_id 的 conn
>   窗开"⇒ `start_data` 误开一帧。TB 已实证存在（`tb_tcp_tx_ovl.v:1355-1357` 注：
>   "既存的 `win_open` 1 拍注册偏斜 … 关窗期仍有 conn1 数据上线（实测 +5919 B）"）。
>   **特征**：excess 从 peer_ack 起按 **+1460/MSS 阶梯**逐帧爬升（每次误开 = 1 帧 =
>   1×1460，peer_ack 不变），且 N=2 即触发、1 MSS 窗区触发（= A13 触发轴实测）与
>   单连干净（= A13 实测）全对上。
>
> **判别量** = 爬行连接"新 max excess 事件"的**步长**：+1460（=1 MSS）阶梯 ⇒ B；
> 一次跨 >1 MSS 的跳变 ⇒ A（或 B 的连续多帧，需看是否 1460 的整倍单步）。

## 臂（单臂，零构建）

- 板：0x5C 新鲜烧录（2026-12-19 12:22）；`0x08=0`；两 carrier=1。
- 对端：`nsa` 网口 `enp1s0f1np1` → 板 `.2`；`ip netns exec nsa ping 2/2` + ARP REACHABLE 已核。
- 激励：`p7b_tcp_sink_multi --host 192.168.100.2 --port 8080 --conns 2 --maxbytes 5000000
  --rcvbuf 2920 --seconds 120 --poll-ms 1000 --stall-n 2 --check lane8`（= A13 R2 `A2`
  同构；预注册期望 = 2/2 坏）。
- 抓包：`tcpdump -i enp1s0f1np1 -s 96 -w a.pcap "tcp port 8080"`（头够用：IP total_len +
  TCP seq/ack/win/doff；`-s 96` 控体积）。记 tcpdump 丢包计数（须 0）。
- 分析（对端本地 python3，`/tmp/p7b_biz/a13_climb.py`）：逐 conn 报
  nsegs / max_exc / "新 max excess"事件表（pkt#、seq、plen、ack、win、exc、步长 Δexc、peer_ack 是否前进）。
- 判读（**跑前定**）：
  1. **若在 peer_ack 不前进的区段出现 ≥5 个连续 +1460（=1 MSS）步长的新 max 事件** ⇒ 支持 B。
  2. **若出现一次步长 > 1 MSS（且 >1460 非整倍单步）的新 max 跳变** ⇒ 支持 A（或混合，按事件表逐条读）。
  3. 没有爬行/没有坏连接 ⇒ 本轮无效（记失败，不判）。
- 收尾：pcap 只留分析文本先拉回仓库（600 MB 级 pcap 不拉；留存 = `/home/a/p11_bench/a13climb_<ts>/`，
  在仓库件里记路径与 sha256）。板留 0x5C。

## 边界

- `-s 96` 不能做逐字节载荷核对（A13 的载荷损坏已由 `A4_8X2920_20261208.md` 定案，本轮不重测）。
- excess 用"最近一条对端 ACK 的 (ack, win)"（同 `a13_wndcheck.py` 口径）；本轮只看形态。

## 结果（2026-12-19 12:23–12:26，对端刚开机后；板 = 0x5C 新鲜烧录）

### 1) 2×2920 臂 = 4/4 干净（**未复现** A13；与 Round 2 的 2/2·2/2 坏不一致）

- 4 次（`a13climb_20261219_122327` + `..._122407_r1` + `..._122410_r2` + `..._122413_r3`）：
  `MULTI_SUM conns=2 ... mism=0 wall=0.11–0.21 s agg_Mbps=384–713`，两连均 0.06–0.21 s
  跑完（无爬行）；`a13_climb.py`（修口径后）`max_exc ≤ 2920`（= 正常 1–2 帧越窗）。
- ⇒ 本轮 **N=2 不触发**；A13 Round 2 的"2×2920 2/2 坏"可能是随机/状态相关（未定位）。

### 2) 8×2920 臂 = **复现 A13 爬行**（7/8 坏；1 干净）

- 运行：`a13climb8_20261219_122449`（`--conns 8 --maxbytes 5000000 --rcvbuf 2920
  --seconds 90 --poll-ms 1000 --stall-n 3 --check lane8`；tcpdump `-s 96`，0 dropped）。
  `MULTI_SUM conns=8 ... mism=19244626 wall=52.810 agg_Mbps=6.1`；
  7 连 crawl（mism 221,226–4,680,553，wall 6.1–52.8 s，0.8–6.6 Mbps），1 连干净（33802，0.173 s）。
- **爬行连接的 over-window 形态（`climb.txt_8x2920.txt`，sha256 4bb368bf…）**：
  - 7 连 **每一个 new-max 增量都 = +1460（恰 1 MSS）**：`step_hist: 1460:x99..x130`；
    `max_exc = 143,080…188,340`（= 98…129 × 1460；例 33812：131 个事件，188,340 = 129×1460）。
  - new-max 事件**散布**（相邻事件 pkt 间隔中位 200–550 包，dt≤3 的仅 1–4 次）⇒ 不是
    "一次大跳变"，而是**逐帧漏放**。
  - 事件时 peer 窗口：win=0 占 12–35 次 / win=1460 占 3–26 次（列表 40 条样本内）。
- **逐突发结构（`a13_rounds.py`，conn 33812 pkt 26600–27400）**：
  每 ~20 ms 一轮（对端 window-update：ack+1460、win=1460）板回一个突发；
  突发 = 重放（R，从 snd_una 到 retx_hi 的整段，2→3→4→…→7 帧）+ **新帧 2 帧**（或 1/0）；
  `new=2` 的轮次 ⇒ 下一轮 max_exc +1460（= 1 MSS 窗放行 1 帧 + **多放 1 帧**）。
  例（33812）：pkt 26789–26793 = [ce3d R, d3f1 R, d9a5 R, df59 N, e50d N]，
  前一轮 peer ack=ce3d ⇒ 新帧 df59 已超窗 3 MSS、e50d 超 4 MSS。
- **判读（对照预注册）**：
  - 判据 2（一次 >1 MSS 跳变）**不成立**（无大跳变）；
  - 判据 1（peer_ack 不前进区段 ≥5 个连续 +1460 步）**形态上成立**（+1460 步 99–130 个，
    且很多轮 peer ack 未前移）⇒ **支持机制 B 类（逐帧漏放）而非 A 类（跨槽 snd_una 一次写）**。
  - ⚠️ 诚实边界：+1460 步是"每个新帧贡献 1 MSS"的平凡量化（任何逐帧外发机制都会给出同形
    直方图）；真正的判别数据是 **step 散布 + 逐轮 new=2**（一轮只该放行 1 MSS）。
    机制 B 的"具体哪条旁路"（scan_now 采样 / 连接切换 / 其它）**本轮无内部信号可证** ⇒
    仍为【推断】；需下一轮带仪器或 xsim 复现（本地 monitor TB 稿未跑完）。

### 3) 证据文件（入库）

- `A13_CLIMB_20261219/{sink_8x2920.log, climb.txt_8x2920.txt, tcpdump_8x2920.log}`
- pcap 本体（184.9 MB，`-s 96`）留在对端：
  `/home/a/p11_bench/a13climb8_20261219_122449/a.pcap` sha256 `7df4a64e743411fd6ad19d7326424cb7e2673c2016031c3d57179c54f71f3970`
- 4 次干净 2×2920 的目录留在对端 `a13climb_20261219_*`（sink.log / climb.txt）。
- 新脚本：`a13_climb.py`（new-max 事件/步长）、`a13_climb_run.sh`、`a13_rounds.py`
  （逐突发 new/replay 分类）、`a13_slice.py`/`a13_slice2.py`（逐包切片，带时间戳）。

### 4) 环境（重启恢复记录）

- 对端 12:18 开机（`up 0 min`）；`/tmp` 已清、`/home/a/p11_bench` 留存。
- 重建：推 `/tmp/p7b_snap.sh` + `/tmp/p7b_biz`（a13 工具、头文件、sink 源码）；
  对端 `g++ -O3 -pthread` 重编 `p7b_tcp_sink_multi`（63,824 B，md5 `4a972aa194b08e50026bc6c580c3c7d8`）；
  `env_10g_1108.sh` 重建 netns（nsa=`.2`）；烧录前 carrier=0（板未配置，正常）。
- `burn_0x5C_board.sh`：BURN_OK（HIGH+DONE 新鲜），设备级 rescan 失败 ⇒ **根端口升级**
  成功（2 BARs，`/dev/xdma0_user`）；身份门 ID_OK（`0x00=0x50360001 / 0x04=0x5C /
  UNIMPL 0x1B8=0xffffffff`，NFF=0，两 carrier=1，`0x08=0`）。
- 预热：`ip netns exec nsa ping 192.168.100.2` 2/2（rtt 0.13 ms），ARP REACHABLE。

### 5) 本地 xsim 监控确认（零板，monitor-only）：机制 B 的"关窗仍 start_data + 上一拍 rb_id 属别 conn"

- 做法：`tb/tb_tcp_tx_ovl.v` 的**监控副本**（`sim/a13_xconn_mon/tb_tcp_tx_ovl_mon.v`
  由 `mk_mon.py` 生成，**只加 always 监控块、零行为改动**；`-d TCP_TX_OVL`，
  `tb_tcp_tx_ovl: OK` 照常）。监控：每次 `u_dut.start_data` 时，用 TB 的
  `u_tcb.snd_*_r[start_id]` 复算**该 conn 自己的**在飞差与帽（`min(snd_wnd, TB_WIN_CAP)`），
  若差 ≥ 帽 ⇒ 记 `CLOSED-START`；同时记**上一拍 `rb_id`**（`win_open` 的采样源 =
  上一拍 `win_id = rb_id`）是否 == `start_id`。
- 结果（`A13_CLIMB_20261219/mon_xsim_tb_tcp_tx_ovl.txt`）：
  - 整跑 `stale`（start_data 时上一拍 rb_id ≠ start_id）很多（正常工况下无后果）；
  - TB 的关窗插曲（`wc_st==2`，conn1 `snd_wnd=1460`，12000 拍）里：
    **conn1 `closed=24`（窗关着仍 start_data），且 24 个全部 `clsstale=24`（上一拍 rb_id =
    0/2/3 = 别的 conn，非 1）**；期间 conn1 在飞差 1460→1524→2920→2991→4451→…→8839（+1460 阶梯）。
  - 对照：插曲前 `closed=[0,0,0,0]`（窗开着时无从观察）。
- 判读：`tcb.win_open` 经共享 `rb_id` 的 1 拍采样偏斜 + `start_data` 不校验窗口样本归属
  ⇒ **确证"别的 conn 窗开 → 本 conn 关窗也放帧"**（机制 B 的存在性，RTL 级）；
  与板级 8×2920 的 `+1460` 阶梯（§2）同形。
- 边界：TB 的关窗插曲只把 conn1 压到 1460 且 TB 的 acks/ack_lag 构型与板不同
  （in-flight 基线已 ~8.8 KB）；本监控**不**证明"板上每轮恰漏 1 帧"的量化，也不排除
  其它路径也有贡献。

### 6) xsim 量化复现（2026-12-19，零板）→ `A13_CRAWL_XSIM_20261219.md`

- 新 TB `tb/tb_a13_crawl.v`（入口 `sim/a13_crawl/run_a13_crawl.bat`，`-d TCP_TX_OVL`）：
  4 连 × 1-MSS 窗 + rcvbuf 2920 对端模型 + 缩放 RTO；注入爬行态（`INIT_EXC=3`）。
- 结果（1.2M 拍）：conn0 **82 步全 +1460** → excess **124,100 B（85×1460，过 64 KiB）**；
  **168/168 次 start_data 皆"窗关着且上一拍 rb_id 属别 conn（stale）"**；另 3 连恢复干净。
  ⇒ 机制 B（`tcb.win_open` 经共享 `rb_id` 的 1 拍采样偏斜）在 RTL 级可产生板级同形的
  "+1460/步" 逐帧漏放（叠加成爬行）。
- 边界：起点（第一漏）未复现（注入态起跑）、只 conn0 爬（板 7/8）、刺激缩放。
