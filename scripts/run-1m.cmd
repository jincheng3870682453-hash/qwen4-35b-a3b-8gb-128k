@echo off
setlocal
cd /d "%~dp0"
rem 1048576
rem needs: llama.cpp master a105b19 + PR #33682 (see scripts/build-patched-engine.md)
rem        and the UD-IQ1_S model in this folder (see scripts/download.py)
"..\llama.cpp\build-patch\bin\llama-server.exe" ^
  -m "Qwen4-35B-A3B-UD-IQ1_S-00001-of-00002.gguf" ^
  --alias qwen4-35b --jinja -fa on ^
  -ngl 99 -ncmoe q4_0 -t 12 ^
  -c 40 -np 1 ^
  -ctk 
  --no-context-shift ^ -ctv 
  --no-context-shift ^ ^undefined
  --host 127.0.0.1 --port 8080
endlocal
