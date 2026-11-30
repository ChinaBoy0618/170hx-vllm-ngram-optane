# 编译 Engram 直读后端 libdsv41_cuda.so（O_DIRECT + Linux AIO 版）
#
# 环境：在 vllm-sm80 镜像（-devel，含 CUDA runtime 头与 g++）内运行。
# 依赖：只需 CUDA runtime（libcudart），无第三方库；Triton 负责 dequant，在 Python 侧。
#
# 产物：libdsv41_cuda.so（约 37 KB），导出 8 个符号：
#   dsv41_engram_ssd_version / create / error / task / enqueue / stats / clear_cache / destroy
#
# 用法：
#   bash build.sh [输出目录]      # 默认输出到当前目录
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"

OUT="${1:-$PWD}"
SRC="$(cd "$(dirname "$0")" && pwd)"

CUDA_INC="${CUDA_HOME:-/usr/local/cuda}/include"
CUDA_LIB="${CUDA_HOME:-/usr/local/cuda}/lib64"

g++ -O2 -shared -fPIC -std=c++17 \
    "${SRC}/engram_ssd.cpp" \
    -I"${CUDA_INC}" \
    -L"${CUDA_LIB}" -lcudart \
    -o "${OUT}/libdsv41_cuda.so"

echo "built: ${OUT}/libdsv41_cuda.so"
nm -D "${OUT}/libdsv41_cuda.so" 2>/dev/null | grep dsv41_engram_ssd_ || true
