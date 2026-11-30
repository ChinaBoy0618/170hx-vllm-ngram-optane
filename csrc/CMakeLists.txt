# Engram 直读后端 CMake target（与上游 buliaoyin/vllm-backport 的
# cmake/external_projects/dsv41.cmake 同形态，移植到 vllm-sm80 树内使用）。
#
# 用法（在 vllm-sm80 源码树中）：
#   1) 把本仓库的 csrc/engram_ssd.cpp 放到 <vllm>/csrc/cpu/dsv41/engram_ssd.cpp
#   2) 把本文件放到 <vllm>/cmake/external_projects/dsv41.cmake
#   3) 在顶层 CMakeLists.txt 里 include 本文件
#
# 若不想改 CMake，直接用 csrc/build.sh 等价 g++ 编译即可（产出相同的 .so）。

include(FetchContent)

# 仅依赖 CUDA runtime（libcudart），无第三方库。
# Triton 侧负责 dequant（engram_ssd.py::_unpack_rows），不进本库。
set(DSV41_ENGRAM_SSD_SRC ${CMAKE_CURRENT_SOURCE_DIR}/csrc/cpu/dsv41/engram_ssd.cpp)

add_library(dsv41_cuda SHARED ${DSV41_ENGRAM_SSD_SRC})
target_include_directories(dsv41_cuda PRIVATE ${CUDAToolkit_INCLUDE_DIRS})
target_link_libraries(dsv41_cuda PRIVATE ${CUDA_LIBRARIES})
set_target_properties(dsv41_cuda PROPERTIES
    CUDA_STANDARD 17
    PRIVATE_CXX_STANDARD 17)
