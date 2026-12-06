`timescale 1ns/1ps
// ooc_top.v -- OOC synthesis probe for the R6' 4-bank retx_ram (URAM inference check).
module retx_ram_ooc_top (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        wr_en,
    input  wire [3:0]  w_conn,
    input  wire [16:0] w_seq,
    input  wire [63:0] w_data,
    input  wire [3:0]  w_n,
    input  wire        rd_en,
    input  wire [3:0]  r_conn,
    input  wire [16:0] r_seq,
    output wire [63:0] r_data
);
    retx_ram #(.N(1), .RING_X2(1)) u_slot (
        .clk(clk), .rst_n(rst_n),
        .wr_en(wr_en), .w_conn(w_conn), .w_seq(w_seq), .w_data(w_data), .w_n(w_n),
        .rd_en(rd_en), .r_conn(r_conn), .r_seq(r_seq), .r_data(r_data)
    );
endmodule
