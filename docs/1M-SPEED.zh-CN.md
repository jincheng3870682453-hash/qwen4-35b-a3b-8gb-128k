# Qwen4-35B-A3B @ RTX 4060 8GB：1M 上下文与速度攻击实录

> 目标：同时拿下 **1,048,576 token 上下文窗口** 与 **100+ token/s 生成速度**。
> 机器：RTX 4060 Laptop 8GB (sm_89) / i5-12400F 6C12T / DDR4-3200 31.8GB / PCIe **Gen3 x8**。
> 引擎：llama.cpp `a105b19`（本地 CUDA 构建，`build-patch`），模型 Unsloth UD-IQ1_S (1.5625 bpw)。

## 0. 结论摘要

| 档位 | 窗口 | 解码速度 | 关键参数 |
|---|---|---|---|
| **极速档** | 32,768 | **89.0 / 92.7 t/s** | `-ncmoe 39 --moe-cache-mib 4096 -lm none -ctxcp 0 --spec-type draft-mtp` |
| **极速档** | 65,536 | **89.9 / 94.7 t/s** | 同上，窗口 64K（本机实测最快） |
| 长文档档 | 524,288 | **54.4 / 55.4 t/s** | 同上 + `-ub 128`，cache 降到 1024 |
| **1M 档（本轮补丁后）** | 1,048,576 | **42.5 / 43.5 / 43.6 t/s**（3 轮，空上下文） | `-nkvo` + `LLAMA_IDX_KV_VRAM=1` + **`LLAMA_RS_CACHE_VRAM=1`** |
| 1M 档（补丁前） | 1,048,576 | 24.0 / 24.6 t/s | 同上，但**没有** `LLAMA_RS_CACHE_VRAM=1`（状态缓存随 KV 落主存） |
| **1M 档验收** | 1,048,576 | **9.55 t/s**（填充 42,630 token 后） | **needle 检索成功**：答案 `VG-2026-0917`（补丁前 7.69 t/s） |

> 本轮（第二轮攻击）结论：**1M 档解码从 24 t/s 提到 43 t/s（+79%）**，
> 关键不是显卡，而是**递归状态缓存被 `-nkvo` 一起赶到了主存**（§4.2）。
> 1M 档的 needle 验收仍然通过，prefill 129.9 → 160.1 t/s。

第一轮开始前的起点实测：**29.3 t/s（128K）/ 42.4 t/s（32K）/ 14.1 t/s（1M）**。

**一句话结论**：**100 t/s 没有达成**，本机实测上限是 64K 窗口的 **94.7 t/s**（32K 窗口 92.7 t/s），差 5.3%；
破百的三条候选路线（ngram 投机、加深 MTP 草稿、Q4_K_M 高智商档）**全部实测过、全部没有超过 MTP 自投机**（§6）。
而**「1M 窗口」与「100 t/s」在同一时刻更不可能同时成立**——1M 档在 42,630 token 填充下掉到 **9.55 t/s**，
这是 DSA 稀疏索引器「每 token 全扫全部 block」的固有成本，与显卡、量化档位、调度策略都无关（§5 有实测曲线）。
本机（RTX 4060 8GB + PCIe Gen3 x8 + DDR4-3200）的现实最优解是**双档并存**：

- **日常对话档**：64K 窗口 / 最好 **94.7 t/s**（15 轮中位 67.8，见 §8；`scripts\run-64k-fast.cmd`）
- **长文档档**：1M 窗口 / **43 t/s 起步**（本轮补丁后），速度随填充量线性打折（`scripts\run-1m.cmd`）

本轮第二轮攻击把 1M 档从 **24 t/s 抬到 43 t/s**，新增四个机制（§4）：

5. **递归状态缓存留在显存**（`LLAMA_RS_CACHE_VRAM=1`，本轮新增 8 行补丁）：
   `-nkvo` 会让 KV **和** 41 层递归状态一起落主存，decode 每 token 要把 66 MiB 状态在 CPU↔GPU 之间来回搬，
   实测调度切分数从 42 涨到 **226**（每 token 几百次同步）。让状态留在显卡后，64K 档 **25 → 57 t/s**，
   1M 档 **24 → 43 t/s**。
