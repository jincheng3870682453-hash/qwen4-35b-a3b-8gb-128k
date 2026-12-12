# 在 8 GB 显卡上跑 Qwen4-35B-A3B：32K / 128K / 256K / 1M 上下文

**RTX 4060 8 GB + 32 GB 内存**，跑 **Qwen4-35B-A3B**（每层 256 专家、每 token 激活 8 个、3.8B 激活参数）。

## 2026-12-12 更新：「1M 上下文 + 破百速度」攻击战报

第一轮三个新机制把 32K 档解码从 **42.40 推到 89~93 tok/s**，1M 档从 14.10 推到 24 tok/s；
**第二轮又挖出四个机制，把 1M 档从 24 抬到 43 tok/s（+79%）**。
完整实测、机理与补丁见 **[docs/1M-SPEED.zh-CN.md](docs/1M-SPEED.zh-CN.md)**。

**结果：1M 上下文可用（needle 检索通过），但 100 tok/s 没有达成。**
本机实测上限是 64K 窗口的 **94.7 tok/s**（32K 窗口 92.7 tok/s），差 5.3%；
1M 档实测 **42.5 / 43.5 / 43.6 tok/s**（空上下文，3 轮），填充 42,630 token 后 9.55 tok/s。
破百的三条候选路线（ngram 投机、加深 MTP 草稿、Q4_K_M 高智商档）**全部实测过、全部没有超过 MTP 自投机**。

| 新机制 | 参数 | 效果 |
|---|---|---|
| **专家级 VRAM 缓存** | `--moe-cache-mib 4096 -lm none` | 128K 档 decode **29.3 → 52 tok/s（+80%）**；`-lm none` 不能省（主存专家要 pin 住） |
| **MTP 自投机解码** | `--spec-type draft-mtp` | 模型自带 `blk.40.nextn.*` 头，**零额外权重**，草稿接受率 **100%（746/746）**，均长 2.00 |
| **MTP 块留在显卡** | `-ncmoe 39` | 草稿块的专家不落 CPU：**84.3 → 92.7 tok/s** |
| **索引器留在显存** | `LLAMA_IDX_KV_VRAM=1`（第一轮 6 行补丁） | 1M 档主 KV 可落内存，稀疏索引扫描仍在显卡上 |
| **递归状态留在显存** | `LLAMA_RS_CACHE_VRAM=1`（第二轮 8 行补丁） | `-nkvo` 会把 41 层递归状态一起赶进主存，每 token 几百次 CPU↔GPU 同步：**64K 档 25 → 57 tok/s；1M 档 24 → 43 tok/s** |
| **主 KV 零拷贝落主存** | `LLAMA_KV_HOST_MAPPED=1`（第二轮 ~90 行 CUDA 补丁） | 主 KV 留在主存、注意力仍在显卡；输出与「KV 在显存」参考路径**逐字节相同**；本机 1M 档显存/pinned 还差一档，起不来 |
| **稀疏选中行数可调** | `LLAMA_INDEXER_TOP_K=512`（第二轮 13 行补丁） | 召回换速度：1M 档 5K 填充 **17.7 → 25.4 tok/s** |

最快配方（64K 窗口，实测 89.9 / 94.7 tok/s）：

```bash
llama-server \
  -m Qwen4-35B-A3B-UD-IQ1_S-00001-of-00002.gguf \
  --alias qwen4-35b --jinja -fa on \
  -ngl 99 -t 12 -ncmoe 39 -ctxcp 0 \
  --moe-cache-mib 4096 -lm none \
  --spec-type draft-mtp --spec-draft-n-max 1 \
  -c 65536 -np 1 -ctk q4_0 -ctv q4_0 \
  --no-context-shift --host 127.0.0.1 --port 8080
```

现成启动脚本：`scripts/run-64k-fast.cmd`、`scripts/run-32k-fast.cmd`、`scripts/run-1m.cmd`。

---

## 以下为 2026-12-06 版本（1M 上下文首次跑通）

> ⚠️ **以下内容是 2026-12-06 的历史快照，其中「五个坑」有三条后来被实测推翻**——
> MoE 显存缓存**是**正收益（+80%）、MTP 自投机**是**正收益（+43%）、
> KV 放主存也没问题（只要递归状态留在显存，1M 档 24 → 43 tok/s）。
> 最新数字见 [docs/1M-SPEED.zh-CN.md](docs/1M-SPEED.zh-CN.md)。

32K 上下文下 **42.40 tok/s 解码**（那一版配方只有 21–24 tok/s），
而且 **1,048,576 token 的上下文真的能装载、能出字**。

下面每个数字都是单机实测，不是估算。

