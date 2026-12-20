#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Sequential xsim A/B research runner for A13-FIX-WINID (no repo build dirs touched).

xvlog define syntax: command-line '-d NAME=VAL' is broken by the Vivado 2025.2 Windows
launcher (splits at '=' -> 'Can not find file: <val>'). Verified working form: '-f opts.f'
containing lines '-d NAME=VAL'. Each step runs via a generated .bat with 'call' and
'exict /b %ERRORLEVEL%' (exit /b %ERRORLEVEL%) so exit codes are real.

Never runs concurrently with Vivado: refuses to start (and between runs) while any
vivado/xsim/xsimk/xelab/xvlog process is present after a 30s grace window.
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
ROOT = os.path.abspath(os.path.join(HERE, "..", "..", "..", ".."))
assert os.path.isfile(os.path.join(ROOT, "rtl", "tcp_tx_frame.v")), "bad ROOT: %s" % ROOT
RAW = os.path.join(HERE, "raw", "xsim")
WORK_ROOT = r"C:\Users\zhxue\AppData\Local\Temp\kimi_a13_xsim_step1\work"
XV_DIR = r"C:\AMDDesignTools\2025.2\Vivado\bin"
PY = sys.executable

os.makedirs(RAW, exist_ok=True)
os.makedirs(WORK_ROOT, exist_ok=True)


def sh_out(cmd, cwd):
    p = subprocess.run(cmd, cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                       universal_newlines=True, timeout=60)
    return p.returncode, p.stdout


def check_no_eda():
    deadline = time.time() + 30
    while True:
        ps = ("Get-Process | Where-Object { $_.ProcessName -match '^(vivado|xsim|xsimk|xelab|xvlog)$' } "
              "| Select-Object -ExpandProperty Id")
        rc, out = sh_out(["powershell", "-NoProfile", "-Command", ps], ROOT)
        pids = [x.strip() for x in out.splitlines() if x.strip().isdigit()]
        if not pids:
            return
        if time.time() >= deadline:
            raise RuntimeError("EDA processes still running after 30s grace: pids=%s" % pids)
        time.sleep(2)


