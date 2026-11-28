# 残余零字节停顿 —— 2026-11-28 调查记录（0x40，板级）

> 状态：**已把范围压到 app_ctrl 的 `tx_ready`（该槽 TCB 视图），机制未定案**。
> 本文只写【已证】读数；推断均标注。所有板级读数来自 0x40（BID 0x40 / NW 98 / UNIMPL 0x1B8）。

## 0. 环境前置（本轮开机后）

- 对端升级 = Ubuntu 26.04.1 / 内核 **7.0.0-44**；`xdma.ko` 重编（vermagic -44）并 insmod OK。
- 板子曾因关机丢易失配置（跑 QSPI 厂商设计）⇒ **重烧 0x40**：BURN_OK / BID 0x40 / ID_RC=0 / NFF=0 / 2 BAR。
- ⚠️ **两根 AOC 光纤与 2026-11-08 拓扑相比是交叉的**（实测定口）：
  - 发往 `.4` 的帧到达板内 **ch1/J8**（W0 +3）；发往 `.2` 的到达 **ch0/J7**（W79 +3）。
  - 设计常量：`.2 = ch1/J8 = 端口位 0`、`.4 = ch0/J7 = 端口位 1`（`board/wrapper_p4.v:313-314`）。
  - 按实际接线配对后两口 TCP 均通（`mism_bytes=0`）。台架用 `env_setup_cableswap.sh`
    （nsa 拿 enp1s0f0np0、nsb 拿 enp1s0f1np1）保持"nsa↔.2 / nsb↔.4"的脚本语义。

## 1. 复现【已证·板级】

| 臂 | 构型 | 结果 |
|---|---|---|
| 8 连同时 ×16 MB × 200 轮 | `sx_multi_loop.sh` | **2/1600** 连接零字节（R124 id6、R174 id7） |
| 同 ×300 轮（正确字表） | `sx_multi_loop2.sh` | **4/2368**（R94/R236/R243/R245），均 `status=2 got=0 wall=2.002 s` |
| ARM T 配方 ×20 轮 | `r1_armt_loop.sh` | **0/20 轮**（未复现） |
| 2 连同时 ×40 轮 | 历史 0x3F 数据 | 0/80 |

⇒ 触发面 = **8 路同时建连**（与 2026-11-08 剂量表一致）；单次概率 ≈ 0.13–0.17%。

## 2. 停滞期间的板内读数【已证·板级】

采样 = 先写 `0x18=1` 触发快照再读（不触发读到的是上一代**冻结值** —— 本轮踩过一次）。

R94（300 轮里的一例）整轮增量：
```
dEv(=W52 高16 = app_ctrl ev_up+ev_down) = 53   (正常 34–204)
dInitOvf(W53)          = 0        (全部 300 轮均为 0)
dFrmwait(W63)          = 322,240,467   ≈ 2.06 s × 156.25 MHz
dTxIdle(W65)           = 309,846,991   ≈ 1.98 s
dWinstall(W66)         = 24,286   (正常 20k–45k，无异常)
dWcap(W67)/dAckAdv(W68)= 19,711 / 40,891 (正常范围)
dupEv(W71 app 实收 ev_up) = 8     (正常 8)
dSwApply(W73)          = 8        (正常 8)
dW14/dW15              = 80,663 / 117,767,980  (正常 ≈92k / ≈134.5M)
```
判读：
- **app 侧 8 个 ev_up 全部送达、全部在空闲拍应用**（`dupEv=8`、`dSwApply=8`）⇒ 不是换流撞车/事件丢失。
- **app 一个实例全程 `frm_wait && active`**（W63 以 157M/s 累加）⇒ app 有会话、在等 `tx_ok`。
- **不是帧级窗口门**（W66/W67 正常 ⇒ app 从未呈交帧）；**不是 ACK 不推进**（W68 正常）。
- W15 缺口 ≈ 一条连接的全部载荷 ⇒ 该连接**一帧都没发**。

停滞期间实时采样（`scanprobe_midstall.sh`，R28/R39/R46，一致）：
```
t≈0.0s  W52 estab 计数 = 5–7   (扫描在跑)
t≈0.2s  W52 estab = 0          (7 条健康连接已关闭并 DEL)
之后 2 s W52 estab = 0, W51(app_tx_ready)=0, W63 以 157M/s 累加
```
⇒ 停滞期间 app_ctrl 的 `estab_cnt`（由 `c_state[]` 组合）**不含任何槽**，
而停滞连接的快路径 TCB 本应是 ESTAB。

