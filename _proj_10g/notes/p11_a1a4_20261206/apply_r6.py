#!/usr/bin/env python
# apply_r6.py -- A1/R6 (2026-12-06): retx ring 64 -> 128 KiB for the C4 shared pool.
#   Patches (byte-exact, per-file line-ending aware, with occurrence-count asserts):
#     rtl/retx_ram.v        : 17-bit seq, parameter RING_X2 (0=pre-R6 64K, 1=128K)
#     rtl/retx_pool_shared.v: 17-bit ports, instantiates retx_ram #(.N(1), .RING_X2(1))
#     rtl/tcp_tx_frame.v    : ext_retx_* widths 16->17 (both OVL and default bodies)
#     board/wrapper_p4.v    : ext wire widths, WIN_CAP_5 0x8000->0xF000, BID 0x56->0x57
#     tb/tb_retx_pool_shared.v: seq widths 16->17
#     tb/tb_retx_ram.v      : replaced by the R6 unit TB (round dir copy)
#   Run AFTER the 0x56 L0 build has finished (do not edit build inputs mid-build).
import io, os, shutil, sys

ROOT = r"D:\repo\XCKU5PMini\udp_hls_10g"
HERE = os.path.join(ROOT, r"_proj_10g\notes\p11_a1a4_20261206")
DRY = ("--dry-run" in sys.argv)

def patch(relpath, pairs):
    p = os.path.join(ROOT, relpath)
    data = open(p, "rb").read()
    crlf = b"\r\n" in data
    def enc(s):
        b = s.encode("utf-8")
        return b.replace(b"\n", b"\r\n") if crlf else b
    for old, new, cnt in pairs:
        ob, nb = enc(old), enc(new)
        n = data.count(ob)
        if n != cnt:
            print("FAIL %s: expected %d occurrence(s), got %d for:\n%s" % (relpath, cnt, n, old))
            sys.exit(1)
        if not DRY:
            data = data.replace(ob, nb)
    if not DRY:
        open(p, "wb").write(data)
    print(("DRY-OK   " if DRY else "PATCHED  ") + "%s (crlf=%s, %d edits)" % (relpath, crlf, len(pairs)))

