# Engram manifest 准备（SSD 直读路线）

本目录解释 SSD 直读路线只需要一个 **manifest.json**（约 5 KB），**不需要物化 188.8 GiB 表**。

## 三种 manifest 用途对照

| 路线 | source 字段 | 需要物化？ | 说明 |
|---|---|---|---|
| **`REGISTER=1`（改造前基线）** | `checkpoint-direct` | 需物化到 tmpfs（`prepare-engram-shm.py`） | 每卡 mmap 一个不相交 shard 文件 + `cudaHostRegister`，全量 188.8 GiB 常驻 RAM |
| **`REGISTER=0`（方案 C，CPU gather）** | `checkpoint-direct` | 需物化到 tmpfs | `PROT_READ` mmap，page cache 可回收 |
| **SSD 直读（本仓库）** | `checkpoint-direct` | **不需要** | `engram_ssd.py` 直接按 manifest 的字节偏移从 safetensors 读行（O_DIRECT + AIO），零物化 |

## SSD 直读路线的最小准备

SSD 直读只从 manifest 读「字节偏移」信息，数据本身就在 safetensors 里，**无需任何物化文件**：

```bash
# 把 manifest.json 放到傲腾盘上（挂进容器的 /mnt/engram-shm:ro）
mkdir -p /mnt/nvme-model/engram-shm
cp /mnt/nvme1/engram-shm/manifest.json /mnt/nvme-model/engram-shm/
# compose: ENGRAM_SHM_PATH=/mnt/nvme-model/engram-shm
#          VLLM_DSV41_ENGRAM_SHM_DIR=/mnt/engram-shm
```

## manifest 结构要点（`manifest.example.json`）

- `source: "checkpoint-direct"` = 零物化，直指 safetensors 字节偏移
- `num_shards: 4` = 与 TP4 的 vocab 边界完全对齐（每 rank 一个 shard）
- 每层每卡 = weight `24 576 144 384 B` (22.89 GiB) + scale `768 004 512 B` (0.715 GiB) = **23.61 GiB**
- **2 层（layer 1 + layer 14）× 4 卡 = 188.8 GiB**
- `weight_byte_offset` / `scale_byte_offset` = 在 safetensors 文件内的精确字节偏移

`engram_ssd.py::EngramSSD.__init__` 只按 `layer_id + vocab_start/vocab_end` 找到单个 shard，
再用 `weight_file + weight_byte_offset` 调 `dsv41_engram_ssd_create` 建立直读流。
**manifest 的 4 个 shard 边界必须与 TP4 的 vocab 边界精确对齐**，否则报
`Engram SSD needs one shard covering vocab [...]`。
