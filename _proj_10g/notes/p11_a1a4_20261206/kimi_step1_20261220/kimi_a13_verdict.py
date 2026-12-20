#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Machine verdict for A13 board / xsim logs (standalone new file, stdlib only).

Exit codes (all modes): 0 = PASS, 1 = FAIL (DUT behavior fails criteria), 2 = INVALID
(unreadable/missing input or untrustworthy pcap capture, e.g. tcpdump kernel drops).

Key tool facts honored (verified in repo docs):
  * p7b_tcp_sink_multi prints MULTI_SUM ok=0 err=conns and exits rc=1 on NORMAL runs
    (A3_FINDINGS_20261206.md section 1.2). Never require ok==conns or SINK_RC==0.
    Per-conn v2 criterion: status==0 && mism==0 && 0 <= got-want < 65536.
  * a13_climb.sh / a13_climb_8_*.sh exit 0 on failure because last command is echo/ls;
    never trust wrapper exit code.
  * tb_a13_crawl.v prints lines for human reading; closed includes dw=0,cap=0 RTO
    repeats, so xsim-crawl gates closed_stale / maxexc / step1460 / liveness instead.
"""
import argparse
import os
import re
import sys

PASS, FAIL, INVALID = 0, 1, 2


def kv_dict(line):
    return dict(re.findall(r"([A-Za-z_]\w*)=([^\s]+)", line))


def to_int(d, key):
    if key not in d:
        raise ValueError("missing field %s" % key)
    return int(d[key], 0)


def read_lines(path):
    if not path or not os.path.isfile(path):
        raise IOError("missing file: %s" % path)
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        return f.read().splitlines()


def verdict_line(kind, status, reasons, extra=""):
    print("%s_VERDICT %s" % (kind, status))
    for r in reasons:
        print("  REASON %s" % r)
    if extra:
        print("  SUMMARY %s" % extra)


def cmd_board_a13(args):
    reasons = []
    invalid_reasons = []
    try:
        sink_lines = read_lines(args.sink)
        climb_lines = read_lines(args.climb)
        td_lines = read_lines(args.tcpdump)
    except IOError as e:
        verdict_line("BOARD_A13", "INVALID", [str(e)])
        return INVALID

    captured = None
    dropped = None
    for l in td_lines:
        m = re.search(r"(\d+)\s+packets captured", l)
        if m:
            captured = int(m.group(1))
        m = re.search(r"(\d+)\s+packets dropped by kernel", l)
        if m:
            dropped = int(m.group(1))
    if dropped is None or captured is None:
        invalid_reasons.append("tcpdump summary lines missing (cannot certify pcap)")
    elif dropped != 0:
        invalid_reasons.append("tcpdump kernel drops=%d > 0 (pcap right-edge incomplete)" % dropped)
    elif captured <= 0:
        invalid_reasons.append("tcpdump captured=0")
    if invalid_reasons:
        verdict_line("BOARD_A13", "INVALID", invalid_reasons)
        return INVALID

    multi_conn = []
    multi_sum = []
    for l in sink_lines:
        s = l.strip()
        if s.startswith("MULTI_CONN "):
            multi_conn.append(kv_dict(s))
        elif s.startswith("MULTI_SUM "):
            multi_sum.append(kv_dict(s))
    if not multi_sum:
        invalid_reasons.append("no MULTI_SUM line (sink summary absent)")
    if len(multi_conn) != args.conns:
        reasons.append("MULTI_CONN count=%d expected=%d" % (len(multi_conn), args.conns))
    if invalid_reasons:
        verdict_line("BOARD_A13", "INVALID", invalid_reasons)
        return INVALID

    ids = []
    lports = []
    seen_ids = set()
    try:
        for d in multi_conn:
            cid = to_int(d, "id")
            ids.append(cid)
            if cid in seen_ids:
                reasons.append("duplicate MULTI_CONN id=%d" % cid)
            seen_ids.add(cid)
            status = to_int(d, "status")
            err = to_int(d, "err")
            got = to_int(d, "got")
            want = to_int(d, "want")
            mism = to_int(d, "mism")
            lport = to_int(d, "lport")
            lports.append(lport)
            if status != 0 or err != 0:
                reasons.append("conn id=%d status=%d err=%d" % (cid, status, err))
            if mism != 0:
                reasons.append("conn id=%d mism=%d" % (cid, mism))
            if args.want > 0 and want != args.want:
                reasons.append("conn id=%d want=%d expected_want=%d" % (cid, want, args.want))
            if not (0 <= got - want < 65536):
                reasons.append("conn id=%d got-want=%d out of [0,65536)" % (cid, got - want))
        if set(ids) != set(range(args.conns)):
            reasons.append("MULTI_CONN id set mismatch: got=%s expected=%s" % (sorted(ids), list(range(args.conns))))
        if len(set(lports)) != len(lports):
            reasons.append("duplicate lport among MULTI_CONN rows")

        ms = multi_sum[-1]
        for f in ("mism", "stall", "eof_short"):
            if to_int(ms, f) != 0:
                reasons.append("MULTI_SUM %s=%d" % (f, to_int(ms, f)))
        if "conns" in ms and to_int(ms, "conns") != args.conns:
            reasons.append("MULTI_SUM conns=%s != %d" % (ms["conns"], args.conns))
    except ValueError as e:
        verdict_line("BOARD_A13", "INVALID", ["sink field parse error: %s" % e])
        return INVALID

    climb_conns = []
    climb_ports = set()
    try:
        for l in climb_lines:
            m = re.match(r"^\s*conn\s+(\d+)->(\d+)\s+(.*)$", l.strip())
            if m:
                d = kv_dict(m.group(3))
                sport = int(m.group(1))
                dport = int(m.group(2))
                segs = to_int(d, "segs")
                max_exc = to_int(d, "max_exc")
                n_newmax = to_int(d, "n_newmax")
                climb_conns.append((sport, dport, segs, max_exc, n_newmax))
                climb_ports.add(dport)
                if segs <= 0:
                    reasons.append("climb conn %d->%d segs=%d" % (sport, dport, segs))
                if max_exc > args.max_exc:
                    reasons.append("climb conn %d->%d max_exc=%d > cap=%d" % (sport, dport, max_exc, args.max_exc))
        if len(climb_conns) != args.conns:
            reasons.append("climb conn row count=%d expected=%d (missing zero-seg conns)" % (len(climb_conns), args.conns))
        if set(lports) and climb_ports != set(lports):
            reasons.append("climb peer-port set != sink lport set (wrong file pair or missing conn): climb=%s sink=%s" %
                           (sorted(climb_ports), sorted(set(lports))))
    except ValueError as e:
        verdict_line("BOARD_A13", "INVALID", ["climb field parse error: %s" % e])
        return INVALID

    extra = "conns=%d tcpdump_captured=%d tcpdump_dropped=%d max_climb_conn=%d max_exc_cap=%d note=ignore MULTI_SUM ok/err and sink rc per A3_FINDINGS_1.2" % (
        args.conns, captured, dropped, len(climb_conns), args.max_exc)
    if reasons:
        verdict_line("BOARD_A13", "FAIL", reasons[:40], extra)
        return FAIL
    verdict_line("BOARD_A13", "PASS", [], extra)
    return PASS


def parse_param_conn(l):
    m = re.match(r"^\s*A13_PARAM CONN\s+(\d+):\s+(.*)$", l)
    if not m:
        return None
    cid = int(m.group(1))
    d = kv_dict(m.group(2))
    return cid, d


def cmd_xsim_param(args):
    try:
        lines = read_lines(args.log)
    except IOError as e:
        verdict_line("XSIM_PARAM", "INVALID", [str(e)])
        return INVALID

    sum_rows = [l for l in lines if l.startswith("=== A13_PARAM SUMMARY")]
    verdicts = [l for l in lines if l.startswith("A13_PARAM_VERDICT ")]
    done = any(l.strip() == "A13_PARAM DONE" for l in lines)
    conns = []
    for l in lines:
        r = parse_param_conn(l)
        if r is not None:
            conns.append(r)

    if not done or not sum_rows or len(verdicts) != 1:
        verdict_line("XSIM_PARAM", "INVALID",
                     ["missing DONE/SUMMARY or verdict line count=%d" % len(verdicts)])
        return INVALID

    sd = kv_dict(sum_rows[-1])
    try:
        nconn = to_int(sd, "nconn")
        stat_frames = to_int(sd, "stat_frames")
        init_exc = to_int(sd, "init_exc")
    except ValueError as e:
        verdict_line("XSIM_PARAM", "INVALID", ["summary parse error: %s" % e])
        return INVALID

    tb_pass = verdicts[0].startswith("A13_PARAM_VERDICT PASS")
    reasons = []
    if not tb_pass:
        reasons.append("TB printed FAIL verdict: %s" % verdicts[0])
    if len(conns) != nconn or sorted(c for c, _ in conns) != list(range(nconn)):
        reasons.append("A13_PARAM CONN rows do not cover 0..nconn-1 (%d rows, nconn=%d)" % (len(conns), nconn))

    for cid, d in conns:
        try:
            cst = to_int(d, "closed_stale")
            hole_all = to_int(d, "hole_all")
            hole_late = to_int(d, "hole_late")
            prog = to_int(d, "prog")
        except ValueError as e:
            verdict_line("XSIM_PARAM", "INVALID", ["conn %d parse error: %s" % (cid, e)])
            return INVALID
        if cst != 0:
            reasons.append("conn %d closed_stale=%d" % (cid, cst))
        if hole_late != 0:
            reasons.append("conn %d hole_late=%d" % (cid, hole_late))
        if init_exc == 0 and hole_all != 0:
            reasons.append("conn %d clean-start hole_all=%d" % (cid, hole_all))
        if prog < args.min_prog:
            reasons.append("conn %d prog=%d < min_prog=%d" % (cid, prog, args.min_prog))

    if stat_frames <= 0:
        reasons.append("stat_frames=%d" % stat_frames)

    extra = "nconn=%d stat_frames=%d init_exc=%d min_prog_req=%d tb_verdict=%s" % (
        nconn, stat_frames, init_exc, args.min_prog, "PASS" if tb_pass else "FAIL")
    if reasons:
        verdict_line("XSIM_PARAM", "FAIL", reasons[:60], extra)
        return FAIL
    verdict_line("XSIM_PARAM", "PASS", [], extra)
    return PASS


def cmd_xsim_crawl(args):
    try:
        lines = read_lines(args.log)
    except IOError as e:
        verdict_line("XSIM_CRAWL", "INVALID", [str(e)])
        return INVALID
    if not any(l.strip() == "A13_CRAWL DONE" for l in lines):
        verdict_line("XSIM_CRAWL", "INVALID", ["missing A13_CRAWL DONE"])
        return INVALID
    sum_rows = [l for l in lines if l.startswith("=== A13_CRAWL SUMMARY")]
    conns = []
    for l in lines:
        m = re.match(r"^\s*A13_CRAWL CONN\s+(\d+):\s+(.*)$", l)
        if m:
            conns.append((int(m.group(1)), kv_dict(m.group(2))))
    if not sum_rows or not conns:
        verdict_line("XSIM_CRAWL", "INVALID", ["missing SUMMARY or CONN rows"])
        return INVALID

    reasons = []
    sd = kv_dict(sum_rows[-1])
    try:
        stat_frames = to_int(sd, "stat_frames")
        tot_starts = 0
        closed_sum = 0
        max_exc_seen = 0
        for cid, d in conns:
            cst = to_int(d, "closed_stale")
            cl = to_int(d, "closed")
            mx = to_int(d, "maxexc")
            st = to_int(d, "step1460")
            starts = to_int(d, "starts")
            tot_starts += starts
            closed_sum += cl
            max_exc_seen = max(max_exc_seen, mx)
            if cst > args.max_closed_stale:
                reasons.append("conn %d closed_stale=%d > %d" % (cid, cst, args.max_closed_stale))
            if mx > args.max_exc:
                reasons.append("conn %d maxexc=%d > %d" % (cid, mx, args.max_exc))
            if st > args.max_step1460:
                reasons.append("conn %d step1460=%d > %d" % (cid, st, args.max_step1460))
    except ValueError as e:
        verdict_line("XSIM_CRAWL", "INVALID", ["field parse error: %s" % e])
        return INVALID
    if stat_frames <= 0 or tot_starts <= 0:
        reasons.append("liveness fail: stat_frames=%d tot_starts=%d" % (stat_frames, tot_starts))

    extra = "rows=%d stat_frames=%d tot_starts=%d max_exc_seen=%d closed_sum(incl dw0)=%d" % (
        len(conns), stat_frames, tot_starts, max_exc_seen, closed_sum)
    if reasons:
        verdict_line("XSIM_CRAWL", "FAIL", reasons[:60], extra)
        return FAIL
    verdict_line("XSIM_CRAWL", "PASS", [], extra)
    return PASS


def self_test():
    import tempfile
    tmp = tempfile.mkdtemp(prefix="kimi_a13_verdict_selftest_")
    sink_ok = "\n".join([
        "MULTI_SUM conns=2 ok=0 eof_short=0 stall=0 err=2 bytes=10002200 mism=0 wall=0.1 agg_Mbps=1 check=lane8",
        "MULTI_CONN id=0 status=0 err=0 got=5001100 want=5000000 mism=0 first=-1 wall=0.1 lport=33802",
        "MULTI_CONN id=1 status=0 err=0 got=5001100 want=5000000 mism=0 first=-1 wall=0.1 lport=33803",
        "MULTI_SUM conns=2 ok=0 eof_short=0 stall=0 err=2 bytes=10002200 mism=0 wall=0.1 agg_Mbps=1 check=lane8",
    ])
    climb_ok = "\n".join([
        "conn 8080->33802 segs=3423 acks=100 max_exc=2920 n_newmax=4",
        "    step_hist: 1460:x3",
        "conn 8080->33803 segs=3423 acks=100 max_exc=1460 n_newmax=3",
        "    step_hist: 1460:x2",
    ])
    td_ok = "10 packets captured\n10 packets received by filter\n0 packets dropped by kernel\n"

    def w(name, txt):
        p = os.path.join(tmp, name)
        with open(p, "w", encoding="utf-8") as f:
            f.write(txt)
        return p

    p_s = w("sink.txt", sink_ok)
    p_c = w("climb.txt", climb_ok)
    p_t = w("td.txt", td_ok)

    a = argparse.Namespace(sink=p_s, climb=p_c, tcpdump=p_t, conns=2, want=5000000, max_exc=2920)
    assert cmd_board_a13(a) == PASS, "board PASS case failed"
    # mism > 0 must FAIL (A3 blind spot)
    s_bad = sink_ok.replace("mism=0 first=-1 wall=0.1 lport=33803", "mism=12345 first=0 wall=0.1 lport=33803")
    a2 = argparse.Namespace(sink=w("sink_bad.txt", s_bad), climb=p_c, tcpdump=p_t, conns=2, want=5000000, max_exc=2920)
    assert cmd_board_a13(a2) == FAIL, "mism case must FAIL"
    # max_exc climb must FAIL
    c_bad = climb_ok.replace("max_exc=2920", "max_exc=124100")
    a3 = argparse.Namespace(sink=p_s, climb=w("climb_bad.txt", c_bad), tcpdump=p_t, conns=2, want=5000000, max_exc=2920)
    assert cmd_board_a13(a3) == FAIL, "crawl max_exc must FAIL"
    # tcpdump kernel drops must be INVALID (exit 2), not PASS and not FAIL
    a4 = argparse.Namespace(sink=p_s, climb=p_c, tcpdump=w("td_bad.txt", td_ok.replace("0 packets dropped", "17 packets dropped")), conns=2, want=5000000, max_exc=2920)
    assert cmd_board_a13(a4) == INVALID, "tcpdump drops must be INVALID"
    # missing conn in climb (zero-byte connection never appears) must FAIL
    c_miss = "\n".join(climb_ok.splitlines()[:2]) + "\n"
    a5 = argparse.Namespace(sink=p_s, climb=w("climb_miss.txt", c_miss), tcpdump=p_t, conns=2, want=5000000, max_exc=2920)
    assert cmd_board_a13(a5) == FAIL, "missing climb conn must FAIL"
    # port mismatch cross-run guard
    c_port = climb_ok.replace("8080->33803", "8080->39999")
    a6 = argparse.Namespace(sink=p_s, climb=w("climb_port.txt", c_port), tcpdump=p_t, conns=2, want=5000000, max_exc=2920)
    assert cmd_board_a13(a6) == FAIL, "port mismatch must FAIL"

    # xsim-crawl checks on fixture if present
    here = os.path.dirname(os.path.abspath(__file__))
    parent = os.path.dirname(here)
    g1_fixed = os.path.join(parent, "A13_FIX_WINID_20261219", "g1_crawl15_fixed.log")
    if os.path.isfile(g1_fixed):
        rc = cmd_xsim_crawl(argparse.Namespace(log=g1_fixed, max_closed_stale=0, max_exc=4380, max_step1460=0))
        assert rc == PASS, "real fixed G1 fixture should PASS xsim-crawl"
    s_fail = sink_ok
    rc_last = 0
    print("SELF_TEST_OK all synthetic assertions passed" + (" + real G1 fixture" if os.path.isfile(g1_fixed) else ""))
    return PASS


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    sub = ap.add_subparsers(dest="cmd")

    b = sub.add_parser("board-a13")
    b.add_argument("--sink", required=True)
    b.add_argument("--climb", required=True)
    b.add_argument("--tcpdump", required=True)
    b.add_argument("--conns", type=int, default=8)
    b.add_argument("--want", type=int, default=5000000)
    b.add_argument("--max-exc", type=int, default=2920)
    b.set_defaults(fn=cmd_board_a13)

    xp = sub.add_parser("xsim-param")
    xp.add_argument("--log", required=True)
    xp.add_argument("--min-prog", type=int, default=50000)
    xp.set_defaults(fn=cmd_xsim_param)

    xc = sub.add_parser("xsim-crawl")
    xc.add_argument("--log", required=True)
    xc.add_argument("--max-closed-stale", type=int, default=0)
    xc.add_argument("--max-exc", type=int, default=4380)
    xc.add_argument("--max-step1460", type=int, default=0)
    xc.set_defaults(fn=cmd_xsim_crawl)

    st = sub.add_parser("self-test")
    st.set_defaults(fn=lambda a: self_test())

    args = ap.parse_args()
    if not getattr(args, "fn", None):
        ap.print_help()
        return INVALID
    return args.fn(args)


if __name__ == "__main__":
    sys.exit(main())
