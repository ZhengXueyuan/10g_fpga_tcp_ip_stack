`timescale 1ns/1ps
// ===========================================================================
// tb_rx_pend_xconn.v -- Directed unit A/B test for tcp_rx single shared pend_id
// (candidate A from A13_CLIMB_DESIGN_20261219.md), NEW file, monitor+stimulus only.
//   Instantiates real tcp_rx + tcb + tcp_cam with wrapper-equivalent write priority:
//     TX synthetic blocker (writes snd_nxt[9] only) > RX drain > cfg init port.
//   Scenarios (selected via -d RX_SCEN=... in opts.f):
//     0: F_A(conn2, advancing ACK ack=ACK_A) -> TX blocks gnt -> F_B(conn5, ack_ok
//        but NON-advancing ack==snd_una_B, win=WIN_B) fend at T_A+8 while A's
//        pend_una still unwritten -> release block -> observe TCB commits.
//     1: same timing but F_B also advancing (ack=ACK_B): same-field coalescing.
//     2: single-connection (conn2 only) 80 mixed ACK frames + LFSR tx_block
//        (56% blocked) -> RX_COMMIT trace + final TCB used for exact A/B diff.
// ===========================================================================
module tb_rx_pend_xconn;
    `ifndef RX_SCEN
        `define RX_SCEN 0
    `endif
    localparam integer SCEN = `RX_SCEN;

    localparam [3:0]  CID_A   = 4'd2;
    localparam [3:0]  CID_B   = 4'd5;
    localparam [31:0] PEER_IP = 32'hC0A8_6401;
    localparam [31:0] BRD_IP  = 32'hC0A8_6402;

    localparam [31:0] RCV_A0  = 32'h4000_0000;
    localparam [31:0] RCV_B0  = 32'h5000_0000;
    localparam [31:0] UNA_A0  = 32'h2000_0000;
    localparam [31:0] SNX_A0  = 32'h2000_8000;
    localparam [31:0] ACK_A   = 32'h2000_1000;
    localparam [31:0] UNA_B0  = 32'h3000_0000;
    localparam [31:0] SNX_B0  = 32'h3000_8000;
    localparam [31:0] ACK_B   = 32'h3000_2000;
    localparam [15:0] WIN_A   = 16'h1111;
    localparam [15:0] WIN_B   = 16'h3333;

    reg clk, rst_n;
    initial clk = 1'b0;
    always #3.2 clk = ~clk;
    initial begin rst_n = 1'b0; #120 rst_n = 1'b1; end

    integer cyc;
    initial cyc = 0;
    always @(posedge clk) cyc <= cyc + 1;

    reg         blk_lfsr_en, blk_manual;
    reg  [31:0] blk_lfsr;
    reg         tx_block;

    reg         cfg_upd_wr;
    reg  [3:0]  cfg_upd_id;
    reg  [2:0]  cfg_upd_sel;
    reg  [31:0] cfg_upd_val;

    reg         cam_cfg_wr;
    reg  [3:0]  cam_cfg_addr;
    reg  [31:0] cam_cfg_sip, cam_cfg_dip;
    reg  [15:0] cam_cfg_sport, cam_cfg_dport;
    reg  [47:0] cam_cfg_dmac;

    reg  [63:0] s_tdata;
    reg  [7:0]  s_tkeep;
    reg         s_tvalid, s_tlast, s_tuser;
    wire        s_tready;
    wire [63:0] m_tdata;
    wire [7:0]  m_tkeep;
    wire        m_tvalid, m_tlast;
    wire [1:0]  m_tuser;

    wire [3:0]  ra_id;
    wire [31:0] ra_rcv_nxt, ra_snd_nxt, ra_snd_una;
    wire [15:0] ra_rcv_wnd;
    wire [3:0]  ra_state, ra_wscale;

    wire        rx_upd_wr;
    wire [3:0]  rx_upd_id;
    wire [2:0]  rx_upd_sel;
    wire [31:0] rx_upd_val;

    wire [31:0] cam_q_sip, cam_q_dip;
    wire [15:0] cam_q_sport, cam_q_dport;
    wire        cam_q_hit;
    wire [3:0]  cam_q_id;

    // Wrapper-equivalent priority: TX > RX > cfg
    wire sel_tx  = tx_block;
    wire sel_rx  = !sel_tx && rx_upd_wr;
    wire sel_cfg = !sel_tx && !sel_rx && cfg_upd_wr;
    wire tcb_wr  = sel_tx || sel_rx || sel_cfg;
    wire [2:0] tcb_sel = sel_tx ? 3'd1 : (sel_rx ? rx_upd_sel : cfg_upd_sel);
    wire [3:0] tcb_id  = sel_tx ? 4'd9 : (sel_rx ? rx_upd_id  : cfg_upd_id);
    wire [31:0] tcb_val= sel_tx ? 32'd0 : (sel_rx ? rx_upd_val : cfg_upd_val);
    wire rx_upd_gnt    = sel_rx;

    function [31:0] xs32;
        input [31:0] x;
        reg [31:0] y;
        begin
            y = x ^ (x << 13);
            y = y ^ (y >> 17);
            y = y ^ (y << 5);
            xs32 = (y == 32'd0) ? 32'h1 : y;
        end
    endfunction

    // Race-free negedge output update for synthetic TX occupancy
    always @(negedge clk or negedge rst_n) begin
        if (!rst_n) begin
            tx_block <= 1'b0;
            blk_lfsr <= 32'h12345678;
        end else begin
            blk_lfsr <= xs32(blk_lfsr);
            if (blk_lfsr_en) tx_block <= (blk_lfsr[3:0] < 4'd9);
            else tx_block <= blk_manual;
        end
    end

    tcb #(.N(16), .WIN_CAP(16'h8000)) u_tcb (
        .clk(clk), .rst_n(rst_n),
        .ra_id(ra_id), .ra_rcv_nxt(ra_rcv_nxt), .ra_snd_nxt(ra_snd_nxt),
        .ra_snd_una(ra_snd_una), .ra_rcv_wnd(ra_rcv_wnd), .ra_snd_wnd(),
        .ra_state(ra_state), .ra_wscale(ra_wscale),
        .rb_id(4'd0), .rb_rcv_nxt(), .rb_snd_nxt(), .rb_snd_una(),
        .rb_rcv_wnd(), .rb_snd_wnd(), .rb_state(),
        .win_id(4'd0), .win_open(), .win_inflight(), .win_wnd_eff(),
        .rc_id(4'd0), .rc_rcv_nxt(), .rc_snd_nxt(), .rc_snd_una(),
        .rc_rcv_wnd(), .rc_snd_wnd(), .rc_state(),
        .dbg_state_all(), .dbg_snd_nxt0(), .dbg_snd_una0(), .dbg_rcv_nxt0(),
        .dbg_snd_wnd0(), .dbg_wscale0(), .dbg_state0(),
        .upd_wr(tcb_wr), .upd_id(tcb_id), .upd_sel(tcb_sel), .upd_val(tcb_val)
    );

    tcp_cam u_cam (
        .clk(clk), .rst_n(rst_n),
        .cfg_wr(cam_cfg_wr), .cfg_addr(cam_cfg_addr),
        .cfg_sip(cam_cfg_sip), .cfg_dip(cam_cfg_dip),
        .cfg_sport(cam_cfg_sport), .cfg_dport(cam_cfg_dport), .cfg_dmac(cam_cfg_dmac),
        .q_sip(cam_q_sip), .q_dip(cam_q_dip), .q_sport(cam_q_sport), .q_dport(cam_q_dport),
        .q_id(cam_q_id), .q_hit(cam_q_hit),
        .rd_id(4'd0), .rd_dmac(), .rd_sip(), .rd_dip(), .rd_sport(), .rd_dport()
    );

    wire fend;
    wire [31:0] stat_pass, stat_drop_nonmatch, stat_drop_ipcsum;

    tcp_rx #(.SNDWND_GUARD(1'b1)) u_rx (
        .ACC_MARGIN(16'd0), .clk(clk), .rst_n(rst_n),
        .s_axis_tdata(s_tdata), .s_axis_tkeep(s_tkeep), .s_axis_tvalid(s_tvalid),
        .s_axis_tready(s_tready), .s_axis_tlast(s_tlast), .s_axis_tuser(s_tuser),
        .s_axis_tcrs(1'b1), .s_axis_terr(1'b0),
        .cfg_suppress_data_ack(1'b1),
        .m_axis_tdata(m_tdata), .m_axis_tkeep(m_tkeep), .m_axis_tvalid(m_tvalid),
        .m_axis_tready(1'b1), .m_axis_tlast(m_tlast), .m_axis_tuser(m_tuser),
        .fend(fend), .ferr(),
        .meta_valid(), .meta_src_ip(), .meta_src_port(), .meta_len(), .meta_conn_id(), .meta_seq(),
        .ra_id(ra_id), .ra_rcv_nxt(ra_rcv_nxt), .ra_snd_nxt(ra_snd_nxt),
        .ra_snd_una(ra_snd_una), .ra_rcv_wnd(ra_rcv_wnd), .ra_state(ra_state),
        .ra_wscale(ra_wscale), .ra_retx_hi(32'd0), .ra_retx_active(1'b0),
        .upd_wr(rx_upd_wr), .upd_id(rx_upd_id), .upd_sel(rx_upd_sel), .upd_val(rx_upd_val),
        .upd_gnt(rx_upd_gnt),
        .ack_req(), .ack_id(), .ack_val(), .retx_req(), .retx_id(), .retx_gnt(1'b0),
        .syn_v(), .syn_smac(), .syn_sip(), .syn_sport(), .syn_dport(), .syn_seq(), .syn_wnd(),
        .ack_obs(), .ack_obs_id(),
        .cam_q_sip(cam_q_sip), .cam_q_dip(cam_q_dip), .cam_q_sport(cam_q_sport), .cam_q_dport(cam_q_dport),
        .cam_q_hit(cam_q_hit), .cam_q_id(cam_q_id),
        .stat_pass(stat_pass), .stat_drop_nonmatch(stat_drop_nonmatch),
        .stat_drop_ipcsum(stat_drop_ipcsum), .stat_drop_crc(), .stat_drop_seq(), .stat_ack(),
        .stat_ack_adv(), .stat_bytes(), .stat_drop_trunc(), .dbg_stat_words_in()
    );

    reg mon_en;
    always @(posedge clk) begin
        if (rst_n && mon_en && sel_rx)
            $display("RX_COMMIT cyc=%0d id=%0d sel=%0d val=%08x", cyc, tcb_id, tcb_sel, tcb_val);
    end

    reg [7:0] fbuf [0:59];
    task build_ack;
        input [31:0] sip, dip;
        input [15:0] sport, dport;
        input [31:0] seq_v, ack_v;
        input [15:0] win_v;
        input [15:0] ipid;
        integer j;
        integer sum, ck;
        begin
            for (j = 0; j < 60; j = j + 1) fbuf[j] = 8'h00;
            fbuf[0] = 8'h66; fbuf[1] = 8'h55; fbuf[2] = 8'h44; fbuf[3] = 8'h33; fbuf[4] = 8'h22; fbuf[5] = 8'h11;
            fbuf[6] = 8'h00; fbuf[7] = 8'h11; fbuf[8] = 8'h22; fbuf[9] = 8'h33; fbuf[10] = 8'h44; fbuf[11] = 8'h55;
            fbuf[12] = 8'h08; fbuf[13] = 8'h00;
            fbuf[14] = 8'h45; fbuf[15] = 8'h00;
            fbuf[16] = 8'h00; fbuf[17] = 8'h28;   // IP total length = 40 (pure ACK)
            fbuf[18] = ipid[15:8]; fbuf[19] = ipid[7:0];
            fbuf[20] = 8'h00; fbuf[21] = 8'h00;
            fbuf[22] = 8'd64; fbuf[23] = 8'd6;
            fbuf[26] = sip[31:24]; fbuf[27] = sip[23:16]; fbuf[28] = sip[15:8]; fbuf[29] = sip[7:0];
            fbuf[30] = dip[31:24]; fbuf[31] = dip[23:16]; fbuf[32] = dip[15:8]; fbuf[33] = dip[7:0];
            sum = 0;
            for (j = 0; j < 10; j = j + 1)
                sum = sum + (fbuf[14 + 2*j] * 256) + fbuf[15 + 2*j];
            sum = (sum & 65535) + (sum / 65536);
            sum = (sum & 65535) + (sum / 65536);
            ck = (65535 - sum) & 65535;
            fbuf[24] = ck / 256; fbuf[25] = ck % 256;

            fbuf[34] = sport[15:8]; fbuf[35] = sport[7:0];
            fbuf[36] = dport[15:8]; fbuf[37] = dport[7:0];
            fbuf[38] = seq_v[31:24]; fbuf[39] = seq_v[23:16]; fbuf[40] = seq_v[15:8]; fbuf[41] = seq_v[7:0];
            fbuf[42] = ack_v[31:24]; fbuf[43] = ack_v[23:16]; fbuf[44] = ack_v[15:8]; fbuf[45] = ack_v[7:0];
            fbuf[46] = 8'h50; fbuf[47] = 8'h10;
            fbuf[48] = win_v[15:8]; fbuf[49] = win_v[7:0];
        end
    endtask

    // Returns at posedge where last beat was accepted (fend posedge). Leaves tvalid high
    // until next negedge so immediate next send task is zero-bubble back-to-back.
    task send_cur_frame;
        integer b, k, rem;
        reg [63:0] w;
        begin
            b = 0;
            while (b < 60) begin
                @(negedge clk);
                w = 64'd0;
                for (k = 0; k < 8; k = k + 1)
                    w[63 - 8*k -: 8] = fbuf[b + k];
                rem = 60 - b;
                s_tdata  <= w;
                s_tkeep  <= (rem >= 8) ? 8'hFF : (8'hFF << (8 - rem));
                s_tlast  <= ((b + 8) >= 60);
                s_tuser  <= (b == 0);
                s_tvalid <= 1'b1;
                @(posedge clk);
                while (!s_tready) @(posedge clk);
                b = b + 8;
            end
        end
    endtask

    task idle_bus;
        begin
            @(negedge clk);
            s_tvalid <= 1'b0; s_tlast <= 1'b0; s_tuser <= 1'b0; s_tkeep <= 8'h00;
        end
    endtask

    task tcb_init_write;
        input [3:0] id, sel;
        input [31:0] val;
        begin
            @(negedge clk);
            cfg_upd_wr <= 1'b1; cfg_upd_id <= id; cfg_upd_sel <= sel; cfg_upd_val <= val;
            @(posedge clk);
            @(negedge clk);
            cfg_upd_wr <= 1'b0;
        end
    endtask

    task cam_init_entry;
        input [3:0] cid;
        begin
            @(negedge clk);
            cam_cfg_wr <= 1'b1; cam_cfg_addr <= cid;
            cam_cfg_sip <= PEER_IP; cam_cfg_dip <= BRD_IP;
            cam_cfg_sport <= 16'd40000 + cid; cam_cfg_dport <= 16'd8080;
            cam_cfg_dmac <= 48'h66_55_44_33_22_11;
            @(posedge clk);
            @(negedge clk);
            cam_cfg_wr <= 1'b0;
        end
    endtask

    task init_conn;
        input [3:0] cid;
        input [31:0] rcv0, una0, snx0;
        begin
            tcb_init_write(cid, 4'd5, 32'd1);     // state ESTAB
            tcb_init_write(cid, 4'd0, rcv0);      // rcv_nxt
            tcb_init_write(cid, 4'd3, 32'h4000);  // rcv_wnd
            tcb_init_write(cid, 4'd2, una0);      // snd_una
            tcb_init_write(cid, 4'd1, snx0);      // snd_nxt
            tcb_init_write(cid, 4'd4, 32'h2222);  // snd_wnd
            tcb_init_write(cid, 4'd6, 32'd0);     // wscale
            cam_init_entry(cid);
        end
    endtask

    integer k, lfsr_s;
    integer ok;
    reg [31:0] una_A, una_B, una_C, swnd_B, rwnd_A;
    integer n_frames;
    reg [31:0] ack_cur, win_cur;

    initial begin
        cfg_upd_wr = 0; cfg_upd_id = 0; cfg_upd_sel = 0; cfg_upd_val = 0;
        cam_cfg_wr = 0; cam_cfg_addr = 0; cam_cfg_sip = 0; cam_cfg_dip = 0;
        cam_cfg_sport = 0; cam_cfg_dport = 0; cam_cfg_dmac = 0;
        s_tdata = 0; s_tkeep = 0; s_tvalid = 0; s_tlast = 0; s_tuser = 0;
        blk_lfsr_en = 0; blk_manual = 0; mon_en = 0;
        wait (rst_n);
        repeat (10) @(posedge clk);

        init_conn(CID_A, RCV_A0, UNA_A0, SNX_A0);
        init_conn(CID_B, RCV_B0, UNA_B0, SNX_B0);
        repeat (20) @(posedge clk);

        if (SCEN == 0 || SCEN == 1) begin
            mon_en = 1;
            build_ack(PEER_IP, BRD_IP, 16'd40002, 16'd8080, RCV_A0, ACK_A, WIN_A, 16'd1);
            send_cur_frame();          // returns at posedge T_A (A fend posedge)
            blk_manual = 1'b1;         // applies at negedge T_A+0.5 -> blocks from T_A+1 on
            build_ack(PEER_IP, BRD_IP, 16'd40005, 16'd8080, RCV_B0,
                      (SCEN == 0) ? UNA_B0 : ACK_B, WIN_B, 16'd2);
            send_cur_frame();          // zero-bubble -> B fend at posedge T_A + 8 (T_B)
            idle_bus();
            @(posedge clk);            // posedge T_B + 1
            blk_manual = 1'b0;         // tx_block clears at negedge T_B+1.5 -> commit at T_B+2
            repeat (60) @(posedge clk);
            una_A  = u_tcb.snd_una_r[CID_A];
            una_B  = u_tcb.snd_una_r[CID_B];
            swnd_B = u_tcb.snd_wnd_r[CID_B];
            $display("RX_FINAL scen=%0d una_A=%08x una_B=%08x swnd_B=%08x", SCEN, una_A, una_B, swnd_B);
            if (SCEN == 0) begin
                ok = (una_A == ACK_A) && (una_B == UNA_B0) && (swnd_B == WIN_B);
                $display("RX_EXPECT scen=0 exp_una_A=%08x exp_una_B=%08x exp_swnd_B=%08x PROTOCOL_OK=%0d",
                         ACK_A, UNA_B0, WIN_B, ok);
            end else begin
                // Same-field 1-deep coalescing: B's newer una overwrites pending una field;
                // A's unflushed una update is dropped (A stays at UNA_A0), B gets ACK_B.
                ok = (una_A == UNA_A0) && (una_B == ACK_B);
                $display("RX_EXPECT scen=1 exp_una_A=%08x exp_una_B=%08x PROTOCOL_OK=%0d (coalesce_dropped_A=1)",
                         UNA_A0, ACK_B, ok);
            end
            $display("RX_STATS pass=%0d drop_nm=%0d drop_ipcsum=%0d drop_seq=%0d",
                     stat_pass, stat_drop_nonmatch, stat_drop_ipcsum, u_rx.stat_drop_seq);
        end else begin
            // Single-connection equivalence (only conn 2 frames), heavy random TX occupancy
            n_frames = 80;
            lfsr_s = 32'h2468ACE1;
            mon_en = 1;
            blk_lfsr_en = 1;
            for (k = 0; k < n_frames; k = k + 1) begin
                lfsr_s = xs32(lfsr_s);
                // advancing, zero-progress, or slightly non-advancing window ACK patterns
                if ((k % 4) == 0)
                    ack_cur = UNA_A0 + 32'h1000 + k * 32'h20;
                else if ((k % 4) == 1)
                    ack_cur = UNA_A0 + 32'h1000 + (k-1) * 32'h20;
                else
                    ack_cur = UNA_A0 + 32'h1000 + (k/4) * 32'h100;
                // keep ack <= SNX_A0 (0x20008000): UNA_A0+0x1000 max + small deltas stays < 0x20008000
                win_cur = 16'h2000 + (k * 16'h17) % 16'h2000;
                build_ack(PEER_IP, BRD_IP, 16'd40002, 16'd8080, RCV_A0, ack_cur, win_cur[15:0], k[15:0]);
                send_cur_frame();
                idle_bus();
                if (lfsr_s[2:0] < 3'd3) repeat (lfsr_s[6:4] + 1) @(posedge clk);
            end
            repeat (300) @(posedge clk);
            blk_lfsr_en = 0;
            repeat (100) @(posedge clk);
            una_A = u_tcb.snd_una_r[CID_A];
            rwnd_A = u_tcb.rcv_wnd_r[CID_A];
            swnd_B = u_tcb.snd_wnd_r[CID_A];
            $display("RX_FINAL scen=2 una_A=%08x rcv_wnd_A=%08x snd_wnd_A=%08x", una_A, rwnd_A, swnd_B);
            $display("RX_STATS pass=%0d drop_nm=%0d drop_ipcsum=%0d drop_seq=%0d",
                     stat_pass, stat_drop_nonmatch, stat_drop_ipcsum, u_rx.stat_drop_seq);
        end
        $display("RX_TB_DONE scen=%0d", SCEN);
        $finish;
    end
endmodule