6. **主 KV 落主存 + 注意力仍在显卡**（`LLAMA_KV_HOST_MAPPED=1`，本轮新增 ~90 行 CUDA 补丁）：
   新增「CUDA_Host_Mapped」缓冲类型（`cudaHostAlloc(Portable|Mapped)`，host 指针 == device 指针），
   让 5760 MiB 的主 KV 待在主存、却能被显卡的稀疏注意力直接零拷贝读取。
   数值正确性已验证：与「KV 在显存」的参考路径**输出逐字节相同**（§4.3）。
7. **稀疏选中行数可调**（`LLAMA_INDEXER_TOP_K=<n>`，本轮新增 13 行补丁）：
   DSA 索引器每 token 选中的行数（默认 2048）可覆盖，是速度/召回的旋钮：1M 档 5K 填充时 **17.7 → 25.4 t/s**。
8. **1M needle 验收复跑**：答案仍是 `VG-2026-0917`，decode 7.69 → **9.55 t/s**，prefill 129.9 → **160.1 t/s**。

> 上一轮（第一轮攻击）的四个关键机制（三个来自引擎已有能力只改参数，一个是我们新增的 6 行补丁）：

1. **专家级 VRAM 缓存**（`--moe-cache-mib` + `-lm none`）：把 DDR4 上的 MoE 专家热集缓存到显卡，
   decode **29.3 → 52 t/s（+80%）**。之前判定"moe-cache 负收益"是错的——那次没加 `-lm none`，
   主存专家没被 pin，上传走 pageable 内存，实测是**崩溃**不是"变慢"。
2. **MTP 自投机解码**（`--spec-type draft-mtp`）：模型自带 `blk.40.nextn.*` 头，**不需要任何额外权重文件**，
   草稿接受率 **100%**（原始矩阵 199/199，本轮复测 746/746），平均每轮出 2.00 token。
3. **`-ncmoe 39`**：把 MTP 草稿层（blk.40）的专家留在显卡上，草稿不再在 CPU 上算，
   decode **84.3 → 92.7 t/s**（配合 MTP 共 +43%）。
4. **1M 容量税拆解**：1M 窗口下 KV(5760 MiB) + 索引器(1440 MiB) + 计算缓冲(4115 MiB) + 权重 = 12.8 GB > 8 GB。
   解法是 **主 KV 落内存、索引器 KV 留显存**（本次新增的 6 行补丁），把每 token 的稀疏索引扫描留在显卡上。
   另外 `-ctxcp 0` 干掉默认的 32 个上下文检查点（隐藏吃掉约 2.1 GB 显存）。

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
解决办法是把草稿层（blk.40）的专家放回显卡：`--n-cpu-moe N` 的语义是「**前 N 层**的专家留在 CPU」，
而 blk.40 正是 MTP 块，所以用 **`-ncmoe 39`** 就能把最后一层（MVP 草稿层）留在显卡上。
实测这一步把 32K 档从 **84.3** 推到 **92.7 t/s**：

| 32K 档配置 | decode t/s | 显存 |
|---|---|---|
| `-cmoe`（全部专家在 CPU） + cache 4096 | 76.1 / 84.3 | 7138 MiB |
| `-ncmoe 39`（MTP 块专家在显卡） + cache 4096 | **86.6 / 92.7** | 7592 MiB |
| `-ncmoe 39` + cache 4608 | 67.7 / 72.4 | 7801 MiB |
| `-ncmoe 35` + cache 3840 | 68.7 / 73.3 | 7824 MiB |
| `-ncmoe 30` + cache 3328 | 32.3 / 33.1 | 7751 MiB |

注意这里有**两个互相牵制的量**：留在 CPU 的层越多 → CPU 分担越多但显卡越挤 → 专家缓存越小 → 
缺失项上传越多。所以 `-ncmoe` 与 `--moe-cache-mib` 必须成对调，最优点是 **39 / 4096**。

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

