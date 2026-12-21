#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""W1 pre-gate (KIMI_TIMING_MARGIN_AND_PRODUCT_PLAN_20261220 §8.8 B, gate A).

Runs the W1 simulation gate in two fresh isolated clones (base 30d72065, outside
the main repo under D:/p11_isolated/): ORIG (unmodified) vs W1 (rtl/tcp_rx.v with
the 4 field-order swaps + header comment, zero port changes).

Gates (serial, xsim only; never overlaps Vivado):
  rfcseq  : sim/p3sim_rfc/run_rfcseq_gate.bat   (7 arms: RFCseq + SNDWND)
  tx_ovl  : sim/p7b_stagec_tx/run_tx_ovl_gate.bat
  cfg_hold: sim/cfg_hold/run_tb_cfg_field_hold.bat
  sndwnd  : sim/p3sim_sw/run_sndwnd_gate.bat    (FIXED/LEGACY/MUT/DROP)
  p3sim   : sim/p3sim/run_tb_tcp_rx.bat         (3 modes, known hard-mismatch red)
  matrix  : sim/p4gates/run_matrix_p4dfix.bat   (41 gates incl. txdrop50, p7b_chain,
                                                  p5_wrapper, p11_c4_wrap, p11_negctl_*)

Isolation sentinel: after every step, scan newly written logs/text under the
clone's gate dirs for main-repo markers (XCKU5PMini / D:\\repo / D:/repo).
Any hit is a blocker (fake isolation).

Pregate decision (pre-registered) is written to raw/w1_pregate/pregate_summary.json.
Exit 0 always on normal completion; status in json (proceed_to_M true/false).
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
RAW = os.path.join(HERE, "raw", "w1_pregate")
ISO_ROOT = r"D:\p11_isolated"
XV = r"C:\AMDDesignTools\2025.2\Vivado\bin"
ORIG_A_SHA = "793761589de8089325c9f2f94986a696e1b198b978bfef341f370d0975a2b9f1"
W1_EXPECT_SHA = "fcc1575249eb87a81a3ca67350cdd053d76afb0a6a76e618b77e736d6890b744"
os.makedirs(RAW, exist_ok=True)
os.makedirs(ISO_ROOT, exist_ok=True)

STATUS = {"phase": "init", "steps": [], "started_local": time.strftime("%F %T")}
STATUS_PATH = os.path.join(RAW, "status.json")


def log(msg):
    print("[%s] %s" % (time.strftime("%F %T"), msg), flush=True)


def save_status():
    tmp = STATUS_PATH + ".tmp"
    with open(tmp, "w", encoding="utf-8", newline="\n") as f:
        json.dump(STATUS, f, ensure_ascii=False, indent=2)
    os.replace(tmp, STATUS_PATH)


def set_phase(p):
    STATUS["phase"] = p
    save_status()
    log("PHASE = %s" % p)


def sha256_bytes(b):
    return hashlib.sha256(b).hexdigest()


def sha256_file(p):
    h = hashlib.sha256()
    with open(p, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def eda_procs():
    cmd = ["powershell", "-NoProfile", "-Command",
           "Get-Process | Where-Object { $_.ProcessName -match '^(vivado|xsim|xsimk|xvlog|xelab)$' } | "
           "ForEach-Object { \"$($_.Id):$($_.ProcessName)\" }"]
    r = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                       universal_newlines=True, timeout=60)
    return [l.strip() for l in r.stdout.splitlines() if ":" in l and l.strip().split(":")[0].isdigit()]


def wait_no_eda(tag, max_wait_s=7200):
    t0 = time.time()
    announced = False
    while True:
        ps = eda_procs()
        if not ps:
            if announced:
                log("EDA clear after %.1fs for %s" % (time.time() - t0, tag))
            return
        if not announced:
            log("WAIT_NO_EDA start for %s (existing: %s)" % (tag, ps[:8]))
            announced = True
        elif int(time.time() - t0) % 120 < 20:
            log("STILL_WAIT_NO_EDA for %s (%.0fs, %d procs)" % (tag, time.time() - t0, len(ps)))
        if time.time() - t0 > max_wait_s:
            raise RuntimeError("wait_no_eda timeout %ds for %s: %s" % (max_wait_s, tag, ps[:10]))
        time.sleep(20)


