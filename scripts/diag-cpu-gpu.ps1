param(
  [string]$Tag = "diag",
  [int]$Ctx = 32768,
  [int]$CacheMib = 3072,
  [int]$Threads = 12,
  [switch]$NoMtp
)
$ErrorActionPreference = "Continue"
$py    = "C:\Users\38706\AppData\Local\Microsoft\WindowsApps\python.exe"
$bench = "D:\llm\work\bench2.py"
$IQ1   = "D:\llm\models\UD-IQ1_S\Qwen4-35B-A3B-UD-IQ1_S-00001-of-00002.gguf"
$eng   = "D:\llm\llcpp\build-patch\bin\llama-server.exe"

Get-Process llama-server -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep -Seconds 4
$a = @("-m","$IQ1","--alias","qwen4-35b","--jinja","-fa","on","-c","$Ctx","-np","1",
       "-ctk","q4_0","-ctv","q4_0","--host","127.0.0.1","--port","8080",
       "-ngl","99","-t","$Threads","--no-context-shift","-lv","5",
       "-cmoe","--moe-cache-mib","$CacheMib","-lm","none")
if (-not $NoMtp) { $a += @("--spec-type","draft-mtp","--spec-draft-n-max","1") }
$err = "D:\llm\work\diag-$Tag.err"
$p = Start-Process -FilePath $eng -PassThru -NoNewWindow -RedirectStandardOutput "D:\llm\work\diag-$Tag.log" -RedirectStandardError $err -ArgumentList $a
for ($i=0; $i -lt 1200; $i++) { Start-Sleep -Seconds 1; try { $null = Invoke-RestMethod -Uri "http://127.0.0.1:8080/health" -TimeoutSec 2; break } catch {}; if ($p.HasExited) { break } }

Write-Output "=== $Tag ctx=$Ctx cache=$CacheMib threads=$Threads mtp=$(-not $NoMtp) ==="
# start a decode-heavy request
$bp = Start-Process -FilePath $py -PassThru -NoNewWindow -RedirectStandardOutput "D:\llm\work\diag-$Tag.bench.txt" -ArgumentList @($bench, "1200", "2", "1")
Start-Sleep -Seconds 2
$prev = $p.TotalProcessorTime.TotalMilliseconds
$prevT = Get-Date
$rows = @()
for ($k=0; $k -lt 14; $k++) {
  Start-Sleep -Milliseconds 800
  $now = $p.TotalProcessorTime.TotalMilliseconds
  $t = Get-Date
  $dt = ($t - $prevT).TotalMilliseconds
  $cores = [math]::Round(($now - $prev) / 1000.0 / ($dt/1000.0), 2)
  $gpu = (nvidia-smi --query-gpu=utilization.gpu,memory.used --format=csv,noheader)
  $rows += ("t={0}s cpu_cores={1} gpu={2}" -f [math]::Round(($k+1)*0.8,1), $cores, $gpu)
  $prev = $now; $prevT = $t
}
$rows | ForEach-Object { Write-Output $_ }
Wait-Process -Id $bp.Id -Timeout 300 -ErrorAction SilentlyContinue
Get-Content "D:\llm\work\diag-$Tag.bench.txt" -ErrorAction SilentlyContinue | ForEach-Object { Write-Output ("BENCH " + $_) }
if (-not $p.HasExited) { $p.Kill() }
Start-Sleep -Seconds 3
