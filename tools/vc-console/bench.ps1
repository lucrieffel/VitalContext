# Runs the benchmark non-interactively and writes a results file.
#
#   .\vc-console\bench.ps1                          # A4, echo engine, dry run
#   .\vc-console\bench.ps1 -Engine claude           # a real scored pass
#   .\vc-console\bench.ps1 -Engine openai -Model <id>   # your own API key, via the bridge
#   .\vc-console\bench.ps1 -Arm A2 -Out a2.json     # another arm
#   .\vc-console\bench.ps1 -Cases db -Push          # and upsert into query_runs
#
# Needs the bridge running with Supabase credentials (see run.ps1).
#
# Values are passed through to the binary verbatim and it REFUSES one it does not recognise,
# rather than dropping it and running the default under the wrong label. So -Condition is
# "semantic" or "baseline", and -Strategy is "raw" or "factPack" with that capital P.

param(
    [string]$Cases     = "benchmark/VitalContext_Benchmark_Terminal_v1_2.yaml",
    [string]$Out       = "results.json",
    [string]$Arm       = "A4",
    [string]$Condition = "semantic",
    [string]$Strategy  = "",
    [string]$Source    = "dataset",
    [string]$Engine    = "echo",
    # Empty means the engine's own default, which the console knows and this script does not.
    [string]$Model     = "",
    # Upserts the finished runs into query_runs. Three documents described this flag before it
    # existed, so -Push was silently ignored as an unknown parameter... except that PowerShell
    # rejects an unknown parameter, so the whole run failed instead. Either way nothing pushed.
    [switch]$Push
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

# Probe /benchmark, and distinguish the three ways it can fail. They have different fixes, and
# reporting the wrong one sends you off hunting the wrong problem:
#   no connection      -> no bridge is running
#   no 'cases' key     -> a bridge older than the runner, which answers unknown routes with
#                         the model and returns well-formed prose with no error field
#   an 'error' key     -> the route works; the cases file could not be read or parsed
# "db" is a sentinel, not a path: it reads the team's 24 official questions out of
# benchmark_questions in Supabase. The probe has to use the same route the runner will.
$fromDb = $Cases -eq 'db'
$probeUri  = if ($fromDb) { "http://127.0.0.1:$port/benchmark_cases" } else { "http://127.0.0.1:$port/benchmark" }
$probeBody = if ($fromDb) { '{}' } else { (@{ path = $Cases } | ConvertTo-Json) }

$probe = $null
$reachable = $false
try {
    $probe = Invoke-RestMethod -Uri $probeUri -Method Post `
        -Body $probeBody -ContentType 'application/json' -TimeoutSec 30
    $reachable = $true
} catch {
    # A refused connection is different from an HTTP error reply.
    $reachable = $_.Exception.Response -ne $null
}

if (-not $reachable) {
    Write-Host "No bridge is listening on :$port." -ForegroundColor Yellow
    Write-Host "Start one first:" -ForegroundColor Yellow
    Write-Host "  `$env:VC_SUPABASE_EMAIL    = '...'" -ForegroundColor Yellow
    Write-Host "  `$env:VC_SUPABASE_PASSWORD = '...'" -ForegroundColor Yellow
    Write-Host "  .\run.ps1      # then :q once it says 'dataset: signed in OK'" -ForegroundColor Yellow
    return
}
if ($probe.error) {
    if ($fromDb) {
        Write-Host "The bridge could not read benchmark_questions from Supabase:" -ForegroundColor Red
        Write-Host "  $($probe.error)" -ForegroundColor Red
        Write-Host "Check the bridge window says 'dataset: signed in OK'." -ForegroundColor DarkGray
    } else {
        Write-Host "The bridge could not load the cases file:" -ForegroundColor Red
        Write-Host "  $($probe.error)" -ForegroundColor Red
        Write-Host "Paths are relative to $PSScriptRoot. Use -Cases db for the official 24." -ForegroundColor DarkGray
        Write-Host "Available case files:" -ForegroundColor DarkGray
        Get-ChildItem $PSScriptRoot -Recurse -Filter "*.yaml" -ErrorAction SilentlyContinue |
            Where-Object { $_.FullName -notmatch '\\\.build' -and $_.Name -ne 'blocked.yaml' } |
            ForEach-Object { Write-Host ("  " + $_.FullName.Substring($PSScriptRoot.Length + 1)) -ForegroundColor DarkGray }
    }
    return
}
if ($null -eq $probe.PSObject.Properties['cases']) {
    Write-Host "The bridge on :$port does not serve /benchmark - it predates the runner." -ForegroundColor Yellow
    Write-Host "Close the 'vc-bridge' window and rerun run.ps1 to pick up the new code." -ForegroundColor Yellow
    return
}
Write-Host "bridge ok - $($probe.cases.Count) cases loaded" -ForegroundColor DarkGray

# --- run ----------------------------------------------------------------------
$flags = @("--bench", $Cases, "--out", $Out, "--arm", $Arm, "--condition", $Condition,
           "--source", $Source, "--engine", $Engine)
if ($Model)    { $flags += @("--model", $Model) }
if ($Strategy) { $flags += @("--strategy", $Strategy) }
if ($Push)     { $flags += "--push" }

# When the run fails, the results file from the LAST run is still sitting there - results.json
# is committed - so "Results: ..." pointed at a stale file and read as success. Remember what
# was there, and only claim a result that this run actually wrote.
$resultPath = Join-Path $PSScriptRoot $Out
$before = if (Test-Path $resultPath) { (Get-Item $resultPath).LastWriteTimeUtc } else { $null }

# No TZ variable: day boundaries come from ReferenceClock, fixed to America/Los_Angeles in the
# package. Setting TZ here would mask a regression rather than prevent one.
docker run --rm `
    --add-host=host.docker.internal:host-gateway `
    -v "${root}:/work" `
    -w /work/tools/vc-console `
    -e "VC_BRIDGE_URL=http://host.docker.internal:$port" `
    swift:6.1 swift run vc-console @flags

# The runner's own exit code, which this used to discard entirely: a build failure, a bad flag,
# an unreachable bridge and a failed push all printed the same green line.
$code = $LASTEXITCODE

$wrote = (Test-Path $resultPath) -and
         ($null -eq $before -or (Get-Item $resultPath).LastWriteTimeUtc -gt $before)

if ($code -ne 0) {
    Write-Host "`nThe run failed (exit $code)." -ForegroundColor Red
    if (-not $wrote -and (Test-Path $resultPath)) {
        Write-Host "$resultPath is from an EARLIER run - this one wrote nothing." -ForegroundColor Yellow
    }
    exit $code
}

if ($wrote) {
    Write-Host "`nResults: $resultPath" -ForegroundColor Green
} else {
    Write-Host "`nThe runner reported success but wrote no results file." -ForegroundColor Yellow
    exit 1
}