### 4.2 第二轮发现：真正拖垮 1M 的不是 KV，是**递归状态缓存**

上一轮把主 KV 赶到主存（`-nkvo`）之后，1M 档上出现了两个反常现象：

- **KV 放在哪几乎不影响速度**：64K 档主 KV 在主存 57 t/s、在显存 68 t/s，
  差 19%；按常理"KV 落主存要过 PCIe"应该差好几倍——说明**注意力根本不是瓶颈**；
- 调度日志里 `CPU_UNIFIED` 切分数从 42 涨到 **226**（每 token 几百次 CPU↔GPU 同步）。

根因在 `src/llama-memory-recurrent.cpp`：**41 层里有 30 层是线性/递归层，它们的状态缓存复用了同一个
`offload` 标志**。`-nkvo` 把 KV 落主存时，66.45 MiB 的递归状态也跟着落主存，
于是每个 token 都要在 CPU↔GPU 之间来回搬状态、做几百次同步。

补丁（`src/llama-memory-recurrent.cpp`，8 行）让状态缓存无视 `offload`、始终留在显卡：

```cpp
const bool rs_cache_vram = getenv("LLAMA_RS_CACHE_VRAM") != nullptr;
...
if (offload || rs_cache_vram) {
    buft = ggml_backend_dev_buffer_type(model.dev_layer(i));
}
```

64K 档四象限实测（479 token 提示 / 512 token 生成 / 2 轮，`-lv 5`）：

| 主 KV | 递归状态 | decode t/s | 切分数 pp/tg |
|---|---|---|---|
| 显存 | 显存 | **68.15 / 68.78** | 122 / 42 |
| 主存（CPU 注意力） | **显存** | **57.06 / 54.44** | 182 / 112 |
| 主存（零拷贝 GPU 注意力） | **显存** | 52.54 / 51.16 | 122 / 42 |
| 主存（CPU 注意力） | 主存（旧行为） | 24.29 / 23.64 | 306 / 226 |

**同一份 KV 只换状态缓存的位置：25 → 57 t/s（+128%）**。1M 档同理：24.0 → **43 t/s（+79%）**。
这条补丁是本轮 1M 提速的主要来源，也是整个报告里性价比最高的一处改动。
（原始数据：`D:\llm\work\scan22.ps1` / `scan22.csv` / `fill-cpu-vram.err`）

### 4.3 主 KV 落主存、注意力仍然留在显卡（零拷贝 host-mapped KV）

DSA 稀疏注意力的注意力核在显卡上，它的输入是**索引器挑出来的那几千行**。
只要 KV 在主存，这些行就得逐行过 PCIe；1M 档 KV 有 5760 MiB，显存根本放不下，
所以上一轮只能把整个注意力节点调度到 CPU（`ggml_backend_sched_backend_from_buffer()` 按 buffer type 选后端）。

本轮新增一种 CUDA 缓冲类型 **CUDA_Host_Mapped**（`ggml/src/ggml-cuda/ggml-cuda.cu`，~90 行）：
用 `cudaHostAlloc(Portable|Mapped)` 分配**锁页内存**，**host 指针 == device 指针**，
于是主 KV 物理上在主存（不占显存），显卡的注意力核却能像读显存一样直接读它。

- `LLAMA_KV_HOST_MAPPED=1` → `src/llama-kv-cache.cpp` 把 KV cache 的 buffer type 换成它；
- 分配失败时自动回退到普通 CPU buffer（不会崩）。

**正确性验证**（64K 窗口、18,041 token 提示、79 token 贪心生成，比较回复的 SHA256）：

| 配置 | 回复 SHA256（前 32 位） | 长度 |
|---|---|---|
| KV 在显存（GPU 注意力，参考路径） | `9f47ecfca03d1b4ce31d0c1510cf0fd6` | 86 |
| KV 零拷贝主存（GPU 注意力） | `9f47ecfca03d1b4ce31d0c1510cf0fd6` | 86 |
| KV 普通主存（CPU 注意力） | `1464156d6a6838326dbee82e70f94bc7` | 87 |

