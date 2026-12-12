param([string]$Out = "D:\llm\work\final_matrix.csv")
$ErrorActionPreference = "Continue"
$py    = "C:\Users\38706\AppData\Local\Microsoft\WindowsApps\python.exe"
$bench = "D:\llm\work\bench2.py"
$needle= "D:\llm\work\needle_long.py"
$IQ1   = "D:\llm\models\UD-IQ1_S\Qwen4-35B-A3B-UD-IQ1_S-00001-of-00002.gguf"
$eng   = "D:\llm\llcpp\build-patch\bin\llama-server.exe"

$cfgs = @(
  @{ tag="FAST_mtp";   ctx="131072";  rounds=3; needle=0; extra=@("-cmoe","--moe-cache-mib","3072","-lm","none","--spec-type","draft-mtp","--spec-draft-n-max","1") },
  @{ tag="FAST_nomtp"; ctx="131072";  rounds=3; needle=0; extra=@("-cmoe","--moe-cache-mib","3072","-lm","none") },
  @{ tag="M1M";        ctx="1048576"; rounds=3; needle=1; extra=@("-cmoe","--moe-cache-mib","2048","-lm","none","-ub","128") }
)

if (Test-Path $Out) { Remove-Item $Out }
foreach ($c in $cfgs) {
  Get-Process llama-server -ErrorAction SilentlyContinue | Stop-Process -Force
  Start-Sleep -Seconds 4
  $a = @("-m","$IQ1","--alias","qwen4-35b","--jinja","-fa","on","-c",$c.ctx,"-np","1",
         "-ctk","q4_0","-ctv","q4_0","--host","127.0.0.1","--port","8080",
         "-ngl","99","-t","12","--no-context-shift","-lv","5")
  $a += $c.extra
  $err = "D:\llm\work\fm-$($c.tag).err"
  $p = Start-Process -FilePath $eng -PassThru -NoNewWindow -RedirectStandardOutput "D:\llm\work\fm-$($c.tag).log" -RedirectStandardError $err -ArgumentList $a
  $up = $false
  for ($i=0; $i -lt 1200; $i++) { Start-Sleep -Seconds 1; try { $null = Invoke-RestMethod -Uri "http://127.0.0.1:8080/health" -TimeoutSec 2; $up=$true; break } catch {}; if ($p.HasExited) { break } }
  if (-not $up) {
    "{0}	FAILED_START" -f $c.tag | Tee-Object -FilePath $Out -Append
    if (-not $p.HasExited) { $p.Kill() }
    Start-Sleep -Seconds 3
    continue
  }
  $r = (& $py $bench 400 2 $c.rounds 2>&1 | Out-String).Trim() -replace "`r?`n"," ; "
  $gpu = (nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader)
  "{0}	ctx={1}	{2}	GPU={3}" -f $c.tag, $c.ctx, $r, $gpu | Tee-Object -FilePath $Out -Append
  $buf = (Get-Content $err -ErrorAction SilentlyContinue |
          Select-String -Pattern "CUDA0 KV buffer size|CUDA_Host KV buffer size|CUDA0 compute buffer size|CUDA_Host compute buffer size|CUDA0 model buffer size|MoE cache size|accept" |
          Select-Object -Last 10 | ForEach-Object { ($_.Line -replace "^\d+\.\d+\.\d+\.\d+\s+","") -replace "\s+"," " }) -join " ;; "
  "BUF	{0}	{1}" -f $c.tag, $buf | Tee-Object -FilePath $Out -Append
  if ($c.needle -eq 1) {
    $nd = (& $py $needle 700 2>&1 | Out-String).Trim() -replace "`r?`n"," ; "
    "NEEDLE	{0}	{1}" -f $c.tag, $nd | Tee-Object -FilePath $Out -Append
  }
  if (-not $p.HasExited) { $p.Kill() }
  Start-Sleep -Seconds 5
}
Get-Process llama-server -ErrorAction SilentlyContinue | Stop-Process -Force
"DONE-FINAL-MATRIX"