# ---------------------------------------------------------------- retx_ram.v
patch(r"rtl\retx_ram.v", [
    ("// retx_ram: TCP 重传环形缓冲 (纯存储, 无 TCP 逻辑)。",
     "// retx_ram: TCP 重传环形缓冲 (纯存储, 无 TCP 逻辑)。\n"
     "// ⭐ R6 (2026-12-06): ring 可选 64 KiB (RING_X2=0, 默认) / 128 KiB (RING_X2=1).",
     1),
    ("module retx_ram #(\n    parameter integer N = 16\n) (",
     "module retx_ram #(\n"
     "    parameter integer N = 16,\n"
     "    // ⭐ R6 (2026-12-06): 0 = 64 KiB ring (pre-R6 行为; 未传参实例的默认值);\n"
     "    //   1 = 128 KiB ring (TX 环别名根治; 由 retx_pool_shared 传入).\n"
     "    //   纯深度/位宽参数, 零新增逻辑. RING_X2=0 的地址数学与 pre-R6 **逐位同构**\n"
     "    //   (PW=12 / DEPTH=N*4096 / 高 1 位被丢弃) ⇒ 它就是别名负对照臂.\n"
     "    parameter integer RING_X2 = 0\n"
     ") (",
     1),
    ("    input  wire [15:0] w_seq,", "    input  wire [16:0] w_seq,", 1),
    ("    input  wire [15:0] r_seq,", "    input  wire [16:0] r_seq,", 1),
    ("    localparam integer DEPTH = N * 4096;      // 每 bank 字数\n"
     "    localparam integer AW    = CW + 12;       // 每 bank 地址位数",
     "    // R6: ring 字节数 = 2^(16+RING_X2); 每 bank 字数 = N * (4096 << RING_X2);\n"
     "    //     bank 内字位置位宽 PW = 12 + RING_X2 (RING_X2=0 ⇒ 12 = pre-R6 原式).\n"
     "    localparam integer PW    = 12 + RING_X2;\n"
     "    localparam integer DEPTH = N * (4096 << RING_X2);   // 每 bank 字数\n"
     "    localparam integer AW    = CW + PW;                 // 每 bank 地址位数",
     1),
    ("    wire [12:0] w     = w_seq[15:3];          // ring 字下标 0..8191 (P4c: 13 位)",
     "    wire [13:0] w     = w_seq[16:3];          // ring 字下标 0..16383 (R6: 14 位)",
     1),
    ("    wire [11:0] wpa   = {w[12:1]};                       // 本字 bank 内位置\n"
     "    wire [11:0] wpe   = wpa + {11'b0, w_seq[3]};          // 偶 bank: 奇数跨字 +1, 12 位自然回卷\n"
     "    wire [15:0] wa_e  = {w_conn, wpe};\n"
     "    wire [15:0] wa_o  = {w_conn, wpa};",
     "    wire [PW-1:0] wpa = w[PW:1];                          // 本字 bank 内位置\n"
     "    wire [PW-1:0] wpe = wpa + {{(PW-1){1'b0}}, w_seq[3]};  // 偶 bank: 奇数跨字 +1, PW 位自然回卷\n"
     "    wire [AW-1:0] wa_e = {w_conn, wpe};\n"
     "    wire [AW-1:0] wa_o = {w_conn, wpa};",
     1),
    ("    wire [12:0] rw    = r_seq[15:3];\n"
     "    wire [11:0] rpa   = rw[12:1];\n"
     "    wire [11:0] rpe   = rpa + {11'b0, r_seq[3]};\n"
     "    wire [15:0] ra_e  = {r_conn, rpe};\n"
     "    wire [15:0] ra_o  = {r_conn, rpa};",
     "    wire [13:0] rw    = r_seq[16:3];\n"
     "    wire [PW-1:0] rpa = rw[PW:1];\n"
     "    wire [PW-1:0] rpe = rpa + {{(PW-1){1'b0}}, r_seq[3]};\n"
     "    wire [AW-1:0] ra_e = {r_conn, rpe};\n"
     "    wire [AW-1:0] ra_o = {r_conn, rpa};",
     1),
])

# ------------------------------------------------------- retx_pool_shared.v
patch(r"rtl\retx_pool_shared.v", [
    ("// retx_pool_shared.v — P11 P3 (C4): 共享 8 槽 TCP 重传环 (128 tile)",
     "// retx_pool_shared.v — P11 P3 (C4): 共享 8 槽 TCP 重传环 (128 tile)\n"
     "// R6 (2026-12-06): 每槽 ring 64 -> 128 KiB (retx_ram.RING_X2=1); seq 位宽 16 -> 17.",
     1),
    ("    input  wire [15:0] w_seq0,", "    input  wire [16:0] w_seq0,", 1),
    ("    input  wire [15:0] r_seq0,", "    input  wire [16:0] r_seq0,", 1),
    ("    input  wire [15:0] w_seq1,", "    input  wire [16:0] w_seq1,", 1),
    ("    input  wire [15:0] r_seq1,", "    input  wire [16:0] r_seq1,", 1),
    ("            wire [15:0] wseq_s = wr0_ok ? w_seq0 : w_seq1;",
     "            wire [16:0] wseq_s = wr0_ok ? w_seq0 : w_seq1;", 1),
    ("            wire [15:0] rseq_s = rd0_ok ? r_seq0 : r_seq1;",
     "            wire [16:0] rseq_s = rd0_ok ? r_seq0 : r_seq1;", 1),
    ("            retx_ram #(.N(1)) u_ram (",
     "            retx_ram #(.N(1), .RING_X2(1)) u_ram (   // R6: 128 KiB ring", 1),
])

