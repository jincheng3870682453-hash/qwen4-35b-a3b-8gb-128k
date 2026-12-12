param([string]$Out = "D:\llm\work\scan10.csv")
$ErrorActionPreference = "Continue"
$py    = "C:\Users\38706\AppData\Local\Microsoft\WindowsApps\python.exe"
$bench = "D:\llm\work\bench2.py"
$IQ1   = "D:\llm\models\UD-IQ1_S\Qwen4-35B-A3B-UD-IQ1_S-00001-of-00002.gguf"
$eng   = "D:\llm\llcpp\build-patch\bin\llama-server.exe"

# -ncmoe N keeps the MoE weights of the FIRST N layers on the CPU.
# blk.40 is the MTP block, so -ncmoe 39 leaves the MTP layer's experts in VRAM.
$cfgs = @(
  @{ tag="nc39_c3584"; ctx="32768"; extra=@("-ncmoe","39","--moe-cache-mib","3584","-lm","none") },
  @{ tag="nc39_c4096"; ctx="32768"; extra=@("-ncmoe","39","--moe-cache-mib","4096","-lm","none") },
  @{ tag="nc30_c3072"; ctx="32768"; extra=@("-ncmoe","30","--moe-cache-mib","3072","-lm","none") },
  @{ tag="nc20_c2560"; ctx="32768"; extra=@("-ncmoe","20","--moe-cache-mib","2560","-lm","none") },
  @{ tag="nc39_c3584_64k"; ctx="65536"; extra=@("-ncmoe","39","--moe-cache-mib","3584","-lm","none") },
  @{ tag="nc39_c3584_nomtp"; ctx="32768"; mtp=0; extra=@("-ncmoe","39","--moe-cache-mib","3584","-lm","none") }
)

if (Test-Path $Out) { Remove-Item $Out }
foreach ($c in $cfgs) {
  Get-Process llama-server -ErrorAction SilentlyContinue | Stop-Process -Force
  Start-Sleep -Seconds 4
  $a = @("-m","$IQ1","--alias","qwen4-35b","--jinja","-fa","on","-c",$c.ctx,"-np","1",
         "-ctk","q4_0","-ctv","q4_0","--host","127.0.0.1","--port","8080",
         "-ngl","99","-t","12","--no-context-shift","-lv","5")
  if ($c.mtp -ne 0) { $a += @("--spec-type","draft-mtp","--spec-draft-n-max","1") }
  $a += $c.extra
  $err = "D:\llm\work\sc10-$($c.tag).err"
  $p = Start-Process -FilePath $eng -PassThru -NoNewWindow -RedirectStandardOutput "D:\llm\work\sc10-$($c.tag).log" -RedirectStandardError $err -ArgumentList $a
  $up = $false
  for ($i=0; $i -lt 1200; $i++) { Start-Sleep -Seconds 1; try { $null = Invoke-RestMethod -Uri "http://127.0.0.1:8080/health" -TimeoutSec 2; $up=$true; break } catch {}; if ($p.HasExited) { break } }
  if (-not $up) {
    "{0}	FAILED_START" -f $c.tag | Tee-Object -FilePath $Out -Append
    if (-not $p.HasExited) { $p.Kill() }
    Start-Sleep -Seconds 3
    continue
  }
  $r = (& $py $bench 1200 2 2 2>&1 | Out-String).Trim() -replace "`r?`n"," ; "
  $gpu = (nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader)
  "{0}	ctx={1}	{2}	GPU={3}" -f $c.tag, $c.ctx, $r, $gpu | Tee-Object -FilePath $Out -Append
  if (-not $p.HasExited) { $p.Kill() }
  Start-Sleep -Seconds 5
}
Get-Process llama-server -ErrorAction SilentlyContinue | Stop-Process -Force
"DONE-SCAN10"
