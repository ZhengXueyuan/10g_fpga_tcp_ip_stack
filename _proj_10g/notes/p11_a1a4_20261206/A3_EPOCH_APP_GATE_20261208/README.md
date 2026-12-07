# A3-F7-v2 定向门：epoch-vs-reseed skew（app 级，2026-12-08 00:35）

> 起因 = kimi 审查 `REVIEW_KIMI_HANDOFF_20261206.md` 高-1（基线 `af7b8cc8`，早于 F7 v2
> 实施 `04015279`）：v1 的 drain+arm 残余已被 kimi 证明（CDC FIFO 2048 B > 一帧 1460 B、
> drain ≥183 拍 vs 臂在 cfg_up ~24 拍解除）。v2 改用**每字会话 epoch**；本门检验 v2 自身
> 的理论缝隙：**epoch 在事件到达拍翻转，而重播种在 `sw_apply`（可能更晚，经
> `sw_pend`/closing）** —— 该间隙若有旧载荷字被呈交，会带新 epoch 通过帧器门。

## 门

- TB = `tb/tb_a3_epoch_app.v`（新）· 入口 = `sim/a3epoch/run_tb_a3_epoch_app.bat`（新）。
- 刺激（最坏场景）：slot0 第一会话流至帧中（150 个载荷字，m_tready=1）→ **m_tready=0**
  （呈交口有字挂起）→ ev_down → +2 拍 → **同槽 ev_up（仍停流）** → 恢复 m_tready。
- 判据：
  - A1 会话 1 的 150 个载荷字全部 epoch=1；
  - A2 切换后**每个 epoch=0 载荷字**必须逐字 == 会话 1 前缀 W1[0..]（即新会话从 SEED
    重新开始）；任何旧尾字带新 epoch ⇒ FAIL（= kimi 残余路径成立）；
  - A3 切换后 epoch=0 载荷字 ≥40（重播种确实发生）。

## 结果（2026-12-08 00:35）

- **`A3_EPOCH_APP PASS n1=150 n2=40 old_after=0`**
  ⇒ 事件后 40 个 epoch-0 载荷字与会话 1 前缀（W0..W39）逐字相同；**旧尾字零泄漏、
  切换后零旧 epoch 载荷字交付**（挂起字被 E9 `drop_pw` 丢弃、0 载荷 tlast 收帧）。
- 既有帧器级门复跑：`A3-EPOCH POS PASS`（`xsim_a3ep_pos.log`）。
- 机制链（源码）：`app_pattern.v:888-915`（E6/E7 同拍 sw_pend+closing）·
  `:516-520`（E9 drop_pw 丢残字）· `:833-874`（重播种清 stg/wc_buf/carry）。

## 结论与口径边界

- **v2 下 kimi 高-1 的残余（≤584 B 型）不成立**：多帧积压（CDC FIFO 容量 > 一帧）由
  逐字 epoch 门结构性丢弃，不依赖 drain 长度；epoch-vs-reseed 间隙由 E9 + 重播种清位
  保证零载荷交付（本门实证）。kimi 推荐的 occupancy-drain 修法在 v2 下**非必需**，
  保留为防御性选项。
- 边界：本门只覆盖 slot 0（各实例逻辑同构、`ev_slot` 路由已核）；未建模帧器侧 cfg_up
  时序（由既有 `tb_a3_epoch` 覆盖）；"两次 ev_up 无 ev_down"路径未测（下一轮可加）。

## 文件

- `xsim_a3epapp.log` / `xvlog_a3epapp.log` / `xelab_a3epapp.log` = 新门全量日志；
  `xsim_a3ep_pos.log` = 既有帧器门 pos 臂复跑日志。
