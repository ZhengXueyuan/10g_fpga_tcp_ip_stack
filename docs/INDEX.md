# 文档索引（docs/ 层）

> 本页是"给人读的文档层"（`docs/`）的总索引；更上层入口在根目录 `README.md`。
> 约定：三层文档各管一段——
> - **`docs/`（本层）**：面向人的导读：进度 / 模块 / 指标 / 术语。
> - **`agent_docs/`**：面向 AI 会话的权威工程件（规格书、验收原件、流水账）。
> - **`_proj_10g/notes/`**：全部原始事实源（每轮施工笔记与板级原件目录），由上面两层引用。

## 本层（docs/）

| 文件 | 一句话说明 |
|---|---|
| [progress.md](progress.md) | 施工进度时间线：已完成（里程碑+验收状态）/ 进行中 / 未来计划 |
| [modules.md](modules.md) | 模块划分：每个模块是什么 / 功能 / 接口 / 关键指标 / 已知缺陷 |
| [metrics.md](metrics.md) | 指标汇总：速率 / 时延 / 资源 / 时序 / 判据达成，全部注明出处与构建配置 |
| [glossary.md](glossary.md) | 术语对照表：技术词平白解释 + 项目黑话翻译（黑话只许出现在这一份） |
| [HUMAN_LAYER.md](HUMAN_LAYER.md) | 人读层清单与审查规则（哪些件算人读层、审查看什么、变更怎么通知——owner 2026-10-13 裁定落地） |
| [INDEX.md](INDEX.md) | 本页 |

## agent_docs/ 层（AI 权威件；由并行的整理轮从根目录移入）

| 文件 | 一句话说明 |
|---|---|
| [P6B_SUMMARY.md](../agent_docs/P6B_SUMMARY.md) | 1G 数据面 156.25 MHz 验收的一页式总览（35/35 判据；**读历史先读它**） |
| [P6B_ACCEPT.md](../agent_docs/P6B_ACCEPT.md) | 上述验收的原始判据表与板级读数 |
| [P6B_SPEC.md](../agent_docs/P6B_SPEC.md) | 1G 跨时钟域施工规格书 |
| [P6B_CDC_AUDIT.md](../agent_docs/P6B_CDC_AUDIT.md) | 跨时钟域审计（F-1/F-2/F-3） |
| [P6B_REVIEW.md](../agent_docs/P6B_REVIEW.md) | 1G 验收的对抗审查 |
| [P6B_INTEGRATION_REVIEW.md](../agent_docs/P6B_INTEGRATION_REVIEW.md) | 集成评审与"空门"核实 |
| [P6B_COMMIT_PLAN.md](../agent_docs/P6B_COMMIT_PLAN.md) | 1G 轮的提交计划（历史） |
| [P6E_OBS.md](../agent_docs/P6E_OBS.md) | 36 字观测窗表（**历史口径**；现役 **98 字**〔0x3C，W0..W97〕，权威源 = `board/wrapper_p4.v` 装配段 / `P7B_BIZ_WINDOW.md` §1 的 2026-10-18 更新块） |
| [P7A_SPEC.md](../agent_docs/P7A_SPEC.md) | 10G 物理层施工规格（阶段关卡 0） |
| [P7A_RESULT.md](../agent_docs/P7A_RESULT.md) | 10G 物理层板级验收原件（BER 4.997e-13） |
| [P7A_COMMIT_PLAN.md](../agent_docs/P7A_COMMIT_PLAN.md) | P7a 提交计划（历史） |
| [P7B_SPEC.md](../agent_docs/P7B_SPEC.md) | 10G 数据面施工规格（阶段关卡顺序 / 66 条正判据 + 9 条负对照） |
| [PORT_NOTES.md](../agent_docs/PORT_NOTES.md) | 全仓施工流水账与教训（2026-08 起逐日分节） |
| [ISSUE_RX_BYTE_CORRUPTION.md](../agent_docs/ISSUE_RX_BYTE_CORRUPTION.md) | 专题：1G 时代 UDP 接收方向线速字节损坏（机制未证实，历史遗留） |

## 事实源（_proj_10g/notes/，只读层）

