#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Final lock of product profile semantics in main doc + tidy aborted attempt artifacts.
Only touches our own newly created files/dirs; zero EDA, zero board, zero pre-existing files.
"""
import os
import shutil

HERE = os.path.dirname(os.path.abspath(__file__))
RAW = os.path.join(HERE, "raw")
DOC = os.path.join(HERE, "..", "KIMI_TIMING_MARGIN_AND_PRODUCT_PLAN_20261220.md")
txt = open(DOC, encoding="utf-8").read()

# 1. Replace F1-A cell phrases added earlier so no backpressure wording contradicts "不反压" rule
r1_old = "输出经**带真实反压的无损业务 C2H** 上 PC（**用户已锁定：PCIe 未超线速/可吸收速率要求无损**，合同见 §9.2；现成有损 snoop 链 `u_mir` 不可充当）"
r1_new = "输出经**独占的无损业务 C2H** 上 PC（**用户已锁定：不向业务源反压，在“从驱动出来之前”线速不丢包**，靠预投递大缓冲吸收停顿，合同见 §9.2 与专项文档 §2；现成有损 snoop 链 `u_mir` 不可充当）"
assert txt.count(r1_old) == 1, "r1_old count=%d" % txt.count(r1_old)
txt = txt.replace(r1_old, r1_new, 1)

r2_old = "② 业务 C2H 背压与 TCP `rcv_wnd` 闭环（不许在 C2H 阻塞时让接收 FIFO 静默溢出丢段）"
r2_new = "② F1 业务 C2H 通道独占与缓冲深度核算（不反压上游业务/光口，靠预投递 host 内存大 ring + 片上弹性 FIFO 吸收停顿，保证驱动出来前不丢；绝不靠静默溢出丢字节，合同见专项文档 §2）"
assert txt.count(r2_old) == 1, "r2_old count=%d" % txt.count(r2_old)
txt = txt.replace(r2_old, r2_new, 1)

# 2. Replace entire section 9 tail with clean consistent final version
marker = "\n---\n\n## 9. 用户裁定记录"
idx = txt.find(marker)
assert idx != -1, "section 9 marker not found"

sec9_new = """
---

## 9. 用户裁定记录与产品剖面合同锁定（2026-12-20 最终定稿）

> **本节与专项人读文档 `PRODUCT_PROFILE_DECISIONS_20261220.md` 一致，为当前产品语义与授权状态的最终依据**（专项文档包含完整接口合同、缓冲容量/带宽核算、驱动机制核查与验收矩阵；本节做准确摘要并记录状态）。若本节与本文更早章节中的开放问题/旧假设有出入，**以本节与专项文档为准**。

### 9.1 产品语义最终锁定（用户已拍板，无遗留方向性疑问）

