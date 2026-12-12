# Qwen4-35B-A3B on an 8 GB GPU — 32K / 128K / 256K / 1M context

Running **Qwen4-35B-A3B** (256 experts per layer, 8 active per token, 3.8B active params)
on a single **RTX 4060 8 GB** and **32 GB of system RAM**.

## 2026-12-12 — attacking "1M context AND 100+ tok/s"

Three mechanisms pushed the 32K profile from **42.40 to 89–93 tok/s** and made the 1M profile usable;
a second round found four more and took the 1M profile from **24 to 43 tok/s (+79%)**.
Full measurements, mechanism analysis and the patch: **[docs/1M-SPEED.zh-CN.md](docs/1M-SPEED.zh-CN.md)**.

**Outcome: 1M context works (needle retrieval PASS), 100 tok/s was not reached.** The best
measured decode on this box is **94.7 tok/s** at a 64K window (92.7 tok/s at 32K) — 5.3% short.
The 1M profile measures **42.5 / 43.5 / 43.6 tok/s** with an empty context (3 rounds) and
9.55 tok/s once 42,630 tokens are loaded.
Three routes to 100+ were measured and none beat plain MTP self-speculation: `ngram-cache`
speculation, deeper MTP drafts (`--spec-draft-n-max 2/3`) and the Q4_K_M high-quality profile
(which cannot even start with this recipe — see §6 of the report).

| Mechanism | Flags | Effect |
|---|---|---|
| **Expert-level VRAM cache** | `--moe-cache-mib 4096 -lm none` | 128K decode **29.3 → 52 tok/s (+80%)**. `-lm none` is mandatory: it pins the host experts so uploads run at full PCIe speed. |
| **MTP self-speculation** | `--spec-type draft-mtp` | The model ships its own `blk.40.nextn.*` head — **no extra weights**. Draft acceptance **100% (746/746)**, mean length 2.00. |
| **MTP block stays on the GPU** | `-ncmoe 39` | Keeps the draft block's experts in VRAM: **84.3 → 92.7 tok/s**. |
| **Indexer stays in VRAM** | `LLAMA_IDX_KV_VRAM=1` (6-line patch) | At 1M the main KV can live in host RAM while the per-token sparse index scan still runs on the GPU. |
| **Recurrent state stays in VRAM** | `LLAMA_RS_CACHE_VRAM=1` (8-line patch, round 2) | `-nkvo` drags the 41-layer recurrent state into host RAM too, costing hundreds of CPU↔GPU syncs per token: **64K 25 → 57 tok/s, 1M 24 → 43 tok/s**. |
| **Zero-copy host KV** | `LLAMA_KV_HOST_MAPPED=1` (~90-line CUDA patch, round 2) | The main KV stays in host RAM while the attention kernel still runs on the GPU; output is **byte-identical** to the KV-in-VRAM reference path. It does not fit in this box's VRAM/pinned pool at 1M yet. |
| **Tunable sparse row count** | `LLAMA_INDEXER_TOP_K=512` (13-line patch, round 2) | Recall-for-speed dial: at a 5K-token fill **17.7 → 25.4 tok/s**. |

Fastest recipe (64K window, measured 89.9 / 94.7 tok/s):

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

Ready-made launchers: `scripts/run-64k-fast.cmd`, `scripts/run-32k-fast.cmd`, `scripts/run-1m.cmd`.

---

## Below: the 2026-12-06 version (first working 1M context)

> ⚠️ **Everything below is the 2026-12-06 snapshot. Three of its "five things that will bite you"
> were later disproved by measurement** — the MoE VRAM cache *is* a win (+80%),
> MTP self-speculation *is* a win (+43%), and the KV in host RAM is fine once the
> recurrent state cache is kept in VRAM (1M profile: 24 → 43 tok/s).
> See [docs/1M-SPEED.zh-CN.md](docs/1M-SPEED.zh-CN.md) for the current numbers.

**42.40 tok/s decode at 32K** (the previous recipe here managed 21–24 tok/s), and a
**1,048,576-token context that actually loads and generates**.

Everything below was measured on one machine. Numbers, flags and failure modes are real.

| | |
|---|---|
| GPU | NVIDIA RTX 4060 8 GB (GDDR6, 128-bit) |
| CPU | Intel i5-12400F, 6C/12T |
| RAM | 32 GB DDR4-3200 |
| Storage | model on **NVMe** (19.8 GB for the recommended quant); a mechanical drive will not work |
| Engine | llama.cpp **master a105b19** + PR **#33682** (locally compiled, CUDA 12.8) |
| Model | `Qwen4-35B-A3B-UD-IQ1_S-*.gguf` (Unsloth dynamic IQ1_S, 19.8 GB) |
| Context | 32,768 / 131,072 / 262,144 / 1,048,576 (the model is trained for 1M) |

