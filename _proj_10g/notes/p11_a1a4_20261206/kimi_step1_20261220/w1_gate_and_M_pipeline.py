#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Authorized Step-1 continuation pipeline (user 2026-12-20 directives 1, 2, 3):
Stage 1: W1 pre-gate simulation gates in isolated clones OUTSIDE main repo.
Stage 2: build M (BOTH = 0x63 source 30d72065 + W1 tcp_rx.v, BID 0x6A) in isolated clone,
         fixed 0x63 strategy/env via unmodified tracked bat, immediate post-build archive.

Never touches main working tree files, never runs xsim and Vivado concurrently (waits for
global EDA process list to be empty before each step), never writes QSPI, never programs board.
All raw large artifacts (DCP/bit) stay in D:/p11_isolated/artifacts/...; compact evidence and
manifests go to kimi_step1_20261220/raw/w1_pregate/ and raw/build_M/.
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
RAW_G = os.path.join(HERE, "raw", "w1_pregate")
RAW_B = os.path.join(HERE, "raw", "build_M")
ISO_ROOT = r"D:\p11_isolated"
# Base source commit is resolved from exact ref 30d72065 via git rev-parse in main().
PY = sys.executable
XV = r"C:\AMDDesignTools\2025.2\Vivado\bin"
ORIG_A_SHA = "793761589de8089325c9f2f94986a696e1b198b978bfef341f370d0975a2b9f1"
os.makedirs(RAW_G, exist_ok=True)
os.makedirs(RAW_B, exist_ok=True)
os.makedirs(ISO_ROOT, exist_ok=True)

STATUS = {
    "phase": "init",
    "steps": [],
    "started_local": time.strftime("%F %T"),
}
STATUS_PATH = os.path.join(RAW_G, "status.json")


