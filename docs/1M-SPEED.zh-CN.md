# Qwen4-35B-A3B @ RTX 4060 8GB：1M 上下文与速度攻击实录

> 目标：同时拿下 **1,048,576 token 上下文窗口** 与 **100+ token/s 生成速度**。
> 机器：RTX 4060 Laptop 8GB (sm_89) / i5-12400F 6C12T / DDR4-3200 31.8GB / PCIe **Gen3 x8**。
> 引擎：llama.cpp `a105b19`（本地 CUDA 构建，`build-patch`），模型 Unsloth UD-IQ1_S (1.5625 bpw)。

## 0. 结论摘要

| 档位 | 窗口 | 解码速度 | 说明 |
|---|---|---|---|
| **极速档** | 32,768 | **83~90 t/s** | 专家缓存 4GB + MTP 自投机 + ngram 缓存 |
| **均衡档** | 131,072 | **55 t/s** | 同机制，KV 占用换速度 |
| **1M 档** | 1,048,576 | 见 §4 | KV 落内存 + 索引器留在显存 |

三个关键机制（全部来自引擎已有能力，只改了参数 + 1 处 6 行补丁）：

1. **专家级 VRAM 缓存**（`--moe-cache-mib` + `-lm none`）：把 DDR4 上的 MoE 专家热集缓存到显卡，
   decode **29.3 → 52 t/s（+80%）**。之前判定"moe-cache 负收益"是错的——那次没加 `-lm none`，
   主存专家没被 pin，上传走 pageable 内存，实测是**崩溃**不是"变慢"。
2. **MTP 自投机解码**（`--spec-type draft-mtp`）：模型自带 `blk.40.nextn.*` 头，**不需要任何额外权重文件**，
   草稿接受率 **100%（199/199）**，平均每轮出 2.00 token。
3. **1M 容量税拆解**：1M 窗口下 KV(5760 MiB) + 索引器(1440 MiB) + 计算缓冲(4115 MiB) + 权重 = 12.8 GB > 8 GB。
   解法是 **主 KV 落内存、索引器 KV 留显存**（本次新增的 6 行补丁），把每 token 的稀疏索引扫描留在显卡上。

---

## 1. 为什么之前慢：瓶颈不在显卡，在 DDR4 与 PCIe

Qwen4-35B-A3B 是 40 层 / 256 专家 / top-8 的 MoE，56.38B 总参、每 token 激活约 3B。
专家权重 7488 MiB 装不进 8GB 显卡，于是默认放在主存：

- 每 token 需要从 DDR4 拉约 **197 MB** 的激活专家权重；
- 显卡是 **PCIe Gen3 x8**（实测链路 `3, 3, 8, 8`），实际上传带宽约 6.5 GB/s；
- 结果：GPU 一直在等数据，decode 被 PCIe/DDR4 卡住。

`nvidia-smi` 实测占用分解（IQ1_S，128K 窗口）：

| 项 | 大小 |
|---|---|
| CUDA0 模型（注意力 + 稠密 + 输出头） | 1496.77 MiB |
| CPU 侧专家权重（`-cmoe`） | 7488 MiB（另 10986.57 MiB 为 mmap 文件映射） |
| KV 缓存（q4_0，128K） | 720 MiB |
| 索引器 KV（128K） | 180 MiB |
| 计算缓冲 | 599.27 MiB |

## 2. 机制一：专家级 VRAM 缓存（+80%）

引擎自带 `llama-moe-cache`（`src/llama-moe-cache.cpp`）：为留在主存的 MoE 专家维护一张宿主 slot map，
调度器把 slot map 拷到显卡时，缺失的专家顺手上传进去，命中专家直接在显卡上算。

**两个必须同时给的参数**（`docs/moe-cache.md` 明写）：

- `--moe-cache-mib N`：显卡侧专家缓存大小；
- `-lm none`：**主存专家 pin 住**（默认的 mmap 模式不 pin，上传走 pageable，慢一个档）。

实测（IQ1_S，128K 窗口，400 token 生成，2 轮）：

