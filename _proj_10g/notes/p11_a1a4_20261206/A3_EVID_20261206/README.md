# A3 板级证据归档（2026-12-06）

原始件落在对端 `/tmp/a3ev/` 与本目录；pcap 本体留在对端（体积），sha256 见
`pcap_sha256.txt`。

| 文件 | 内容 |
|---|---|
| `basin_A3PC2_sink1.txt` | 串行 6 连、maxbytes=50,000,000：SINK_SUM bad_conns=5 |
| `basin_A3MB_sink1.txt` | maxbytes=50,001,000：bad_conns=5（陈旧块不变 ⇒ 1000 B 位移判别力不足） |
| `basin_A3MB49_sink1.txt` | maxbytes=49,000,000：bad_conns=5（陈旧块**移动**且 1460 对齐 ⇒ 旧相位续帧） |
| `pcap_sha256.txt` | 三份 pcap 的 sha256（`a3pc2_copy.pcap` / `a3mb_copy.pcap` / `a3mb49_copy.pcap`） |

判读：
- `a3sess.py`（会话切分，板侧 SYN-ACK 为界）与 `a3verdict.py`（预注册判据）
  全文在上一级目录；三跑输出：
  - A3PC2: C1_BAD=5, C2=13, bad_conns=5 ⇒ **FAIL**
  - A3MB : C1_BAD=5, C2=14, bad_conns=5 ⇒ **FAIL**
  - A3MB49: C1_BAD=5, C2=0（硬编码块不匹配属预期，C1 仍抓）, bad_conns=5 ⇒ **FAIL**
- pattern 偏移复算（GF(2) 矩阵幂）：陈旧块 = 50,000,620/50,002,080/50,003,540（50 MB 跑）
  与 49,001,980/49,003,440（49 MB 跑），全部 ≡0 (mod 1460) ⇒ **app 旧相位续帧**。
- 判定口径：C1（每连 seq=ISS+1 首段首字节必须 = 7f0b02e5）是主判据；C2 的硬编码
  陈旧块列表只作辅助（审查已登记其脆弱性）。

⚠️ 快照环原始日志（`/tmp/basin_A3R2_snap.log` 等）仍在板侧；§2c 的 W52/W73 读数
来自本轮 arm_basin 输出的 `SNAP_BEGIN/SNAP_END` 段（已摘录进 A3_FINDINGS §2c）。
