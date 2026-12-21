#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""board_round.py -- run ONE A13 climb round on the peer and judge it locally.

Usage:
    python board_round.py --bid 0x6A --kind climb8 --out <out_dir> [--timeout 900]

What it does (every subprocess is a list-arg call, no shell=True):
  1. create <out_dir> (refuses to overwrite if <out_dir>/round_result.json exists)
  2. peer_ssh --put  <NOTES>/a13_climb_{8,2}_<bid>.sh  ->  /tmp/p7b_biz/
  3. peer_ssh --timeout <T> --sudo "bash /tmp/p7b_biz/<script>"
  4. parse the peer evidence dir (last  dir=(/home/a/p11_bench/...)  in run.log)
  5. peer_ssh --get sink.log, climb.txt, tcpdump.log
  6. plain ssh (no sudo): sha256sum + stat of <peer_dir>/a.pcap -> pcap_info.txt
  7. run kimi_a13_verdict.py board-a13 locally -> verdict.log + verdict_rc
  8. write <out_dir>/round_result.json (UTF-8, indent 2)
  9. print one compact summary line; exit with verdict_rc (0/1/2) or 3 for
     environment / driver failure.

PEER_PW is read from os.environ; if missing or empty -> error + exit 3.
It is passed ONLY via child-process env to peer_ssh.py --sudo calls and is
never written to any file, log, JSON or stdout.

Exit codes:
   0 = verdict PASS
   1 = verdict FAIL
   2 = verdict INVALID (measurement invalid per protocol, e.g. tcpdump drops)
   3 = environment / driver failure (missing PEER_PW, preflight tool hash
       mismatch, ID_OK/ID_BID mismatch, climb.txt structure wrong, verdict
       output format unexpected, put/get failure, overwrite refused)
       -- verdict_class is then "DRIVER_ERROR" and this must NOT be counted
       as a DUT FAIL; fix the bench and rerun.