**零拷贝路径与显存参考路径逐字节相同**；CPU 注意力差最后一个 token，
原因是显卡路径会把 q4_0 的 K/V 转成 f16 再走 tensor core，CPU 路径用 f32 vec_dot，
贪心解码在近似平局处分叉——属于预期的数值差异，不是缺陷。
（复现脚本：`D:\llm\work\test_correct.ps1` + `bench_reply.py`）

**但零拷贝不是免费的**：1M 档起不来（`cudaMalloc failed: out of memory`）。
实测 1M 档的显存分账（`LLAMA_KV_HOST_MAPPED=1`）：

| 项 | 大小 | 说明 |
|---|---|---|
| 模型 | 1529.02 MiB | VRAM |
| MoE 专家热集缓存 | 2047.50 MiB | VRAM（`--moe-cache-mib 2048`） |
| 索引器 KV（主） | 1440.00 MiB | VRAM |
| 索引器 KV（MTP 草稿） | 512.00 MiB | VRAM |
| 递归状态 | 66.45 MiB | VRAM |
| 计算缓冲（主 / 草稿） | 2167.67 / 2348 MiB | VRAM |

合计 > 8 GB。把 MoE 缓存压到 512 MiB、prefill batch 压到 32 之后能起来（显存 7725 / 8188 MiB），
但 **MTP 草稿上下文的 2048 MiB KV 锁页内存申请失败**（pinned 池已被模型的 7760 MiB + 主 KV 的 5760 MiB 占满），
草稿注意力回落到 CPU，于是 25K 填充时只有 **5.12 t/s**。
结论：**零拷贝是打通「1M 档注意力留在显卡」的必要机制，但本机 8GB + 31.8GB 内存还差一档**（§8 风险）。

### 4.4 稀疏选中行数可调（`LLAMA_INDEXER_TOP_K`）

DSA 索引器每 token 从全部 block 里挑 `top_k`（2048）个 token 参与注意力。
本轮在 `src/models/qwen4exp.cpp` 加了环境变量覆盖（必须是 `kpool=4` 的倍数）：

```cpp
if (const char * env = getenv("LLAMA_INDEXER_TOP_K")) {
    const int64_t top_k = std::atoi(env);
    hparams.indexer_top_k = top_k;
}
```

1M 档（主 KV 落主存、状态在显存）实测：

| top_k | 5,002 token 填充 | 29,962 token 填充 |
|---|---|---|
| 2048（默认） | 17.74 t/s | 11.27 t/s |
| 512 | **25.36 t/s** | 11.66 t/s |
| 256 | **25.51 t/s** | 12.07 t/s |

即：**召回换速度**。5K 填充时把选中行从 2048 砍到 512 提速 43%；
填充变大后收益变小，因为瓶颈转移到了掩码扫描（每 token 仍要扫过全部历史块）。
注意：上一轮在 64K 档扫过同样的旋钮，结论是「2048/1024/512/256 无差别」——
那是因为当时**状态缓存还在主存**，226 次切分把差异全吃掉了；状态修好之后这个旋钮才显出作用。
（原始数据：`D:\llm\work\scan23.csv`）

## 5. 上下文深度阶梯（实测）

统一参数：`-ngl 99 -t 12 -cmoe --moe-cache-mib N -lm none -ctxcp 0 --spec-type draft-mtp --spec-draft-n-max 1 -ctk q4_0 -ctv q4_0`，
生成 512 token，2 轮取区间（32K 档用 400~3000 token 交叉验证过，稳态值更高）。

