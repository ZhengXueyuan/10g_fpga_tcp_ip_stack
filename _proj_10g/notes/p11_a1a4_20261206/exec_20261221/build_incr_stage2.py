#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Stage 2 of KIMI plan §8.8 C: build M (BOTH = 0x63 source 30d72065 + W1 tcp_rx.v, BID 0x6A).

Creates a fresh isolated clone under D:/p11_isolated/, applies W1 to rtl/tcp_rx.v,
bumps BUILD_ID_V 0x63 -> 0x6A in board/wrapper_p4.v (single token), runs the
unmodified tracked 0x63 env bat (P11_IMPL_STRATEGY=Performance_ExplorePostRoutePhysOpt,
P11_SYNTH_STRATEGY=Flow_PerfOptimized_high, P11_STA_MIN_NS=0.049 ...), then immediately
archives DCP / bit* / reports / logs into D:/p11_isolated/artifacts/M_0x6A_<stamp>/
with SHA256SUMS.txt + MANIFEST.json, and a compact copy into raw/build_M/.

Never runs concurrently with other EDA: wait_no_eda before every step.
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
ARM_BID = os.environ.get("ARM_BID", "0x6A")
ARM_BAT = os.environ.get("ARM_BAT", "run_build_0x63_winid_exploreprpo.bat")
ARM_RAWSUB = os.environ.get("ARM_RAWSUB", "build_M")
RAW = os.path.join(HERE, "raw", ARM_RAWSUB)
ISO_ROOT = r"D:\p11_isolated"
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
    if os.environ.get("ARM_NO_WAIT") != "1":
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
    src_hls = os.path.join(ROOT, "hls", "slowstack_prj", "solution1", "syn", "verilog")
    dst_hls = os.path.join(dest, "hls", "slowstack_prj", "solution1", "syn", "verilog")
    shutil.copytree(src_hls, dst_hls, dirs_exist_ok=True)
    rc, out = run_capture(["git", "-C", dest, "status", "--porcelain"])
    assert out.strip() == b"", "tracked tree dirty after HLS copy: %s" % out.decode()[:500]
    return True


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


