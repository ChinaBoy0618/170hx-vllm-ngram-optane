# 实测数据与门禁判定

全部为 760（6×CMP 170HX，251.4 GiB RAM）实测。
对比对象：`REGISTER=1` pinned+UVA 基线（改造前） vs 本仓库 SSD 直读。

## 路线演进（实测）

| 路线 | 结果 | 内存 | c1 prose/code/counting |
|---|---|---|---|
| FULL + REGISTER=1 | 生产基线 | 204.2 GiB | 246.3 / 591.5 / 675.1 |
| PIECEWISE + REGISTER=1 | 可用 | 202.2 GiB | 50.5 / 134.0 / 151.5 |
| PIECEWISE + REGISTER=0 | 可用 | 66.7 GiB | 36.4 / 110.4 / 103.7 |
| FULL + REGISTER=0 + 外部预计算（方案 C） | 可用 | 62.8 GiB | 131.0 / 359.8 / 273.6 |
| **SSD 直读（设备端等待，本仓库）** | **转正** | **66.6 GiB** | **242.5 / 577.5 / 676.4** |

归因：FULL→PIECEWISE 慢 5.3×（40 层 attention eager break ≈ 42 个 graph 段）；
REGISTER=1→0 再慢 1.38×（CPU gather + H2D + 同步）。

## 完整 benchmark（5 档 prefill + decode c=1..32）

| 指标 | REGISTER=1 | SSD 直读 | 差异 |
|---|---|---|---|
| counting c1 | 682 | **676.4** | -0.8% |
| code c1 | 598 | 577.5 | -3.4% |
| prose c1 | 254 | 242.5 | -4.5% |
| counting c8 / c16 / c32 | 2596 / 3229 / 4093 | 2477 / 3294 / 4038 | -4.6% / +2.0% / -1.35% |
| prefill 859K | 8110 | **8101.6** | -0.1% |
| **内存** | 204 GiB | **66.6 GiB** | **-137 GiB** |

## Cold prefill（5 档）

| 输入 | tok/s | TTFT |
|---|---|---|
| 53.7K | 4123.6 | 13.0 s |
| 107.3K | 8637.5 | 12.4 s |
| 214.7K | 8492.7 | 25.3 s |
| 429.6K | 8522.6 | 50.4 s |
| 859.3K | 8101.6 | 106.1 s |

## Decode 全档（prose / code / counting）

| c | prose | code | counting |
|---|---|---|---|
| 1 | 242.5 | 577.5 | 676.4 |
| 2 | 406.2 | 1016.7 | 1168.8 |
| 4 | 632.0 | 1393.4 | 1711.9 |
| 8 | 909.8 | 1926.8 | 2477.4 |
| 16 | 1157.3 | 2673.2 | 3293.6 |
| 32 | 1806.4 | 3267.0 | 4037.7 |

## 接受率（DFlash2）

| 配置 | accept |
|---|---|
| REGISTER=1 | 5.88 / 5.46 / 1.92 |
| SSD 直读 | 5.88 / 5.38 / 1.96 |

## 门禁判定（decode `output_tok_s` 回退）

| 回退 | 判定 | 动作 |
|---|---|---|
| ≤ 10% | **GO** | 上生产，落档 |
| 10% ~ 30% | CONDITIONAL | 加 `VLLM_DSV41_ENGRAM_CPU_PREFETCH=1` + `VLLM_DSV41_ENGRAM_CPU_COMPACT_H2D=1` 重测 |
| > 30% | NO-GO | 回滚 REGISTER=1 |

**本仓库实测落在 -0.8% ~ -4.5%，判定 GO。**

- Gate 3 全绿（json_schema、token 精确 512、tool_calls、40/40、复现 20/20）
- 30 分钟 soak：145 轮全部 200，health 全程 200，日志零 `IndexError`/`EngineDeadError`/`grammar rejected`，Xid=0
- FULL 图 30/30 捕获成功

## 内存构成（cgroup memory.stat，soak 后实测）

```
anon                  11.1 GiB   ← 真实匿名内存（模型/激活/KV 元数据）
file                 227.2 GiB   ← 傲腾 ngram 的 page cache（可回收）
  active_file        199.7 GiB
  inactive_file       24.1 GiB
unevictable           96 KB      ← 几乎没有 mlock（对比 REGISTER=1 的 188.8 GiB VmLck）
```

即：**表真正落在 page cache，没有任何 mlock 钉死**；`docker stats` 显示的 ~200 GiB 是
anon + active_file 的合计，宿主 `MemAvailable` 仍有 **213 GiB**。