def git_blob(spec, out_path):
    p = subprocess.run(["git", "show", spec], cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if p.returncode != 0:
        raise RuntimeError("git show %s failed: %s" % (spec, p.stderr.decode("utf-8", "replace")))
    with open(out_path, "wb") as f:
        f.write(p.stdout)
    return len(p.stdout)


def run_bat(wdir, step, call_line, timeout_s):
    bat_path = os.path.join(wdir, step + ".bat")
    content = "@echo off\r\ncd /d \"%s\"\r\ncall %s\r\nexit /b %%ERRORLEVEL%%\r\n" % (wdir, call_line)
    with open(bat_path, "wb") as f:
        f.write(content.encode("ascii"))
    logp = os.path.join(wdir, step + "_stdout.log")
    with open(logp, "w", encoding="utf-8") as lf:
        p = subprocess.run(["cmd", "/c", bat_path], cwd=wdir, stdout=lf, stderr=subprocess.STDOUT,
                           timeout=timeout_s)
    return p.returncode


def extract_metrics(xs_text):
    m = {}
    hole_late_max = 0
    hole_all_max = 0
    prog_min = None
    cst_sum = 0
    for l in xs_text.splitlines():
        if l.startswith("=== A13_PARAM SUMMARY"):
            d = dict(re.findall(r"([A-Za-z_]\w*)=([^\s]+)", l))
            m["stat_frames"] = int(d["stat_frames"])
        elif l.startswith("A13_PARAM CONN "):
            d = dict(re.findall(r"([A-Za-z_]\w*)=([^\s]+)", l))
            hole_late_max = max(hole_late_max, int(d["hole_late"]))
            hole_all_max = max(hole_all_max, int(d["hole_all"]))
            pv = int(d["prog"])
            prog_min = pv if prog_min is None else min(prog_min, pv)
            cst_sum += int(d["closed_stale"])
        elif l.startswith("A13_PARAM_TXWR"):
            d = dict(re.findall(r"([A-Za-z_]\w*)=([^\s]+)", l))
            m["max_tx_run"] = int(d["max_tx_run"])
            m["max_ones7"] = int(d["max_ones7"])
    m["max_hole_late"] = hole_late_max
    m["max_hole_all"] = hole_all_max
    m["min_prog"] = prog_min if prog_min is not None else -1
    m["closed_stale_sum"] = cst_sum
    return m


def run_one(variant, name, dut_path, cfg):
    tag = "%s__%s" % (variant, name)
    wdir = os.path.join(WORK_ROOT, tag)
    assert wdir.startswith(WORK_ROOT)
    if os.path.isdir(wdir):
        shutil.rmtree(wdir, ignore_errors=True)
    os.makedirs(wdir, exist_ok=True)

    defs = {"TCP_TX_OVL": None, "A13_NCONN": cfg["NCONN"]}
    for k, v in cfg["defs"].items():
        defs[k] = v
    lines = []
    for k, v in defs.items():
        if v is None:
            lines.append("-d %s" % k)
        else:
            lines.append("-d %s=%s" % (k, v))

    tb = os.path.join(HERE, "tb_a13_param.v")
    shared = [os.path.join(ROOT, "rtl", f) for f in
              ("tcb.v", "fifo_sync.v", "checksum16.v", "retx_ram.v")]
    for p in [tb, dut_path] + shared:
        lines.append('"%s"' % os.path.abspath(p).replace("\\", "/"))
    with open(os.path.join(wdir, "opts.f"), "w", encoding="ascii") as f:
        f.write("\n".join(lines) + "\n")

    t0 = time.time()
    rec = {"tag": tag, "variant": variant, "name": name, "cfg": cfg, "wdir": wdir}

    try:
        rc_xv = run_bat(wdir, "xv",
                        '"%s" -work xil_defaultlib -f opts.f -log xv.log' % os.path.join(XV_DIR, "xvlog.bat"), 120)
        rec["rc_xv"] = rc_xv
        xvlog_txt = open(os.path.join(wdir, "xv.log"), encoding="utf-8", errors="replace").read() if os.path.isfile(os.path.join(wdir, "xv.log")) else ""
        if rc_xv != 0 or "ERROR" in xvlog_txt.upper():
            rec["status"] = "INVALID"
            rec["why"] = "xvlog failed rc=%d (see %s)" % (rc_xv, wdir)
            return rec

        rc_xe = run_bat(wdir, "xe",
                        '"%s" -debug typical xil_defaultlib.tb_a13_param -s sim -log xe.log' % os.path.join(XV_DIR, "xelab.bat"), 180)
        rec["rc_xe"] = rc_xe
        if rc_xe != 0:
            rec["status"] = "INVALID"
            rec["why"] = "xelab failed rc=%d" % rc_xe
            return rec

        try:
            rc_xs = run_bat(wdir, "xs", '"%s" sim -runall -log xs.log' % os.path.join(XV_DIR, "xsim.bat"), 600)
        except subprocess.TimeoutExpired:
            rec["status"] = "INVALID"
            rec["why"] = "xsim timeout"
            return rec
        rec["rc_xs"] = rc_xs
        xs_path = os.path.join(wdir, "xs.log")
        raw_xs = os.path.join(RAW, tag + ".xs.log")
        if os.path.isfile(xs_path):
            xs_text = open(xs_path, encoding="utf-8", errors="replace").read()
            with open(raw_xs, "w", encoding="utf-8", newline="") as fo:
                fo.write(xs_text)
        else:
            rec["status"] = "INVALID"
            rec["why"] = "xs.log missing"
            return rec

        rec.update(extract_metrics(xs_text))

        vrc = subprocess.run([PY, os.path.join(HERE, "kimi_a13_verdict.py"), "xsim-param",
                              "--log", xs_path, "--min-prog", str(cfg["min_prog"])],
                             cwd=wdir, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                             universal_newlines=True, timeout=30)
        vlines = vrc.stdout.strip().splitlines()
        rec["verdict_rc"] = vrc.returncode
        rec["verdict_head"] = vlines[0] if vlines else ""
        rec["verdict_reasons"] = [l.strip() for l in vlines if l.strip().startswith("REASON")]
        for l in vlines:
            if l.strip().startswith("SUMMARY"):
                rec["verdict_summary"] = l.strip()
        if vrc.returncode == 0:
            rec["status"] = "PASS"
        elif vrc.returncode == 1:
            rec["status"] = "FAIL"
        else:
            rec["status"] = "INVALID"
        return rec
    except subprocess.TimeoutExpired as e:
        rec["status"] = "INVALID"
        rec["why"] = "subprocess timeout: %s" % e
        return rec
    finally:
        rec["wall_s"] = round(time.time() - t0, 2)


def make_matrix():
    rows = []
    # Uniform liveness floor: 8 initial advertised windows (8 * 2920 = 23,360 B).
    # Far above early-stall signatures (2,920–4,380 B = 2–3 MSS), well below observed
    # healthy random-source minimum (~40 KB). Same value passed to TB macro and verifier.
    MP = 8 * 2920

    def add(name, nconn=8, init_exc=0, rto=16, cy=1200000, persist=0, ps_base=None, ps_max=None,
            src_mode=0, gap_max=64, tready=0, ack_jit=0, drain_jit=0, seed=0x12345678, min_prog=MP, settle=20000):
        d = {
            "A13_RTO_LIM": rto,
            "A13_CY_MAX": cy,
            "A13_INIT_EXC": init_exc,
            "A13_PERSIST_EN": persist,
            "A13_SRC_MODE": src_mode,
            "A13_GAP_MAX": gap_max,
            "A13_TREADY_MODE": tready,
            "A13_ACK_JIT": ack_jit,
            "A13_DRAIN_JIT": drain_jit,
            "A13_SEED": seed,
            "A13_SETTLE_CYC": settle,
            "A13_MIN_PROG": min_prog,
        }
        if ps_base is not None:
            d["A13_PS_BASE"] = ps_base
        if ps_max is not None:
            d["A13_PS_MAX"] = ps_max
        rows.append({"name": name, "NCONN": nconn, "defs": d, "min_prog": min_prog})

    add("anchor_i3_rr_p0", nconn=4, init_exc=3, persist=0)
    add("clean8_rr_p0", nconn=8, init_exc=0, persist=0)
    add("clean8_rr_p1", nconn=8, init_exc=0, persist=1, ps_base=64, ps_max=1024)
    for s in (101, 202, 303):
        add("clean8_burst_p0_s%d" % s, src_mode=1, gap_max=64, tready=1, ack_jit=1500, drain_jit=2000, seed=s)
        add("clean8_burst_p1_s%d" % s, persist=1, ps_base=64, ps_max=1024, src_mode=1, gap_max=64, tready=1,
            ack_jit=1500, drain_jit=2000, seed=s)
    add("hot8_burst_p0_s777", src_mode=2, gap_max=64, tready=1, ack_jit=1500, drain_jit=2000, seed=777)
    add("clean8_sparse_p1_s888", persist=1, ps_base=64, ps_max=1024, src_mode=1, gap_max=512, tready=1,
        ack_jit=1500, drain_jit=2000, seed=888)

    brto = 12207
    bcy = 4200000
    add("brto_clean_rr_p0", rto=brto, cy=bcy, persist=0)
    add("brto_clean_rr_p1", rto=brto, cy=bcy, persist=1)
    add("brto_clean_burst_p0", rto=brto, cy=bcy, persist=0, src_mode=1, gap_max=64, tready=1,
        ack_jit=1500, drain_jit=2000, seed=4242)
    add("brto_clean_burst_p1", rto=brto, cy=bcy, persist=1, src_mode=1, gap_max=64, tready=1,
        ack_jit=1500, drain_jit=2000, seed=4242)
    return rows


def main():
    check_no_eda()
    os.makedirs(RAW, exist_ok=True)
    rtl_dir = os.path.join(WORK_ROOT, "rtl_blobs")
    os.makedirs(rtl_dir, exist_ok=True)
    base_dut = os.path.join(rtl_dir, "tcp_tx_frame_BASE_3874e521_p1.v")
    fix_dut = os.path.join(rtl_dir, "tcp_tx_frame_FIX_HEAD.v")
    nb = git_blob("3874e521~1:rtl/tcp_tx_frame.v", base_dut)
    nf = git_blob("HEAD:rtl/tcp_tx_frame.v", fix_dut)

    hashes = {}
    for p in [base_dut, fix_dut, os.path.join(ROOT, "rtl", "tcp_tx_frame.v")] + \
             [os.path.join(ROOT, "rtl", f) for f in ("tcb.v", "fifo_sync.v", "checksum16.v", "retx_ram.v")] + \
             [os.path.join(HERE, "tb_a13_param.v")]:
        hashes[p] = hashlib.sha256(open(p, "rb").read()).hexdigest()
    wt_dut_sha = hashes[os.path.join(ROOT, "rtl", "tcp_tx_frame.v")]
    fix_blob_sha = hashes[fix_dut]

    meta = {"git_head": sh_out(["git", "rev-parse", "HEAD"], ROOT)[1].strip(),
            "base_spec": "3874e521~1:rtl/tcp_tx_frame.v", "base_bytes": nb,
            "fix_spec": "HEAD:rtl/tcp_tx_frame.v", "fix_bytes": nf,
            "sha256": hashes, "wt_tcp_tx_matches_fix_blob": (wt_dut_sha == fix_blob_sha)}
    with open(os.path.join(RAW, "meta.json"), "w", encoding="utf-8") as f:
        json.dump(meta, f, indent=2, ensure_ascii=False)

    rows = make_matrix()
    results = []
    log_path = os.path.join(RAW, "run.log")
    with open(log_path, "w", encoding="utf-8") as lf:
        lf.write("RUN_BEGIN %s head=%s\n" % (time.strftime("%F %T"), meta["git_head"]))
    for r in rows:
        for variant, dut in (("BASE", base_dut), ("FIX", fix_dut)):
            check_no_eda()
            t0 = time.time()
            with open(log_path, "a", encoding="utf-8") as lf:
                lf.write("START %s %s %s\n" % (time.strftime("%H:%M:%S"), variant, r["name"]))
            rec = run_one(variant, r["name"], dut, r)
            results.append(rec)
            line = "%s %s %-24s status=%-7s wall=%.1fs max_hole_late=%s min_prog=%s max_ones7=%s %s\n" % (
                time.strftime("%H:%M:%S"), variant, r["name"], rec.get("status"),
                rec.get("wall_s", time.time() - t0), rec.get("max_hole_late"), rec.get("min_prog"),
                rec.get("max_ones7"), rec.get("why", ""))
            with open(log_path, "a", encoding="utf-8") as lf:
                lf.write(line)
            print(line.strip(), flush=True)
            with open(os.path.join(RAW, "results.json"), "w", encoding="utf-8") as f:
                json.dump({"meta": meta, "results": results}, f, indent=2, ensure_ascii=False)

    with open(os.path.join(RAW, "summary.tsv"), "w", encoding="utf-8") as f:
        f.write("name\tBASE_status\tFIX_status\tBASE_maxhole_late\tFIX_maxhole_late\t"
                "BASE_minprog\tFIX_minprog\tBASE_max_ones7\tFIX_max_ones7\tBASE_maxtxrun\tFIX_maxtxrun\n")
        by = {(x["variant"], x["name"]): x for x in results}
        for r in rows:
            b = by.get(("BASE", r["name"]), {})
            x = by.get(("FIX", r["name"]), {})
            f.write("%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n" % (
                r["name"], b.get("status"), x.get("status"),
                b.get("max_hole_late"), x.get("max_hole_late"),
                b.get("min_prog"), x.get("min_prog"),
                b.get("max_ones7"), x.get("max_ones7"),
                b.get("max_tx_run"), x.get("max_tx_run")))
    with open(log_path, "a", encoding="utf-8") as lf:
        lf.write("ALL_XSIM_AB_DONE count=%d\n" % len(results))
    print("ALL_XSIM_AB_DONE count=%d" % len(results), flush=True)


if __name__ == "__main__":
    main()
