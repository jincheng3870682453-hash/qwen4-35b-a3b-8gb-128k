# Building the patched engine (Windows, no admin)

The q8_0 sparse-decode kernel used by the long-context profiles comes from upstream
PR **#33682** (`cuda : sparse decode for a q8_0 K/V cache`). Three of its four commits
(the sel_rows plumbing) are already on master; only two CUDA files remain:

`ggml/src/ggml-cuda/fattn-common.cuh
ggml/src/ggml-cuda/fattn.cu      (+32 / -27)`

## 0. Prerequisites that are usually already there

`winget` reporting "VS Build Tools is installed" is misleading. Check first:

| tool | where it usually lives |
|---|---|
| cl.exe | `C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools\VC\Tools\MSVC\14.44.35207\bin\Hostx64\x64\cl.exe` |
| vcvarsall.bat | `...\VC\Auxiliary\Build\vcvarsall.bat` |
| cmake | `...\Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe` |
| ninja | `...\Common7\IDE\CommonExtensions\Microsoft\CMake\Ninja\ninja.exe` |
| **nvcc** | **missing - see below** |

If MSVC, the Windows SDK, cmake and ninja are present, you only need nvcc.
No admin rights and no system PATH changes are required.

## 1. nvcc without admin (NVIDIA redistributables)

`https://developer.download.nvidia.com/compute/cuda/redist/`

| component | version | what you need from it |
|---|---|---|
| cuda_nvcc | 12.8.93 | `bin/nvcc.exe`, `nvvm/bin/cicc.exe` |
| cuda_cudart | 12.8.90 | `include/cuda_runtime.h`, `lib/x64/cudart.lib` |
| cuda_cccl | 12.8.90 | thrust / cub headers |
| libcublas | 12.8.4.1 | `cublas64_12.dll`, `cublasLt64_12.dll` |
| **cuda_nvml_dev** | 12.8.90 | **`include/nvml.h` - ggml-cuda.cu includes it unconditionally** |

Each archive contains a single `<name>-archive/` folder; strip that level when merging
into one CUDA root (`D:\llm\work\cudatk` in this recipe).

Missing cuda_nvml_dev shows up as:

`fatal error C1083: cannot open include file: 'nvml.h'`

## 2. Source and patch

`git clone https://github.com/ggml-org/llama.cpp.git
cd llama.cpp
curl -L -o pr33682.patch https://github.com/ggml-org/llama.cpp/pull/33682.patch
git apply pr33682.patch
git diff --stat      # must show exactly 2 files, +32/-27`

## 3. Build

`call "C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvarsall.bat" x64
set CUDA_PATH=D:\llm\work\cudatk
set PATH=%CUDA_PATH%\bin;%CUDA_PATH%\nvvm\bin;<cmake>\bin;<ninja>;%PATH%
cmake -B build-patch -G Ninja -DGGML_CUDA=ON -DCMAKE_CUDA_ARCHITECTURES=89 ^
      -DCMAKE_BUILD_TYPE=Release ^
      -DCMAKE_CUDA_COMPILER=D:\llm\work\cudatk\bin\nvcc.exe ^
      -DCUDAToolkit_ROOT=D:\llm\work\cudatk -DLLAMA_BUILD_SERVER=ON
cmake --build build-patch --config Release -j 12

Copy `cudart64_12.dll`, `cublas64_12.dll`, `cublasLt64_12.dll` from
`D:\llm\work\cudatk\bin` into `build-patch\bin`.

Expect ~20 min of CUDA template compilation; `BUILD_EXIT=0` is the pass condition.

## 4. What the patch buys you

Same model, same config, 128K context, q8_0 KV, 102,041-token prompt:

| engine | prefill | decode |
|---|---|---|
| stock b13002 | 800.8 t/s | 25.16 t/s |
| patched (master + #33682) | 801.5 t/s | **33.75 t/s** (+34.1%) |

At 32K the patch is neutral (40.78 vs 43.03 t/s, within noise). Its value only shows up
with **depth + quantized KV**, which is exactly the 1M scenario.
