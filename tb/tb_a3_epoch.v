`timescale 1ns/1ps
// ===========================================================================
// tb_a3_epoch.v -- A3-F7-v2（每槽会话 epoch）单元判据门（自检式，无 Python）
// ---------------------------------------------------------------------------
// 设计件 = _proj_10g/notes/p11_a1a4_20261206/A3_FIX_F7_V2_DESIGN_20261206.md
//
// 被测病根（A3）：上一会话的载荷字还压在 app->DP 的 CDC FIFO 里；新 ADD 先写
//   TCB 的 snd_nxt，约 24 拍后才来 cfg_up。危险帧 = 在这个窗口里**起帧**的旧
//   载荷帧 —— 它的 f_seq 锁的是**新** snd_nxt ⇒ 旧内容以新 seq 上线 = 整段相位错。
//
// 本 TB 的三条臂（同一刺激源，由宏切换 DUT 参数）：
//   臂 A（主臂，cfg_up 撞帧中）：
//     旧会话正常帧 → snd_nxt:=NEW_ISS → 旧帧起帧并吞 20 beat → cfg_up（帧中）
//     → 旧帧剩余 beat + 一整帧旧积压 → 新 epoch 帧（1460 B 新内容）
//     判据 (EPOCH_EN=1)：a) 任何 seq>=NEW_ISS 的帧都不得携带旧内容（leak=0）
//                       b) 新帧 seq==NEW_ISS 且 1460 B 内容逐字节哈希命中
//   臂 B（同拍 tlast）：cfg_up 与一个 1 beat 的 0 载荷旧帧**同一拍**被接受
//     ⇒ 判"无卡死"：其后新 epoch 帧仍在 seq=NEW2 上按 1460 B 新内容发出
//   臂 C（负对照，宏 -d A3_NEGCTL）：DUT .EPOCH_EN(0) ⇒ 同一刺激**必须复现泄漏**
//     （seq=NEW_ISS 携带旧内容）才是合格负对照；未复现 = 刺激无判别力 = FAIL
//
// 判据字：正臂打印 "A3_EPOCH PASS/FAIL ..."；负臂打印 "A3_EPOCH_NEGCTL PASS/FAIL ..."
//   （跑门 bat 按所选宏态要求对应行；退出码由 bat 的 findstr 决定）
//
// 编译（xvlog/xelab）：
//   xvlog -d TCP_TX_OVL -d APP_MODE -d DP_156MHZ tb/tb_a3_epoch.v
//        rtl/tcp_tx_frame.v rtl/fifo_sync.v rtl/checksum16.v
//   （EXTERNAL_RETX=1 ⇒ 不需要 retx_ram；负对照再加 -d A3_NEGCTL）
// ===========================================================================
module tb_a3_epoch;
    reg clk = 1'b0;
    always #3.2 clk = ~clk;                 // 6.4 ns = 156.25 MHz

    localparam [3:0]  SLOT    = 4'd3;
    localparam [31:0] ISS_OLD = 32'h0001_0000;   // 旧会话 snd_nxt/snd_una
    localparam [31:0] NEW_ISS = 32'h0010_0000;   // 新会话 snd_nxt（ADD 窗口里先写）
    localparam [31:0] NEW2    = 32'h0020_0000;   // 臂 B 的 snd_nxt
    localparam [15:0] RCV_WND = 16'hC000;
    localparam [31:0] RCV_NXT = 32'h0000_2000;
    localparam integer PLEN   = 1460;

`ifdef A3_NEGCTL
    localparam TB_EPOCH_EN  = 1'b0;
    localparam integer EXPECT_LEAK = 1;
