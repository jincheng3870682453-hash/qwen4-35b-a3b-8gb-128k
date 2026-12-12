param([string]$Out = "D:\llm\work\final_matrix2.csv")
$ErrorActionPreference = "Continue"
$py    = "C:\Users\38706\AppData\Local\Microsoft\WindowsApps\python.exe"
$bench = "D:\llm\work\bench2.py"
$lbench= "D:\llm\work\bench3.py"
$needle= "D:\llm\work\needle_long.py"
$qual  = "D:\llm\qwen4-8gb\scripts\quality2.py"
$IQ1   = "D:\llm\models\UD-IQ1_S\Qwen4-35B-A3B-UD-IQ1_S-00001-of-00002.gguf"
$eng   = "D:\llm\llcpp\build-patch\bin\llama-server.exe"

$cfgs = @(
  @{ tag="FAST_32K_c4096_mtp"; ctx="32768"; env=""; mtp=1; extra=@("-cmoe","--moe-cache-mib","4096","-lm","none"); rounds=3; toks=3000; qual=1; fill=0 },
  @{ tag="FAST_32K_c4096_nomtp"; ctx="32768"; env=""; mtp=0; extra=@("-cmoe","--moe-cache-mib","4096","-lm","none"); rounds=2; toks=3000; qual=0; fill=0 },
  @{ tag="FAST_64K_c4096_mtp"; ctx="65536"; env=""; mtp=1; extra=@("-cmoe","--moe-cache-mib","4096","-lm","none"); rounds=2; toks=2000; qual=0; fill=0 },
  @{ tag="ONE_M_1M"; ctx="1048576"; env="1"; mtp=1; extra=@("-cmoe","--moe-cache-mib","2048","-lm","none","-ub","128","-nkvo"); rounds=2; toks=512; qual=0; fill=1 }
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
  if ($c.mtp -eq 1) { $a += @("--spec-type","draft-mtp","--spec-draft-n-max","1") }
  $a += $c.extra
  $err = "D:\llm\work\fm2-$($c.tag).err"
  $p = Start-Process -FilePath $eng -PassThru -NoNewWindow -RedirectStandardOutput "D:\llm\work\fm2-$($c.tag).log" -RedirectStandardError $err -ArgumentList $a
  $up = $false
  for ($i=0; $i -lt 1800; $i++) { Start-Sleep -Seconds 1; try { $null = Invoke-RestMethod -Uri "http://127.0.0.1:8080/health" -TimeoutSec 2; $up=$true; break } catch {}; if ($p.HasExited) { break } }
  if (-not $up) {
    "{0}	FAILED_START" -f $c.tag | Tee-Object -FilePath $Out -Append
    $fail = (Get-Content $err -ErrorAction SilentlyContinue | Select-String -Pattern "error|Error|failed|not enough|out of memory|CUDA" | Select-Object -Last 5 | ForEach-Object { ($_.Line -replace "^\d+\.\d+\.\d+\.\d+\s+","") -replace "\s+"," " }) -join " ;; "
    "ERR	{0}	{1}" -f $c.tag, $fail | Tee-Object -FilePath $Out -Append
    if (-not $p.HasExited) { $p.Kill() }
    Start-Sleep -Seconds 3
    continue
  }
  $r = (& $py $bench $c.toks 2 $c.rounds 2>&1 | Out-String).Trim() -replace "`r?`n"," ; "
  $gpu = (nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader)
  "{0}	ctx={1}	{2}	GPU={3}" -f $c.tag, $c.ctx, $r, $gpu | Tee-Object -FilePath $Out -Append
  $buf = (Get-Content $err -ErrorAction SilentlyContinue |
          Select-String -Pattern "CUDA0 KV buffer size|CUDA_Host KV buffer size|CUDA0 compute buffer size|CUDA_Host compute buffer size|CUDA0 model buffer size|CUDA_Host model buffer size|MoE cache size" |
          Select-Object -Last 10 | ForEach-Object { ($_.Line -replace "^\d+\.\d+\.\d+\.\d+\s+","") -replace "\s+"," " }) -join " ;; "
  "BUF	{0}	{1}" -f $c.tag, $buf | Tee-Object -FilePath $Out -Append
  if ($c.qual -eq 1) {
    $qq = (& $py $qual 2>&1 | Out-String).Trim() -replace "`r?`n"," ; "
    "QUALITY	{0}	{1}" -f $c.tag, $qq | Tee-Object -FilePath $Out -Append
  }
  if ($c.fill -eq 1) {
    foreach ($reps in @(4, 32, 128, 320)) {
      $ff = (& $py $lbench 256 $reps 1 2>&1 | Out-String).Trim() -replace "`r?`n"," ; "
      "FILL	{0}	reps={1}	{2}" -f $c.tag, $reps, $ff | Tee-Object -FilePath $Out -Append
    }
    $nd = (& $py $needle 700 2>&1 | Out-String).Trim() -replace "`r?`n"," ; "
    "NEEDLE	{0}	{1}" -f $c.tag, $nd | Tee-Object -FilePath $Out -Append
  }
  if (-not $p.HasExited) { $p.Kill() }
  Start-Sleep -Seconds 5
}
Remove-Item Env:\LLAMA_IDX_KV_VRAM -ErrorAction SilentlyContinue
Get-Process llama-server -ErrorAction SilentlyContinue | Stop-Process -Force
"DONE-FINAL-MATRIX2"