## Results

14,441-token prompt unless noted; every run sends a fresh nonce so the prompt cache cannot help.

### Decode speed vs context depth

| Context | Real prompt | KV type | prefill | decode | VRAM used/free |
|---|---|---|---|---|---|
| 32,768 | 14,441 tok | q8_0 | 1008.9 t/s | **42.40 t/s** | 7788 / 169 MiB |
| 32,768 | 14,441 tok | q8_0 (`-ncmoe 12`) | 1024.9 t/s | **45.68 t/s** | 7903 / 54 MiB |
| 131,072 | 102,041 tok | q8_0 | 801.5 t/s | **33.75 t/s** | 7775 / 182 MiB |
| 131,072 | 102,041 tok | q4_0 | 798.2 t/s | 23.37 t/s | 6827 / 1130 MiB |
| 262,144 | 204,041 tok | q8_0 | 598.8 t/s | **26.36 t/s** | 7876 / 81 MiB |
| 1,048,576 | 101 tok | q4_0 | 20.6 t/s | **14.10 t/s** | 7897 / 60 MiB |
| 1,048,576 | **1,020,037 tok** | q4_0 | 214 t/s sustained | (run cut short by the harness timeout) | — |

Baseline for comparison: this repo's earlier recipe (official `Q4_K_M`, stock b12977,
`-ncmoe 36`, q4_0 KV, 128K) measured **21.08 tok/s decode / 225.5 t/s prefill**.
The new best is **+101% decode, +348% prefill**.

### The three flags that matter

| flag | what it does | effect |
|---|---|---|
| **`-t 12`** | use all 12 logical cores | **15.36 → 40.60 tok/s (2.6x)** |
| **`-ncmoe 14`** | keep the first 14 layers' experts in system RAM | 14 experts/layer × 183 MiB = the VRAM budget |
| **`-ctk q8_0 -ctv q8_0`** | 8-bit KV cache | q8_0 is *faster* than q4_0 at depth (see below) |

## The recipe

````bash
llama-server \
  -m Qwen4-35B-A3B-UD-IQ1_S-00001-of-00002.gguf \
  --alias qwen4-35b --jinja -fa on \
  -ngl 99 -ncmoe 14 -t 12 \
  -c 32768 -np 1 \
  -ctk q8_0 -ctv q8_0 \
  --host 127.0.0.1 --port 8080
