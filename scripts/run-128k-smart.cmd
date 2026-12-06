@echo off
setlocal
rem ================================================================
rem  Qwen4-35B-A3B  -  131072 context, RTX 4060 8GB  [HIGH-QUALITY]
rem  Engine : llama.cpp master a105b19 + PR #33682 (local CUDA build)
rem  Model  : Q4_K_M  (4.85 bpw, original full-quality quantization)
rem  Measured on this machine @128K:
rem    prefill 233 t/s (6k prompt) / 296 t/s (91k prompt)
rem    decode  26.2 t/s (short) / 21.4 t/s (inside 91k context)
rem    quality 6/7 (auto-scored suite), 91k needle retrieval PASS
rem    VRAM 5652 MiB used (2305 MiB free)
rem  q4_0 KV is FASTER than q8_0 here: the indexer rescans the whole
rem  KV cache every token, and q4_0 halves those bytes.
rem  -t 12 (all logical cores) is MANDATORY.
rem ================================================================
echo ============================================================
echo  Qwen4-35B-A3B  -  128K context  -  Q4_K_M (high quality)  -  ~26 tok/s
echo  API: http://127.0.0.1:8080/v1   model name: qwen4-35b
echo ============================================================
"D:\llm\llcpp\build-patch\bin\llama-server.exe" ^
  -m "D:\llm\Qwen4-35B-A3B-Q4_K_M.gguf" ^
  --alias qwen4-35b ^
  --jinja -fa on ^
  -ngl 99 -ncmoe 37 -t 12 ^
  -c 131072 -np 1 ^
  -ctk q4_0 -ctv q4_0 ^
  --host 127.0.0.1 --port 8080

endlocal