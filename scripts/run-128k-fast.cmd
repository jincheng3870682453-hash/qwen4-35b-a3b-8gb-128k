@echo off
setlocal
rem ================================================================
rem  Qwen4-35B-A3B  -  131072 context, RTX 4060 8GB  [FASTEST]
rem  Model  : Unsloth UD-IQ1_S (1.5625 bpw)
rem  Measured on this machine @128K:
rem    decode 40-45 t/s (short) / 32.2 t/s (inside 91k context)
rem    prefill 849 t/s (6k prompt) / 963 t/s (91k prompt)
rem    quality 5/7 (auto-scored suite), 91k needle retrieval PASS
rem  q4_0 KV + ncmoe 17 puts 23 MoE layers on the GPU.
rem ================================================================
echo ============================================================
echo  Qwen4-35B-A3B  -  128K context  -  UD-IQ1_S (fastest)  -  ~42 tok/s
echo  API: http://127.0.0.1:8080/v1   model name: qwen4-35b
echo ============================================================
"D:\llm\llcpp\build-patch\bin\llama-server.exe" ^
  -m "D:\llm\models\UD-IQ1_S\Qwen4-35B-A3B-UD-IQ1_S-00001-of-00002.gguf" ^
  --alias qwen4-35b ^
  --jinja -fa on ^
  -ngl 99 -ncmoe 17 -t 12 ^
  -c 131072 -np 1 ^
  -ctk q4_0 -ctv q4_0 ^
  --host 127.0.0.1 --port 8080

endlocal