"""

import argparse
import datetime
import hashlib
import json
import os
import re
import shlex
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
# exec_20261221 -> p11_a1a4_20261206 -> notes -> _proj_10g -> udp_hls_10g
ROOT = os.path.abspath(os.path.join(HERE, "..", "..", "..", ".."))
NOTES_DIR = os.path.join(ROOT, "_proj_10g", "notes", "p11_a1a4_20261206")

PY = sys.executable
PEER_SSH = os.path.join(ROOT, "tools", "peer_ssh.py")
VERDICT = os.path.join(NOTES_DIR, "kimi_step1_20261220", "kimi_a13_verdict.py")

PEER_USER = "a"
PEER_HOST = "192.168.0.38"
REMOTE_DIR = "/tmp/p7b_biz"

VALID_BIDS = (0x5C, 0x63, 0x6A, 0x73, 0x74)
KINDS = {
    "climb8": {"idx": 8, "conns": 8, "timeout": 900.0},
    "climb2": {"idx": 2, "conns": 2, "timeout": 600.0},
}
WANT_BYTES = 5000000
MAX_EXC = 2920
FETCH_FILES = ("sink.log", "climb.txt", "tcpdump.log", "id.txt")
VERDICT_FILES = ("sink.log", "climb.txt", "tcpdump.log")
CLIMB_TOOL = os.path.join(NOTES_DIR, "a13_climb.py")
EXPECT_SINK_MULTI_MD5 = "4a972aa194b08e50026bc6c580c3c7d8"


class _Parser(argparse.ArgumentParser):
    def error(self, message):
        self.print_usage(sys.stderr)
        sys.stderr.write("%s: error: %s\n" % (self.prog, message))
        sys.exit(3)


def _norm_bid(text):
    try:
        val = int(str(text).strip(), 16)
    except (TypeError, ValueError):
        return None
    if val not in VALID_BIDS:
        return None
    return "0x%02X" % val


def _now_iso():
    return datetime.datetime.now().astimezone().isoformat(timespec="seconds")


def _sha256_file(path):
    h = hashlib.sha256()
    try:
        with open(path, "rb") as f:
            for chunk in iter(lambda: f.read(1 << 20), b""):
                h.update(chunk)
    except OSError:
        return None
    return h.hexdigest()


def _err(msg):
    line = "ERROR: " + msg + "\n"
    try:
        sys.stderr.write(line)
        sys.stderr.flush()
    except UnicodeEncodeError:
        sys.stderr.write(line.encode("ascii", "backslashreplace").decode("ascii"))
        sys.stderr.flush()


def _emit(line):
    try:
        sys.stdout.write(line + "\n")
        sys.stdout.flush()
    except UnicodeEncodeError:
        sys.stdout.write(line.encode("ascii", "backslashreplace").decode("ascii") + "\n")
        sys.stdout.flush()


def _base_child_env():
    """Child env for non-sudo / local children: PEER_PW stripped."""
    env = dict(os.environ)
    env.pop("PEER_PW", None)
    env["MSYS_NO_PATHCONV"] = "1"
    env["PYTHONIOENCODING"] = "utf-8"
    return env


def _sudo_child_env(pw):
    """Child env for peer_ssh --sudo calls: PEER_PW via env only."""
    env = _base_child_env()
    env["PEER_PW"] = pw
    return env


def _read_text(path):
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as f:
            return f.read()
    except OSError:
        return ""


def _run_to_file(cmd, log_path, env, timeout):
    """Run cmd (list args), write combined stdout+stderr to log_path.

    Returns (rc, note). Local timeout -> rc=124; launch failure -> rc=127.
    """
    note = ""
    data = b""
    try:
        proc = subprocess.run(
            cmd,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            env=env,
            timeout=timeout,
        )
        rc = proc.returncode
        data = proc.stdout if proc.stdout is not None else b""
    except subprocess.TimeoutExpired as exc:
        rc = 124
        part = getattr(exc, "output", None)
        if part is None:
            part = getattr(exc, "stdout", None)
        if isinstance(part, (bytes, bytearray)):
            data = bytes(part)
        note = "local subprocess timeout after %gs" % timeout
    except OSError as exc:
        rc = 127
        note = "launch failed: %s: %s" % (type(exc).__name__, exc)
    try:
        with open(log_path, "wb") as f:
            f.write(data)
            if note:
                if data and not data.endswith(b"\n"):
                    f.write(b"\n")
                f.write(("[DRIVER] %s\n" % note).encode("utf-8"))
    except OSError as exc:
        if not note:
            note = "cannot write log: %s" % exc
    return rc, note


def _fetch_pcap_info(peer_dir, out_dir):
    """Plain ssh (no sudo): sha256sum + stat of <peer_dir>/a.pcap.

    Writes stdout to <out_dir>/pcap_info.txt (stderr to pcap_info.stderr.txt).
    Returns (sha256_or_None, size_or_None, info_dict). Best effort, never raises.
    """
    pcap_remote = peer_dir + "/a.pcap"
    info = {
        "pcap_remote": pcap_remote,
        "pcap_ssh_rc": None,
        "pcap_note": None,
    }
    q = shlex.quote(pcap_remote)
    remote_cmd = "sha256sum %s; stat -c %%s %s" % (q, q)
    cmd = [
        "ssh",
        "-o", "BatchMode=yes",
        "-o", "StrictHostKeyChecking=accept-new",
        "-o", "ConnectTimeout=15",
        "%s@%s" % (PEER_USER, PEER_HOST),
        remote_cmd,
    ]
    out_b = b""
    err_b = b""
    note = ""
    rc = None
    try:
        proc = subprocess.run(
            cmd,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            env=_base_child_env(),
            timeout=60.0,
        )
        rc = proc.returncode
        out_b = proc.stdout if proc.stdout is not None else b""
        err_b = proc.stderr if proc.stderr is not None else b""
        if rc != 0:
            note = "plain ssh rc=%d" % rc
    except subprocess.TimeoutExpired as exc:
        rc = 124
        note = "plain ssh local timeout after 60s"
        part = getattr(exc, "output", None)
        if isinstance(part, (bytes, bytearray)):
            out_b = bytes(part)
    except OSError as exc:
        rc = 127
        note = "plain ssh launch failed: %s: %s" % (type(exc).__name__, exc)
    try:
        with open(os.path.join(out_dir, "pcap_info.txt"), "wb") as f:
            f.write(out_b)
        with open(os.path.join(out_dir, "pcap_info.stderr.txt"), "wb") as f:
            f.write(err_b)
            if note:
                if err_b and not err_b.endswith(b"\n"):
                    f.write(b"\n")
                f.write(("[DRIVER] %s\n" % note).encode("utf-8"))
    except OSError as exc:
        if not note:
            note = "cannot write pcap_info: %s" % exc
    info["pcap_ssh_rc"] = rc
    info["pcap_note"] = note

    text = out_b.decode("utf-8", "replace")
    sha = None
    size = None
    m = re.search(r"\b([0-9a-fA-F]{64})\b", text)
    if m:
        sha = m.group(1).lower()
    for line in text.splitlines():
        s = line.strip()
        if re.match(r"^[0-9]+$", s):
            size = int(s)
    return sha, size, info


def _preflight(out_dir):
    """Verify peer bench tools before running a round (no sudo needed).

    Writes preflight.log; returns dict with ok / hashes / checks.
    Requires: /tmp/p7b_biz/a13_climb.py sha == repo copy, /tmp/p7b_biz/p7b_tcp_sink_multi
    md5 == known-good, and /tmp/p7b_snap.sh + /tmp/p7b_biz/p7b_snap.sh both present.
    """
    info = {"ok": False, "checks": {}, "log": "preflight.log"}
    info["local_a13_climb_sha256"] = _sha256_file(CLIMB_TOOL)
    cmd = (
        "sha256sum /tmp/p7b_biz/a13_climb.py /tmp/p7b_biz/p7b_snap.sh /tmp/p7b_snap.sh 2>&1; "
        "md5sum /tmp/p7b_biz/p7b_tcp_sink_multi 2>&1; true"
    )
    rc, note = _run_to_file(
        [PY, PEER_SSH, cmd],
        os.path.join(out_dir, "preflight.log"),
        _base_child_env(),
        90.0,
    )
    text = _read_text(os.path.join(out_dir, "preflight.log"))
    info["preflight_rc"] = rc
    if note:
        info["preflight_note"] = note

    def _grab(pat):
        m = re.search(pat, text)
        return m.group(1).lower() if m else None

    climb_sha = _grab(r"([0-9a-fA-F]{64})\s+/tmp/p7b_biz/a13_climb\.py\b")
    snap_root = _grab(r"([0-9a-fA-F]{64})\s+/tmp/p7b_snap\.sh\b")
    snap_biz = _grab(r"([0-9a-fA-F]{64})\s+/tmp/p7b_biz/p7b_snap\.sh\b")
    sink_md5 = _grab(r"([0-9a-fA-F]{32})\s+/tmp/p7b_biz/p7b_tcp_sink_multi\b")
    info["remote_a13_climb_sha256"] = climb_sha
    info["remote_p7b_snap_sha256"] = snap_root
    info["remote_p7b_biz_snap_sha256"] = snap_biz
    info["remote_sink_multi_md5"] = sink_md5
    checks = {
        "a13_climb_sha_match": (climb_sha is not None and climb_sha == info["local_a13_climb_sha256"]),
        "sink_multi_md5_match": (sink_md5 == EXPECT_SINK_MULTI_MD5),
        "p7b_snap_root_present": (snap_root is not None),
        "p7b_snap_biz_present": (snap_biz is not None),
    }
    info["checks"] = checks
    info["ok"] = all(checks.values())
    return info


def _parse_id_text(text, bid):
    """Parse p7b_snap.sh id output -> (ok, id_bid_lower, reasons)."""
    reasons = []
    if re.search(r"(?m)^ID_FAIL\b", text):
        reasons.append("ID_FAIL present")
    if not re.search(r"(?m)^ID_OK\b", text):
        reasons.append("ID_OK line missing")
    m = re.search(r"(?m)^ID_BID\s+(0x[0-9a-fA-F]+)", text)
    got = m.group(1).lower() if m else None
    if got is None:
        reasons.append("ID_BID line missing")
    else:
        try:
            got_i = int(got, 16)
            bid_i = int(bid, 16)
        except ValueError:
            got_i, bid_i = None, -1
        if got_i != bid_i:
            reasons.append("ID_BID %s != requested %s" % (got, bid))
    return (len(reasons) == 0), got, reasons


def _parse_verdict_text(text):
    m = re.search(r"(?m)^BOARD_A13_VERDICT\s+(PASS|FAIL|INVALID)\s*$", text)
    return m.group(1) if m else None


def _write_result(out_dir, result):
    path = os.path.join(out_dir, "round_result.json")
    tmp = path + ".tmp"
    try:
        with open(tmp, "w", encoding="utf-8", newline="\n") as f:
            json.dump(result, f, ensure_ascii=False, indent=2)
            f.write("\n")
        os.replace(tmp, path)
        return True
    except OSError as exc:
        _err("cannot write %s: %s" % (path, exc))
        return False


def _summary(result, rc):
    return (
        "BOARD_ROUND bid=%s kind=%s status=%s verdict_class=%s rc=%s "
        "run_rc=%s verdict_rc=%s peer_dir=%s out=%s"
        % (
            result.get("bid"), result.get("kind"), result.get("status"),
            result.get("verdict_class"), rc, result.get("run_rc"),
            result.get("verdict_rc"), result.get("peer_dir"),
            result.get("out_dir"),
        )
    )


def main():
    ap = _Parser(description="Run one A13 climb round on the peer and judge it locally.")
    ap.add_argument("--bid", required=True,
                    help="board BUILD_ID: 0x5C, 0x63 or 0x6A (case-insensitive)")
    ap.add_argument("--kind", required=True, choices=sorted(KINDS.keys()),
                    help="climb8 (8 conns) or climb2 (2 conns)")
    ap.add_argument("--out", required=True,
                    help="output directory (refuses if round_result.json exists)")
    ap.add_argument("--timeout", type=float, default=None,
                    help="peer_ssh timeout seconds (default 900 climb8 / 600 climb2)")
    args = ap.parse_args()

    bid = _norm_bid(args.bid)
    if bid is None:
        _err("--bid must be one of 0x5C, 0x63, 0x73 (0x74) (got %r)" % (args.bid,))
        return 3

    kind = args.kind
    kcfg = KINDS[kind]
    timeout = kcfg["timeout"] if args.timeout is None else float(args.timeout)
    if timeout <= 0:
        _err("--timeout must be > 0 (got %r)" % (args.timeout,))
        return 3

    pw = os.environ.get("PEER_PW")
    if not pw:
        _err("PEER_PW environment variable is missing or empty")
        return 3

    out_dir = os.path.abspath(args.out)
    rr_path = os.path.join(out_dir, "round_result.json")
    if os.path.exists(rr_path):
        _err("refusing to overwrite existing %s" % rr_path)
        return 3
    if os.path.isdir(out_dir) and os.listdir(out_dir) and not os.path.exists(rr_path):
        _err("refusing to write into non-empty dir without round_result.json: %s" % out_dir)
        return 3

    script_name = "a13_climb_%d_%s.sh" % (kcfg["idx"], bid)
    local_script = os.path.join(NOTES_DIR, script_name)
    remote_script = "%s/%s" % (REMOTE_DIR, script_name)
    for path, label in (
        (PEER_SSH, "peer_ssh tool"),
        (VERDICT, "verdict script"),
        (local_script, "peer script"),
    ):
        if not os.path.isfile(path):
            _err("missing %s: %s" % (label, path))
            return 3

    # --- 1) create --out dir ---
    try:
        os.makedirs(out_dir, exist_ok=True)
    except OSError as exc:
        _err("cannot create --out dir %s: %s" % (out_dir, exc))
        return 3

    result = {
        "bid": bid,
        "kind": kind,
        "peer_script": script_name,
        "peer_dir": None,
        "run_rc": None,
        "renderer_rc": None,  # not applicable: no renderer step in this driver
        "verdict_rc": None,
        "verdict_class": None,
        "pcap_sha256": None,
        "pcap_size": None,
        "times": {"start": _now_iso(), "end": None},
        "out_dir": out_dir,
        "status": "RUNNING",
        "timeout": timeout,
        "local_script_sha256": _sha256_file(local_script),
        "verdict_script_sha256": _sha256_file(VERDICT),
    }

    # --- 0) preflight peer bench tools ---
    pre = _preflight(out_dir)
    result["preflight"] = pre
    if not pre["ok"]:
        result["status"] = "DRIVER_PREFLIGHT_FAIL"
        result["verdict_class"] = "DRIVER_ERROR"
        result["driver_exit_rc"] = 3
        result["times"]["end"] = _now_iso()
        if not _write_result(out_dir, result):
            return 3
        _emit(_summary(result, 3))
        return 3

    # --- 2) put peer script ---
    rc_put, note_put = _run_to_file(
        [PY, PEER_SSH, "--put", local_script, remote_script],
        os.path.join(out_dir, "put.log"),
        _base_child_env(),
        180.0,
    )
    result["put_rc"] = rc_put
    if rc_put != 0:
        result["status"] = "DRIVER_FAIL_PUT"
        if note_put:
            result["put_note"] = note_put
        result["verdict_class"] = "DRIVER_ERROR"
        result["driver_exit_rc"] = 3
        result["times"]["end"] = _now_iso()
        if not _write_result(out_dir, result):
            return 3
        _emit(_summary(result, 3))
        return 3

    # --- 3) run peer script under sudo (PEER_PW via child env only) ---
    rc_run, note_run = _run_to_file(
        [PY, PEER_SSH, "--timeout", ("%g" % timeout), "--sudo", "bash " + remote_script],
        os.path.join(out_dir, "run.log"),
        _sudo_child_env(pw),
        timeout + 180.0,
    )
    result["run_rc"] = rc_run
    if note_run:
        result["run_note"] = note_run

    # --- 4) parse peer evidence dir from run.log (last match wins) ---
    run_text = _read_text(os.path.join(out_dir, "run.log"))
    dirs = re.findall(r"dir=(/home/a/p11_bench/[^\s]+)", run_text)
    if not dirs:
        result["status"] = "DRIVER_FAIL_NODIR"
        result["verdict_class"] = "DRIVER_ERROR"
        result["driver_exit_rc"] = 3
        result["times"]["end"] = _now_iso()
        if not _write_result(out_dir, result):
            return 3
        _emit(_summary(result, 3))
        return 3
    peer_dir = dirs[-1]
    result["peer_dir"] = peer_dir

    # --- 5) fetch sink.log, climb.txt, tcpdump.log ---
    get_rc = {}
    get_notes = []
    for fn in FETCH_FILES:
        lp = os.path.join(out_dir, fn)
        glog = os.path.join(out_dir, "get_%s.log" % os.path.splitext(fn)[0])
        rc_get, note_get = _run_to_file(
            [PY, PEER_SSH, "--get", peer_dir + "/" + fn, lp],
            glog,
            _base_child_env(),
            180.0,
        )
        get_rc[fn] = rc_get
        if rc_get != 0:
            msg = "get %s failed rc=%s" % (fn, rc_get)
            if note_get:
                msg += ": " + note_get
            get_notes.append(msg)
            if os.path.isfile(lp):
                try:
                    os.remove(lp)
                except OSError:
                    pass
    result["get_rc"] = get_rc
    if get_notes:
        result["get_notes"] = get_notes

    # --- 5b) identity gate from fetched id.txt (ID_OK + ID_BID == requested bid) ---
    id_text = _read_text(os.path.join(out_dir, "id.txt"))
    id_ok, id_bid, id_reasons = _parse_id_text(id_text, bid)
    result["id_bid"] = id_bid
    result["id_ok"] = id_ok
    if id_reasons:
        result["id_reasons"] = id_reasons
    if not id_ok:
        result["status"] = "DRIVER_ID_FAIL"
        result["verdict_class"] = "DRIVER_ERROR"
        result["driver_exit_rc"] = 3
        result["times"]["end"] = _now_iso()
        if not _write_result(out_dir, result):
            return 3
        _emit(_summary(result, 3))
        return 3

    # --- 5c) climb.txt structure check (a13_climb.py actually ran) ---
    climb_text = _read_text(os.path.join(out_dir, "climb.txt"))
    first_line = ""
    for ln in climb_text.splitlines():
        if ln.strip():
            first_line = ln.strip()
            break
    climb_ok = bool(re.match(r"^PCAP packets=\d+ conns=\d+", first_line))
    result["climb_first_line"] = first_line[:120]
    result["climb_structure_ok"] = climb_ok
    if not climb_ok:
        result["status"] = "DRIVER_CLIMB_FAIL"
        result["verdict_class"] = "DRIVER_ERROR"
        result["driver_exit_rc"] = 3
        result["times"]["end"] = _now_iso()
        if not _write_result(out_dir, result):
            return 3
        _emit(_summary(result, 3))
        return 3

    # --- 6) pcap digest / size via plain ssh (no sudo) ---
    sha, size, pinfo = _fetch_pcap_info(peer_dir, out_dir)
    result["pcap_sha256"] = sha
    result["pcap_size"] = size
    result["pcap_remote"] = pinfo["pcap_remote"]
    result["pcap_ssh_rc"] = pinfo["pcap_ssh_rc"]
    if pinfo["pcap_note"]:
        result["pcap_note"] = pinfo["pcap_note"]

    # --- 7) local verdict (no piping) ---
    verdict_log = os.path.join(out_dir, "verdict.log")
    missing = [fn for fn in VERDICT_FILES
               if not os.path.isfile(os.path.join(out_dir, fn))]
    if missing:
        result["status"] = "DRIVER_FETCH_MISSING"
        result["verdict_class"] = "DRIVER_ERROR"
        result["verdict_note"] = "verdict not run; missing input(s): " + ", ".join(missing)
        result["driver_exit_rc"] = 3
        result["times"]["end"] = _now_iso()
        if not _write_result(out_dir, result):
            return 3
        _emit(_summary(result, 3))
        return 3
    vcmd = [
        PY, VERDICT, "board-a13",
        "--sink", os.path.join(out_dir, "sink.log"),
        "--climb", os.path.join(out_dir, "climb.txt"),
        "--tcpdump", os.path.join(out_dir, "tcpdump.log"),
        "--conns", str(kcfg["conns"]),
        "--want", str(WANT_BYTES),
        "--max-exc", str(MAX_EXC),
    ]
    rc_v, note_v = _run_to_file(vcmd, verdict_log, _base_child_env(), 300.0)
    result["verdict_rc"] = rc_v
    if note_v:
        result["verdict_note"] = note_v

    vr = result["verdict_rc"]
    vtext = _read_text(verdict_log)
    vword = _parse_verdict_text(vtext)
    result["verdict_word"] = vword
    expected_word = {0: "PASS", 1: "FAIL", 2: "INVALID"}.get(vr)
    if vword is None or (expected_word is not None and vword != expected_word):
        result["status"] = "DRIVER_VERDICT_FORMAT_FAIL"
        result["verdict_class"] = "DRIVER_ERROR"
        result["verdict_note"] = "verdict rc=%s but parsed word=%r" % (vr, vword)
        result["driver_exit_rc"] = 3
        result["times"]["end"] = _now_iso()
        if not _write_result(out_dir, result):
            return 3
        _emit(_summary(result, 3))
        return 3
    if vr == 0:
        vclass = "PASS"
    elif vr == 1:
        vclass = "FAIL"
    else:
        vclass = "INVALID"
    result["verdict_class"] = vclass
    result["status"] = "OK"
    exit_rc = vr if vr in (0, 1, 2) else 2
    result["driver_exit_rc"] = exit_rc
    result["times"]["end"] = _now_iso()
    if not _write_result(out_dir, result):
        return 3
    _emit(_summary(result, exit_rc))
    return exit_rc


if __name__ == "__main__":
    try:
        sys.exit(main())
    except SystemExit:
        raise
    except Exception as exc:  # driver-level failure, never echo env
        _err("driver exception: %s: %s" % (type(exc).__name__, exc))
        sys.exit(3)
