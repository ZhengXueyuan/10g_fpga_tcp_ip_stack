`timescale 1ns/1ps
// tb_a3_noswitch.v -- A3 判别门 (2026-12-06, 零构建)
//
// 目的: 在 xsim 里复现 A3 的"换流根本没有发生"路径:
//   1) ev_up 起会话, tx_ok=1 正常发流;
//   2) tx_ok 拉低 (旧连接的窗口关闭) -> 帧完成 -> frm_wait;
//   3) **不发 ev_down, 也不发 ev_up**, 直接把 tx_ok 拉回 1 (新 TCB 同槽);
//   4) 观察 app 是否走 `frm_wait && tx_ok && !(SWC_OK&&(closing||!active))`
//      (rtl/app_pattern.v:1064) 用**冻结的 tx_lfsr** 续发。
//
// 判据:
//   - 全程逐字节对照单一 xorshift 流 (from SEED): errors==0 ⇔ 没有重播种/没有断点;
//   - 恢复后出现载荷 beat ⇔ 走恢复支 (A3_REPRO_OK);
//   - 若修复后 (sess_seeded_r) 表现为不再续发 => A3_NO_RESUME (fail-safe)。
//
// 产品参数: TX_BYTES=0x0FFFFFFF, TX_SEGSZ=1460, TX_CONTINUOUS=1, TX_SWCLOSE=1
// 编译: xvlog -d P7B_10G (产品 8 字节/拍路径)。
module tb_a3_noswitch;
    localparam [63:0] SEED = 64'h9E3779B97F4A7C15;
    reg clk = 0;
    always #3.2 clk = ~clk;               // 6.4 ns

    function [63:0] xs_next;
        input [63:0] s;  reg [63:0] t;
        begin t = s ^ (s << 13); t = t ^ (t >> 7); t = t ^ (t << 17); xs_next = t; end
    endfunction

    reg        rst_n = 0;
    reg        ev_up = 0, ev_down = 0;
    reg  [3:0] ev_slot = 0;
    reg  [15:0] app_tx_ready = 0;
    reg         m_tready = 1;

    wire [63:0] m_tdata;
    wire [7:0]  m_tkeep;
    wire        m_tvalid, m_tlast;
    wire [3:0]  m_tid;
    wire        active, done, dbg_frm_wait, dbg_closing;
    wire [3:0]  act_id;
    wire [31:0] dbg_lfsr;

    app_pattern #(
        .TX_BYTES(32'h0FFFFFFF), .TX_SEGSZ(12'd1460),
        .AUTO_CLOSE(1'b0), .TX_CONTINUOUS(1'b1), .TX_SWCLOSE(1'b1)
    ) dut (
        .clk(clk), .rst_n(rst_n),
        .ev_up(ev_up), .ev_down(ev_down), .ev_slot(ev_slot),
        .m_tdata(m_tdata), .m_tkeep(m_tkeep), .m_tvalid(m_tvalid),
        .m_tready(m_tready), .m_tlast(m_tlast), .m_tid(m_tid),
        .app_tx_ready(app_tx_ready),
        .close_req(), .close_id(),
        .rx_tdata(64'd0), .rx_tkeep(8'h00), .rx_tvalid(1'b0), .rx_tready(),
        .rx_tlast(1'b0), .rx_tid(4'd0), .i_bad_frame(16'd0),
        .stat_tx_bytes(), .stat_tx_frames(), .stat_bad_frames(),
        .stat_rx_bytes(), .stat_mismatch(),
        .active(active), .act_id(act_id), .done(done), .dbg_lfsr(dbg_lfsr), .led(),
        .stat_frmwait_cyc(), .stat_bp_cyc(),
        .stat_up_ev(), .stat_sw_req(), .stat_sw_apply(), .stat_up_pend(),
        .dbg_frm_wait(dbg_frm_wait), .dbg_closing(dbg_closing)
    );

    // ---- 单一 xorshift 流模型 (逐字节) ----
    reg  [63:0] ms = SEED;
    integer     consumed = 0;
    integer     errors = 0;
    integer     beats = 0;
    integer     j, nb;
    reg  [63:0] mtd;
    reg  [7:0]  expb;

    // ---- 恢复检测 ----
    reg         waiting_resume = 0;
    reg         resumed = 0;
    integer     consumed_at_resume = 0;
    integer     phase = 0;

    reg [7:0] tk;
    always @(posedge clk) begin
        if (rst_n && m_tvalid && m_tready) begin
            mtd = m_tdata;               // 该 beat 的载荷 (采样沿前值)
            tk  = m_tkeep;
            nb  = 0;
            for (j = 0; j < 8; j = j + 1) nb = nb + tk[j];
            for (j = 0; j < nb; j = j + 1) begin
                expb = ms[31:24];
                ms   = xs_next(ms);
                if (mtd[63-8*j -: 8] !== expb) begin
                    errors = errors + 1;
                    if (errors <= 8)
                        $display("A3_MISMATCH byte=%0d phase=%0d exp=%02x got=%02x",
                                 consumed, phase, expb, mtd[63-8*j -: 8]);
                end
                consumed = consumed + 1;
            end
            beats = beats + 1;
            if (waiting_resume && (tk != 8'h00)) begin
                resumed = 1; waiting_resume = 0;
                consumed_at_resume = consumed - nb;
            end
        end
    end

    integer i;
    initial begin
        $display("A3_TB_BEGIN (P7B_10G, product params: TX_CONTINUOUS=1 TX_SWCLOSE=1)");
        repeat (4) @(posedge clk);
        #1 rst_n = 1;
        @(posedge clk); #1;

        // 1) ev_up 起会话
        app_tx_ready = 16'h0001;
        @(posedge clk); #1; ev_up = 1;
        @(posedge clk); #1; ev_up = 0;
        i = 0;
        while (!active && i < 1000) begin @(posedge clk); i = i + 1; end
        if (!active) $fatal(1, "A3_TB: active did not rise after ev_up");

        // 2) 先跑 ~3000 字节 (跨 2 帧)
        phase = 1;
        i = 0;
        while (consumed < 3000 && i < 200000) begin @(posedge clk); i = i + 1; end
        if (consumed < 3000) $fatal(1, "A3_TB: not enough payload in phase 1 (%0d)", consumed);

        // 3) 旧连接窗口关闭 => frm_wait
        app_tx_ready = 16'h0000;
        i = 0;
        while (!dbg_frm_wait && i < 100000) begin @(posedge clk); i = i + 1; end
        if (!dbg_frm_wait)
            $display("A3_TB_NOTE: frm_wait not observed (consumed=%0d active=%0d)", consumed, active);
        repeat (100) @(posedge clk);

        // 4) 新 TCB 同槽: 只拉 tx_ok, **不发 ev_down/ev_up**
        phase = 2;
        consumed_at_resume = -1;
        waiting_resume = 1;
        app_tx_ready = 16'h0001;
        i = 0;
        while (waiting_resume && i < 200000) begin @(posedge clk); i = i + 1; end

        $display("A3_TB_RESULT resumed=%0d consumed=%0d consumed_at_resume=%0d beats=%0d errors=%0d active=%0d frm_wait=%0d closing=%0d lfsr=%016h",
                 resumed, consumed, consumed_at_resume, beats, errors,
                 active, dbg_frm_wait, dbg_closing, dbg_lfsr);
        if (errors != 0)
            $display("A3_STREAM_MISMATCH (errors=%0d)", errors);
        else if (resumed)
            $display("A3_REPRO_OK (silent continuation with frozen LFSR; no reseed)");
        else
            $display("A3_NO_RESUME (fail-safe: no data without ev_up)");
        $finish;
    end
endmodule
