| 消融臂（`RTO_LIM=12207` 除标注外，`NCONN=8, INIT_EXC=0`） | 变量说明 | FIX `stat_frames` / `peer_ok` / `rej_hole` / `rej_rcap` | FIX `len_mm`/`xseq_mm`/`m_stab`/`s_stab` | FIX `min_prog` / `hole_late` | BASE `hole_late` / `min_prog` |
|---|---|---|---|---|---|
| `diag_rr_base` | RR 源，无 tready 停顿，无抖动（对照） | 2222 / 2218 / 0 / 4 | 0/0/0/0 | 404420 / 0 | 871 / 2920 |
| `diag_rr_tready` | RR 源 + tready 成串停顿（仅反压变量） | 8202 / 8203 / 0 / 0 | 0/0/0/0 | 1496500 / 0 | 0 / 1496500 |
| `diag_rr_jit` | RR 源 + ACK/DRAIN 抖动（仅抖动变量） | 108 / 105 / 0 / 3 | 0/0/0/0 | 17520 / 0 | 994 / 7300 |
| `diag_src1_only` | 随机源 SRC_MODE=1（仅源模式变量） | 20 / 15 / 0 / 5 | 0/0/0/0 | 0 / 0 | 31 / 4380 |
| `diag_all_p0` | 随机源 + tready 停顿 + 抖动，persist=0（组合臂） | 38 / 34 / 0 / 4 | 0/0/0/0 | 2920 / 0 | 75 / 4380 |
| `diag_all_p1` | 随机源 + tready 停顿 + 抖动，persist=1 | 38 / 34 / 0 / 4 | 0/0/0/0 | 2920 / 0 | 75 / 4380 |
| `diag_all_fastRTO_p0` | 组合臂但快 RTO（RTO_LIM=16，CY_MAX=1.2M） | 536 / 416 / 0 / 101 | 0/0/0/0 | 55480 / 0 | 751 / 77380 |
