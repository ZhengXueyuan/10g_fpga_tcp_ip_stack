#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Re-run the swc matrix gate in both isolated clones after restoring the frozen
head_app_pattern.v to the exact HEAD blob bytes (LF).

Background: the matrix gate `swc` has a hard sha256 assertion on
sim/p9_swc_gate/head_app_pattern.v == 811a84e4... (the LF blob). Our isolated
clones were checked out with core.autocrlf=true, so that file became CRLF
(sha e0c47428...) and the gate failed at its hash guard in BOTH orig and w1
clones before running any simulation (ORIG matrix log: EXIT=1,
HELLO 'HEADSHA e0c47428...' + '[FAIL] head_app_pattern.v sha256 mismatch').
Main repo working tree has the LF file (sha == 811a84e4...). This script
restores the exact HEAD blob in both clones and reruns ONLY the swc gate,
serially, recording full console logs into raw/w1_pregate/swc_fix_*.console.log.
"""
import json
import os
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
RAW = os.path.join(HERE, "raw", "w1_pregate")
EXPECT_HEAD_SHA = "811a84e4bd0e8b20ba8ac007cbb16a8f310091b141f7a6d59964dd8288f317bc"


def sha256_file(p):
    import hashlib
    h = hashlib.sha256()
    with open(p, "rb") as f:
        for ch in iter(lambda: f.read(1 << 20), b""):
            h.update(ch)
    return h.hexdigest()


def eda_procs():
    cmd = ["powershell", "-NoProfile", "-Command",
           "Get-Process | Where-Object { $_.ProcessName -match '^(vivado|xsim|xsimk|xvlog|xelab)$' } | "
           "ForEach-Object { \"$($_.Id):$($_.ProcessName)\" }"]
    r = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                       universal_newlines=True, timeout=60)
    return [l.strip() for l in r.stdout.splitlines() if ":" in l and l.strip().split(":")[0].isdigit()]


def wait_no_eda(tag, max_wait_s=3600):
    t0 = time.time()
    while True:
        ps = eda_procs()
        if not ps:
            return
        if time.time() - t0 > max_wait_s:
            raise RuntimeError("wait_no_eda timeout %ds for %s: %s" % (max_wait_s, tag, ps[:10]))
        time.sleep(20)


def main():
    summary = json.load(open(os.path.join(RAW, "pregate_summary.json"), encoding="utf-8"))
    out = {"started": time.strftime("%F %T"), "clones": {}}
    for arm, key in (("orig", "orig_dir"), ("w1", "w1_dir")):
        cdir = summary[key]
        rel = os.path.join("sim", "p9_swc_gate", "head_app_pattern.v")
        fp = os.path.join(cdir, rel)
        sha_before = sha256_file(fp)
        # extract exact HEAD blob (LF) from clone's own git store
        r = subprocess.run(["git", "-C", cdir, "cat-file", "blob", "HEAD:" + rel.replace("\\", "/")],
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        if r.returncode != 0:
            raise RuntimeError("git cat-file failed for %s" % cdir)
        blob = r.stdout
        import hashlib
        blob_sha = hashlib.sha256(blob).hexdigest()
        assert blob_sha == EXPECT_HEAD_SHA, "HEAD blob sha %s != %s" % (blob_sha, EXPECT_HEAD_SHA)
        with open(fp, "wb") as f:
            f.write(blob)
        sha_after = sha256_file(fp)
        assert sha_after == EXPECT_HEAD_SHA
        rec = {"clone_dir": cdir, "sha_before": sha_before, "sha_after": sha_after,
               "head_blob_sha": blob_sha}
        tag = "swc_fix_" + arm
        wait_no_eda(tag)
        t0 = time.time()
        lp = os.path.join(RAW, tag + ".console.log")
        with open(lp, "wb") as lf:
            p = subprocess.Popen(["cmd", "/c", os.path.join(cdir, "sim", "p9_swc_gate", "run_tb_p9_swc.bat")],
                                 cwd=os.path.join(cdir, "sim", "p9_swc_gate"),
                                 stdout=lf, stderr=subprocess.STDOUT)
            try:
                rc = p.wait(timeout=2400)
            except subprocess.TimeoutExpired:
                subprocess.run(["taskkill", "/PID", str(p.pid), "/T", "/F"],
                               stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
                rc = -999
                rec["timeout"] = True
        txt = open(lp, "rb").read().decode("utf-8", "replace")
        rec.update({"rc": rc, "wall_s": round(time.time() - t0, 1),
                    "pass_token": "P9-SWC-GATE: PASS" in txt,
                    "fail_lines": [l for l in txt.splitlines() if "[FAIL]" in l][:20],
                    "t_end": time.strftime("%F %T")})
        out["clones"][arm] = rec
        print("SWC_RERUN %s rc=%s pass=%s wall=%s" % (arm, rc, rec["pass_token"], rec["wall_s"]), flush=True)
    out["finished"] = time.strftime("%F %T")
    out["all_pass"] = all(v.get("rc") == 0 and v.get("pass_token") for v in out["clones"].values())
    with open(os.path.join(RAW, "swc_fix_rerun.json"), "w", encoding="utf-8", newline="\n") as f:
        json.dump(out, f, ensure_ascii=False, indent=2)
    print("SWC_RERUN_DONE all_pass=%s" % out["all_pass"])
    return 0 if out["all_pass"] else 1


if __name__ == "__main__":
    sys.exit(main())