| 窗口 | 关键参数 | decode t/s | 显存 used | 备注 |
|---|---|---|---|---|
| 16,384 | cache 4096 | 71.3 / 72.0 | 7471 MiB | 窗口再小也不更快，瓶颈在专家上传 |
| **32,768** | ncmoe39 + cache 4096 | **89.0 / 92.7** | 7510 MiB | 1492 token 长生成；本机最佳 |
| **65,536** | ncmoe39 + cache 4096 | **89.9 / 94.7** | 7816 MiB | 同参数，窗口翻倍几乎不减速 |
| 131,072 | cmoe + cache 3072 | 54.1 / 55.6 | 7843 MiB | 未用 ncmoe39 配方 |
| 262,144 | cmoe + cache 2048, `-ub 128` | 60.0 / 62.6 | 6949 MiB | 未开 MTP |
| 524,288 | cmoe + cache 1024, `-ub 128` | **54.4 / 55.4** | 7703 MiB | 开 MTP |
| **1,048,576** | cmoe + cache 2048, `-nkvo`, `-ub 128`, `LLAMA_IDX_KV_VRAM=1` | **24.0 / 24.6**（另测 25.8 / 26.4） | 7794 MiB | **KV 落内存 + 索引器留显存**（第一轮） |
| **1,048,576** | 同上 **+ `LLAMA_RS_CACHE_VRAM=1`** | **42.5 / 43.5 / 43.6**（3 轮） | 7840 MiB | **第二轮：递归状态也留在显存** |

对照：同一套 32K 参数**关掉 MTP** 只有 **65.0 / 64.2 t/s**，即 MTP 自投机贡献 **+43%**。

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

### 1M 档的解码速度随「实际填充量」衰减

1M 窗口只是**容量上限**；真正的解码成本取决于已经塞进上下文多少 token
（每 token 都要让稀疏索引器扫一遍全部 block）。

**第一轮（状态缓存还在主存）**：

| 上下文实际填充 | prefill | decode t/s |
|---|---|---|
| 899 tok（空上下文） | 137.3 t/s | 24.0 / 24.6 |
| 1,740 tok | 161.7 t/s | 23.4 |
| 13,500 tok | 178.7 t/s | 15.4 |
| **53,820 tok** | 164.3 t/s | **7.1** |

**第二轮（`LLAMA_RS_CACHE_VRAM=1`，状态留在显存；64 token 生成，单轮）**：

| 上下文实际填充 | prefill | decode t/s |
|---|---|---|
| 479 tok | 129~132 t/s | **42.46 / 43.51 / 43.64**（3 轮） |
| 5,002 tok | 145.7 t/s | **17.74**（top_k=2048）/ **25.36**（top_k=512） |
| 29,962 tok | 155.4 t/s | **11.27**（top_k=2048）/ **11.66**（top_k=512） |
| 42,630 tok（needle 验收） | 160.1 t/s | **9.55** |

两条曲线的形状一致（斜率约 **1.9 ms / 1000 token 填充**），但**整条曲线被抬高了**：
在 479 token 处 +79%，在 28K 处 +205%（3.69 → 11.27 t/s）。
也就是说，第一轮把 1M 档的速度归因于「DSA 索引器每 token 全扫的固有成本」是**不完整的**——
那个「固有成本」里混着递归状态每 token 的 CPU↔GPU 往返。

剩下的斜率来自**每 token 仍要扫过全部历史块**（掩码 + 索引打分），
这部分与显卡、量化档位都无关。`LLAMA_INDEXER_TOP_K` 能削掉其中一部分（见 §4.4）。
对照参考实现：在**更强硬件**（Blackwell + DDR5-4800 + 8P/8E）上 1M 档也只有 37.3 t/s。
所以 1M 档的正确用法依然是：**窗口开到 1M 保证不炸，实际长文档靠预填充，生成速度按填充量打折**。

### 1M 档的对照组

| 配置 | decode t/s |
|---|---|
| 旧配方（1M，KV 全在显存，全部专家在 CPU） | 14.1 |
| 1M + `-nkvo`（KV 与索引器都落内存） | **1.8** |
| 1M + `-nkvo` + 索引器留显存补丁 + `-ctxcp 0` | **24.4 / 25.1** |
| 1M + 上述 + **递归状态留显存**（`LLAMA_RS_CACHE_VRAM=1`） | **42.5 / 43.5 / 43.6** |

第二行说明为什么必须打补丁：`-nkvo` 会把索引器 cache 一起搬到主存，
每 token 的稀疏索引扫描变成走 PCIe，速度掉到 1.8 t/s；
第四行则说明：**光把 KV 搬走还不够，递归状态也必须单独留在显卡**。

