# vc-console

A terminal stand-in for VitalContext's **Chat** tab, plus the benchmark runner. It drives the
real pipeline from Windows, where the iOS app cannot run.

**Windows and PowerShell only.** Swift builds in a `swift:6.1` Linux container, because the
Windows Swift toolchain needs Visual Studio.

## Run

```powershell
cd C:\Users\bryce\Desktop\VitalContext\VitalContext\tools\vc-console

$env:VC_SUPABASE_EMAIL    = "you@example.com"
$env:VC_SUPABASE_PASSWORD = "..."

.\run.ps1
```

Two processes start: a Python bridge on the Windows host (`:8765`) and the Swift REPL in the
container. Wait for `dataset: signed in OK`. Close the `vc-bridge` window when you are done.

For the benchmark runner, see [`benchmark\README.md`](benchmark/README.md).

Needs **Docker Desktop running**, the **`claude` CLI** signed in, **Python 3** with `pyyaml`,
and `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned` once per machine.

## What is real and what is substituted

| Stage | Console | iPhone app |
| --- | --- | --- |
| Resolver | `BaselineSemanticResolver` — **the package's** | same |
| Data source | Supabase `dataset_*` via the bridge | `HealthKitService`, or the same dataset |
| Normalization | `Normalization.apply` — **the package's** | same |
| Context builder | `raw` / `factPack` — **the package's** | same |
| Inference | `claude` CLI via the bridge | on-device Foundation Models |
| Logging | `query_runs`, with `-Push` | `query_runs` |

Only the model differs by necessity — Foundation Models is on-device only. Everything else is
the same code the app runs, which is the point: the console and the app are two cells of the
same 2×2, so they must not drift.

**A console run is not an on-device measurement.** The model identifier
(`claude-cli-bridge/...`) marks these rows the same way `echo-noop-v0` marks the CI fallback.

## Commands

```
:condition baseline|semantic        model-drives-tool vs the layer
:strategy raw|factPack              the app's two context arms
:source dataset|generator           Supabase dataset vs in-package generator
:person VC-001                      which dataset person to serve
:persons                            list the dataset people
:clock dataset|now                  the dataset's last day as today, or the real clock
:arm A2|A3|A4                       daily / semantic / full representation
:section <name> on|off              ablate one fact-pack section
:gating                             toggle coverage gating (off = the naive failure)
:budget <tokens>                    set the fact-pack token budget
:engine echo|claude                 swap the inference engine
:model <id>                         pick the claude model
:weighted / :outlier                toggle dailyWeightedMean / outlierFlagging
:inspect                            toggle the inspector
:new                                new chat (clears the conversation anchor)
:turns                              list this chat's turns
:q                                  quit
```

## Two things that will bite you

**The dataset is fixed in the past.** 400 days ending **2026-09-20**, America/Los_Angeles.
`:clock dataset` (the default) resolves relative windows against that date. On `:clock now`
every window lands past the end of the data and comes back empty, which reads as an empty
database rather than a misconfiguration. The banner always shows which is in force.

**The console averages differently from the package default.** `dailyWeightedMean` is ON
here: "average daily steps" is each recorded day's total divided by the number of those days.
The package still defaults to sample weighting, which counts a fully worn day more than a
partly worn one — a real difference, not a rounding one (VC-005's 28-day steps are 5,746 one
way and 5,245 the other, and the benchmark key is the latter). `:weighted` toggles it.

**The bridge reads credentials once, at startup.** A bridge started before you set
`VC_SUPABASE_*` answers on the port but cannot read the dataset. `run.ps1` and `bench.ps1`
both detect that and tell you to restart it rather than failing later mid-question.

## Billing

The bridge shells out to the `claude` CLI, which uses your Claude Code **subscription**.
`ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN` and `ANTHROPIC_BASE_URL` are stripped from the
subprocess on every call, so a stray key cannot silently switch this to metered API billing.
Expect 7–12s per call; the baseline arm spends several per question.

## Layout

```
tools/vc-console/
  Sources/VCConsole/      the REPL, the shared pipeline, and the benchmark runner
  bridge/vc_bridge.py     Supabase reads and the claude CLI, on the Windows host
  run.ps1                 interactive
  bench.ps1               a benchmark pass
  benchmark/              cases, blocked markers, compare.py, and the runner guide
```

The Swift package is a path dependency on `..\..\Packages\HealthSemanticCore`, so the console
always exercises the code on the branch it is checked out with. There is no second copy.
