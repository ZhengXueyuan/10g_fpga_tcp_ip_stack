# A4 慢盆跨栈定位（预注册，2026-12-08 00:1x，**实验前登记**）

> 目的：判别慢盆态住在 **两口共享资源** 还是 **.2 栈内资源**。零构建。
> 依据（现读源码）：
> - `board/wrapper_p4.v:1843` `u_app` = `app_multi8_cdc`（8 槽，**.2/ch1/J8 栈**）；
>   `:3608` `u_app2` = **单实例 `app_pattern`**（**.4/ch0/J7 栈**，`EPOCH_EN=0`）。
> - `:4099` **`u_win_pool` 只有一份**（`ev_up0/ev_up1`、`rel0/rel1`、`winq_rd0/rd1`
>   同时接两套 `app_ctrl`）⇒ **两栈共享同一个窗口信用池**。
> - 盆签名（10-17 pcap 级）：盆内**新连接首发突发超窗**（对端 1 MSS 窗下板发 3–7 段，
>   健康 ≤2 段）+ RTO 锁步 20 ms 簇；清除 = 重烧唯一；1 MB 窗免疫。
> - A4 阶梯（12-07）：触发 = **.2 上并发 N≥3**（N=3 × 12 GiB 两跑均入盆）。
> 假设：
> - **H-SHARED**：盆态在共享资源（win_pool_mgr 或其公共通路）⇒ 盆内 **.4 的小窗连接
>   也爬行**（同签名：无 SINK_SUM / <50 Mbps / W55≈50/s）。
> - **H-LOCAL**：盆态在 .2 栈内（app_multi8 / app_ctrl / slow_cfg / tcp_tx / tcb）⇒
>   盆内 **.4 小窗连接仍快**（≥300 Mbps、bad_conns=0）。
> - 灰区 50–300 Mbps ⇒ 重跑一次；仍灰 ⇒ 【未判定】。

## 配方（板 = 0x5C；本轮 1 次新鲜烧录）

1. 新鲜 JTAG 重烧 0x5C（`burn_0x5C_board.sh`；BURN_OK + 独立 `ID_OK`）。
2. **健康对照（同一烧录）**：`.2`（nsa，1 连 × 5 MB，rcvbuf 2920，lane8）与
   `.4`（nsb，同参数）各 1 跑 ⇒ 都必须 `bad_conns=0` 且 agg ≥ 300 Mbps，否则本轮作废
   （.4 路径未活着 = 空判据）。
3. **入盆**：`.2` 上 `p7b_tcp_sink_multi --host 192.168.100.2 --conns 3
   --maxbytes 12884901888 --seconds 120 --poll-ms 1000 --stall-n 2 --check lane8`
   （= A4 阶梯 N=3 × 12 GiB，两跑均入盆的档）。
4. **盆内探针（串行，先正控后问题臂）**：
   - **P2（正控）**：nsa → `.2`，1 连 × 50 MB，rcvbuf 2920，`--poll-ms 1000 --stall-n 3`，
     timeout 150 s。
   - **P4（问题臂）**：nsb → `.4`，同参数，timeout 150 s。
   - 每探针前后各取一次 `p7b_snap.sh full`（NW=98/BID 0x5C）留档。
5. 收尾重烧 0x5C（板留干净产品态）。

## 预注册判读

- **正控 P2 必须慢**（无 `SINK_SUM`（timeout）或 `agg_Mbps < 50`）；否则本轮作废
  （盆不在场 ⇒ P4 无可判）。
- **H-SHARED**：P4 同样慢（无 SINK_SUM 或 <50 Mbps）。
- **H-LOCAL**：P4 快（`SINK_SUM` 存在、bad_conns=0、agg ≥ 300 Mbps）。
- 边界：P4 = 50–300 Mbps ⇒ 灰区，重跑一次；仍灰 ⇒ 【未判定】。
- 记录 P4 的 `SINK_CONN` 逐连（bad/stall/mism）与两块快照的 W52/W55/W63–W69 差值；
  若 P4 慢，另记其首发行为（下一轮可用 pcap 补）。

## 成本

- 1 次烧录 ~3 min + 对照 ~20 s + 加压 ~40 s + 两探针 ≤ 2×150 s ≈ **7–9 min**；
  灰区重跑 +1 次（含重烧）。
