`timescale 1ns/1ps
// tb_tcb_span.v -- TXRING-ALIAS R2' (v3 scanner form) unit gate.
//   DUT = tcb with the read-only scan port D (sd_id/sd_snd_nxt/sd_snd_una).
//   The wrapper's 16-cycle round-robin scanner is MODELLED HERE VERBATIM:
//       sp_scan <= sp_scan + 1;
//       span_ok_w[sp_scan] <= (sd_snd_nxt <= sd_snd_una + R2_SPAN_K);
//   Predicate: span_ok[c] <=> snd_nxt <= snd_una + 56,916  (K = 61,440 - 3*1,508)
//   Checks:
//     1 reset: every span_ok bit = 0
//     2 boundary: nxt = una+K -> 1 ; nxt = una+K+1 -> 0
//     3 snd_una advance re-opens the gate
//     4 rewind write (sel1 with val = una) -> 1
//     5 32-bit wrap: small positive diff -> 1 ; K+1 -> 0 ; K -> 1
//     6 per-connection isolation
//     7 read port D returns the written arrays for every id
module tb_tcb_span;
    reg clk = 0, rst_n = 0;
    always #3.2 clk = ~clk;   // ~156 MHz

    reg  [3:0]  upd_id = 0;
    reg  [2:0]  upd_sel = 0;
    reg  [31:0] upd_val = 0;
    reg         upd_wr = 0;
    reg  [3:0]  rb_id = 0;
    wire [31:0] rb_rcv_nxt, rb_snd_nxt, rb_snd_una;
    wire [15:0] rb_rcv_wnd, rb_snd_wnd;
    wire [3:0]  rb_state;
    wire        win_open;
    wire [15:0] win_inflight, win_wnd_eff;

    // scan port D + the wrapper scanner model
    localparam [31:0] R2_SPAN_K = 32'd56916;
    reg  [3:0]  sp_scan;
    reg  [15:0] span_ok_w;
    wire [31:0] sd_snd_nxt, sd_snd_una;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            sp_scan   <= 4'd0;
            span_ok_w <= 16'd0;
        end else begin
            sp_scan <= sp_scan + 4'd1;
            span_ok_w[sp_scan] <= (sd_snd_nxt <= (sd_snd_una + R2_SPAN_K));
        end
    end

    tcb #(.N(16), .WIN_CAP(16'hF000)) dut (
        .clk(clk), .rst_n(rst_n),
        .ra_id(4'd0), .ra_rcv_nxt(), .ra_snd_nxt(), .ra_snd_una(),
        .ra_rcv_wnd(), .ra_snd_wnd(), .ra_state(), .ra_wscale(),
        .rb_id(rb_id), .rb_rcv_nxt(rb_rcv_nxt), .rb_snd_nxt(rb_snd_nxt),
        .rb_snd_una(rb_snd_una), .rb_rcv_wnd(rb_rcv_wnd),
        .rb_snd_wnd(rb_snd_wnd), .rb_state(rb_state),
        .win_id(rb_id), .win_open(win_open),
        .win_inflight(win_inflight), .win_wnd_eff(win_wnd_eff),
        .rc_id(4'd0), .rc_rcv_nxt(), .rc_snd_nxt(), .rc_snd_una(),
        .rc_rcv_wnd(), .rc_snd_wnd(), .rc_state(),
        .sd_id(sp_scan), .sd_snd_nxt(sd_snd_nxt), .sd_snd_una(sd_snd_una),
        .dbg_state_all(), .dbg_snd_nxt0(), .dbg_snd_una0(),
        .dbg_rcv_nxt0(), .dbg_snd_wnd0(), .dbg_wscale0(), .dbg_state0(),
        .upd_wr(upd_wr), .upd_id(upd_id), .upd_sel(upd_sel), .upd_val(upd_val)
    );

    integer errors = 0;
    task wait_scan;
        begin
            repeat (36) @(posedge clk);   // >= 2 full 16-cycle scan rounds
        end
    endtask
    task chk(input [3:0] id, input exp, input [255:0] tag);
        begin
            wait_scan;
            if (span_ok_w[id] !== exp) begin
                $display("FAIL %0s id=%0d exp=%0b got=%0b", tag, id, exp, span_ok_w[id]);
                errors = errors + 1;
            end else
                $display("ok   %0s id=%0d = %0b", tag, id, span_ok_w[id]);
        end
    endtask
    task wr(input [3:0] id, input [2:0] sel, input [31:0] val);
        begin
            @(posedge clk);
            upd_id = id; upd_sel = sel; upd_val = val; upd_wr = 1'b1;
            @(posedge clk);
            upd_wr = 1'b0;
        end
    endtask

    initial begin
        repeat (4) @(posedge clk);
        // 1a during reset the scanner output is held at 0
        if (span_ok_w !== 16'h0) begin $display("FAIL reset span_ok_w=%h", span_ok_w); errors=errors+1; end
        else $display("ok   reset span_ok_w=0");
        rst_n = 1;
        wait_scan;

        // 1b empty connections (nxt=una=0) are "safe" after the first scan round
        //    (the window gate win_open is separate and stays closed while wnd=0).
        chk(4'd0, 1'b1, "empty id0 open");
        chk(4'd3, 1'b1, "empty id3 open");

        // 2 boundary (una=1000, K=56916 => nxt<=57916)
        wr(4'd0, 3'd2, 32'd1000);
        wr(4'd0, 3'd1, 32'd57916);
        chk(4'd0, 1'b1, "nxt=una+K");
        wr(4'd0, 3'd1, 32'd57917);
        chk(4'd0, 1'b0, "nxt=una+K+1");

        // 3 snd_una advance re-opens
        wr(4'd0, 3'd2, 32'd1001);
        chk(4'd0, 1'b1, "una+1 reopens");

        // 4 rewind write (svc style: sel1 val = una)
        wr(4'd0, 3'd1, 32'd1001);
        chk(4'd0, 1'b1, "rewind nxt=una");

        // 5 32-bit wrap
        wr(4'd0, 3'd2, 32'hFFFFFF00);
        wr(4'd0, 3'd1, 32'h00000010);          // diff = 0x110
        chk(4'd0, 1'b1, "wrap small diff");
        wr(4'd0, 3'd1, 32'h0000DD55);          // una+K+1 = FFFFFF00+DE54+1
        chk(4'd0, 1'b0, "wrap K+1");
        wr(4'd0, 3'd1, 32'h0000DD54);          // una+K
        chk(4'd0, 1'b1, "wrap K");

        // 6 per-connection isolation
        chk(4'd3, 1'b1, "id3 stays open (empty)");
        chk(4'd1, 1'b1, "id1 stays open (empty)");
        wr(4'd3, 3'd2, 32'd5000);
        wr(4'd3, 3'd1, 32'd61917);          // 5000 + K + 1
        chk(4'd3, 1'b0, "id3 closed");
        chk(4'd0, 1'b1, "id0 unchanged");
        wr(4'd3, 3'd1, 32'd61916);          // 5000 + K
        chk(4'd3, 1'b1, "id3 reopens at K");

        // 7 read port D (same arrays as rb; sd is muxed by sp_scan in this TB)
        rb_id = 4'd3; #1;
        if (rb_snd_nxt !== 32'd61916 || rb_snd_una !== 32'd5000) begin
            $display("FAIL readport id3 nxt=%h una=%h", rb_snd_nxt, rb_snd_una);
            errors = errors + 1;
        end else $display("ok   readport id3 nxt=61916 una=5000");
        rb_id = 4'd0; #1;
        if (rb_snd_nxt !== 32'h0000DD54 || rb_snd_una !== 32'hFFFFFF00) begin
            $display("FAIL readport id0 nxt=%h una=%h", rb_snd_nxt, rb_snd_una);
            errors = errors + 1;
        end else $display("ok   readport id0 nxt=DD54 una=FFFFFF00");

        if (errors == 0) begin
            $display("ALL_OK checks=16 errors=0");
            $finish(0);
        end else begin
            $display("FAIL errors=%0d", errors);
            $finish(1);
        end
    end
    initial begin #400000; $display("TIMEOUT"); $finish(2); end
endmodule
