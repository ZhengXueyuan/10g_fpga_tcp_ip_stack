#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""A/B unit runner for tcp_rx single pend_id candidate A (ORIG vs per-field pend_id FIXID).

FIXID patch is applied ONLY to a temp copy (repo rtl/tcp_rx.v is never modified).
Assertions are strict in both directions (ORIG must reproduce exact predicted
cross-slot signature; FIXID must produce protocol-intended state, identical scen1
behavior, and cycle-identical single-connection commit trace).
"""
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from run_xsim_ab import check_no_eda, run_bat, sh_out  # noqa: E402

ROOT = os.path.abspath(os.path.join(HERE, "..", "..", "..", ".."))
RAW = os.path.join(HERE, "raw", "xsim_rxpend")
WORK = r"C:\Users\zhxue\AppData\Local\Temp\kimi_rx_pend_step1"
XV_DIR = r"C:\AMDDesignTools\2025.2\Vivado\bin"
PY = sys.executable

os.makedirs(RAW, exist_ok=True)
os.makedirs(WORK, exist_ok=True)


def replace_once(text, old, new):
    n = text.count(old)
    if n != 1:
        raise RuntimeError("patch anchor count=%d expected 1 for: %r" % (n, old[:80]))
    return text.replace(old, new, 1)


def make_fixid(orig_text):
    t = orig_text
    t = replace_once(t, "reg  [3:0]  pend_id;",
                     "reg  [3:0]  pend_rcv_id, pend_una_id, pend_wnd_id;")
    t = replace_once(t, "assign upd_id  = pend_id;",
                     "assign upd_id  = (drn == 2'd1) ? pend_rcv_id : (drn == 2'd2) ? pend_una_id : pend_wnd_id;")
    t = replace_once(t, "pend_id <= 0; pend_rcv_val <= 0;",
                     "pend_rcv_id <= 0; pend_una_id <= 0; pend_wnd_id <= 0; pend_rcv_val <= 0;")
    t = replace_once(t,
                     "pend_rcv_val <= rcv_nxt_l + {16'b0, adv_cnt};\n                    pend_id <= conn_id_l;",
                     "pend_rcv_val <= rcv_nxt_l + {16'b0, adv_cnt};\n                    pend_rcv_id <= conn_id_l;")
    t = replace_once(t,
                     "pend_una_val <= ack32_l;\n                    pend_id <= conn_id_l;",
                     "pend_una_val <= ack32_l;\n                    pend_una_id <= conn_id_l;")
    t = replace_once(t,
                     "pend_wnd_val <= wnd_ws;\n                    pend_id <= conn_id_l;",
                     "pend_wnd_val <= wnd_ws;\n                    pend_wnd_id <= conn_id_l;")
    code_only = "\n".join(l.split("//", 1)[0] for l in t.splitlines())
    if re.search(r"\bpend_id\b", code_only):
        raise RuntimeError("unpatched pend_id identifier remains in FIXID code")
    return t


def parse_log(txt):
    d = {"commits": [], "commit_strs": []}
    for l in txt.splitlines():
        if l.startswith("RX_COMMIT "):
            kv = dict(re.findall(r"(\w+)=(\S+)", l))
            d["commits"].append((int(kv["cyc"]), int(kv["id"]), int(kv["sel"]), int(kv["val"], 16)))
            d["commit_strs"].append("%s,%s,%s,%s" % (kv["cyc"], kv["id"], kv["sel"], kv["val"]))
        elif l.startswith("RX_FINAL "):
            kv = dict(re.findall(r"(\w+)=(\S+)", l))
            d["final"] = kv
        elif l.startswith("RX_EXPECT "):
            kv = dict(re.findall(r"(\w+)=(\S+)", l))
            d["expect"] = kv
        elif l.startswith("RX_STATS "):
            kv = dict(re.findall(r"(\w+)=(\S+)", l))
            d["stats"] = {k: int(v) for k, v in kv.items()}
        elif l.startswith("RX_TB_DONE"):
            d["done"] = True
    return d


def run_case(variant, scen, dut_path):
    tag = "%s_scen%d" % (variant, scen)
    wdir = os.path.join(WORK, tag)
    assert wdir.startswith(WORK)
    if os.path.isdir(wdir):
        shutil.rmtree(wdir, ignore_errors=True)
    os.makedirs(wdir, exist_ok=True)

    files = [os.path.join(HERE, "tb_rx_pend_xconn.v"), dut_path,
             os.path.join(ROOT, "rtl", "tcb.v"), os.path.join(ROOT, "rtl", "tcp_cam.v")]
    olines = ["-d TCP_TX_OVL", "-d RX_SCEN=%d" % scen] + ['"%s"' % os.path.abspath(p).replace("\\", "/") for p in files]
    with open(os.path.join(wdir, "opts.f"), "w", encoding="ascii") as f:
        f.write("\n".join(olines) + "\n")

    t0 = time.time()
    rec = {"tag": tag, "variant": variant, "scen": scen}
    rc_xv = run_bat(wdir, "xv", '"%s" -work xil_defaultlib -f opts.f -log xv.log' % os.path.join(XV_DIR, "xvlog.bat"), 120)
    rec["rc_xv"] = rc_xv
    if rc_xv != 0:
        rec["status"] = "INVALID"
        rec["why"] = "xvlog rc=%d" % rc_xv
        return rec
    rc_xe = run_bat(wdir, "xe", '"%s" -debug typical xil_defaultlib.tb_rx_pend_xconn -s sim -log xe.log' % os.path.join(XV_DIR, "xelab.bat"), 120)
    rec["rc_xe"] = rc_xe
    if rc_xe != 0:
        rec["status"] = "INVALID"
        rec["why"] = "xelab rc=%d" % rc_xe
        return rec
    rc_xs = run_bat(wdir, "xs", '"%s" sim -runall -log xs.log' % os.path.join(XV_DIR, "xsim.bat"), 120)
    rec["rc_xs"] = rc_xs
    xs_path = os.path.join(wdir, "xs.log")
    if not os.path.isfile(xs_path):
        rec["status"] = "INVALID"
        rec["why"] = "no xs.log"
        return rec
    txt = open(xs_path, encoding="utf-8", errors="replace").read()
    with open(os.path.join(RAW, tag + ".xs.log"), "w", encoding="utf-8", newline="") as f:
        f.write(txt)
    d = parse_log(txt)
    rec["parsed"] = {k: v for k, v in d.items() if k not in ("commits", "commit_strs")}
    rec["commit_count"] = len(d["commits"])
    rec["commit_lines"] = d["commit_strs"] if scen in (0, 1) else []
    rec["wall_s"] = round(time.time() - t0, 2)
    if not d.get("done") or rc_xs != 0:
        rec["status"] = "INVALID"
        rec["why"] = "sim not done or rc_xs=%d" % rc_xs
        return rec
    if d.get("stats", {}).get("drop_ipcsum", -1) != 0 or d.get("stats", {}).get("drop_nm", -1) != 0:
        rec["status"] = "INVALID"
        rec["why"] = "frames dropped (stimulus invalid): stats=%s" % d.get("stats")
        return rec
    if scen in (0, 1) and d.get("stats", {}).get("pass") != 2:
        rec["status"] = "INVALID"
        rec["why"] = "expected stat_pass==2, got %s" % d.get("stats")
        return rec
    if scen == 2 and d.get("stats", {}).get("pass") != 80:
        rec["status"] = "INVALID"
        rec["why"] = "expected stat_pass==80, got %s" % d.get("stats")
        return rec
    rec["status"] = "OK"
    rec["_commits"] = d["commits"]
    return rec


def main():
    check_no_eda()
    wt_bytes = open(os.path.join(ROOT, "rtl", "tcp_rx.v"), "rb").read()
    # Byte-exact git show via subprocess (avoid locale GBK decoding on UTF-8 comments)
    p = subprocess.run(["git", "show", "HEAD:rtl/tcp_rx.v"], cwd=ROOT, stdout=subprocess.PIPE, check=True)
    orig_bytes = p.stdout
    orig_str = orig_bytes.decode("utf-8")
    wt_same = (wt_bytes.replace(b"\r\n", b"\n") == orig_bytes)
    fix_str = make_fixid(orig_str)

    rtl_dir = os.path.join(WORK, "rtl")
    os.makedirs(rtl_dir, exist_ok=True)
    orig_path = os.path.join(rtl_dir, "tcp_rx_ORIG.v")
    fix_path = os.path.join(rtl_dir, "tcp_rx_FIXID.v")
    with open(orig_path, "wb") as f:
        f.write(orig_bytes)
    with open(fix_path, "wb") as f:
        f.write(fix_str.encode("utf-8"))

    results = {}
    for scen in (0, 1, 2):
        for variant, dut in (("ORIG", orig_path), ("FIXID", fix_path)):
            check_no_eda()
            r = run_case(variant, scen, dut)
            results[(variant, scen)] = r
            print("%s scen=%d status=%s final=%s proto=%s commits=%d wall=%.1fs" % (
                variant, scen, r.get("status"), r.get("parsed", {}).get("final"),
                r.get("parsed", {}).get("expect", {}).get("PROTOCOL_OK"),
                r.get("commit_count", -1), r.get("wall_s", 0)), flush=True)
            with open(os.path.join(RAW, "progress_partial.json"), "w", encoding="utf-8") as f:
                json.dump({k[0] + "_%d" % k[1]: v for k, v in results.items() if v.get("status") == "OK"},
                          f, indent=2, ensure_ascii=False, default=str)

    checks = {}
    o0, f0 = results[("ORIG", 0)], results[("FIXID", 0)]
    o1, f1 = results[("ORIG", 1)], results[("FIXID", 1)]
    o2, f2 = results[("ORIG", 2)], results[("FIXID", 2)]

    checks["scen0_orig_reproduces_cross_slot_bug"] = (
        o0.get("status") == "OK" and o0["parsed"].get("expect", {}).get("PROTOCOL_OK") == "0" and
        int(o0["parsed"]["final"]["una_A"], 16) == 0x20000000 and
        int(o0["parsed"]["final"]["una_B"], 16) == 0x20001000 and
        int(o0["parsed"]["final"]["swnd_B"], 16) == 0x00003333)

    checks["scen0_fixid_protocol_ok"] = (
        f0.get("status") == "OK" and f0["parsed"].get("expect", {}).get("PROTOCOL_OK") == "1" and
        int(f0["parsed"]["final"]["una_A"], 16) == 0x20001000 and
        int(f0["parsed"]["final"]["una_B"], 16) == 0x30000000 and
        int(f0["parsed"]["final"]["swnd_B"], 16) == 0x00003333)

    checks["scen1_orig_and_fixid_identical_coalesce"] = (
        o1.get("status") == "OK" and f1.get("status") == "OK" and
        o1["parsed"].get("expect", {}).get("PROTOCOL_OK") == "1" and
        f1["parsed"].get("expect", {}).get("PROTOCOL_OK") == "1" and
        o1["parsed"].get("final") == f1["parsed"].get("final"))

    c_o2 = o2.get("_commits")
    c_f2 = f2.get("_commits")
    checks["scen2_single_conn_commits_cycle_identical"] = (
        o2.get("status") == "OK" and f2.get("status") == "OK" and
        c_o2 is not None and c_f2 is not None and len(c_o2) > 50 and c_o2 == c_f2 and
        o2["parsed"].get("final") == f2["parsed"].get("final"))

    all_ok = all(checks.values())
    summary = {
        "wt_tcp_rx_matches_HEAD": wt_same,
        "orig_sha256": hashlib.sha256(orig_bytes).hexdigest(),
        "fixid_sha256": hashlib.sha256(fix_str.encode("utf-8")).hexdigest(),
        "checks": checks,
        "ALL_EXPECTATIONS_MET": all_ok,
        "results": {k[0] + "_%d" % k[1]: {kk: vv for kk, vv in v.items() if kk != "_commits"} for k, v in results.items()},
        "scen2_commit_count_compared": len(c_o2) if c_o2 is not None else -1,
        "scen0_orig_rx_commit_lines": list(o0.get("commit_lines", [])),
        "scen0_fixid_rx_commit_lines": list(f0.get("commit_lines", [])),
    }
    with open(os.path.join(RAW, "verdict.json"), "w", encoding="utf-8") as f:
        json.dump(summary, f, indent=2, ensure_ascii=False)
    with open(os.path.join(RAW, "verdict.txt"), "w", encoding="utf-8") as f:
        f.write("ALL_EXPECTATIONS_MET=%d wt_tcp_rx_matches_HEAD=%s scen2_commits_compared=%d\n" % (
            1 if all_ok else 0, wt_same, len(c_o2) if c_o2 is not None else -1))
        for k, v in checks.items():
            f.write("  %s = %s\n" % (k, v))
        f.write("ORIG scen0 commits: %s\n" % summary["scen0_orig_rx_commit_lines"])
        f.write("FIXID scen0 commits: %s\n" % summary["scen0_fixid_rx_commit_lines"])
    print(open(os.path.join(RAW, "verdict.txt"), encoding="utf-8").read(), flush=True)
    return 0 if all_ok else 1


if __name__ == "__main__":
    sys.exit(main())
