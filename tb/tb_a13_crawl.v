`timescale 1ns/1ps
// ===========================================================================
// tb_a13_crawl.v -- A13 crawl quantitative repro (xsim; compile with -d TCP_TX_OVL)
// ---------------------------------------------------------------------------
// Purpose: emulate the board A13 scenario (2026-12-19 8x2920 run, see
//   _proj_10g/notes/p11_a1a4_20261206/A13_CLIMB_DESIGN_20261219.md):
//     NCONN conns, each with a 1-2 MSS advertised window (rcvbuf 2920) and a
//     small-buffer peer; app source round-robins 1460-B frames; peer accepts
//     in-order data into a 2920-B buffer, acks snd_una / snd_wnd through the
//     TCB write port (same arbiter priority as the wrapper: tx update > TB write).
//   Scaled RTO (RTO_LIM=16 visits x 256 cyc = 4096 cyc) so rounds are fast.
//
// What it measures (monitor-only, no DUT behavior change):
//   * per-conn excess = snd_nxt - peer rcv_nxt; its NEW-MAX steps (board: +1460/MSS)
//   * start_data events while the conn's OWN window is closed
//       closed = (snd_nxt - snd_una) >= min(snd_wnd, WIN_CAP)
//     and whether the previous-cycle rb_id (win_open sample source) was a
//     different conn (closed_stale)
//   * max in-flight (snd_nxt - snd_una) per conn
//
// Verdict is printed at CY_MAX as A13_CRAWL lines; read them by eye.
// ===========================================================================
module tb_a13_crawl;
    reg clk, rst_n;
    initial clk = 1'b0;
    always #3.2 clk = ~clk;                  // 6.4 ns = 156.25 MHz

    localparam integer NCONN     = 4;
    localparam [15:0]  WIN_CAP   = 16'h8000; // = board 0x5C WIN_CAP_5
    localparam integer RTO_LIM   = 16;       // scaled RTO: 16 visits x 256 cyc = 4096 cyc
    localparam integer RCVBUF    = 2920;     // board --rcvbuf 2920
    localparam integer MSS       = 1460;
    localparam integer CY_MAX    = 1200000;
    localparam integer ACK_DLY   = 1500;     // peer ack delay (board RTT ~36us = 5600 cyc; scaled)
    localparam integer DRAIN_DLY = 2000;     // cycles after buf full before app reads (then win update)
    localparam [15:0]  WIN_INIT  = 16'd2920; // initial snd_wnd (peer SYN window)
    localparam integer INIT_EXC  = 3;        // injected initial excess (MSS); 0 = normal start

    integer cyc;
    initial cyc = 0;
    always @(posedge clk) cyc <= cyc + 1;

    initial begin
        rst_n = 1'b0;
        #200 rst_n = 1'b1;
    end

    // ---------------- TCB + write-port arbiter (tx > TB write) ----------------
    wire [3:0]  rb_id, cam_rd_id;
    wire [31:0] rb_snd_nxt, rb_rcv_nxt, rb_snd_una;
    wire [15:0] rb_rcv_wnd, rb_snd_wnd;
    wire [3:0]  rb_state;
    wire        win_open;
    wire [15:0] win_inflight, win_wnd_eff;
    wire        tx_upd_wr; wire [3:0] tx_upd_id; wire [2:0] tx_upd_sel; wire [31:0] tx_upd_val;
    reg         tb_upd_wr; reg [3:0] tb_upd_id; reg [2:0] tb_upd_sel; reg [31:0] tb_upd_val;
    wire        sel_tx = tx_upd_wr;
    wire        tb_gnt = !sel_tx;
    wire        tcb_wr  = sel_tx || (tb_upd_wr && tb_gnt);
    wire [2:0]  tcb_sel = sel_tx ? tx_upd_sel : tb_upd_sel;
    wire [3:0]  tcb_id  = sel_tx ? tx_upd_id  : tb_upd_id;
    wire [31:0] tcb_val = sel_tx ? tx_upd_val : tb_upd_val;

    tcb #(.N(16), .WIN_CAP(WIN_CAP)) u_tcb (
        .clk(clk), .rst_n(rst_n),
        .ra_id(4'd0), .ra_rcv_nxt(), .ra_snd_nxt(), .ra_snd_una(),
        .ra_rcv_wnd(), .ra_snd_wnd(), .ra_state(), .ra_wscale(),
        .rb_id(rb_id), .rb_rcv_nxt(rb_rcv_nxt), .rb_snd_nxt(rb_snd_nxt),
        .rb_snd_una(rb_snd_una), .rb_rcv_wnd(rb_rcv_wnd), .rb_snd_wnd(rb_snd_wnd),
        .rb_state(rb_state),
        .win_id(rb_id), .win_open(win_open), .win_inflight(win_inflight),
        .win_wnd_eff(win_wnd_eff),
        .rc_id(4'd0), .rc_rcv_nxt(), .rc_snd_nxt(), .rc_snd_una(), .rc_rcv_wnd(),
        .rc_snd_wnd(), .rc_state(),
        .dbg_state_all(),
        .dbg_snd_nxt0(), .dbg_snd_una0(), .dbg_rcv_nxt0(), .dbg_snd_wnd0(),
        .dbg_wscale0(), .dbg_state0(),
        .upd_wr(tcb_wr), .upd_id(tcb_id), .upd_sel(tcb_sel), .upd_val(tcb_val)
    );

    // ---------------- CAM ----------------
    reg [47:0] cam_dmac [0:15];
    reg [31:0] cam_sip  [0:15];
    reg [15:0] cam_sport[0:15];
    reg [15:0] cam_dport[0:15];
    wire [47:0] cam_rd_dmac  = cam_dmac [cam_rd_id];
    wire [31:0] cam_rd_sip   = cam_sip  [cam_rd_id];
    wire [15:0] cam_rd_sport = cam_sport[cam_rd_id];
    wire [15:0] cam_rd_dport = cam_dport[cam_rd_id];
    integer ci;
    initial for (ci = 0; ci < 16; ci = ci + 1) begin
        cam_dmac[ci]  = 48'hAA_BB_CC_DD_EE_00 + ci;
        cam_sip[ci]   = 32'hC0A8_6400 + (ci + 10);
        cam_sport[ci] = 16'd40000 + ci;
        cam_dport[ci] = 16'd8080;
    end

    // ---------------- DUT ----------------
    wire [63:0] m_tdata; wire [7:0] m_tkeep; wire m_tvalid, m_tlast;
    wire [31:0] stat_retx, stat_frames, stat_bytes;
    wire s_tready;
    wire o_retx_active;

    reg  [63:0] s_tdata;
    reg  [7:0]  s_tkeep;
    reg         s_tvalid, s_tlast;
    reg  [3:0]  s_tid;

    tcp_tx_frame #(.RING_CAP(WIN_CAP), .RTO_LIM(RTO_LIM),
                   .PERSIST_EN(1'b0),
                   .PS_BASE(26'd3_051_758), .PS_MAX(26'd36_621_094)) u_dut (
        .clk(clk), .rst_n(rst_n),
        .cam_rd_dip   (32'h0),
        .cam_rd_port  (1'b0),
        .s_axis_tdata(s_tdata), .s_axis_tkeep(s_tkeep), .s_axis_tvalid(s_tvalid),
        .s_axis_tready(s_tready), .s_axis_tlast(s_tlast), .s_axis_tid(s_tid),
        .s_axis_ep(1'b0),
        .ack_req(1'b0), .ack_id(4'd0), .ack_val(32'd0), .ack_syn(1'b0),
        .ack_seen_i(16'hFFFF),
        .ack_fin(1'b0), .ack_rst(1'b0),
        .fin_req(16'h0), .rst_req(16'h0),
        .cfg_up(1'b0), .cfg_up_id(4'd0),
        .o_fin_sent(), .o_rst_sent(),
        .wu_req(1'b0), .wu_id(4'd0), .wu_val(32'd0), .wu_gnt(),
        .rb_id(rb_id), .rb_snd_nxt(rb_snd_nxt), .rb_rcv_nxt(rb_rcv_nxt),
        .rb_rcv_wnd(rb_rcv_wnd), .rb_snd_una(rb_snd_una), .rb_snd_wnd(rb_snd_wnd),
        .rb_state(rb_state),
        .win_open(win_open), .win_inflight(win_inflight), .win_wnd_eff(win_wnd_eff),
        .retx_req(1'b0), .retx_id(4'd0), .retx_gnt(),
        .stat_retx(stat_retx),
        .o_retx_hi(), .o_retx_active(o_retx_active), .o_retx_id(),
        .upd_wr(tx_upd_wr), .upd_id(tx_upd_id), .upd_sel(tx_upd_sel), .upd_val(tx_upd_val),
        .cam_rd_id(cam_rd_id), .cam_rd_dmac(cam_rd_dmac), .cam_rd_sip(cam_rd_sip),
        .cam_rd_sport(cam_rd_sport), .cam_rd_dport(cam_rd_dport),
        .cfg_src_mac(48'h001122334455), .cfg_src_ip(32'hC0A86402),
        .m_axis_tdata(m_tdata), .m_axis_tkeep(m_tkeep), .m_axis_tvalid(m_tvalid),
        .m_axis_tready(1'b1), .m_axis_tlast(m_tlast),
        .stat_frames(stat_frames), .stat_bytes(stat_bytes), .stat_ack(), .stat_ack_drop(),
        .stat_eend(), .stat_drop_len(), .stat_fin(), .stat_rst(), .stat_tlast_in(),
        .stat_winstall(), .stat_winstall_cap(), .o_win_at_winstall(),
        .dbg_wnd_open(), .dbg_pay_full(), .dbg_sready(), .dbg_saxis_tvalid(),
        .dbg_plen_r(), .dbg_state(), .dbg_pay_wptr(), .dbg_pay_rptr(),
        .dbg_pay_full2(), .dbg_pay_empty(), .dbg_plen(), .o_port()
    );

    // ---------------- app source (round-robin, 1460-B frames) ----------------
    reg [3:0]  src_c;
    reg [11:0] src_pos;
    reg [3:0]  src_rr;
    reg        src_en;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s_tvalid <= 1'b0; s_tdata <= 64'd0; s_tkeep <= 8'h00; s_tlast <= 1'b0;
            s_tid <= 4'd0; src_c <= 4'd0; src_pos <= 12'd0; src_rr <= 4'd0;
        end else begin
            if (s_tvalid) begin
                if (s_tready) begin
                    if (s_tlast) begin
                        s_tvalid <= 1'b0;
                    end else begin
                        src_pos <= src_pos + 12'd8;
                        if (src_pos + 12'd8 == 12'd1456) begin
                            s_tkeep <= 8'hF0; s_tlast <= 1'b1;
                        end else begin
                            s_tkeep <= 8'hFF; s_tlast <= 1'b0;
                        end
                    end
                end
            end else if (src_en) begin
                s_tvalid <= 1'b1; s_tdata <= 64'h0; s_tkeep <= 8'hFF; s_tlast <= 1'b0;
                s_tid <= src_rr; src_c <= src_rr; src_pos <= 12'd0;
                src_rr <= (src_rr == NCONN-1) ? 4'd0 : (src_rr + 4'd1);
            end
        end
    end
    initial src_en = 1'b0;

    // ---------------- peer model + ack writer + monitors ----------------
    // peer state
    reg [31:0] prcv [0:15];
    integer    pbuf [0:15];           // buffered (unread) bytes
    integer    drain_cnt [0:15];
    integer    dly_cnt [0:15];
    reg [31:0] pa_ackq [0:15];
    reg [15:0] pa_winq [0:15];
    reg [15:0] pa_dirty;
    // writer
    reg        w_busy;
    reg [3:0]  w_conn;
    reg [1:0]  w_step;
    reg [31:0] w_ack;
    reg [15:0] w_win;
    // frame parser
    reg [12:0] pidx;
    reg [15:0] f_iplen;
    reg [31:0] f_seq;
    reg [15:0] f_dport;
    reg [7:0]  f_flags;
    integer    pbi;
    reg [7:0]  bval;
    // monitors
    integer mon_maxexc [0:15];
    integer mon_nev    [0:15];
    integer mon_st1460 [0:15];
    integer mon_starts [0:15];
    integer mon_closed [0:15];
    integer mon_clsstale [0:15];
    integer mon_maxd   [0:15];       // max in-flight (snd_nxt - snd_una)
    integer mon_prt;
    reg [3:0] mon_rb_d;
    integer mi;
    integer m_c, m_nec;
    reg [31:0] u_diff, u_dw, u_cap, u_dw_old;
    reg [15:0] p_plen;

    initial begin
        for (mi = 0; mi < 16; mi = mi + 1) begin
            prcv[mi] = 32'h1234_0000 + mi * 32'h1000_0000;
            pbuf[mi] = 0; drain_cnt[mi] = 0; dly_cnt[mi] = 0;
            pa_ackq[mi] = 32'h1234_0000 + mi * 32'h1000_0000;
            pa_winq[mi] = WIN_INIT;
            mon_maxexc[mi] = 0; mon_nev[mi] = 0; mon_st1460[mi] = 0;
            mon_starts[mi] = 0; mon_closed[mi] = 0; mon_clsstale[mi] = 0;
            mon_maxd[mi] = 0;
        end
        pa_dirty = 16'd0;
        pidx = 13'd0; f_iplen = 16'd0; f_seq = 32'd0; f_dport = 16'd0; f_flags = 8'd0;
        w_busy = 1'b0; w_conn = 4'd0; w_step = 2'd0; w_ack = 32'd0; w_win = 16'd0;
        tb_upd_wr = 1'b0; tb_upd_id = 4'd0; tb_upd_sel = 3'd0; tb_upd_val = 32'd0;
        mon_prt = 0; mon_rb_d = 4'd0;
    end

    // TCB init (after reset released): snd_nxt = snd_una = ISN; state ESTAB; snd_wnd = WIN_INIT
    integer ti;
    initial begin
        #300;
        for (ti = 0; ti < NCONN; ti = ti + 1) begin
            u_tcb.snd_nxt_r[ti] = 32'h1234_0000 + ti * 32'h1000_0000 + INIT_EXC * 1460;
            u_tcb.snd_una_r[ti] = 32'h1234_0000 + ti * 32'h1000_0000;
            u_tcb.rcv_nxt_r[ti] = 32'h8000_0000 + ti * 32'h1000_0000;
            u_tcb.rcv_wnd_r[ti] = 16'hC000;
            u_tcb.snd_wnd_r[ti] = (INIT_EXC > 0) ? 16'd1460 : WIN_INIT;
            u_tcb.state_r[ti]   = 4'd1;
            u_tcb.wscale_r[ti]  = 4'd0;
            u_dut.whi_r[ti]     = 32'h1234_0000 + ti * 32'h1000_0000 + INIT_EXC * 1460;
        end
        src_en = 1'b1;
    end

    always @(posedge clk) begin
        if (rst_n) begin
            mon_rb_d <= rb_id;

            // ---------- monitors: excess new-max (vs peer rcv_nxt) ----------
            for (mi = 0; mi < NCONN; mi = mi + 1) begin
                u_diff = u_tcb.snd_nxt_r[mi] - prcv[mi];
                if ((u_diff < 32'h4000_0000) && (u_diff > mon_maxexc[mi])) begin
                    m_nec = u_diff - mon_maxexc[mi];
                    mon_nev[mi] = mon_nev[mi] + 1;
                    if (m_nec == MSS) mon_st1460[mi] = mon_st1460[mi] + 1;
                    if (mon_prt < 24) begin
                        mon_prt = mon_prt + 1;
                        $display("A13_CRAWL NEWMAX cyc=%0d c=%0d diff=%0d step=%0d snd_nxt=%08x prcv=%08x una=%08x",
                                 cyc, mi, u_diff, m_nec, u_tcb.snd_nxt_r[mi], prcv[mi], u_tcb.snd_una_r[mi]);
                    end
                    mon_maxexc[mi] = u_diff;
                end
                u_dw = u_tcb.snd_nxt_r[mi] - u_tcb.snd_una_r[mi];
                if ((u_dw < 32'h4000_0000) && (u_dw > mon_maxd[mi]))
                    mon_maxd[mi] = u_dw;
            end

            // ---------- monitors: start_data while own window closed ----------
            if (u_dut.start_data) begin
                m_c = u_dut.start_id;
                u_dw = u_tcb.snd_nxt_r[m_c] - u_tcb.snd_una_r[m_c];
                u_cap = (u_tcb.snd_wnd_r[m_c] < WIN_CAP) ? {16'd0, u_tcb.snd_wnd_r[m_c]} : {16'd0, WIN_CAP};
                mon_starts[m_c] = mon_starts[m_c] + 1;
                if (u_dw >= u_cap) begin   // own window closed
                    mon_closed[m_c] = mon_closed[m_c] + 1;
                    if (mon_rb_d != m_c[3:0]) mon_clsstale[m_c] = mon_clsstale[m_c] + 1;
                    if (mon_prt < 24) begin
                        mon_prt = mon_prt + 1;
                        $display("A13_CRAWL CLOSED-START cyc=%0d c=%0d rb_d=%0d dw=%0d cap=%0d",
                                 cyc, m_c, mon_rb_d, u_dw, u_cap);
                    end
                end
            end

            // ---------- frame collection (DUT -> peer) ----------
            if (m_tvalid) begin
                for (pbi = 0; pbi < 8; pbi = pbi + 1) begin
                    if (m_tkeep[7 - pbi]) begin
                        bval = m_tdata[(7 - pbi) * 8 +: 8];
                        if (pidx == 13'd16) f_iplen[15:8] <= bval;
                        if (pidx == 13'd17) f_iplen[7:0]  <= bval;
                        if (pidx == 13'd36) f_dport[15:8] <= bval;
                        if (pidx == 13'd37) f_dport[7:0]  <= bval;
                        if (pidx == 13'd38) f_seq[31:24]  <= bval;
                        if (pidx == 13'd39) f_seq[23:16]  <= bval;
                        if (pidx == 13'd40) f_seq[15:8]   <= bval;
                        if (pidx == 13'd41) f_seq[7:0]    <= bval;
                        if (pidx == 13'd47) f_flags       <= bval;
                        pidx = pidx + 13'd1;
                    end
                end
                if (m_tlast) begin
                    // ---------- peer receive processing ----------
                    m_c = f_dport - 16'd40000;
                    p_plen = f_iplen - 16'd40;        // plen
                    if ((m_c < NCONN) && (p_plen > 0)) begin
                        if ((f_seq == prcv[m_c]) && (pbuf[m_c] + p_plen <= RCVBUF)) begin
                            prcv[m_c] <= prcv[m_c] + p_plen;
                            pbuf[m_c] <= pbuf[m_c] + p_plen;
                            pa_ackq[m_c] <= prcv[m_c] + p_plen;
                            pa_winq[m_c] <= RCVBUF - (pbuf[m_c] + p_plen);
                            pa_dirty[m_c] <= 1'b1;
                            dly_cnt[m_c] <= ACK_DLY;
                            if (pbuf[m_c] + p_plen == RCVBUF) drain_cnt[m_c] <= DRAIN_DLY;
                        end else begin
                            // dup / out-of-window: re-ACK current state
                            pa_ackq[m_c] <= prcv[m_c];
                            pa_winq[m_c] <= RCVBUF - pbuf[m_c];
                            pa_dirty[m_c] <= 1'b1;
                            dly_cnt[m_c] <= ACK_DLY;
                        end
                    end
                    pidx = 13'd0;
                end
            end

            // ---------- peer app drain ----------
            for (mi = 0; mi < NCONN; mi = mi + 1) begin
                if (drain_cnt[mi] != 0) begin
                    drain_cnt[mi] <= drain_cnt[mi] - 1;
                    if (drain_cnt[mi] == 1) begin
                        pbuf[mi] <= (pbuf[mi] >= MSS) ? (pbuf[mi] - MSS) : 0;
                        pa_ackq[mi] <= prcv[mi];
                        pa_winq[mi] <= RCVBUF - ((pbuf[mi] >= MSS) ? (pbuf[mi] - MSS) : 0);
                        pa_dirty[mi] <= 1'b1;
                        dly_cnt[mi] <= ACK_DLY;
                    end
                end
                if (dly_cnt[mi] != 0) dly_cnt[mi] <= dly_cnt[mi] - 1;
            end

            // ---------- TCB ack writer (2-step: snd_una then snd_wnd) ----------
            if (!w_busy) begin
                tb_upd_wr <= 1'b0;
                if (pa_dirty != 16'd0) begin
                    m_c = -1;
                    for (mi = NCONN - 1; mi >= 0; mi = mi - 1)
                        if (pa_dirty[mi] && (dly_cnt[mi] == 0)) m_c = mi;
                    if (m_c >= 0) begin
                        w_conn <= m_c[3:0];
                        w_ack  <= pa_ackq[m_c];
                        w_win  <= pa_winq[m_c];
                        w_step <= 2'd0;
                        w_busy <= 1'b1;
                        pa_dirty[m_c] <= 1'b0;
                        tb_upd_wr  <= 1'b1;
                        tb_upd_id  <= m_c[3:0];
                        tb_upd_sel <= 3'd2;                 // snd_una
                        tb_upd_val <= pa_ackq[m_c];
                    end
                end
            end else if (tb_upd_wr && tb_gnt) begin
                if (w_step == 2'd0) begin
                    w_step <= 2'd1;
                    tb_upd_sel <= 3'd4;                 // snd_wnd
                    tb_upd_val <= {16'b0, w_win};
                end else begin
                    tb_upd_wr <= 1'b0;
                    w_busy <= 1'b0;
                end
            end

            // ---------- progress ----------
            if (cyc % 50000 == 0)
                $display("A13_CRAWL PROG cyc=%0d stat_retx=%0d frames=%0d una0=%08x nxt0=%08x prcv0=%08x",
                         cyc, stat_retx, stat_frames, u_tcb.snd_una_r[0], u_tcb.snd_nxt_r[0], prcv[0]);
            // ---------- summary at CY_MAX ----------
            if (cyc == CY_MAX) begin
                $display("=== A13_CRAWL SUMMARY cyc=%0d stat_retx=%0d stat_frames=%0d", cyc, stat_retx, stat_frames);
                for (mi = 0; mi < NCONN; mi = mi + 1) begin
                    $display("A13_CRAWL CONN %0d: snd_una=%08x snd_nxt=%08x prcv=%08x maxexc=%0d nev=%0d step1460=%0d starts=%0d closed=%0d closed_stale=%0d maxd=%0d",
                             mi, u_tcb.snd_una_r[mi], u_tcb.snd_nxt_r[mi], prcv[mi],
                             mon_maxexc[mi], mon_nev[mi], mon_st1460[mi],
                             mon_starts[mi], mon_closed[mi], mon_clsstale[mi], mon_maxd[mi]);
                end
                $display("A13_CRAWL DONE");
                $finish;
            end
        end
    end
endmodule