| | |
|---|---|
| 显卡 | RTX 4060 8 GB（GDDR6，128-bit） |
| CPU | i5-12400F（6 核 12 线程） |
| 内存 | 32 GB DDR4-3200 |
| 存储 | 模型必须放 **NVMe**（推荐量化 19.8 GB）；机械硬盘不可用 |
| 引擎 | llama.cpp **master a105b19** + PR **#33682**（本地编译，CUDA 12.8） |
| 模型 | `Qwen4-35B-A3B-UD-IQ1_S-*.gguf`（Unsloth 动态 IQ1_S，19.8 GB） |
| 上下文 | 32,768 / 131,072 / 262,144 / 1,048,576（模型原生支持 1M） |

## 结果

除标注外统一用 14,441 token 的 prompt，每轮换随机前缀避免命中缓存。

### 解码速度 vs 上下文深度

| 上下文 | 真实 prompt | KV 类型 | prefill | decode | 显存 used/free |
|---|---|---|---|---|---|
| 32,768 | 14,441 tok | q8_0 | 1008.9 t/s | **42.40 t/s** | 7788 / 169 MiB |
| 32,768 | 14,441 tok | q8_0（`-ncmoe 12`） | 1024.9 t/s | **45.68 t/s** | 7903 / 54 MiB |
| 131,072 | 102,041 tok | q8_0 | 801.5 t/s | **33.75 t/s** | 7775 / 182 MiB |
| 131,072 | 102,041 tok | q4_0 | 798.2 t/s | 23.37 t/s | 6827 / 1130 MiB |
| 262,144 | 204,041 tok | q8_0 | 598.8 t/s | **26.36 t/s** | 7876 / 81 MiB |
| 1,048,576 | 101 tok | q4_0 | 20.6 t/s | **14.10 t/s** | 7897 / 60 MiB |
| 1,048,576 | **1,020,037 tok** | q4_0 | 持续 214 t/s | （被外部任务超时切断） | — |

对照：本仓库上一版配方（官方 `Q4_K_M`、原版 b12977、`-ncmoe 36`、q4_0 KV、128K）
实测 **21.08 tok/s 解码 / 225.5 t/s 预填充**。新配方是 **解码 +101%、预填充 +348%**。

### 真正起作用的三个参数

| 参数 | 作用 | 效果 |
|---|---|---|
| **`-t 12`** | 用满 12 个逻辑线程 | **15.36 → 40.60 tok/s（2.6×）** |
| **`-ncmoe 14`** | 前 14 层的专家留在系统内存 | 每层专家占 183 MiB 显存，这是显存预算的分配尺 |
| **`-ctk q8_0 -ctv q8_0`** | 8-bit KV | 深上下文下 q8_0 **比 q4_0 还快**（见下） |

## 启动命令

```bash
llama-server \
  -m Qwen4-35B-A3B-UD-IQ1_S-00001-of-00002.gguf \
  --alias qwen4-35b --jinja -fa on \
  -ngl 99 -ncmoe 14 -t 12 \
  -c 32768 -np 1 \
  -ctk q8_0 -ctv q8_0 \
  --host 127.0.0.1 --port 8080
```

- **`-t 12`** —— 最容易被漏掉、收益最大的一个参数。IQ 系列的反量化是 256 项查表，
  属于**延迟敏感而非带宽敏感**的负载：6 线程只能藏一半延迟，12 线程才藏得住。
  默认值（`n_threads = 6`）会白白损失 **2.6 倍**。
- **`-ncmoe 14`** —— 40 层里 14 层的专家留在内存，26 层留在显存。
  每多放一层专家上显存就多花 183 MiB。`-ncmoe 12` 多换 3 tok/s，但显存余量少 115 MiB；
  `-ncmoe 16` 余量 876 MiB 舒服，但速度掉到 38.35 tok/s。
- **`-ctk q8_0 -ctv q8_0`** —— 反直觉：**深上下文下 q8_0 KV 比 q4_0 KV 更快**
  （128K 下 33.75 vs 23.37 tok/s）。因为补丁后的稀疏 MMA 内核原生支持 q8_0，
  而 q4_0 只能退回通用 vec 内核。缓存更小 ≠ 更快。q4_0 只在省显存上有用，
  而 32K 档并不缺那点显存。
- **`-fa on`** —— 量化 KV 的前提。
- **`-c <ctx> -np 1`** —— 单 slot；服务端默认 4 个 slot 每个都要预留缓存。

## 五个会踩的坑

**1. 是断崖，不是斜坡。** 显存预算是精确的：模型权重 + KV 缓存 + 计算缓冲。
超出去哪怕 1 GiB，整批计算就掉回 CPU —— 解码从 42 掉到 **4.73 tok/s**，
预填充从 990 掉到 58 t/s。32K 档至少留 170 MiB，128K 档至少留 180 MiB。

**2. `--moe-cache-mib` 在这台机器上是净负收益。** 0/1/2/3/4 GiB 对应
16.14 / 9.43 / 11.03 / 10.25 / 13.30 tok/s：256 个专家只激活 8 个，命中率低，
每次未命中还要付 PCIe 上传。关掉它。

