param([string]$Out = "D:\llm\work\scan3.csv")
$ErrorActionPreference = "Continue"
$py    = "C:\Users\38706\AppData\Local\Microsoft\WindowsApps\python.exe"
$bench = "D:\llm\work\bench2.py"
$IQ1   = "D:\llm\models\UD-IQ1_S\Qwen4-35B-A3B-UD-IQ1_S-00001-of-00002.gguf"
$eng   = "D:\llm\llcpp\build-patch\bin\llama-server.exe"
$CTX   = $env:SCAN_CTX; if (-not $CTX) { $CTX = "131072" }

$cfgs = @(
  @{ tag="nc20";           extra=@("-ncmoe","20") },
  @{ tag="cmoe_c2048";     extra=@("-cmoe","--moe-cache-mib","2048","-lm","none") },
  @{ tag="cmoe_c3072";     extra=@("-cmoe","--moe-cache-mib","3072","-lm","none") },
  @{ tag="cmoe_c3584";     extra=@("-cmoe","--moe-cache-mib","3584","-lm","none") },
  @{ tag="cmoe_c3072_s50"; extra=@("-cmoe","--moe-cache-mib","3072","--moe-cache-cpu-share","0.5","-lm","none") },
  @{ tag="cmoe_c3072_s95"; extra=@("-cmoe","--moe-cache-mib","3072","--moe-cache-cpu-share","0.95","-lm","none") }
)

if (Test-Path $Out) { Remove-Item $Out }
foreach ($c in $cfgs) {
  Get-Process llama-server -ErrorAction SilentlyContinue | Stop-Process -Force
  Start-Sleep -Seconds 4
  $a = @("-m","$IQ1","--alias","qwen4-35b","--jinja","-fa","on","-c",$CTX,"-np","1",
         "-ctk","q4_0","-ctv","q4_0","--host","127.0.0.1","--port","8080",
         "-ngl","99","-t","12","--no-context-shift","-lv","5")
  $a += $c.extra
  $err = "D:\llm\work\sc3-$($c.tag).err"
  $p = Start-Process -FilePath $eng -PassThru -NoNewWindow -RedirectStandardOutput "D:\llm\work\sc3-$($c.tag).log" -RedirectStandardError $err -ArgumentList $a
  $up = $false
  for ($i=0; $i -lt 900; $i++) { Start-Sleep -Seconds 1; try { $null = Invoke-RestMethod -Uri "http://127.0.0.1:8080/health" -TimeoutSec 2; $up=$true; break } catch {}; if ($p.HasExited) { break } }
  if (-not $up) {
    "{0}	FAILED_START" -f $c.tag | Tee-Object -FilePath $Out -Append
    if (-not $p.HasExited) { $p.Kill() }
    Start-Sleep -Seconds 3
    continue
  }
  $r = (& $py $bench 400 2 2 2>&1 | Out-String).Trim() -replace "`r?`n"," ; "
  $gpu = (nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader)
  "{0}	ctx={1}	{2}	GPU={3}" -f $c.tag, $CTX, $r, $gpu | Tee-Object -FilePath $Out -Append
  $mc = (Get-Content $err -ErrorAction SilentlyContinue | Select-String -Pattern "MoE cache size" | Select-Object -Last 1 | ForEach-Object { ($_.Line -replace "^\d+\.\d+\.\d+\.\d+\s+","") -replace "\s+"," " })
  "MC	{0}	{1}" -f $c.tag, $mc | Tee-Object -FilePath $Out -Append
  if (-not $p.HasExited) { $p.Kill() }
  Start-Sleep -Seconds 5
}
Get-Process llama-server -ErrorAction SilentlyContinue | Stop-Process -Force
"DONE-SCAN3"