1. **F1（PCIe 载荷上 PC）**——用户原话：“PCIE只要未超过线速就要求无损”，随后明确补充：**“不反压。FPGA -> 驱动 -> (缓存) -> 用户程序读取，至少在从驱动出来前要线速不丢包。”**
   - **不反压**：不向业务源/光口/上游业务管道施加因 PCIe 或 host 读取慢引起的反压（**不靠缩 TCP `rcv_wnd` 窗口反压上游来保不丢**；本文档早期版本中“用 TCP 窗口闭环反压保无损”的写法已作废删除）。FPGA→XDMA 的 AXI-Stream 接口本身仍严格守 `tvalid/tready` 握手（`tready=0` 拍保持信号稳定，不强发丢拍）——**停顿靠足够深的缓冲吸收，不靠上游反压、也不靠丢字节**。
   - **硬无损边界 = “从驱动出来之前”**：即 `FPGA → PCIe DMA → host 驱动 DMA 缓冲` 这一段，在合同规定的线速与持续包络内必须**零丢字节、零错字节、严格保序**（`mism=0`、字节数守恒、业务队列 `overflow=0`、驱动前丢失字节计数 = 0）。
   - **“驱动出来之后” `(缓存) -> 用户程序读取`** 不在“至少之前”的硬承诺内，但默认仍配用户态大 ring 尽量保不丢，并把 `user_space_lost_or_overrun` 与前段 `pre_driver_lost` **分开计数、分开判词**，绝不混淆。
   - **为什么物理上做得到**：PCIe Gen3 x4 128-bit @250 MHz 接口峰值 4.0 GB/s（`pcie_axi_aclk` period=4.000 ns 实测），链路有效载荷带宽 ~3 GB/s 量级，而 10G 物理线速才 **1.25 GB/s**——**稳态平均带宽 PCIe 远大于光口输入，不丢的难点只是驱动补 buffer/调度停顿的瞬时背压**。片上 BRAM/URAM 总池很小（全片 URAM 64 块=2.25 MB、RAMB36 480 块≈2.1 MB，分给业务几 MB 只能吸 ~2–3 ms），所以主缓冲放在 **驱动侧预挂的大容量 host 内存 DMA 缓冲池 / 常驻 ring（如 64–256 MB，可吸 ~50–200 ms 线速停顿）**，片上只配 1–4 MB URAM/BRAM 弹性 FIFO 吸 PCIe 微抖动。若现 `u_mir` 有损观测镜像占着唯一 C2H_0 流通道，**F1 默认裁掉/停用 `u_mir` 使 C2H_0 专供无损业务**（XDMA IP `num_queues=1` 不改，避开 `XDMA_ST_CFG_FAIL` 配置门）。
   - 两条 host 落地路线（均不改 XDMA IP）：**U1**（不改 `xdma.ko`，用 `io_uring` 或多预读线程池保持 ≥K 个大 `read` 预投递在飞，补 buffer 由绑核专用提交线程立即完成，不等业务处理——**待验证项**：patched `cdev_sgdma` 并发 read 聚合吞吐与队列深度，开工后先小测）；**U2**（内核态常驻 C2H 描述符环 + DMA 完成立即内核态补挂 + `mmap` 零拷贝到用户态，最稳产品形态）。**可选增强**：若要求 host 极端卡顿数百 ms 以上也不反压不丢，再评估启用板上 **1 GB DDR4**（`MT40A512M16LY-062E`，当前位流未用 DDR4）做 256–512 MB 板内大环（带宽与 MIG 成本核算、严禁抄厂商 K7 DDR3/UCF 套壳引脚等纪律见专项文档 §2.3）。
   - **成帧合同**：不逐 64 B 小帧打 `tlast`（避免 14.88 Mpps 触发每帧描述符速率墙），采用连续字节流 + `[seq,len]` 记录头（或小帧聚合成 ≥4 KB DMA 块）；非末拍 `tkeep` 全 1、末拍 packed LSB、禁 `tlast` 配全 0 `tkeep`（PG195）；字节序首测逐字节对账。C2H 若需独占则不与 `u_mir` 共用流。

2. **F2（第二口纯做流量镜像）**——用户原话：“镜像是指通过第二口 TX 外发”，补充裁定：**“不反压。”**
   - 镜像出口 = **第二口 SFP+ TX**；**不反压业务主路**（业务绝对优先，镜像队列满时**整帧丢弃并精确计 `mirror_drop_frames`**，绝不反压业务、绝不吐半帧/坏 FCS 帧）；只镜像源侧完好帧，坏帧单独计数。镜像源默认 **`port0 RX`**（参数 `MIRROR_SRC` 可选 `RX/TX/RX+TX`）。
   - 源码事实：现有 `C2` 宏**没有**这条转发数据通路（C2 镜像 deferred；非 `DUAL_SFP_A` 下 `u_mac_tx_ch0` 不例化），须在 F2 profile 显式新建独立 tap→整帧队列→Gray 指针跨钟 FIFO→第二口 MAC TX 支路，FCS 处理按 `mac_tx_10g` 接口约定核对后写死。

