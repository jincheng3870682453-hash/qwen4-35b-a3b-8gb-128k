# Qwen4-35B-A3B on an 8 GB GPU — 128K context recipe

Running **Qwen4-35B-A3B** (55.5B total parameters, 3.8B active) with a **131,072-token context** on a single **RTX 4060 8 GB** and **32 GB of system RAM**, at ~21–24 tok/s decode.

Everything here was measured, not estimated. Numbers, flags and failure modes are from a real machine.

| | |
|---|---|
| GPU | NVIDIA RTX 4060 8 GB (GDDR6, 128-bit) |
| CPU | Intel i5-12400F, 6C/12T |
| RAM | 32 GB DDR4 |
| Storage | model on NVMe (33.5 GB); a HDD will not work |
| Engine | llama.cpp **b12977** (2026-12-04) |
| Model | `Qwen4-35B-A3B-Q4_K_M.gguf`, 35.99 GB, 55.5B params |
| Context | 131,072 (trained for 1,048,576) |

## Results

14,441-token prompt unless noted. Same prompt every run.

| Configuration | prefill | decode | VRAM | Verdict |
|---|---|---|---|---|
| `-cmoe`, q8 KV, 32K ctx | 237 t/s | 22.1 t/s | 4.3 GB | baseline |
| `-cmoe`, q8 KV, 128K ctx | 258 t/s | 17.0 t/s @120K | 5.9 GB | works, slow |
| `-ncmoe 32`, q8 KV, 32K ctx | **295 t/s** | **25.5 t/s** | 7.7 GB | fastest at 32K |
| `-ncmoe 24`, q8 KV, 32K ctx | 40 t/s | 2.7 t/s | 7.6 GB | ❌ cliff |
| **`-ncmoe 36`, q4 KV, 128K ctx** | **250–272 t/s** | **23.5 t/s** (20.8 @57K) | 6.5 GB | ✅ **the pick** |
| `-ncmoe 36`, q4 KV, MTP speculative | 225 t/s | 19.3 t/s | 6.0 GB | ❌ slower |

Full-context check with the final config: a **120,041-token** prompt processed at 258 t/s prefill, 17.0 t/s decode, 468 s wall, no OOM.

## The recipe

```bash
llama-server \
  -m Qwen4-35B-A3B-Q4_K_M.gguf \
  --alias qwen4-35b --jinja -fa on \
  -ngl 99 -ncmoe 36 \
  -c 131072 -np 1 \
  -ctk q4_0 -ctv q4_0 \
  --host 127.0.0.1 --port 8080
```

What each choice buys you:

- **`-ncmoe 36`** — 36 of 40 layers keep their MoE experts in system RAM; the remaining 4 stay on the GPU. Attention and KV always stay on the GPU.
- **`-ctk q4_0 -ctv q4_0`** — Qwen4's cache costs 20 KiB/token at f16; q4 drops it to ~5 KiB, which is what frees up the VRAM for those 4 expert layers.
- **`-fa on`** — required for quantized KV.
- **`-c 131072 -np 1`** — one slot; the server's default four slots each reserve cache and will not fit.

## Three things that will bite you

**1. There is a cliff, not a slope.** Going from `-ncmoe 36` to `-ncmoe 24` does not degrade gracefully — decode falls from 23.5 to **2.7 tok/s** and prefill from 250 to **40**, because the batch spills back to the CPU once VRAM is full. If your numbers look like that, you moved too many experts onto the GPU.

**2. MTP speculative decoding is a loss here.** The draft head runs on the CPU next to the target model, so drafting costs more than it saves: 19.3 vs 23.5 tok/s. Skip `-md mtp-*.gguf` unless your target model runs fully on the GPU.

**3. The model must be on NVMe.** Qwen4 keeps its 20.5B per-layer embedding (PLE) table lazily on disk. On a mechanical drive the per-token random reads dominate everything.

## Files

```
scripts/run-128k.cmd     tuned 128K profile (Windows)
scripts/run-32k-fast.cmd 32K profile, fastest decode
scripts/download.py      resumable multi-threaded downloader (ModelScope/HF)
scripts/bench.py         the benchmark used for every number above
```

## Reproduce

```bash
# 1. engine: llama.cpp b12977 or newer (Qwen4 support landed 2026-12-04)
#    https://github.com/ggml-org/llama.cpp/releases

# 2. model (~34 GB, put it on an SSD/NVMe)
python scripts/download.py

# 3. run
scripts/run-128k.cmd

# 4. measure
python scripts/bench.py 240      # ~14K prompt
```

## License

MIT for these scripts and notes. The model is Apache-2.0 from the Qwen team; llama.cpp is MIT. Benchmarks are single-run measurements on one machine — treat them as a shape, not a spec.