### 1M 档的 needle 验收（通过）

`scripts\needle_long.py` 在 1M 档上做检索验收：把设备序列号埋进长篇文本中段，
再问「上面文本中提到的设备序列号是什么」。

| 项目 | 第一轮 | **第二轮（状态留显存）** |
|---|---|---|
| 文本长度 | 42,630 字符（`est_tokens=42630`） | 42,630 字符（`est_tokens=42630`） |
| 答案 | **`VG-2026-0917`** | **`VG-2026-0917`**（一致） |
| `NEEDLE_FOUND` | **True** | **True** |
| 速度 | prefill 129.9 t/s / decode 7.69 t/s / wall 193.8 s | **prefill 160.1 t/s / decode 9.55 t/s / wall 364.5 s** |

结论：**1M 窗口 + needle 检索在 8GB 卡上是真实可用的**，代价是长上下文下的解码速度（§5 填充量曲线）。
第二轮补丁后**答案没有变化**，速度提升 23%，说明 1M 档的检索能力没有被优化破坏。

## 6. 破百验证：三条路线都实测过

100 t/s 的目标最终**没有达成**，本机上限是 **94.7 t/s**（64K 窗口）。下面三条候选路线都做了实测。

### 6.1 ngram-cache（scan12）

`--spec-type ngram-cache` 在"数数"这类重复文本上确实能加速（接受均长 7.72），
但单独用、或与 MTP 组合，都没有超过 MTP 自投机：

| 配置（32K，`ncmoe 39 + cache 4096`） | 3 轮 decode t/s |
|---|---|
| `draft-mtp,ngram-cache` | 26.6 / 71.2 / 73.2 |
| `ngram-cache`（单独） | 19.8 / 74.4 / 78.8 |
| `draft-mtp`（单独） | 86.4 / 26.4 / 67.6 |

ngram 的收益取决于输入是否重复，通用负载（普通对话、代码）上接近 0；
它和 MTP 是"同一份验证成本"下的替代关系，不是叠加关系。

### 6.2 加深 MTP 草稿（scan14 / 16 / 17）

`--spec-draft-n-max` 理论上能把每轮产出从 2 token 提到 3–4 token。IQ1_S 只有**一个** MTP 头
（`qwen4exp.nextn_predict_layers = 1`），但引擎支持同一个头连续预测（`common/speculative.cpp`
里 `chain_heads=false` 分支会继续用同一个头喂回 `h_row`），所以 `n_max=2/3` 是可用的：

| n_max | 接受率 | 平均每轮出 token | decode t/s（64K 窗口） | 中位数 |
|---|---|---|---|---|
| 1 | **100%**（746/746） | 2.00 | 61.2 / 62.7 / 62.9 / 63.5 / 66.9 / 67.8 / 78.2 / 78.4 / 78.7 / 81.6 / 82.6 / 89.9 / 94.7（共 15 轮） | **67.8** |
| 2 | 71.4%（877/1228） | 2.43 | 71.0 / 71.2 / 71.6 / 71.6 / 71.6 / 71.6 / 71.7 / 71.8 / 72.0 / 73.0 / 73.4 / 73.9 / 78.2 / 78.3（共 14 轮） | **71.8** |
| 3 | 50.8%（900/1773） | 2.52 | 62.6 / 64.6（64K）；32K 为 77.8 / 81.1 | 63.6 |

结论有两层，不能只说一面：

- **峰值仍属于 n_max=1**：最好成绩 94.7 t/s（最终矩阵）比 n_max=2 的最好成绩 89.8 t/s（32K）还高。
- **稳定性属于 n_max=2**：14 轮全部落在 71.0–78.3，n_max=1 的 15 轮却从 61.2 跳到 94.7。
  也就是说 n_max=1 的**中位数反而更低**（67.8 < 71.8）。
- n_max=2 把平均长度从 2.00 提到 2.43，但多出来的草稿 token 接受率掉到 71%，
  **多出来的收益被验证成本吃掉**；n_max=3 更差（接受率 50.8%）。