3. **F3（零星 TCP 走同一根 SFP+ 交 host 正常协议栈）**——用户选定 **H2**。
   - 架构：**同一根 SFP+ → FPGA 轻量 L2 桥 → 复用现有 XDMA AXIS（H2C 线现成已引出仅当前恒 `tready=1` 丢弃、C2H 流送 host 帧）→ host 用户态桥守护进程 ↔ `/dev/net/tun` 的 `tapX`（二层 TAP）→ Linux 正常 TCP 栈**。无内核驱动开发、XDMA IP 不改。
   - FPGA 增量仅约 **3k–6k LUT（器件的 ~1.4%–2.8%）+ 2–8 BRAM36（或 1–2 URAM）+ 0 DSP**；本地无 TCP 栈 ⇒ TCP/UDP 按 `proto` 分流与同 IP 天然正交、无 TCB 时序墙，桥走预仲裁锁帧 mux（1 级数据 mux + skid）与标准 CDC FIFO，时序风险小；出口本地优先只帧间隙放行 host 帧，最坏额外排队 ≈1 帧（MTU 约 1.23 µs，限 ≤512B 则 ≈0.43 µs）。host 用户态桥多几十～几百 µs，定位 kbps～数百 Mbps 零星流。
   - F3 零星流量包率低，送 TAP 的 C2H 帧可直接**逐帧 `tlast` + `tkeep` 还原帧长**（一帧一 DMA 记录最直观，无 F1 小包描述符墙）。
   - 默认 MAC/ARP/ICMP 规则：TAP MAC 配为光口 MAC `M_port`、IP 配为 `IP_pub`；单播 TCP 给 TAP、规则命中 UDP 给本地、ICMP 归 host（ping 单份应答）；ARP 广播同时送本地 snoop 学习与 host TAP，但 **ARP 应答统一只由 host 内核在 TAP 上发**（FPGA 不做第二个 ARP 应答器，本地邻居表靠 snoop 学习）；约束 host 不在 TAP 上跑业务 UDP。4 条防抢答负控与 F1/F3 组合时 C2H 通道复用边界详见专项文档 §4。

### 9.2 授权记录与当前执行冻结状态

- **已记录的用户授权**（#1–#4 继续有效，但受“先不要开工”统一冻结）：
  1. 可主仓外建隔离目录跑 W1 前置仿真门（不动主仓文件）；
  2. 先方案 M 后方案 F；全局时序满足（WNS>0、setup/hold/PW 0/0/0）但仅旧 0.049 族门差几 ps 的位流可作**工程实验候选**（全局 WNS≤0 不自动算候选）；
  3. 可 JTAG 1 MHz **易失**烧写（含 `0x63` 实验候选烧录；QSPI 零写，默认实验后回退 `0x5C` 或按用户指定保留并同步 Tier A）；
  4. 文档与计划补充完后**全部提交**（仅显式提交我们自己的文档与研究件，绝不 `git add -A`、不裹入他人 58 个未提交改动、不提交 `.bit`/`.dcp`）。
- **冻结解除条件**：只有用户明确下达开工/恢复执行指令后，才启动 W1 前置仿真门、M/F 构建与板级实验。
- **烧板阶段运行时前提（已亲核 peer 环境）**：远端 SSH 用已有密钥免密登录用户 `a`，但 `sudo -n` 免密不可用、`/dev/xdma0_user` 权限为 `crw------- root root`、PCIe remove/rescan 与 `ip netns exec` 都需 root ⇒ 执行烧板前需用户在会话环境中注入 `PEER_PW`（**密码不落盘**，只进子进程内存 env，绝不写文件/日志/JSON/commit）。板级互斥锁、烧后身份四元组核验、默认回退 `0x5C` 纪律不变。

### 9.3 半成品隔离克隆与中止流水线的留档说明

