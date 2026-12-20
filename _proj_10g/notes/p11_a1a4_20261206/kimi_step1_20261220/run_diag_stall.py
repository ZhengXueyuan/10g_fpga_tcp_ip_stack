#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Single-factor ablation + frame/AXIS diagnostic for FIX brto_clean_burst near-stall.

Reads tb_a13_param.v as text and injects a passive monitor block into a TEMP copy
(repo files never modified). Runs BASE (pre-fix git blob) and FIX (HEAD git blob)
sequentially with EDA process check before every run. Output saved to raw/xsim_diag/.
"""
import json
import os
import re
import shutil
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from run_xsim_ab import check_no_eda, run_bat, git_blob, extract_metrics  # noqa: E402

ROOT = os.path.abspath(os.path.join(HERE, "..", "..", "..", ".."))
RAW = os.path.join(HERE, "raw", "xsim_diag")
WORK = r"C:\Users\zhxue\AppData\Local\Temp\kimi_a13_diag_step1"
XV_DIR = r"C:\AMDDesignTools\2025.2\Vivado\bin"
os.makedirs(RAW, exist_ok=True)
os.makedirs(WORK, exist_ok=True)

MON_BLOCK = r"""
    // ---- DIAG PASSIVE MONITOR (injected into temp copy only) ----
    integer dm_bytes, dm_frames;
    integer dm_len_mm, dm_xseq_mm, dm_rej_dport, dm_rej_plen0, dm_rej_seqold, dm_rej_ooo_hole, dm_rej_rcap, dm_peer_ok;
    integer dm_m_stab_viol, dm_s_stab_viol;
    reg dm_prev_stall, dm_prev_sstall;
    reg [63:0] dm_prev_md, dm_prev_sd;
    reg [7:0] dm_prev_mk, dm_prev_sk;
    reg dm_prev_ml, dm_prev_sl;
    reg [31:0] dm_f_sport_hi;
    integer di_b, dm_pop, dm_m_c, dm_plen, dm_exp_bytes, dm_dtop;
    initial begin
        dm_bytes = 0; dm_frames = 0; dm_len_mm = 0; dm_xseq_mm = 0;
        dm_rej_dport = 0; dm_rej_plen0 = 0; dm_rej_seqold = 0; dm_rej_ooo_hole = 0; dm_rej_rcap = 0; dm_peer_ok = 0;
        dm_m_stab_viol = 0; dm_s_stab_viol = 0;
        dm_prev_stall = 0; dm_prev_sstall = 0;
        dm_prev_md = 0; dm_prev_mk = 0; dm_prev_ml = 0; dm_prev_sd = 0; dm_prev_sk = 0; dm_prev_sl = 0;
        dm_f_sport_hi = 0;
    end
    always @(posedge clk) begin
        if (!rst_n) begin
            dm_prev_stall <= 1'b0; dm_prev_sstall <= 1'b0;
        end else begin
            if (dm_prev_stall) begin
                if (!(m_tvalid && m_tdata == dm_prev_md && m_tkeep == dm_prev_mk && m_tlast == dm_prev_ml)) begin
                    dm_m_stab_viol = dm_m_stab_viol + 1;
                    if (dm_m_stab_viol <= 5)
                        $display("DIAG M_STAB_VIOL cyc=%0d prev_v=1 cur_v=%b", cyc, m_tvalid);
                end
            end
            if (dm_prev_sstall) begin
                if (!(s_tvalid && s_tdata == dm_prev_sd && s_tkeep == dm_prev_sk && s_tlast == dm_prev_sl)) begin
                    dm_s_stab_viol = dm_s_stab_viol + 1;
                    if (dm_s_stab_viol <= 5)
                        $display("DIAG S_STAB_VIOL cyc=%0d", cyc);
                end
            end
            dm_prev_stall <= m_tvalid && !m_tready;
            dm_prev_md <= m_tdata; dm_prev_mk <= m_tkeep; dm_prev_ml <= m_tlast;
            dm_prev_sstall <= s_tvalid && !s_tready;
            dm_prev_sd <= s_tdata; dm_prev_sk <= s_tkeep; dm_prev_sl <= s_tlast;

            if (m_tvalid && m_tready) begin
                dm_pop = 0;
                for (di_b = 0; di_b < 8; di_b = di_b + 1)
                    if (m_tkeep[7 - di_b]) begin
                        dm_pop = dm_pop + 1;
                        if (pidx == 13'd34) dm_f_sport_hi <= m_tdata[(7 - di_b)*8 +: 8];
                    end
                dm_bytes = dm_bytes + dm_pop;
                if (m_tlast) begin
                    dm_frames = dm_frames + 1;
                    dm_m_c = f_dport - 40000;
                    dm_plen = f_iplen - 40;
                    dm_exp_bytes = f_iplen + 14;
                    if (dm_bytes != dm_exp_bytes) begin
                        dm_len_mm = dm_len_mm + 1;
                        if (dm_len_mm <= 8)
                            $display("DIAG LEN_MM cyc=%0d dport=%0d iplen=%0d plen=%0d actual_bytes=%0d exp_bytes=%0d seq=%08x",
                                     cyc, f_dport, f_iplen, dm_plen, dm_bytes, dm_exp_bytes, f_seq);
                    end
                    if ((dm_m_c >= 0) && (dm_m_c < NCONN)) begin
                        dm_dtop = f_seq[31:28];
                        if (dm_dtop != (dm_m_c + 1)) begin
                            dm_xseq_mm = dm_xseq_mm + 1;
                            if (dm_xseq_mm <= 8)
                                $display("DIAG XSEQ_MM cyc=%0d m_c=%0d f_dport=%0d seq=%08x seq_top=%0d plen=%0d",
                                         cyc, dm_m_c, f_dport, f_seq, dm_dtop, dm_plen);
                        end
                    end
                    if (dm_m_c < 0 || dm_m_c >= NCONN) dm_rej_dport = dm_rej_dport + 1;
                    else if (dm_plen <= 0) dm_rej_plen0 = dm_rej_plen0 + 1;
                    else if (f_seq == prcv[dm_m_c]) begin
                        if (pbuf[dm_m_c] + dm_plen <= RCVBUF) dm_peer_ok = dm_peer_ok + 1;
                        else dm_rej_rcap = dm_rej_rcap + 1;
                    end else if (f_seq > prcv[dm_m_c]) dm_rej_ooo_hole = dm_rej_ooo_hole + 1;
                    else dm_rej_seqold = dm_rej_seqold + 1;
                    dm_bytes = 0;
                end
            end
            if (cyc == CY_MAX) begin
                $display("DIAG_FRAMES frames=%0d dm_bytes_last=%0d len_mm=%0d xseq_mm=%0d peer_ok=%0d rej_dport=%0d rej_plen0=%0d rej_oldseq=%0d rej_hole=%0d rej_rcap=%0d m_stab_viol=%0d s_stab_viol=%0d",
                         dm_frames, dm_bytes, dm_len_mm, dm_xseq_mm, dm_peer_ok, dm_rej_dport, dm_rej_plen0, dm_rej_seqold, dm_rej_ooo_hole, dm_rej_rcap, dm_m_stab_viol, dm_s_stab_viol);
                for (mi = 0; mi < NCONN; mi = mi + 1) begin
                    $display("DIAG_CONN c=%0d una=%08x nxt=%08x prcv=%08x infl=%0d snd_wnd=%0d pbuf=%0d pa_winq=%0d pa_dirty=%b dly=%0d drain=%0d starts=%0d",
                             mi, u_tcb.snd_una_r[mi], u_tcb.snd_nxt_r[mi], prcv[mi],
                             (u_tcb.snd_nxt_r[mi] - u_tcb.snd_una_r[mi]), u_tcb.snd_wnd_r[mi],
                             pbuf[mi], pa_winq[mi], pa_dirty[mi], dly_cnt[mi], drain_cnt[mi], mon_starts[mi]);
                end
                $display("DIAG_DUT rx_state=%0d recv_first=%b bank_rdy=%b ack_pend=%b fifo_full=%b retx_active=%b rb_id=%0d stat_frames=%0d stat_retx=%0d",
                         u_dut.rx_state, u_dut.recv_first, u_dut.bank_rdy, u_dut.ack_pend_r, u_dut.fifo_full,
                         o_retx_active, rb_id, stat_frames, stat_retx);
            end
        end
    end
"""


def make_diag_tb():
    src = open(os.path.join(HERE, "tb_a13_param.v"), encoding="utf-8").read()
    idx = src.rstrip().rfind("endmodule")
    assert idx > 0
    out = src[:idx] + MON_BLOCK + "\nendmodule\n"
    p = os.path.join(WORK, "tb_a13_diag_gen.v")
    with open(p, "w", encoding="utf-8") as f:
        f.write(out)
    return p


def make_cfgs():
    base = {"A13_RTO_LIM": 12207, "A13_CY_MAX": 4200000, "A13_RCVBUF": 2920,
            "A13_INIT_EXC": 0, "A13_MIN_PROG": 0, "A13_SETTLE_CYC": 20000}
    specs = [
        ("diag_rr_base",    dict(base, A13_PERSIST_EN=0, A13_SRC_MODE=0, A13_TREADY_MODE=0, A13_ACK_JIT=0, A13_DRAIN_JIT=0)),
        ("diag_rr_tready",  dict(base, A13_PERSIST_EN=0, A13_SRC_MODE=0, A13_TREADY_MODE=1, A13_ACK_JIT=0, A13_DRAIN_JIT=0)),
        ("diag_rr_jit",     dict(base, A13_PERSIST_EN=0, A13_SRC_MODE=0, A13_TREADY_MODE=0, A13_ACK_JIT=1500, A13_DRAIN_JIT=2000)),
        ("diag_src1_only",  dict(base, A13_PERSIST_EN=0, A13_SRC_MODE=1, A13_GAP_MAX=64, A13_TREADY_MODE=0, A13_ACK_JIT=0, A13_DRAIN_JIT=0)),
        ("diag_all_p0",     dict(base, A13_PERSIST_EN=0, A13_SRC_MODE=1, A13_GAP_MAX=64, A13_TREADY_MODE=1, A13_ACK_JIT=1500, A13_DRAIN_JIT=2000, A13_SEED=4242)),
        ("diag_all_p1",     dict(base, A13_PERSIST_EN=1, A13_SRC_MODE=1, A13_GAP_MAX=64, A13_TREADY_MODE=1, A13_ACK_JIT=1500, A13_DRAIN_JIT=2000, A13_SEED=4242)),
    ]
    # fast-RTO reference for all_tready arm to compare with brto tier
    specs.append(("diag_all_fastRTO_p0", dict(specs[-2][1], A13_RTO_LIM=16, A13_CY_MAX=1200000)))
    return specs


def main():
    check_no_eda()
    rtl_dir = os.path.join(WORK, "rtl_blobs")
    os.makedirs(rtl_dir, exist_ok=True)
    base_dut = os.path.join(rtl_dir, "tcp_tx_frame_BASE.v")
    fix_dut = os.path.join(rtl_dir, "tcp_tx_frame_FIX.v")
    git_blob("3874e521~1:rtl/tcp_tx_frame.v", base_dut)
    git_blob("HEAD:rtl/tcp_tx_frame.v", fix_dut)
    tb_gen = make_diag_tb()
    shared = [os.path.join(ROOT, "rtl", f) for f in ("tcb.v", "fifo_sync.v", "checksum16.v", "retx_ram.v")]

    results = []
    for name, defs in make_cfgs():
        for variant, dut in (("BASE", base_dut), ("FIX", fix_dut)):
            check_no_eda()
            tag = "%s__%s" % (variant, name)
            wdir = os.path.join(WORK, tag)
            if os.path.isdir(wdir):
                shutil.rmtree(wdir, ignore_errors=True)
            os.makedirs(wdir, exist_ok=True)
            ol = ["-d TCP_TX_OVL"] + ["-d %s=%s" % (k, v) for k, v in sorted(defs.items())] + \
                 ['"%s"' % os.path.abspath(p).replace("\\", "/") for p in [tb_gen, dut] + shared]
            with open(os.path.join(wdir, "opts.f"), "w", encoding="ascii") as f:
                f.write("\n".join(ol) + "\n")
            t0 = time.time()
            rec = {"tag": tag, "name": name, "variant": variant}
            rc_xv = run_bat(wdir, "xv", '"%s" -work xil_defaultlib -f opts.f -log xv.log' % os.path.join(XV_DIR, "xvlog.bat"), 120)
            rec["rc_xv"] = rc_xv
            if rc_xv != 0:
                rec["status"] = "INVALID_XVLOG"
                results.append(rec)
                print("INVALID_XVLOG", tag, flush=True)
                continue
            rc_xe = run_bat(wdir, "xe", '"%s" -debug typical xil_defaultlib.tb_a13_param -s sim -log xe.log' % os.path.join(XV_DIR, "xelab.bat"), 120)
            if rc_xe != 0:
                rec["status"] = "INVALID_XELAB"
                results.append(rec)
                print("INVALID_XELAB", tag, flush=True)
                continue
            rc_xs = run_bat(wdir, "xs", '"%s" sim -runall -log xs.log' % os.path.join(XV_DIR, "xsim.bat"), 300)
            xs_path = os.path.join(wdir, "xs.log")
            if not os.path.isfile(xs_path):
                rec["status"] = "INVALID_XSIM"
                results.append(rec)
                continue
            txt = open(xs_path, encoding="utf-8", errors="replace").read()
            with open(os.path.join(RAW, tag + ".xs.log"), "w", encoding="utf-8", newline="") as f:
                f.write(txt)
            rec.update(extract_metrics(txt))
            for l in txt.splitlines():
                if l.startswith("DIAG_FRAMES "):
                    rec["diag_frames_line"] = l
                    rec["diag_frames_kv"] = dict(re.findall(r"([A-Za-z_]\w*)=([^\s]+)", l))
                elif l.startswith("DIAG_DUT "):
                    rec["diag_dut"] = l
            rec["conn_lines"] = [l for l in txt.splitlines() if l.startswith("A13_PARAM CONN ")]
            rec["diag_conn_lines"] = [l for l in txt.splitlines() if l.startswith("DIAG_CONN ")]
            rec["hole_print_lines"] = [l for l in txt.splitlines() if l.startswith("A13_PARAM HOLE ")][:8]
            rec["wall_s"] = round(time.time() - t0, 2)
            rec["status"] = "DONE"
            results.append(rec)
            print("%s wall=%.1fs frames=%s %s min_prog=%s max_hole_late=%s max_ones7=%s" % (
                tag, rec["wall_s"], rec.get("stat_frames"), rec.get("diag_frames_line", "")[:110],
                rec.get("min_prog"), rec.get("max_hole_late"), rec.get("max_ones7")), flush=True)
            with open(os.path.join(RAW, "results.json"), "w", encoding="utf-8") as f:
                json.dump(results, f, indent=2, ensure_ascii=False)
    print("DIAG_STALL_DONE count=%d" % len(results), flush=True)


if __name__ == "__main__":
    main()
