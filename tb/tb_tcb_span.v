`timescale 1ns/1ps
// tb_tcb_span.v -- TXRING-ALIAS R2' unit gate: tcb.rb_span_ok semantics.
//   Predicate: span_ok[c] <=> (snd_nxt - snd_una) + PLEN_MAX <= RING_SAFE
//                          <=> snd_nxt <= snd_una + SPAN_K   (SPAN_K = 59940)
//   Updated ONLY on sel1 (snd_nxt) / sel2 (snd_una) writes; read muxed by rb_id.
//   Checks (all must pass; exit 0 = PASS):
//     1 reset: span_ok = 0 for every id
//     2 boundary: nxt = una+K -> 1 ; nxt = una+K+1 -> 0
//     3 snd_una advance re-opens the gate one byte at a time
//     4 rewind write (sel1 with val = una) -> 1
//     5 32-bit wrap: una near 0xFFFFFFFF, small positive diff -> 1 ; K+1 -> 0
//     6 per-connection isolation: writing id0 must not change id3
module tb_tcb_span;
    reg clk = 0, rst_n = 0;
    always #3.2 clk = ~clk;   // 156.25 MHz-ish

    reg  [3:0]  upd_id = 0;
    reg  [2:0]  upd_sel = 0;
    reg  [31:0] upd_val = 0;
    reg         upd_wr = 0;
    reg  [3:0]  rb_id = 0;
    wire [31:0] rb_rcv_nxt, rb_snd_nxt, rb_snd_una;
    wire [15:0] rb_rcv_wnd, rb_snd_wnd;
    wire [3:0]  rb_state;
    wire        rb_span_ok;
    wire        win_open;
    wire [15:0] win_inflight, win_wnd_eff;

    tcb #(.N(16), .WIN_CAP(16'hF000), .SPAN_K(32'd59940)) dut (
        .clk(clk), .rst_n(rst_n),
        .ra_id(4'd0), .ra_rcv_nxt(), .ra_snd_nxt(), .ra_snd_una(),
        .ra_rcv_wnd(), .ra_snd_wnd(), .ra_state(), .ra_wscale(),
        .rb_id(rb_id), .rb_rcv_nxt(rb_rcv_nxt), .rb_snd_nxt(rb_snd_nxt),
        .rb_snd_una(rb_snd_una), .rb_rcv_wnd(rb_rcv_wnd),
        .rb_snd_wnd(rb_snd_wnd), .rb_state(rb_state),
        .rb_span_ok(rb_span_ok),
        .win_id(rb_id), .win_open(win_open),
        .win_inflight(win_inflight), .win_wnd_eff(win_wnd_eff),
        .rc_id(4'd0), .rc_rcv_nxt(), .rc_snd_nxt(), .rc_snd_una(),
        .rc_rcv_wnd(), .rc_snd_wnd(), .rc_state(),
        .dbg_state_all(), .dbg_snd_nxt0(), .dbg_snd_una0(),
        .dbg_rcv_nxt0(), .dbg_snd_wnd0(), .dbg_wscale0(), .dbg_state0(),
        .upd_wr(upd_wr), .upd_id(upd_id), .upd_sel(upd_sel), .upd_val(upd_val)
    );

    integer errors = 0;
    task chk(input [3:0] id, input exp, input [255:0] tag);
        begin
            rb_id = id; #1;
            if (rb_span_ok !== exp) begin
                $display("FAIL %0s id=%0d exp=%0b got=%0b", tag, id, exp, rb_span_ok);
                errors = errors + 1;
            end else
                $display("ok   %0s id=%0d = %0b", tag, id, rb_span_ok);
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
        rst_n = 1;
        repeat (2) @(posedge clk);

        // 1 reset
        chk(4'd0, 1'b0, "reset id0");
        chk(4'd3, 1'b0, "reset id3");

        // 2 boundary (una=1000, K=59940 => nxt<=60940)
        wr(4'd0, 3'd2, 32'd1000);
        wr(4'd0, 3'd1, 32'd60940);
        chk(4'd0, 1'b1, "nxt=una+K");
        wr(4'd0, 3'd1, 32'd60941);
        chk(4'd0, 1'b0, "nxt=una+K+1");

        // 3 snd_una advance re-opens
        wr(4'd0, 3'd2, 32'd1001);
        chk(4'd0, 1'b1, "una+1 reopens");
        wr(4'd0, 3'd2, 32'd1002);
        chk(4'd0, 1'b1, "una+2 stays open");

        // 4 rewind write (svc style: sel1 val = una)
        wr(4'd0, 3'd1, 32'd1002);
        chk(4'd0, 1'b1, "rewind nxt=una");

        // 5 32-bit wrap
        wr(4'd0, 3'd2, 32'hFFFFFF00);
        wr(4'd0, 3'd1, 32'h00000010);          // diff = 0x110
        chk(4'd0, 1'b1, "wrap small diff");
        wr(4'd0, 3'd1, 32'h0000E925);          // una+K+1
        chk(4'd0, 1'b0, "wrap K+1");
        wr(4'd0, 3'd1, 32'h0000E924);          // una+K
        chk(4'd0, 1'b1, "wrap K");

        // 6 per-connection isolation (id3 never written)
        chk(4'd3, 1'b0, "id3 isolated");
        wr(4'd3, 3'd2, 32'd5000);
        wr(4'd3, 3'd1, 32'd5000);
        chk(4'd3, 1'b1, "id3 opens");
        chk(4'd1, 1'b0, "id1 still closed");
        chk(4'd0, 1'b1, "id0 unchanged");

        if (errors == 0) begin
            $display("ALL_OK checks=14 errors=0");
            $finish(0);
        end else begin
            $display("FAIL errors=%0d", errors);
            $finish(1);
        end
    end
    initial begin #100000; $display("TIMEOUT"); $finish(2); end
endmodule
