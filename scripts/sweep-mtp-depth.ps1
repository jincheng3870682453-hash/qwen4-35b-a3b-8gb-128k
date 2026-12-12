param([string]$Out = "D:\llm\work\scan14.csv")
$ErrorActionPreference = "Continue"
$py    = "C:\Users\38706\AppData\Local\Microsoft\WindowsApps\python.exe"
$bench = "D:\llm\work\bench2.py"
$IQ1   = "D:\llm\models\UD-IQ1_S\Qwen4-35B-A3B-UD-IQ1_S-00001-of-00002.gguf"
$eng   = "D:\llm\llcpp\build-patch\bin\llama-server.exe"

# Break-100 attempt: deepen the MTP draft. Same recipe as the final matrix,
# only --spec-draft-n-max changes. IQ1_S ships ONE MTP head
# (qwen4exp.nextn_predict_layers = 1); the engine can still feed that head
# its own output, so n_max > 1 produces longer drafts.
$cfgs = @(
  @{ tag="c64k_nmax2"; ctx="65536"; nmax="2" },
  @{ tag="c32k_nmax2"; ctx="32768"; nmax="2" },
  @{ tag="c64k_nmax3"; ctx="65536"; nmax="3" },
  @{ tag="c32k_nmax3"; ctx="32768"; nmax="3" }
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
  $err = "D:\llm\work\sc14-$($c.tag).err"
  $p = Start-Process -FilePath $eng -PassThru -NoNewWindow -RedirectStandardOutput "D:\llm\work\sc14-$($c.tag).log" -RedirectStandardError $err -ArgumentList $a
  $up = $false
  for ($i=0; $i -lt 1200; $i++) { Start-Sleep -Seconds 1; try { $null = Invoke-RestMethod -Uri "http://127.0.0.1:8080/health" -TimeoutSec 2; $up=$true; break } catch {}; if ($p.HasExited) { break } }
  if (-not $up) {
    "{0}`tFAILED_START" -f $c.tag | Tee-Object -FilePath $Out -Append
    $fail = (Get-Content $err -ErrorAction SilentlyContinue | Select-String -Pattern "error|Error|failed|not enough|out of memory|CUDA" | Select-Object -Last 5 | ForEach-Object { ($_.Line -replace "^\d+\.\d+\.\d+\.\d+\s+","") -replace "\s+"," " }) -join " ;; "
    "ERR`t{0}`t{1}" -f $c.tag, $fail | Tee-Object -FilePath $Out -Append
    if (-not $p.HasExited) { $p.Kill() }
    continue
  }
  $r = (& $py $bench 3000 2 2 2>&1 | Out-String).Trim() -replace "`r?`n"," ; "
  $gpu = (nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader)
  "{0}`tctx={1}`tnmax={2}`t{3}`tGPU={4}" -f $c.tag, $c.ctx, $c.nmax, $r, $gpu | Tee-Object -FilePath $Out -Append
  $acc = (Get-Content $err -ErrorAction SilentlyContinue | Select-String -Pattern "draft acceptance" | Select-Object -Last 1 | ForEach-Object { ($_.Line -replace "^\d+\.\d+\.\d+\.\d+\s+","") -replace "\s+"," " })
  if ($acc) { "ACC`t{0}`t{1}" -f $c.tag, $acc | Tee-Object -FilePath $Out -Append }
  if (-not $p.HasExited) { $p.Kill() }
  Start-Sleep -Seconds 5
}
Get-Process llama-server -ErrorAction SilentlyContinue | Stop-Process -Force
"DONE-SCAN14"
