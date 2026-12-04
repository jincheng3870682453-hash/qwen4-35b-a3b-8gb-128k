@echo off
setlocal
cd /d "%~dp0"
rem 128K context profile - tuned for 8 GB VRAM
rem measured: ~250 t/s prefill, ~21-24 t/s decode, ~6.5 GB VRAM
rem needs: llama.cpp b12977+, Qwen4-35B-A3B-Q4_K_M.gguf in this folder
llama-b12977\dist\llama-server.exe ^
  -m "Qwen4-35B-A3B-Q4_K_M.gguf" ^
  --alias qwen4-35b --jinja -fa on ^
  -ngl 99 -ncmoe 36 ^
  -c 131072 -np 1 ^
  -ctk q4_0 -ctv q4_0 ^
  --host 127.0.0.1 --port 8080
endlocal
