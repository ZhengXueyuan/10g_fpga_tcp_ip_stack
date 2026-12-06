`timescale 1ns/1ps
// tb_retx_ram: retx_ram unit test, R6 edition (2026-12-06: 64 KiB -> 128 KiB ring).
//
//   DUT_FIX = retx_ram #(.N(16), .RING_X2(1))  -- 128 KiB ring (product C4 pool path)
//   DUT_LEG = retx_ram #(.N(16), .RING_X2(0))  -- 64 KiB ring with the PRE-R6 address
//                                                math (PW=12/DEPTH=N*4096) => alias
//                                                negative control.
//
// Groups A..G = the pre-R6 seven groups (widths and ring end updated to 128 KiB);
//   group E still asserts the read latency is EXACTLY 2 cycles.
// Group H = R6 discriminator:
//   H1 alias: write A at seq 0, B at seq 0x10000.  LEG: read 0 => B (alias);
//             FIX: read 0 => A and read 0x10000 => B.
//   H2 wrap : marker M at 0, then an 8-byte write W at 0xFFFC.  LEG's second word
//             wraps to ring offset 0 (read 0 => low half of W); FIX keeps offset 0
//             intact (read 0 => M) and returns W at 0xFFFC.
//   H3 low-range equivalence: random writes with seq < 0xFE00 -> FIX and LEG read
//             outputs are byte-identical (proves only the ring depth changed).
//
// Driver discipline: every stimulus changes inputs at #1 after a posedge
// (blocking assignment racing the DUT is the classic lost-write bug).
module tb_retx_ram;

    reg        clk = 0, rst_n = 0;
    reg        wr_en = 0, rd_en = 0;
    reg  [3:0] w_conn = 0, r_conn = 0;
    reg  [16:0] w_seq = 0, r_seq = 0;
    reg  [63:0] w_data = 0;
    reg  [3:0]  w_n = 0;
    wire [63:0] r_data, r_data_leg;

    retx_ram #(.N(16), .RING_X2(1)) dut (
        .clk(clk), .rst_n(rst_n), .wr_en(wr_en), .w_conn(w_conn), .w_seq(w_seq),
        .w_data(w_data), .w_n(w_n), .rd_en(rd_en), .r_conn(r_conn), .r_seq(r_seq),
        .r_data(r_data)
    );

    // Negative control: same RTL, pre-R6 64 KiB address math.
    retx_ram #(.N(16), .RING_X2(0)) dut_leg (
        .clk(clk), .rst_n(rst_n), .wr_en(wr_en), .w_conn(w_conn), .w_seq(w_seq),
        .w_data(w_data), .w_n(w_n), .rd_en(rd_en), .r_conn(r_conn), .r_seq(r_seq),
        .r_data(r_data_leg)
    );

    always #5 clk = ~clk;

    localparam [16:0] RING_END = 17'h1FFFF;   // 128 KiB ring end

    // ---- reference model (128 KiB ring) ----
    reg [7:0] ref [0:15][0:131071];
    integer   i;
    reg [31:0] lfsr = 32'h8F3E_9C71;
    reg [3:0]  tc [0:4095];
    reg [16:0] ts [0:4095];
    reg [3:0]  tn [0:4095];
    integer    nt;

    function [31:0] nxt(input [31:0] s);
        nxt = {s[30:0], s[31] ^ s[21] ^ s[1] ^ s[0]};
    endfunction

    // write: one enable cycle; drives BOTH DUTs identically.
    task t_write(input [3:0] c, input [16:0] s, input [3:0] n, input [63:0] d);
        integer k;
    begin
        @(posedge clk); #1;
        wr_en = 1; w_conn = c; w_seq = s; w_n = n; w_data = d;
        for (k = 0; k < n; k = k + 1)
            ref[c][(s + k) & 17'h1FFFF] = (d >> (8 * (7 - k))) & 8'hFF;
        @(posedge clk); #1;
        wr_en = 0;
    end
    endtask

    reg [63:0] v_leg;   // last read of the legacy arm

    // read: rd_en 1 cycle, data valid 2 posedges after the request (unchanged R6).
    task t_read(input [3:0] c, input [16:0] s, output [63:0] v);
    begin
        @(posedge clk); #1;
        rd_en = 1; r_conn = c; r_seq = s;
        @(posedge clk); #1;
        rd_en = 0;
        @(posedge clk); #1;
        v = r_data;
        v_leg = r_data_leg;
    end
    endtask

    task t_exp(input [3:0] c, input [16:0] s, output [63:0] e);
        integer k;
    begin
        e = 64'h0;
        for (k = 0; k < 8; k = k + 1) e = (e << 8) | ref[c][(s + k) & 17'h1FFFF];
    end
    endtask

    task t_verify(input integer gid, input [3:0] c, input [16:0] s);
        reg [63:0] v, e;
    begin
        t_read(c, s, v);
        t_exp(c, s, e);
        if (v !== e)
            $fatal(1, "GRP%0d FAIL: conn=%0d seq=%0d exp=%016h got=%016h",
                   gid, c, s, e, v);
    end
    endtask

    // Verify FIX against ref AND both arms byte-identical (low 64 KiB only).
    task t_verify_pair(input integer gid, input [3:0] c, input [16:0] s);
        reg [63:0] v, e;
    begin
        t_read(c, s, v);
        t_exp(c, s, e);
        if (v !== e)
            $fatal(1, "GRP%0d FIX FAIL: conn=%0d seq=%0d exp=%016h got=%016h",
                   gid, c, s, e, v);
        if (v_leg !== e)
            $fatal(1, "GRP%0d LEG FAIL: conn=%0d seq=%0d exp=%016h leg=%016h",
                   gid, c, s, e, v_leg);
    end
    endtask

    integer o, n, wb, it, k;
    reg [63:0] dat, exp, v1, v2;

    initial begin
        // ref is not pre-cleared: unwritten bytes are X, matching reg-array X.
        repeat (4) @(posedge clk);
        #1 rst_n = 1;
        @(posedge clk); #1;

        // ================= group A: o x n exhaustive =================
        for (wb = 0; wb < 2; wb = wb + 1) begin
            for (o = 0; o < 8; o = o + 1) begin
                for (n = 1; n <= 8; n = n + 1) begin
                    dat = 64'h0;
                    for (i = 0; i < n; i = i + 1)
                        dat = (dat << 8) | ((8 * (4 * wb + o) + 8 * n + i + 1) & 8'hFF);
                    t_write(0, 8 * wb + o, n, dat);
                    t_verify(0, 0, 8 * wb + o);
                    if (o + n < 16) t_verify(0, 0, 8 * wb + o + n);
                end
            end
        end
        $display("GRP A (exhaustive o x n)           : PASS");

        // ================= group H3: low-64K FIX==LEG =================
        // MUST run before any write beyond 64 KiB: the legacy arm wraps those
        // into the low range (that is exactly its pre-R6 behaviour) and would
        // destroy the equivalence premise.  At this point both arms have only
        // seen group A (identical writes), so their low 64 KiB is identical.
        for (it = 0; it < 400; it = it + 1) begin
            lfsr = nxt(lfsr);
            w_conn = lfsr[3:0];
            w_seq  = {7'd0, lfsr[6:0], 3'd0};          // 0x000..0x3F8, 8-byte aligned
            w_n    = 1 + lfsr[9:7];
            lfsr = nxt(lfsr);
            t_write(w_conn, w_seq, w_n, {lfsr, ~lfsr});
            t_verify_pair(7, w_conn, w_seq);
        end
        $display("GRP H3 (low-64K FIX==LEG)         : PASS");

        // ================= group B: LFSR random 2000 write/read =================
        nt = 0;
        for (it = 0; it < 2000; it = it + 1) begin
            lfsr = nxt(lfsr);
            w_conn = lfsr[17:14];
            w_seq  = ((it % 40) == 0) ? (17'h1FFF0 | lfsr[3:0]) : lfsr[16:0];
            w_n    = 1 + lfsr[22:20];
            lfsr = nxt(lfsr);
            t_write(w_conn, w_seq, w_n, lfsr);
            tc[nt] = w_conn; ts[nt] = w_seq; tn[nt] = w_n;
            if (nt < 4095) nt = nt + 1;
        end
        for (i = 0; i < nt; i = i + 1)
            t_verify(1, tc[i], ts[i]);
        $display("GRP B (LFSR 2000 random write/read): PASS");

        // ================= group C: ring end wrap (0x1FFFF) =================
        dat = 64'h11_22_33_44_55_66_77_88; t_write(0, 17'h1FFF8, 8, dat);
        dat = 64'hAA_BB_CC_DD_EE_FF_01_02; t_write(0, 17'h1FFFC, 8, dat);
        dat = 64'h0F_1E_2D_3C_4B_5A_69_78; t_write(0, 17'h1FFFF, 5, dat);
        t_verify(2, 0, 17'h1FFF8);
        t_verify(2, 0, 17'h1FFFC);
        t_verify(2, 0, 17'h1FFFF);
        t_verify(2, 0, 17'h1FFFD);
        t_verify(2, 0, 0);                 // spill lands at ring offset 0
        dat = 64'hDE_AD_BE_EF_CA_FE_BA_BE; t_write(1, 17'h1FFFF, 8, dat);
        t_verify(2, 1, 17'h1FFFF);
        $display("GRP C (ring wrap 131071)          : PASS");

        // ================= group D: two-conn interleave =================
        dat = 64'h01_23_45_67_89_AB_CD_EF; t_write(3, 9, 4, dat);
        dat = 64'hFE_DC_BA_98_76_54_32_10; t_write(11, 17'h1FFFC, 8, dat);
        t_verify(3, 3, 9);
        t_verify(3, 11, 17'h1FFFC);
        dat = 64'h12_34_56_78_9A_BC_DE_F0; t_write(3, 17'h1FFFF, 6, dat);
        dat = 64'h0F_ED_CB_A9_87_65_43_21; t_write(11, 0, 7, dat);
        t_verify(3, 11, 0);
        t_verify(3, 3, 17'h1FFFF);
        t_verify(3, 3, 9);
        t_verify(3, 11, 17'h1FFFC);
        $display("GRP D (two-conn interleave)       : PASS");

        // ================= group E: read latency exactly 2 cycles =================
        t_write(0, 300, 8, 64'hA0_A1_A2_A3_A4_A5_A6_A7);
        t_write(0, 400, 8, 64'hB0_B1_B2_B3_B4_B5_B6_B7);
        t_verify(4, 0, 300);                    // warm-up
        t_exp(0, 400, exp);
        @(posedge clk); #1;
        rd_en = 1; r_conn = 0; r_seq = 400;
        #2 v1 = r_data;
        if (v1 === exp)
            $fatal(1, "GRP4 FAIL: latency<1 (early=%016h)", v1);
        @(posedge clk); #1;
        v1 = r_data;
        if (v1 === exp)
            $fatal(1, "GRP4 FAIL: latency<2 got=%016h", v1);
        @(posedge clk); #1;
        v1 = r_data;
        if (v1 !== exp)
            $fatal(1, "GRP4 FAIL: latency!=2 exp=%016h got=%016h", exp, v1);
        rd_en = 0; r_seq = 0;
        @(posedge clk); #1;
        v1 = r_data;
        if (v1 !== exp)
            $fatal(1, "GRP4 FAIL: no-hold exp=%016h got=%016h", exp, v1);
        @(posedge clk); #1;
        v1 = r_data;
        if (v1 !== exp)
            $fatal(1, "GRP4 FAIL: drift exp=%016h got=%016h", exp, v1);
        $display("GRP E (latency exactly 2 cyc)     : PASS");

        // ================= group F: reset consistency =================
        dat = 64'hC0_C1_C2_C3_C4_C5_C6_C7; t_write(7, 123, 8, dat);
        dat = 64'hD0_D1_D2_D3_D4_D5_D6_D7; t_write(7, 17'h1FFFC, 8, dat);
        t_verify(5, 7, 123);
        @(posedge clk); #1;
        rd_en = 1;
        rst_n = 0;
        repeat (3) @(posedge clk);
        #1 rst_n = 1;
        rd_en = 0;
        @(posedge clk); #1;
        t_verify(5, 7, 123);
        t_verify(5, 7, 17'h1FFFC);
        t_verify(5, 7, 17'h1FFFF);
        dat = 64'hE0_E1_E2_E3_E4_E5_E6_E7; t_write(7, 124, 8, dat);
        t_verify(5, 7, 124);
        $display("GRP F (reset consistency)         : PASS");

        // ================= group G: streaming back-to-back reads =================
        for (k = 0; k < 9; k = k + 1) begin
            dat = 64'h0;
            for (i = 0; i < 8; i = i + 1)
                dat = (dat << 8) | ((k * 16 + i + 1) & 8'hFF);
            t_write(2, 8 * k, 8, dat);
        end
        @(posedge clk); #1;
        rd_en = 1; r_conn = 2; r_seq = 0;
        @(posedge clk); #1;
        r_seq = 8;
        for (k = 0; k < 8; k = k + 1) begin
            @(posedge clk); #1;
            v1 = r_data;
            t_exp(2, 8 * k, exp);
            if (v1 !== exp)
                $fatal(1, "GRP6 FAIL: stream k=%0d addr=%0d exp=%016h got=%016h",
                       k, 8 * k, exp, v1);
            r_seq = 8 * (k + 2);
            #1;
            v1 = r_data;
            if (v1 !== exp)
                $fatal(1, "GRP6 FAIL: select-race k=%0d exp=%016h got=%016h",
                       k, exp, v1);
        end
        rd_en = 0; r_seq = 0;
        repeat (2) begin
            @(posedge clk); #1;
            v1 = r_data;
            t_exp(2, 8 * 8, exp);
            if (v1 !== exp)
                $fatal(1, "GRP6 FAIL: post-stream hold exp=%016h got=%016h", exp, v1);
        end
        $display("GRP G (streaming back-to-back reads): PASS");

        // ================= group H: R6 alias / wrap / equivalence =================
        // H1: constant 64 KiB alias.  Both arms get the same two writes.
        dat = 64'hA1_A2_A3_A4_A5_A6_A7_A8;
        t_write(0, 17'h00000, 8, dat);
        dat = 64'hB1_B2_B3_B4_B5_B6_B7_B8;
        t_write(0, 17'h10000, 8, dat);
        t_read(0, 17'h00000, v1);
        if (v1 !== 64'hA1_A2_A3_A4_A5_A6_A7_A8)
            $fatal(1, "GRP H1 FIX FAIL: seq0 aliased exp=A got=%016h", v1);
        if (v_leg !== 64'hB1_B2_B3_B4_B5_B6_B7_B8)
            $fatal(1, "GRP H1 NEGCTL FAIL: LEG must alias (exp=B) got=%016h", v_leg);
        t_read(0, 17'h10000, v1);
        if (v1 !== 64'hB1_B2_B3_B4_B5_B6_B7_B8)
            $fatal(1, "GRP H1 FIX FAIL: seq 0x10000 exp=B got=%016h", v1);
        $display("GRP H1 (64K alias: LEG aliases, FIX does not): PASS");

        // H2: a write crossing 65,536 must NOT clobber ring offset 0 on FIX.
        t_write(0, 17'h00000, 8, 64'h11_11_11_11_11_11_11_11);   // marker M
        t_write(0, 17'h0FFFC, 8, 64'h22_33_44_55_66_77_88_99);   // W, crosses 0x10000
        t_read(0, 17'h00000, v1);
        if (v1 !== 64'h11_11_11_11_11_11_11_11)
            $fatal(1, "GRP H2 FIX FAIL: offset0 clobbered exp=M got=%016h", v1);
        if (v_leg !== 64'h66_77_88_99_11_11_11_11 && v_leg !== 64'h66_77_88_99_00_00_00_00)
            $fatal(1, "GRP H2 NEGCTL FAIL: LEG must wrap W low half to 0, got=%016h", v_leg);
        t_read(0, 17'h0FFFC, v1);
        if (v1 !== 64'h22_33_44_55_66_77_88_99)
            $fatal(1, "GRP H2 FIX FAIL: seq 0xFFFC exp=W got=%016h", v1);
        // Re-sync both arms at ring offset 0..7 (H2 deliberately left LEG's
        // offset 0 clobbered by its wrap).  From here on the two memories are
        // identical in the low 64 KiB again (the H3 premise).
        t_write(0, 17'h00000, 8, 64'h11_11_11_11_11_11_11_11);
        $display("GRP H2 (cross-65K write: FIX keeps offset 0): PASS");

        $display("ALL R6 GROUPS PASS");
        $finish;
    end
endmodule
