// tb_a3_epoch_app.v -- A3-F7-v2 directed gate: epoch-vs-reseed skew at app level.
//
// Why (kimi review 2026-12-08 高-1): the v1 "drain+arm" design was proven to leave a
// residual (multi-frame backlog in the 2048 B CDC FIFO; drain>=183 cyc vs arm release at
// cfg_up ~24 cyc). v2 replaced that with a per-slot session epoch stamped on every word.
// v2's remaining theoretical venue: ep_gi flips on the *event arrival* cycle, while the
// app re-seeds only at sw_apply (possibly later, via sw_pend/closing). If an old-session
// payload word is presented in that gap, it would carry the NEW epoch and pass the
// framer's gate. The drop_pw (P9 E9) + close_send + re-seed clears (stg/wc_buf/carry)
// are supposed to make that gap carry no payload. This TB checks exactly that.
//
// Stimulus (worst case, same slot):
//   P1: first ev_up on slot0; stream ~37 payload words mid-frame (m_tready=1).
//   P2: m_tready=0 (word pending at presentation port), ev_down, +2 cyc, then ev_up(slot0)
//       again WHILE still stalled (epoch flips with an old word pending; app in closing).
//   P3: m_tready=1; collect.
// Criteria:
//   A1  all session-1 payload words carry epoch 1;
//   A2  every post-switch epoch-0 payload word (the only kind the framer can accept)
//       equals session-1's stream W1[0],W1[1],... (i.e. the new session restarts exactly
//       at the seed word) -- any old tail word stamped with the new epoch => FAIL;
//   A3  >= 40 epoch-0 payload words after the switch (re-seed really happened).
// Prints "A3_EPOCH_APP PASS ..." or "A3_EPOCH_APP FAIL reason=...".
`timescale 1ns/1ps
module tb_a3_epoch_app;
    localparam integer N = 8;
    localparam integer MAXW = 4096;

    reg clk = 0, rst_n = 0;
    reg ev_up = 0, ev_down = 0;
    reg [3:0] ev_slot = 0;
    wire [63:0] m_tdata;
    wire [7:0]  m_tkeep;
    wire        m_tvalid, m_tlast;
    wire [3:0]  m_tid;
    wire        m_epoch;
    reg         m_tready = 0;
    reg  [15:0] app_tx_ready = 16'hFFFF;
    wire        close_req;
    wire [3:0]  close_id;
    wire        rx_tready;
    reg  [63:0] rx_tdata = 0;
    reg  [7:0]  rx_tkeep = 0;
    reg         rx_tvalid = 0, rx_tlast = 0;
    reg  [3:0]  rx_tid = 0;
    reg  [N*16-1:0] i_bad_frame = 0;
    wire [31:0] st_tx_bytes, st_tx_frames, st_rx_bytes, st_mism;
    wire        active, done;
    wire [3:0]  act_id, led;
    wire [31:0] dbg_lfsr, st_fw, st_bp, st_upev, st_swreq, st_swapp, st_uppend;
    wire [31:0] st_arb, st_orphf, st_orphb;
    wire [3:0]  st_cpmax;
    wire [N*32-1:0] dbg_mism;
    wire [N-1:0]    dbg_act, dbg_fw, dbg_cls;
    wire [N*4-1:0]  dbg_actid;

    app_multi8 #(.N(N), .TX_BYTES(32'h0FFFFFFF), .TX_SEGSZ(12'd1460),
                 .SEED(64'h9E3779B97F4A7C15),
                 .TX_CONTINUOUS(1'b1), .TX_SWCLOSE(1'b1)) dut (
        .clk(clk), .rst_n(rst_n),
        .ev_up(ev_up), .ev_down(ev_down), .ev_slot(ev_slot),
        .m_tdata(m_tdata), .m_tkeep(m_tkeep), .m_tvalid(m_tvalid), .m_tready(m_tready),
        .m_tlast(m_tlast), .m_tid(m_tid), .m_epoch(m_epoch),
        .app_tx_ready(app_tx_ready), .close_req(close_req), .close_id(close_id),
        .rx_tdata(rx_tdata), .rx_tkeep(rx_tkeep), .rx_tvalid(rx_tvalid),
        .rx_tready(rx_tready), .rx_tlast(rx_tlast), .rx_tid(rx_tid),
        .i_bad_frame(i_bad_frame),
        .stat_tx_bytes(st_tx_bytes), .stat_tx_frames(st_tx_frames),
        .stat_rx_bytes(st_rx_bytes), .stat_mismatch(st_mism),
        .active(active), .act_id(act_id), .done(done), .dbg_lfsr(dbg_lfsr), .led(led),
        .stat_frmwait_cyc(st_fw), .stat_bp_cyc(st_bp),
        .stat_up_ev(st_upev), .stat_sw_req(st_swreq),
        .stat_sw_apply(st_swapp), .stat_up_pend(st_uppend),
        .stat_arb_frames(st_arb), .stat_rx_orphan_frames(st_orphf),
        .stat_rx_orphan_bytes(st_orphb), .stat_close_pend_max(st_cpmax),
        .dbg_inst_mismatch(dbg_mism),
        .dbg_inst_active(dbg_act), .dbg_inst_fw(dbg_fw),
        .dbg_inst_closing(dbg_cls), .dbg_inst_act_id(dbg_actid)
    );

    always #3.2 clk = ~clk;   // 156.25 MHz

    // ---------------- collection ----------------
    reg [63:0] W1 [0:MAXW-1];
    reg [7:0]  K1 [0:MAXW-1];
    reg        E1 [0:MAXW-1];
    reg [63:0] W2 [0:MAXW-1];
    reg [7:0]  K2 [0:MAXW-1];
    integer n1 = 0;          // session-1 payload words (m_tkeep != 0)
    integer n2 = 0;          // post-switch payload words carrying epoch 0
    integer old_after = 0;   // post-switch payload words carrying epoch 1 (framer-dropped)
    integer cyc = 0;
    reg switched = 0;

    always @(posedge clk) begin
        cyc = cyc + 1;
        if (m_tvalid && m_tready && (m_tkeep != 8'h00)) begin
            if (!switched) begin
                W1[n1] = m_tdata; K1[n1] = m_tkeep; E1[n1] = m_epoch; n1 = n1 + 1;
            end else if (m_epoch == 1'b0) begin
                W2[n2] = m_tdata; K2[n2] = m_tkeep; n2 = n2 + 1;
            end else begin
                old_after = old_after + 1;
            end
        end
    end

    // ---------------- stimulus + checks ----------------
    integer i, bad_i, e1_bad, ncmp;
    initial begin
        repeat (10) @(posedge clk);
        rst_n <= 1;
        repeat (5) @(posedge clk);

        // P1: first session on slot 0, stream mid-frame
        @(posedge clk); ev_slot <= 4'd0; ev_up <= 1'b1;
        @(posedge clk); ev_up <= 1'b0;
        m_tready <= 1'b1;
        wait (n1 >= 150);
        // P2: stall with a word pending, old session down, then same-slot ev_up while stalled
        m_tready <= 1'b0;
        repeat (3) @(posedge clk);
        ev_down <= 1'b1; @(posedge clk); ev_down <= 1'b0;
        repeat (2) @(posedge clk);
        switched = 1;
        ev_up <= 1'b1; @(posedge clk); ev_up <= 1'b0;
        repeat (10) @(posedge clk);

        // P3: resume
        m_tready <= 1'b1;
        wait ((n2 >= 40) || (cyc > 40000));

        if (n1 < 150) begin
            $display("A3_EPOCH_APP FAIL reason=phase1_too_few n1=%0d", n1);
            $finish;
        end
        e1_bad = 0;
        for (i = 0; i < n1; i = i + 1) if (E1[i] !== 1'b1) e1_bad = e1_bad + 1;
        if (e1_bad != 0) begin
            $display("A3_EPOCH_APP FAIL reason=session1_epoch n1=%0d bad=%0d", n1, e1_bad);
            $finish;
        end
        if (n2 < 40) begin
            $display("A3_EPOCH_APP FAIL reason=no_session2 n1=%0d n2=%0d old_after=%0d cyc=%0d",
                     n1, n2, old_after, cyc);
            $finish;
        end
        bad_i = -1;
        ncmp = (n2 < n1) ? n2 : n1;             // only compare against recorded reference words
        for (i = 0; i < ncmp; i = i + 1) begin
            if ((W2[i] !== W1[i]) || (K2[i] !== K1[i])) begin
                bad_i = i;
                i = ncmp;
            end
        end
        if (bad_i >= 0) begin
            $display("A3_EPOCH_APP FAIL reason=leak idx=%0d n1=%0d n2=%0d old_after=%0d ",
                     bad_i, n1, n2, old_after);
            $display("  got  d=%016x k=%02x   want d=%016x k=%02x",
                     W2[bad_i], K2[bad_i], W1[bad_i], K1[bad_i]);
            $finish;
        end
        $display("A3_EPOCH_APP PASS n1=%0d n2=%0d old_after=%0d cyc=%0d",
                 n1, n2, old_after, cyc);
        $finish;
    end

    initial begin
        #4000000;
        $display("A3_EPOCH_APP FAIL reason=timeout n1=%0d n2=%0d cyc=%0d",
                 n1, n2, cyc);
        $finish;
    end
endmodule
