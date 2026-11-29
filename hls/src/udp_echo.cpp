//=============================================================================
// udp_echo.cpp — Top-level HLS module (Phase 3 — AXI-Stream + VLAN)
//=============================================================================
// AXI-Stream interfaces:
//   RX: hls::stream<gmii_byte_t>  (data + last flag)
//   TX: hls::stream<gmii_byte_t>  (data + last flag)
//
// Internal layers communicate via struct references (unchanged from Phase 2).
// VLAN tag detection (802.1Q/802.1ad) in layer_mac.cpp.
//=============================================================================

#include "eth_types.h"
#include "eth_utils.h"
#include "layer_mac.cpp"
#include "layer_arp.cpp"
#include "layer_ip.cpp"
#include "layer_icmp.cpp"
#include "layer_igmp.cpp"
#include "layer_dhcp.cpp"
#include "layer_udp.cpp"
#include "layer_tcp.cpp"
#include "layer_stats.cpp"

// R3-1b (2026-11-28): pending 服务前移 + 同 pass 互斥门（设计 = R1_R3_DESIGN_STUDY_v2.md §4）。
//   默认 0 = 旧行为（源码级 inert，构建/具体 csim 臂用 -DP11_R3_1B=1 打开）。
//   动因：旧序 = 新帧 B 完成拍先作废旧 pending A（frame_buf 将被 B 覆盖），
//   A 只能等下一个空闲拍补做 ⇒ "忙窗恰在 B 完成前结束"时 A 被丢弃。前移后 A
//   先于 B 入 stage 被服务；为避免同 pass 双 tcp_send 覆写共享 TX 区（xr13 H-3），
//   B 的 TCP 分支追加门 `served_pending && tx_req.request`（A 已置请求 ⇒ B 进 pending）。
#ifndef P11_R3_1B
#define P11_R3_1B 0
#endif

// Per-frame staging buffer (global; layers read it at 0-based offsets). See
// eth_types.h. The frame FIFO feeding it is a static inside udp_echo below.
uint32_t frame_buf[FRAME_BUF_WORDS];


