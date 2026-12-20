`timescale 1ns/1ps
// tb_win_tear.v -- Unit A/B proof of TCB snd_una/snd_wnd non-atomic update tearing.
// Real tcp_rx + tcb + tcp_cam; identical tx_block waveforms for ORIG vs ORDER-FIX.
// Target per trial: window full (snd_una=U0, snd_nxt=U0+1460, snd_wnd=1460 => win_open=0),
// peer pure ACK ack=U0+1460, win=0 (target CLOSED win_open must stay 0).
module tb_win_tear;
    localparam [31:0] PEER_IP = 32'hC0A8_6401;
    localparam [31:0] U0      = 32'h2000_0000;
    localparam [31:0] SN0     = 32'h2000_05B4;
    localparam [31:0] RCV0    = 32'h4000_0000;

    reg clk, rst_n;
    initial clk = 1'b0;
    always #3.2 clk = ~clk;
    initial begin rst_n = 1'b0; #120 rst_n = 1'b1; end

    integer cyc;
    initial cyc = 0;
    always @(posedge clk) cyc <= cyc + 1;

    reg     trial_on, t0_seen;
    integer t0_cyc, bp_cur;
    reg     tx_block;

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
    wire        win_open;

    wire        rx_upd_wr;
    wire [3:0]  rx_upd_id;
    wire [2:0]  rx_upd_sel;
    wire [31:0] rx_upd_val;

    wire [31:0] cam_q_sip, cam_q_dip;
    wire [15:0] cam_q_sport, cam_q_dport;
    wire        cam_q_hit;
    wire [3:0]  cam_q_id;

    wire sel_tx  = tx_block;
    wire sel_rx  = !sel_tx && rx_upd_wr;
    wire sel_cfg = !sel_tx && !sel_rx && cfg_upd_wr;
    wire tcb_wr  = sel_tx || sel_rx || sel_cfg;
    wire [2:0] tcb_sel = sel_tx ? 3'd1 : (sel_rx ? rx_upd_sel : cfg_upd_sel);
    wire [3:0] tcb_id  = sel_tx ? 4'd9 : (sel_rx ? rx_upd_id  : cfg_upd_id);
    wire [31:0] tcb_val= sel_tx ? 32'd0 : (sel_rx ? rx_upd_val : cfg_upd_val);
    wire rx_upd_gnt    = sel_rx;

    integer d_off;
    always @(negedge clk or negedge rst_n) begin
        if (!rst_n) tx_block <= 1'b0;
        else if (!trial_on || !t0_seen) tx_block <= 1'b0;
        else begin
            d_off = cyc - t0_cyc;
            case (bp_cur)
                0: tx_block <= 1'b0;
                1: tx_block <= (d_off >= 3 && d_off <= 5);
                2: tx_block <= (d_off >= 2 && d_off <= 3);
                3: tx_block <= (d_off >= 3 && d_off <= 14);
                4: tx_block <= ((d_off % 3) == 0 && d_off < 30);
                5: tx_block <= ((d_off >= 5 && d_off <= 9) || (d_off >= 12 && d_off <= 20));
                6: tx_block <= (((d_off * 32'd1103515245 + 32'd12345) & 32'h8000_0000) != 0 && d_off < 35);
                default: tx_block <= ((d_off >= 2 && d_off <= 4) || (d_off >= 10 && d_off <= 18));
            endcase
        end
    end

    tcb #(.N(16), .WIN_CAP(16'h8000)) u_tcb (
        .clk(clk), .rst_n(rst_n),
        .ra_id(ra_id), .ra_rcv_nxt(ra_rcv_nxt), .ra_snd_nxt(ra_snd_nxt),
        .ra_snd_una(ra_snd_una), .ra_rcv_wnd(ra_rcv_wnd), .ra_snd_wnd(),
        .ra_state(ra_state), .ra_wscale(ra_wscale),
        .rb_id(4'd0), .rb_rcv_nxt(), .rb_snd_nxt(), .rb_snd_una(),
        .rb_rcv_wnd(), .rb_snd_wnd(), .rb_state(),
        .win_id(4'd0), .win_open(win_open), .win_inflight(), .win_wnd_eff(),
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
    wire [31:0] stat_pass, stat_drop_ipcsum;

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
        .stat_pass(stat_pass), .stat_drop_nonmatch(), .stat_drop_ipcsum(stat_drop_ipcsum),
        .stat_drop_crc(), .stat_drop_seq(), .stat_ack(),
        .stat_ack_adv(), .stat_bytes(), .stat_drop_trunc(), .dbg_stat_words_in()
    );

    // Single-owner blocking counter for measurement window offsets [1..66]
    integer false_cnt, off_v, first_off;
    initial begin false_cnt = 0; first_off = -1; end
    always @(posedge clk) begin
        if (!rst_n || !trial_on || !t0_seen) begin
            if (!trial_on) begin false_cnt = 0; first_off = -1; end
        end else begin
            off_v = cyc - t0_cyc;
            if (off_v >= 1 && off_v <= 66) begin
                if (win_open) begin
                    false_cnt = false_cnt + 1;
                    if (false_cnt <= 2)
                        $display("WT_FALSE_SAMPLE bp=%0d off=%0d una=%08x nxt=%08x wnd=%08x",
                                 bp_cur, off_v, u_tcb.snd_una_r[0], u_tcb.snd_nxt_r[0], u_tcb.snd_wnd_r[0]);
                end
            end
            if (off_v == 67) begin
                $display("WT_TRIAL bp=%0d false_open=%0d first_off=%0d final_una=%08x final_wnd=%08x stat_pass=%0d drop_ipcsum=%0d",
                         bp_cur, false_cnt, first_off, u_tcb.snd_una_r[0], u_tcb.snd_wnd_r[0], stat_pass, stat_drop_ipcsum);
            end
        end
    end

    reg [7:0] fbuf [0:59];
    task build_ack;
        input [31:0] seq_v, ack_v;
        input [15:0] win_v;
        integer j, sum, ck;
        begin
            for (j = 0; j < 60; j = j + 1) fbuf[j] = 8'h00;
            fbuf[0]=8'h66; fbuf[1]=8'h55; fbuf[2]=8'h44; fbuf[3]=8'h33; fbuf[4]=8'h22; fbuf[5]=8'h11;
            fbuf[12]=8'h08; fbuf[13]=8'h00; fbuf[14]=8'h45; fbuf[15]=8'h00;
            fbuf[16]=8'h00; fbuf[17]=8'h28; fbuf[22]=8'd64; fbuf[23]=8'd6;
            fbuf[26]=8'hC0; fbuf[27]=8'hA8; fbuf[28]=8'h64; fbuf[29]=8'h01;
            fbuf[30]=8'hC0; fbuf[31]=8'hA8; fbuf[32]=8'h64; fbuf[33]=8'h02;
            sum = 0;
            for (j = 0; j < 10; j = j + 1) sum = sum + (fbuf[14+2*j]*256) + fbuf[15+2*j];
            sum = (sum & 65535) + (sum / 65536);
            sum = (sum & 65535) + (sum / 65536);
            ck = (65535 - sum) & 65535;
            fbuf[24] = ck / 256; fbuf[25] = ck % 256;
            fbuf[34] = 8'h9C; fbuf[35] = 8'h40;
            fbuf[36] = 8'h1F; fbuf[37] = 8'h90;
            fbuf[38]=seq_v[31:24]; fbuf[39]=seq_v[23:16]; fbuf[40]=seq_v[15:8]; fbuf[41]=seq_v[7:0];
            fbuf[42]=ack_v[31:24]; fbuf[43]=ack_v[23:16]; fbuf[44]=ack_v[15:8]; fbuf[45]=ack_v[7:0];
            fbuf[46]=8'h50; fbuf[47]=8'h10;
            fbuf[48]=win_v[15:8]; fbuf[49]=win_v[7:0];
        end
    endtask

    task send_cur_frame;
        integer b, k, rem;
        reg [63:0] w;
        begin
            b = 0;
            while (b < 60) begin
                @(negedge clk);
                w = 64'd0;
                for (k = 0; k < 8; k = k + 1) w[63 - 8*k -: 8] = fbuf[b + k];
                rem = 60 - b;
                s_tdata <= w;
                s_tkeep <= (rem >= 8) ? 8'hFF : (8'hFF << (8 - rem));
                s_tlast <= ((b + 8) >= 60);
                s_tuser <= (b == 0);
                s_tvalid <= 1'b1;
                @(posedge clk);
                while (!s_tready) @(posedge clk);
                b = b + 8;
            end
        end
    endtask

    task tcb_w;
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

    integer bp;
    initial begin
        cfg_upd_wr = 0; cfg_upd_id = 0; cfg_upd_sel = 0; cfg_upd_val = 0;
        cam_cfg_wr = 0; cam_cfg_addr = 0; cam_cfg_sip = 0; cam_cfg_dip = 0;
        cam_cfg_sport = 0; cam_cfg_dport = 0; cam_cfg_dmac = 0;
        s_tdata = 0; s_tkeep = 0; s_tvalid = 0; s_tlast = 0; s_tuser = 0;
        trial_on = 0; t0_seen = 0; t0_cyc = 0; bp_cur = 0;
        wait (rst_n);
        repeat (10) @(posedge clk);

        @(negedge clk);
        cam_cfg_wr <= 1'b1; cam_cfg_addr <= 4'd0;
        cam_cfg_sip <= PEER_IP; cam_cfg_dip <= 32'hC0A8_6402;
        cam_cfg_sport <= 16'd40000; cam_cfg_dport <= 16'd8080;
        cam_cfg_dmac <= 48'h66_55_44_33_22_11;
        @(posedge clk);
        @(negedge clk);
        cam_cfg_wr <= 1'b0;

        tcb_w(0, 4'd5, 32'd1); tcb_w(0, 4'd0, RCV0); tcb_w(0, 4'd3, 32'h4000);
        tcb_w(0, 4'd4, 32'd1460); tcb_w(0, 4'd2, U0); tcb_w(0, 4'd1, SN0); tcb_w(0, 4'd6, 32'd0);
        repeat (20) @(posedge clk);

        for (bp = 0; bp < 8; bp = bp + 1) begin
            @(negedge clk);
            trial_on = 0; t0_seen = 0; bp_cur = bp;
            repeat (20) @(posedge clk);

            tcb_w(0, 4'd4, 32'd1460); tcb_w(0, 4'd2, U0); tcb_w(0, 4'd1, SN0); tcb_w(0, 4'd5, 32'd1);
            repeat (10) @(posedge clk);

            @(negedge clk);
            bp_cur = bp;
            trial_on = 1'b1;
            build_ack(RCV0, SN0, 16'd0);
            send_cur_frame();            // returns at posedge T0 (fend high at T0)
            t0_cyc = cyc;
            t0_seen = 1'b1;
            @(negedge clk);
            s_tvalid <= 1'b0; s_tlast <= 1'b0; s_tuser <= 1'b0; s_tkeep <= 8'h00;
            repeat (72) @(posedge clk);  // passes off_v==67 print
            @(negedge clk);
            trial_on = 1'b0; t0_seen = 1'b0;
            repeat (3) @(posedge clk);
        end

        $display("WT_TB_DONE");
        $finish;
    end
endmodule
