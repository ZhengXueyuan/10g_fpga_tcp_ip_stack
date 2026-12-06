# A8 读数侧修正提案：`p7b_snap.sh` 标签表（2026-12-07 05:05，**未应用；待 kimi 复审**）

> 依据 = `A8_W52W73_0x5C_20261207.md`（0x5C 890 点捕获 + wrapper 现读）：
> 自 **0x3B（2026-11-04）** 起 `wrapper_p4.v:6266-6268` 把 W51/W52/W53 **无条件**
> 重映射为 DIAG3B 诊断字；W71 在 `P11_DIAG_TX=1`（产品）里是 `tx_dbg_bundle`。
> 现役标签表（`_proj_pcie/p7b_biz/p7b_snap.sh:158-159, 182-183`）仍是旧业务名
> ⇒ 按标签引用会误读。**人读层变更 ⇒ 本提案先不落盘/不部署，待 kimi 复核。**

## 现状（仓库件 `_proj_pcie/p7b_biz/p7b_snap.sh`）

```
158: [51]=app_tx_bytes         [52]=app_tx_frames       [53]=app_rx_bytes
159: [54]=app_mismatch         [55]=tx_stat_retx        [56]=udpapp_tx_ovf
...
182: [71]=app_stat_up_ev      [72]=app_stat_sw_req     [73]=app_stat_sw_apply
183: [74]=app_stat_up_pend
```

## 提议（产品构建口径：`P11_CFG=c4` + `P11_APP8` + `P11_DIAG_TX=1` + `P11_DIAG_SLOT=0`）

```diff
-[51]=app_tx_bytes         [52]=app_tx_frames       [53]=app_rx_bytes
-[54]=app_mismatch         [55]=tx_stat_retx        [56]=udpapp_tx_ovf
+[51]=DIAG3B_tx_ready_16b  [52]=DIAG3B_evcnt_estab  [53]=DIAG3B_init_ovf
+[54]=app_mismatch         [55]=tx_stat_retx        [56]=udpapp_tx_ovf
...
-[71]=app_stat_up_ev      [72]=app_stat_sw_req     [73]=app_stat_sw_apply
+[71]=tx_dbg_bundle       [72]=app_stat_sw_req     [73]=app_stat_sw_apply
 [74]=app_stat_up_pend
```

## 语义注释（建议同步写进脚本头）

- **W51** = `{16'd0, app_tx_ready[15:0]}`（DIAG3B，0x3B 起；**不再是 app_tx_bytes**）。
- **W52** = `{app_ev_cnt[15:0], app_estab_cnt[15:0]}`（DIAG3B）。
- **W53** = `app_init_ovf`（DIAG3B）。
- **W54** = `app_mismatch`（产品 `P11_DIAG_SLOT=0`；该宏 =1 时是
  `{dg_estab_mask, dg_wnd_zero_mask}`）。
- **W71** = `tx_dbg_bundle[31:0]`（产品 `P11_DIAG_TX=1`；该宏 =0 时才是
  `app_stat_up_ev`）。
- **W72/W73/W74** = `app_stat_sw_req/sw_apply/up_pend`（产品）；`P11_DIAG_SLOT=1` 时
  是扫描心跳 / `act_id[31:0]` / `init_state`。
- **产品窗口已无 `app_tx_bytes` / `app_tx_frames`**（只走 UART 状态行）；若需要，
  必须另立映射（**观测几何变更 ⇒ Tier A 刷新手续**，见 `doc-governance-human-layer.md`）。

## 落地步骤（复审通过后）

1. 改仓库件 `_proj_pcie/p7b_biz/p7b_snap.sh`（上述两处 + 头注释）。
2. 部署到对端 `/tmp/p7b_biz/p7b_snap.sh`（`peer_ssh.py --put`）。
3. 正控：用 `A8W_20261207/basin_A8W_snap.log` 的 890 点读数核对新标签下
   W51/W52/W53/W71 的语义（值 ↔ 标签自洽）。
4. 通知读侧下游（任何按 W51–W54/W71 标签写判据的脚本/文档）。
