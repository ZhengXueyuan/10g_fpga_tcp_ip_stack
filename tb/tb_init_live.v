`timescale 1ns/1ps
//=============================================================================
// tb_init_live: P11 INIT-LIVE 单元门 (2026-11-28)
//
// 目的: 在 RTL 级证明 init 等待活性修复的两个行为（EXT_QUOTA=1）:
//   A. 正常路径: ev_up + 匹配的 manager done ⇒ init 弹出且写 rcv_wnd (sel=3)。
//   B. done 丢失: ev_up 后不给 done ⇒
//      ① **解耦**: 等待期间轮扫仍在跑 ⇒ `c_state[3]` 被刷成 ESTAB
//         （旧行为 `!init_valid` 会冻结扫描 ⇒ 该格恒 0 ⇒ 本格即差分判据）;
//      ② **超时**: 等待 > INIT_TO 拍后强制弹出 ⇒ init_valid 回 0 且写 rcv_wnd。
//   判据: TB_INIT_LIVE PASS / FAIL (errs=N)。
//   ⚠️ 本条在宏关闭 (P11_INIT_LIVE 未定义) 时必须 FAIL 在 ① —— 有牙的差分门。
//=============================================================================
module tb_init_live;
    reg clk = 0;
    always #4 clk = ~clk;               // 125 MHz
    reg rst_n;

    reg        ev_up, ev_down;
    reg [3:0]  ev_slot;
    reg [31:0] ev_ip;
    reg [15:0] ev_port;
    reg [47:0] ev_mac;
    reg        retx_active;
    reg [3:0]  retx_id;
    reg        una_adv;
    reg [3:0]  una_adv_id;
    reg        ack_obs;
    reg [3:0]  ack_obs_id;
    reg        scfg_busy;
    reg [15:0] fin_sent_v, rst_sent_v;
    reg        ev_done;
    reg [3:0]  ev_done_slot;

    integer errs, ai, n_fc3_2, n_fc3_3;

    // ---- TCB 行为模型 (组合读口) ----
    reg [3:0]  t_state   [0:15];
    reg [31:0] t_nxt     [0:15];
    reg [31:0] t_una     [0:15];
    reg [31:0] t_rcv_nxt [0:15];
    reg [15:0] t_rcv_wnd [0:15];
    reg [15:0] t_snd_wnd [0:15];

    wire [3:0]  rc_id;
    wire [31:0] rc_nxt, rc_una, rc_rcv_nxt_w;
    wire [15:0] rc_rcv_wnd_w, rc_snd_wnd_w;
    wire [3:0]  rc_state_w;
    reg  [31:0] m_nxt, m_una, m_rcv_nxt;
    reg  [15:0] m_rcv_wnd, m_snd_wnd;
    reg  [3:0]  m_state;
    always @(*) begin
        m_nxt     = t_nxt[rc_id];
        m_una     = t_una[rc_id];
        m_rcv_nxt = t_rcv_nxt[rc_id];
        m_rcv_wnd = t_rcv_wnd[rc_id];
        m_snd_wnd = t_snd_wnd[rc_id];
        m_state   = t_state[rc_id];
    end

    wire        o_ev_up, o_ev_down;
    wire [3:0]  o_ev_slot;
    wire        ho_fire;
    wire [3:0]  ho_slot;
    wire [15:0] fin_req, rst_req;
    wire        fc_upd_wr;
    wire [3:0]  fc_upd_id;
    wire [2:0]  fc_upd_sel;
    wire [31:0] fc_upd_val;
    wire        wu_req;
    wire [3:0]  wu_id;
    wire [31:0] wu_val;
    wire [31:0] reg_rdata;
    wire [15:0] app_tx_ready;
    wire [3:0]  dbg_c0_state;
    wire [31:0] dbg_c0_snd_nxt, dbg_c0_snd_una, dbg_c0_rcv_nxt, dbg_redge0;
    wire [15:0] dbg_c0_rcv_wnd, dbg_c0_snd_wnd, dbg_estab_cnt, dbg_ev_cnt;
    wire [15:0] dbg_winq0, dbg_wu_mark0;
    wire [16:0] dbg_pool;
    wire [31:0] s_ev_up, s_ev_down, s_ev_drop, s_cmd_close, s_cmd_abort;
    wire [31:0] s_wu, s_pool_exh, s_fc_upd, s_slot_reuse, s_fc_wait_max;
    wire [31:0] stat_orphan_v;
    wire        orphan_cam_clr;
    wire [3:0]  orphan_cam_slot;
    wire        o_quota_rel;
    wire [3:0]  o_quota_rel_slot;
    wire [31:0] stat_init_ovf_w, stat_init_mism_w;
    wire [3:0]  winq_rd_id;
    wire [3:0]  winq_rd_id_ev;

    wire fc_gnt = fc_upd_wr;             // 与 wrapper 同惯例 (组合)

    app_ctrl #(
        .WIN_CAP(16'hBFFE), .WIN_POOL(16'hC000), .WIN_Q_MAX(16'hC000),
        .WU_LEGACY(1'b0),
        .EXT_QUOTA(1'b1),
        .ORPHAN_EN(1'b0), .ORPHAN_LIM(8'hFF), .ORPHAN_TICK_BITS(1),
        .ORPHAN_ZW_EN(1'b0), .ORPHAN_ZW_LIM(8'd2), .ORPHAN_ZW_TICK_BITS(1),
        .HO_EN(1'b0), .HO_LIM(8'd2)
    ) u_dut (
        .clk(clk), .rst_n(rst_n),
        .ev_up(ev_up), .ev_down(ev_down), .ev_slot(ev_slot),
        .ev_peer_ip(ev_ip), .ev_peer_port(ev_port), .ev_peer_mac(ev_mac),
        .rc_id(rc_id),
        .rc_snd_nxt(m_nxt), .rc_snd_una(m_una), .rc_rcv_nxt(m_rcv_nxt),
        .rc_rcv_wnd(m_rcv_wnd), .rc_snd_wnd(m_snd_wnd), .rc_state(m_state),
        .rx_occ_bytes(17'd0), .fin_sent(fin_sent_v), .rst_sent(rst_sent_v),
        .retx_active(retx_active), .retx_id(retx_id),
        .una_adv(una_adv), .una_adv_id(una_adv_id),
        .ack_obs(ack_obs), .ack_obs_id(ack_obs_id),
        .scfg_busy(scfg_busy),
        .orphan_cam_clr(orphan_cam_clr), .orphan_cam_slot(orphan_cam_slot),
        .stat_orphan(stat_orphan_v),
        .o_ho_fire(ho_fire), .o_ho_slot(ho_slot),
        .o_ev_up(o_ev_up), .o_ev_down(o_ev_down), .o_ev_slot(o_ev_slot),
        .fin_req(fin_req), .rst_req(rst_req),
        .close_req(1'b0), .close_id(4'd0),
        .fc_upd_wr(fc_upd_wr), .fc_upd_id(fc_upd_id),
        .fc_upd_sel(fc_upd_sel), .fc_upd_val(fc_upd_val), .fc_gnt(fc_gnt),
        .wu_req(wu_req), .wu_id(wu_id), .wu_val(wu_val), .wu_gnt(1'b0),
        .reg_addr(8'd0), .reg_wr(1'b0), .reg_wdata(32'd0), .reg_rdata(reg_rdata),
        .app_tx_ready(app_tx_ready),
        .dbg_c0_state(dbg_c0_state), .dbg_c0_snd_nxt(dbg_c0_snd_nxt),
        .dbg_c0_snd_una(dbg_c0_snd_una), .dbg_c0_rcv_nxt(dbg_c0_rcv_nxt),
        .dbg_c0_rcv_wnd(dbg_c0_rcv_wnd), .dbg_c0_snd_wnd(dbg_c0_snd_wnd),
        .dbg_estab_cnt(dbg_estab_cnt), .dbg_ev_cnt(dbg_ev_cnt),
        .dbg_redge0(dbg_redge0), .dbg_winq0(dbg_winq0),
        .dbg_wu_mark0(dbg_wu_mark0), .dbg_pool(dbg_pool),
        .stat_ev_up(s_ev_up), .stat_ev_down(s_ev_down),
        .stat_ev_drop(s_ev_drop), .stat_cmd_close(s_cmd_close),
        .stat_cmd_abort(s_cmd_abort), .stat_wu(s_wu),
        .stat_pool_exhaust(s_pool_exh), .stat_fc_upd(s_fc_upd),
        .stat_slot_reuse(s_slot_reuse), .stat_fc_wait_max(s_fc_wait_max),
        .stat_init_ovf(stat_init_ovf_w), .stat_init_mismatch(stat_init_mism_w),
        .o_winq_rd_id(winq_rd_id), .i_winq_rd(16'hC000),
        .o_winq_rd_id_ev(winq_rd_id_ev), .i_winq_rd_ev(16'hC000),
        .o_quota_rel(o_quota_rel), .o_quota_rel_slot(o_quota_rel_slot),
        .i_ev_up_done(ev_done), .i_ev_up_done_slot(ev_done_slot)
    );

    // ---- TCB 写模型 (state 写 sel=5) ----
    always @(posedge clk) if (rst_n && fc_upd_wr && (fc_upd_sel == 3'd5))
        t_state[fc_upd_id] <= fc_upd_val[3:0];

    // ---- 监视器: init 写 rcv_wnd (sel=3) 的槽 ----
    always @(posedge clk) if (rst_n && fc_upd_wr && (fc_upd_sel == 3'd3)) begin
        if (fc_upd_id == 4'd2) n_fc3_2 = n_fc3_2 + 1;
        if (fc_upd_id == 4'd3) n_fc3_3 = n_fc3_3 + 1;
    end

    task chk;
        input cond;
        input [8*96-1:0] msg;
        begin
            if (!cond) begin
                errs = errs + 1;
                $display("CHECK FAIL: %0s", msg);
            end
        end
    endtask

    task do_reset;
        integer k;
        begin
            @(negedge clk);
            rst_n = 0;
            ev_up = 0; ev_down = 0; ev_slot = 0; ev_ip = 0; ev_port = 0; ev_mac = 0;
            retx_active = 0; retx_id = 0; una_adv = 0; una_adv_id = 0;
            ack_obs = 0; ack_obs_id = 0; scfg_busy = 0;
            fin_sent_v = 0; rst_sent_v = 0;
            ev_done = 0; ev_done_slot = 0;
            for (k = 0; k < 16; k = k + 1) begin
                t_state[k] = 0; t_nxt[k] = 0; t_una[k] = 0; t_rcv_nxt[k] = 0;
                t_rcv_wnd[k] = 0; t_snd_wnd[k] = 0;
            end
            n_fc3_2 = 0; n_fc3_3 = 0;
            repeat (8) @(negedge clk);
            rst_n = 1;
            repeat (8) @(negedge clk);
        end
    endtask

    task set_slot_estab;
        input [3:0] s;
        begin
            @(negedge clk);
            t_state[s]   = 4'd1;                 // ST_ESTAB
            t_snd_wnd[s] = 16'hFFFF;
            t_una[s]     = 32'h0001_0000 + {28'd0, s} * 32'h1000;
            t_nxt[s]     = t_una[s];
            t_rcv_nxt[s] = 32'h2000_0000 + {28'd0, s} * 32'h1000;
            t_rcv_wnd[s] = 16'h2000;
        end
    endtask

    task pulse_ev_up;
        input [3:0] s;
        begin
            @(negedge clk); ev_up = 1; ev_slot = s;
            @(negedge clk); ev_up = 0;
        end
    endtask

    task pulse_done;
        input [3:0] s;
        begin
            @(negedge clk); ev_done = 1; ev_done_slot = s;
            @(negedge clk); ev_done = 0;
        end
    endtask

    task wait_cycles;
        input integer n;
        integer c;
        begin
            for (c = 0; c < n; c = c + 1) @(posedge clk);
        end
    endtask

    initial begin
        errs = 0;
        do_reset();

        // ===== A: 正常 done 路径 =====
        set_slot_estab(4'd2);
        pulse_ev_up(4'd2);
        wait_cycles(10);
        pulse_done(4'd2);
        wait_cycles(40);
        chk(u_dut.init_valid == 1'b0, "A: matching done pops the init queue");
        chk(n_fc3_2 >= 1, "A: init wrote rcv_wnd (sel=3) for slot 2");
        $display("A: init_valid=%0d n_fc3_2=%0d", u_dut.init_valid, n_fc3_2);

        // ===== B: done 丢失 -> 解耦 + 超时 =====
        set_slot_estab(4'd3);
        pulse_ev_up(4'd3);
        wait_cycles(600);                    // > 一轮 256 拍, << INIT_TO(4095)
        chk(u_dut.init_valid == 1'b1, "B: no done => init still waiting");
        // ★ 差分判据: 旧行为 (!init_valid) 下扫描冻结 => c_state[3] 恒 0
        chk(u_dut.c_state[3] == 4'd1, "B: decoupled scan refreshed c_state[3] during init wait");
        wait_cycles(4200);                   // 越过 INIT_TO
`ifdef P11_INIT_LIVE
        chk(u_dut.init_valid == 1'b0, "B: timeout forced the init pop");
`endif
        chk(n_fc3_3 >= 1, "B: forced init wrote rcv_wnd (sel=3) for slot 3");
        chk(stat_init_ovf_w == 32'd0, "B: no init queue overflow");
        $display("B: init_valid=%0d c_state3=%0d n_fc3_3=%0d ovf=%0d",
                 u_dut.init_valid, u_dut.c_state[3], n_fc3_3, stat_init_ovf_w);

        if (errs == 0) $display("TB_RESULT PASS");
        else           $display("TB_RESULT FAIL (errs=%0d)", errs);
        $finish;
    end

    initial begin
        #5000000;
        $display("TB_RESULT FAIL (global timeout)");
        $finish;
    end
endmodule