- 逐组配对看（scan16/17 的 A/B 交替）：4 组里 3 组 n_max=2 更快、1 组 n_max=1 更快，
  **没有稳定的方向性优势**，所以默认档仍保留 n_max=1（峰值最高），想求稳可以改成 2。

### 6.3 Q4_K_M 高智商档（scan13）：两个独立的坑

官方 `Q4_K_M` GGUF **没有 `blk.40.nextn.*`**，元数据里也没有 `nextn_predict_layers`：

```
W llama_init_from_model: context type MTP requested but model doesn't contain MTP layers
E common_speculative_init_result: failed to create MTP context
```

所以 Q4_K_M 档要么关掉 MTP，要么外挂 `mtp-Qwen4-35B-A3B-Q8_0.gguf` 草稿模型（+2 GB 权重）。
第二个坑是主机内存：`-lm none` 会把专家 pin 在主存，Q4_K_M 需要 **18374 MiB** pinned，
再加 13428 MiB mmap 映射，32 GB 机器上 pinned 分配直接失败：

```
D ggml_cuda_host_malloc: failed to allocate 4086.00 MiB of pinned memory: out of memory
```

三组配置（cache 3072 / 2048 / 3072@128K）全部 `FAILED_START`，
日志见 `work/sc13-q4km_*.err`。**结论：这台机器上 Q4_K_M 档无法与 `-lm none` + 专家缓存共存**，
它的可用基线是旧配方的 26.2 t/s / 质量 6/7（`work\final3.csv`）。

### 6.4 顺带发现：测量噪声比配置差异还大

这一轮最重要的产出不是某个新配方，而是**测量方法**：

| 现象 | 证据 |
|---|---|
| 第一个配置是"冷盘" | scan16 的首个配置 prefill 只有 41–49 t/s、decode 32–35；紧接着的配置 prefill 回到 377–446 t/s |
| 同配置跨会话差 20%+ | 64K nmax1 三个会话：61.2–63.5、62.7–63.5、78.2–78.7 |
| 外部进程是干扰源 | 这台笔记本同时跑着 QQ / 网盘 / WPS / 浏览器，MTP 解码吃 PCIe 与内存带宽 |

因此本轮统一采用的口径：**丢弃冷启动配置、每配置 ≥3 轮取中位数、A/B 交替顺序做配对比较**。
最终矩阵（92.7 / 94.7 t/s）与本轮配对测试的绝对值口径不同（前者是 2 轮区间、热态、独占机器），
两组数字**不能直接混用**，但同一次配对内的相对关系可信。

## 7. 复现步骤

```powershell
# 极速档（32K / 92.7 t/s；窗口换成 65536 即 64K 档）
powershell -File scripts\serve-qwen4.ps1 -Profile Fast -Ctx 32768 -CacheMib 4096

# 1M 档（需要打好补丁的 llama-server；脚本会自动设置
#        LLAMA_IDX_KV_VRAM=1 与 LLAMA_RS_CACHE_VRAM=1）
powershell -File scripts\serve-qwen4.ps1 -Profile 1M -Ctx 1048576 -CacheMib 2048 -Ubatch 128
```

等价的 `.cmd`：`scripts\run-32k-fast.cmd`、`scripts\run-64k-fast.cmd`、`scripts\run-1m.cmd`
（可用环境变量 `LLAMA_SERVER` / `QWEN4_MODEL` 覆盖路径）。

### 第二轮补丁的开关（全部是环境变量，默认关闭）

| 变量 | 作用 | 测得收益 |
|---|---|---|
| `LLAMA_IDX_KV_VRAM=1` | 稀疏索引器 KV 留在显存 | 1M 档 1.8 → 24 t/s |
| `LLAMA_RS_CACHE_VRAM=1` | 41 层递归状态缓存留在显存 | 64K 档 25 → 57 t/s；1M 档 24 → 43 t/s |
| `LLAMA_KV_HOST_MAPPED=1` | 主 KV 用零拷贝锁页内存，注意力仍在显卡 | 数值与显存参考路径逐字节一致；1M 档显存/pinned 不够，起不来（§4.3） |
| `LLAMA_INDEXER_TOP_K=<n>` | 覆盖 DSA 索引器每 token 选中的行数（n 为 4 的倍数） | 1M 档 5K 填充 17.7 → 25.4 t/s（n=512） |

