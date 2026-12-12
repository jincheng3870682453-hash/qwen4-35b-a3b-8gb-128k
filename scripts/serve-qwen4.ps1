# Qwen4-35B-A3B launcher for RTX 4060 8GB (sm_89).
#   -Profile Fast : short window, expert cache + MTP speculative decoding
#   -Profile 1M   : 1048576 window, KV placement tuned for the 8GB card
param(
  [ValidateSet("Fast","1M")] [string]$Profile = "Fast",
  [int]$Ctx = 0,
  [int]$CacheMib = 0,
  [int]$Threads = 12,
  [int]$Ubatch = 0,
  [switch]$NoMtp,
  [switch]$NoKvHost
)
$ErrorActionPreference = "Stop"
$eng  = "D:\llm\llcpp\build-patch\bin\llama-server.exe"
$IQ1  = "D:\llm\models\UD-IQ1_S\Qwen4-35B-A3B-UD-IQ1_S-00001-of-00002.gguf"

if ($Profile -eq "Fast") {
  if (-not $Ctx)     { $Ctx = 32768 }
  if (-not $CacheMib){ $CacheMib = 3072 }
} else {
  if (-not $Ctx)     { $Ctx = 1048576 }
  if (-not $CacheMib){ $CacheMib = 2048 }
  if (-not $Ubatch)  { $Ubatch = 128 }
}

$a = @("-m",$IQ1,"--alias","qwen4-35b","--jinja","-fa","on",
       "-c","$Ctx","-np","1","-ctk","q4_0","-ctv","q4_0",
       "--host","127.0.0.1","--port","8080",
       "-ngl","99","-t","$Threads","--no-context-shift","-lv","5",
       "-cmoe","--moe-cache-mib","$CacheMib","-lm","none")
if ($Ubatch) { $a += @("-ub","$Ubatch") }
if ($NoKvHost -and $Profile -eq "1M") { $a += "-nkvo" }
if (-not $NoMtp) { $a += @("--spec-type","draft-mtp","--spec-draft-n-max","1") }

$desc = "profile={0} ctx={1} cache={2}MiB ub={3} ncmoe=all(-cmoe) kvhost={4} mtp={5}" -f $Profile,$Ctx,$CacheMib,$Ubatch,$NoKvHost,(-not $NoMtp)
Write-Output $desc
Get-Process llama-server -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep -Seconds 3
Start-Process -FilePath $eng -ArgumentList $a -PassThru -WindowStyle Hidden -RedirectStandardOutput "D:\llm\work\serve-$Profile.log" -RedirectStandardError "D:\llm\work\serve-$Profile.err"
for ($i=0; $i -lt 1200; $i++) {
  Start-Sleep -Seconds 1
  try { $null = Invoke-RestMethod -Uri "http://127.0.0.1:8080/health" -TimeoutSec 2; Write-Output "READY"; break } catch {}
}