def main():
    for fn in ("pipeline_final.json", "MANIFEST.json"):
        assert not os.path.exists(os.path.join(RAW, fn)), "refuse overwrite: raw/build_M/%s exists" % fn
    base_full = git_full("30d72065")
    stamp = time.strftime("%Y%m%d_%H%M%S")
    STATUS["base_commit"] = base_full
    set_phase("verify_bid_unused")
    bid_hex8 = "%08X" % int(ARM_BID, 16)
    rc, out = run_capture(["git", "log", "--format=%H", "-S", bid_hex8, "--", "board/wrapper_p4.v"], cwd=ROOT)
    assert rc == 0 and out.strip() == b"", "BID %s already appears in wrapper history!" % ARM_BID
    rc, out = run_capture(["git", "grep", "-n", bid_hex8, "HEAD", "--", "board/wrapper_p4.v"], cwd=ROOT)
    assert out.strip() == b"", "BID %s already in HEAD wrapper!" % ARM_BID

    set_phase("setup_build_clone")
    bdir = os.path.join(ISO_ROOT, "build_%s_%s_%s" % (ARM_RAWSUB, ARM_BID, stamp))
    make_clone(bdir, base_full)
    tcp_orig_sha = sha256_file(os.path.join(bdir, "rtl", "tcp_rx.v"))
    assert tcp_orig_sha == ORIG_A_SHA, "clone tcp_rx sha %s != ORIG_A_SHA" % tcp_orig_sha
    w1_tcp_sha_b = apply_w1_file(os.path.join(bdir, "rtl", "tcp_rx.v"))
    assert w1_tcp_sha_b == W1_EXPECT_SHA, "tcp_rx W1 sha %s != expected %s" % (w1_tcp_sha_b, W1_EXPECT_SHA)
    wp = os.path.join(bdir, "board", "wrapper_p4.v")
    wb = open(wp, "rb").read()
    old_bid = b"32'h00000063"
    new_bid = ("32'h%08X" % int(ARM_BID, 16)).encode("ascii")
    assert wb.count(old_bid) == 1
    open(wp, "wb").write(wb.replace(old_bid, new_bid, 1))
    # arm env bat: copy from main repo (tracked file, may not exist at base commit) into clone notes dir
    src_bat = os.path.join(ROOT, "_proj_10g", "notes", "p11_a1a4_20261206", ARM_BAT)
    dst_bat = os.path.join(bdir, "_proj_10g", "notes", "p11_a1a4_20261206", ARM_BAT)
    if not os.path.isfile(dst_bat):
        assert os.path.isfile(src_bat), "arm bat missing in main repo: %s" % src_bat
        bt = open(src_bat, "rb").read()
        bt = bt  # verbatim copy (arm bat already carries its BID / ref DCP path)
        open(dst_bat, "wb").write(bt)
    # --- incremental implementation tcl patch (env-gated P11_INCR_DCP block) ---
    tclp = os.path.join(bdir, "board", "build_p7b_ku5p.tcl")
    tb_raw = open(tclp, "rb").read()
    nlb = b"\r\n" if b"\r\n" in tb_raw[:4000] else b"\n"
    a1 = b"reset_run impl_1" + nlb + b"catch {launch_runs impl_1 -to_step write_bitstream -jobs 8} e2"
    assert tb_raw.count(a1) == 1, "incr tcl anchor1 count=%d" % tb_raw.count(a1)
    incr_lines = [
        "# ---- P11 INCR (env-gated): project-mode incremental impl from an archived routed DCP ----",
        'set P11_INCR_DCP ""',
        'if {[info exists ::env(P11_INCR_DCP)] && $::env(P11_INCR_DCP) ne ""} {',
        '    set P11_INCR_DCP [file normalize $::env(P11_INCR_DCP)]',
        "}",
        'if {$P11_INCR_DCP ne ""} {',
        "    if {![file exists $P11_INCR_DCP]} {",
        '        puts "P11_INCR_DCP_MISSING = $P11_INCR_DCP"',
        '        puts "P7B_VERDICT = INCR_DCP_MISSING"',
        "        exit 1",
        "    }",
        '    set P11_INCR_DIRECTIVE "RuntimeOptimized"',
        '    if {[info exists ::env(P11_INCR_DIRECTIVE)] && $::env(P11_INCR_DIRECTIVE) ne ""} {',
        "        set P11_INCR_DIRECTIVE $::env(P11_INCR_DIRECTIVE)",
        "    }",
        "    set_property AUTO_INCREMENTAL_CHECKPOINT 0 [get_runs impl_1]",
        "    set_property INCREMENTAL_CHECKPOINT.DIRECTIVE $P11_INCR_DIRECTIVE [get_runs impl_1]",
        "    set_property INCREMENTAL_CHECKPOINT $P11_INCR_DCP [get_runs impl_1]",
        '    puts "P11_INCR_DCP = $P11_INCR_DCP"',
        '    puts "P11_INCR_DIRECTIVE = $P11_INCR_DIRECTIVE"',
        '    puts "P11_INCR_PROP = [get_property INCREMENTAL_CHECKPOINT [get_runs impl_1]]"',
        "} else {",
        '    puts "P11_INCR_DCP = <none>"',
        "}",
    ]
    blk = nlb.join(l.encode("ascii") for l in incr_lines) + nlb
    a1_new = b"reset_run impl_1" + nlb + blk + b"catch {launch_runs impl_1 -to_step write_bitstream -jobs 8} e2"
    tb_raw = tb_raw.replace(a1, a1_new, 1)
    a2 = b'catch {puts "P7B_IMPL_STATUS = [get_property STATUS [get_runs impl_1]]"}' + nlb
    assert tb_raw.count(a2) == 1, "incr tcl anchor2 count=%d" % tb_raw.count(a2)
    incr_ev = [
        'if {[info exists ::env(P11_INCR_DCP)] && $::env(P11_INCR_DCP) ne ""} {',
        '    set impl_log2 "${root_dir}/vivado_prj/${project_name}.runs/impl_1/runme.log"',
        "    set incr_used 0",
        "    if {[file exists $impl_log2]} {",
        "        set fh2 [open $impl_log2 r]",
        "        set itxt2 [read $fh2]",
        "        close $fh2",
        '        if {[string first "Incremental Compile tool flow is being used" $itxt2] >= 0} { set incr_used 1 }',
        "    }",
        '    puts "P11_INCR_ACTIVE = $incr_used"',
        "    foreach r {pre_placed placed routed} {",
        '        set rf "${root_dir}/vivado_prj/${project_name}.runs/impl_1/${top_module}_incremental_reuse_${r}.rpt"',
        '        puts "P11_INCR_RPT_${r}_EXISTS = [file exists $rf]"',
        "    }",
        "}",
    ]
    blk2 = nlb.join(l.encode("ascii") for l in incr_ev) + nlb
    tb_raw = tb_raw.replace(a2, a2 + blk2, 1)
    open(tclp, "wb").write(tb_raw)

    rc, out = run_capture(["git", "-C", bdir, "diff", "--name-only"])
    changed_files = sorted(l.strip().replace("\\", "/") for l in out.decode().splitlines() if l.strip())
    assert changed_files == ["board/build_p7b_ku5p.tcl", "board/wrapper_p4.v", "rtl/tcp_rx.v"], "unexpected M diff files: %s" % changed_files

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
        "base_commit": base_full, "build_id_hex": ARM_BID, "build_id_full": "0x%08X" % int(ARM_BID, 16),
        "quadrant": "FIX_W1 (BOTH)", "impl_strategy": "Performance_ExplorePostRoutePhysOpt",
        "synth_strategy": "Flow_PerfOptimized_high", "hls_variant": "p11fix_fin_r1_r3b2",
        "changed_files_vs_30d72065": changed_files,
        "tcp_rx_w1_sha256": w1_tcp_sha_b,
        "tcp_tx_frame_sha256_disk": sha256_file(os.path.join(bdir, "rtl", "tcp_tx_frame.v")),
        "wrapper_p4_sha256_disk": sha256_file(wp),
        "build_clone_dir": bdir,
        "env_bat": ARM_BAT,
    }
    with open(os.path.join(RAW, "build_M_input_manifest.json"), "w", encoding="utf-8", newline="\n") as f:
        json.dump(build_meta, f, ensure_ascii=False, indent=2)

    set_phase("build_arm_" + ARM_BID)
    bat_console = os.path.join(RAW, "arm_bat_console.log")
    tb = run_step("build_arm_" + ARM_BID,
                  ["cmd", "/c", os.path.join(bdir, "_proj_10g", "notes", "p11_a1a4_20261206", ARM_BAT)],
                  os.path.join(bdir, "board"), 10800, bat_console)

    set_phase("archive")
    t_arc0 = time.time()
    arc_big = os.path.join(ISO_ROOT, "artifacts", "%s_%s_%s" % (ARM_RAWSUB, ARM_BID, stamp))
    os.makedirs(arc_big, exist_ok=False)
    impl = os.path.join(bdir, "vivado_prj", "p7b_ku5p_prj.runs", "impl_1")
    copied = []
    for fn in os.listdir(impl) if os.path.isdir(impl) else []:
        if fn.endswith(".dcp") or fn.startswith("wrapper_p4.bit"):
            src = os.path.join(impl, fn)
            if os.path.isfile(src):
                shutil.copy2(src, os.path.join(arc_big, fn))
                copied.append(fn)
    bdir_board = os.path.join(bdir, "board")
    compact_names = []
    for fn in os.listdir(bdir_board):
        if fn.startswith("p7b_ku5p_") and (fn.endswith(".rpt") or fn.endswith(".txt")):
            src = os.path.join(bdir_board, fn)
            if os.path.isfile(src) and os.path.getsize(src) < 8 * 1024 * 1024:
                shutil.copy2(src, os.path.join(arc_big, fn))
                shutil.copy2(src, os.path.join(RAW, fn))
                compact_names.append(fn)
    # also runme logs from impl_1/synth_1 (small), plus a copy of the bat console
    for src_rel, dst_name in [
        (r"vivado_prj\p7b_ku5p_prj.runs\impl_1\runme.log", "runme_impl_1.log"),
        (r"vivado_prj\p7b_ku5p_prj.runs\synth_1\runme.log", "runme_synth_1.log"),
    ]:
        sp = os.path.join(bdir, src_rel)
        if os.path.isfile(sp):
            shutil.copy2(sp, os.path.join(arc_big, dst_name))
            shutil.copy2(sp, os.path.join(RAW, dst_name))
    shutil.copy2(bat_console, os.path.join(arc_big, "M_bat_console.log"))
    for fn in sorted(os.listdir(impl)) if os.path.isdir(impl) else []:
        if fn.startswith("wrapper_p4_incremental_reuse"):
            sp = os.path.join(impl, fn)
            if os.path.isfile(sp):
                shutil.copy2(sp, os.path.join(arc_big, fn))
                shutil.copy2(sp, os.path.join(RAW, fn))

    stdout_p = os.path.join(arc_big, "p7b_ku5p_stdout.txt")
    stdout_txt = open(stdout_p, encoding="utf-8", errors="replace").read() if os.path.isfile(stdout_p) else ""
    timing_p = os.path.join(arc_big, "p7b_ku5p_timing.rpt")
    timing_txt = open(timing_p, encoding="utf-8", errors="replace").read() if os.path.isfile(timing_p) else ""

    def first_val(key):
        m = re.search(r"(?m)^" + re.escape(key) + r"\s*=\s*(\S+)", stdout_txt)
        return m.group(1) if m else None

    def first_line(prefix):
        m = re.search(r"(?m)^" + re.escape(prefix) + r".*$", stdout_txt)
        return m.group(0).strip() if m else None

    wns = first_val("P7B_WNS")
    whs = first_val("P7B_WHS")
    wpws = first_val("P7B_WPWS")
    wns_db = first_val("P7B_TIMING_WNS_DB")
    wns_table = first_val("P7B_TIMING_WNS_TABLE")
    setup_fail = first_val("P7B_TIMING_SETUP_FAIL")
    hold_fail = first_val("P7B_TIMING_HOLD_FAIL")
    pw_fail = first_val("P7B_TIMING_PW_FAIL")
    timing_gate_line = first_line("P7B_TIMING_GATE")
    fam_min = first_val("P11_STA_TCB_MIN")
    fam_gate_line = first_line("P11_STA_TCB_GATE")
    fam_values = {}
    for m in re.finditer(r"(?m)^P11_STA_TCB_([A-Z0-9]+)\s*=\s*(\S+)", stdout_txt):
        if m.group(1) not in ("MIN", "GATE"):
            fam_values[m.group(1)] = m.group(2)
    verdicts = [l.strip() for l in stdout_txt.splitlines() if l.startswith("P7B_VERDICT")]
    hls_src_hash = first_line("HLS_SRC_HASH")
    hls_net_hash = first_line("HLS_NET_HASH")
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
    tbl_f = wf(wns_table)
    setup_i = int(setup_fail) if setup_fail is not None and setup_fail.lstrip("-").isdigit() else None
    hold_i = int(hold_fail) if hold_fail is not None and hold_fail.lstrip("-").isdigit() else None
    pw_i = int(pw_fail) if pw_fail is not None and pw_fail.lstrip("-").isdigit() else None
    gate_pass = bool(timing_gate_line and timing_gate_line.strip() == "P7B_TIMING_GATE = PASS")
    global_met = (wns_f is not None and wns_f > 0 and whs_f is not None and whs_f >= 0
                  and (wns_table is None or (tbl_f is not None and tbl_f > 0))
                  and setup_i == 0 and hold_i == 0 and pw_i == 0
                  and gate_pass and all_timing_met)
    anchored_ok = bool(re.search(r"(?m)^P7B_VERDICT = OK\s*$", stdout_txt))
    anchored_fam_fail = bool(re.search(r"(?m)^P7B_VERDICT = STA_FAMILY_FAIL\s*$", stdout_txt))
    anchored_tcb_pass = bool(fam_gate_line and fam_gate_line.strip() == "P11_STA_TCB_GATE = PASS")
    anchored_tcb_fail_min = bool(fam_gate_line and fam_gate_line.startswith("P11_STA_TCB_GATE = FAIL (min="))
    if tb["rc"] == 0 and os.path.isfile(clean_bit) and global_met and anchored_ok and anchored_tcb_pass:
        cls = "PRODUCT_GATE_PASS"
    elif (global_met and os.path.isfile(fam_fail_bit) and anchored_fam_fail
          and anchored_tcb_fail_min and fam_min is not None):
        cls = "EXPERIMENT_CANDIDATE"
    else:
        cls = "GLOBAL_TIMING_FAIL_OR_BUILD_FAIL"

    # env / threads records read from the clone (read-only)
    env_bat_path = os.path.join(bdir, "_proj_10g", "notes", "p11_a1a4_20261206", ARM_BAT)
    env_bat_txt = open(env_bat_path, encoding="utf-8", errors="replace").read() if os.path.isfile(env_bat_path) else ""
    env_from_bat = {}
    for m in re.finditer(r"(?m)^\s*set\s+(\S+?)=(\S*)\s*$", env_bat_txt):
        if m.group(1).upper().startswith("P11_"):
            env_from_bat[m.group(1)] = m.group(2)
    tcl_path = os.path.join(bdir, "board", "build_p7b_ku5p.tcl")
    tcl_txt = open(tcl_path, encoding="utf-8", errors="replace").read() if os.path.isfile(tcl_path) else ""
    m_mt = re.search(r"set_param\s+general\.maxThreads\s+(\d+)", tcl_txt)
    max_threads = m_mt.group(1) if m_mt else None

    incr_lines_out = [l.strip() for l in stdout_txt.splitlines() if l.startswith("P11_INCR")]
    key_lines = []
    for l in stdout_txt.splitlines():
        if re.search(r"^(P7B_WNS|P7B_WHS|P7B_WPWS|P7B_TIMING_|P11_STA_TCB|P7B_VERDICT|P7B_BIT|P7B DONE|HLS_)", l):
            key_lines.append(l.strip())
    manifest = dict(build_meta)
    manifest.update({
        "bat_rc": tb["rc"], "build_wall_s": tb["wall_s"], "archive_wall_s": round(time.time() - t_arc0, 2),
        "P7B_WNS": wns, "P7B_WHS": whs, "P7B_WPWS": wpws,
        "P7B_TIMING_WNS_DB": wns_db, "P7B_TIMING_WNS_TABLE": wns_table,
        "P7B_TIMING_SETUP_FAIL": setup_fail, "P7B_TIMING_HOLD_FAIL": hold_fail, "P7B_TIMING_PW_FAIL": pw_fail,
        "P7B_TIMING_GATE_line": timing_gate_line,
        "P11_STA_TCB_MIN": fam_min, "P11_STA_TCB_GATE_line": fam_gate_line,
        "P11_STA_TCB_families": fam_values,
        "P7B_VERDICT_lines": verdicts, "key_stdout_lines": key_lines,
        "hls_src_hash_line": hls_src_hash, "hls_net_hash_line": hls_net_hash,
        "env_from_bat": env_from_bat, "vivado_maxThreads": max_threads,
        "P11_INCR_lines": incr_lines_out,
        "impl_strategy": env_from_bat.get("P11_IMPL_STRATEGY", build_meta.get("impl_strategy")),
        "synth_strategy": env_from_bat.get("P11_SYNTH_STRATEGY", build_meta.get("synth_strategy")),
        "all_user_timing_constraints_met_in_rpt": all_timing_met,
        "bit_files_archived": bit_files, "classification": cls,
        "global_timing_met_rule": "P7B_WNS>0 and P7B_WHS>=0 and P7B_TIMING_SETUP_FAIL/HOLD_FAIL/PW_FAIL==0 and P7B_TIMING_GATE=PASS and timing.rpt all-met and (table WNS>0 if present)",
        "user_experiment_rule": "User 2026-12-20 #2/#3: global-met family-miss allowed as EXPERIMENT_CANDIDATE (JTAG volatile experimental burn only, not product timing signoff); global-timing-fail NOT pre-approved.",
    })
    sha_lines = []
    for fn in sorted(os.listdir(arc_big)):
        fp = os.path.join(arc_big, fn)
        if os.path.isfile(fp) and fn not in ("SHA256SUMS.txt", "MANIFEST.json"):
            sha_lines.append("%s  %s" % (sha256_file(fp), fn))
    with open(os.path.join(arc_big, "SHA256SUMS.txt"), "w", encoding="ascii", newline="\n") as f:
        f.write("\n".join(sha_lines) + "\n")
    with open(os.path.join(arc_big, "MANIFEST.json"), "w", encoding="utf-8", newline="\n") as f:
        json.dump(manifest, f, ensure_ascii=False, indent=2)
    with open(os.path.join(RAW, "MANIFEST.json"), "w", encoding="utf-8", newline="\n") as f:
        json.dump(manifest, f, ensure_ascii=False, indent=2)
    # raw-local SHA256SUMS covering only the files actually present in RAW
    raw_sha = []
    for fn in sorted(os.listdir(RAW)):
        fp = os.path.join(RAW, fn)
        if os.path.isfile(fp) and fn not in ("SHA256SUMS.txt", "MANIFEST.json"):
            raw_sha.append("%s  %s" % (sha256_file(fp), fn))
    with open(os.path.join(RAW, "SHA256SUMS.txt"), "w", encoding="ascii", newline="\n") as f:
        f.write("\n".join(raw_sha) + "\n")

    final = {"pipeline_status": "DONE", "classification": cls, "build_M": manifest,
             "big_archive_dir": arc_big}
    with open(os.path.join(RAW, "pipeline_final.json"), "w", encoding="utf-8", newline="\n") as f:
        json.dump(final, f, ensure_ascii=False, indent=2)
    set_phase("DONE_" + cls)
    log("BUILD_ARM_DONE classification=%s WNS=%s WHS=%s fam_min=%s bit_files=%s arc=%s" % (
        cls, wns, whs, fam_min, bit_files, arc_big))
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as e:
        import traceback
        log("BUILD_M_EXCEPTION: %r" % e)
        traceback.print_exc()
        STATUS["exception"] = repr(e)
        STATUS["phase"] = "EXCEPTION"
        save_status()
        sys.exit(2)
