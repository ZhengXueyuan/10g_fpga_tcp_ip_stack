#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Independent post-run evaluator for the W1 pre-gate (KIMI plan §8.8 B).

The live runner w1_pregate.py parsed the matrix log with the wrong pattern
(GATE lines are on stdout, not in matrix_p4dfix.log) and treats the known
pre-existing tx_ovl mutant-anchor breakage as a hard blocker. This script
re-derives every gate result from the raw console logs / matrix logs / clone
files and applies the pre-registered rules plus a machine-checked waiver for
tx_ovl (baseline gate broken, W1-independent):

  waiver_tx_ovl requires ALL of:
    - rc(orig) == rc(w1)
    - console text equal modulo clone root path
    - identical tcp_tx_frame sha line in both
    - w1 clone diff (tracked) == {rtl/tcp_rx.v, sim/p3sim_rfc/run_rfcseq_gate.bat}
      and orig clone diff (tracked) == {}
    - clone's sim/p7b_stagec_tx/run_tx_ovl_gate.bat contains 0 occurrences of "tcp_rx"
    - main-repo `mk_mut_tx.py --dry-run` (writes 0 bytes) reports DRYRUN FAIL with
      the same mutant anchor names seen in MUTFAIL lines of the console

Writes pregate_decision.json / pregate_decision.md next to this script's raw dir.
"""
import hashlib
import json
import os
import re
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", "..", "..", ".."))
RAW = os.path.join(HERE, "raw", "w1_pregate")

FROZEN_RESP = {
    "resp_tcp_rx.memh": "7c95315f2f0761ca02a4a8c1c6845d030a5487434936ff9b23e14e33c36a7f80",
    "resp_tcp_rx_stall.memh": "7c95315f2f0761ca02a4a8c1c6845d030a5487434936ff9b23e14e33c36a7f80",
    "resp_tcp_rx_hard.memh": "2d96e7cc175027c6b8eb242efaefd36abbcfaa56dce8972f4c13b14e2db453ee",
}


def read_text(p):
    if not os.path.isfile(p):
        return ""
    return open(p, "rb").read().decode("utf-8", errors="replace")


def sha256_file(p):
    h = hashlib.sha256()
    with open(p, "rb") as f:
        for ch in iter(lambda: f.read(1 << 20), b""):
            h.update(ch)
    return h.hexdigest()


def main():
    status = json.load(open(os.path.join(RAW, "status.json"), encoding="utf-8"))
    steps = {s["name"]: s for s in status.get("steps", [])}
    summ_path = os.path.join(RAW, "pregate_summary.json")
    if not os.path.isfile(summ_path):
        print("FATAL: %s missing (runner did not finish?)" % summ_path)
        return 2
    summary = json.load(open(summ_path, encoding="utf-8"))
    orig_dir = summary["orig_dir"]
    w1_dir = summary["w1_dir"]

    def rc(name):
        return steps.get(name, {}).get("rc")

    def wall(name):
        return steps.get(name, {}).get("wall_s")

    def console(tag):
        return read_text(os.path.join(RAW, tag + ".console.log"))

    checks = {}

    # ---- simple token gates ----
    for tag in ("rfcseq_orig", "rfcseq_w1"):
        txt = console(tag)
        vl = [l.strip() for l in txt.splitlines() if l.startswith("RFCSEQ-GATE:")]
        checks[tag] = {"rc": rc(tag), "wall_s": wall(tag),
                       "verdict": vl[-1] if vl else None,
                       "ok": rc(tag) == 0 and any("RFCSEQ-GATE: PASS" in l for l in vl)}

    for tag in ("cfg_hold_orig", "cfg_hold_w1"):
        txt = console(tag)
        checks[tag] = {"rc": rc(tag), "wall_s": wall(tag),
                       "pass_token": "CFG_HOLD_PASS" in txt,
                       "ok": rc(tag) == 0 and "CFG_HOLD_PASS" in txt}

    for tag in ("sndwnd_orig", "sndwnd_w1"):
        txt = console(tag)
        vl = [l.strip() for l in txt.splitlines() if "SNDWND-GATE" in l]
        checks[tag] = {"rc": rc(tag), "wall_s": wall(tag),
                       "verdict": vl[-1] if vl else None,
                       "ok": rc(tag) == 0 and any("SNDWND-GATE: PASS" in l for l in vl)}

    # ---- tx_ovl (known baseline-broken; waiver evidence) ----
    to = console("tx_ovl_orig")
    tw = console("tx_ovl_w1")
    src_re = re.compile(r"^SRC (\S+) .* sha256 ([0-9a-f]{64})", re.M)
    mo = src_re.search(to)
    mw = src_re.search(tw)
    mutfail_re = re.compile(r"^MUTFAIL (\S+):", re.M)
    anchors_o = sorted(set(mutfail_re.findall(to)))
    anchors_w = sorted(set(mutfail_re.findall(tw)))
    norm_o = to.replace(orig_dir, "<CLONE>")
    norm_w = tw.replace(w1_dir, "<CLONE>")
    mgen_o = re.search(r"MUTGEN FAIL (\d+)", to)
    mgen_w = re.search(r"MUTGEN FAIL (\d+)", tw)
    checks["tx_ovl_orig"] = {"rc": rc("tx_ovl_orig"), "mutgen_fail": mgen_o.group(1) if mgen_o else None,
                             "anchors": anchors_o, "src_sha": mo.group(2) if mo else None}
    checks["tx_ovl_w1"] = {"rc": rc("tx_ovl_w1"), "mutgen_fail": mgen_w.group(1) if mgen_w else None,
                           "anchors": anchors_w, "src_sha": mw.group(2) if mw else None}

    # clone tracked diffs
    def git_lines(clone, args):
        r = subprocess.run(["git", "-C", clone] + args, stdout=subprocess.PIPE,
                           stderr=subprocess.STDOUT)
        return [l.strip().replace("\\", "/") for l in r.stdout.decode("utf-8", "replace").splitlines() if l.strip()]

    diff_o = git_lines(orig_dir, ["diff", "--name-only"])
    diff_w = git_lines(w1_dir, ["diff", "--name-only"])
    # gates themselves dirty tracked log/mutant files under notes; classify:
    rtl_prefixes = ("rtl/", "board/", "tb/", "_proj_10g/p7b_mac/")
    rtl_o = [f for f in diff_o if f.startswith(rtl_prefixes)]
    rtl_w = [f for f in diff_w if f.startswith(rtl_prefixes)]
    sim_bat_o = [f for f in diff_o if f.startswith("sim/") and f.endswith(".bat")]
    sim_bat_w = [f for f in diff_w if f.startswith("sim/") and f.endswith(".bat")]
    only_in_w = sorted(set(diff_w) - set(diff_o))
    only_in_o = sorted(set(diff_o) - set(diff_w))
    bat_w = read_text(os.path.join(w1_dir, "sim", "p7b_stagec_tx", "run_tx_ovl_gate.bat"))
    tcp_rx_refs = len(re.findall("tcp_rx", bat_w))

    # main-repo dry-run (read-only: writes 0 bytes on failure path)
    dry = subprocess.run([sys.executable, os.path.join(ROOT, "sim", "p7b_stagec_tx", "mk_mut_tx.py"), "--dry-run"],
                         stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    dry_txt = dry.stdout.decode("utf-8", "replace")
    m_dry = re.search(r"DRYRUN FAIL (\d+)", dry_txt)
    dry_names = sorted(set(re.findall(r"^(\w+)\s+s\d+\s+0/", dry_txt, re.M)))

    wv = {
        "rc_equal": rc("tx_ovl_orig") == rc("tx_ovl_w1") == 1,
        "console_equal_mod_clone": norm_o == norm_w,
        "src_sha_equal": (mo and mw and mo.group(2) == mw.group(2)),
        "orig_rtl_board_tb_diff_empty": rtl_o == [],
        "w1_rtl_board_tb_diff_only_tcp_rx": rtl_w == ["rtl/tcp_rx.v"],
        "orig_sim_bat_diff_empty": sim_bat_o == [],
        "w1_sim_bat_diff_only_rfcseq_asha": sim_bat_w == ["sim/p3sim_rfc/run_rfcseq_gate.bat"],
        "only_in_w1_exact": only_in_w == ["rtl/tcp_rx.v", "sim/p3sim_rfc/run_rfcseq_gate.bat"],
        "only_in_orig_empty": only_in_o == [],
        "gate_bat_has_no_tcp_rx_ref": tcp_rx_refs == 0,
        "main_repo_dryrun_fails_same": bool(m_dry and int(m_dry.group(1)) > 0 and set(dry_names) == set(anchors_o)),
        "main_repo_dryrun_count": m_dry.group(1) if m_dry else None,
        "anchors": anchors_o,
        "tracked_diff_counts": {"orig": len(diff_o), "w1": len(diff_w)},
        "tracked_diff_note": "57/59 tracked files in both clones are gate output logs/mutants under notes (expected); the only W1-only files are rtl/tcp_rx.v and sim/p3sim_rfc/run_rfcseq_gate.bat (A_SHA binding)",
    }
    wv["waiver_ok"] = all(wv[k] for k in (
        "rc_equal", "console_equal_mod_clone", "src_sha_equal",
        "orig_rtl_board_tb_diff_empty", "w1_rtl_board_tb_diff_only_tcp_rx",
        "orig_sim_bat_diff_empty", "w1_sim_bat_diff_only_rfcseq_asha",
        "only_in_w1_exact", "only_in_orig_empty",
        "gate_bat_has_no_tcp_rx_ref", "main_repo_dryrun_fails_same"))
    checks["tx_ovl_waiver"] = wv

    # ---- p3sim (official tb_tcp_rx plain arm; known hard-mismatch red) ----
    resp = {}
    for arm, cdir in (("orig", orig_dir), ("w1", w1_dir)):
        d = os.path.join(cdir, "sim", "p3sim")
        resp[arm] = {}
        for fn in ("resp_tcp_rx.memh", "resp_tcp_rx_stall.memh", "resp_tcp_rx_hard.memh"):
            fp = os.path.join(d, fn)
            if os.path.isfile(fp):
                resp[arm][fn] = sha256_file(fp)

    def sig(txt):
        return sorted(set(l.strip() for l in txt.splitlines()
                          if ("MISMATCH" in l or "[FAIL]" in l or "P4b7 DIRECTED" in l)))

    sig_o, sig_w = sig(console("p3sim_orig")), sig(console("p3sim_w1"))
    checks["p3sim"] = {
        "rc_orig": rc("p3sim_orig"), "rc_w1": rc("p3sim_w1"),
        "resp_orig": resp["orig"], "resp_w1": resp["w1"],
        "resp_equal_frozen": (resp["orig"] == resp["w1"] == FROZEN_RESP),
        "sig_equal": sig_o == sig_w,
        "sig_lines": sig_w[:20],
        "ok": (rc("p3sim_orig") == rc("p3sim_w1") and resp["orig"] == resp["w1"] == FROZEN_RESP
               and sig_o == sig_w),
    }

    # ---- 41-gate matrix ----
    mtx = {}
    for tag, cdir in (("matrix_orig", orig_dir), ("matrix_w1", w1_dir)):
        ctxt = console(tag)
        gates_stdout = {}
        for m in re.finditer(r"(?m)^GATE (\S+) EXIT=(-?\d+)\s*$", ctxt):
            gates_stdout[m.group(1)] = int(m.group(2))
        mlog = read_text(os.path.join(cdir, "sim", "p4sim", "matrix_p4dfix.log"))
        gates_mlog = {}
        for m in re.finditer(r"(?ms)^=== GATE (\S+) :.*?^EXIT=(-?\d+)\s*$", mlog):
            gates_mlog[m.group(1)] = int(m.group(2))
        m_gr = re.search(r"(?m)^gates run\s*:\s*(\d+)\s*/\s*(\d+)\s*$", mlog)
        m_gf = re.search(r"(?m)^gates failed:\s*(\d+)\s*$", mlog)
        scan_ok = len(re.findall(r"\[P4GUARD OK\] scanlog", mlog))
        guard_fail = mlog.count("[P4GUARD FAIL]")
        mid = summary.get("gates", {}).get(tag, {})
        mtx[tag] = {
            "rc": rc(tag), "wall_s": wall(tag),
            "gate_count_stdout": len(gates_stdout), "gate_count_mlog": len(gates_mlog),
            "stdout_mlog_equal": gates_stdout == gates_mlog,
            "gates": gates_stdout,
            "gates_run": m_gr.groups() if m_gr else None,
            "gates_failed": int(m_gf.group(1)) if m_gf else None,
            "frozen": "VERDICT: FROZEN" in mlog,
            "drift": "VERDICT: DRIFT" in mlog,
            "scanlog_ok_count": scan_ok,
            "p4guard_fail_count": guard_fail,
            "midrun_fp": mid.get("midrun_fp"),
            "sentinel": mid.get("sentinel"),
        }
    # optional overlay: swc gate re-run after restoring the LF HEAD blob (clone autocrlf artifact)
    swc_fix_path = os.path.join(RAW, "swc_fix_rerun.json")
    swc_fix = json.load(open(swc_fix_path, encoding="utf-8")) if os.path.isfile(swc_fix_path) else None
    swc_fix_applied = False
    if swc_fix and swc_fix.get("all_pass"):
        exp_sha = "811a84e4bd0e8b20ba8ac007cbb16a8f310091b141f7a6d59964dd8288f317bc"
        okfix = all(swc_fix["clones"][a].get("rc") == 0 and swc_fix["clones"][a].get("pass_token")
                    and swc_fix["clones"][a].get("sha_after") == exp_sha
                    for a in ("orig", "w1"))
        if okfix:
            for tag in ("matrix_orig", "matrix_w1"):
                if mtx[tag]["gates"].get("swc") == 1:
                    mtx[tag]["gates"]["swc"] = 0
                    mtx[tag]["swc_overridden_by_fix_rerun"] = True
            swc_fix_applied = True

    failed_orig = sorted(k for k, v in mtx["matrix_orig"]["gates"].items() if v != 0)
    failed_w1 = sorted(k for k, v in mtx["matrix_w1"]["gates"].items() if v != 0)
    new_failed = sorted(set(failed_w1) - set(failed_orig))
    checks["matrix"] = {
        "orig": {k: v for k, v in mtx["matrix_orig"].items() if k != "gates"},
        "w1": {k: v for k, v in mtx["matrix_w1"].items() if k != "gates"},
        "failed_orig": failed_orig, "failed_w1": failed_w1, "new_failed_on_w1": new_failed,
        "swc_fix_applied": swc_fix_applied,
        "swc_fix": swc_fix,
    }

    # ---- sentinel (from runner summary, recorded per gate) ----
    sent_hits = {}
    for tag, g in summary.get("gates", {}).items():
        hc = (g.get("sentinel") or {}).get("hit_count", 0)
        if hc:
            sent_hits[tag] = hc
    checks["sentinel_hits"] = sent_hits

    # ---- decision ----
    blockers = []
    if not checks["rfcseq_orig"]["ok"]:
        blockers.append("rfcseq_orig not PASS/rc0: %s" % checks["rfcseq_orig"])
    if not checks["rfcseq_w1"]["ok"]:
        blockers.append("rfcseq_w1 not PASS/rc0: %s" % checks["rfcseq_w1"])
    if not checks["cfg_hold_orig"]["ok"]:
        blockers.append("cfg_hold_orig not PASS/rc0")
    if not checks["cfg_hold_w1"]["ok"]:
        blockers.append("cfg_hold_w1 not PASS/rc0")
    if not checks["sndwnd_orig"]["ok"]:
        blockers.append("sndwnd_orig not PASS/rc0")
    if not checks["sndwnd_w1"]["ok"]:
        blockers.append("sndwnd_w1 not PASS/rc0")
    if not checks["p3sim"]["ok"]:
        blockers.append("p3sim comparison failed: rc=%s/%s resp_frozen=%s sig_equal=%s" % (
            checks["p3sim"]["rc_orig"], checks["p3sim"]["rc_w1"],
            checks["p3sim"]["resp_equal_frozen"], checks["p3sim"]["sig_equal"]))
    if checks["p3sim"]["rc_orig"] != 1:
        blockers.append("p3sim_orig rc=%s (expected known-baseline 1)" % checks["p3sim"]["rc_orig"])
    for tag in ("matrix_orig", "matrix_w1"):
        m = checks["matrix"]["orig" if tag == "matrix_orig" else "w1"]
        rc_ok = (m["rc"] == 0) or (swc_fix_applied and m["rc"] == 1 and m["gates_failed"] == 1)
        if not rc_ok:
            blockers.append("%s rc=%s != 0" % (tag, m["rc"]))
        if m["gate_count_stdout"] != 41 or m["gate_count_mlog"] != 41:
            blockers.append("%s gate count != 41 (stdout=%d mlog=%d)" % (tag, m["gate_count_stdout"], m["gate_count_mlog"]))
        if not m["stdout_mlog_equal"]:
            blockers.append("%s stdout vs matrix-log gate dict mismatch" % tag)
        allow_gate_failed = 1 if swc_fix_applied else 0
        if m["gates_failed"] != allow_gate_failed:
            blockers.append("%s gates_failed=%s (allowed=%d)" % (tag, m["gates_failed"], allow_gate_failed))
        if not m["frozen"] or m["drift"]:
            blockers.append("%s FROZEN=%s DRIFT=%s" % (tag, m["frozen"], m["drift"]))
        if m["p4guard_fail_count"] != 0:
            blockers.append("%s [P4GUARD FAIL] count=%d" % (tag, m["p4guard_fail_count"]))
        fp = m["midrun_fp"] or {}
        if not fp.get("found") or not fp.get("compile_clean_midrun"):
            blockers.append("%s midrun fp not clean: %s" % (tag, fp))
        if (m["sentinel"] or {}).get("hit_count", 1) != 0:
            blockers.append("%s sentinel hits: %s" % (tag, m["sentinel"]))
    if failed_orig:
        blockers.append("matrix_orig failed gates: %s" % failed_orig)
    if new_failed:
        blockers.append("matrix_w1 new failed gates: %s" % new_failed)
    if sent_hits:
        blockers.append("sentinel hits: %s" % sent_hits)
    if not checks["tx_ovl_waiver"]["waiver_ok"]:
        blockers.append("tx_ovl baseline waiver NOT satisfied: %s" % {
            k: v for k, v in checks["tx_ovl_waiver"].items() if k not in ("anchors", "w1_tracked_diff")})

    decision = {
        "evaluated_at": time.strftime("%F %T"),
        "orig_dir": orig_dir, "w1_dir": w1_dir,
        "w1_tcp_rx_sha256": summary.get("w1_tcp_rx_sha256"),
        "base_commit": summary.get("base_commit"),
        "checks": checks,
        "tx_ovl_status": "WAIVED_BASELINE_GATE_BROKEN (NOT PASS)" if checks["tx_ovl_waiver"]["waiver_ok"] else "BLOCKER",
        "blockers": blockers,
        "proceed_to_M": len(blockers) == 0,
        "decision_rule": "KIMI plan §8.8 B + pre-registered machine waiver for pre-existing tx_ovl mutant-anchor breakage; matrix parsed from console GATE lines with matrix-log cross-check",
    }
    with open(os.path.join(RAW, "pregate_decision.json"), "w", encoding="utf-8", newline="\n") as f:
        json.dump(decision, f, ensure_ascii=False, indent=2)

    lines = []
    lines.append("# W1 pre-gate decision (independent evaluator)\n")
    lines.append("time: %s" % decision["evaluated_at"])
    lines.append("orig_dir: `%s`" % orig_dir)
    lines.append("w1_dir: `%s`" % w1_dir)
    lines.append("w1 tcp_rx sha256: `%s`" % decision["w1_tcp_rx_sha256"])
    lines.append("")
    lines.append("## Gate results")
    for tag in ("rfcseq_orig", "rfcseq_w1", "cfg_hold_orig", "cfg_hold_w1",
                "sndwnd_orig", "sndwnd_w1"):
        c = checks[tag]
        lines.append("- `%s`: rc=%s ok=%s" % (tag, c["rc"], c["ok"]))
    lines.append("- `p3sim`: rc_orig=%s rc_w1=%s resp_equal_frozen=%s sig_equal=%s" % (
        checks["p3sim"]["rc_orig"], checks["p3sim"]["rc_w1"],
        checks["p3sim"]["resp_equal_frozen"], checks["p3sim"]["sig_equal"]))
    lines.append("- `tx_ovl`: %s ; waiver_ok=%s (rc=%s/%s, mutgen_fail=%s/%s, anchors=%s, dryrun_fail=%s)" % (
        decision["tx_ovl_status"], checks["tx_ovl_waiver"]["waiver_ok"],
        checks["tx_ovl_orig"]["rc"], checks["tx_ovl_w1"]["rc"],
        checks["tx_ovl_orig"]["mutgen_fail"], checks["tx_ovl_w1"]["mutgen_fail"],
        checks["tx_ovl_orig"]["anchors"], checks["tx_ovl_waiver"]["main_repo_dryrun_count"]))
    for tag in ("matrix_orig", "matrix_w1"):
        m = checks["matrix"]["orig" if tag == "matrix_orig" else "w1"]
        lines.append("- `%s`: rc=%s gates_stdout=%s gates_mlog=%s failed=%s run=%s frozen=%s scanlog_ok=%s p4guard_fail=%s midrun_clean=%s" % (
            tag, m["rc"], m["gate_count_stdout"], m["gate_count_mlog"], m["gates_failed"],
            m["gates_run"], m["frozen"], m["scanlog_ok_count"], m["p4guard_fail_count"],
            (m["midrun_fp"] or {}).get("compile_clean_midrun")))
    lines.append("- sentinel hits: %s" % sent_hits)
    if checks["matrix"].get("swc_fix_applied"):
        lines.append("- swc gate re-run after restoring LF HEAD blob (autocrlf clone artifact): orig/w1 rc=0 + `P9-SWC-GATE: PASS`; override applied to both matrix gate tables")
    lines.append("")
    lines.append("## Decision")
    lines.append("**proceed_to_M = %s**" % decision["proceed_to_M"])
    if blockers:
        lines.append("blockers:")
        for b in blockers:
            lines.append("- %s" % b)
    else:
        lines.append("no blockers; per plan §8.8 C proceed to build M (0x6A) in isolated clone.")
    with open(os.path.join(RAW, "pregate_decision.md"), "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")
    print("PREGATE_DECISION proceed_to_M=%s blockers=%d" % (decision["proceed_to_M"], len(blockers)))
    for b in blockers:
        print("  BLOCKER:", b)
    return 0 if decision["proceed_to_M"] else 1


if __name__ == "__main__":
    sys.exit(main())