```

- **`-t 12`** — the single biggest lever and it is easy to miss. The IQ-family
  dequantization is a 256-entry lookup-table workload: latency-bound, not bandwidth-bound.
  Six threads leave half the latency hidden; twelve threads hide it. The default
  (`n_threads = 6`) costs you **2.6x**.
- **`-ncmoe 14`** — 14 of 40 layers keep their MoE experts in system RAM, 26 stay on the GPU.
  Each GPU-resident expert layer costs 183 MiB of VRAM. At `-ncmoe 12` you gain 3 tok/s and
  lose 115 MiB of headroom; at `-ncmoe 16` you have 876 MiB free but drop to 38.35 tok/s.
- **`-ctk q8_0 -ctv q8_0`** — counterintuitive: **q8_0 KV is faster than q4_0 KV at depth**
  (33.75 vs 23.37 tok/s at 128K). The patched sparse MMA kernel handles q8_0 natively,
  while q4_0 falls back to the generic vector kernel. Smaller cache ≠ faster.
  q4_0 only wins on VRAM, and at 32K you do not need the VRAM.
- **`-fa on`** — required for quantized KV.
- **`-c <ctx> -np 1`** — one slot; the server's default four slots each reserve cache.

## Five things that will bite you

**1. There is a cliff, not a slope.** The VRAM budget is exact: model weights + KV cache +
compute buffers. Overflow it by even ~1 GiB and the whole batch falls back to the CPU —
decode drops from 42 to 4.73 tok/s and prefill from 990 to 58 t/s. Keep >= 170 MiB free
at 32K, >= 180 MiB at 128K.

**2. `--moe-cache-mib` is a net loss here.** 0/1/2/3/4 GiB gave 16.14 / 9.43 / 11.03 /
10.25 / 13.30 tok/s: with 256 experts and 8 active, the hit rate is low and every miss
pays a PCIe upload. Disable it.

**3. MTP speculative decoding does not help this model.** The bottleneck is CPU-side
expert dequantization, not generation seriality, so drafting adds work instead of removing it
(25.80 / 23.17 tok/s with the MTP head vs 29.88 without). It also eats 1.88 GiB of VRAM.

**4. KV in host RAM (`-nkvo`) is a 5.6x cliff.** With a 102,041-token prompt: 33.75 tok/s
with the cache in VRAM, **4.19 tok/s** with it in RAM. The QSA indexer scores every past
position on every token, so the cache has to be VRAM-resident. Note this also means the
1M profile cannot use `-nkvo` comfortably.

**5. The model must be on NVMe.** `D:\llm\models\UD-IQ1_S` is 19.8 GB across two shards;
the second shard is a 10.73 GiB `per_layer_token_embd` tensor that llama.cpp does *not*
load into RAM or VRAM (verified by accounting: at `-ncmoe 40` the process RSS equals
CPU-resident experts + host KV exactly). It is still on disk, so keep the model on NVMe.

## Files

````
scripts/run-32k-fast.cmd     32K profile, 42.40 tok/s
scripts/run-128k.cmd         128K profile, 33.75 tok/s at 102K depth
scripts/run-1m.cmd           1M context profile
scripts/download.py          resumable multi-threaded downloader (ModelScope/HF mirror)
scripts/bench.py             the benchmark behind every number above
scripts/bench_ctx.py         long-prompt benchmark (real 100K/200K-token prompts)
scripts/quality.py           6-item quality battery (Chinese, math, tools, code, JSON, summary)
scripts/gpubudget.py         GGUF byte-budget analyzer: active bytes/token, per-layer MoE size
scripts/build-patched-engine.md   how to build the patched engine without admin rights
docs/OPTIMIZATION-REPORT.zh-CN.md  full report (Chinese), incl. every negative result
```

### Why UD-IQ1_S and not the official Q4_K_M

Decode speed is set by **how many bytes of active weights must be read per token**, not by
engine tuning. `scripts/gpubudget.py` reads the GGUF header directly and reports:

| quant | file size | per-layer MoE | active bytes/token | CPU-side rate |
|---|---|---|---|---|
| **UD-IQ1_S** | 19.8 GB | 182.6 MiB | **1486 MiB** | 4.4 GB/s (IQ) |
| UD-IQ3_XXS | 26.8 GB | 340.3 MiB | 2216 MiB | 4.3 GB/s (IQ) |
| official Q4_K_M | 33.5 GB | 465.0 MiB | 2214 MiB | 13.6 GB/s (K-quant) |

IQ1_S has the smallest active footprint, so the most expert layers fit on the GPU. Its CPU
side is slower per byte than K-quants, but `-t 12` hides most of that.
Quality: a 6-item battery (Chinese arithmetic, decimal comparison, tool calling, code,
JSON-only instruction, long-text summary) came out **item-for-item identical** to the
official Q4_K_M, with the code item slightly better.

## Reproduce

````bash
# 1. engine: build the patched one (scripts/build-patched-engine.md)
#    or use a stock release >= b13002 if you do not need long contexts

# 2. model (~20 GB, put it on SSD/NVMe)
python scripts/download.py iq1s

# 3. run
scripts\run-32k-fast.cmd

# 4. measure
python scripts/bench.py 240          # ~14K prompt
python scripts/bench_ctx.py 1700     # ~102K prompt

# 5. sanity-check the numbers for your own quant
python scripts/gpubudget.py Qwen4-35B-A3B-UD-IQ1_S-00001-of-00002.gguf
```

## Known limits

- **80 tok/s is not reachable on this card.** The MoE alone is 48.3G parameters; even at
  1.5 bits it is 9.1 GB, which does not fit in 8 GB of VRAM at any published quant, so some
  layers must be dequantized on the CPU, and that arithmetic is the floor.
- **1M context and 40 tok/s cannot both be had on 8 GB.** KV (5.6 GiB) + attention weights
  (1.2 GiB) + compute buffers (0.8 GiB) already fill the card, leaving nothing for expert
  layers. See docs/OPTIMIZATION-REPORT.zh-CN.md for the full ledger and the patch paths
  that would close the gap.

## License

MIT for these scripts and notes. The model is Apache-2.0 from the Qwen team; llama.cpp is MIT.
Benchmarks are single-run measurements on one machine - treat them as a shape, not a spec.