| 想找什么 | 去哪 |
|---|---|
| **权威台账 / 最新续接点** | `_proj_10g/notes/P7B_TL_LEDGER_20261010.md`（§10-194 最新；时点 2026-11-08；此后轮次登记在 `P7B_OPEN_ITEMS.md` §0-95…§0-100 与各轮件） |
| 未解决项总表 | `_proj_10g/notes/P7B_OPEN_ITEMS.md`（§0 一张表；每条四格：现状 / 依据 / 为什么没解决 / 下一步） |
| 观测窗现役表（**98 字**，W0..W97） | 权威源 = `board/wrapper_p4.v` 装配段 / `_proj_10g/notes/P7B_BIZ_WINDOW.md` §1（2026-10-18 更新块含逐字表与逐代回溯；W97 = 8×app 跨域健康字〔0x36 起〕见 `p11_app8_cdc_20261029/README_FOR_TL.md`） |
| 下一轮开工入口（对端/板卡环境） | `_proj_10g/notes/P7B_LOOP_HANDOFF.md` §6（恢复清单）；板级现场交接见 `p11_synfix_20261105/WAKEUP_20261130.md`（最新交班，0x4C 现役轮）+ `occ_ab_20261130/TX_RING_ALIAS_20261130.md`（TX 环别名全档）+ `occ_ab_20261130/OCC_AB_0X4A_0X4B_20261130.md`（OCC A/B）+ `CFG_FIELD_HOLD_FIX_20261129.md`（0x46 轮） |
| A1–A4 修复/研究指导（kimi-tl 2026-12-06） | `_proj_10g/notes/KIMI_A1_A4_GUIDE_20261206.md`（环别名 R6 扩环路线 / DP 时序分层加固 / 相位错假设树 / 慢态复现优先；建议件非授权） |
| DP 域时序改进分层指导（kimi-tl 2026-12-06） | `_proj_10g/notes/KIMI_DP_TIMING_GUIDE_20261206.md`（物理层约束 → 产品剖面拆分 → 慢路径移出数据面时钟域 → TCB 结构改造 → 加宽降频，五层递进；含四产品形态对照；建议件非授权） |
| 基准仓+产品仓拆分结构指导（kimi-tl 2026-12-06） | `_proj_10g/notes/KIMI_REPO_SPLIT_GUIDE_20261206.md`（三层结构：基准仓 / 共享件 / 产品仓；血缘不断、门禁随行走、A1/A2 先在基准仓修复再分发；建议件非授权） |
| 里程碑落库件（措辞权威） | `P7B_STAGE{A,B,C}_MILESTONE.md` · `P7B_WU_MILESTONE.md` · `P11_LATENCY_RESEARCH_20261026.md`（延迟研究主线） |
| 独立验收原件 | `P7B_BOARD_STAGEA_ACCEPT.md` · `P7B_BOARD_STAGEB_ACCEPT.md` · `P7B_WU_ACCEPT.md` · `P7B_GATE4_ACCEPT3.md` · `P7B_LONGSEND_ACCEPT.md` |
| 资源研究 | `P7B_BRAM_REPORT.md` · `P7B_BRAM_INVENTORY.md` · `P7B_BRAM_URAM_FEASIBILITY.md` · `P7B_BRAM_TIMING_LATENCY.md` |
| 时延实测 | `P7B_LATENCY.md`（分段流水延迟）；满载占空 / 窗口归因 = `p11_e05_latency_20261027/README_FOR_TL.md`（E0.5）；慢路径控制面 p99 = `p11_e1_latency_20261027/`（E1）；快路径逐帧发送延迟 = `p11_e1a_design_20261027/`（E1a-1） |
| 板级原件目录（按轮次） | `p7b_*board*` / `p8_*` / `p9_board_*` / `p11_board_*` / `p11_app8_cdc_20261029/`（0x36 板级）/ `p11_txstarve_20261103/`（0x3B 诊断）/ `p11_synfix_20261105/`（0x3C F2）各目录（`REPORT.md` / `RESULTS.md` / `raw/`） |
| 构建读数（按位流版本） | `p7b_build*/READINGS.txt` · `p8_build_0x20/0x21/` · `p9_build_0x22/…/0x2A_20261017/` · `p11_build_0x2{C,D}_20261018/` · `p11_fix_0x30_0x31_20261025/` · `p11_fix_0x31_rom_0x32_20261026/` · `p11_e1a_design_20261027/build2/`（0x33）· `p11_app8_cdc_20261029/build_ok_0x36/`（0x36）· `p11_app8_cdc_20261029/build_fail2_0x37/`（0x37）· `p11_timing_close_20261105/`（0x3B 策略扫描）· `p11_synfix_20261105/build_ok_0x3C/`（0x3C）· `p11_synfix_20261105/build_ok_0x3D/`（0x3D 诊断）· `p11_synfix_20261105/build_fail_0x3E_a…e/` · `p11_synfix_20261105/build_ok_0x3E/`（0x3E 排水）· `p11_synfix_20261105/build_fail_0x3F_a…f/` · `p11_synfix_20261105/build_ok_0x3F/`（0x3F 排水）· `p11_synfix_20261105/build_ok_0x40*`（0x40 R1 老化）· `p11_synfix_20261105/build_fail_0x4{4,5}_*`（DIAG 路线已弃）· `p11_synfix_20261105/build_ok_0x46/`（0x46 = 生产映射 + FIELD-HOLD）· `p11_synfix_20261105/build_ok_0x48/`（0x48 诊断 = Flow_PerfOptimized_high 机制级证据）· `p11_synfix_20261105/build_ok_0x4{9,A,B}/`（0x49 R3-1a/1b / 0x4A R3-2b / 0x4B OCC=1）· `p11_synfix_20261105/build_ok_0x4C/`（**0x4C 现役** = 0x4B + `WIN_CAP_5` 0x8000）· `p11_synfix_20261105/build_meas_0x4D/`（0x4D-M 测量件，W57..W60 环别名仪器）· `p11_synfix_20261105/build_fail_0x4E_rootfix/`（0x4E 根治首版 TIMING_FAIL）· `p11_synfix_20261105/build_fail_0x4F_guardv2/`（0x4F 守卫 v2）· `p11_synfix_20261105/build_abort_0x50_synthsta/`（0x50 综合中止）· `p11_synfix_20261105/build_fail_0x5{2,3,4,5}_*/`（R2′ 扫描形四臂全 TIMING_FAIL；⚠️ 0x52 目录内 `p7b_ku5p_timing.rpt` 为 0x51 报告）· 根治补丁 `p11_synfix_20261105/RTL_TXRING_{GUARDV2,R2PRIME}_20261205.patch` |
| P11 设计/实施/审查链（2026-10-18 起） | `p9_dual_sfp_plan_20261017/` · `p11_p3_dualstack_design_20261018/` · `p11_p3_impl_20261018/` · `p11_e05_latency_20261027/`（含 kimi 审查原件副本 `artifacts/REVIEW_BOARD_0X32_E05.md` 与回灌 `REVIEW_RESPONSE.md`）· `p11_app8_contract_20261027/`（8×app 占用计数 OCC v6 + 同域构建四次失败 + 独立时钟域研究报告）· `p11_app8_cdc_20261029/`（8×app 跨域桥设计 v1→v5 + 实施 + 0x36 板级）· `p11_txstarve_20261103/`（并发归因链 + 0x39/0x3A/0x3B 诊断 + 0x3B 板级翻案 + 退化态定位）· `p11_timing_close_20261105/`（数据面时序收口）· `p11_synfix_20261105/`（HLS 槽泄漏：设计 v1→v2 收窄 + F2 实施 + 0x3C 板级 + .2 口停顿根因锁定〔0x3D 诊断〕+ 排水修复 0x3E/0x3F + 0x3F 板级 + R3 批次 0x49/0x4A + OCC A/B 0x4B + TX 环别名缓解 0x4C〔0x4D-M 测量 / 0x4E+0x4F 钳位两败 ⇒ R1 关闭 / R2′ 发送侧跨度门实现+单测 16/16、0x50–0x55 五构建被 DP 时序阻断留档〕） |
| 四条真实缺陷（F-3 / RFC 序号 / 换流时序 / MDIO）的设计与实施件 | `p9_fix_{f3,rfcseq,upok,mdio}_design_20261014/`（设计链）· `p9_impl_{f3,rfc,upok,e12}_20261015/` · `p9_fix_mdio_impl_20261015/`（实施） |
| 独立审查件（自对抗审查模式，2026-10-15 起） | `p9_review_*/FINDINGS.md`（折叠-4 / 板级三轮 / 0x28 构建 / B4 板级 / MDIO A+ 五份） |

## 使用建议

1. 五分钟了解现状 → [progress.md](progress.md) §1 + [metrics.md](metrics.md) §1/§5。
2. 查某个模块的底细 → [modules.md](modules.md) 对应章，按出处回原始件。
3. 看不懂的词 → [glossary.md](glossary.md)。
4. 要动手或复核原始读数 → 按上表进 `_proj_10g/notes/`（事实源只读）。
