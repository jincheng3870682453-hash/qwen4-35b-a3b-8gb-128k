@echo off
setlocal
cd /d "%~dp0"
rem ================================================================
rem  Qwen4-35B-A3B  -  32768 context  -  RTX 4060 8GB  [FASTEST]
rem  Model  : Unsloth UD-IQ1_S (1.5625 bpw)
rem  Engine : llama.cpp master a105b19 local CUDA build (build-patch)
rem  Key    : --moe-cache-mib 4096 -lm none   (expert VRAM cache, 4096 is the sweet spot)
rem           --spec-type draft-mtp           (MTP self-speculation, model ships the head)
rem           -ncmoe 39                       (keeps the MTP block experts on the GPU)
rem           -ctxcp 0                        (no context checkpoints: saves ~2 GiB VRAM)
rem  Measured on this machine: 89.0 / 92.7 t/s decode (2 rounds, 1492-3000 tok)
rem  Override the paths if needed:
rem    set LLAMA_SERVER=D:\llm\llcpp\build-patch\bin\llama-server.exe
rem    set QWEN4_MODEL=D:\llm\models\UD-IQ1_S\Qwen4-35B-A3B-UD-IQ1_S-00001-of-00002.gguf
rem ================================================================
if not defined LLAMA_SERVER set "LLAMA_SERVER=..\llama.cpp\build-patch\bin\llama-server.exe"
if not defined QWEN4_MODEL set "QWEN4_MODEL=Qwen4-35B-A3B-UD-IQ1_S-00001-of-00002.gguf"
echo ============================================================
echo  Qwen4-35B-A3B  -  32K context  -  UD-IQ1_S  -  ~92 tok/s
echo  API: http://127.0.0.1:8080/v1   model name: qwen4-35b
echo ============================================================
"%LLAMA_SERVER%" ^
  -m "%QWEN4_MODEL%" ^
  --alias qwen4-35b ^
  --jinja -fa on ^
  -ngl 99 -t 12 -ncmoe 39 -ctxcp 0 ^
  --moe-cache-mib 4096 -lm none ^
  --spec-type draft-mtp --spec-draft-n-max 1 ^
  -c 32768 -np 1 ^
  -ctk q4_0 -ctv q4_0 ^
  --no-context-shift ^
  --host 127.0.0.1 --port 8080

endlocal
