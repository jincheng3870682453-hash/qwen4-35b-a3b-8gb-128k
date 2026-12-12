param([string]$Out = "D:\llm\work\scan8.csv")
$ErrorActionPreference = "Continue"
$py    = "C:\Users\38706\AppData\Local\Microsoft\WindowsApps\python.exe"
$bench = "D:\llm\work\bench2.py"
$IQ1   = "D:\llm\models\UD-IQ1_S\Qwen4-35B-A3B-UD-IQ1_S-00001-of-00002.gguf"
$eng   = "D:\llm\llcpp\build-patch\bin\llama-server.exe"

$cfgs = @(
  @{ tag="c256k_ub128_c2048"; ctx="262144";  env="";  extra=@("-cmoe","--moe-cache-mib","2048","-lm","none","-ub","128") },
  @{ tag="c512k_ub128_c2048"; ctx="524288";  env="";  extra=@("-cmoe","--moe-cache-mib","2048","-lm","none","-ub","128") },
  @{ tag="c512k_ub128_c3072"; ctx="524288";  env="";  extra=@("-cmoe","--moe-cache-mib","3072","-lm","none","-ub","128") },
  @{ tag="c1m_ub128_c1024";    ctx="1048576"; env="";  extra=@("-cmoe","--moe-cache-mib","1024","-lm","none","-ub","128") },
  @{ tag="c1m_nkvo_c2048_idxvram"; ctx="1048576"; env="1"; extra=@("-cmoe","--moe-cache-mib","2048","-lm","none","-ub","128","-nkvo") },
  @{ tag="c1m_nkvo_c2048_noidx";   ctx="1048576"; env="";  extra=@("-cmoe","--moe-cache-mib","2048","-lm","none","-ub","128","-nkvo") }
)

if (Test-Path $Out) { Remove-Item $Out }
foreach ($c in $cfgs) {
  Get-Process llama-server -ErrorAction SilentlyContinue | Stop-Process -Force
  Start-Sleep -Seconds 4
  if ($c.env -eq "") { Remove-Item Env:\LLAMA_IDX_KV_VRAM -ErrorAction SilentlyContinue }
  else { $env:LLAMA_IDX_KV_VRAM = "1" }
  $a = @("-m","$IQ1","--alias","qwen4-35b","--jinja","-fa","on","-c",$c.ctx,"-np","1",
         "-ctk","q4_0","-ctv","q4_0","--host","127.0.0.1","--port","8080",
         "-ngl","99","-t","12","--no-context-shift","-lv","5")
  $a += $c.extra
  $err = "D:\llm\work\sc8-$($c.tag).err"
  $p = Start-Process -FilePath $eng -PassThru -NoNewWindow -RedirectStandardOutput "D:\llm\work\sc8-$($c.tag).log" -RedirectStandardError $err -ArgumentList $a
  $up = $false
  for ($i=0; $i -lt 1200; $i++) { Start-Sleep -Seconds 1; try { $null = Invoke-RestMethod -Uri "http://127.0.0.1:8080/health" -TimeoutSec 2; $up=$true; break } catch {}; if ($p.HasExited) { break } }
  if (-not $up) {
    "{0}	FAILED_START" -f $c.tag | Tee-Object -FilePath $Out -Append
    $fail = (Get-Content $err -ErrorAction SilentlyContinue | Select-String -Pattern "error|Error|failed|not enough|out of memory" | Select-Object -Last 4 | ForEach-Object { ($_.Line -replace "^\d+\.\d+\.\d+\.\d+\s+","") -replace "\s+"," " }) -join " ;; "
    "ERR	{0}	{1}" -f $c.tag, $fail | Tee-Object -FilePath $Out -Append
    if (-not $p.HasExited) { $p.Kill() }
    Start-Sleep -Seconds 3
    continue
  }
  $r = (& $py $bench 256 2 2 2>&1 | Out-String).Trim() -replace "`r?`n"," ; "
  $gpu = (nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader)
  "{0}	ctx={1}	{2}	GPU={3}" -f $c.tag, $c.ctx, $r, $gpu | Tee-Object -FilePath $Out -Append
  $buf = (Get-Content $err -ErrorAction SilentlyContinue |
          Select-String -Pattern "CUDA0 KV buffer size|CUDA_Host KV buffer size|CUDA0 compute buffer size|CUDA_Host compute buffer size|CUDA0 model buffer size|CPU_Mapped model buffer size|MoE cache size" |
          Select-Object -Last 10 | ForEach-Object { ($_.Line -replace "^\d+\.\d+\.\d+\.\d+\s+","") -replace "\s+"," " }) -join " ;; "
  "BUF	{0}	{1}" -f $c.tag, $buf | Tee-Object -FilePath $Out -Append
  if (-not $p.HasExited) { $p.Kill() }
  Start-Sleep -Seconds 5
}
Remove-Item Env:\LLAMA_IDX_KV_VRAM -ErrorAction SilentlyContinue
Get-Process llama-server -ErrorAction SilentlyContinue | Stop-Process -Force
"DONE-SCAN8"
