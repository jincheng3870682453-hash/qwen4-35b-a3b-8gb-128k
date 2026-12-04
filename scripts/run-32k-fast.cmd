@echo off
setlocal
cd /d "%~dp0"
rem 32K profile - fastest decode on an 8 GB card
rem measured: ~295 t/s prefill, ~25.5 t/s decode, ~7.7 GB VRAM (tight)
llama-b12977\dist\llama-server.exe ^
  -m "Qwen4-35B-A3B-Q4_K_M.gguf" ^
  --alias qwen4-35b --jinja -fa on ^
  -ngl 99 -ncmoe 32 ^
  -c 32768 -np 1 ^
  -ctk q8_0 -ctv q8_0 ^
  --host 127.0.0.1 --port 8080
endlocal