def log(msg):
    s = "[%s] %s" % (time.strftime("%F %T"), msg)
    print(s, flush=True)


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
                       universal_newlines=True, timeout=30)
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
    rec = {"name": name, "args": args, "cwd": cwd, "t_start": time.strftime("%F %T"), "log": log_path}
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
    # --no-local copies pack objects (no hardlinks, no alternates): self-contained and read-only on source .git.
    rc, out = run_capture(["git", "clone", "--no-local", "--no-checkout", ROOT, dest],
                          timeout=600)
    if rc != 0:
        raise RuntimeError("git clone failed: %s" % out.decode("utf-8", "replace")[-1000:])
    rc, out = run_capture(["git", "-C", dest, "config", "core.autocrlf", "true"])
    assert rc == 0
    rc, out = run_capture(["git", "-C", dest, "checkout", "--detach", commit], timeout=300)
    assert rc == 0, "checkout failed: %s" % out.decode("utf-8", "replace")[-1000:]
    rc, out = run_capture(["git", "-C", dest, "status", "--porcelain"])
    assert rc == 0 and out.strip() == b"", "fresh clone not clean: %s" % out.decode("utf-8", "replace")[:500]
    # Populate gitignored HLS live dir required by matrix p4env REQUIRED_DIRS (read-only copy from main tree).
    src_hls = os.path.join(ROOT, "hls", "slowstack_prj", "solution1", "syn", "verilog")
    dst_hls = os.path.join(dest, "hls", "slowstack_prj", "solution1", "syn", "verilog")
    shutil.copytree(src_hls, dst_hls, dirs_exist_ok=True)
    # Record deterministic hash of this HLS copy for manifest binding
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
    assert orig_crlf == orig_lf, "tcp_rx.v expected pure CRLF on Windows checkout, got crlf=%d lf=%d" % (orig_crlf, orig_lf)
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
    rc, out = run_capture(["git", "-C", w1_dir, "diff", "--name-only"])
    assert rc == 0 and out.decode().strip().replace("\\", "/") == "rtl/tcp_rx.v", "W1 clone touched extra files: %r" % out

    # W1 rfcseq bat: change ONLY A_SHA binding line to W1 file sha so all built-in hash guards & frozen response SHAs still run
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

    # 1. Fast unit gates first (rfcseq full 8-arm official gate, tx_ovl, cfg_hold)
    for tag, cdir, bat_rel, cwd_rel, to, bat_override in [
        ("rfcseq_orig", orig_dir, r"sim\p3sim_rfc\run_rfcseq_gate.bat", r"sim\p3sim_rfc", 2400, None),
        ("rfcseq_w1", w1_dir, r"sim\p3sim_rfc\run_rfcseq_gate.bat", r"sim\p3sim_rfc", 2400, None),
        ("tx_ovl_orig", orig_dir, r"sim\p7b_stagec_tx\run_tx_ovl_gate.bat", r"sim\p7b_stagec_tx", 2400, None),
        ("tx_ovl_w1", w1_dir, r"sim\p7b_stagec_tx\run_tx_ovl_gate.bat", r"sim\p7b_stagec_tx", 2400, None),
        ("cfg_hold_orig", orig_dir, r"sim\cfg_hold\run_tb_cfg_field_hold.bat", r"sim\cfg_hold", 900, None),
        ("cfg_hold_w1", w1_dir, r"sim\cfg_hold\run_tb_cfg_field_hold.bat", r"sim\cfg_hold", 900, None),
    ]:
        args = ["cmd", "/c", os.path.join(cdir, bat_rel)]
        set_phase("pregate_" + tag)
        lp = os.path.join(RAW_G, tag + ".console.log")
        rec = run_step(tag, args, os.path.join(cdir, cwd_rel), to, lp)
        txt = open(lp, encoding="utf-8", errors="replace").read()
        extra = {}
        if tag.startswith("rfcseq"):
            extra["verdict_line"] = [l for l in txt.splitlines() if l.startswith("RFCSEQ-GATE:")]
            extra["fail_lines"] = [l for l in txt.splitlines() if "[FAIL]" in l][:20]
        elif tag.startswith("tx_ovl"):
            extra["verdict_line"] = [l for l in txt.splitlines() if l.startswith("TX_OVL_GATE:")]
        elif tag.startswith("cfg_hold"):
            extra["pass_token"] = ("CFG_HOLD_PASS" in txt)
        pre["gates"][tag] = {"rc": rec["rc"], "wall_s": rec["wall_s"], "timeout": rec.get("timeout", False), **extra}
        save_status()

    # 2. 41-gate matrix on ORIG then W1
    for tag, cdir in [("matrix_orig", orig_dir), ("matrix_w1", w1_dir)]:
        set_phase("pregate_" + tag)
        lp = os.path.join(RAW_G, tag + ".console.log")
        rec = run_step(tag, ["cmd", "/c", os.path.join(cdir, "sim", "p4gates", "run_matrix_p4dfix.bat")], cdir, 7200, lp)
        pm = parse_matrix_log(cdir)
        drift = fp_drift_midrun(cdir)
        # Preserve a copy of matrix log snapshot named per arm in raw (overwritten next run otherwise; archived now)
        snap = os.path.join(RAW_G, tag + "_matrix_p4dfix.log")
        if os.path.isfile(pm["raw_log_copy"]):
            shutil.copy2(pm["raw_log_copy"], snap)
        pre["gates"][tag] = {"rc": rec["rc"], "wall_s": rec["wall_s"], "timeout": rec.get("timeout", False),
                            "matrix": pm, "midrun_fp": drift}
        save_status()

    # Pre-gate proceed rule
    g = pre["gates"]
    failed_orig = {k for k, v in g["matrix_orig"]["matrix"]["gates"].items() if v != 0}
    failed_w1 = {k for k, v in g["matrix_w1"]["matrix"]["gates"].items() if v != 0}
    new_failed = sorted(failed_w1 - failed_orig)
    reasons = []
    if g["rfcseq_w1"]["rc"] != 0 or not any("RFCSEQ-GATE: PASS" in l for l in g["rfcseq_w1"].get("verdict_line", [])):
        reasons.append("rfcseq_w1 failed (rc=%s, verdict=%s)" % (g["rfcseq_w1"]["rc"], g["rfcseq_w1"].get("verdict_line")))
    if new_failed:
        reasons.append("matrix new failing gates on W1 vs ORIG: %s" % new_failed)
    if len(g["matrix_w1"]["matrix"]["gates"]) != 41 or len(g["matrix_orig"]["matrix"]["gates"]) != 41:
        reasons.append("matrix gate count != 41 (orig=%d w1=%d)" % (len(g["matrix_orig"]["matrix"]["gates"]), len(g["matrix_w1"]["matrix"]["gates"])))
    for mt in ("matrix_orig", "matrix_w1"):
        d = g[mt]["midrun_fp"]
        if not d.get("found") or not d.get("compile_clean_midrun"):
            reasons.append("%s mid-run rtl/board/tb fingerprint drift or missing fp: %s" % (mt, d))
    for tg in ("tx_ovl_w1", "cfg_hold_w1"):
        if g[tg]["rc"] != 0:
            reasons.append("%s rc=%s != 0 (orig rc=%s)" % (tg, g[tg]["rc"], g[tg.replace("_w1", "_orig")]["rc"]))

    pre["orig_matrix_failed_gates"] = sorted(failed_orig)
    pre["w1_matrix_failed_gates"] = sorted(failed_w1)
    pre["matrix_new_failed_on_w1"] = new_failed
    pre["proceed_to_M"] = (len(reasons) == 0)
    pre["proceed_blockers"] = reasons
    with open(os.path.join(RAW_G, "pregate_summary.json"), "w", encoding="utf-8", newline="\n") as f:
        json.dump(pre, f, ensure_ascii=False, indent=2)
    log("PREGATE_SUMMARY proceed_to_M=%s blockers=%s new_failed=%s orig_failed=%s" % (
        pre["proceed_to_M"], reasons, new_failed, sorted(failed_orig)))

    if not pre["proceed_to_M"]:
        set_phase("STOPPED_AT_PREGATE_FAIL")
        with open(os.path.join(RAW_G, "pipeline_final.json"), "w", encoding="utf-8", newline="\n") as f:
            json.dump({"pipeline_status": "STOPPED_AT_PREGATE_FAIL", "pregate": pre}, f, ensure_ascii=False, indent=2)
        return 0

    # ---- Stage 2: Build M (BOTH = 0x63 source 30d72065 + W1 tcp_rx.v, BID 0x6A) ----
    set_phase("build_M_0x6A")
    # Verify BID 0x6A unused in tracked BUILD_ID history and current tree
    rc, out = run_capture(["git", "log", "--format=%H", "-S", "0000006A", "--", "board/wrapper_p4.v"], cwd=ROOT)
    assert rc == 0 and out.strip() == b"", "BID 0x6A already appears in wrapper history!"
    rc, out = run_capture(["git", "grep", "-n", "0000006A", "HEAD", "--", "board/wrapper_p4.v"], cwd=ROOT)
    assert out.strip() == b"", "BID 0x6A already in HEAD wrapper!"

    bdir = os.path.join(ISO_ROOT, "build_M_0x6A_" + stamp)
    make_clone(bdir, base_full)
    w1_tcp_sha_b = apply_w1_file(os.path.join(bdir, "rtl", "tcp_rx.v"))
    assert w1_tcp_sha_b == w1_tcp_sha, "tcp_rx W1 sha differs between gate and build clones!"
    wp = os.path.join(bdir, "board", "wrapper_p4.v")
    wb = open(wp, "rb").read()
    old_bid = b"32'h00000063"
    new_bid = b"32'h0000006A"
    assert wb.count(old_bid) == 1
    open(wp, "wb").write(wb.replace(old_bid, new_bid, 1))
    rc, out = run_capture(["git", "-C", bdir, "diff", "--name-only"])
    changed_files = sorted(l.strip().replace("\\", "/") for l in out.decode().splitlines() if l.strip())
    assert changed_files == ["board/wrapper_p4.v", "rtl/tcp_rx.v"], "unexpected M diff files: %s" % changed_files

    # Verify build dependencies exist in clone
    for rel in [
        "_proj_pcie/rtl/axi_regs.v",
        "_proj_10g/notes/p8_axis_conf_20261011/work/cfg_st_post_gen.txt",
        "_proj_10g/notes/p8_axis_conf_20261011/work/cfg_mm_post_gen.txt",
        "_proj_10g/notes/p11_synfix_20261105/hls_archive_p11fix_fin_r1_r3b2/udp_echo.v",
        "_proj_10g/notes/p11_a1a4_20261206/run_build_0x63_winid_exploreprpo.bat",
        "board/run_build_p7b_ku5p.bat",
        "board/build_p7b_ku5p.tcl",
        "board/wrapper_p4.v",
    ]:
        assert os.path.isfile(os.path.join(bdir, rel)), "missing build dep in clone: %s" % rel

    build_meta = {
        "base_commit": base_full, "build_id_hex": "0x6A", "build_id_full": "0x0000006A",
        "quadrant": "FIX_W1 (BOTH)", "impl_strategy": "Performance_ExplorePostRoutePhysOpt",
        "synth_strategy": "Flow_PerfOptimized_high", "hls_variant": "p11fix_fin_r1_r3b2",
        "changed_files_vs_30d72065": changed_files,
        "tcp_rx_w1_sha256": w1_tcp_sha_b,
        "tcp_tx_frame_sha256_disk": sha256_file(os.path.join(bdir, "rtl", "tcp_tx_frame.v")),
        "wrapper_p4_sha256_disk": sha256_file(wp),
        "build_clone_dir": bdir,
        "env_bat": "unmodified tracked _proj_10g/notes/p11_a1a4_20261206/run_build_0x63_winid_exploreprpo.bat",
    }
    with open(os.path.join(RAW_B, "build_M_input_manifest.json"), "w", encoding="utf-8", newline="\n") as f:
        json.dump(build_meta, f, ensure_ascii=False, indent=2)

    bat_console = os.path.join(RAW_B, "M_bat_console.log")
    tb = run_step("build_M_0x6A",
                  ["cmd", "/c", os.path.join(bdir, "_proj_10g", "notes", "p11_a1a4_20261206", "run_build_0x63_winid_exploreprpo.bat")],
                  os.path.join(bdir, "board"), 10800, bat_console)
    # Immediate post-build archive (before any other build could run)
    t_arc0 = time.time()
    arc_big = os.path.join(ISO_ROOT, "artifacts", "M_0x6A_" + stamp)
    os.makedirs(arc_big, exist_ok=False)
    impl = os.path.join(bdir, "vivado_prj", "p7b_ku5p_prj.runs", "impl_1")
    copied = []
    for fn in os.listdir(impl) if os.path.isdir(impl) else []:
        if fn.endswith(".dcp") or fn.startswith("wrapper_p4.bit"):
            src = os.path.join(impl, fn)
            if os.path.isfile(src):
                shutil.copy2(src, os.path.join(arc_big, fn))
                copied.append(fn)
    # Also copy small board reports & stdout into BOTH big archive and compact repo research raw/build_M
    bdir_board = os.path.join(bdir, "board")
    compact_names = []
    for fn in os.listdir(bdir_board):
        if fn.startswith("p7b_ku5p_") and (fn.endswith(".rpt") or fn.endswith(".txt")):
            src = os.path.join(bdir_board, fn)
            if os.path.isfile(src) and os.path.getsize(src) < 8 * 1024 * 1024:
                shutil.copy2(src, os.path.join(arc_big, fn))
                shutil.copy2(src, os.path.join(RAW_B, fn))
                compact_names.append(fn)
    shutil.copy2(bat_console, os.path.join(arc_big, "M_bat_console.log"))

    # Parse key readings
    stdout_p = os.path.join(arc_big, "p7b_ku5p_stdout.txt")
    stdout_txt = open(stdout_p, encoding="utf-8", errors="replace").read() if os.path.isfile(stdout_p) else ""
    timing_p = os.path.join(arc_big, "p7b_ku5p_timing.rpt")
    timing_txt = open(timing_p, encoding="utf-8", errors="replace").read() if os.path.isfile(timing_p) else ""

    def first_val(key):
        m = re.search(r"^" + re.escape(key) + r"\s*=\s*(\S+)", stdout_txt, re.M)
        return m.group(1) if m else None

    wns = first_val("P7B_WNS")
    whs = first_val("P7B_WHS")
    fam_min = first_val("P11_STA_TCB_MIN")
    verdicts = [l.strip() for l in stdout_txt.splitlines() if l.startswith("P7B_VERDICT") and not l.lstrip().startswith("#")]
    bit_files = [fn for fn in sorted(copied) if fn.startswith("wrapper_p4.bit")]
    clean_bit = os.path.join(arc_big, "wrapper_p4.bit")
    fam_fail_bit = os.path.join(arc_big, "wrapper_p4.bit.STA_FAMILY_FAIL")
    tim_fail_bit = os.path.join(arc_big, "wrapper_p4.bit.TIMING_FAIL")
    all_timing_met = "All user specified timing constraints are met" in timing_txt

    def wf(s):
        try:
            return float(s)
        except Exception:
            return None

    wns_f, whs_f = wf(wns), wf(whs)
    global_met = (wns_f is not None and wns_f > 0 and whs_f is not None and whs_f >= 0
                  and all_timing_met)
    if tb["rc"] == 0 and os.path.isfile(clean_bit) and global_met and "P7B_VERDICT = OK" in stdout_txt:
        cls = "PRODUCT_GATE_PASS"
    elif global_met and os.path.isfile(fam_fail_bit) and "P7B_VERDICT = STA_FAMILY_FAIL" in stdout_txt:
        cls = "EXPERIMENT_CANDIDATE"
    else:
        cls = "GLOBAL_TIMING_FAIL_OR_BUILD_FAIL"

    manifest = dict(build_meta)
    manifest.update({
        "bat_rc": tb["rc"], "build_wall_s": tb["wall_s"], "archive_wall_s": round(time.time() - t_arc0, 2),
        "P7B_WNS": wns, "P7B_WHS": whs, "P11_STA_TCB_MIN": fam_min,
        "P7B_VERDICT_lines": verdicts, "all_user_timing_constraints_met_in_rpt": all_timing_met,
        "bit_files_archived": bit_files, "classification": cls,
        "global_timing_met_rule": "WNS>0 and WHS>=0 and timing.rpt 'All user specified timing constraints are met'",
        "user_experiment_rule": "User 2026-12-20 #2/#3: global-met family-miss allowed as EXPERIMENT_CANDIDATE (JTAG volatile experimental burn only, not product timing signoff); global-timing-fail NOT pre-approved.",
    })
    # SHA256SUMS for immutable big archive
    sha_lines = []
    for fn in sorted(os.listdir(arc_big)):
        fp = os.path.join(arc_big, fn)
        if os.path.isfile(fp) and fn not in ("SHA256SUMS.txt", "MANIFEST.json"):
            sha_lines.append("%s  %s" % (sha256_file(fp), fn))
    with open(os.path.join(arc_big, "SHA256SUMS.txt"), "w", encoding="ascii", newline="\n") as f:
        f.write("\n".join(sha_lines) + "\n")
    with open(os.path.join(arc_big, "MANIFEST.json"), "w", encoding="utf-8", newline="\n") as f:
        json.dump(manifest, f, ensure_ascii=False, indent=2)
    with open(os.path.join(RAW_B, "MANIFEST.json"), "w", encoding="utf-8", newline="\n") as f:
        json.dump(manifest, f, ensure_ascii=False, indent=2)
    shutil.copy2(os.path.join(arc_big, "SHA256SUMS.txt"), os.path.join(RAW_B, "SHA256SUMS.txt"))

    final = {"pipeline_status": "DONE", "classification": cls, "pregate": pre, "build_M": manifest,
             "big_archive_dir": arc_big}
    with open(os.path.join(RAW_B, "pipeline_final.json"), "w", encoding="utf-8", newline="\n") as f:
        json.dump(final, f, ensure_ascii=False, indent=2)
    set_phase("DONE_" + cls)
    log("PIPELINE_DONE classification=%s WNS=%s WHS=%s fam_min=%s bit_files=%s arc=%s" % (
        cls, wns, whs, fam_min, bit_files, arc_big))
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as e:
        import traceback
        log("PIPELINE_EXCEPTION: %r" % e)
        traceback.print_exc()
        STATUS["exception"] = repr(e)
        STATUS["phase"] = "EXCEPTION"
        save_status()
        sys.exit(2)
