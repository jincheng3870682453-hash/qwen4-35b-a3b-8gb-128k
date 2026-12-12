param([string]$Out = "D:\llm\work\scan12.csv")
$ErrorActionPreference = "Continue"
$py    = "C:\Users\38706\AppData\Local\Microsoft\WindowsApps\python.exe"
$bench = "D:\llm\work\bench2.py"
$IQ1   = "D:\llm\models\UD-IQ1_S\Qwen4-35B-A3B-UD-IQ1_S-00001-of-00002.gguf"
$eng   = "D:\llm\llcpp\build-patch\bin\llama-server.exe"

$cfgs = @(
  @{ tag="nc39_c4096_ngram"; spec="draft-mtp,ngram-cache" },
  @{ tag="nc39_c4096_ngram_only"; spec="ngram-cache" },
  @{ tag="nc39_c4096_mtp"; spec="draft-mtp" }
)

if (Test-Path $Out) { Remove-Item $Out }
foreach ($c in $cfgs) {
  Get-Process llama-server -ErrorAction SilentlyContinue | Stop-Process -Force
  Start-Sleep -Seconds 4
  $a = @("-m","$IQ1","--alias","qwen4-35b","--jinja","-fa","on","-c","32768","-np","1",
         "-ctk","q4_0","-ctv","q4_0","--host","127.0.0.1","--port","8080",
         "-ngl","99","-t","12","--no-context-shift","-lv","5","-ctxcp","0",
         "-ncmoe","39","--moe-cache-mib","4096","-lm","none",
         "--spec-type",$c.spec,"--spec-draft-n-max","1")
  $err = "D:\llm\work\sc12-$($c.tag).err"
  $p = Start-Process -FilePath $eng -PassThru -NoNewWindow -RedirectStandardOutput "D:\llm\work\sc12-$($c.tag).log" -RedirectStandardError $err -ArgumentList $a
  $up = $false
  for ($i=0; $i -lt 1200; $i++) { Start-Sleep -Seconds 1; try { $null = Invoke-RestMethod -Uri "http://127.0.0.1:8080/health" -TimeoutSec 2; $up=$true; break } catch {}; if ($p.HasExited) { break } }
  if (-not $up) { "{0}`tFAILED_START" -f $c.tag | Tee-Object -FilePath $Out -Append; if (-not $p.HasExited) { $p.Kill() }; continue }
  $r = (& $py $bench 3000 2 3 2>&1 | Out-String).Trim() -replace "`r?`n"," ; "
  $gpu = (nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader)
  "{0}`tctx=32768`t{1}`tGPU={2}" -f $c.tag, $r, $gpu | Tee-Object -FilePath $Out -Append
  if (-not $p.HasExited) { $p.Kill() }
  Start-Sleep -Seconds 5
}
Get-Process llama-server -ErrorAction SilentlyContinue | Stop-Process -Force
"DONE-SCAN12"
