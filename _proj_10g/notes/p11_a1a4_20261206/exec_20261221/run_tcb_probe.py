#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Runner for the read-only full-set TCB write-port timing probe.

Runs:
    C:\\AMDDesignTools\\2025.2\\Vivado\\bin\\vivado.bat -mode batch
        -source <this dir>/tcb_fullset_probe.tcl -nojournal -nolog
with env P11_STA_DCP=<absolute dcp path> and cwd=<outdir> (so Vivado does not
write into the repo), capturing stdout+stderr into
    <outdir>/tcb_fullset_probe.log

CLI:
    python run_tcb_probe.py --dcp <routed.dcp> --out <outdir> [--timeout 1800]

Exit code returned by main():
    Vivado process return code (probe tcl: 0=complete, 2=input error,
    3=probe completed with NA queries, 1=fatal/script error).
    124 = timeout (process tree killed).
    2   = local input validation error before launch.
    If rc == 0 but the log has no "TCB_FULLSET_DONE = 1" anchor, the runner
    still returns 0 (it only reports the process rc) but prints a loud WARN.

Standard library only. No network, no ssh/PEER, no sudo.
"""
import argparse
import os
import subprocess
import sys
import time

VIVADO_BAT = r"C:\AMDDesignTools\2025.2\Vivado\bin\vivado.bat"
HERE = os.path.dirname(os.path.abspath(__file__))
TCL_PATH = os.path.join(HERE, "tcb_fullset_probe.tcl")

SUMMARY_PREFIXES = (
    "TCB_FULLSET_PROBE",
    "TCB_FULLSET_DCP",
    "TCB_FULLSET_OPEN_CHECKPOINT",
    "TCB_FULLSET_INSTANCE",
    "TCB_FULLSET_CENSUS",
    "TCB_FULLSET_EXPECTED",
    "TCB_FULLSET ",
    "TCB_FULLSET_NA ",
    "TCB_FULLSET_FIELD_NA ",
    "TCB_FULLSET_TOTAL ",
    "TCB_FULLSET_TOTAL_NA ",
    "TCB_FULLSET_TCB_CE_MIN",
    "TCB_FULLSET_TCB_D_MIN",
    "TCB_FULLSET_TCB_MIN",
    "TCB_FULLSET_GLOBAL_WNS",
    "TCB_FULLSET_GLOBAL_HOLD_MIN",
    "TCB_FULLSET_DP_GROUP_WNS",
    "TCB_FULLSET_COVERAGE",
    "COVERAGE_GAP_SUSPECT",
    "TCB_FULLSET_NA_FLAG",
    "TCB_FULLSET_VERDICT",
    "TCB_FULLSET_DONE",
    "TCB_FULLSET_ERROR",
    "TCB_FULLSET_DCP_MISSING",
)


def main(argv=None):
    ap = argparse.ArgumentParser(
        description="Run tcb_fullset_probe.tcl (read-only) on a routed DCP.")
    ap.add_argument("--dcp", required=True, help="path to routed .dcp checkpoint")
    ap.add_argument("--out", required=True, help="output directory for tcb_fullset_probe.log")
    ap.add_argument("--timeout", type=float, default=1800.0,
                    help="timeout in seconds (default 1800)")
    args = ap.parse_args(argv)

    dcp = os.path.abspath(args.dcp)
    outdir = os.path.abspath(args.out)
    if not os.path.isfile(dcp):
        print("ERROR: --dcp not found: %s" % dcp)
        return 2
    if not os.path.isfile(TCL_PATH):
        print("ERROR: probe tcl not found: %s" % TCL_PATH)
        return 2
    if not os.path.isfile(VIVADO_BAT):
        print("ERROR: vivado.bat not found: %s" % VIVADO_BAT)
        return 2
    if args.timeout is None or args.timeout <= 0:
        print("ERROR: --timeout must be > 0")
        return 2

    os.makedirs(outdir, exist_ok=True)
    log_path = os.path.join(outdir, "tcb_fullset_probe.log")

    env = os.environ.copy()
    env["P11_STA_DCP"] = dcp
    cmd = ["cmd", "/c", VIVADO_BAT, "-mode", "batch",
           "-source", TCL_PATH, "-nojournal", "-nolog"]

    print("RUN_TCB_PROBE dcp=%s" % dcp)
    print("RUN_TCB_PROBE out=%s" % outdir)
    print("RUN_TCB_PROBE log=%s" % log_path)
    print("RUN_TCB_PROBE timeout_s=%s" % args.timeout)
    print("RUN_TCB_PROBE cmd=%s" % " ".join(cmd))

    t0 = time.time()
    timed_out = False
    rc = None
    try:
        with open(log_path, "wb") as lf:
            p = subprocess.Popen(cmd, cwd=outdir, env=env,
                                 stdout=lf, stderr=subprocess.STDOUT)
            try:
                rc = p.wait(timeout=args.timeout)
            except subprocess.TimeoutExpired:
                timed_out = True
                try:
                    subprocess.call(
                        ["taskkill", "/PID", str(p.pid), "/T", "/F"],
                        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                except Exception:
                    pass
                try:
                    p.wait(timeout=30)
                except Exception:
                    try:
                        p.kill()
                    except Exception:
                        pass
                rc = 124
    except OSError as e:
        print("ERROR: failed to launch Vivado: %r" % (e,))
        return 2

    wall = time.time() - t0
    print("RUN_TCB_PROBE rc=%s wall_s=%.1f timed_out=%d" % (rc, wall, 1 if timed_out else 0))

    # Echo key anchor lines from the captured log (read-only).
    txt = ""
    if os.path.isfile(log_path):
        with open(log_path, "rb") as f:
            txt = f.read().decode("utf-8", errors="replace")
    for line in txt.splitlines():
        s = line.strip()
        if not s:
            continue
        if any(s.startswith(pref) for pref in SUMMARY_PREFIXES):
            print(s)

    if rc == 0 and "TCB_FULLSET_DONE = 1" not in txt:
        print("WARN: rc=0 but 'TCB_FULLSET_DONE = 1' not found in log "
              "(Vivado can exit 0 on script errors; inspect %s)" % log_path)
    return rc


if __name__ == "__main__":
    sys.exit(main())
