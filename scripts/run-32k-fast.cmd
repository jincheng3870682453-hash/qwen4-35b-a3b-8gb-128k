@echo off
setlocal
cd /d "%~dp0"
rem 32K profile - fastest decode on an 8 GB card
rem measured: 1008.9 t/s prefill, 42.40 t/s decode, 7788 MiB VRAM (-ncmoe 12 -> 45.68 t/s)
rem needs: llama.cpp master a105b19 + PR #33682 (see scripts/build-patched-engine.md)
rem        and the UD-IQ1_S model in this folder (see scripts/download.py)
"..\llama.cpp\build-patch\bin\llama-server.exe" ^
  -m "Qwen4-35B-A3B-UD-IQ1_S-00001-of-00002.gguf" ^
  --alias qwen4-35b --jinja -fa on ^
  -ngl 99 -ncmoe 14 -t 12 ^
  -c 32768 -np 1 ^
  -ctk q8_0 -ctv q8_0 ^
  --host 127.0.0.1 --port 8080
endlocal
