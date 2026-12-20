#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""One-off read-only diagnostic probe: why does FIX_O0 brto_clean_burst_p0 stop at f=38?
Builds in a private TEMP dir only, never touches repo files, never runs parallel to Vivado.
"""
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import run_pair_order_sim as po  # noqa: E402
from run_xsim_ab import check_no_eda, run_bat, git_blob  # noqa: E402

WORK = r"C:\Users\zhxue\AppData\Local\Temp\kimi_fixo0_probe"
XV = r"C:\AMDDesignTools\2025.2\Vivado\bin"
RAW_OUT = os.path.join(HERE, "raw", "fixo0_end_probe")
os.makedirs(RAW_OUT, exist_ok=True)


def main():
    check_no_eda()
    os.makedirs(WORK, exist_ok=True)
    fix_dut = os.path.join(WORK, "tx_FIX.v")
    git_blob("HEAD:rtl/tcp_tx_frame.v", fix_dut)
    base_tb = po.make_po_tb()  # writes to po.WORK (fixed path, Vivado not running)
    txt = open(base_tb, encoding="utf-8").read()
    # Rename module so no collision confusion; adjust nothing else
    txt = txt.replace("module tb_a13_param", "module tb_fixo0_probe", 1)
    # Add monitors inside module
    anchor_decl = "    integer    drain_cnt [0:15];"
    assert txt.count(anchor_decl) == 1
    txt = txt.replace(anchor_decl, anchor_decl + """
    integer last_wstart_c [0:15];
    integer last_wdone_c [0:15];
    reg [31:0] last_wval [0:15];
    integer last_s4_start_c [0:15];
    reg [15:0] last_wval_latched [0:15];
    integer last_upd_c [0:15];
    integer last_sel4_c [0:15];
    reg [31:0] last_sel4_val [0:15];
    integer prev_c;
""", 1)
    for i in range(16):
        pass
    anchor_init = "            pbuf[mi] = 0; drain_cnt[mi] = 0; dly_cnt[mi] = 0;"
    assert txt.count(anchor_init) == 1
    txt = txt.replace(anchor_init, anchor_init + """
            last_wstart_c[mi] = -1; last_wdone_c[mi] = -1; last_wval[mi] = 0;
            last_s4_start_c[mi] = -1; last_wval_latched[mi] = 0; last_upd_c[mi] = -1;
            last_sel4_c[mi] = -1; last_sel4_val[mi] = 0;
""", 1)
    # Track TCB writes from TB writer
    anchor_tbwr = "            end else if (tb_upd_wr && tb_gnt) begin"
    assert txt.count(anchor_tbwr) == 1
    txt = txt.replace(anchor_tbwr, """            if (tcb_wr) begin
                last_upd_c[tcb_id] = cyc;
                if (tcb_sel == 3'd4) begin last_sel4_c[tcb_id] = cyc; last_sel4_val[tcb_id] = tcb_val; end
            end
""" + anchor_tbwr, 1)

    extra_end = """
            $display("END_SRC s_tid=%0d s_tvalid=%b s_tready=%b start_id=%0d rb_id=%0d ack_pend_r=%b svc=%b ring_eval=%b scan_now=%b rx_state=%0d recv_first=%b win_open=%b win_id_d=%0d wnd_open_ok=%b start_data=%b fifo_full=%b bank_rdy=%b tx_blk_sid=%b drain_r=%b ep_ok=%b st_ok=%b",
                s_tid, s_tvalid, s_tready, u_dut.start_id, rb_id, u_dut.ack_pend_r, u_dut.svc, u_dut.ring_eval, u_dut.scan_now,
                u_dut.rx_state, u_dut.recv_first, win_open, u_dut.win_id_d, u_dut.wnd_open_ok, u_dut.start_data,
                u_dut.fifo_full, u_dut.bank_rdy, u_dut.tx_blk_sid, u_dut.drain_r, u_dut.ep_ok, u_dut.st_ok);
            for (mi = 0; mi < NCONN; mi = mi + 1) begin
                $display("END_CONN c=%0d snd_wnd=%0d wscale=%0d state=%0d pbuf=%0d pa_winq=%0d pa_ack=%08x pa_dirty=%b dly=%0d drain=%0d last_sel4_c=%0d last_sel4_val=%08x last_tcb_wr_c=%0d infl=%0d",
                    mi, u_tcb.snd_wnd_r[mi], u_tcb.wscale_r[mi], u_tcb.state_r[mi], pbuf[mi], pa_winq[mi], pa_ackq[mi],
                    pa_dirty[mi], dly_cnt[mi], drain_cnt[mi], last_sel4_c[mi], last_sel4_val[mi], last_upd_c[mi],
                    u_tcb.snd_nxt_r[mi] - u_tcb.snd_una_r[mi]);
            end
"""
    anchor_done = '            $display("A13_PARAM DONE");'
    assert txt.count(anchor_done) == 1
    txt = txt.replace(anchor_done, extra_end + anchor_done, 1)

    tb_path = os.path.join(WORK, "tb_fixo0_probe.v")
    with open(tb_path, "w", encoding="utf-8", newline="\n") as f:
        f.write(txt)

    shared = [os.path.join(po.ROOT, "rtl", f) for f in ("tcb.v", "fifo_sync.v", "checksum16.v", "retx_ram.v")]
    cfg = None
    for r in po.configs():
        if r["name"] == "brto_clean_burst_p0":
            cfg = r
    assert cfg is not None
    wdir = os.path.join(WORK, "run")
    if os.path.isdir(wdir):
        import shutil
        shutil.rmtree(wdir, ignore_errors=True)
    os.makedirs(wdir)
    defs = {"TCP_TX_OVL": None, "A13_NCONN": cfg["NCONN"]}
    defs.update(cfg["defs"])
    ol = []
    for k, v in defs.items():
        ol.append("-d %s" % k if v is None else "-d %s=%s" % (k, v))
    ol += ['"%s"' % os.path.abspath(p).replace("\\", "/") for p in [tb_path, fix_dut] + shared]
    with open(os.path.join(wdir, "opts.f"), "w", encoding="ascii") as f:
        f.write("\n".join(ol) + "\n")
    rc1 = run_bat(wdir, "xv", '"%s" -work xil_defaultlib -f opts.f -log xv.log' % os.path.join(XV, "xvlog.bat"), 120)
    assert rc1 == 0, "xvlog failed rc=%s" % rc1
    rc2 = run_bat(wdir, "xe", '"%s" -debug typical xil_defaultlib.tb_fixo0_probe -s sim -log xe.log' % os.path.join(XV, "xelab.bat"), 120)
    assert rc2 == 0, "xelab failed rc=%s" % rc2
    run_bat(wdir, "xs", '"%s" sim -runall -log xs.log' % os.path.join(XV, "xsim.bat"), 300)
    xs = open(os.path.join(wdir, "xs.log"), encoding="utf-8", errors="replace").read()
    lines = [l for l in xs.splitlines() if ("END_" in l or "A13_PARAM SUMMARY" in l or "A13_PARAM CONN" in l or "VERDICT" in l)]
    with open(os.path.join(RAW_OUT, "probe_summary.txt"), "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")
    with open(os.path.join(RAW_OUT, "xs_full.log"), "w", encoding="utf-8", newline="\n") as f:
        f.write(xs)
    for l in lines:
        print(l)
    check_no_eda()


if __name__ == "__main__":
    main()