void udp_echo(
    bool                      reset_n,
    hls::stream<gmii_byte_t> &rx_stream,
    hls::stream<gmii_byte_t> &tx_stream,
    hls::stream<gmii_byte_t> &msg_stream,    // debug messages → UART IP
    hls::stream<ap_uint<32> > &cfg_stream,   // P4b: 连接配置记录 → fast path CAM/TCB
    ap_uint<16>               i_tcp_adv_wnd, // P11 P3: SYN-ACK 通告窗 (= 共享池配额)
    ap_uint<8>                i_slot_dead,   // R1: 快路径半开槽死标记 (cid 位图, 电平)
    bool                     &led_d0,        // LED D0 (M16)
    bool                     &led_d1,        // LED D1 (N16)
    bool                     &led_d2,        // LED D2 (P15)
    bool                     &led_d3         // LED D3 (P16)
) {
    #pragma HLS INTERFACE ap_none port=reset_n
    #pragma HLS INTERFACE axis port=rx_stream
    #pragma HLS INTERFACE axis port=tx_stream
    #pragma HLS INTERFACE axis port=msg_stream
    #pragma HLS INTERFACE axis port=cfg_stream
    #pragma HLS INTERFACE ap_none port=i_tcp_adv_wnd
    #pragma HLS INTERFACE ap_none port=i_slot_dead
    #pragma HLS INTERFACE ap_none port=led_d0
    #pragma HLS INTERFACE ap_none port=led_d1
    #pragma HLS INTERFACE ap_none port=led_d2
    #pragma HLS INTERFACE ap_none port=led_d3
    #pragma HLS INTERFACE ap_ctrl_none port=return

    // P11 P3: 运行时通告窗 (常量输入; 综合后 = 顶层一个 16 位寄存器)
    tcp_adv_wnd_set((uint16_t)i_tcp_adv_wnd);

    // Shared resources
    static uint32_t    buffer[BUFFER_DEPTH];
    #pragma HLS RESOURCE variable=buffer core=RAM_2P_BRAM

    // Race-free RX frame FIFO: MAC RX pushes frame words, udp_echo stages
    // them into frame_buf. Replaces the shared RX buffer (UG1399 stream).
    static hls::stream<uint32_t> frame_fifo;
    #pragma HLS STREAM variable=frame_fifo depth=512

    // TX request from upper layers to MAC TX
    static mac_tx_req_t tx_req;
    #pragma HLS RESET variable=tx_req

    mac_rx_t mac_rx;
    ip_rx_t  ip_rx;
    udp_rx_t udp_rx;

    static bool     data_received = false;
    static uint16_t rx_udp_len    = 0;
    static uint16_t rx_ip_len     = 0;
    static uint16_t rx_src_port   = 0;
    static ap_uint<32> rx_src_ip  = 0;
    static ap_uint<32> rx_dst_ip  = 0;   // P11: 本帧目的 IP (回包源 IP 身份)
    static bool     init_done     = false;
    // R1 (2026-11-08): 半开槽死标记的边沿记忆 (bit=1 表示该 cid 的 1 已被消费)
    static ap_uint<8> slot_dead_seen = 0;

    // P4b: TCP 控制帧延迟处理。tcp_send 直写共享 TX 区 (TX_UDP_BASE),
    // 而 MAC TX 逐字节流式读同一区域 (每字节一拍) — 帧完成拍若恰有
    // 在飞帧 (如 udp echo), SYN+ACK 构建会砸掉在飞帧 (实测: echo 载荷
    // 3 字节被 SYN+ACK 的 WS 选项覆盖)。帧完成时若 MAC 忙, 先存元数据,
    // 待 MAC 空闲再处理 (帧间距 >= ~1400 拍, 延迟 <= 1 帧, frame_buf
    // 在下帧完成前不会被覆盖 — 安全)。
    static bool     tcp_proc_pending = false;
    static ip_rx_t  tcp_proc_ip;
    static uint64_t tcp_proc_smac   = 0;

#if P11_R3_1B
    // R3-1a (2026-11-29): 2 深 TCP 控制帧 pending 队列（设计 = R1_R3_DESIGN_STUDY_v2 §4）。
    //   元素 = {ip_rx 元数据, src mac, 头 32 字快照} —— tcp_rx_process 从 frame_buf
    //   解析 TCP 头/选项，延迟服务前必须把头区回填（旧单槽只存元数据 ⇒ 若期间有新帧
    //   stage 进 frame_buf，补做会解析错帧：潜在错帧解析，R3-1a 一并消除）。
    //   仅控制帧走本路径（rx_classify 只把 RST/SYN/FIN 送 HLS；TCP 载荷走 fast /
    //   tcp_queue 私有缓冲）⇒ 32 字（128B）覆盖 IP+TCP 头与选项，无需载荷。
    //   队满策略 = 丢最旧（与旧单槽"新帧覆盖旧挂起"同向），并计数 tcp_pend_drop。
    static ip_rx_t   tcp_pend_ip[2];
    static uint64_t  tcp_pend_smac[2];
    static uint32_t  tcp_pend_hdr[2][32];
    static uint8_t   tcp_pend_head = 0;
    static uint8_t   tcp_pend_tail = 0;
    static uint8_t   tcp_pend_cnt  = 0;
    static uint32_t  tcp_pend_drop = 0;
#endif

    // DHCP state (Phase 5)
    static uint8_t  dhcp_state   = DHCP_IDLE;
    static uint32_t dhcp_xid     = 0;
    static uint32_t dhcp_offered = 0;
    static uint32_t dhcp_server  = 0;
    static uint32_t dhcp_timer   = 0;
    static bool     dhcp_start   = false;
    static uint32_t dhcp_delay   = 0;

    //=====================================================================
    // Reset
    //=====================================================================
    if (!reset_n) {
        tx_req.request = false;
        data_received  = false;
        rx_udp_len     = 0;
        rx_ip_len      = 0;
        rx_src_port    = 0;
        rx_src_ip      = 0;
        rx_dst_ip      = 0;
        init_done      = false;
        slot_dead_seen = 0;
        tcp_proc_pending = false;
        tcp_proc_smac   = 0;
#if P11_R3_1B
        tcp_pend_head = 0;
        tcp_pend_tail = 0;
        tcp_pend_cnt  = 0;
        tcp_pend_drop = 0;
#endif
        dhcp_state     = DHCP_IDLE;
        dhcp_xid       = 0;
        dhcp_offered   = 0;
        dhcp_server    = 0;
        dhcp_timer     = 0;
        dhcp_start     = false;
        dhcp_delay     = 0;
    } else {
        // ---- R1 (2026-11-08): 半开槽释放 (边沿语义) ----
        //   快路径 app_ctrl 判"ADD 后从未见过 ACK"的槽超时 ⇒ i_slot_dead[cid]=1。
        //   这里只对 0→1 边沿动作一次 (同电平不重复杀); 位回 0 后重新武装。
        //   **绝不 cfg_write** (HLS 释槽由本表完成; CAM/TCB/配额已由快路径清)。
        //   语义: dead=1 且此前未见 ⇒ state=T_FREE + 清 retrans_pending。
        for (int i = 0; i < MAX_TCP_CONN; i++) {
            #pragma HLS UNROLL
            if (i_slot_dead[i] && !slot_dead_seen[i]) {
                tcp_conn[i].state = T_FREE;
                tcp_conn[i].retrans_pending = false;
            }
            slot_dead_seen[i] = i_slot_dead[i];
        }

        // One-time init
        if (!init_done) {
            buffer[TX_UDP_BASE + 7] = 0x48454C4C;
            buffer[TX_UDP_BASE + 8] = 0x4F202020;
            buffer[TX_UDP_BASE + 9] = 0x20202020;
            buffer[TX_UDP_BASE + 10] = 0x50455246;
            buffer[TX_UDP_BASE + 11] = 0x584C4142;
            init_done = true;
        }

        // DHCP start delay (~1 second after init)
        if (!dhcp_start && dhcp_state == DHCP_IDLE) {
            dhcp_delay++;
            if (dhcp_delay > 100000000) { dhcp_start = true; dhcp_delay = 0; }
        }
    }

    // Always call layers (they handle reset internally)
    bool mac_tx_busy = false;
    mac_rx_process(reset_n, rx_stream, frame_fifo, mac_rx);
    mac_tx_process(reset_n, tx_req, buffer, tx_stream, mac_tx_busy);

    // ---- R3-1b: 补做前移到"新帧入 stage"之前 ----
    //   此刻 frame_buf 仍持有 A 的帧（上一帧完成时 stage 进来的），补做解析的是
    //   正确数据；旧序把它排在本 pass 末尾 ⇒ 下一个完成帧 B 会先作废它。
    //   互斥：A 的 tcp_send 会置 tx_req.request，本 pass 的 B 必须让位（见下）。
    //   P11_R3_1B=0 时本块不存在 ⇒ 与旧网表逐位一致。
    bool served_pending = false;
#if P11_R3_1B
    // R3-1a: 每 pass **至多服务队头一项**（同 pass 两次 tcp_send 会覆写共享 TX 区，
    //   xr13 H-3）；服务后 tx_req.request 置位，本 pass 的新帧由下方互斥门入队。
    if (tcp_pend_cnt != 0 && !mac_tx_busy && !tx_req.request) {
        // 头 32 字回填 —— tcp_rx_process 从 frame_buf 解析（见队列声明处注释）
        for (int i = 0; i < 32; i++) {
            #pragma HLS UNROLL
            frame_buf[i] = tcp_pend_hdr[tcp_pend_head][i];
        }
        ip_rx_t sip = tcp_pend_ip[tcp_pend_head];
        tcp_rx_process(reset_n, sip, buffer, tx_req, mac_tx_busy,
                       cfg_stream, tcp_pend_smac[tcp_pend_head]);
        tcp_pend_head = (uint8_t)((tcp_pend_head + 1) & 1);
        tcp_pend_cnt  = (uint8_t)(tcp_pend_cnt - 1);
        served_pending = true;
    }
#endif

    ip_rx.valid = false;
    udp_rx.valid = false;

    // Process EVERY frame in the SAME pass it completes (mac_rx.valid).
    // The old 4-entry FIFO deferred processing when the MAC TX was busy, but
    // it saved only the mac_rx METADATA — the payload stayed in BUF_A/BUF_B.
    // With dual-buffer a BUF is reused every OTHER frame, so a burst deeper
    // than 2 overwrote a still-queued frame's payload (deterministic 2000B
    // corruption: a later segment's IP header surfaced mid-payload). Immediate
    // processing is safe now: the TCP data path uses tcp_queue (always copies
    // the payload into the private tcp_send_bufs BRAM, never touches the
    // shared TX region), so the payload is lifted out at frame_done — long
    // before the next frame (>=~22 passes away) can overwrite this BUF.
    mac_rx_t proc_rx; bool do_process = false;
    if (mac_rx.valid) { proc_rx = mac_rx; do_process = true; }
    if (do_process) {
        // 新帧完成即作废旧挂起 TCP 帧 (其 frame_buf 头区将被本帧覆盖,
        // 再延迟处理只会解析错帧; 对端 TCP 重传兜底)。
        tcp_proc_pending = false;
        // Stage the whole frame from the race-free FIFO into frame_buf.
        // The layers then parse frame_buf at 0-based offsets. Pop exactly
        // nwords so the FIFO stays aligned to frame boundaries; cap at the
        // staging size and drain any overflow (jumbo frames we don't echo).
        int nw = proc_rx.nwords;
        int stage = (nw > FRAME_BUF_WORDS) ? FRAME_BUF_WORDS : nw;
        for (int i = 0; i < stage; i++) { frame_buf[i] = frame_fifo.read(); }
        for (int i = stage; i < nw; i++) { (void)frame_fifo.read(); }

        if (proc_rx.ethertype == ETHERTYPE_ARP) {
            arp_rx_process(reset_n, proc_rx, buffer, tx_req, NULL);
        } else if (proc_rx.ethertype == ETHERTYPE_IPV4) {
            ip_rx_process(reset_n, proc_rx, buffer, ip_rx);
            if (ip_rx.valid) {
                if (ip_rx.protocol == IP_PROTO_ICMP) {
                    icmp_rx_process(reset_n, ip_rx, buffer, tx_req);
                } else if (ip_rx.protocol == IP_PROTO_IGMP) {
                    igmp_rx_process(reset_n, ip_rx, buffer, tx_req);
                } else if (ip_rx.protocol == IP_PROTO_TCP) {
                    // R3-1b: 互斥门 —— 本 pass 刚补做完 A 且 A 已置 tx_req.request 时，
                    //   本帧 B 不得再调 tcp_rx_process（同 pass 两次 tcp_send 会覆写共享
                    //   TX 区、丢掉 A 的应答；xr13 H-3）。mac_tx_busy 此刻尚未立起
                    //   （mac_tx_process 已在本 pass 开头跑完，busy 下拍才高）。
                    if (mac_tx_busy || (served_pending && tx_req.request)) {
                        // MAC 在飞 — 延迟到空闲拍再处理 (见 tcp_proc_pending 注释)
#if P11_R3_1B
                        // R3-1a: 2 深入队（队满丢最旧）。头 32 字快照供补做解析。
                        if (tcp_pend_cnt >= 2) {
                            tcp_pend_head = (uint8_t)((tcp_pend_head + 1) & 1);
                            tcp_pend_cnt  = (uint8_t)(tcp_pend_cnt - 1);
                            tcp_pend_drop++;
                        }
                        tcp_pend_ip[tcp_pend_tail]   = ip_rx;
                        tcp_pend_smac[tcp_pend_tail] = mac_rx.src_mac.to_uint64();
                        for (int k = 0; k < 32; k++) {
                            #pragma HLS UNROLL
                            tcp_pend_hdr[tcp_pend_tail][k] = frame_buf[k];
                        }
                        tcp_pend_tail = (uint8_t)((tcp_pend_tail + 1) & 1);
                        tcp_pend_cnt  = (uint8_t)(tcp_pend_cnt + 1);
#else
                        tcp_proc_pending = true;
                        tcp_proc_ip      = ip_rx;
                        tcp_proc_smac    = mac_rx.src_mac.to_uint64();
#endif
                    } else {
                        tcp_rx_process(reset_n, ip_rx, buffer, tx_req, mac_tx_busy,
                                       cfg_stream, mac_rx.src_mac.to_uint64());
                    }
                } else if (ip_rx.protocol == IP_PROTO_UDP) {
                    udp_rx_process(reset_n, ip_rx, buffer, udp_rx);
                    if (udp_rx.valid) {
                        // Check DHCP port first
                        if (udp_rx.dst_port == DHCP_CLIENT_PORT) {
                            dhcp_rx_process(reset_n, udp_rx, buffer, dhcp_state, dhcp_xid,
                                           dhcp_offered, dhcp_server, dhcp_timer, dhcp_start);
                        } else {
                            // Copy payload for echo — read from the staged
                            // frame buffer (word 7 = after 20B IP + 8B UDP),
                            // write into the TX region of the shared buffer.
                            int rx_pbase = 7;
                            int tx_pbase = TX_UDP_BASE + 7;
                            uint16_t pw = (udp_rx.payload_len + 3) >> 2;
                            for (int i = 0; i < pw; i++) {
                                #pragma HLS PIPELINE
                                buffer[tx_pbase + i] = frame_buf[rx_pbase + i];
                            }
                            data_received = true;
                            rx_udp_len    = udp_rx.length;
                            rx_ip_len     = ip_rx.total_len;
                            rx_src_port   = udp_rx.src_port;
                            rx_src_ip     = ip_rx.src_ip;
                            rx_dst_ip     = ip_rx.dst_ip;
                        }
                    }
                }
            }
        }
    }

    // DHCP TX (before UDP TX — DHCP takes priority)
    if (!tx_req.request) {
        dhcp_tx_process(reset_n, buffer, tx_req, dhcp_start, dhcp_state,
                       dhcp_xid, dhcp_offered, dhcp_server, dhcp_timer);
    }

    // TX arbitration: UDP echo (immediate) + periodic HELLO.
    // udp_tx_process consumes data_received whenever it runs (immediate
    // echo), so it is safe to clear the flag right after the call. When the
    // MAC TX is busy (a frame is being sent/queued and the MAC would read
    // the same buffer region) the call is skipped and the flag survives
    // until the next pass — this prevents the builder from clobbering a
    // frame mid-send.
    if (!tx_req.request && !mac_tx_busy) {
        udp_tx_process(reset_n, buffer, tx_req, NULL,
                       data_received, rx_udp_len, rx_ip_len, rx_src_port, rx_src_ip,
                       rx_dst_ip);
        data_received = false;
    }

    // TCP maintenance: flush queued echo data whenever the MAC is idle
    if (!tx_req.request && !mac_tx_busy) {
        tcp_maintenance(buffer, tx_req);
    }

#if ACTIVE_CONNECT
    // P5: TCP 主动连接 (客户端) 推进 — 与 tcp_maintenance 同门控 (MAC 空闲
    // 才动共享 TX 区): 上电延时 → ARP who-has → SYN → T_SYN_SENT。
    if (!tx_req.request && !mac_tx_busy) {
        tcp_active_tick(buffer, tx_req);
    }
#endif

    // TCP 控制帧延迟处理: 帧完成拍 MAC 在飞时挂起的 TCP 处理 (SYN/FIN/RST)
    // 在 MAC 空闲拍补做 — tcp_send 写共享 TX 区, 必须等 MAC 不读该区。
    // R3-1b: 前移后本块只在旧行为 (P11_R3_1B=0) 下存在；=1 时已在本 pass 开头服务。
#if !P11_R3_1B
    if (tcp_proc_pending && !mac_tx_busy && !tx_req.request) {
        tcp_rx_process(reset_n, tcp_proc_ip, buffer, tx_req, mac_tx_busy,
                       cfg_stream, tcp_proc_smac);
        tcp_proc_pending = false;
    }
#endif

#if ACTIVE_CONNECT
    // P1-2 (TL 复核): 空闲拍推进 TCP 定时器。现网表只在 TCP 帧到达时调用
    // tcp_rx_process (两条调用点 ip_rx.valid 都为真) — 而 RTO 计时/重传支在
    // 函数开头的 `if(!ip_rx.valid||protocol!=6)` 里, 于是**空闲尾窗 RTO 永不
    // 推进**: T_SYN_SENT 的限次重传 (与 TCP_MAX_RETRY 超限释放) 结构上死代码
    // (xsim 实测: 缩比 RTO=3000 pass 跑满 250k 拍尾窗仍无重传)。此处空闲拍补
    // 一次 ip_rx.valid=false 的调用, 只走计时/重传支 (不碰帧解析)。
    // 门控在 ACTIVE_CONNECT 下: 默认 (板级/被动) 网表字节不变, 零板级风险。
    if (!do_process && !tcp_proc_pending && !mac_tx_busy && !tx_req.request) {
        ip_rx_t idle_ip;
        idle_ip.valid = false;
        tcp_rx_process(reset_n, idle_ip, buffer, tx_req, mac_tx_busy,
                       cfg_stream, 0);
    }
#endif

    // Statistics tracking + periodic report
    static bool dhcp_reported = false;
    static uint32_t last_tx = 0;
    if (do_process) {
        if (proc_rx.ethertype == ETHERTYPE_ARP) stats_event(2,0);
        else if (proc_rx.ethertype == ETHERTYPE_IPV4) stats_event(0, ip_rx.valid ? (uint16_t)ip_rx.total_len : (uint16_t)60);
    }
    if (dhcp_state == DHCP_DONE && !dhcp_reported) {
        stats_event(4,0); stats_dhcp_done(dhcp_offered); dhcp_reported=true;
    }
    if (!reset_n) { dhcp_reported=false; last_tx=0; }
    // TX counting: when TX request is consumed and MAC TX starts
    if (tx_req.request && last_tx==0) { stats_event(1, tx_req.buf_len+18); } // +MAC+CRC
    last_tx = tx_req.request ? 1 : 0;
    stats_report(reset_n, msg_stream, stats_should_dump(), 0);

    // DHCP status output for wrapper-level LED logic
    led_d0 = (dhcp_state == DHCP_DONE);   // 1 = DHCP acquired
    led_d1 = false;
    led_d2 = false;
    led_d3 = false;
}
