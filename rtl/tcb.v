`timescale 1ns/1ps
// TCP 控制块寄存器组: 16 条 × (rcv_nxt, snd_nxt, snd_una, rcv_wnd, snd_wnd, state,
// wscale)。双读口 (ra/rb 组合输出, RX 与 TX 数据面并发查) + 单更新口 (每拍最多
// 1 字段写)。
// upd_sel: 0=rcv_nxt 1=snd_nxt 2=snd_una 3=rcv_wnd 4=snd_wnd 5=state 6=wscale
// wscale = 对端 window scale (握手时 HLS 从 SYN 选项解析, cfg 记录下发); tcp_rx
// drain snd_wnd 时按它缩放。复位 0 = 不缩放, 旧配置链路 (不写 sel=6) 语义不变。
module tcb #(
    parameter N = 16,
    // P5: 窗口门控帽提为参数 (原先硬编码 16'hBFFE)。必须与
    // tcp_tx_frame.RING_CAP 同值 (P4c 起两处同值 0xBFFE; wrapper 显式传参,
    // 避免日后分叉)。默认值 = 历史硬编码值, 行为不变。
    // ⛔ 2026-10-10 (构建 F, B8 债订正): 上面那句「两处同值 **0xBFFE**」是 **P4c 时代的
    //   历史值** —— **现役帽 = `0xF000` (61440 B; P7B-LONGSEND 轮抬帽)**, 单一真值源 =
    //   `board/wrapper_p4.v:227` 的 `WIN_CAP_5`, 由它同时下发本模块 (`.WIN_CAP(WIN_CAP_5)`,
    //   `wrapper_p4.v:1971`) 与 `tcp_tx_frame` (`.RING_CAP(WIN_CAP_5)`, `wrapper_p4.v:2135`)
    //   ⇒ **三处同值由构造保证, 不会分叉**。下面 `WIN_CAP` 的**参数默认值 `0xBFFE` 只是
    //   给不传参例化 (各单元 TB) 用的历史默认值**, 不是板上现役值 (改它 = 改行为)。
    parameter [15:0] WIN_CAP = 16'hBFFE,
    // ⭐ TXRING-ALIAS R2′ (2026-12-05): 环安全跨度阈值 K。
    //   span_ok[c] ⇔ (snd_nxt − snd_una) + PLEN_MAX ≤ RING_SAFE
    //              ⇔ snd_nxt ≤ snd_una + K,  K = RING_SAFE(61,440) − PLEN_MAX(1,500) = 59,940。
    //   环 = 64 KiB/连接 (retx_ram, seq[15:0] 寻址) ⇒ 只要写指针 H ≤ snd_una + 61,448
    //   (< 65,536), 未 ACK 字节就不可能被环写覆盖。默认值只服务不传参例化 (TB)。
    parameter [31:0] SPAN_K = 32'd59940
) (
    input  wire        clk,
    input  wire        rst_n,
    // 读口 A (RX 侧)
    input  wire [3:0]  ra_id,
    output wire [31:0] ra_rcv_nxt,
    output wire [31:0] ra_snd_nxt,
    output wire [31:0] ra_snd_una,
    output wire [15:0] ra_rcv_wnd,
    output wire [15:0] ra_snd_wnd,
    output wire [3:0]  ra_state,
    output wire [3:0]  ra_wscale,
    // 读口 B (TX 侧)
    input  wire [3:0]  rb_id,
    output wire [31:0] rb_rcv_nxt,
    output wire [31:0] rb_snd_nxt,
    output wire [31:0] rb_snd_una,
    output wire [15:0] rb_rcv_wnd,
    output wire [15:0] rb_snd_wnd,
    output wire [3:0]  rb_state,
    // ⭐ TXRING-ALIAS R2′ (2026-12-05): 每连接环安全跨度位 (见 span_ok_r 注释)。
    //   1 位多路选择 (无算术) ⇒ 帧启动门不再依赖"上一拍 rb_id 的采样"。
    output wire        rb_span_ok,
    // 窗口读口 (P4b-7-P6 时序: 注册输出, tcp_tx_frame 门控专用 — 门控决策
    // 只消费寄存器, 切断 rb_id -> TCB mux -> 减法/比较 -> tready -> retx_ram
    // 写口的最差前向链; ra/rb 组合读口及语义全部不动)
    // P4b-7-P6-fix (64K 边界误关根因): 16 位 hi_eq+低 16 位差门在在飞区间跨越
    // 任意 64K 边界时高半不等而误关 (板上 ISS 0x12345678 首跨 ~43KB 处实锤
    // 永久冻结) — 改为 32 位回绕正确减法 + 比较, 全部注册在本模块内, 输出
    // win_open 1 位即最终门; win_inflight/win_wnd_eff 保留 (低 16 位差/帽值,
    // wrapper 锁存 debug 用, 不再参与门控决策)。
    input  wire [3:0]  win_id,
    output reg         win_open,         // 32 位回绕正确门: (snd_nxt-snd_una) < 帽
    output reg  [15:0] win_inflight,     // 32 位差低 16 位 (debug 用)
    output reg  [15:0] win_wnd_eff,      // min(snd_wnd, WIN_CAP = RING_CAP)
    // ---- P5: 组合读口 C (app_ctrl 轮扫专用) ----
    // 与 ra/rb 同构的组合读, 第三个地址入口。消费者是慢速寄存器逻辑
    // (每 256 拍扫一轮), 无时序风险; 不做第二个注册窗口口 (D3: win_id 口
    // 是 TX 数据门控的注册读口, 外来扫描会污染帧首决策)。ra/rb/win 三口
    // 语义与实现全部不动。
    input  wire [3:0]  rc_id,
    output wire [31:0] rc_rcv_nxt,
    output wire [31:0] rc_snd_nxt,
    output wire [31:0] rc_snd_una,
    output wire [15:0] rc_rcv_wnd,
    output wire [15:0] rc_snd_wnd,
    output wire [3:0]  rc_state,
    // ---- P11_DIAG_SLOT (2026-11-28): 全 16 槽 state 原始阵列读出 ----
    //   纯观测 (组合读 state_r), 宏关时由 wrapper 不用即可; 端口恒在,
    //   未连接时为悬空输出 (不影响行为)。
    output wire [63:0] dbg_state_all,   // slot i -> [4*i +: 4]
    // ---- P6 冻结诊断: conn0 阵列快照 (纯 assign 组合读 entry[0], 无时序影响) ----
    output wire [31:0] dbg_snd_nxt0,
    output wire [31:0] dbg_snd_una0,
    output wire [31:0] dbg_rcv_nxt0,
    output wire [15:0] dbg_snd_wnd0,
    output wire [3:0]  dbg_wscale0,
    output wire [3:0]  dbg_state0,
    // 更新口
    input  wire        upd_wr,
    input  wire [3:0]  upd_id,
    input  wire [2:0]  upd_sel,
    input  wire [31:0] upd_val
);

    reg [31:0] rcv_nxt_r [0:N-1];
    reg [31:0] snd_nxt_r [0:N-1];
    reg [31:0] snd_una_r [0:N-1];
    reg [15:0] rcv_wnd_r [0:N-1];
    reg [15:0] snd_wnd_r [0:N-1];
    reg [3:0]  state_r  [0:N-1];
    reg [3:0]  wscale_r [0:N-1];
    // ⭐ TXRING-ALIAS R2′ (2026-12-05): 每连接 "snd_nxt ≤ snd_una + SPAN_K" 注册位。
    //   只在两个谓词操作数被写 (sel1=snd_nxt / sel2=snd_una) 时更新 ⇒ 无扫描盲窗、
    //   无 rb_id 采样陈旧性; 值永远属于它自己的连接。
    //   ⚠️ 复位 = 0 (暂缓) ⇒ 新连接在 cfg 写口写入 snd_nxt/snd_una 后自动放开
    //   (slow_cfg_adp 的 TCB 字段序列包含 sel1/sel2)。
    reg [N-1:0] span_ok_r;

    integer i;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (i = 0; i < N; i = i + 1) begin
                rcv_nxt_r[i] <= 0; snd_nxt_r[i] <= 0; snd_una_r[i] <= 0;
                rcv_wnd_r[i] <= 0; snd_wnd_r[i] <= 0; state_r[i] <= 0;
                wscale_r[i] <= 0;
            end
            span_ok_r <= {N{1'b0}};   // ⭐ R2′: 复位 = 暂缓 (等 cfg 写入两个 seq 字段)
        end else if (upd_wr) begin
            case (upd_sel)
                3'd0: rcv_nxt_r[upd_id] <= upd_val;
                3'd1: begin
                    snd_nxt_r[upd_id] <= upd_val;
                    // ⭐ R2′: 环安全跨度 (见 span_ok_r 注释; 回绕正确: 32 位模加/比较)
                    span_ok_r[upd_id] <= (upd_val <= (snd_una_r[upd_id] + SPAN_K));
                end
                3'd2: begin
                    snd_una_r[upd_id] <= upd_val;
                    span_ok_r[upd_id] <= (snd_nxt_r[upd_id] <= (upd_val + SPAN_K));
                end
                3'd3: rcv_wnd_r[upd_id] <= upd_val[15:0];
                3'd4: snd_wnd_r[upd_id] <= upd_val[15:0];
                3'd5: state_r[upd_id]   <= upd_val[3:0];
                3'd6: wscale_r[upd_id]  <= upd_val[3:0];
                default: ;              // 3'd7 保留: 显式拒写 (防误落 wscale)
            endcase
        end
    end

    assign ra_rcv_nxt = rcv_nxt_r[ra_id];
    assign ra_snd_nxt = snd_nxt_r[ra_id];
    assign ra_snd_una = snd_una_r[ra_id];
    assign ra_rcv_wnd = rcv_wnd_r[ra_id];
    assign ra_snd_wnd = snd_wnd_r[ra_id];
    assign ra_state   = state_r[ra_id];
    assign ra_wscale  = wscale_r[ra_id];
    assign rb_rcv_nxt = rcv_nxt_r[rb_id];
    assign rb_snd_nxt = snd_nxt_r[rb_id];
    assign rb_snd_una = snd_una_r[rb_id];
    assign rb_rcv_wnd = rcv_wnd_r[rb_id];
    assign rb_snd_wnd = snd_wnd_r[rb_id];
    assign rb_state   = state_r[rb_id];
    assign rb_span_ok = span_ok_r[rb_id];   // ⭐ R2′: 1 位 mux (无算术)

    // ---- P5 组合读口 C (app_ctrl 轮扫) ----
    assign rc_rcv_nxt = rcv_nxt_r[rc_id];
    assign rc_snd_nxt = snd_nxt_r[rc_id];
    assign rc_snd_una = snd_una_r[rc_id];
    assign rc_rcv_wnd = rcv_wnd_r[rc_id];
    assign rc_snd_wnd = snd_wnd_r[rc_id];
    assign rc_state   = state_r[rc_id];

    // ---- P6 冻结诊断: conn0 快照 (恒等 array[0], 与 ra/rb mux 无关) ----
    genvar dsi;
    generate
        for (dsi = 0; dsi < N; dsi = dsi + 1) begin : g_dbg_state
            assign dbg_state_all[dsi*4 +: 4] = state_r[dsi];
        end
    endgenerate
    assign dbg_snd_nxt0 = snd_nxt_r[0];
    assign dbg_snd_una0 = snd_una_r[0];
    assign dbg_rcv_nxt0 = rcv_nxt_r[0];
    assign dbg_snd_wnd0 = snd_wnd_r[0];
    assign dbg_wscale0  = wscale_r[0];
    assign dbg_state0   = state_r[0];

    // ---- 注册窗口读口 (无复位: 初值无意义, 门控只在 ESTAB 状态才起作用;
    //      1 拍旧值的影响见 tcp_tx_frame RING_CAP 注释: 最坏误开 1 拍) ----
    // P4b-7-P6-fix: 32 位回绕正确减法 win_diff (wrap-correct, snd_nxt 回绕过
    // 0xFFFFFFFF 也精确) + 16 位帽值 mux, 比较 < 帽后全注册输出 — tcb 到
    // tx 决策无任何组合链 (减/比较 皆在寄存器块内, 输入是 win_id 读出的
    // 阵列寄存器, 输出仍 1 拍后稳定)。
    // P4c: 门控帽 0x2FFE -> 0xBFFE (窗口 12KB -> 48KB-2; 与 tcp_tx_frame
    // RING_CAP 硬编码同值, 两处必须一致)。结构性安全界同步放宽: ring 物理
    // 容量 65536 字节/conn (retx_ram 13 位 ring 字 idx), 最坏在飞 =
    // (0xBFFE-1) + plen_max 4095 = 53244 < 65536 — 硬 ring 界仍成立。
    // ⛔ 2026-10-10 (构建 F, B8 债订正): 本行(`0xBFFE`/53244)与上一行(`0xBFFE`)都是
    //   **P4c 历史值** —— 现役帽 = **`0xF000`** (单一真值源 = wrapper 的 `WIN_CAP_5`,
    //   见本模块参数处的 B8 订正块); 现役帽下的最坏在飞**本轮未重算** (如实登记)。
    wire [31:0] win_diff = snd_nxt_r[win_id] - snd_una_r[win_id];   // 32-bit wrap-correct
    wire [15:0] win_cap  = (snd_wnd_r[win_id] < WIN_CAP) ? snd_wnd_r[win_id] : WIN_CAP;
    always @(posedge clk) begin
        win_open     <= (win_diff < {16'b0, win_cap});
        win_inflight <= win_diff[15:0];
        win_wnd_eff  <= win_cap;
    end
endmodule
