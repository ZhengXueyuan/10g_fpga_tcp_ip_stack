#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""One-shot offline verifier for kimi's 2026-12-20 Step-1 research artifacts.

No EDA tools are launched. Checks sha anchors, archived SHA256SUMS integrity, key
verdict JSONs, Python syntax, self-test of kimi_a13_verdict.py, and tracked-file mtimes.
Writes raw/verification_report.txt and exits 0 iff all checks pass.
"""
import hashlib
import json
import os
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
PARENT = os.path.dirname(HERE)
ROOT = os.path.abspath(os.path.join(HERE, "..", "..", "..", ".."))
RAW = os.path.join(HERE, "raw")
PY = sys.executable

report = []
checks = {}


def log(s):
    report.append(s)
    print(s)


def sha256_file(p):
    h = hashlib.sha256()
    with open(p, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def main():
    # 1. Bitstream anchors
    b63 = os.path.join(PARENT, "bits", "wrapper_p4_0x63.bit")
    b5c = os.path.join(PARENT, "bits", "wrapper_p4_0x5C.bit")
    s63 = sha256_file(b63)
    s5c = sha256_file(b5c)
    checks["bit_0x63_sha256"] = (s63 == "6f17a7d8c0121636d701ff2def81d5140f10e00bd83b68f366b92e0659de4495")
    checks["bit_0x5C_sha256"] = (s5c == "11e94eabd33fd63cd1d339ca719967452e3bc67d44072142d6bfc345a8bee3f7")
    log("0x63 sha=%s ok=%s" % (s63, checks["bit_0x63_sha256"]))
    log("0x5C sha=%s ok=%s" % (s5c, checks["bit_0x5C_sha256"]))

    # 2. Archived 0x63 SHA256SUMS (17 files) still untouched
    arc63 = os.path.join(ROOT, "_proj_10g", "notes", "p7b_build_archive", "20261219_205000_0x63")
    p = subprocess.run(["sha256sum", "-c", "SHA256SUMS.txt"], cwd=arc63, stdout=subprocess.PIPE,
                       stderr=subprocess.STDOUT, universal_newlines=True)
    ok_lines = [l for l in p.stdout.splitlines() if l.endswith(": OK")]
    checks["archive_0x63_sha256sums_17_ok"] = (p.returncode == 0 and len(ok_lines) == 17)
    log("archive 0x63 SHA256SUMS rc=%d ok_files=%d (expect 17)" % (p.returncode, len(ok_lines)))

    # 3. Clean 30-run matrix key metrics
    res30 = json.load(open(os.path.join(RAW, "xsim", "results.json"), encoding="utf-8"))["results"]
    by = {(r["variant"], r["name"]): r for r in res30}
    clean10_names = [n for n in sorted(set(r["name"] for r in res30)) if n != "anchor_i3_rr_p0"]
    # clean8 fast-RTO subset (10 arms excluding anchor and brto*)
    fast_clean_names = [n for n in clean10_names if not n.startswith("brto_")]
    checks["clean30_total_records_30"] = (len(res30) == 30)
    checks["fix_hole_zero_all_10_clean_fastRTO"] = all(
        by[("FIX", n)].get("max_hole_all") == 0 and by[("FIX", n)].get("max_hole_late") == 0 and by[("FIX", n)].get("closed_stale_sum") == 0
        for n in fast_clean_names) and len(fast_clean_names) == 10
    checks["base_hole_nonzero_all_10_clean_fastRTO"] = all(
        by[("BASE", n)].get("max_hole_late", 0) > 0 for n in fast_clean_names)
    checks["all_30_max_tx_run_eq_1"] = all(r.get("max_tx_run") == 1 for r in res30)
    log("clean10 fast-RTO count=%d fix_hole0=%s base_hole>0=%s all max_tx_run==1: %s" % (
        len(fast_clean_names), checks["fix_hole_zero_all_10_clean_fastRTO"],
        checks["base_hole_nonzero_all_10_clean_fastRTO"], checks["all_30_max_tx_run_eq_1"]))
    for nm in ("brto_clean_burst_p0", "brto_clean_burst_p1"):
        f = by[("FIX", nm)]
        log("residual %s FIX frames=%s min_prog=%s hole_all=%s hole_late=%s" % (
            nm, f.get("stat_frames"), f.get("min_prog"), f.get("max_hole_all"), f.get("max_hole_late")))
    checks["fix_brto_burst_reproducible_minprog_2920"] = all(
        by[("FIX", nm)].get("min_prog") == 2920 and by[("FIX", nm)].get("max_hole_late") == 0 for nm in
        ("brto_clean_burst_p0", "brto_clean_burst_p1"))

    # 4. Candidate A RX PEND verdict
    vp = json.load(open(os.path.join(RAW, "xsim_rxpend", "verdict.json"), encoding="utf-8"))
    checks["rxpend_all_expectations_met"] = bool(vp.get("ALL_EXPECTATIONS_MET"))
    log("rxpend commits ORIG=%s FIXID=%s" % (vp.get("scen0_orig_rx_commit_lines"), vp.get("scen0_fixid_rx_commit_lines")))

    # 5. WIN TEAR verdict
    wt = json.load(open(os.path.join(RAW, "xsim_win_tear", "verdict.json"), encoding="utf-8"))
    orig_seq = [wt["orig_trials"][str(i)]["false_open"] for i in range(8)]
    fix_seq = [wt["orderfix_trials"][str(i)]["false_open"] for i in range(8)]
    checks["win_tear_all_expectations_met"] = bool(wt.get("ALL_EXPECTATIONS_MET"))
    checks["win_tear_expected_false_open_counts"] = (orig_seq == [1, 4, 1, 13, 2, 1, 1, 1] and fix_seq == [0] * 8)
    log("win_tear ORIG false_open=%s ORDER_FIX false_open=%s" % (orig_seq, fix_seq))

    # 6. W1 official compatibility
    w1 = json.load(open(os.path.join(RAW, "w1_regress", "summary.json"), encoding="utf-8"))
    checks["w1_official_compat_all_pass"] = bool(w1.get("ALL_COMPAT_PASS"))

    # 6b. 4-quadrant decomposition (O0/W1 x BASE/FIX)
    po = json.load(open(os.path.join(RAW, "xsim_pairorder", "results.json"), encoding="utf-8"))
    checks["po_32_records"] = (len(po) == 32)
    o0_rows = [r for r in po if r.get("quadrant", "").endswith("_O0")]
    o0_anch = [r.get("anchor_match") for r in o0_rows if "anchor_match" in r]
    o0_no_anch_names = set(r["name"] for r in o0_rows if "anchor_match" not in r)
    checks["po_o0_rows_16_anchored_14_all_true"] = (
        len(o0_rows) == 16 and len(o0_anch) == 14 and all(x is True for x in o0_anch)
        and o0_no_anch_names == {"brto_clean_burst_p1_ps64"})
    checks["po_fix_w1_all_8_pass"] = all(
        r.get("status") == "PASS" and r.get("max_hole_all") == 0 for r in po if r.get("quadrant") == "FIX_W1")
    po_by = {(r["quadrant"], r["name"]): r for r in po}
    synergy_ok = True
    for nm in ("brto_clean_burst_p0", "brto_clean_burst_p1"):
        for q in ("BASE_O0", "BASE_W1", "FIX_O0"):
            if po_by.get((q, nm), {}).get("status") != "FAIL":
                synergy_ok = False
        if po_by.get(("FIX_W1", nm), {}).get("status") != "PASS":
            synergy_ok = False
    checks["po_brto_burst_synergy_pattern"] = synergy_ok
    log("po records=%d o0_anchor_ok=%s synergy_pattern=%s" % (len(po), checks["po_o0_rows_16_anchored_14_all_true"], synergy_ok))

    # 6c. Persisted STA extra evidence (independent of TEMP)
    sta_extra = os.path.join(RAW, "sta_extra")
    for fn in ("setup_hist.txt", "hold_hist.txt", "tcb_all_reg.txt", "unsafe_pairs.txt",
               "lut_trace.txt", "recovery_removal_exact.txt", "check_timing_verbose.rpt"):
        fp = os.path.join(sta_extra, fn)
        checks["sta_extra_" + fn] = (os.path.isfile(fp) and os.path.getsize(fp) > 0)
    for fn in ("lut_summary_9.txt", "recovery_worst10_full.rpt"):
        fp = os.path.join(sta_extra, fn)
        checks["sta_extra_" + fn] = (os.path.isfile(fp) and os.path.getsize(fp) > 0)
    log("sta_extra persisted files present: %s" % all(v for k, v in checks.items() if k.startswith("sta_extra_")))

    # 6d. FIX_O0 end-of-sim stall mechanism probe (behaviorally bit-identical CONN lines)
    pm = json.load(open(os.path.join(RAW, "fixo0_end_probe", "probe_meta.json"), encoding="utf-8"))
    checks["fixo0_probe_all_checks_pass"] = bool(pm.get("ALL_PROBE_CHECKS_PASS"))
    log("fixo0 probe meta pass=%s" % pm.get("ALL_PROBE_CHECKS_PASS"))

    # 7. Python syntax & self-test
    pyfiles = [f for f in os.listdir(HERE) if f.endswith(".py")]
    syntax_ok = True
    for f in pyfiles:
        try:
            src = open(os.path.join(HERE, f), encoding="utf-8").read()
            compile(src, f, "exec")
        except Exception as e:
            syntax_ok = False
            log("SYNTAX ERR %s: %s" % (f, e))
    checks["all_py_syntax_ok"] = syntax_ok
    st = subprocess.run([PY, os.path.join(HERE, "kimi_a13_verdict.py"), "self-test"],
                        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, universal_newlines=True)
    checks["verdict_selftest_rc0"] = (st.returncode == 0 and "SELF_TEST_OK" in st.stdout)
    log("py files=%d syntax_ok=%s selftest rc=%d" % (len(pyfiles), syntax_ok, st.returncode))

    # 8. Tracked file mtimes & git diff summary (report only, with explicit check that none of our source files were modified)
    p = subprocess.run(["git", "diff", "--name-only"], cwd=ROOT, stdout=subprocess.PIPE, universal_newlines=True)
    mod_files = [l.strip() for l in p.stdout.splitlines() if l.strip()]
    recent = []
    for mf in mod_files:
        fp = os.path.join(ROOT, mf)
        if os.path.isfile(fp):
            mt = os.path.getmtime(fp)
            # Session research started 2026-12-20 ~21:00 local; flag anything touched after 2026-12-20 19:00 for human review
            cutoff = time.mktime((2026, 12, 20, 19, 0, 0, 0, 0, -1))
            if mt > cutoff:
                recent.append((mf, time.strftime("%F %T", time.localtime(mt))))
    checks["no_tracked_file_modified_after_19h_by_us_check"] = (len(recent) == 0)
    log("git tracked modified files (pre-existing dirty tree): %d; with mtime > 2026-12-20 19:00: %d %s" % (
        len(mod_files), len(recent), recent[:20]))
    # We explicitly verify core source files are clean vs HEAD
    for core in ("rtl/tcp_tx_frame.v", "rtl/tcb.v", "rtl/tcp_rx.v", "tb/tb_a13_crawl.v", "board/build_p7b_ku5p.tcl", "board/run_build_p7b_ku5p.bat"):
        rc = subprocess.run(["git", "diff", "--quiet", "HEAD", "--", core], cwd=ROOT).returncode
        checks["core_clean_" + core] = (rc == 0)
    log("core RTL/TB/build scripts git diff --quiet HEAD all clean: %s" % all(v for k, v in checks.items() if k.startswith("core_clean_")))

    # 7b. Main plan/report document completeness & clean encoding
    docp = os.path.join(PARENT, "KIMI_TIMING_MARGIN_AND_PRODUCT_PLAN_20261220.md")
    dtxt = open(docp, encoding="utf-8").read()
    checks["main_doc_sections_8_7_8_8_present"] = ("### 8.7 " in dtxt and "### 8.8 " in dtxt)
    checks["main_doc_no_stale_bucha_placeholders"] = ("补查" not in dtxt and "正在/稍后汇总" not in dtxt)
    checks["main_doc_no_ufffd_mojibake"] = ("\ufffd" not in dtxt)
    log("main doc lines=%d sec87/88=%s no_stale_bucha=%s no_ufffd=%s" % (
        len(dtxt.splitlines()), checks["main_doc_sections_8_7_8_8_present"],
        checks["main_doc_no_stale_bucha_placeholders"], checks["main_doc_no_ufffd_mojibake"]))

    all_ok = all(checks.values())
    with open(os.path.join(RAW, "verification_report.txt"), "w", encoding="utf-8", newline="\n") as f:
        f.write("VERIFY_RESEARCH REPORT generated=%s\n" % time.strftime("%F %T"))
        for k in sorted(checks):
            f.write("  %-52s %s\n" % (k, checks[k]))
        f.write("\n".join(report) + "\n")
        f.write("ALL_CHECKS_PASS=%s\n" % all_ok)
    print("ALL_CHECKS_PASS=%s" % all_ok)
    return 0 if all_ok else 1


if __name__ == "__main__":
    sys.exit(main())
