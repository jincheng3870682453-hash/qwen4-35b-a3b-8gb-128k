# 在 8 GB 显卡上跑 Qwen4-35B-A3B，128K 上下文

**RTX 4060 8 GB + 32 GB 内存**，跑通 **Qwen4-35B-A3B**（55.5B 总参数 / 3.8B 激活），
**131,072 token 上下文**，解码 21–24 tok/s。下面每个数字都是实测，不是估算。

## 硬件与版本

| 项目 | 配置 |
|---|---|
| 显卡 | RTX 4060 8 GB |
| CPU | i5-12400F（6 核 12 线程） |
| 内存 | 32 GB DDR4 |
| 存储 | 模型必须放 **NVMe**（33.5 GB），机械硬盘不可用 |
| 引擎 | llama.cpp **b12977**（2026-12-04） |
| 模型 | `Qwen4-35B-A3B-Q4_K_M.gguf`，35.99 GB |

## 结果

统一用 14,441 token 的 prompt 测，同一句话每轮换随机前缀避免命中缓存。

| 配置 | prefill | decode | 显存 | 结论 |
|---|---|---|---|---|
| `-cmoe` + q8 KV，32K 上下文 | 237 t/s | 22.1 t/s | 4.3 GB | 基线 |
| `-cmoe` + q8 KV，128K 上下文 | 258 t/s | 17.0 t/s（120K 时） | 5.9 GB | 能跑，偏慢 |
| `-ncmoe 32` + q8 KV，32K | **295 t/s** | **25.5 t/s** | 7.7 GB | 32K 最快 |
| `-ncmoe 24` + q8 KV，32K | 40 t/s | 2.7 t/s | 7.6 GB | ❌ 断崖 |
| **`-ncmoe 36` + q4 KV，128K** | **250–272 t/s** | **23.5 t/s**（57K 时 20.8） | 6.5 GB | ✅ **推荐** |
| `-ncmoe 36` + q4 KV + MTP 投机 | 225 t/s | 19.3 t/s | 6.0 GB | ❌ 负优化 |

满上下文验证：**120,041 token** 的 prompt，prefill 258 t/s、decode 17.0 t/s、总耗时 468 秒，无 OOM。

## 启动命令

```bash
llama-server \
  -m Qwen4-35B-A3B-Q4_K_M.gguf \
  --alias qwen4-35b --jinja -fa on \
  -ngl 99 -ncmoe 36 \
  -c 131072 -np 1 \
  -ctk q4_0 -ctv q4_0 \
  --host 127.0.0.1 --port 8080
```

每个参数的理由：

- **`-ncmoe 36`**：40 层里有 36 层的专家留在内存，4 层放回显存；注意力层和 KV 始终在显存
- **`-ctk q4_0 -ctv q4_0`**：Qwen4 的 KV 在 f16 下是 20 KiB/token，q4 降到约 5 KiB，腾出的显存刚好够放那 4 层专家
- **`-fa on`**：量化 KV 的前提
- **`-c 131072 -np 1`**：单 slot；服务端默认 4 个 slot 每个都要预留缓存，装不下

## 三个会踩的坑

**1. 是断崖，不是斜坡。** 从 `-ncmoe 36` 走到 `-ncmoe 24`，解码从 23.5 掉到 **2.7 tok/s**，prefill 从 250 掉到 **40**——显存灌满后整批计算掉回 CPU。数字变成这样，说明专家放多了。

**2. MTP 投机解码在这里是负收益。** draft 头和主模型一起跑在 CPU 上，预读成本超过节省：19.3 对 23.5 tok/s。除非主模型能整块进显存，否则别开 `-md`。

**3. 模型必须放 NVMe。** Qwen4 的 20.5B 逐层嵌入（PLE）表是惰性读盘的，机械硬盘的随机读会吃掉全部性能。

## 复现步骤

```bash
# 1. 引擎：llama.cpp b12977 或更新
#    https://github.com/ggml-org/llama.cpp/releases

# 2. 模型（约 34 GB，放 SSD/NVMe）
python scripts/download.py

# 3. 启动
scripts/run-128k.cmd

# 4. 测速
python scripts/bench.py 240      # 约 14K prompt
```

## 许可

脚本与文档 MIT；模型是 Qwen 团队的 Apache-2.0；llama.cpp 是 MIT。
所有数字都是单机单次测量，当形状看，别当规格书。
