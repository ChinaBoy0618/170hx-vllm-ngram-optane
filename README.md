# ngram-optane — DeepSeek-V4.1-Flash Engram 表卸载到傲腾盘

把 **DeepSeek-V4.1-Flash** 模型的 **ngram（Engram）embedding 表**从「全量 mlock 常驻 RAM」
改为「**落傲腾盘（Intel Optane）直读 + GPU 行缓存**」，在保住 **TP4 + FULL cudagraph**
的前提下，把显存/内存占用从 **204 GiB 降到约 66 GiB（省 137 GiB）**，decode 性能损失 < 5%。

本仓库是这项改动的**完整、自包含**集合：C++ 直读后端（O_DIRECT + Linux AIO）、
Python 集成层、对上游 vLLM 的两个文件补丁、以及构建/部署/调优脚本与实测数据。

---

## 上游仓库（务必先读）

本改动的所有代码都是**叠加**在两个公开上游之上的，本身不重新分发整个 vLLM 源码：

| 角色 | 仓库 | 说明 |
|---|---|---|
| **vLLM 引擎基座** | [`canoziia/vllm-sm80`](https://github.com/canoziia/vllm-sm80) | 面向 `sm_80`（CMP 170HX / A100）的 vLLM 构建，本仓库集成层的挂载基座。其 label `io.canoziia.upstream` = `vllm-project/vllm.git@9c1d45c21836370104d4eb51d3b46eda20719c47` |
| **直读后端来源** | [`buliaoyin/vllm-backport`](https://github.com/buliaoyin/vllm-backport)（分支 `codex/deepseek-v41-cpu-hybrid`） | 本仓库 `csrc/engram_ssd.cpp` 与 `engram_ssd.py` 的 C++ 直读后端原始实现（O_DIRECT + Linux AIO + CUDA runtime，无第三方依赖） |
| **vLLM 官方** | [`vllm-project/vllm`](https://github.com/vllm-project/vllm) @ `9c1d45c21` | 上面的最终源头 |

> 与原作者方案的差异：原作者的 `enqueue` 用 `cudaLaunchHostFunc`，该 API **不能在 stream capture 中使用**，
> 所以他们只能配 **PIECEWISE** cudagraph。本仓库把 lookup 放在 **graph 之外**（沿用外部预计算时机），
> **保住了 FULL decode graph**——这是性能不塌陷的关键，详见 [`docs/design.md`](docs/design.md)。

---

## 目录结构

```
repo-ngram-optane/
├── README.md                     本文件
├── csrc/
│   ├── engram_ssd.cpp            C++ 直读后端（O_DIRECT + Linux AIO + CUDA runtime）
│   ├── dsv41.cmake               上游 cmake target：编出 libdsv41_cuda.so
│   └── build.sh                  编译脚本
├── src/vllm/                     与上游同路径的「终态」文件（可直接替换上游同名文件）
│   ├── models/deepseek_v41/common/
│   │   ├── engram.py             Engram 主类（含 SSD / 外部预计算分支）
│   │   └── engram_ssd.py          SSD 直读的 Python 封装（EngramSSD 类）
│   └── v1/worker/gpu/
│       └── model_runner.py        在 run_fullgraph 前调用 _precompute_engram()
├── patches/                      对上游的 unified diff（从 REGISTER=1 基线到 SSD 终态）
│   ├── engram.py.diff
│   ├── model_runner.py.diff
│   ├── engram.py.orig-761         改前基线（:761，REGISTER=1）
│   └── model_runner.py.orig-761    改前基线（:761）
├── scripts/
│   └── engram-shm/                傲腾盘 manifest 与 SHM 目录准备脚本
└── docs/
    ├── design.md                 设计：为何放 graph 外、数据流、内存账
    ├── integration.md            与上游集成：文件路径、env 变量、补丁应用
    ├── pitfalls.md               踩坑记录（pinned device、head 切片、capture 等）
    └── benchmark.md              实测数据与门禁判定
```

---

## 快速上手

```bash
# 1) 编译直读后端（容器内，需 CUDA runtime 头，无需第三方库）
bash csrc/build.sh            # 产出 libdsv41_cuda.so（约 37 KB，导出 8 个 dsv41_engram_ssd_* 符号）

# 2) 把文件铺到上游 vllm-sm80 树（路径见 docs/integration.md#文件落位）
#    src/vllm/models/deepseek_v41/common/engram.py      -> <vllm>/vllm/models/deepseek_v41/common/
#    src/vllm/models/deepseek_v41/common/engram_ssd.py  -> 同上
#    src/vllm/v1/worker/gpu/model_runner.py             -> <vllm>/vllm/v1/worker/gpu/
#    csrc 编译出的 libdsv41_cuda.so                      -> <vllm>/vllm/models/deepseek_v41/common/

# 3) 应用 compose ENV（见 docs/integration.md#compose-env）
```

---

## 核心环境变量

| 变量 | 生产值 | 作用 |
|---|---|---|
| `VLLM_DSV41_ENGRAM_STORAGE` | `ssd` | 切到本仓库的 SSD 直读分支（关掉 pinned 全量常驻） |
| `VLLM_DSV41_ENGRAM_EXTERNAL_PREPARE` | `1` | lookup 放 graph 外预计算，FULL 图只读 staged_rows |
| `VLLM_DSV41_ENGRAM_SSD_CACHE_GIB` | `8` | GPU 行缓存大小（GiB） |
| `VLLM_DSV41_ENGRAM_SHM_REGISTER` | `0` | 不再 `cudaHostRegister` |
| `VLLM_DSV41_ENGRAM_SHM_DIR` | `/mnt/engram-shm` | manifest 所在（挂载自傲腾盘） |
| `VLLM_DSV41_ENGRAM_SSD_LIB` | `.../common/libdsv41_cuda.so` | 直读库路径 |

完整清单与说明见 [`docs/integration.md`](docs/integration.md)。

---

## 实测结果（简要）

| 配置 | 内存(DS cgroup) | counting c1 | code c1 | prose c1 | prefill 859K |
|---|---|---|---|---|---|
| 基线 `REGISTER=1`（pinned+UVA） | 204.2 GiB | 682 | 598 | 254 | 8110 |
| **本仓库 SSD 直读（设备端等待）** | **66.6 GiB** | **676.4** | **577.5** | **242.5** | **8101.6** |

- **省 137 GiB**；decode c1 差距 -0.8% ~ -4.5%，prefill 几乎完全一致
- 接受率 5.88 / 5.38 / 1.96（vs 基线 5.88/5.46/1.92）无退化
- Gate 3 全绿（json_schema、token 精确 512、tool_calls、40/40、复现 20/20）

完整数据（含 c1..c32 decode 全档、5 档 prefill、soak）见 [`docs/benchmark.md`](docs/benchmark.md)。
