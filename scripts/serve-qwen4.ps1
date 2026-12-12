# Qwen4-35B-A3B launcher for RTX 4060 8GB (sm_89).
#   -Profile Fast : 32K/64K window, expert VRAM cache + MTP self-speculation
#                   measured 92.7 t/s @32K / 94.7 t/s @64K on this machine
#   -Profile 1M   : 1048576 window, main KV in host RAM, sparse indexer + recurrent
#                   state kept in VRAM
#                   measured 42.5 / 43.5 / 43.6 t/s (speed decays as the context fills)
param(
  [ValidateSet("Fast","1M")] [string]$Profile = "Fast",
  [int]$Ctx = 0,
  [int]$CacheMib = 0,
  [int]$Threads = 12,
  [int]$Ubatch = 0,
  [switch]$NoMtp,
  [switch]$KvOnGpu
)
$ErrorActionPreference = "Stop"
$eng  = "D:\llm\llcpp\build-patch\bin\llama-server.exe"
$IQ1  = "D:\llm\models\UD-IQ1_S\Qwen4-35B-A3B-UD-IQ1_S-00001-of-00002.gguf"

if ($Profile -eq "Fast") {
  if (-not $Ctx)     { $Ctx = 32768 }
  if (-not $CacheMib){ $CacheMib = 4096 }
} else {
  if (-not $Ctx)     { $Ctx = 1048576 }
  if (-not $CacheMib){ $CacheMib = 2048 }
  if (-not $Ubatch)  { $Ubatch = 128 }
}

$a = @("-m",$IQ1,"--alias","qwen4-35b","--jinja","-fa","on",
       "-c","$Ctx","-np","1","-ctk","q4_0","-ctv","q4_0",
       "--host","127.0.0.1","--port","8080",
       "-ngl","99","-t","$Threads","--no-context-shift","-lv","5","-ctxcp","0")

if ($Profile -eq "Fast") {
  # -ncmoe 39 keeps the MTP draft block (blk.40) experts on the GPU.
  # Without it the draft block falls back to the CPU and MTP costs more than it saves
  # (84.3 -> 92.7 t/s measured, see docs/1M-SPEED.zh-CN.md section 3).
  $a += @("-ncmoe","39","--moe-cache-mib","$CacheMib","-lm","none")
} else {
  $a += @("-cmoe","--moe-cache-mib","$CacheMib","-lm","none")
}
if ($Ubatch) { $a += @("-ub","$Ubatch") }

if ($Profile -eq "1M" -and -not $KvOnGpu) {
  # Main KV -> host RAM (-nkvo) frees 5760 MiB of VRAM, but the sparse indexer
  # follows it to host RAM and the per-token index scan collapses to 1.8 t/s.
  # LLAMA_IDX_KV_VRAM=1 keeps only the indexer KV on the GPU (local patch).
  #
  # The 41-layer hybrid stack also has a recurrent state cache that reuses the
  # same offload flag: with -nkvo it lands in host RAM too and every token pays
  # hundreds of CPU<->GPU synchronisations (sched split count 42 -> 226).
  # LLAMA_RS_CACHE_VRAM=1 pins that state on the GPU: 64K 25 -> 57 t/s,
  # 1M 24 -> 43 t/s (local patch, docs/1M-SPEED.zh-CN.md section 4.2).
  $a += "-nkvo"
  $env:LLAMA_IDX_KV_VRAM = "1"
  $env:LLAMA_RS_CACHE_VRAM = "1"
}
if (-not $NoMtp) { $a += @("--spec-type","draft-mtp","--spec-draft-n-max","1") }

$desc = "profile={0} ctx={1} cache={2}MiB ub={3} kv={4} mtp={5}" -f $Profile,$Ctx,$CacheMib,$Ubatch,$(if ($Profile -eq "1M" -and -not $KvOnGpu) { "host+indexer-vram" } else { "vram" }),(-not $NoMtp)
Write-Output $desc
Get-Process llama-server -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Sleep -Seconds 3
Start-Process -FilePath $eng -ArgumentList $a -PassThru -WindowStyle Hidden -RedirectStandardOutput "D:\llm\work\serve-$Profile.log" -RedirectStandardError "D:\llm\work\serve-$Profile.err"
for ($i=0; $i -lt 1200; $i++) {
  Start-Sleep -Seconds 1
  try { $null = Invoke-RestMethod -Uri "http://127.0.0.1:8080/health" -TimeoutSec 2; Write-Output "READY"; break } catch {}
}
