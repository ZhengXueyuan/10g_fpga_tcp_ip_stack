#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Generate clean UTF-8 4-quadrant markdown table and summary stats from results.json."""
import json
import os
from collections import Counter

HERE = os.path.dirname(os.path.abspath(__file__))
RAW = os.path.join(HERE, "raw", "xsim_pairorder")
OUT = os.path.join(HERE, "raw", "generated_tables")
os.makedirs(OUT, exist_ok=True)

res = json.load(open(os.path.join(RAW, "results.json"), encoding="utf-8"))
by = {(r["quadrant"], r["name"]): r for r in res}
qorder = ["BASE_O0", "BASE_W1", "FIX_O0", "FIX_W1"]
names = []
for r in res:
    if r["name"] not in names:
        names.append(r["name"])

lines = [
    "| 配置臂 | `BASE_O0`（无归属修+原序） | `BASE_W1`（仅 W1 换序） | `FIX_O0`（仅归属修，=0x63 单元逻辑） | `FIX_W1`（两修叠加） | 象限格局解读 |",
    "|---|---|---|---|---|---|",
]
for n in names:
    cells = []
    statuses = []
    for q in qorder:
        x = by.get((q, n), {})
        st = x.get("status", "?")
        statuses.append(st)
        cells.append("`%s` f=%s mp=%s hl=%s" % (st, x.get("stat_frames"), x.get("min_prog"), x.get("max_hole_late")))
    if len(set(statuses)) == 1 and statuses[0] == "PASS":
        note = "四象限全 PASS"
    elif statuses == ["FAIL", "FAIL", "FAIL", "PASS"]:
        note = "**单修全 FAIL、仅两修叠加 PASS（强协同象限）**"
    elif statuses == ["FAIL", "FAIL", "PASS", "PASS"]:
        note = "**仅归属修（及叠加）PASS；单 W1 仍 FAIL（归属修主导）**"
    elif statuses == ["FAIL", "PASS", "PASS", "PASS"]:
        note = "W1 单独即可，归属修叠加无害/等价"
    elif statuses == ["FAIL", "PASS", "FAIL", "PASS"]:
        note = "**仅 W1 与两修过、单归属修不过（W1 主导）**"
    else:
        note = "混合/特殊格局（见数值详查）"
    lines.append("| `%s` | %s | %s | %s | %s | %s |" % (n, cells[0], cells[1], cells[2], cells[3], note))

qc = {q: Counter(by[(q, n)].get("status") for n in names if (q, n) in by) for q in qorder}
lines.append("")
lines.append("各象限 `status` 统计（PASS/FAIL/INVALID，共 %d 组配置 × 4 象限 = %d 轮）：" % (len(names), len(res)))
lines.append("")
lines.append("| 象限 | 含义 | PASS 数 | FAIL 数 | INVALID 数 |")
lines.append("|---|---|---:|---:|---:|")
for q, meaning in [("BASE_O0", "无 `win_id` 归属修 + 原 `snd_una→snd_wnd` 写序"), ("BASE_W1", "无归属修 + 仅 W1 `snd_wnd→snd_una` 换序"),
                   ("FIX_O0", "仅 `win_id` 归属修 + 原写序（对应 0x63 TX 逻辑）"), ("FIX_W1", "`win_id` 归属修 + W1 换序叠加")]:
    c = qc[q]
    lines.append("| `%s` | %s | %d | %d | %d |" % (q, meaning, c.get("PASS", 0), c.get("FAIL", 0), c.get("INVALID", 0)))

o0_anch = [r.get("anchor_match") for r in res if r["quadrant"].endswith("_O0") and "anchor_match" in r]
lines.append("")
lines.append("- `O0` 象限（`BASE_O0` 与 `FIX_O0`）与已归档干净 30 轮矩阵逐项指标 `(stat_frames, hole_late, hole_all, min_prog)` 硬相等校验：覆盖 %d 项（7 个重叠配置臂 × 2 个 O0 象限；`brto_clean_burst_p1_ps64` 为本轮新增臂、不在原 30 轮归档中故无锚点可比），`anchor_match` 全为 True = **%s**。" % (
    len(o0_anch), all(x is True for x in o0_anch) and len(o0_anch) > 0))

p = os.path.join(OUT, "sec_8_7_po_table.md")
with open(p, "w", encoding="utf-8", newline="\n") as f:
    f.write("\n".join(lines) + "\n")
print("WROTE", p)
print("COUNTS", qc, "ALL_O0_ANCHOR_TRUE", all(x is True for x in o0_anch))