def run_step(name, args, cwd, timeout_s, log_path):
    wait_no_eda(name)
    t0 = time.time()
    rec = {"name": name, "args": args, "cwd": cwd, "t_start": time.strftime("%F %T"),
           "log": log_path, "t0_epoch": t0}
    STATUS["steps"].append(rec)
    save_status()
    log("STEP_BEGIN %s cwd=%s" % (name, cwd))
    with open(log_path, "wb") as lf:
        p = subprocess.Popen(args, cwd=cwd, stdout=lf, stderr=subprocess.STDOUT)
        try:
            rc = p.wait(timeout=timeout_s)
        except subprocess.TimeoutExpired:
            subprocess.run(["taskkill", "/PID", str(p.pid), "/T", "/F"],
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
            try:
                p.wait(timeout=30)
            except Exception:
                pass
            rec["timeout"] = True
            rc = -999
    rec["rc"] = rc
    rec["wall_s"] = round(time.time() - t0, 1)
    rec["t_end"] = time.strftime("%F %T")
    save_status()
    log("STEP_END %s rc=%s wall=%.1fs log=%s" % (name, rc, rec["wall_s"], log_path))
    return rec


def run_capture(args, cwd=None, timeout=120):
    r = subprocess.run(args, cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                       timeout=timeout)
    return r.returncode, r.stdout


def git_full(ref):
    rc, out = run_capture(["git", "rev-parse", ref], cwd=ROOT)
    assert rc == 0
    return out.decode().strip()


def make_clone(dest, commit):
    assert os.path.abspath(dest).startswith(os.path.abspath(ISO_ROOT) + os.sep)
    assert not os.path.exists(dest), "dest already exists (refuse to overwrite): %s" % dest
    log("CLONE %s -> %s" % (commit[:12], dest))
    rc, out = run_capture(["git", "clone", "--no-local", "--no-checkout", ROOT, dest], timeout=900)
    if rc != 0:
        raise RuntimeError("git clone failed: %s" % out.decode("utf-8", "replace")[-1000:])
    rc, out = run_capture(["git", "-C", dest, "config", "core.autocrlf", "true"])
    assert rc == 0
    rc, out = run_capture(["git", "-C", dest, "checkout", "--detach", commit], timeout=600)
    assert rc == 0, "checkout failed: %s" % out.decode("utf-8", "replace")[-1000:]
    rc, out = run_capture(["git", "-C", dest, "status", "--porcelain"])
    assert rc == 0 and out.strip() == b"", "fresh clone not clean: %s" % out.decode("utf-8", "replace")[:500]
    # Populate gitignored HLS live dir required by matrix p4env REQUIRED_DIRS (read-only copy from main tree).
    src_hls = os.path.join(ROOT, "hls", "slowstack_prj", "solution1", "syn", "verilog")
    dst_hls = os.path.join(dest, "hls", "slowstack_prj", "solution1", "syn", "verilog")
    shutil.copytree(src_hls, dst_hls, dirs_exist_ok=True)
    files = sorted(os.listdir(dst_hls))
    h = hashlib.sha256()
    for fn in files:
        fp = os.path.join(dst_hls, fn)
        if os.path.isfile(fp):
            h.update(fn.encode("utf-8"))
            h.update(sha256_file(fp).encode("ascii"))
    rc, out = run_capture(["git", "-C", dest, "status", "--porcelain"])
    assert out.strip() == b"", "tracked tree dirty after HLS copy: %s" % out.decode()[:500]
    return h.hexdigest()


def apply_w1_file(path):
    raw = open(path, "rb").read()
    orig_crlf = raw.count(b"\r\n")
    orig_lf = raw.count(b"\n")
    assert orig_crlf == orig_lf, "tcp_rx.v expected pure CRLF, got crlf=%d lf=%d" % (orig_crlf, orig_lf)
    t = raw.decode("utf-8").replace("\r\n", "\n")

    def r1(s, o, n):
        assert s.count(o) == 1, "W1 anchor count !=1: %r (got %d)" % (o[:60], s.count(o))
        return s.replace(o, n, 1)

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
    t = r1(t, "拍1 rcv_nxt, 拍2 snd_una, 拍3 snd_wnd", "拍1 rcv_nxt, 拍2 snd_wnd, 拍3 snd_una")
    out = t.replace("\n", "\r\n").encode("utf-8")
    assert out.count(b"\r\n") == orig_crlf and out.count(b"\n") == orig_crlf
    assert len(out.decode("utf-8").splitlines()) == len(raw.decode("utf-8").splitlines())
    with open(path, "wb") as f:
        f.write(out)
    return sha256_bytes(out)


def parse_fp(path):
    d = {}
    if not os.path.isfile(path):
        return d
    for line in open(path, encoding="utf-8", errors="replace"):
        m = re.match(r"^SHA256\s+([0-9a-f]{64})\s+(\S+)\s+\d+\s+\d+\s*$", line.strip())
        if m:
            d[m.group(2)] = m.group(1)
    return d


def fp_drift_midrun(clone_dir):
    pdir = os.path.join(clone_dir, "sim", "p4sim")
    bs = sorted(g for g in os.listdir(pdir) if re.match(r"^P4_MATRIX_FINGERPRINT_.*_before\.txt$", g)) if os.path.isdir(pdir) else []
    if not bs:
        return {"found": False}
    newest_b = max(bs, key=lambda n: os.path.getmtime(os.path.join(pdir, n)))
    newest_a = newest_b[:-len("_before.txt")] + "_after.txt"
    b = parse_fp(os.path.join(pdir, newest_b))
    a = parse_fp(os.path.join(pdir, newest_a))
    changed = sorted(k for k in set(b) | set(a) if b.get(k) != a.get(k))
    rtl_changed = [k for k in changed if k.startswith(("rtl/", "board/", "tb/", "_proj_10g/p7b_mac/"))]
    return {"found": True, "before": newest_b, "changed_count": len(changed),
            "changed_files": changed[:60], "rtl_board_tb_changed": rtl_changed,
            "compile_clean_midrun": (len(rtl_changed) == 0 and len(b) > 0 and len(a) == len(b))}


def parse_matrix_log(clone_dir):
    mp = os.path.join(clone_dir, "sim", "p4sim", "matrix_p4dfix.log")
    txt = open(mp, encoding="utf-8", errors="replace").read() if os.path.isfile(mp) else ""
    gates = {}
    for m in re.finditer(r"^GATE\s+(\S+)\s+EXIT=(\d+)", txt, re.M):
        gates[m.group(1)] = int(m.group(2))
    mrun = re.findall(r"gates run\s*:\s*(\d+)\s*/\s*(\d+)", txt)
    mfail = re.findall(r"gates failed:\s*(\d+)", txt)
    frozen = "VERDICT: FROZEN" in txt
    return {"gates": gates, "gate_count": len(gates),
            "gates_run": mrun[-1] if mrun else None, "gates_failed": mfail[-1] if mfail else None,
            "frozen": frozen, "raw_log_copy": mp}


_dummy = os.path.join(ROOT, "CLAUDE.md")
assert os.path.isfile(_dummy), "cannot locate repo root from %s -> %s" % (HERE, ROOT)


def sentinel_scan(cdir, t_since):
    """Scan newly-written text/log files under clone gate dirs for main-repo markers."""
    markers = [b"XCKU5PMini", b"D:\\repo", b"D:/repo"]
    subdirs = ["sim/p4sim", "sim/p4gates", "sim/p3sim", "sim/p3sim_rfc", "sim/p3sim_sw",
               "sim/p7b_stagec_tx", "sim/cfg_hold", "sim/p5sim"]
    exts = (".log", ".txt", ".f", ".bat", ".tcl")
    hits = []
    for sd in subdirs:
        base = os.path.join(cdir, sd.replace("/", os.sep))
        if not os.path.isdir(base):
            continue
        for dp, dn, fns in os.walk(base):
            if os.path.basename(dp) == "xsim.dir":
                dn[:] = []
                continue
            for fn in fns:
                if not fn.lower().endswith(exts):
                    continue
                fp = os.path.join(dp, fn)
                try:
                    st = os.stat(fp)
                except OSError:
                    continue
                if st.st_mtime < t_since - 5:
                    continue
                if st.st_size > 32 * 1024 * 1024:
                    continue
                try:
                    data = open(fp, "rb").read()
                except OSError:
                    continue
                for m in markers:
                    if m in data:
                        hits.append(os.path.relpath(fp, cdir).replace("\\", "/") + "::" + m.decode("ascii"))
                        break
    # dedicated source path logs (should point inside this clone)
    src_logs = ["sim/p3sim/srcpath.log", "sim/p3sim_sw/srcpath.log"]
    for rel in src_logs:
        fp = os.path.join(cdir, rel.replace("/", os.sep))
        if os.path.isfile(fp):
            txt = open(fp, encoding="utf-8", errors="replace").read()
            if "XCKU5PMini" in txt or ":\\repo" in txt.lower() or ":/repo" in txt.lower():
                hits.append(rel + "::srcpath")
    return {"hits": hits[:50], "hit_count": len(hits)}


def collect_resp(clone_dir):
    """sha256 of resp_*.memh produced by sim/p3sim run."""
    d = os.path.join(clone_dir, "sim", "p3sim")
    out = {}
    if os.path.isdir(d):
        for fn in sorted(os.listdir(d)):
            if fn.startswith("resp_") and fn.endswith(".memh"):
                out[fn] = sha256_file(os.path.join(d, fn))
    return out


def main():
    base_full = git_full("30d72065")
    STATUS["base_commit"] = base_full
    stamp = time.strftime("%Y%m%d_%H%M%S")
    orig_dir = os.path.join(ISO_ROOT, "w1_gate_orig_" + stamp)
    w1_dir = os.path.join(ISO_ROOT, "w1_gate_w1_" + stamp)
    set_phase("setup_clones")
    h_hls_orig = make_clone(orig_dir, base_full)
    h_hls_w1 = make_clone(w1_dir, base_full)
    assert h_hls_orig == h_hls_w1, "HLS copy hash mismatch between ORIG and W1 clones"
    tcp_orig_sha = sha256_file(os.path.join(orig_dir, "rtl", "tcp_rx.v"))
    assert tcp_orig_sha == ORIG_A_SHA, "ORIG tcp_rx.v disk sha %s != A_SHA %s" % (tcp_orig_sha, ORIG_A_SHA)
    w1_tcp_sha = apply_w1_file(os.path.join(w1_dir, "rtl", "tcp_rx.v"))
    assert w1_tcp_sha == W1_EXPECT_SHA, "W1 tcp_rx.v sha %s != expected %s" % (w1_tcp_sha, W1_EXPECT_SHA)
    rc, out = run_capture(["git", "-C", w1_dir, "diff", "--name-only"])
    assert rc == 0 and out.decode().strip().replace("\\", "/") == "rtl/tcp_rx.v", "W1 clone touched extra files: %r" % out

    # W1 rfcseq bat: change ONLY A_SHA binding line to W1 file sha
    rbat = os.path.join(w1_dir, "sim", "p3sim_rfc", "run_rfcseq_gate.bat")
    rb = open(rbat, "rb").read()
    old_line = ('set "A_SHA=' + ORIG_A_SHA + '"').encode("ascii")
    new_line = ('set "A_SHA=' + w1_tcp_sha + '"').encode("ascii")
    assert rb.count(old_line) == 1
    open(rbat, "wb").write(rb.replace(old_line, new_line, 1))

    pre = {
        "orig_dir": orig_dir, "w1_dir": w1_dir, "base_commit": base_full,
        "hls_copy_digest": h_hls_orig, "orig_tcp_rx_sha256": tcp_orig_sha,
        "w1_tcp_rx_sha256": w1_tcp_sha,
        "w1_rfcseq_bat_change": "ONLY set A_SHA=<w1_tcp_rx_sha256>; all other lines/frozen resp SHA guards untouched",
        "gates": {},
    }
    save_status()

    gate_plan = [
        ("rfcseq_orig", orig_dir, r"sim\p3sim_rfc\run_rfcseq_gate.bat", r"sim\p3sim_rfc", 2400),
        ("rfcseq_w1", w1_dir, r"sim\p3sim_rfc\run_rfcseq_gate.bat", r"sim\p3sim_rfc", 2400),
        ("tx_ovl_orig", orig_dir, r"sim\p7b_stagec_tx\run_tx_ovl_gate.bat", r"sim\p7b_stagec_tx", 3600),
        ("tx_ovl_w1", w1_dir, r"sim\p7b_stagec_tx\run_tx_ovl_gate.bat", r"sim\p7b_stagec_tx", 3600),
        ("cfg_hold_orig", orig_dir, r"sim\cfg_hold\run_tb_cfg_field_hold.bat", r"sim\cfg_hold", 1200),
        ("cfg_hold_w1", w1_dir, r"sim\cfg_hold\run_tb_cfg_field_hold.bat", r"sim\cfg_hold", 1200),
        ("sndwnd_orig", orig_dir, r"sim\p3sim_sw\run_sndwnd_gate.bat", r"sim\p3sim_sw", 2400),
        ("sndwnd_w1", w1_dir, r"sim\p3sim_sw\run_sndwnd_gate.bat", r"sim\p3sim_sw", 2400),
        ("p3sim_orig", orig_dir, r"sim\p3sim\run_tb_tcp_rx.bat", r"sim\p3sim", 1800),
        ("p3sim_w1", w1_dir, r"sim\p3sim\run_tb_tcp_rx.bat", r"sim\p3sim", 1800),
    ]
    for tag, cdir, bat_rel, cwd_rel, to in gate_plan:
        args = ["cmd", "/c", os.path.join(cdir, bat_rel)]
        set_phase("pregate_" + tag)
        lp = os.path.join(RAW, tag + ".console.log")
        t_step0 = time.time()
        rec = run_step(tag, args, os.path.join(cdir, cwd_rel), to, lp)
        txt = open(lp, encoding="utf-8", errors="replace").read()
        tail = txt.splitlines()[-25:]
        extra = {"tail": tail}
        if tag.startswith("rfcseq"):
            extra["verdict_line"] = [l for l in txt.splitlines() if l.startswith("RFCSEQ-GATE:")]
            extra["fail_lines"] = [l for l in txt.splitlines() if "[FAIL]" in l][:20]
        elif tag.startswith("tx_ovl"):
            extra["verdict_line"] = [l for l in txt.splitlines() if "TX_OVL_GATE" in l][:5]
        elif tag.startswith("cfg_hold"):
            extra["pass_token"] = ("CFG_HOLD_PASS" in txt)
        elif tag.startswith("sndwnd"):
            extra["verdict_line"] = [l for l in txt.splitlines() if "SNDWND-GATE" in l]
        elif tag.startswith("p3sim"):
            extra["sig_lines"] = sorted(set(l.strip() for l in txt.splitlines()
                                            if ("MISMATCH" in l or "[FAIL]" in l or "P4b7 DIRECTED" in l)))
            extra["resp_sha"] = collect_resp(cdir)
        sent = sentinel_scan(cdir, t_step0)
        extra["sentinel"] = sent
        pre["gates"][tag] = {"rc": rec["rc"], "wall_s": rec["wall_s"],
                             "timeout": rec.get("timeout", False), **extra}
        log("GATE_RESULT %s rc=%s sentinel_hits=%d" % (tag, rec["rc"], sent["hit_count"]))
        save_status()

    # 41-gate matrix on ORIG then W1
    for tag, cdir in [("matrix_orig", orig_dir), ("matrix_w1", w1_dir)]:
        set_phase("pregate_" + tag)
        lp = os.path.join(RAW, tag + ".console.log")
        t_step0 = time.time()
        rec = run_step(tag, ["cmd", "/c", os.path.join(cdir, "sim", "p4gates", "run_matrix_p4dfix.bat")],
                       cdir, 10800, lp)
        pm = parse_matrix_log(cdir)
        drift = fp_drift_midrun(cdir)
        snap = os.path.join(RAW, tag + "_matrix_p4dfix.log")
        if os.path.isfile(pm["raw_log_copy"]):
            shutil.copy2(pm["raw_log_copy"], snap)
        sent = sentinel_scan(cdir, t_step0)
        pre["gates"][tag] = {"rc": rec["rc"], "wall_s": rec["wall_s"], "timeout": rec.get("timeout", False),
                             "matrix": pm, "midrun_fp": drift, "sentinel": sent}
        log("GATE_RESULT %s rc=%s gates=%d sentinel_hits=%d" % (tag, rec["rc"], pm["gate_count"], sent["hit_count"]))
        save_status()

    # ---- Pre-registered pre-gate decision ----
    g = pre["gates"]
    failed_orig = {k for k, v in g["matrix_orig"]["matrix"]["gates"].items() if v != 0}
    failed_w1 = {k for k, v in g["matrix_w1"]["matrix"]["gates"].items() if v != 0}
    new_failed = sorted(failed_w1 - failed_orig)
    reasons = []
    if g["rfcseq_w1"]["rc"] != 0 or not any("RFCSEQ-GATE: PASS" in l for l in g["rfcseq_w1"].get("verdict_line", [])):
        reasons.append("rfcseq_w1 failed (rc=%s, verdict=%s)" % (g["rfcseq_w1"]["rc"], g["rfcseq_w1"].get("verdict_line")))
    if g["rfcseq_orig"]["rc"] != 0:
        reasons.append("rfcseq_orig failed (rc=%s)" % g["rfcseq_orig"]["rc"])
    if g["tx_ovl_w1"]["rc"] != 0:
        reasons.append("tx_ovl_w1 rc=%s != 0" % g["tx_ovl_w1"]["rc"])
    if g["tx_ovl_orig"]["rc"] != 0:
        reasons.append("tx_ovl_orig rc=%s != 0" % g["tx_ovl_orig"]["rc"])
    if g["cfg_hold_w1"]["rc"] != 0:
        reasons.append("cfg_hold_w1 rc=%s != 0" % g["cfg_hold_w1"]["rc"])
    if g["cfg_hold_orig"]["rc"] != 0:
        reasons.append("cfg_hold_orig rc=%s != 0" % g["cfg_hold_orig"]["rc"])
    if g["sndwnd_w1"]["rc"] != 0 or not any("SNDWND-GATE: PASS" in l for l in g["sndwnd_w1"].get("verdict_line", [])):
        reasons.append("sndwnd_w1 failed (rc=%s, verdict=%s)" % (g["sndwnd_w1"]["rc"], g["sndwnd_w1"].get("verdict_line")))
    if g["sndwnd_orig"]["rc"] != 0:
        reasons.append("sndwnd_orig rc=%s != 0" % g["sndwnd_orig"]["rc"])
    if g["p3sim_w1"]["rc"] != g["p3sim_orig"]["rc"]:
        reasons.append("p3sim rc differs orig=%s w1=%s" % (g["p3sim_orig"]["rc"], g["p3sim_w1"]["rc"]))
    if g["p3sim_orig"].get("resp_sha") != g["p3sim_w1"].get("resp_sha"):
        reasons.append("p3sim resp_*.memh sha differs orig vs w1")
    if g["p3sim_orig"].get("sig_lines") != g["p3sim_w1"].get("sig_lines"):
        reasons.append("p3sim fail/mismatch signature differs orig vs w1")
    if new_failed:
        reasons.append("matrix new failing gates on W1 vs ORIG: %s" % new_failed)
    if g["matrix_orig"]["rc"] != 0:
        reasons.append("matrix_orig rc=%s != 0 (baseline not clean; examine before proceeding)" % g["matrix_orig"]["rc"])
    if g["matrix_w1"]["rc"] != 0:
        reasons.append("matrix_w1 rc=%s != 0" % g["matrix_w1"]["rc"])
    if len(g["matrix_w1"]["matrix"]["gates"]) != 41 or len(g["matrix_orig"]["matrix"]["gates"]) != 41:
        reasons.append("matrix gate count != 41 (orig=%d w1=%d)" % (
            len(g["matrix_orig"]["matrix"]["gates"]), len(g["matrix_w1"]["matrix"]["gates"])))
    for mt in ("matrix_orig", "matrix_w1", "p3sim_orig", "p3sim_w1"):
        if not g[mt].get("resp_sha") and mt.startswith("p3sim"):
            reasons.append("%s: no resp_*.memh collected" % mt)
    for mt in ("matrix_orig", "matrix_w1"):
        d = g[mt]["midrun_fp"]
        if not d.get("found") or not d.get("compile_clean_midrun"):
            reasons.append("%s mid-run rtl/board/tb fingerprint drift or missing fp: %s" % (mt, d))
    sent_hits = {k: v.get("sentinel", {}).get("hit_count", 0) for k, v in g.items() if v.get("sentinel", {}).get("hit_count", 0) > 0}
    if sent_hits:
        reasons.append("isolation sentinel hits (main-repo markers in clone logs): %s" % sent_hits)

    pre["orig_matrix_failed_gates"] = sorted(failed_orig)
    pre["w1_matrix_failed_gates"] = sorted(failed_w1)
    pre["matrix_new_failed_on_w1"] = new_failed
    pre["p3sim_rc_note"] = "p3sim plain tb_tcp_rx has known pre-existing hard-mode MISMATCH (same at HEAD); rule = rc/signature/resp sha equal between ORIG and W1"
    pre["sentinel_hit_steps"] = sent_hits
    pre["proceed_to_M"] = (len(reasons) == 0)
    pre["proceed_blockers"] = reasons
    with open(os.path.join(RAW, "pregate_summary.json"), "w", encoding="utf-8", newline="\n") as f:
        json.dump(pre, f, ensure_ascii=False, indent=2)
    log("PREGATE_SUMMARY proceed_to_M=%s blockers=%s new_failed=%s orig_failed=%s" % (
        pre["proceed_to_M"], reasons, new_failed, sorted(failed_orig)))
    set_phase("PREGATE_DONE_" + ("PROCEED" if pre["proceed_to_M"] else "STOP"))
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as e:
        import traceback
        log("PREGATE_EXCEPTION: %r" % e)
        traceback.print_exc()
        STATUS["exception"] = repr(e)
        STATUS["phase"] = "EXCEPTION"
        save_status()
        sys.exit(2)
