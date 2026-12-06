# A3 600 轮回归（修正判据版 sx_multi_loop_p2.sh）在 0x5C 上复跑（2026-12-07 04:54–05:0x）

## 配方

- 板 = **0x5C**（新鲜 JTAG 重烧：HIGH + BID 0x5c + NFF=0 后开跑）。
- `sx_multi_loop_p2.sh 600 8 16777216 192.168.100.2 nsa`：
  **600 轮 × 8 并发连接 × 16 MiB/连**，`--check lane8` 内容校验；
  判据修正版（2026-12-06）：**内容失配（status=0, got≈want, mism>0）是一等事件**
  （v1 曾把它当 ok ⇒ 旧"600 轮全绿"对内容族是盲的），每轮另记 W97 前后差，
  命中时自动 `p7b_bad_dump_v2` 逐连探针。
- 对端原件目录 = `/home/a/p11_bench/a3p2_loop_20261207_045432/`
  （600 个 `r_*.txt`；**无 `EVENT_*`/`dump_*` 文件**）。

## 结果（预注册判据）

- **`rounds_with_events = 0` / `rounds_with_content_events = 0`**（600/600 轮）。
- 每轮 `ok=8/8`、`mism_conns=0`、`mism_bytes=0`、`stall=0`、`zero=0`、`short=0`、
  `other=0`；逐连接 4,800 行全部 `status=0 mism=0 first=-1`（`conn.tsv`）。
- `dW97` 逐轮 ∈ {0, +3, −2, −3}（mod 2³²）——只反映 W97[0]/[1] 的 stats 请求/应答
  翻转位；**`[2]`(事件 CDC 丢)/`[3]`(close 丢)/`[15:8]`(逐连 mismatch) 均未置位**
  （置位会使 Δ ≥ +4）。
- 本轮**未进入慢盆**（无 stall/zero/short；8 连 × 16 MiB/轮 = 128 MiB/轮，剂量远低于
  A4 阶梯的入盆剂量 —— 与 `A4_LADDER_*` 的 N≥3 + 大剂量结论相容）。

## 意义

- 本轮之前 A3 的"家族级"证据只剩 0x4C 时代的 600 轮（2–3 轮事件）；**0x5C 上
  600 轮 0 事件** ⇒ 修正判据版对**内容族**同样零命中。配合 A3 板测（3×6 连、
  bad_conns=0）与单元负对照，A3 的"已证"面进一步扩大。
- 边界：该 harness 每轮 8 连 × 16 MiB；不覆盖 A4 阶梯的入盆剂量构型。

## 证据

- 本目录 = `conn.tsv`（4,800 行逐连接记录，sha256
  `33a6f523cc2966d44f740b88011dc6a32404b54119e10a41b1e1656095162601`）+
  `SHA256SUMS.txt`；每轮 `r_*.txt` 与最终 `A3P2_LOOP_END` 行在对端原件目录。
