# Starts the claude bridge on Windows, then the Swift REPL in Docker.
# Nothing here writes to the cloned repo.

$ErrorActionPreference = "Stop"
# The repo root. The container mounts it, so the path dependency on
# ../../Packages/HealthSemanticCore resolves inside the container too.
$root  = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$here  = $PSScriptRoot
$port  = 8765

# --- bridge ----------------------------------------------------------------
# Ask the bridge what it can do, not merely whether something holds the port. A bridge
# started before VC_SUPABASE_* existed answers on :8765 but cannot read the dataset, and
# silently reusing it surfaces much later as "Supabase not configured" mid-question.
$alive = $false
$hasDataset = $false
try {
    $health = Invoke-RestMethod -Uri "http://127.0.0.1:$port/health" -Method Post `
        -Body '{}' -ContentType 'application/json' -TimeoutSec 3
    $alive = $true
    $hasDataset = [bool]$health.dataset
} catch { }

$wantDataset = [bool]$env:VC_SUPABASE_EMAIL -and [bool]$env:VC_SUPABASE_PASSWORD

if ($alive -and $wantDataset -and -not $hasDataset) {
    Write-Host "A bridge is already running on :$port, but it has no Supabase credentials." -ForegroundColor Yellow
    Write-Host "It was started before VC_SUPABASE_EMAIL/PASSWORD were set, so :person and" -ForegroundColor Yellow
    Write-Host "the dataset source will fail. Close the 'vc-bridge' window, then rerun this." -ForegroundColor Yellow
    return
}

if ($alive) {
    $state = if ($hasDataset) { "dataset ready" } else { "model only, no dataset" }
    Write-Host "bridge already running on :$port ($state)" -ForegroundColor DarkGray
} else {
    Write-Host "starting bridge on :$port ..." -ForegroundColor DarkGray
    Start-Process powershell -ArgumentList @(
        "-NoExit", "-Command",
        "`$host.UI.RawUI.WindowTitle='vc-bridge'; python '$here\bridge\vc_bridge.py'"
    )
    Start-Sleep -Seconds 2
}

# --- REPL ------------------------------------------------------------------
# VC_ENGINE picks who answers: claude (the default: the claude CLI on your subscription),
# openai or anthropic (your own API key, which the BRIDGE reads from OPENAI_API_KEY or
# ANTHROPIC_API_KEY in the shell that started it), or echo (no model at all).
# VC_MODEL names the model. Left unset, the console uses the engine's own default, so a Claude
# model id is never sent to OpenAI by accident. VC_SOURCE picks dataset or generator.
$engine = if ($env:VC_ENGINE) { $env:VC_ENGINE } else { "claude" }
$model  = if ($env:VC_MODEL)  { $env:VC_MODEL }  else { "" }
$source = if ($env:VC_SOURCE) { $env:VC_SOURCE } else { "" }

# No TZ variable needed: day boundaries come from ReferenceClock, which is fixed to
# America/Los_Angeles in the package. This used to require -e TZ=America/Los_Angeles, because
# the resolver read Calendar.current — UTC in the container — and a 7-hour skew silently
# turned "the last 7 days" into 8 days of data. Setting it here would only hide a regression.
docker run -it --rm `
    --add-host=host.docker.internal:host-gateway `
    -v "${root}:/work" `
    -w /work/tools/vc-console `
    -e "VC_BRIDGE_URL=http://host.docker.internal:$port" `
    -e "VC_ENGINE=$engine" `
    -e "VC_MODEL=$model" `
    -e "VC_SOURCE=$source" `
    swift:6.1 swift run vc-console
