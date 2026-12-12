param([string]$Out = "D:\llm\work\scan13.csv")
$ErrorActionPreference = "Continue"
$py    = "C:\Users\38706\AppData\Local\Microsoft\WindowsApps\python.exe"
$bench = "D:\llm\work\bench2.py"
$qual  = "D:\llm\qwen4-8gb\scripts\quality2.py"
$Q4    = "D:\llm\Qwen4-35B-A3B-Q4_K_M.gguf"
$eng   = "D:\llm\llcpp\build-patch\bin\llama-server.exe"

$cfgs = @(
  @{ tag="q4km_nc39_c3072"; cache="3072"; ctx="32768" },
  @{ tag="q4km_nc39_c2048"; cache="2048"; ctx="32768" },
  @{ tag="q4km_nc39_c3072_128k"; cache="3072"; ctx="131072" }
)

if (Test-Path $Out) { Remove-Item $Out }
foreach ($c in $cfgs) {
  Get-Process llama-server -ErrorAction SilentlyContinue | Stop-Process -Force
  Start-Sleep -Seconds 4
  $a = @("-m","$Q4","--alias","qwen4-35b","--jinja","-fa","on","-c",$c.ctx,"-np","1",
         "-ctk","q4_0","-ctv","q4_0","--host","127.0.0.1","--port","8080",
         "-ngl","99","-t","12","--no-context-shift","-lv","5","-ctxcp","0",
         "-ncmoe","39","--moe-cache-mib",$c.cache,"-lm","none",
         "--spec-type","draft-mtp","--spec-draft-n-max","1")
  $err = "D:\llm\work\sc13-$($c.tag).err"
  $p = Start-Process -FilePath $eng -PassThru -NoNewWindow -RedirectStandardOutput "D:\llm\work\sc13-$($c.tag).log" -RedirectStandardError $err -ArgumentList $a
  $up = $false
  for ($i=0; $i -lt 1800; $i++) { Start-Sleep -Seconds 1; try { $null = Invoke-RestMethod -Uri "http://127.0.0.1:8080/health" -TimeoutSec 2; $up=$true; break } catch {}; if ($p.HasExited) { break } }
  if (-not $up) { "{0}`tFAILED_START" -f $c.tag | Tee-Object -FilePath $Out -Append; if (-not $p.HasExited) { $p.Kill() }; continue }
  $r = (& $py $bench 1500 2 2 2>&1 | Out-String).Trim() -replace "`r?`n"," ; "
  $gpu = (nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader)
  "{0}`tctx={1}`t{2}`tGPU={3}" -f $c.tag, $c.ctx, $r, $gpu | Tee-Object -FilePath $Out -Append
  $qq = (& $py $qual 2>&1 | Out-String).Trim() -replace "`r?`n"," ; "
  "QUALITY`t{0}`t{1}" -f $c.tag, $qq | Tee-Object -FilePath $Out -Append
  if (-not $p.HasExited) { $p.Kill() }
  Start-Sleep -Seconds 5
}
Get-Process llama-server -ErrorAction SilentlyContinue | Stop-Process -Force
"DONE-SCAN13"
