#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""A/B runner for tcp_rx TCB drain order: ORIG (snd_una -> snd_wnd) vs ORDER-FIX (snd_wnd -> snd_una).

Patches only a TEMP copy of tcp_rx; repo RTL untouched. Strict assertions:
ORIG must show false_open>0 (incl. bp=0 zero-contention tear), ORDER-FIX must have
false_open==0 on ALL profiles, and BOTH must converge to identical final TCB values
(snd_una=0x200005B4, snd_wnd=0) with each ACK accepted (stat_pass +1 per trial).
"""
import json
import os
import re
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from run_xsim_ab import check_no_eda, run_bat  # noqa: E402

ROOT = os.path.abspath(os.path.join(HERE, "..", "..", "..", ".."))
RAW = os.path.join(HERE, "raw", "xsim_win_tear")
WORK = r"C:\Users\zhxue\AppData\Local\Temp\kimi_win_tear_step1"
XV_DIR = r"C:\AMDDesignTools\2025.2\Vivado\bin"
os.makedirs(RAW, exist_ok=True)
os.makedirs(WORK, exist_ok=True)


def replace_once(t, old, new):
    n = t.count(old)
    if n != 1:
        raise RuntimeError("anchor count=%d expected 1: %r" % (n, old[:90]))
    return t.replace(old, new, 1)


def make_order_fix(orig):
    t = orig
    t = replace_once(t,
                     "assign upd_wr  = ((drn == 2'd1) && pend_rcv) || ((drn == 2'd2) && pend_una) ||\n                     ((drn == 2'd3) && pend_wnd);",
                     "assign upd_wr  = ((drn == 2'd1) && pend_rcv) || ((drn == 2'd2) && pend_wnd) ||\n                     ((drn == 2'd3) && pend_una);")
    t = replace_once(t,
                     "assign upd_sel = (drn == 2'd1) ? 3'd0 : (drn == 2'd2) ? 3'd2 : 3'd4;",
                     "assign upd_sel = (drn == 2'd1) ? 3'd0 : (drn == 2'd2) ? 3'd4 : 3'd2;")
    t = replace_once(t,
                     "assign upd_val = (drn == 2'd1) ? pend_rcv_val :\n                     (drn == 2'd2) ? pend_una_val : {16'b0, pend_wnd_val};",
                     "assign upd_val = (drn == 2'd1) ? pend_rcv_val :\n                     (drn == 2'd2) ? {16'b0, pend_wnd_val} : pend_una_val;")
    t = replace_once(t,
                     "2'd2: if (!pend_una || upd_gnt) begin\n                              if (upd_gnt) pend_una <= 1'b0;\n                              drn <= 2'd3;\n                          end\n                    2'd3: if (!pend_wnd || upd_gnt) begin\n                              if (upd_gnt) pend_wnd <= 1'b0;\n                              drn <= 2'd0;\n                          end",
                     "2'd2: if (!pend_wnd || upd_gnt) begin\n                              if (upd_gnt) pend_wnd <= 1'b0;\n                              drn <= 2'd3;\n                          end\n                    2'd3: if (!pend_una || upd_gnt) begin\n                              if (upd_gnt) pend_una <= 1'b0;\n                              drn <= 2'd0;\n                          end")
    return t


def run_one(variant, dut):
    wdir = os.path.join(WORK, variant)
    if os.path.isdir(wdir):
        shutil.rmtree(wdir, ignore_errors=True)
    os.makedirs(wdir, exist_ok=True)
    files = [os.path.join(HERE, "tb_win_tear.v"), dut,
             os.path.join(ROOT, "rtl", "tcb.v"), os.path.join(ROOT, "rtl", "tcp_cam.v")]
    ol = ["-d TCP_TX_OVL"] + ['"%s"' % os.path.abspath(p).replace("\\", "/") for p in files]
    with open(os.path.join(wdir, "opts.f"), "w", encoding="ascii") as f:
        f.write("\n".join(ol) + "\n")

    rc_xv = run_bat(wdir, "xv", '"%s" -work xil_defaultlib -f opts.f -log xv.log' % os.path.join(XV_DIR, "xvlog.bat"), 120)
    if rc_xv != 0:
        return {"status": "INVALID_XVLOG", "rc_xv": rc_xv}
    rc_xe = run_bat(wdir, "xe", '"%s" -debug typical xil_defaultlib.tb_win_tear -s sim -log xe.log' % os.path.join(XV_DIR, "xelab.bat"), 120)
    if rc_xe != 0:
        return {"status": "INVALID_XELAB", "rc_xe": rc_xe}
    run_bat(wdir, "xs", '"%s" sim -runall -log xs.log' % os.path.join(XV_DIR, "xsim.bat"), 120)
    xs = os.path.join(wdir, "xs.log")
    txt = open(xs, encoding="utf-8", errors="replace").read() if os.path.isfile(xs) else ""
    with open(os.path.join(RAW, variant + ".xs.log"), "w", encoding="utf-8", newline="") as f:
        f.write(txt)
    trials = {}
    for l in txt.splitlines():
        m = re.match(r"WT_TRIAL bp=(\d+) false_open=(\d+) first_off=(-?\d+) final_una=([0-9a-f]+) final_wnd=([0-9a-f]+) stat_pass=(\d+) drop_ipcsum=(\d+)", l)
        if m:
            bp = int(m.group(1))
            trials[bp] = {"false_open": int(m.group(2)), "first_off": int(m.group(3)),
                          "final_una": m.group(4), "final_wnd": m.group(5),
                          "pass": int(m.group(6)), "ipcsum": int(m.group(7))}
    return {"status": "OK" if ("WT_TB_DONE" in txt and len(trials) == 8) else "INVALID",
            "trials": trials,
            "false_samples": [l for l in txt.splitlines() if l.startswith("WT_FALSE_SAMPLE")]}


def main():
    check_no_eda()
    p = subprocess.run(["git", "show", "HEAD:rtl/tcp_rx.v"], cwd=ROOT, stdout=subprocess.PIPE, check=True)
    orig_b = p.stdout
    orig_s = orig_b.decode("utf-8")
    wt_b = open(os.path.join(ROOT, "rtl", "tcp_rx.v"), "rb").read()
    fix_s = make_order_fix(orig_s)

    rtl_d = os.path.join(WORK, "rtl")
    os.makedirs(rtl_d, exist_ok=True)
    orig_p = os.path.join(rtl_d, "tcp_rx_ORIG.v")
    fix_p = os.path.join(rtl_d, "tcp_rx_ORDERFIX.v")
    open(orig_p, "wb").write(orig_b)
    open(fix_p, "wb").write(fix_s.encode("utf-8"))

    ro = run_one("ORIG", orig_p)
    check_no_eda()
    rf = run_one("ORDER_FIX", fix_p)

    def stim_and_state_ok(r):
        if r["status"] != "OK":
            return False
        prev_pass = 0
        for bp in range(8):
            t = r["trials"][bp]
            if t["ipcsum"] != 0 or (bp > 0 and t["pass"] - prev_pass != 1) or (bp == 0 and t["pass"] != 1):
                return False
            if int(t["final_una"], 16) != 0x200005B4 or int(t["final_wnd"], 16) != 0:
                return False
            prev_pass = t["pass"]
        return True

    checks = {
        "orig_stim_accepted_and_final_converged": stim_and_state_ok(ro),
        "orderfix_stim_accepted_and_final_converged": stim_and_state_ok(rf),
        "orig_has_false_window_open_incl_zero_contention":
            ro.get("status") == "OK" and ro["trials"][0]["false_open"] > 0 and sum(t["false_open"] for t in ro["trials"].values()) > 0,
        "orderfix_zero_false_open_all_profiles":
            rf.get("status") == "OK" and all(t["false_open"] == 0 for t in rf["trials"].values()),
        "both_variants_identical_final_tcb":
            ro.get("status") == "OK" and rf.get("status") == "OK" and
            all(int(ro["trials"][bp]["final_una"], 16) == int(rf["trials"][bp]["final_una"], 16) and
                int(ro["trials"][bp]["final_wnd"], 16) == int(rf["trials"][bp]["final_wnd"], 16) for bp in range(8)),
    }
    out = {"wt_tcp_rx_matches_HEAD_lf_normalized": (wt_b.replace(b"\r\n", b"\n") == orig_b), "checks": checks,
           "ALL_EXPECTATIONS_MET": all(checks.values()),
           "orig_trials": ro.get("trials"), "orderfix_trials": rf.get("trials"),
           "orig_false_samples": ro.get("false_samples", [])[:10],
           "orderfix_false_samples": rf.get("false_samples", [])[:10]}
    with open(os.path.join(RAW, "verdict.json"), "w", encoding="utf-8") as f:
        json.dump(out, f, indent=2, ensure_ascii=False)
    print(json.dumps(out, indent=2, ensure_ascii=False), flush=True)
    return 0 if out["ALL_EXPECTATIONS_MET"] else 1


if __name__ == "__main__":
    sys.exit(main())
