
## 2026-12-06 全日轮：A1–A4（kimi 指南轮）—— A3 机理定案 + F7 实施；A1/A2 构建门均被同一 TCB 写口族拦

⚠️ 新 session 入口 = `_proj_10g/notes/p11_a1a4_20261206/README_20261206.md`（结果总表 + 全部原件指针）。

- **树/板现态**：树 = 产品 0x4C（HEAD af7b8cc8；`WIN_CAP_5=0x8000`、BID 0x4C；两个实验补丁均已落盘、
  `git apply --check` PASS）；板 = 0x4C（2026-12-06 ~11:26 新鲜烧录，carrier 1、0x08=0；0x58/0x59/0x5A
  三个位流全部构建门隔离，**从未烧板**）。
- **A3（相位错）= 机理定案【已证·板级+内容算术】**：不是事件丢失、不是环残字。坏连首段（seq=ISS+1）
  的陈旧块 = **app 旧相位续帧**（pattern 偏移全部 1460 对齐且随 maxbytes 移动：50 MB→[50,000,620/
  50,002,080/50,003,540]，49 MB→[49,001,980/49,003,440]）。机理 = 旧会话尚未被帧器消费的载荷字
  （滞留 app→DP CDC TX FIFO 256 深 ≈2 KiB）在**新 ADD 之后**被接收，opener 在 ADD 窗口被收下并锁
  `f_seq=ISS+1` ⇒ 旧 LFSR 内容以新连接 seq 上线 ⇒ 整条滑移。app 清白：ΔW52=2×conns、ΔW73=conns、
  sw_req=up_pend=0。**F7 修复已实施并留档** = `RTL_A3F7_20261206.patch`（sha 35dcf2ec…，202 行；
  slow_cfg_adp.o_cfg_new ADD-S_CAM 脉冲 + tcp_tx_frame [cfg_new,cfg_up] 窗口帧中止 drain/RX_FLUSH）；
  门子集 8/8 EXIT=0；**0x59 构建 TIMING_FAIL（WNS −0.236，最差族 = u_tcp_tx2/u_ackq/wptr→
  u_tcb2/rcv_nxt_r/CE）⇒ 未上板**。判读工具 `a3sess.py`/`a3verdict.py`（加固版）+ 证据 `A3_EVID_20261206/`。
- **A1（R6' 4-bank）**：xsim 全绿、综合 URAM 33/BRAM 73 恢复；**0x58 构建门 FAIL：WNS +0.040/WHS +0.010
  （全局反优）但 TCB 13 族 MIN=0.040 < 预注册 0.049（差 9 ps）** ⇒ 未采纳；补丁 `RTL_R6PRIME_20261206.patch`
  （sha 916b9173…，918 行）。
- **A2**：L0（Explore）负（DP −44 ps）；**L1-1 硬 pblock = 预注册负结果**：0x5A WNS **−1.172**、
  DP 组 13,275 setup 失败端点（TNS −7382）—— 圈死 DP 簇导致圈外绕行灾难（与 0x34 p_app8 同形）⇒
  **硬 pblock 路线关闭**；+0.15 未达；下一方向 = L2（A2_L1 §4：win_pool 事件写口 skid / orphan-HOL 预计算 /
  TCB 源复制 / TCB CE 拆分，生死门 txdrop50+p7b_chain，TCB 写口延拍结构性禁止）。
- **共同拦路虎 = TCB 写口族（u_tcp_tx*/u_ackq|u_fifo_b → u_tcb*/CE）**：0x58 0.040 / 0x59 −0.236 /
  0x4C 0.049 —— 纯放置敏感、布线占 70%+ ⇒ 任何 RTL 改动都会被它拦。**下一轮先做 L2-A/C（零语义、
  专门缩短该族），再重放 F7（A3）与 R6'（A1）**。
- **A4**：2-sink G1 配方 10 次新鲜烧录仍 0/10 未复现慢盆【登记，不判证伪】；⭐ **新证据 = 6 并发
  p7b_tcp_sink_multi 运行把 0x4C 带进慢盆**（ss 逐秒 +0.6–1.1 Mbps、estab=1、无 POLL_TIMEOUT；
  仅重烧清盆）⇒ 盆触发变量候选 = 并发度 6。另：arm_basin 配方密集复现 A3（5/6 连接坏/轮），
  足以做 A3 的板级回归。
- **工具/环境**：对端已装 tshark（用户授权）；`p7b_snap.sh` 需 `EXPECT_BID=0x0000004C`（8 位补零，
  否则大小写/补零假红）；A3 配方 = arm_basin 单 sink 6 连 50 MB rcvbuf 2920 0 ms + `RING_C=64` pcap。
