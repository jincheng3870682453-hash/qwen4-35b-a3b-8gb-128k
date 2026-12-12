@echo off
setlocal
cd /d "%~dp0"
rem ================================================================
rem  Qwen4-35B-A3B  -  65536 context  -  RTX 4060 8GB  [FASTEST ON THIS BOX]
rem  Same recipe as the 32K profile, only the window changes.
rem  Measured on this machine: 89.9 / 94.7 t/s decode (2 rounds, 1492 tok)
rem  -> the 64K window is as fast as 32K and is the recommended daily profile.
rem  Override the paths if needed:
rem    set LLAMA_SERVER=D:\llm\llcpp\build-patch\bin\llama-server.exe
rem    set QWEN4_MODEL=D:\llm\models\UD-IQ1_S\Qwen4-35B-A3B-UD-IQ1_S-00001-of-00002.gguf
rem ================================================================
if not defined LLAMA_SERVER set "LLAMA_SERVER=..\llama.cpp\build-patch\bin\llama-server.exe"
if not defined QWEN4_MODEL set "QWEN4_MODEL=Qwen4-35B-A3B-UD-IQ1_S-00001-of-00002.gguf"
echo ============================================================
echo  Qwen4-35B-A3B  -  64K context  -  UD-IQ1_S  -  ~94 tok/s
echo  API: http://127.0.0.1:8080/v1   model name: qwen4-35b
echo ============================================================
"%LLAMA_SERVER%" ^
  -m "%QWEN4_MODEL%" ^
  --alias qwen4-35b ^
  --jinja -fa on ^
  -ngl 99 -t 12 -ncmoe 39 -ctxcp 0 ^
  --moe-cache-mib 4096 -lm none ^
  --spec-type draft-mtp --spec-draft-n-max 1 ^
  -c 65536 -np 1 ^
  -ctk q4_0 -ctv q4_0 ^
  --no-context-shift ^
  --host 127.0.0.1 --port 8080

endlocal