`else
    localparam TB_EPOCH_EN  = 1'b1;
    localparam integer EXPECT_LEAK = 0;
`endif

    // ------------------------------------------------------------ DUT 接口
    reg         rst_n;
    reg  [63:0] s_tdata;
    reg  [7:0]  s_tkeep;
    reg         s_tvalid;
    wire        s_tready;
    reg         s_tlast;
    reg  [3:0]  s_tid;
    reg         s_ep;
    reg         cfg_up;
    reg  [3:0]  cfg_up_id;
    reg  [31:0] snd_nxt_r, snd_una_r;
    reg  [3:0]  state_r;
    wire        upd_wr;
    wire [3:0]  upd_id;
    wire [2:0]  upd_sel;
    wire [31:0] upd_val;
    wire [63:0] m_tdata;
    wire [7:0]  m_tkeep;
    wire        m_tvalid;
    wire        m_tlast;
    wire        m_tready = 1'b1;
    wire [31:0] stat_frames;
    wire [31:0] stat_eend;
    wire [31:0] stat_tlast_in;
    wire        o_port_u;
    wire [15:0] o_fin_sent, o_rst_sent;
    wire        wu_gnt, retx_gnt;
    wire [31:0] stat_retx;
    wire [31:0] o_retx_hi;
    wire        o_retx_active;
    wire [3:0]  o_retx_id;
    wire [3:0]  rb_id;
    wire [3:0]  cam_rd_id;
    wire        ext_wr_en, ext_rd_en;
    wire [3:0]  ext_w_conn, ext_r_conn, ext_w_n;
    wire [15:0] ext_w_seq, ext_r_seq;
    wire [63:0] ext_w_data;

    // TCB 读口的"存储"：snd_nxt 由帧器 upd_wr 推进（与真 tcb 同语义：sel=1 写 snd_nxt）
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) snd_nxt_r <= ISS_OLD;
        else if (upd_wr && (upd_sel == 3'd1) && (upd_id == SLOT))
            snd_nxt_r <= upd_val;
    end
    initial snd_una_r = ISS_OLD;            // 新会话 snd_una 也在 ADD 里重写；本 TB 只喂常量

    tcp_tx_frame #(
        .RING_CAP      (16'h8000),
        .PERSIST_EN    (1'b1),
        .PER_CONN_SRC_IP(1'b0),
        .EXTERNAL_RETX (1'b1),
        .EPOCH_EN      (TB_EPOCH_EN),
        .DRAIN_EN      (1'b0),
        .E1A_EN        (1'b0)
    ) u_dut (
        .clk            (clk),
        .rst_n          (rst_n),
        .s_axis_tdata   (s_tdata),
        .s_axis_tkeep   (s_tkeep),
        .s_axis_tvalid  (s_tvalid),
        .s_axis_tready  (s_tready),
        .s_axis_tlast   (s_tlast),
        .s_axis_tid     (s_tid),
        .s_axis_ep      (s_ep),
        .ack_req        (1'b0),
        .ack_id         (4'd0),
        .ack_val        (32'd0),
        .ack_syn        (1'b0),
        .ack_seen_i     (16'hFFFF),
        .ack_fin        (1'b0),
        .ack_rst        (1'b0),
        .fin_req        (16'h0000),
        .rst_req        (16'h0000),
        .cfg_up         (cfg_up),
        .cfg_up_id      (cfg_up_id),
        .o_fin_sent     (o_fin_sent),
        .o_rst_sent     (o_rst_sent),
        .wu_req         (1'b0),
        .wu_id          (4'd0),
        .wu_val         (32'd0),
        .wu_gnt         (wu_gnt),
        .rb_id          (rb_id),
        .rb_snd_nxt     (snd_nxt_r),
        .rb_rcv_nxt     (RCV_NXT),
        .rb_rcv_wnd     (RCV_WND),
        .rb_snd_una     (snd_una_r),
        .rb_snd_wnd     (16'hFFFF),
        .rb_state       (state_r),
        .win_open       (1'b1),
        .win_inflight   (16'd0),
        .win_wnd_eff    (16'h8000),
        .retx_req       (1'b0),
        .retx_id        (4'd0),
        .retx_gnt       (retx_gnt),
        .stat_retx      (stat_retx),
        .o_retx_hi      (o_retx_hi),
        .o_retx_active  (o_retx_active),
        .o_retx_id      (o_retx_id),
        .upd_wr         (upd_wr),
        .upd_id         (upd_id),
        .upd_sel        (upd_sel),
        .upd_val        (upd_val),
        .cam_rd_id      (cam_rd_id),
        .cam_rd_dmac    (48'h02_0000_0000_02),
        .cam_rd_sip     (32'hC0A8_0002),
        .cam_rd_sport   (16'd1234),
        .cam_rd_dport   (16'd4321),
        .cam_rd_dip     (32'hC0A8_0001),
        .cam_rd_port    (1'b0),
        .cfg_src_mac    (48'h000A_3501_FEC0),
        .cfg_src_ip     (32'hC0A8_0001),
        .o_port         (o_port_u),
        .ext_retx_wr_en (ext_wr_en),
        .ext_retx_w_conn(ext_w_conn),
        .ext_retx_w_seq (ext_w_seq),
        .ext_retx_w_data(ext_w_data),
        .ext_retx_w_n   (ext_w_n),
        .ext_retx_rd_en (ext_rd_en),
        .ext_retx_r_conn(ext_r_conn),
        .ext_retx_r_seq (ext_r_seq),
        .ext_retx_r_data(64'd0),
        .m_axis_tdata   (m_tdata),
        .m_axis_tkeep   (m_tkeep),
        .m_axis_tvalid  (m_tvalid),
        .m_axis_tready  (m_tready),
        .m_axis_tlast   (m_tlast),
        .stat_frames    (stat_frames),
        .stat_bytes     (),
        .stat_ack       (),
        .stat_ack_drop  (),
        .stat_eend      (stat_eend),
        .stat_drop_len  (),
        .stat_fin       (),
        .stat_rst       (),
        .stat_tlast_in  (stat_tlast_in),
        .stat_winstall  (),
        .stat_winstall_cap (),
        .o_win_at_winstall (),
        .e1a_hist       (),
        .e1a_sum_total  (),
        .e1a_max_total  (),
        .dbg_wnd_open   (),
        .dbg_pay_full   (),
        .dbg_sready     (),
        .dbg_saxis_tvalid (),
        .dbg_plen_r     (),
        .dbg_state      (),
        .dbg_pay_wptr   (),
        .dbg_pay_rptr   (),
        .dbg_pay_full2  (),
        .dbg_pay_empty  (),
        .dbg_plen       (),
        .o_dbg_tx       ()
    );

    // ------------------------------------------------------------ 图案函数
    function [7:0] old_byte;                // 旧会话内容（任意确定函数）
        input integer k;
        old_byte = (k * 7 + 3) & 8'hFF;
    endfunction
    function [7:0] new_byte;                // 新会话内容（与旧内容可区分）
        input integer k;
        new_byte = ((k * 11 + 5) & 8'hFF) ^ 8'h5A;
    endfunction
    function [31:0] pat_hash;               // 与检查器同式：h = h*33 + byte
        input integer pat;                  // 1 = new, 0 = old
        input integer n;
        integer k;
        reg [31:0] h;
        reg [7:0]  b;
        begin
            h = 32'h1234_5678;
            for (k = 0; k < n; k = k + 1) begin
                b = pat ? new_byte(k) : old_byte(k);
                h = h * 32'd33 + {24'd0, b};
            end
            pat_hash = h;
        end
    endfunction

    // ------------------------------------------------------------ 帧检查器
    localparam integer MAXR = 64;
    reg  [7:0]  fb [0:2047];
    integer     fb_len;
    integer     rec_n;
    reg  [31:0] rec_seq  [0:MAXR-1];
    integer     rec_plen [0:MAXR-1];
    reg  [31:0] rec_hash [0:MAXR-1];
    integer     j, q;
    reg  [31:0] hh;
    integer     fd;

    initial begin
        fb_len = 0;
        rec_n  = 0;
    end

    always @(posedge clk) begin
        if (m_tvalid && m_tready) begin
            for (j = 0; j < 8; j = j + 1) begin
                if (m_tkeep[7-j]) begin
                    if (fb_len < 2048) fb[fb_len] = m_tdata[63-8*j -: 8];
                    fb_len = fb_len + 1;
                end
            end
            if (m_tlast) begin
                if (rec_n < MAXR) begin
                    rec_seq[rec_n]  = {fb[38], fb[39], fb[40], fb[41]};
                    rec_plen[rec_n] = fb_len - 54;
                    hh = 32'h1234_5678;
                    for (q = 54; q < fb_len; q = q + 1)
                        hh = hh * 32'd33 + {24'd0, fb[q]};
                    rec_hash[rec_n] = hh;
`ifdef A3_DEBUG
                    if (fb_len > 60 && (rec_n == 1 || rec_n == 4 || rec_n == 6))
                        $display("  DBG F%0d fb[50..69]=%02x %02x %02x %02x %02x %02x %02x %02x %02x %02x %02x %02x %02x %02x %02x %02x %02x %02x %02x %02x",
                                 rec_n, fb[50],fb[51],fb[52],fb[53],fb[54],fb[55],fb[56],fb[57],
                                 fb[58],fb[59],fb[60],fb[61],fb[62],fb[63],fb[64],fb[65],
                                 fb[66],fb[67],fb[68],fb[69]);
`endif
                end
                rec_n = rec_n + 1;
                fb_len = 0;
            end
        end
    end

    // ------------------------------------------------------------ 发字任务
    //   驱动在 negedge（半拍中点），采样在 posedge 的 active 区（= 刚结束那拍的
    //   tready，NBA 之前）⇒ 无 xsim 竞争（工程坑 3/17 的写法）。
    task automatic send_beat;
        input [63:0] d;
        input [7:0]  k;
        input        l;
        input [3:0]  t;
        input        e;
        begin
            @(negedge clk);
            s_tdata = d; s_tkeep = k; s_tlast = l; s_tid = t; s_ep = e;
            s_tvalid = 1'b1;
            @(posedge clk);
            while (!s_tready) @(posedge clk);
            @(negedge clk);
            s_tvalid = 1'b0;
        end
    endtask

    // 发一帧数据载荷的 beat[b0,b1)（beat = 8 字节；末 beat 的 tkeep 按 plen 截断）
    task automatic send_beats;
        input        ep;
        input        pat;
        input integer b0;
        input integer b1;
        integer bb, jj, kk;
        reg [63:0] w;
        reg [7:0]  kp;
        reg [7:0]  by;
        begin
            for (bb = b0; bb < b1; bb = bb + 1) begin
                w = 64'd0; kp = 8'h00;
                for (jj = 0; jj < 8; jj = jj + 1) begin
                    kk = bb * 8 + jj;
                    if (kk < PLEN) begin
                        by = pat ? new_byte(kk) : old_byte(kk);
                        w[63-8*jj -: 8] = by;    // 左对齐：byte0 在 [63:56]
                        kp[7-jj] = 1'b1;
                    end
                end
                send_beat(w, kp, ((bb+1)*8 >= PLEN), SLOT, ep);
            end
        end
    endtask

    // 发一整帧（0 载荷 opener + 数据 beat[0,ceil(PLEN/8))）
    task automatic send_frame;
        input ep;
        input pat;
        begin
            send_beat(64'd0, 8'h00, 1'b1, SLOT, ep);      // opener（与 app_pattern 同款）
            send_beats(ep, pat, 0, (PLEN + 7) / 8);
        end
    endtask

    // ------------------------------------------------------------ 结果判定
    integer i;
    integer leak_seen, newA_ok, newB_ok, emptyA_ok;
    reg [31:0] exp_new_hash;
    reg [31:0] exp_old_hash;
    integer same_tready;

    task automatic final_check;
        begin
            exp_new_hash = pat_hash(1, PLEN);
            exp_old_hash = pat_hash(0, PLEN);
            leak_seen = 0; newA_ok = 0; newB_ok = 0; emptyA_ok = 0;
            $display("A3_EPOCH_FRAMES n=%0d", rec_n);
            for (i = 0; i < rec_n && i < MAXR; i = i + 1) begin
                $display("  F%0d seq=%08x plen=%0d hash=%08x %s",
                         i, rec_seq[i], rec_plen[i], rec_hash[i],
                         (rec_plen[i] > 0 && rec_hash[i] == exp_old_hash) ? "OLD" :
                         (rec_plen[i] > 0 && rec_hash[i] == exp_new_hash) ? "NEW" : "");
                if (rec_plen[i] > 0 &&
                    rec_seq[i] >= NEW_ISS && rec_seq[i] < NEW_ISS + 32'h0002_0000 &&
                    rec_hash[i] == exp_old_hash) leak_seen = 1;
                if (rec_plen[i] == PLEN && rec_seq[i] == NEW_ISS &&
                    rec_hash[i] == exp_new_hash) newA_ok = 1;
                if (rec_plen[i] == PLEN && rec_seq[i] == NEW2 &&
                    rec_hash[i] == exp_new_hash) newB_ok = 1;
                if (rec_plen[i] == 0 && rec_seq[i] == NEW_ISS) emptyA_ok = 1;
            end

            if (!EXPECT_LEAK) begin
                // 正臂：无泄漏 + 新帧逐字节命中 + 同拍 tlast 未卡死
                if (leak_seen == 0 && newA_ok == 1 && newB_ok == 1 && same_tready == 1)
                    $display("A3_EPOCH PASS leak=%0d newA=%0d newB=%0d emptyA=%0d snd_nxt=%08x",
                             leak_seen, newA_ok, newB_ok, emptyA_ok, snd_nxt_r);
                else
                    $display("A3_EPOCH FAIL leak=%0d newA=%0d newB=%0d emptyA=%0d same_tready=%0d snd_nxt=%08x",
                             leak_seen, newA_ok, newB_ok, emptyA_ok, same_tready, snd_nxt_r);
            end else begin
                // 负臂（EPOCH_EN=0）：同一刺激**必须**复现泄漏，否则是无判别力的刺激
                if (leak_seen == 1)
                    $display("A3_EPOCH_NEGCTL PASS leak=%0d (EPOCH_EN=0 复现 A3 泄漏)", leak_seen);
                else
                    $display("A3_EPOCH_NEGCTL FAIL leak=%0d (刺激未能复现泄漏 ⇒ 无判别力)", leak_seen);
            end
            $finish;
        end
    endtask

    // ------------------------------------------------------------ 主激励
    initial begin
        rst_n = 1'b0; cfg_up = 1'b0; cfg_up_id = 4'd0;
        s_tdata = 64'd0; s_tkeep = 8'd0; s_tvalid = 1'b0; s_tlast = 1'b0;
        s_tid = SLOT; s_ep = 1'b0;
        snd_nxt_r = ISS_OLD; state_r = 4'd1; same_tready = 0;

        repeat (20) @(negedge clk);
        rst_n = 1'b1;
        repeat (20) @(negedge clk);

        // ---- 臂 A 前段：旧会话一帧（ep=0）正常上线（seq=ISS_OLD）
        send_frame(1'b0, 1'b0);

        // ---- 危险窗口开始：ADD 先写 snd_nxt（模拟 slow_cfg FIELD-HOLD 的第 1 字段）
        @(negedge clk);
        snd_nxt_r = NEW_ISS;
        @(negedge clk);

        // 旧帧（ep=0）在新 snd_nxt 下起帧并吞 20 beat（其 f_seq 锁成 NEW_ISS ⇒ 危险帧）
        send_beat(64'd0, 8'h00, 1'b1, SLOT, 1'b0);      // 旧 opener（0 载荷，无害空段）
        send_beats(1'b0, 1'b0, 0, 20);

        // ---- cfg_up（撞帧中）：期望 epoch 翻转 + 冲洗进行中旧帧
        @(negedge clk);
        cfg_up = 1'b1; cfg_up_id = SLOT;
        @(negedge clk);
        cfg_up = 1'b0;

        // ---- 旧会话剩余 beat + 一整帧旧积压（CDC FIFO 里的残余；ep=0 ⇒ 必须被逐字丢弃）
        send_beats(1'b0, 1'b0, 20, (PLEN + 7) / 8);
        send_frame(1'b0, 1'b0);

        // ---- 新会话帧（ep=1，1460 B 新内容）⇒ 应 seq=NEW_ISS 且逐字节命中
        send_frame(1'b1, 1'b1);
        repeat (400) @(negedge clk);

        // ---- 臂 B：cfg_up 与 1 beat 0 载荷旧帧**同拍**（旧 v1 的 drain_r 同拍 tlast 卡死用例）
        @(negedge clk);
        snd_nxt_r = NEW2;
        @(negedge clk);
        // 同一 negedge 同时：呈交 1 beat opener（ep=1 = 当前旧 epoch）并拉 cfg_up
        cfg_up    = 1'b1; cfg_up_id = SLOT;
        s_tdata   = 64'd0; s_tkeep = 8'h00; s_tlast = 1'b1;
        s_tid     = SLOT;  s_ep    = 1'b1;  s_tvalid = 1'b1;
        @(posedge clk);                     // 采样"该拍 tready"（应被接受）
        same_tready = s_tready;
        @(negedge clk);
        s_tvalid = 1'b0; cfg_up = 1'b0;

        // ---- 臂 B 后段：新 epoch（0）帧仍在 seq=NEW2 上按新内容发出 ⇒ 无卡死
        send_frame(1'b0, 1'b1);
        repeat (600) @(negedge clk);

        final_check;
    end

    // 看门狗
    initial begin
        #2_000_000;
        $display("A3_EPOCH FAIL timeout (stat_frames=%0d rec_n=%0d)", stat_frames, rec_n);
        $finish;
    end
endmodule
