# Runs the benchmark non-interactively and writes a results file.
#
#   .\vc-console\bench.ps1                          # A4, echo engine, dry run
#   .\vc-console\bench.ps1 -Engine claude           # a real scored pass
#   .\vc-console\bench.ps1 -Arm A2 -Out a2.json     # another arm
#
# Needs the bridge running with Supabase credentials (see run.ps1).

param(
    [string]$Cases     = "benchmark/VitalContext_Benchmark_Terminal_v1_2.yaml",
    [string]$Out       = "results.json",
    [string]$Arm       = "A4",
    [string]$Condition = "semantic",
    [string]$Strategy  = "",
    [string]$Source    = "dataset",
    [string]$Engine    = "echo",
    [string]$Model     = "claude-haiku-4-5-20251001"
)

$ErrorActionPreference = "Stop"
# The repo root, mounted into the container so the package path dependency resolves.
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$port = 8765

# --- the bridge must be up, and must be able to read the dataset ---------------
try {
    $health = Invoke-RestMethod -Uri "http://127.0.0.1:$port/health" -Method Post `
        -Body '{}' -ContentType 'application/json' -TimeoutSec 3
} catch {
    Write-Host "No bridge on :$port. Start one first:" -ForegroundColor Yellow
    Write-Host "  `$env:VC_SUPABASE_EMAIL    = '...'" -ForegroundColor Yellow
    Write-Host "  `$env:VC_SUPABASE_PASSWORD = '...'" -ForegroundColor Yellow
    Write-Host "  .\vc-console\run.ps1" -ForegroundColor Yellow
    return
}

if ($Source -eq "dataset" -and -not $health.dataset) {
    Write-Host "The bridge is running but cannot read the dataset." -ForegroundColor Yellow
    Write-Host "It was started before VC_SUPABASE_EMAIL/PASSWORD were set." -ForegroundColor Yellow
    Write-Host "Close the 'vc-bridge' window, set them, and rerun run.ps1." -ForegroundColor Yellow
    return
}

# The bridge also needs the /benchmark route, which older bridges do not have.
#
# The probe checks for a 'cases' key rather than just the absence of an error: a bridge from
# before the runner existed answers every unknown route with the model, returning a perfectly
# well-formed prose object with no error field. Checking for error alone passed, and the run
# then failed later with "no cases found" after spending a model call.
$probe = $null
try {
    $probe = Invoke-RestMethod -Uri "http://127.0.0.1:$port/benchmark" -Method Post `
        -Body (@{ path = $Cases } | ConvertTo-Json) -ContentType 'application/json' -TimeoutSec 30
} catch { }

if ($null -eq $probe -or $null -eq $probe.PSObject.Properties['cases']) {
    Write-Host "The running bridge does not serve /benchmark - it predates the runner." -ForegroundColor Yellow
    Write-Host "Close the 'vc-bridge' window and rerun run.ps1 to pick up the new code." -ForegroundColor Yellow
    return
}
if ($probe.error) {
    Write-Host "Could not load the cases: $($probe.error)" -ForegroundColor Red
    return
}
Write-Host "bridge ok - $($probe.cases.Count) cases loaded" -ForegroundColor DarkGray

# --- run ----------------------------------------------------------------------
$flags = @("--bench", $Cases, "--out", $Out, "--arm", $Arm, "--condition", $Condition,
           "--source", $Source, "--engine", $Engine, "--model", $Model)
if ($Strategy) { $flags += @("--strategy", $Strategy) }

# No TZ variable: day boundaries come from ReferenceClock, fixed to America/Los_Angeles in the
# package. Setting TZ here would mask a regression rather than prevent one.
docker run --rm `
    --add-host=host.docker.internal:host-gateway `
    -v "${root}:/work" `
    -w /work/tools/vc-console `
    -e "VC_BRIDGE_URL=http://host.docker.internal:$port" `
    swift:6.1 swift run vc-console @flags

$resultPath = Join-Path $PSScriptRoot $Out
if (Test-Path $resultPath) {
    Write-Host "`nResults: $resultPath" -ForegroundColor Green
}