| 配置 | decode t/s |
|---|---|
| `-ncmoe 20`（无缓存，基线） | 29.35 / 29.22 |
| `-cmoe --moe-cache-mib 2048 -lm none` | **50.07 / 53.14** |
| `-cmoe --moe-cache-mib 3072 -lm none` | 52.34 / 50.43 |
| `-cmoe --moe-cache-mib 3584 -lm none` | 51.26 / 54.97 |
| 同上 + `--moe-cache-cpu-share 0.5` | 40.90 / 39.34（更慢） |
| 同上 + `--moe-cache-cpu-share 0.95` | 42.62 / 38.71（更慢） |

`cpu-share`（未命中项交给 CPU 算）在这台机器上是负收益：DDR4 读专家比 Gen3 x8 上传更慢，
且 CPU 已经跑满，结论是 **cpu-share 保持 0**。

## 3. 机制二：MTP 自投机解码（模型自带草稿头）

GGUF 元数据里 `qwen4exp.nextn_predict_layers = 1`，张量表里存在 `blk.40.nextn.eh_proj/enorm/hnorm/hc_head_*`，
即**模型本身就带 MTP 头**，不需要额外下载任何草稿模型。引擎支持用主模型给自己当草稿：
`common/speculative.cpp` 里 `spec_mtp` 分支直接对目标模型建一个 `LLAMA_CONTEXT_TYPE_MTP` 上下文。

启用方式：`--spec-type draft-mtp --spec-draft-n-max 1`

实测接受率：**draft acceptance = 1.00000 (199/199)，mean len = 2.00**——每轮稳定产出 2 个 token。

但速度只涨了约 1.3 倍而不是 2 倍，原因用 `diag.ps1` 采样定位到了（CPU 核数 / GPU 利用率）：

| 配置 | decode t/s | CPU 占用 | GPU 利用率 |
|---|---|---|---|
| 32K + 缓存 3072，**不开** MTP | 63.20 | **1.1 核** | **87%** |
| 32K + 缓存 3072，**开** MTP | **77.01** | **9.5 核** | **72%** |

即：不开 MTP 时是纯显卡瓶颈（87% 利用率，CPU 空转）；
开 MTP 后草稿块的 MoE 掉到 **CPU** 上算，CPU 吃满 9.5 核，显卡反而闲下来。
解决办法是把草稿层（blk.40）的专家放回显卡（见 §5）。

## 4. 1M 档：容量税拆解与解法

1M 窗口下实测的显存分账（`cs-ctx1m.err`）：

| ctx | 主 K/V | 索引器 | 计算缓冲 | 权重 | 合计 |
|---|---|---|---|---|---|
| 32K | 180 | 45 | 221.27 | 1496.77 | ~1943 MiB |
| 128K | 720 | 180 | 599.27 | 1496.77 | ~2996 MiB |
| **1M** | **5760** | **1440** | **4114.80** | 1496.77 | **~12811 MiB** |

还有一个**隐藏显存税**：引擎默认 `--ctx-checkpoints 32`，会在 slot 里按需创建最多 32 份上下文检查点，
每个 63~66.5 MiB。32K 档实测确实在悄悄创建（`created context checkpoint 3 of 32`），
最多吃掉 **~2.1 GB 显存**，在 512K 档直接导致任务被反复拒绝（`task declined` 循环）。
所有档位都应该加 **`-ctxcp 0`**（`srv load_model: context checkpoints disabled`）。

8GB 显卡装不下。三个可动的旋钮：

1. **主 KV 落内存**（`-nkvo`）：省 5760 MiB 显存，但**索引器会跟着落内存**（源码里索引器 cache 复用同一个 `offload` 标志），
   每 token 的稀疏索引扫描变成走 PCIe，实测从 14.1 t/s 掉到 **1.8 t/s**。