- 被叫停的流水线 `w1_gate_and_M_pipeline.py`（保留在研究目录备查，以后重跑会自动用新时间戳目录、不复用半成品）当时留下的主仓外克隆位于 `D:\\p11_isolated\\w1_gate_orig_20261220_231509` 与 `w1_gate_w1_20261220_231509`，其中 `rfcseq_orig` 只跑了约 50 秒片段（无 `rc` 返回、无完整 verdict），**不作为任何门证据**。
- 当时写入本研究 `raw/` 下的半成品状态/片段日志已集中移入 `kimi_step1_20261220/raw/aborted_pregate_attempt_231509/` 并附 `README_ABORTED.txt` 说明，与正式 Step-1 实验数据完全隔离，防止后人把中止片段误当测试结果。
"""

assert "补查" not in sec9_new and "正在/稍后汇总" not in sec9_new
txt_new = txt[:idx] + sec9_new
assert "补查" not in txt_new and "正在/稍后汇总" not in txt_new
with open(DOC, "w", encoding="utf-8", newline="\n") as f:
    f.write(txt_new)
print("MAIN_DOC_SEC9_FINALIZED lines=%d" % len(txt_new.splitlines()))

# 3. Move aborted attempt fragments into clearly labeled folder inside our own research raw dir
abort_dir = os.path.join(RAW, "aborted_pregate_attempt_231509")
os.makedirs(abort_dir, exist_ok=True)
moves = [
    (os.path.join(RAW, "w1_pregate", "status.json"), os.path.join(abort_dir, "status_at_kill.json")),
    (os.path.join(RAW, "w1_pregate", "rfcseq_orig.console.log"), os.path.join(abort_dir, "rfcseq_orig_PARTIAL.console.log")),
    (os.path.join(HERE, "raw", "w1_pregate_pipeline.log"), os.path.join(abort_dir, "pipeline_driver.log")),
]
for s, d in moves:
    if os.path.isfile(s):
        shutil.move(s, d)
wg = os.path.join(RAW, "w1_pregate")
if os.path.isdir(wg) and not os.listdir(wg):
    os.rmdir(wg)

readme = """ABORTED PIPELINE ATTEMPT (2026-12-20 23:15:09 -> stopped ~23:16 on user order)
=========================================================================
Why here: user issued "先不要开工，我们先把文档弄清楚" right after pipeline start.
Action taken: TaskStop on background task bash-s60tq1vv, then verified:
  - zero vivado/xsim/xsimk/xvlog/xelab processes on host;
  - zero w1_gate_and_M_pipeline.py python processes;
  - main repo tracked modified files still the pre-existing 58, none touched after 19:00.

What these files are (PARTIAL / NOT EVIDENCE):
  - status_at_kill.json: status snapshot at kill time; phase=pregate_rfcseq_orig, step rfcseq_orig has NO rc/wall_s (never completed).
  - rfcseq_orig_PARTIAL.console.log: partial stdout/stderr of first ~50s of the UNMODIFIED ORIG (30d72065) official run_rfcseq_gate.bat inside isolated clone D:/p11_isolated/w1_gate_orig_20261220_231509. Incomplete run -> NO verdict, DO NOT cite as pass/fail.
  - pipeline_driver.log: driver stdout showing clone creation of orig & w1 dirs and STEP_BEGIN rfcseq_orig only.

What NEVER ran: W1 clone gates, 41-gate matrix, any Vivado build (M build dir never created), any board programming, QSPI writes, git commits/pushes.
Isolated clones left on disk outside main repo for audit only: D:/p11_isolated/w1_gate_orig_20261220_231509, D:/p11_isolated/w1_gate_w1_20261220_231509.
"""
with open(os.path.join(abort_dir, "README_ABORTED.txt"), "w", encoding="utf-8", newline="\n") as f:
    f.write(readme)
print("ABORTED_ARTIFACTS_ORGANIZED ->", abort_dir)
