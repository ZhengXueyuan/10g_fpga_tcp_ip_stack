| 配置臂 | `BASE_O0`（无归属修+原序） | `BASE_W1`（仅 W1 换序） | `FIX_O0`（仅归属修，=0x63 单元逻辑） | `FIX_W1`（两修叠加） | 象限格局解读 |
|---|---|---|---|---|---|
| `brto_clean_rr_p0` | `FAIL` f=7008 mp=2920 hl=871 | `PASS` f=8658 mp=1579720 hl=0 | `PASS` f=2222 mp=404420 hl=0 | `PASS` f=8658 mp=1579720 hl=0 | W1 单独即可，归属修叠加无害/等价 |
| `brto_clean_rr_p1` | `FAIL` f=7008 mp=2920 hl=871 | `PASS` f=8658 mp=1579720 hl=0 | `PASS` f=2222 mp=404420 hl=0 | `PASS` f=8658 mp=1579720 hl=0 | W1 单独即可，归属修叠加无害/等价 |
| `brto_clean_burst_p0` | `FAIL` f=520 mp=4380 hl=75 | `FAIL` f=4878 mp=2920 hl=947 | `FAIL` f=38 mp=2920 hl=0 | `PASS` f=905 mp=141620 hl=0 | **单修全 FAIL、仅两修叠加 PASS（强协同象限）** |
| `brto_clean_burst_p1` | `FAIL` f=520 mp=4380 hl=75 | `FAIL` f=4878 mp=2920 hl=947 | `FAIL` f=38 mp=2920 hl=0 | `PASS` f=905 mp=141620 hl=0 | **单修全 FAIL、仅两修叠加 PASS（强协同象限）** |
| `brto_clean_burst_p1_ps64` | `FAIL` f=520 mp=4380 hl=75 | `FAIL` f=4878 mp=2920 hl=947 | `FAIL` f=38 mp=2920 hl=0 | `PASS` f=905 mp=141620 hl=0 | **单修全 FAIL、仅两修叠加 PASS（强协同象限）** |
| `clean8_rr_p0` | `FAIL` f=5610 mp=46720 hl=1229 | `PASS` f=2480 mp=452600 hl=0 | `PASS` f=2471 mp=449680 hl=0 | `PASS` f=2480 mp=452600 hl=0 | W1 单独即可，归属修叠加无害/等价 |
| `clean8_burst_p0_s101` | `FAIL` f=3430 mp=80300 hl=803 | `FAIL` f=3446 mp=84680 hl=621 | `PASS` f=518 mp=45260 hl=0 | `PASS` f=445 mp=58400 hl=0 | **仅归属修（及叠加）PASS；单 W1 仍 FAIL（归属修主导）** |
| `clean8_burst_p1_s303` | `FAIL` f=3469 mp=73000 hl=1430 | `FAIL` f=3439 mp=90520 hl=698 | `PASS` f=572 mp=46720 hl=0 | `PASS` f=439 mp=55480 hl=0 | **仅归属修（及叠加）PASS；单 W1 仍 FAIL（归属修主导）** |

各象限 `status` 统计（PASS/FAIL/INVALID，共 8 组配置 × 4 象限 = 32 轮）：

| 象限 | 含义 | PASS 数 | FAIL 数 | INVALID 数 |
|---|---|---:|---:|---:|
| `BASE_O0` | 无 `win_id` 归属修 + 原 `snd_una→snd_wnd` 写序 | 0 | 8 | 0 |
| `BASE_W1` | 无归属修 + 仅 W1 `snd_wnd→snd_una` 换序 | 3 | 5 | 0 |
| `FIX_O0` | 仅 `win_id` 归属修 + 原写序（对应 0x63 TX 逻辑） | 5 | 3 | 0 |
| `FIX_W1` | `win_id` 归属修 + W1 换序叠加 | 8 | 0 | 0 |

- `O0` 象限（`BASE_O0` 与 `FIX_O0`）与已归档干净 30 轮矩阵逐项指标 `(stat_frames, hole_late, hole_all, min_prog)` 硬相等校验：覆盖 14 项（7 个重叠配置臂 × 2 个 O0 象限；`brto_clean_burst_p1_ps64` 为本轮新增臂、不在原 30 轮归档中故无锚点可比），`anchor_match` 全为 True = **True**。
