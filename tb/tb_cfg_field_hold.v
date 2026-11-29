`timescale 1ns/1ps
//=============================================================================
// tb_cfg_field_hold: slow_cfg_adp "field presentation must hold while cfg_gnt=0"
// (2026-11-28). Root cause of the residual zero-byte stall:
//   upd_sel/upd_val were re-assigned from tcb_idx every cycle, but tcb_idx only
//   advances on cfg_gnt. A one-cycle gnt stall exactly when upd_sel==5 (state
//   field) pushes the presented field to 6 (wscale) -> the state write is
//   SKIPPED, wscale is written twice, ev_up still fires. Fast path then has no
//   ESTAB for that slot -> 0 bytes for that connection (app has a session).
// Gate: drive an ADD record; withhold cfg_gnt for 3 cycles while upd_sel==5;
//   require ALL seven TCB fields to land with the right values and ev_up once.
//   Pre-fix RTL: fields[5] (state) never written -> FAIL.
//=============================================================================
module tb_cfg_field_hold;
    reg clk = 0;
    always #4 clk = ~clk;
    reg rst_n;

    reg  [31:0] s_tdata = 0;
    reg         s_tvalid = 0;
    wire        s_tready;
    wire        cam_cfg_wr;
    wire [3:0]  cam_cfg_addr;
    wire [31:0] cam_cfg_sip, cam_cfg_dip;
    wire [15:0] cam_cfg_sport, cam_cfg_dport;
    wire [47:0] cam_cfg_dmac;
    wire        upd_wr;
    wire [3:0]  upd_id;
    wire [2:0]  upd_sel;
    wire [31:0] upd_val;
    wire        cfg_gnt;
    wire [31:0] stat_add, stat_del;
    wire        o_busy;
    wire        ev_up, ev_down;
    wire [3:0]  ev_slot;
    wire [31:0] ev_peer_ip;
    wire [15:0] ev_peer_port;
    wire [47:0] ev_peer_mac;

    // ---- TCB write model ----
    reg [31:0] fld [0:7];
    integer    wr_cnt [0:7];
    integer    i;
    integer    n_evup = 0, n_evdown = 0;
    always @(posedge clk) if (rst_n && upd_wr && cfg_gnt) begin
        fld[upd_sel] <= upd_val;
        wr_cnt[upd_sel] = wr_cnt[upd_sel] + 1;
    end
    always @(posedge clk) if (rst_n) begin
        if (ev_up)   n_evup   <= n_evup + 1;
        if (ev_down) n_evdown <= n_evdown + 1;
    end

    // ---- backpressure generator: 3-cycle gnt stall when state field is presented ----
    reg [3:0] bp_cnt = 0;
    reg       tripped = 0;
    reg       bp_en;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin bp_cnt <= 0; tripped <= 0; end
        // Trip one field EARLIER (snd_wnd, sel=4): the vulnerable cycle is the
        // one where the state field (sel=5) is presented while tcb_idx==6.
        // Withholding gnt from the preceding cycle covers exactly that cycle.
        else if (bp_en && upd_wr && (upd_sel == 3'd4) && !tripped) begin
            tripped <= 1'b1; bp_cnt <= 4'd3;
        end else if (bp_cnt != 0) bp_cnt <= bp_cnt - 4'd1;
    end
    assign cfg_gnt = (bp_cnt == 0);

    slow_cfg_adp #(.RCV_WND_INIT(16'h3000)) u_dut (
        .clk(clk), .rst_n(rst_n),
        .s_axis_tdata(s_tdata), .s_axis_tvalid(s_tvalid), .s_axis_tready(s_tready),
        .cam_cfg_wr(cam_cfg_wr), .cam_cfg_addr(cam_cfg_addr),
        .cam_cfg_sip(cam_cfg_sip), .cam_cfg_dip(cam_cfg_dip),
        .cam_cfg_sport(cam_cfg_sport), .cam_cfg_dport(cam_cfg_dport),
        .cam_cfg_dmac(cam_cfg_dmac),
        .upd_wr(upd_wr), .upd_id(upd_id), .upd_sel(upd_sel), .upd_val(upd_val),
        .cfg_gnt(cfg_gnt),
        .stat_add(stat_add), .stat_del(stat_del), .o_busy(o_busy),
        .ev_up(ev_up), .ev_down(ev_down), .ev_slot(ev_slot),
        .ev_peer_ip(ev_peer_ip), .ev_peer_port(ev_peer_port), .ev_peer_mac(ev_peer_mac)
    );

    // ---- trace: presented field + gnt every cycle (DEBUG) ----
    always @(posedge clk) if (rst_n && upd_wr)
        $display("TR t=%0t sel=%0d val=%08x gnt=%b", $time, upd_sel, upd_val, cfg_gnt);

    task send_word;
        input [31:0] w;
        begin
            @(negedge clk);
            s_tdata = w; s_tvalid = 1;
            @(negedge clk);
            while (!s_tready) @(negedge clk);
            s_tvalid = 0;
        end
    endtask

    integer errs;
    task chk32;
        input [31:0] got;
        input [31:0] exp;
        input [8*64-1:0] msg;
        begin
            if (got !== exp) begin
                errs = errs + 1;
                $display("CHECK FAIL %0s: got=%08x exp=%08x", msg, got, exp);
            end
        end
    endtask

    reg [31:0] w0,w1,w2,w3,w4,w5,w6,w7;
    initial begin
        errs = 0;
        for (i = 0; i < 8; i = i + 1) begin fld[i] = 32'hDEADBEEF; wr_cnt[i] = 0; end
        rst_n = 0; bp_en = 0;
        repeat (8) @(negedge clk);
        rst_n = 1;
        repeat (4) @(negedge clk);

        w0 = (32'd0 << 16) | (32'd0 << 8) | 32'd2;   // wscale=0 cmd=ADD slot=2
        w1 = 32'h0A000001;      // peer ip
        w2 = 32'h0A000002;      // local ip
        w3 = (32'd40000 << 16) | 32'd8080;
        w4 = 32'hAABBCCDD;
        w5 = (32'hEEFF << 16) | 32'd65535;
        w6 = 32'h11223344;      // rcv_nxt
        w7 = 32'h55667788;      // snd_nxt

        // ---- Case A: no backpressure (field sequence must be unchanged) ----
        bp_en = 0;
        send_word(w0); send_word(w1); send_word(w2); send_word(w3);
        send_word(w4); send_word(w5); send_word(w6); send_word(w7);
        repeat (60) @(posedge clk);
        chk32(fld[0], w6,        "A fld0 rcv_nxt");
        chk32(fld[1], w7,        "A fld1 snd_nxt");
        chk32(fld[2], w7,        "A fld2 snd_una");
        chk32(fld[3], 32'h3000,  "A fld3 rcv_wnd");
        chk32(fld[4], 32'hFFFF,  "A fld4 snd_wnd");
        chk32(fld[5], 32'd1,     "A fld5 STATE=ESTAB");
        chk32(fld[6], 32'd0,     "A fld6 wscale");
        if (n_evup != 1) begin errs=errs+1; $display("CHECK FAIL A ev_up=%0d exp 1", n_evup); end
        $display("A: wr_cnt=%0d/%0d/%0d/%0d/%0d/%0d/%0d/%0d evup=%0d",
                 wr_cnt[0],wr_cnt[1],wr_cnt[2],wr_cnt[3],wr_cnt[4],wr_cnt[5],wr_cnt[6],wr_cnt[7],n_evup);

        // ---- Case B: 3-cycle gnt stall exactly when the state field is presented ----
        for (i = 0; i < 8; i = i + 1) begin fld[i] = 32'hDEADBEEF; wr_cnt[i] = 0; end
        bp_en = 1;
        send_word(w0); send_word(w1); send_word(w2); send_word(w3);
        send_word(w4); send_word(w5); send_word(w6); send_word(w7);
        repeat (80) @(posedge clk);
        chk32(fld[0], w6,        "B fld0 rcv_nxt");
        chk32(fld[1], w7,        "B fld1 snd_nxt");
        chk32(fld[2], w7,        "B fld2 snd_una");
        chk32(fld[3], 32'h3000,  "B fld3 rcv_wnd");
        chk32(fld[4], 32'hFFFF,  "B fld4 snd_wnd");
        chk32(fld[5], 32'd1,     "B fld5 STATE=ESTAB (must survive gnt stall)");
        chk32(fld[6], 32'd0,     "B fld6 wscale");
        if (n_evup != 2) begin errs=errs+1; $display("CHECK FAIL B ev_up=%0d exp 2", n_evup); end
        $display("B: tripped=%0d wr_cnt=%0d/%0d/%0d/%0d/%0d/%0d/%0d/%0d evup=%0d",
                 tripped, wr_cnt[0],wr_cnt[1],wr_cnt[2],wr_cnt[3],wr_cnt[4],wr_cnt[5],wr_cnt[6],wr_cnt[7],n_evup);

        if (errs == 0) $display("TB_RESULT PASS");
        else           $display("TB_RESULT FAIL (errs=%0d)", errs);
        $finish;
    end
    initial begin #2000000; $display("TB_RESULT FAIL (timeout)"); $finish; end
endmodule
