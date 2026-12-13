# vc-console

A terminal stand-in for the chat screen of the VitalContext iPhone app (its **Ask** tab), plus
the benchmark runner. It drives the real pipeline on a machine where the iOS app cannot run.

**The two launch scripts are PowerShell.** `run.ps1` and `bench.ps1` are written for Windows
PowerShell, and the commands in this document use them. The console itself is a Swift program
that builds and runs in a `swift:6.1` Linux container, and the bridge is plain Python, so
neither is tied to Windows. [GETTING_STARTED.md](../../GETTING_STARTED.md) has the commands for
macOS and Linux. Swift runs in a container because the Windows Swift toolchain needs Visual
Studio.

## Run

```powershell
cd <your clone>\tools\vc-console

$env:VC_SUPABASE_EMAIL    = "you@example.com"
$env:VC_SUPABASE_PASSWORD = "..."

.\run.ps1
```

Two processes start: a Python bridge on the host (`:8765`) and the Swift REPL in the
container. Wait for `dataset: signed in OK`. Close the `vc-bridge` window when you are done.

For the benchmark runner, see [`benchmark\README.md`](benchmark/README.md).

Needs **Docker Desktop running**, **Python 3** with `pyyaml`, a model engine (the **`claude`
CLI** signed in is the default; see [Engines and billing](#engines-and-billing) for the
others), and `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned` once per machine.

## What is real and what is substituted

| Stage | Console | iPhone app |
| --- | --- | --- |
| Resolver | `BaselineSemanticResolver` — **the package's** | same |
| Data source | Supabase `dataset_*` via the bridge | `HealthKitService`, or the same dataset |
| Normalization | `Normalization.apply` — **the package's** | same |
| Context builder | `raw` / `factPack` — **the package's** | same |
| Inference | `claude` CLI, or the OpenAI or Anthropic API, via the bridge | on-device Foundation Models |
| Logging | `query_runs`, with `-Push` | `query_runs` |

Only the model differs by necessity — Foundation Models is on-device only. Everything else is
the same code the app runs, which is the point: the evaluation compares two models, each with
and without the semantic layer, and the console and the app each run one model's half of that
comparison, so they must not drift.

**A console run is not an on-device measurement.** The model identifier
(`claude-cli-bridge/...`, `openai-api-bridge/...` or `anthropic-api-bridge/...`) marks these
rows the same way `echo-noop-v0` marks the CI fallback.

## Commands

```text
:condition baseline|semantic        model-drives-tool vs the layer
:strategy raw|factPack              the app's two context strategies
:source dataset|generator           Supabase dataset vs in-package generator
:person VC-001                      which dataset person to serve
:persons                            list the dataset people
:clock dataset|now                  the dataset's last day as today, or the real clock
:weeks calendar-mon|calendar-sun|rolling-7      what "last week" means
:months calendar|rolling-4-weeks|rolling-30     what "last month" means
:years calendar|rolling-52-weeks|rolling-365    what "last year" means
:guardrail refuse-only|report-stated  decline a medical judgment, or report what it states
:tool-calls <2-40>                  data requests the no-layer condition may make
:arm A2|A3|A4                       daily / semantic / full representation
:section <name> on|off              switch one fact-pack section off or on
:gating                             toggle coverage gating (off = the naive failure)
:budget <tokens>                    set the fact-pack token budget
:engine echo|claude|openai|anthropic  who answers (see Engines and billing)
:model <id>                         pick the model
:seed <n>                           reseed the in-package generator
:weighted / :outlier                toggle dailyWeightedMean / outlierFlagging
:inspect                            toggle the inspector
:new                                new chat (clears the conversation anchor)
:turns                              list this chat's turns
:settings                           show the current configuration
:q                                  quit
```

`:condition baseline` is the comparison with no semantic layer: the model is given a tool that
returns daily values and works out the answer itself. `:condition semantic` is the layer.

`:arm` picks how much of the fact pack the model is shown. `A2` is daily rows only, which the
model has to count and average itself. `A3` is the primary, comparison, grouping and coverage
sections. `A4`, the default, is the whole pack. The benchmark runner also accepts `DEGRADED`:
the whole pack without the comparison and baseline evidence, and with a lower minimum for a
trend.

The `:weeks`, `:months`, `:years` and `:guardrail` settings change answers, so a run that leaves
their defaults is not comparable with one that keeps them.
[`docs/PeriodBasisSpec.md`](../../docs/PeriodBasisSpec.md) has the period rules.

## Two things that will bite you

**The dataset is fixed in the past.** 400 days ending **2026-09-20**, America/Los_Angeles.
`:clock dataset` (the default) resolves relative windows against that date. On `:clock now`
every window lands past the end of the data and comes back empty, which reads as an empty
database rather than a misconfiguration. The banner always shows which is in force.

**The bridge reads credentials once, at startup.** A bridge started before you set
`VC_SUPABASE_*` answers on the port but cannot read the dataset. `run.ps1` and `bench.ps1`
both detect that and tell you to restart it rather than failing later mid-question.

One setting is worth knowing about as well. An average is the mean of the daily values:
`dailyWeightedMean` is on by default, here and in the package, so "average daily steps" is each
recorded day's total divided by the number of those days. That is how the benchmark's expected
figures are computed. `:weighted` switches to the sample-weighted mean, which counts a fully
worn day more than a partly worn one. The difference is real, not a rounding one, so do not
compare runs across the two.

## Engines and billing

`:engine` in the REPL, `--engine` on a benchmark run, and the `VC_ENGINE` variable all choose
who answers.

| Engine | What runs | What it needs | What you pay |
| --- | --- | --- | --- |
| `claude` (default) | the `claude` CLI, on the host | the CLI installed and signed in | your Claude subscription |
| `anthropic` | the Anthropic API | `pip install anthropic`, and `ANTHROPIC_API_KEY` or an `ant auth login` profile | per token |
| `openai` | the OpenAI API | `pip install openai`, `OPENAI_API_KEY`, and a model named with `VC_MODEL` or `--model` | per token |
| `echo` | nothing | nothing | nothing |

Keys are read by the **bridge**, from the environment of the shell that started it. They are
never written to a file in the repo, never sent to the console, and never printed. Set the
variable first, then start the bridge; a bridge that is already running has to be restarted
to see it.

```powershell
$env:OPENAI_API_KEY = "..."      # or $env:ANTHROPIC_API_KEY
$env:VC_ENGINE      = "openai"   # or "anthropic"
$env:VC_MODEL       = "<a chat model your account can use>"
.\run.ps1
```

The `anthropic` engine defaults to `claude-opus-5-5`. The `openai` engine has no default
model, so name one. `OPENAI_BASE_URL` points it at any OpenAI-compatible server.

The API engines run only when asked for; nothing falls back to them. On the `claude` engine,
`ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN` and `ANTHROPIC_BASE_URL` are stripped from the
CLI's environment on every call, so a key in your shell cannot move a subscription run onto
metered billing.

The team's evaluation used the `claude` engine only. The two API engines were added
afterwards and were tested against a local mock of each vendor's API, with the real SDKs,
not against the live services.

Expect 7–12s per call on the CLI; the baseline arm spends several per question.

## Who can reach the bridge

The bridge has no login. Anyone who can send it a request can spend your model subscription or
API key and read the dataset through its signed-in session, so by default it serves this machine
only:

- It listens on `127.0.0.1`. Docker Desktop (Windows and macOS) delivers the container's request
  for `host.docker.internal` to the host's loopback, so the console still reaches it. This was
  checked on Windows.
- It refuses a request that carries an `Origin` header, that addresses it by an unexpected
  `Host`, or that is not sent as `application/json`. Those three checks stop a web page open in
  your browser from driving it.

Docker Engine on Linux does not forward `host.docker.internal` to the host's loopback. Run the
console container with `--network host` and `VC_BRIDGE_URL=http://127.0.0.1:8765`, or start the
bridge with `VC_BRIDGE_BIND` set to the `docker0` address and `VC_BRIDGE_ALLOW` set to that
network (`172.17.0.1` and `172.17.0.0/16` unless you changed them). `VC_BRIDGE_HOSTS` adds names
the `Host` check accepts. The Linux forms follow from the code and were not run by the team.

Do not run the bridge on a machine other people log in to: every local user can reach loopback.

## Layout

```text
tools/vc-console/
  Sources/VCConsole/      the REPL, the shared pipeline, and the benchmark runner
  bridge/vc_bridge.py     Supabase reads and the model engines, on the host
  run.ps1                 interactive
  bench.ps1               a benchmark pass
  benchmark/              cases, blocked markers, compare.py, and the runner guide
```

The Swift package is a path dependency on `..\..\Packages\HealthSemanticCore`, so the console
always exercises the code on the branch it is checked out with. There is no second copy.