## 3. 停滞期间再开一条新连接【已证·板级】

`stall_probe.sh` 80 轮抓到 1 次（R80）：8 连中 id7 零字节 2.002 s；
在 t≈0.6 s 另开 1 条连接 ⇒ **`SINK_CONN 0 OK bytes=265720`、`mism_bytes=0`、conn_ms=0.164、3.4 Gbps**。
⇒ 停滞槽之外的通路（HLS ADD、快路径、app 实例）**在停滞期间仍可正常工作**；
且新连接没有救回停滞连接（仍跑满 2.002 s）。

⚠️ 该结果**不能**单独证明"扫描没冻结"：若扫描冻结，新连接可能靠**陈旧 ESTAB 影子**
（`c_state` 停在旧值）照常发数据。判别中 → 见 §4。

## 4. 机制候选（未定案，按可证伪点排序）

- **M1 TCB 该槽 `state != ESTAB`**（历史 0x3D 诊断在"带帧"形态实测 `st_ok=0`，
  见 `STALL_INVESTIGATION.md` §6.4；那批是"传了 100–260 MB 后停"的形态）。
  零字节形态下 app 不呈交帧，故 0x3D 的帧级诊断字对它无效。
  待答：ADD 明明写了 `state=1`（`slow_cfg_adp.v:101`），什么把它变回 0？
- **M2 TCB `snd_wnd=0`**：`cfg_write` 的 w5 是 `peer_wnd<<wscale` 且**钳 0xFFFF**
  （`layer_tcp.cpp:213-216`）⇒ 只有 SYN 窗口本身为 0 才会得 0（罕见）。
  历史 0x3D 采样里 16/48 条 `wnd_open=1`（窗口非零）但仍 `st_ok=0` ⇒ 支持 M1 而非 M2。
- **M3 `fin_sent/rst_sent/fin_req/rst_req` 卡住**：ev_up 会清 fin_req/rst_req
  （`app_ctrl.v` ev_up 块）与 fin_sent/rst_sent（`tcp_tx_frame.v` cfg_up 块）⇒ 待排除。
- **扫描冻结（init done 丢失）**：`scan` 在 `init_valid` 时暂停（`app_ctrl.v` 轮扫门）。
  W53(init_ovf) 全程 0 ⇒ 队列没满；但"单个 done 丢失 ⇒ init_valid 卡 1"未排除。
  判别 = 停滞期间保持一条已知 ESTAB 连接（探测），看 `estab_cnt` 是否 ≥1
  （脚本 `stall_probe2.sh` 已备，待命中）。

## 5. 已排除 / 已撤回

- **不是** init 队列溢出（W53 恒 0，含 300 轮全部）。
- **不是** 换流撞车（`dSwApply=8`、`dupEv=8`）。
- **不是** 帧级窗口门 / ACK 推进（W66/W67/W68 正常）。
- **不是** ARP/接线问题（本轮已把交叉接线改正并两口验证）。
- 读数坑：快照窗口不触发 = 冻结旧值（已加触发）；地址 `W71=0x13C` 不是 `0x11C`
  （0x11C 是 W63）。上一轮曾把 W63/W65 误读为 W71/W73。

## 6. 下一步（已备、待跑）

1. `stall_probe2.sh` 命中一次"停滞 + 探测连接"⇒ 读 `estab_cnt` 判别扫描冻结 vs TCB。
2. 若 M1：诊断构建（新 BID）暴露停滞槽的 `c_state/c_snd_wnd/c_snd_nxt/c_snd_una`、
   `rc_state/rc_snd_wnd`、`fin/rst` 标志与 `init_valid/init_cnt`（复用恒 0 的观测字，
   避免动 NW/UNIMPL 几何），在停滞时锁存。
3. 若扫描冻结：修 `init` 等待的活性（超时弹出/扫描与 init 交错），并保留 redge 复位语义。

原件目录（对端 `/home/a/p11_bench/`）：`sx40_loop_*`、`sx40b_loop_*`、`armt_loop_*`、
`scanprobe_*`、`stallprobe_*`、`stallprobe2_*`。脚本 = 本目录同名 `.sh`。
