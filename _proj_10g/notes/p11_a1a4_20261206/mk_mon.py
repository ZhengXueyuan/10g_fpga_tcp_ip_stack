src = open('tb/tb_tcp_tx_ovl.v','r',encoding='utf-8',errors='strict').read()
assert src.count('\nendmodule') == 1
mon = r'''
    // ===================== A13 zero-board monitor (monitor-only) =====================
    // Purpose: measure "start_data while the connection's own window is closed"
    // and whether win_open at that cycle was sampled from a different conn's rb_id
    // (1-cycle skew: win_open(T) = f(win_id(T-1)=rb_id(T-1))).
    integer mon_total [0:15];
    integer mon_closed [0:15];
    integer mon_stale [0:15];
    integer mon_closed_stale [0:15];
    integer mon_wc_closed1;
    integer mon_nprint;
    reg [31:0] mon_maxd [0:15];
    reg [3:0]  mon_rb_d;
    integer    mon_i;
    reg [31:0] mon_diff_c;
    reg [15:0] mon_cap_c;
    reg        mon_closed_c;
    initial begin
        for (mon_i = 0; mon_i < 16; mon_i = mon_i + 1) begin
            mon_total[mon_i] = 0; mon_closed[mon_i] = 0;
            mon_stale[mon_i] = 0; mon_closed_stale[mon_i] = 0;
            mon_maxd[mon_i] = 32'd0;
        end
        mon_rb_d = 4'd0; mon_wc_closed1 = 0; mon_nprint = 0;
    end
    always @(posedge clk) begin
        if (!rst_n) begin
            mon_rb_d <= 4'd0;
        end else begin
            mon_rb_d <= rb_id;
            for (mon_i = 0; mon_i < 16; mon_i = mon_i + 1) begin
                mon_diff_c = u_tcb.snd_nxt_r[mon_i] - u_tcb.snd_una_r[mon_i];
                if ((u_tcb.state_r[mon_i] == 4'd1) && (mon_diff_c < 32'h8000_0000) &&
                    (mon_diff_c > mon_maxd[mon_i]))
                    mon_maxd[mon_i] <= mon_diff_c;
            end
            if (u_dut.start_data) begin
                mon_diff_c = u_tcb.snd_nxt_r[u_dut.start_id] - u_tcb.snd_una_r[u_dut.start_id];
                mon_cap_c  = (u_tcb.snd_wnd_r[u_dut.start_id] < TB_WIN_CAP) ?
                             u_tcb.snd_wnd_r[u_dut.start_id] : TB_WIN_CAP;
                mon_closed_c = (mon_diff_c >= {16'b0, mon_cap_c});
                mon_total[u_dut.start_id] = mon_total[u_dut.start_id] + 1;
                if (mon_rb_d != u_dut.start_id) mon_stale[u_dut.start_id] = mon_stale[u_dut.start_id] + 1;
                if (mon_closed_c) begin
                    mon_closed[u_dut.start_id] = mon_closed[u_dut.start_id] + 1;
                    if (mon_rb_d != u_dut.start_id)
                        mon_closed_stale[u_dut.start_id] = mon_closed_stale[u_dut.start_id] + 1;
                    if (wc_st == 3'd2) mon_wc_closed1 = mon_wc_closed1 + 1;
                    if (mon_nprint < 40) begin
                        mon_nprint = mon_nprint + 1;
                        $display("MON_A13 CLOSED-START cyc=%0d id=%0d rb_d=%0d diff=%0d cap=%0d win_open=%0d wc_st=%0d",
                                 cyc, u_dut.start_id, mon_rb_d, mon_diff_c, mon_cap_c, win_open, wc_st);
                    end
                end
            end
            if (cyc % 20000 == 0) begin
                $display("MON_A13 cyc=%0d wc_st=%0d tot=[%0d,%0d,%0d,%0d] closed=[%0d,%0d,%0d,%0d] stale=[%0d,%0d,%0d,%0d] clsstale=[%0d,%0d,%0d,%0d] maxd=[%0d,%0d,%0d,%0d] wc_closed1=%0d",
                    cyc, wc_st,
                    mon_total[0], mon_total[1], mon_total[2], mon_total[3],
                    mon_closed[0], mon_closed[1], mon_closed[2], mon_closed[3],
                    mon_stale[0], mon_stale[1], mon_stale[2], mon_stale[3],
                    mon_closed_stale[0], mon_closed_stale[1], mon_closed_stale[2], mon_closed_stale[3],
                    mon_maxd[0], mon_maxd[1], mon_maxd[2], mon_maxd[3], mon_wc_closed1);
            end
        end
    end
endmodule
'''
out = src[:src.rfind('\nendmodule')] + mon
open('sim/a13_xconn_mon/tb_tcp_tx_ovl_mon.v','w',encoding='utf-8',newline='\n').write(out)
bat = r'''@echo off
setlocal
REM run_a13_mon.bat -- A13 zero-board monitor run: tb_tcp_tx_ovl_mon (monitor-only copy)
set "HERE=%~dp0"
if "%HERE:~-1%"=="\\" set "HERE=%HERE:~0,-1%"
set "ROOT=%HERE%\..\.."
for %%I in ("%ROOT%") do set "ROOT=%%~fI"
set "XV=C:\AMDDesignTools\2025.2\Vivado\bin"
cd /d "%HERE%"
if not exist "run" mkdir "run"
cd run
if exist xsim.dir rmdir /s /q xsim.dir
if exist xs.log del /q xs.log
call "%XV%\xvlog.bat" -work xil_defaultlib -d TCP_TX_OVL "..\tb_tcp_tx_ovl_mon.v" "..\..\..\rtl\tcp_tx_frame.v" "..\..\..\rtl\tcb.v" "..\..\..\rtl\fifo_sync.v" "..\..\..\rtl\checksum16.v" "..\..\..\rtl\retx_ram.v" > xv_out.log 2>&1 || (type xv_out.log & exit /b 1)
call "%XV%\xelab.bat" -debug typical xil_defaultlib.tb_tcp_tx_ovl -s txmon -log xe.log > xe_out.log 2>&1 || (type xe_out.log & exit /b 1)
call "%XV%\xsim.bat" txmon -runall -log xs.log > xs_out.log 2>&1
findstr /C:"MON_A13" xs.log
findstr /C:"TB_TCP_TX_OVL" xs.log
exit /b 0
'''
open('sim/a13_xconn_mon/run_a13_mon.bat','w',encoding='ascii',newline='\r\n').write(bat)
print("written", len(out), len(bat))
