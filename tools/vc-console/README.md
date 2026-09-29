# vc-console

A console stand-in for VitalContext's **Chat** tab, so the pipeline can be driven from
Windows. It lives outside the cloned repo and references the Swift package by relative path.
**Nothing here modifies `VitalContext/`.**

## Run

```powershell
.\run.ps1
```

```vs code terminal powershell
.\vc-console\run.ps1
```

Two processes start: a Python bridge on the Windows host (`:8765`), and the Swift REPL in a
Linux container. Close the `vc-bridge` window when you're done.

## What is real and what is substituted

| Stage | Console | iPhone app |
| ----- | ------- | ---------- |
| Resolver | `BaselineSemanticResolver` — **the repo's** | same |
| Data source | `SyntheticSource` — **the repo's** | `HealthKitService` (needs a device) |
| Normalization | `Normalization.apply` — **the repo's** | same |
| Context builder | raw / aggregated / semantic — **the repo's** | same |
| Inference | `claude` CLI via the bridge | on-device Foundation Models |
| Logging | none | Supabase `query_runs` |

Four of the six stages are the teammate's actual code, unmodified. Only the data source and
the model differ, and both differ because the hardware isn't here.

**Runs produced here are not valid experiment data.** A different model on synthetic data
answers a different question than the capstone is measuring. The model identifier
(`claude-cli-bridge/...`) marks these the same way `echo-noop-v0` marks the CI fallback.

## Dataset people (Supabase)

`dataset_metric_day` and `dataset_person` are RLS `for select to authenticated`, so an anon key
alone is refused. The bridge signs in with a real account and carries that JWT — the same thing
the app's authenticated client does. Set these before starting it:

```powershell
$env:VC_SUPABASE_EMAIL    = "you@example.com"
$env:VC_SUPABASE_PASSWORD = "..."
.\run.ps1
```

The host and anon key are read from `VitalContext/frontend/Secrets.xcconfig`, the same file the
app uses. The bridge prints `dataset: signed in OK` on startup, or says plainly why it is off.

Without credentials, `:source generator` still works — the in-package deterministic generator,
no network.

### If the dataset says "not configured"

The bridge reads `VC_SUPABASE_*` once, at startup. A bridge started *before* you set them
answers on `:8765` but cannot read the dataset. `run.ps1` now detects this and tells you to
close the `vc-bridge` window rather than reusing it.

To kill a stray bridge, match on the **command line**, not the process name — depending on how
Python was installed the process may report as `python.exe` or `python3.12`, and filtering by
name silently misses it:

```powershell
Get-CimInstance Win32_Process |
  Where-Object { $_.CommandLine -like "*vc_bridge*" -and $_.Name -like "python*" } |
  ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
```

**The dataset is fixed in the past:** 400 days ending **2026-09-20**, America/Los_Angeles. On
`:source dataset` the resolver resolves relative windows against that date, not the wall clock,
exactly as `PipelineRunner` does. Using today's date instead makes every window land past the
end of the data and come back empty — which reads as an empty database rather than a bug.

## Billing

The bridge shells out to the `claude` CLI, which uses the Claude Code **subscription**.
`ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN` and `ANTHROPIC_BASE_URL` are stripped from the
subprocess environment on every call, so a stray key cannot silently switch this to metered
pay-per-token API billing.

## Commands

```
:condition baseline|semantic        model-drives-tool vs the layer   (app parity)
:strategy raw|factPack              the app's two context arms       (app parity)
:source dataset|generator           Supabase dataset vs in-package generator
:person VC-001                      which dataset person to serve    (app parity)
:persons                            list the dataset people
:arm A2|A3|A4                       daily / semantic / full representation
:section <name> on|off              ablate one fact-pack section
:gating                             toggle coverage gating (off = the naive failure)
:budget <tokens>                    set the fact-pack token budget
:engine echo|claude                 swap the inference engine
:model <id>                         pick the claude model
:seed <n>                           reseed the synthetic data
:outlier / :weighted                toggle the 2 experimental normalization rules
:inspect                            toggle the inspector
:new                                new chat (clears the conversation anchor)
:turns                              list this chat's turns
:q                                  quit
```

`:engine echo` is the honest baseline — it shows the exact context string the on-device model
would receive, with no substitute model involved at all.

## Try

```
what were my steps last week?
is my resting heart rate higher than the week before?
how much did I sleep over the past 30 days?
what about my HRV?
compare that to the previous week      <- inherits the metric from the turn above
```

Abstain only happens with no prior turn to inherit from, so it needs a fresh chat:

```
:new
how am I doing?                        <- no metric named, nothing to inherit -> abstains
```

Worth knowing: once a chat has a metric-bearing turn, a vague follow-up like "how am I
doing?" does **not** abstain — it silently inherits the anchor metric and answers about that.
`confidence` drops to 0.75 and `inheritedMetricFromContext` is true, which is the only signal
that it guessed.

Flip `:strategy raw` and ask the same comparison question to watch the token count jump and
the precomputed difference disappear — that contrast is the experiment's whole point.

## Not covered

The **baseline condition** (`RunCondition.baseline`), where the model drives the
`queryHealthData` tool itself, is not implemented here — it needs Foundation Models'
tool-calling. The console always runs the `semantic` condition.

## Run the repo's own tests

```powershell
docker run --rm -v "C:\Users\bryce\Desktop\VitalContext:/work" `
  -w /work/VitalContext/Packages/HealthSemanticCore swift:6.1 `
  swift test --scratch-path /work/vc-console/.build-repo-tests
```
