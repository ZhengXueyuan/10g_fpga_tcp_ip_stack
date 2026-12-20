#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Regenerate clean UTF-8 markdown tables from archived JSON results."""
import json
import os

HERE = os.path.dirname(os.path.abspath(__file__))
BASE = os.path.join(HERE, "raw")
OUT = os.path.join(BASE, "generated_tables")
os.makedirs(OUT, exist_ok=True)

d = json.load(open(os.path.join(BASE, "xsim", "results.json"), encoding="utf-8"))
by = {(r["variant"], r["name"]): r for r in d["results"]}
names = []
for r in d["results"]:
    if r["name"] not in names:
        names.append(r["name"])
lines = [
    "| 配置臂（统一活性阈值 `MIN_PROG=23,360`） | BASE 判词 | BASE frames / hole_late / min_prog | FIX 判词 | FIX frames / hole_late / min_prog | FIX hole_all / closed_stale |",
    "|---|---|---|---|---|---|",
]
for n in names:
    b, f = by[("BASE", n)], by[("FIX", n)]
    lines.append("| `%s` | %s | %s / %s / %s | %s | %s / %s / %s | %s / %s |" % (
        n, b["status"], b.get("stat_frames"), b.get("max_hole_late"), b.get("min_prog"),
        f["status"], f.get("stat_frames"), f.get("max_hole_late"), f.get("min_prog"),
        f.get("max_hole_all"), f.get("closed_stale_sum")))
with open(os.path.join(OUT, "tbl_clean30.md"), "w", encoding="utf-8", newline="\n") as f:
    f.write("\n".join(lines) + "\n")

diag = json.load(open(os.path.join(BASE, "xsim_diag", "results.json"), encoding="utf-8"))
dmap = {(r["variant"], r["name"]): r for r in diag}
dnames = []
for r in diag:
    if r["name"] not in dnames:
        dnames.append(r["name"])
desc = {
    "diag_rr_base": "RR 源，无 tready 停顿，无抖动（对照）",
    "diag_rr_tready": "RR 源 + tready 成串停顿（仅反压变量）",
    "diag_rr_jit": "RR 源 + ACK/DRAIN 抖动（仅抖动变量）",
    "diag_src1_only": "随机源 SRC_MODE=1（仅源模式变量）",
    "diag_all_p0": "随机源 + tready 停顿 + 抖动，persist=0（组合臂）",
    "diag_all_p1": "随机源 + tready 停顿 + 抖动，persist=1",
    "diag_all_fastRTO_p0": "组合臂但快 RTO（RTO_LIM=16，CY_MAX=1.2M）",
}
l2 = [
    "| 消融臂（`RTO_LIM=12207` 除标注外，`NCONN=8, INIT_EXC=0`） | 变量说明 | FIX `stat_frames` / `peer_ok` / `rej_hole` / `rej_rcap` | FIX `len_mm`/`xseq_mm`/`m_stab`/`s_stab` | FIX `min_prog` / `hole_late` | BASE `hole_late` / `min_prog` |",
    "|---|---|---|---|---|---|",
]
for n in dnames:
    b, f = dmap[("BASE", n)], dmap[("FIX", n)]
    fb = f.get("diag_frames_kv", {})
    l2.append("| `%s` | %s | %s / %s / %s / %s | %s/%s/%s/%s | %s / %s | %s / %s |" % (
        n, desc[n], f.get("stat_frames"), fb.get("peer_ok"), fb.get("rej_hole"), fb.get("rej_rcap"),
        fb.get("len_mm"), fb.get("xseq_mm"), fb.get("m_stab_viol"), fb.get("s_stab_viol"),
        f.get("min_prog"), f.get("max_hole_late"), b.get("max_hole_late"), b.get("min_prog")))
with open(os.path.join(OUT, "tbl_diag.md"), "w", encoding="utf-8", newline="\n") as f:
    f.write("\n".join(l2) + "\n")
print("TABLES_REGENERATED_UTF8_OK")
