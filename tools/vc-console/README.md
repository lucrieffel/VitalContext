# vc-console

A terminal stand-in for VitalContext's **Chat** tab, plus the benchmark runner. It drives the
real pipeline from Windows, where the iOS app cannot run.

**Windows and PowerShell only.** Swift builds in a `swift:6.1` Linux container, because the
Windows Swift toolchain needs Visual Studio.

## Run

```powershell
cd <your clone>\tools\vc-console

$env:VC_SUPABASE_EMAIL    = "you@example.com"
$env:VC_SUPABASE_PASSWORD = "..."

.\run.ps1
```

Two processes start: a Python bridge on the Windows host (`:8765`) and the Swift REPL in the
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
the same code the app runs, which is the point: the console and the app are two cells of the
same 2×2, so they must not drift.

**A console run is not an on-device measurement.** The model identifier
(`claude-cli-bridge/...`, `openai-api-bridge/...` or `anthropic-api-bridge/...`) marks these
rows the same way `echo-noop-v0` marks the CI fallback.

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
:engine echo|claude|openai|anthropic  who answers (see Engines and billing)
:model <id>                         pick the model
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

```
tools/vc-console/
  Sources/VCConsole/      the REPL, the shared pipeline, and the benchmark runner
  bridge/vc_bridge.py     Supabase reads and the model engines, on the host
  run.ps1                 interactive
  bench.ps1               a benchmark pass
  benchmark/              cases, blocked markers, compare.py, and the runner guide
```

The Swift package is a path dependency on `..\..\Packages\HealthSemanticCore`, so the console
always exercises the code on the branch it is checked out with. There is no second copy.