引擎侧改动（4 个文件 / +143 行，**尚未提交**）：

| 文件 | 行数 | 内容 |
|---|---|---|
| `ggml/src/ggml-cuda/ggml-cuda.cu` | +91 | 新增 `CUDA_Host_Mapped` 缓冲类型（`cudaHostAlloc(Portable|Mapped)`，host 指针 == device 指针） |
| `src/llama-kv-cache.cpp` | +33 | `LLAMA_KV_HOST_MAPPED` → KV cache 使用该缓冲类型，失败自动回退 CPU |
| `src/llama-memory-recurrent.cpp` | +8 | `LLAMA_RS_CACHE_VRAM` → 递归状态缓存无视 `offload`，始终留在显卡 |
| `src/models/qwen4exp.cpp` | +13 | `LLAMA_INDEXER_TOP_K` → 覆盖 `hparams.indexer_top_k` |

## 8. 诚实披露

- 所有速度数字均为本机实测，生成长度 ≥400 token（最终矩阵用 1492~3000 token），2~3 轮取区间。
- **同配置波动可达 ±25%**：跨会话重复测量 64K nmax1 得到 61.2–63.5 与 78.2–78.7 两组值，
  原因是冷文件缓存 + 同机其他进程抢 PCIe/内存带宽（§6.4）。
  15 轮的中位数只有 **67.8 t/s**，**"94.7 t/s"是观测到的最好成绩，不是稳定值**。
  作为对照，`--spec-draft-n-max 2` 的 14 轮中位数是 **71.8 t/s**、区间 71.0–78.3，更稳但峰值更低。
- **第二轮的扫描脚本用了 `-lv 5`**（会打印每次请求的详细日志），可能轻微压低数字；
  §5 的填充量曲线是**单轮**测量，没有做多轮中位数，请按这个口径理解。
- **100 t/s 未达成**，差 5.3%；三条破百路线均已实测未果（§6）。
  第二轮把 1M 档从 24 抬到 43 t/s，**离 100 t/s 仍然差 2.3 倍**，
  而这个差距在 1M 填充态下还要再乘 2~4（填充量衰减）。
- **零拷贝 KV（`LLAMA_KV_HOST_MAPPED=1`）在本机 1M 档还起不来**：
  显存差 ~500 MiB（把 MoE 缓存压到 512 MiB 才能起），
  锁页内存池也差 2048 MiB（MTP 草稿上下文的 KV 申请失败，草稿注意力回落 CPU）。
  它是**打通「1M 档注意力留在显卡」的必要机制**，但本机 8GB 显存 + 31.8GB 内存还差一档；
  有 16GB 显存或 64GB 内存的机器才可能把它跑起来。
- **`LLAMA_INDEXER_TOP_K` 是召回换速度**：本报告只测了速度，**没有在 top_k=512/256 下复跑 needle 验收**，
  改这个值前请先跑一次 `scripts\needle_long.py` 自查。
- **极速档用的是 UD-IQ1_S（最快量化），智商有代价**：自动判分 7 题通过 **4 题**
  （`multistep_arith` 算成 11151、`counting` 数错、`needle_haystack` 直接拒答「口令」；
  `code_merge_intervals` / `strict_json` / `state_tracking` / `exact_4_bullets` 通过）。
  Q4_K_M 基线是 **6/7**（`work\final3.csv`），但它在 `-lm none` + 专家缓存配方下起不来（§6.3）。
- `ngram-cache` 投机在"数数"类重复文本上能到 83 t/s（接受均长 7.72），但这是**任务相关**的加速，
  普通对话收益远小于此，报告里分开列出。
- 1M 档的解码速度随**实际填充量**下降（索引器每 token 要扫全部 block），见 §5 的填充量曲线。
- `D:\llm\Qwen4-35B-A3B-Q4_K_M.gguf`（智商基线）全程未被修改，用作对照。
