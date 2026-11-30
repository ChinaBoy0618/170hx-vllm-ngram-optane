# DS-V4.1-Flash Engram 落傲腾 —— compose ENV 片段（Sep 2026 生产态）

把以下片段合并进 DS 容器的 `environment:` 段。这些是「SSD 直读 + 外部预计算」路线的**全部开关**。

```yaml
      # —— Engram SSD 直读（本仓库路线）——
      VLLM_DSV41_ENGRAM_STORAGE: "ssd"
      VLLM_DSV41_ENGRAM_EXTERNAL_PREPARE: "1"
      VLLM_DSV41_ENGRAM_SSD_CACHE_GIB: "8"
      VLLM_DSV41_ENGRAM_SHM_REGISTER: "0"
      VLLM_DSV41_ENGRAM_SHM_DIR: "/mnt/engram-shm"
      VLLM_DSV41_ENGRAM_SSD_LIB: "/usr/local/lib/python3.12/dist-packages/vllm/models/deepseek_v41/common/libdsv41_cuda.so"
```

## 各变量作用

| 变量 | 值 | 作用 |
|---|---|---|
| `VLLM_DSV41_ENGRAM_STORAGE` | `ssd` | 切到 SSD 直读分支（不再 pinned 全量常驻）|
| `VLLM_DSV41_ENGRAM_EXTERNAL_PREPARE` | `1` | lookup 放 graph 外预计算，FULL 图只读 staged_rows |
| `VLLM_DSV41_ENGRAM_SSD_CACHE_GIB` | `8` | GPU 行缓存（GiB），每表的行缓存上限 |
| `VLLM_DSV41_ENGRAM_SHM_REGISTER` | `0` | 不再 `cudaHostRegister`（避免 COW→anon+mlock）|
| `VLLM_DSV41_ENGRAM_SHM_DIR` | `/mnt/engram-shm` | 容器内 manifest 挂载点（ro，来自傲腾盘）|

## 卷挂载（关键：manifest 与权重都在傲腾盘）

```yaml
    volumes:
      # manifest 目录（只读）——数据本来就在傲腾盘，零物化
      - ${ENGRAM_SHM_PATH:-/mnt/nvme-model/engram-shm}:/mnt/engram-shm:ro
      # 模型权重（本来就在傲腾盘 /mnt/nvme-model，其中含 safetensors 字节窗口）
      - /mnt/nvme-model/${DSV41_MODEL_DIR:-DeepSeek-V4.1-Flash-1017}:/models/${DSV41_MODEL_DIR:-DeepSeek-V4.1-Flash-1017}
```

> ⚠️ 不要把整个 188.8 GiB 表物化到 RAM：manifest 的 `source: checkpoint-direct` 直接指向
> safetensors 字节偏移，SSD 直读从文件本身读行，无需物化（详见 `docs/design.md`）。

## 磁盘身份（760 实测）

| 设备 | 型号 | 挂载 | 容量/可用 |
|---|---|---|---|
| nvme1n1 | **SSDPE21K750GAL (Intel Optane)** | `/mnt/nvme-model` | 687 G / 101 G (85%) |
| sda | ASM2464 | `/mnt/nvme1` | 938 G / 372 G |

DS 权重 476 GiB 已在傲腾盘：`/mnt/nvme-model/DeepSeek-V4.1-Flash-1017`（48 个 safetensors）。
