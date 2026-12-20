#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Run official tb_tcp_rx stimulus/gates (ARM AO and ARM A) in TEMP dirs on ORIG vs W1 ORDER-FIX.

Uses official tools/gen_stim_tcp_rx.py and frozen SHA256 constants from
sim/p3sim_rfc/run_rfcseq_gate.bat (:68-72). Never writes into repo sim/ or rtl/.
"""
import hashlib
import json
import os
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from run_xsim_ab import check_no_eda  # noqa: E402

ROOT = os.path.abspath(os.path.join(HERE, "..", "..", "..", ".."))
WORK = r"C:\Users\zhxue\AppData\Local\Temp\kimi_w1_regress"
RAW = os.path.join(HERE, "raw", "w1_regress")
XV = r"C:\AMDDesignTools\2025.2\Vivado\bin"
PY = r"C:\Users\zhxue\anaconda3\python.exe"
GEN = os.path.join(ROOT, "tools", "gen_stim_tcp_rx.py")
TB = os.path.join(ROOT, "tb", "tb_tcp_rx.v")

RSP_DEF_SHA = "7c95315f2f0761ca02a4a8c1c6845d030a5487434936ff9b23e14e33c36a7f80"
RSP_STALL_SHA = "7c95315f2f0761ca02a4a8c1c6845d030a5487434936ff9b23e14e33c36a7f80"
RSP_HARD_SHA = "2d96e7cc175027c6b8eb242efaefd36abbcfaa56dce8972f4c13b14e2db453ee"

os.makedirs(RAW, exist_ok=True)
os.makedirs(WORK, exist_ok=True)


def make_order_fix(orig):
    def r1(t, o, n):
        assert t.count(o) == 1, "anchor fail: %r" % o[:60]
        return t.replace(o, n, 1)
    t = orig
    t = r1(t,
           "assign upd_wr  = ((drn == 2'd1) && pend_rcv) || ((drn == 2'd2) && pend_una) ||\n                     ((drn == 2'd3) && pend_wnd);",
           "assign upd_wr  = ((drn == 2'd1) && pend_rcv) || ((drn == 2'd2) && pend_wnd) ||\n                     ((drn == 2'd3) && pend_una);")
    t = r1(t,
           "assign upd_sel = (drn == 2'd1) ? 3'd0 : (drn == 2'd2) ? 3'd2 : 3'd4;",
           "assign upd_sel = (drn == 2'd1) ? 3'd0 : (drn == 2'd2) ? 3'd4 : 3'd2;")
    t = r1(t,
           "assign upd_val = (drn == 2'd1) ? pend_rcv_val :\n                     (drn == 2'd2) ? pend_una_val : {16'b0, pend_wnd_val};",
           "assign upd_val = (drn == 2'd1) ? pend_rcv_val :\n                     (drn == 2'd2) ? {16'b0, pend_wnd_val} : pend_una_val;")
    t = r1(t,
           "2'd2: if (!pend_una || upd_gnt) begin\n                              if (upd_gnt) pend_una <= 1'b0;\n                              drn <= 2'd3;\n                          end\n                    2'd3: if (!pend_wnd || upd_gnt) begin\n                              if (upd_gnt) pend_wnd <= 1'b0;\n                              drn <= 2'd0;\n                          end",
           "2'd2: if (!pend_wnd || upd_gnt) begin\n                              if (upd_gnt) pend_wnd <= 1'b0;\n                              drn <= 2'd3;\n                          end\n                    2'd3: if (!pend_una || upd_gnt) begin\n                              if (upd_gnt) pend_una <= 1'b0;\n                              drn <= 2'd0;\n                          end")
    return t


def run_bat(wd, name, lines):
    p = os.path.join(wd, name + ".bat")
    with open(p, "wb") as f:
        f.write(("\r\n".join(["@echo off"] + lines) + "\r\n").encode("ascii"))
    with open(os.path.join(wd, name + "_out.txt"), "wb") as out:
        r = subprocess.run(["cmd", "/c", p], cwd=wd, stdout=out, stderr=subprocess.STDOUT, timeout=180)
    return r.returncode


def run_arm(variant, arm, dut_path):
    check_no_eda()
    tag = "%s__%s" % (variant, arm)
    wd = os.path.join(WORK, tag)
    if os.path.isdir(wd):
        shutil.rmtree(wd, ignore_errors=True)
    os.makedirs(wd, exist_ok=True)
    with open(os.path.join(wd, "run.tcl"), "w") as f:
        f.write("run all\nquit\n")

    env = dict(os.environ)
    for k in ("SEQRFC_ARM", "SEQRFC_TAIL", "SW_LEGDROP_A"):
        env.pop(k, None)
    defs = ""
    if arm == "A":
        env["SEQRFC_ARM"] = "fixed"
        env["SEQRFC_TAIL"] = "1"
        defs = "-d SEQRF_TAIL"

    # gen stim
    r = subprocess.run([PY, GEN, "."], cwd=wd, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=60)
    if r.returncode != 0:
        return {"status": "INVALID_GEN", "out": r.stdout.decode("utf-8", "replace")[-1000:]}

    rtl_files = [os.path.join(ROOT, "rtl", f) for f in ("crc32_8b.v", "fifo_sync.v", "mac_rx_64.v", "tcp_cam.v", "tcb.v")]
    files = [dut_path, TB]
    xvline = 'call "%s" -work xil_defaultlib %s %s' % (
        os.path.join(XV, "xvlog.bat"), defs,
        " ".join('"%s"' % os.path.abspath(p).replace("\\", "/") for p in rtl_files + files))
    rc_xv = run_bat(wd, "xv", [xvline])
    if rc_xv != 0:
        return {"status": "INVALID_XV", "log": open(os.path.join(wd, "xv_out.txt"), "rb").read().decode("utf-8", "replace")[-1500:]}
    rc_xe = run_bat(wd, "xe", ['call "%s" -debug typical -timescale 1ns/1ps -L xil_defaultlib xil_defaultlib.tb_tcp_rx -s tb_tcp_rx -log xe.log' % os.path.join(XV, "xelab.bat")])
    if rc_xe != 0:
        return {"status": "INVALID_XE", "log": open(os.path.join(wd, "xe_out.txt"), "rb").read().decode("utf-8", "replace")[-1500:]}

    logs = {}
    for nm, plus in (("xs1", ""), ("xs2", "-testplusarg STALL"), ("xs3", "-testplusarg HARD")):
        rc = run_bat(wd, nm, ['call "%s" tb_tcp_rx -tclbatch run.tcl %s' % (os.path.join(XV, "xsim.bat"), plus)])
        lp = os.path.join(wd, nm + "_out.txt")
        logs[nm] = open(lp, encoding="utf-8", errors="replace").read() if os.path.isfile(lp) else ""
        with open(os.path.join(RAW, tag + "_" + nm + ".log"), "w", encoding="utf-8", newline="") as fo:
            fo.write(logs[nm])
        if rc != 0 and not logs[nm]:
            return {"status": "INVALID_XSIM", "mode": nm, "rc": rc}

    shas = {}
    for fn in ("resp_tcp_rx.memh", "resp_tcp_rx_stall.memh", "resp_tcp_rx_hard.memh"):
        p = os.path.join(wd, fn)
        shas[fn] = hashlib.sha256(open(p, "rb").read()).hexdigest() if os.path.isfile(p) else "MISSING"
        if os.path.isfile(p):
            shutil.copy2(p, os.path.join(RAW, tag + "_" + fn))

    # model checks (official :run style)
    r_ns = subprocess.run([PY, GEN, ".", "check", "fixed", "nostall,stall"], cwd=wd, env=env,
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=60)
    r_h = subprocess.run([PY, GEN, ".", "check", "fixed", "hard"], cwd=wd, env=env,
                         stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=60)
    ns_txt = r_ns.stdout.decode("utf-8", "replace")
    h_txt = r_h.stdout.decode("utf-8", "replace")
    with open(os.path.join(RAW, tag + "_chk_ns.log"), "w", encoding="utf-8") as f:
        f.write(ns_txt)
    with open(os.path.join(RAW, tag + "_chk_h.log"), "w", encoding="utf-8") as f:
        f.write(h_txt)

    has_rf_all = all("RFSEQ ALL PASS" in logs[m] for m in ("xs1", "xs2", "xs3")) if arm == "A" else None
    has_sw_all = all("SNDWND ALL PASS" in logs[m] for m in ("xs1", "xs2", "xs3"))
    any_fail_rf = any("[FAIL] RFSEQ" in logs[m] for m in ("xs1", "xs2", "xs3"))
    any_fail_sw = any("[FAIL] SNDWND" in logs[m] for m in ("xs1", "xs2", "xs3"))

    out = {
        "status": "OK", "shas": shas, "rc_ns": r_ns.returncode, "rc_h": r_h.returncode,
        "ns_tail": ns_txt.strip().splitlines()[-3:], "h_tail": h_txt.strip().splitlines()[-3:],
        "has_rf_all": has_rf_all, "has_sw_all": has_sw_all,
        "any_fail_rf": any_fail_rf, "any_fail_sw": any_fail_sw,
        "p4b7_lines": [l for m in ("xs1",) for l in logs[m].splitlines() if "P4b7" in l][:8],
    }
    if arm == "AO":
        out["official_sha_match"] = {
            "def": shas["resp_tcp_rx.memh"] == RSP_DEF_SHA,
            "stall": shas["resp_tcp_rx_stall.memh"] == RSP_STALL_SHA,
            "hard": shas["resp_tcp_rx_hard.memh"] == RSP_HARD_SHA,
        }
    return out


def main():
    p = subprocess.run(["git", "show", "HEAD:rtl/tcp_rx.v"], cwd=ROOT, stdout=subprocess.PIPE, check=True)
    orig_b = p.stdout
    orig_s = orig_b.decode("utf-8")
    fix_s = make_order_fix(orig_s)
    rtl_d = os.path.join(WORK, "rtl")
    os.makedirs(rtl_d, exist_ok=True)
    orig_p = os.path.join(rtl_d, "tcp_rx_ORIG.v")
    fix_p = os.path.join(rtl_d, "tcp_rx_ORDERFIX.v")
    open(orig_p, "wb").write(orig_b)
    open(fix_p, "wb").write(fix_s.encode("utf-8"))

    res = {}
    for arm in ("AO", "A"):
        for variant, dut in (("ORIG", orig_p), ("ORDER_FIX", fix_p)):
            res["%s_%s" % (variant, arm)] = run_arm(variant, arm, dut)
            print(variant, arm, json.dumps(res["%s_%s" % (variant, arm)], ensure_ascii=False)[:500], flush=True)

    ao_o = res["ORIG_AO"]
    ao_f = res["ORDER_FIX_AO"]
    a_o = res["ORIG_A"]
    a_f = res["ORDER_FIX_A"]
    checks = {
        "orig_ao_matches_official_frozen_shas": ao_o.get("official_sha_match", {}).get("def") and ao_o.get("official_sha_match", {}).get("stall") and ao_o.get("official_sha_match", {}).get("hard"),
        "orderfix_ao_matches_official_frozen_shas": ao_f.get("official_sha_match", {}).get("def") and ao_f.get("official_sha_match", {}).get("stall") and ao_f.get("official_sha_match", {}).get("hard"),
        "orig_a_passes_official_criteria": a_o.get("has_rf_all") and a_o.get("has_sw_all") and not a_o.get("any_fail_rf") and not a_o.get("any_fail_sw") and a_o.get("rc_ns") == 0,
        "orderfix_a_passes_official_criteria": a_f.get("has_rf_all") and a_f.get("has_sw_all") and not a_f.get("any_fail_rf") and not a_f.get("any_fail_sw") and a_f.get("rc_ns") == 0,
    }
    summary = {"checks": checks, "ALL_COMPAT_PASS": all(bool(v) for v in checks.values()), "arms": res}
    with open(os.path.join(RAW, "summary.json"), "w", encoding="utf-8") as f:
        json.dump(summary, f, indent=2, ensure_ascii=False)
    print("W1_REGRESS_SUMMARY", json.dumps({"checks": checks, "ALL_COMPAT_PASS": summary["ALL_COMPAT_PASS"]}, ensure_ascii=False), flush=True)
    return 0 if summary["ALL_COMPAT_PASS"] else 1


if __name__ == "__main__":
    sys.exit(main())
