`timescale 1ns/1ps
// ===========================================================================
// tb_a13_param.v -- NEW parameterized A13 research TB (does NOT replace tb_a13_crawl.v)
//   Derived from tb/tb_a13_crawl.v (same TCB arbiter, tcb N=16, peer model, TCP parser).
//   Additions (all opt-in via xvlog -d MACRO=...):
//     * NCONN / INIT_EXC / PERSIST_EN / RTO_LIM / PS_BASE / PS_MAX overridable
//     * SRC_MODE: 0=legacy strict round-robin (anchor), 1=random burst/same-conn repeat,
//       2=hotspot conn0 bias + random gaps
//     * TREADY_MODE: 0=m_axis_tready const 1 (anchor), 1=random burst stalls
//       (parser correctly gated by m_tvalid && m_tready)
//     * ACK_JIT / DRAIN_JIT: random extra cycles on peer ACK / drain delays
//     * Wire seq-hole monitor on LOSSLESS peer link:
//         hole = (f_seq > prcv[conn]) on data segment arrival (peer contiguous rcv_nxt)
//         mon_hole_all counted from reset release, mon_hole_late from SETTLE_CYC
//     * closed breakdown: closed_infl (dw>0) vs closed_dw0 (dw==0, cap==0) vs closed_stale
//     * Per-connection liveness: peer prcv advance >= MIN_PROG bytes for EVERY conn
//     * Machine verdict line: A13_PARAM_VERDICT PASS|FAIL + A13_PARAM DONE
//   Lossless-link assumption: m_axis_tready backpressure only stalls beats, never
//   drops beats; TB peer parser consumes exactly accepted beats.
// ===========================================================================
module tb_a13_param;
    `ifndef A13_NCONN
        `define A13_NCONN 8
    `endif
    `ifndef A13_RTO_LIM
        `define A13_RTO_LIM 16
    `endif
    `ifndef A13_CY_MAX
        `define A13_CY_MAX 1200000
    `endif
    `ifndef A13_INIT_EXC
        `define A13_INIT_EXC 0
    `endif
    `ifndef A13_PERSIST_EN
        `define A13_PERSIST_EN 0
    `endif
    `ifndef A13_PS_BASE
        `define A13_PS_BASE 3051758
    `endif
    `ifndef A13_PS_MAX
        `define A13_PS_MAX 36621094
    `endif
    `ifndef A13_SEED
        `define A13_SEED 32'h12345678
    `endif
    `ifndef A13_SRC_MODE
        `define A13_SRC_MODE 0
    `endif
    `ifndef A13_GAP_MAX
        `define A13_GAP_MAX 64
    `endif
    `ifndef A13_TREADY_MODE
        `define A13_TREADY_MODE 0
    `endif
    `ifndef A13_ACK_JIT
        `define A13_ACK_JIT 0
    `endif
    `ifndef A13_DRAIN_JIT
        `define A13_DRAIN_JIT 0
    `endif
    `ifndef A13_SETTLE_CYC
        `define A13_SETTLE_CYC 20000
    `endif
    `ifndef A13_MIN_PROG
        `define A13_MIN_PROG 50000
    `endif
    `ifndef A13_RCVBUF
        `define A13_RCVBUF 2920
    `endif
    `ifndef A13_ACK_DLY
        `define A13_ACK_DLY 1500
    `endif
    `ifndef A13_DRAIN_DLY
        `define A13_DRAIN_DLY 2000
    `endif

    localparam integer NCONN        = `A13_NCONN;
    localparam [15:0]  WIN_CAP      = 16'h8000;
    localparam integer RTO_LIM      = `A13_RTO_LIM;
    localparam integer RCVBUF       = `A13_RCVBUF;
    localparam integer MSS          = 1460;
    localparam integer CY_MAX       = `A13_CY_MAX;
    localparam integer ACK_DLY      = `A13_ACK_DLY;
    localparam integer DRAIN_DLY    = `A13_DRAIN_DLY;
    localparam [15:0]  WIN_INIT     = 16'd2920;
    localparam integer INIT_EXC     = `A13_INIT_EXC;
    localparam         PERSIST_EN   = (`A13_PERSIST_EN != 0);
    localparam [25:0]  PS_BASE      = `A13_PS_BASE;
    localparam [25:0]  PS_MAX       = `A13_PS_MAX;
    localparam [31:0]  SEED         = `A13_SEED;
    localparam integer SRC_MODE     = `A13_SRC_MODE;
    localparam integer GAP_MAX      = `A13_GAP_MAX;
    localparam integer TREADY_MODE  = `A13_TREADY_MODE;
    localparam integer ACK_JIT      = `A13_ACK_JIT;
    localparam integer DRAIN_JIT    = `A13_DRAIN_JIT;
    localparam integer SETTLE_CYC   = `A13_SETTLE_CYC;
    localparam integer MIN_PROG     = `A13_MIN_PROG;

    function [31:0] xs32;
        input [31:0] x;
        reg [31:0] y;
        begin
            y = x;
            y = y ^ (y << 13);
            y = y ^ (y >> 17);
            y = y ^ (y << 5);
            xs32 = (y == 32'd0) ? 32'h1 : y;
        end
    endfunction

    reg clk, rst_n;
    initial clk = 1'b0;
    always #3.2 clk = ~clk;

    integer cyc;
    initial cyc = 0;
    always @(posedge clk) cyc <= cyc + 1;

    initial begin
        rst_n = 1'b0;
        #200 rst_n = 1'b1;
    end

    reg [31:0] rng_src, rng_io;
    initial begin
        rng_src = SEED;
        rng_io  = ~SEED ^ 32'h9E3779B9;
        if (rng_io == 32'd0) rng_io = 32'h13579BDF;
    end
    always @(posedge clk) begin
        if (!rst_n) begin
            rng_src <= SEED;
            rng_io  <= (~SEED ^ 32'h9E3779B9) | 32'd1;
        end else begin
            rng_src <= xs32(rng_src);
            rng_io  <= xs32(rng_io);
        end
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
    reg  m_tready;

    reg  [63:0] s_tdata;
    reg  [7:0]  s_tkeep;
    reg         s_tvalid, s_tlast;
    reg  [3:0]  s_tid;

    tcp_tx_frame #(.RING_CAP(WIN_CAP), .RTO_LIM(RTO_LIM),
                   .PERSIST_EN(PERSIST_EN),
                   .PS_BASE(PS_BASE), .PS_MAX(PS_MAX)) u_dut (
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
        .m_axis_tready(m_tready), .m_axis_tlast(m_tlast),
        .stat_frames(stat_frames), .stat_bytes(stat_bytes), .stat_ack(), .stat_ack_drop(),
        .stat_eend(), .stat_drop_len(), .stat_fin(), .stat_rst(), .stat_tlast_in(),
        .stat_winstall(), .stat_winstall_cap(), .o_win_at_winstall(),
        .dbg_wnd_open(), .dbg_pay_full(), .dbg_sready(), .dbg_saxis_tvalid(),
        .dbg_plen_r(), .dbg_state(), .dbg_pay_wptr(), .dbg_pay_rptr(),
        .dbg_pay_full2(), .dbg_pay_empty(), .dbg_plen(), .o_port()
    );

    // ---------------- TX output backpressure model ----------------
    reg [15:0] bp_cnt;
    initial begin m_tready = 1'b1; bp_cnt = 16'd0; end
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            m_tready <= 1'b1; bp_cnt <= 16'd0;
        end else if (TREADY_MODE == 0) begin
            m_tready <= 1'b1; bp_cnt <= 16'd0;
        end else if (bp_cnt != 16'd0) begin
            m_tready <= 1'b0; bp_cnt <= bp_cnt - 16'd1;
        end else begin
            m_tready <= 1'b1;
            if (rng_io[11:0] < 12'd48)
                bp_cnt <= {8'd0, rng_io[19:12]} % 16'd120 + 16'd8;
        end
    end

    // ---------------- app source ----------------
    reg [3:0]  src_c;
    reg [11:0] src_pos;
    reg [3:0]  src_rr;
    reg        src_en;
    integer    src_gap;
    integer    nc;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            s_tvalid <= 1'b0; s_tdata <= 64'd0; s_tkeep <= 8'h00; s_tlast <= 1'b0;
            s_tid <= 4'd0; src_c <= 4'd0; src_pos <= 12'd0; src_rr <= 4'd0;
            src_gap <= 0;
        end else begin
            if (s_tvalid) begin
                if (s_tready) begin
                    if (s_tlast) begin
                        s_tvalid <= 1'b0;
                        if (SRC_MODE != 0) begin
                            if (GAP_MAX <= 1) src_gap <= 0;
                            else src_gap <= {16'd0, rng_src[15:0]} % GAP_MAX;
                        end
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
                if (SRC_MODE == 0) begin
                    s_tvalid <= 1'b1; s_tdata <= 64'h0; s_tkeep <= 8'hFF; s_tlast <= 1'b0;
                    s_tid <= src_rr; src_c <= src_rr; src_pos <= 12'd0;
                    src_rr <= (src_rr == NCONN-1) ? 4'd0 : (src_rr + 4'd1);
                end else if (src_gap > 0) begin
                    src_gap <= src_gap - 1;
                end else begin
                    if (SRC_MODE == 1) begin
                        if (rng_src[7:0] < 8'd102) nc = src_rr;
                        else nc = {28'd0, rng_src[19:16]} % NCONN;
                    end else begin
                        if (rng_src[7:0] < 8'd128) nc = 0;
                        else nc = {28'd0, rng_src[19:16]} % NCONN;
                    end
                    s_tvalid <= 1'b1; s_tdata <= 64'h0; s_tkeep <= 8'hFF; s_tlast <= 1'b0;
                    s_tid <= nc[3:0]; src_c <= nc[3:0]; src_pos <= 12'd0;
                    src_rr <= nc[3:0];
                end
            end
        end
    end
    initial src_en = 1'b0;

    // ---------------- peer model + ack writer + monitors ----------------
    reg [31:0] prcv [0:15];
    integer    pbuf [0:15];
    integer    drain_cnt [0:15];
    integer    dly_cnt [0:15];
    reg [31:0] pa_ackq [0:15];
    reg [15:0] pa_winq [0:15];
    reg [15:0] pa_dirty;
    reg        w_busy;
    reg [3:0]  w_conn;
    reg [1:0]  w_step;
    reg [31:0] w_ack;
    reg [15:0] w_win;
    reg [12:0] pidx;
    reg [15:0] f_iplen;
    reg [31:0] f_seq;
    reg [15:0] f_dport;
    reg [7:0]  f_flags;
    integer    pbi;
    reg [7:0]  bval;
    integer    mon_maxexc [0:15];
    integer    mon_nev    [0:15];
    integer    mon_st1460 [0:15];
    integer    mon_starts [0:15];
    integer    mon_closed [0:15];
    integer    mon_clsstale [0:15];
    integer    mon_maxd   [0:15];
    integer    mon_cls_infl [0:15];
    integer    mon_cls_dw0  [0:15];
    integer    mon_hole_all [0:15];
    integer    mon_hole_late[0:15];
    integer    mon_max_hgap [0:15];
    integer    mon_wrong_sample [0:15];
    integer    mon_prt;
    reg [3:0]  mon_rb_d;
    integer mi;
    integer m_c, m_nec;
    reg [31:0] u_diff, u_dw, u_cap;
    reg [15:0] p_plen;
    integer tmp_prog, isn_v;

    initial begin
        for (mi = 0; mi < 16; mi = mi + 1) begin
            prcv[mi] = 32'h1234_0000 + mi * 32'h1000_0000;
            pbuf[mi] = 0; drain_cnt[mi] = 0; dly_cnt[mi] = 0;
            pa_ackq[mi] = 32'h1234_0000 + mi * 32'h1000_0000;
            pa_winq[mi] = WIN_INIT;
            mon_maxexc[mi] = 0; mon_nev[mi] = 0; mon_st1460[mi] = 0;
            mon_starts[mi] = 0; mon_closed[mi] = 0; mon_clsstale[mi] = 0;
            mon_maxd[mi] = 0;
            mon_cls_infl[mi] = 0; mon_cls_dw0[mi] = 0;
            mon_hole_all[mi] = 0; mon_hole_late[mi] = 0; mon_max_hgap[mi] = 0;
            mon_wrong_sample[mi] = 0;
        end
        pa_dirty = 16'd0;
        pidx = 13'd0; f_iplen = 16'd0; f_seq = 32'd0; f_dport = 16'd0; f_flags = 8'd0;
        w_busy = 1'b0; w_conn = 4'd0; w_step = 2'd0; w_ack = 32'd0; w_win = 16'd0;
        tb_upd_wr = 1'b0; tb_upd_id = 4'd0; tb_upd_sel = 3'd0; tb_upd_val = 32'd0;
        mon_prt = 0; mon_rb_d = 4'd0;
    end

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

    integer fail_cnt;
    integer aj_v, dj_v;

    always @(posedge clk) begin
        if (rst_n) begin
            mon_rb_d <= rb_id;

            for (mi = 0; mi < NCONN; mi = mi + 1) begin
                u_diff = u_tcb.snd_nxt_r[mi] - prcv[mi];
                if ((u_diff < 32'h4000_0000) && (u_diff > mon_maxexc[mi])) begin
                    m_nec = u_diff - mon_maxexc[mi];
                    mon_nev[mi] = mon_nev[mi] + 1;
                    if (m_nec == MSS) mon_st1460[mi] = mon_st1460[mi] + 1;
                    mon_maxexc[mi] = u_diff;
                end
                u_dw = u_tcb.snd_nxt_r[mi] - u_tcb.snd_una_r[mi];
                if ((u_dw < 32'h4000_0000) && (u_dw > mon_maxd[mi]))
                    mon_maxd[mi] = u_dw;
            end

            if (u_dut.start_data) begin
                m_c = u_dut.start_id;
                u_dw = u_tcb.snd_nxt_r[m_c] - u_tcb.snd_una_r[m_c];
                u_cap = (u_tcb.snd_wnd_r[m_c] < WIN_CAP) ? {16'd0, u_tcb.snd_wnd_r[m_c]} : {16'd0, WIN_CAP};
                mon_starts[m_c] = mon_starts[m_c] + 1;
                if (mon_rb_d != s_tid) mon_wrong_sample[m_c] = mon_wrong_sample[m_c] + 1;
                if (u_dw >= u_cap) begin
                    mon_closed[m_c] = mon_closed[m_c] + 1;
                    if (u_dw > 0) mon_cls_infl[m_c] = mon_cls_infl[m_c] + 1;
                    else mon_cls_dw0[m_c] = mon_cls_dw0[m_c] + 1;
                    if (mon_rb_d != m_c[3:0]) begin
                        mon_clsstale[m_c] = mon_clsstale[m_c] + 1;
                        if (mon_prt < 24) begin
                            mon_prt = mon_prt + 1;
                            $display("A13_PARAM CLOSED_STALE cyc=%0d c=%0d rb_d=%0d dw=%0d cap=%0d", cyc, m_c, mon_rb_d, u_dw, u_cap);
                        end
                    end
                end
            end

            // Frame collection gated by m_tvalid && m_tready (required when tready stalls)
            if (m_tvalid && m_tready) begin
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
                    m_c = f_dport - 16'd40000;
                    p_plen = f_iplen - 16'd40;
                    if ((m_c >= 0) && (m_c < NCONN) && (p_plen > 0)) begin
                        // Lossless link: f_seq > prcv is a sequence hole / skip (FIRST LEAK).
                        // ISN ~0x12340000 and per-conn traffic << 2^31 => unsigned compare exact.
                        if (f_seq > prcv[m_c]) begin
                            mon_hole_all[m_c] = mon_hole_all[m_c] + 1;
                            if (cyc >= SETTLE_CYC) mon_hole_late[m_c] = mon_hole_late[m_c] + 1;
                            if ((f_seq - prcv[m_c]) > mon_max_hgap[m_c])
                                mon_max_hgap[m_c] = f_seq - prcv[m_c];
                            if (mon_hole_all[m_c] <= 5)
                                $display("A13_PARAM HOLE cyc=%0d c=%0d seq=%08x prcv=%08x gap=%0d plen=%0d",
                                         cyc, m_c, f_seq, prcv[m_c], f_seq - prcv[m_c], p_plen);
                        end
                        if ((f_seq == prcv[m_c]) && (pbuf[m_c] + p_plen <= RCVBUF)) begin
                            prcv[m_c] <= prcv[m_c] + p_plen;
                            pbuf[m_c] <= pbuf[m_c] + p_plen;
                            pa_ackq[m_c] <= prcv[m_c] + p_plen;
                            pa_winq[m_c] <= RCVBUF - (pbuf[m_c] + p_plen);
                            pa_dirty[m_c] <= 1'b1;
                            aj_v = (ACK_JIT > 0) ? ({20'd0, rng_io[11:0]} % ACK_JIT) : 0;
                            dly_cnt[m_c] <= ACK_DLY + aj_v;
                            if (pbuf[m_c] + p_plen == RCVBUF) begin
                                dj_v = (DRAIN_JIT > 0) ? ({20'd0, rng_io[23:12]} % DRAIN_JIT) : 0;
                                drain_cnt[m_c] <= DRAIN_DLY + dj_v;
                            end
                        end else begin
                            pa_ackq[m_c] <= prcv[m_c];
                            pa_winq[m_c] <= RCVBUF - pbuf[m_c];
                            pa_dirty[m_c] <= 1'b1;
                            aj_v = (ACK_JIT > 0) ? ({20'd0, rng_io[11:0]} % ACK_JIT) : 0;
                            dly_cnt[m_c] <= ACK_DLY + aj_v;
                        end
                    end
                    pidx = 13'd0;
                end
            end

            for (mi = 0; mi < NCONN; mi = mi + 1) begin
                if (drain_cnt[mi] != 0) begin
                    drain_cnt[mi] <= drain_cnt[mi] - 1;
                    if (drain_cnt[mi] == 1) begin
                        pbuf[mi] <= (pbuf[mi] >= MSS) ? (pbuf[mi] - MSS) : 0;
                        pa_ackq[mi] <= prcv[mi];
                        pa_winq[mi] <= RCVBUF - ((pbuf[mi] >= MSS) ? (pbuf[mi] - MSS) : 0);
                        pa_dirty[mi] <= 1'b1;
                        aj_v = (ACK_JIT > 0) ? (({20'd0, rng_io[11:0]} + mi * 73) % ACK_JIT) : 0;
                        dly_cnt[mi] <= ACK_DLY + aj_v;
                    end
                end
                if (dly_cnt[mi] != 0) dly_cnt[mi] <= dly_cnt[mi] - 1;
            end

            // TCB ack writer (2-step: snd_una then snd_wnd) -- verbatim from tb_a13_crawl.v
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
                        tb_upd_sel <= 3'd2;
                        tb_upd_val <= pa_ackq[m_c];
                    end
                end
            end else if (tb_upd_wr && tb_gnt) begin
                if (w_step == 2'd0) begin
                    w_step <= 2'd1;
                    tb_upd_sel <= 3'd4;
                    tb_upd_val <= {16'b0, w_win};
                end else begin
                    tb_upd_wr <= 1'b0;
                    w_busy <= 1'b0;
                end
            end

            if (cyc == CY_MAX) begin
                fail_cnt = 0;
                $display("=== A13_PARAM SUMMARY cyc=%0d stat_retx=%0d stat_frames=%0d nconn=%0d rto_lim=%0d init_exc=%0d persist=%0d src_mode=%0d tready_mode=%0d seed=%0d",
                         cyc, stat_retx, stat_frames, NCONN, RTO_LIM, INIT_EXC, PERSIST_EN, SRC_MODE, TREADY_MODE, SEED);
                for (mi = 0; mi < NCONN; mi = mi + 1) begin
                    isn_v = 32'h1234_0000 + mi * 32'h1000_0000;
                    tmp_prog = prcv[mi] - isn_v;
                    $display("A13_PARAM CONN %0d: snd_una=%08x snd_nxt=%08x prcv=%08x maxexc=%0d nev=%0d step1460=%0d starts=%0d closed=%0d closed_stale=%0d maxd=%0d prog=%0d hole_all=%0d hole_late=%0d max_hgap=%0d cls_infl=%0d cls_dw0=%0d wrong_sample=%0d",
                             mi, u_tcb.snd_una_r[mi], u_tcb.snd_nxt_r[mi], prcv[mi],
                             mon_maxexc[mi], mon_nev[mi], mon_st1460[mi],
                             mon_starts[mi], mon_closed[mi], mon_clsstale[mi], mon_maxd[mi],
                             tmp_prog, mon_hole_all[mi], mon_hole_late[mi], mon_max_hgap[mi],
                             mon_cls_infl[mi], mon_cls_dw0[mi], mon_wrong_sample[mi]);
                    if (mon_clsstale[mi] != 0) begin
                        fail_cnt = fail_cnt + 1;
                        $display("A13_PARAM FAIL_REASON conn=%0d closed_stale=%0d", mi, mon_clsstale[mi]);
                    end
                    if (tmp_prog < MIN_PROG) begin
                        fail_cnt = fail_cnt + 1;
                        $display("A13_PARAM FAIL_REASON conn=%0d low_prog=%0d min_prog=%0d", mi, tmp_prog, MIN_PROG);
                    end
                    if (mon_hole_late[mi] != 0) begin
                        fail_cnt = fail_cnt + 1;
                        $display("A13_PARAM FAIL_REASON conn=%0d hole_late=%0d", mi, mon_hole_late[mi]);
                    end
                    if ((INIT_EXC == 0) && (mon_hole_all[mi] != 0)) begin
                        fail_cnt = fail_cnt + 1;
                        $display("A13_PARAM FAIL_REASON conn=%0d hole_all_clean=%0d", mi, mon_hole_all[mi]);
                    end
                end
                if (stat_frames == 0) begin
                    fail_cnt = fail_cnt + 1;
                    $display("A13_PARAM FAIL_REASON stat_frames=0");
                end
                if (fail_cnt == 0)
                    $display("A13_PARAM_VERDICT PASS nconn=%0d cyc=%0d stat_frames=%0d", NCONN, cyc, stat_frames);
                else
                    $display("A13_PARAM_VERDICT FAIL errs=%0d nconn=%0d cyc=%0d", fail_cnt, NCONN, cyc);
                $display("A13_PARAM DONE");
            end
        end
    end

    // Monitor-only tx_upd_wr clustering measurement; $finish delayed to CY_MAX+2 so
    // no summary line races with simulation termination.
    reg [6:0] tw_hist;
    integer tw_run, max_tx_run, max_ones7, k_i, ones7_v;
    initial begin tw_hist = 7'd0; tw_run = 0; max_tx_run = 0; max_ones7 = 0; end
    always @(posedge clk) begin
        if (!rst_n) begin
            tw_hist = 7'd0; tw_run = 0; max_tx_run = 0; max_ones7 = 0;
        end else begin
            if (tx_upd_wr) tw_run = tw_run + 1; else tw_run = 0;
            if (tw_run > max_tx_run) max_tx_run = tw_run;
            ones7_v = tx_upd_wr ? 1 : 0;
            for (k_i = 0; k_i < 6; k_i = k_i + 1)
                if (tw_hist[k_i]) ones7_v = ones7_v + 1;
            if (ones7_v > max_ones7) max_ones7 = ones7_v;
            tw_hist = {tw_hist[5:0], tx_upd_wr};
            if (cyc == CY_MAX)
                $display("A13_PARAM_TXWR max_tx_run=%0d max_ones7=%0d", max_tx_run, max_ones7);
            if (cyc == CY_MAX + 2)
                $finish;
        end
    end
endmodule