# ----------------------------------------------------------- tcp_tx_frame.v
patch(r"rtl\tcp_tx_frame.v", [
    ("    output wire [15:0] ext_retx_w_seq,", "    output wire [16:0] ext_retx_w_seq,", 1),
    ("    output wire [15:0] ext_retx_r_seq,", "    output wire [16:0] ext_retx_r_seq,", 1),
    ("    wire [15:0] r_tap_seq = ring_start ? rb_snd_nxt[15:0] : ring_seq[15:0];",
     "    wire [16:0] r_tap_seq = ring_start ? rb_snd_nxt[16:0] : ring_seq[16:0];", 2),
    ("    wire [15:0] r_seq_m  = ps_rd ? rb_snd_una[15:0] : r_tap_seq;",
     "    wire [16:0] r_seq_m  = ps_rd ? rb_snd_una[16:0] : r_tap_seq;", 1),
    ("                .wr_en(wr_tap), .w_conn(w_tap_conn), .w_seq(w_tap_seq[15:0]),",
     "                .wr_en(wr_tap), .w_conn(w_tap_conn), .w_seq(w_tap_seq[16:0]),", 2),
    ("    assign ext_retx_w_seq  = w_tap_seq[15:0];",
     "    assign ext_retx_w_seq  = w_tap_seq[16:0];", 2),
    ("    //   ⛔ 读地址 = `snd_una[15:0]`; 该字节必在环内 (§2.2-3: 61439+1508 < 65536,",
     "    //   ⛔ 读地址 = `snd_una[16:0]`; 该字节必在环内 (§2.2-3: 61439+1508 < 131072,", 1),
    ("    // P4c: ring 字节偏移 [15:0] (64KB/conn = 2^16 字节, 回绕恰在 16 位)",
     "    // R6: ring 字节偏移 [16:0] (128KB/conn = 2^17 字节, 回绕恰在 17 位)", 1),
])

# ------------------------------------------------------------ wrapper_p4.v
patch(r"board\wrapper_p4.v", [
    ("    wire [15:0] tx_ext_w_seq, tx_ext_r_seq;",
     "    wire [16:0] tx_ext_w_seq, tx_ext_r_seq;", 1),
    ("    wire [15:0] tx2_ext_w_seq, tx2_ext_r_seq;",
     "    wire [16:0] tx2_ext_w_seq, tx2_ext_r_seq;", 1),
    ("    localparam [15:0] WIN_CAP_5 = 16'h8000;",
     "    localparam [15:0] WIN_CAP_5 = 16'hF000;   // R6 (2026-12-06): 128 KiB 环 ⇒ 恢复 0xF000 帽（设计内最坏在飞 65,534 < 131,072）",
     1),
    ("        .BUILD_ID_V (32'h00000056),   // 0x56 = 0x4C + P11_IMPL_STRATEGY=Performance_Explore（A2-L0 单变量臂；RTL 零改动；只做构建不烧板）",
     "        .BUILD_ID_V (32'h00000057),   // 0x57 = 0x56 + A1/R6 扩环 64→128 KiB（retx_pool_shared RING_X2=1）+ WIN_CAP_5 回 0xF000（A1 根治路线；板级判据见 p11_a1a4_20261206/README）",
     1),
])

# --------------------------------------------------- tb_retx_pool_shared.v
patch(r"_proj_10g\notes\p11_p3_impl_20261018\gates\sim\tb_retx_pool_shared.v", [
    ("    reg  [15:0] w_seq0 = 0, w_seq1 = 0;", "    reg  [16:0] w_seq0 = 0, w_seq1 = 0;", 1),
    ("    reg  [15:0] r_seq0 = 0, r_seq1 = 0;", "    reg  [16:0] r_seq0 = 0, r_seq1 = 0;", 1),
    ("    task wr(input integer port, input [3:0] slot, input [15:0] seq, input [63:0] data);",
     "    task wr(input integer port, input [3:0] slot, input [16:0] seq, input [63:0] data);", 1),
    ("    task rd(input integer port, input [3:0] slot, input [15:0] seq);",
     "    task rd(input integer port, input [3:0] slot, input [16:0] seq);", 1),
])

# ------------------------------------------------------------- unit TB swap
src = os.path.join(HERE, "tb_retx_ram_r6.v")
dst = os.path.join(ROOT, r"tb\tb_retx_ram.v")
if not DRY:
    shutil.copyfile(src, dst)
    print("COPIED tb_retx_ram_r6.v -> tb/tb_retx_ram.v")
else:
    print("DRY-OK   tb_retx_ram_r6.v -> tb/tb_retx_ram.v (would copy)")

print("R6_PATCH_DONE" if not DRY else "R6_PATCH_DRY_OK")
