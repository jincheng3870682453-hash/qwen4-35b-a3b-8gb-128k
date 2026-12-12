param([string]$Out = "D:\llm\work\scan16.csv")
$ErrorActionPreference = "Continue"
$py    = "C:\Users\38706\AppData\Local\Microsoft\WindowsApps\python.exe"
$bench = "D:\llm\work\bench2.py"
$IQ1   = "D:\llm\models\UD-IQ1_S\Qwen4-35B-A3B-UD-IQ1_S-00001-of-00002.gguf"
$eng   = "D:\llm\llcpp\build-patch\bin\llama-server.exe"

# Paired A/B of --spec-draft-n-max 1 vs 2 at 64K.
# Why paired and interleaved: the first configuration after a cold start reads
# the 19.8 GB model from disk (prefill 41-49 t/s instead of ~400 t/s), and
# repeated sessions of the same config differ by 20%+, so a single sequential
# sweep cannot separate "config difference" from "machine state".
# Rules used here:
#   * discard the first configuration (cold file cache)
#   * one warm-up request before measuring
#   * >= 3 measured rounds per configuration
#   * alternate A/B order so neither side owns the first slot
$cfgs = @(
  @{ tag="A_64k_nmax1"; ctx="65536"; nmax="1" },
  @{ tag="B_64k_nmax2"; ctx="65536"; nmax="2" },
  @{ tag="A2_64k_nmax1"; ctx="65536"; nmax="1" },
  @{ tag="B2_64k_nmax2"; ctx="65536"; nmax="2" }
)

if (Test-Path $Out) { Remove-Item $Out }
foreach ($c in $cfgs) {
  Get-Process llama-server -ErrorAction SilentlyContinue | Stop-Process -Force
  Start-Sleep -Seconds 4
  Remove-Item Env:\LLAMA_IDX_KV_VRAM -ErrorAction SilentlyContinue
  $a = @("-m","$IQ1","--alias","qwen4-35b","--jinja","-fa","on","-c",$c.ctx,"-np","1",
         "-ctk","q4_0","-ctv","q4_0","--host","127.0.0.1","--port","8080",
         "-ngl","99","-t","12","--no-context-shift","-lv","5","-ctxcp","0",
         "-ncmoe","39","--moe-cache-mib","4096","-lm","none",
         "--spec-type","draft-mtp","--spec-draft-n-max",$c.nmax)
  $err = "D:\llm\work\sc16-$($c.tag).err"
  $p = Start-Process -FilePath $eng -PassThru -NoNewWindow -RedirectStandardOutput "D:\llm\work\sc16-$($c.tag).log" -RedirectStandardError $err -ArgumentList $a
  $up = $false
  for ($i=0; $i -lt 1200; $i++) { Start-Sleep -Seconds 1; try { $null = Invoke-RestMethod -Uri "http://127.0.0.1:8080/health" -TimeoutSec 2; $up=$true; break } catch {}; if ($p.HasExited) { break } }
  if (-not $up) { "{0}`tFAILED_START" -f $c.tag | Tee-Object -FilePath $Out -Append; continue }
  $null = (& $py $bench 256 1 1 2>&1 | Out-String)   # warm-up, not measured
  for ($k=1; $k -le 3; $k++) {
    $r = (& $py $bench 3000 2 1 2>&1 | Out-String).Trim() -replace "`r?`n"," ; "
    $g = (nvidia-smi --query-gpu=clocks.sm,temperature.gpu,memory.used,utilization.gpu --format=csv,noheader).Trim()
    $ram = [math]::Round((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory/1MB,1)
    "ROUND`t{0}`tk={1}`t{2}`tGPU[{3}]`tRAMfree={4}" -f $c.tag, $k, $r, $g, $ram | Tee-Object -FilePath $Out -Append
  }
  $acc = (Get-Content $err -ErrorAction SilentlyContinue | Select-String -Pattern "draft acceptance" | Select-Object -Last 1 | ForEach-Object { ($_.Line -replace "^\d+\.\d+\.\d+\.\d+\s+","") -replace "\s+"," " })
  if ($acc) { "ACC`t{0}`t{1}" -f $c.tag, $acc | Tee-Object -FilePath $Out -Append }
  if (-not $p.HasExited) { $p.Kill() }
  Start-Sleep -Seconds 5
}
Get-Process llama-server -ErrorAction SilentlyContinue | Stop-Process -Force
"DONE-SCAN16"
