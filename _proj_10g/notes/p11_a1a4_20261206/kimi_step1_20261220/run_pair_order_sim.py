#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""4-quadrant decomposition (corrected, anchor-verified):
quadrants = (BASE|FIX tx) x (O0 original peer order una->wnd | W1 peer order wnd->una).
Macro rule: A13_WND_FIRST is ONLY DEFINED for W1 (O0 leaves it undefined -> `ifdef false).
Module name kept tb_a13_param so O0 preprocessed source matches archived TB; hard pre/post
anchor assertions verify every overlapping BASE_O0/FIX_O0 metric tuple equals raw/xsim.
"""
import json
import os
import shutil
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from run_xsim_ab import check_no_eda, run_bat, git_blob, extract_metrics  # noqa: E402

ROOT = os.path.abspath(os.path.join(HERE, "..", "..", "..", ".."))
RAW = os.path.join(HERE, "raw", "xsim_pairorder")
ARCH = os.path.join(HERE, "raw", "xsim")
WORK = r"C:\Users\zhxue\AppData\Local\Temp\kimi_pairorder_step1_v2"
XV_DIR = r"C:\AMDDesignTools\2025.2\Vivado\bin"
os.makedirs(RAW, exist_ok=True)
os.makedirs(WORK, exist_ok=True)


def make_po_tb():
    src = open(os.path.join(HERE, "tb_a13_param.v"), encoding="utf-8").read()

    def r1(t, o, n):
        assert t.count(o) == 1, "anchor count !=1: %r (got %d)" % (o[:60], t.count(o))
        return t.replace(o, n, 1)

    t = src  # module name kept tb_a13_param
    t = r1(t, "tb_upd_sel <= 3'd2;",
           "`ifdef A13_WND_FIRST\n                        tb_upd_sel <= 3'd4;\n`else\n                        tb_upd_sel <= 3'd2;\n`endif")
    t = r1(t, "tb_upd_val <= pa_ackq[m_c];",
           "`ifdef A13_WND_FIRST\n                        tb_upd_val <= {16'b0, pa_winq[m_c]};\n`else\n                        tb_upd_val <= pa_ackq[m_c];\n`endif")
    t = r1(t,
           "                    tb_upd_sel <= 3'd4;\n                    tb_upd_val <= {16'b0, w_win};",
           "`ifdef A13_WND_FIRST\n                    tb_upd_sel <= 3'd2;\n                    tb_upd_val <= w_ack;\n`else\n                    tb_upd_sel <= 3'd4;\n                    tb_upd_val <= {16'b0, w_win};\n`endif")
    p = os.path.join(WORK, "tb_a13_po_gen.v")
    with open(p, "w", encoding="utf-8") as f:
        f.write(t)
    return p


def configs():
    rows = []

    def add(name, nconn=8, init_exc=0, rto=16, cy=1200000, persist=0, ps_base=None, ps_max=None,
            src_mode=0, gap_max=64, tready=0, ack_jit=0, drain_jit=0, seed=0x12345678):
        d = {
            "A13_RTO_LIM": rto, "A13_CY_MAX": cy, "A13_INIT_EXC": init_exc,
            "A13_PERSIST_EN": persist, "A13_SRC_MODE": src_mode, "A13_GAP_MAX": gap_max,
            "A13_TREADY_MODE": tready, "A13_ACK_JIT": ack_jit, "A13_DRAIN_JIT": drain_jit,
            "A13_SEED": seed, "A13_SETTLE_CYC": 20000, "A13_MIN_PROG": 23360,
        }
        if ps_base is not None:
            d["A13_PS_BASE"] = ps_base
        if ps_max is not None:
            d["A13_PS_MAX"] = ps_max
        rows.append({"name": name, "NCONN": nconn, "defs": d, "min_prog": 23360})

    brto = 12207
    bcy = 4200000
    add("brto_clean_rr_p0", rto=brto, cy=bcy, persist=0)
    add("brto_clean_rr_p1", rto=brto, cy=bcy, persist=1)
    add("brto_clean_burst_p0", rto=brto, cy=bcy, persist=0, src_mode=1, gap_max=64, tready=1,
        ack_jit=1500, drain_jit=2000, seed=4242)
    add("brto_clean_burst_p1", rto=brto, cy=bcy, persist=1, src_mode=1, gap_max=64, tready=1,
        ack_jit=1500, drain_jit=2000, seed=4242)
    add("brto_clean_burst_p1_ps64", rto=brto, cy=bcy, persist=1, ps_base=64, ps_max=1024,
        src_mode=1, gap_max=64, tready=1, ack_jit=1500, drain_jit=2000, seed=4242)
    add("clean8_rr_p0", persist=0)
    add("clean8_burst_p0_s101", src_mode=1, gap_max=64, tready=1, ack_jit=1500, drain_jit=2000, seed=101)
    add("clean8_burst_p1_s303", persist=1, ps_base=64, ps_max=1024, src_mode=1, gap_max=64, tready=1,
        ack_jit=1500, drain_jit=2000, seed=303)
    return rows


def run_one(quadrant, name, dut, wnd_first, cfg, tb_path, shared):
    tag = "%s__%s" % (quadrant, name)
    wdir = os.path.join(WORK, tag)
    if os.path.isdir(wdir):
        shutil.rmtree(wdir, ignore_errors=True)
    os.makedirs(wdir, exist_ok=True)
    defs = {"TCP_TX_OVL": None, "A13_NCONN": cfg["NCONN"]}
    defs.update(cfg["defs"])
    if wnd_first == 1:
        defs["A13_WND_FIRST"] = None   # ONLY defined in W1; O0 leaves undefined!
    ol = []
    for k, v in defs.items():
        ol.append("-d %s" % k if v is None else "-d %s=%s" % (k, v))
    ol += ['"%s"' % os.path.abspath(p).replace("\\", "/") for p in [tb_path, dut] + shared]
    with open(os.path.join(wdir, "opts.f"), "w", encoding="ascii") as f:
        f.write("\n".join(ol) + "\n")

    t0 = time.time()
    rec = {"quadrant": quadrant, "name": name, "tag": tag, "wnd_first": wnd_first}
    rc = run_bat(wdir, "xv", '"%s" -work xil_defaultlib -f opts.f -log xv.log' % os.path.join(XV_DIR, "xvlog.bat"), 120)
    if rc != 0:
        rec["status"] = "INVALID_XV"
        return rec
    rc = run_bat(wdir, "xe", '"%s" -debug typical xil_defaultlib.tb_a13_param -s sim -log xe.log' % os.path.join(XV_DIR, "xelab.bat"), 120)
    if rc != 0:
        rec["status"] = "INVALID_XE"
        return rec
    run_bat(wdir, "xs", '"%s" sim -runall -log xs.log' % os.path.join(XV_DIR, "xsim.bat"), 300)
    xs = os.path.join(wdir, "xs.log")
    txt = open(xs, encoding="utf-8", errors="replace").read() if os.path.isfile(xs) else ""
    with open(os.path.join(RAW, tag + ".xs.log"), "w", encoding="utf-8", newline="") as f:
        f.write(txt)
    rec.update(extract_metrics(txt))

    vrc = subprocess.run([sys.executable, os.path.join(HERE, "kimi_a13_verdict.py"), "xsim-param",
                          "--log", xs, "--min-prog", str(cfg["min_prog"])],
                         cwd=wdir, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                         universal_newlines=True, timeout=30)
    rec["verdict_rc"] = vrc.returncode
    rec["verdict_head"] = vrc.stdout.strip().splitlines()[0] if vrc.stdout.strip() else ""
    if rec.get("stat_frames") is None or not txt:
        rec["status"] = "INVALID"
    elif vrc.returncode == 0:
        rec["status"] = "PASS"
    elif vrc.returncode == 1:
        rec["status"] = "FAIL"
    else:
        rec["status"] = "INVALID"
    rec["wall_s"] = round(time.time() - t0, 2)
    return rec


def main():
    check_no_eda()
    rtl_d = os.path.join(WORK, "rtl_blobs")
    os.makedirs(rtl_d, exist_ok=True)
    base_dut = os.path.join(rtl_d, "tx_BASE.v")
    fix_dut = os.path.join(rtl_d, "tx_FIX.v")
    git_blob("3874e521~1:rtl/tcp_tx_frame.v", base_dut)
    git_blob("HEAD:rtl/tcp_tx_frame.v", fix_dut)
    tb = make_po_tb()
    shared = [os.path.join(ROOT, "rtl", f) for f in ("tcb.v", "fifo_sync.v", "checksum16.v", "retx_ram.v")]

    arch = json.load(open(os.path.join(ARCH, "results.json"), encoding="utf-8"))
    amap = {(r["variant"], r["name"]): r for r in arch["results"]}

    quads = [("BASE_O0", base_dut, 0), ("BASE_W1", base_dut, 1), ("FIX_O0", fix_dut, 0), ("FIX_W1", fix_dut, 1)]
    rows = configs()
    results = []
    logp = os.path.join(RAW, "run.log")
    with open(logp, "w", encoding="utf-8") as lf:
        lf.write("PAIR_ORDER_V2_BEGIN\n")

    for r in rows:
        for qname, dut, wf in quads:
            check_no_eda()
            rec = run_one(qname, r["name"], dut, wf, r, tb, shared)
            # Hard anchor equivalence check for O0 quadrants overlapping archived clean matrix
            if wf == 0 and (qname.startswith("BASE"),) == (qname.startswith("BASE"),):
                vkey = "BASE" if qname.startswith("BASE") else "FIX"
                ar = amap.get((vkey, r["name"]))
                if ar is not None:
                    t_now = (rec.get("stat_frames"), rec.get("max_hole_late"), rec.get("max_hole_all"), rec.get("min_prog"))
                    t_ref = (ar.get("stat_frames"), ar.get("max_hole_late"), ar.get("max_hole_all"), ar.get("min_prog"))
                    rec["anchor_match"] = (t_now == t_ref)
                    if t_now != t_ref:
                        rec["status"] = "ANCHOR_MISMATCH"
                        with open(os.path.join(RAW, "results.json"), "w", encoding="utf-8") as f:
                            json.dump({"abort_reason": "O0 anchor mismatch", "rec": rec, "ref": ar}, f, indent=2, ensure_ascii=False)
                        raise RuntimeError("O0 ANCHOR MISMATCH for %s: got %s expected %s -- aborting" % (r["name"], t_now, t_ref))

            results.append(rec)
            with open(os.path.join(RAW, "results.json"), "w", encoding="utf-8") as f:
                json.dump(results, f, indent=2, ensure_ascii=False)
            line = "%-9s %-24s status=%-5s frames=%-5s minprog=%-8s hole_late=%-5s hole_all=%-5s anchor=%s wall=%.1fs\n" % (
                qname, r["name"], rec.get("status"), rec.get("stat_frames"), rec.get("min_prog"),
                rec.get("max_hole_late"), rec.get("max_hole_all"), rec.get("anchor_match", "-"), rec.get("wall_s", -1))
            with open(logp, "a", encoding="utf-8") as lf:
                lf.write(line)
            print(line.strip(), flush=True)

    by = {(x["quadrant"], x["name"]): x for x in results}
    with open(os.path.join(RAW, "summary.tsv"), "w", encoding="utf-8") as f:
        cols = ["name"]
        for q, _, _ in quads:
            cols += ["%s_status" % q, "%s_frames" % q, "%s_minprog" % q, "%s_hole_late" % q, "%s_cs" % q]
        f.write("\t".join(cols) + "\n")
        for r in rows:
            vals = [r["name"]]
            for q, _, _ in quads:
                x = by.get((q, r["name"]), {})
                vals += [str(x.get("status")), str(x.get("stat_frames")), str(x.get("min_prog")),
                         str(x.get("max_hole_late")), str(x.get("closed_stale_sum"))]
            f.write("\t".join(vals) + "\n")
    with open(logp, "a", encoding="utf-8") as lf:
        lf.write("PAIR_ORDER_V2_ALL_DONE count=%d\n" % len(results))
    print("PAIR_ORDER_V2_ALL_DONE count=%d" % len(results), flush=True)


if __name__ == "__main__":
    main()