**3. MTP 投机解码对这个模型没有帮助。** 瓶颈是 CPU 侧专家反量化，不是生成的串行度，
所以预读只增加开销不减少开销（带 MTP 头 25.80 / 23.17 tok/s，不带 29.88）。
而且 MTP 头还要吃掉 1.88 GiB 显存。

**4. KV 放主机内存（`-nkvo`）是 5.6 倍的断崖。** 102,041 token 的真实长文：
KV 在显存 33.75 tok/s，KV 在内存 **4.19 tok/s**。QSA 索引器每个 token 都要给所有历史位置打分，
缓存必须在显存里。这同时意味着 1M 档不能随便用 `-nkvo`。

**5. 模型必须放 NVMe。** `D:\llm\models\UD-IQ1_S` 是 19.8 GB 两个分片；
第 2 个分片里那个 10.73 GiB 的 `per_layer_token_embd` 张量，llama.cpp **并不会**把它读进内存或显存
（用账目反推确认：`-ncmoe 40` 时进程 RSS 恰好等于 CPU 侧专家 + 主机内存 KV）。
它仍然在磁盘上，所以模型还是放 NVMe。

## 文件

```
scripts/run-32k-fast.cmd     32K 档，42.40 tok/s
scripts/run-128k.cmd         128K 档，102K 深度实测 33.75 tok/s
scripts/run-1m.cmd           1M 上下文档
scripts/download.py          可断点续传的多线程下载器（ModelScope / HF 镜像）
scripts/bench.py             上面所有数字用的压测脚本
scripts/bench_ctx.py         长文压测（真实 100K / 200K token 提示词）
scripts/quality.py           6 项质量评测（中文/数学/工具调用/代码/JSON/摘要）
scripts/gpubudget.py         GGUF 字节预算分析器：每 token 激活字节、每层 MoE 体积
scripts/build-patched-engine.md   免提权自编译补丁引擎的完整步骤
docs/OPTIMIZATION-REPORT.zh-CN.md  完整报告（含全部负面结论）
```

### 为什么用 UD-IQ1_S 而不是官方 Q4_K_M

解码速度取决于**每 token 必须读多少激活权重字节**，而不是引擎怎么调。
`scripts/gpubudget.py` 直接读 GGUF 头算出来：

| 量化 | 文件大小 | 每层 MoE | 每 token 激活字节 | CPU 侧速率 |
|---|---|---|---|---|
| **UD-IQ1_S** | 19.8 GB | 182.6 MiB | **1486 MiB** | 4.4 GB/s（IQ） |
| UD-IQ3_XXS | 26.8 GB | 340.3 MiB | 2216 MiB | 4.3 GB/s（IQ） |
| 官方 Q4_K_M | 33.5 GB | 465.0 MiB | 2214 MiB | 13.6 GB/s（K-quant） |

IQ1_S 的激活体积最小，所以能塞最多的专家层进显存。它的 CPU 侧单字节比 K-quant 慢，
但 `-t 12` 把大部分延迟藏掉了。质量方面：6 项评测（中文算术、小数比较、工具调用、
代码、只输出 JSON、长文摘要）与官方 Q4_K_M **逐项一致**，代码项还略好。

## 复现步骤

```bash
# 1. 引擎：按 scripts/build-patched-engine.md 自编译补丁版
#    不需要长上下文的话，用 >= b13002 的官方 release 也行

# 2. 模型（约 20 GB，放 SSD/NVMe）
python scripts/download.py iq1s

# 3. 启动
scripts\run-32k-fast.cmd

# 4. 测速
python scripts/bench.py 240          # 约 14K prompt
python scripts/bench_ctx.py 1700     # 约 102K prompt

# 5. 换成别的量化时先自己算一遍
python scripts/gpubudget.py Qwen4-35B-A3B-UD-IQ1_S-00001-of-00002.gguf
```

## 已知上限

- **80 tok/s 在这张卡上到不了。** 光 MoE 就有 48.3G 参数，即使压到 1.5 bit 也要 9.1 GB，
  任何已发布的量化都塞不进 8 GB 显存，所以必然有一部分层要在 CPU 上反量化，
  那部分算术就是地板。
- **8 GB 上「1M 上下文」和「40 tok/s」不可兼得。** KV（5.6 GiB）+ 注意力权重（1.2 GiB）
  + 计算缓冲（0.8 GiB）已经占满整卡，专家层没地方放。
  完整账目和能补上这个缺口的几条补丁路线，见 docs/OPTIMIZATION-REPORT.zh-CN.md。

## 许可

脚本与文档 MIT；模型是 Qwen 团队的 Apache-2.0；llama.cpp 是 MIT。
所有数字都是单机单次测量，当形状看，别当规格书。