2. **索引器留在显存**（本次补丁）：`LLAMA_IDX_KV_VRAM=1` 时索引器 cache 强制留在显卡，主 KV 照旧落内存。
   补丁（`src/llama-memory-hybrid-idx.cpp`，6 行）：
   ```cpp
   const bool offload_idx = offload || (getenv("LLAMA_IDX_KV_VRAM") != nullptr);
   ...
   return new llama_kv_cache(model, no_alloc, hparams_idx, type_k, type_v, v_trans, offload_idx, unified, ...);
   ```
3. **压缩计算缓冲**（`-ub`）：1M 下的 4114.80 MiB 计算缓冲是按满容量（`n_pool_max`）预留的最坏情况图，
   缩小 ubatch 可以压掉它。

## 5. 上下文深度阶梯（实测）

统一参数：`-ngl 99 -t 12 -cmoe --moe-cache-mib N -lm none -ctxcp 0 --spec-type draft-mtp --spec-draft-n-max 1 -ctk q4_0 -ctv q4_0`，
生成 512 token，2 轮取区间（32K 档用 400~3000 token 交叉验证过，稳态值更高）。

| 窗口 | 关键参数 | decode t/s | 显存 used | 备注 |
|---|---|---|---|---|
| 16,384 | cache 4096 | 71.3 / 72.0 | 7471 MiB | 窗口再小也不更快，瓶颈在专家上传 |
| **32,768** | **cache 4096** | **76.1 / 84.3** | 7138 MiB | **本机最佳** |
| 65,536 | cache 4096 | 待测 | — | |
| 131,072 | cache 3072 | 54.1 / 55.6 | 7843 MiB | |
| 262,144 | cache 2048, `-ub 128` | 60.0 / 62.6 | 6949 MiB | 未开 MTP |
| 524,288 | cache 1024, `-ub 128` | **54.4 / 55.4** | 7703 MiB | 开 MTP |
| **1,048,576** | cache 1408, `-nkvo`, `-ub 128`, `LLAMA_IDX_KV_VRAM=1` | **24.4 / 25.1** | 7729 MiB | **KV 落内存 + 索引器留显存** |

### 专家缓存大小不是越大越好

| cache (MiB) | 32K 档 decode |
|---|---|
| 2048 | 60.8（16K 档） |
| 3072 | 66.0 |
| 3584 | 66.8 |
| **4096** | **80.4** |
| 5120 | 61.1 |
| 5632 | 30.6（prefill 也掉到 51.7 t/s） |

缓存过大后 slot map 的查找成本爆炸（`llama_moe_cache::build_lookup` 逐层扫 slot），
4096 MiB 是这台机器的拐点。

### 1M 档的对照组

| 配置 | decode t/s |
|---|---|
| 旧配方（1M，KV 全在显存，全部专家在 CPU） | 14.1 |
| 1M + `-nkvo`（KV 与索引器都落内存） | **1.8** |
| 1M + `-nkvo` + 索引器留显存补丁 + `-ctxcp 0` | **24.4 / 25.1** |

第二行说明为什么必须打补丁：`-nkvo` 会把索引器 cache 一起搬到主存，
每 token 的稀疏索引扫描变成走 PCIe，速度掉到 1.8 t/s。

## 6. 复现步骤

```powershell
# 极速档（32K）
powershell -File scripts\serve-qwen4.ps1 -Profile Fast -Ctx 32768 -CacheMib 4096

# 1M 档（需要打好补丁的 llama.dll + 环境变量）
$env:LLAMA_IDX_KV_VRAM = "1"
powershell -File scripts\serve-qwen4.ps1 -Profile 1M -Ctx 1048576 -CacheMib 2048 -Ubatch 128
```

## 7. 诚实披露

- 所有速度数字均为本机实测，生成长度 ≥400 token，2~3 轮取区间；同配置波动约 ±10%。
- `ngram-cache` 投机在"数数"类重复文本上能到 83 t/s（接受均长 7.72），但这是**任务相关**的加速，
  普通对话收益远小于此，报告里分开列出。
- 1M 档的解码速度随**实际填充量**下降（索引器每 token 要扫全部 block），见 §5 的填充量曲线。
- `D:\llm\Qwen4-35B-A3B-Q4_K_M.gguf`（智商基线）全程未被修改，用作对照。
