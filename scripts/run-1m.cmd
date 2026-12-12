@echo off
setlocal
cd /d "%~dp0"
rem ================================================================
rem  Qwen4-35B-A3B  -  1,048,576 context  -  RTX 4060 8GB
rem  Needs the patched engine (LLAMA_IDX_KV_VRAM support).
rem  Layout at 1M:
rem    main KV      -> host RAM (5760 MiB)   via -nkvo
rem    indexer KV  -> VRAM    (1440 MiB)   via LLAMA_IDX_KV_VRAM=1
rem    experts     -> host RAM, hot set cached in VRAM (2048 MiB)
rem    compute     -> trimmed with -ub 128
rem  Measured on this machine: 24.0 / 24.6 t/s with an empty context.
rem  Decode decays with the fill level (7.1 t/s at 53,820 tokens) because the
rem  sparse indexer rescans every historical block for every token.
rem  Override the paths if needed:
rem    set LLAMA_SERVER=D:\llm\llcpp\build-patch\bin\llama-server.exe
rem    set QWEN4_MODEL=D:\llm\models\UD-IQ1_S\Qwen4-35B-A3B-UD-IQ1_S-00001-of-00002.gguf
rem ================================================================
if not defined LLAMA_SERVER set "LLAMA_SERVER=..\llama.cpp\build-patch\bin\llama-server.exe"
if not defined QWEN4_MODEL set "QWEN4_MODEL=Qwen4-35B-A3B-UD-IQ1_S-00001-of-00002.gguf"
set "LLAMA_IDX_KV_VRAM=1"
echo ============================================================
echo  Qwen4-35B-A3B  -  1M context (1,048,576 tokens)
echo  API: http://127.0.0.1:8080/v1   model name: qwen4-35b
echo ============================================================
"%LLAMA_SERVER%" ^
  -m "%QWEN4_MODEL%" ^
  --alias qwen4-35b ^
  --jinja -fa on ^
  -ngl 99 -t 12 -ctxcp 0 ^
  -cmoe --moe-cache-mib 2048 -lm none ^
  -nkvo -ub 128 ^
  --spec-type draft-mtp --spec-draft-n-max 1 ^
  -c 1048576 -np 1 ^
  -ctk q4_0 -ctv q4_0 ^
  --no-context-shift ^
  --host 127.0.0.1 --port 8080

endlocal
