`timescale 1ns/1ps
// P11 APP8 v6: 默认关。构建脚本 (board/build_p7b_ku5p.tcl) 对所有构建显式定义
// 0/1；其它构建脚本/TB 未定义时兜底 0（保证宏可用、参数恒定）。
`ifndef P11_APP8_OCC
  `define P11_APP8_OCC 0
`endif
//=============================================================================
// wrapper_p4.v — udp_hls_10g 板上 P4a 顶层 (1G RGMII): TCP fast path + HLS 慢路径
//=============================================================================
// 数据面: PC → PHY1 RGMII → util_gmii_to_rgmii → mac_rx_64 → rx_classify
//   fast (IPv4/TCP 数据/纯ACK): tcp_rx → tcp_echo → tcp_tx_frame ─┐
//     (P4b: 握手/SYN/FIN/RST 分流慢路径 HLS 正式处理, tcp_synp 已拆; ├→ tx_arb (fast 优先)
//      CAM/TCB 由 slow_cfg_adp 按 HLS cfg_stream 记录配置)          │
//   slow (其他全部):  slow_rx_adp → udp_echo (HLS 慢路径)│
//     udp_echo.tx_stream → slow_tx_adp ─────────────────┘
//   tx_arb → mac_tx_64 → util → PHY1 → PC
//
// 前端 recipe 与 wrapper_tcp.v 逐字一致 (MMCM 200M + IDELAYCTRL + u_rgmii
// 实例名 + RX 再寄存一拍; eco_rgmii_phy1.xdc 原样复用)。
//
// MAC 统一: HLS 编译期 MAC = 00:0A:35:01:FE:C0 (板验资产) — fast path cfg
// 同步改为 C0 (原 C1 作废)。HLS 应答 ARP (who-has 192.168.100.2 → C0),
// PC 免静态 ARP。HLS 自发行文: 上电 ~1s DHCP DISCOVER ×3 + 每 ~5s UDP HELLO
// (白送的慢路径 TX 冒烟, pktmon 可见)。
//
// LED readout (pins as wrapper_1g.v; on-board LEDs active-high -- high turns
// them on, so direct drive without inversion; lit = probe value 1):
//   Boot self-test: first ~1.2s after reset ALL 4 LEDs blink 3x (0.2s on +
//   0.2s off each) to verify polarity/mapping. If invisible, polarity is
//   inverted -- report, do not invert. Then normal mode below.
//   Pre-latch (no RTO rewind yet): live probes
//     led_d0 = tcp_tx_frame dbg_wnd_open  (window gate open)
//     led_d1 = OFF
//     led_d2 = tcp_tx_frame dbg_sready    (accepting live payload)
//     led_d3 = tcp_echo dbg_fifo_full     (echo frame FIFO full)
//   Event latch: the freeze's first RTO rewind (svc_rewind makes
//   tx_stat_retx nonzero ~100ms into the freeze; a deterministic moment deep
//   in the frozen state) latches ONCE and samples the win-port probes on the
//   same cycle: latch_val = {wnd_open, 1'b0 (was hi_eq, removed), (wnd_eff==0),
//   (inflight>=wnd_eff)}. A run with NO freeze never latches -> led_d0 stays
//   the live wnd_open probe.
//   Post-latch (freeze diagnosed): led_d1 = solid ON (data ready indicator);
//   led_d2/led_d3 keep their live probes throughout. led_d0 = blink encoding:
//   it blinks (latch_val+1) times, 0.25s on + 0.25s off each, then a 2.0s
//   pause, then repeats. Count N blinks in one burst; N decodes as the binary
//   value {wnd,0,eff0,infge} with N = value+1:
//     1=0000 2=0001 3=0010 4=0011 5=0100 6=0101 7=0110 8=0111
//     9=1000 10=1001 11=1010 12=1011 13=1100 14=1101 15=1110 16=1111.
//   (Old P4a probes rx_stat_frames/tcp_rx.stat_pass/slow_rx_adp/slow_tx_adp
//    retired; their assign text is kept commented at the file tail)
//
// UART 全精度读出 (uart_txd, PACKAGE_PIN A17 = 板载 CH340E USB 串口, k707
//   demo 验证引脚; 9600-8N1):
//   ⚠️ P6b: 该时钟域取决于构建 —— 默认构建 (K7 各档 / P6a) 仍挂在 gmii_clk(125MHz,
//      13021 拍/位); **PCIE_OBS 构建 (P6b/P6e) 搬到 156.25MHz 数据面域 (dp_clk,
//      16276 拍/位)**。波特率与墙钟不变, 只有拍数 ×1.25 (见 agent_docs/P6B_SPEC §5.1)。
//   锁存拍 (首次 RTO 回卷) 同拍快照 TCB conn0 全字段 (snd_nxt/snd_una/
//   snd_wnd/wscale/state, dbg_* 口 = 阵列 entry[0] 纯组合读) + win 读口
//   16 位全值; 锁存后 dbg_line_tx 立即发首行、此后每 ~5s 重复一行 358 字符
//   ASCII (9600 下 ~373ms/行, 重复防 PC 漏读)。行格式:
//     NX=%08X UA=%08X WN=%04X WS=%01X ST=%01X W=%d%d%d%d I=%04X E=%04X TXST=%1X RXST=%1X ACC=%d EMV=%d EST=%1X FFE=%d%dWPT=%04XRPT=%04X PF=%d TV=%d PV=%d SV=%d PLEN=%03X TW=%08X TF=%08X TI=%08X PW=%03X PR=%03X PFL=%d PEM=%d PLN=%03X RXPL=%04X RXPC=%04X RXT=%04X DROPS=%08X/%08X/%08X/%08X PASS=%08X RXTR=%d MW=%08X CW=%08X/%08X RW=%08X WC=%d WL=%04X\r\n
//   NX=snap snd_nxt0  UA=snap snd_una0  WN=snap snd_wnd0  (32/32/16 位 hex)
//   WS=snap wscale0   ST=snap tcb state0                (4 位 hex 各 1 位)
//   W = latch_val 4 位 '0'/'1' MSB 前: {wnd,0,eff0,infge} (与 LED blink 同;
//   bit2 = 1'b0 占位 — P6 的 win_hi_eq 已随 64K 边界误关修复废除)
//   I=snap win_inflight  E=snap win_wnd_eff             (16 位 hex)
//   TXST = tcp_tx_frame FSM state[2:0] 每行开头实时重采 (非法态/循环诊断)
//   RXST = tcp_rx FSM state[2:0]       每行开头重采 — 冻结位点诊断:
//          停在 S_PAY(1)/S_PAD(2)/S_DROP(3)/S_TAIL(4) 即 RX 中段卡死
//   ACC = tcp_rx 接受拍 (tvalid&&tready; 冻结后应恒 0 — 非 0 说明 RX 仍在吃数据)
//   EMV = tcp_rx emit_v ('0'/'1' — 载荷输出字挂起, 背压链阻塞位点)
//   EST = tcp_echo FSM state[1:0]     每行开头重采 (S_IDLE=0/S_FWD=1)
//   FFE = echo frame_fifo {full, empty} 逐位 '0'/'1' (冻结时 11=回卷后仍堵)
//   WPT/RPT = echo frame_fifo wptr/rptr[12:0] 每行开头重采 (P4c AW=13: 4 位 hex,
//             字段 8 字符无前导分隔空格; 差 mod 8192 ≈ 占用字数)
//   PF = tcp_tx_frame dbg_pay_full  TX 载荷 FIFO 满 (S_RECV 失 tlast 停吞位点)
//   TV = tcp_tx_frame s_axis_tvalid PV = u_eco_pipe m_valid  SV = u_eco_pipe
//        s_valid (TX 输入侧握手链, 每行开头重采; 失 tlast 时 SV=1 PV=0?)
//   PLEN = tcp_tx_frame plen_r 帧载荷累计 (S_RECV 已吞字数, 冻结恒值)
//   TW = tcp_echo stat_tlast_wr TF = tcp_echo stat_tlast_fwd
//        TI = tcp_tx_frame stat_tlast_in (P4b-7-P6 tlast 定位三计数, 每行行首
//        重采; 三值同步增长为正常: TW>TF => tlast 死在 echo frame_fifo;
//        TW==TF>TI => 死在 echo→帧器链路; TI 随 TW => 已到帧器)
//   PW/PR = u_fifo (tx 载荷 FIFO) wptr/rptr[8:0] 每行行首重采 — 差值 = 实际
//        占用字数, 与 PLN 对账判 PF 报满是真满还是指针异常
//   PFL/PEM = u_fifo {full, empty} 逐位 '0'/'1' (端口直出, 与 PF 同源)
//   PLN = tcp_tx_frame RUNNING plen[11:0] (帧内累计; 区别于 PLEN = plen_r)
//   RXPL = tcp_rx plen_l 帧判读锁存 (IP total_len-40)  RXPC = tcp_rx pcount
//        RXT = tcp_rx w2_r[63:48] 原始 IP total_len 字段 (plen_l 上游真值)
//        DROPS = tcp_rx stat_drop_{seq,crc,nonmatch,ipcsum}  PASS = stat_pass
//        (计数为定宽 8 位 hex; 冻结期哪一路随帧速率递增 = 该判据持续触发,
//         nonmatch 递增 => over-length 守卫在帧中段 S_DROP 断尾丢 tlast)
//   P4b-7-P6 三站词计数 (快照行尾, 每行行首重采 — 丢词站裁决):
//     MW  = mac_rx_64   dbg_stat_words_out (发出 m_axis 字, tvalid&&tready)
//     CW  = rx_classify {dbg_stat_words_in, dbg_stat_words_out} (接受 s_axis 字 /
//           发出 fast 路字); RW = tcp_rx dbg_stat_words_in (接受 s_axis 字)
//     WC  = tcp_rx wcnt (头字计数器 0..7, 与 RXT 条目 [26:24] 同源)
//     读法: 正常流量 MW ≈ CW_in ≈ CW_out ≈ RW (级间 skew 常数); 触发帧上
//     MW 与 CW 之差 = 滞压未消费词, CW_out 与 RW 之差 = fast 路在途/被丢词。
//     若触发帧的 7 头字+1 载荷字在 MW/CW 上完整、仅 RW 少 => 丢在 classify
//     输出→RX 输入之间; 三站都完整而 wcnt 轨迹错拍 => RX 头字锁存错位。

//   P4b-7-P6 TRACE (快照行之后 4 行, 仅 trace_frozen 锁存后发):
//     TR=%06X %06X ... 每行 16 字 × 6 位 hex (117 字符), 4 行 = 64 字环全量;
//     字 = 拍级 beat 历史快照 (位布局见下 trace_mem 注释), 字序 = 环时间序
//     (g=0 最旧 ... g=62 最新, g=63 = 环内最老一条, 见 uart_dbg.v 头注释)。
//     触发 = 与快照锁存同一事件 (首次 RTO 回卷, tx_stat_retx != 0), 环自锁存
//     下拍停写 — 环内 64 条 = 回卷拍及其前 63 拍真冻结态 (tvalid=1, tready=0,
//     tlast=0, accept=0), 与快照行严格同点, 不再依赖 stall 探测器。
//   P4b-7-P6 TL (TR 行之后 8 行, 仅锁存后发 = 帧 FIFO 边存 tlast 位图):
//     TL=%02X%02X%02X%02X%02X%02X%02X%02X 每行 8 字节 (21 字符), 8 行 = 64 槽;
//     行 k 字节 j = 边存址 (rptr-32+8k+j) & 8191 的 bit8 (tlast), 打印 00/01
//     (一字节一槽, 地址顺序)。基址 rptr 在 TL 段首拍 (快照行末/TR4 行末) 锁存。
//     上游 = frame_fifo dbg_rd_addr/dbg_rd_side 边存组合读口 (P6c); 位图直接
//     给出「tlast=1 的帧末拍落在哪些槽、间隔是否 = 帧长」, 用于定位丢 tlast。
//   P4b-7-P6 RX-TRACE (TL 行之后 4 行, 仅 rxt_run 时发 = RX 帧尾计数异常环):
//     RXT=%07X %07X ... 每行 16 字 × 7 位 hex (4+128+CR LF = 134 字符), 4 行
//     = 64 字环全量; 字序/时间轴语义同 TR 行 (g=0 最旧 ... g=63 = 触发拍,
//     环址 = (rxt_wptr - 63 + g) & 63)。字 27 位布局见下 rx_trace_mem 注释
//     (每字最高位 hex 数字 = wcnt, 板级肉眼即读头字计数):
//     [26:24] wcnt  [23] pad  [22:20] rx FSM state  [19] emit_v  [18] emit_l
//     [17] accept  [16] echo tready (!fifo_full)  [15:12] pay_r[3:0]
//     [11:0] pcount[11:0]
//     触发 = RX 帧尾拍 fend && pcount < plen_l-4 (帧尾 ≥5 载荷字节未入账),
//     sticky 一次性锁存 → 环内 = 触发拍及前 63 拍 RX 逐拍状态; 看 pcount 从哪
//     拍起偏离 (正常 1460B 帧 pcount 每 S_PAY 拍 +8, fend 拍 = plen_l-2) 即可
//     定位 pay_r 变大的源头 → 尾分支误走 S_TAIL (emit_l=0) → 帧边界丢失。
//     快照行尾 RXTR=%d 与 rxt_run 同源 (1 = RX 环已冻结, 保证 RXT 行有数据)。
//   P4b-7-P6-P6b 线上帧长 WL (快照行**最后**一个字段, 与 RXTR 同一触发拍锁存):
//     WL=%04X = 异常触发帧的线上字节数 (phy1_rxc 域累计 RGMII RX_CTL 高电平
//     拍数 x8; 帧中段 RX_CTL 恒高, 一帧只在首/尾各有一个跳变沿) — 判别器:
//       WL≈0042 (66)   => PC/网卡真的只发来 66 字节短帧 (PC 侧/驱动/协议栈);
//       WL≈05EA (1514) => 线上是整帧, 帧中段字节被 RGMII 桥/mac_rx 路径吞掉
//                         (FPGA 侧) — fend pcount=1 的 62 字节与线长无关。
//     WL 含前导/SFD 时 ≈帧长+8 (不做去偏, 判别器只需区分 66 vs 1500+);
//     未触发 (RXTR=0) 时恒 0 (无异常帧即无线长语义)。计数域 → UART 域 =
//     逐位 2 级同步 (采样抖动 ≤1 gmii 拍, 见 wrapper 内 wire_last 同步块注释)。
//   板级读法: PC PowerShell System.IO.Ports 打开 CH340 COMx 9600-8N1 后再跑
//   速率测试; 冻结 ~100ms 后 UART 每 ~5s 出一轮 (快照行 + 4 TR 行 + 8 TL 行
//   + 4 RXT 行, ~1.5s; led_d1 恒亮即行在发)。
//=============================================================================

module wrapper_p4 #(
    //=========================================================================
    // p9 orphan fix (2026-10-17): 孤儿会话/槽泄漏回收参数 (设计件 v4 §5)
    //   ORPHAN_EN_5   : 默认 1 = 板构建启用; p5wrapper 基线门显式传 0 (N12)
    //   ORPHAN_ZW_EN_5: 默认由 `ifdef TCP_TX_OVL 推导 (ack_obs 只在 OVL 支置位,
    //                   tcp_rx.v:617-626; N2/N10). 非 OVL 构建默认 0.
    //   ⚠️ ORPHAN_ZW_EN_5=1 而 TCP_TX_OVL 未定义 ⇒ 见下方 elaboration 硬门.
    //=========================================================================
    parameter        ORPHAN_EN_5 = 1'b1,
    parameter [7:0]  ORPHAN_LIM_5 = 8'd144,
    parameter integer ORPHAN_TICK_BITS_5 = 18,
`ifdef TCP_TX_OVL
    parameter        ORPHAN_ZW_EN_5 = 1'b1,
`else
    parameter        ORPHAN_ZW_EN_5 = 1'b0,
`endif
    parameter [7:0]  ORPHAN_ZW_LIM_5 = 8'd105,
    parameter integer ORPHAN_ZW_TICK_BITS_5 = 20
) (
    input           reset_n,
`ifndef DEV_USP
    input           fpga_gclk,     // K7 板 50MHz 晶振 -> MMCM -> 200MHz IDELAYCTRL 参考钟
`endif
    // P6a-T2: US+ (DEV_USP) 分支**不需要** fpga_gclk —— 本板 RGMII 走**零 IDELAY**配方
    //   (KU5P 的 RGMII 引脚在 bank86=HDIO, 放不了 IDELAYE3; 且底板 PHY 的 RXDLY/TXDLY
    //   已搭接为 1, 延迟由 PHY 内部提供) ⇒ 无 IDELAYCTRL ⇒ 无参考钟需求。
    //   详见 board/util_gmii_to_rgmii_us.v 头注释与 board/ku5p_probe/README.md。
`ifndef P7B_10G
    // ⚠️ P7b (10G 前端) 下**没有 RGMII**: 那 15 根脚与 RTL8211E 在本设计里完全不用
    //   ⇒ 端口在 P7B_10G 分支里**整体去掉** (留着的话它们是"未约束的悬空输出",
    //   而 P7b 的 XDC 里又绝不能出现 RGMII 的 PACKAGE_PIN —— 那会让每条 set_property
    //   报 12-4739 并被静默丢弃, 而构建脚本正是靠 grep 12-4739 判约束生效)。
    //   默认/1G 构建的端口表**逐字不变**。
    input           phy1_rxc,
    input  [3:0]    phy1_rxd,
    input           phy1_rxctl,
    output          phy1_txc,
    output [3:0]    phy1_txd,
    output          phy1_txctl,
`endif
    output          led_d0,
    output          led_d1,
    output          led_d2,
    output          led_d3,
    // P4b-7-P6 冻结态 UART 全精度读出 (板载 CH340E 串口 → PC, 9600-8N1)
    output          uart_txd
`ifdef P7B_10G
    ,
    // ---- P7b: 10G 前端端口 (官方 xxv_ethernet PCS/PMA 64-bit, 2 通道) ----
    //   ⚠️ GT 串行脚**不在本文件约束**: 通道 LOC 由核内 XDC 钉死
    //      (ip_0 = GTHE4_CHANNEL_X0Y4, ip_1 = _X0Y5), 串行球号由站点推导。
    input           gt_refclk_p,      // V7 = MGTREFCLK0_225 (核心板 Y2 = 156.25MHz)
    input           gt_refclk_n,      // V6
    input           sfp1_rxp,         // X0Y4 RX = J7  (闸 2: 全系统**无线**)
    input           sfp1_rxn,
    output          sfp1_txp,         // X0Y4 TX = J7
    output          sfp1_txn,
    input           sfp2_rxp,         // X0Y5 RX = J8  (**唯一连线** ↔ 网卡 enp1s0f1np1)
    input           sfp2_rxn,
    output          sfp2_txp,         // X0Y5 TX = J8
    output          sfp2_txn,
    input           sfp1_rx_los,      // B11 (三态判别实验实测)
    output          sfp1_tx_dis,      // C11 (高有效; 悬空 = 发射关闭 = 全黑)
    input           sfp2_rx_los,      // C9
    output          sfp2_tx_dis       // D9
`endif
`ifdef PCIE_OBS
    ,
    // ---- P6e: PCIe/XDMA 观测通道 (仅 KU5P 板可用; K7 板没有金手指) ----
    //   ⚠️ 全部包在 `ifdef PCIE_OBS 内: 默认构建 (K7 各档 + P6a) 的端口表/逻辑**逐位不变**。
    //   ⚠️ 复位**不另开端口**: 本板 reset_n 就接在 PCIe 槽的 PERST# (J9) 上 (见 ku5p_p6a_*.xdc),
    //      与 xdma.sys_rst_n 是同一个物理信号 —— 厂商 BD 也是这么接的 (pcieReset → sys_rst_n)。
    input           pcie_sys_clk_p,      // AB7 (MGTREFCLK0_224, 金手指 100MHz 差分)
    input           pcie_sys_clk_n,      // AB6
    output [3:0]    pcie_txp,            // AF7 AE9 AD7 AC5
    output [3:0]    pcie_txn,
    input  [3:0]    pcie_rxp,            // AF2 AE4 AD2 AB2
    input  [3:0]    pcie_rxn,
    // ---- P6b: 数据面时钟源 (核心板 Y1 = SG7050VAN-100.000000M, 网络 SYS_CLK_P/N,
    //      ball T25/U25 = bank65 的 GC 差分对, CLOCK_REGION X0Y1 有 MMCM) ----
    //   ⚠️ 端口**包在 PCIE_OBS 内**(而不是 DEV_USP): P6a 构建 (DEV_USP 但无 PCIE_OBS)
    //      仍是单域, 它的 XDC (ku5p_p6a_t8p0.xdc) 里没有这两根脚 ⇒ 端口一放出去就会
    //      DRC 报"未约束端口"。这正是 agent_docs/P6B_SPEC §B 的 B2 那一条, 这里按"最小暴露面"定案。
    input           sys_clk_p,           // T25
    input           sys_clk_n            // U25
`endif
);
    //=========================================================================
    // p9 orphan fix / N2 结构防呆 (构建期硬门):
    //   `ack_obs` 只在 tcp_rx 的 `ifdef TCP_TX_OVL 支置位 (tcp_rx.v:617-626);
    //   若非 OVL 构建却打开 Mode B ⇒ ack_obs 恒 0 ⇒ 180.39 s 后误杀活零窗对端。
    //   本 generate 在违规组合下实例化一个不存在的模块 ⇒ elaboration 硬失败
    //   (Vivado synthesize / xelab 都会拒绝), 不会静默交付。
    //=========================================================================
`ifdef TCP_TX_OVL
    localparam ACK_OBS_AVAILABLE = 1'b1;
`else
    localparam ACK_OBS_AVAILABLE = 1'b0;
`endif
    generate
        if (ORPHAN_EN_5 && ORPHAN_ZW_EN_5 && !ACK_OBS_AVAILABLE) begin : g_orph_zw_guard
            ORPHAN_ZW_EN_REQUIRES_TCP_TX_OVL u_orphan_zw_guard();
        end
    endgenerate

    // R1 (2026-11-08): 半开老化只在 P11 APP8 CDC 构建启用; 结构防呆 = 必须同时
    //   有 ack_obs (TCP_TX_OVL) 与 orphan 拆除机 (ORPHAN_EN_5)。违规组合 ⇒
    //   例化不存在的模块 ⇒ elaboration 硬失败 (不会静默交付)。
`ifdef P11_APP8_CDC
    localparam HO_EN_DEF = 1'b1;
`else
    localparam HO_EN_DEF = 1'b0;
`endif
    generate
        if (HO_EN_DEF && (!ACK_OBS_AVAILABLE || !ORPHAN_EN_5)) begin : g_ho_guard
            HO_REQUIRES_ORPHAN_AND_TCP_TX_OVL u_ho_guard();
        end
    endgenerate

    // --- P5 app 接口构建开关 (默认关 = 现状 echo 数据面, 逐位不变) -------------
    // APP_MODE 定义时: 数据面接 app (AXIS 收发 + 寄存器控制), 且
    // cfg_suppress_data_ack 必须为 0 —— app 模式没有 echo 捎带, 逐段纯 ACK 是
    // 对端确认的唯一途径。默认 (未定义) 时本文件所见行为与 P4 完全一致。
`ifdef APP_MODE
    localparam APP_EN = 1'b1;
`else
    localparam APP_EN = 1'b0;
`endif

    //=========================================================================
    // P1 (2026-10-18): SFP2 mode switch (ch0 = J7/SFP A bring-up).
    //   A (default) = no macro, or explicit SFP2_MODE_A=1 (build witness).
    //   B           = SFP2_MODE_B=1 (mirror ch0 RX out of the second port; P3).
    //   P1 only instantiates the switch + the W78[31] mode bit; the A/B
    //   functional fork (rx_merge2 vs mirror) is P2/P3.
    //   Hard gates (elaboration failure, same idiom as g_orph_zw_guard below):
    //     A AND B  -> SFP2_MODE_A_AND_B_CONFLICT (undefined module)
    //     B && !P7B_10G -> SFP2_MODE_B_REQUIRES_P7B_10G (undefined module)
    //=========================================================================
`ifdef SFP2_MODE_A
    localparam SFP2_MODE_A_DEF = 1'b1;
`else
    localparam SFP2_MODE_A_DEF = 1'b0;
`endif
`ifdef SFP2_MODE_B
    localparam SFP2_MODE_B_DEF = 1'b1;
`else
    localparam SFP2_MODE_B_DEF = 1'b0;
`endif
    localparam SFP2_MODE_B_SEL = SFP2_MODE_B_DEF;
    generate
        if (SFP2_MODE_A_DEF && SFP2_MODE_B_DEF) begin : g_sfp2_mode_conflict
            SFP2_MODE_A_AND_B_CONFLICT u_sfp2_mode_conflict();
        end
`ifndef P7B_10G
        if (SFP2_MODE_B_DEF) begin : g_sfp2_mode_b_requires_p7b
            SFP2_MODE_B_REQUIRES_P7B_10G u_sfp2_mode_b_requires_p7b();
        end
`endif
    endgenerate

    //=========================================================================
    // P11 P2-甲: 双板 IP / 双 SFP 数据面 (DUAL_SFP_A)
    //   IP_A = 192.168.100.2 = ch1/J8 = 端口位 0 (现役, 单口默认身份)
    //   IP_B = 192.168.100.4 = ch0/J7 = 端口位 1 (新口)
    //   ⚠️ IP_A_5/IP_B_5 必须在 ifdef 之外 (N-2): udp_split/udp_tx_cfg/
    //      tcp_tx_frame/slow_tx_adp 的参数在两种宏态下都被引用。
    //   硬门 (elaboration 失败, 照 g_orph_zw_guard / g_sfp2_mode_conflict 手法):
    //      DUAL ∧ ¬P7B_10G / ∧SFP2_MODE_B / ∧¬DP_156MHZ / ∧¬APP_MODE
    //=========================================================================
    localparam [31:0] IP_A_5 = 32'hC0A86402;   // 192.168.100.2 = ch1/J8
    localparam [31:0] IP_B_5 = 32'hC0A86404;   // 192.168.100.4 = ch0/J7
`ifdef DUAL_SFP_A
    localparam DUAL_SFP_A_DEF = 1'b1;
`else
    localparam DUAL_SFP_A_DEF = 1'b0;
`endif
    generate
`ifdef DUAL_SFP_A
`ifndef P7B_10G
        if (1'b1) begin : g_dual_requires_p7b
            DUAL_SFP_A_REQUIRES_P7B_10G u_dual_requires_p7b();
        end
`endif
`ifndef DP_156MHZ
        if (1'b1) begin : g_dual_requires_dp
            DUAL_SFP_A_REQUIRES_DP_156MHZ u_dual_requires_dp();
        end
`endif
`ifndef APP_MODE
        if (1'b1) begin : g_dual_requires_app
            DUAL_SFP_A_REQUIRES_APP_MODE u_dual_requires_app();
        end
`endif
        if (SFP2_MODE_B_DEF) begin : g_dual_and_sfp2_b
            DUAL_SFP_A_AND_SFP2_MODE_B_CONFLICT u_dual_and_sfp2_b();
        end
`endif
    endgenerate

    //=========================================================================
    // P11 P3 (2026-10-18): 四配置互斥选择 (设计件 §2.1)
    //   C1 cfg_single / C2 cfg_mirror / C3 cfg_shared / C4 cfg_dual。
    //   一构建恰选一个 C；0 个或 >1 个 = elaboration 硬失败。
    //
    //   ⚠️ 兼容口径 (如实, 与设计件的偏离): **未定义任何 P11_CFG_* 的构建 =
    //   legacy 推断配置** (C1/C3 既有回归构建与全部既有 TB/门走这条; 0 选择
    //   在这些构建里不报错)。**板构建必须定义 `P11_CFG_ENFORCE=1`** —— 该宏
    //   打开后 0 选择 = 硬失败 (`P11_CFG_SELECT_ONE`), 与设计件逐字一致。
    //   `board/build_p7b_ku5p.tcl` 已按 C3 定义 `P11_CFG_C3=1 P11_CFG_ENFORCE=1`;
    //   C4 构建改为 `P11_CFG_C4=1 P11_CFG_ENFORCE=1 P11_DUAL=1`。
    //   G-P3-7 的"0 选择负控"用 `-dP11_CFG_ENFORCE=1` 且不定义 C 来跑。
    //=========================================================================
`ifdef P11_CFG_C1
    localparam P11_CFG_C1_DEF = 1'b1;
`else
    localparam P11_CFG_C1_DEF = 1'b0;
`endif
`ifdef P11_CFG_C2
    localparam P11_CFG_C2_DEF = 1'b1;
`else
    localparam P11_CFG_C2_DEF = 1'b0;
`endif
`ifdef P11_CFG_C3
    localparam P11_CFG_C3_DEF = 1'b1;
`else
    localparam P11_CFG_C3_DEF = 1'b0;
`endif
`ifdef P11_CFG_C4
    localparam P11_CFG_C4_DEF = 1'b1;
`else
    localparam P11_CFG_C4_DEF = 1'b0;
`endif
`ifdef P11_CFG_ENFORCE
    localparam P11_CFG_ENF = 1'b1;
`else
    localparam P11_CFG_ENF = 1'b0;
`endif
`ifdef P11_DUAL
    localparam P11_DUAL_DEF = 1'b1;
`else
    localparam P11_DUAL_DEF = 1'b0;
`endif
    localparam [2:0] P11_CFG_CNT = {2'b0, P11_CFG_C1_DEF} + {2'b0, P11_CFG_C2_DEF} +
                                   {2'b0, P11_CFG_C3_DEF} + {2'b0, P11_CFG_C4_DEF};

    generate
        // ---- 总门: 恰选一个 C (仅 ENFORCE 模式; 见上面兼容口径) ----
        if (P11_CFG_ENF && (P11_CFG_CNT != 3'd1)) begin : g_cfg_select_one
            P11_CFG_SELECT_ONE u_cfg_select_one();
        end
        // ---- 每配置冲突/前置门 (始终生效) ----
        if (P11_CFG_C1_DEF && (SFP2_MODE_A_DEF || SFP2_MODE_B_DEF ||
                               DUAL_SFP_A_DEF || P11_DUAL_DEF)) begin : g_cfg_c1_second
            P11_CFG_C1_CONFLICTS_SECOND_PORT u_cfg_c1_second();
        end
        if (P11_CFG_C2_DEF && !SFP2_MODE_B_DEF) begin : g_cfg_c2_modeb
            P11_CFG_C2_REQUIRES_MODE_B u_cfg_c2_modeb();
        end
        if (P11_CFG_C2_DEF && DUAL_SFP_A_DEF) begin : g_cfg_c2_dual
            P11_CFG_C2_CONFLICTS_DUAL_SFP_A u_cfg_c2_dual();
        end
        if (P11_CFG_C2_DEF && P11_DUAL_DEF) begin : g_cfg_c2_p11dual
            P11_CFG_C2_CONFLICTS_P11_DUAL u_cfg_c2_p11dual();
        end
        if (P11_CFG_C3_DEF && (!SFP2_MODE_A_DEF || !DUAL_SFP_A_DEF)) begin : g_cfg_c3_req
            P11_CFG_C3_REQUIRES_MODE_A_DUAL u_cfg_c3_req();
        end
        if (P11_CFG_C3_DEF && SFP2_MODE_B_DEF) begin : g_cfg_c3_modeb
            P11_CFG_C3_CONFLICTS_MODE_B u_cfg_c3_modeb();
        end
        if (P11_CFG_C3_DEF && P11_DUAL_DEF) begin : g_cfg_c3_p11dual
            P11_CFG_C3_CONFLICTS_P11_DUAL u_cfg_c3_p11dual();
        end
        if (P11_CFG_C4_DEF && (!DUAL_SFP_A_DEF || !SFP2_MODE_A_DEF || !P11_DUAL_DEF)) begin : g_cfg_c4_req
            P11_CFG_C4_REQUIRES_DUAL_SFP_A u_cfg_c4_req();
        end
        if (P11_CFG_C4_DEF && SFP2_MODE_B_DEF) begin : g_cfg_c4_modeb
            P11_CFG_C4_CONFLICTS_MODE_B u_cfg_c4_modeb();
        end
        if (P11_DUAL_DEF && SFP2_MODE_B_DEF) begin : g_p11dual_modeb
            P11_DUAL_AND_SFP2_MODE_B_CONFLICT u_p11dual_modeb();
        end
    endgenerate

    //=========================================================================
    // P11 P3 修复轮 (M-10): `P11_DUAL` 的独立前置硬门。
    //   旧问题: `P11_DUAL` 只在 `P11_CFG_ENFORCE=1` 时被 P11_CFG_C4 的检查
    //   间接约束; 若新构建脚本忘写 `P11_CFG_*`/ENFORCE, 只定义 P11_DUAL 会
    //   **静默落 legacy 分支** (第二口数据面被 `ifdef P11_DUAL` 打开, 但
    //   慢路径/时钟域前提不成立)。这里把 5 条前提写成独立的具名 elaboration
    //   硬门 (未定义模块 ⇒ xelab 失败), 不依赖 P11_CFG_ENFORCE。
    //=========================================================================
`ifdef P11_DUAL
    generate
`ifndef DUAL_SFP_A
        if (1'b1) begin : g_p11dual_requires_dual
            P11_DUAL_REQUIRES_DUAL_SFP_A u_p11dual_requires_dual();
        end
`endif
`ifndef P7B_10G
        if (1'b1) begin : g_p11dual_requires_p7b
            P11_DUAL_REQUIRES_P7B_10G u_p11dual_requires_p7b();
        end
`endif
`ifndef DP_156MHZ
        if (1'b1) begin : g_p11dual_requires_dp
            P11_DUAL_REQUIRES_DP_156MHZ u_p11dual_requires_dp();
        end
`endif
`ifndef APP_MODE
        if (1'b1) begin : g_p11dual_requires_app
            P11_DUAL_REQUIRES_APP_MODE u_p11dual_requires_app();
        end
`endif
`ifndef SFP2_MODE_A
        if (1'b1) begin : g_p11dual_requires_sfp2a
            P11_DUAL_REQUIRES_SFP2_MODE_A u_p11dual_requires_sfp2a();
        end
`endif
    endgenerate
`endif

    // ---- P11 P3: C4 合同常量 (一个 bitstream 一个合同) ----
    //   0x2F/0x31/0x33 = 2 连接合同 (wq_cap = 96KB/2 = 48KB = 0xC000; 2×10G 主判据);
    //   ⭐ 2026-10-27 APP8 = **8 连接合同** (8×12KB = 0x3000; port0 8+0) ——
    //      多连接 app 交付后启用；HLS adv_wnd 同值（P11_HLS_ADV_WND 已接线）。
    //   host 配额寄存器不在 P3 范围。
    localparam integer P11_EXPECTED_CONNS = 8;
    localparam [16:0]  WIN_POOL_5   = 17'h18000;                    // 96KB 单共享池
    localparam [15:0]  WQ_CAP_5     = WIN_POOL_5 / P11_EXPECTED_CONNS; // 8 conns => 0x3000
    localparam [16:0]  PORT_CAP_5   = 17'h18000;                    // 每口上限 = 全池
    // F1 (P11 APP8 v6): ADD 期 TCB rcv_wnd 初值必须与 HLS SYN-ACK 的 adv_wnd 同值。
    //   c4 (P11_HLS_ADV_WND) = WQ_CAP_5（0x34/0x35 = 0x3000；旧 2×48KB 构建 = 0xC000）；
    //   非 c4 = 0xC000（历史值，零回归）。此前 slow_cfg_adp 写死 0xC000 ⇒ 8×12KB 合同
    //   下 opener 首帧可能通告 48KB（REVIEW_V5 F1，阻断级）。
`ifdef P11_HLS_ADV_WND
    localparam [15:0]  RCV_WND_INIT_5 = WQ_CAP_5;
`else
    localparam [15:0]  RCV_WND_INIT_5 = 16'hC000;
`endif

    // ---- P5: 窗口/ring 帽单一来源 (W5) ----
    // 三处必须同值: tcp_tx_frame.RING_CAP (ring 门控帽) = tcb.WIN_CAP (注册窗口
    // 门帽) = app_ctrl.WIN_CAP (app_tx_ready 的窗帽)。原先各自独立字面量,
    // 改一处漏两处就会分叉 — 现在全部由本 localparam 下发。
    // ⭐ P7B-LONGSEND: 0xBFFE(49150) → **0xF000(61440, +25%)**。不变量重算
    //    (真实帧长上界 ≤1508 B/帧; 单帧口径余 2589 B / 双帧复合口径余 1081 B)
    //    见 `_proj_10g/notes/P7B_LONGSEND_DESIGN.md` §2.2 —— 抬帽前**必须**重算它。
    //    功能面只有两处 16 位比较常量 (tcb.WIN_CAP / app_ctrl.WIN_CAP);
    //    tcp_tx_frame.RING_CAP 进 body 但无功能使用 (同源契约, 仍须跟着改)。
    // ⛔ 2026-11-30/12-01 (TX_RING_ALIAS 数据完整性修复, **预注册参数阶梯**):
    //    缺陷 = 重传环 65,536 B 按 seq[15:0] 寻址；旧帽 0xF000(61,440) + 一个 4,096 B
    //    溢出帧 = 恰一圈 ⇒ 重放读到 +65,536 处的新数据（证据 = occ_ab_20261130/
    //    TX_RING_ALIAS_20261130.md；无上行 soak 3/10 次复现）。
    //    阶梯（**每档 = 不同输入**；事前准则 = 取第一个 WNS>0 且 0/0/0 的档）：
    //      C000(49,152) → A000(40,960) → 8000(32,768)。三档的环预算（cap−1 + 2×4,095
    //      < 65,536）余量 = 8,195 / 16,387 / 24,579 B；实测溢出量 = 一个 4,096 B 帧。
    //      ⚠️ rung1(C000) = −0.958 / 10,226 端点；rung2(A000) = −0.469（整族违例）⇒ 归档后进 rung3。
    //    ⚠️ 三档全不过 ⇒ 转根治（关 1 拍陈旧窗 OPEN 漏 / 重放环安全跨度守卫），
    //       不再加档；判据与原始读数 = OPEN_ITEMS §0-100。
    // ⛔⛔ 2026-12-05 R2′ 验证版 (BID 0x53): **恢复旧帽 0xF000 以在缺陷可复现的
    //   配置上验证「发送侧环跨度门」** (tcb.span_ok_r + tcp_tx_frame.SPAN_GUARD_EN;
    //   W57..W60 = 测量仪器)。产品位流仍是 0x4C (WIN_CAP_5 = 0x8000)。
    //   本行不是产品配置。
    localparam [15:0] WIN_CAP_5 = 16'hF000;

`ifndef DEV_USP
    // --- 200MHz IDELAYCTRL 参考钟 (逐字照抄 wrapper_tcp.v) ---
    wire ref200_clk, ref200_clk_raw, ref200_fb, mmcm_ref_locked;
    MMCME2_BASE #(
        .BANDWIDTH("OPTIMIZED"),
        .CLKIN1_PERIOD(20.0),
        .CLKFBOUT_MULT_F(20.0),
        .CLKFBOUT_PHASE(0.0),
        .DIVCLK_DIVIDE(1),
        .CLKOUT0_DIVIDE_F(5.0),
        .CLKOUT0_DUTY_CYCLE(0.5),
        .CLKOUT0_PHASE(0.0),
        .CLKOUT1_DIVIDE(1), .CLKOUT1_DUTY_CYCLE(0.5), .CLKOUT1_PHASE(0.0),
        .CLKOUT2_DIVIDE(1), .CLKOUT2_DUTY_CYCLE(0.5), .CLKOUT2_PHASE(0.0),
        .CLKOUT3_DIVIDE(1), .CLKOUT3_DUTY_CYCLE(0.5), .CLKOUT3_PHASE(0.0),
        .CLKOUT4_DIVIDE(1), .CLKOUT4_DUTY_CYCLE(0.5), .CLKOUT4_PHASE(0.0),
        .CLKOUT5_DIVIDE(1), .CLKOUT5_DUTY_CYCLE(0.5), .CLKOUT5_PHASE(0.0),
        .CLKOUT6_DIVIDE(1), .CLKOUT6_DUTY_CYCLE(0.5), .CLKOUT6_PHASE(0.0),
        .REF_JITTER1(0.010),
        .STARTUP_WAIT("FALSE")
    ) u_mmcm_ref (
        .CLKIN1(fpga_gclk),
        .CLKOUT0(ref200_clk_raw),
        .CLKOUT0B(),
        .CLKOUT1(), .CLKOUT1B(),
        .CLKOUT2(), .CLKOUT2B(),
        .CLKOUT3(), .CLKOUT3B(),
        .CLKOUT4(), .CLKOUT5(), .CLKOUT6(),
        .CLKFBOUT(ref200_fb),
        .CLKFBOUTB(),
        .CLKFBIN(ref200_fb),
        .LOCKED(mmcm_ref_locked),
        .PWRDWN(1'b0),
        .RST(!reset_n)
    );
    BUFG u_bufg_200 (.I(ref200_clk_raw), .O(ref200_clk));

    wire delay_ready;
    (* IODELAY_GROUP = "idelay" *) IDELAYCTRL u_idelayctrl (
        .RDY(delay_ready),
        .REFCLK(ref200_clk),
        .RST(1'b0)
    );

`endif

    // --- P7b: 前端 (FE) 时钟的两个**域别名** (声明在分支之前, 见下面的 assign) ------
    // 默认构建: FE RX 与 FE TX 是**同一个** gmii_clk ⇒ `tx_fe_clk` 逐位等于它 (纯线名,
    //   网表不变 —— 与 dp_clk 别名的同一手法)。
    // P7B_10G:  RX 侧 = PCS 恢复钟 `rx_clk_out_1`; TX 侧 = `tx_mii_clk_1` (两域, 物理无关)。
    wire gmii_clk;      // FE RX 域 (u_mac_rx / u_rxcdc 写侧 / wl_last / gmii_free / 快照 FE 束)
    wire tx_fe_clk;     // FE TX 域 (u_mac_tx / u_txcdc 读侧)
    // P1: ch0 (SFP A / J7) domain aliases — ch0 RX CDR clock / ch0 TX MII clock.
    //   Declared unconditionally (used only inside `ifdef P7B_10G) so that the
    //   four macro combinations never see an implicitly-declared 1-bit net
    //   (project trap 24 / FINDINGS mid-9).
    wire gmii_clk_0;    // ch0 RX 域 = rx_clk_out_0
    wire tx_fe_clk_0;   // ch0 TX 域 = tx_mii_clk_0

    // =====================================================================
    // P7b: 10G 前端 —— 官方 `xxv_ethernet` PCS/PMA 64-bit + 自写 64 位 XGMII MAC
    //----------------------------------------------------------------------
    // 与默认构建的**唯一**结构差别: 前端从 "RGMII → mac_rx_64/mac_tx_64" 换成
    //   "PCS → mac_rx_10g/mac_tx_10g"。`vlan_strip` 及其后的**全部数据面一字未动**
    //   (含 u_rxcdc / u_txcdc 两个异步边界 —— 它们只是换了 FE 侧的时钟源)。
    //
    // 时钟域 (四个, 两两异步; 约束见 board/ku5p_p7b_gt.xdc + ku5p_p7b_cdc.xdc):
    //   · dclk          = 核心板 Y1 100MHz (clk_gen_p6b 的 clk_in_100) → PCS 控制/DRP
    //   · rx_core_clk_1 = PCS `rx_clk_out_1` (CDR **恢复**钟, 156.25MHz) → mac_rx_10g
    //                     + u_rxcdc 的写侧 ⇒ 本文件的 `gmii_clk` **别名到它**
    //   · tx_mii_clk_1  = PCS `tx_mii_clk_1` (QPLL0 派生, 156.25MHz) → mac_tx_10g
    //                     + u_txcdc 的读侧 ⇒ 新增别名 `tx_fe_clk`
    //   · dp_clk        = Y1 经 MMCM ×1.5625 = 156.25MHz (P6b 既有) → 数据面
    //   ⚠️ rx_core_clk 是**恢复**钟 —— 与 tx_mii_clk 同标称频率但物理无关
    //      (P7B_GATE1 §B3 的网表实证 + 该工程 XDC 把它们整组设为 asynchronous)。
    //
    // 通道选择: **channel 1 = X0Y5 = SFP B = J8**。闸 2 的双向实测钉死了
    //   "全系统只有一根 AOC: FPGA J8 ↔ 网卡 enp1s0f1np1" (P7B_GATE2 §2.3)。
    //   channel 0 = X0Y4 = J7 无线 ⇒ 只发常量 IDLE (10GBASE-R 要求连续块流)。
    //
    // 字节序: **镜像在 MAC 内部** (`mac_rx_10g`/`mac_tx_10g` 各做一次纯 8 字节
    //   `bswap`, 见 P7B_MAC_DESIGN §2/§C.2) ⇒ 本 wrapper 侧是 **1:1 直连**,
    //   `xgmii_txd[8l +: 8] ↔ tx_mii_d_1[8l +: 8]` 逐位对接, 无任何变换。
    //
    // ⚠️ `pcs64` 是**两根通道**的核 (与 xxv_loop 闸 1 同配置): 单通道核的 LOC
    //   默认落在 X0Y4 = 无线的那根上, 而两通道核的 LOC 由核内 XDC 钉死
    //   (X0Y4/X0Y5), 已被闸 1/闸 2 反复验证。
    // =====================================================================
`ifdef P7B_10G
    wire [63:0] rx_mii_d_1, tx_mii_d_1;
    wire [7:0]  rx_mii_c_1, tx_mii_c_1;
    wire [63:0] rx_mii_d_0, tx_mii_d_0;
    wire [7:0]  rx_mii_c_0, tx_mii_c_0;
    wire        rx_core_clk_1, tx_mii_clk_1, rx_clk_out_1;
    wire        rx_core_clk_0, tx_mii_clk_0, rx_clk_out_0;
    wire        pcs_user_rx_reset_1, pcs_user_tx_reset_1;
    wire        pcs_user_rx_reset_0, pcs_user_tx_reset_0;
    wire        pcs_rx_reset_0, pcs_tx_reset_0, pcs_rx_reset_1, pcs_tx_reset_1;
    wire        pcs_gtpowergood_0, pcs_gtpowergood_1;
    wire        gt_refclk_out_w, rxrecclkout_0, rxrecclkout_1;
    // PCS 状态 (域**未确证**, 见 P7B_GATE1 §B4: 只有 block_lock 实证在 dclk; 其余
    //   一律按"可能异步"处理 ⇒ 进快照前每位一个 2FF, 见下面的同步块)
    wire        pcs_blk_lock, pcs_rx_status, pcs_hi_ber;
    wire        pcs_rx_localfault, pcs_tx_localfault;
    wire        pcs_framing_err, pcs_framing_err_v;
    wire        pcs_bad_code, pcs_bad_code_v;
    wire        pcs_fifo_error, pcs_valid_ctrl_code;
    wire [7:0]  pcs_rx_error;
    wire        pcs_rx_error_v;
    // ch0 未用的控制/状态
    //   ⚠⚠ **每个输出必须有自己的线** —— 把它们接到同一根 `pcs_ch0_unused`
    //   会让那根线有 ~12 个驱动源 ⇒ opt_design 报
    //     [DRC MDRV-1] Multiple Driver Nets: Net u_pcs/inst/i_pcs64_top_0/stat_rx_status_0
    //     has multiple drivers: ... (本轮实测，建构直接死在 opt_design)
    //   输入端共用一根常量线是合法的 (多个输入端可以同源)。
    wire        pcs_ch0_u_ferr, pcs_ch0_u_ferrv, pcs_ch0_u_rlf, pcs_ch0_u_blk;
    wire        pcs_ch0_u_vcc, pcs_ch0_u_status, pcs_ch0_u_ber, pcs_ch0_u_bad;
    wire        pcs_ch0_u_badv, pcs_ch0_u_errv, pcs_ch0_u_fifo, pcs_ch0_u_tlf;
    wire [7:0]  pcs_ch0_u_err;
    wire [57:0] pcs_ch0_unused58;
    // PCS 控制域时钟 (clk_gen_p6b.clk_in_100, 驱动点在本块之后) 与 PCS 总复位 ——
    //   两者都**必须在这里先声明** (xvlog 先声明后用; 隐式 1 位网会让 64 位/多比特
    //   连接静默截断, 工程坑 24)。
    wire        clk_in_100;
    wire        sys_reset_p7b;
`ifdef P7B_LAT
    // ---- P7b-LAT: GT DRP 总线线网 (必须在 `u_pcs` **之前**声明 —— 它的端口要用;
    //      隐式 1 位网会让 16/10 位的连接静默截断, 工程坑 24) -------------------
    wire [15:0] drp_do_w   [0:1];
    wire        drp_rdy_w  [0:1];
    wire        drp_en_w   [0:1];
    wire        drp_we_w   [0:1];
    wire [9:0]  drp_addr_w [0:1];
    wire [15:0] drp_di_w   [0:1];
    wire [15:0] drp0_do_r, drp0_addr_r, drp0_evt_r;
    wire [15:0] drp1_do_r, drp1_addr_r, drp1_evt_r;
    wire        drp0_tgl_r, drp0_to_r, drp1_tgl_r, drp1_to_r;
    wire [15:0] lat_drp_req_addr;
    wire [1:0]  lat_drp_req_go;
`endif
    // ---- MAC 的新增观测线 (P7B_MAC_DESIGN §3 的端口表; 名字不同名于 1G 版) ----
    wire [31:0] mrx_stat_rx_words, mrx_stat_rx_pay_bytes, mrx_stat_rx_er_words;
    wire [31:0] mrx_stat_rx_bad_words, mrx_stat_rx_frag, mrx_stat_rx_no_s;
    wire [31:0] mrx_stat_rx_q, mrx_stat_rx_short, mrx_stat_rx_long;
    wire [15:0] mac_rx_10g_last_len;
    wire [3:0]  mrx_dbg_last_tlane;
    wire [1:0]  mrx_dbg_state;
    wire [31:0] mtx_stat_flush_words, mtx_stat_flush_done, mtx_stat_tx_words;
    wire [31:0] mtx_stat_tx_ctrl_char, mtx_stat_tx_short;
    wire [31:0] mtx_stat_tx_idle;          // ⭐ P7B-A7-LINE: 线占空计数 (→ W65)
    wire [15:0] mtx_dbg_last_clen;
    wire [1:0]  mtx_dbg_state;
    // ---- MAC 复位: 板级 reset_n 同步进各自域, 再 AND 核的 `user_*_reset_*` -----
    //   §B3 的施工纪律: RX 用 `user_rx_reset_1` (核的输出, 天然在 RX 恢复域,
    //   把 MAC 的 FSM 与核内状态对齐), TX 用 `user_tx_reset_1` (TX-MII 域)。
    //   ⚠️ 两者由**不同域**的核内逻辑驱动 ⇒ 不能与 reset_n 组合 (会产生跨域组合复位);
    //      reset_n 先各自 2FF 同步进本域, 再在**本域内**相与。
    (* ASYNC_REG = "TRUE" *) reg [2:0] rstn_rx_sr, rstn_tx_sr;
    wire        rx_mac_rst_n, tx_mac_rst_n;
    // ---- MAC 输入的 XGMII 直连 (镜像在 MAC 内部, 本 wrapper 无变换) ----
    // PCS 状态/事件束的**打包结果** (位域定义在采集段, 见那里的逐位注释)
    wire [31:0] pcs_status_bundle, pcs_evt_bundle;

    // ⚠️ PCS socket = 唯一在"仿真 vs 综合"之间换掉的东西 (端口表**逐一相同**):
    //   综合 = 真核 `pcs64` (加密 GT IP, 本工程从未在 xsim 里跑过);
    //   仿真 = `p7b_pcs_stub` (行为级 XGMII 泵, 只造字节流与两个 156.25MHz 钟)。
    //   ⇒ 除这一个实例, MAC / CDC / 数据面 / 快照的接线两边**逐字相同** ——
    //   这正是"ifdef 里的接线错只有真 wrapper 全链门能抓"能成立的前提。
    //   (与 P6B_SIM_CLKGEN 把 MMCM 换成行为级模型是同一个手法。)
`ifdef P7B_SIM_NOPCS
    p7b_pcs_stub u_pcs (
`else
    pcs64 u_pcs (
`endif
        .gt_refclk_p                      (gt_refclk_p),
        .gt_refclk_n                      (gt_refclk_n),
        .sys_reset                        (sys_reset_p7b),
        .dclk                             (clk_in_100),
        // ---- channel 0 = SFP A = X0Y4 = J7 (无线: 只发 IDLE) ----
        .gt_rxp_in_0                      (sfp1_rxp),
        .gt_rxn_in_0                      (sfp1_rxn),
        .gt_txp_out_0                     (sfp1_txp),
        .gt_txn_out_0                     (sfp1_txn),
        .rx_core_clk_0                    (rx_core_clk_0),
        .tx_mii_clk_0                     (tx_mii_clk_0),
        .rx_clk_out_0                     (rx_clk_out_0),
        .txoutclksel_in_0                 (3'b101),
        .rxoutclksel_in_0                 (3'b101),
        .gtwiz_reset_tx_datapath_0        (1'b0),
        .gtwiz_reset_rx_datapath_0        (1'b0),
        .rxrecclkout_0                    (rxrecclkout_0),
        .gtpowergood_out_0                (pcs_gtpowergood_0),
        .rx_reset_0                       (pcs_rx_reset_0),
        .user_rx_reset_0                  (pcs_user_rx_reset_0),
        .rx_mii_d_0                       (rx_mii_d_0),
        .rx_mii_c_0                       (rx_mii_c_0),
        .ctl_rx_test_pattern_0            (1'b0),
        .ctl_rx_data_pattern_select_0     (1'b0),
        .ctl_rx_test_pattern_enable_0     (1'b0),
        .ctl_rx_prbs31_test_pattern_enable_0 (1'b0),
        .stat_rx_framing_err_0            (pcs_ch0_u_ferr),
        .stat_rx_framing_err_valid_0      (pcs_ch0_u_ferrv),
        .stat_rx_local_fault_0            (pcs_ch0_u_rlf),
        .stat_rx_block_lock_0             (pcs_ch0_u_blk),
        .stat_rx_valid_ctrl_code_0        (pcs_ch0_u_vcc),
        .stat_rx_status_0                 (pcs_ch0_u_status),
        .stat_rx_hi_ber_0                 (pcs_ch0_u_ber),
        .stat_rx_bad_code_0               (pcs_ch0_u_bad),
        .stat_rx_bad_code_valid_0         (pcs_ch0_u_badv),
        .stat_rx_error_0                  (pcs_ch0_u_err),
        .stat_rx_error_valid_0            (pcs_ch0_u_errv),
        .stat_rx_fifo_error_0             (pcs_ch0_u_fifo),
        .tx_reset_0                       (pcs_tx_reset_0),
        .user_tx_reset_0                  (pcs_user_tx_reset_0),
        .tx_mii_d_0                       (tx_mii_d_0),
        .tx_mii_c_0                       (tx_mii_c_0),
        .stat_tx_local_fault_0            (pcs_ch0_u_tlf),
        .ctl_tx_test_pattern_0            (1'b0),
        .ctl_tx_test_pattern_enable_0     (1'b0),
        .ctl_tx_test_pattern_select_0     (1'b0),
        .ctl_tx_data_pattern_select_0     (1'b0),
        .ctl_tx_test_pattern_seed_a_0     (pcs_ch0_unused58),
        .ctl_tx_test_pattern_seed_b_0     (pcs_ch0_unused58),
        .ctl_tx_prbs31_test_pattern_enable_0 (1'b0),
        // ---- channel 1 = SFP B = X0Y5 = J8 (唯一连线) ----
        .gt_rxp_in_1                      (sfp2_rxp),
        .gt_rxn_in_1                      (sfp2_rxn),
        .gt_txp_out_1                     (sfp2_txp),
        .gt_txn_out_1                     (sfp2_txn),
        .rx_core_clk_1                    (rx_core_clk_1),
        .tx_mii_clk_1                     (tx_mii_clk_1),
        .rx_clk_out_1                     (rx_clk_out_1),
        .txoutclksel_in_1                 (3'b101),
        .rxoutclksel_in_1                 (3'b101),
        .gtwiz_reset_tx_datapath_1        (1'b0),
        .gtwiz_reset_rx_datapath_1        (1'b0),
        .rxrecclkout_1                    (rxrecclkout_1),
        .gtpowergood_out_1                (pcs_gtpowergood_1),
        .rx_reset_1                       (pcs_rx_reset_1),
        .user_rx_reset_1                  (pcs_user_rx_reset_1),
        .rx_mii_d_1                       (rx_mii_d_1),
        .rx_mii_c_1                       (rx_mii_c_1),
        .ctl_rx_test_pattern_1            (1'b0),
        .ctl_rx_data_pattern_select_1     (1'b0),
        .ctl_rx_test_pattern_enable_1     (1'b0),
        .ctl_rx_prbs31_test_pattern_enable_1 (1'b0),
        .stat_rx_framing_err_1            (pcs_framing_err),
        .stat_rx_framing_err_valid_1      (pcs_framing_err_v),
        .stat_rx_local_fault_1            (pcs_rx_localfault),
        .stat_rx_block_lock_1             (pcs_blk_lock),
        .stat_rx_valid_ctrl_code_1        (pcs_valid_ctrl_code),
        .stat_rx_status_1                 (pcs_rx_status),
        .stat_rx_hi_ber_1                 (pcs_hi_ber),
        .stat_rx_bad_code_1               (pcs_bad_code),
        .stat_rx_bad_code_valid_1         (pcs_bad_code_v),
        .stat_rx_error_1                  (pcs_rx_error),
        .stat_rx_error_valid_1            (pcs_rx_error_v),
        .stat_rx_fifo_error_1             (pcs_fifo_error),
        .tx_reset_1                       (pcs_tx_reset_1),
        .user_tx_reset_1                  (pcs_user_tx_reset_1),
        .tx_mii_d_1                       (tx_mii_d_1),
        .tx_mii_c_1                       (tx_mii_c_1),
        .stat_tx_local_fault_1            (pcs_tx_localfault),
        .ctl_tx_test_pattern_1            (1'b0),
        .ctl_tx_test_pattern_enable_1     (1'b0),
        .ctl_tx_test_pattern_select_1     (1'b0),
        .ctl_tx_data_pattern_select_1     (1'b0),
        .ctl_tx_test_pattern_seed_a_1     (58'd0),
        .ctl_tx_test_pattern_seed_b_1     (58'd0),
        .ctl_tx_prbs31_test_pattern_enable_1 (1'b0),
        .gt_loopback_in_0                 (3'b000),
        .gt_loopback_in_1                 (3'b000),
        .qpllreset_in_0                   (1'b0),
        .ctl_rx_wdt_disable_0             (1'b0),
        .ctl_rx_wdt_disable_1             (1'b0),
        .gt_refclk_out                    (gt_refclk_out_w)
`ifdef P7B_LAT_DRP
        // ---- P7b-LAT: GT DRP 用户口 -------------------------------------
        //   ⚠️⚠️ **本轮默认不定义 `P7B_LAT_DRP`** —— 实测: 只有把 IP 的
        //      `CONFIG.ADD_GT_CNTRL_STS_PORTS` 置 1 才会有这 16 个端口, 而置 1
        //      会**同时**放出每通道 45 个必须显式驱动的 GT 控制输入
        //      (txprecursor/txdiffctrl/txpmareset/...); 不驱动 ⇒ `opt_design`
        //      硬失败 `ERROR: [Opt 31-67] ... GTYE4_CHANNEL_PRIM_INST_i_3`
        //      (2026-09-30 两次构建实测复现)。那些端口在 =0 的那版里由**核内
        //      参数**驱动, 取值本仓无权威来源 ⇒ 强行接 0 有改坏 TX 眼图的风险。
        //      取证与建议见 _proj_10g/notes/P7B_LATENCY.md §1.5。
        //   下面这 16 行是"参数置 1 版"的正确接法, 留作下一轮的施工入口。
        ,
        .gt_drpclk_0  (clk_in_100),       // DRP 时钟 = dclk (pcs64_wrapper.v:434)
        .gt_drpclk_1  (clk_in_100),       //            (ch1 同 :956)
        .gt_drprst_0  (1'b0),             // 复位钉 0 (与核内原接法一致)
        .gt_drprst_1  (1'b0),
        .gt_drpdo_0   (drp_do_w[0]),
        .gt_drpdo_1   (drp_do_w[1]),
        .gt_drprdy_0  (drp_rdy_w[0]),
        .gt_drprdy_1  (drp_rdy_w[1]),
        .gt_drpen_0   (drp_en_w[0]),
        .gt_drpen_1   (drp_en_w[1]),
        .gt_drpwe_0   (drp_we_w[0]),
        .gt_drpwe_1   (drp_we_w[1]),
        .gt_drpaddr_0 (drp_addr_w[0]),
        .gt_drpaddr_1 (drp_addr_w[1]),
        .gt_drpdi_0   (drp_di_w[0]),
        .gt_drpdi_1   (drp_di_w[1])
`endif
    );
`ifdef P7B_LAT_DRP
    // ---- P7b-LAT: 两通道的 GT DRP 读事务机 (默认不编 —— 见上面的长注释) ----
    //   ⚠️ 线网声明在**上面** `u_pcs` 之前 (那里是它们的第一处使用点)。
    //   复位: `~sys_reset_p7b` = POR 释放后才跑 (核内 GT 复位序列走完再碰 DRP)。
    wire drp_por_n = ~sys_reset_p7b;
    p7b_lat_drp u_drp0 (
        .clk(clk_in_100), .rst_n(drp_por_n),
        .req_addr(lat_drp_req_addr), .req_go(lat_drp_req_go[0]),
        .drpaddr(drp_addr_w[0]), .drpdi(drp_di_w[0]),
        .drpen(drp_en_w[0]), .drpwe(drp_we_w[0]), .drprst(),
        .drpdo(drp_do_w[0]), .drprdy(drp_rdy_w[0]),
        .out_do(drp0_do_r), .out_addr(drp0_addr_r),
        .out_timeout(drp0_to_r), .out_tgl(drp0_tgl_r), .out_evt(drp0_evt_r)
    );
    p7b_lat_drp u_drp1 (
        .clk(clk_in_100), .rst_n(drp_por_n),
        .req_addr(lat_drp_req_addr), .req_go(lat_drp_req_go[1]),
        .drpaddr(drp_addr_w[1]), .drpdi(drp_di_w[1]),
        .drpen(drp_en_w[1]), .drpwe(drp_we_w[1]), .drprst(),
        .drpdo(drp_do_w[1]), .drprdy(drp_rdy_w[1]),
        .out_do(drp1_do_r), .out_addr(drp1_addr_r),
        .out_timeout(drp1_to_r), .out_tgl(drp1_tgl_r), .out_evt(drp1_evt_r)
    );
`endif
    // ch1 的发射/接收**不由本 wrapper 管**: TX 由 mac_tx_10g 驱动 tx_mii_d/c_1,
    //   RX 由 mac_rx_10g 消费 rx_mii_d/c_1 (下面)。
    //
    // ch0 (= X0Y4 = J7, 无线) 发常量 IDLE 流。
    //   ⚠⚠ 这两行曾被一次编辑**误删** (去重 SFP TX_DIS 的那次)。
    //   无驱动的输出端是合法 Verilog, 而 ch0 又不在任何判据里
    //   ⇒ 没有门报警; 但 Vivado 会把核内那个端口的副本报成
    //   **Driverless net** 并在 opt_design 升级成错:
    //     WARNING: [Opt 31-155] Driverless net .../i_TX_ENCODER/tx_mii_d[36] ...
    //     ERROR:   [Opt 31-67] ... i_TX_ENCODER/is_valid_ctrl[3]_i_3 ... missing I0
    //   修法: 恢复为 `dont_touch` 寄存器 (值不变 = 合法 10GBASE-R idle,
    //   但核看到的是真网而非可被常量折叠的字面量 —— 同一类 LUT 还有
    //   另一条出错路径就是它)。
`ifdef DUAL_SFP_A
    // P11: ch0 TX 有了真 MAC (u_mac_tx_ch0) ⇒ 不再驱动常量 IDLE。
    // L-2: 连"寄存器声明本身"一起包进 ifndef (避免 72 FF 空转), 不只是删 assign。
`else
    (* dont_touch = "true" *) reg [63:0] p7b_ch0_idle_d;
    (* dont_touch = "true" *) reg [7:0]  p7b_ch0_idle_c;
    always @(posedge tx_mii_clk_0) begin
        p7b_ch0_idle_d <= 64'h0707070707070707;   // 全 lane /I/
        p7b_ch0_idle_c <= 8'hFF;
    end
    assign tx_mii_d_0 = p7b_ch0_idle_d;
    assign tx_mii_c_0 = p7b_ch0_idle_c;
`endif

    // --- PCS 总复位 `sys_reset` (高有效) ------------------------------------
    // 配方逐行照抄闸 1 的实测版本 (P7B_GATE1 §B2, 那里 POR 释放后 ~10.5ms 两通道
    //   都起、45ms 内块锁已建立): GT 的复位序列 (powergood → QPLL lock → tx/rx
    //   resetdone) 由**核内 reset controller** 自己走 (INCLUDE_SHARED_LOGIC=1),
    //   用户侧只有这一个入口, **不要**在用户侧造细粒度复位去猜核的时序。
    // ⚠️ 它的最小宽度**未核实**; 10.5ms 是实测够用的值。
    // ⚠️ 仿真 (`P6B_SIM_CLKGEN`) 里把 POR 缩短到 2^4 拍 —— 否则 10.5ms 仿真时间
    //    白白拖死门; 真实构建 (不定义该宏) 仍是 2^20 拍。
`ifdef P6B_SIM_CLKGEN
    localparam P7B_POR_BITS = 4;
`else
    localparam P7B_POR_BITS = 20;
`endif
    // PCS 的 dclk = 100MHz 参考钟缓冲输出 (clk_gen_p6b.clk_in_100, 见下)
    //   ⚠️ **不要把 156.25 喂给 dclk**: 它是 DRP/复位控制域, 快 1.56× 会让复位/DRP
    //      定时器跟着快 (P7B_GATE1 §B5 实测该参数对数据通路无影响但这是它的时基)。
    //   (`clk_in_100` / `sys_reset_p7b` 的**声明**在本块开头 —— 先声明后用)
    reg  [P7B_POR_BITS-1:0] p7b_por_cnt = {P7B_POR_BITS{1'b0}};
    wire                    p7b_por_n   = &p7b_por_cnt;
    always @(posedge clk_in_100) if (!p7b_por_n) p7b_por_cnt <= p7b_por_cnt + 1'b1;
    assign sys_reset_p7b = ~p7b_por_n;

    assign rx_core_clk_1 = rx_clk_out_1;        // 厂商 example 的接法 (自环恢复钟)
    assign rx_core_clk_0 = rx_clk_out_0;
    assign pcs_rx_reset_1 = 1'b0;               // 默认不请求复位核数据通路 (§B3)
    assign pcs_tx_reset_1 = 1'b0;
    assign pcs_rx_reset_0 = 1'b0;
    assign pcs_tx_reset_0 = 1'b0;

    // --- MAC 复位 (两域各自同步; 见文件里 rx_mac_rst_n/tx_mac_rst_n 的声明处注释) ---
    always @(posedge gmii_clk or negedge reset_n) begin
        if (!reset_n) rstn_rx_sr <= 3'b000;
        else          rstn_rx_sr <= {rstn_rx_sr[1:0], 1'b1};
    end
    always @(posedge tx_fe_clk or negedge reset_n) begin
        if (!reset_n) rstn_tx_sr <= 3'b000;
        else          rstn_tx_sr <= {rstn_tx_sr[1:0], 1'b1};
    end
    // `user_rx_reset_1` / `user_tx_reset_1` 都是**高有效** (MAC 端口文档写 rst_n = ~user_*_reset_*)
    assign rx_mac_rst_n = rstn_rx_sr[2] & ~pcs_user_rx_reset_1;
    assign tx_mac_rst_n = rstn_tx_sr[2] & ~pcs_user_tx_reset_1;

    // P1: ch0 RX MAC reset — same discipline as ch1 (reset_n synced into the
    // ch0 RX clock domain, then ANDed with the core's user_rx_reset_0, which is
    // active HIGH). No TX-side synchronizer in P1: ch0 TX stays constant IDLE.
`ifdef P7B_10G
    (* ASYNC_REG = "TRUE" *) reg [2:0] rstn_rx_sr_0;
    always @(posedge gmii_clk_0 or negedge reset_n) begin
        if (!reset_n) rstn_rx_sr_0 <= 3'b000;
        else          rstn_rx_sr_0 <= {rstn_rx_sr_0[1:0], 1'b1};
    end
    wire rx_mac_rst_n_0 = rstn_rx_sr_0[2] & ~pcs_user_rx_reset_0;
`ifdef DUAL_SFP_A
    // P11: ch0 TX MAC reset (照 ch1 纪律: tx_fe_clk_0 域 3 级同步 + 核 user_tx_reset_0 高有效)
    (* ASYNC_REG = "TRUE" *) reg [2:0] rstn_tx_sr_0;
    always @(posedge tx_fe_clk_0 or negedge reset_n) begin
        if (!reset_n) rstn_tx_sr_0 <= 3'b000;
        else          rstn_tx_sr_0 <= {rstn_tx_sr_0[1:0], 1'b1};
    end
    wire tx_mac_rst_n_0 = rstn_tx_sr_0[2] & ~pcs_user_tx_reset_0;
`endif
`endif

    // (SFP TX_DIS 的驱动在**后面**的 PCIE_OBS 段 —— 它用 `pcie_scratch` 做负对照,
    //  而 `pcie_scratch` 的声明在那一块里, xvlog 要求先声明后用)
`else
    // --- RGMII 适配 (实例名 u_rgmii 不可改, XDC generated clock 引用) ---
    // (`gmii_clk` 的**声明**已上移到本段之前的域别名处; 这里只驱动它)
    wire [7:0] e_rxd;
    wire       e_rxdv, e_rxer;
    wire [7:0] e_txd;
    wire       e_txen;
    wire       e_txer;

`ifdef DEV_USP
    util_gmii_to_rgmii_us u_rgmii (     // US+ 零 IDELAY 版 (bank86 HDIO 约束)
`else
    util_gmii_to_rgmii u_rgmii (        // K7 版 (IDELAYE2 10 tap + BUFG(~rxc))
`endif
        .reset          (1'b0),
        .rgmii_td       (phy1_txd),
        .rgmii_tx_ctl   (phy1_txctl),
        .rgmii_txc      (phy1_txc),
        .rgmii_rd_i     (phy1_rxd),
        .rgmii_rx_ctl_i (phy1_rxctl),
        .gmii_rx_clk    (gmii_clk),
        .rgmii_rxc      (phy1_rxc),
        .gmii_txd       (e_txd),
        .gmii_tx_en     (e_txen),
        .gmii_tx_er     (e_txer),
        .gmii_tx_clk    (),
        .gmii_crs       (),
        .gmii_col       (),
        .gmii_rxd       (e_rxd),
        .gmii_rx_dv     (e_rxdv),
        .gmii_rx_er     (e_rxer),
        .speed_selection(2'b10),
        .duplex_mode    (1'b1)
    );
`endif  // P7B_10G

    // --- P7b: 前端 (FE) 时钟的两个**域别名** ---------------------------------
    // 默认构建: FE RX 与 FE TX 是**同一个** gmii_clk ⇒ 两个别名都等于它, 纯线名,
    //   网表逐位不变 (与 dp_clk 别名的同一手法)。
    // P7B_10G:  RX 侧 = PCS 恢复钟 `rx_clk_out_1`; TX 侧 = `tx_mii_clk_1`。
    //   ⇒ `gmii_clk` 这个名字在本文件里继续表示"FE RX 域" (它被 u_mac_rx / u_rxcdc /
    //      wl_last / gmii_free / 快照 FE 束共用, 一处不改), 只有 TX 侧的
    //      u_mac_tx / u_txcdc 读口改挂 `tx_fe_clk`。
    //   ⚠️ 两个声明都放在**这里** (先声明后用: 复位同步器 / wl_last 等都在下面,
    //      而 `gmii_clk` 的驱动点在两个 ifdef 分支里各一个)。
`ifdef P7B_10G
    assign gmii_clk  = rx_clk_out_1;
    assign tx_fe_clk = tx_mii_clk_1;
    // P1: ch0 domain aliases (ch0 RX CDR / ch0 TX MII)
    assign gmii_clk_0  = rx_clk_out_0;
    assign tx_fe_clk_0 = tx_mii_clk_0;
`else
    assign tx_fe_clk = gmii_clk;
    // No P7B front end in this build: tie the aliases to the single FE clock so
    // the nets are never undriven (they have no consumers outside P7B_10G).
    assign gmii_clk_0  = gmii_clk;
    assign tx_fe_clk_0 = gmii_clk;
`endif

    //=========================================================================
    // P6b: 数据面时钟域 (clk_gen_p6b → 156.25MHz) 与**域别名** dp_clk / dp_rst_n
    //-------------------------------------------------------------------------
    // 方案 A (agent_docs/P6B_SPEC §0.1): 前端 `u_rgmii` / `u_mac_rx` / `u_mac_tx` 与 RGMII DDR I/O
    //   **留 125MHz**; `vlan_strip` 及其后**全部**搬到 156.25MHz 数据面域。两个域之间只有
    //   两处异步 FIFO 边界 (RX: u_rxcdc, TX: u_txcdc), 见 agent_docs/P6B_SPEC §2.2。
    //
    // 域别名的写法 (为什么不是把 gmii_clk 逐处换名):
    //   · 默认构建 (K7 各档 / P6a, **无 PCIE_OBS**) 里数据面 == 前端 ⇒ 本处把 dp_clk 别名成
    //     gmii_clk、dp_rst_n 别名成 reset_n ⇒ **整篇 always 语句块只有一份文本**, 两种构建
    //     走同一份源码 (`wire` 别名不产生任何逻辑) ⇒ P4 "K7 各档逐位不变"契约由此落地。
    //   · 极性: clk_gen_p6b 给的是**高有效** rst_dp (异步置位 / 4 拍同步释放)。这里取反成
    //     低有效的 dp_rst_n, 只是为了与既有 `negedge reset_n` 共用同一份文本 —— 与
    //     agent_docs/P6B_SPEC §6.1 的 rst_dp 是同一个信号的两种极性, 逻辑等价。
    //   ⚠️ **FIFO 的两侧复位绝不接 dp_rst_n**: 硬规则见 agent_docs/P6B_SPEC §4.4 —— 两个指针必须在
    //      "同一代"上复位, 所以 u_rxcdc/u_txcdc 的 wr_rst_n/rd_rst_n **都接板级 reset_n**。
    //      `mmcm_locked` 绝不进 FIFO 的复位路径 (dp_rst_n 只喂数据面**功能**逻辑)。
    //=========================================================================
`ifdef DP_156MHZ
`ifdef P6B_SIM_CLKGEN
    localparam SIM_CLKGEN_BYPASS = 1;   // 仿真: 行为级时钟模型 (不等 MMCM 锁定, agent_docs/P6B_SPEC R7)
`else
    localparam SIM_CLKGEN_BYPASS = 0;   // 综合: 真 IBUFDS + BUFG + MMCME4_BASE
`endif
    wire dp_clk;         // 156.25MHz
    wire dp_rst_dp;      // clk_gen_p6b 给的高有效复位 (异步置位 / 同步释放)
    wire mmcm_locked;    // MMCM LOCKED —— 只观测 / 参与复位释放, **不当复位用**
    clk_gen_p6b #(
        .SIM_BYPASS       (SIM_CLKGEN_BYPASS),
        .CLKIN1_PERIOD_NS (10.000),     // 必须与 ku5p_p6b_sysclk.xdc 的 create_clock 同值
        .CLKFBOUT_MULT_F  (12.500),     // VCO = 100/1 * 12.5 = 1250.0 MHz
        .DIVCLK_DIVIDE    (1),
        .CLKOUT0_DIVIDE_F (8.000),      // 1250/8 = 156.25 MHz ⇒ 6.400 ns
        .REF_JITTER1      (0.010)
    ) u_clkgen (
        .clk_p(sys_clk_p), .clk_n(sys_clk_n), .rst_ext(~reset_n),
`ifdef P7B_10G
        .clk_dp(dp_clk), .clk_in_100(clk_in_100), .locked(mmcm_locked), .rst_dp(dp_rst_dp)
`else
        .clk_dp(dp_clk), .clk_in_100(), .locked(mmcm_locked), .rst_dp(dp_rst_dp)
`endif
    );
    // ⚠️ 只接 CLKOUT0 —— 其余输出不接负载 ⇒ 不会多出 5.0–9.0ns 带内的第三个时钟
    //    (agent_docs/P6B_SPEC §8.3 的施工纪律; 本板 RGMII 在 HDIO 且零 IDELAY ⇒ 不需要 IDELAYCTRL
    //     ⇒ 不需要 200MHz)。
    wire dp_rst_n = ~dp_rst_dp;        // 低有效 (与 reset_n 同极性), 见上面极性说明
    // F-3 (2026-10-14): vlan_strip 的"复位后等 SOP"重同步门只在**数据面独立时钟域**的构建里打开。
    //   单域构建里 mac_rx 与 vlan_strip 复位同源同拍 ⇒ mac_rx 复位后必从新前导起步 ⇒ 首个交付字
    //   必是 SOP ⇒ 不需要门; 且默认构建必须逐位等价 (CLAUDE.md「应用接口」的硬合同)。
    localparam VLAN_STRIP_RESYNC = 1'b1;
`else
    // 单域 (默认构建 / P6a): 数据面 = 前端时钟。**与 P6b 之前的网表逐位等价**
    //   (wire 别名无逻辑; dp_rst_n 直接就是 reset_n)。
    wire dp_clk   = gmii_clk;
    wire dp_rst_n = reset_n;
    // F-3 (2026-10-14): 单域构建不设门 (mac_rx 与 vlan_strip 复位同源同拍, 见双域支的说明)。
    localparam VLAN_STRIP_RESYNC = 1'b0;
`ifdef PCIE_OBS
    // 单域构建里没有 MMCM ⇒ "锁定"恒真: 快照段 (PCIE_OBS) 的 W25 与 SNAP_STATUS[6] 仍要
    // 有一根线可读 (对抗审查 F1: 两个宏的四种组合都要能编过)。
    wire mmcm_locked = 1'b1;
`endif
`endif

    // ---- P4b-7-P6-P6b 线上帧长计数器 (gmii_clk 域; diag18 重写 — 原 phy1_rxc
    //      域版本废除: 新时钟域 + 异步复位扇出是 diag17 HLS 死亡的头号嫌疑,
    //      且 RGMII RX_CTL 信息本就存在于 u_rgmii 输出的 e_rxdv, 无需再开域) ----
    // 判别器: 快照行 WL 字段 = 异常触发帧的线上字节数 —
    //   WL≈66   => PC/网卡真的只发来 66 字节短帧 (协议栈/NIC 侧);
    //   WL≈1518 => 线上是整帧, 帧中段字节被 RGMII 桥/mac_rx 路径吞掉 (FPGA 侧)。
    // 原理: GMII rx_dv 高电平持续时间 = 线上整帧 (含前导/SFD/FCS), 每 gmii 拍
    // 1 字节 (125MHz 字节流) — 直接累计高拍数即字节数, 无乘 8/无 CDC。
    reg [15:0] wl_cnt;        // 帧内累计 (rx_dv 高拍数 = 线上字节数)
    reg [15:0] wl_last;       // 完整帧线上字节数 (rx_dv 落沿锁存, 帧间保持)
`ifdef P7B_10G
    // P7b: 前端没有 GMII `rx_dv` ⇒ 这个"线上字节数"判别器的**等价来源**是
    //   `mac_rx_10g.dbg_rx_last_len` (最近交付帧的线上长度, 含 FCS) —— 口径相同
    //   (都是"整帧的线上字节数"), 且它在同一个 gmii_clk (= rx_core_clk) 域里。
    //   仍走寄存器 (快照束的 `din_b` 必须是寄存器输出)。
    //   (rx_d1/rx_dv_d1/rx_er_d1 那组 GMII 再寄存是 mac_rx_64 专用 ⇒ P7b 分支不存在)
    always @(posedge gmii_clk or negedge reset_n) begin
        if (!reset_n) begin wl_cnt <= 16'd0; wl_last <= 16'd0; end
        else          begin wl_cnt <= 16'd0; wl_last <= mac_rx_10g_last_len; end
    end
`else
    always @(posedge gmii_clk or negedge reset_n) begin
        if (!reset_n) begin
            wl_cnt <= 16'd0; wl_last <= 16'd0;
        end else begin
            if (e_rxdv) wl_cnt <= wl_cnt + 16'd1;
            else if (wl_cnt != 16'd0) begin        // 帧尾: 锁存整帧字节数
                wl_last <= wl_cnt;
                wl_cnt  <= 16'd0;
            end
        end
    end

    // --- RX 流再寄存一拍 (照抄) ---
    reg [7:0] rx_d1;
    reg       rx_dv_d1, rx_er_d1;
    always @(posedge gmii_clk or negedge reset_n) begin
        if (!reset_n) begin rx_d1<=0; rx_dv_d1<=0; rx_er_d1<=0; end
        else begin rx_d1<=e_rxd; rx_dv_d1<=e_rxdv; rx_er_d1<=e_rxer; end
    end
`endif

    // --- mac_rx_64 → (P6b 异步 FIFO u_rxcdc) → vlan_strip ---
    // ⚠️ P6b 方案 A 的 **RX 异步边界** (agent_docs/P6B_SPEC §2.2/§3.1): u_mac_rx 留在前端 125MHz 域,
    //    它的 64 位 AXIS 输出经 u_rxcdc 跨到 156.25MHz 数据面域。
    //    背压: DP 消费者停 ⇒ u_rxcdc.full (FE 本地: 写指针 vs **同步过来的**读指针) ⇒
    //    u_mac_rx.m_axis_tready=0 ⇒ 其内部 8 深 FIFO 满 ⇒ **整帧丢** (stat_drop++)。这是
    //    rtl/mac_rx_64.v 头注释里已接受的背压合同, 由 W4/W26/W27 归因 (agent_docs/P6B_SPEC §3.4)。
    //    默认构建 (无 PCIE_OBS): FIFO 被**旁路**成纯线名别名 ⇒ 与 P6b 之前逐位等价。
    wire [63:0] rxsrc_tdata;                 // FE 侧 (u_mac_rx 输出)
    wire [7:0]  rxsrc_tkeep;
    wire        rxsrc_tvalid, rxsrc_tready, rxsrc_tlast, rxsrc_tuser, rxsrc_tcrs, rxsrc_terr;
    wire        rx_fifo_full, rx_fifo_empty; // FE 侧 full / DP 侧 empty (探针用)
    // ⚠️ 占用探针**无条件声明** (两个分支各自驱动): 快照段 (PCIE_OBS) 会引用它, 而它的
    //    生产者 (u_rxcdc) 只在双域分支里存在 ⇒ 若声明也放在双域分支里, "有 PCIe 窗口但
    //    单域"的构建会在快照段报 undeclared (对抗审查 F1 那个组合)。
    wire [8:0]  rxcdc_occ_w;                 // u_rxcdc 写域可见占用 (W27 的来源; 见 §7.2 探针)
    wire [31:0] rxcdc_ovf_cnt;               // P7b: u_rxcdc 拒写计数 (**FE = wr_clk 域**)
    // P11 P2-甲 (F-8): `rx_p0_tvalid` 在**两种宏态下都被用** (DP_156MHZ 支无条件赋值,
    //   非 DUAL 支把它别名到 rx_tvalid) ⇒ 声明必须在 ifdef 之外, 否则非 DUAL 构建里
    //   它是**隐式 1 位网** (坑 24; 功能恰好正确但截断面静默)。
    wire        rx_p0_tvalid;
`ifdef DUAL_SFP_A
    // P11 P2-甲: merge 的两路 dp 域输入 (p0 = ch1/u_rxcdc, p1 = ch0/u_rxcdc_ch0)
    wire [63:0] rx_p0_tdata, ch0_dp_tdata;
    wire [7:0]  rx_p0_tkeep, ch0_dp_tkeep;
    wire        rx_p0_tready, rx_p0_tlast, rx_p0_tuser, rx_p0_tcrs, rx_p0_terr;
    wire        ch0_dp_tvalid, ch0_dp_tready, ch0_dp_tlast, ch0_dp_tuser, ch0_dp_tcrs, ch0_dp_terr;
    wire        ch0_fifo_full, ch0_fifo_empty;
    wire [31:0] ch0_rxcdc_ovf;               // ch0 RX FIFO 拒写 (gmii_clk_0 域; W86 高半源)
`else
`ifdef P11_DUAL
    // P11 P3: "P11_DUAL 缺 DUAL_SFP_A" 是非法组合 (P11_CFG_C4_REQUIRES_DUAL_SFP_A /
    // P11_DUAL_REQUIRES...): 这里仍给出声明, 让失败落在 **elaboration 的具名硬门**
    // 而不是 xvlog 的 undeclared (C4 合法配置总带 DUAL_SFP_A; 本支只为报错形态)。
    wire [63:0] rx_p0_tdata, ch0_dp_tdata;
    wire [7:0]  rx_p0_tkeep, ch0_dp_tkeep;
    wire        rx_p0_tready, rx_p0_tlast, rx_p0_tuser, rx_p0_tcrs, rx_p0_terr;
    wire        ch0_dp_tvalid, ch0_dp_tready, ch0_dp_tlast, ch0_dp_tuser, ch0_dp_tcrs, ch0_dp_terr;
    wire        ch0_fifo_full, ch0_fifo_empty;
    wire [31:0] ch0_rxcdc_ovf;
`endif
`endif
    wire [63:0] rx_tdata;                    // DP 侧 (FIFO 输出 → vlan_strip)
    wire [7:0]  rx_tkeep;
    wire        rx_tvalid, rx_tready, rx_tlast, rx_tuser, rx_tcrs, rx_terr;
    wire [31:0] rx_stat_frames, rx_stat_crc_err, rx_stat_drop, rx_stat_bytes;
    wire [31:0] rx_stat_drop_full, rx_stat_drop_partial, rx_stat_orphan_bytes, rx_stat_fifo_ovf;
    wire [31:0] mac_dbg_words_out, cls_dbg_words_in, cls_dbg_words_out;

    wire [63:0] f_tdata;
    wire [7:0]  f_tkeep;
    wire        f_tvalid, f_tready, f_tlast, f_tuser, f_tcrs, f_terr;
    wire [63:0] s_tdata;
    wire [7:0]  s_tkeep;
    wire        s_tvalid, s_tready, s_tlast, s_tuser, s_tcrs, s_terr;
    wire [31:0] cls_stat_fast, cls_stat_slow;
    // P7b: rx_classify v2 新增的 4 个观测 (旧 v1 没有这些输出)
    wire [31:0] cls_dbg_stat_ovf, cls_dbg_stat_route_ovf, cls_dbg_stat_stall_in;
    wire [4:0]  cls_dbg_occ;

`ifdef P7B_10G
    // ---- P7b: 64 位 XGMII MAC (自写, 单元门 252 判据/0 fail) ----
    // ⚠️ **字节序镜像在 MAC 内部** (`mac_rx_10g` 的 `align8` / `mac_tx_10g` 的
    //    `bswap64`, 见 P7B_MAC_DESIGN §2/§C.2) ⇒ 本 wrapper 是 1:1 直连:
    //      `xgmii_rxd[8l +: 8]` ↔ `rx_mii_d_1[8l +: 8]` (lane0 = 帧首字节)
    //    `xgmii_txd[8l +: 8]` ↔ `tx_mii_d_1[8l +: 8]`
    //    判据 (为什么这样接就对): 板上实测的起帧字 = `64'hD5555555555555FB`
    //    ⇒ lane0 = 0xFB = `/S/` 而合同要求 `tdata[63:56]` = 帧首字节 (DA0) (P7B_GATE1 §C.2)。
    mac_rx_10g u_mac_rx (
        .clk            (gmii_clk),
        .rst_n          (rx_mac_rst_n),
        .xgmii_rxd      (rx_mii_d_1),
        .xgmii_rxc      (rx_mii_c_1),
        .m_axis_tdata   (rxsrc_tdata),
        .m_axis_tkeep   (rxsrc_tkeep),
        .m_axis_tvalid  (rxsrc_tvalid),
        .m_axis_tready  (rxsrc_tready),
        .m_axis_tlast   (rxsrc_tlast),
        .m_axis_tuser   (rxsrc_tuser),
        .m_axis_terr    (rxsrc_terr),
        .m_axis_tcrs    (rxsrc_tcrs),
        .stat_frames        (rx_stat_frames),
        .stat_crc_err       (rx_stat_crc_err),
        .stat_drop          (rx_stat_drop),
        .stat_bytes         (rx_stat_bytes),
        // F4 四计数**名称逐字同 1G 版** ⇒ W32..W35 与 C10 守恒律一字不改地继续成立
        .stat_drop_full     (rx_stat_drop_full),
        .stat_drop_partial  (rx_stat_drop_partial),
        .stat_orphan_bytes  (rx_stat_orphan_bytes),
        .stat_fifo_ovf      (rx_stat_fifo_ovf),
        .dbg_stat_words_out (mac_dbg_words_out),
        // ---- P7b 新增: XGMII 层证据 (官方 PCS 的 stat_* 看不见这一层) ----
        .stat_rx_words      (mrx_stat_rx_words),
        .stat_rx_pay_bytes  (mrx_stat_rx_pay_bytes),
        .stat_rx_er_words   (mrx_stat_rx_er_words),
        .stat_rx_bad_words  (mrx_stat_rx_bad_words),
        .stat_rx_frag       (mrx_stat_rx_frag),
        .stat_rx_no_s       (mrx_stat_rx_no_s),
        .stat_rx_q          (mrx_stat_rx_q),
        .stat_rx_short      (mrx_stat_rx_short),
        .stat_rx_long       (mrx_stat_rx_long),
        .dbg_rx_last_len    (mac_rx_10g_last_len),
        .dbg_rx_last_tlane  (mrx_dbg_last_tlane),
        .dbg_rx_state       (mrx_dbg_state)
    );

    // =====================================================================
    // P1 (2026-10-18): ch0 (X0Y4 = J7 = SFP A) RX MAC + fixed 76-bit tap
    //   + a REAL sink (frame/byte counters). ch0 TX stays constant IDLE
    //   (p7b_ch0_idle_d/c above) — P1 does not build a ch0 TX MAC.
    //   The tap contract is byte-for-byte the mac_rx_10g output contract:
    //     {tdata[63:0], tkeep[7:0], tuser, tlast, tcrs, terr} + tvalid/tready
    //   The sink MUST consume the stream: with no load the synthesis could
    //   prune the MAC's FIFO read side -> FIFO fills -> stat_drop (frame count
    //   silently becomes a drop count). The counters below are that load.
    // ---------------------------------------------------------------------
    wire [63:0] ch0_rx_tdata;
    wire [7:0]  ch0_rx_tkeep;
    wire        ch0_rx_tvalid, ch0_rx_tready;
    wire        ch0_rx_tlast, ch0_rx_tuser, ch0_rx_tcrs, ch0_rx_terr;
    wire [31:0] ch0_stat_frames, ch0_stat_crc_err, ch0_stat_drop, ch0_stat_bytes;
    reg  [31:0] ch0_rx_frames, ch0_rx_bytes, ch0_acc_bytes;
    reg  [3:0]  ch0_bcnt;
    integer     ch0_bi;

    always @* begin
        ch0_bcnt = 4'd0;
        for (ch0_bi = 0; ch0_bi < 8; ch0_bi = ch0_bi + 1)
            ch0_bcnt = ch0_bcnt + {3'd0, ch0_rx_tkeep[ch0_bi]};
    end
`ifdef DUAL_SFP_A
    // P11 N-14: ch0 tap 变成 merge 输入 FIFO 的写侧 ⇒ tready = ~full
    //   W79 语义随之 = "被 merge 输入 FIFO 接受的好帧数"; FIFO 满丢帧由 MAC
    //   stat_drop (W82) 计。u_rxcdc_ch0.ovf_cnt(W86 高半) 在 tready 门控下应恒 0。
    assign ch0_rx_tready = ~ch0_fifo_full;
`else
    assign ch0_rx_tready = 1'b1;
`endif

    // Sink counters (W79/W80). Good frame = tlast && tcrs && !terr (FINDINGS
    // mid-16: mac_rx_10g drives tcrs and terr independently). Bytes are
    // accumulated per frame and committed only for a good frame.
    always @(posedge gmii_clk_0 or negedge rx_mac_rst_n_0) begin
        if (!rx_mac_rst_n_0) begin
            ch0_rx_frames <= 32'd0;
            ch0_rx_bytes  <= 32'd0;
            ch0_acc_bytes <= 32'd0;
        end else if (ch0_rx_tvalid && ch0_rx_tready) begin
            ch0_acc_bytes <= ch0_acc_bytes + {28'd0, ch0_bcnt};
            if (ch0_rx_tlast) begin
                if (ch0_rx_tcrs && !ch0_rx_terr) begin
                    ch0_rx_frames <= ch0_rx_frames + 32'd1;
                    ch0_rx_bytes  <= ch0_rx_bytes + ch0_acc_bytes + {28'd0, ch0_bcnt};
                end
                ch0_acc_bytes <= 32'd0;   // good or bad: next frame starts at 0
            end
        end
    end

    mac_rx_10g u_mac_rx_ch0 (
        .clk                (gmii_clk_0),
        .rst_n              (rx_mac_rst_n_0),
        .xgmii_rxd          (rx_mii_d_0),
        .xgmii_rxc          (rx_mii_c_0),
        .m_axis_tdata       (ch0_rx_tdata),
        .m_axis_tkeep       (ch0_rx_tkeep),
        .m_axis_tvalid      (ch0_rx_tvalid),
        .m_axis_tready      (ch0_rx_tready),
        .m_axis_tlast       (ch0_rx_tlast),
        .m_axis_tuser       (ch0_rx_tuser),
        .m_axis_terr        (ch0_rx_terr),
        .m_axis_tcrs        (ch0_rx_tcrs),
        .stat_frames        (ch0_stat_frames),
        .stat_crc_err       (ch0_stat_crc_err),
        .stat_drop          (ch0_stat_drop),
        .stat_bytes         (ch0_stat_bytes)
    );
`ifdef DUAL_SFP_A
    fifo_async #(.WIDTH(76), .DEPTH(256), .FWFT(1), .AW(8)) u_rxcdc_ch0 (
        .wr_clk(gmii_clk_0), .wr_rst_n(reset_n), .wr_en(ch0_rx_tvalid),
        .din({ch0_rx_tdata, ch0_rx_tkeep, ch0_rx_tuser, ch0_rx_tlast, ch0_rx_tcrs, ch0_rx_terr}),
        .full(ch0_fifo_full),
        .rd_clk(dp_clk),   .rd_rst_n(reset_n), .rd_en(ch0_dp_tready),
        .dout({ch0_dp_tdata, ch0_dp_tkeep, ch0_dp_tuser, ch0_dp_tlast, ch0_dp_tcrs, ch0_dp_terr}),
        .empty(ch0_fifo_empty),
        .dbg_wbin(), .dbg_rbin(), .dbg_wgray(), .dbg_rgray(),
        .dbg_occ_w(), .dbg_occ_r(),
        .ovf_cnt(ch0_rxcdc_ovf)
    );
    assign ch0_dp_tvalid = ~ch0_fifo_empty;
`endif
`else
    mac_rx_64 u_mac_rx (
        .clk            (gmii_clk),
        .rst_n          (reset_n),
        .gmii_rxd       (rx_d1),
        .gmii_rx_dv     (rx_dv_d1),
        .gmii_rx_er     (rx_er_d1),
        .m_axis_tdata   (rxsrc_tdata),
        .m_axis_tkeep   (rxsrc_tkeep),
        .m_axis_tvalid  (rxsrc_tvalid),
        .m_axis_tready  (rxsrc_tready),
        .m_axis_tlast   (rxsrc_tlast),
        .m_axis_tuser   (rxsrc_tuser),
        .m_axis_terr    (rxsrc_terr),
        .m_axis_tcrs    (rxsrc_tcrs),
        .stat_frames    (rx_stat_frames),
        .stat_crc_err   (rx_stat_crc_err),
        .stat_drop      (rx_stat_drop),
        .stat_bytes     (rx_stat_bytes),
        // ---- P6b/F4 (2026-09-29): F4 修复新增的 4 个计数器 (前端 125MHz 域) ----
        //   W32/W33 是 C10 守恒律的必需项; W34/W35 是健康位 (W35 结构上恒 0)。
        //   必须**具名连接** (不接也能编译, 但 C10 就判不了)。
        .stat_drop_full     (rx_stat_drop_full),
        .stat_drop_partial  (rx_stat_drop_partial),
        .stat_orphan_bytes  (rx_stat_orphan_bytes),
        .stat_fifo_ovf      (rx_stat_fifo_ovf),
        .dbg_stat_words_out (mac_dbg_words_out)
    );
`endif  // P7B_10G

    // ---- P6b RX 异步 FIFO (W=**76** = 64 data + 8 keep + tuser + tlast + tcrs + terr) ----
    // ⚠️ 对抗审查 F6: 规格书写的 77 是**算术错** (64+8+1+1+1+1 = 76)。77 位端口接 76 位拼接
    //    功能上"良性"(补零), 但回程 `dout` 的 77 位赋给 76 位拼接会**静默截掉最高位** ——
    //    那正是 `rx_tdata[63]` = 每个字的**首字节** ⇒ 全线数据错位。位域顺序 (从 MSB 侧):
    //    {tdata[63:0], tkeep[7:0], tuser, tlast, tcrs, terr}。
    // FWFT=1: 与 fifo_sync/frame_fifo **语义逐条相同** (读侧零改动, 只是 clk → rd_clk)。
    // ⚠️ 深度 256 是从协议算出来的下界之上的取值: 一个 1518B 最大帧 = 190 字 (agent_docs/P6B_SPEC §4.2);
    //    FWFT=1 的读口是组合读 ⇒ 综合**只落 LUTRAM** (rtl/fifo_async.v:82-85) ⇒ 深度翻倍 =
    //    LUTRAM 翻倍, 而"最深停顿无上界"⇒ 弹性没有上界需求 ⇒ 取 256 (硬下界 190 之上)。
    // ⚠️ 两侧复位**都接板级 reset_n** (硬规则, 见 agent_docs/P6B_SPEC §4.4): 指针必须同代复位。
`ifdef DP_156MHZ
    fifo_async #(.WIDTH(76), .DEPTH(256), .FWFT(1), .AW(8)) u_rxcdc (
        .wr_clk(gmii_clk), .wr_rst_n(reset_n), .wr_en(rxsrc_tvalid),
        .din({rxsrc_tdata, rxsrc_tkeep, rxsrc_tuser, rxsrc_tlast, rxsrc_tcrs, rxsrc_terr}),
        .full(rx_fifo_full),
        .rd_clk(dp_clk),   .rd_rst_n(reset_n),
`ifdef DUAL_SFP_A
        .rd_en(rx_p0_tready),
        .dout({rx_p0_tdata, rx_p0_tkeep, rx_p0_tuser, rx_p0_tlast, rx_p0_tcrs, rx_p0_terr}),
`else
        .rd_en(rx_tvalid && rx_tready),
        .dout({rx_tdata, rx_tkeep, rx_tuser, rx_tlast, rx_tcrs, rx_terr}),
`endif
        .empty(rx_fifo_empty),
        .dbg_wbin(), .dbg_rbin(), .dbg_wgray(), .dbg_rgray(),
        .dbg_occ_w(rxcdc_occ_w), .dbg_occ_r(),
        // P7b: `fifo_async.ovf_cnt` 原来**悬空** (agent_docs/P7B_SPEC 点名的观测缺口) ⇒ 接出
        .ovf_cnt(rxcdc_ovf_cnt)
    );
    assign rxsrc_tready = ~rx_fifo_full;   // FE 侧反压 (本地组合, 不跨域)
    assign rx_p0_tvalid = ~rx_fifo_empty;  // FWFT: dout 就是头字
`ifndef DUAL_SFP_A
    assign rx_tvalid    = rx_p0_tvalid;
`endif
`else
    assign rx_tdata = rxsrc_tdata;         // 单域: 纯线名别名 (逐位不变)
    assign rx_tkeep = rxsrc_tkeep;
    assign rx_tuser = rxsrc_tuser;
    assign rx_tlast = rxsrc_tlast;
    assign rx_tcrs  = rxsrc_tcrs;
    assign rx_terr  = rxsrc_terr;
    assign rx_tvalid     = rxsrc_tvalid;
    assign rxsrc_tready  = rx_tready;
    assign rx_fifo_full  = 1'b0;           // 单域无此 FIFO (探针源恒 0)
    assign rx_fifo_empty = 1'b0;
    assign rxcdc_occ_w   = 9'd0;
    assign rxcdc_ovf_cnt = 32'd0;      // 单域: 无此 FIFO (P7b 探针源恒 0)
`endif

`ifdef P11_DUAL
    // ---- P11 P3 (C4): **无 fast merge** —— 每口自己的 vlan/classify/tcp_rx ----
    //   port0 = ch1 (现役链) 直接吃 u_rxcdc 的 fp 域输出; port1 = ch0 走下面
    //   新增的 u_vlan_strip2/u_classify2。设计件 §3.2。
    assign rx_tdata  = rx_p0_tdata;
    assign rx_tkeep  = rx_p0_tkeep;
    assign rx_tuser  = rx_p0_tuser;
    assign rx_tlast  = rx_p0_tlast;
    assign rx_tcrs   = rx_p0_tcrs;
    assign rx_terr   = rx_p0_terr;
    assign rx_tvalid = rx_p0_tvalid;
    assign rx_p0_tready = rx_tready;   // = u_vlan_strip.s_axis_tready
`else
`ifdef DUAL_SFP_A
    // ---- P11 P2-甲: ch0/ch1 帧级合并 (工作保持 RR; STRICT 硬接 0) ----
    //   输出直接替换现役 rx_* 总线 (vlan_strip / rx_classify 零改动)。
    //   每帧末 1 拍重仲裁气泡 (大帧 ~0.5%, 最小帧 8 字 ~11%); merge 无内部丢帧路径。
    //   F-2: TO_CYCLES 半帧看门狗 (停钟/半帧不再连坐另一口; stat_abort 只给门)。
    //        ⭐ 2026-10-18 用户最终裁定: 0x2D 阈值 = 4096 (26.2 µs @156.25MHz; 0xFFFF 方案已否);
    //          模块默认仍 0 (关) ⇒ 其它例化/默认构建零行为变化。
    //   F-19: rst_n 改用板级 `reset_n` —— 与两路输入 FIFO 的 rd 侧同源; 原 dp_rst_n
    //         在 MMCM 失锁重锁时会清 merge 而不清 FIFO 指针 (F-3 同类的新实例)。
    rx_merge2 #(.STRICT(1'b0), .TO_CYCLES(4096)) u_rx_merge (
        .clk(dp_clk), .rst_n(reset_n),
        .p0_tdata(rx_p0_tdata), .p0_tkeep(rx_p0_tkeep), .p0_tvalid(rx_p0_tvalid),
        .p0_tready(rx_p0_tready), .p0_tlast(rx_p0_tlast), .p0_tuser(rx_p0_tuser),
        .p0_tcrs(rx_p0_tcrs), .p0_terr(rx_p0_terr),
        .p1_tdata(ch0_dp_tdata), .p1_tkeep(ch0_dp_tkeep), .p1_tvalid(ch0_dp_tvalid),
        .p1_tready(ch0_dp_tready), .p1_tlast(ch0_dp_tlast), .p1_tuser(ch0_dp_tuser),
        .p1_tcrs(ch0_dp_tcrs), .p1_terr(ch0_dp_terr),
        .m_tdata(rx_tdata), .m_tkeep(rx_tkeep), .m_tvalid(rx_tvalid),
        .m_tready(rx_tready), .m_tlast(rx_tlast), .m_tuser(rx_tuser),
        .m_tcrs(rx_tcrs), .m_terr(rx_terr),
        .stat_frames0(), .stat_frames1(), .stat_out(), .stat_bubble(), .stat_abort()
    );
`endif  // DUAL_SFP_A
`endif  // P11_DUAL

    // --- P4e VLAN 剥离 shim: mac_rx_64 → rx_classify 之间剥单层 802.1Q/1ad
    //     (TPID+TCI = 4 字节左移), 使带 tag 帧在 classify/tcp_rx 眼里就是无 tag
    //     字节布局 (ethertype 回 byte 12-13) — tcp_rx 载荷偏移 54B 无须改动。
    //     MW (mac_rx_64 出词) 计数点在本模块之前, 不受影响; VLAN 帧剥后短 4B
    //     => 出词少 0~1 个 (CW/RW 相应少, 非丢词)。QinQ 剥一层后内层 TPID 仍落
    //     byte 12-13 -> 慢路径 (HLS 支持多层), 本模块不误判。
    //     时序: 非 VLAN 恒 1 拍直通; VLAN 帧 tag 字处 1 拍输出气泡 + 尾字至多
    //     1 拍 S_TAIL (s_axis_tready=0), 由 mac_rx_64 的 8 深 FIFO + IFG 吸收。 ---
    wire [63:0] vs_tdata;
    wire [7:0]  vs_tkeep;
    wire        vs_tvalid, vs_tready, vs_tlast, vs_tuser, vs_tcrs, vs_terr;
    wire [31:0] vlan_stat_stripped;   // 板级观测: UART 帧行未接 (后续可加)
    wire        vlan_dbg;

    vlan_strip #(.RESYNC_EN(VLAN_STRIP_RESYNC)) u_vlan_strip (
        .clk            (dp_clk),
        .rst_n          (dp_rst_n),
        .s_axis_tdata   (rx_tdata),
        .s_axis_tkeep   (rx_tkeep),
        .s_axis_tvalid  (rx_tvalid),
        .s_axis_tready  (rx_tready),
        .s_axis_tlast   (rx_tlast),
        .s_axis_tuser   (rx_tuser),
        .s_axis_tcrs    (rx_tcrs),
        .s_axis_terr    (rx_terr),
        .m_axis_tdata   (vs_tdata),
        .m_axis_tkeep   (vs_tkeep),
        .m_axis_tvalid  (vs_tvalid),
        .m_axis_tready  (vs_tready),
        .m_axis_tlast   (vs_tlast),
        .m_axis_tuser   (vs_tuser),
        .m_axis_tcrs    (vs_tcrs),
        .m_axis_terr    (vs_terr),
        .stat_stripped  (vlan_stat_stripped),
        .dbg_vlan       (vlan_dbg)
    );

    rx_classify u_classify (
        .clk            (dp_clk),
        .rst_n          (dp_rst_n),
        .s_axis_tdata   (vs_tdata),
        .s_axis_tkeep   (vs_tkeep),
        .s_axis_tvalid  (vs_tvalid),
        .s_axis_tready  (vs_tready),
        .s_axis_tlast   (vs_tlast),
        .s_axis_tuser   (vs_tuser),
        .s_axis_tcrs    (vs_tcrs),
        .s_axis_terr    (vs_terr),
        .m_fast_tdata   (f_tdata),
        .m_fast_tkeep   (f_tkeep),
        .m_fast_tvalid  (f_tvalid),
        .m_fast_tready  (f_tready),
        .m_fast_tlast   (f_tlast),
        .m_fast_tuser   (f_tuser),
        .m_fast_tcrs    (f_tcrs),
        .m_fast_terr    (f_terr),
        .m_slow_tdata   (s_tdata),
        .m_slow_tkeep   (s_tkeep),
        .m_slow_tvalid  (s_tvalid),
        .m_slow_tready  (s_tready),
        .m_slow_tlast   (s_tlast),
        .m_slow_tuser   (s_tuser),
        .m_slow_tcrs    (s_tcrs),
        .m_slow_terr    (s_terr),
        .stat_fast      (cls_stat_fast),
        .stat_slow      (cls_stat_slow),
        .dbg_stat_words_in  (cls_dbg_words_in),
        .dbg_stat_words_out (cls_dbg_words_out),
        // ---- P7b: rx_classify v2 的 4 个新增观测 (纯观测, 悬空不影响功能) --------
        //   dbg_stat_ovf/route_ovf 是**自检计数**: 结构上恒 0 (字 FIFO 满 ⇒ 顶背压,
        //   路由队列因 rq_occ ≤ w_occ ≤ 15 < 16 不可能满) —— 一旦非 0 = 有东西被静默丢。
        //   dbg_stat_stall_in = 输入停等拍数; dbg_occ = 字 FIFO 当前占用 (0..16)。
        .dbg_stat_ovf       (cls_dbg_stat_ovf),
        .dbg_stat_route_ovf (cls_dbg_stat_route_ovf),
        .dbg_stat_stall_in  (cls_dbg_stat_stall_in),
        .dbg_occ            (cls_dbg_occ)
    );

    // --- fast 路由: P3 TCP 链 (tcp_rx → tcp_echo → tcp_tx_frame) ---
    wire [63:0] pay_tdata;
    wire [7:0]  pay_tkeep;
    wire        pay_tvalid, pay_tready, pay_tlast;
    wire [1:0]  pay_tuser;
    wire        pay_fend, pay_ferr;
    wire        pay_meta_valid;
    wire [31:0] pay_meta_src_ip;
    wire [15:0] pay_meta_src_port;
    wire [15:0] pay_meta_len;
    wire [3:0]  pay_meta_conn_id;
    wire [31:0] pay_meta_seq;

    wire [63:0] eco_tdata;
    wire [7:0]  eco_tkeep;
    wire        eco_tvalid, eco_tready, eco_tlast;
    wire [3:0]  eco_tid;

    // P4b-7-P6: echo -> tx_frame 流水寄存器总线 (拆 frame_fifo RAMB -> csum 临界路径)
    wire [63:0] eco2_tdata;
    wire [7:0]  eco2_tkeep;
    wire        eco2_tvalid, eco2_tready, eco2_tlast;
    wire [3:0]  eco2_tid;
    wire [76:0] eco2_pack;
    assign {eco2_tkeep, eco2_tlast, eco2_tdata, eco2_tid} = eco2_pack;

    // ---- P5: 新增跨模块线网先声明 (app_ctrl 实例在前引用) ----
    // echo frame_fifo 指针 (P4c: AW=13 -> 14 位含绕回位; app RX 占用换算用)
    // P11 P3: C4 每口 echo = 128KB (AW=14) ⇒ 15 位指针
`ifdef P11_DUAL
    wire [14:0] eco_dbg_fifo_wptr, eco_dbg_fifo_rptr;
`else
    wire [13:0] eco_dbg_fifo_wptr, eco_dbg_fifo_rptr;
`endif
    // ---- P5b C9: 状态行观测源 (两种构建都声明 — 由 tcp_tx_frame 输出驱动,
    //      默认构建无消费者) ----
    wire [31:0] tx_stat_ack_w, tx_stat_ack_drop_w;
    wire [2:0]  tx_dbg_state;   // tcp_tx_frame FSM state (P4/P5 诊断共用)
    wire        tx_port;        // P11: tcp_tx_frame.o_port (PER_CONN_SRC_IP=0 恒 0)
    // ---- P5c-T3 G3: abort fence 线束 (tcp_tx_frame.o_rst_sent -> app_ctrl) ----
    // **两种构建都声明**: u_tcp_tx 在两种构建里都例化 (它的 .o_rst_sent 必须接一
    // 根真网线 — 否则会隐式造出 1 位网线并丢掉高 15 位); 默认构建无消费者
    // (app_ctrl 不存在) ⇒ 仅空置, 与上面 tx_stat_ack_w 同惯例。声明必须在
    // u_app_ctrl / u_tcp_tx 两个实例之前 (P5a 教训: 用前必须声明)。
    wire [15:0] tx_rst_sent;
    //=========================================================================
    // p9 orphan fix (2026-10-17): **前置声明** (坑 #24)
    //   下列线网原先声明在 u_app_ctrl 例化 (下方 ~1279) **之后**, 而 orphan
    //   修复后 u_app_ctrl 要消费它们 ⇒ 必须前置. 不前置 = Verilog 隐式 1 位网
    //   ⇒ 4/16 位总线静默截断 (xvlog 不报, 只有 xelab 10-3091 能抓).
    //=========================================================================
    wire        rx_upd_wr, rx_upd_gnt;
    wire [3:0]  rx_upd_id;
    wire [2:0]  rx_upd_sel;
    wire        rx_ack_obs;
    wire [3:0]  rx_ack_obs_id;
    wire        tx_retx_active;
    wire [3:0]  tx_retx_id_o;
    wire        scfg_busy;
    wire        orphan_cam_clr;
    wire [3:0]  orphan_cam_slot;
    wire        una_adv;
    // una_adv = tcp_rx 授权推进 snd_una 的拍 (upd_sel=2 = ack 推进)
    assign      una_adv = rx_upd_gnt && (rx_upd_sel == 3'd2);
`ifndef APP_MODE
    // 非 APP 构建: u_app_ctrl 不存在 ⇒ 孤儿清 CAM 口恒 0 (mux 不得读 Z)
    assign      orphan_cam_clr  = 1'b0;
    assign      orphan_cam_slot = 4'd0;
`endif
`ifdef APP_MODE
    // P5: app RX 缓冲占用 (echo frame_fifo 字节数; 17 位 = 8192 字 x 8)
    // P11 P3: C4 = 128KB/口 (16384 字) ⇒ 占用 18 位, 饱和到 17 位 (设计件 §4.5)
`ifdef P11_DUAL
    wire [17:0] app_rx_occ_full = {(eco_dbg_fifo_wptr - eco_dbg_fifo_rptr), 3'b0};
    wire [16:0] app_rx_occ = app_rx_occ_full[17] ? 17'h1FFFF : app_rx_occ_full[16:0];
`else
    wire [16:0] app_rx_occ = {(eco_dbg_fifo_wptr - eco_dbg_fifo_rptr), 3'b0};
`endif
    // ---- P5b: 流控闭环跨模块线网 (先声明后使用; u_app_ctrl 在下面几百行) ----
    // ① 窗口纠偏写 (app_ctrl -> TCB 写口第 4 级仲裁)
    wire        fc_upd_wr;
    wire [3:0]  fc_upd_id;
    wire [2:0]  fc_upd_sel;
    wire [31:0] fc_upd_val;
    wire        fc_gnt;
    // ② 窗口更新 ACK 请求 (app_ctrl -> tcp_tx_frame 的 ackq 条目)
    wire        app_wu_req, app_wu_gnt;
    wire [3:0]  app_wu_id;
    wire [31:0] app_wu_val;
    // ③ 状态行 (C9) 观测源
    wire [15:0] app_winq0, app_wu_mark0;
    wire [16:0] app_pool;
    wire [31:0] app_stat_wu, app_stat_pool_exh;
    wire [31:0] app_stat_slot_reuse;   // C18 观测 (未接状态行; 寄存器读 0x9E 可见)
    wire [31:0] app_stat_orphan;       // p9: 孤儿回收提交数 (快照 W75)
    // ---- P11 P3 (C4): 外部共享配额口 (EXT_QUOTA=1; 非 C4 构建由 app_ctrl 忽略) ----
    wire [3:0]  app_winq_rd_id, app_winq_rd_id_ev;
    wire [15:0] app_winq_rd, app_winq_rd_ev;
    // P11 APP8 v6: tcp_echo 每连接 occ 寄存读口 (OCC=0 时输出恒 0)
    wire [16:0] app_occ_rd;
    wire [3:0]  app_occ_rd_id;
    wire        app_quota_rel;
    wire [3:0]  app_quota_rel_slot;
    // 0x2F: win_pool_mgr 的 ev_up 授予完成握手 (EXT_QUOTA=1 时 init 等它)
`ifdef P11_DUAL
    wire        wp_ev_done0, wp_ev_done1;
    wire [3:0]  wp_ev_done_slot0, wp_ev_done_slot1;
`else
    wire        wp_ev_done0 = 1'b0;
    wire        wp_ev_done1 = 1'b0;
    wire [3:0]  wp_ev_done_slot0 = 4'd0;
    wire [3:0]  wp_ev_done_slot1 = 4'd0;
`endif
`endif
    // tcb 组合读口 C (app_ctrl 轮扫源; 默认模式恒读 0 号条目, 无副作用)
    wire [3:0]  rc_id;
    wire [31:0] rc_snd_nxt, rc_snd_una, rc_rcv_nxt;
    wire [15:0] rc_rcv_wnd, rc_snd_wnd;
    wire [3:0]  rc_state;
    // slow_cfg_adp 连接事件源 (ADD 收尾 / DEL state=0 授权拍脉冲 + 保持字段)
    wire        scfg_ev_up, scfg_ev_down;
    wire [3:0]  scfg_ev_slot;
    wire [31:0] scfg_ev_peer_ip;
    wire [15:0] scfg_ev_peer_port;
    wire [47:0] scfg_ev_peer_mac;

    // ---- P5: app 接口 (AXIS 数据面) 连线 ----
    // APP_MODE: echo 输出 (= 零拷贝 app RX) 给 app_pattern 校验器; app TX 经
    // axis_pipe 进 tcp_tx_frame (下面 txin_* 选择)。默认 (未定义 APP_MODE):
    // txin_* = eco2_* / eco2_tready = tcp_tx_frame.s_axis_tready — 与 P4 逐位
    // 相同 (仅是线名重命名)。
    wire [63:0] txin_tdata;
    wire [7:0]  txin_tkeep;
    wire        txin_tvalid, txin_tready, txin_tlast;
    wire [3:0]  txin_tid;
`ifdef APP_MODE
    wire [63:0] app_rx_tdata  = eco2_tdata;
    wire [7:0]  app_rx_tkeep  = eco2_tkeep;
    // P11 APP8 v6 (REVIEW_V5 H-1): 测试专用 RX 停顿 —— 双门。停读期间两侧同时
    // 看不见该字：app 侧 tvalid=0（不消费），echo 侧 tready=0（pipe/FIFO 保持）。
    // 只在 PCIE_OBS ∧ APP_MODE ∧ P11_APP8 生效；其余构建 app_rx_stall 恒 0。
    wire        app_rx_stall;
`ifdef P11_APP8_CDC
    // CDC 构建：raw eco2 进 app_multi8_cdc；tready 由它回驱（stall 在包装内施加，M5）。
    // ⚠️ 这两个名字仍是 **DP 侧**：P8 载荷镜像 (u_mir, dp_clk) 直接 snoop 它们
    //    (V4-07)；app 侧一律走包装内部的 core_rx_*。
    wire        app_rx_tvalid = eco2_tvalid && !app_rx_stall;
    wire        app_rx_tready = eco2_tready;   // 由 CDC 包装驱动（已含 full/stall）
`else
    wire        app_rx_tvalid = eco2_tvalid && !app_rx_stall;
    wire        app_rx_tready;
    assign eco2_tready = app_rx_tready && !app_rx_stall;
`endif
    wire        app_rx_tlast  = eco2_tlast;
    wire [3:0]  app_rx_tid    = eco2_tid;

    wire [63:0] app_tx_tdata, app2_tdata;
    wire [7:0]  app_tx_tkeep, app2_tkeep;
    wire        app_tx_tvalid, app_tx_tready, app_tx_tlast;
    wire        app2_tvalid, app2_tready, app2_tlast;
    wire [3:0]  app_tx_tid, app2_tid;
    wire [76:0] app2_pack;
    assign {app2_tkeep, app2_tlast, app2_tdata, app2_tid} = app2_pack;
    assign txin_tdata  = app2_tdata;
    assign txin_tkeep  = app2_tkeep;
    assign txin_tvalid = app2_tvalid;
    assign txin_tlast  = app2_tlast;
    assign txin_tid    = app2_tid;
    // u_app_pipe 的 m_ready = tcp_tx_frame.s_axis_tready (= txin_tready):
    // 必须由此处驱动 (P5a 复核 W1 — 原先误写成 assign app_tx_tready =
    // app2_tready, 既与 u_app_pipe.s_ready 抢同一根线 (组合自环 DRC),
    // 又让 app 侧 tready 退化成 m_ready (丢了 axis_pipe 的 !m_valid 背压 ⇒
    // 流水寄存器还压着字时 app 再推一个字 = 丢字)。
    assign app2_tready = txin_tready;

    wire [15:0] app_tx_ready;
    // P11 0x39 diagnostics: app_ctrl init-queue overflow / slot mismatch (unconnected until now)
    wire [31:0] app_init_ovf, app_init_mism;
    wire [31:0] a2_init_ovf, a2_init_mism;
    wire [7:0]  app_reg_addr;
    wire        app_reg_wr;
    wire [31:0] app_reg_wdata, app_reg_rdata;
    wire [15:0] app_fin_req, app_rst_req, app_fin_sent;
    wire        app_ev_up, app_ev_down;
    wire [3:0]  app_ev_slot;
    wire        app_close_req;
    wire [3:0]  app_close_id;
    wire [3:0]  app_led;
    wire [31:0] app_tx_bytes, app_tx_frames, app_rx_bytes, app_mismatch;
    // ⭐ P7B-GAP9-TX: app 侧两个停滞计数器 (判别器; 见 _proj_10g/notes/P7B_GAP9_TX_RECALC.md §D)
    //   语义逐字定义 = rtl/app_pattern.v 的计数块 (拍数, 不是事件数)。
    //   ⚠️ 只在 APP_MODE 分支里存在 (app_pattern 的例化) ⇒ 非 APP_MODE 构建必须兜常量
    //      (与 biz_w51..w56 / biz_w61/w62 同一条教训)。
    wire [31:0] app_frmwait_cyc;   // W63 源
    wire [31:0] app_bp_cyc;        // W64 源
    // ⭐ P9 E12 (2026-10-15): 换流门 4 个纯观测计数器 (W71..W74 源)。
    //   语义逐字定义 = rtl/app_pattern.v 的 E12 计数块 (事件数, 不是拍数)。
    //   ⚠️ 只在 APP_MODE 分支里存在 (app_pattern 的例化) ⇒ 非 APP_MODE 构建必须兜常量。
    wire [31:0] app_up_ev;         // W71 源 (app 实收 ev_up 事件数)
    wire [31:0] app_sw_req;        // W72 源 (收尾请求数)
    wire [31:0] app_sw_apply;      // W73 源 (换流应用数)
    wire [31:0] app_up_pend;       // W74 源 (A3 登记数)
    //   (分开声明是刻意的: `check_window.py` 的"已声明"判据与 udpapp_tx_ovf 同款,
    //    只认 `wire [31:0] <name>` 紧邻形式 —— 逗号列表会躲过那条扫描。)
    wire        app_uart_txd;
    // app_ctrl 状态线束 (免跨模块层次引用; 合成器不支持层次引用)
    wire [3:0]  app_c0_state;
    wire [31:0] app_c0_snd_nxt, app_c0_snd_una, app_c0_rcv_nxt;
    wire [15:0] app_c0_rcv_wnd, app_estab_cnt, app_ev_cnt;
    wire [31:0] app_ev_drop;
    // ---- P11_DIAG_SLOT (2026-11-28): 零字节停顿诊断线束 (port0 专用) ----
    wire [15:0] dg_estab_mask, dg_wnd_zero_mask;
    wire [15:0] dg_fin_sent_mask, dg_rst_sent_mask;
    wire [15:0] dg_fin_req_mask, dg_rst_req_mask;
    wire [3:0]  dg_scan_id;
    wire [15:0] dg_init_state;
    wire [31:0] dg_scan_round;
    wire [63:0] dg_tcb_state;        // u_tcb 全槽 state 原始阵列 (port0)
    wire [63:0] dg_tcb2_state;       // u_tcb2 全槽 state 原始阵列 (port1)
`ifndef P11_DUAL
    assign dg_tcb2_state = 64'd0;
`endif
    // 状态写来源粘滞位: {30,31} 语义见下方 stickies 块
    wire [15:0] dg_st1_seen, dg_st0_aft1, dg_st0_fc;
    // P11_DIAG_INST: app 域每实例状态 {act_id[31:0], closing[7:0], fw[7:0], active[7:0]}
    wire [63:0] dg_inst_a;
    reg  [63:0] dg_inst_s0, dg_inst_s1;
    // 每槽"连续 ADD 数" (2 bit 饱和; 2 = 两次 ADD 之间无 DEL ⇒ 槽复用/碰撞)
    wire [31:0] dg_add_run;
`ifndef APP_MODE
    // 非 APP_MODE 构建没有 u_app_ctrl ⇒ 常量占位 (这些线只在 P11_DIAG_SLOT 下被消费)
    assign dg_estab_mask = 16'd0;  assign dg_wnd_zero_mask = 16'd0;
    assign dg_fin_sent_mask = 16'd0; assign dg_rst_sent_mask = 16'd0;
    assign dg_fin_req_mask = 16'd0;  assign dg_rst_req_mask = 16'd0;
    assign dg_scan_id = 4'd0; assign dg_init_state = 16'd0; assign dg_scan_round = 32'd0;
`endif

    // =====================================================================
    // P5d H-fix: 接受裕度 ACC_MARGIN 按 ESTAB 连接数**动态缩**
    // ---------------------------------------------------------------------
    //   [C12 绑定行] N<=2 (单/双连接门与板级默认配置) 时 .ACC_MARGIN = 16'd4096
    //   —— 即旧常量的值, 逐位零回归。N>=3 的动态值见下表 (新门 sim/p5d_multi
    //   独立断言 + 负向对照; 本行是 tools/gen_stim_p5_adv.py 的 check_phys_margin
    //   文本解析目标, 勿删勿改数值 —— 它明令"解析失败 = FAIL"且不在允许改动清单内)。
    //
    // [为什么] N 条连接共享**同一个**零拷贝 frame_fifo (tcp_echo) ⇒ 物理界:
    //     Σwinq + N*ACC_MARGIN + Δ(2816) + U(1518) + SEG_MAX(1500) <= FIFO 字节数
    //   各项来源:
    //     Σwinq    <= 该口的预配额之和 (P3 C4: 共享池 96KB, 单口上限 96KB)
    //     Δ = 2816 = ackq 深 x 每 ACK 帧拍数 x 到达率 (规格 C1b 的 1G Δ 上界)
    //     U = 1518 = 未判定帧 (54 + 1460 + 4)
    //     SEG_MAX = 1500 = 一个段可整段被接受 (win_ok 只看段起始 seq ⇒ 越界量 <= plen-1)
    //
    //   [64KB 时代 (单口默认构建)] FIFO = 65536:
    //     N*ACC_MARGIN <= 65536 - 49152 - 2816 - 1518 - 1500 = **10550**
    //     ⇒ ACC_MARGIN <= 10550/N:  N=1/2/3 ⇒ 10550 / 5275 / **3516**
    //     (旧实现硬传 4096: N=3 时 3*4096 = 12288 > 10550 ⇒ 超 **1738 B**)
    //
    //   [P3 C4: 每口 128KB echo (rtl/tcp_echo.v D=16384/AW=14), 池 96KB]
    //     FIFO = 131072; Σwinq(单口) <= 96KB = 98304
    //     ⇒ N*ACC_MARGIN <= 131072 - 98304 - 5834 = **26934**
    //     ⇒ 上表 (N<=2: 4096 / N=3: 3516 / N>=4: 3328) 在 N 到 8 时仍成立:
    //       8*3328 = 26624 <= 26934 (余 **310 B**) —— 但**前提是 margin 用本口的
    //       ESTAB 数**. 旧实装 port1 的 tcp_rx2 共用 port0 的 app_estab_cnt:
    //       8+0 分布下 port0 ESTAB=0 ⇒ margin=4096 ⇒ 8*4096 = 32768 > 26934,
    //       物理预算 136,906 B > 131,072 B (超 5,834 B) ⇒ frame_fifo 溢出丢帧。
    //       ⇒ P3 修复轮 (H-3): port0 用 acc_margin_eff  (app_estab_cnt),
    //          port1 用 acc_margin_eff1 (a2_estab_cnt), 各自独立。
    //
    // [下界钳位] ACC_MARGIN >= 3328 = Δ(2816) + 512 余量。低于它 = 接受界覆盖不了
    //   通告漂移 ⇒ 对端按旧右沿合法发出的段被判窗外 ⇒ 静默丢弃 + 等 200ms RTO
    //   (C16-修订 要消掉的板级病理, 实测漂移最大 308B)。10550/N < 3328 即 N>=4 时
    //   钳到 3328 —— **本设计的支持包线就是 N<=3** (HLS MAX_TCP_CONN=3; 且 N>=4 时
    //   N*3328 = 13312 > 10550 ⇒ 物理界与漂移下界不可能同时满足, 不是本 fix 能救的)。
    //
    // [为什么查表 + 寄存器, 不做除法] acc_wnd = ra_rcv_wnd + ACC_MARGIN 直接进
    //   tcp_rx **w5 拍的关键判据** (win_ok -> acc/ackresp/drop)。32 位除法或多级
    //   比较串进去就是又一条长组合链 (P5b 坑 12: 组合算术串链 = WNS -3.089 的教训)。
    //   这里: 输入只有 ESTAB 数 (app_ctrl.dbg_estab_cnt, 每 256 拍刷新一次, 本身
    //   就是 c_state[] 的与); 表只有 3 项 (N<=2 / N=3 / N>=4) ⇒ 一级 LUT;
    //   输出再**打一拍寄存器**才进 tcp_rx ⇒ 接受界只多一个加法器输入 (常量变寄存器
    //   输入), 不加深 win_ok 链。引脚/参数都不新增 (0 新顶层端口)。
    // 动态缩的语义边界: 连接数变化 → 裕度在 1 拍内跟着变; 已通告的窗口不受影响
    //   (本裕度只放宽**接受判据**, 不改变通告值 ⇒ 与 D4 的"窗口不可撤销"无冲突)。
    // =====================================================================
    function [15:0] acc_margin_of;
        input [4:0] n;                      // ESTAB 连接数 (0 按 1 处理)
        begin
            if (n <= 5'd2)      acc_margin_of = 16'd4096;   // min(4096, 10550/n) = 4096
            else if (n == 5'd3) acc_margin_of = 16'd3516;   // 10550/3 = 3516.67 -> 3516
            else                acc_margin_of = 16'd3328;   // 10550/n < 3328 ⇒ 钳下界
        end
    endfunction
    wire [4:0]  acc_margin_n   = (app_estab_cnt[4:0] == 5'd0) ? 5'd1 : app_estab_cnt[4:0];
    reg  [15:0] acc_margin_eff;
    always @(posedge dp_clk or negedge dp_rst_n) begin
        if (!dp_rst_n) acc_margin_eff <= 16'd4096;   // 复位 = N<=2 值 (零回归)
        else           acc_margin_eff <= acc_margin_of(acc_margin_n);
    end

`ifdef P11_DUAL
    // ---- P3 (H-3): port1 的接受裕度必须用**本口**的 ESTAB 数 ----
    //   a2_estab_cnt 由 u_app_ctrl2.dbg_estab_cnt 驱动 (C4 支), 这里提前声明
    //   (u_tcp_rx2 例化在 u_app_ctrl2 之前; xvlog 要求先声明后用)。
    wire [15:0] a2_estab_cnt;
    wire [4:0]  acc_margin_n1  = (a2_estab_cnt[4:0] == 5'd0) ? 5'd1 : a2_estab_cnt[4:0];
    reg  [15:0] acc_margin_eff1;
    always @(posedge dp_clk or negedge dp_rst_n) begin
        if (!dp_rst_n) acc_margin_eff1 <= 16'd4096;  // 复位 = N<=2 值 (零回归)
        else           acc_margin_eff1 <= acc_margin_of(acc_margin_n1);
    end
    // 表自检 (仿真期): 8+0 分布 (port0 ESTAB=0) 下 port1 的 margin 必须 = 3328。
    //   构建门 (gates/sim/run_accmargin_gate.bat) 断言本行 + 端口接法文本。
    //   (只用 $display: 综合器对 initial/$error 的支持不一; 门判据 = 必须出现 OK 行,
    //    表错时只打 FAIL ⇒ 门 findstr 失败, 同样是硬失败且无综合风险)
    initial begin
        if (acc_margin_of(5'd8) != 16'd3328)
            $display("P11_ACC_MARGIN_SELFCHK FAIL n8=%0d (want 3328)",
                     acc_margin_of(5'd8));
        else
            $display("P11_ACC_MARGIN_SELFCHK OK n0=%0d n1=%0d n8=%0d",
                     acc_margin_of(5'd0), acc_margin_of(5'd1), acc_margin_of(5'd8));
    end
`endif

    // ⛔<< 警告 (对抗审查轮加, 2026-10-09 P7B-LONGFLOW): **TX_BYTES 必须保持无符号** >>
    //   `rtl/app_pattern.v:619` 的 `seg_len <= (TX_BYTES > {20'b0, TX_SEGSZ}) ? TX_SEGSZ : TX_BYTES[11:0]`
    //   依赖它是**无符号** 32 位参数 (`parameter [31:0] TX_BYTES`, app_pattern.v:27)。
    //   若日后有人把它声明成 `integer` / 加 `$signed()` / 改用 `-sv` 带符号参数 ⇒ 高频值
    //   (如长流臂的 `32'hFFFFFFFF`) 会被当 **−1** ⇒ 比较失败 ⇒ `seg_len <= TX_BYTES[11:0] = 12'hFFF = 4095`
    //   ⇒ 首帧超 `PLEN_MAX(1500)` 被**整帧中止** + 载荷图案整段偏移 4095 B (线上失配)。
    //   ⇒ 本参数改值可以, **改符号性不行** (要改先读这条)。
    // ⭐ P7B-LONGSEND: `.TX_CONTINUOUS(1'b1)` = 本刀唯一打开的连续模式开关
    //   (会话永不结束 ⇒ 只由对端 FIN/复位结束; 见 P7B_LONGSEND_DESIGN.md §1.7)。
    //   ⚠️ 其余全部例化点 (含 sim/ 下 71 个镜像件) 不传该参数 ⇒ 默认 1'b0 ⇒ 逐位不变。
    //   ⚠️ `.TX_BYTES` 必须非 0 (连续模式的非法配置 = 0; 设计件 §1.3①)。
`ifdef P11_APP8
`ifdef P11_APP8_CDC
    // ===== P11 APP8 CDC: 8×app 独立时钟域（DESIGN v4；0x36/0x37）=====
    //   只在 P11_APP8_CDC 构建启用；P11_APP8 但未定义 CDC 时走下面的原路径（逐字保留）。
    wire        clk_app, locked_app, rst_app;
    wire        app_rst_n = ~rst_app;          // app_clk_gen 输出高有效
    wire [31:0] app_cdc_status;

    app_clk_gen u_appclkgen (
        .clk_in_100 (clk_in_100),
        .rst_ext    (~reset_n),
        .clk_app    (clk_app),
        .locked_app (locked_app),
        .rst_app    (rst_app)
    );

    app_multi8_cdc #(.TX_BYTES(32'h0FFFFFFF), .TX_SEGSZ(12'd1460),
                     .TX_CONTINUOUS(1'b1), .TX_SWCLOSE(1'b1)) u_app (
        .dp_clk         (dp_clk),
        .dp_rst_n       (dp_rst_n),
        .reset_n        (reset_n),
        .app_clk        (clk_app),
        .app_rst_n      (app_rst_n),
        .locked_app     (locked_app),
        .ev_up          (app_ev_up),
        .ev_down        (app_ev_down),
        .ev_slot        (app_ev_slot),
        .m_tdata        (app_tx_tdata),
        .m_tkeep        (app_tx_tkeep),
        .m_tvalid       (app_tx_tvalid),
        .m_tready       (app_tx_tready),
        .m_tlast        (app_tx_tlast),
        .m_tid          (app_tx_tid),
        .app_tx_ready   (app_tx_ready),
        .close_req      (app_close_req),
        .close_id       (app_close_id),
        .rx_tdata       (eco2_tdata),
        .rx_tkeep       (eco2_tkeep),
        .rx_tvalid      (eco2_tvalid),
        .rx_tready      (eco2_tready),
        .rx_tlast       (eco2_tlast),
        .rx_tid         (eco2_tid),
        .rx_stall       (app_rx_stall),
        .stat_tx_bytes  (app_tx_bytes),
        .stat_tx_frames (app_tx_frames),
        .stat_rx_bytes  (app_rx_bytes),
        .stat_mismatch  (app_mismatch),
        .stat_frmwait_cyc(app_frmwait_cyc),
        .stat_bp_cyc     (app_bp_cyc),
        .stat_up_ev      (app_up_ev),
        .stat_sw_req     (app_sw_req),
        .stat_sw_apply   (app_sw_apply),
        .stat_up_pend    (app_up_pend),
        .stat_close_pend_max (),
        .led             (app_led),
        .cdc_status      (app_cdc_status),
        .dbg_inst_a      (dg_inst_a)        // P11_DIAG_INST (app 域)
    );
`else
    // P11 APP8 (2026-10-27): 8 连接 app —— 8x app_pattern + 帧级 mux/demux/close 仲裁。
    //   只在 P11_APP8 构建里启用；默认（未定义）走下面的原单实例路径（逐字不变）。
    app_multi8 #(.TX_BYTES(32'h0FFFFFFF), .TX_SEGSZ(12'd1460),
                  .TX_CONTINUOUS(1'b1), .TX_SWCLOSE(1'b1)) u_app (
        .clk            (dp_clk),
        .rst_n          (dp_rst_n),
        .ev_up          (app_ev_up),
        .ev_down        (app_ev_down),
        .ev_slot        (app_ev_slot),
        .m_tdata        (app_tx_tdata),
        .m_tkeep        (app_tx_tkeep),
        .m_tvalid       (app_tx_tvalid),
        .m_tready       (app_tx_tready),
        .m_tlast        (app_tx_tlast),
        .m_tid          (app_tx_tid),
        .app_tx_ready   (app_tx_ready),
        .close_req      (app_close_req),
        .close_id       (app_close_id),
        .rx_tdata       (app_rx_tdata),
        .rx_tkeep       (app_rx_tkeep),
        .rx_tvalid      (app_rx_tvalid),
        .rx_tready      (app_rx_tready),
        .rx_tlast       (app_rx_tlast),
        .rx_tid         (app_rx_tid),
        .i_bad_frame    (128'd0),
        .stat_tx_bytes  (app_tx_bytes),
        .stat_tx_frames (app_tx_frames),
        .stat_rx_bytes  (app_rx_bytes),
        .stat_mismatch  (app_mismatch),
        .active         (),
        .act_id         (),
        .done           (),
        .dbg_lfsr       (),
        .led            (app_led),
        .stat_frmwait_cyc(app_frmwait_cyc),
        .stat_bp_cyc     (app_bp_cyc),
        .stat_up_ev      (app_up_ev),
        .stat_sw_req     (app_sw_req),
        .stat_sw_apply   (app_sw_apply),
        .stat_up_pend    (app_up_pend),
        .stat_arb_frames (),
        .stat_rx_orphan_frames(),
        .stat_rx_orphan_bytes (),
        .stat_close_pend_max  (),
        .dbg_inst_mismatch    ()
    );
`endif
`else
    app_pattern #(.TX_BYTES(32'h0FFFFFFF), .TX_SEGSZ(12'd1460),
                  .TX_CONTINUOUS(1'b1),
                  // ⭐ P7B-GAP9-TX: 尾字 carry (整字网 1 拍出尾字; 默认关 ⇒ 其余例化不变)。
                  //   本构建打开它 (app 单独 190 → 186 拍/帧) + 两个新计数器进快照 (W63/W64)。
                  //   设计件 = _proj_10g/notes/P7B_GAP9_TX_RECALC.md §B.2
                  // ⛔ 2026-10-10 (P7B-A7 构建 D): **退回 1'b0** —— 构建 C 的板级验收
                  //   结论 = 零收益 (高码率档 fps 中位 784,742 vs 负对照 785,558 = −0.104%;
                  //   两臂区间峰值同为 802.7–802.8k fps), 却把 WNS 从 A 的 +0.021 (0.33%)
                  //   吃到 +0.006 (0.094%) ⇒ 不吃这一刀。退回后 app 的数据通路回到 A 臂
                  //   那个已验证的状态 (锚 = `frozen/app_pattern_rev0e804099.v` +
                  //   `run_cont_gate.bat` 的 A vs G 实证; 参数语义的臂覆盖 =
                  //   `run_tailcarry_gate.bat` 的 ARM B = P7B_10G + carry 关)。
                  //   `rtl/app_pattern.v` 里的参数与实现**一字未动** (参数仍在, 默认 1'b0)。
                  .TX_TAILCARRY(1'b0),
                  // ⭐ P9 (2026-10-15): 换流门 (close-out-then-switch; 设计件 =
                  //   _proj_10g/notes/p9_fix_upok_design_20261014/DESIGN_v2r3.md)。
                  //   1 = 同槽新连接事件改走"先收尾后换流" ⇒ 新会话的图案复位
                  //   (`app_pattern.v` 换流块的 tx_lfsr<=SEED) 落在 active=0 的拍上,
                  //   不再被同拍装配写覆盖 (P-3 类 "复位被静默丢掉" ⇒ 对端整条相位错)。
                  //   默认 1'b0 ⇒ 其余全部例化点 (含 sim/ 下的镜像件) 逐位不变。
                  .TX_SWCLOSE(1'b1)) u_app (
        .clk            (dp_clk),
        .rst_n          (dp_rst_n),
        .ev_up          (app_ev_up),
        .ev_down        (app_ev_down),
        .ev_slot        (app_ev_slot),
        .m_tdata        (app_tx_tdata),
        .m_tkeep        (app_tx_tkeep),
        .m_tvalid       (app_tx_tvalid),
        .m_tready       (app_tx_tready),
        .m_tlast        (app_tx_tlast),
        .m_tid          (app_tx_tid),
        .app_tx_ready   (app_tx_ready),
        .close_req      (app_close_req),
        .close_id       (app_close_id),
        .rx_tdata       (app_rx_tdata),
        .rx_tkeep       (app_rx_tkeep),
        .rx_tvalid      (app_rx_tvalid),
        .rx_tready      (app_rx_tready),
        .rx_tlast       (app_rx_tlast),
        .rx_tid         (app_rx_tid),
        .i_bad_frame    (16'd0),          // 故障注入仅 TB 用 (板级恒关)
        .stat_tx_bytes  (app_tx_bytes),
        .stat_tx_frames (app_tx_frames),
        .stat_rx_bytes  (app_rx_bytes),
        .stat_mismatch  (app_mismatch),
        .active         (),
        .act_id         (),
        .done           (),
        .dbg_lfsr       (),
        .led            (app_led),
        .stat_frmwait_cyc (app_frmwait_cyc),   // W63: frm_wait 拍数 (窗口/信用停顿)
        .stat_bp_cyc      (app_bp_cyc),        // W64: pw_valid && !m_tready 拍数 (帧器背压)
        // ⭐ P9 E12 (2026-10-15): 换流门 4 个纯观测计数器 (W71..W74)
        .stat_up_ev       (app_up_ev),         // W71: app 实收 ev_up 事件数
        .stat_sw_req      (app_sw_req),        // W72: 收尾请求数 (ev_same_act)
        .stat_sw_apply    (app_sw_apply),      // W73: 换流应用数 (sw_apply)
        .stat_up_pend     (app_up_pend)        // W74: A3 登记数 (ev_other_act)
    );
`endif

    axis_pipe #(.W(77)) u_app_pipe (
        .clk            (dp_clk),
        .rst_n          (dp_rst_n),
        .s_data         ({app_tx_tkeep, app_tx_tlast, app_tx_tdata, app_tx_tid}),
        .s_valid        (app_tx_tvalid),
        .s_ready        (app_tx_tready),
        .m_data         (app2_pack),
        .m_valid        (app2_tvalid),
        .m_ready        (app2_tready)
    );

    wire        ho_fire_p0;
    wire [3:0]  ho_slot_p0;
    app_ctrl #(
        .WIN_CAP(WIN_CAP_5),
        // P11 P3: C4 = 外部共享配额 (win_pool_mgr 唯一属主); 其它配置 = 内部池
        .EXT_QUOTA(P11_DUAL_DEF),
        // p9 orphan fix: 6 参数 (板构建默认启用; p5wrapper 基线门显式 0/0)
        .ORPHAN_EN(ORPHAN_EN_5),
        .ORPHAN_LIM(ORPHAN_LIM_5),
        .ORPHAN_TICK_BITS(ORPHAN_TICK_BITS_5),
        .ORPHAN_ZW_EN(ORPHAN_ZW_EN_5),
        .ORPHAN_ZW_LIM(ORPHAN_ZW_LIM_5),
        .ORPHAN_ZW_TICK_BITS(ORPHAN_ZW_TICK_BITS_5),
        // R1 半开老化 (仅 P11_APP8_CDC 构建; 其它构建常数折叠)
        .HO_EN(HO_EN_DEF), .HO_LIM(8'd8),
        .PER_CONN_OCC(`P11_APP8_OCC)
    ) u_app_ctrl (
        .clk            (dp_clk),
        .rst_n          (dp_rst_n),
        .ev_up          (scfg_ev_up),
        .ev_down        (scfg_ev_down),
        .ev_slot        (scfg_ev_slot),
        .ev_peer_ip     (scfg_ev_peer_ip),
        .ev_peer_port   (scfg_ev_peer_port),
        .ev_peer_mac    (scfg_ev_peer_mac),
        .rc_id          (rc_id),
        .rc_snd_nxt     (rc_snd_nxt),
        .rc_snd_una     (rc_snd_una),
        .rc_rcv_nxt     (rc_rcv_nxt),
        .rc_rcv_wnd     (rc_rcv_wnd),
        .rc_snd_wnd     (rc_snd_wnd),
        .rc_state       (rc_state),
        .rx_occ_bytes   (app_rx_occ),
        .fin_sent       (app_fin_sent),
        // P5c-T3 G3: RST 已发出 (abort fence) — 非 ESTAB/未发 RST 时为 0
        .rst_sent       (tx_rst_sent),
        // p9 orphan fix: 失联判据输入 + 回收输出
        .retx_active    (tx_retx_active),
        .retx_id        (tx_retx_id_o),
        .una_adv        (una_adv),
        .una_adv_id     (rx_upd_id),
        .ack_obs        (rx_ack_obs),
        .ack_obs_id     (rx_ack_obs_id),
        .scfg_busy      (scfg_busy),
        .orphan_cam_clr (orphan_cam_clr),
        .orphan_cam_slot(orphan_cam_slot),
        .stat_orphan    (app_stat_orphan),
        .o_ho_fire      (ho_fire_p0),
        .o_ho_slot      (ho_slot_p0),
        .o_ev_up        (app_ev_up),
        .o_ev_down      (app_ev_down),
        .o_ev_slot      (app_ev_slot),
        .fin_req        (app_fin_req),
        .rst_req        (app_rst_req),
        // P5b: 窗口纠偏写 (第 4 级仲裁) + 窗口更新 ACK 请求
        .fc_upd_wr      (fc_upd_wr),
        .fc_upd_id      (fc_upd_id),
        .fc_upd_sel     (fc_upd_sel),
        .fc_upd_val     (fc_upd_val),
        .fc_gnt         (fc_gnt),
        .wu_req         (app_wu_req),
        .wu_id          (app_wu_id),
        .wu_val         (app_wu_val),
        .wu_gnt         (app_wu_gnt),
        .close_req      (app_close_req),
        .close_id       (app_close_id),
        .reg_addr       (app_reg_addr),
        .reg_wr         (app_reg_wr),
        .reg_wdata      (app_reg_wdata),
        .reg_rdata      (app_reg_rdata),
        .app_tx_ready   (app_tx_ready),
        .stat_ev_up     (),
        .stat_ev_down   (),
        .stat_ev_drop   (app_ev_drop),
        .stat_cmd_close (),
        .stat_cmd_abort (),
        .dbg_c0_state   (app_c0_state),
        .dbg_c0_snd_nxt (app_c0_snd_nxt),
        .dbg_c0_snd_una (app_c0_snd_una),
        .dbg_c0_rcv_nxt (app_c0_rcv_nxt),
        .dbg_c0_rcv_wnd (app_c0_rcv_wnd),
        .dbg_c0_snd_wnd (),
        .dbg_estab_cnt  (app_estab_cnt),
        .dbg_ev_cnt     (app_ev_cnt),
        // P11_DIAG_SLOT (2026-11-28): 逐槽掩码 / 扫描心跳 / init 状态
        .dbg_estab_mask    (dg_estab_mask),
        .dbg_wnd_zero_mask (dg_wnd_zero_mask),
        .dbg_fin_sent_mask (dg_fin_sent_mask),
        .dbg_rst_sent_mask (dg_rst_sent_mask),
        .dbg_fin_req_mask  (dg_fin_req_mask),
        .dbg_rst_req_mask  (dg_rst_req_mask),
        .dbg_scan_id       (dg_scan_id),
        .dbg_init_state    (dg_init_state),
        .dbg_scan_round    (dg_scan_round),
        // P5b: 流控观测 (状态行 C9)
        .dbg_redge0     (),
        .dbg_winq0      (app_winq0),
        .dbg_wu_mark0   (app_wu_mark0),
        .dbg_pool       (app_pool),
        .stat_wu        (app_stat_wu),
        .stat_pool_exhaust (app_stat_pool_exh),
        .stat_slot_reuse   (app_stat_slot_reuse),
        // P11 P3: 外部共享配额 (C4; 非 C4 时 EXT_QUOTA=0 ⇒ 输出恒 0)
        .o_winq_rd_id   (app_winq_rd_id),
        .i_winq_rd      (app_winq_rd),
        .o_winq_rd_id_ev(app_winq_rd_id_ev),
        .i_winq_rd_ev   (app_winq_rd_ev),
        .o_quota_rel    (app_quota_rel),
        .o_quota_rel_slot(app_quota_rel_slot),
        // 0x2F: EXT_QUOTA=1 时 init 等 manager 授予完成 (非 C4 常数 0)
        .i_ev_up_done   (wp_ev_done0),
        .i_ev_up_done_slot(wp_ev_done_slot0),
        .stat_init_ovf  (app_init_ovf),
        .stat_init_mismatch(app_init_mism),
        .i_occ_rd       (app_occ_rd),
        .i_occ_rd_id    (app_occ_rd_id)
    );

    // P5 寄存器总线默认静止 (板级无 CPU/AXI; 将来接 AXI-Lite 桥)
    assign app_reg_addr  = 8'h00;
    assign app_reg_wr    = 1'b0;
    assign app_reg_wdata = 32'd0;

    // ---- P5f: app_status_uart 新增的 UDP app 观测输入源 ----
    // 声明必须**先于**下面的例化: xvlog 先声明后用, 后声明会被判
    // "already implicitly declared" 硬错 (坑 22 同族); 更坏的变体是静默 1 位
    // 隐式线 (坑 24 —— 高位全 Z 且所有传统检查都不报)。
    // 默认构建里这两组是"已声明未用" (零网表影响, 同原有 app_udp_stat_* 状态)。
    wire [31:0] udpapp_tx_bytes, udpapp_tx_frames, udpapp_rx_bytes, udpapp_rx_frames;
    wire [31:0] udpapp_rx_null, udpapp_mismatch;
    wire [31:0] udpapp_tx_ovf;   // P7B-BIZ W56: TX 字 FIFO 拒写 (同类回归的唯一见证者)
    wire        udpapp_active, udpapp_done;
    wire [3:0]  udpapp_led;

`ifdef RXP_DIAG
    // ---- RXP_DIAG (agent_docs/ISSUE_RX_BYTE_CORRUPTION 专题): app_udp_pattern 首失配快照 ----
    // 只在 RXP_DIAG + APP_MODE 构建里存在 (诊断位流专用); 声明必须先于下面的
    // app_status_uart 例化 (坑 22/24: 先声明后用, 防隐式 1 位线静默截断)。
    wire [31:0] ds_idx_w, ds_b1_w, ds_b2_w, ds_bg_w, ds_dup_w;
    wire [7:0]  ds_got_w, ds_exp_w, ds_prev_w;
    // v2 (2026-09-26): 首失配整字 (收/期望) + 帧内偏移桶
    wire [63:0] ds_gw_w, ds_ew_w;
    wire [31:0] ds_oz_w, ds_ol_w, ds_om_w, ds_oh_w;
    // ---- RXP_DIAG v3 (2026-09-26): 帧边界记账 (udp_split 快照 → app_status_uart) ----
    // 声明必须先于 udp_split (下面 ~1490 行) 的例化 —— 且 ds_cap_w 是**唯一**新增的
    // 跨模块连线 (app_udp_pattern.ds_cap → udp_split.ds_cap)。
    wire        ds_cap_w;
    wire [63:0] v3_sw_w;
    wire [8:0]  v3_sf_w;
    wire        v3_sm_w;
    wire [7:0]  v3_wd_w;
    wire [9:0]  v3_fr_w, v3_fw_w, v3_fo_w, v3_fh_w;
    wire [1:0]  v3_fs_w;
    wire [15:0] v3_fn_w;
    wire [9:0]  v3_pr_w, v3_pw_w, v3_ph_w;
    wire [9:0]  v3_lr_w, v3_lw_w, v3_lo_w, v3_lh_w;
    wire [15:0] v3_rc_w, v3_vc_w;
    wire [9:0]  v3_vx_w, v3_vs_w, v3_vr_w;
    wire [15:0] v3_vn_w;
    // ---- RXP_DIAG v4 (2026-09-27): 异常帧路径计数 + 受损帧运行结构/事件 FIFO ----
    // 来源: udp_split (CN/RD/NC/NP/WF/RL/WC) 与 app_udp_pattern (NE/NR/MR/EN/EO/QA..QH)
    // → app_status_uart 的 v4 字段。与 v3 同款: **声明必须前置于两个来源例化点**
    // (app_status_uart 在下面 ~711 行, udp_split/app_udp_pattern 在 ~1514/~1733 行) —
    // 坑 22/24: 先声明后用, 防隐式 1 位线把 16/24 位连接静默截断。
    // 整段只在 `RXP_DIAG 下达 ⇒ 默认构建 (无宏) 的端口表/线网/逻辑逐位不变
    // (这些 wire 在默认构建里根本不存在)。
    wire [15:0] v4_cn_w, v4_rd_w, v4_nc_w, v4_np_w, v4_wf_w, v4_rl_w, v4_wc_w;
    wire [15:0] v4_ne_w, v4_nr_w, v4_mr_w;
    wire [3:0]  v4_en_w;
    wire        v4_eo_w;
    wire [23:0] v4_qa_w, v4_qb_w, v4_qc_w, v4_qd_w;
    wire [23:0] v4_qe_w, v4_qf_w, v4_qg_w, v4_qh_w;
    // ---- RXP_DIAG v5 (2026-09-27): 写数据口 (din) 的第二个 LFSR 校验器 + 解析器计数 ----
    // 来源 = udp_split 的 v5_dv_* (A 部) 与 v5_up_* (B 部) → app_status_uart 的 v5 字段。
    // A 部意义: v3 的 SW 按**帧号**定址, v5 的 DV/DM 按**纯字节计数**定址 ⇒ 两个机制
    //   不同的锚, 用来裁决 §14.6 那条"SW 采集依赖载荷字不与 meta_valid 同拍"的假设。
    // B 部意义: udp_rx 的 stat_pass 等在 udp_split 内部**一直悬空未用**, 现在零逻辑引出
    //   (判据: PS vs app 的 URF, 不等 ⇒ 解析器与 app 之间有丢帧/重帧)。
    // ⚠️ 同 v4 的教训 (§17.5): **未接 = 综合钳 0 = 假 0**, 与"从未触发"不可区分 ⇒
    //   本段接线由 tb_p5e_udp_wrapper.v 相 8 做正的存在性证明 (直取状态行模块入口)。
    wire [31:0] v5_dv_w, v5_dm_w;
    wire [7:0]  v5_dg_w, v5_de_w;
    wire [15:0] v5_do_w;
    wire        v5_vz_w;
    wire [31:0] v5_ps_w, v5_nm_w, v5_ic_w, v5_dc_w, v5_sb_w;
    // ---- RXP_DIAG v6 (2026-09-27): u_pre **输入侧** (s_axis) 的第三个 LFSR 校验器 ----
    // 来源 = udp_split 的 v6_dv_* → app_status_uart 的 v6 字段 (CV/CG/CE/CO/CM/CZ/CS)。
    // 意义 (§18.9/§18.10 的裁决点): v6 在 udp_split 的**输入端口侧** (进 u_pre 之前),
    //   ⇒ "v6 干净而 v5 损坏" = 重排在 u_pre/udp_rx 内部; "v6 也损坏" = 在
    //   mac_rx_64 / rx_classify / vlan_strip。
    // ⚠️ 同 v4/v5 的教训 (§17.5): **未接 = 综合钳 0 = 假 0**, 与"从未触发"不可区分 ⇒
    //   本段接线由 tb_p5e_udp_wrapper.v 相 9 做正的存在性证明 (直取状态行模块入口)。
    wire [31:0] v6_dv_w, v6_cm_w;
    wire [7:0]  v6_dg_w, v6_de_w, v6_cs_w;
    wire [15:0] v6_co_w;
    wire        v6_cz_w;
    // ---- RXP_DIAG v7 (2026-09-27): IP ID 序列检查 + v6 的非 UDP 帧口径修正 ----
    // 来源 = udp_split 的 v7_id_* (再往上游是 udp_rx 的 ip_id_* 检查器) + v7_nb
    //   (udp_split v6 段新增的"跳过的非 UDP 字节数") → app_status_uart 的 v7 字段。
    // 意义 (§18.15/§18.16): 事件形状已定死为整帧置换、发送方抓包干净 ⇒ 只剩
    //   "PC 侧 NIC/驱动 TX 打乱帧序" vs "PHY/GMII 接收裕量" 两条; IP ID 的
    //   到达顺序是这个判决的直接量 (IW>0 = 顺序确凿被打乱)。
    // ⚠️ 同 v4/v5/v6 的教训 (§17.5): **未接 = 综合钳 0 = 假 0**, 与"从未触发"
    //   不可区分 ⇒ 本段接线由 tb_p5e_udp_wrapper.v 相 10 做正的存在性证明
    //   (直取状态行模块入口 u_app_status.v7_*)。
    wire [15:0] v7_id_viol_w, v7_id_seen_w, v7_id_cur_w;
    wire [15:0] v7_id_prev_w, v7_id_back_w, v7_nb_w;
`endif

    wire [31:0] app_udp_stat_frames, app_udp_stat_bytes, app_udp_stat_null,
                app_udp_stat_drop_crc, app_udp_stat_drop_ovf,
                app_udp_stat_drop_part, app_udp_stat_drop_excl,
                app_udp_stat_hls_frames, app_udp_stat_hls_drop,
                app_udp_stat_hls_split;
    app_status_uart u_app_status (
        .clk            (dp_clk),
        .rst_n          (dp_rst_n),
        .st0            (app_c0_state),
        .snd_nxt        (app_c0_snd_nxt),
        .snd_una        (app_c0_snd_una),
        .rcv_wnd        (app_c0_rcv_wnd),
        .rcv_nxt        (app_c0_rcv_nxt),
        .stat_rx_bytes  (app_rx_bytes),
        .stat_tx_bytes  (app_tx_bytes),
        .stat_tx_frames (app_tx_frames[15:0]),
        .stat_mismatch  (app_mismatch[15:0]),
        .rx_occ         (app_rx_occ),
        .ev_cnt         (app_ev_cnt),
        .ev_drop        (app_ev_drop[15:0]),
        .app_tx_ready   (app_tx_ready),
        .estab_cnt      (app_estab_cnt),
        // W5: 板级可观测计数 (FIN 是否发出 / 坏帧是否被丢)
        .stat_drop_len  (tx_stat_drop_len[15:0]),
        .stat_fin       (tx_stat_fin[15:0]),
        .stat_rst       (tx_stat_rst[15:0]),
        // P5b C9: 流控闭环观测 (ACK 计数 / 窗口 / 信用池)
        .stat_ack       (tx_stat_ack_w[15:0]),
        .stat_ack_drop  (tx_stat_ack_drop_w[15:0]),
        .fsm_state      (tx_dbg_state),   // C9: 复用已有 dbg_state 线, 不加新端口
        .winq0          (app_winq0),
        .wu_mark0       (app_wu_mark0),
        .stat_wu        (app_stat_wu[15:0]),
        .pool           (app_pool),
        .stat_pool_exh  (app_stat_pool_exh[15:0]),
        // P5f: UDP app 通路板级观测 (P5e 缺口: 这 8 根线此前只接 LED 或悬空,
        // PC→板 方向的校验结果与全部丢帧计数在板上**读不出来**)。
        // 默认构建 (无 APP_MODE) 恒接常数 ⇒ 与 P4 逐位等价 (新增端口常量)。
`ifdef APP_MODE
        .udp_rx_bytes   (udpapp_rx_bytes),
        .udp_mismatch   (udpapp_mismatch),
        .udp_rx_frames  (udpapp_rx_frames[15:0]),
        .udp_drop_ovf   (app_udp_stat_drop_ovf[15:0]),
        .udp_drop_crc   (app_udp_stat_drop_crc[15:0]),
        .udp_drop_part  (app_udp_stat_drop_part[15:0]),
`ifdef RXP_DIAG
        // RXP_DIAG 隐含 APP_MODE (build_p5_diag.tcl 同时定义两个宏); 上一行已有
        // 尾逗号, 故此处端口列表**不带前导逗号** (带前导 = 双逗号语法错)。
        .ds_idx (ds_idx_w),
        .ds_b1  (ds_b1_w),  .ds_b2  (ds_b2_w),  .ds_bg  (ds_bg_w),
        .ds_dup (ds_dup_w),
        .ds_got (ds_got_w), .ds_exp (ds_exp_w), .ds_prev (ds_prev_w),
        .ds_gw  (ds_gw_w),  .ds_ew  (ds_ew_w),
        .ds_oz  (ds_oz_w),  .ds_ol  (ds_ol_w),
        .ds_om  (ds_om_w),  .ds_oh  (ds_oh_w),
        // v3 (2026-09-26): 帧边界记账 (udp_split 快照)
        .v3_sw  (v3_sw_w),  .v3_sf  (v3_sf_w),
        .v3_sm  (v3_sm_w),  .v3_wd  (v3_wd_w),
        .v3_fr  (v3_fr_w),  .v3_fw  (v3_fw_w),
        .v3_fo  (v3_fo_w),  .v3_fh  (v3_fh_w),
        .v3_fs  (v3_fs_w),  .v3_fn  (v3_fn_w),
        .v3_pr  (v3_pr_w),  .v3_pw  (v3_pw_w),
        .v3_ph  (v3_ph_w),
        .v3_lr  (v3_lr_w),  .v3_lw  (v3_lw_w),
        .v3_lo  (v3_lo_w),  .v3_lh  (v3_lh_w),
        .v3_rc  (v3_rc_w),  .v3_vc  (v3_vc_w),
        .v3_vx  (v3_vx_w),  .v3_vs  (v3_vs_w),
        .v3_vr  (v3_vr_w),  .v3_vn  (v3_vn_w),
        // v4 (2026-09-27): 异常帧路径计数 + 受损帧运行结构/事件 FIFO
        // (端口/键名/口径见 rtl/app_status_uart.v 的 v4 段; 20 个字段)
        .v4_cn  (v4_cn_w),  .v4_rd  (v4_rd_w),  .v4_nc  (v4_nc_w),
        .v4_np  (v4_np_w),  .v4_wf  (v4_wf_w),  .v4_rl  (v4_rl_w),
        .v4_wc  (v4_wc_w),
        .v4_ne  (v4_ne_w),  .v4_nr  (v4_nr_w),  .v4_mr  (v4_mr_w),
        .v4_en  (v4_en_w),  .v4_eo  (v4_eo_w),
        // v5 (2026-09-27): 写数据口 (din) 的第二个 LFSR 校验器 + 解析器计数
        // (A 部 = udp_split.v5_dv_* → DV/DG/DE/DO/DM/VZ; B 部 = udp_split.v5_up_*
        //  → PS/NM/IC/DC/SB; 端口/键名/口径见 rtl/udp_split.v 与 app_status_uart.v 的 v5 段)
        .v5_dv_idx (v5_dv_w), .v5_dv_got (v5_dg_w), .v5_dv_exp (v5_de_w),
        .v5_dv_off (v5_do_w), .v5_dv_mm (v5_dm_w), .v5_dv_v (v5_vz_w),
        .v5_up_pass (v5_ps_w), .v5_up_nm (v5_nm_w), .v5_up_ipc (v5_ic_w),
        .v5_up_crc (v5_dc_w), .v5_up_bytes (v5_sb_w),
        // v6 (2026-09-27): u_pre 输入侧 (udp_split 的 s_axis) 的第三个 LFSR 校验器
        // (端口/键名/口径见 rtl/udp_split.v 与 rtl/app_status_uart.v 的 v6 段)
        .v6_dv_idx (v6_dv_w), .v6_dv_got (v6_dg_w), .v6_dv_exp (v6_de_w),
        .v6_dv_off (v6_co_w), .v6_dv_mm (v6_cm_w), .v6_dv_v (v6_cz_w),
        .v6_dv_sk (v6_cs_w),
        // v7 (2026-09-27): IP ID 序列检查 (IV/IS/IA/IB/IW) + v6 跳过的非 UDP 字节数 (NB)
        // (端口/键名/口径见 rtl/udp_rx.v · rtl/udp_split.v · rtl/app_status_uart.v 的 v7 段)
        .v7_id_viol (v7_id_viol_w), .v7_id_seen (v7_id_seen_w),
        .v7_id_cur  (v7_id_cur_w),  .v7_id_prev (v7_id_prev_w),
        .v7_id_back (v7_id_back_w), .v7_nb      (v7_nb_w),
        .v4_qa  (v4_qa_w),  .v4_qb  (v4_qb_w),  .v4_qc  (v4_qc_w),
        .v4_qd  (v4_qd_w),  .v4_qe  (v4_qe_w),  .v4_qf  (v4_qf_w),
        .v4_qg  (v4_qg_w),  .v4_qh  (v4_qh_w),
`endif
        .udp_tx_bytes   (udpapp_tx_bytes),
        .udp_tx_frames  (udpapp_tx_frames[15:0]),
`else
        .udp_rx_bytes   (32'd0),
        .udp_mismatch   (32'd0),
        .udp_rx_frames  (16'd0),
        .udp_drop_ovf   (16'd0),
        .udp_drop_crc   (16'd0),
        .udp_drop_part  (16'd0),
        .udp_tx_bytes   (32'd0),
        .udp_tx_frames  (16'd0),
`endif
        .txd            (app_uart_txd)
    );
`else
    // P5d H-fix (默认构建支): 接受裕度恒 0 ⇒ acc_wnd = {1'b0, ra_rcv_wnd}, 与旧
    // 参数版 (ACC_MARGIN=16'd0) **逐位等价** (P4 矩阵 16 门是证据)。这里声明成
    // 常量而不是 APP_MODE 支那个寄存器 —— 默认构建零新增寄存器/零新增逻辑。
    wire [15:0] acc_margin_eff = 16'd0;
    assign txin_tdata  = eco2_tdata;
    assign txin_tkeep  = eco2_tkeep;
    assign txin_tvalid = eco2_tvalid;
    assign txin_tlast  = eco2_tlast;
    assign txin_tid    = eco2_tid;
    assign eco2_tready = txin_tready;
`endif
`ifndef APP_MODE
    // P11 P2-甲: dp_src bundle references udpapp_* (W8..W13), declared only under
    // APP_MODE. Without these constants the PCIE_OBS && !APP_MODE combination
    // fails xvlog before any hard-gate module is reached (pre-existing hole).
    wire [31:0] udpapp_tx_bytes = 32'd0, udpapp_tx_frames = 32'd0;
    wire [31:0] udpapp_rx_bytes = 32'd0, udpapp_rx_frames = 32'd0;
    wire [31:0] udpapp_rx_null = 32'd0, udpapp_mismatch = 32'd0;
`endif

    wire [63:0] tx_tdata;
    wire [7:0]  tx_tkeep;
    wire        tx_tvalid, tx_tready, tx_tlast;
    wire [31:0] tx_stat_frames, tx_stat_bytes, tx_stat_abort;
    wire [31:0] tx_stat_retx;    // P4b-7: 重传回卷计数 (暂留内部 wire, LED 后议)
    // 构建 E: 窗口门停顿拍数 (tcp_tx_frame; 快照 W66)。声明在 ifdef **外** ——
    //   tcp_tx_frame 的例化在所有构建里都发生 (同 tx_stat_retx 的理由):
    //   只在分支里声明会让默认构建退化成隐式 1 位网 ⇒ 静默截断 (工程坑 24)。
    wire [31:0] tx_stat_winstall;
    // ⭐ 构建 F: 两个新仪器线的声明 —— 与 W66 同款, 放在 `ifdef APP_MODE` **之外**
    //   (tcp_tx_frame 的例化在所有构建里都发生; 只在分支里声明会让默认构建退化成
    //   隐式 1 位网 ⇒ 静默截断, 工程坑 24)。
    wire [31:0] tx_stat_winstall_cap;   // 槽 27 → W67 (板帽侧等窗拍数)
    wire [31:0] tx_win_at_winstall;     // 槽 29 → W69 (等窗拍操作点锁存)
    // ⭐ P11 E1a-1 (2026-10-27): port0 (u_tcp_tx) 的逐帧延迟直方图 (纯观测)
    //   12 字 → p7bdp 槽 41..52 → W85..W96; 源全部是 dp 域寄存器输出.
    //   声明在 ifdef 外 (坑 24: 例化在 ifdef 内, 只在分支里声明会退化成隐式 1 位).
    wire [319:0] e1a_hist;
    wire [31:0]  e1a_sum_total, e1a_max_total;
    // ⭐ P11 DIAG 0x3D (2026-11-06): port0 的 TX/RX 卡死定位束 (纯观测; W98/W99).
    //   声明在 ifdef 外 (坑 24); 默认/OVL 两分支都有 o_dbg_tx 驱动 (legacy 分支恒 0).
    wire [63:0]  tx_dbg_bundle;
    // P6e: `mac_tx_64.stat_frames` 原来**悬空** (线上真发出去多少帧, 以前全设计没有这个数)
    //   ⇒ 接出来当观测 (PCIE_OBS 作快照 W20)。声明在 ifdef **外**: 例化点在 ifdef 外,
    //   若只在分支里声明, 默认构建会退化成"隐式 1 位线 ⇒ 静默截断"(工程坑 24)。
    //   默认构建里这根线无负载 ⇒ 综合后与改前逐位等价。
    wire [31:0] mac_tx_frames;
    wire        tx_retx_req;     // P4b-7 P3: dup-ACK 快速重传 tcp_rx -> tcp_tx_frame
    wire [3:0]  tx_retx_id;
    wire        tx_retx_gnt;

    wire [31:0] rx_stat_pass, rx_stat_nonmatch, rx_stat_ipcsum, rx_stat_crc,
                rx_stat_seq, rx_stat_ack, rx_stat_bytes_tcp;
    // ⭐ 构建 F: W68 = `tcp_rx.stat_ack_adv` (推进 snd_una 的 ACK 次数; dp 域寄存器输出)
    //   ⚠️ `tcp_rx` 的例化在 `ifdef APP_MODE` **之外** (与 tx_stat_winstall 同款) ⇒ 不包守卫。
    wire [31:0] rx_stat_ack_adv;
    wire [31:0] eco_stat_echo, eco_stat_drop_crc;
    // P4b-7-P6 调试探针 (冻结态 LED 观测; tcp_tx_frame/tcp_echo 纯 assign 引出)
    wire        tx_dbg_wnd_open, tx_dbg_pay_full, tx_dbg_sready;
    wire        tx_dbg_saxis_tvalid;
    wire [11:0] tx_dbg_plen_r;
    // P4b-7-P6: u_fifo 载荷 FIFO 指针/标志 + RUNNING plen (报 FULL 而单帧 183 字)
    wire [8:0]  tx_dbg_pay_wptr, tx_dbg_pay_rptr;
    wire        tx_dbg_pay_full2, tx_dbg_pay_empty;
    wire [11:0] tx_dbg_plen;
    wire        eco_dbg_fifo_full;
    // P4b-7-P6 tlast 三计数 (TW/TF/TI; tlast 死于哪一级的定位探针)
    wire [31:0] eco_dbg_tlast_wr, eco_dbg_tlast_fwd;   // tcp_echo 写/转发末拍数
    wire [31:0] tx_dbg_tlast_in;                       // tcp_tx_frame 吞到末拍数
    // P4b-7-P6 UART 全精度读出: tx FSM state (纯 assign) + tcb conn0 阵列快照
    wire [31:0] dbg_snd_nxt0, dbg_snd_una0, dbg_rcv_nxt0;
    wire [15:0] dbg_snd_wnd0;
    wire [3:0]  dbg_wscale0, dbg_state0;
    // P4b-7-P6 诊断: RX 侧冻结位点 (tcp_rx/tcp_echo/frame_fifo 纯 assign 引出)
    wire [2:0]  rx_dbg_state;
    wire        rx_dbg_accept, rx_dbg_emitv;
    // P4b-7-P6 RX-TRACE: RX emit 侧探针 (tcp_rx 纯 assign 新增口)
    wire        rx_dbg_emit_l, rx_dbg_fend;
    wire [15:0] rx_dbg_pay_r, rx_dbg_pcount2;
    // P4b-7-P6 三站词计数 (UART 行尾 MW/CW/RW 字段 + RXT 条目 [26:24] wcnt):
    //   MW = mac_rx_64 出词, CWin/CWout = rx_classify 进/出词, RW = tcp_rx 进词,
    //   WC = tcp_rx wcnt (头字计数器 — 与 w2_r 长度锁存同步性同拍可读)
    wire [31:0] rx_dbg_words_in;
    wire [2:0]  rx_dbg_wcnt;
    // P4b-7-P6 追加: RX 帧判读锁存/原始 total_len + 丢弃·通过计数
    //   (UART 行尾 RXPL/RXPC/RXT/DROPS/PASS; plen_l 腐败 => over-length 守卫
    //    帧中段 S_DROP 断尾 => TX 永久等 tlast)
    wire [15:0] rx_dbg_plen_l, rx_dbg_pcount, rx_dbg_w2_tlen;
    wire [31:0] rx_dbg_drop_seq, rx_dbg_drop_crc;
    wire [31:0] rx_dbg_drop_nonmatch, rx_dbg_drop_ipcsum, rx_dbg_drop_trunc, rx_dbg_pass;
    wire [2:0]  eco_dbg_state;
    wire        eco_dbg_fifo_empty;
    // P4c: frame_fifo 8192 字 (AW=13) -> 指针 14 位 (含回卷位), 地址低 13 位;
    // uart_dbg 侧吃 [12:0] (WPT/RPT 4 位 hex 显示字段), 占用差用全宽算。
    // P4b-7-P6 TL: echo frame_fifo 边存组合读口 (dbg_line_tx 驱动读址, 上游边存
    // LUTRAM 直出该址值; bit8 = tlast)。UART 快照/TR 行之后 8 行 tlast 位图转储。
    // P4c: 读址 13 位 (AW=13, 与 frame_fifo dbg_rd_addr 同宽, 直连不再补位)
    // P11 P3: C4 的 echo 是 AW=14 ⇒ 边存读址 14 位; uart_dbg 仍吃低 13 位 (debug)
`ifdef P11_DUAL
    wire [13:0] eco_dbg_fifo_tladdr;
`else
    wire [12:0] eco_dbg_fifo_tladdr;
`endif
    wire [8:0]  eco_dbg_fifo_tlside;
    // P4b-7-P6: u_eco_pipe 握手观测线 (纯 debug 别名, 零逻辑)
    wire        pipe_mv = eco2_tvalid;  // pipe m_valid (tx 帧器输入侧)
    wire        pipe_sv = eco_tvalid;   // pipe s_valid (echo 输出侧)

    // ---- P4b-7-P6 TRACE: 冻结拍前后 beat 级 64 拍环 (64 x 24b) ----
    // 每拍写一条 (addr 0..63 回卷, 与 write 同拍推进), 内容 = 本拍 echo→pipe→
    // tcp_tx_frame 全握手链 + 帧内进度。触发 = 与 UART 快照锁存同一事件:
    // 首次 RTO 回卷 (tx_stat_retx != 0) => trace_frozen=1, 环自下拍起停写;
    // 写门 = !trace_frozen, 故最后一条写下的样本 = tx_stat_retx 首次非零被采到
    // 的那拍 (svc 回卷拍的下 1 拍)。旧 stall 探测器 (tcp_tx_frame 停 S_RECV 且
    // tvalid=1/tready=0 连续 1000 拍) 已废: 正常流量里的瞬态 8us 停顿就能提前
    // 锁存, 64 条全是健康流 (tlast=1) — 与真冻结无关, 无用。
    // 回卷点深在真冻结内 (回卷拍 TX FSM 为 S_IDLE, 输入侧恒定 tvalid=1/tready=0
    // — tready 仅 S_RECV 拍有效), 故环内 64 条 = 回卷拍 (含) 及其前 63 拍冻结态
    // (tvalid=1, tready=0, tlast=0, accept=0, tx_dbg_state=0=S_IDLE)。
    // 停写后 trace_waddr = 下一写址 = 环内最老条目址; UART 在快照行后附 4 行
    // TR= 转储全 64 条 (字序/时间轴语义见 uart_dbg.v 头注释)。
    // 条目位布局 [23:0]:
    //   [23:21] tx_dbg_state  tcp_tx_frame FSM state (0 = S_IDLE, 1 = S_RECV)
    //   [20]    pipe_mv       u_eco_pipe m_valid (= eco2_tvalid, 帧器输入侧)
    //   [19]    pipe_sv       u_eco_pipe s_valid (= eco_tvalid, echo 输出侧)
    //   [18]    tx tvalid     tcp_tx_frame s_axis_tvalid
    //   [17]    tx tready     tcp_tx_frame s_axis_tready
    //   [16]    echo tlast    tcp_echo m_axis_tlast (pipe 之前, eco_tlast 原线)
    //   [15]    tx accept     s_axis_tvalid && s_axis_tready (本拍帧器真吞拍)
    //   [14:0]  echo fifo 占用 (wptr-rptr) 低 15 位 (帧内进度; 堵死态恒值)
    wire        tx_dbg_accept = tx_dbg_saxis_tvalid && tx_dbg_sready;
    // P11 P3: 指针宽度随 AW (13/14) 变; 差值直接截 16 位 (debug 字段)
    wire [15:0] eco_dbg_occ   = eco_dbg_fifo_wptr - eco_dbg_fifo_rptr;
    wire [23:0] trace_entry   = {tx_dbg_state, pipe_mv, pipe_sv,
                                 tx_dbg_saxis_tvalid, tx_dbg_sready,
                                 eco_tlast, tx_dbg_accept, eco_dbg_occ[14:0]};
    wire          trace_rewind = (tx_stat_retx != 32'd0);  // 首次 RTO 回卷 (同 snap 锁存)
    reg           trace_frozen;  // 一次性: 回卷即锁, 环停写
    reg  [5:0]    trace_waddr;   // 下一写址 (冻结后恒值 = 最老条目址)
    reg  [1535:0] trace_mem;     // 展平环 ([24*addr +: 24], 无复位 — 写满 64 拍即全有效)
    always @(posedge dp_clk or negedge dp_rst_n) begin
        if (!dp_rst_n) begin
            trace_frozen <= 1'b0;
            trace_waddr  <= 6'd0;
        end else begin
            trace_frozen <= trace_rewind;
            if (!trace_frozen) begin
                trace_mem[24*trace_waddr +: 24] <= trace_entry;
                trace_waddr <= trace_waddr + 6'd1;
            end
        end
    end

    // ---- P4b-7-P6 RX-TRACE: RX 帧尾异常拍前后 64 拍环 (64 x 24b, 快照行后
    //      4 行 RXT= 转储) ----
    // 与 TX 环同构但触发/域不同: TX 环抓"TX 侧冻结拍模式" (回卷), RX 环抓
    // **帧尾词计数异常拍** — fend 拍 pcount 落后 plen_l 超 4 字节 (≥5 字节
    // 载荷字未入账)。1460B 帧正常 fend 时 pcount = 1458 = plen_l-2, 差值恒
    // 2; 超出说明本帧的 S_PAY 计数链丢拍 (accept 拍被吞/emit 阻塞漏计) →
    // pay_r 偏大 → 尾分支误走 S_TAIL 溢出支 (emit_l=0, 帧边界不发) → 与下帧
    // 合并成 ~262 词无尽帧 (TL 位图实锤: 尾 tlast 就在 rptr 前 5 词)。
    // 触发 = 组合脉冲 (fend 只 1 拍) 故冻结用 sticky OR 一次性锁存; 写门
    // = !rx_trace_frozen, 与 TX 环同 — 触发拍本身仍被写入, 故环内最新条目
    // (g=62) = 触发拍, 其后全部冻结前历史可逐拍对账 pay_r/pcount 何时错位。
    // 条目位布局 [26:0] (27 位; RXT 行按 7 位 hex 转储, 最高位 hex 数字 = wcnt):
    //   [26:24] rx_dbg_wcnt    tcp_rx 头字计数器 wcnt (0..6 = 帧头第几字,
    //                          7 = 载荷/尾段已开始) — 与 w2_r 长度锁存同拍可读:
    //                          头字错位/重读旧值时 wcnt 轨迹立即显出错拍
    //   [23]    pad 0          (旧版 [23] pad 原址保留, 字段整体上移 3 位)
    //   [22:20] rx_dbg_state   tcp_rx FSM state (0=S_HDR 1=S_PAY 2=S_PAD
    //                          3=S_DROP 4=S_TAIL)
    //   [19]    dbg_emit_v     emit_v (载荷输出字挂起)
    //   [18]    dbg_emit_l     m_axis_tlast (本拍挂起字的帧尾位 — 帧边界生死)
    //   [17]    dbg_accept     tvalid && tready (本拍 RX 真吞源字)
    //   [16]    echo tready    !echo frame_fifo full (= tcp_rx 下游 tready,
    //                          tcp_echo s_axis_tready 恒 = !fifo_full)
    //   [15:12] pay_r[3:0]     TLAST 拍剩余载荷字节低 4 位 (0/1..6 = 简单尾支
    //                          emit_l=1; 7/8 = 溢出尾支 S_TAIL; 4 位够分辨)
    //   [11:0]  pcount[11:0]   帧内已累计载荷字节 (≤1500, 12 位无损)
    wire [26:0] rx_trace_entry = {rx_dbg_wcnt, 1'b0, rx_dbg_state, rx_dbg_emitv,
                                  rx_dbg_emit_l, rx_dbg_accept,
                                  ~eco_dbg_fifo_full,
                                  rx_dbg_pay_r[3:0], rx_dbg_pcount2[11:0]};
    // P4b-7-P6 板测修正: plen_l==0 (纯 ACK/填充帧) 不触发 — 旧触发器把纯 ACK
    // 误判为异常 (pcount=0 < 0-4), RXTR 环/WL 锁存被 72 字节 ACK 帧污染
    wire        rx_trace_rewind = rx_dbg_fend && (rx_dbg_plen_l != 16'd0) &&
                                  (rx_dbg_pcount2 < (rx_dbg_plen_l - 16'd4));
    reg         rx_trace_frozen;  // 一次性: 帧尾计数异常即锁 (sticky), 环停写
    reg  [5:0]  rx_trace_waddr;   // 下一写址 (冻结后恒值 = 环内最老条目址)
    reg  [1727:0] rx_trace_mem;   // 展平环 ([27*addr +: 27], 无复位 — 写满 64 拍全有效)
    always @(posedge dp_clk or negedge dp_rst_n) begin
        if (!dp_rst_n) begin
            rx_trace_frozen <= 1'b0;
            rx_trace_waddr  <= 6'd0;
        end else begin
            // sticky: 触发是 1 拍脉冲 (fend), 非电平 — 不能直接赋值
            rx_trace_frozen <= rx_trace_frozen | rx_trace_rewind;
            if (!rx_trace_frozen) begin
                rx_trace_mem[27*rx_trace_waddr +: 27] <= rx_trace_entry;
                rx_trace_waddr <= rx_trace_waddr + 6'd1;
            end
        end
    end

    // ---- P4b-7-P6-P6b: WL 异常触发拍锁存 (**留前端 gmii_clk 域**) ----
    // 触发判据 (fend && pcount < plen_l-4) 在帧尾后若干拍生效 (mac_rx/classify/
    // tcp_rx 流水延迟), 此时 wl_last 已是本帧线上字节数 (帧间保持, 无背靠背
    // 异常帧时即目标帧); sticky 首次锁存。
    // ⚠️ P6b 特例① (agent_docs/P6B_SPEC §3.5): 本块**故意留在 FE 域** —— 它锁存的是 FE 值 `wl_last`;
    //    但触发源 `rx_trace_rewind`/`rx_trace_frozen` 现在在 **DP 域** (由 u_tcp_rx 的
    //    探针驱动) ⇒ 必须加 2FF 同步器 (DP→FE, 1 位, ASYNC_REG)。
    //    为什么不让整块搬去 DP: 那会把 16 位的 `wl_last` 变成**无同步的多比特跨域** ⇒
    //    位混型假值 (rtl/snap_cdc.v 头注释警告的现象), 而它只在"WL 异常"时才被读,
    //    坏读几乎必被当成证据。同步的只是**1 位**触发, 语义无损 (`wl_last` 是帧间保持的
    //    值, 偏斜几十 ns 读到的仍是同一帧的长度)。
    (* ASYNC_REG = "TRUE" *) reg [1:0] rx_trace_rewind_sync;
    always @(posedge gmii_clk or negedge reset_n) begin
        if (!reset_n) rx_trace_rewind_sync <= 2'b00;
        else          rx_trace_rewind_sync <= {rx_trace_rewind_sync[0], rx_trace_rewind};
    end
    reg [15:0] wl_last_lat;
    always @(posedge gmii_clk or negedge reset_n) begin
        if (!reset_n) begin
            wl_last_lat <= 16'd0;
        end else if (rx_trace_rewind_sync[1] && !rx_trace_rewind_sync[0]) begin
            wl_last_lat <= wl_last;   // 同步后的上升沿 (=首次异常帧), 与 sticky 语义一致
        end
    end

    wire [3:0]  ra_id;
    wire [31:0] ra_rcv_nxt, ra_snd_nxt, ra_snd_una;
    wire [15:0] ra_rcv_wnd;
    wire [3:0]  ra_state;
    wire [3:0]  ra_wscale;
    // P4d-fix: tcp_tx_frame 回卷会话高水位/活性 -> tcp_rx ack_ok 上界
    // (纯线束: 会话期 ack 上界 = retx_hi 而非回卷后 snd_nxt, 见 tcp_rx 注释)
    wire [31:0] tx_retx_hi;
    // P11 TXRING-ALIAS MEAS (2026-12-05, **R2′ 验证版专用**): u_tcp_tx 的 4 个环别名仪器
    wire [31:0] tx_meas_span_max, tx_meas_whi_skip, tx_meas_ringovf;
    wire [15:0] tx_meas_inflight_max;
    // tx_retx_active: p9 前置声明 (见 u_app_ctrl 之前的线网块)
    wire [3:0]  rb_id;
    wire [31:0] rb_rcv_nxt, rb_snd_nxt, rb_snd_una;
    wire [15:0] rb_rcv_wnd, rb_snd_wnd;
    wire [3:0]  rb_state;
    // P4b-7-P6: tcb 注册窗口读口 -> tcp_tx_frame 门控 (win_id = rb_id 同一条线)
    // P4b-7-P6-fix: win_open = 注册 32 位回绕正确门 (替代已废 win_hi_eq)
    wire        win_open;
    wire        tcb_span_ok;   // ⭐ R2′: u_tcb 的每连接环安全跨度位
    wire [15:0] win_inflight;
    wire [15:0] win_wnd_eff;
`ifndef APP_MODE
    assign rc_id = 4'd0;      // 默认模式无消费者 (APP_MODE 下由 u_app_ctrl 驱动)
`endif

    // TCB 更新仲裁输出 (tx > rx > cfg) — 显式先声明再供 u_tcb 使用
    // (wrapper_tcp.v 的先使用后声明靠 Vivado 宽容过关, xvlog 直接报错)
    wire        tcb_wr;
    wire [3:0]  tcb_id;
    wire [2:0]  tcb_sel;
    wire [31:0] tcb_val;

    // rx_upd_wr/gnt/id/sel: p9 前置声明 (见 u_app_ctrl 之前的线网块)
    wire [31:0] rx_upd_val;
    wire        tx_upd_wr;
    wire [3:0]  tx_upd_id;
    wire [2:0]  tx_upd_sel;
    wire [31:0] tx_upd_val;

    wire        rx_ack_req;
    wire [3:0]  rx_ack_id;
    wire [31:0] rx_ack_val;

    wire        syn_v;
    wire [47:0] syn_smac;
    wire [31:0] syn_sip;
    wire [15:0] syn_sport, syn_dport;
    wire [31:0] syn_seq;
    wire [15:0] syn_wnd;

    // ---- P4b: tcp_synp 已废除 (正式握手归慢路径 HLS) — CAM/TCB 配置 =
    // slow_cfg_adp (解析 HLS cfg_stream 记录); syn_v sideband 端口留空 ----
    wire        scfg_cam_wr;
    wire [3:0]  scfg_cam_addr;
    wire [31:0] scfg_cam_sip, scfg_cam_dip;
    wire [15:0] scfg_cam_sport, scfg_cam_dport;
    wire [47:0] scfg_cam_dmac;
    wire        scfg_upd_wr;
    wire [3:0]  scfg_upd_id;
    wire [2:0]  scfg_upd_sel;
    wire [31:0] scfg_upd_val;
    wire        scfg_gnt;
    wire [31:0] scfg_stat_add, scfg_stat_del;
    wire [31:0] hls_cfg_tdata;      // P4b: 连接配置记录通道 (先声明后使用)
    wire        hls_cfg_tvalid, hls_cfg_tready;
    wire        hls_rst_n;          // 看门狗 (slow_rx_adp): HLS 饥饿超时复位
    wire [21:0] srx_dbg_starv;      // diag18 看门狗饥饿累计 (UART SV 字段)

    wire [31:0] cam_q_sip, cam_q_dip;
    wire [15:0] cam_q_sport, cam_q_dport;
    wire        cam_q_hit;
    wire [3:0]  cam_q_id;
    wire [3:0]  cam_rd_id;
    wire [47:0] cam_rd_dmac;
    wire [31:0] cam_rd_sip, cam_rd_dip;
    wire [15:0] cam_rd_sport, cam_rd_dport;
    // ⭐ r6 (L-A, 2026-10-08): 对端 ACK 观测 (tcp_rx) -> ack_seen 位图 (下方 u_tcp_tx 门)
    // rx_ack_obs/rx_ack_obs_id: p9 前置声明 (见 u_app_ctrl 之前的线网块)

    tcp_rx u_tcp_rx (
        // P5d H-fix: 接受裕度按 ESTAB 数动态缩 (推导见上面的 H-fix 块)。
        // N<=2 时 = 16'd4096 (旧常量, 逐位零回归); N=3 时 3516; N>=4 钳 3328。
        // 默认构建 (acc_margin_eff = 16'd0) ⇒ acc_wnd = ra_rcv_wnd ⇒ 逐位不变。
        .ACC_MARGIN     (acc_margin_eff),
        .clk            (dp_clk),
        .rst_n          (dp_rst_n),
        .s_axis_tdata   (f_tdata),
        .s_axis_tkeep   (f_tkeep),
        .s_axis_tvalid  (f_tvalid),
        .s_axis_tready  (f_tready),
        .s_axis_tlast   (f_tlast),
        .s_axis_tuser   (f_tuser),
        .s_axis_tcrs    (f_tcrs),
        .s_axis_terr    (f_terr),
        .cfg_suppress_data_ack(!APP_EN),// P4c ACK-early 实验裁决 (echo 模式板级回退 1):
                                        // suppress=0 板测 28.4Mbps < 124Mbps —
                                        // TX 帧率翻倍使 PC 网卡线级截断帧 (TRU=32)
                                        // 与 FPGA->PC 线丢 (缺陷 A) 触发率翻倍,
                                        // PC RTO 停发 77% 时间吃掉全部理论收益。
                                        // RTL w6a 修复 (纯 ACK 窗口内接受) 保留;
                                        // TB 保持 suppress=0 验证 ACK 路径全功能。
                                        // P5: APP_EN=1 (app 模式) 时强制 0 — 无 echo
                                        // 捎带, 逐段纯 ACK; P5a-0 实验用合成对端复测该配置
        .m_axis_tdata   (pay_tdata),
        .m_axis_tkeep   (pay_tkeep),
        .m_axis_tvalid  (pay_tvalid),
        .m_axis_tready  (pay_tready),
        .m_axis_tlast   (pay_tlast),
        .m_axis_tuser   (pay_tuser),
        .fend           (pay_fend),
        .ferr           (pay_ferr),
        .meta_valid     (pay_meta_valid),
        .meta_src_ip    (pay_meta_src_ip),
        .meta_src_port  (pay_meta_src_port),
        .meta_len       (pay_meta_len),
        .meta_conn_id   (pay_meta_conn_id),
        .meta_seq       (pay_meta_seq),
        .ra_id          (ra_id),
        .ra_rcv_nxt     (ra_rcv_nxt),
        .ra_snd_nxt     (ra_snd_nxt),
        .ra_snd_una     (ra_snd_una),
        .ra_rcv_wnd     (ra_rcv_wnd),
        .ra_state       (ra_state),
        .ra_wscale      (ra_wscale),
        .ra_retx_hi     (tx_retx_hi),
        .ra_retx_active (tx_retx_active),
        .upd_wr         (rx_upd_wr),
        .upd_id         (rx_upd_id),
        .upd_sel        (rx_upd_sel),
        .upd_val        (rx_upd_val),
        .upd_gnt        (rx_upd_gnt),
        .ack_req        (rx_ack_req),
        .ack_id         (rx_ack_id),
        .ack_val        (rx_ack_val),
        .retx_req       (tx_retx_req),
        .retx_id        (tx_retx_id),
        .retx_gnt       (tx_retx_gnt),
        .syn_v          (syn_v),
        .syn_smac       (syn_smac),
        .syn_sip        (syn_sip),
        .syn_sport      (syn_sport),
        .syn_dport      (syn_dport),
        .syn_seq        (syn_seq),
        .syn_wnd        (syn_wnd),
        .ack_obs        (rx_ack_obs),      // ⭐ r6 (L-A): 见 u_tcp_tx 的 ack_seen 门
        .ack_obs_id     (rx_ack_obs_id),
        .cam_q_sip      (cam_q_sip),
        .cam_q_dip      (cam_q_dip),
        .cam_q_sport    (cam_q_sport),
        .cam_q_dport    (cam_q_dport),
        .cam_q_hit      (cam_q_hit),
        .cam_q_id       (cam_q_id),
        .stat_pass          (rx_stat_pass),
        .stat_drop_nonmatch (rx_stat_nonmatch),
        .stat_drop_ipcsum   (rx_stat_ipcsum),
        .stat_drop_crc      (rx_stat_crc),
        .stat_drop_seq      (rx_stat_seq),
        .stat_ack           (rx_stat_ack),
        .stat_ack_adv       (rx_stat_ack_adv),   // 构建 F: W68 的源 (推进 ACK 事件数)
        .stat_bytes         (rx_stat_bytes_tcp),
        .dbg_state          (rx_dbg_state),
        .dbg_accept         (rx_dbg_accept),
        .dbg_emitv          (rx_dbg_emitv),
        .dbg_plen_l         (rx_dbg_plen_l),
        .dbg_pcount         (rx_dbg_pcount),
        .dbg_w2_tlen        (rx_dbg_w2_tlen),
        .dbg_stat_drop_seq  (rx_dbg_drop_seq),
        .dbg_stat_drop_crc  (rx_dbg_drop_crc),
        .dbg_stat_drop_nonmatch (rx_dbg_drop_nonmatch),
        .dbg_stat_drop_ipcsum   (rx_dbg_drop_ipcsum),
        .dbg_stat_drop_trunc    (rx_dbg_drop_trunc),
        .dbg_stat_pass      (rx_dbg_pass),
        // P4b-7-P6 RX-TRACE: emit 侧探针 (RXT 环条目)
        .dbg_emit_l         (rx_dbg_emit_l),
        .dbg_pay_r          (rx_dbg_pay_r),
        .dbg_pcount2        (rx_dbg_pcount2),
        .dbg_fend           (rx_dbg_fend),
        // P4b-7-P6 三站词计数 (第 2 站) + 头字计数器 (RXT 条目 [26:24])
        .dbg_stat_words_in  (rx_dbg_words_in),
        .dbg_wcnt           (rx_dbg_wcnt)
    );

    tcp_echo #(
`ifdef P11_DUAL
        .D(16384), .AW(14)          // C4: 每口 128KB (8x12KB 全在一口的硬约束)
`else
        .D(8192),  .AW(13)          // 历史 64KB (C1/C3 行为回归)
`endif
        , .PER_CONN_OCC(`P11_APP8_OCC)   // v6: 0x34=0 / 0x35=1
    ) u_tcp_echo (
        .clk            (dp_clk),
        .rst_n          (dp_rst_n),
        .s_axis_tdata   (pay_tdata),
        .s_axis_tkeep   (pay_tkeep),
        .s_axis_tvalid  (pay_tvalid),
        .s_axis_tready  (pay_tready),
        .s_axis_tlast   (pay_tlast),
        .s_axis_tuser   (pay_tuser),
        .fend           (pay_fend),
        .ferr           (pay_ferr),
        .meta_valid     (pay_meta_valid),
        .meta_conn_id   (pay_meta_conn_id),
        .meta_len       (pay_meta_len),
        .m_axis_tdata   (eco_tdata),
        .m_axis_tkeep   (eco_tkeep),
        .m_axis_tvalid  (eco_tvalid),
        .m_axis_tready  (eco_tready),
        .m_axis_tlast   (eco_tlast),
        .m_axis_tid     (eco_tid),
        .stat_echo      (eco_stat_echo),
        .stat_drop_crc  (eco_stat_drop_crc),
        .stat_tlast_wr  (eco_dbg_tlast_wr),
        .stat_tlast_fwd (eco_dbg_tlast_fwd),
        .dbg_fifo_full  (eco_dbg_fifo_full),
        .dbg_state      (eco_dbg_state),
        .dbg_fifo_empty (eco_dbg_fifo_empty),
        .dbg_fifo_wptr  (eco_dbg_fifo_wptr),
        .dbg_fifo_rptr  (eco_dbg_fifo_rptr),
        .dbg_rd_addr    (eco_dbg_fifo_tladdr),     // P4c: [12:0] 直连 (AW=13)
        .dbg_rd_side    (eco_dbg_fifo_tlside),
        .i_occ_rd_id    (app_winq_rd_id),
        .o_occ_rd       (app_occ_rd),
        .o_occ_rd_id    (app_occ_rd_id),
        .stat_occ_underflow (),
        .stat_cq_ovf        ()
    );

    // ---- P4b-7-P6: tcp_echo -> tcp_tx_frame 1-deep 全速流水寄存器 (拆临界
    //     路径: tcp_echo u_fifo RAMB36E1 -> u_csum acc; 77b = tkeep+last+data+tid) ----
    axis_pipe #(.W(77)) u_eco_pipe (
        .clk            (dp_clk),
        .rst_n          (dp_rst_n),
        .s_data         ({eco_tkeep, eco_tlast, eco_tdata, eco_tid}),
        .s_valid        (eco_tvalid),
        .s_ready        (eco_tready),
        .m_data         (eco2_pack),
        .m_valid        (eco2_tvalid),
        .m_ready        (eco2_tready)
    );

    // ---- p9 orphan fix: CAM 写 mux (scfg 优先; 孤儿清 = 该槽五字段全 0) ----
    //   issue 门已保证 scfg_busy 期间不发 orphan_cam_clr, 这里的 scfg 优先是
    //   第二道防线 (同拍碰撞时 CAM 内容必须是 scfg 的新值, 不能是清 0)。
    wire        cam_cfg_wr_mux   = scfg_cam_wr | orphan_cam_clr;
    wire [3:0]  cam_cfg_addr_mux = scfg_cam_wr ? scfg_cam_addr : orphan_cam_slot;
    wire [31:0] cam_cfg_sip_mux  = scfg_cam_wr ? scfg_cam_sip   : 32'd0;
    wire [31:0] cam_cfg_dip_mux  = scfg_cam_wr ? scfg_cam_dip   : 32'd0;
    wire [15:0] cam_cfg_sport_mux= scfg_cam_wr ? scfg_cam_sport : 16'd0;
    wire [15:0] cam_cfg_dport_mux= scfg_cam_wr ? scfg_cam_dport : 16'd0;
    wire [47:0] cam_cfg_dmac_mux = scfg_cam_wr ? scfg_cam_dmac  : 48'd0;

    // ---- P11 P2-甲: 16 槽端口位数组 (与 CAM 写 mux 同拍同址同源) ----
    //   语义: 1 = 该连接的本地 IP == IP_B (ch0/J7)。同拍同址同源不变式:
    //   写口与 u_cam 的 cfg_wr/addr/dip 完全同一组 mux 信号; 读口用 cam_rd_id
    //   (L-1: 不写 rb_id, 避免未来 mux 改动分叉)。
    //   复位 0 ⇒ 非 DUAL/未配置槽恒端口 0 (ch1, 安全口)。
`ifdef DUAL_SFP_A
    reg [15:0] cam_port_arr;
    always @(posedge dp_clk or negedge dp_rst_n) begin
        if (!dp_rst_n) cam_port_arr <= 16'd0;
        else if (cam_cfg_wr_mux)
            cam_port_arr[cam_cfg_addr_mux] <= (cam_cfg_dip_mux == IP_B_5);
    end
    wire cam_rd_port = cam_port_arr[cam_rd_id];
`else
    wire cam_rd_port = 1'b0;
`endif

    tcp_cam u_cam (
        .clk            (dp_clk),
        .rst_n          (dp_rst_n),
        .cfg_wr         (cam_cfg_wr_mux),
        .cfg_addr       (cam_cfg_addr_mux),
        .cfg_sip        (cam_cfg_sip_mux),
        .cfg_dip        (cam_cfg_dip_mux),
        .cfg_sport      (cam_cfg_sport_mux),
        .cfg_dport      (cam_cfg_dport_mux),
        .cfg_dmac       (cam_cfg_dmac_mux),
        .q_sip          (cam_q_sip),
        .q_dip          (cam_q_dip),
        .q_sport        (cam_q_sport),
        .q_dport        (cam_q_dport),
        .q_id           (cam_q_id),
        .q_hit          (cam_q_hit),
        .rd_id          (cam_rd_id),
        .rd_dmac        (cam_rd_dmac),
        .rd_sip         (cam_rd_sip),
        .rd_dip         (cam_rd_dip),
        .rd_sport       (cam_rd_sport),
        .rd_dport       (cam_rd_dport)
    );

    // ⭐ TXRING-ALIAS R2′ (2026-12-05): 16 拍轮扫的"环安全跨度"位 (每连接)。
    //   **写口零负载**: 只经 tcb 的新读口 D 读阵列, 不挂 upd_wr/sel/id/val。
    //   K = 56,916 = 61,440 − 3×1,508: 扫描值最多滞后 16 拍 (至多 2 帧完成,
    //   每次 ≤1,508 B 含 abort 余量) + 本帧启动 ≤1,508 B ⇒ 环写指针
    //   H ≤ snd_una + 61,440 < snd_una + 65,536 (未 ACK 字节永不被覆盖)。
    localparam [31:0] R2_SPAN_K = 32'd56916;
    reg  [3:0]  sp_scan;
    reg  [15:0] span_ok_w;
    wire [31:0] sp_snd_nxt, sp_snd_una;
    always @(posedge dp_clk or negedge dp_rst_n) begin
        if (!dp_rst_n) begin
            sp_scan   <= 4'd0;
            span_ok_w <= 16'd0;
        end else begin
            sp_scan <= sp_scan + 4'd1;
            span_ok_w[sp_scan] <= (sp_snd_nxt <= (sp_snd_una + R2_SPAN_K));
        end
    end
    assign tcb_span_ok = span_ok_w[rb_id];

    tcb #(.WIN_CAP(WIN_CAP_5)) u_tcb (   // = tcp_tx_frame.RING_CAP (同源 localparam)
        .clk            (dp_clk),
        .rst_n          (dp_rst_n),
        // P5: 组合读口 C (app_ctrl 轮扫; 默认模式消费者不存在, 无副作用)
        .rc_id          (rc_id),
        .rc_snd_nxt     (rc_snd_nxt),
        .rc_snd_una     (rc_snd_una),
        .rc_rcv_nxt     (rc_rcv_nxt),
        .rc_rcv_wnd     (rc_rcv_wnd),
        .rc_snd_wnd     (rc_snd_wnd),
        .rc_state       (rc_state),
        .ra_id          (ra_id),
        .ra_rcv_nxt     (ra_rcv_nxt),
        .ra_snd_nxt     (ra_snd_nxt),
        .ra_snd_una     (ra_snd_una),
        .ra_rcv_wnd     (ra_rcv_wnd),
        .ra_snd_wnd     (),
        .ra_state       (ra_state),
        .ra_wscale      (ra_wscale),
        .rb_id          (rb_id),
        .rb_rcv_nxt     (rb_rcv_nxt),
        .rb_snd_nxt     (rb_snd_nxt),
        .rb_snd_una     (rb_snd_una),
        .rb_rcv_wnd     (rb_rcv_wnd),
        .rb_snd_wnd     (rb_snd_wnd),
        .rb_state       (rb_state),
        .sd_id          (sp_scan),
        .sd_snd_nxt     (sp_snd_nxt),
        .sd_snd_una     (sp_snd_una),
        .win_id         (rb_id),
        .win_open       (win_open),
        .win_inflight   (win_inflight),
        .win_wnd_eff    (win_wnd_eff),
        .dbg_state_all  (dg_tcb_state),   // P11_DIAG_SLOT: 全槽 state 阵列
        .dbg_snd_nxt0   (dbg_snd_nxt0),
        .dbg_snd_una0   (dbg_snd_una0),
        .dbg_rcv_nxt0   (dbg_rcv_nxt0),
        .dbg_snd_wnd0   (dbg_snd_wnd0),
        .dbg_wscale0    (dbg_wscale0),
        .dbg_state0     (dbg_state0),
        .upd_wr         (tcb_wr),
        .upd_id         (tcb_id),
        .upd_sel        (tcb_sel),
        .upd_val        (tcb_val)
    );

    // ---- TCB 更新仲裁 (组合, tx > rx > cfg 级; cfg 级 = slow_cfg_adp, 带 gnt) ----
    // P5b C5: APP_MODE 追加第 4 级 fc (窗口纠偏写), **最低**优先级 (在 cfg 之下)。
    // 硬约束: scfg_gnt 表达式逐字不变 (cfg 语义/时序逐位不变是 P5b 的硬门);
    // 原三级式也逐字保留在 `else 支 (默认构建源文本不变 ⇒ 逐位等价)。
    wire        sel_tx = tx_upd_wr;
    wire        sel_rx = !sel_tx && rx_upd_wr;
    assign rx_upd_gnt = sel_rx;
    assign scfg_gnt   = !sel_tx && !sel_rx && scfg_upd_wr;  // cfg 级授权: 空即给
`ifdef APP_MODE
    // sel_fc: fc 请求 (app_ctrl 电平 + gnt 握手) 只有在 tx/rx/cfg 三级都没请求时
    // 才落地。mux 链里 scfg 的选择条件用 scfg_upd_wr (不是 scfg_gnt) 保持与原来
    // 等价 —— 原式 `sel_tx ? tx : sel_rx ? rx : scfg` 在 sel_tx||sel_rx 时 scfg
    // 分支不可达, 加 fc 后同理 (前两支已覆盖)。
    wire        sel_fc = !sel_tx && !sel_rx && !scfg_upd_wr && fc_upd_wr;
    assign tcb_wr  = sel_tx || sel_rx || (scfg_upd_wr && scfg_gnt) || sel_fc;
    assign tcb_sel = sel_tx ? tx_upd_sel : (sel_rx ? rx_upd_sel :
                     (scfg_upd_wr ? scfg_upd_sel : fc_upd_sel));
    assign tcb_id  = sel_tx ? tx_upd_id  : (sel_rx ? rx_upd_id  :
                     (scfg_upd_wr ? scfg_upd_id  : fc_upd_id));
    assign tcb_val = sel_tx ? tx_upd_val : (sel_rx ? rx_upd_val :
                     (scfg_upd_wr ? scfg_upd_val : fc_upd_val));
    assign fc_gnt  = sel_fc;
`ifdef P11_DIAG_SLOT
    // =====================================================================
    // P11_DIAG_SLOT (2026-11-28): TCB state 写历史 (逐槽粘滞位)
    //   st1_seen  : 该槽收到过 state=1 写 (slow_cfg_adp ADD)
    //   st0_aft1  : 最近一次 state 写为 0, 且发生在某次 state=1 之后
    //   st0_fc    : 那次 state=0 写来自 fc 级 (1) 还是 cfg 级 DEL (0)
    //   判读 (停滞槽 S):
    //     live_state[S]=0 & st0_aft1[S]=1 & st0_fc[S]=1 ⇒ fc 写 0 (无事件路径)
    //     live_state[S]=0 & st0_aft1[S]=1 & st0_fc[S]=0 ⇒ DEL 写 0 (应有 ev_down)
    //     live_state[S]=0 & st0_aft1[S]=0            ⇒ state=1 从未落地
    // =====================================================================
    wire dg_st_wr   = tcb_wr && (tcb_sel == 3'd5);
    wire dg_st_scfg = dg_st_wr && scfg_upd_wr && !sel_tx && !sel_rx;
    wire dg_st_fc   = dg_st_wr && sel_fc;
    reg [15:0] dg_st1_seen_r, dg_st0_aft1_r, dg_st0_fc_r;
    // P11_DIAG_INST: 连续 ADD 数 (2 bit/槽, 饱和 3; DEL 清 0)
    //   = 2 表示同一槽在一条 DEL 之前收到过两次 state=1 写 ⇒ 槽被复用/碰撞
    reg [31:0] dg_add_run_r;
    always @(posedge dp_clk or negedge dp_rst_n) begin
        if (!dp_rst_n) begin
            dg_st1_seen_r <= 16'd0; dg_st0_aft1_r <= 16'd0; dg_st0_fc_r <= 16'd0;
            dg_add_run_r  <= 32'd0;
        end else begin
            if (dg_st_scfg && tcb_val[0]) begin
                dg_st1_seen_r[tcb_id] <= 1'b1;
                dg_st0_aft1_r[tcb_id] <= 1'b0;
                if (dg_add_run_r[2*tcb_id +: 2] != 2'd3)
                    dg_add_run_r[2*tcb_id +: 2] <= dg_add_run_r[2*tcb_id +: 2] + 2'd1;
            end
            if ((dg_st_scfg && !tcb_val[0]) || dg_st_fc) begin
                dg_st0_aft1_r[tcb_id] <= 1'b1;
                dg_st0_fc_r[tcb_id]   <= dg_st_fc;
                dg_add_run_r[2*tcb_id +: 2] <= 2'd0;
            end
        end
    end
    assign dg_st1_seen = dg_st1_seen_r;
    assign dg_st0_aft1 = dg_st0_aft1_r;
    assign dg_st0_fc   = dg_st0_fc_r;
    assign dg_add_run  = dg_add_run_r;
    // P11_DIAG_INST: app 域状态 2FF 同步 (准静态; 诊断用, 不做握手)
    always @(posedge dp_clk or negedge dp_rst_n) begin
        if (!dp_rst_n) begin dg_inst_s0 <= 64'd0; dg_inst_s1 <= 64'd0; end
        else begin dg_inst_s0 <= dg_inst_a; dg_inst_s1 <= dg_inst_s0; end
    end
`else
    assign dg_st1_seen = 16'd0;
    assign dg_st0_aft1 = 16'd0;
    assign dg_st0_fc   = 16'd0;
`endif
`else
    assign tcb_wr  = sel_tx || sel_rx || (scfg_upd_wr && scfg_gnt);
    assign tcb_sel = sel_tx ? tx_upd_sel : (sel_rx ? rx_upd_sel : scfg_upd_sel);
    assign tcb_id  = sel_tx ? tx_upd_id  : (sel_rx ? rx_upd_id  : scfg_upd_id);
    assign tcb_val = sel_tx ? tx_upd_val : (sel_rx ? rx_upd_val : scfg_upd_val);
    // P11_DIAG_SLOT 线束在非 APP_MODE 构建无消费者/无驱动源 ⇒ 常量占位
    assign dg_st1_seen = 16'd0;
    assign dg_st0_aft1 = 16'd0;
    assign dg_st0_fc   = 16'd0;
`endif

    // ---- SYN 应答器已拆除 (P4b 慢路径 HLS 正式握手) — slow_cfg_adp ----
    // P4b-4 审查 finding: rst_n 必须跟 HLS 看门狗复位 — HLS 被 hls_rst_n
    // 复位时若 8 词记录写一半 (FIFO 残留 1..7 词), 解析会永久错位
    // (垃圾记录误开/误删连接)。同拍复位清 FIFO/state/wcnt。
    // P11 P3 (C4): 单份双 IP HLS 的 cfg 8 词记录先过 slow_cfg_demux, 按
    //   w2/slot_port 分到每口一套 slow_cfg_adp (设计件 §5.2)。非 C4: 直连。
    wire [31:0] cfg0_tdata;
    wire        cfg0_tvalid, cfg0_tready;
    wire [7:0]  cfg_slot_port;          // C4: 槽属主映射 (非 C4 恒 0)
    wire [31:0] cfg_stat_slot_oor, cfg_stat_port_mismatch;
`ifdef P11_DUAL
    wire [31:0] cfg1_tdata;
    wire        cfg1_tvalid, cfg1_tready;
    wire        cfg_demux_tready;
    // R1 半开老化: ADD 记录命中 (清 slot_dead[cid]); 非 C4 构建恒 0
    wire        cfg_add_hit;
    wire [3:0]  cfg_add_slot;
    slow_cfg_demux #(.IP_B(IP_B_5)) u_cfg_demux (
        .clk(dp_clk), .rst_n(reset_n & hls_rst_n),
        .s_axis_tdata(hls_cfg_tdata), .s_axis_tvalid(hls_cfg_tvalid),
        .s_axis_tready(cfg_demux_tready),
        .d0_tdata(cfg0_tdata), .d0_tvalid(cfg0_tvalid), .d0_tready(cfg0_tready),
        .d1_tdata(cfg1_tdata), .d1_tvalid(cfg1_tvalid), .d1_tready(cfg1_tready),
        .slot_port(cfg_slot_port),
        .o_add_hit(cfg_add_hit), .o_add_slot(cfg_add_slot),
        .stat_slot_oor(cfg_stat_slot_oor),
        .stat_cfg_port_mismatch(cfg_stat_port_mismatch)
    );
    assign hls_cfg_tready = cfg_demux_tready;
`else
    // 2026-11-29 gate fix: cfg_add_hit/cfg_add_slot 原先只在 `ifdef P11_DUAL 分支里
    //   声明, 而本分支照样给它们赋值 ⇒ 非 C4 构建里它们成了**隐式 1 位网**
    //   (slot_dead 块的 cfg_add_slot[3] 索引在 xvlog 报 10-3186), 自 R1 老化
    //   提交 (8ffeae34) 起默认构建 (p5_wrapper / p7b_chain / g6_p11_dual /
    //   p11_negctl_cfg) 全部编译失败。声明移进本分支 = 纯编译面修复,
    //   P11_DUAL 分支网表逐位不变。
    wire        cfg_add_hit;
    wire [3:0]  cfg_add_slot;
    assign cfg0_tdata  = hls_cfg_tdata;
    assign cfg0_tvalid = hls_cfg_tvalid;
    assign hls_cfg_tready = cfg0_tready;
    assign cfg_slot_port = 8'd0;
    assign cfg_add_hit  = 1'b0;
    assign cfg_add_slot = 4'd0;
    assign cfg_stat_slot_oor = 32'd0;
    assign cfg_stat_port_mismatch = 32'd0;
`endif

    slow_cfg_adp #(.RCV_WND_INIT(RCV_WND_INIT_5)) u_slow_cfg (
        .clk            (dp_clk),
        .rst_n          (reset_n & hls_rst_n),
        .s_axis_tdata   (cfg0_tdata),
        .s_axis_tvalid  (cfg0_tvalid),
        .s_axis_tready  (cfg0_tready),
        .cam_cfg_wr     (scfg_cam_wr),
        .cam_cfg_addr   (scfg_cam_addr),
        .cam_cfg_sip    (scfg_cam_sip),
        .cam_cfg_dip    (scfg_cam_dip),
        .cam_cfg_sport  (scfg_cam_sport),
        .cam_cfg_dport  (scfg_cam_dport),
        .cam_cfg_dmac   (scfg_cam_dmac),
        .upd_wr         (scfg_upd_wr),
        .upd_id         (scfg_upd_id),
        .upd_sel        (scfg_upd_sel),
        .upd_val        (scfg_upd_val),
        .cfg_gnt        (scfg_gnt),
        .stat_add       (scfg_stat_add),
        .stat_del       (scfg_stat_del),
        .o_busy         (scfg_busy),      // p9: 记录进行中 (CAM 清 issue 门)
        // P5: 连接事件源 (纯加输出; 默认模式无消费者)
        .ev_up          (scfg_ev_up),
        .ev_down        (scfg_ev_down),
        .ev_slot        (scfg_ev_slot),
        .ev_peer_ip     (scfg_ev_peer_ip),
        .ev_peer_port   (scfg_ev_peer_port),
        .ev_peer_mac    (scfg_ev_peer_mac)
    );

    // ---- TX ACK: synp 已拆除, 仅 tcp_rx 的 ACK 请求 (P4b 握手 SYN+ACK 由
    //      HLS 慢路径直接发出, 不走 fast TX) ----
    // P5: 合并结构留好 (ACK 优先级 rx > fin/rst push)。本阶段 fin_push/rst_push
    // 恒 0 (FIN/RST 由 tcp_tx_frame 自己按 fin_req/rst_req 扫描排队, 不需要
    // app 侧推 ACK 条目); P5c/P5d 若需即时推送再驱动这两根线。
    wire        fin_push = 1'b0;
    wire        rst_push = 1'b0;
    // P5b: wu **不并入** tx_ack_req — 走 tcp_tx_frame 的专用 wu_req/wu_gnt 口
    // (C7 修正版: wu 条目在 ackq 内是最低优先级, 且 wu_gnt 必须与"条目确实入队"
    //  严格等价)。若把 wu 并进 ack_req: ① ack_req 在 ackq_din 里最高优先 ⇒ wu
    // 会盖过 fin_repush (违反 C7 "FIN 重推不可被抢"); ② tcp_tx_frame 的
    // wu_push 恒假 ⇒ wu_gnt 恒 0 ⇒ app_ctrl 的 wu_pend 永不清 ⇒ 每拍都推一条
    // wu 值的 ACK (ACK 风暴); ③ 电平请求在 ackq 满时每拍给 stat_ack_drop 计数
    // (观测污染)。三条都致命, 故此处只用专用口。
    wire        tx_ack_req = rx_ack_req | fin_push | rst_push;
    wire [3:0]  tx_ack_id  = rx_ack_id;
    wire [31:0] tx_ack_val = rx_ack_val;
    wire        tx_ack_syn = 1'b0;
    wire        tx_ack_fin = 1'b0;
    wire        tx_ack_rst = 1'b0;
    // P5: FIN/RST 请求源 (APP_MODE = app_ctrl; 默认 = 恒 0, P4 行为不变)
    wire [15:0] tx_fin_req, tx_rst_req, tx_fin_sent;
    wire [31:0] tx_stat_drop_len, tx_stat_fin, tx_stat_rst;
    // tx_retx_id_o: p9 前置声明 (见 u_app_ctrl 之前的线网块)
    // P5b: wu 通道 (默认构建 = 常量 0 ⇒ 逐位等价; APP_MODE = app_ctrl)
    wire        app_wu_req_t, app_wu_gnt_t;
    wire [3:0]  app_wu_id_t;
    wire [31:0] app_wu_val_t;
`ifdef APP_MODE
    assign tx_fin_req = app_fin_req;
    assign tx_rst_req = app_rst_req;
    assign app_fin_sent = tx_fin_sent;
    assign app_wu_req_t = app_wu_req;
    assign app_wu_id_t  = app_wu_id;
    assign app_wu_val_t = app_wu_val;
    assign app_wu_gnt   = app_wu_gnt_t;
`else
    assign tx_fin_req = 16'h0;
    assign tx_rst_req = 16'h0;
    assign app_wu_req_t = 1'b0;
    assign app_wu_id_t  = 4'd0;
    assign app_wu_val_t = 32'd0;
`endif

    // ⭐ r6 (L-A, 2026-10-08): 对端 ACK 观测位图 —— tcp_tx_frame 的 app 数据启动门。
    //   置位 = tcp_rx.ack_obs (对端 ACK 帧, FCS 好 + CAM 命中); 清位 = 建连事件
    //   (scfg_ev_up/slot —— 与 D1 的 fin_sent_r 清位同一脉冲族; 同拍时清优先)。
    //   动机 (P7B_RETXFIX.md §3.10 板级定案): SYN-ACK 由慢路径发, 被 tx_arb 的
    //   TCP 严格优先饿死 ~14 µs; 期间放出的 app 数据帧被 SYN_SENT 态对端静默
    //   丢弃 ⇒ 建连初始洞 (r5 实测 8–19 帧/连 ⇒ 22/30 连各付一次 20 ms RTO)。
    //   对端 ACK 只可能在 SYN-ACK 上线之后出现 ⇒ 用它当"SYN-ACK 已出"的见证。
    reg  [15:0] ack_seen_w;
    always @(posedge dp_clk or negedge dp_rst_n) begin
        if (!dp_rst_n) ack_seen_w <= 16'h0;
        else begin
            if (rx_ack_obs)  ack_seen_w[rx_ack_obs_id] <= 1'b1;
            if (scfg_ev_up)  ack_seen_w[scfg_ev_slot]  <= 1'b0;  // 建连事件清 (清优先)
        end
    end

    // ---- P11 P3 (C4): 第 0 套 tcp_tx_frame 的外部重传环口 ----
    //   C4: 接 u_retx_pool (共享 8 槽); 其它配置: EXTERNAL_RETX=0 ⇒ 内部
    //   retx_ram, 这些线无消费者 (综合剪掉)。
    wire        tx_ext_wr_en, tx_ext_rd_en;
    wire [3:0]  tx_ext_w_conn, tx_ext_r_conn;
    wire [15:0] tx_ext_w_seq, tx_ext_r_seq;
    wire [63:0] tx_ext_w_data;
    wire [3:0]  tx_ext_w_n;
    wire [63:0] tx_ext_r_data;

    // ⭐ 现役构建配置 (persist 自 **0x1D** 起开; 本版 **0x24** 沿用):
    //   `.PERSIST_EN(1'b1)` = persist **开**
    //   (发送侧**零窗探询** —— RFC 1122 §4.2.2.17 **MUST-36**; 设计件
    //    `_proj_10g/notes/P7B_PERSIST_DESIGN.md` v3 §1.1 候选 A)。
    //   · 内容 = **persist 刀** (含 **P-1 修复**): 机制 = 每连接一条独立 persist 计时器
    //     (与 `rto_timer` 分离), 窗锁 0 且 `snd_nxt != snd_una` 时武装; 探询段**不进重放机**。
    //     ⚠️ 同节 SHOULD ("retransmit the old data normally") **未字面采纳** —— 用 MUST-36 +
    //     一条**有界**的旧数据探询段满足意图 (设计件 §1.2 / §9-⑤)。
    //   · P-1 修复 (2026-10-11 已入库 `6b7d00e`; 证据 = `_proj_10g/notes/
    //     p7b_persist_impl_review_20261011/`, 见其 `P1_FIX_INDEX.txt`):
    //     ① T+2 捕获块**前移**到 `cfg_up` 块**之前** (同拍冲突 = 清位路径赢);
    //     ② `cfg_up` 同 id 支同时清 `ps_rd_d1/ps_rd_d2` ⇒ 「待发期间 cfg_up ⇒ 0」在
    //     **同拍**与**在飞**两个意义上都闭合 (实测臂 D7A: `rdy` 存活 7 拍 → **0**)。
    //   · 0x1C 版此处为 `1'b0` 的"可证惰性"论证 (静态检查零例外 + arm B 逐字同) 见
    //     `_proj_10g/notes/p7b_build_0x1C/REPORT.md` (历史)。
    //   · 回退点 = 这一处改回 `1'b0` (参数默认值 = `1'b0`, 见 `rtl/tcp_tx_frame.v:299`)。
    // ⛔ 2026-10-17 p9 实施轮: 还原 `.PERSIST_EN(1'b1)` —— HEAD 是 0x29 拆刀态
    //   (persist 关 = 幽灵配置); 不还原就交付一个"零窗完全静默"的位流.
    tcp_tx_frame #(.RING_CAP(WIN_CAP_5), .PERSIST_EN(1'b1),
                   // P11 P3: C4 = 每口 tcp_tx_frame 用本口常量源 IP (PER_CONN_SRC_IP=0)
                   //   + 共享 8 槽 retx (EXTERNAL_RETX=1); C3 保持每连接源 IP。
                   .PER_CONN_SRC_IP(P11_DUAL_DEF ? 1'b0 : DUAL_SFP_A_DEF),
                   .EXTERNAL_RETX(P11_DUAL_DEF),
                   .E1A_EN(P11_DUAL_DEF),
                   .DRAIN_EN(1'b1),
                   .SPAN_GUARD_EN(1'b1)) u_tcp_tx (   // ⭐ R2′: 发送侧环跨度门
        .clk            (dp_clk),
        .rst_n          (dp_rst_n),
        .s_axis_tdata   (txin_tdata),
        .s_axis_tkeep   (txin_tkeep),
        .s_axis_tvalid  (txin_tvalid),
        .s_axis_tready  (txin_tready),
        .s_axis_tlast   (txin_tlast),
        .s_axis_tid     (txin_tid),
        .ack_req        (tx_ack_req),
        .ack_id         (tx_ack_id),
        .ack_val        (tx_ack_val),
        .ack_syn        (tx_ack_syn),
        .ack_seen_i     (ack_seen_w),   // ⭐ r6 (L-A): 对端 ACK 观测位图 (见上)
        // P5: FIN/RST 通道 (APP_MODE 由 app_ctrl 驱动; 默认模式恒 0 =
        // 与 P4 逐位相同)
        .ack_fin        (tx_ack_fin),
        .ack_rst        (tx_ack_rst),
        .fin_req        (tx_fin_req),
        .rst_req        (tx_rst_req),
        // P5a 复核 D1 修复: cfg ADD 收尾脉冲 -> 清该槽 FIN/RST 已发标志
        // (背靠背 DEL→ADD 同槽重连时, 扫描路径采不到 state=0, 会永久卡死连接)
        .cfg_up         (scfg_ev_up),
        .cfg_up_id      (scfg_ev_slot),
        // P5b: 窗口更新 (wu) 条目通道 (app_ctrl; 默认模式无此模块 ⇒ 见 `else)
        .wu_req         (app_wu_req_t),
        .wu_id          (app_wu_id_t),
        .wu_val         (app_wu_val_t),
        .wu_gnt         (app_wu_gnt_t),
        .o_fin_sent     (tx_fin_sent),
        // P5c-T3 G3: abort fence (RST 已发出) -> u_app_ctrl.rst_sent
        // (声明在 P5 前置线网块; 默认构建无消费者 ⇒ 空接也可能, 但显式接线
        //  保证两个构建的端口表一致 — C12)
        .o_rst_sent     (tx_rst_sent),
        .o_retx_id      (tx_retx_id_o),
        .o_dbg_tx       (tx_dbg_bundle),   // P11 DIAG 0x3D: W98/W99 (纯观测)
        .rb_id          (rb_id),
        .rb_snd_nxt     (rb_snd_nxt),
        .rb_rcv_nxt     (rb_rcv_nxt),
        .rb_rcv_wnd     (rb_rcv_wnd),
        .rb_snd_una     (rb_snd_una),
        .rb_snd_wnd     (rb_snd_wnd),
        .rb_state       (rb_state),
        .win_open       (win_open),
        .span_ok        (tcb_span_ok),   // ⭐ R2′
        .win_inflight   (win_inflight),
        .win_wnd_eff    (win_wnd_eff),
        .upd_wr         (tx_upd_wr),
        .upd_id         (tx_upd_id),
        .upd_sel        (tx_upd_sel),
        .upd_val        (tx_upd_val),
        .cam_rd_id      (cam_rd_id),
        .cam_rd_dmac    (cam_rd_dmac),
        .cam_rd_sip     (cam_rd_sip),
        .cam_rd_sport   (cam_rd_sport),
        .cam_rd_dport   (cam_rd_dport),
        // P11 P2-甲: per-connection local IP + 端口位 (PER_CONN_SRC_IP=0 时被折叠)
        .cam_rd_dip     (cam_rd_dip),
        .cam_rd_port    (cam_rd_port),
        .cfg_src_mac    (48'h000A3501FEC0),  // 00:0A:35:01:FE:C0 (P4 统一 HLS MAC)
        .cfg_src_ip     (IP_A_5),            // 192.168.100.2 (同值; 单一常量源)
        .m_axis_tdata   (tx_tdata),
        .m_axis_tkeep   (tx_tkeep),
        .m_axis_tvalid  (tx_tvalid),
        .m_axis_tready  (tx_tready),
        .m_axis_tlast   (tx_tlast),
        .o_port         (tx_port),          // P11: 本帧出口端口位 (TX demux)
        .stat_frames    (tx_stat_frames),
        .stat_bytes     (tx_stat_bytes),
        // P5b C9: ACK 计数补全 (板级病理定位缺观测: ACK 发没发/丢没丢)
        .stat_ack       (tx_stat_ack_w),
        .stat_ack_drop  (tx_stat_ack_drop_w),
        .stat_eend      (),
        .stat_drop_len  (tx_stat_drop_len),
        .stat_fin       (tx_stat_fin),
        .stat_rst       (tx_stat_rst),
        .stat_tlast_in  (tx_dbg_tlast_in),
        .retx_req       (tx_retx_req),
        .retx_id        (tx_retx_id),
        .retx_gnt       (tx_retx_gnt),
        .stat_retx      (tx_stat_retx),
        .stat_winstall  (tx_stat_winstall),   // 构建 E: W66 的源 (窗口门停顿)
        .stat_winstall_cap (tx_stat_winstall_cap), // 构建 F: W67 的源 (板帽侧那一份)
        .o_win_at_winstall (tx_win_at_winstall),   // 构建 F: W69 的源 (操作点锁存)
        // ⭐ P11 E1a-1: 12 字 (W85..W96; p7bdp 槽 41..52)
        .e1a_hist       (e1a_hist),
        .e1a_sum_total  (e1a_sum_total),
        .e1a_max_total  (e1a_max_total),
        .o_retx_hi      (tx_retx_hi),
        .o_retx_active  (tx_retx_active),
        // P11 TXRING-ALIAS MEAS (2026-12-05, R2′ 验证版专用; W57..W60 见 biz_w5x)
        .o_meas_span_max     (tx_meas_span_max),
        .o_meas_whi_skip     (tx_meas_whi_skip),
        .o_meas_ringovf      (tx_meas_ringovf),
        .o_meas_inflight_max (tx_meas_inflight_max),
        .dbg_wnd_open   (tx_dbg_wnd_open),
        .dbg_pay_full   (tx_dbg_pay_full),
        .dbg_sready     (tx_dbg_sready),
        .dbg_saxis_tvalid (tx_dbg_saxis_tvalid),
        .dbg_plen_r     (tx_dbg_plen_r),
        .dbg_state      (tx_dbg_state),
        .dbg_pay_wptr   (tx_dbg_pay_wptr),
        .dbg_pay_rptr   (tx_dbg_pay_rptr),
        .dbg_pay_full2  (tx_dbg_pay_full2),
        .dbg_pay_empty  (tx_dbg_pay_empty),
        .dbg_plen       (tx_dbg_plen),
        // P11 P3: EXTERNAL_RETX=1 时由 u_retx_pool 服务 (C4); 其它配置无消费者
        .ext_retx_wr_en (tx_ext_wr_en),
        .ext_retx_w_conn(tx_ext_w_conn),
        .ext_retx_w_seq (tx_ext_w_seq),
        .ext_retx_w_data(tx_ext_w_data),
        .ext_retx_w_n   (tx_ext_w_n),
        .ext_retx_rd_en (tx_ext_rd_en),
        .ext_retx_r_conn(tx_ext_r_conn),
        .ext_retx_r_seq (tx_ext_r_seq),
        .ext_retx_r_data(tx_ext_r_data)
    );

`ifdef P11_DUAL
    //=========================================================================
    // P11 P3 (C4): port1 (ch0/J7/IP_B) 第二套快路径 —— **同模块二次例化**
    //   设计件 §3.2 / §2.3: tcp_rx/tcp_echo/tcb/tcp_cam/app_ctrl/app_pattern/
    //   tcp_tx_frame 各 2 份, 不复制/派生模块文件。
    //   本块只做 fast path; 慢路径 merge/demux/cfg demux/共享池在下面 slow 段。
    //=========================================================================
    // ---- port1 RX: vlan_strip -> rx_classify ----
    wire [63:0] vs2_tdata;  wire [7:0] vs2_tkeep;
    wire        vs2_tvalid, vs2_tready, vs2_tlast, vs2_tuser, vs2_tcrs, vs2_terr;
    wire [31:0] vlan2_stat_stripped;
    vlan_strip #(.RESYNC_EN(VLAN_STRIP_RESYNC)) u_vlan_strip2 (
        .clk(dp_clk), .rst_n(dp_rst_n),
        .s_axis_tdata(ch0_dp_tdata), .s_axis_tkeep(ch0_dp_tkeep),
        .s_axis_tvalid(ch0_dp_tvalid), .s_axis_tready(ch0_dp_tready),
        .s_axis_tlast(ch0_dp_tlast), .s_axis_tuser(ch0_dp_tuser),
        .s_axis_tcrs(ch0_dp_tcrs), .s_axis_terr(ch0_dp_terr),
        .m_axis_tdata(vs2_tdata), .m_axis_tkeep(vs2_tkeep),
        .m_axis_tvalid(vs2_tvalid), .m_axis_tready(vs2_tready),
        .m_axis_tlast(vs2_tlast), .m_axis_tuser(vs2_tuser),
        .m_axis_tcrs(vs2_tcrs), .m_axis_terr(vs2_terr),
        .stat_stripped(vlan2_stat_stripped), .dbg_vlan()
    );
    wire [63:0] f2_tdata, s2_tdata;
    wire [7:0]  f2_tkeep, s2_tkeep;
    wire        f2_tvalid, f2_tready, f2_tlast, f2_tuser, f2_tcrs, f2_terr;
    wire        s2_tvalid, s2_tready, s2_tlast, s2_tuser, s2_tcrs, s2_terr;
    wire [31:0] cls2_stat_fast, cls2_stat_slow;
    wire [31:0] cls2_dbg_words_in, cls2_dbg_words_out;
    wire [31:0] cls2_dbg_ovf, cls2_dbg_route_ovf, cls2_dbg_stall_in;
    wire [4:0]  cls2_dbg_occ;
    rx_classify u_classify2 (
        .clk(dp_clk), .rst_n(dp_rst_n),
        .s_axis_tdata(vs2_tdata), .s_axis_tkeep(vs2_tkeep),
        .s_axis_tvalid(vs2_tvalid), .s_axis_tready(vs2_tready),
        .s_axis_tlast(vs2_tlast), .s_axis_tuser(vs2_tuser),
        .s_axis_tcrs(vs2_tcrs), .s_axis_terr(vs2_terr),
        .m_fast_tdata(f2_tdata), .m_fast_tkeep(f2_tkeep),
        .m_fast_tvalid(f2_tvalid), .m_fast_tready(f2_tready),
        .m_fast_tlast(f2_tlast), .m_fast_tuser(f2_tuser),
        .m_fast_tcrs(f2_tcrs), .m_fast_terr(f2_terr),
        .m_slow_tdata(s2_tdata), .m_slow_tkeep(s2_tkeep),
        .m_slow_tvalid(s2_tvalid), .m_slow_tready(s2_tready),
        .m_slow_tlast(s2_tlast), .m_slow_tuser(s2_tuser),
        .m_slow_tcrs(s2_tcrs), .m_slow_terr(s2_terr),
        .stat_fast(cls2_stat_fast), .stat_slow(cls2_stat_slow),
        .dbg_stat_words_in(cls2_dbg_words_in), .dbg_stat_words_out(cls2_dbg_words_out),
        .dbg_stat_ovf(cls2_dbg_ovf), .dbg_stat_route_ovf(cls2_dbg_route_ovf),
        .dbg_stat_stall_in(cls2_dbg_stall_in), .dbg_occ(cls2_dbg_occ)
    );

    // ---- port1 TCP RX 快路径 ----
    wire [63:0] pay2_tdata; wire [7:0] pay2_tkeep;
    wire        pay2_tvalid, pay2_tready, pay2_tlast;
    wire [1:0]  pay2_tuser;
    wire        pay2_fend, pay2_ferr, pay2_meta_valid;
    wire [31:0] pay2_meta_src_ip, pay2_meta_seq;
    wire [15:0] pay2_meta_src_port, pay2_meta_len;
    wire [3:0]  pay2_meta_conn_id;
    wire [3:0]  rc2_id;
    wire [31:0] rc2_snd_nxt, rc2_snd_una, rc2_rcv_nxt;
    wire [15:0] rc2_rcv_wnd, rc2_snd_wnd;
    wire [3:0]  rc2_state;
    wire [3:0]  ra2_id;
    wire [31:0] ra2_rcv_nxt, ra2_snd_nxt, ra2_snd_una;
    wire [15:0] ra2_rcv_wnd;
    wire [3:0]  ra2_state, ra2_wscale;
    wire        rx2_upd_wr, rx2_upd_gnt;
    wire [3:0]  rx2_upd_id;
    wire [2:0]  rx2_upd_sel;
    wire [31:0] rx2_upd_val;
    wire        rx2_ack_req;
    wire [3:0]  rx2_ack_id;
    wire [31:0] rx2_ack_val;
    wire        rx2_ack_obs;
    wire [3:0]  rx2_ack_obs_id;
    wire        tx2_retx_req, tx2_retx_gnt;
    wire [3:0]  tx2_retx_id;
    wire [31:0] tx2_retx_hi;
    wire        tx2_retx_active;
    wire [31:0] cam2_q_sip, cam2_q_dip;
    wire [15:0] cam2_q_sport, cam2_q_dport;
    wire        cam2_q_hit;
    wire [3:0]  cam2_q_id;
    tcp_rx u_tcp_rx2 (
        .ACC_MARGIN     (acc_margin_eff1),   // P3 H-3: 本口 ESTAB 数 (port0 用 acc_margin_eff)
        .clk            (dp_clk),
        .rst_n          (dp_rst_n),
        .s_axis_tdata   (f2_tdata), .s_axis_tkeep(f2_tkeep),
        .s_axis_tvalid  (f2_tvalid), .s_axis_tready(f2_tready),
        .s_axis_tlast   (f2_tlast), .s_axis_tuser(f2_tuser),
        .s_axis_tcrs    (f2_tcrs), .s_axis_terr(f2_terr),
        .cfg_suppress_data_ack(!APP_EN),
        .m_axis_tdata   (pay2_tdata), .m_axis_tkeep(pay2_tkeep),
        .m_axis_tvalid  (pay2_tvalid), .m_axis_tready(pay2_tready),
        .m_axis_tlast   (pay2_tlast), .m_axis_tuser(pay2_tuser),
        .fend           (pay2_fend), .ferr(pay2_ferr),
        .meta_valid     (pay2_meta_valid),
        .meta_src_ip    (pay2_meta_src_ip),
        .meta_src_port  (pay2_meta_src_port),
        .meta_len       (pay2_meta_len),
        .meta_conn_id   (pay2_meta_conn_id),
        .meta_seq       (pay2_meta_seq),
        .ra_id          (ra2_id), .ra_rcv_nxt(ra2_rcv_nxt),
        .ra_snd_nxt     (ra2_snd_nxt), .ra_snd_una(ra2_snd_una),
        .ra_rcv_wnd     (ra2_rcv_wnd), .ra_state(ra2_state), .ra_wscale(ra2_wscale),
        .ra_retx_hi     (tx2_retx_hi), .ra_retx_active(tx2_retx_active),
        .upd_wr         (rx2_upd_wr), .upd_id(rx2_upd_id),
        .upd_sel        (rx2_upd_sel), .upd_val(rx2_upd_val), .upd_gnt(rx2_upd_gnt),
        .ack_req        (rx2_ack_req), .ack_id(rx2_ack_id), .ack_val(rx2_ack_val),
        .retx_req       (tx2_retx_req), .retx_id(tx2_retx_id), .retx_gnt(tx2_retx_gnt),
        .syn_v(), .syn_smac(), .syn_sip(), .syn_sport(), .syn_dport(), .syn_seq(), .syn_wnd(),
        .ack_obs        (rx2_ack_obs), .ack_obs_id(rx2_ack_obs_id),
        .cam_q_sip      (cam2_q_sip), .cam_q_dip(cam2_q_dip),
        .cam_q_sport    (cam2_q_sport), .cam_q_dport(cam2_q_dport),
        .cam_q_hit      (cam2_q_hit), .cam_q_id(cam2_q_id),
        .stat_pass(), .stat_drop_nonmatch(), .stat_drop_ipcsum(), .stat_drop_crc(),
        .stat_drop_seq(), .stat_ack(), .stat_ack_adv(), .stat_bytes(),
        .dbg_state(), .dbg_accept(), .dbg_emitv(), .dbg_plen_l(), .dbg_pcount(),
        .dbg_w2_tlen(), .dbg_stat_drop_seq(), .dbg_stat_drop_crc(),
        .dbg_stat_drop_nonmatch(), .dbg_stat_drop_ipcsum(), .dbg_stat_drop_trunc(),
        .dbg_stat_pass(), .dbg_emit_l(), .dbg_pay_r(), .dbg_pcount2(), .dbg_fend(),
        .dbg_stat_words_in(), .dbg_wcnt()
    );

    // port1 echo (128KB) + 1-deep pipe
    // P11 APP8 v6: a2 winq/occ 读口线束必须先声明 (u_tcp_echo2 在 u_app_ctrl2 之前;
    // xvlog 对后声明会静默当 1 位隐式网 —— 见 P5e-T2 坑 24)。
    wire [3:0]  a2_winq_rd_id, a2_winq_rd_id_ev;
    wire [15:0] a2_winq_rd, a2_winq_rd_ev;
    wire [16:0] a2_occ_rd;
    wire [3:0]  a2_occ_rd_id;
    wire [63:0] e2b_tdata; wire [7:0] e2b_tkeep;
    wire        e2b_tvalid, e2b_tready, e2b_tlast;
    wire [3:0]  e2b_tid;
    wire [14:0] e2b_wptr, e2b_rptr;
    wire [63:0] e2c_tdata; wire [7:0] e2c_tkeep;
    wire        e2c_tvalid, e2c_tready, e2c_tlast;
    wire [3:0]  e2c_tid;
    wire [76:0] e2c_pack;
    assign {e2c_tkeep, e2c_tlast, e2c_tdata, e2c_tid} = e2c_pack;
    tcp_echo #(.D(16384), .AW(14), .PER_CONN_OCC(`P11_APP8_OCC)) u_tcp_echo2 (
        .clk(dp_clk), .rst_n(dp_rst_n),
        .s_axis_tdata(pay2_tdata), .s_axis_tkeep(pay2_tkeep),
        .s_axis_tvalid(pay2_tvalid), .s_axis_tready(pay2_tready),
        .s_axis_tlast(pay2_tlast), .s_axis_tuser(pay2_tuser),
        .fend(pay2_fend), .ferr(pay2_ferr),
        .meta_valid(pay2_meta_valid), .meta_conn_id(pay2_meta_conn_id),
        .meta_len(pay2_meta_len),
        .m_axis_tdata(e2b_tdata), .m_axis_tkeep(e2b_tkeep),
        .m_axis_tvalid(e2b_tvalid), .m_axis_tready(e2b_tready),
        .m_axis_tlast(e2b_tlast), .m_axis_tid(e2b_tid),
        .stat_echo(), .stat_drop_crc(), .stat_tlast_wr(), .stat_tlast_fwd(),
        .dbg_fifo_full(), .dbg_state(), .dbg_fifo_empty(),
        .dbg_fifo_wptr(e2b_wptr), .dbg_fifo_rptr(e2b_rptr),
        .dbg_rd_addr(14'd0), .dbg_rd_side(),
        .i_occ_rd_id(a2_winq_rd_id),
        .o_occ_rd(a2_occ_rd),
        .o_occ_rd_id(a2_occ_rd_id),
        .stat_occ_underflow(), .stat_cq_ovf()
    );
    axis_pipe #(.W(77)) u_eco_pipe2 (
        .clk(dp_clk), .rst_n(dp_rst_n),
        .s_data({e2b_tkeep, e2b_tlast, e2b_tdata, e2b_tid}),
        .s_valid(e2b_tvalid), .s_ready(e2b_tready),
        .m_data(e2c_pack), .m_valid(e2c_tvalid), .m_ready(e2c_tready)
    );
    wire [17:0] occ2_full18 = {(e2b_wptr - e2b_rptr), 3'b0};
    wire [16:0] app_rx_occ2 = occ2_full18[17] ? 17'h1FFFF : occ2_full18[16:0];
    // port1 app RX (零拷贝)
    wire [63:0] p1_rx_tdata = e2c_tdata;
    wire [7:0]  p1_rx_tkeep = e2c_tkeep;
    wire        p1_rx_tvalid = e2c_tvalid;
    wire        p1_rx_tready;
    wire        p1_rx_tlast = e2c_tlast;
    wire [3:0]  p1_rx_tid = e2c_tid;
    assign e2c_tready = p1_rx_tready;

    // ---- port1 TCB / CAM ----
    wire        tcb2_wr;
    wire [3:0]  tcb2_id;
    wire [2:0]  tcb2_sel;
    wire [31:0] tcb2_val;
    wire [3:0]  rb2_id;
    wire [31:0] rb2_rcv_nxt, rb2_snd_nxt, rb2_snd_una;
    wire [15:0] rb2_rcv_wnd, rb2_snd_wnd;
    wire [3:0]  rb2_state;
    wire        win2_open;
    wire        tcb2_span_ok;  // ⭐ R2′: u_tcb2 的每连接环安全跨度位
    wire [15:0] win2_inflight, win2_wnd_eff;
    wire        sel2_tx, sel2_rx, sel2_cfg, sel2_fc;
    wire        scfg2_gnt;
    wire [31:0] scfg2_stat_add, scfg2_stat_del;
    // ⭐ R2′ port1: 16 拍轮扫 (与 port0 同款; 写口零负载)。
    reg  [3:0]  sp2_scan;
    reg  [15:0] span_ok_w2;
    wire [31:0] sp2_snd_nxt, sp2_snd_una;
    always @(posedge dp_clk or negedge dp_rst_n) begin
        if (!dp_rst_n) begin
            sp2_scan   <= 4'd0;
            span_ok_w2 <= 16'd0;
        end else begin
            sp2_scan <= sp2_scan + 4'd1;
            span_ok_w2[sp2_scan] <= (sp2_snd_nxt <= (sp2_snd_una + R2_SPAN_K));
        end
    end
    assign tcb2_span_ok = span_ok_w2[rb2_id];

    tcb #(.WIN_CAP(WIN_CAP_5)) u_tcb2 (
        .clk(dp_clk), .rst_n(dp_rst_n),
        .rc_id(rc2_id), .rc_snd_nxt(rc2_snd_nxt), .rc_snd_una(rc2_snd_una),
        .rc_rcv_nxt(rc2_rcv_nxt), .rc_rcv_wnd(rc2_rcv_wnd),
        .rc_snd_wnd(rc2_snd_wnd), .rc_state(rc2_state),
        .ra_id(ra2_id), .ra_rcv_nxt(ra2_rcv_nxt), .ra_snd_nxt(ra2_snd_nxt),
        .ra_snd_una(ra2_snd_una), .ra_rcv_wnd(ra2_rcv_wnd), .ra_snd_wnd(),
        .ra_state(ra2_state), .ra_wscale(ra2_wscale),
        .rb_id(rb2_id), .rb_rcv_nxt(rb2_rcv_nxt), .rb_snd_nxt(rb2_snd_nxt),
        .rb_snd_una(rb2_snd_una), .rb_rcv_wnd(rb2_rcv_wnd),
        .rb_snd_wnd(rb2_snd_wnd), .rb_state(rb2_state),
        .sd_id(sp2_scan), .sd_snd_nxt(sp2_snd_nxt), .sd_snd_una(sp2_snd_una),
        .win_id(rb2_id), .win_open(win2_open),
        .win_inflight(win2_inflight), .win_wnd_eff(win2_wnd_eff),
        .dbg_state_all  (dg_tcb2_state),
        .dbg_snd_nxt0(), .dbg_snd_una0(), .dbg_rcv_nxt0(), .dbg_snd_wnd0(),
        .dbg_wscale0(), .dbg_state0(),
        .upd_wr(tcb2_wr), .upd_id(tcb2_id), .upd_sel(tcb2_sel), .upd_val(tcb2_val)
    );
    // port1 CAM 配置写口 (slow_cfg_adp2 / orphan2 清)
    wire        scfg2_cam_wr;
    wire [3:0]  scfg2_cam_addr;
    wire [31:0] scfg2_cam_sip, scfg2_cam_dip;
    wire [15:0] scfg2_cam_sport, scfg2_cam_dport;
    wire [47:0] scfg2_cam_dmac;
    wire        scfg2_upd_wr;
    wire [3:0]  scfg2_upd_id;
    wire [2:0]  scfg2_upd_sel;
    wire [31:0] scfg2_upd_val;
    wire        scfg2_busy;
    wire        scfg2_ev_up, scfg2_ev_down;
    wire [3:0]  scfg2_ev_slot;
    wire [31:0] scfg2_ev_peer_ip;
    wire [15:0] scfg2_ev_peer_port;
    wire [47:0] scfg2_ev_peer_mac;
    wire        orphan2_cam_clr;
    wire [3:0]  orphan2_cam_slot;
    wire [31:0] app2_stat_orphan;
    wire        cam2_cfg_wr   = scfg2_cam_wr | orphan2_cam_clr;
    wire [3:0]  cam2_cfg_addr = scfg2_cam_wr ? scfg2_cam_addr : orphan2_cam_slot;
    wire [31:0] cam2_cfg_sip  = scfg2_cam_wr ? scfg2_cam_sip  : 32'd0;
    wire [31:0] cam2_cfg_dip  = scfg2_cam_wr ? scfg2_cam_dip  : 32'd0;
    wire [15:0] cam2_cfg_sport= scfg2_cam_wr ? scfg2_cam_sport: 16'd0;
    wire [15:0] cam2_cfg_dport= scfg2_cam_wr ? scfg2_cam_dport: 16'd0;
    wire [47:0] cam2_cfg_dmac = scfg2_cam_wr ? scfg2_cam_dmac : 48'd0;
    wire [3:0]  cam2_rd_id;
    wire [47:0] cam2_rd_dmac;
    wire [31:0] cam2_rd_sip, cam2_rd_dip;
    wire [15:0] cam2_rd_sport, cam2_rd_dport;
    tcp_cam u_cam2 (
        .clk(dp_clk), .rst_n(dp_rst_n),
        .cfg_wr(cam2_cfg_wr), .cfg_addr(cam2_cfg_addr),
        .cfg_sip(cam2_cfg_sip), .cfg_dip(cam2_cfg_dip),
        .cfg_sport(cam2_cfg_sport), .cfg_dport(cam2_cfg_dport),
        .cfg_dmac(cam2_cfg_dmac),
        .q_sip(cam2_q_sip), .q_dip(cam2_q_dip),
        .q_sport(cam2_q_sport), .q_dport(cam2_q_dport),
        .q_id(cam2_q_id), .q_hit(cam2_q_hit),
        .rd_id(cam2_rd_id), .rd_dmac(cam2_rd_dmac),
        .rd_sip(cam2_rd_sip), .rd_dip(cam2_rd_dip),
        .rd_sport(cam2_rd_sport), .rd_dport(cam2_rd_dport)
    );

    // ---- port1 app_ctrl (EXT_QUOTA=1; win_pool_mgr 为唯一配额属主) ----
    wire [15:0] a2_tx_ready;
    wire        a2_ev_up, a2_ev_down;
    wire [3:0]  a2_ev_slot;
    wire [15:0] a2_fin_req, a2_rst_req, a2_fin_sent;
    wire [15:0] a2_rst_sent;
    wire        a2_close_req;
    wire [3:0]  a2_close_id;
    wire        fc2_upd_wr;
    wire [3:0]  fc2_upd_id;
    wire [2:0]  fc2_upd_sel;
    wire [31:0] fc2_upd_val;
    wire        fc2_gnt;
    wire        a2_wu_req, a2_wu_gnt;
    wire [3:0]  a2_wu_id;
    wire [31:0] a2_wu_val;
    // a2_winq_rd_* / a2_occ_rd*: 已在 port1 echo 段提前声明 (v6)
    wire        a2_quota_rel;
    wire [3:0]  a2_quota_rel_slot;
    wire [3:0]  a2_c0_state;
    wire [31:0] a2_c0_snd_nxt, a2_c0_snd_una, a2_c0_rcv_nxt;
    wire [15:0] a2_c0_rcv_wnd, a2_ev_cnt;   // a2_estab_cnt: 已在 ACC_MARGIN 段提前声明
    wire [31:0] a2_ev_drop, a2_stat_wu, a2_stat_pool_exh, a2_stat_slot_reuse;
    wire        a2_una_adv = rx2_upd_gnt && (rx2_upd_sel == 3'd2);
    wire        ho_fire_p1;
    wire [3:0]  ho_slot_p1;
    app_ctrl #(
        .WIN_CAP(WIN_CAP_5),
        .EXT_QUOTA(1'b1),
        .ORPHAN_EN(ORPHAN_EN_5),
        .ORPHAN_LIM(ORPHAN_LIM_5),
        .ORPHAN_TICK_BITS(ORPHAN_TICK_BITS_5),
        .ORPHAN_ZW_EN(ORPHAN_ZW_EN_5),
        .ORPHAN_ZW_LIM(ORPHAN_ZW_LIM_5),
        .ORPHAN_ZW_TICK_BITS(ORPHAN_ZW_TICK_BITS_5),
        // R1 半开老化 (port1)
        .HO_EN(HO_EN_DEF), .HO_LIM(8'd8),
        .PER_CONN_OCC(`P11_APP8_OCC)
    ) u_app_ctrl2 (
        .clk(dp_clk), .rst_n(dp_rst_n),
        .ev_up(scfg2_ev_up), .ev_down(scfg2_ev_down), .ev_slot(scfg2_ev_slot),
        .ev_peer_ip(scfg2_ev_peer_ip), .ev_peer_port(scfg2_ev_peer_port),
        .ev_peer_mac(scfg2_ev_peer_mac),
        .rc_id(rc2_id), .rc_snd_nxt(rc2_snd_nxt), .rc_snd_una(rc2_snd_una),
        .rc_rcv_nxt(rc2_rcv_nxt), .rc_rcv_wnd(rc2_rcv_wnd),
        .rc_snd_wnd(rc2_snd_wnd), .rc_state(rc2_state),
        .o_winq_rd_id(a2_winq_rd_id), .i_winq_rd(a2_winq_rd),
        .o_winq_rd_id_ev(a2_winq_rd_id_ev), .i_winq_rd_ev(a2_winq_rd_ev),
        .o_quota_rel(a2_quota_rel), .o_quota_rel_slot(a2_quota_rel_slot),
        .i_ev_up_done(wp_ev_done1), .i_ev_up_done_slot(wp_ev_done_slot1),
        .stat_init_ovf(a2_init_ovf), .stat_init_mismatch(a2_init_mism),
        .rx_occ_bytes(app_rx_occ2),
        .fin_sent(a2_fin_sent), .rst_sent(a2_rst_sent),
        .retx_active(tx2_retx_active), .retx_id(tx2_retx_id),
        .una_adv(a2_una_adv), .una_adv_id(rx2_upd_id),
        .ack_obs(rx2_ack_obs), .ack_obs_id(rx2_ack_obs_id),
        .scfg_busy(scfg2_busy),
        .orphan_cam_clr(orphan2_cam_clr), .orphan_cam_slot(orphan2_cam_slot),
        .stat_orphan(app2_stat_orphan),
        .o_ho_fire(ho_fire_p1), .o_ho_slot(ho_slot_p1),
        .o_ev_up(a2_ev_up), .o_ev_down(a2_ev_down), .o_ev_slot(a2_ev_slot),
        .fin_req(a2_fin_req), .rst_req(a2_rst_req),
        .close_req(a2_close_req), .close_id(a2_close_id),
        .fc_upd_wr(fc2_upd_wr), .fc_upd_id(fc2_upd_id), .fc_upd_sel(fc2_upd_sel),
        .fc_upd_val(fc2_upd_val), .fc_gnt(fc2_gnt),
        .wu_req(a2_wu_req), .wu_id(a2_wu_id), .wu_val(a2_wu_val), .wu_gnt(a2_wu_gnt),
        .reg_addr(8'h00), .reg_wr(1'b0), .reg_wdata(32'd0), .reg_rdata(),
        .app_tx_ready(a2_tx_ready),
        .dbg_c0_state(a2_c0_state), .dbg_c0_snd_nxt(a2_c0_snd_nxt),
        .dbg_c0_snd_una(a2_c0_snd_una), .dbg_c0_rcv_nxt(a2_c0_rcv_nxt),
        .dbg_c0_rcv_wnd(a2_c0_rcv_wnd), .dbg_c0_snd_wnd(),
        .dbg_estab_cnt(a2_estab_cnt), .dbg_ev_cnt(a2_ev_cnt),
        .dbg_redge0(), .dbg_winq0(), .dbg_wu_mark0(), .dbg_pool(),
        .stat_ev_up(), .stat_ev_down(), .stat_ev_drop(a2_ev_drop),
        .stat_cmd_close(), .stat_cmd_abort(), .stat_wu(a2_stat_wu),
        .stat_pool_exhaust(a2_stat_pool_exh), .stat_fc_upd(),
        .stat_slot_reuse(a2_stat_slot_reuse), .stat_fc_wait_max(),
        .i_occ_rd(a2_occ_rd), .i_occ_rd_id(a2_occ_rd_id)
    );

    // ---- port1 app (TCP 图案 app, 每口一份; 设计件 §9.4) ----
    wire [63:0] q1_app_tdata, q1_app2_tdata;
    wire [7:0]  q1_app_tkeep, q1_app2_tkeep;
    wire        q1_app_tvalid, q1_app_tready, q1_app_tlast;
    wire        q1_app2_tvalid, q1_app2_tready, q1_app2_tlast;
    wire [3:0]  q1_app_tid, q1_app2_tid;
    wire [76:0] q1_app2_pack;
    assign {q1_app2_tkeep, q1_app2_tlast, q1_app2_tdata, q1_app2_tid} = q1_app2_pack;
    wire [31:0] q1_app_tx_bytes, q1_app_tx_frames, q1_app_rx_bytes, q1_app_mismatch;
    wire        q1_app_close_req;
    wire [3:0]  q1_app_close_id;
    app_pattern #(.TX_BYTES(32'h0FFFFFFF), .TX_SEGSZ(12'd1460),
                  .TX_CONTINUOUS(1'b1), .TX_TAILCARRY(1'b0), .TX_SWCLOSE(1'b1))
    u_app2 (
        .clk(dp_clk), .rst_n(dp_rst_n),
        .ev_up(a2_ev_up), .ev_down(a2_ev_down), .ev_slot(a2_ev_slot),
        .m_tdata(q1_app_tdata), .m_tkeep(q1_app_tkeep),
        .m_tvalid(q1_app_tvalid), .m_tready(q1_app_tready), .m_tlast(q1_app_tlast),
        .m_tid(q1_app_tid),
        .app_tx_ready(a2_tx_ready),
        .close_req(q1_app_close_req), .close_id(q1_app_close_id),
        .rx_tdata(p1_rx_tdata), .rx_tkeep(p1_rx_tkeep),
        .rx_tvalid(p1_rx_tvalid), .rx_tready(p1_rx_tready), .rx_tlast(p1_rx_tlast),
        .rx_tid(p1_rx_tid),
        .i_bad_frame(16'd0),
        .stat_tx_bytes(q1_app_tx_bytes), .stat_tx_frames(q1_app_tx_frames),
        .stat_rx_bytes(q1_app_rx_bytes), .stat_mismatch(q1_app_mismatch),
        .active(), .act_id(), .done(), .dbg_lfsr(), .led(),
        .stat_frmwait_cyc(), .stat_bp_cyc(),
        .stat_up_ev(), .stat_sw_req(), .stat_sw_apply(), .stat_up_pend()
    );
    assign a2_close_req = q1_app_close_req;
    assign a2_close_id  = q1_app_close_id;
    axis_pipe #(.W(77)) u_app_pipe2 (
        .clk(dp_clk), .rst_n(dp_rst_n),
        .s_data({q1_app_tkeep, q1_app_tlast, q1_app_tdata, q1_app_tid}),
        .s_valid(q1_app_tvalid), .s_ready(q1_app_tready),
        .m_data(q1_app2_pack), .m_valid(q1_app2_tvalid), .m_ready(q1_app2_tready)
    );

    // ---- port1 tcp_tx_frame (EXTERNAL_RETX=1 -> u_retx_pool) ----
    wire [63:0] q1_tx_tdata; wire [7:0] q1_tx_tkeep;
    wire        q1_tx_tvalid, q1_tx_tready, q1_tx_tlast;
    wire        tx2_ext_wr_en, tx2_ext_rd_en;
    wire [3:0]  tx2_ext_w_conn, tx2_ext_r_conn;
    wire [15:0] tx2_ext_w_seq, tx2_ext_r_seq;
    wire [63:0] tx2_ext_w_data;
    wire [3:0]  tx2_ext_w_n;
    wire [63:0] tx2_ext_r_data;
    wire        tx2_upd_wr; wire [3:0] tx2_upd_id; wire [2:0] tx2_upd_sel; wire [31:0] tx2_upd_val;
    reg  [15:0] ack_seen2;
    always @(posedge dp_clk or negedge dp_rst_n) begin
        if (!dp_rst_n) ack_seen2 <= 16'h0;
        else begin
            if (rx2_ack_obs)  ack_seen2[rx2_ack_obs_id] <= 1'b1;
            if (scfg2_ev_up)  ack_seen2[scfg2_ev_slot]  <= 1'b0;
        end
    end
    tcp_tx_frame #(.RING_CAP(WIN_CAP_5), .PERSIST_EN(1'b1),
                   .PER_CONN_SRC_IP(1'b0), .EXTERNAL_RETX(1'b1),
                   .DRAIN_EN(1'b0),
                   .SPAN_GUARD_EN(1'b1)) u_tcp_tx2 (   // ⭐ R2′
        .clk(dp_clk), .rst_n(dp_rst_n),
        .s_axis_tdata(q1_app2_tdata), .s_axis_tkeep(q1_app2_tkeep),
        .s_axis_tvalid(q1_app2_tvalid), .s_axis_tready(q1_app2_tready),
        .s_axis_tlast(q1_app2_tlast), .s_axis_tid(q1_app2_tid),
        .ack_req(rx2_ack_req), .ack_id(rx2_ack_id), .ack_val(rx2_ack_val),
        .ack_syn(1'b0), .ack_seen_i(ack_seen2),
        .ack_fin(1'b0), .ack_rst(1'b0),
        .fin_req(a2_fin_req), .rst_req(a2_rst_req),
        .cfg_up(scfg2_ev_up), .cfg_up_id(scfg2_ev_slot),
        .o_fin_sent(a2_fin_sent), .o_rst_sent(a2_rst_sent),
        .wu_req(a2_wu_req), .wu_id(a2_wu_id), .wu_val(a2_wu_val), .wu_gnt(a2_wu_gnt),
        .rb_id(rb2_id), .rb_snd_nxt(rb2_snd_nxt), .rb_rcv_nxt(rb2_rcv_nxt),
        .rb_rcv_wnd(rb2_rcv_wnd), .rb_snd_una(rb2_snd_una),
        .rb_snd_wnd(rb2_snd_wnd), .rb_state(rb2_state),
        .win_open(win2_open), .span_ok(tcb2_span_ok), .win_inflight(win2_inflight),
        .win_wnd_eff(win2_wnd_eff),
        .retx_req(tx2_retx_req), .retx_id(tx2_retx_id), .retx_gnt(tx2_retx_gnt),
        .stat_retx(), .o_retx_hi(tx2_retx_hi), .o_retx_active(tx2_retx_active),
        .o_retx_id(),
        .upd_wr(tx2_upd_wr), .upd_id(tx2_upd_id), .upd_sel(tx2_upd_sel), .upd_val(tx2_upd_val),
        .cam_rd_id(cam2_rd_id), .cam_rd_dmac(cam2_rd_dmac),
        .cam_rd_sip(cam2_rd_sip), .cam_rd_sport(cam2_rd_sport),
        .cam_rd_dport(cam2_rd_dport), .cam_rd_dip(cam2_rd_dip), .cam_rd_port(1'b1),
        .cfg_src_mac(48'h000A3501FEC0), .cfg_src_ip(IP_B_5),
        .o_port(),
        .ext_retx_wr_en(tx2_ext_wr_en), .ext_retx_w_conn(tx2_ext_w_conn),
        .ext_retx_w_seq(tx2_ext_w_seq), .ext_retx_w_data(tx2_ext_w_data),
        .ext_retx_w_n(tx2_ext_w_n),
        .ext_retx_rd_en(tx2_ext_rd_en), .ext_retx_r_conn(tx2_ext_r_conn),
        .ext_retx_r_seq(tx2_ext_r_seq), .ext_retx_r_data(tx2_ext_r_data),
        .m_axis_tdata(q1_tx_tdata), .m_axis_tkeep(q1_tx_tkeep),
        .m_axis_tvalid(q1_tx_tvalid), .m_axis_tready(q1_tx_tready),
        .m_axis_tlast(q1_tx_tlast),
        .stat_frames(), .stat_bytes(), .stat_ack(), .stat_ack_drop(), .stat_eend(),
        .stat_drop_len(), .stat_fin(), .stat_rst(), .stat_tlast_in(),
        .stat_winstall(), .stat_winstall_cap(), .o_win_at_winstall(),
        .dbg_wnd_open(), .dbg_pay_full(), .dbg_sready(), .dbg_saxis_tvalid(),
        .dbg_plen_r(), .dbg_state(), .dbg_pay_wptr(), .dbg_pay_rptr(),
        .dbg_pay_full2(), .dbg_pay_empty(), .dbg_plen()
    );

    // ---- port1 TCB 写仲裁 (tx > rx > cfg > fc) + CAM 写 ----
    assign sel2_tx  = tx2_upd_wr;
    assign sel2_rx  = !sel2_tx && rx2_upd_wr;
    assign rx2_upd_gnt = sel2_rx;
    assign sel2_cfg = !sel2_tx && !sel2_rx && scfg2_upd_wr;
    assign scfg2_gnt = sel2_cfg;
    assign sel2_fc  = !sel2_tx && !sel2_rx && !scfg2_upd_wr && fc2_upd_wr;
    assign tcb2_wr  = sel2_tx || sel2_rx || (scfg2_upd_wr && scfg2_gnt) || sel2_fc;
    assign tcb2_sel = sel2_tx ? tx2_upd_sel : (sel2_rx ? rx2_upd_sel :
                      (scfg2_upd_wr ? scfg2_upd_sel : fc2_upd_sel));
    assign tcb2_id  = sel2_tx ? tx2_upd_id : (sel2_rx ? rx2_upd_id :
                      (scfg2_upd_wr ? scfg2_upd_id : fc2_upd_id));
    assign tcb2_val = sel2_tx ? tx2_upd_val : (sel2_rx ? rx2_upd_val :
                      (scfg2_upd_wr ? scfg2_upd_val : fc2_upd_val));
    assign fc2_gnt  = sel2_fc;
`endif  // P11_DUAL

    // --- slow 路由: slow_rx_adp → udp_echo (HLS) → slow_tx_adp ---
    //          + udp_echo.cfg_stream (P4b) → slow_cfg_adp → CAM/TCB
    wire [15:0] hls_rx_tdata;
    wire        hls_rx_tvalid, hls_rx_tready;
    wire [15:0] hls_tx_tdata;
    wire        hls_tx_tvalid, hls_tx_tready;
    wire [15:0] hls_msg_tdata;
    wire        hls_msg_tvalid;
    wire [31:0] srx_stat_commit, srx_stat_drop;
    // P7B-BIZ 追加 C: 两个同族"本拍空间门"缺陷的**板级守卫计数器**
    //   (slow_adp 的两个 `.wr()` 原先没把空间门预 AND ⇒ 拒写事件**结构性不可见**;
    //    修好后它们恒 0, 但一旦写门将来回归本拍 `full`, 它们会立刻响 ⇒ 必须有板级读数,
    //    否则"修好了"这件事只有仿真背书 —— 本工程已因"自检在板级结构性为 0"吃过一次亏)
    wire [31:0] srx_stat_fifo_ovf, stx_stat_fifo_ovf;
    wire [63:0] stx_tdata;
    wire [7:0]  stx_tkeep;
    wire        stx_tvalid, stx_tready, stx_tlast;
    wire [31:0] stx_stat_frames, stx_stat_purge;
    wire        stx_port;          // P11: slow_tx_adp.o_port
    wire [31:0] stx_stat_side_ovf; // P11: side FIFO 拒 push (门观测)
    wire [7:0]  stx_side_level;    // P11: side FIFO 占用 (== committed 不变式)

    // ---- P5e-T1: slow 路由出口 (classify.m_slow → slow_rx_adp) 重命名 ----
    // 默认构建 (未定义 APP_MODE): srx_* 是 s_* 的纯线名别名, s_tready 直接来自
    // u_slow_rx ⇒ 与 P4 逐位相同 (同 txin_* 的既有手法, 仅重命名)。
    // APP_MODE: classify.slow → u_udp_split → ①透传口 → slow_rx_adp (非 app-UDP
    // 帧逐字保真) ②帧缓冲 → app UDP RX 口。
    wire [63:0] srx_tdata;
    wire [7:0]  srx_tkeep;
    wire        srx_tvalid, srx_tlast, srx_tuser, srx_tcrs, srx_terr;
    wire        srx_tready;          // u_slow_rx 的 s_axis_tready (恒 1)
    // app UDP RX 口 + 统计 (APP_MODE 才有消费者; 默认构建无引用)
    wire [63:0] app_udp_rx_tdata;
    wire [7:0]  app_udp_rx_tkeep;
    wire        app_udp_rx_tvalid, app_udp_rx_tlast, app_udp_rx_sof;
    wire [15:0] app_udp_rx_len, app_udp_rx_src_port;
    wire [31:0] app_udp_rx_src_ip;
`ifdef APP_MODE
    // =====================================================================
    // P5e-T1: UDP 分流 shim (接收侧)
    // ---------------------------------------------------------------------
    // 约束来源 (决定性实验 sim/p5e_pre): 慢口一停, 反压经 classify 打到
    // mac_rx_64 的 8 字共享 FIFO ⇒ 连累 fast TCP 帧丢. 故本 shim 的
    // s_axis_tready 结构性恒 1 (输入只进 16 深预取 FIFO; 装不下丢整帧不回压),
    // 详见 rtl/udp_split.v 头注释 (缓冲选择 + 反压合同的完整论证)。
    //
    // 配置 (P5e-T3 起由 T1 的全哨兵改为**精确匹配 app 端口**):
    //   cfg_dst_ip = 本板 IP (192.168.100.2, 与 udp_tx_cfg.cfg_my_ip 同源)
    //   cfg_port0  = UDP_APP_PORT (8081); port1..3 保持 0xFFFF 未配置哨兵
    //     (**不能用 0: 0 是合法端口**); cfg_port_any = 0 (不做全收)。
    //   排他: HLS 的 udp_echo 端口 8080 由 udp_split.EXCL_PORT 参数排除 (且它不在
    //   cfg_port0..3 里) ⇒ HLS 的 echo 帧永远留给慢路径。
    //   未配置端口/未匹配 dst_ip 的 UDP 帧仍逐字走慢路径 (T1 的透明性性质)。
    //   cfg_multi_en = 0: 只收单播到本板 IP 的帧 (组播行情是 10G 阶段的课题;
    //   置 1 即额外放行 dst_ip[31:28]==E 的组播, 一行可切)。
    // app_rx_tready = app_udp_rx_tready (P5e-T3: 真 app 消费者 = app_udp_pattern
    //   的逐字节校验器)。它是**真反压** (每字 8 拍), 但上游是帧级 store-and-forward
    //   + 4KB 帧缓冲 ⇒ 反压停在缓冲里, 永不到 mac_rx (T1 的"绝不反压"合同不破)。
    // =====================================================================
    // T3: RX 学习事件线束 (udp_split 的 meta 输出口 → udp_tx_cfg 的 peer 表写口)。
    // 声明必须在两个例化点之前 (xvlog 先声明后用; 坑 8: 漏声明 = 隐式 1 位线 +
    // 静默截断, multi/driv 检查抓不到 —— T2 已实测踩过)。
    wire        udp_meta_valid;
    wire [47:0] udp_meta_src_mac;
    wire [31:0] udp_meta_src_ip;
    wire [31:0] udp_meta_dst_ip;      // P11: 学习帧的目的 IP (本板该口身份)
    wire [15:0] udp_meta_src_port, udp_meta_len;
    wire        app_udp_rx_tready;   // app UDP RX 口反压 (→ udp_split.app_rx_tready)
    // UDP app 端口 (8080 留给 HLS udp_echo — 见 udp_split.EXCL_PORT=8080 的排除)
    // 声明在两个 APP_MODE 块之前: udp_split 例化与 udp_tx_cfg 例化都要用。
    localparam [15:0] UDP_APP_PORT = 16'h1F91;   // 8081
    udp_split #(
        // P11 P3: C4 每口独立 UDP app ⇒ DUAL_IP=0 + 本口 IP (保持错口负对照);
        // C3 (P2-甲) 仍是单共享 UDP app ⇒ DUAL_IP=1。
        .DUAL_IP (P11_DUAL_DEF ? 1'b0 : DUAL_SFP_A_DEF),
        .IP_B    (IP_B_5)
    ) u_udp_split (
        .clk            (dp_clk),
        .rst_n          (dp_rst_n),
        .s_axis_tdata   (s_tdata),
        .s_axis_tkeep   (s_tkeep),
        .s_axis_tvalid  (s_tvalid),
        .s_axis_tready  (s_tready),      // → classify.m_slow_tready (恒 1)
        .s_axis_tlast   (s_tlast),
        .s_axis_tuser   (s_tuser),
        .s_axis_tcrs    (s_tcrs),
        .s_axis_terr    (s_terr),
        .p_axis_tdata   (srx_tdata),
        .p_axis_tkeep   (srx_tkeep),
        .p_axis_tvalid  (srx_tvalid),
        .p_axis_tready  (srx_tready),    // 来自 u_slow_rx (恒 1, 契约)
        .p_axis_tlast   (srx_tlast),
        .p_axis_tuser   (srx_tuser),
        .p_axis_tcrs    (srx_tcrs),
        .p_axis_terr    (srx_terr),
        .app_rx_tdata   (app_udp_rx_tdata),
        .app_rx_tkeep   (app_udp_rx_tkeep),
        .app_rx_tvalid  (app_udp_rx_tvalid),
        .app_rx_tready  (app_udp_rx_tready),  // ← app_udp_pattern 的校验器
        .app_rx_tlast   (app_udp_rx_tlast),
        .app_rx_sof     (app_udp_rx_sof),
        .app_rx_len     (app_udp_rx_len),
        .app_rx_src_ip  (app_udp_rx_src_ip),
        .app_rx_src_port(app_udp_rx_src_port),
        // P5e-T3: RX 学习事件 (learn-on-RX 的**唯一** peer 源; 见 udp_tx_cfg 段)
        .meta_valid     (udp_meta_valid),
        .meta_src_mac   (udp_meta_src_mac),
        .meta_src_ip    (udp_meta_src_ip),
        .meta_src_port  (udp_meta_src_port),
        .meta_len       (udp_meta_len),
        .meta_dst_ip    (udp_meta_dst_ip),   // P11
        .cfg_dst_ip     (IP_A_5),        // 192.168.100.2 = 本板 IP (单一常量源)
        .cfg_multi_en   (1'b0),
        .cfg_port0      (UDP_APP_PORT), .cfg_port1(16'hFFFF),
        .cfg_port2      (16'hFFFF),     .cfg_port3(16'hFFFF),
        .cfg_port_any   (1'b0),
        .stat_app_frames(app_udp_stat_frames),
        .stat_app_bytes (app_udp_stat_bytes),
        .stat_app_null  (app_udp_stat_null),
        .stat_drop_crc  (app_udp_stat_drop_crc),
        .stat_drop_ovf  (app_udp_stat_drop_ovf),
        .stat_drop_part (app_udp_stat_drop_part),
        .stat_drop_excl (app_udp_stat_drop_excl),
        .stat_hls_frames(app_udp_stat_hls_frames),
        .stat_hls_drop  (app_udp_stat_hls_drop),
        .stat_hls_split (app_udp_stat_hls_split)
`ifdef RXP_DIAG
        // v3 (2026-09-26): 帧边界记账快照。ds_cap 是本仪器**唯一**新增的跨模块
        // 信号 (app_udp_pattern 是"首失配"的唯一判定者, 见 udp_split.v 的 v3 段)。
        , .ds_cap       (ds_cap_w)
        , .v3_sw        (v3_sw_w)
        , .v3_sf        (v3_sf_w)
        , .v3_sm        (v3_sm_w)
        , .v3_wd        (v3_wd_w)
        , .v3_fr        (v3_fr_w)
        , .v3_fw        (v3_fw_w)
        , .v3_fo        (v3_fo_w)
        , .v3_fh        (v3_fh_w)
        , .v3_fs        (v3_fs_w)
        , .v3_fn        (v3_fn_w)
        , .v3_pr        (v3_pr_w)
        , .v3_pw        (v3_pw_w)
        , .v3_ph        (v3_ph_w)
        , .v3_lr        (v3_lr_w)
        , .v3_lw        (v3_lw_w)
        , .v3_lo        (v3_lo_w)
        , .v3_lh        (v3_lh_w)
        , .v3_rc        (v3_rc_w)
        , .v3_vc        (v3_vc_w)
        , .v3_vx        (v3_vx_w)
        , .v3_vs        (v3_vs_w)
        , .v3_vr        (v3_vr_w)
        , .v3_vn        (v3_vn_w)
        // v4 (2026-09-27): 异常帧路径计数器 (CN/RD/NC/NP/WF/RL/WC, 全部输出)
        , .v4_cn        (v4_cn_w)
        , .v4_rd        (v4_rd_w)
        , .v4_nc        (v4_nc_w)
        , .v4_np        (v4_np_w)
        , .v4_wf        (v4_wf_w)
        , .v4_rl        (v4_rl_w)
        , .v4_wc        (v4_wc_w)
        // v5 (2026-09-27): 写数据口 (din) 的第二个 LFSR 校验器 + 解析器计数
        // (A 部 udp_split.v5_dv_* → DV/DG/DE/DO/DM/VZ; B 部 udp_split.v5_up_* → PS/NM/IC/DC/SB)
        , .v5_dv_idx    (v5_dv_w)
        , .v5_dv_got    (v5_dg_w)
        , .v5_dv_exp    (v5_de_w)
        , .v5_dv_off    (v5_do_w)
        , .v5_dv_mm     (v5_dm_w)
        , .v5_dv_v      (v5_vz_w)
        , .v5_up_pass   (v5_ps_w)
        , .v5_up_nm     (v5_nm_w)
        , .v5_up_ipc    (v5_ic_w)
        , .v5_up_crc    (v5_dc_w)
        , .v5_up_bytes  (v5_sb_w)
        // v6 (2026-09-27): u_pre 输入侧 (s_axis) 的第三个 LFSR 校验器
        // (CV/CG/CE/CO/CM/CZ/CS; 见 rtl/udp_split.v / rtl/app_status_uart.v 的 v6 段)
        , .v6_dv_idx    (v6_dv_w)
        , .v6_dv_got    (v6_dg_w)
        , .v6_dv_exp    (v6_de_w)
        , .v6_dv_off    (v6_co_w)
        , .v6_dv_mm     (v6_cm_w)
        , .v6_dv_v      (v6_cz_w)
        , .v6_dv_sk     (v6_cs_w)
        // v7 (2026-09-27): IP ID 序列检查 (IV/IS/IA/IB/IW, 上游 = udp_rx 的 ip_id_*)
        // + NB (v6 段修掉 §18.16 尾伪影后, 被跳过的非 UDP 帧载荷字节数)
        // (见 rtl/udp_rx.v / rtl/udp_split.v / rtl/app_status_uart.v 的 v7 段)
        , .v7_id_viol   (v7_id_viol_w)
        , .v7_id_seen   (v7_id_seen_w)
        , .v7_id_cur    (v7_id_cur_w)
        , .v7_id_prev   (v7_id_prev_w)
        , .v7_id_back   (v7_id_back_w)
        , .v7_nb        (v7_nb_w)
`endif
    );

`ifdef P11_DUAL
    //=========================================================================
    // P11 P3 (C4): 慢路径共享件 + port1 的慢/PUD app + 共享池
    //   设计件 §3.2/§5.2/§6.3: 单份 HLS 慢路径; 两口 classify.slow 先各自
    //   过 udp_split (每口 UDP app), 透传口经 slow_merge2 合流进唯一
    //   slow_rx_adp; HLS TX 经 slow_demux2 按源 IP 分到两口 arb。
    //   cfg: slow_cfg_demux 已在上面把 8 词记录分到 cfg0/cfg1。
    //=========================================================================
    // ---- port1 UDP 分流 (慢路径 passthrough + 本口 UDP app RX) ----
    wire [63:0] srx1_tdata; wire [7:0] srx1_tkeep;
    wire        srx1_tvalid, srx1_tready, srx1_tlast, srx1_tuser, srx1_tcrs, srx1_terr;
    wire [63:0] app_udp2_rx_tdata; wire [7:0] app_udp2_rx_tkeep;
    wire        app_udp2_rx_tvalid, app_udp2_rx_tlast, app_udp2_rx_sof;
    wire [15:0] app_udp2_rx_len, app_udp2_rx_src_port;
    wire [31:0] app_udp2_rx_src_ip;
    wire        app_udp2_rx_tready;
    wire        meta2_valid;
    wire [47:0] meta2_src_mac;
    wire [31:0] meta2_src_ip, meta2_dst_ip;
    wire [15:0] meta2_src_port, meta2_len;
    wire [31:0] udp2_stat_frames, udp2_stat_bytes, udp2_stat_null, udp2_stat_drop_crc;
    wire [31:0] udp2_stat_drop_ovf, udp2_stat_drop_part, udp2_stat_drop_excl;
    wire [31:0] udp2_stat_hls_frames, udp2_stat_hls_drop, udp2_stat_hls_split;
    udp_split #(.DUAL_IP(1'b0), .IP_B(IP_B_5)) u_udp_split2 (
        .clk(dp_clk), .rst_n(dp_rst_n),
        .s_axis_tdata(s2_tdata), .s_axis_tkeep(s2_tkeep),
        .s_axis_tvalid(s2_tvalid), .s_axis_tready(s2_tready),
        .s_axis_tlast(s2_tlast), .s_axis_tuser(s2_tuser),
        .s_axis_tcrs(s2_tcrs), .s_axis_terr(s2_terr),
        .p_axis_tdata(srx1_tdata), .p_axis_tkeep(srx1_tkeep),
        .p_axis_tvalid(srx1_tvalid), .p_axis_tready(srx1_tready),
        .p_axis_tlast(srx1_tlast), .p_axis_tuser(srx1_tuser),
        .p_axis_tcrs(srx1_tcrs), .p_axis_terr(srx1_terr),
        .app_rx_tdata(app_udp2_rx_tdata), .app_rx_tkeep(app_udp2_rx_tkeep),
        .app_rx_tvalid(app_udp2_rx_tvalid), .app_rx_tready(app_udp2_rx_tready),
        .app_rx_tlast(app_udp2_rx_tlast), .app_rx_sof(app_udp2_rx_sof),
        .app_rx_len(app_udp2_rx_len), .app_rx_src_ip(app_udp2_rx_src_ip),
        .app_rx_src_port(app_udp2_rx_src_port),
        .meta_valid(meta2_valid), .meta_src_mac(meta2_src_mac),
        .meta_src_ip(meta2_src_ip), .meta_src_port(meta2_src_port),
        .meta_len(meta2_len), .meta_dst_ip(meta2_dst_ip),
        .cfg_dst_ip(IP_B_5), .cfg_multi_en(1'b0),
        .cfg_port0(UDP_APP_PORT), .cfg_port1(16'hFFFF),
        .cfg_port2(16'hFFFF), .cfg_port3(16'hFFFF),
        .cfg_port_any(1'b0),
        .stat_app_frames(udp2_stat_frames), .stat_app_bytes(udp2_stat_bytes),
        .stat_app_null(udp2_stat_null), .stat_drop_crc(udp2_stat_drop_crc),
        .stat_drop_ovf(udp2_stat_drop_ovf), .stat_drop_part(udp2_stat_drop_part),
        .stat_drop_excl(udp2_stat_drop_excl),
        .stat_hls_frames(udp2_stat_hls_frames), .stat_hls_drop(udp2_stat_hls_drop),
        .stat_hls_split(udp2_stat_hls_split)
    );
    // ---- port1 UDP app TX ----
    wire [63:0] app_udp2_tx_tdata; wire [7:0] app_udp2_tx_tkeep;
    wire        app_udp2_tx_tvalid, app_udp2_tx_tready, app_udp2_tx_tlast;
    wire        app_udp2_tx_ready;
    wire [31:0] udpapp2_tx_bytes, udpapp2_tx_frames, udpapp2_rx_bytes, udpapp2_rx_frames;
    wire [31:0] udpapp2_rx_null, udpapp2_mismatch, udpapp2_tx_ovf;
    wire        udpapp2_active, udpapp2_done;
    app_udp_pattern #(.TX_BYTES(32'd0), .TX_GAP(16'd0)) u_app_udp2 (
        .clk(dp_clk), .rst_n(dp_rst_n),
        .i_en(1'b1), .i_tx_ready(app_udp2_tx_ready), .i_paylen(12'd1472),
        .m_tdata(app_udp2_tx_tdata), .m_tkeep(app_udp2_tx_tkeep),
        .m_tvalid(app_udp2_tx_tvalid), .m_tready(app_udp2_tx_tready),
        .m_tlast(app_udp2_tx_tlast),
        .rx_tdata(app_udp2_rx_tdata), .rx_tkeep(app_udp2_rx_tkeep),
        .rx_tvalid(app_udp2_rx_tvalid), .rx_tready(app_udp2_rx_tready),
        .rx_tlast(app_udp2_rx_tlast), .rx_sof(app_udp2_rx_sof),
        .rx_len(app_udp2_rx_len),
        .stat_tx_bytes(udpapp2_tx_bytes), .stat_tx_frames(udpapp2_tx_frames),
        .stat_rx_bytes(udpapp2_rx_bytes), .stat_rx_frames(udpapp2_rx_frames),
        .stat_rx_null(udpapp2_rx_null), .stat_mismatch(udpapp2_mismatch),
        .stat_tx_ovf(udpapp2_tx_ovf),
        .active(udpapp2_active), .done(udpapp2_done), .led()
    );
    wire [63:0] utx2c_tdata; wire [7:0] utx2c_tkeep;
    wire        utx2c_tvalid, utx2c_tready, utx2c_tlast;
    wire [63:0] utx2b_tdata; wire [7:0] utx2b_tkeep;
    wire        utx2b_tvalid, utx2b_tready, utx2b_tlast;
    wire [47:0] utx2b_cfg_dst_mac, utx2b_cfg_src_mac;
    wire [31:0] utx2b_cfg_dst_ip, utx2b_cfg_src_ip;
    wire [15:0] utx2b_cfg_dst_port, utx2b_cfg_src_port;
    wire        utx2b_cfg_csum_en, utx2b_busy;
    udp_tx_cfg #(.PER_CONN_SRC_IP(1'b0), .IP_B(IP_B_5)) u_udp_tx_cfg2 (
        .clk(dp_clk), .rst_n(dp_rst_n),
        .frame_busy(utx2b_busy),
        .peer_wr(meta2_valid), .peer_mac(meta2_src_mac), .peer_ip(meta2_src_ip),
        .peer_my_ip(meta2_dst_ip),
        .cfg_my_mac(48'h000A3501FEC0), .cfg_my_ip(IP_B_5),
        .cfg_my_port(UDP_APP_PORT), .cfg_dst_port(UDP_APP_PORT),
        .cfg_csum_en(1'b1),
        .s_axis_tdata(app_udp2_tx_tdata), .s_axis_tkeep(app_udp2_tx_tkeep),
        .s_axis_tvalid(app_udp2_tx_tvalid), .s_axis_tready(app_udp2_tx_tready),
        .s_axis_tlast(app_udp2_tx_tlast),
        .m_axis_tdata(utx2c_tdata), .m_axis_tkeep(utx2c_tkeep),
        .m_axis_tvalid(utx2c_tvalid), .m_axis_tready(utx2c_tready),
        .m_axis_tlast(utx2c_tlast),
        .o_dst_mac(utx2b_cfg_dst_mac), .o_dst_ip(utx2b_cfg_dst_ip),
        .o_dst_port(utx2b_cfg_dst_port), .o_src_mac(utx2b_cfg_src_mac),
        .o_src_ip(utx2b_cfg_src_ip), .o_src_port(utx2b_cfg_src_port),
        .o_port(), .o_csum_en(utx2b_cfg_csum_en), .o_ready(app_udp2_tx_ready),
        .stat_frames(), .stat_deny()
    );
    // 第二级合流: cfg -> 帧器 (utx2b_*)
    udp_tx_frame u_udp_tx2 (
        .clk(dp_clk), .rst_n(dp_rst_n),
        .s_axis_tdata(utx2c_tdata), .s_axis_tkeep(utx2c_tkeep),
        .s_axis_tvalid(utx2c_tvalid), .s_axis_tready(utx2c_tready),
        .s_axis_tlast(utx2c_tlast),
        .cfg_src_mac(utx2b_cfg_src_mac), .cfg_dst_mac(utx2b_cfg_dst_mac),
        .cfg_src_ip(utx2b_cfg_src_ip), .cfg_dst_ip(utx2b_cfg_dst_ip),
        .cfg_src_port(utx2b_cfg_src_port), .cfg_dst_port(utx2b_cfg_dst_port),
        .cfg_csum_en(utx2b_cfg_csum_en),
        .m_axis_tdata(utx2b_tdata), .m_axis_tkeep(utx2b_tkeep),
        .m_axis_tvalid(utx2b_tvalid), .m_axis_tready(utx2b_tready),
        .m_axis_tlast(utx2b_tlast),
        .stat_frames(), .stat_bytes(), .stat_drop_len(), .o_busy(utx2b_busy)
    );

    // ---- 慢路径 2:1 merge (port0/port1 的 udp_split 透传口 -> 单份 HLS) ----
    wire [63:0] smrg_tdata; wire [7:0] smrg_tkeep;
    wire        smrg_tvalid, smrg_tready, smrg_tlast, smrg_tuser, smrg_tcrs, smrg_terr;
    // M-9: rst_n 用 dp_rst_n (与上游 udp_split / slow_rx_adp 同源) —— 旧实装
    //   用 reset_n (软复位), MMCM 重锁/软复位时 merge 会保留 busy/sel ⇒ 半帧进
    //   HLS。同源后与上游一起复位。登记为设计件 F-19 的修复 (不再是例外)。
    slow_merge2 #(.STRICT(1'b0), .TO_CYCLES(4096)) u_slow_merge (
        .clk(dp_clk), .rst_n(dp_rst_n),
        .p0_tdata(srx_tdata), .p0_tkeep(srx_tkeep), .p0_tvalid(srx_tvalid),
        .p0_tready(srx_tready), .p0_tlast(srx_tlast), .p0_tuser(srx_tuser),
        .p0_tcrs(srx_tcrs), .p0_terr(srx_terr),
        .p1_tdata(srx1_tdata), .p1_tkeep(srx1_tkeep), .p1_tvalid(srx1_tvalid),
        .p1_tready(srx1_tready), .p1_tlast(srx1_tlast), .p1_tuser(srx1_tuser),
        .p1_tcrs(srx1_tcrs), .p1_terr(srx1_terr),
        .m_tdata(smrg_tdata), .m_tkeep(smrg_tkeep), .m_tvalid(smrg_tvalid),
        .m_tready(smrg_tready), .m_tlast(smrg_tlast), .m_tuser(smrg_tuser),
        .m_tcrs(smrg_tcrs), .m_terr(smrg_terr),
        .stat_frames0(), .stat_frames1(), .stat_out(), .stat_bubble(), .stat_abort()
    );

    // ---- 慢路径 TX 1:2 demux (HLS TX 按源 IP 的口位) ----
    wire [63:0] stx2_p0_tdata, stx2_p1_tdata;
    wire [7:0]  stx2_p0_tkeep, stx2_p1_tkeep;
    wire        stx2_p0_tvalid, stx2_p1_tvalid;
    wire        stx2_p0_tready, stx2_p1_tready;
    wire        stx2_p0_tlast, stx2_p1_tlast;
    slow_demux2 u_slow_demux (
        .clk(dp_clk), .rst_n(dp_rst_n),
        .s_tdata(stx_tdata), .s_tkeep(stx_tkeep), .s_tvalid(stx_tvalid),
        .s_tready(stx_tready), .s_tlast(stx_tlast), .s_port(stx_port),
        .d0_tdata(stx2_p0_tdata), .d0_tkeep(stx2_p0_tkeep),
        .d0_tvalid(stx2_p0_tvalid), .d0_tready(stx2_p0_tready), .d0_tlast(stx2_p0_tlast),
        .d1_tdata(stx2_p1_tdata), .d1_tkeep(stx2_p1_tkeep),
        .d1_tvalid(stx2_p1_tvalid), .d1_tready(stx2_p1_tready), .d1_tlast(stx2_p1_tlast),
        .stat_port_change(), .stat_frames0(), .stat_frames1()
    );

    // ---- port1 cfg_adp ----
    wire [31:0] scfg2_stat_add_unused, scfg2_stat_del_unused;
    slow_cfg_adp #(.RCV_WND_INIT(RCV_WND_INIT_5)) u_slow_cfg2 (
        .clk(dp_clk), .rst_n(reset_n & hls_rst_n),
        .s_axis_tdata(cfg1_tdata), .s_axis_tvalid(cfg1_tvalid),
        .s_axis_tready(cfg1_tready),
        .cam_cfg_wr(scfg2_cam_wr), .cam_cfg_addr(scfg2_cam_addr),
        .cam_cfg_sip(scfg2_cam_sip), .cam_cfg_dip(scfg2_cam_dip),
        .cam_cfg_sport(scfg2_cam_sport), .cam_cfg_dport(scfg2_cam_dport),
        .cam_cfg_dmac(scfg2_cam_dmac),
        .upd_wr(scfg2_upd_wr), .upd_id(scfg2_upd_id),
        .upd_sel(scfg2_upd_sel), .upd_val(scfg2_upd_val),
        .cfg_gnt(scfg2_gnt),
        .stat_add(scfg2_stat_add_unused), .stat_del(scfg2_stat_del_unused),
        .o_busy(scfg2_busy),
        .ev_up(scfg2_ev_up), .ev_down(scfg2_ev_down), .ev_slot(scfg2_ev_slot),
        .ev_peer_ip(scfg2_ev_peer_ip), .ev_peer_port(scfg2_ev_peer_port),
        .ev_peer_mac(scfg2_ev_peer_mac)
    );

    // ---- 共享窗口信用池 (96KB 单池; 两套 app_ctrl 只读) ----
    wire [16:0] pool_dbg, pw0_dbg, pw1_dbg;
    wire [31:0] wp_rel_stale, wp_ev_ovf;
    wire        wp_busy, wp_ev_commit;
    wire [1:0]  wp_ev_type;
    wire [3:0]  wp_ev_slot;
    wire [31:0] pool_grant_zero, pool_slot_reuse, pool_rel_dup, pool_slot_oor;
    wire [31:0] pool_c18_cross, pool_pw_under;
    wire [7:0]  wp_grant_port;      // H-2: 槽属主 = manager 的授出口 (ev_up 时更新)
    win_pool_mgr #(.WIN_POOL(WIN_POOL_5), .PORT_CAP(PORT_CAP_5)) u_win_pool (
        .clk(dp_clk), .rst_n(dp_rst_n),
        .ev_up0(scfg_ev_up), .ev_up_slot0(scfg_ev_slot),
        .ev_up1(scfg2_ev_up), .ev_up_slot1(scfg2_ev_slot),
        .rel0(app_quota_rel), .rel_slot0(app_quota_rel_slot),
        .rel1(a2_quota_rel), .rel_slot1(a2_quota_rel_slot),
        .occ0(app_rx_occ), .occ1(app_rx_occ2),
        .wq_cap(WQ_CAP_5), .port_cap(PORT_CAP_5),
        .winq_rd_id0(app_winq_rd_id), .winq_rd0(app_winq_rd),
        .winq_rd_id0b(app_winq_rd_id_ev), .winq_rd0b(app_winq_rd_ev),
        .winq_rd_id1(a2_winq_rd_id), .winq_rd1(a2_winq_rd),
        .winq_rd_id1b(a2_winq_rd_id_ev), .winq_rd1b(a2_winq_rd_ev),
        .o_grant_port(wp_grant_port),
        .dbg_pool(pool_dbg), .dbg_port_win0(pw0_dbg), .dbg_port_win1(pw1_dbg),
        .stat_grant_zero(pool_grant_zero), .stat_slot_reuse(pool_slot_reuse),
        .stat_rel_dup(pool_rel_dup), .stat_slot_oor(pool_slot_oor),
        .stat_c18_cross_port(pool_c18_cross),
        .stat_port_win_underflow(pool_pw_under),
        .stat_rel_stale_port(wp_rel_stale),
        // 0x2F: 授予完成握手 + 事件机观测
        .o_ev_up_done0(wp_ev_done0), .o_ev_up_done_slot0(wp_ev_done_slot0),
        .o_ev_up_done1(wp_ev_done1), .o_ev_up_done_slot1(wp_ev_done_slot1),
        .stat_ev_ovf(wp_ev_ovf),
        .dbg_busy(wp_busy), .dbg_ev_commit(wp_ev_commit),
        .dbg_ev_type(wp_ev_type), .dbg_ev_slot(wp_ev_slot)
    );

    // ---- 共享 8 槽重传环 (128 tile; 每槽属主口 = manager 的 grant_port) ----
    //   ⚠️ H-2: 不用 cfg_slot_port —— 它在 ADD 路由拍就翻转, 早于旧口 TCB 拆除;
    //   用 grant_port 则旧口在 ev_up 前仍是属主、新口 ev_up 后接管。
    wire [31:0] retx_owner_mismatch, retx_slot_oor;
    retx_pool_shared u_retx_pool (
        .clk(dp_clk), .rst_n(dp_rst_n), .grant_port(wp_grant_port),
        .wr_en0(tx_ext_wr_en), .w_conn0(tx_ext_w_conn), .w_seq0(tx_ext_w_seq),
        .w_data0(tx_ext_w_data), .w_n0(tx_ext_w_n),
        .rd_en0(tx_ext_rd_en), .r_conn0(tx_ext_r_conn), .r_seq0(tx_ext_r_seq),
        .r_data0(tx_ext_r_data),
        .wr_en1(tx2_ext_wr_en), .w_conn1(tx2_ext_w_conn), .w_seq1(tx2_ext_w_seq),
        .w_data1(tx2_ext_w_data), .w_n1(tx2_ext_w_n),
        .rd_en1(tx2_ext_rd_en), .r_conn1(tx2_ext_r_conn), .r_seq1(tx2_ext_r_seq),
        .r_data1(tx2_ext_r_data),
        .stat_retx_owner_mismatch(retx_owner_mismatch),
        .stat_slot_oor(retx_slot_oor)
    );
`endif  // P11_DUAL
`else
    assign srx_tdata = s_tdata;      // 纯别名 (默认构建逐位不变)
    assign srx_tkeep = s_tkeep;
    assign srx_tvalid= s_tvalid;
    assign srx_tlast = s_tlast;
    assign srx_tuser = s_tuser;
    assign srx_tcrs  = s_tcrs;
    assign srx_terr  = s_terr;
    assign s_tready  = srx_tready;   // 原路径: classify 慢口 tready = slow_rx_adp
`endif

    slow_rx_adp u_slow_rx (
        .clk            (dp_clk),
        .rst_n          (dp_rst_n),
`ifdef P11_DUAL
        // C4: 单份 HLS 的输入 = slow_merge2 合流 (两口 udp_split 透传口)
        .s_axis_tdata   (smrg_tdata),
        .s_axis_tkeep   (smrg_tkeep),
        .s_axis_tvalid  (smrg_tvalid),
        .s_axis_tready  (smrg_tready),
        .s_axis_tlast   (smrg_tlast),
        .s_axis_tuser   (smrg_tuser),
        .s_axis_tcrs    (smrg_tcrs),
        .s_axis_terr    (smrg_terr),
`else
        .s_axis_tdata   (srx_tdata),
        .s_axis_tkeep   (srx_tkeep),
        .s_axis_tvalid  (srx_tvalid),
        .s_axis_tready  (srx_tready),
        .s_axis_tlast   (srx_tlast),
        .s_axis_tuser   (srx_tuser),
        .s_axis_tcrs    (srx_tcrs),
        .s_axis_terr    (srx_terr),
`endif
        .hls_rx_tdata   (hls_rx_tdata),
        .hls_rx_tvalid  (hls_rx_tvalid),
        .hls_rx_tready  (hls_rx_tready),
        .hls_rst_n      (hls_rst_n),
        .stat_commit    (srx_stat_commit),
        .stat_drop      (srx_stat_drop),
        .stat_fifo_ovf  (srx_stat_fifo_ovf),   // P7B-BIZ → W60
        .dbg_starv      (srx_dbg_starv),
        .dbg_hls_rst    ()
    );

    // ---- R1 半开老化: 全局 cid 位图 (8 位; cid 0..7) ----
    //   置位 = 任一端口的 ho_fire (快路径判定"ADD 后从未见过 ACK"的槽);
    //   清零 = cfg ADD 记录命中 (slow_cfg_demux S_ROUTE, 新连接已重建) 或同 cid
    //   的 ev_up/ev_down。清优先 (同拍后写赢)。HO_EN_DEF=0 时本寄存器被常数 0
    //   折叠 (无消费者例外: u_hls 端口仅在新 HLS 网表定义时连接)。
    reg  [7:0] slot_dead;
    always @(posedge dp_clk or negedge dp_rst_n) begin
        if (!dp_rst_n) slot_dead <= 8'd0;
        else begin
            if (ho_fire_p0 && !ho_slot_p0[3]) slot_dead[ho_slot_p0[2:0]] <= 1'b1;
`ifdef P11_DUAL
            // 2026-11-29 gate fix: ho_*_p1 / scfg2_ev_* 只在 `ifdef P11_DUAL 的
            //   port1 段里声明 (ho_*_p1 @3499 / scfg2_ev_* @3444)。本块原先裸引用
            //   ⇒ 非 C4 构建 xvlog 10-2989 未声明, 默认构建整门编译失败
            //   (自 8ffeae34 起)。加守卫 = P11_DUAL 构建网表逐位不变。
            if (ho_fire_p1 && !ho_slot_p1[3]) slot_dead[ho_slot_p1[2:0]] <= 1'b1;
`endif
            // ---- 清优先 ----
            if (cfg_add_hit   && !cfg_add_slot[3])   slot_dead[cfg_add_slot[2:0]]   <= 1'b0;
            if (scfg_ev_up    && !scfg_ev_slot[3])   slot_dead[scfg_ev_slot[2:0]]   <= 1'b0;
            if (scfg_ev_down  && !scfg_ev_slot[3])   slot_dead[scfg_ev_slot[2:0]]   <= 1'b0;
`ifdef P11_DUAL
            if (scfg2_ev_up   && !scfg2_ev_slot[3])  slot_dead[scfg2_ev_slot[2:0]]  <= 1'b0;
            if (scfg2_ev_down && !scfg2_ev_slot[3])  slot_dead[scfg2_ev_slot[2:0]]  <= 1'b0;
`endif
        end
    end

    // HLS 慢路径协议栈 (udp_hls_10g/hls 副本综合, P4b 版: cfg_stream +
    // 限次重传; ap_ctrl_none; 看门狗 hls_rst_n 脉冲复位; reset_n 软复位必接)
    udp_echo u_hls (
        .ap_clk           (dp_clk),
        .ap_rst_n         (dp_rst_n & hls_rst_n),
        .reset_n          (dp_rst_n & hls_rst_n),
        .rx_stream_TDATA  (hls_rx_tdata),
        .rx_stream_TVALID (hls_rx_tvalid),
        .rx_stream_TREADY (hls_rx_tready),
        .tx_stream_TDATA  (hls_tx_tdata),
        .tx_stream_TVALID (hls_tx_tvalid),
        .tx_stream_TREADY (hls_tx_tready),
        .msg_stream_TDATA (hls_msg_tdata),
        .msg_stream_TVALID(hls_msg_tvalid),
        .msg_stream_TREADY(1'b1),
        .cfg_stream_TDATA (hls_cfg_tdata),
        .cfg_stream_TVALID(hls_cfg_tvalid),
        .cfg_stream_TREADY(hls_cfg_tready),
        // R1 (2026-11-08): 半开槽死标记 (8 位 cid 电平) —— 仅新 HLS 网表
        //   (含 i_slot_dead 端口) 连接; 旧归档无此端口 ⇒ 构建层开关。
`ifdef P11_HLS_SLOT_DEAD
        .i_slot_dead      (slot_dead),
`endif
        // P11 P3: P3 网表 (MAX=8 + adv_wnd) 才有本端口。旧归档网表 (0x2A/0x2D)
        //   无此端口 ⇒ **构建层开关**: C4 构建 (P3 网表) 必须定义
        //   `P11_HLS_ADV_WND=1`; 未定义 = 旧网表 (端口省略, 行为不变)。
`ifdef P11_HLS_ADV_WND
        .i_tcp_adv_wnd   (WQ_CAP_5),          // = 共享池每连接配额 (12KB/48KB)
`endif
        .led_d0           (),
        .led_d1           (),
        .led_d2           (),
        .led_d3           ()
    );

    slow_tx_adp #(
        .PER_PORT   (DUAL_SFP_A_DEF),   // P11
        .IP_B       (IP_B_5),
        .SIDE_DEPTH (128)
    ) u_slow_tx (
        .clk            (dp_clk),
        .rst_n          (dp_rst_n),
        .hls_tx_tdata   (hls_tx_tdata),
        .hls_tx_tvalid  (hls_tx_tvalid),
        .hls_tx_tready  (hls_tx_tready),
        .m_axis_tdata   (stx_tdata),
        .m_axis_tkeep   (stx_tkeep),
        .m_axis_tvalid  (stx_tvalid),
        .m_axis_tready  (stx_tready),
        .m_axis_tlast   (stx_tlast),
        .stat_frames    (stx_stat_frames),
        .stat_purge     (stx_stat_purge),
        .stat_fifo_ovf  (stx_stat_fifo_ovf),   // P7B-BIZ → W59
        // P11 P2-甲: 每帧出口端口位 + side FIFO 自检 (门观测, 不进快照)
        .o_port         (stx_port),
        .stat_side_ovf  (stx_stat_side_ovf),
        .side_level     (stx_side_level)
    );

    // =====================================================================
    // P5e-T2: UDP app 接口**发送侧** (APP_MODE) — 目标锁存 shim + 帧器 + TX 合流
    // ---------------------------------------------------------------------
    // 优先级声明 (整链, 严格优先级): **TCP fast (u_tx_arb.s_fast) >
    //   UDP app TX (本块 u_tx_udp_arb.s_fast) > HLS 慢路径 (slow_tx_adp)**
    //   · u_tx_arb 原样不动 (它给 TCP 严格优先 = 既有硬约束)。
    //   · 新合流器里 UDP app TX 压 HLS: app 数据面帧是**流式**发出的 (帧内每拍
    //     都依赖下游推进, 载荷 FIFO 只有 256 字), 而 slow_tx_adp 是整帧缓冲
    //     (frame_fifo 512 字, store-and-forward), 被让路不会丢字 —— 优先级给
    //     低延迟者。两个 arb 都是"帧级锁定 + 帧末 1 拍重仲裁", 故 UDP 帧和 HLS
    //     帧都不会被切断 (帧原子性由 arb 的 busy/TLAST 锁定保证)。
    //   · 饿死风险: UDP app 帧 <=1500B (长度守卫), HLS 帧 <=1518B ⇒ 单帧有界,
    //     互不无界阻塞。HLS 侧被压期间其 frame_fifo 若被 HLS 自己写满会走它既有
    //     的 purge 语义 (stat_purge), 与 TCP 压它时同病同治, 不新增病理。
    //
    // **默认不发送 (零回归)**: T2 阶段 wrapper 内没有 app UDP TX 消费者 (T3 的
    //   UDP app 演示才产生帧) ⇒ app_udp_tx_tvalid 恒 0。且即便有人推帧, shim 的
    //   peer 表复位为无效 (o_ready=0) ⇒ 帧被拒在 udp_tx_frame 之前, 线上零新增
    //   (见 rtl/udp_tx_cfg.v 头注释的论证)。两条独立保险。
    //
    // 默认构建 (未定义 APP_MODE, 走 `else 支): mrg_* 是 stx_* 的**纯线名别名**
    //   (同 txin_*/srx_* 的既有手法) ⇒ 与 P4/P5a 逐位等价, 无新增逻辑/寄存器。
    // =====================================================================
    // ---- P5e-T2: TX 合流输出 (slow 口的上游 → u_tx_arb.s_slow_*) ----
    // ⚠️ **必须显式声明** (坑 8 的教科书案例, 本项已实测踩到): 漏声明 ⇒ Verilog
    // 隐式声明成 **1 位** 线 ⇒ 64/8 位连接**静默截断**, 高位 = Z (无驱动)。
    // 症状: mac_tx 收到 Z 填充字 ⇒ cw_len = popc8(Z) = X ⇒ mac_tx 永卡 S_DATA
    // (plen 一路涨), TX 全线死。子模块 TB 全绿、xelab 只有 unconnected 类警告
    // ("implicitly declared" 不在多驱动/未驱动检查里!) ⇒ **只有真 wrapper 全链门
    // (sim/p5e_t2/run_tb_p5e_t2_wrapper.bat) 能抓到**。
    wire [63:0] mrg_tdata;
    wire [7:0]  mrg_tkeep;
    wire        mrg_tvalid, mrg_tready, mrg_tlast;
    // P11 P2-甲 (F-8): W83/W84 的源线在**每一种宏态下都被赋值** (DUAL 支来自每口 arb,
    //   非 DUAL 支在下面赋常量 0; 且非 APP_MODE 构建也会走那个 else 支) ⇒ 声明必须在
    //   `ifdef APP_MODE` **之外**。旧写法在非 DUAL/非 APP_MODE 构建里是"32 位常量赋给
    //   1 位隐式网" (截断; 本分支无消费者但违反坑 24)。
    wire [31:0] tx_p0_frames, tx_p1_frames;  // W83/W84 (arb 输出帧数)
`ifdef APP_MODE
    // ---- app UDP TX 口 (P5e-T3: 由 app_udp_pattern 驱动; T2 时恒空) ----
    wire [63:0] app_udp_tx_tdata;
    wire [7:0]  app_udp_tx_tkeep;
    wire        app_udp_tx_tvalid, app_udp_tx_tready, app_udp_tx_tlast;
    wire        app_udp_tx_ready;    // 1 = peer 已学习 (app 可推帧)
    // UDP app 演示的统计线束 (板级不可观测, 由 TB/将来状态行读; 不接 = 无消费者)

    // shim → 帧器 → 合流器 内部线 + cfg 锁存线 + 统计
    wire [63:0] utx_tdata, utx2_tdata;
    wire        utx_port;        // P11: udp_tx_cfg.o_port
`ifdef DUAL_SFP_A
    // ---- P11 P2-甲 (方案②): 三个生产者 demux + 每口一套两级 arb ----
    //   p0 = ch1/J8 (现役), p1 = ch0/J7。生产者侧 o_port 帧内稳定 (M-12)。
    wire [63:0] tx_p0_tdata,   tx_p1_tdata;
    wire [7:0]  tx_p0_tkeep,   tx_p1_tkeep;
    wire        tx_p0_tvalid,  tx_p1_tvalid;
    wire        tx_p0_tready,  tx_p1_tready;
    wire        tx_p0_tlast,   tx_p1_tlast;
    wire [63:0] utx2_p0_tdata, utx2_p1_tdata;
    wire [7:0]  utx2_p0_tkeep, utx2_p1_tkeep;
    wire        utx2_p0_tvalid,utx2_p1_tvalid;
    wire        utx2_p0_tready,utx2_p1_tready;
    wire        utx2_p0_tlast, utx2_p1_tlast;
    wire [63:0] stx_p0_tdata,  stx_p1_tdata;
    wire [7:0]  stx_p0_tkeep,  stx_p1_tkeep;
    wire        stx_p0_tvalid, stx_p1_tvalid;
    wire        stx_p0_tready, stx_p1_tready;
    wire        stx_p0_tlast,  stx_p1_tlast;
    wire [63:0] mrg1_tdata;  wire [7:0] mrg1_tkeep;
    wire        mrg1_tvalid, mrg1_tready, mrg1_tlast;
    wire [63:0] txsrc1_tdata; wire [7:0] txsrc1_tkeep;
    wire        txsrc1_tvalid, txsrc1_tready, txsrc1_tlast;
    wire        tx1_fifo_full, tx1_fifo_empty;
    wire [31:0] txcdc1_ovf_cnt;              // ch0 txcdc 拒写 (W86 低半)
    wire [63:0] m_tx1_tdata; wire [7:0] m_tx1_tkeep;
    wire        m_tx1_tvalid, m_tx1_tready, m_tx1_tlast;
    wire [31:0] ch0_tx_mac_frames, ch0_tx_mac_abort;  // ch0 MAC TX (原 W87 源; backstop-1 后无消费者)
`endif
    wire [7:0]  utx_tkeep, utx2_tkeep;
    wire        utx_tvalid, utx_tready, utx_tlast;
    wire        utx2_tvalid, utx2_tready, utx2_tlast;
    wire [47:0] utx_cfg_dst_mac, utx_cfg_src_mac;
    wire [31:0] utx_cfg_dst_ip,  utx_cfg_src_ip;
    wire [15:0] utx_cfg_dst_port, utx_cfg_src_port;
    wire        utx_cfg_csum_en;
    wire [31:0] utx_stat_frames, utx_stat_bytes, utx_stat_drop_len;
    wire [31:0] utx_cfg_frames, utx_cfg_deny;
    wire        utx_busy;            // 帧器非空闲 (cfg 冻结窗口的右边界)

    // =====================================================================
    // P5e-T3: UDP 演示 app (图案发生器 + 图案校验器) — 真消费者接上
    // ---------------------------------------------------------------------
    // TX 数据流: app_udp_pattern.m_* → u_udp_tx_cfg (peer 门 + cfg 锁存) →
    //            u_udp_tx (长度守卫) → u_tx_udp_arb → u_tx_arb → mac_tx_64
    // RX 数据流: mac_rx → classify.slow → u_udp_split.app_rx_* → 本模块校验
    // i_paylen 恒 12'd1472 = app 契约上限 (1518 - 42); 超过由 udp_tx_frame 的
    // PLEN_MAX=1500 守卫兜底 (stat_drop_len)。
    // TX_GAP = **0 (全速)** —— P5f 线速验收口径。原 58000 拍 (~24.7 Mbps) 是按
    // T6 在旧位流上测的"HLS 慢路径天花板 ~25 Mbps"标定的, 而 P5e 之后 app 通路
    // **走 fast path 不经 HLS** ⇒ 该标定不适用 (默认值偏保守)。
    // **行为变更 (已记录)**: 板上默认从"限速演示"变为"学到 peer 后全速发流"
    // (~929 Mbps 载荷 @1472B/帧)。要恢复限速演示只需把本行改回 16'd58000 ——
    // **不新增构建配置** (单参数, 不引入 ifdef)。
    // **默认不激活**: i_en=1 但 i_tx_ready = peer_v = 0 (没收到过对端帧) ⇒ 零帧。
    // =====================================================================
    app_udp_pattern #(.TX_BYTES(32'd0), .TX_GAP(16'd0)) u_app_udp (
        .clk            (dp_clk),
        .rst_n          (dp_rst_n),
        .i_en           (1'b1),              // 板级: 演示常使能 (TX 另受 peer 门)
        .i_tx_ready     (app_udp_tx_ready),  // peer 表有效 (learn-on-RX 学到才发)
        .i_paylen       (12'd1472),          // MTU 内最大 UDP 载荷
        .m_tdata        (app_udp_tx_tdata),
        .m_tkeep        (app_udp_tx_tkeep),
        .m_tvalid       (app_udp_tx_tvalid),
        .m_tready       (app_udp_tx_tready),
        .m_tlast        (app_udp_tx_tlast),
        .rx_tdata       (app_udp_rx_tdata),
        .rx_tkeep       (app_udp_rx_tkeep),
        .rx_tvalid      (app_udp_rx_tvalid),
        .rx_tready      (app_udp_rx_tready),
        .rx_tlast       (app_udp_rx_tlast),
        .rx_sof         (app_udp_rx_sof),
        .rx_len         (app_udp_rx_len),
        .stat_tx_bytes  (udpapp_tx_bytes),
        .stat_tx_frames (udpapp_tx_frames),
        .stat_rx_bytes  (udpapp_rx_bytes),
        .stat_rx_frames (udpapp_rx_frames),
        .stat_rx_null   (udpapp_rx_null),
        .stat_mismatch  (udpapp_mismatch),
        .stat_tx_ovf    (udpapp_tx_ovf),   // P7B-BIZ: → 快照字 W56 (不接 = 被综合优化掉)
        .active         (udpapp_active),
        .done           (udpapp_done),
        .led            (udpapp_led)
`ifdef RXP_DIAG
        , .ds_idx (ds_idx_w)
        , .ds_b1  (ds_b1_w),  .ds_b2  (ds_b2_w),  .ds_bg  (ds_bg_w)
        , .ds_dup (ds_dup_w)
        , .ds_got (ds_got_w), .ds_exp (ds_exp_w), .ds_prev (ds_prev_w)
        , .ds_v   ()
        , .ds_gw  (ds_gw_w),  .ds_ew  (ds_ew_w)
        , .ds_oz  (ds_oz_w),  .ds_ol  (ds_ol_w)
        , .ds_om  (ds_om_w),  .ds_oh  (ds_oh_w)
        // v3: 首失配触发脉冲 → udp_split (帧边界记账快照的唯一触发源)
        , .ds_cap (ds_cap_w)
        // v4 (2026-09-27): 受损帧运行结构 + 事件 FIFO (NE/NR/MR/EN/EO/QA..QH)
        , .v4_ne (v4_ne_w), .v4_nr (v4_nr_w), .v4_mr (v4_mr_w)
        , .v4_en (v4_en_w), .v4_eo (v4_eo_w)
        , .v4_ea (v4_qa_w), .v4_eb (v4_qb_w), .v4_ec (v4_qc_w), .v4_ed (v4_qd_w)
        , .v4_ee (v4_qe_w), .v4_ef (v4_qf_w), .v4_eg (v4_qg_w), .v4_eh (v4_qh_w)
`endif
    );

    udp_tx_cfg #(
        // P11 P3: C4 每口 UDP app 用本口常量 IP (o_port 不参与路由); C3 保持每连接
        .PER_CONN_SRC_IP (P11_DUAL_DEF ? 1'b0 : DUAL_SFP_A_DEF),
        .IP_B            (IP_B_5)
    ) u_udp_tx_cfg (
        .clk            (dp_clk),
        .rst_n          (dp_rst_n),
        // 帧器"非空闲"回授: cfg 锁存必须冻结到帧头真正发出 (见 udp_tx_cfg 头注释)
        .frame_busy     (utx_busy),
        // ---- peer 表写口 = **learn-on-RX** (P5e-T3 修复; TL 重新裁决) ----
        // 源 = u_udp_split 的 meta 线束 (= udp_rx 的 meta_*, 匹配帧 w5 接受拍脉冲)。
        // 【为什么换掉 T2 的 scfg_ev_up (慢路径 CONN_UP)】UDP **无连接** ⇒ 板上
        //   永不产生 CONN_UP ⇒ 用 CONN_UP 当学习源等于 peer 表永远空 ⇒ UDP TX
        //   永不激活 (T2 的"默认不发送"在板上退化成"永不发送")。meta_valid 则
        //   在**收到对端任一 app-UDP 帧**时必脉冲 ⇒ 真正的 learn-on-RX。
        // 【单一真值源不变】src_mac/ip 仍是从**收到的帧**里解析出来的 (udp_rx 的
        //   w3/w4 拍寄存), 不新增解析器 (T1 的原则: 不重复实现 RX 判据)。
        // 【端口语义】peer 表只学 MAC/IP; UDP 目标端口是**静态配置** (cfg_dst_port
        //   = 8081) —— 对端的临时端口不是 UDP 语义, 见 udp_tx_cfg 头注释。
        .peer_wr        (udp_meta_valid),
        .peer_mac       (udp_meta_src_mac),
        .peer_ip        (udp_meta_src_ip),
        .peer_my_ip     (udp_meta_dst_ip),    // P11: 学习帧的目的 IP
        .cfg_my_mac     (48'h000A3501FEC0),   // P4 统一 MAC (同 tcp_tx_frame)
        .cfg_my_ip      (IP_A_5),             // 192.168.100.2 (单一常量源)
        .cfg_my_port    (UDP_APP_PORT),
        .cfg_dst_port   (UDP_APP_PORT),
        .cfg_csum_en    (1'b1),
        .s_axis_tdata   (app_udp_tx_tdata),
        .s_axis_tkeep   (app_udp_tx_tkeep),
        .s_axis_tvalid  (app_udp_tx_tvalid),
        .s_axis_tready  (app_udp_tx_tready),
        .s_axis_tlast   (app_udp_tx_tlast),
        .m_axis_tdata   (utx_tdata),
        .m_axis_tkeep   (utx_tkeep),
        .m_axis_tvalid  (utx_tvalid),
        .m_axis_tready  (utx_tready),
        .m_axis_tlast   (utx_tlast),
        .o_dst_mac      (utx_cfg_dst_mac),
        .o_dst_ip       (utx_cfg_dst_ip),
        .o_dst_port     (utx_cfg_dst_port),
        .o_src_mac      (utx_cfg_src_mac),
        .o_src_ip       (utx_cfg_src_ip),
        .o_src_port     (utx_cfg_src_port),
        .o_port         (utx_port),           // P11: 本帧出口端口位 (TX demux)
        .o_csum_en      (utx_cfg_csum_en),
        .o_ready        (app_udp_tx_ready),
        .stat_frames    (utx_cfg_frames),
        .stat_deny      (utx_cfg_deny)
    );

    udp_tx_frame u_udp_tx (
        .clk            (dp_clk),
        .rst_n          (dp_rst_n),
        .s_axis_tdata   (utx_tdata),
        .s_axis_tkeep   (utx_tkeep),
        .s_axis_tvalid  (utx_tvalid),
        .s_axis_tready  (utx_tready),
        .s_axis_tlast   (utx_tlast),
        .cfg_src_mac    (utx_cfg_src_mac),
        .cfg_dst_mac    (utx_cfg_dst_mac),
        .cfg_src_ip     (utx_cfg_src_ip),
        .cfg_dst_ip     (utx_cfg_dst_ip),
        .cfg_src_port   (utx_cfg_src_port),
        .cfg_dst_port   (utx_cfg_dst_port),
        .cfg_csum_en    (utx_cfg_csum_en),
        .m_axis_tdata   (utx2_tdata),
        .m_axis_tkeep   (utx2_tkeep),
        .m_axis_tvalid  (utx2_tvalid),
        .m_axis_tready  (utx2_tready),
        .m_axis_tlast   (utx2_tlast),
        .stat_frames    (utx_stat_frames),
        .stat_bytes     (utx_stat_bytes),
        .stat_drop_len  (utx_stat_drop_len),
        .o_busy         (utx_busy)
    );

`ifdef DUAL_SFP_A
    // ---- P11: demux 前移 + 每口复制 arb 树 (tx_arb 源码零改动) ----
`ifndef P11_DUAL
    tx_demux2 u_demux_tcp (
        .clk(dp_clk), .rst_n(dp_rst_n),
        // ⚠️ 本 demux 必须接 tcp_tx_frame 的 **输出** (tx_*), 不是它的输入
        //    (txin_* = app→tcp_tx_frame 的 AXIS)。2026-10-18 G6 首跑抓到本处
        //    误接 txin_* ⇒ TCP 帧从未进 TX arb (W84 不动、线上无帧)。
        .s_tdata(tx_tdata), .s_tkeep(tx_tkeep), .s_tvalid(tx_tvalid),
        .s_tready(tx_tready), .s_tlast(tx_tlast), .s_port(tx_port),
        .d0_tdata(tx_p0_tdata), .d0_tkeep(tx_p0_tkeep), .d0_tvalid(tx_p0_tvalid),
        .d0_tready(tx_p0_tready), .d0_tlast(tx_p0_tlast),
        .d1_tdata(tx_p1_tdata), .d1_tkeep(tx_p1_tkeep), .d1_tvalid(tx_p1_tvalid),
        .d1_tready(tx_p1_tready), .d1_tlast(tx_p1_tlast),
        .stat_port_change(), .stat_frames0(), .stat_frames1()
    );
    tx_demux2 u_demux_udp (
        .clk(dp_clk), .rst_n(dp_rst_n),
        .s_tdata(utx2_tdata), .s_tkeep(utx2_tkeep), .s_tvalid(utx2_tvalid),
        .s_tready(utx2_tready), .s_tlast(utx2_tlast), .s_port(utx_port),
        .d0_tdata(utx2_p0_tdata), .d0_tkeep(utx2_p0_tkeep), .d0_tvalid(utx2_p0_tvalid),
        .d0_tready(utx2_p0_tready), .d0_tlast(utx2_p0_tlast),
        .d1_tdata(utx2_p1_tdata), .d1_tkeep(utx2_p1_tkeep), .d1_tvalid(utx2_p1_tvalid),
        .d1_tready(utx2_p1_tready), .d1_tlast(utx2_p1_tlast),
        .stat_port_change(), .stat_frames0(), .stat_frames1()
    );
    tx_demux2 u_demux_slow (
        .clk(dp_clk), .rst_n(dp_rst_n),
        .s_tdata(stx_tdata), .s_tkeep(stx_tkeep), .s_tvalid(stx_tvalid),
        .s_tready(stx_tready), .s_tlast(stx_tlast), .s_port(stx_port),
        .d0_tdata(stx_p0_tdata), .d0_tkeep(stx_p0_tkeep), .d0_tvalid(stx_p0_tvalid),
        .d0_tready(stx_p0_tready), .d0_tlast(stx_p0_tlast),
        .d1_tdata(stx_p1_tdata), .d1_tkeep(stx_p1_tkeep), .d1_tvalid(stx_p1_tvalid),
        .d1_tready(stx_p1_tready), .d1_tlast(stx_p1_tlast),
        .stat_port_change(), .stat_frames0(), .stat_frames1()
    );
`endif  // P11_DUAL (C4 无 fast demux)
`ifdef P11_DUAL
    // ⭐ P11 8-conn (2026-11-03): tx_arb 饥饿保护 —— 慢路径 SYN-ACK/FIN/RST 在
    //   TCP fast 连续流下被严格优先无限期饿死 (板级 + tb_tx_arb_starve 已证;
    //   _proj_10g/notes/p11_txstarve_20261103/DESIGN.md)。仅本 C4 双口路径启用;
    //   其余构建 STARVE_GUARD 默认 0 = 历史严格优先, 逐位不变。
    // ⛔ 2026-11-03 审查订正: 真实 tcp_tx_frame 帧间有 2 拍 tvalid=0 ⇒ legacy 已服务 slow,
    //   guard 在真实源上 = no-op (见 p11_txstarve_20261103/DESIGN.md §9)。0x39 起关闭;
    //   参数代码保留仅作"零气泡病理源"的防御性选项。
    localparam TX_ARB_STARVE_GUARD = 1'b0;
    // ---- C4: 每口生产者天然独立 (无 demux); port0 = 单 UDP app + HLS demux d0 ----
    tx_arb #(.STARVE_GUARD(TX_ARB_STARVE_GUARD)) u_tx_udp_arb (
        .clk(dp_clk), .rst_n(dp_rst_n),
        .s_fast_tdata(utx2_tdata), .s_fast_tkeep(utx2_tkeep),
        .s_fast_tvalid(utx2_tvalid), .s_fast_tready(utx2_tready),
        .s_fast_tlast(utx2_tlast),
        .s_slow_tdata(stx2_p0_tdata), .s_slow_tkeep(stx2_p0_tkeep),
        .s_slow_tvalid(stx2_p0_tvalid), .s_slow_tready(stx2_p0_tready),
        .s_slow_tlast(stx2_p0_tlast),
        .m_axis_tdata(mrg_tdata), .m_axis_tkeep(mrg_tkeep),
        .m_axis_tvalid(mrg_tvalid), .m_axis_tready(mrg_tready),
        .m_axis_tlast(mrg_tlast)
    );
    // port1 (ch0): 第二套 UDP app + HLS demux d1
    tx_arb #(.STARVE_GUARD(TX_ARB_STARVE_GUARD)) u_tx_udp_arb_p1 (
        .clk(dp_clk), .rst_n(dp_rst_n),
        .s_fast_tdata(utx2b_tdata), .s_fast_tkeep(utx2b_tkeep),
        .s_fast_tvalid(utx2b_tvalid), .s_fast_tready(utx2b_tready),
        .s_fast_tlast(utx2b_tlast),
        .s_slow_tdata(stx2_p1_tdata), .s_slow_tkeep(stx2_p1_tkeep),
        .s_slow_tvalid(stx2_p1_tvalid), .s_slow_tready(stx2_p1_tready),
        .s_slow_tlast(stx2_p1_tlast),
        .m_axis_tdata(mrg1_tdata), .m_axis_tkeep(mrg1_tkeep),
        .m_axis_tvalid(mrg1_tvalid), .m_axis_tready(mrg1_tready),
        .m_axis_tlast(mrg1_tlast)
    );
`else
    // port0 (ch1) 的 UDP/HLS 合流
    tx_arb u_tx_udp_arb (
        .clk(dp_clk), .rst_n(dp_rst_n),
        .s_fast_tdata(utx2_p0_tdata), .s_fast_tkeep(utx2_p0_tkeep),
        .s_fast_tvalid(utx2_p0_tvalid), .s_fast_tready(utx2_p0_tready),
        .s_fast_tlast(utx2_p0_tlast),
        .s_slow_tdata(stx_p0_tdata), .s_slow_tkeep(stx_p0_tkeep),
        .s_slow_tvalid(stx_p0_tvalid), .s_slow_tready(stx_p0_tready),
        .s_slow_tlast(stx_p0_tlast),
        .m_axis_tdata(mrg_tdata), .m_axis_tkeep(mrg_tkeep),
        .m_axis_tvalid(mrg_tvalid), .m_axis_tready(mrg_tready),
        .m_axis_tlast(mrg_tlast)
    );
    // port1 (ch0) 的 UDP/HLS 合流
    tx_arb u_tx_udp_arb_p1 (
        .clk(dp_clk), .rst_n(dp_rst_n),
        .s_fast_tdata(utx2_p1_tdata), .s_fast_tkeep(utx2_p1_tkeep),
        .s_fast_tvalid(utx2_p1_tvalid), .s_fast_tready(utx2_p1_tready),
        .s_fast_tlast(utx2_p1_tlast),
        .s_slow_tdata(stx_p1_tdata), .s_slow_tkeep(stx_p1_tkeep),
        .s_slow_tvalid(stx_p1_tvalid), .s_slow_tready(stx_p1_tready),
        .s_slow_tlast(stx_p1_tlast),
        .m_axis_tdata(mrg1_tdata), .m_axis_tkeep(mrg1_tkeep),
        .m_axis_tvalid(mrg1_tvalid), .m_axis_tready(mrg1_tready),
        .m_axis_tlast(mrg1_tlast)
    );
`endif  // P11_DUAL
`else
    tx_arb u_tx_udp_arb (
        .clk            (dp_clk),
        .rst_n          (dp_rst_n),
        .s_fast_tdata   (utx2_tdata),
        .s_fast_tkeep   (utx2_tkeep),
        .s_fast_tvalid  (utx2_tvalid),
        .s_fast_tready  (utx2_tready),
        .s_fast_tlast   (utx2_tlast),
        .s_slow_tdata   (stx_tdata),
        .s_slow_tkeep   (stx_tkeep),
        .s_slow_tvalid  (stx_tvalid),
        .s_slow_tready  (stx_tready),
        .s_slow_tlast   (stx_tlast),
        .m_axis_tdata   (mrg_tdata),
        .m_axis_tkeep   (mrg_tkeep),
        .m_axis_tvalid  (mrg_tvalid),
        .m_axis_tready  (mrg_tready),
        .m_axis_tlast   (mrg_tlast)
    );
`endif
`else
    // 默认构建: 合流 = 纯别名 (slow_tx_adp 直通 u_tx_arb.s_slow, 与 P4 逐位等价)
    assign mrg_tdata  = stx_tdata;
    assign mrg_tkeep  = stx_tkeep;
    assign mrg_tvalid = stx_tvalid;
    assign mrg_tlast  = stx_tlast;
    assign stx_tready = mrg_tready;
`endif

    // --- TX 仲裁: fast (TCP) 严格优先于 slow ({UDP app TX, HLS} 合流) ---
    // ⚠️ P6b 方案 A 的 **TX 异步边界** (agent_docs/P6B_SPEC §2.2/§3.1): u_tx_arb 及其上游全部在
    //    156.25MHz 数据面域, u_mac_tx 留在前端 125MHz 域, 两者之间是 u_txcdc (W=73 =
    //    64 data + 8 keep + tlast —— mac_tx_64 的输入只有这三个字段)。
    //    背压: RGMII 线 125MB/s < DP 产能 ⇒ u_txcdc.full (DP 本地) ⇒ u_tx_arb.m_axis_tready=0
    //    ⇒ 不 grant ⇒ 源停 (TCP 靠窗口/ring 保住, UDP app 靠 utx_busy 停发, HLS 的
    //    frame_fifo 满后按既有语义整帧回卷 stat_purge=W18)。
    //    ⚠️ W21 (MAC 帧内中止) 的语义因此**升级**: DP 现在可以领先 MAC 最多 256 字
    //    (≈1.35 个最大帧) ⇒ 小抖动被吸收, 中止门槛 = "持续型 DP 断供" (agent_docs/P6B_SPEC §3.4)。
    wire [63:0] txsrc_tdata;                 // DP 侧 (u_tx_arb 输出)
    wire [7:0]  txsrc_tkeep;
    wire        txsrc_tvalid, txsrc_tready, txsrc_tlast;
    wire        tx_fifo_full, tx_fifo_empty; // DP 侧 full / FE 侧 empty
    wire [8:0]  txcdc_occ_w;                 // u_txcdc **写域 (= dp_clk)** 可见占用 (W28 来源
                                             //   —— 见快照段声明的口径说明: 占用探针一律
                                             //   取"写者那一侧" (对抗审查 F13: dbg_occ_w 是
                                             //   **上界**, dbg_occ_r 是下界; 只有"贴 256"那侧
                                             //   有判别力)。无条件声明, 同 rxcdc_occ_w)
    wire [63:0] m_tx_tdata;                  // FE 侧 (FIFO 输出 → u_mac_tx)
    wire [7:0]  m_tx_tkeep;
    wire [31:0] txcdc_ovf_cnt;               // P7b: u_txcdc 拒写计数 (**DP = wr_clk 域**)
    wire        m_tx_tvalid, m_tx_tready, m_tx_tlast;

`ifdef DUAL_SFP_A
`ifdef P11_DUAL
    // ---- C4: 每口 tcp_tx_frame 直连本口 arb (无 fast demux) ----
    tx_arb #(.STARVE_GUARD(TX_ARB_STARVE_GUARD)) u_tx_arb (
        .clk(dp_clk), .rst_n(dp_rst_n),
        .s_fast_tdata(tx_tdata), .s_fast_tkeep(tx_tkeep),
        .s_fast_tvalid(tx_tvalid), .s_fast_tready(tx_tready),
        .s_fast_tlast(tx_tlast),
        .s_slow_tdata(mrg_tdata), .s_slow_tkeep(mrg_tkeep),
        .s_slow_tvalid(mrg_tvalid), .s_slow_tready(mrg_tready),
        .s_slow_tlast(mrg_tlast),
        .m_axis_tdata(txsrc_tdata), .m_axis_tkeep(txsrc_tkeep),
        .m_axis_tvalid(txsrc_tvalid), .m_axis_tready(txsrc_tready),
        .m_axis_tlast(txsrc_tlast)
    );
    tx_arb #(.STARVE_GUARD(TX_ARB_STARVE_GUARD)) u_tx_arb_p1 (
        .clk(dp_clk), .rst_n(dp_rst_n),
        .s_fast_tdata(q1_tx_tdata), .s_fast_tkeep(q1_tx_tkeep),
        .s_fast_tvalid(q1_tx_tvalid), .s_fast_tready(q1_tx_tready),
        .s_fast_tlast(q1_tx_tlast),
        .s_slow_tdata(mrg1_tdata), .s_slow_tkeep(mrg1_tkeep),
        .s_slow_tvalid(mrg1_tvalid), .s_slow_tready(mrg1_tready),
        .s_slow_tlast(mrg1_tlast),
        .m_axis_tdata(txsrc1_tdata), .m_axis_tkeep(txsrc1_tkeep),
        .m_axis_tvalid(txsrc1_tvalid), .m_axis_tready(txsrc1_tready),
        .m_axis_tlast(txsrc1_tlast)
    );
`else
    // P11: port0 = ch1 (现役链名 txsrc_*), port1 = ch0 (txsrc1_*)
    tx_arb u_tx_arb (
        .clk(dp_clk), .rst_n(dp_rst_n),
        .s_fast_tdata(tx_p0_tdata), .s_fast_tkeep(tx_p0_tkeep),
        .s_fast_tvalid(tx_p0_tvalid), .s_fast_tready(tx_p0_tready),
        .s_fast_tlast(tx_p0_tlast),
        .s_slow_tdata(mrg_tdata), .s_slow_tkeep(mrg_tkeep),
        .s_slow_tvalid(mrg_tvalid), .s_slow_tready(mrg_tready),
        .s_slow_tlast(mrg_tlast),
        .m_axis_tdata(txsrc_tdata), .m_axis_tkeep(txsrc_tkeep),
        .m_axis_tvalid(txsrc_tvalid), .m_axis_tready(txsrc_tready),
        .m_axis_tlast(txsrc_tlast)
    );
    tx_arb u_tx_arb_p1 (
        .clk(dp_clk), .rst_n(dp_rst_n),
        .s_fast_tdata(tx_p1_tdata), .s_fast_tkeep(tx_p1_tkeep),
        .s_fast_tvalid(tx_p1_tvalid), .s_fast_tready(tx_p1_tready),
        .s_fast_tlast(tx_p1_tlast),
        .s_slow_tdata(mrg1_tdata), .s_slow_tkeep(mrg1_tkeep),
        .s_slow_tvalid(mrg1_tvalid), .s_slow_tready(mrg1_tready),
        .s_slow_tlast(mrg1_tlast),
        .m_axis_tdata(txsrc1_tdata), .m_axis_tkeep(txsrc1_tkeep),
        .m_axis_tvalid(txsrc1_tvalid), .m_axis_tready(txsrc1_tready),
        .m_axis_tlast(txsrc1_tlast)
    );
`endif  // P11_DUAL
`else
    tx_arb u_tx_arb (
        .clk            (dp_clk),
        .rst_n          (dp_rst_n),
        .s_fast_tdata   (tx_tdata),
        .s_fast_tkeep   (tx_tkeep),
        .s_fast_tvalid  (tx_tvalid),
        .s_fast_tready  (tx_tready),
        .s_fast_tlast   (tx_tlast),
        .s_slow_tdata   (mrg_tdata),
        .s_slow_tkeep   (mrg_tkeep),
        .s_slow_tvalid  (mrg_tvalid),
        .s_slow_tready  (mrg_tready),
        .s_slow_tlast   (mrg_tlast),
        .m_axis_tdata   (txsrc_tdata),
        .m_axis_tkeep   (txsrc_tkeep),
        .m_axis_tvalid  (txsrc_tvalid),
        .m_axis_tready  (txsrc_tready),
        .m_axis_tlast   (txsrc_tlast)
    );
`endif

    // ---- P6b TX 异步 FIFO (W=73) ----
    // 深度硬下界 = 一个最大帧的字数 = ceil(1518/8) = 190 (agent_docs/P6B_SPEC §4.3): u_tx_arb 一次
    // 只放一帧 (busy 锁到 TLAST) ⇒ 想让 DP 预置下一帧, FIFO 必须装得下**整帧**。
    // 同 RX: FWFT=1 ⇒ LUTRAM ⇒ 取 256 (256/190 = 1.35 帧)。
    // ⚠️ 深度不是"越大越好": 它同时**放宽** W21 的触发条件 (§4.3 的警告)。
`ifdef DP_156MHZ
    fifo_async #(.WIDTH(73), .DEPTH(256), .FWFT(1), .AW(8)) u_txcdc (
        .wr_clk(dp_clk),   .wr_rst_n(reset_n), .wr_en(txsrc_tvalid),
        .din({txsrc_tdata, txsrc_tkeep, txsrc_tlast}), .full(tx_fifo_full),
        .rd_clk(tx_fe_clk), .rd_rst_n(reset_n), .rd_en(m_tx_tvalid && m_tx_tready),
        .dout({m_tx_tdata, m_tx_tkeep, m_tx_tlast}),   .empty(tx_fifo_empty),
        .dbg_wbin(), .dbg_rbin(), .dbg_wgray(), .dbg_rgray(),
        .dbg_occ_w(txcdc_occ_w), .dbg_occ_r(),
        .ovf_cnt(txcdc_ovf_cnt)
    );
    assign txsrc_tready = ~tx_fifo_full;    // DP 侧反压 (本地组合, 不跨域)
    assign m_tx_tvalid  = ~tx_fifo_empty;   // FWFT
`else
    // P7b 2026-10-10: 五行方向原写反 (tx_arb.m_axis 在 txsrc_*, mac_tx_64.s_axis 在 m_tx_*) ⇒
    //   m_tx_tvalid / txsrc_tready 无驱动 (Z), 本配置 TX 全死; 仅 ifndef DP_156MHZ 分支, 板构建不编译。
    assign m_tx_tdata   = txsrc_tdata;      // 单域: 纯线名别名 (逐位不变)
    assign m_tx_tkeep   = txsrc_tkeep;
    assign m_tx_tlast   = txsrc_tlast;
    assign m_tx_tvalid  = txsrc_tvalid;
    assign txsrc_tready = m_tx_tready;
    assign tx_fifo_full  = 1'b0;
    assign tx_fifo_empty = 1'b0;
    assign txcdc_occ_w   = 9'd0;
    assign txcdc_ovf_cnt = 32'd0;      // 单域: 无此 FIFO (P7b 探针源恒 0)
`endif

`ifdef DUAL_SFP_A
    // ---- P11: port1 (ch0) TX 异步 FIFO (写域 dp_clk, 读域 tx_fe_clk_0) ----
    fifo_async #(.WIDTH(73), .DEPTH(256), .FWFT(1), .AW(8)) u_txcdc_ch0 (
        .wr_clk(dp_clk),   .wr_rst_n(reset_n), .wr_en(txsrc1_tvalid),
        .din({txsrc1_tdata, txsrc1_tkeep, txsrc1_tlast}), .full(tx1_fifo_full),
        .rd_clk(tx_fe_clk_0), .rd_rst_n(reset_n), .rd_en(m_tx1_tvalid && m_tx1_tready),
        .dout({m_tx1_tdata, m_tx1_tkeep, m_tx1_tlast}),   .empty(tx1_fifo_empty),
        .dbg_wbin(), .dbg_rbin(), .dbg_wgray(), .dbg_rgray(),
        .dbg_occ_w(), .dbg_occ_r(),
        .ovf_cnt(txcdc1_ovf_cnt)
    );
    assign txsrc1_tready = ~tx1_fifo_full;
    assign m_tx1_tvalid  = ~tx1_fifo_empty;

    // W83/W84: 每口 arb 输出帧数 (整帧交给该口 FIFO; 32 位自由回卷)
    reg [31:0] tx_p0_frames_r, tx_p1_frames_r;
    always @(posedge dp_clk or negedge dp_rst_n) begin
        if (!dp_rst_n) begin
            tx_p0_frames_r <= 32'd0;
            tx_p1_frames_r <= 32'd0;
        end else begin
            if (txsrc_tvalid  && txsrc_tready  && txsrc_tlast)
                tx_p0_frames_r <= tx_p0_frames_r + 32'd1;
            if (txsrc1_tvalid && txsrc1_tready && txsrc1_tlast)
                tx_p1_frames_r <= tx_p1_frames_r + 32'd1;
        end
    end
    assign tx_p0_frames = tx_p0_frames_r;
    assign tx_p1_frames = tx_p1_frames_r;
`else
    assign tx_p0_frames = 32'd0;   // N-10: 非 DUAL 构建 W83/W84 常 0
    assign tx_p1_frames = 32'd0;
`endif

`ifdef P7B_10G
    mac_tx_10g u_mac_tx (
        .clk            (tx_fe_clk),         // = PCS tx_mii_clk_1 (见上面的域别名)
        .rst_n          (tx_mac_rst_n),
        .s_axis_tdata   (m_tx_tdata),
        .s_axis_tkeep   (m_tx_tkeep),
        .s_axis_tvalid  (m_tx_tvalid),
        .s_axis_tready  (m_tx_tready),
        .s_axis_tlast   (m_tx_tlast),
        // 镜像在 MAC 内部 (bswap64) ⇒ 逐位直连 PCS 的 XGMII 输入
        .xgmii_txd      (tx_mii_d_1),
        .xgmii_txc      (tx_mii_c_1),
        .stat_frames        (mac_tx_frames),   // W20 (名称逐字同 1G 版)
        .stat_abort         (tx_stat_abort),   // W21
        // ⭐ P7b **补上的观测缺口** (1G 版这两个计数在 wrapper 里零出现)
        .stat_flush_words   (mtx_stat_flush_words),
        .stat_flush_done    (mtx_stat_flush_done),
        .stat_tx_words      (mtx_stat_tx_words),
        .stat_tx_ctrl_char  (mtx_stat_tx_ctrl_char),
        .stat_tx_short      (mtx_stat_tx_short),
        .stat_tx_idle       (mtx_stat_tx_idle),   // ⭐ P7B-A7-LINE: → W65 (纯观测)
        .dbg_tx_last_clen   (mtx_dbg_last_clen),
        .dbg_tx_state       (mtx_dbg_state)
    );
`ifdef DUAL_SFP_A
    // ---- P11: ch0 (J7/SFP A) TX MAC — 第二个 mac_tx_10g ----
    mac_tx_10g u_mac_tx_ch0 (
        .clk            (tx_fe_clk_0),
        .rst_n          (tx_mac_rst_n_0),
        .s_axis_tdata   (m_tx1_tdata),
        .s_axis_tkeep   (m_tx1_tkeep),
        .s_axis_tvalid  (m_tx1_tvalid),
        .s_axis_tready  (m_tx1_tready),
        .s_axis_tlast   (m_tx1_tlast),
        .xgmii_txd      (tx_mii_d_0),
        .xgmii_txc      (tx_mii_c_0),
        .stat_frames    (ch0_tx_mac_frames),
        .stat_abort     (ch0_tx_mac_abort),
        .stat_flush_words  (),
        .stat_flush_done   (),
        .stat_tx_words     (),
        .stat_tx_ctrl_char (),
        .stat_tx_short     (),
        .stat_tx_idle      (),
        .dbg_tx_last_clen  (),
        .dbg_tx_state      ()
    );
`endif
`else
    mac_tx_64 u_mac_tx (
        .clk            (gmii_clk),
        .rst_n          (reset_n),
        .s_axis_tdata   (m_tx_tdata),
        .s_axis_tkeep   (m_tx_tkeep),
        .s_axis_tvalid  (m_tx_tvalid),
        .s_axis_tready  (m_tx_tready),
        .s_axis_tlast   (m_tx_tlast),
        .gmii_txd       (e_txd),
        .gmii_tx_en     (e_txen),
        .gmii_tx_er     (e_txer),
        .stat_frames    (mac_tx_frames),     // P6e: 原悬空 ⇒ 接出 (快照 W20); 默认构建无负载
        .stat_abort     (tx_stat_abort)
    );
`endif  // P7B_10G

`ifndef P7B_10G
    // ---- 默认构建: P7b 新增观测线的**常量占位** ------------------------------
    // 1G 的 mac_rx_64 / mac_tx_64 没有这些输出 (XGMII 层证据、F-2 冲刷计数、
    // 线上长度判别器)。给它们常量而不是让快照段悬空 —— 悬空会让 snap_cdc 的
    // `din_b` 采到 X, 并且会让 `axi_regs` 读回 X (假 PASS/假 FAIL 都难判)。
    // ⚠️ 常量满足快照束的前提 ("din_b 只在 clk_b 沿变化"), 不引入组合量。
    //   ⇒ 默认构建的快照字 W36.. 读回来恒 0, 这是**预期的**(不是缺陷)。
    assign mac_rx_10g_last_len  = 16'd0;
    assign mrx_stat_rx_words    = 32'd0;
    assign mrx_stat_rx_pay_bytes= 32'd0;
    assign mrx_stat_rx_er_words = 32'd0;
    assign mrx_stat_rx_bad_words= 32'd0;
    assign mrx_stat_rx_frag     = 32'd0;
    assign mrx_stat_rx_no_s     = 32'd0;
    assign mrx_stat_rx_q        = 32'd0;
    assign mrx_stat_rx_short    = 32'd0;
    assign mrx_stat_rx_long     = 32'd0;
    assign mrx_dbg_last_tlane   = 4'd0;
    assign mrx_dbg_state        = 2'd0;
    assign mtx_stat_flush_words = 32'd0;
    assign mtx_stat_flush_done  = 32'd0;
    assign mtx_stat_tx_words    = 32'd0;
    assign mtx_stat_tx_ctrl_char= 32'd0;
    assign mtx_stat_tx_short    = 32'd0;
    assign mtx_stat_tx_idle     = 32'd0;   // P7B-A7-LINE: 1G 前端无此计数器 (W65 恒 0)
    assign mtx_dbg_last_clen    = 16'd0;
    assign mtx_dbg_state        = 2'd0;
`endif

    // --- LED 观测 (P4b-7-P6 冻结态探针) ---
    // 板载 LED active-high: 引脚高电平点亮 (k701 demo "1 on, 0 off"; 板上实测
    // 零错误计数 LED 恒灭亦证实 — active-low 则应为恒亮)。故直连不反相:
    // 点亮 = 探针信号为 1。

    // ---- P4b-7-P6 blink readout: event latch + blink encoder (gmii_clk) ----
    // The old watchdog (0.54s of sready=0) also latched at normal test end,
    // so its 4 simultaneous LEDs gave an ambiguous eye read that could not
    // distinguish a true freeze. New trigger is deterministic to the freeze
    // itself: the first RTO rewind (svc_rewind -> tx_stat_retx nonzero,
    // ~100ms into the freeze). A run that never freezes never rewinds ->
    // no latch -> led_d0 keeps showing the live wnd_open probe. Latch value
    // = win-port probes sampled on that same cycle:
    //   latch_val = {wnd_open, 1'b0, (wnd_eff==0), (inflight>=wnd_eff)}
    //   (bit2 was win_hi_eq in P6 — removed with the 64K-boundary fix)
    // Readout (post-latch): led_d1 solid ON = data ready; led_d0 blinks
    // (latch_val+1) times (0.25s on + 0.25s off each), then a 2.0s pause,
    // then repeats. N blinks in a burst = binary value above (N=value+1).
    // led_d2/led_d3 stay live for the whole test.

    // ---- 1) one-shot event latch on the first RTO rewind ----
    // P6 UART: 同拍快照 TCB conn0 全字段 + win 16 位值 (冻结态全精度读出源)
    reg        latched;
    reg [3:0]  latch_val;
    reg [31:0] snap_nxt, snap_una;
    reg [15:0] snap_wnd;
    reg [3:0]  snap_wscale, snap_st;
    reg [15:0] snap_inf, snap_eff;
    always @(posedge dp_clk or negedge dp_rst_n) begin
        if (!dp_rst_n) begin
            latched     <= 1'b0;
            latch_val   <= 4'd0;
            snap_nxt    <= 32'd0; snap_una <= 32'd0; snap_wnd <= 16'd0;
            snap_wscale <= 4'd0;  snap_st   <= 4'd0;
            snap_inf    <= 16'd0; snap_eff  <= 16'd0;
        end else if (!latched && (tx_stat_retx != 32'd0)) begin
            latched   <= 1'b1;               // freeze's first RTO rewind
            latch_val <= {tx_dbg_wnd_open, 1'b0,        // bit2: was win_hi_eq
                          (win_wnd_eff == 16'd0),
                          (win_inflight >= win_wnd_eff)};
            snap_nxt    <= dbg_snd_nxt0;
            snap_una    <= dbg_snd_una0;
            snap_wnd    <= dbg_snd_wnd0;
            snap_wscale <= dbg_wscale0;
            snap_st     <= dbg_state0;
            snap_inf    <= win_inflight;
            snap_eff    <= win_wnd_eff;
        end
    end

    // ---- 2) boot self-test: 3 quick blinks on ALL 4 LEDs after reset ----
    // 0.2s on + 0.2s off per blink x 3 = ~1.2s, active regardless of latch
    // (boot counter overrides the LED mux). If the blinks are not visible
    // the LED polarity is inverted -- report, do not invert.
    // ⚠️ P6b: boot/blink/LED/latch/UART 全部搬进 156.25MHz 数据面域 ⇒ 拍数 ×1.25。
    //    只有 P6b 构建 (PCIE_OBS) 用新值; 默认构建保持旧值 (逐位不变契约)。
    //    ⚠️ 39,062,500 > 2^25 (33,554,432) ⇒ **位宽必须加宽到 26 位**, 否则静默截断
    //    (agent_docs/P6B_SPEC §5.1 点名的那一条)。
`ifdef DP_156MHZ
    localparam [25:0] BOOT_HALF = 26'd31_250_000;   // 0.2s at 156.25MHz
`else
    localparam [25:0] BOOT_HALF = 26'd25_000_000;   // 0.2s at 125MHz
`endif
    reg [25:0] boot_cnt;   // P6b: 25 -> 26 位 (BOOT_HALF 新值 31,250,000 仍 < 2^25; 见下面 BLK_HALF)
    reg        boot_ph;                            // 0 = on half of the blink
    reg [2:0]  boot_h;                             // half index 0..5 (3 blinks)
    wire       boot_act = (boot_h < 3'd6);
    always @(posedge dp_clk or negedge dp_rst_n) begin
        if (!dp_rst_n) begin
            boot_cnt <= 26'd0;
            boot_ph  <= 1'b0;
            boot_h   <= 3'd0;
        end else if (boot_act) begin
            if (boot_cnt == (BOOT_HALF - 26'd1)) begin
                boot_cnt <= 26'd0;
                boot_ph  <= ~boot_ph;
                boot_h   <= boot_h + 3'd1;
            end else begin
                boot_cnt <= boot_cnt + 26'd1;
            end
        end
    end
    wire boot_on = boot_act && !boot_ph;

    // ---- 3) blink encoder (runs only after latch) ----
    // Half period = 0.25s = 31,250,000 cyc (0x1DCD650, fits 25 bits, exact
    // compare wrap); blk_ph toggles each half. blk_idx = blink slot index;
    // one slot = 0.5s (0.25s on + 0.25s off) for a blink, or one 0.5s pause
    // slot. Blink slots 0..latch_val (N = latch_val+1 blinks, 1..16), pause
    // slots N..N+3 (2.0s total), then blk_idx wraps to 0 and the burst
    // repeats forever. Pause is 4 slots so the blink bursts are countable.
`ifdef DP_156MHZ
    localparam [25:0] BLK_HALF = 26'd39_062_500;    // 0.25s at 156.25MHz (需 26 位!)
`else
    localparam [25:0] BLK_HALF = 26'd31_250_000;    // 0.25s at 125MHz
`endif
    reg [25:0] blk_cnt;    // P6b: 25 -> 26 位 (BLK_HALF 新值 39,062,500 > 2^25)
    reg        blk_ph;                              // 0 = on half
    reg [4:0]  blk_idx;                             // 0..latch_val+4
    wire [4:0] n_blk  = {1'b0, latch_val} + 5'd1;   // blink slots (1..16)
    always @(posedge dp_clk or negedge dp_rst_n) begin
        if (!dp_rst_n) begin
            blk_cnt <= 26'd0;
            blk_ph  <= 1'b0;
            blk_idx <= 5'd0;
        end else if (latched) begin
            if (blk_cnt == (BLK_HALF - 26'd1)) begin
                blk_cnt <= 26'd0;
                blk_ph  <= ~blk_ph;
                if (blk_ph) begin                   // off half done: next slot
                    if (blk_idx == (n_blk + 5'd3)) blk_idx <= 5'd0;
                    else                            blk_idx <= blk_idx + 5'd1;
                end
            end else begin
                blk_cnt <= blk_cnt + 26'd1;
            end
        end
    end
    wire blk_on = latched && !blk_ph && (blk_idx < n_blk);

    // ---- LED mux: boot self-test > blink/latch readout > live probes ----
    // P5 APP_MODE: LED = app 演示指示灯 (app_pattern.led:
    //   d0 = CONN_UP 曾见 / d1 = 收发活动 / d2 = 失配粘滞 / d3 = 传输完成)
    // P5e-T3: TCP app 与 UDP app **共用**这 4 个灯 (两条演示通路同性质):
    //   d0 = TCP 曾建连 | UDP 曾学到 peer;  d1 = 任一方向有活动;
    //   d2 = 任一方向有失配 (粘滞);        d3 = 传输完成 / UDP 会话在跑
`ifdef APP_MODE
    assign led_d0 = boot_act ? boot_on : (app_led[0] | udpapp_led[0]);
    assign led_d1 = boot_act ? boot_on : (app_led[1] | udpapp_led[1]);
    assign led_d2 = boot_act ? boot_on : (app_led[2] | udpapp_led[2]);
    assign led_d3 = boot_act ? boot_on : (app_led[3] | udpapp_led[3]);
`else
    assign led_d0 = boot_act ? boot_on
                            : (latched ? blk_on : tx_dbg_wnd_open);
    assign led_d1 = boot_act ? boot_on : latched;        // solid ON = latched
    assign led_d2 = boot_act ? boot_on : tx_dbg_sready;  // live, watch in test
    assign led_d3 = boot_act ? boot_on : eco_dbg_fifo_full;
`endif

    // ---- 4) P6 UART 全精度读出 (uart_dbg.v): 锁存后立即发首行, 之后 ~5s
    //        重复一行 148 字符 ASCII (9600-8N1, 154ms/行), 见头注释格式 ----
    // 输入 = 锁存拍快照 (snap_*/latch_val) + 实时 FSM/指针 (每行首重采:
    // TXST/RXST/ACC/EMV/EST/FFE/WPT/RPT/PF/TV/PV/SV/PLEN); 与 LED blink 互不
    // 干扰 (同 gmii_clk 域, 快照读自 tcb 组合 conn0 口, 零行为耦合)
    // diag18: run 加 boot 触发 — boot 自检结束 (boot_h==6, ~1.2s) 即开始发
    // 行, 周期重复不再依赖回卷锁存; 冻结锁存后快照字段自然生效, TR/TL/RXT
    // 段仍由各自 frozen 门控。HLS 死/活一望便知 (SC/SF/SV/HR 字段)。
    wire        uart_run = latched || (boot_h == 3'd6);
    // P5: 顶层只有一根 UART TX — APP_MODE 下前 2^29 拍 (= 4.295s @125MHz) 给
    // P4 诊断行 (boot/早诊断), 之后常切到 app 状态行 (168 字符/2s); 默认模式
    // 直连 P4 行 (逐位不变)。**切换点必然截出半行** (两行字符不可能对齐),
    // PC 侧解析按 LF 或行首前缀 "P5A1 " 重对齐, 丢弃首个不完整行。
    wire        p4_uart_txd;
`ifdef APP_MODE
    // ⚠️ P6b: 切换点从"2^29 拍"改成"**同一墙钟**的拍数" ⇒ 671,088,640 = 2^29 + 2^27
    //    **不是 2 的幂** ⇒ 判据必须从"单个位测试 (!uart_sel[29])"改成**幅值比较**。
    //    `reg [29:0]` 的位宽够 (2^30 = 1.07e9 > 6.71e8) ⇒ 不需要加宽 (agent_docs/P6B_SPEC §5.1)。
    //    默认构建保持旧的位测试写法 (逐位不变契约)。
`ifdef DP_156MHZ
    localparam [29:0] UART_SW = 30'd671_088_640;   // 4.295s @156.25MHz (= 旧 2^29 @125MHz)
`else
    localparam [29:0] UART_SW = 30'h2000_0000;     // 2^29 (位测试等价; 4.295s @125MHz)
`endif
    reg [29:0]  uart_sel;
    always @(posedge dp_clk or negedge dp_rst_n) begin
        if (!dp_rst_n)                 uart_sel <= 30'd0;
        else if (uart_sel < UART_SW)   uart_sel <= uart_sel + 30'd1;
    end
    assign uart_txd = (uart_sel >= UART_SW) ? app_uart_txd : p4_uart_txd;
`else
    assign uart_txd = p4_uart_txd;
`endif
    dbg_line_tx u_dbg_line (
        .clk            (dp_clk),
        .rst_n          (dp_rst_n),
        .run            (uart_run),
        .snd_nxt        (snap_nxt),
        .snd_una        (snap_una),
        .snd_wnd        (snap_wnd),
        .wscale         (snap_wscale),
        .tcb_state      (snap_st),
        .latch_val      (latch_val),
        .win_inflight   (snap_inf),
        .win_wnd_eff    (snap_eff),
        .tx_state       (tx_dbg_state),
        .rx_state       (rx_dbg_state),
        .rx_accept      (rx_dbg_accept),
        .rx_emitv       (rx_dbg_emitv),
        .echo_state     (eco_dbg_state),
        .fifo_full      (eco_dbg_fifo_full),
        .fifo_empty     (eco_dbg_fifo_empty),
        .fifo_wptr      (eco_dbg_fifo_wptr[12:0]),  // P4c: 13 位 (直连低 13 位)
        .fifo_rptr      (eco_dbg_fifo_rptr[12:0]),  // P4c: 13 位 (直连低 13 位)
        .tx_pay_full    (tx_dbg_pay_full),
        .tx_saxis_tv    (tx_dbg_saxis_tvalid),
        .pipe_mv        (pipe_mv),
        .pipe_sv        (pipe_sv),
        .tx_plen_r      (tx_dbg_plen_r),
        .tlast_wr       (eco_dbg_tlast_wr),
        .tlast_fwd      (eco_dbg_tlast_fwd),
        .tlast_in       (tx_dbg_tlast_in),
        .pay_wptr       (tx_dbg_pay_wptr),
        .pay_rptr       (tx_dbg_pay_rptr),
        .pay_full2      (tx_dbg_pay_full2),
        .pay_empty      (tx_dbg_pay_empty),
        .tx_plen        (tx_dbg_plen),
        // P4b-7-P6 追加: RX 帧判读 (plen_l/pcount/w2 total_len) + 丢弃·通过计数
        .rx_plen_l      (rx_dbg_plen_l),
        .rx_pcount      (rx_dbg_pcount),
        .rx_w2_tlen     (rx_dbg_w2_tlen),
        .rx_drop_seq    (rx_dbg_drop_seq),
        .rx_drop_crc    (rx_dbg_drop_crc),
        .rx_drop_nonmatch (rx_dbg_drop_nonmatch),
        .rx_drop_ipcsum (rx_dbg_drop_ipcsum),
        .rx_drop_trunc  (rx_dbg_drop_trunc),
        .rx_pass        (rx_dbg_pass),
        // P4b-7-P6 三站词计数 (行尾 MW/CW/RW/WC): mac 出词 / classify 进出 /
        // tcp_rx 进词 + 头字计数器 (MW 与 CW 对账裁决丢词站)
        .mac_words_out  (mac_dbg_words_out),
        .cls_words_in   (cls_dbg_words_in),
        .cls_words_out  (cls_dbg_words_out),
        .rx_words_in    (rx_dbg_words_in),
        .rx_wcnt        (rx_dbg_wcnt),
        // P4b-7-P6 TRACE: 64x24b 环 + 冻结停写址 + 冻结锁存 (首次 RTO 回卷)
        .trace_ring     (trace_mem),
        .trace_wptr     (trace_waddr),
        .tr_run         (trace_frozen),
        // P4b-7-P6 TL: echo frame_fifo 边存读址/读出 (tlast 位图转储, 仅 run 时发)
        .dbg_rd_addr    (eco_dbg_fifo_tladdr[12:0]),   // uart_dbg 侧 13 位 (debug)
        .dbg_rd_side    (eco_dbg_fifo_tlside),
        // P4b-7-P6 RX-TRACE: RX 侧 64x24b 环 (TL 行之后 4 行 RXT= 转储;
        // 触发 = fend 拍 pcount 落后 plen_l 超 4 字节, sticky 一次性锁存)
        .rxt_ring       (rx_trace_mem),
        .rxt_wptr       (rx_trace_waddr),
        .rxt_run        (rx_trace_frozen),
        // P4b-7-P6-P6b 线上帧长 (WL 字段): 异常触发拍锁存的线上帧字节数
        // (phy1_rxc 域计数 → gmii_clk 2 级同步 → 触发拍锁存)
        .rx_wire_last   (wl_last_lat),
        // diag18 慢路径/HLS 存活字段 (每行行首重采):
        //   SC = slow_rx_adp 提交给 HLS 的帧数 (RX→HLS 交付证明; ARP/ICMP/SYN
        //        每帧 +1 — 静止应为 0, 有流量时随帧递增)
        //   SD = slow_rx_adp 丢弃帧数 (坏 FCS/rx_er/fifo 满)
        //   SF = slow_tx_adp 发出帧数 (HLS 自发行文/应答 — 静止应 ~5s +1,
        //        恒 0 = HLS TX 链死)
        //   SP = slow_tx_adp purge 数
        //   SV = slow_rx_adp starv 看门狗累计 (HLS 有数据不读的拍数; 每 ~16.8ms
        //        回到 0 = 看门狗循环复位 HLS; 恒 0 = 无饥饿)
        //   HR = hls_rst_n 实时 (0 = HLS 正在复位)
        .srx_commit     (srx_stat_commit),
        .srx_drop       (srx_stat_drop),
        .stx_frames     (stx_stat_frames),
        .stx_purge      (stx_stat_purge),
        .starv          (srx_dbg_starv),
        .hls_rst        (hls_rst_n),
        .txd            (p4_uart_txd)
    );

    // 旧观测 (P4a, 已换线保留对照):
    // assign led_d0 = rx_stat_frames[0];     // RX 帧活动
    // assign led_d1 = rx_stat_pass[0];       // TCP 匹配且 FCS 好
    // assign led_d2 = srx_stat_commit[0];    // 提交给 HLS 的慢帧 (ARP/ICMP 活动)
    // assign led_d3 = stx_stat_frames[0];    // HLS 发出帧 (应答/自发行文)

`ifdef PCIE_OBS
    //=========================================================================
    // P6e: PCIe/XDMA 观测通道 + 数据面快照 (板级可读的"寄存器窗口")
    //-------------------------------------------------------------------------
    // 为什么需要它: 这块 KU5P 板上**没有 UART** (见 XCKU5PMini/CLAUDE.md), 传统 printf 式
    //   调试在这块板上不存在。PCIe 是唯一的高带宽观测通道: 主机 `reg_rw /dev/xdma0_user`
    //   直接读寄存器 ⇒ 不用 ILA、不用 JTAG 交互、可脚本化判定。
    //
    // 结构 (自下而上):
    //   23 路数据面计数 → ⑥snap_cdc (gmii_clk → axi_aclk 相干快照, 一次性锁存整束)
    //   → ⑤axi_regs (我们的 AXI4-Lite 寄存器块) → ④xdma_0 (user BAR) → 金手指 → 主机
    //
    // ⚠️ 跨时钟域是这里唯一的技术难点: 数据面在 PHY 回送的 gmii_clk(125MHz), 寄存器块在
    //   XDMA 的 axi_aclk(250MHz)。多比特计数**不能**用两级同步器直接跨 (各比特到达时刻不同
    //   ⇒ 读出来的是"位混"的假值, 而且看起来像数据面疯了) ⇒ 走 snap_cdc 的 toggle 握手,
    //   由它保证"整束来自同一个 gmii 沿"。
    // ⚠️ 快照**只在主机写 SNAP_CTRL 时更新**, 不自动刷新 —— 理由是主机读 N 个字要走 N 笔
    //   独立 PCIe 事务, 自动刷新会让读出来的字跨越两代快照 (寄存器文件这一层撕裂,
    //   CDC 再相干也救不了)。详见 _proj_pcie/rtl/axi_regs.v 头注释。
    // ⚠️ 复位复用 reset_n (板上就是 PCIe 槽的 PERST#, J9) —— 与厂商 BD 的接法一致。
    //=========================================================================

    // ---- 0. 线网声明先行 (xvlog 先声明后用; 也防隐式 1 位线 —— 工程坑 24) ----
    // ⚠️ 快照字数 = **单一来源**: snap_src 拼接项数 / snap_cdc.NW / snap_dout 与 snap_src 的位宽
    //    / axi_regs.SNAP_NW 全从这里推导。手写 256 的教训: 扩到 16 字时源头与回程**两条线**都
    //    会被静默截断成"上 256 位悬空 ⇒ 读回 X", 而 **xvlog 的位宽检查不覆盖端口连接**
    //    (lint 全绿) ⇒ 这种错只有例化真 wrapper 的全链门能抓 (判据 6 的 W8-W15 读回 zzzz 就是它)。
    // ⚠️ **扩窗要五处同改** (24 字版起定为五处 —— "三处/四处"的旧说法漏了 ③⑤):
    //    ① 本 localparam ② snap_src 拼接项数 ③ `axi_regs` 里 `snap_base` 的**位宽**
    //    (装不下 ⇒ 高位静默截断 ⇒ 高地址字回绕读低地址字; 24 字版已加宽到 [9:0])
    //    ④ `axi_regs.SNAP_NW` (同一参数) ⑤ **验收/采样脚本里"未实现地址"的取值** (0x60→0x84)。
    //    ⑤ 绝不能挑 ≥0x100: `ar_word = araddr[7:2]` 6 位 ⇒ 地址每 256 字节回绕。
    // 字宽 24 (2026-09-29 从 16 扩上来): 动机 = 钉死"慢路径失聪"现象的机理。
    // 字宽 32 (P6b, 2026-09-29): 数据面搬 156.25MHz ⇒ **快照被拆成两个域的两束**, 每束各挂
    //    一个 snap_cdc, 由链式序列器 rtl/snap_seq.v 定序 (**FE 先 → DP 后**)。新增 8 个字
    //    W24-W31 全是"跨域完整性锚点"与"新时钟域的正证据" (见下面 §7.1 注释)。
    // ⚠️ 扩窗的处数从"五处"变成**七处** (agent_docs/P6B_SPEC §7.4): 多出来的两处是
    //    ⑥ 三个门自己的参数 (tb_axi_regs / tb_snap_cdc / tb_p6e_pcie_*) 
    //    (P7B-BIZ 另加两处**本工程特有的**守卫: ⑧ `_proj_10g/notes/p7b_biz_win/check_window.py`
    //      静态核装配项数/槽号/旧字不移位 ⑨ `tb_biz_win.v` 逐字读回 — 见 P7B_BIZ_WINDOW.md)
    //    ⑦ **两束的索引表** (rtl/snap_seq.v 的 fe_idx_of/dp_idx_of —— 它们必须与下面
    //       fe_src/dp_src 的**拼接项数与顺序**逐项一致; 错一处只会读出"另一个字的正确值")。
    //    ⇒ 唯一能抓 ⑥⑦ 的手段是**逐字读回 32 个字**(全链门)，lint 全程沉默。
    // 字宽 51 (P7b, 2026-09-29): 36 → 51 (**硬上限 56**, 见下面的预算)。
    //   动机 = P7b 前端的观测面: 官方 PCS 的 stat_* + 新 MAC 的 XGMII 层证据 +
    //   两个点名补上的缺口 (`mac_tx_*.stat_flush_*`、`fifo_async.ovf_cnt`) +
    //   `rx_classify` v2 的 4 个新 dbg。
    //   ⚠️ **预算怎么算的** (先算再改, 不许"试试看"):
    //     硬上限来自读侧地址译码 `ar_word = araddr[7:2]` (6 位 ⇒ 字 0..63) 而快照从
    //     word 8 起 ⇒ **最多 56 字** (64 - 8)。51 ≤ 56 ✓ 余 5 字。
    //     同一处还有 **`snap_base` 的位宽** (见 `_proj_pcie/rtl/axi_regs.v`):
    //     `{snap_idx,5'b0}` 最大 = (51-1)<<5 = 1600 ⇒ **必须 ≥ 12 位** (旧 11 位会
    //     **静默回绕**: 高地址字读回低地址字的值 = 假 PASS)。本轮的 36→51 一并改了。
    //     ⚠️ **P7B-BIZ 订正**: 本轮把 `ar_word/w_word/r_word` 加宽到 **7 位** (见下), 所以
    //     `snap_idx = r_word[6:0] - 8` 最大 56 ⇒ 7 位 ✓。
    // 字宽 61 (P7B-BIZ, 2026-09-30): 51 → 61 (**W51..W60**, 10 个新字)。
    //   ⚠️ W57/W58 = **追加 B** (重传**会话**的定性观测量, 不是计数是状态);
    //   ⚠️ W59/W60 = **追加 C** (slow_tx_adp / slow_rx_adp 的 `stat_fifo_ovf`,
    //      两个同族"本拍空间门"缺陷修好后的**板级守卫**), 源都已是模块输出端口。
    //   ⭐ **本轮的硬上限从 56 抬到 119 —— 靠的是把读侧地址译码加宽 1 位** (见下),
    //      这是**被逼出来的一步**, 不是顺手改的: 6 个新字 = 57 字 > 旧的 56 字上限,
    //      而"砍到 55 字"会砍掉本轮点名的判据 (tx_bytes/rx_bytes/mismatch = R3 的判决量;
    //      retx = F5b; tx_ovf = 那一类静默丢字的唯一见证者)。
    //   ⚠️⚠️ **为什么不能"不加宽、直接填满 56"** (旧版这里写的理由, 保留作账):
    //     读侧 SLVERR 负对照 (`rd <未实现> == 0xffffffff`, 闸 4 的 B5/G4) 需要**至少
    //     一个空 word**。旧译码 `ar_word = araddr[7:2]` 只有 6 位 ⇒ 字 0..63:
    //       · 56 字 ⇒ `SNAP_LAST_IDX = 63` = 满量程 ⇒ **再也读不出 SLVERR** ⇒ 判据静默无牙;
    //       · "下一个空地址" `0x20+4*56 = 0x100` **又回绕别名**到 word 0 = MAGIC ⇒ 假 FAIL。
    //     ⇒ **加宽译码** (ar_word/w_word/r_word 6 → **7** 位, 见 `_proj_pcie/rtl/axi_regs.v`)
    //       是唯一同时满足"6 个新字"与"负对照必须有牙"的改法, 且**对 < 0x100 的全部
    //       既有地址逐位等价** (0x00..0xFC 仍映射到字 0..63), 顺带修掉一个既存隐患
    //       (旧译码下写 `0x108` 会别名到 SCRATCH!)。新的界 = **119 字**
    //       (字 8..126, 空 word 127 = 0x1FC 当负对照地址)。
    //   ⚠️ **预算复算** (P7B-WU 轮的 **63**; BIZ 轮是 61 ⇒ 未实现 0x114): 63 ≤ 119 ✓;
    //     未实现地址 = 0x20+4*63 = **0x11C** ✓ (字 71, 真正未实现);
    //     `{snap_idx,5'b0}` 最大 = (63-1)<<5 = 1984 < 4096 ✓
    //     (`axi_regs` 的 `snap_base` 仍是 [11:0], **不需要**动那一行);
    //     `snap_idx = r_word[6:0]-8` 最大 62 ⇒ 7 位 ✓ (译码 7 位, 回绕红线仍是 ≥0x200)。
    //   动机 = 真实业务(TCP 演示 app)的板侧 oracle: `app_pattern` 的载荷校验计数
    //   (**R3 / Gap#3 `F1-E4b`**: TCP RX 载荷逐字节) + `tx_stat_retx` (**`F5b`**) +
    //   `app_udp_pattern.stat_tx_ovf` (**"每帧静默丢 1 整字"那一类缺陷的唯一见证者**)。
    //   ⭐ **P7B-WU (2026-10-07): 61 → 63 字** (W61/W62) —— 把 wu 修复的**机理**从
    //      推断升为观测 (原件 _proj_10g/notes/P7B_WU_LOOP_RECON.md §5 的 11 处清单):
    //        W61 = `app_ctrl.stat_wu`     (窗口重开通告 ACK 的**实际发出数**, 寄存器 0x96
    //                                      的同一根线 —— 此前唯一消费者是板载 UART, 读不到)
    //        W62 = `app_ctrl.rx_occ_bytes`(app RX 占用 17 位; 就是 wu 判据的**输入之一**)
    //      ⇒ 一次读数即可判: "板真的主动通告了窗口重开没有" (修复前是 0 的机理推断)。
    //      ⚠️ 口径 (接线前登记, 见 `P7B_WU_REVIEW.md` §2-P2): `stat_wu` = "wu 条目确实
    //        入了 ackq" 的次数 (**不是**"已上线"); 且在 P2 修复前它会混入**空转连接**的
    //        共享占用噪声 ⇒ 拿它当判据前必须先读那一条 (本构建**已含** P2 修复)。
    // ⭐ P7B 构建 E (2026-10-10): 66 → **67** (W66 = `tcp_tx_frame.stat_winstall`, 帧器侧
    //   的**窗口门**停顿计数器)。动机 = 构建 D 的三跑已经用 W64/W65 把"帽子是帧器不收字"
    //   钉住, 但 W64 的语义边界是"它在帧器**内部等窗口**时同样会涨" ⇒ 没有帧器侧计数器,
    //   "帧器在等窗"与"帧器在忙别的门"**分不开**。本字就是补那一格 (语义 = 本文件下方
    //   `biz_w66` 的接线段 + `rtl/tcp_tx_frame.v` 的 stat_winstall_ev 权威注释)。
    //   预算复算: 67 ≤ 119 (7 位译码上限) ✓; 未实现地址 = 0x20+4*67 = **0x12C** (word 75,
    //   真正未实现); `{snap_idx,5'b0}` 最大 = (67-1)<<5 = 2112 < 4096 ⇒ `axi_regs.snap_base`
    //   仍是 [11:0] (**不动**); `snap_idx = r_word[6:0]-8` 最大 66 ⇒ 7 位 ✓ (回绕红线 ≥0x200)。
    //   ⚠️ 本字进的是 **p7bdp 束** (SNAP_P7BDP_NW 26 → 27): `tcp_tx_frame` 与
    //   `app_pattern` 同在 `dp_clk` 域 ⇒ 与 W51..W64 同束同域 (snap_cdc 的前提
    //   "b 域寄存器输出" 满足: `stat_winstall` 是 tcp_tx_frame 里的寄存器)。
    // ⭐ P7B 构建 F (2026-10-10): 67 → **70** (三个**纯观测**仪器同批: W67 = 帧器侧窗口门的
    //   **板帽侧**那一份 / W68 = `tcp_rx` 的**推进 ACK 事件数** (L 的分母) / W69 = 等窗拍的
    //   **操作点锁存**)。动机/语义逐字 = `_proj_10g/notes/P7B_L_INSTRUMENT_DESIGN.md` §2
    //   (派单 = 「把 L 拆开」: 现状 `L = (W/1518)(P−193)` 全靠换算 ⇒ 本批把它变成
    //   **两个板内计数器之比** `L = ΔW66/ΔW68`)。
    //   预算复算: 70 ≤ 119 (7 位译码上限) ✓; 未实现地址 = 0x20+4*70 = **0x138** (word 78,
    //   真正未实现); `{snap_idx,5'b0}` 最大 = (70-1)<<5 = 2208 < 4096 ⇒ `axi_regs.snap_base`
    //   仍是 [11:0] (**不动**); `snap_idx = r_word[6:0]-8` 最大 69 ⇒ 7 位 ✓ (回绕红线 ≥0x200)。
    //   ⚠️ 三个新字**全部进 p7bdp 束** (SNAP_P7BDP_NW 27 → 30): W67/W69 的源在
    //   `tcp_tx_frame`、W68 的源在 `tcp_rx` —— **都在 `dp_clk` 域**, 且都是**寄存器输出**
    //   (`stat_winstall_cap` / `o_win_at_winstall` / `stat_ack_adv` 都是 reg)
    //   ⇒ 满足 snap_cdc 的前提 ("b 域寄存器输出, 只在 clk_b 沿变化")。
    // ⭐ M1 (2026-10-11): 70 → **71** —— **W70 = `app_rx_mirror.drop_bytes`** (载荷镜像被拒收的
    //   字节数; 源 = 镜像模块的 dp 域寄存器输出 ⇒ 进 **p7bdp 束** (SNAP_P7BDP_NW 30 → 31, 槽 30))。
    //   预算复算: 71 ≤ 119 (7 位译码上限) ✓; W70 落在 **0x138** (= 0x20+4*70, 旧"未实现地址",
    //   现在是真字); `{snap_idx,5'b0}` 最大 = (71-1)<<5 = 2240 < 4096 ⇒ `axi_regs.snap_base`
    //   仍是 [11:0] (**不动**); `snap_idx = r_word[6:0]-8` 最大 70 ⇒ 7 位 ✓ (回绕红线仍 ≥0x200)。
    //   ⚠️ **未实现地址 = 0x14C** (word 83) —— MIR_STATUS/MIR_DATA/MIR_CTRL/MIR_DMA_CNT
    //   四个字 (0x13C/0x140/0x144/0x148) 插在快照末尾与它之间 (见 axi_regs.v 头注释 §M1)。
    //   ⭐ M1 期 B (2026-10-11): 字数不变 (71), 只多了第四个 MIR 字 (MIR_DMA_CNT @0x148)
    //   ⇒ 未实现地址 `0x148 → 0x14C` (三处地址常量同改: check_window.py / tb_biz_win.v /
    //   tb_p6e_pcie_wrapper.v; 读侧脚本的重生成留给构建轮)。
    //   ⭐ P9 (2026-10-11): 几何**不扩** —— 仍 **71 字 / 0x14C**; `MIR_DMA_CNT` 的**口径**
    //   从"环已写 32 位字数"改为"**从镜像 aux 口取走的 32 位字数**" (`u_mir_axis.dma_words`;
    //   计数点 = `dma_gnt`, 每 grant +2; ⛔ 不是 tvalid&&tready 握手口径 —— D2 订正轮),
    //   地址/单位/名字逐字不变 ⇒ 读侧同步 = **BID-only** (留给构建轮 `0x21→0x22`)。
    //   ⭐ P9 E12 (2026-10-15): 71 → **75** (W71..W74 = `app_pattern` 的换流门 4 个
    //   纯观测计数器; 源 = `u_app` 的 dp 域寄存器输出 ⇒ 进 **p7bdp 束**
    //   (SNAP_P7BDP_NW 31 → 35, 槽 31..34))。
    //   预算复算: 75 ≤ 119 (7 位译码上限) ✓; 快照占 0x20..0x148 (末字 W74 @ 0x148);
    //   MIR 块随 `axi_regs.SNAP_LAST_IDX` 自动下移 ⇒ MIR_STATUS/DATA/CTRL/DMA_CNT =
    //   0x14C/0x150/0x154/0x158, **未实现地址 = 0x15C** (word 87);
    //   `{snap_idx,5'b0}` 最大 = (75-1)<<5 = 2368 < 4096 ⇒ `axi_regs.snap_base`
    //   仍是 [11:0] (**不动**); `snap_idx = r_word[6:0]-8` 最大 74 ⇒ 7 位 ✓ (回绕红线仍 ≥0x200)。
    //   ⚠️ 三处地址常量同改 (本构建轮口径): 本文件注释 / `sim/p6e_pcie/tb_p6e_pcie_wrapper.v`
    //   (已同批改) / `check_window.py` + `tb_biz_win.v` (登记, 属后续轮) —— 读侧链式同步
    //   (`apply_readside_bid1c.py`) 归构建轮。
    // ⭐ p9 orphan fix (2026-10-17): 75 → **76** (W75 = `app_ctrl.stat_orphan`,
    //   孤儿回收提交数; 落 0x14C, 进 p7bdp 束槽 35). MIR 四寄存器由
    //   `axi_regs.SNAP_LAST_IDX = 8 + SNAP_NW - 1` **自动下移** (不要写死):
    //   MIR_STATUS=0x150 / DATA=0x154 / CTRL=0x158 / DMA_CNT=0x15C;
    //   **未实现地址 = 0x160** (word 88).
    //   预算复算: 76 ≤ 119 ✓; {snap_idx,5'b0} 最大 = (76-1)<<5 = 2400 < 4096 ✓;
    //   `snap_idx = r_word[6:0]-8` 最大 67 ⇒ 7 位 ✓ (回绕红线仍 ≥0x200).
    // ⭐ P1 (2026-10-18): 76 → **83** (W76..W82 = ch0 状态/事件/LOS + ch0 RX 四计数).
    //   预算复算: 83 ≤ 119 ✓; W82 @ 0x168; MIR 四字由 `SNAP_LAST_IDX` 自动下移 ⇒
    //   MIR_STATUS/DATA/CTRL/DMA_CNT = 0x16C/0x170/0x174/0x178;
    //   **未实现地址 = 0x17C** (word 95; = 0x20+4*83+16);
    //   {snap_idx,5'b0} 最大 = (83-1)<<5 = 2624 < 4096 ⇒ snap_base [11:0] 不动;
    //   `snap_idx = r_word[6:0]-8` 最大 82 ⇒ 7 位 ✓ (回绕红线仍 ≥0x200).
    // ⭐ P11 P2-甲 (2026-10-18): 83 → **88** (W83..W87 = 双口 TX 帧数/classify 总帧/
    //   ch0 FIFO ovf/ch0 MAC TX). 预算复算: 88 ≤ 119 ✓; W82 @0x168; W83..W87 @0x16C..0x17C;
    //   MIR 四字由 SNAP_LAST_IDX 自动下移 ⇒ MIR_STATUS/DATA/CTRL/DMA_CNT = 0x180/0x184/0x188/0x18C;
    //   **未实现地址 = 0x190** (word 100); {snap_idx,5'b0} 最大 = (88-1)<<5 = 2784 < 4096 ✓;
    //   snap_idx = r_word[6:0]-8 最大 87 ⇒ 7 位 ✓ (回绕红线仍 ≥0x200).
    // ⛔ P11 0x2D backstop-1 (2026-10-18): 88 → **86** —— WNS -0.013 (<0) 触发预登记
    //   backstop 第 1 档「删 W86/W87」(DESIGN_v2r1 §3.4)。保留 W83/W84/W85 ⇒ 快照
    //   W0..W85; MIR 四字自动 = 0x178/0x17C/0x180/0x184; **未实现地址 = 0x188** (word 98);
    //   {snap_idx,5'b0} 最大 = (86-1)<<5 = 2720 < 4096 ✓; snap_idx 最大 85 ⇒ 7 位 ✓.
    //   ⛔ backstop-2 (2026-10-18): 86 → **85** —— 第 1 档构建读数 WNS -0.089 / 726
    //   失败端点 (仍 <0) ⇒ 按同一预登记阶梯删 W85 (classify 总帧数), 只保留 W83/W84。
    //   快照 W0..W84; MIR 四字自动 = 0x174/0x178/0x17C/0x180; **未实现地址 = 0x184**
    //   (word 97); {snap_idx,5'b0} 最大 = (85-1)<<5 = 2688 < 4096 ✓.
`ifdef P11_APP8_CDC
    localparam SNAP_NW_P6E = 98;        // W0..W97 (P11 APP8 CDC; 0x3B 诊断复用 W51..W53; 未实现 = 0x1B8)
`else
    localparam SNAP_NW_P6E = 97;        // 总字数 W0..W96 (未实现地址 = 0x1B4 = word 109; E1a-1)
`endif
    // ⭐ P7B-GAP9-TX (2026-10-10): 63 → **65** (W63/W64 = app_pattern 的两个停滞计数器)。
    //   预算复算: 65 ≤ 119 (7 位译码上限) ✓; 未实现地址 = 0x20+4*65 = **0x124** (word 73, 真正未实现);
    //   `{snap_idx,5'b0}` 最大 = (65-1)<<5 = 2048 < 4096 ⇒ `axi_regs.snap_base` 仍是 [11:0] (**不动**);
    //   `snap_idx = r_word[6:0]-8` 最大 64 ⇒ 7 位 ✓ (回绕红线仍 ≥0x200)。
    // ⭐ P7B-A7 (2026-10-10, 构建 D): 65 → **66** (W65 = `mac_tx_10g.stat_tx_idle`, 新增
    //   的**线占空计数器**)。动机 = `P = ΔW43/ΔW20 ≡ 156.25e6/fps` 是恒等式 (W43 每拍
    //   无条件 +1) ⇒ 板侧此前**没有任何**"线被占用"的直接量; 本字把它补上: 同窗
    //   `ΔW65/ΔW20` = **每帧 S_IDLE 拍数**(帧间 FSM 无事可做的拍), 正是 `P − 帧内占用拍`。
    //   预算复算: 66 ≤ 119 (7 位译码上限) ✓; 未实现地址 = 0x20+4*66 = **0x128** (word 74,
    //   真正未实现); `{snap_idx,5'b0}` 最大 = (66-1)<<5 = 2080 < 4096 ⇒ `snap_base` 仍 [11:0]
    //   (**不动**); `snap_idx = r_word[6:0]-8` 最大 65 ⇒ 7 位 ✓ (回绕红线仍 ≥0x200)。
    //   ⚠️ 本字进的是 **tx 束** (SNAP_TX_NW 4 → 5): 计数器在 `tx_fe_clk` (= PCS
    //   `tx_mii_clk_1`) 域, 与 W41..W44 同域 ⇒ 不能塞进 dp 束 (snap_cdc 的 din_b 前提
    //   是"b 域寄存器输出"; 跨域塞 = 位混)。
    // ⚠️ 这两个是 **snap_seq (链式序列器)** 的两束, **P7b 未改** —— P7b 的 15 个新字走
    //    三条独立的 snap_cdc 束 (见采集段的"三束并行"注释), 所以这里仍是 14/22。
    localparam SNAP_FE_NW  = 14;        // FE 束字数 (b 域 = gmii_clk)
    localparam SNAP_DP_NW  = 22;        // DP 束字数 (b 域 = dp_clk)
    // P7b 三条新束的字数 (与上面同源: 装配段 `snap_dout_all` 的项数必须与之对账)
    localparam SNAP_P7BFE_NW = 3;       // W36..W38 (b 域 = gmii_clk)
`ifdef P11_APP8_CDC
    localparam SNAP_P7BDP_NW = 54;      // 槽 0..53 (P11 APP8 CDC: 槽 53 = W97)
`else
    localparam SNAP_P7BDP_NW = 53;      // P11 E1a-1: 41 → 53 (槽 41..52 = W85..W96)
`endif
                                        // W39/W40, W45..W50 + W51..W60 (BIZ) + W61/W62 (WU)
                                        //   + **W63/W64 (P7B-GAP9-TX 的两个停滞计数器)**
                                        //   + **W66 (构建 E: tcp_tx_frame.stat_winstall)**
                                        //   + **W67/W68/W69 (构建 F: 三个纯观测仪器 —— 板帽侧
                                        //     等窗拍数 / 推进 ACK 事件数 / 等窗拍操作点锁存)**
                                        //   + **W70 (M1: app_rx_mirror.drop_bytes, 槽 30)**
                                        //   + **W71..W74 (P9 E12: app_pattern 的换流门 4 个
                                        //     纯观测计数器, 槽 31..34)** (b 域 = dp_clk)
                                        //   ⚠️ 槽号 ↔ 字号**不连续**是刻意的 (W65 在 tx 束槽 4;
                                        //      槽 2..5 是给 W41..W44 留的**占位**(由 tx 束搬) ⇒ 不驱动真值):
                                        //      新字一律落窗口 MSB 端, 旧字逐项不动。
    localparam SNAP_CH0_NW   = 4;       // P1: W79..W82 (b 域 = rx_clk_out_0; ch0 RX MAC/sink)
    localparam SNAP_TX_NW    = 5;       // W41..W44 (b 域 = tx_mii_clk) + **W65 (P7B-A7-LINE:
                                        //   `mac_tx_10g.stat_tx_idle` 线占空计数)** —— 槽 4
                                        //   = W65 (槽号 ↔ 字号**不连续**是刻意的: 新字一律
                                        //   落在窗口 MSB 端, 旧字逐项不动)
    wire         pcie_clk_gt, pcie_clk;
    wire         pcie_axi_aclk, pcie_axi_aresetn;
    wire         pcie_lnk_up, pcie_msi_enable;
    wire [2:0]   pcie_msi_vec_w;
    wire [0:0]   pcie_irq_ack;
    wire [31:0]  pcie_awaddr, pcie_wdata, pcie_araddr;
    wire [2:0]   pcie_awprot, pcie_arprot;
    wire [3:0]   pcie_wstrb;
    wire         pcie_awvalid, pcie_awready, pcie_wvalid, pcie_wready;
    wire [1:0]   pcie_bresp;
    wire         pcie_bvalid, pcie_bready, pcie_arvalid, pcie_arready;
    wire [31:0]  pcie_rdata;
    wire [1:0]   pcie_rresp;
    wire         pcie_rvalid, pcie_rready;
    wire         snap_req, snap_valid;
    wire         snap_seq_busy;        // snap_seq 自己的 busy
    wire         snap_busy;            // = 五束的 busy 之和 (P7b 扩展)
    // ---- P6b: 两个束 + 链式序列器的握手线 ----
    wire         req_fe, req_dp, busy_fe, busy_dp, valid_fe, valid_dp;
    wire [2:0]   snap_fe_state;        // {fe_busy, fe_seen, fe_done} → SNAP_STATUS[5:3]
    wire [SNAP_FE_NW*32-1:0] fe_dout;
    wire [SNAP_DP_NW*32-1:0] dp_dout;
    // ⚠️ 宽度必须由 SNAP_NW_P6E 推导: 手写常数 (如 256 = 8 字时代 / 512 = 16 字时代) 会让
    //    snap_cdc 的**高位悬空** ⇒ axi_regs 采到的那些字全是 X。这是同一处坑的**另一半**:
    //    源头那侧 (snap_src) 修好只能让"送进 CDC 的数据"对, 回程这条线宽度不对照样白搭
    //    —— 两边都要跟着 NW 走 (扩窗时这两条线是分开改的, 漏一条的症状都像"数据面坏了")。
    // ⚠⚠ 宽度必须是 **snap_seq 自己的** FW+DW (=36), 不是总字数 51:
    //    写成 SNAP_NW_P6E 会让下面 `snap_dout_all` 的拼接**多出 480 位**
    //    ⇒ 新加的 15 个字被**静默截掉** (顶端 15 槽 变成 snap_dout 未驱动的高位 = **z**)。
    //    本轮实测踩到并修正 (DIAG7b 读 r36/r50 = zzzzzzzz, 而三条 seen 全 1)。
    //    同族结论: **拼接项数/位宽错一处都不会被 xvlog 报出来** —— 只有逐字读回的门能抓。
    wire [SNAP_FE_NW*32 + SNAP_DP_NW*32 - 1:0] snap_dout;   // = snap_seq 装配好的 36 字 (同 axi 域)
    wire [31:0]  pcie_hw_status, pcie_scratch, pcie_wr_cnt;

    // ---- P11 APP8 v6: 测试专用 RX 停顿 (0x08 bit2; REVIEW_V5 F5/H-1) ----
    //   只在 APP_MODE ∧ PCIE_OBS ∧ P11_APP8 存在；其余构建 app_rx_stall 恒 0。
    //   pcie_axi_aclk → dp_clk 2FF 同步。停读双门在 eco2 单点施加 (见 app_rx_* 别名)。
`ifdef APP_MODE
`ifdef PCIE_OBS
`ifdef P11_APP8
    reg [1:0] app_rx_stall_sr;
    always @(posedge dp_clk or negedge dp_rst_n) begin
        if (!dp_rst_n) app_rx_stall_sr <= 2'b00;
        else           app_rx_stall_sr <= {app_rx_stall_sr[0], pcie_scratch[2]};
    end
    assign app_rx_stall = app_rx_stall_sr[1];
`else
    assign app_rx_stall = 1'b0;
`endif
`else
    assign app_rx_stall = 1'b0;
`endif
`endif
    wire         pcie_decode_err;
    // (快照字数 localparam 见本段开头的声明区 —— 必须在那里, xvlog 先声明后用)
    wire [SNAP_FE_NW*32-1:0] fe_src;
    wire [SNAP_DP_NW*32-1:0] dp_src;
    reg  [31:0]  gmii_free;
    // ---- W16/W17 要用的两个**新增计数器** (gmii 域寄存器输出 ⇒ 满足 snap_cdc 的 CDC 前提:
    //      din_b 只在 clk_b 沿变化; snap_src 里其余各路也都是寄存器, 这里不能引入组合量) ----
    // srx_hls_bytes: 累加"**HLS 真读走的字节数**" = HLS rx_stream 上 `tvalid && tready` 的**字节拍数**。
    //   口径说明 (为什么按拍计而不是 popcount): `slow_rx_adp` 到 HLS 的接口是 **9 位字节流**
    //   `{TLAST, byte}` (rtl/slow_rx_adp.v 的 hls_rx_tdata/_tvalid/_tready), **一拍恰好一个字节**,
    //   没有 tkeep 可数 ⇒ 接受拍数 ≡ 字节数。它包含每帧 8 字节前导 (0x55×7 + 0xD5), 所以
    //   它与 `srx_stat_commit`(帧数) 的比例 ≈ 帧长+8, 不是纯内容字节 —— 判读时按"涨不涨"看。
    //   ⚠️ 为什么它才是真正的"HLS 读了"证据: `srx_stat_commit` (W6) 在适配器**输入侧**帧尾自增
    //   (只说明排进了给 HLS 的缓冲), `stx_stat_frames` (W7) 在 slow_tx_adp 写自己的 wf FIFO 时
    //   自增 (冻结既可能"没产生"也可能"产生了被回卷")。本计数在**消费侧**, 与 FIFO 的 rd 是
    //   同一个表达式 (`hls_rx_tvalid && hls_rx_tready` 就是 slow_rx_adp 的 o_pop) ⇒ 它停 = HLS 真的不读了。
    //   (核实过: wrapper 里就能看见这个握手, **不需要**给 slow_rx_adp 加端口 —— 那会动数据面。)
    reg  [31:0]  srx_hls_bytes;
    // hr_cnt: `hls_rst_n` 为低的 gmii 拍数 (÷64 = 看门狗复位次数, 每次低电平 64 拍 = 512ns)。
    //   为什么必须用计数而不是把它当一个位塞进快照: 低电平只持续 512ns, 而快照是**采样**
    //   ⇒ 瞬时命中率 ~1%, 当位用几乎永远读不到。累计拍数则单调可见。
    reg  [31:0]  hr_cnt;
    // =====================================================================
    // P6b 新增仪表 (W24..W31) —— 每一条都要能"独立复算", 见 agent_docs/P6B_SPEC §7.1
    // =====================================================================
    // 【W24】dp_free: **数据面域 (156.25MHz) 32 位自由计数器** = "数据面真跑在新时钟上"的
    //   唯一正证据。判据 (可独立复算): 两次快照之间 ΔW24 / 墙钟间隔 = 156.25MHz ±1%
    //   (32 位 @156.25MHz 每 27.49s 绕一圈 ⇒ 判据的窗口必须 < 20s)。
    reg  [31:0]  dp_free;
    // 【W25】mmcm_locked 的两个域同步版 (DP 束里的那一位 + SNAP_STATUS[6] 的镜像)。
    //   为什么要两处: DP 束在"DP 时钟停摆"时读不到 ⇒ 卡住时只剩 SNAP_STATUS[6] 可用
    //   (agent_docs/P6B_SPEC §6.4)。
    reg  [1:0]   mmcm_locked_sr_dp;
    reg  [1:0]   mmcm_locked_sr_axi;
    // 【W26】rxcdc_full_cycles: u_rxcdc.full 高电平**拍数** (FE 域) —— RX 方向"DP 跟不上"
    //   的直接量。独立复算: 与本域 W0(收帧) 同时看 —— W4 随 W0 涨且 W26 单调涨 ⇒ 确认是
    //   新 FIFO 造成的丢帧 (agent_docs/P6B_SPEC §4.2 的症状判据)。零新增域 (full 本来就在 FE)。
    reg  [31:0]  rxcdc_full_cycles;
    // 【W27】rxcdc_occ_max: u_rxcdc 在**写域**看到的历史最大占用(字) = 深度探针。
    //   独立复算: 它必须恒 <= DEPTH=256, 且一次板级跑里"峰值贴 256"就意味着深度真不够。
    reg  [15:0]  rxcdc_occ_max;   // 只用到 9 位, 高 7 位恒 0 (拼成 {16'd0,...} = 32 位)
    // 【W28】txcdc_occ_max: u_txcdc 在**写域 (= dp_clk)** 看到的历史最大占用。
    //   ⚠️ 口径说明 (与 agent_docs/P6B_SPEC §7.1 的字面表述有一处刻意的技术选择): 取 **dbg_occ_w**
    //   (写域) 而不是 dbg_occ_r (读域) —— DBG_OCC_R 属于 **gmii_clk 域**, 直接塞进 DP 束就是
    //   多比特 CDC (snap_cdc 头注释警告的位混)。两个 FIFO 的占用探针一律取"**写者那一侧**":
    //   RX FIFO 的写者是 FE ⇒ W27 在 FE 束; TX FIFO 的写者是 DP ⇒ W28 在 DP 束。
    reg  [15:0]  txcdc_occ_max;   // 同上
    // 【W29】txwire_stall_cycles: DP 侧 `txsrc_tvalid==1 && txsrc_tready==0` 的拍数 ——
    //   区分"DP 在等线"(W29 大而 W18 不涨) vs "DP 在丢帧" (agent_docs/P6B_SPEC §4.3)。
    reg  [31:0]  txwire_stall_cycles;
    // 【W30/W31】RX FIFO **读侧**的帧数 / 字节数 —— 跨域完整性锚点。
    //   独立复算 (逐位等式, agent_docs/P6B_SPEC §7.3 的证明): Σpopc(tkeep) + 4×帧数 ≡ MAC 的 stat_bytes
    //   ⇒ 停机态 (RX FIFO 必空) 下必须 **W0==W30 且 W1==W31 逐位相等**; 跑流量时
    //   `0 <= W0-W30 <= 界` 且不漂移 (有向! 链式触发保证 W30 的采样不早于 W0)。
    reg  [31:0]  rxcdc_out_frames;
    reg  [31:0]  rxcdc_out_bytes;
    // 8 位 popcount (W31 的口径: 一帧的 Σpopc(tkeep) = 内容字节数)
    function [3:0] popc8;
        input [7:0] k;
        integer i;
        begin
            popc8 = 4'd0;
            for (i = 0; i < 8; i = i + 1) popc8 = popc8 + {3'd0, k[i]};
        end
    endfunction

    // ---- 1. 参考钟: 与厂商 BD 逐条同构 (O→sys_clk_gt, ODIV2→sys_clk, 不加 BUFG_GT) ----
    IBUFDS_GTE4 #(
        .REFCLK_EN_TX_PATH (1'b0),
        .REFCLK_HROW_CK_SEL(2'b00),
        .REFCLK_ICNTL_RX   (2'b00)          // ⚠️ 2025.2 的参数名是 ICNTL_RX (不是 TX), 2 位
    ) u_pcie_refclk (
        .O    (pcie_clk_gt),
        .ODIV2(pcie_clk),
        .I    (pcie_sys_clk_p),
        .IB   (pcie_sys_clk_n),
        .CEB  (1'b0)
    );

    // ---- 2. 快照数据源 (gmii_clk 域; 全部是寄存器输出 ⇒ 只在 gmii 沿变化, 满足 CDC 前提) ----
    // 24 个字 (NW=24, 2026-09-29 从 16 扩上来): W0-W15 **逐位保持原义** (已有板级基线读数
    // 依赖它们, 所以新项一律加在拼接的**最高位侧** —— 拼接 LSB 端是 W0 = 地址最低),
    // W16-W23 是这一轮为"**慢路径失聪**"现象加的健康位 + MAC 级 TX 锚点。
    //   W0 线上有帧吗 → W1 多少字节 → W2 那一帧有多长 (66 vs 1518) → W3 FCS 干净吗
    //   → W4 被丢了吗 → W5 gmii 时钟在跑吗 → W6 慢路径收下了吗 (ARP/ICMP) → W7 HLS 回了吗
    //   → W8/W9 图案 app 发出 → W10/W11 图案 app 收到 → W12 空帧 → W13 图案失配(必须恒 0)
    //   → W14/W15 **TCP fast path** 的 tcp_tx_frame 计数 (⚠️ **不是 MAC**: mac_tx_64.stat_frames
    //     在本 wrapper 里原先悬空, 现在接到了 W20; 图案走 UDP 通路 ⇒ W14/W15 正确读 0,
    //     别当成"MAC 没发" —— 要看 MAC 发帧数请看 W20)
    //   → W16 HLS 真读走的字节 (⚡ 与 W6 配对: W6 涨而 W16 不涨 = HLS 不吃了)
    //   → W17 hls_rst_n 低电平拍数 (÷64 ≈ 饥饿看门狗复位次数; ⚡ 与 W16/W7 同时看)
    //   → W18 slow_tx_adp 回卷帧数 (⚡ 解释 W7 冻结: 是"没产生"还是"产生了被回卷")
    //   → W19 slow_rx_adp 丢帧数 (坏 FCS/rx_er/fifo 满/截断)
    //   → W20 **MAC 级**发帧数 (线上真发出去多少帧; 以前全设计没有这个数)
    //   → W21 MAC 帧内中止数 (源流断供 ⇒ runt, mac_tx_64.stat_abort)
    //   → W22 TCP fast path 接受帧数 → W23 TCP fast path 最大丢帧桶 (nonmatch)
    // ⚠️ 拼接项数必须**恰好 SNAP_NW_P6E**: 少一项 ⇒ 高位悬空 (X); 多一项 ⇒ 被截断。
    //    两者都不会被 xvlog 的位宽检查报出来 (不覆盖端口连接) ⇒ 只有全链门能抓
    // ⚠️ `udpapp_*` 的 wire 声明在 wrapper 里是**无条件**的, 但驱动它们的 app_udp_pattern 只在
    //    `ifdef APP_MODE 里 ⇒ 本块与 APP_MODE 是一对 (P6e 构建固定 APP_MODE=1 ✓)。若将来做
    //    "PCIE_OBS 但不带 APP_MODE" 的构建, W8-W13 会是未驱动线 (读出来是 X/0), 不是缺陷。
    // ⚠️ P6b §3.5 特例②: 原来 gmii_free / srx_hls_bytes / hr_cnt 写在**同一个** always 块里。
    //    搬域后三个计数器分属两个域 ⇒ **必须拆成两块**:
    //      · gmii_free 留 FE (**故意的**: 它是"PHY 回送的时钟还在跑吗"的活性锚点, 搬走就等于
    //        毁掉这个判据);
    //      · srx_hls_bytes / hr_cnt → DP (`hls_rx_tvalid/tready` 与 `hls_rst_n` 都来自 DP 域的
    //        u_slow_rx)。
    //    P6b 新增的同域仪表跟着各自的域走 (W26/W27 → FE, W24/W25/W28/W29/W30/W31 → DP)。
    always @(posedge gmii_clk or negedge reset_n) begin
        if (!reset_n) begin
            gmii_free         <= 32'd0;
            rxcdc_full_cycles <= 32'd0;
            rxcdc_occ_max     <= 16'd0;
        end else begin
            gmii_free <= gmii_free + 32'd1;
            // W26: u_rxcdc.full 高电平拍数 (RX 方向"DP 跟不上"的直接量)
            if (rx_fifo_full) rxcdc_full_cycles <= rxcdc_full_cycles + 32'd1;
            // W27: 写域可见占用的历史最大 (深度探针); 9 位探针零扩展后比较
            if ({7'd0, rxcdc_occ_w} > rxcdc_occ_max) rxcdc_occ_max <= {7'd0, rxcdc_occ_w};
        end
    end

    always @(posedge dp_clk or negedge dp_rst_n) begin
        if (!dp_rst_n) begin
            srx_hls_bytes       <= 32'd0;
            hr_cnt              <= 32'd0;
            dp_free             <= 32'd0;
            txwire_stall_cycles <= 32'd0;
            txcdc_occ_max       <= 16'd0;
            rxcdc_out_frames    <= 32'd0;
            rxcdc_out_bytes     <= 32'd0;
            mmcm_locked_sr_dp   <= 2'b00;
        end else begin
            // 字节拍数 (见上面 srx_hls_bytes 声明的口径注释) —— 与 slow_rx_adp 的 o_pop 同式
            if (hls_rx_tvalid && hls_rx_tready) srx_hls_bytes <= srx_hls_bytes + 32'd1;
            // 看门狗复位脉冲的**持续拍数**; 低电平只 RST_CNT 拍 (P6b: 80) ⇒ 只能累计
            if (!hls_rst_n)                     hr_cnt        <= hr_cnt + 32'd1;
            // W24: 数据面域自由计数 (本模块唯一的"这个域真在跑"的正证据)
            dp_free <= dp_free + 32'd1;
            // W29: DP 在等线 (有字要发但下游不收)
            if (txsrc_tvalid && !txsrc_tready) txwire_stall_cycles <= txwire_stall_cycles + 32'd1;
            // W28: u_txcdc **写域**可见占用的历史最大 (深度探针; 见声明处的口径说明)
            if ({7'd0, txcdc_occ_w} > txcdc_occ_max) txcdc_occ_max <= {7'd0, txcdc_occ_w};
            // W30/W31: RX FIFO 读侧 (TLAST 数 / Σpopc(tkeep))
            if (rx_tvalid && rx_tready) begin
                if (rx_tlast) rxcdc_out_frames <= rxcdc_out_frames + 32'd1;
                rxcdc_out_bytes <= rxcdc_out_bytes + {28'd0, popc8(rx_tkeep)};
            end
            // W25: MMCM locked 的 DP 域同步版 (2FF)
            mmcm_locked_sr_dp <= {mmcm_locked_sr_dp[0], mmcm_locked};
        end
    end

    // W25 的第二处 (SNAP_STATUS[6]): axi 域同步版 —— DP 时钟停摆时只有它可读
    always @(posedge pcie_axi_aclk or negedge pcie_axi_aresetn) begin
        if (!pcie_axi_aresetn) mmcm_locked_sr_axi <= 2'b00;
        else                   mmcm_locked_sr_axi <= {mmcm_locked_sr_axi[0], mmcm_locked};
    end

    // =====================================================================
    // =====================================================================
    // P7b: 新增仪表的采集 (W36..W50) —— **三束并行**方案, 逐条给理由
    //      (P7B-BIZ 在 u_snap_p7bdp 里续加 10 个业务字 W51..W60, 见下 `biz_w5x` 处)
    //----------------------------------------------------------------------
    // 为什么不把它们塞进 snap_seq 的 FE/DP 束 (那本来更"整齐"):
    //   snap_seq 的映射表是**单一来源 + 带自检**的 (rtl/snap_seq.v), 改它就必须同步改
    //   它的单元门 `tb/tb_snap_seq.v` 里那张**手抄的 36 行对照表**和一串硬写位宽。
    //   本轮的选择 = **不动那条已验收的路径**, 用**同一个 snap_cdc 原语**并行加三束,
    //   在 axi 域装配。代价 = 多三个 `seen` 锁存; 收益 = snap_seq / tb_snap_seq /
    //   axi_regs 的**接口一字未改** (只有读侧 `snap_base` 的位宽按扩窗规则加宽)。
    //
    // 三束 (全部 `clk_a = pcie_axi_aclk`, `req_a = snap_req` —— 主机那一个写脉冲):
    //   u_snap_p7bfe : clk_b = gmii_clk (= PCS 恢复钟)  NW=3  → W36/W37/W38
    //   u_snap_p7bdp : clk_b = dp_clk                   NW=22 → W39/W40, W45..W50, **W51..W60**
    //   u_snap_tx    : clk_b = tx_fe_clk (= tx_mii_clk) NW=4  → W41..W44
    // ⚠️ W41..W44 在 **tx 域** ⇒ 归 u_snap_tx (多比特计数器**不许** 2FF)。
    //    装配顺序见下面的 `snap_dout_all` (逐项写出, 不靠"拼接从右往左"这种记忆)。
    //
    // ⚠️ 同步手法逐条按 P7B_GATE1 §B4 的实证:
    //   · PCS 的 `stat_*`: 只有 `block_lock` 有网表实证 (dclk); 其余**域未确证**
    //     ⇒ 一律按异步处理, **每位一个 2FF** (电平信号)。`rx_error[7:0]` 是**逐 lane**
    //     的指示位 (每 bit 一条 lane), 位间偏斜不是"数值错误" ⇒ 每 bit 各一个 2FF 可以,
    //     但**语义必须按位读** (不得当 8 位数值引用)。
    //   · `block_lock` 本身在 dclk 域 (实证) ⇒ 同一个 2FF 手法对它是"跨域"而非"同步",
    //     但它是**慢变电平** ⇒ 2FF 是正确的处理 (不是脉冲)。
    //   · 三条新束与 snap_seq 的两束**同代**: 同一个 `snap_req` 触发, 完成后由
    //     `snap_valid_all` 一起放行 ⇒ 51 个字来自**同一代**读数。
    // =====================================================================
`ifdef P7B_10G
    // ---------------------------------------------------------------------
    // ch0 (= X0Y4 = J7, 无线) 的**全部未用输出折叠成一个签名位**
    //----------------------------------------------------------------------
    // ⚠⚠ 这不是装饰: 若 ch0 的状态/控制输出**完全无负载**, Vivado 会修剪
    //   它们的驱动逻辑, 修剪会连带核内逻辑 ⇒ 本轮实测两次都死在
    //   这一类上:
    //     ① [DRC MDRV-1] 把它们全接到同一根线 ⇒ 那根线 ~12 个驱动源 (已修)
    //     ② [Opt 31-67] 各自接独立线但**无负载** ⇒ 核内
    //        `i_TX_ENCODER/is_valid_ctrl[3]_i_3` 的 I0 悬空 (本次修)
    //   修法 = 把它们 XOR 折叠成 1 位, 送进快照的**空余位 W39[30]**
    //   ⇒ 真实负载 + 顺便多一个可读的健康签名。
    //   (同手法先例: P7B_MAC_TIMING.md 的 `mtx_sig_hold`/`mrx_sig_hold` 签名寄存器。)
    //----------------------------------------------------------------------
    wire pcs_ch0_sig = ^{pcs_ch0_u_ferr, pcs_ch0_u_ferrv, pcs_ch0_u_rlf, pcs_ch0_u_blk,
                        pcs_ch0_u_vcc,  pcs_ch0_u_status, pcs_ch0_u_ber, pcs_ch0_u_bad,
                        pcs_ch0_u_badv, pcs_ch0_u_errv,   pcs_ch0_u_fifo, pcs_ch0_u_tlf,
                        pcs_ch0_u_err,
                        pcs_user_rx_reset_0, pcs_user_tx_reset_0, pcs_gtpowergood_0,
                        pcs_rx_reset_0, pcs_tx_reset_0};
    // ⚠️ `gt_refclk_out` / `rxrecclkout_0` **故意不进签名**: 它们只能驱动时钟资源,
    //   把它们接进组合逻辑会让 route_design 失败 (闸 1 侦察期实测过的事实)。

    // ---- PCS 状态位: 每位一个 2FF 进 dp 域 ----------------------------------
    (* ASYNC_REG = "TRUE" *) reg [2:0] pcs_blk_sr, pcs_st_sr, pcs_ber_sr, pcs_rlf_sr, pcs_tlf_sr;
    (* ASYNC_REG = "TRUE" *) reg [2:0] pcs_ferr_sr, pcs_ferrv_sr, pcs_bad_sr, pcs_badv_sr;
    (* ASYNC_REG = "TRUE" *) reg [2:0] pcs_fifo_sr, pcs_vcc_sr, pcs_erv_sr, pcs_gpw_sr;
    (* ASYNC_REG = "TRUE" *) reg [2:0] pcs_rtxrst_sr, pcs_ttxrst_sr;
    (* ASYNC_REG = "TRUE" *) reg [2:0] pcs_rerr_sr [7:0];
    integer pcs_i;
    always @(posedge dp_clk or negedge dp_rst_n) begin
        if (!dp_rst_n) begin
            pcs_blk_sr <= 3'd0; pcs_st_sr <= 3'd0; pcs_ber_sr <= 3'd0;
            pcs_rlf_sr <= 3'd0; pcs_tlf_sr <= 3'd0; pcs_ferr_sr <= 3'd0;
            pcs_ferrv_sr <= 3'd0; pcs_bad_sr <= 3'd0; pcs_badv_sr <= 3'd0;
            pcs_fifo_sr <= 3'd0; pcs_vcc_sr <= 3'd0; pcs_erv_sr <= 3'd0;
            pcs_gpw_sr <= 3'd0; pcs_rtxrst_sr <= 3'd0; pcs_ttxrst_sr <= 3'd0;
            for (pcs_i = 0; pcs_i < 8; pcs_i = pcs_i + 1) pcs_rerr_sr[pcs_i] <= 3'd0;
        end else begin
            pcs_blk_sr    <= {pcs_blk_sr[1:0],    pcs_blk_lock};
            pcs_st_sr     <= {pcs_st_sr[1:0],     pcs_rx_status};
            pcs_ber_sr    <= {pcs_ber_sr[1:0],    pcs_hi_ber};
            pcs_rlf_sr    <= {pcs_rlf_sr[1:0],    pcs_rx_localfault};
            pcs_tlf_sr    <= {pcs_tlf_sr[1:0],    pcs_tx_localfault};
            pcs_ferr_sr   <= {pcs_ferr_sr[1:0],   pcs_framing_err};
            pcs_ferrv_sr  <= {pcs_ferrv_sr[1:0],  pcs_framing_err_v};
            pcs_bad_sr    <= {pcs_bad_sr[1:0],    pcs_bad_code};
            pcs_badv_sr   <= {pcs_badv_sr[1:0],   pcs_bad_code_v};
            pcs_fifo_sr   <= {pcs_fifo_sr[1:0],   pcs_fifo_error};
            pcs_vcc_sr    <= {pcs_vcc_sr[1:0],    pcs_valid_ctrl_code};
            pcs_erv_sr    <= {pcs_erv_sr[1:0],    pcs_rx_error_v};
            pcs_gpw_sr    <= {pcs_gpw_sr[1:0],    pcs_gtpowergood_1};
            pcs_rtxrst_sr <= {pcs_rtxrst_sr[1:0], pcs_user_rx_reset_1};
            pcs_ttxrst_sr <= {pcs_ttxrst_sr[1:0], pcs_user_tx_reset_1};
            for (pcs_i = 0; pcs_i < 8; pcs_i = pcs_i + 1)
                pcs_rerr_sr[pcs_i] <= {pcs_rerr_sr[pcs_i][1:0], pcs_rx_error[pcs_i]};
        end
    end

    // ---- PCS 事件计数 (dp 域, 8 位饱和) -------------------------------------
    //   ⚠️ 口径写清: ferr/bad/erv 数的是 "同步后为高的 dp 拍数" —— **不是** PCS 的事件数
    //   (PCS 的 `_valid` 是 1 个 dclk 拍宽的脉冲, 2FF 后可能被展宽/合并)。
    //   ⇒ 用途是"这条线有没有动过"; ★ **不得当精确事件数引用**。
    reg [7:0] pcs_ferr_evt, pcs_bad_evt, pcs_erv_evt, pcs_vcc_cyc;
    always @(posedge dp_clk or negedge dp_rst_n) begin
        if (!dp_rst_n) begin
            pcs_ferr_evt <= 8'd0; pcs_bad_evt <= 8'd0;
            pcs_erv_evt  <= 8'd0; pcs_vcc_cyc <= 8'd0;
        end else begin
            if (pcs_ferr_sr[2] && (pcs_ferr_evt != 8'hFF)) pcs_ferr_evt <= pcs_ferr_evt + 8'd1;
            if (pcs_bad_sr[2]  && (pcs_bad_evt  != 8'hFF)) pcs_bad_evt  <= pcs_bad_evt  + 8'd1;
            if (pcs_erv_sr[2]  && (pcs_erv_evt  != 8'hFF)) pcs_erv_evt  <= pcs_erv_evt  + 8'd1;
            if (pcs_vcc_sr[2]  && (pcs_vcc_cyc  != 8'hFF)) pcs_vcc_cyc  <= pcs_vcc_cyc  + 8'd1;
        end
    end

    // ---- tx_mii_clk 活性锚点 (W50) -----------------------------------------
    //   "PCS 的 TX 时钟真的在跑吗"必须有**独立于 MAC 计数**的正证据:
    //   tx 域一个 1 位 toggle 跨到 dp, 数沿 ⇒ 频率 = 沿数/2。⚠️ 量化 ±1 沿。
    reg        tx_tgl_tx;
    always @(posedge tx_fe_clk or negedge reset_n) begin
        if (!reset_n) tx_tgl_tx <= 1'b0;
        else          tx_tgl_tx <= ~tx_tgl_tx;
    end
    (* ASYNC_REG = "TRUE" *) reg [2:0] tx_tgl_sr;
    reg [31:0] tx_clk_act;
    always @(posedge dp_clk or negedge dp_rst_n) begin
        if (!dp_rst_n) begin tx_tgl_sr <= 3'd0; tx_clk_act <= 32'd0; end
        else begin
            tx_tgl_sr <= {tx_tgl_sr[1:0], tx_tgl_tx};
            if (tx_tgl_sr[2] ^ tx_tgl_sr[1]) tx_clk_act <= tx_clk_act + 32'd1;
        end
    end

    // W39 = PCS 状态束 (31 位有效): 位域**写死在这里**, 判读照此拆。
    //   [31] 0 | [30] **ch0 健康签名** (XOR 折叠全部 ch0 未用输出; 它同时是
    //        "ch0 的输出有真实负载" 的结构保证 —— 见上面的 MDRV-1/Opt 31-67 记录)
    //      | [29] gtpowergood | [28] user_rx_reset | [27] user_tx_reset | [26:22] 0
    //   [21] rx_error_valid | [20:13] rx_error[7:0] (bit7=lane7) | [12] valid_ctrl_code
    //   [11] fifo_error | [10] bad_code_valid | [9] bad_code | [8] framing_err_valid
    //   [7] framing_err | [6] tx_local_fault | [5] rx_local_fault | [4] hi_ber
    //   [3] rx_status | [2] block_lock | [1:0] 0
    assign pcs_status_bundle = {1'b0, pcs_ch0_sig,
        pcs_gpw_sr[2], pcs_rtxrst_sr[2], pcs_ttxrst_sr[2], 5'd0,
        pcs_erv_sr[2],
        pcs_rerr_sr[7][2], pcs_rerr_sr[6][2], pcs_rerr_sr[5][2], pcs_rerr_sr[4][2],
        pcs_rerr_sr[3][2], pcs_rerr_sr[2][2], pcs_rerr_sr[1][2], pcs_rerr_sr[0][2],
        pcs_vcc_sr[2], pcs_fifo_sr[2], pcs_badv_sr[2], pcs_bad_sr[2],
        pcs_ferrv_sr[2], pcs_ferr_sr[2], pcs_tlf_sr[2], pcs_rlf_sr[2],
        pcs_ber_sr[2], pcs_st_sr[2], pcs_blk_sr[2], 2'd0};
    assign pcs_evt_bundle = {pcs_ferr_evt, pcs_bad_evt, pcs_erv_evt, pcs_vcc_cyc};

    // =====================================================================
    // P1 (2026-10-18): ch0 PCS status / events / LOS  (all in dp_clk)
    // ---------------------------------------------------------------------
    // ch0 status bits: one 3FF synchronizer per bit, exactly the ch1 policy
    // (P7B_GATE1 §B4: only block_lock has a netlist-confirmed domain; treat
    // everything else as asynchronous). rx_error[7:0] is PER-LANE: each bit
    // gets its own 3FF and must never be read as an 8-bit value.
    // The raw ch0 outputs already drive pcs_ch0_sig (W39[30]) — that XOR is
    // kept verbatim as the structural load + historical signature.
    // =====================================================================
    (* ASYNC_REG = "TRUE" *) reg [2:0] pcs0_blk_sr, pcs0_st_sr, pcs0_ber_sr;
    (* ASYNC_REG = "TRUE" *) reg [2:0] pcs0_rlf_sr, pcs0_tlf_sr;
    (* ASYNC_REG = "TRUE" *) reg [2:0] pcs0_ferr_sr, pcs0_ferrv_sr;
    (* ASYNC_REG = "TRUE" *) reg [2:0] pcs0_bad_sr, pcs0_badv_sr;
    (* ASYNC_REG = "TRUE" *) reg [2:0] pcs0_fifo_sr, pcs0_vcc_sr;
    (* ASYNC_REG = "TRUE" *) reg [2:0] pcs0_erv_sr, pcs0_gpw_sr;
    (* ASYNC_REG = "TRUE" *) reg [2:0] pcs0_rtxrst_sr, pcs0_ttxrst_sr;
    (* ASYNC_REG = "TRUE" *) reg [2:0] pcs0_rerr_sr [7:0];
    (* ASYNC_REG = "TRUE" *) reg [2:0] pcs0_sig_sr;
    integer pcs0_i;
    always @(posedge dp_clk or negedge dp_rst_n) begin
        if (!dp_rst_n) begin
            pcs0_blk_sr <= 3'd0; pcs0_st_sr <= 3'd0; pcs0_ber_sr <= 3'd0;
            pcs0_rlf_sr <= 3'd0; pcs0_tlf_sr <= 3'd0; pcs0_ferr_sr <= 3'd0;
            pcs0_ferrv_sr <= 3'd0; pcs0_bad_sr <= 3'd0; pcs0_badv_sr <= 3'd0;
            pcs0_fifo_sr <= 3'd0; pcs0_vcc_sr <= 3'd0; pcs0_erv_sr <= 3'd0;
            pcs0_gpw_sr <= 3'd0; pcs0_rtxrst_sr <= 3'd0; pcs0_ttxrst_sr <= 3'd0;
            pcs0_sig_sr <= 3'd0;
            for (pcs0_i = 0; pcs0_i < 8; pcs0_i = pcs0_i + 1) pcs0_rerr_sr[pcs0_i] <= 3'd0;
        end else begin
            pcs0_blk_sr    <= {pcs0_blk_sr[1:0],    pcs_ch0_u_blk};
            pcs0_st_sr     <= {pcs0_st_sr[1:0],     pcs_ch0_u_status};
            pcs0_ber_sr    <= {pcs0_ber_sr[1:0],    pcs_ch0_u_ber};
            pcs0_rlf_sr    <= {pcs0_rlf_sr[1:0],    pcs_ch0_u_rlf};
            pcs0_tlf_sr    <= {pcs0_tlf_sr[1:0],    pcs_ch0_u_tlf};
            pcs0_ferr_sr   <= {pcs0_ferr_sr[1:0],   pcs_ch0_u_ferr};
            pcs0_ferrv_sr  <= {pcs0_ferrv_sr[1:0],  pcs_ch0_u_ferrv};
            pcs0_bad_sr    <= {pcs0_bad_sr[1:0],    pcs_ch0_u_bad};
            pcs0_badv_sr   <= {pcs0_badv_sr[1:0],   pcs_ch0_u_badv};
            pcs0_fifo_sr   <= {pcs0_fifo_sr[1:0],   pcs_ch0_u_fifo};
            pcs0_vcc_sr    <= {pcs0_vcc_sr[1:0],    pcs_ch0_u_vcc};
            pcs0_erv_sr    <= {pcs0_erv_sr[1:0],    pcs_ch0_u_errv};
            pcs0_gpw_sr    <= {pcs0_gpw_sr[1:0],    pcs_gtpowergood_0};
            pcs0_rtxrst_sr <= {pcs0_rtxrst_sr[1:0], pcs_user_rx_reset_0};
            pcs0_ttxrst_sr <= {pcs0_ttxrst_sr[1:0], pcs_user_tx_reset_0};
            pcs0_sig_sr    <= {pcs0_sig_sr[1:0],    pcs_ch0_sig};
            for (pcs0_i = 0; pcs0_i < 8; pcs0_i = pcs0_i + 1)
                pcs0_rerr_sr[pcs0_i] <= {pcs0_rerr_sr[pcs0_i][1:0], pcs_ch0_u_err[pcs0_i]};
        end
    end

    // ch0 PCS events — ferr/bad/erv are 8-bit SATURATING (same semantics as
    // W40: dp cycles with the synced flag high, NOT exact event counts).
    // `vcc` is deliberately a FREE-RUNNING mod-256 counter (no saturation):
    // on a healthy link vcc is ~always 1, so a saturating counter hits 0xFF in
    // ~1.6 us and S-1's "events do not increase" could never hold (FINDINGS
    // mid-2/E-1). It is an activity indicator only (dp cycles mod 256); the
    // three event counters are the actual link-health judgment.
    reg [7:0] pcs0_ferr_evt, pcs0_bad_evt, pcs0_erv_evt, pcs0_vcc_cyc;
    always @(posedge dp_clk or negedge dp_rst_n) begin
        if (!dp_rst_n) begin
            pcs0_ferr_evt <= 8'd0; pcs0_bad_evt <= 8'd0;
            pcs0_erv_evt  <= 8'd0; pcs0_vcc_cyc <= 8'd0;
        end else begin
            if (pcs0_ferr_sr[2] && (pcs0_ferr_evt != 8'hFF)) pcs0_ferr_evt <= pcs0_ferr_evt + 8'd1;
            if (pcs0_bad_sr[2]  && (pcs0_bad_evt  != 8'hFF)) pcs0_bad_evt  <= pcs0_bad_evt  + 8'd1;
            if (pcs0_erv_sr[2]  && (pcs0_erv_evt  != 8'hFF)) pcs0_erv_evt  <= pcs0_erv_evt  + 8'd1;
            if (pcs0_vcc_sr[2])                               pcs0_vcc_cyc <= pcs0_vcc_cyc + 8'd1;
        end
    end

    // LOS: asynchronous board pins (B11 / C9), 3FF into dp_clk. Edge definition
    // is unified to RISING EDGE ONLY (= LOS asserted), 8-bit saturating.
    // Priming: the first 3 dp cycles after reset only build the baseline, they
    // never count (otherwise "power-on" itself looks like one event).
    (* ASYNC_REG = "TRUE" *) reg [2:0] los1_sr, los2_sr;
    reg [1:0] los_prim_cnt;
    reg [7:0] los1_evt, los2_evt;
    always @(posedge dp_clk or negedge dp_rst_n) begin
        if (!dp_rst_n) begin
            los1_sr <= 3'd0; los2_sr <= 3'd0; los_prim_cnt <= 2'd0;
            los1_evt <= 8'd0; los2_evt <= 8'd0;
        end else begin
            los1_sr <= {los1_sr[1:0], sfp1_rx_los};
            los2_sr <= {los2_sr[1:0], sfp2_rx_los};
            if (los_prim_cnt != 2'd3) begin
                los_prim_cnt <= los_prim_cnt + 2'd1;
            end else begin
                if (los1_sr[1] && !los1_sr[2] && (los1_evt != 8'hFF))
                    los1_evt <= los1_evt + 8'd1;
                if (los2_sr[1] && !los2_sr[2] && (los2_evt != 8'hFF))
                    los2_evt <= los2_evt + 8'd1;
            end
        end
    end

    // W76 / W77 / W78 bundles (bit layouts frozen; see DESIGN_v5 §3).
    wire [31:0] ch0_pcs_status = {1'b0, pcs0_sig_sr[2],
        pcs0_gpw_sr[2], pcs0_rtxrst_sr[2], pcs0_ttxrst_sr[2], 5'd0,
        pcs0_erv_sr[2],
        pcs0_rerr_sr[7][2], pcs0_rerr_sr[6][2], pcs0_rerr_sr[5][2], pcs0_rerr_sr[4][2],
        pcs0_rerr_sr[3][2], pcs0_rerr_sr[2][2], pcs0_rerr_sr[1][2], pcs0_rerr_sr[0][2],
        pcs0_vcc_sr[2], pcs0_fifo_sr[2], pcs0_badv_sr[2], pcs0_bad_sr[2],
        pcs0_ferrv_sr[2], pcs0_ferr_sr[2], pcs0_tlf_sr[2], pcs0_rlf_sr[2],
        pcs0_ber_sr[2], pcs0_st_sr[2], pcs0_blk_sr[2], 2'd0};
    wire [31:0] ch0_pcs_evt = {pcs0_ferr_evt, pcs0_bad_evt, pcs0_erv_evt, pcs0_vcc_cyc};
    wire [31:0] ch0_los_bundle = {SFP2_MODE_B_SEL, 7'd0, los1_evt, los2_evt,
                                  6'd0, los2_sr[2], los1_sr[2]};
`else
    // 非 P7B 构建: 这些源**不存在** ⇒ 常量占位 (装配出来恒 0, 是预期的, 不是缺陷)。
    //   ⚠️ 常量满足 snap_cdc 的前提 ("din_b 只在 clk_b 沿变化")。
    wire [31:0]  pcs_status_bundle = 32'd0;
    wire [31:0]  pcs_evt_bundle    = 32'd0;
    wire [31:0]  tx_clk_act        = 32'd0;
    // P1: the ch0 bundles are referenced by the PCIE_OBS assembly in every
    // macro combination; in a non-P7B build they are constants (not defects).
    wire [31:0]  ch0_pcs_status    = 32'd0;
    wire [31:0]  ch0_pcs_evt       = 32'd0;
    wire [31:0]  ch0_los_bundle    = 32'd0;
`endif

    // ---- P7b: 三束 (全部在 axi 域装配) ---------------------------------------
    //   ⚠️ `dout_a` 拆成逐槽的命名线是为了让装配段可逐项写清槽号 (避免"数拼接"的错)。
    // ⚠️ 用**打包向量**而不是 wire 的非打包数组: 后者连到
    //    端口的拼接上在 xsim 里**读回 z** (本门实测: seen 全 1 而
    //    dout 全 z) —— 这种错只有逐字读回的门能抓。
    wire [95:0]  p7bfe_dout;    // [2:0] → 槽 0/1/2
    wire [SNAP_P7BDP_NW*32-1:0] p7bdp_dout;  // [0..35] → 槽 0..35 (…; P9 E12 31→35; **p9 orphan W75 = 槽 35**)
    wire [SNAP_TX_NW*32-1:0] txsnap_dout;  // [4:0] → 槽 0..4 (槽 4 = W65; P7B-A7-LINE)
    wire        p7bfe_valid, p7bdp_valid, txsnap_valid;
    wire        p7bfe_busy,  p7bdp_busy,  txsnap_busy;

`ifdef P7B_10G
    wire [95:0]  p7bfe_din = {rxcdc_ovf_cnt,          // 槽 2 → W38 (wr 域 = FE)
                              mrx_stat_rx_pay_bytes,  // 槽 1 → W37
                              mrx_stat_rx_words};     // 槽 0 → W36
    wire [SNAP_TX_NW*32-1:0] txsnap_din = {
                               mtx_stat_tx_idle,      // 槽 4 → W65 (线占空: S_IDLE 拍数; P7B-A7-LINE)
                               mtx_stat_tx_ctrl_char, // 槽 3 → W44
                               mtx_stat_tx_words,     // 槽 2 → W43
                               mtx_stat_flush_done,   // 槽 1 → W42
                               mtx_stat_flush_words}; // 槽 0 → W41
`else
    wire [95:0]  p7bfe_din  = 96'd0;
    wire [SNAP_TX_NW*32-1:0] txsnap_din = {SNAP_TX_NW{32'd0}};
`endif

    // ---- P7B-BIZ: dp 束的 槽 12..21 = 快照字 W51..W60 --------------------------
    //   动机 (两条**点名的**产品级缺口, 见 `_proj_10g/notes/P7B_BIZ_PLAN.md` §7-d/§7-e):
    //     · **R3 / Gap#3 `F1-E4b`** —— TCP **RX 载荷逐字节**没有板侧 oracle:
    //       `app_pattern` 的 `stat_rx_bytes` / `stat_mismatch` **只被 `app_status_uart`
    //       消费**, 而它的 `uart_txd` 在板上**接不到任何可读通道** (本板无 UART)
    //       ⇒ 此前 TCP 上行载荷"对不对"在窗口里**结构性不可判**。本束把它接出来。
    //     · **`F5b`** —— `tcp_tx_frame.stat_retx` (RTO/重传回卷次数) 是 wrapper 内部 wire
    //       (`:1496` 声明, `:2142` 由 tcp_tx_frame 驱动), 此前**不在窗口**
    //       ⇒ 闸 4 登记为"结构性不可读"。
    //   ⚠️ 四个源**全是 dp 域寄存器输出** ⇒ 满足 snap_cdc 的前提
    //      ("din_b 只在 clk_b 沿变化"); 与既有 W39/W40/W45..W50 同一个束、同一个域。
    //   ⚠️ `app_*` 三个源所在的 `app_pattern` 例化**只在 `ifdef APP_MODE` 里** (见 `:1072`
    //      ~ `:1490` 那个大块) ⇒ 非 APP_MODE 构建里它们是**未驱动的 wire** ⇒
    //      必须用 `ifdef APP_MODE` 兜常量, **不能**直接引用 (未驱动线进快照 = X 传播,
    //      板上表现为"这个字读出 zzzz/随机值", 而 lint 全程沉默)。
    //   ⚠️ `tx_stat_retx` 相反: 它**在所有构建里都存在** (tcp_tx_frame 的例化在
    //      `ifdef APP_MODE` **之外**) ⇒ 不包守卫, 免得默认构建白丢一个真值。
    //   ⚠️ 位宽逐项核对: 4×32 = **128** = `biz_din` 的宽度; 拼接项数 **恰好 4**。
`ifdef APP_MODE
    wire [31:0] biz_w51 = app_tx_bytes;     // 槽 12: TCP 演示 app TX 载荷字节
    wire [31:0] biz_w52 = app_tx_frames;    // 槽 13: TCP 演示 app TX 载荷帧数
    wire [31:0] biz_w53 = app_rx_bytes;     // 槽 14: TCP 演示 app RX 载荷字节
    wire [31:0] biz_w54 = app_mismatch;     // 槽 15: 载荷逐字节失配数 (R3 的判决量)
    wire [31:0] biz_w56 = udpapp_tx_ovf;    // 槽 17: UDP app TX 字 FIFO 拒写 (回归守卫)
`else
    // 非 APP_MODE 构建: `app_pattern` / `app_udp_pattern` 不存在 ⇒ 常量占位
    //   (装配出来恒 0, 是预期的, 不是缺陷)。
    wire [31:0] biz_w51 = 32'd0;
    wire [31:0] biz_w52 = 32'd0;
    wire [31:0] biz_w53 = 32'd0;
    wire [31:0] biz_w54 = 32'd0;
    wire [31:0] biz_w56 = 32'd0;
`endif
    // W55 的源 `tcp_tx_frame.stat_retx` **在所有构建里都存在** (它的例化在 `ifdef APP_MODE`
    // 之外) ⇒ 不包守卫, 免得默认构建白丢一个真值。
    wire [31:0] biz_w55 = tx_stat_retx;     // 槽 16: 重传/RTO 回卷次数 (F5b 的判决量)
    // ⭐ 构建 E: 槽 26 → W66 = `tcp_tx_frame.stat_winstall` (帧器侧**窗口门**停顿拍数)。
    //   口径: 拍数 (不是事件数); 语义逐字定义 = rtl/tcp_tx_frame.v 的 `stat_winstall_ev`
    //   处那段注释 (权威) —— 一句话 = "帧器站在数据帧启动点、呈交口有字、其余门全开、
    //   只有窗口门关着"的拍数。
    //   ⚠️ 与 W55 同款: 源 (`tcp_tx_frame`) 的例化在 `ifdef APP_MODE` **之外** ⇒
    //   **任何构建里都存在** ⇒ 不包守卫兜常量 (包了反而白丢一个真值)。
    //   ⚠️ 32 位自然回卷 (156.25 MHz 下 27.487 s) ⇒ 差值判据 mod 2^32 且记原始值。
    wire [31:0] biz_w66 = tx_stat_winstall; // 槽 26 → W66 窗口门停顿 (构建 E)
    // ⭐ 构建 F (2026-10-10): 三个纯观测仪器 —— 与 W55/W66 同款: 它们的源在两个模块的
    //   **例化在 `ifdef APP_MODE` 之外** 的位置 (tcp_tx_frame / tcp_rx) ⇒ **任何构建里都存在**
    //   ⇒ 不包守卫兜常量 (包了反而白丢真值)。
    //   语义逐字定义 = `rtl/tcp_tx_frame.v` 的两个新端口注 + `rtl/tcp_rx.v` 的 `stat_ack_adv` 注。
    //   ⚠️ 全 32 位计数器 ⇒ 差值判据必须 mod 2^32 且记原始值 (全局 #55)。
    wire [31:0] biz_w67 = tx_stat_winstall_cap; // 槽 27 → W67 板帽侧等窗拍数 (构建 F)
    wire [31:0] biz_w68 = rx_stat_ack_adv;      // 槽 28 → W68 推进 snd_una 的 ACK 次数 (构建 F)
    wire [31:0] biz_w69 = tx_win_at_winstall;   // 槽 29 → W69 等窗拍 {在飞, 有效窗} 锁存 (构建 F)
    // =====================================================================
    // ⭐ M1 (2026-10-11): 载荷镜像 (app_rx_mirror) —— **三层宏: APP_MODE ∧ PCIE_OBS ∧ DP_156MHZ**
    // ---------------------------------------------------------------------
    // tap = **可选的 app RX 口** —— 期 A 起由 `MIR_CTRL[2] = src_sel` 选 (默认 0 = UDP):
    //   · src_sel=0 → **UDP** app RX 口 (`app_udp_rx_*`, 由 `u_udp_split` 驱动) = 阶段一行为;
    //   · src_sel=1 → **TCP** app RX 口 (`app_rx_*` = `eco2_*`, `:1079-1085` 的别名) —— 结构同款
    //     (64b + keep + last + tid; UDP 侧多 sof/len 两条边带, 镜像模块不消费它们)。
    //   ⚠️ **判据前置 (UDP 路)**: UDP app 端口 = **8081**; 8080 被 `udp_split.EXCL_PORT` 排除留给
    //      HLS udp_echo ⇒ **打到 8080 的 UDP 帧进不了本 tap**, 现象 = "镜像窗零字节"。
    //   ⚠️ **同一时刻只镜像一路** (派单裁定; 同时双路 = 范围外)。切换协议 = 在 cap_en=0 下写 src_sel,
    //      然后重走 `clr → cap_en=1` —— **cap_en=1 中途切换会让字节流跨源拼接** (累加器不 flush;
    //      与 cap_en 中途开关同一已知语义边界, 登记)。
    // 链: 逐字节 ^0xA5 → 打包 **64 位字** (P8 阶段三; 原 32 位 = 4B/拍结构上限) →
    //     fifo_async 64b×256 (dp_clk → pcie_axi_aclk; 两侧 reset_n) → 读侧拆 2×32, **两条读出口**:
    //     ① 主机口 → `axi_regs` 的 MIR 读口 (MIR_STATUS/MIR_DATA 读=弹出/MIR_CTRL);
    //     ② ⭐ P9 (2026-10-11): aux/DMA 口 → `u_mir_axis` (AXIS 成形器) → XDMA `s_axis_c2h`
    //        (原 = 期 B 的 16 KB 环 + AXI-MM 读从机; 该三件套**保留在树、不再入位流**)。
    // ⛔ **snoop**: 只采样**选中源**的 `tvalid && tready`, **不驱动**任何既有信号
    //   (s_tready 在镜像模块里是只读输入) ⇒ 对既有数据面逐位零影响。
    // ⛔ ¬(APP_MODE ∧ DP_156MHZ) ⇒ 全部接**常量** (v2 §V1.4 的 tie-off 常量表: level=0/empty=1/
    //   dout=0/any_drop=0/drop(W70)=0) —— "新增端口在默认路径上必须是常量"(CLAUDE.md 同款纪律)。
    //   ⚠️ 两个门各编一面: `board/run_lint_p6e.bat` (PCIE_OBS+APP_MODE, **无 DP_156MHZ**) 编 tie-off 支;
    //      `sim/p6e_pcie/run_tb_p6e_pcie.bat` (+DP_156MHZ) 编真支并逐条判 S1 六条断言 + M1-10 期 A 组。
    // ⚠️ **src_sel 的 CDC**: `mir_ctrl` 在 pcie 域 (axi_regs) ⇒ 本块内 **2FF 电平同步**到 dp 域
    //   (与 cap_en 同款; 单 bit 慢变电平 = 标准做法)。⛔ 同一条纪律: 新增 CDC 一律登记
    //   (本条 + 阶段一的两条 = M1 的三条 dp↔pcie 控制 CDC; 载荷/level/sticky 各有自己的通道)。
    // =====================================================================
    // ⭐⭐ P9 (2026-10-11): XDMA 从 AXI4-MM 切 **AXI4-Stream** —— 十条 AXIS 信号
    //      (权威端口表 = `p8_axis_conf_20261011/CONF.md` §3.1, 生成产物 `xdma_st.sv` 逐字;
    //       MM 臂 75 根 → ST 臂 **50 根**: 消失 35 根 `m_axi_*`, 新增 10 根 AXIS, **无 tuser**)。
    // ---------------------------------------------------------------------
    // 为什么"单点声明、分支只驱动": XDMA 例化在 **PCIE_OBS 内、三层宏之外** (见下方
    //   `u_pcie_xdma`), AXIS 端口必须连到**在任何宏组合下都存在**的线名
    //   (按宏叉开写两份端口表的做法本工程已点名禁止 — 坑 8 的同族)。三分支的关系:
    //     · C2H 输入线 (本模块输出 → XDMA; 真支由 `u_mir_axis` 驱动): ¬ 支 = 常量表
    //       (`tvalid=0` + `tdata/tkeep/tlast` 同钉 —— "C2H 一个字节都不发");
    //     · C2H `tready` = XDMA **输出** (唯一的板内流控输入): 真支接 `u_mir_axis`;
    //       ¬ 支无消费者 (不驱动, 合法);
    //     · H2C AXIS: `tready` 由我们**恒 1 吞噬** (→ 结构性消除"等一个永不来的应答";
    //       与 P2 的 `aximm_h2c_discard` 同一哲学, 但 AXIS 下它只是一个常量 —— 无 B 通道可挂);
    //       `tvalid/tdata/tkeep/tlast` 接进**本文件声明的悬空线** (端口连上 = 显式;
    //       内容按吞噬语义忽略 ⇒ 无消费者是预期)。
    //     · `mir_dma_cnt` (成形器 `dma_words` → axi_regs 的 MIR_DMA_CNT@0x148): ¬ 支 = 0。
    //   ⛔ ¬ 支的常量与"MM 时代的逐字 tie-off"同哲学 ⇒ 那两支零行为变化 (C2H 静默)。
    // =====================================================================
    wire [127:0] mir_c2h_tdata;     // u_mir_axis → XDMA s_axis_c2h_tdata_0
    wire [15:0]  mir_c2h_tkeep;     //                     tkeep_0
    wire         mir_c2h_tlast;     //                     tlast_0
    wire         mir_c2h_tvalid;    //                     tvalid_0
    wire         mir_c2h_tready;    // XDMA → u_mir_axis   tready_0 (唯一的板内流控输入)
    wire [127:0] mir_h2c_tdata;     // XDMA → 悬空 (吞噬: 忽略)
    wire [15:0]  mir_h2c_tkeep;     // XDMA → 悬空 (忽略)
    wire         mir_h2c_tlast;     // XDMA → 悬空 (忽略)
    wire         mir_h2c_tvalid;    // XDMA → 悬空 (忽略)
    wire         mir_h2c_tready;    // 我们 → XDMA: 恒 1 (吞噬)
    wire [31:0]  mir_dma_cnt;       // 交付字数 → MIR_DMA_CNT (0x148; ¬ 支 = 0)
`ifdef APP_MODE
`ifdef DP_156MHZ
    wire [8:0]  mir_level;          // = u_mir.level (fifo_async.dbg_occ_r; 读域悲观占用)
    wire        mir_empty;          // = u_mir.empty
    wire [31:0] mir_dout;           // = u_mir.dout (FWFT 头字)
    wire        mir_any_drop;       // = u_mir.any_drop_rd (dp sticky 的 rd 域 2FF 版)
    wire        mir_pop;            // ← axi_regs.mir_pop (读=弹出脉冲)
    wire [31:0] mir_ctrl;           // ← axi_regs.mir_ctrl ([0]=cap_en [1]=clr toggle [2]=src_sel)
    wire [31:0] biz_w70;            // W70 = drop_bytes (dp 域寄存器输出 → p7bdp 槽 30)
    // ---- ⭐ aux 读口 ↔ 成形器 的四根线 (必须声明在 u_mir **之前** —— 坑 24/22:
    //   晚声明 = "already implicitly declared" 硬错, 或静默 1 位隐式线) ----
    //   ⭐⭐ 2026-10-13 (URAM 板内缓冲轮): 这四根线里**下游三根** (req/gnt/data) 的语义
    //   变成"u_mir_axis ↔ u_mir_buf"; 新增三根 `mir_uf_*` = "u_mir ↔ u_mir_buf"。
    //   ⛔ `u_mir_axis` 的例化**一字未改** (三根线名照旧) ⇒ 成形器侧零改动。
    wire        mir_dma_req;        // = u_mir_axis.dma_req (有容量才拉) → u_mir_buf.dn_req
    wire        mir_dma_gnt;        // = u_mir_buf.dn_gnt (1 拍: 弹出**2 个逻辑字**)
    wire [63:0] mir_dma_data;       // = u_mir_buf.dn_data ({后出, 先出}) → 成形器槽 (8 B/次)
    wire        mir_clr_pulse_rd;   // = u_mir.clr_pulse_rd (→ 成形器/缓冲清零, 同钟直连)
    // ---- ⭐ URAM 板内缓冲 (mir_uram_fifo) 的上游三线 (u_mir.aux ↔ u_mir_buf.up_*) ----
    wire        mir_uf_req;         // = u_mir_buf.up_req (缓冲有空间才拉; 满 ⇒ 不拉 ⇒ W70)
    wire        mir_uf_gnt;         // = u_mir.dma_gnt (1 拍: 本拍已弹出**2 个逻辑字**)
    wire [63:0] mir_uf_data;        // = u_mir.dma_data ({后出, 先出}) → 缓冲 URAM 写口
    // ---- ⭐ 期 A: src_sel 的 pcie→dp 2FF + 源 mux (snoop 五线: tdata/tkeep/tvalid/tready/tlast) ----
    (* ASYNC_REG = "TRUE" *) reg [1:0] mir_src_sr;
    always @(posedge dp_clk or negedge reset_n) begin
        if (!reset_n) mir_src_sr <= 2'b00;
        else          mir_src_sr <= {mir_src_sr[0], mir_ctrl[2]};
    end
    wire        mir_src_sel  = mir_src_sr[1];     // dp 域稳定电平 (复位默认 0 = UDP)
    wire [63:0] mir_s_tdata  = mir_src_sel ? app_rx_tdata  : app_udp_rx_tdata;
    wire [7:0]  mir_s_tkeep  = mir_src_sel ? app_rx_tkeep  : app_udp_rx_tkeep;
    wire        mir_s_tvalid = mir_src_sel ? app_rx_tvalid : app_udp_rx_tvalid;
    wire        mir_s_tready = mir_src_sel ? app_rx_tready : app_udp_rx_tready;   // ⚠️ 只读采样
    wire        mir_s_tlast  = mir_src_sel ? app_rx_tlast  : app_udp_rx_tlast;
    app_rx_mirror #(.XORC(8'hA5)) u_mir (
        .clk          (dp_clk),
        .rst_n        (reset_n),
        .s_tdata      (mir_s_tdata),
        .s_tkeep      (mir_s_tkeep),
        .s_tvalid     (mir_s_tvalid),
        .s_tready     (mir_s_tready),        // ⚠️ snoop: 只读采样
        .s_tlast      (mir_s_tlast),
        .ctrl_cap_en  (mir_ctrl[0]),
        .ctrl_clr_tgl (mir_ctrl[1]),
        .rd_clk       (pcie_axi_aclk),
        .rd_rst_n     (reset_n),             // 两侧复位同源 (硬规则; 释放不同步允许)
        .rd_en        (mir_pop),
        .dout         (mir_dout),
        .empty        (mir_empty),
        .level        (mir_level),
        // ---- ⭐ aux 读口 (P8 期 B 起接线; ⭐ P9 起消费者 = `u_mir_buf` → `u_mir_axis`) ----
        //   ⭐⭐ P8 阶段三 (2026-10-11): 合同从"1 字/拍"改为"**2 字/拍**" —— 源做到 8 B/拍后
        //   上界 1.25 GB/s > 单字出口的 1 GB/s ⇒ 必须 2 字/拍 (否则 FIFO 结构性必满)。
        //   现行合同 (rtl/app_rx_mirror.v 头注释 + 单元门 G12a..k): dma_req=1 且 FIFO 非空且
        //   主机本拍没弹出 ⇒ `dma_gnt=1`, 同拍 `dma_data[63:0]` = 按序的下 2 个逻辑字
        //   (`[31:0]` 先出); 与主机弹出冲突时 **主机优先** (dma_gnt=0)。
        //   ⛔ 期 B 之前这里写死 1'b0 的 tie 已删。
        //   ⭐⭐ 2026-10-13: 消费者从 `u_mir_axis` 换成 **`u_mir_buf`** (URAM 板内缓冲);
        //   合同**一字未改** (只是换了个消费者) —— 缓冲再按**镜像当年的角色**把字喂给成形器。
        .dma_req      (mir_uf_req),          // = u_mir_buf.up_req (缓冲有空间才拉)
        .dma_gnt      (mir_uf_gnt),          // → u_mir_buf 的写入成交 (1 拍 = 8 B = 2 个字)
        .dma_data     (mir_uf_data),         // 2 个逻辑字 → 缓冲 URAM 写口 (64 位)
        .clr_pulse_rd (mir_clr_pulse_rd),    // → 成形器清零 (与 rd 域 clr 同拍, 同钟直连)
        .drop_bytes   (biz_w70),
        .any_drop     (),                    // dp 域 sticky (无消费者; 读域版走 any_drop_rd)
        .any_drop_rd  (mir_any_drop)
    );

    // ---- ⭐⭐ 2026-10-13 (URAM 板内缓冲轮): `u_mir_buf` = 32 KB 弹性缓冲 ----
    //   位置: 镜像 aux 口 (`u_mir`) 与 C2H 成形器 (`u_mir_axis`) **之间** (取最小改动面:
    //     两件既有模块**一行未改**; 只改本文件的 3 根 aux 接线 + 本实例)。
    //   用途: 吸收主机 `read()` 空档 —— 改前下游总弹性 ≈ 2 KB (镜像 FIFO) + 48 B ⇒ ≈1.6 µs;
    //     改后 +32 KB ⇒ ≈25.6 µs (源上界 1.25 GB/s)。
    //   合同: 上游 (对镜像) 与下游 (对成形器) 都按**旧 aux 合同逐字**; 丢字节口径**不变**
    //     (无空间就不拉 req ⇒ 镜像 FIFO 满 ⇒ 仍只记 `W70`; 本模块不新增任何计数器)。
    //   `clr` = 镜像 `clr_pulse_rd` (窗口边界 ⇒ 缓冲内容按定义丢弃 —— 与成形器 `clr_drop`
    //     同款, 防"上一窗口的尾巴漏进新窗口"); `en` = `MIR_CTRL[3]` (0 ⇒ 不取数 ⇒ 镜像 FIFO
    //     保持 ⇒ `MIR_STATUS`/`MIR_DATA` 读侧语义不变)。
    //   ⚠️ 复位 = `pcie_axi_aresetn` (与 `u_mir_axis` 同一条; 与镜像 rd 侧的 `reset_n` 是
    //     **既存同钟不同复位域边界**, 本刀不加宽 —— 见 rtl/mir_uram_fifo.v 头注释)。
    //   ⭐ 不变量登记 (2026-10-13 复核轮 F2; 改本块接线前必读): `en` (= `MIR_CTRL[3]`) 的载体
    //     `mir_ctrl` 与 `rst_n` = `pcie_axi_aresetn` 在现役配置里**同复位域**且 `mir_ctrl_r`
    //     复位值 = 0 (`_proj_pcie/rtl/axi_regs.v`) ⇒ 复位期 `en=0`; 而缓冲自身也已把 `rst_n`
    //     并进写门 (`up_req = rst_n && …`) ⇒ 复位期"一个字都**不取**"是双保险。改动 `rst_n`/`en`
    //     两条接线, 或改 `mir_ctrl` 的复位域/复位值时**必须重推** `rtl/mir_uram_fifo.v` 写门处
    //     登记的同一不变量 (复核点名: "改任何一处就静默打开")。
    //   ⚠️ 同钟设计 (两侧都在 `pcie_axi_aclk`): 数据面→pcie 的 CDC 在 `u_mir` 内部已完成。
    mir_uram_fifo #(.AW(12), .LAT(3), .OQ(4)) u_mir_buf (
        .clk      (pcie_axi_aclk),
        .rst_n    (pcie_axi_aresetn),
        .en       (mir_ctrl[3]),              // dma_en (MIR_CTRL[3]; 0 = 不取数)
        .clr      (mir_clr_pulse_rd),         // 窗口边界 ⇒ 丢弃缓冲内容
        .up_req   (mir_uf_req),               // → u_mir.dma_req (有空间才拉)
        .up_gnt   (mir_uf_gnt),               // ← u_mir.dma_gnt (1 拍 = 8 B = 2 个逻辑字)
        .up_data  (mir_uf_data),              // ← u_mir.dma_data ({后出, 先出})
        .dn_req   (mir_dma_req),              // ← u_mir_axis.dma_req (成形器要字)
        .dn_gnt   (mir_dma_gnt),              // → u_mir_axis.dma_gnt (同拍, FWFT 头字)
        .dn_data  (mir_dma_data),             // → u_mir_axis.dma_data
        .dbg_occ  (),                         // 显式空接 (接快照 = 改窗口几何, 不在本刀)
        .dbg_oocc ()
    );

    // ---- ⭐ P9 (2026-10-11): C2H = AXIS 成形器 (替代"环 + 两个 AXI-MM 从机"三件套) ----
    //   链: u_mir.FIFO ──(aux 弹出 2 字/拍 = 8 B)──> u_mir_buf (URAM 32 KB) ──> u_mir_axis
    //       (攒 16 B = 1 个 128 位拍) ──> XDMA `s_axis_c2h` (IP 内本就含 1×C2H + 1×H2C; CONF §2/§3)。
    //   H2C 侧: `m_axis_h2c_tready` 恒 1 (吞噬) —— 丢弃语义在**本文件**就是一个常量;
    //   AXIS 下没有 B 通道可挂, 所以不需要 `aximm_h2c_discard` 那种"应答状态机"。
    //   ⚠️ **丢字节口径 (TL 裁定)**: 本模块**不新增任何丢字节计数器** —— 无容量时
    //      **不拉 `dma_req`** ⇒ 镜像 FIFO 自然涨满 ⇒ 丢字节**仍全部记在 `W70`**
    //      (`u_mir.drop_bytes`, dp 域寄存器输出) ⇒ 账目单一来源、快照几何不扩。
    //      ⇒ "宿主 read 之间的空档" 不被板内缓冲吸收 (首版**不加板内缓冲**): 空档 →
    //        `tready` 低 → 停止拉 req → FIFO 满 → W70 上涨 (是**可判读数**, 不是静默)。
    //   ⚠️ 复位域: 本模块用 `pcie_axi_aresetn` (与 axi_regs、XDMA 的 AXIS 口同域同源);
    //      `u_mir` 的 **rd 侧**仍用 `reset_n` (阶段一既定) —— 同钟不同复位域的**既存
    //      边界**一字未变 (`clr` 脉冲在同钟域内直连, 无 CDC ⇒ 该边界不被本刀加宽)。
    //   (本块用到的 5 根线 —— mir_dma_req/gnt/**data**/clr_pulse_rd + **mir_dma_cnt** ——
    //    已**声明在 u_mir 之前** (见上), 这里只做例化。)

    axis_c2h_stream u_mir_axis (
        .clk            (pcie_axi_aclk),
        .rst_n          (pcie_axi_aresetn),
        .en             (mir_ctrl[3]),        // dma_en (MIR_CTRL[3]; 0 = 停排空 + 停流)
        .cap_en         (mir_ctrl[0]),        // ⭐ 采集使能 (MIR_CTRL[0]; 0 = 停流触发之一)
        .clr            (mir_clr_pulse_rd),   // 镜像 rd 域 clr 脉冲 (停流 + 计数归零)
        .dma_req        (mir_dma_req),        // → u_mir_buf (无容量不拉 ⇒ 缓冲满 ⇒ W70 记账)
        .dma_gnt        (mir_dma_gnt),        // ← u_mir_buf (1 拍 = 8 B = 2 个逻辑字)
        .dma_data       (mir_dma_data),       // ← 64 位 = {后出, 先出} (缓冲 FWFT 头字)
        .s_axis_c2h_tdata  (mir_c2h_tdata),
        .s_axis_c2h_tkeep  (mir_c2h_tkeep),
        .s_axis_c2h_tlast  (mir_c2h_tlast),
        .s_axis_c2h_tvalid (mir_c2h_tvalid),
        .s_axis_c2h_tready (mir_c2h_tready),  // XDMA 输出 = 唯一板内流控输入
        .dma_words      (mir_dma_cnt)         // → axi_regs MIR_DMA_CNT (0x148; 32 位字数)
    );

    assign mir_h2c_tready = 1'b1;             // H2C: 恒接收并丢弃 (AXIS 版"永远应答")
`else
    // ¬DP_156MHZ: tie-off 常量表 (v2 §V1.4; ⭐ P9 起 = AXIS 版)。MIR_CTRL 写仍被接收,
    // 只落一个死寄存器 (mir_ctrl 在此分支无消费者 ⇒ axi_regs 里对应逻辑被 opt 修剪;
    // 读 MIR_CTRL 照旧回当前值)。
    wire [8:0]  mir_level    = 9'd0;
    wire        mir_empty    = 1'b1;
    wire [31:0] mir_dout     = 32'd0;
    wire        mir_any_drop = 1'b0;
    wire [63:0] mir_dma_data = 64'd0;     // 本支无成形器 ⇒ 常量 (无消费者)
    wire        mir_pop;
    wire [31:0] mir_ctrl;
    wire [31:0] biz_w70      = 32'd0;     // drop = 0
    // ⭐ P9 (2026-10-11): AXIS 常量表 (与 MM 时代的 1'b0 tie-off 同哲学):
    //   C2H 一个字节都不发 (tvalid=0 且边带同钉 —— 避免"tvalid=0 但 keep/last 悬 X")。
    //   ⛔ `mir_c2h_tready` 是 IP **输出** ⇒ 本支无消费者 (不驱动, 合法)。
    assign mir_c2h_tvalid  = 1'b0;
    assign mir_c2h_tdata   = 128'd0;
    assign mir_c2h_tkeep   = 16'd0;
    assign mir_c2h_tlast   = 1'b0;
    assign mir_h2c_tready  = 1'b1;        // H2C: 恒吞噬 (结构性消除"永不来的应答")
    assign mir_dma_cnt     = 32'd0;       // MIR_DMA_CNT 读回 0 (成形器不存在)
`endif
`else
    wire [8:0]  mir_level    = 9'd0;
    wire        mir_empty    = 1'b1;
    wire [31:0] mir_dout     = 32'd0;
    wire        mir_any_drop = 1'b0;
    wire [63:0] mir_dma_data = 64'd0;     // 本支无成形器 ⇒ 常量 (无消费者)
    wire        mir_pop;
    wire [31:0] mir_ctrl;
    wire [31:0] biz_w70      = 32'd0;
    // ⭐ P9: 同 ¬DP_156MHZ 分支 (成形器不存在 ⇒ AXIS 常量表: C2H 不发 / H2C 恒吞噬)
    assign mir_c2h_tvalid  = 1'b0;
    assign mir_c2h_tdata   = 128'd0;
    assign mir_c2h_tkeep   = 16'd0;
    assign mir_c2h_tlast   = 1'b0;
    assign mir_h2c_tready  = 1'b1;
    assign mir_dma_cnt     = 32'd0;
`endif
    // ---- 追加 B (2026-09-30): 重传**会话**的定性观测 (都不新增状态) --------------
    //   来源 = `tcp_tx_frame` 的两个**已有寄存器输出** (`o_retx_hi`/`o_retx_active`
    //   = 本文件 `:2144-2145` 的接线), 它们是 `reg retx_hi`/`reg retx_active`
    //   (`rtl/tcp_tx_frame.v:236,238`) 的纯 assign 引出 ⇒ **dp 域寄存器输出**
    //   ⇒ 满足 snap_cdc 的前提 (`din_b` 只在 `clk_b` 沿变化)。**未新造任何状态**。
    //   为什么要它们 (板级 S1 的新发现: 每条 TCP 连接多发 ~11.9 个重复 seq 整段):
    //     W55 只能给**次数**; 这两条给**状态** —— `retx_active=1` 表示采样时刻正处在
    //     一次回卷重放会话中, `retx_hi` 是该会话的重放上界 (= 回卷前的 snd_nxt)。
    //     与对端 pcap 的 seq 对齐即可判: 重复段落的 seq 上沿是否落在 [snd_una, retx_hi]。
    //   ⚠️ 口径: `retx_hi` **只在 `retx_active=1` 时有效** (会话结束它不再更新)。
    // ⛔⛔ 2026-12-05 R2′ 验证版 (BID 0x53) 覆盖: W57..W60 = TXRING-ALIAS 仪器。
    //   原语义 (retx_hi / retx_active / slow_tx ovf / slow_rx ovf) 在**本构建不可读**;
    //   引用必须带本块。产品位流 0x4C 上这四槽仍是原语义。
    wire [31:0] biz_w57 = tx_meas_span_max;            // 槽 18 (MEAS): max 重放跨度 @ring_start
    wire [31:0] biz_w58 = tx_meas_whi_skip;            // 槽 19 (MEAS): 活帧完成而 whi_r 被跳过次数
    // ---- 追加 C: 慢路径两个适配器的拒写计数 (源 = 模块输出端口, 已在 dp 域) ----------
    //   ⚠️ 口径: 两个都是"**本拍空间门**没预 AND ⇒ 拒写事件不可见"那一族缺陷的守卫;
    //      修复后应**恒 0**, 非 0 = 又出现了静默丢失 (与 W35/W56 同族)。
    wire [31:0] biz_w59 = tx_meas_ringovf;             // 槽 20 (MEAS): ring_ovf 上升沿次数
    wire [31:0] biz_w60 = {16'd0, tx_meas_inflight_max}; // 槽 21 (MEAS): max win_inflight @start_data
    // ---- P7B-WU (2026-10-07): 槽 22/23 = 快照字 W61/W62 --------------------------
    //   动机 = `wu` 修复的**行为层**已板级坐实 (两臂 A/B), 但**机理**("板真的发了 wu")
    //   仍是推断 —— 这两个量此前**不在任何可读通道**: `stat_wu` 的唯一消费者是
    //   `u_app_status_uart` (板载 UART, 本板无物理 UART), `rx_occ_bytes` 只在
    //   `app_ctrl` 内部 (寄存器 0x08 的口没人驱动)。接出来 ⇒ 一次读数即升级为观测。
    //   ⚠️ 两个源都在 `ifdef APP_MODE` 的大块里 (`app_stat_wu` 声明在 `:1048`,
    //      `app_rx_occ` 声明在 `:1033`) ⇒ **必须同款包守卫兜常量** —— 非 APP_MODE
    //      构建里它们是未驱动的 wire, 直接进快照 = X 传播 (lint 全程沉默);
    //      与 biz_w51..w56 的教训同一条。
    //   ⚠️ 位宽: `app_stat_wu` 已是 32 位; **`app_rx_occ` 是 17 位** ⇒ 必须显式
    //      `{15'd0, app_rx_occ}` (漏零扩展 = 坑 24 的"隐式 1 位网"同族)。
    //   ⚠️ 两根线都已在前面声明 (先声明后用) ⇒ 这里只加别名, **不新造任何状态**。
    //   ⚠️⚠️ **契约登记 (W62 与既有"寄存器输出"口径的差异, 先登记再接线)**:
    //      `snap_cdc` 的前提是 "din_b 只在 clk_b 沿变化 (b 域**寄存器输出**)";
    //      `biz_w61` 满足 (`app_ctrl.stat_wu` 是 dp 域寄存器), 但 **`biz_w62` 是组合派生**
    //      (`app_rx_occ = {(eco_dbg_fifo_wptr - eco_dbg_fifo_rptr), 3'b0}`, `:1033`)。
    //      **判为可接受, 两条理由 (缺一不可, 别只抄一条)**:
    //        ① **同域**: 两个指针都是 `tcp_echo u_tcp_echo (.clk(dp_clk))` 的 frame_fifo
    //           内部寄存器 (`rtl/frame_fifo.v:291-292` 的纯 assign 引出) ⇒ 减法是
    //           **同一时钟域内的普通组合路径**, `hold_b <= din_b` 的采样是**同沿路径**、
    //           受 STA 的 setup/hold 覆盖 ⇒ 采到的是**沿前值**, 整字来自同一拍, **不相干性
    //           (tearing) 不存在** (那条"毛刺会在锁存沿被采到"的警告针对的是**异步/异域**
    //           源, 不是同域组合)。
    //        ② **有先例且已在产**: W49 (`rx_classify.dbg_occ = w_wptr - w_rptr`,
    //           `rtl/rx_classify.v:95`) 是与本字**结构完全相同**的组合占用字, 自 P7b 轮起
    //           就在同一个 dp 束里 ⇒ 本字**没有引入新的缺陷族**。
    //      ⇒ 因此**不**为它加一级 dp 域寄存器 (那要在余量只剩 2.3% 的域里多 32 FF,
    //      换一个 STA 本已保证的性质)。**改口径的人必须同时改这两条理由。**
`ifdef APP_MODE
    wire [31:0] biz_w61 = app_stat_wu;              // 槽 22 → W61 app_ctrl.stat_wu
    wire [31:0] biz_w62 = {15'd0, app_rx_occ};      // 槽 23 → W62 app_ctrl.rx_occ_bytes (17 位)
    // ⭐ P7B-GAP9-TX: 槽 24/25 → W63/W64 (app_pattern 的两个停滞计数器; 纯观测)
    //   口径: 拍数 (不是事件数); 语义逐字定义 = rtl/app_pattern.v 的计数块。
    //   ⚠️ 32 位自然回卷 (156.25 MHz 下 27.487 s) ⇒ 判据必须 mod 2^32 且记原始值。
    wire [31:0] biz_w63 = app_frmwait_cyc;         // 槽 24 → W63 frm_wait 拍数 (= 窗口/信用停顿)
    wire [31:0] biz_w64 = app_bp_cyc;              // 槽 25 → W64 帧器背压拍数
    // ⭐ P9 E12 (2026-10-15): 槽 31..34 → W71..W74 (换流门 4 个纯观测计数器; 纯观测)
    //   口径: **事件数** (不是拍数); 语义逐字定义 = rtl/app_pattern.v 的 E12 计数块。
    //   ⚠️ 32 位自然回卷 (156.25 MHz 下 27.487 s) ⇒ 判据必须 mod 2^32 且记原始值。
`ifdef P11_DIAG_TX
    // ⭐ P11 DIAG (0x3D): 零几何复用 —— W71/W72 改承载 port0 TX 卡死定位束
    //   (word A / word B, 见 tcp_tx_frame.o_dbg_tx). 代价 = 本构建失去 port1
    //   app_pattern 的 ev_up/sw_req 计数 (诊断期不用 .4). NW/UNIMPL 不变.
    // 0x3D-B2: 只复用 W71 (32 位紧凑束); W72 保持原义 ⇒ 诊断长路由减半。
    wire [31:0] biz_w71 = tx_dbg_bundle[31:0];     // 槽 31 → W71 = 紧凑诊断字
    wire [31:0] biz_w72 = app_sw_req;              // 槽 32 → W72 收尾请求数 (原义)
`else
    wire [31:0] biz_w71 = app_up_ev;               // 槽 31 → W71 app 实收 ev_up 事件数
    wire [31:0] biz_w72 = app_sw_req;              // 槽 32 → W72 收尾请求数 (ev_same_act)
`endif
    wire [31:0] biz_w73 = app_sw_apply;            // 槽 33 → W73 换流应用数 (sw_apply)
    wire [31:0] biz_w74 = app_up_pend;             // 槽 34 → W74 A3 登记数 (ev_other_act)
    wire [31:0] biz_w75 = app_stat_orphan;         // 槽 35 → W75 p9 孤儿回收提交数
`else
    // 非 APP_MODE 构建: u_app_ctrl 不存在 ⇒ 常量占位 (装配出来恒 0, 是预期的)
    wire [31:0] biz_w61 = 32'd0;
    wire [31:0] biz_w62 = 32'd0;
    wire [31:0] biz_w63 = 32'd0;   // P7B-GAP9-TX (app_pattern 不存在 ⇒ 常量)
    wire [31:0] biz_w64 = 32'd0;
    wire [31:0] biz_w71 = 32'd0;   // P9 E12 (app_pattern 不存在 ⇒ 常量)
    wire [31:0] biz_w72 = 32'd0;
    wire [31:0] biz_w73 = 32'd0;
    wire [31:0] biz_w74 = 32'd0;
    wire [31:0] biz_w75 = 32'd0;   // p9 orphan fix (app_ctrl 不存在 ⇒ 常量)
`endif
    // ⚠️ **6 个源全是 dp 域寄存器输出** ⇒ 满足 snap_cdc 的前提 (din_b 只在 clk_b 沿变化);
    //    源与**槽号**的对应关系写在名字里 (`biz_w<字>`), 装配处不再数拼接 —— 这是刻意的:
    //    本工程两次踩过"拼接项数/顺序错一处只读出另一个字的正确值"(见本段开头的扩窗注释),
    //    逐字具名后, "槽位错位"这一类错在文本层面就可见 (静态检查器 `check_window.py` 会核)。

    // p7bdp 的 35 个槽 (P9 E12 起; 原 16 = 槽 0..15 时代): 槽 0/1/6..11 是本模块的信号, 槽 2..5 由 **tx 束**搬来
    //   (W41..W44 在 tx_mii_clk 域, 不能在这里引用) ⇒ 这里只驱动自己的那些槽,
    //   装配时 (snap_dout_all) 才把 tx 束的 4 个字插到 W41..W44 的位置。
    //   P7B-BIZ 新增 槽 12..21 (W51..W60): 源 = 上面那 10 条 `biz_w5x` (全是 dp 域寄存器输出)。
    //   ⭐ P9 E12 新增 槽 31..34 (W71..W74): 源 = 上面 4 条 `biz_w7x`
    //      (app_pattern 的 E12 计数器; 全是 dp 域寄存器输出 ⇒ 满足 snap_cdc 前提)。
    wire [SNAP_P7BDP_NW*32-1:0] p7bdp_din;
    genvar gi;
    generate
        for (gi = 0; gi < 12; gi = gi + 1) begin : g_p7bdp
            assign p7bdp_din[gi*32 +: 32] =
                (gi == 0)  ? pcs_status_bundle :        // W39
                (gi == 1)  ? pcs_evt_bundle    :        // W40
                (gi == 6)  ? txcdc_ovf_cnt     :        // W45 (wr 域 = DP)
                (gi == 7)  ? cls_dbg_stat_ovf  :        // W46
                (gi == 8)  ? cls_dbg_stat_route_ovf :   // W47
                (gi == 9)  ? cls_dbg_stat_stall_in  :   // W48
                (gi == 10) ? {27'd0, cls_dbg_occ}   :   // W49 (5 位)
                (gi == 11) ? tx_clk_act        :        // W50
                            32'd0;                      // 槽 2..5: 由 tx 束装配
        end
    endgenerate
    // ---- P7B-BIZ: 槽 12..21 (**逐槽显式 assign**, 不并进上面的 generate) ----------
    //   为什么不写成 `(gi >= 12) ? biz_din[(gi-12)*32 +: 32]` 并让循环跑满 16:
    //   那个写法在 `gi < 12` 的迭代里会实例化出**负基址的 part-select** (`[-384 +: 32]`) ——
    //   它落在三元表达式的未选分支里, 语义上无害, 但**是否被工具在详细化阶段求值依赖实现**
    //   (本工程的教训: 这种"某个工具恰好放过"的写法不该留在会被 Vivado 综合的路径上)。
    //   逐槽显式 assign 把它变成纯常量下标, 且新增部分**一眼可数** (4 项)。
    // ⭐ 0x3B DIAG (2026-11-04): 复用恒 0 的 app 统计字（§0-80）承载逐槽诊断。
    //   W51 = port0 app_tx_ready[15:0]（组合 ⇒ 快照采样可能单拍不稳，仅诊断）;
    //   W52 = {app_ev_cnt[15:0], app_estab_cnt[15:0]}; W53 = stat_init_ovf.
    assign p7bdp_din[12*32 +: 32] = {16'd0, app_tx_ready};      // 槽 12 → W51 DIAG3B
    assign p7bdp_din[13*32 +: 32] = {app_ev_cnt, app_estab_cnt}; // 槽 13 → W52 DIAG3B
    assign p7bdp_din[14*32 +: 32] = app_init_ovf;                // 槽 14 → W53 DIAG3B
`ifdef P11_DIAG_SLOT
    // ---- P11_DIAG_SLOT (2026-11-28; 0x45 LEAN 2026-11-29): 零字节停顿诊断束 ----
    //   ⛔ 0x44 的 DIAG_PORT 全量映射 (u_tcb2 状态阵列 + adp1 计数 + demux 计数)
    //      **两次构建 TIMING_FAIL** (Auto_1 WNS −0.478 / Explore −1.031; 两次最差族
    //      都是 DP 域 `u_tcp_tx2/u_{fifo_b,ackq}/… → u_tcb2/wscale_r */CE`)。
    //      而 u_tcb (port0) 状态阵列在 0x42/0x43 就存在、当时 WNS +0.045 ⇒
    //      收紧为 **port0-only 最小集**; 仍需 u_tcb2/demux 读数时另立构建。
    //   W54 = {estab_mask, wnd_zero_mask}      c_state==ESTAB / c_snd_wnd==0
    //   W55 = {fin_sent_mask, rst_sent_mask}   tcp_tx_frame 已发标志
    //   W56 = {adp0 add[15:0], adp0 del[15:0]} ← 0x45 新增: cfg ADD/DEL 记录计数
    //   W57 = u_tcb state[7:0]   (每槽 4 bit)  **活 TCB 原始阵列** (真相源)
    //   W58 = u_tcb state[15:8]
    //   W59 = {st0_aft1, st0_fc}               state 写历史 (见 stickies 块)
    //   W60 = {active, fw, closing}            app 每实例状态 (2FF 同步)
    //   W72 = {scan_id, 4'b0, scan_round[23:0]} 扫描心跳 (冻结判别)
    //   W73 = act_id[31:0]                     per-instance 槽号静态映射
    //   W74 = {16'b0, init_state}              init 队列状态
    //   W75 = {st1_seen[15:0], 16'b0}          state=1 粘滞
    assign p7bdp_din[15*32 +: 32] = {dg_estab_mask, dg_wnd_zero_mask};   // W54 {estab,wnd0}
    assign p7bdp_din[16*32 +: 32] = {dg_fin_sent_mask, dg_rst_sent_mask}; // W55 fin/rst sent
    assign p7bdp_din[17*32 +: 32] = {scfg_stat_add[15:0], scfg_stat_del[15:0]}; // W56 adp0 add/del
    assign p7bdp_din[18*32 +: 32] = dg_tcb_state[31:0];                  // W57 u_tcb state[7:0]
    assign p7bdp_din[19*32 +: 32] = dg_tcb_state[63:32];                 // W58 u_tcb state[15:8]
    assign p7bdp_din[20*32 +: 32] = {dg_st0_aft1, dg_st0_fc};            // W59 stickies
    assign p7bdp_din[21*32 +: 32] = {dg_inst_s1[15:8], dg_inst_s1[23:16],
                                     dg_inst_s1[31:24], 8'b0};           // W60 inst {a,fw,cl}
`else
    assign p7bdp_din[15*32 +: 32] = biz_w54;   // 槽 15 → W54 app_pattern.stat_mismatch
    assign p7bdp_din[16*32 +: 32] = biz_w55;   // 槽 16 → W55 tcp_tx_frame.stat_retx
    assign p7bdp_din[17*32 +: 32] = biz_w56;   // 槽 17 → W56 app_udp_pattern.stat_tx_ovf
    assign p7bdp_din[18*32 +: 32] = biz_w57;   // 槽 18 → W57 tcp_tx_frame.o_retx_hi
    assign p7bdp_din[19*32 +: 32] = biz_w58;   // 槽 19 → W58 tcp_tx_frame.o_retx_active
    assign p7bdp_din[20*32 +: 32] = biz_w59;   // 槽 20 → W59 slow_tx_adp.stat_fifo_ovf
    assign p7bdp_din[21*32 +: 32] = biz_w60;   // 槽 21 → W60 slow_rx_adp.stat_fifo_ovf
`endif
    assign p7bdp_din[22*32 +: 32] = biz_w61;   // 槽 22 → W61 app_ctrl.stat_wu (P7B-WU)
    assign p7bdp_din[23*32 +: 32] = biz_w62;   // 槽 23 → W62 app_ctrl.rx_occ_bytes (P7B-WU)
    assign p7bdp_din[24*32 +: 32] = biz_w63;   // 槽 24 → W63 app_pattern.stat_frmwait_cyc (P7B-GAP9-TX)
    assign p7bdp_din[25*32 +: 32] = biz_w64;   // 槽 25 → W64 app_pattern.stat_bp_cyc (P7B-GAP9-TX)
    assign p7bdp_din[26*32 +: 32] = biz_w66;   // 槽 26 → W66 tcp_tx_frame.stat_winstall (构建 E)
    assign p7bdp_din[27*32 +: 32] = biz_w67;   // 槽 27 → W67 tcp_tx_frame.stat_winstall_cap (构建 F)
    assign p7bdp_din[28*32 +: 32] = biz_w68;   // 槽 28 → W68 tcp_rx.stat_ack_adv (构建 F)
    assign p7bdp_din[29*32 +: 32] = biz_w69;   // 槽 29 → W69 tcp_tx_frame.o_win_at_winstall (构建 F)
    assign p7bdp_din[30*32 +: 32] = biz_w70;   // 槽 30 → W70 app_rx_mirror.drop_bytes (M1; dp 域寄存器输出)
    assign p7bdp_din[31*32 +: 32] = biz_w71;   // 槽 31 → W71 app_pattern.stat_up_ev (P9 E12; dp 域寄存器输出)
`ifdef P11_DIAG_SLOT
    assign p7bdp_din[32*32 +: 32] = {dg_scan_id, 4'b0, dg_scan_round[23:0]}; // 槽 32 → W72 扫描心跳
`else
    assign p7bdp_din[32*32 +: 32] = biz_w72;   // 槽 32 → W72 app_pattern.stat_sw_req (P9 E12)
`endif
`ifdef P11_DIAG_SLOT
    assign p7bdp_din[33*32 +: 32] = dg_inst_s1[63:32];                       // W73 act_id[31:0]
    assign p7bdp_din[34*32 +: 32] = {16'd0, dg_init_state};                  // W74 init_state
    assign p7bdp_din[35*32 +: 32] = {dg_st1_seen, 16'd0};                    // W75 st1_seen
`else
    assign p7bdp_din[33*32 +: 32] = biz_w73;   // 槽 33 → W73 app_pattern.stat_sw_apply (P9 E12)
    assign p7bdp_din[34*32 +: 32] = biz_w74;   // 槽 34 → W74 app_pattern.stat_up_pend (P9 E12)
    assign p7bdp_din[35*32 +: 32] = biz_w75;   // 槽 35 → W75 app_ctrl.stat_orphan (p9 orphan fix; dp 域寄存器输出)
`endif
    // ---- P1: ch0 PCS status / events / LOS (dp 域寄存器输出; 槽 36..38 = W76..W78) ----
    assign p7bdp_din[36*32 +: 32] = ch0_pcs_status;  // 槽 36 → W76
    assign p7bdp_din[37*32 +: 32] = ch0_pcs_evt;     // 槽 37 → W77
    assign p7bdp_din[38*32 +: 32] = ch0_los_bundle;  // 槽 38 → W78
    // ---- P11 P2-甲: 槽 39..40 = W83/W84 (dp 域寄存器输出) ----
    //   ⛔ 0x2D backstop-1 (2026-10-18): 删 W86/W87 (槽 42/43) —— 其唯一消费者消失,
    //      连同 `sat16`、两个 `maccnt_sync` 实例与源域 tick 一并删除 (见下方 CDC 段)。
    //   ⛔ 0x2D backstop-2 (2026-10-18): 再删 W85 (槽 41) —— classify 总帧数。
    //   N-10: 非 DUAL 构建 W83/W84 = 常量 0。
`ifdef DUAL_SFP_A
  `ifdef APP_MODE
    wire [31:0] w83_dp = tx_p0_frames;                    // ch1 TX 帧数
    wire [31:0] w84_dp = tx_p1_frames;                    // ch0 TX 帧数
  `else
    wire [31:0] w83_dp = 32'd0;
    wire [31:0] w84_dp = 32'd0;
  `endif
`else
    wire [31:0] w83_dp = 32'd0;
    wire [31:0] w84_dp = 32'd0;
`endif
    assign p7bdp_din[39*32 +: 32] = w83_dp;   // 槽 39 → W83
    assign p7bdp_din[40*32 +: 32] = w84_dp;   // 槽 40 → W84
    // ---- P11 E1a-1: 槽 41..52 = W85..W96 (源 = u_tcp_tx 的 dp 域寄存器输出) ----
    assign p7bdp_din[41*32 +: 32] = e1a_hist[0*32 +: 32];  // W85 bin0
    assign p7bdp_din[42*32 +: 32] = e1a_hist[1*32 +: 32];  // W86 bin1
    assign p7bdp_din[43*32 +: 32] = e1a_hist[2*32 +: 32];  // W87 bin2
    assign p7bdp_din[44*32 +: 32] = e1a_hist[3*32 +: 32];  // W88 bin3
    assign p7bdp_din[45*32 +: 32] = e1a_hist[4*32 +: 32];  // W89 bin4
    assign p7bdp_din[46*32 +: 32] = e1a_hist[5*32 +: 32];  // W90 bin5
    assign p7bdp_din[47*32 +: 32] = e1a_hist[6*32 +: 32];  // W91 bin6
    assign p7bdp_din[48*32 +: 32] = e1a_hist[7*32 +: 32];  // W92 bin7
    assign p7bdp_din[49*32 +: 32] = e1a_hist[8*32 +: 32];  // W93 bin8
    assign p7bdp_din[50*32 +: 32] = e1a_hist[9*32 +: 32];  // W94 bin9
    assign p7bdp_din[51*32 +: 32] = e1a_sum_total;         // W95 sum_total
    assign p7bdp_din[52*32 +: 32] = e1a_max_total;         // W96 max_total (since reset)
`ifdef P11_APP8_CDC
    assign p7bdp_din[53*32 +: 32] = app_cdc_status;        // 槽 53 → W97 CDC 健康字
    // ---- 0x39 diagnostics: per-slot app TX readiness + app_ctrl init counters ----
    //   源必须是 **dp 域寄存器输出** (snap_cdc 的 din_b 前提) ⇒ 先打一拍再进 p7bdp.
    // 0x3B: the diagnostics live in the repurposed W51..W53 slots (zero new FF,
    //   zero geometry change); the 0x3A debug registers were removed after 0x3A's
    //   placement thrash / 0x39's FF blowup.
`endif

    snap_cdc #(.W(32), .NW(SNAP_P7BFE_NW)) u_snap_p7bfe (
        .clk_a(pcie_axi_aclk), .rst_n(pcie_axi_aresetn), .req_a(snap_req),
        .busy_a(p7bfe_busy),
        .dout_a(p7bfe_dout),
        .valid_a(p7bfe_valid), .clk_b(gmii_clk), .din_b(p7bfe_din)
    );
    snap_cdc #(.W(32), .NW(SNAP_P7BDP_NW)) u_snap_p7bdp (
        .clk_a(pcie_axi_aclk), .rst_n(pcie_axi_aresetn), .req_a(snap_req),
        .busy_a(p7bdp_busy),
        .dout_a(p7bdp_dout),
        .valid_a(p7bdp_valid), .clk_b(dp_clk), .din_b(p7bdp_din)
    );
    snap_cdc #(.W(32), .NW(SNAP_TX_NW)) u_snap_tx (
        .clk_a(pcie_axi_aclk), .rst_n(pcie_axi_aresetn), .req_a(snap_req),
        .busy_a(txsnap_busy),
        .dout_a(txsnap_dout),
        .valid_a(txsnap_valid), .clk_b(tx_fe_clk), .din_b(txsnap_din)
    );

    // ⛔ P11 0x2D backstop-1 (2026-10-18): 本段原为 u_maccnt_ch0rx / u_maccnt_ch0tx
    //    (W86/W87 的跨域事件镜像, 4 相 toggle/ack + 每 256 源拍采样节流)。WNS -0.013
    //    触发预登记 backstop 第 1 档「删 W86/W87」⇒ 两个字的唯一消费者消失 ⇒ 连同
    //    两个 maccnt_sync 实例、源域 tick 计数器与 *_dp 镜像线一并删除 (综合本会剪掉
    //    无负载实例; 显式删除使输入与读数一致)。源侧计数 (ch0_rxcdc_ovf /
    //    ch0_tx_mac_frames / ch0_tx_mac_abort) 仍接在各自模块输出上但无消费者,
    //    由综合自行剪除; 其行为层语义不在本构建观测面内。

    // ---- P1: ch0 计数束 (W79..W82), b 域 = rx_clk_out_0 (ch0 CDR 恢复钟) ----
    //   ⚠️ 该钟在拔线/LOS 负对照时可能停 ⇒ 本束必须由下面的“汇合超时”兜住,
    //      且 `snap_busy` **不得** OR 进 ch0snap_busy (否则第一次超时后主机永远
    //      看到 busy; FINDINGS 高-5)。非 P7B 构建: 无实例、常量、valid=0。
    wire [SNAP_CH0_NW*32-1:0] ch0snap_dout;
    wire                      ch0snap_valid, ch0snap_busy;
`ifdef P7B_10G
    // P11 P3: C4 的 W79 语义 = **ch0 MAC RX 好帧** (与 W0 同计数点, 设计件 §7.1);
    //   C3 仍是 "被 merge 输入 FIFO 接受的好帧数" (历史口径)。读侧标签必须同步。
`ifdef P11_DUAL
    wire [31:0] ch0_w79_frames = ch0_stat_frames;
`else
    wire [31:0] ch0_w79_frames = ch0_rx_frames;
`endif
    wire [SNAP_CH0_NW*32-1:0] ch0snap_din = {
        ch0_stat_drop,       // 槽 3 → W82
        ch0_stat_crc_err,    // 槽 2 → W81
        ch0_rx_bytes,        // 槽 1 → W80
        ch0_w79_frames       // 槽 0 → W79 (C4 = MAC 好帧)
    };
    snap_cdc #(.W(32), .NW(SNAP_CH0_NW)) u_snap_ch0 (
        .clk_a(pcie_axi_aclk), .rst_n(pcie_axi_aresetn), .req_a(snap_req),
        .busy_a(ch0snap_busy),
        .dout_a(ch0snap_dout),
        .valid_a(ch0snap_valid), .clk_b(rx_clk_out_0), .din_b(ch0snap_din)
    );
`else
    wire [SNAP_CH0_NW*32-1:0] ch0snap_din = {SNAP_CH0_NW{32'd0}};
    assign ch0snap_dout  = {SNAP_CH0_NW{32'd0}};
    assign ch0snap_valid = 1'b0;
    assign ch0snap_busy  = 1'b0;
`endif

    // ---- 三条新束的 `seen` 锁存 + 完成门 ------------------------------------
    //   `snap_valid_all` 才是给 axi_regs 的 "可以采了": 它要求 **snap_seq 的两束 +
    //   三条新束**在本代**都到齐 (任一条早到不构成完成 —— 那是"读到半代快照")。
    //   清位 = 下一次 `snap_req` (同一代的分界)。
    reg p7bfe_seen, p7bdp_seen, tx_seen;
    always @(posedge pcie_axi_aclk or negedge pcie_axi_aresetn) begin
        if (!pcie_axi_aresetn) begin
            p7bfe_seen <= 1'b0; p7bdp_seen <= 1'b0; tx_seen <= 1'b0;
        end else begin
            if (snap_req)      begin p7bfe_seen <= 1'b0; p7bdp_seen <= 1'b0; tx_seen <= 1'b0; end
            else begin
                if (p7bfe_valid) p7bfe_seen <= 1'b1;
                if (p7bdp_valid) p7bdp_seen <= 1'b1;
                if (txsnap_valid) tx_seen   <= 1'b1;
            end
        end
    end

    // =====================================================================
    // P1 (2026-10-18): snapshot gather with a per-generation ch0 timeout.
    // ---------------------------------------------------------------------
    // WHY: u_snap_ch0.clk_b = rx_clk_out_0. If that CDR clock stops (unplug /
    // LOS negative control), snap_cdc's toggle handshake never returns and
    // busy_a stays high forever (rtl/snap_cdc.v:78,117). Waiting for it would
    // make the WHOLE 83-word window unreadable exactly when the LOS reading is
    // needed. Design (DESIGN_v5 §4.3):
    //   * per-generation arming: at snap_req, ch0_armed = ~ch0snap_busy;
    //     a generation that starts while the previous one is still stuck marks
    //     the ch0 bundle stale immediately (ch0_to_hit=1).
    //   * ch0_seen accepts ch0snap_valid ONLY while armed (no late valid from
    //     the previous generation may be credited to this one).
    //   * wait window = 4095 pcie cycles (~16.4 us @250 MHz).
    //   * snap_main_seen latches the four older bundles (their `valid` may be
    //     earlier than the timeout decision).
    //   * snap_valid_all is a ONE-CYCLE pulse (axi_regs capture semantics).
    //   * snap_busy = snap_pending | the four ORIGINAL busies. It MUST NOT
    //     include ch0snap_busy (FINDINGS high-5): after the first timeout that
    //     net is stuck high and would hang the host's trigger->poll protocol.
    //   * non-P7B builds: CH0_EXISTS=0 -> no instance, ch0_done_ok=1,
    //     ch0_snap_to=0 ("not applicable", not a failure) and W79..W82 read 0.
    // =====================================================================
`ifdef P7B_10G
    localparam CH0_EXISTS = 1'b1;
`else
    localparam CH0_EXISTS = 1'b0;
`endif
    reg        snap_main_seen, snap_done_r, snap_pending;
    reg        ch0_armed, ch0_seen, ch0_to_hit;
    reg [12:0] ch0_to_cnt;
    wire       ch0_ready = CH0_EXISTS ? ~ch0snap_busy : 1'b1;
    wire       snap_main_now = snap_valid & p7bfe_seen & p7bdp_seen & tx_seen;
    wire       snap_done = snap_main_seen &
                           (ch0_seen | ch0_to_hit | (~CH0_EXISTS));
    wire       snap_valid_all = snap_done & ~snap_done_r;
    wire       ch0_snap_to = CH0_EXISTS & ch0_to_hit & ~ch0_seen & snap_done;

    always @(posedge pcie_axi_aclk or negedge pcie_axi_aresetn) begin
        if (!pcie_axi_aresetn) begin
            snap_main_seen <= 1'b0; snap_done_r <= 1'b0; snap_pending <= 1'b0;
            ch0_armed <= 1'b0; ch0_seen <= 1'b0; ch0_to_hit <= 1'b0;
            ch0_to_cnt <= 13'd0;
        end else begin
            snap_done_r <= snap_done;
            if (snap_req) begin
                // new generation: clear ALL per-generation state (FINDINGS high-5)
                snap_main_seen <= 1'b0;
                ch0_armed      <= ch0_ready;
                ch0_seen       <= 1'b0;
                ch0_to_hit     <= ~ch0_ready;
                ch0_to_cnt     <= 13'd0;
                snap_pending   <= 1'b1;
            end else begin
                if (snap_main_now) snap_main_seen <= 1'b1;
                if (ch0_armed && !ch0_seen && !ch0_to_hit) begin
                    if (ch0snap_valid)              ch0_seen   <= 1'b1;
                    else if (ch0_to_cnt == 13'd4095) ch0_to_hit <= 1'b1;
                    else                             ch0_to_cnt <= ch0_to_cnt + 13'd1;
                end
                if (snap_valid_all) snap_pending <= 1'b0;
            end
        end
    end
    assign snap_busy = snap_pending | snap_seq_busy | p7bfe_busy | p7bdp_busy | txsnap_busy;

    // ---- 83 字装配 (**逐项写出**: 每项的槽号在注释里, 不依赖"从右往左"的记忆) ----
    //   ⭐ P1 (2026-10-18): 新增 W76..W78 (p7bdp 槽 36..38) 与 W79..W82 (ch0 束槽 0..3)
    //      落在**最上面** (= MSB 端); 旧 76 项逐项未动。
    //   ⭐ P9 E12: 新增 W71..W74 落在**最上面** (= MSB 端); 旧 71 项逐项未动。
    //   ⭐ 构建 F: 新增 W67/W68/W69 落在**最上面** (= MSB 端); 旧 67 项逐项未动。
    //   ⭐ 构建 E: 新增 W66 落在**最上面** (= MSB 端); 旧 66 项逐项未动。
    //   ⚠️ 这条总线是 axi 域的组合量, 源全是 snap_cdc 的 `dout_a` 寄存器 ⇒ 采集沿稳定。
    //   ⚠️ 非 P7B 构建里三条新束的 din 全是常量 ⇒ 后 **40** 个字读回恒 0
    //      (3 + (35-4) + 5 = 39; 预期, 不是缺陷 —— 原注写 27 是 24 槽时代的口径, 就地订正
    //       + 构建 E 把 26→27 槽 ⇒ 30→31 + 构建 F 把 27→30 槽 ⇒ 33→34 + M1 把 30→31 槽 ⇒ 34→35
    //       + **P9 E12 把 31→35 槽 ⇒ 38→39**);
    //      非 APP_MODE 构建里 W51..W54 / W56 同理 (逐字源 = 常量), 但 **W55/W57/W58 仍真**
    //      (它们的源 = tcp_tx_frame, 在任何构建里都例化)。
    //   ⚠️ **新增项一律写在最上面 (= 向量 MSB 端 = 最高槽号)**: 这样 W0..W50 的槽号
    //      逐项不动 (已入库的板级读数不受影响)。写错位置 = 全体旧字平移 = 假读数。
    // P11 P2-甲 (N-10): 顶端 5 字的 tie-off 先选源 (避免在拼接里放 ifdef —
    // check_window.py 的装配项解析要求拼接体是纯项列表)。
    // ⛔ P11 F-21 修复 (2026-10-18): 0x2C 曾在这里用 `w8x_snap = w8x_dp` **直连**进快照,
    //    绕过 u_snap_p7bdp 的 CDC —— 多比特计数器裸跨域 (位混风险), 且 p7bdp 槽 39..43
    //    成死逻辑 (布后 hold_b 槽 39..43 = 0 个寄存器)。现改为**只读 p7bdp_dout[40..39]**:
    //    源 (DUAL 真值 / 非 DUAL 常量 tie-off) → p7bdp_din[40..39] → u_snap_p7bdp → dout。
    //    N-10 语义不变: 非 DUAL 构建的 W83/W84 仍是常量 0。
    //    ⛔ 0x2D backstop-1: W86/W87 (槽 42/43) 已删; backstop-2: W85 (槽 41) 已删
    //    ⇒ 顶部只剩 W84/W83 两项。
    //    静态门 = `_proj_10g/p7b_chain/sim/check_snap_top5_wired.py` (p7b_chain 门首步;
    //    ⚠️ 该门要按 backstop 几何另行同步, 不在本构建执行面);
    //    布后门 = `board/build_p7b_ku5p.tcl` 的 P7B_SNAP_TOP5_CDC 段 (已同步为槽 39..40)。
    wire [SNAP_NW_P6E*32-1:0] snap_dout_all = {
`ifdef P11_APP8_CDC
        p7bdp_dout[53*32 +: 32],   // W97 CDC 健康字 (p7bdp 槽 53)
`endif
        // ---- P11 E1a-1: W96..W85 (p7bdp 槽 52..41; MSB 端先写) ----
        p7bdp_dout[52*32 +: 32],   // W96 max_total (since reset)
        p7bdp_dout[51*32 +: 32],   // W95 sum_total
        p7bdp_dout[50*32 +: 32],   // W94 bin9 (>=8192 cyc)
        p7bdp_dout[49*32 +: 32],   // W93 bin8 (4096..8191)
        p7bdp_dout[48*32 +: 32],   // W92 bin7 (2048..4095)
        p7bdp_dout[47*32 +: 32],   // W91 bin6 (1024..2047)
        p7bdp_dout[46*32 +: 32],   // W90 bin5 (768..1023)
        p7bdp_dout[45*32 +: 32],   // W89 bin4 (512..767)
        p7bdp_dout[44*32 +: 32],   // W88 bin3 (384..511)
        p7bdp_dout[43*32 +: 32],   // W87 bin2 (256..383)
        p7bdp_dout[42*32 +: 32],   // W86 bin1 (128..255)
        p7bdp_dout[41*32 +: 32],   // W85 bin0 (0..127)
        p7bdp_dout[40*32 +: 32],   // W84 TX port1 (ch0) 帧数 (P11; 槽 40)
        p7bdp_dout[39*32 +: 32],   // W83 TX port0 (ch1) 帧数 (P11; 槽 39)
        ch0snap_dout[3*32 +: 32],  // W82 ch0 RX 丢帧数 (mac_rx_ch0.stat_drop; P1; 槽 3)
        ch0snap_dout[2*32 +: 32],  // W81 ch0 RX FCS 错帧数 (mac_rx_ch0.stat_crc_err; P1; 槽 2)
        ch0snap_dout[1*32 +: 32],  // W80 ch0 RX 好帧载荷字节 (Σpopc(tkeep) 仅好帧; P1; 槽 1)
        ch0snap_dout[0*32 +: 32],  // W79 ch0 RX 好帧数 (tlast && tcrs && !terr; P1; 槽 0)
        p7bdp_dout[38*32 +: 32],   // W78 ch0 LOS 电平/沿 + 模式条 (P1; 槽 38)
        p7bdp_dout[37*32 +: 32],   // W77 ch0 PCS 事件束 (P1; 槽 37)
        p7bdp_dout[36*32 +: 32],   // W76 ch0 PCS 状态束 (P1; 槽 36)
        p7bdp_dout[35*32 +: 32],   // W75 app_ctrl.stat_orphan (孤儿回收提交数; p9 orphan fix; 槽 35)
        p7bdp_dout[34*32 +: 32],   // W74 app_pattern.stat_up_pend (A3 登记数; P9 E12; 槽 34)
        p7bdp_dout[33*32 +: 32],   // W73 app_pattern.stat_sw_apply (换流应用数; P9 E12; 槽 33)
        p7bdp_dout[32*32 +: 32],   // W72 app_pattern.stat_sw_req (收尾请求数; P9 E12; 槽 32)
        p7bdp_dout[31*32 +: 32],   // W71 app_pattern.stat_up_ev (app 实收 ev_up 事件数; P9 E12; 槽 31)
        p7bdp_dout[30*32 +: 32],   // W70 app_rx_mirror.drop_bytes (M1 载荷镜像拒收字节数; 槽 30)
        p7bdp_dout[29*32 +: 32],   // W69 tcp_tx_frame.o_win_at_winstall (等窗拍 {在飞, 有效窗} 锁存; 构建 F)
        p7bdp_dout[28*32 +: 32],   // W68 tcp_rx.stat_ack_adv (推进 snd_una 的 ACK 次数; 构建 F)
        p7bdp_dout[27*32 +: 32],   // W67 tcp_tx_frame.stat_winstall_cap (板帽侧等窗拍数; 构建 F)
        p7bdp_dout[26*32 +: 32],   // W66 tcp_tx_frame.stat_winstall (帧器侧窗口门停顿拍数; 构建 E)
        txsnap_dout[4*32 +: 32],   // W65 mac_tx_10g.stat_tx_idle (S_IDLE 拍数 = 线占空; P7B-A7-LINE)
        p7bdp_dout[25*32 +: 32],   // W64 app_pattern.stat_bp_cyc (帧器背压拍数; P7B-GAP9-TX)
        p7bdp_dout[24*32 +: 32],   // W63 app_pattern.stat_frmwait_cyc (窗口/信用停顿拍数; P7B-GAP9-TX)
        p7bdp_dout[23*32 +: 32],   // W62 app_ctrl.rx_occ_bytes (app RX 占用; wu 判据的输入)
        p7bdp_dout[22*32 +: 32],   // W61 app_ctrl.stat_wu (窗口重开通告发出数; P7B-WU)
        p7bdp_dout[21*32 +: 32],   // W60 slow_rx_adp.stat_fifo_ovf (rx 适配器拒写; 恒 0)
        p7bdp_dout[20*32 +: 32],   // W59 slow_tx_adp.stat_fifo_ovf (tx 适配器拒写; 恒 0)
        p7bdp_dout[19*32 +: 32],   // W58 tcp_tx_frame.o_retx_active (会话进行中, 1 位)
        p7bdp_dout[18*32 +: 32],   // W57 tcp_tx_frame.o_retx_hi (回卷重放上界; 会话中有效)
        p7bdp_dout[17*32 +: 32],   // W56 app_udp_pattern TX 字 FIFO 拒写 (padrem 类回归的守卫)
        p7bdp_dout[16*32 +: 32],   // W55 tx_stat_retx (TCP 重传/RTO 回卷次数; F5b)
        p7bdp_dout[15*32 +: 32],   // W54 app_pattern 载荷失配 (必须恒 0 增量; R3/F1-E4b)
        p7bdp_dout[14*32 +: 32],   // W53 app_pattern RX 载荷字节 (TCP 上行板侧账)
        p7bdp_dout[13*32 +: 32],   // W52 app_pattern TX 载荷帧数 (TCP 下行几何账)
        p7bdp_dout[12*32 +: 32],   // W51 app_pattern TX 载荷字节 (TCP 下行板侧账)
        p7bdp_dout[11*32 +: 32],   // W50 tx_mii_clk 活性 (toggle 沿计数)
        p7bdp_dout[10*32 +: 32],   // W49 rx_classify 字 FIFO 当前占用
        p7bdp_dout[9*32 +: 32],    // W48 rx_classify 输入停等拍数
        p7bdp_dout[8*32 +: 32],    // W47 rx_classify 路由队列拒写 (恒 0)
        p7bdp_dout[7*32 +: 32],    // W46 rx_classify 字 FIFO 拒写   (恒 0)
        p7bdp_dout[6*32 +: 32],    // W45 u_txcdc 拒写 (wr 域 = DP)
        txsnap_dout[3*32 +: 32],   // W44 mac_tx_10g.stat_tx_ctrl_char
        txsnap_dout[2*32 +: 32],   // W43 mac_tx_10g.stat_tx_words
        txsnap_dout[1*32 +: 32],   // W42 mac_tx_10g.stat_flush_done
        txsnap_dout[0*32 +: 32],   // W41 mac_tx_10g.stat_flush_words
        p7bdp_dout[1*32 +: 32],    // W40 PCS 事件束
        p7bdp_dout[0*32 +: 32],    // W39 PCS 状态束
        p7bfe_dout[2*32 +: 32],    // W38 u_rxcdc 拒写 (wr 域 = FE)
        p7bfe_dout[1*32 +: 32],    // W37 mac_rx_10g Σpopc(tkeep) 已交付
        p7bfe_dout[0*32 +: 32],    // W36 mac_rx_10g XGMII 字数 (速率正证据)
        snap_dout};       // W35..W0 (snap_seq 装配, 原样)


    // ⚠️ **两束的拼接顺序 = 快照字编号的反向** (拼接从右往左读): 最后写的那一项落在
    //    **向量 MSB 端 = 束内最高槽号**。所以 fe[9]=W26, fe[8]=W27 (而 W26 是先写的) —— 这正是
    //    "手抄下标最容易错"的地方, 也正是全链门必须逐字读回 32 个字的原因
    //    (错一处只会读出"另一个字的正确值", 单测一遍看不出来)。
    // ⚠️ 每一项**必须恰好 32 位**: 少写零扩展 = 位宽截断 (本工程踩过两次)。
    // ---- P7b: FE 束 14 → 17 (新项落在 fe[16:14], 即**向量 MSB 端的最前面**) ----------
    //   全部在 FE = gmii_clk = PCS 恢复钟 (rx_core_clk) 域内 ⇒ 无新增 CDC。
    assign fe_src = {rx_stat_fifo_ovf,        // W35 → fe[13] fifo_sync 拒写次数 (恒 0)
                     rx_stat_drop_full,       // W34 → fe[12] FIFO 空间不足丢帧
                     rx_stat_orphan_bytes,    // W33 → fe[11] 孤儿字节 (C10 必需)
                     rx_stat_drop_partial,    // W32 → fe[10] 已推过字的丢帧 (C10 必需)
                     rxcdc_full_cycles,       // W26 → fe[9]  RX FIFO 满拍数 (FE)
                     {16'd0, rxcdc_occ_max},  // W27 → fe[8]  RX FIFO 占用峰值(字)
                     mac_tx_frames,           // W20 → fe[7]  **MAC 级**发帧
                     tx_stat_abort,           // W21 → fe[6]  MAC 帧内中止 (语义升级见 §3.4)
                     gmii_free,               // W5  → fe[5]  gmii 时钟自由计数 (活性锚点)
                     rx_stat_drop,            // W4  → fe[4]  MAC 丢弃
                     rx_stat_crc_err,         // W3  → fe[3]  FCS 错
                     {16'd0, wl_last},        // W2  → fe[2]  线上帧长判别器
                     rx_stat_bytes,           // W1  → fe[1]  MAC 收字节
                     rx_stat_frames};         // W0  → fe[0]  MAC 收帧
    // ---- P7b: DP 束 22 → 34 (新项落在 dp[33:22], 即**向量 MSB 端的最前面**) --------
    assign dp_src = {rxcdc_out_bytes,         // W31 → dp[21] RX FIFO 读侧 Σpopc(tkeep)
                     rxcdc_out_frames,        // W30 → dp[20] RX FIFO 读侧 TLAST 数
                     txwire_stall_cycles,     // W29 → dp[19] DP 在等线
                     {16'd0, txcdc_occ_max},  // W28 → dp[18] TX FIFO 占用峰值(字)
                     {31'd0, mmcm_locked_sr_dp[1]}, // W25 → dp[17] MMCM locked (DP 同步版)
                     dp_free,                 // W24 → dp[16] 数据面域自由计数
                     rx_stat_nonmatch,        // W23 → dp[15] TCP fast path nonmatch
                     rx_stat_pass,            // W22 → dp[14] TCP fast path 接受帧数
                     srx_stat_drop,           // W19 → dp[13] slow_rx_adp 丢帧
                     stx_stat_purge,          // W18 → dp[12] slow_tx_adp 回卷
                     hr_cnt,                  // W17 → dp[11] hls_rst_n 低电平拍数 (÷RST_CNT)
                     srx_hls_bytes,           // W16 → dp[10] HLS 真读走的字节
                     tx_stat_bytes,           // W15 → dp[9]  TCP fast path 发字节
                     tx_stat_frames,          // W14 → dp[8]  TCP fast path 发帧
                     udpapp_mismatch,         // W13 → dp[7]  图案失配 (必须恒 0)
                     udpapp_rx_null,          // W12 → dp[6]  空帧/坏帧
                     udpapp_rx_bytes,         // W11 → dp[5]  图案 app 收字节
                     udpapp_rx_frames,        // W10 → dp[4]  图案 app 收帧
                     udpapp_tx_bytes,         // W9  → dp[3]  图案 app 发字节
                     udpapp_tx_frames,        // W8  → dp[2]  图案 app 发帧
                     stx_stat_frames,         // W7  → dp[1]  HLS 慢路径发出的帧 (ping 回包)
                     srx_stat_commit};        // W6  → dp[0]  提交给 HLS 的慢帧

    // ---- 3. 相干快照 CDC (gmii_clk → axi_aclk) ----
    // ⚠️ NW 必须与下面 snap_src 的项数、axi_regs 的 `.SNAP_NW` 与读侧 `snap_base` 位宽、
    //    以及验收脚本的"未实现地址"**五处同改** (完整清单见本段开头声明区)
    snap_cdc #(.W(32), .NW(SNAP_FE_NW)) u_snap_fe (
        .clk_a      (pcie_axi_aclk),
        .rst_n      (pcie_axi_aresetn),
        .req_a      (req_fe),
        .busy_a     (busy_fe),
        .dout_a     (fe_dout),
        .valid_a    (valid_fe),
        .clk_b      (gmii_clk),
        .din_b      (fe_src)
    );

    snap_cdc #(.W(32), .NW(SNAP_DP_NW)) u_snap_dp (
        .clk_a      (pcie_axi_aclk),
        .rst_n      (pcie_axi_aresetn),
        .req_a      (req_dp),
        .busy_a     (busy_dp),
        .dout_a     (dp_dout),
        .valid_a    (valid_dp),
        .clk_b      (dp_clk),           // ★ P6b: 数据面 156.25MHz
        .din_b      (dp_src)
    );

    // ---- 3b. 链式触发序列器 (axi 域) ----
    // **FE 先 → DP 后** (确定序)。偏斜上界 ≤59.2ns < 96ns = 1G 背靠背帧的最小 IFG ⇒ 两次
    // 锁存之间最多跨过 1 个帧边界 ⇒ 跨域对账可以用**有向**判据 (W6-W0 ∈{0,1},
    // -1 ≤ W0-W30 ≤ 界) 而不是对称容差。论证见 agent_docs/P6B_SPEC §2.5 / rtl/snap_seq.v 头注释。
    // ⚠️ snap_cdc 硬契约① (req 恰好 1 拍) 由 snap_seq 内部寄存器化保证;
    //    契约② (用 valid 而不是"busy 落下"当完成) 也已满足。
    snap_seq #(.FW(SNAP_FE_NW), .DW(SNAP_DP_NW)) u_snap_seq (
        .clk        (pcie_axi_aclk),
        .rst_n      (pcie_axi_aresetn),
        .req        (snap_req),
        .busy       (snap_seq_busy),
        .dout       (snap_dout),
        .valid      (snap_valid),
        .fe_state   (snap_fe_state),    // → SNAP_STATUS[5:3] (卡在哪个域的可判定读数)
        .dbg_state  (),
        .req_fe     (req_fe),   .busy_fe(busy_fe), .valid_fe(valid_fe), .dout_fe(fe_dout),
        .req_dp     (req_dp),   .busy_dp(busy_dp), .valid_dp(valid_dp), .dout_dp(dp_dout)
    );

    // ---- 4. XDMA (配置 = 厂商那份实测跑通的值的复制 + user BAR) ----
    xdma_0 u_pcie_xdma (
        .sys_clk        (pcie_clk),
        .sys_clk_gt     (pcie_clk_gt),
        .sys_rst_n      (reset_n),          // = 板上 PERST# (J9), 直连无反相器
        .pci_exp_txp    (pcie_txp),
        .pci_exp_txn    (pcie_txn),
        .pci_exp_rxp    (pcie_rxp),
        .pci_exp_rxn    (pcie_rxn),
        .user_lnk_up    (pcie_lnk_up),
        .axi_aclk       (pcie_axi_aclk),
        .axi_aresetn    (pcie_axi_aresetn),
        .usr_irq_req    (1'b0),
        .usr_irq_ack    (pcie_irq_ack),
        .msi_enable     (pcie_msi_enable),
        .msi_vector_width(pcie_msi_vec_w),
        // ---- DMA 通道: ⭐ P9 (2026-10-11) 起 = **AXI4-Stream** (IP 侧 `xdma_axi_intf_mm
        //   {AXI_Stream}`, 配置增量恰好 1 行; BAR / AXI-Lite / 时钟参数逐字不动 —— CONF §2)。
        //   C2H = `u_mir_axis` 的成形拍 (128 位 / keep 16 位 / tlast 方案 A);
        //   H2C = 恒 `tready=1` 的吞噬口 (`tvalid/tdata/tkeep/tlast` 接悬空线 = 显式忽略)。
        //   ⚠️ 端口连的是**三分支共用的网线** (声明见 M1 块区): 真支由 `u_mir_axis` 驱动,
        //      ¬(APP_MODE∧DP_156MHZ) 支 = 常量表 (C2H 不发一个字节)。
        //   ⚠️ 权威端口表 = CONF §3.1 (生成产物 `xdma_st.sv` 逐字): 75 根 → **50 根**;
        //      35 根 `m_axi_*` 全部消失; **没有 tuser** (本配置无 Parity, PG195 Table 15/16)。
        .s_axis_c2h_tdata_0  (mir_c2h_tdata),
        .s_axis_c2h_tkeep_0  (mir_c2h_tkeep),
        .s_axis_c2h_tlast_0  (mir_c2h_tlast),
        .s_axis_c2h_tvalid_0 (mir_c2h_tvalid),
        .s_axis_c2h_tready_0 (mir_c2h_tready),   // IP 输出 → 成形器 (唯一板内流控输入)
        .m_axis_h2c_tdata_0  (mir_h2c_tdata),    // IP 输出 → 悬空 (吞噬: 忽略)
        .m_axis_h2c_tkeep_0  (mir_h2c_tkeep),
        .m_axis_h2c_tlast_0  (mir_h2c_tlast),
        .m_axis_h2c_tvalid_0 (mir_h2c_tvalid),
        .m_axis_h2c_tready_0 (mir_h2c_tready),   // 我们 → IP: 恒 1
        // ---- user BAR (AXI4-Lite master) -> 我们的寄存器块 ----
        .m_axil_awaddr  (pcie_awaddr), .m_axil_awprot (pcie_awprot),
        .m_axil_awvalid (pcie_awvalid), .m_axil_awready(pcie_awready),
        .m_axil_wdata   (pcie_wdata),  .m_axil_wstrb  (pcie_wstrb),
        .m_axil_wvalid  (pcie_wvalid), .m_axil_wready (pcie_wready),
        .m_axil_bvalid  (pcie_bvalid), .m_axil_bresp  (pcie_bresp),
        .m_axil_bready  (pcie_bready),
        .m_axil_araddr  (pcie_araddr), .m_axil_arprot (pcie_arprot),
        .m_axil_arvalid (pcie_arvalid), .m_axil_arready(pcie_arready),
        .m_axil_rdata   (pcie_rdata),  .m_axil_rresp  (pcie_rresp),
        .m_axil_rvalid  (pcie_rvalid), .m_axil_rready (pcie_rready),
        // ---- 配置管理接口: 不实现 (输入 tie 0 / 输出悬空) ----
        .cfg_mgmt_addr      (19'd0),
        .cfg_mgmt_write     (1'b0),
        .cfg_mgmt_write_data(32'd0),
        .cfg_mgmt_byte_enable(4'd0),
        .cfg_mgmt_read      (1'b0),
        .cfg_mgmt_read_data (),
        .cfg_mgmt_read_write_done()
    );

    // ---- 5. 寄存器块 ----
    // HW_STATUS 字段 (低 8 位): [7:5]=msi_vector_width [4]=msi_enable [3]=user_lnk_up [2:0]=0
    // ⚠️ 拼接必须**恰好 32 位** (24+3+1+1+3): 旧版写 26'd0 ⇒ 34 位 ⇒ 高 2 位被静默截掉
    //    (低 32 位不变, 所以功能没错, 但那是"靠截断碰巧对"——不留这种账)
    assign pcie_hw_status = {24'd0, pcie_msi_vec_w, pcie_msi_enable, pcie_lnk_up, 3'd0};

    // --- P7b: SFP 发射门 (TX_DIS) -------------------------------------------
    // TX_DIS 高有效且板上 10k 上拉 ⇒ **悬空 = 发射关闭 = 全黑** (P7B_GATE1 §5.8 /
    //   2026-09-27 三态判别实验)。默认驱动低 = 发射打开;
    //   `pcie_scratch[1:0]` 由主机写 **(0x08)** ⇒ **不重建位流**就能把被连通道的发射
    //   ⚠️ 地址订正 (2026-09-30): 原写 (0x10) 是错的 —— `_proj_pcie/rtl/axi_regs.v` 的
    //   写通道只认 `w_word==6'd2` (= 0x08, SCRATCH RW, `:151`), 其余写地址一律 SLVERR
    //   (`:159-161`); 读 multiplex 里 `r_word==4` (= **0x10**) 是**只读**的 `hw_status`
    //   (`:242`)。⇒ 照旧注释去写 0x10 **打不中** TX_DIS 负对照 (闸 4 runbook 已被误导过一次)。
    //   拉高, 做"链路必掉 / 恢复必起"的决定性负对照 (闸 2 §5 C-1 的同一手法)。
    //   scratch 复位值 = 0 ⇒ 上电即发射打开。
`ifdef P7B_10G
 `ifdef PCIE_OBS
    assign sfp1_tx_dis = pcie_scratch[0];
    assign sfp2_tx_dis = pcie_scratch[1];
 `else
    assign sfp1_tx_dis = 1'b0;
    assign sfp2_tx_dis = 1'b0;
 `endif
`endif

    axi_regs #(
        .MAGIC_V    (32'h50360001),
        .BUILD_ID_V (32'h00000054),   // 0x54 = 0x53 的 R2′ 单选臂 + impl Performance_Explore（0x31 曾用它救回 TCB 族 +0.45 ns；0x53 = Auto_1 −0.718，0x52 = Auto_1 −0.297/DRC 环）   // 0x53 = 0x4C 产品 + **TXRING-ALIAS R2′ 发送侧环跨度门**（v3 时形：tcb 读口 D + wrapper 16 拍轮扫 + ds_guard 用注册 win_open 断组合环；0x52 因 rb_id→span_ok→ds_guard→probe_sel→rb_id 组合环在 bitgen DRC LUTLP-1 被拦）（tcb.span_ok_r + tcp_tx_frame.SPAN_GUARD_EN；WIN_CAP 0xF000 缺陷可复现配置）+ W57..W60 测量仪器。⛔ 非产品（产品仍 0x4C）。   // 0x4C = 0x4B + WIN_CAP_5 0xF000→0x8000（TX 重传环别名数据完整性修复；§0-100 预注册阶梯 rung3 —— rung1 C000 −0.958/10,226、rung2 A000 −0.469 均违例后取首档合格者）   // 0x4B = 0x4A 产品 RTL + P11_APP8_OCC=1（OCC A/B 上臂；§0-82 新输入）   // 0x4A = 0x49 + HLS 变体 p11fix_fin_r1_r3b2（+ FIN 精确 seq 校验 R3-2b）   // 0x49 = 0x46 产品 + HLS 变体 p11fix_fin_r1_r3b（2 深 pending 队列 R3-1a + pending 前移/互斥门 R3-1b）   // 0x46 = PROD lane: 0x45 fix WITHOUT P11_DIAG_SLOT (production mapping)   // 0x45 = 0x43 映射(LEAN) + cfg adp0 add/del(W56) + slow_cfg_adp FIELD-HOLD 修复；0x44 全量 DIAG_PORT 两次 TIMING_FAIL 已弃 // ⚠️ 每次改动自增
                                        //   ⭐ 本轮构建 (2026-10-15): **0x27 → 0x28** = **E12 观测计数器**
                                        //      (换流门四计数器: `stat_up_ev` / `stat_sw_req` /
                                        //       `stat_sw_apply` / `stat_up_pend` —— `rtl/app_pattern.v`
                                        //       **+48/−1**: 4 个出端口 + **1 个 async-reset 计数块**
                                        //       (整块在 `SWC_OK` 常量门里 = 默认关时折叠)+
                                        //       三态恒等式注释 (`ev_up` 恰落进 {当拍应用,
                                        //       `ev_same_act`, `ev_other_act`} 之一)。
                                        //       依据 = `_proj_10g/notes/p9_impl_e12_20261015/REPORT.md`
                                        //       (SWC 门 8 运行全 RC=0 — 新增 34 条 E12 判据
                                        //       + OFF 折叠正控; p6e 全链 148/0 与 counters 26/0;
                                        //       本代窗口静态核对 96/0; 96/96 dump 逐字节退化重申)。
                                        //      ⚠️ 用途 = "触发条件本身"研究的关键仪器 + K0 判据
                                        //       "负对照未现形"的破题件 (**纯观测**: 4×32 FF + 常量门)。
                                        //      ⛔ 几何**变** (M1 以来首例): **71 → 75 字**
                                        //       (`SNAP_P7BDP_NW` 31 → 35; 四计数器占 p7bdp
                                        //        槽 31..34, 装配 **MSB 端 +4 项** = W71..W74;
                                        //        快照预算复算注释同批订正) ⇒ 未实现地址
                                        //       **0x14C → 0x15C** (word 87) ⇒ 读侧**不止**
                                        //       `EXPECT_BID` **0x27 → 0x28** (阶段 ⑬ = 24 处 / 14 文件):
                                        //       还有 **NW 默认值 71 → 75** (`SNAP_WORDS=` / `NW=` /
                                        //       `SW=` / `NW_FIX` / `awk -v NW=` / 指纹 bat) +
                                        //       **标签表补 W71..W74** (`WLABEL` / `NAME[]` /
                                        //       假板 `FAKE_TAIL` / `V=` / `W=[…]` /
                                        //       `check_window.py` 的 `nnew_top 5→9`)。
                                        //      ⚠️ 位流身份仍只由 sha256 + BID 分版 (全代 15,431,261 B)。
                                        //   ---- (以下为历史, 逐字保留) ----
                                        //   ⭐ 上一轮 (2026-10-15): **0x26 → 0x27** = 换流门 R5
                                        //      (`rtl/app_pattern.v` 两处: **裁决 A** = `:1012` E13 守卫
                                        //      改形 `!(SWC_OK && (closing || !active))` (**替换式**,
                                        //      非三析取追加; `sw_apply ⇒ !active` 支配关系 ⇒ 覆盖
                                        //      post-close 闲置翼 `frm_wait ∧ !active`); **裁决 B** =
                                        //      `:516` `close_send` 追加 `!(SWC_OK && frm_wait)`
                                        //      (frm_wait 冻结态收尾字不再被 S_IDLE 接受门当帧启动收下
                                        //      ⇒ 消 54 B 空数据帧); 设计件 = `_proj_10g/notes/
                                        //      p9_fix_upok_design_20261014/DESIGN_v2r4.md`
                                        //      (两裁决勘定) + 收尾报告 = `_proj_10g/notes/
                                        //      p9_impl_upok_20261015/fix_r5/REPORT_FIX_R5.md`)。
                                        //      几何**不变** (71 字 / 0x14C) ⇒ 读侧只需 `EXPECT_BID`
                                        //      **0x26 → 0x27** (构建轮同批落盘: 阶段 ⑫ = 24 处 / 14 文件)。
                                        //   ⭐ 上一轮 (2026-10-15): **0x25 → 0x26** = RFC seq 修复
                                        //      (`rtl/tcp_rx.v` 的 `seq_lt = seq_diff[31]` 真差口径
                                        //      (RFC 793 SEQ_LT); **唯一功能改点 = 1 行表达式** +
                                        //      注释; 设计件 = `_proj_10g/notes/
                                        //      p9_fix_rfcseq_design_20261014/
                                        //      P7B_BUILDG_RFC_SEQ_DESIGN_v3r2.md`)。几何**不变**
                                        //      (71 字 / 0x14C) ⇒ 读侧只需 `EXPECT_BID` **0x25 → 0x26**
                                        //      (构建轮同批落盘: 阶段 ⑪ = 24 处 / 14 文件)。
                                        //   ⭐ 上一轮 (2026-10-15): **0x24 → 0x25** = F-3 修复
                                        //      (`rtl/vlan_strip.v` 的 RESYNC_EN 重同步门 + 本文件
                                        //      的 `VLAN_STRIP_RESYNC` 选择; 设计件 =
                                        //      `_proj_10g/notes/p9_fix_f3_design_20261014/
                                        //      DESIGN_v2.md`)。几何**不变** (71 字 / 0x14C) ⇒
                                        //      读侧只需 `EXPECT_BID` **0x24 → 0x25** (⚠️ 属构建/
                                        //      板级轮, 本轮未做)。
                                        //   ⭐ 本轮构建 (2026-10-13): **0x23 → 0x24**。
                                        //      0x24 内容 = **P9 URAM 板内缓冲 (修正收口)** (P8/P9 数据通路
                                        //      的弹性扩容 + 复核轮两处静默通道修正):
                                        //      · 新件 `rtl/mir_uram_fifo.v` = `u_mir_buf`: URAM288
                                        //        4096×64 = **32 KB 载荷** (XPM `xpm_memory_sdpram`,
                                        //        `MEMORY_PRIMITIVE("ultra")` / `READ_LATENCY_B=3`;
                                        //        ⛔ 不用 `(* ram_style="ultra" *)` —— 会被工具拒
                                        //        (`Synth 8-6793`) 或**静默落回 BRAM**) + 4 字弹性堆
                                        //        + 3 级读流水。
                                        //      · 接点 = `u_mir` aux 读口 与 `u_mir_axis` 之间 (两侧同钟
                                        //        `pcie_axi_aclk` ⇒ **无新 CDC 面**; `up_req`/`up_gnt`
                                        //        合同 = 镜像 aux 同款, 成形器一行未改)。
                                        //      · 容量账: 吸收窗口 **1.6 µs → 25.6 µs** (×16);
                                        //        不新增丢字节计数器 (满 ⇒ 不拉 `up_req` ⇒ 镜像 FIFO
                                        //        自然满 ⇒ 丢字节仍只记 `W70`; "取走必交付" = 终态账
                                        //        闭合 G9e); 读侧语义/两条工具恒等式不变。
                                        //      · 同批修正 (复核轮 F2/F3): ① `up_req` 并入 `rst_n`
                                        //        (复位窗"取走但永不交付"通道**结构性关闭**);
                                        //        ② clr 拍 `pop &&= !clr` ⇒ **clr 拍 dn 侧不交付**
                                        //        (本模块自足的 clr 语义, 不再靠下游关门)。
                                        //      依据 = 板级 `0x22` 的 D4 后果链 + 复核轮
                                        //      (`_proj_10g/notes/p9_uram_20261013/
                                        //      {REPORT,REVIEW,FIX_REPORT}.md`)。
                                        //      几何**不变** (仍 **71 字 / 0x14C**) ⇒ 读侧只需
                                        //      `EXPECT_BID` **0x23 → 0x24** (已同批落盘:
                                        //      `apply_readside_bid1c.py --bid 0x24` = 24 处 /
                                        //      14 文件, 阶段 ⑨)。
                                        //      门 = 单元门 real **PASS_ALL (59 判据 / 0 FAIL)** +
                                        //      **12 突变臂全捕获** + **2 守卫臂** (guard_rogue
                                        //      GUARD-FIRED / mut_guard_off BLIND-CAUGHT);
                                        //      p6e 真 wrapper 全链 real `PASS_ALL` —— **含
                                        //      `P9-B-3d`/`P9-B-3h` 双边账** (弹性上界预算 35840 B,
                                        //      实测吸收 34904 B 与结构性账逐字吻合, 上界腿精确闭合)。
                                        //      ⚠️ 构建清单同批 **+1 行导入**
                                        //      (`board/build_p7b_ku5p.tcl` 的 `rtl/mir_uram_fifo.v`)
                                        //      —— 缺这一行新件就是黑盒 (URAM288 不推断)。
                                        //      ⛔ 回退点 = 烧 0x23 归档位流 (`066a3923…3126`) /
                                        //      `git revert` 本轮提交; 0x23 无板内缓冲。
                                        //      历史链: 0x23 = P9 D4 clr 口径修正 (71 字 / 0x14C) /
                                        //      0x22 = P9 XDMA MM→AXIS (71 字 / 0x14C) /
                                        //      0x21 = P8-STG 16 B 弹性暂存 (71 字 / 0x14C) /
                                        //      0x20 = 镜像采集侧 8 B/拍修复 (71 字 / 0x14C) /
                                        //      0x1F = M1 载荷镜像窗 (71 字 / 0x14C) /
                                        //      0x1E = snd_wnd 写入守卫 / 0x1D = persist 刀 /
                                        //      0x1C = 缺陷刀 / 0x1B = 已分配、从未构建 /
                                        //      0x1A = 构建 F (70 字窗口)。
                                        //   ---- (以下为历史, 逐字保留) ----
                                        //   ⭐ 上一版 (2026-10-12): **0x22 → 0x23**。
                                        //      0x23 内容 = **P9 D4 clr 口径修正** (AXIS C2H 成形器的
                                        //      **停流/`clr` 语义按板级证据改口径** —— 单点行为刀,
                                        //      不是接口改造):
                                        //      · `rtl/axis_c2h_stream.v` 的 `clr` = **窗口边界 ⇒ 丢弃**
                                        //        (`stop = (!cap_en) || (!en)`, **不含 clr**;
                                        //        `wire clr_drop = clr` 三处用: b 块清 / 槽块清 /
                                        //        `dma_req` 门 ⇒ clr 拍**不取数**); `dma_words` 归零。
                                        //      · 非 clr 停流 = **排空 + 静置 32 拍** (`QUIET_N`) 后
                                        //        **只发一拍短尾** (`mv_last` 只对非满拍置位;
                                        //        整拍恒 `tlast=0`) ⇒ 一个停流事件只产生一个包尾。
                                        //      依据 = 板级 0x22 实测 (`_proj_10g/notes/
                                        //      p9_board_0x22_20261011/runs/D4_BOUNDARY.txt`): 旧口径
                                        //      clr 把残拍作短拍送出 ⇒ **EOP 早关描述符** ⇒ 宿主首块
                                        //      [8,4096) 全零 + 尾截 8,176 B + 第二次 read 超时 10 s
                                        //      (内容无损: 偏移 ≥4096 处 0 失配)。
                                        //      几何**不变** (仍 **71 字 / 0x14C**) ⇒ 读侧只需
                                        //      `EXPECT_BID` **0x22 → 0x23** (已同批落盘:
                                        //      `apply_readside_bid1c.py --bid 0x23` = 24 处 /
                                        //      14 文件, 阶段 ⑧)。
                                        //      门 = 新件单元门 real **PASS_ALL (100/0)** + **12 突变臂
                                        //      全捕获** (红灯面两两不相等; ⭐ `mut_clrdrop` = "clr 改回
                                        //      发残拍" = 板级那条缺陷形态, 被 G7g/G7x 抓住); p6e 真
                                        //      wrapper 全链 real **PASS_ALL (143/0)** + 旧口径 RTL
                                        //      排练 **8 红全落新判据**。
                                        //      ⛔ 回退点 = 烧 0x22 归档位流 (`c2e48a69…635a`) /
                                        //      `git revert 2b6b031`; 0x22 位流的 clr 语义与本源
                                        //      **不同** (板级件为准)。
                                        //      EDA 权威 = `_proj_10g/notes/p9_axis_impl_20261011/
                                        //      FIX_REPORT.md` + `FIX_REPORT2.md`。
                                        //      历史链: 0x22 = P9 XDMA MM→AXIS (71 字 / 0x14C) /
                                        //      0x21 = P8-STG 16 B 弹性暂存 (71 字 / 0x14C) /
                                        //      0x20 = 镜像采集侧 8 B/拍修复 (71 字 / 0x14C) /
                                        //      0x1F = M1 载荷镜像窗 (71 字 / 0x14C) /
                                        //      0x1E = snd_wnd 写入守卫 / 0x1D = persist 刀 /
                                        //      0x1C = 缺陷刀 / 0x1B = 已分配、从未构建 /
                                        //      0x1A = 构建 F (70 字窗口)。
                                        //   ---- (以下为历史, 逐字保留) ----
                                        //   ⭐ 上一版 (2026-10-11): **0x21 → 0x22**。
                                        //      0x22 内容 = **P9 XDMA 用户接口 AXI4-MM → AXI4-Stream**
                                        //      (产品级接口改造, 不是单点修复):
                                        //      · 新件 `rtl/axis_c2h_stream.v` (C2H AXIS 成形器):
                                        //        上游 aux 合同**一字不改**; 2 grant = 16 B =
                                        //        **1 个 128 位拍** (`tdata = {g2,g1}`); `tkeep`
                                        //        非末拍 `FFFF` / 短末拍 `00FF` (PG195 p.27);
                                        //        `tlast` **方案 A** (恒 0 + 停流 flush);
                                        //        计数点 = **上游 aux 口取走** (`dma_gnt`,
                                        //        每 grant +2); 丢字节口径 = **无容量不拉
                                        //        `dma_req`** ⇒ 无新计数器, 丢字节仍只记 `W70`。
                                        //      · `board/wrapper_p4.v`: 35 根 `m_axi_*` →
                                        //        **10 根 AXIS**; 真支 = `u_mir_axis`;
                                        //        两个 ¬ 支 = AXIS **常量表**;
                                        //        XDMA 例化端口表 **75 → 50**。
                                        //      · `board/build_p7b_ku5p.tcl`: XDMA 配置增量
                                        //        **恰好 1 行** (`CONFIG.xdma_axi_intf_mm`) +
                                        //        两层日志牙 (`19-3461`/`19-3438` 升格 ERROR +
                                        //        消息文本扫描) + 13 项回读 + 生成产物 6 参数 +
                                        //        与两份**冻结参照转储**逐行 diff; 文件清单
                                        //        −3 个 MM 件 + 新件。
                                        //      · `_proj_pcie/rtl/axi_regs.v`: `MIR_STATUS.ver`
                                        //        **3 → 4** (位域/地址表 **0 改动**)。
                                        //      几何**不变** (仍 **71 字 / 0x14C**) ⇒ 读侧只需
                                        //      `EXPECT_BID` **0x21 → 0x22** (已同批落盘:
                                        //      `apply_readside_bid1c.py --bid 0x22` = 24 处 /
                                        //      14 文件, 阶段 ⑦)。
                                        //      门 = 新件单元门 `PASS_ALL` + **7 突变臂全捕获**
                                        //      (红灯面互不相同); p6e 真 wrapper 全链 `PASS_ALL`
                                        //      (0 FAIL); counters / mirror / ring `PASS_ALL`;
                                        //      lint (¬DP) OK。
                                        //      synth 检查点 (pre-place): LUT **−616** /
                                        //      FF **−1,201** / BRAM **−4**; `u_mir_axis`
                                        //      top200 **0 命中**, 定向锥 FROM ≥ **+1.531** /
                                        //      TO ≥ **+2.120**。
                                        //      ⛔ 回退点 = 烧 0x21 归档位流
                                        //      (`fbb6fca8…892c`) / `git revert 173b18d`;
                                        //      **不在同一 wrapper 里并存两套端口表**。
                                        //      EDA 权威 = `_proj_10g/notes/p8_axis_conf_20261011/
                                        //      CONF.md`; 实施 = `_proj_10g/notes/
                                        //      p9_axis_impl_20261011/IMPL_REPORT.md`。
                                        //      历史链: 0x21 = P8-STG 16 B 弹性暂存 (71 字 / 0x14C) /
                                        //      0x20 = 镜像采集侧 8 B/拍修复 (71 字 / 0x14C) /
                                        //      0x1F = M1 载荷镜像窗 (71 字 / 0x14C) /
                                        //      0x1E = snd_wnd 写入守卫 / 0x1D = persist 刀 /
                                        //      0x1C = 缺陷刀 / 0x1B = 已分配、从未构建 /
                                        //      0x1A = 构建 F (70 字窗口)。
                                        //   ---- (以下为历史, 逐字保留) ----
                                        //   ⭐ 上一版 (2026-10-11): **0x20 → 0x21**。
                                        //      0x21 内容 = **P8-STG 镜像采集侧 16 B 字节粒度弹性暂存**:
                                        //      `rtl/app_rx_mirror.v` 采集侧 8 B 单槽 → **16 B 暂存**
                                        //      (`stg_data[127:0]` + `stg_cnt[4:0]`): 每拍从头部搬
                                        //      `min(8 − acc_cnt, stg_cnt)` 进累加器、当拍源拍顶 `n_b`
                                        //      字节**追加到尾部** (`admit ⇔ keep + n_b ≤ 16`) ⇒
                                        //      **任意相位可续接**。
                                        //      **端口表 0 增删** ⇒ 本文件的 M1 接线**无需改**
                                        //      (本轮只动这一行 BID + 本注释块)。
                                        //      ⚠️ 成因 (位流 0x20 的板级 A/B, `9ad13da`): 旧 8 B
                                        //      单槽对**相位 ≠ 0** 的帧内密集源**恒丢 49.883%**
                                        //      (臂 B 抓取流与逐拍模型逐字节全等)。
                                        //      门 = 单元门 real `PASS_ALL` + 新增 **G15–G20** +
                                        //      **7/7 突变臂各有牙** (`sim/p7b_mir/`); 环门
                                        //      `tb_mir_dma` 45 checks / p6e 全链 **0 值改**;
                                        //      synth 检查点 **+432 LUT / +67 FF** (DP synth 面
                                        //      −0.371 → −0.377, 新锥 **0 个**进 DP 前 20)。
                                        //      ✅ 窗口字长/未实现地址**不变** (仍 **71 字 / 0x14C**)
                                        //      ⇒ 读侧只需 `EXPECT_BID` **0x20 → 0x21** (已同批落盘:
                                        //      `apply_readside_bid1c.py --bid 0x21` = 24 处 / 14 文件)。
                                        //      ⛔ 回退点 = 回滚本刀提交 (**`889cd28`**, 源码面;
                                        //      `rtl/app_rx_mirror.v` 单文件 +149/−56);
                                        //      M1 的 `MIR_CTRL[0] = cap_en = 0` 仍可关掉整个镜像窗。
                                        //      ⚠️ 口径位移: 残余项 = `acc_cnt_r + stg_cnt`
                                        //      (工具 `p7b_mir_dump.cpp` 不建该恒等式 ⇒ **工具侧 0 改动**)。
                                        //      设计 / 门 / synth 检查点 = `_proj_10g/notes/
                                        //      p8_mir_stg_20261011/IMPL_REPORT.md`。
                                        //      历史链: 0x20 = 镜像采集侧 8 B/拍修复 (71 字 / 0x14C) /
                                        //      0x1F = M1 载荷镜像窗 (71 字 / 0x14C) /
                                        //      0x1E = snd_wnd 写入守卫 / 0x1D = persist 刀 /
                                        //      0x1C = 缺陷刀 / 0x1B = 已分配、从未构建 /
                                        //      0x1A = 构建 F (70 字窗口)。
                                        //   ---- (以下为历史, 逐字保留) ----
                                        //   ⭐ 上一版 (2026-10-11): **0x1F → 0x20**。
                                        //      0x20 内容 = **P8 镜像采集侧 8 B/拍修复** (结构吞吐类):
                                        //      `rtl/app_rx_mirror.v` 写口 32 → **64 位** (一拍吸收 0..8 B)
                                        //      + 读侧 **64→2×32 拆分 (stash)** + DMA 口改 **2 逻字/拍**;
                                        //      `rtl/mir_dma_ring.v` 环写口 32 → **64 位**;
                                        //      同批第二修复 = 写门并入 `cap_on` (冻结期不写, 防"被握住的
                                        //      字"被反复写入 —— 板级**未观测到**该序列, 登记为同族潜伏修复)。
                                        //      ⚠️ 成因 (位流 0x1F 的板级三条独立签名): 源一拍吐 8 B 而
                                        //      写口只有 4 B/拍 ⇒ 对 8 B/拍连续源**恒丢 50%**
                                        //      (丢字 = 采集量一半 / 偶数组全收奇数组全丢 /
                                        //      `first_mismatch` 恒 8)。
                                        //      ✅ 窗口字长/未实现地址**不变** (仍 **71 字 / 0x14C**)
                                        //      ⇒ 读侧只需 `EXPECT_BID` **0x1F → 0x20** (已同批落盘:
                                        //      `apply_readside_bid1c.py --bid 0x20` = 24 处 / 14 文件)。
                                        //      ⛔ 回退点 = 回滚本刀提交 (**`193f06a`**, 源码面);
                                        //      M1 的 `MIR_CTRL[0] = cap_en = 0` 仍可关掉整个镜像窗。
                                        //      设计 / 门 / synth 检查点 = `_proj_10g/notes/
                                        //      p8_mir8b_impl_20261011/REPORT.md`。
                                        //      历史链: 0x1F = M1 载荷镜像窗 (71 字 / 0x14C) /
                                        //      0x1E = snd_wnd 写入守卫 / 0x1D = persist 刀 /
                                        //      0x1C = 缺陷刀 / 0x1B = 已分配、从未构建 /
                                        //      0x1A = 构建 F (70 字窗口)。
                                        //   ---- (以下为历史, 逐字保留) ----
                                        //   ⭐ 上一版 (2026-10-11): **0x1E → 0x1F**。
                                        //      0x1F 内容 = **M1 载荷镜像窗** (UDP/TCP **`src_sel`** 双源;
                                        //      tap = app RX 口 → XOR 0xA5 → 异步 FIFO → `axi_regs`
                                        //      新读口) + **C2H DMA 环** (`rtl/mir_dma_ring.v`)
                                        //      + **H2C 丢弃从机** (`rtl/aximm_h2c_discard.v`)。
                                        //      模块五件套 = `rtl/app_rx_mirror.v` / `rtl/aximm_c2h_win.v` /
                                        //      `rtl/mir_dma_ring.v` / `rtl/aximm_h2c_discard.v` +
                                        //      `_proj_pcie/rtl/axi_regs.v` 的 MIR 寄存器组;
                                        //      顶层 = 本文件 M1 块 + `m_axi` 双通道接线。
                                        //      ⚠️ 窗口字长随之 70 → **71** (W70 =
                                        //      `app_rx_mirror.drop_bytes`); 未实现地址 0x138 →
                                        //      **0x14C** (末寄存器 = `MIR_DMA_CNT` @0x148)。
                                        //      ⛔ 回退点 = **运行期写 `MIR_CTRL[0] = cap_en = 0`**
                                        //      (复位默认即 0 = 关; 不需重烧), 或回滚 M1 提交 (源码面)。
                                        //      历史链: 0x1E = snd_wnd 写入守卫 / 0x1D = persist 刀
                                        //      (发送侧零窗探询 + P-1 修复) / 0x1C = 缺陷刀
                                        //      (RETXHI-GHOST 修复) / 0x1B = 已分配、从未构建
                                        //      (原定 persist) / 0x1A = 构建 F (70 字窗口)。
                                        //   ---- (以下为历史, 逐字保留) ----
                                        //   ⭐ 上一版 (2026-10-11): **0x1D → 0x1E**。
                                        //      0x1E 内容 = **snd_wnd 写入守卫** (`rtl/tcp_rx.v`:
                                        //      `pend_wnd` 的置位门与值锁存**成对**按"可接受 ACK"门控
                                        //      —— 谓词 `ackok_l` = `ack_ok` 锁存, 含等号 ⇒ 零推进的
                                        //      窗口更新 ACK 放行 = 零窗恢复必需; RFC 793 p.72;
                                        //      新参数 `SNDWND_GUARD = 1'b1` = 修后 (0 = 遗留行为,
                                        //      仅 A/B); 提交 = cherry-pick `a38d4a4`。
                                        //      门证据 = `sim/p3sim_sw/` **四臂全绿**: FIXED 全 PASS /
                                        //      LEGACY `XFAIL-REPRODUCED` (缺陷复现) / MUTANT 腿 B1
                                        //      红 (守卫谓词换 `ack_adv_l` ⇒ 零窗恢复被打死) /
                                        //      DROPA 腿 A 红 ("帧被收下"承重件有牙);
                                        //      `logs/gate_stdout.txt` 尾逐字 `SNDWND-GATE: PASS`。
                                        //      ⛔ 回退点 = `rtl/tcp_rx.v` 的 `SNDWND_GUARD` 置 0
                                        //      (或回滚提交 `a38d4a4`)。
                                        //      ⚠️ 窗口字长/未实现地址**不变** (仍 70 字 / `0x138`)
                                        //      ⇒ 读侧只需 `EXPECT_BID` **0x1D → 0x1E** (本轮**不做**,
                                        //      TL 另派; 本刀未触碰任何读侧文件)。
                                        //      历史链: 0x1D = persist 刀 (发送侧零窗探询 + P-1 修复) /
                                        //      0x1C = 缺陷刀 (RETXHI-GHOST 修复) / 0x1B =
                                        //      已分配、从未构建 (原定 persist) / 0x1A = 构建 F (70 字窗口)。
                                        //   ---- (以下为历史, 逐字保留) ----
                                        //   ⭐ 上一版 (2026-10-11): **0x1C → 0x1D**。
                                        //      0x1D 内容 = **persist 刀** (发送侧零窗探询; RFC 1122
                                        //      §4.2.2.17 MUST-36): 唯一功能改动 = 上面 `u_tcp_tx`
                                        //      例化的 `.PERSIST_EN(1'b0) → 1'b1` (0x1C 版为"可证惰性"
                                        //      的关态) + 已入库的 **P-1 修复** (`rtl/tcp_tx_frame.v`;
                                        //      证据 = `_proj_10g/notes/p7b_persist_impl_review_20261011/`)。
                                        //      ⚠️ 窗口字长/未实现地址**不变** (仍 70 字 / `0x138`)
                                        //      ⇒ 读侧只需 `EXPECT_BID` **0x1C → 0x1D** (本轮**不做**,
                                        //      TL 另派; 本刀未触碰任何读侧文件)。
                                        //      历史链: 0x1C = 缺陷刀 (RETXHI-GHOST 修复) / 0x1B =
                                        //      已分配、从未构建 (原定 persist) / 0x1A = 构建 F (70 字窗口)。
                                        //   ---- (以下为历史, 逐字保留) ----
                                        //   ⭐ 上一版 (2026-10-10 深夜): **0x1A → 0x1C** (改判)。
                                        //      改判理由: `0x1B` 是 persist 实施阶段 1 (`fd671b6`)
                                        //      分配**给 persist 刀**的 (其内容 = 把上面 u_tcp_tx
                                        //      的 `.PERSIST_EN` 打开成 `1'b1`) ⇒ 本版 (persist **关**
                                        //      + 缺陷修复) **不能沿用 `0x1B`** —— 否则会改变该 BID
                                        //      的既定含义。**⇒ 缺陷刀 = `0x1C`; persist 刀留给
                                        //      `0x1D`; `0x1B` 记为"已分配、从未构建"。**
                                        //      0x1C 内容 = **重放越界缺陷修复** (RETXHI-GHOST; 设计件
                                        //      `_proj_10g/notes/P7B_RETXHI_GHOST_DESIGN.md`):
                                        //      `whi_r`/`ring_hi` 高水位 + `ring_ovf` 钳位 + `ring_restore`
                                        //      收尾恢复写 (4 写源 mux); **两分支镜像**
                                        //      (`rtl/tcp_tx_frame.v`: OVL 支 `whi_r` `:491` /
                                        //       `ring_restore` `:795`; else 支 `:1594` / `:1690`)。
                                        //      ⚠️ 窗口字长/未实现地址**不变** (仍 70 字 / `0x138`)
                                        //      ⇒ 读侧 `EXPECT_BID` 需从 0x1A 同步到 **0x1C**
                                        //      (本刀**未**触碰任何读侧文件 —— 读侧同步待下一步)。
                                        //   26 = **P7B 构建 F** (2026-10-10): 快照 67 → **70 字**
                                        //        (三个**纯观测**仪器: W67 = `tcp_tx_frame.stat_winstall_cap`
                                        //         (板帽侧等窗拍数; 只需一个 16 位比较 —— `win_wnd_eff` 本来
                                        //         就是 `min(snd_wnd, WIN_CAP)` 且已是该模块输入端口) /
                                        //         W68 = `tcp_rx.stat_ack_adv` (推进 `snd_una` 的 ACK 事件数;
                                        //         谓词与 `tcp_rx.v:551` 逐字同款 —— 那里已存在) /
                                        //         W69 = `tcp_tx_frame.o_win_at_winstall` (最近一次等窗拍的
                                        //         `{win_inflight, win_wnd_eff}` 锁存)。
                                        //         设计件 = `_proj_10g/notes/P7B_L_INSTRUMENT_DESIGN.md` §2。
                                        //         ⚠️ 三个字**全部纯观测**: 不接进任何功能路径、不改任何门的判据
                                        //         (唯一的结构性新逻辑 = 一个 16 位比较 + 三处计数器 CE + 1 个
                                        //         32 位锁存)。⚠️ W69 的读法边界 = **仅当同窗 ΔW66 > 0 时有效**。
                                        //        RTL 改动 = ①`rtl/tcp_tx_frame.v`: 两个新 output + 两分支各一处
                                        //         谓词/计数/锁存 + 复位 (计数块在两个 ifdef 分支里都出现 = 2 次,
                                        //         `check_window.py` 判据 12 静态数这一项) ②`rtl/tcp_rx.v`: 一个新
                                        //         output + 一处谓词线 + 一处计数 + 一处复位。
                                        //        ⚠️ 未实现地址随之 0x12C → **0x138** (word 78);
                                        //        验收脚本/取数器的 NW 与 UNIMPL_ADDR 必须跟着改
                                        //        (`SNAP_WORDS=70 UNIMPL_ADDR=0x138 EXPECT_BID=0x1A`)。
                                        //   ---- (以下为历史, 逐字保留) ----
                                        //   24 = **P7B-A7 (构建 D)** (2026-10-10): 快照 65 → **66 字**
                                        //        (W65 = `mac_tx_10g.stat_tx_idle` —— 新增的**线占空
                                        //        计数器**: S_IDLE 拍数; 动机 = `P = ΔW43/ΔW20` 是
                                        //        恒等式, 板侧此前无"线被占用"的直接量) + `rtl/
                                        //        tcp_tx_frame.v` 的 **R-1「T+2 重定时」**(控制帧两个
                                        //        校验和改从**已寄存的 ctrl_* 字段**复算、装载拍 +1;
                                        //        值逐位不变; 打掉 `ctrl_tcpcsum_reg[*]/D` 那条
                                        //        六档全中的 DP 域 WNS 宿) + `.TX_TAILCARRY(1'b1)
                                        //        → **1'b0**` (构建 C 板级结论 = 零收益 (−0.104%)
                                        //        却吃 WNS +0.021 → +0.006 ⇒ 退回; `rtl/app_pattern.v`
                                        //        的参数与实现**一字未动**) + **BID 注释链**。
                                        //        ⚠️ 未实现地址随之 0x124 → **0x128** (word 74);
                                        //        验收脚本/取数器的 NW 与 UNIMPL_ADDR 必须跟着改
                                        //        (`SNAP_WORDS=66 UNIMPL_ADDR=0x128 EXPECT_BID=0x18`)。
                                        //   23 = **P7B-GAP9-TX** (2026-10-10): 快照 63 → **65 字**
                                        //        (W63 = `app_pattern.stat_frmwait_cyc`,
                                        //         W64 = `app_pattern.stat_bp_cyc`) —— 两个**停滞计数器**
                                        //        (把 P 里 "窗口/信用停顿" 与 "帧器背压" 分离; 设计件
                                        //        = `_proj_10g/notes/P7B_GAP9_TX_RECALC.md` §D)。
                                        //        ⚠️ 未实现地址随之 0x11C → **0x124** (word 73);
                                        //        验收脚本/取数器的 NW 与 UNIMPL_ADDR 必须跟着改
                                        //        (`SNAP_WORDS=65 UNIMPL_ADDR=0x124`)。
                                        //        RTL 改动 = ①`rtl/app_pattern.v` 新增参数
                                        //        `TX_TAILCARRY` (默认 1'b0 ⇒ 既有例化逐位不变;
                                        //        本构建在 app 例化点传 1'b1 = 尾字 carry: 尾字用整字网
                                        //        1 拍出, 未用字节跨帧续用 ⇒ app 单独 190 → **186 拍/帧**;
                                        //        等价锚 = `sim/p7b_stagec_tx_regress/frozen/
                                        //        app_pattern_rev0e804099.v`, 门 = `sim/p7b_longsend/
                                        //        run_tailcarry_gate.bat`) ②`rtl/app_pattern.v` 新增两个
                                        //        输出端口 (纯观测, 不驱动控制) ③本文件: 快照 63→65 字 +
                                        //        `SNAP_P7BDP_NW` 24→26 + 两个新槽 (24/25) + 把 1'b1 传进
                                        //        app 的 `.TX_TAILCARRY`。
                                        //        ⛔ 本刀**未碰** `rtl/tcp_tx_frame.v` / `tcb` / `app_ctrl` /
                                        //        `retx_ram` / `tx_arb` (DP 域余量不到 1% ⇒ 单一构建收口)。
                                        //    1 = 最小版 / 2 = 合体版 8 字 / 3 = 合体版 16 字
                                        //    4 = 合体版 24 字 (+ W16-W23 慢路径健康位)
                                        //    5 = P6b 双时钟域 32 字 (W24-W31 跨域锚点)
                                        //    6 = **P6b + F4 修复**: 36 字 (W32-W35 = F4 的 4 个新计数器)
                                        //    7 = **P7b**: 51 字 (W36-W50), 五束
                                        //        (snap_seq 的 FE14+DP22 + p7bfe3 + p7bdp12 + tx4)
                                        //    8 = **P7B-BIZ**: 61 字 (W51-W60: 业务观测面 + 重传会话定性 +
                                        //        慢路径两个拒写守卫)
                                        //        ⚠️ 本项由 TL 在本轮**统一合体构建**时自增
                                        //        (本轮三路 agent 共改本文件 ⇒ 只在合体时改一次)
                                        //    9 = **P7B-WU 收尾**: 63 字 (W61 = app_ctrl.stat_wu,
                                        //        W62 = app_ctrl.rx_occ_bytes —— wu 机理观测)
                                        //        ⚠️ 未实现地址随之 0x114 → **0x11C** (word 71);
                                        //        验收脚本/取数器的 NW 与 EXPECT_BID 必须跟着改
                                        //   10 = **P7b Stage C**: 63 字**不变** (窗口一字未动),
                                        //        仅身份自增 —— RTL 改动 = `rtl/tcp_tx_frame.v` 的
                                        //        乒乓分支 (宏 `TCP_TX_OVL`, 构建脚本 2026-10-07 起打开)
                                        //        + `rtl/app_pattern.v` 的 A2. 本项按 **#55** 纪律 bump:
                                        //        此前 Build 1/Build 2 都是 9 ⇒ 板级身份门分不出两版
                                        //        ⚠️ 同上: `TCP_TX_OVL` 关掉**不等于** HEAD —— F1 的 8 行
                                        //        修复落在**默认分支**里 (`P7B_STAGEC_TX_REGRESSION.md`)
                                        //   11 = **P7B-RETXFIX** (2026-10-07): 63 字**不变**,
                                        //        仅身份自增。RTL 改动 = `rtl/tcp_tx_frame.v` 乒乓分支
                                        //        (宏 `TCP_TX_OVL`) 的重放预算 `RETX_SPAN=3` +
                                        //        收尾跳写 `replay_jump` (snd_nxt := retx_hi) +
                                        //        `rtl/tcp_rx.v` 的重武装纪律 (授权拍不再复位
                                        //        in_retx/dup_cnt; 解锁只由推进 ACK) ——
                                        //        修 dup-ACK 自持重放环 (Stage C 下行退化)。
                                        //        ⚠️ **默认分支拷贝保持 HEAD 语义** (只修 OVL 支;
                                        //        裁定与理由见 `P7B_RETXFIX.md` §1)。
                                        //   12 = **P7B-RETXFIX r2** (2026-10-07, 板级 A/B 后的
                                        //        修复-之-修复): OVL 支一字未动 (预算 RETX_SPAN=3
                                        //        + 跳写); **回退 `rtl/tcp_rx.v` 的重武装纪律**
                                        //        (Build 11 板级实测: 该纪律吞掉对端真 dup-ACK ⇒
                                        //        每孔一次 100 ms RTO 停摆; 预算 K=3 自身已足够
                                        //        破环 — 重放自身重复段 ≤ K-1=2 < 阈值 3)。
                                        //        ⚠️ tcp_rx 回退后, 默认构建与 HEAD **逐字节等价**
                                        //        (tcp_tx_frame.v 的默认分支本就未动) ⇒ r2 位流
                                        //        与 Build 11 的差异只在 OVL 支的语义面 + BID。
                                        //        ⛔ 本句只描述 r2; r4 (下一块) 已恢复纪律 ⇒
                                        //        最终修订的默认构建**不再等价** (见
                                        //        `P7B_RETXFIX.md` 顶部独立验收订正块 #3)。
                                        //   13 = **P7B-RETXFIX r3** (2026-10-07, r2 板级崩坏后):
                                        //        `RETX_SPAN` 3 → **2**。r2 实测 K=3 在"伪 dup-ACK
                                        //        触发、全 K 帧皆重复"支上恰在临界 (A' = A+K-3 = A
                                        //        ⇒ 无限链: 205 会话/连接 / 1.85× / 3 Mbps);
                                        //        K=2 ⇒ A' = A−1 衰减终止 (构造性证书)。
                                        //        其余一字未动。
                                        //   14 = **P7B-RETXFIX r4** (2026-10-07, 板级四轮后定版):
                                        //        ① 恢复 `rtl/tcp_rx.v` 的重武装纪律 (r2/r3 撤纪律
                                        //           实测出**板级载荷失配** 1.77 MB / 60 KB, 且
                                        //           r1 纪律在 = 三轮 0 失配可复现 ⇒ 纪律不可省);
                                        //        ② `RETX_SPAN` 回 3 (dup 触发会话用);
                                        //        ③ 新增 `replay_full`: **RTO 触发的会话恢复
                                        //           全窗重放** (不受预算) —— 吸收纪律的代价
                                        //           (会话期吞对端 dup 批 ⇒ 该孔等 RTO; 全窗
                                        //           一次 RTO 修好, 停摆 200→≤100 ms)。
                                        //        ⚠️ 判据分层: dup 路径 = K=3+纪律; RTO 路径 =
                                        //        全窗 (计时器驱动, 不能自持)。
                                        //   15 = **P7B-RETXFIX r5** (2026-10-07, 独立验收后):
                                        //        仅 `DP_156MHZ` 分支 `RTO_LIM` 61035→**12207**
                                        //        (≈100→20 ms)。依据 = 验收 ~20×100.0 ms 停摆
                                        //        (= 本参数量子) + §3.9 逐帧溯源 (RTO 全窗
                                        //        每次修好, 唯一代价=等待时长)。⚠️ 125MHz 分支
                                        //        逐字不动 ⇒ 1G 构建/矩阵门编译面不变。
                                        //   16 = **P7B-RETXFIX r6 (L-A)** (2026-10-08):
                                        //        ack_seen 数据启动门 —— 对端首个 ACK 之前
                                        //        不放行 app 数据 (tcp_tx_frame OVL 支的
                                        //        tx_blk_sid 并进 `~acks_ok`; 位图在 wrapper:
                                        //        置位 = tcp_rx.ack_obs, 清位 = cfg ADD 事件)。
                                        //        依据 = r5 板级定案: 板在 SYN-ACK 前发数据
                                        //        (滑出 8–19 帧/连) 被 SYN_SENT 对端静默丢弃
                                        //        ⇒ 建连初始洞 ⇒ 22/30 连各付一次 20 ms RTO。
                                        //        ⚠️ 默认分支 (宏外) 本刀不生效。
                                        //   17 = **P7B-RETXFIX r6-fix** (2026-10-08):
                                        //        tcp_rx 补第三个 ack_obs 置位源 `ackok_l`
                                        //        (帧内 ACK ∈ [snd_una, ack_hi] 的锁存)。
                                        //        ⚠️ BID 0x10 是**已上板的缺陷构建**: 门锁数据
                                        //        ⇒ snd_nxt==snd_una ⇒ 握手完成 ACK (零推进)
                                        //        被 dup_ack 的"有在飞"守卫挡掉 ⇒ ack_seen
                                        //        永不置位 ⇒ 板级实测 30 连零数据死锁
                                        //        (3 跑确定性)。r5 不可见 = 数据已在飞。
                                        //   18 = **P7B-LONGFLOW** (2026-10-09): 63 字**不变**,
                                        //        仅身份自增 + `app_pattern` 例化点的 `.TX_BYTES`
                                        //        `32'd1048576` → `32'h7FFFFFFF` (L1 臂 = ≈1.82 s
                                        //        连续流; **零逻辑改动** —— 该参数只进常量装载与
                                        //        常量比较, 依据见 `P7B_LONGFLOW_DESIGN.md`
                                        //        §2.1/§7.2-4)。⚠️ 本 wrapper 也被
                                        //        `build_p6b_*`/`build_p6e_*` 复用 (它们同样定义
                                        //        `APP_MODE`) ⇒ 用旧脚本重建会拿到长流参数
                                        //        (本刀**唯一的外溢面**; 设计件 §7.1 已登记)。
                                        //   19 = **P7B-LONGFLOW S1** (2026-10-09): 常量阶梯第一档
                                        //        `.TX_BYTES = 32'h00FFFFFF` (2^24 = 16 MiB ≈ 14.2 ms)。
                                        //        判 = 三类失败端点 0/0/0 (WNS +0.016); 档读数 =
                                        //        `_proj_10g/notes/p7b_build_longflow/S1/READINGS.txt`。
                                        //        ⚠️ 随后**换目标**为"找最长合格档" (准则未放宽)。
                                        //   20 = **P7B-LONGFLOW S2** (2026-10-09): 常量阶梯第二档
                                        //        `.TX_BYTES = 32'h03FFFFFF` (2^26 = 64 MiB ≈ 57 ms);
                                        //        WNS +0.052, 0/0/0 (合格)。
                                        //   21 = **P7B-LONGFLOW S3** (2026-10-09): 常量阶梯第三档
                                        //        `.TX_BYTES = 32'h0FFFFFFF` (2^28 = 256 MiB ≈ 227 ms);
                                        //        WNS +0.052, 0/0/0 (合格) ⇒ **本阶梯最长合格档 = 选定档**;
                                        //        位流 sha256 `492c3579…dc42c` / SW_CRC `7eab4107`。
                                        //        ⚠️ 2^29/2^30 未跑 ⇒ "最长"只限阶梯内 (S4=2^31 已知负)。
                                        //   22 = **P7B-LONGSEND** (2026-10-09): 63 字**不变**, 仅身份自增。
                                        //        RTL 改动 = ①`rtl/app_pattern.v` 新增参数
                                        //        `TX_CONTINUOUS` (默认 1'b0 ⇒ 既有例化逐位不变;
                                        //        本构建在 app 例化点传 1'b1) + 两处重装载
                                        //        (设计件坐标 `:688-690`/`:736-738` 改用 `remain_nxt`,
                                        //        终结判据 `:676` 加 `!CONT_OK` —— 行号按设计件原文,
                                        //        改后实际落在 `:703-711`/`:755-760`/`:691`) ②`WIN_CAP_5`
                                        //        `16'hBFFE → 16'hF000` (49150 → 61440 B)。
                                        //        设计件 = `_proj_10g/notes/P7B_LONGSEND_DESIGN.md`。
                                        //        ⚠️ 本构建 `done` 恒 0 / `close_req` 不置位 (常量关死);
                                        //        板级"还在发"只能看 W51/W52 在涨 (active 不在快照里)。
        .SNAP_NW    (SNAP_NW_P6E)       // 83 = 14+22 (snap_seq) + 3+(39-4)+5 (P7b 三束) + 4 (ch0 束; P11 P1)
                                        //   (历史: 76 = 加 p9 orphan 35→36 前; 构建 F 27→30; M1 30→31; P9 E12 31→35)
                                        //   ⚠️ 2026-10-10 (构建 F): 70 = 14+22 + 3+(30-4) + 5
                                        //      (P7B-GAP9-TX 24→26; 构建 E 26→27; 构建 F 27→30)。
                                        //   ⚠️ 2026-10-15 (P9 E12): 75 = 14+22 + 3+(35-4) + 5
                                        //      (M1 30→31; P9 E12 31→35 —— 4 个换流门计数器)。
                                        //   ⚠️ 2026-10-10 (P7B-A7): 原 65 / 末项 4 → **5**
                                        //   (tx 束加槽 4 = W65 线占空计数器)。
                                        //   ⚠️ 算式订正 (2026-10-07 二轮): 旧注 "14+22+3+24+4" = **67** ≠ 63。
                                        //   正确项数 = **26-4** (P7B-GAP9-TX 24→26): p7bdp 束有 26 个槽, 但槽 **2..5 不进窗口**
                                        //   (见上面 g_p7bdp 的 generate: 那四槽落 32'd0, 头部注释写明
                                        //   "槽 2..5: 由 tx 束装配") ⇒ 该束进窗口的是 22 项。
                                        //   ⚠️ 这是**继承的老毛病** (HEAD 那行写 "61 = 14+22 + 3+22+4 = 65"
                                        //   同样不成立), 本轮碰到这行就地订正。
                                        //   差值溯源: 上一代 (61 字) p7bdp 槽数 = 22 ⇒ 进窗口 18;
                                        //   WU 加 2 字 (W61/W62) ⇒ 槽数 24 ⇒ 进窗口 20;
                                        //   P7B-GAP9-TX 再加 2 字 (W63/W64) ⇒ 槽数 26 ⇒ 进窗口 22。
    ) u_pcie_regs (
        .clk            (pcie_axi_aclk),
        .rst_n          (pcie_axi_aresetn),
        .s_axil_awaddr  (pcie_awaddr), .s_axil_awprot (pcie_awprot),
        .s_axil_awvalid (pcie_awvalid),.s_axil_awready(pcie_awready),
        .s_axil_wdata   (pcie_wdata),  .s_axil_wstrb  (pcie_wstrb),
        .s_axil_wvalid  (pcie_wvalid), .s_axil_wready (pcie_wready),
        .s_axil_bresp   (pcie_bresp),  .s_axil_bvalid (pcie_bvalid),
        .s_axil_bready  (pcie_bready),
        .s_axil_araddr  (pcie_araddr), .s_axil_arprot (pcie_arprot),
        .s_axil_arvalid (pcie_arvalid),.s_axil_arready(pcie_arready),
        .s_axil_rdata   (pcie_rdata),  .s_axil_rresp  (pcie_rresp),
        .s_axil_rvalid  (pcie_rvalid), .s_axil_rready (pcie_rready),
        .hw_status      (pcie_hw_status),
        .scratch        (pcie_scratch),
        .wr_count       (pcie_wr_cnt),
        .decode_err     (pcie_decode_err),
        .snap_req       (snap_req),
        // ⚠️ P7b: busy/valid/din 三根都换成**五束**的合体版
        //   (snap_seq 的 FE+DP 两束 + 本轮新加的 p7bfe/p7bdp/tx 三束):
        //   · busy  = 合体 ⇒ 主机不会在任一束还在飞的时候重触发
        //   · valid = `snap_valid_all` ⇒ 五束本代全到齐才采 (否则读到 "**半代**快照")
        //   · din   = `snap_dout_all` (75 字, axi 域装配, 见采集段; WU 加 W61/W62, GAP9-TX 加 W63/W64,
        //             M1 加 W70, P9 E12 加 W71..W74)
        .snap_busy      (snap_busy),
        .snap_valid     (snap_valid_all),
        .snap_din       (snap_dout_all),
        // P6b: SNAP_STATUS 的两个新字段 (加位不改已有位 ⇒ 既有脚本的取位方式不受影响)
        .fe_state       (snap_fe_state),          // [5:3] = {fe_busy, fe_seen, fe_done}
        .locked_axi     (mmcm_locked_sr_axi[1]),  // [6]   = MMCM locked (axi 域同步版)
        // P1: [7] = 本代 ch0 束缺失/陈旧 (超时命中且无 valid); 逐代锁存在 axi_regs 内
        .ch0_snap_to    (ch0_snap_to),
        // ---- ⭐ M1: 载荷镜像窗 (¬(APP_MODE∧DP_156MHZ) 时上面接的是 tie-off 常量) ----
        .mir_level      (mir_level),
        .mir_empty      (mir_empty),
        .mir_dout       (mir_dout),
        .mir_any_drop   (mir_any_drop),
        .mir_pop        (mir_pop),               // 输出: 读=弹出 (与 !empty 同门)
        .mir_ctrl       (mir_ctrl),              // 输出: [0]=cap_en [1]=clr toggle [2]=src_sel
        .mir_dma_cnt    (mir_dma_cnt)            // ⭐ P9: aux 取走字数 → MIR_DMA_CNT (0x148; ¬ 支 = 0)
    );
`endif

`ifdef P7B_10G
`ifdef P7B_LAT
`ifdef APP_MODE
    // =====================================================================
    // P7b-LAT: RX 通路**分段延迟**探针 (P7B_LATENCY 专项)
    //   本体 = _proj_10g/p7b_lat/rtl/p7b_lat_top.v (头注释有完整设计说明)
    // ---------------------------------------------------------------------
    //  ⚠️ 本块**只在 `P7B_LAT 定义时才存在** ⇒ 不带它的构建 (含 P7b 现役构建
    //     build_p7b_ku5p.tcl) 的端口表与网表**逐位不变** (与 APP_MODE / PCIE_OBS
    //     的同一约定)。
    //  ⚠️ 纯观测: 本块**不驱动任何数据面信号**。唯一的输出到核的路径是 DRP 读
    //     (VIO 位 `drp_req` 默认 0 门控) —— 不开就一个字都不发。
    //  ⚠️ 依赖 APP_MODE (`u_udp_split` 只在那个分支里存在) —— 故三层 ifdef。
    //
    //  时间基 = 工程**已有**的两个自由计数器, 不新造:
    //     gmii_free (声明 :3056, FE = gmii_clk = rx_core_clk_1 = CDR 恢复钟)
    //     dp_free   (声明 :3080, DP = dp_clk 156.25MHz)
    //   两个计数器相位不同 ⇒ 靠 p7b_lat_top 的**后台标定乒乓**给出同刻的一对
    //   (cal_fe, cal_dp), 主机侧换算跨域段。见该文件头 §跨域标定。
    //
    //  分段观测点 (逐条带出处, 全部是**被接收**的拍 = tvalid && tready):
    //   (a)  PCS 边界   : XGMII 里出现 /S/ 的那个字 (lane 0..7 任一;
    //                     合同只允许 lane0/lane4, 本探针把"落哪个 lane"也记下来
    //                     以便判是不是异常)
    //                     判式: rx_mii_c_1[l] && rx_mii_d_1[8l +: 8] == 8'hFB
    //   (b)  MAC RX 出  : rxsrc_tvalid && rxsrc_tready && rxsrc_tuser
    //                     (mac_rx_10g 的 SOP 字被 u_rxcdc 接收 ⇒ 进入跨域 FIFO)
    //   (c1) vlan_strip : vs_tvalid && vs_tready && vs_tuser   (DP 域)
    //   (c)  classify   : s_tvalid && s_tready && s_tuser      (DP 域, slow 支)
    //   (cf) classify   : f_tvalid && f_tready && f_tuser      (DP 域, fast 支)
    //   (d)  app 队列   : u_udp_split.uf_commit_word
    //                     (rtl/udp_split.v:491 = "本帧最后一个载荷字写进 UDP
    //                      帧缓冲 **且**提交成功" ⇒ "整帧在 app 队列里备好")
    //   (d2) app 口可见 : app_udp_rx_tvalid && app_udp_rx_sof (旁证; 被消费者
    //                     的 tready 门控 ⇒ 单独列出, 不与 (d) 混报)
    //  帧长            : mac_rx_10g_last_len (= dbg_rx_last_len, 线上长度含 FCS)
    //                     ⚠️ 它是"最近一次交付帧"的长度 ⇒ 取数前后各快照一次,
    //                        两次相同才认 (单帧激励下必然如此)
    // =====================================================================
    // /S/ 检测: 组合, 8 lane 优先编码 (合同只允许 lane0/lane4, 其余 = 异常)
    reg  [3:0] lat_lane_a;
    reg        lat_sop_a;
    integer    lat_li;
    always @* begin
        lat_lane_a = 4'd15;
        lat_sop_a  = 1'b0;
        for (lat_li = 0; lat_li < 8; lat_li = lat_li + 1) begin
            if (!lat_sop_a && rx_mii_c_1[lat_li] && (rx_mii_d_1[8*lat_li +: 8] == 8'hFB)) begin
                lat_sop_a  = 1'b1;
                lat_lane_a = lat_li[3:0];
            end
        end
    end

    wire        lat_fe_evt_a  = lat_sop_a;
    wire        lat_fe_evt_b  = rxsrc_tvalid && rxsrc_tready && rxsrc_tuser;
    wire        lat_dp_evt_vs = vs_tvalid   && vs_tready   && vs_tuser;
    wire        lat_dp_evt_c  = s_tvalid    && s_tready    && s_tuser;
    wire        lat_dp_evt_cf = f_tvalid    && f_tready    && f_tuser;
    wire        lat_dp_evt_d  = u_udp_split.uf_commit_word;
    wire        lat_dp_evt_d2 = app_udp_rx_tvalid && app_udp_rx_sof;
    //   (e) 慢路径应用侧适配器入口 = udp_split 的**透传口** `srx_*` (契约 tready 恒 1)
    //       SOP = 整帧开始交给 slow_rx_adp; TLAST = **整帧交付完成**
    //       (对不可达 app UDP 队列的帧, 这是路径上最后一级"整帧交给应用侧"的点)
    wire        lat_dp_evt_e  = srx_tvalid && srx_tready && srx_tuser;
    wire        lat_dp_evt_e2 = srx_tvalid && srx_tready && srx_tlast;

    p7b_lat_top u_lat (
        // ---- FE 域 (gmii_clk = rx_core_clk_1 = PCS 的 CDR 恢复钟) ----
        .fe_clk      (gmii_clk),
        .fe_rst_n    (rstn_rx_sr[2]),        // 本域 3FF 同步器末级 (与 rx_mac_rst_n 同源)
        .fe_free     (gmii_free),
        .fe_evt_a    (lat_fe_evt_a),
        .fe_evt_b    (lat_fe_evt_b),
        .fe_lane_a   (lat_lane_a),
        .fe_len      (mac_rx_10g_last_len),
        // ---- DP 域 (dp_clk 156.25MHz) ----
        .dp_clk      (dp_clk),
        .dp_rst_n    (dp_rst_n),
        .dp_free     (dp_free),
        .dp_evt_vs   (lat_dp_evt_vs),
        .dp_evt_c    (lat_dp_evt_c),
        .dp_evt_cf   (lat_dp_evt_cf),
        .dp_evt_d    (lat_dp_evt_d),
        .dp_evt_d2   (lat_dp_evt_d2),
        .dp_evt_e    (lat_dp_evt_e),
        .dp_evt_e2   (lat_dp_evt_e2),
        // ---- GT DRP (dclk 域的结果 + dp 域发出的请求) ----
        //   默认构建 (`P7B_LAT_DRP` 未定义): 输入全部钉 0 ⇒ 读出字 W14-W17 恒 0,
        //   而 `drp_req_*` 两个输出悬空 (没有消费者, 会被 opt 自动修剪)。
        //   ⚠️ 悬空的是**本模块的输出** ⇒ 不会造出 driverless net。
`ifdef P7B_LAT_DRP
        .drp0_tgl    (drp0_tgl_r),  .drp0_do (drp0_do_r),
        .drp0_addr   (drp0_addr_r), .drp0_to (drp0_to_r), .drp0_evt (drp0_evt_r),
        .drp1_tgl    (drp1_tgl_r),  .drp1_do (drp1_do_r),
        .drp1_addr   (drp1_addr_r), .drp1_to (drp1_to_r), .drp1_evt (drp1_evt_r),
        .drp_req_addr(lat_drp_req_addr),
        .drp_req_go  (lat_drp_req_go)
`else
        .drp0_tgl(1'b0), .drp0_do(16'd0), .drp0_addr(16'd0),
        .drp0_to(1'b0),  .drp0_evt(16'd0),
        .drp1_tgl(1'b0), .drp1_do(16'd0), .drp1_addr(16'd0),
        .drp1_to(1'b0),  .drp1_evt(16'd0),
        .drp_req_addr(), .drp_req_go()
`endif
    );
`endif  // APP_MODE
`endif  // P7B_LAT
`endif  // P7B_10G

endmodule
