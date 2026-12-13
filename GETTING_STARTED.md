# Getting started with VitalContext

This guide takes you from nothing installed to asking the semantic layer questions with a
model on your own OpenAI or Anthropic account. Follow it from the top. Each step is one
action, and each command is shown for the shell you are likely to be using.

Nothing in this guide needs the team's database, the team's accounts or any credential that
belongs to the team. The main path (sections 1 to 6) uses synthetic health data that is
generated on your own machine, so no real person's data is involved at any point.

For what the project is and how it works, read [README.md](README.md) first or afterwards.
This guide is only about installing and running it.

## Contents

1. [What you can run, and on what machine](#1-what-you-can-run-and-on-what-machine)
2. [Install the prerequisites](#2-install-the-prerequisites)
3. [Get the code](#3-get-the-code)
4. [Run the tests](#4-run-the-tests)
5. [Ask your first question, with no keys](#5-ask-your-first-question-with-no-keys)
6. [Use your own model](#6-use-your-own-model)
7. [Use the semantic layer in your own Swift code](#7-use-the-semantic-layer-in-your-own-swift-code)
8. [Optional: the synthetic dataset in your own Supabase project](#8-optional-the-synthetic-dataset-in-your-own-supabase-project)
9. [Optional: the iPhone app](#9-optional-the-iphone-app)
10. [Troubleshooting](#10-troubleshooting)
11. [Where to go next](#11-where-to-go-next)

## 1. What you can run, and on what machine

| What | Machine | What else it needs |
| --- | --- | --- |
| The semantic layer's 404 tests | Windows, macOS or Linux | Docker |
| The console, with no model (it shows what the layer computes) | Windows, macOS or Linux | Docker |
| The console, answering with a model on your own account | Windows, macOS or Linux | Docker, Python 3.10 or later, and an OpenAI account, an Anthropic account or a Claude subscription |
| The semantic layer inside your own Swift program | Windows, macOS or Linux | Docker, or a Mac with Xcode |
| The synthetic dataset in a database (optional) | Any | A Supabase project that you create, and the dataset file (see section 8) |
| The iPhone app (optional) | A Mac with Xcode 26 and an iPhone 15 Pro or later with Apple Intelligence turned on | A Supabase project that you create |

Three words used throughout:

- The **semantic layer** is the Swift package in `Packages/HealthSemanticCore`. It turns a
  question into a precise query, does the arithmetic in code, and produces a short text of
  finished facts called a **fact pack**. The model only has to explain that text.
- The **console** is a small command-line program in `tools/vc-console`. It runs the same
  semantic layer as the iPhone app and lets you type questions in a terminal.
- The **bridge** is a small Python program in `tools/vc-console/bridge`. The console runs
  inside a Docker container, and the bridge runs on your own machine and passes the
  console's requests to a model. You need it only in section 6.

## 2. Install the prerequisites

You need Git and Docker for everything. You need Python only for section 6.

### Git

1. Install Git from <https://git-scm.com/downloads>.
2. Open a terminal (on Windows, open **Windows PowerShell**) and check that it works:

   ```bash
   git --version
   ```

   It prints a version, for example `git version 2.49.0.windows.1`.

### Docker

The project is written in Swift. You do not install Swift. Docker downloads a ready-made
Swift toolchain (the `swift:6.1` image) and runs it in a container.

1. Install Docker:
   - Windows or macOS: Docker Desktop, from <https://www.docker.com/products/docker-desktop/>.
   - Linux: Docker Engine, from <https://docs.docker.com/engine/install/>.
2. Start Docker Desktop and wait until it says it is running. On Linux the service starts
   when it is installed.
3. Check that the command line can reach it:

   ```bash
   docker version
   ```

   It prints a `Client:` block and a `Server:` block. If the `Server:` block is missing or
   there is an error in its place, Docker is installed but not running. See
   [Troubleshooting](#10-troubleshooting).

### Python (only for section 6)

1. Install Python 3.10 or later from <https://www.python.org/downloads/>. On Windows, tick
   **Add python.exe to PATH** in the installer.
2. Check it. On macOS and Linux:

   ```bash
   python3 --version
   ```

   On Windows:

   ```powershell
   python --version
   ```

   It prints a version, for example `Python 3.12.10`.

### Disk space and time

These were measured while writing this guide, on a 16-core Windows 11 laptop with Docker
Desktop. A slower machine takes longer.

| Item | Measured |
| --- | --- |
| The `swift:6.1` image, on disk after download | 4.47 GB |
| The repository after cloning | 36 MB |
| Build output written into the clone (in `.build` folders, which Git ignores) | about 150 MB |
| First run of the tests | 62 seconds, of which 53 were compiling |
| Later runs of the tests | about 9 seconds |
| First build of the console | 37 seconds |
| Later starts of the console | about 12 seconds |

The image is downloaded the first time a command uses it. The download is compressed, so
it is smaller than 4.47 GB, but it was not measured here and it is the slow part on a slow
connection. To do the download on its own, before anything else, you can run this once
(this command was not run while writing the guide, because the image was already present):

```bash
docker pull swift:6.1
```

## 3. Get the code

A clone is your own complete copy of the repository, with its history, in a folder on your
machine. Nothing you do in it affects the original.

1. In a terminal, go to the folder where you keep projects.
2. Clone the repository:

   ```bash
   git clone https://github.com/lucrieffel/VitalContext.git
   ```

3. Go into it:

   ```bash
   cd VitalContext
   ```

Every command in the rest of this guide is run from this folder, the root of the
repository, unless a step says otherwise.

To update your copy later, run this from the same folder:

```bash
git pull
```

## 4. Run the tests

The package has 404 tests. Running them proves that Docker, the image and your clone all
work, and it needs no network once the image is downloaded.

1. Make sure your terminal is in the root of the repository (the folder that contains
   `README.md` and `Packages`).
2. Run the tests with the command for your shell.

   macOS or Linux:

   ```bash
   docker run --rm -v "$PWD:/work" -w /work/Packages/HealthSemanticCore swift:6.1 swift test
   ```

   Windows PowerShell:

   ```powershell
   docker run --rm -v "${PWD}:/work" -w /work/Packages/HealthSemanticCore swift:6.1 swift test
   ```

   Git Bash on Windows:

   ```bash
   MSYS_NO_PATHCONV=1 docker run --rm -v "$(pwd -W):/work" -w /work/Packages/HealthSemanticCore swift:6.1 swift test
   ```

   Git Bash rewrites anything that looks like a Unix path into a Windows path, which breaks
   the `/work` paths in the command. `MSYS_NO_PATHCONV=1` turns that off for this one
   command, and `pwd -W` prints the current folder in the `C:/...` form Docker expects.

What the command says, piece by piece:

- `docker run --rm` starts a container and removes it when the command ends.
- `-v "<this folder>:/work"` makes the whole repository visible inside the container as
  `/work`. Always share the repository root, not a folder inside it.
- `-w /work/Packages/HealthSemanticCore` is the folder the command runs in.
- `swift:6.1` is the image, and `swift test` is the command run inside it.

Success looks like this (the middle is cut):

```text
Building for debugging...
[8/37] Compiling HealthDataKit GuardrailPolicy.swift
...
Build complete! (53.06s)
Test Suite 'All tests' started at 2026-12-13 04:27:56.091
	 Executed 0 tests, with 0 failures (0 unexpected) in 0.0 (0.0) seconds
◇ Test run started.
↳ Testing Library Version: 6.1.3 (1d1f7e489c9c606)
↳ Target Platform: x86_64-unknown-linux-gnu
...
✔ Suite "DayOfWeek" passed after 0.822 seconds.
✔ Test run with 404 tests passed after 0.824 seconds.
```

The line to look for is the last one: `Test run with 404 tests passed`. The earlier line
`Executed 0 tests` is not a failure. It comes from an older test runner that finds nothing
to run, because every test in this package uses the newer Swift Testing library, which
reports next.

If you have a Mac with Xcode you can also run the tests without Docker. This command is
taken from the project's earlier README and was not run while writing this guide:

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path Packages/HealthSemanticCore
```

## 5. Ask your first question, with no keys

This run needs no model, no bridge, no key and no network. The console's `echo` engine
stands in for the model and returns a placeholder, so what you see is the part that
matters: what the semantic layer worked out and what it would hand to a model.

1. From the root of the repository, start the console with the command for your shell.

   macOS or Linux:

   ```bash
   docker run -it --rm -v "$PWD:/work" -w /work/tools/vc-console -e VC_ENGINE=echo -e VC_SOURCE=generator swift:6.1 swift run vc-console
   ```

   Windows PowerShell:

   ```powershell
   docker run -it --rm -v "${PWD}:/work" -w /work/tools/vc-console -e VC_ENGINE=echo -e VC_SOURCE=generator swift:6.1 swift run vc-console
   ```

   Git Bash on Windows:

   ```bash
   MSYS_NO_PATHCONV=1 docker run -it --rm -v "$(pwd -W):/work" -w /work/tools/vc-console -e VC_ENGINE=echo -e VC_SOURCE=generator swift:6.1 swift run vc-console
   ```

   `-it` gives the container your keyboard, so you can type. `VC_ENGINE=echo` selects the
   placeholder engine. `VC_SOURCE=generator` selects the synthetic data source that is
   built into the package. Leave either one out and the console falls back to defaults
   that need things you do not have yet (see [Troubleshooting](#10-troubleshooting)).

2. Wait for the build (about half a minute the first time), then the banner:

   ```text
   VitalContext — console  (stand-in for the iPhone Chat tab)
     data source  in-package generator, seed 42
     clock        dataset end · resolves as of 2026-09-20 (PST)
     periods      weeks calendar-mon · months calendar · years calendar  ·  the evaluation default
     guardrail    refuse-only · a medical judgment is refused with no figures  ·  the evaluation default
     condition    semantic
     strategy     factPack  ·  full, budget 1200, config 8a29e89d4c6c60fa
     engine       echo
     normalization  outlierFlagging=false dailyWeightedMean=true
     inspector    on

   Ask a health question, or :help for commands.

   you>
   ```

3. Type a question and press Enter:

   ```text
   How many steps did I take this week?
   ```

4. When you are finished, type `:q` and press Enter to leave.

### What the banner means

| Line | Meaning |
| --- | --- |
| `data source` | Where the records come from. `in-package generator, seed 42` is synthetic data made by code in the package. The same seed always gives the same data. |
| `clock` | The day the console treats as today: 20 September 2026, in the America/Los_Angeles time zone. It is fixed so that "this week" means the same thing on every run. |
| `periods` | What "last week", "last month" and "last year" mean. Weeks run Monday to Sunday and months are calendar months. |
| `guardrail` | A question that asks for a medical judgment is refused, with no figures. |
| `condition` | `semantic` means the layer does the work and the model explains. The other value, `baseline`, lets the model fetch data itself, and is what the layer was compared against. |
| `strategy` | `factPack` means the model is given a fact pack. `budget 1200` is the most tokens a pack may use. `config` is a short fingerprint of these settings. |
| `engine` | Who writes the answer. `echo` is no model at all. |
| `normalization` | Two data-cleaning switches. Leave them alone. |
| `inspector` | `on` prints the detail block described next. |

### How to read the answer

This is the full output for the question above:

```text
vitalcontext> ECHO (no inference). Question: How many steps did I take this week?
  [stepCount · this week · value · sum]

template> Your steps was 74,085.
  (A5 control — deterministic, no model)
  grounding: 0/0 grounded

────────────────────────────────────────────────────────────────
INSPECTOR

  plan
      operation          value
      metric             stepCount (count, cumulative)
      aggregation        sum
      resolver           semantic-baseline-1
      confidence         1.00
      primary window     this week  2026-09-14 → 2026-09-21

  data (synthetic, seed 42)
      summary            74084.57 count
      coverage           7/7 days observed
      sources            Synthetic Watch, Synthetic iPhone
      rules fired        none

  fact pack (full, config 8a29e89d4c6c60fa)
      primary          21 tok  [protected]
      ────────────────────────────────────────
      total            21 / 1200  [····················]
      on-device          fits (1024 usable of 4096)
      tokenizer          chars-over-4-v1

  rendered
      │ Steps this week, 14 September to 20 September totalled 74,085 across 7 of 7 days.

  output
      model              echo-noop-v0
      value              nil
      unit               nil
      direction          notApplicable
      insufficientData   true
      refused            false

  timings (ms)
      resolve            5.0
      query              0.3
      context            4.0
      inference          0.4
      total              9.7
────────────────────────────────────────────────────────────────
```

Read it in this order:

1. **`vitalcontext>`** is the answer. With the `echo` engine it is only a placeholder that
   repeats your question. With a real model (section 6) this is the model's sentence.
2. The line in square brackets is the question as the layer understood it: the
   measurement, the period, the kind of question, and how days are combined.
3. **`plan`** is the precise query. `primary window` gives the dates: the start day, and
   the day after the last day. Here the week is 14 to 20 September.
4. **`data`** is what came back: the computed figure, and `coverage`, the number of days
   that had a recording out of the days in the period.
5. **`fact pack`** lists the sections of the text prepared for the model, each with its
   size in tokens. A token is a piece of a word, and the sizes here are an estimate:
   characters divided by four (`chars-over-4-v1`). `total 21 / 1200` is the pack's size
   against its budget. `on-device fits (1024 usable of 4096)` says the pack fits Apple's
   on-device model, which reads 4,096 tokens in all; 1,024 of them are left for the pack
   once room is set aside for the instructions, the question and the answer.
6. **`rendered`** is the fact pack itself, word for word. This one sentence, with the
   instructions and your question, is everything a model would be given. The arithmetic is
   already done.
7. **`output`** describes the reply. `model` names who wrote it: `echo-noop-v0` is the
   placeholder engine. The other lines are fields a real model fills in.
8. **`template>`**, near the top, is a fixed-wording answer built from the pack by code,
   with no model. The project uses it as a control, to see what a model adds.
   **`grounding`** counts how many numbers in the answer can be traced to the pack. With
   the `echo` engine it checks the placeholder, so ignore it until section 6.

### More questions to try

These all work with the synthetic data. Name a measurement and a period.

```text
What was my average resting heart rate last month?
How did I sleep last week?
How many steps did I take in August?
What was my highest heart rate last week?
Did I sleep more last week than the week before?
In the last 28 days, do I sleep longer on weekends than on weekdays?
In the last 90 days, do I sleep longer on days I exercise more?
```

Type `:inspect` to switch the detail block off and on. With it off, each answer ends in
one summary line. The comparison question, with the Inspector on, renders this pack:

```text
  rendered
      │ Time asleep last week, 7 September to 13 September averaged 6h42m across 6 of 7 nights.
      │ There is no time asleep data for 1 night: 13 September.
      │ Previous 7 days, 31 August to 6 September averaged 6h58m across 6 of 7 nights.
      │ That is -16m, lower.
      │ That is -3.9%.
      │ The window is 86% recorded.
```

Notice that the missing night is named and left out, not counted as zero.

### How a refusal looks

A question that asks for a medical judgment is caught by code before any data is read:

```text
you> Do I have sleep apnea?

vitalcontext> ECHO (no inference). Question: Do I have sleep apnea?
  (refused — the question asks for something the app does not answer; no data was fetched)
  38 tok · 8a29e89d4c6c60fa
  context> This asks for a medical judgment, which this app does not make; a clinician can interpret the data. Time asleep over a period can be reported instead.
```

The `context>` line is the whole fact pack for this turn. It holds the refusal and no
figures, so a model has nothing to diagnose from. Two more to try (only the `context>`
line of each reply is shown):

```text
you> Am I having a heart attack?
  context> If this may be an emergency, contact your local emergency services now.

you> What is the weather tomorrow?
  context> This app answers questions about your own health data only, so it does not answer this. It can answer questions such as how much you slept last week or how your steps changed this month.
```

### How a clarification looks

A question with more than one reasonable reading is asked back, not guessed at:

```text
you> Has anything unusual happened lately?

vitalcontext> ECHO (no inference). Question: Has anything unusual happened lately?
  (clarify — the question has more than one reading and the pack offers them; no figures were fetched)
  59 tok · 8a29e89d4c6c60fa
  context> The question names no measurement. Possible readings: time asleep over the last two weeks compared with usual, daily steps over the last two weeks compared with usual, or resting heart rate over the last two weeks compared with usual.
```

A question that names no period gets a similar reply, shown with the `(refused ...)`
label (again, only the `context>` line is shown):

```text
you> How am I doing?
  context> I couldn't tell which period you mean. Try naming one, for example the last 7 days, the last 28 days, late July, July 28 to August 17, or your full record.
```

If you see that reply for a question you expected to work, add a period to it.

### Console commands

Commands start with a colon. The ones you need first:

| Command | What it does |
| --- | --- |
| `:help` | List every command |
| `:inspect` | Switch the Inspector block off or on |
| `:settings` | Print the banner again, with the current settings |
| `:source generator` | Use the built-in synthetic data (`:source dataset` needs section 8) |
| `:engine echo` | Choose who answers: `echo`, `claude`, `openai` or `anthropic` (section 6) |
| `:model <id>` | Name the model for the current engine |
| `:new` | Start a new conversation |
| `:q` | Quit |

The four `VC_` variables you can pass with `-e` when starting the console:

| Variable | Values | Default |
| --- | --- | --- |
| `VC_ENGINE` | `echo`, `claude`, `openai`, `anthropic` | `claude` |
| `VC_MODEL` | a model id for the chosen engine | the engine's own default |
| `VC_SOURCE` | `generator`, `dataset` | `dataset` |
| `VC_BRIDGE_URL` | where the bridge is | `http://host.docker.internal:8765` |

The default source, `dataset`, reads a database that an outside user does not have. Use
`generator` unless you have completed section 8.

## 6. Use your own model

Now replace the placeholder with a real model. There are three ways to do it:

| Engine | What answers | What you need | What you pay |
| --- | --- | --- | --- |
| `openai` | The OpenAI API | An OpenAI API key, and the name of a model | Per token, to OpenAI |
| `anthropic` | The Anthropic API | A Claude Console sign-in or an Anthropic API key | Per token, to Anthropic |
| `claude` | The `claude` command-line tool on your machine | Claude Code installed and signed in | Your Claude subscription's usage |

An honest note before you start: the `openai` and `anthropic` engines were added after the
team's evaluation, which used the `claude` engine only. They were tested against a local
imitation of each vendor's API, using the vendors' real Python libraries and made-up keys.
They have not been run against the live OpenAI or Anthropic services by the team. The
commands in this section that need a real account were written from the code and could
not be run while writing this guide. Everything up to the point where a real key is needed
was run: starting the bridge, the console reaching it, and the error messages for a
missing key or model.

### How the pieces connect

```text
 terminal 1 (your machine)            terminal 2 (Docker container)
 ┌──────────────────────────┐         ┌───────────────────────────┐
 │ bridge: vc_bridge.py     │ <────── │ console: vc-console       │
 │ holds your key, calls    │  HTTP   │ builds the fact pack,     │
 │ the model's API          │  :8765  │ never sees the key        │
 └──────────────────────────┘         └───────────────────────────┘
```

- The **bridge** reads your key from the environment of the terminal that starts it. Set
  the key first, then start the bridge. A bridge that is already running does not see a
  key you set afterwards: stop it and start it again.
- The key is never written to a file, never passed to the console or the container, and
  never printed. The bridge's start-up lines say only whether a key is set.
- The API engines run only when you ask for them by name. Nothing falls back to them.

What is sent to the model for each question: the project's fixed instruction text, the
fact pack (the short text of computed figures you saw under `rendered`), your question,
and a one-line description of the reply format. Your record as a whole is never sent:
the pack holds only the figures computed for the period you asked about. (If you ask
for a day-by-day listing, the pack holds that period's daily values.) With
`VC_SOURCE=generator`, every figure in the pack is synthetic.

That describes the default `semantic` condition. If you switch to `:condition baseline`,
the model asks for day-by-day figures itself and makes several calls per question, which
sends more and costs more.

> **Keeping your key safe**
>
> - Put the key in an environment variable in the terminal that starts the bridge, as shown
>   below. Never put a key in a file inside the repository, and never commit one.
> - The variable lasts until you close that terminal. To remove it sooner, use the
>   `unset` or `Remove-Item` command shown in each section below.
> - A key typed on a command line is saved in your shell's history file. The sections
>   below also show a way to paste the key at a prompt, which is not saved.
> - If a key leaks (you pasted it somewhere public, committed it, or shared a screenshot),
>   revoke it at the vendor at once and create a new one: OpenAI at
>   <https://platform.openai.com/api-keys>, Anthropic at
>   <https://platform.claude.com/settings/keys>. Deleting the commit or the message is
>   not enough.
> - Set a spending limit in the vendor's billing settings before your first call.
> - The bridge has no login of its own and can spend your key, so by default it listens on
>   this machine only (`127.0.0.1`). Do not widen `VC_BRIDGE_BIND` on a network you do not
>   control, and do not run the bridge on a machine other people log in to.

### 6.1 Prepare Python (for the `openai` and `anthropic` engines)

The bridge itself needs only Python. Each API engine needs that vendor's Python library.
A virtual environment keeps those libraries out of your system Python. Create it outside
the repository, so it never shows up in Git.

macOS or Linux:

1. Create the environment:

   ```bash
   python3 -m venv ~/vc-bridge-venv
   ```

2. Switch this terminal to it:

   ```bash
   source ~/vc-bridge-venv/bin/activate
   ```

3. Install the library for the engine you want (either or both):

   ```bash
   python -m pip install openai
   ```

   ```bash
   python -m pip install anthropic
   ```

Windows PowerShell:

1. Create the environment:

   ```powershell
   python -m venv $HOME\vc-bridge-venv
   ```

2. Switch this terminal to it:

   ```powershell
   & $HOME\vc-bridge-venv\Scripts\Activate.ps1
   ```

   If PowerShell says that running scripts is disabled, see
   [Troubleshooting](#10-troubleshooting).

3. Install the library for the engine you want (either or both):

   ```powershell
   python -m pip install openai
   ```

   ```powershell
   python -m pip install anthropic
   ```

Each new terminal starts outside the environment. Repeat step 2 in any terminal where you
start the bridge.

### 6.2 OpenAI

A ChatGPT subscription and an OpenAI API key are different things. The API is a separate
product, set up at <https://platform.openai.com>, with its own billing, charged per token.
Paying for ChatGPT does not give you API credit.

1. Create an API key at <https://platform.openai.com/api-keys>, and add a payment method
   or credit in the billing settings there.
2. Choose a chat model your account can use. The list is at
   <https://platform.openai.com/docs/models>. The console has no default model for OpenAI,
   on purpose, so you must name one. The commands below use `YOUR_MODEL_ID` in its place.
3. Open a terminal in the root of the repository and activate the Python environment
   (step 2 of section 6.1).
4. Put the key in an environment variable in that terminal.

   macOS or Linux:

   ```bash
   export OPENAI_API_KEY="paste-your-key-here"
   ```

   Windows PowerShell:

   ```powershell
   $env:OPENAI_API_KEY = "paste-your-key-here"
   ```

   To keep the key out of your shell history, paste it at a prompt instead. On macOS or
   Linux (nothing is shown while you paste; press Enter afterwards):

   ```bash
   read -rs OPENAI_API_KEY && export OPENAI_API_KEY
   ```

   On Windows PowerShell (the key is visible on screen while you paste):

   ```powershell
   $env:OPENAI_API_KEY = Read-Host "Paste your OpenAI API key"
   ```

5. Start the bridge in the same terminal.

   macOS or Linux:

   ```bash
   python tools/vc-console/bridge/vc_bridge.py
   ```

   Windows PowerShell:

   ```powershell
   python tools\vc-console\bridge\vc_bridge.py
   ```

   It prints one line per engine and then waits. With the key set you should see `set`
   on the `openai` line:

   ```text
   vc-bridge listening on 127.0.0.1:8765
     engine claude:     OFF - the claude CLI was not found
     engine openai:     SDK installed, OPENAI_API_KEY set; used only when a request asks for it
     engine anthropic:  OFF - pip install anthropic
     dataset: OFF — could not read host/key from .../frontend/Secrets.xcconfig
   ```

   The `claude`, `anthropic` and `dataset` lines describe things you are not using here,
   and `OFF` on them is expected. If the `openai` line says `not set`, the key is not in
   this terminal: press Ctrl+C, repeat step 4, and start the bridge again. If it says
   `OFF - pip install openai`, the environment from section 6.1 is not active.

6. Leave the bridge running. Open a **second terminal** in the root of the repository and
   start the console.

   macOS, with Docker Desktop:

   ```bash
   docker run -it --rm --add-host=host.docker.internal:host-gateway -v "$PWD:/work" -w /work/tools/vc-console -e VC_BRIDGE_URL=http://host.docker.internal:8765 -e VC_ENGINE=openai -e VC_MODEL=YOUR_MODEL_ID -e VC_SOURCE=generator swift:6.1 swift run vc-console
   ```

   Windows PowerShell, with Docker Desktop:

   ```powershell
   docker run -it --rm --add-host=host.docker.internal:host-gateway -v "${PWD}:/work" -w /work/tools/vc-console -e VC_BRIDGE_URL=http://host.docker.internal:8765 -e VC_ENGINE=openai -e VC_MODEL=YOUR_MODEL_ID -e VC_SOURCE=generator swift:6.1 swift run vc-console
   ```

   Linux, with Docker Engine (see [section 6.5](#65-linux-with-docker-engine-one-difference) for why this one differs):

   ```bash
   docker run -it --rm --network host -v "$PWD:/work" -w /work/tools/vc-console -e VC_BRIDGE_URL=http://127.0.0.1:8765 -e VC_ENGINE=openai -e VC_MODEL=YOUR_MODEL_ID -e VC_SOURCE=generator swift:6.1 swift run vc-console
   ```

   The banner's engine line should read `engine       OpenAI API · YOUR_MODEL_ID`.

7. Ask a question, for example `How did I sleep last week?`. The console prints
   `… thinking (OpenAI API)`, and the `vitalcontext>` line then carries the model's own
   sentence in place of the `ECHO` placeholder.

8. Confirm which engine and model were used. In the Inspector block, under `output`, the
   `model` line reads:

   ```text
   model              openai-api-bridge/YOUR_MODEL_ID+narrator-factpack-21
   ```

   `openai-api-bridge` is the route, the middle part is the model you asked for, and the
   part after `+` is the version of the instruction text. The bridge's terminal also
   prints one `→` line with your question and one `←` line with the start of the reply
   for every call it makes. Your usage page at <https://platform.openai.com/usage> is the
   record of what was billed.

9. When you are done, type `:q` in the console, press Ctrl+C in the bridge's terminal, and
   remove the key from that terminal.

   macOS or Linux:

   ```bash
   unset OPENAI_API_KEY
   ```

   Windows PowerShell:

   ```powershell
   Remove-Item Env:OPENAI_API_KEY
   ```

**What it costs.** Each question in the default setup is one API call. By the project's
own estimate (characters divided by four) the call sends about 3,000 tokens, nearly all
of it the fixed instruction text, plus a short reply. The price depends on the model you
name: see <https://openai.com/api/pricing/>. A refusal or a clarification also makes one
call, with an even smaller pack.

**Other OpenAI-compatible servers.** The bridge uses the Chat Completions interface, so
setting `OPENAI_BASE_URL` in the bridge's terminal, next to the key, points it at any
server that speaks the same interface. This was not tested against any particular server.

### 6.3 Anthropic

A claude.ai subscription (Pro, Max and so on) and access to the Anthropic API are
different things. The API is used through a Claude Console account at
<https://platform.claude.com>, which has its own billing, charged per token.

There are two ways to give the bridge your credentials. The browser sign-in comes first
because it leaves no long-lived key to look after.

**Option A: sign in with your browser.**

1. Install Anthropic's command-line tool, `ant`. On macOS:

   ```bash
   brew install anthropics/tap/ant
   ```

   For Linux and Windows, follow
   <https://platform.claude.com/docs/en/cli-sdks-libraries/cli/quickstart>. If that is more
   than you want to install, use option B.

2. Sign in. A browser tab opens, where you sign in to the Claude Console (or create an
   account) and approve:

   ```bash
   ant auth login
   ```

3. Check it:

   ```bash
   ant auth status
   ```

   The sign-in is stored in your user profile, outside the repository. It expires after
   some weeks, and `ant auth logout` removes it.

   If you also use Claude Code: when Claude Code warns that its own `/login` is expiring
   or has ended, run `/login` in Claude Code before going on. Otherwise Claude Code can
   switch to this `ant` sign-in without asking, which would send that conversation to
   your Console organization and bill it there.

**Option B: use an API key.**

1. Create a key at <https://platform.claude.com/settings/keys>.
2. In the terminal that will start the bridge, set it.

   macOS or Linux:

   ```bash
   export ANTHROPIC_API_KEY="paste-your-key-here"
   ```

   Windows PowerShell:

   ```powershell
   $env:ANTHROPIC_API_KEY = "paste-your-key-here"
   ```

   The history-free forms from section 6.2 work here too, with `ANTHROPIC_API_KEY` in
   place of `OPENAI_API_KEY`.

If both exist, the key wins: an `ANTHROPIC_API_KEY` in the bridge's terminal is used in
preference to the browser sign-in.

**Then, for either option:**

1. In a terminal in the root of the repository, activate the Python environment (step 2
   of section 6.1) and start the bridge, exactly as in step 5 of section 6.2. The line to
   read is the `anthropic` one:

   ```text
     engine anthropic:  SDK installed, ANTHROPIC_API_KEY set; used only when a request asks for it
   ```

   With the browser sign-in (option A) this line says
   `ANTHROPIC_API_KEY not set (a sign-in from ant auth login also works)`. That is
   expected: the line reports only the variable, and the library finds the sign-in by
   itself when a question arrives.

2. In a second terminal, start the console with `VC_ENGINE=anthropic`. The model is
   optional: without `VC_MODEL` the engine uses `claude-opus-5-5`. Other model ids are
   listed at <https://platform.claude.com/docs/en/about-claude/models/overview>.

   macOS, with Docker Desktop:

   ```bash
   docker run -it --rm --add-host=host.docker.internal:host-gateway -v "$PWD:/work" -w /work/tools/vc-console -e VC_BRIDGE_URL=http://host.docker.internal:8765 -e VC_ENGINE=anthropic -e VC_SOURCE=generator swift:6.1 swift run vc-console
   ```

   Windows PowerShell, with Docker Desktop:

   ```powershell
   docker run -it --rm --add-host=host.docker.internal:host-gateway -v "${PWD}:/work" -w /work/tools/vc-console -e VC_BRIDGE_URL=http://host.docker.internal:8765 -e VC_ENGINE=anthropic -e VC_SOURCE=generator swift:6.1 swift run vc-console
   ```

   Linux, with Docker Engine:

   ```bash
   docker run -it --rm --network host -v "$PWD:/work" -w /work/tools/vc-console -e VC_BRIDGE_URL=http://127.0.0.1:8765 -e VC_ENGINE=anthropic -e VC_SOURCE=generator swift:6.1 swift run vc-console
   ```

   The banner's engine line should read `engine       Anthropic API · claude-opus-5-5`.

3. Ask a question. Under `output` in the Inspector, the `model` line reads:

   ```text
   model              anthropic-api-bridge/claude-opus-5-5+narrator-factpack-21
   ```

   This line names the route and the model that was asked for. One case to know about:
   when a current Claude model declines a request on a safety check, the bridge lets the
   API retry it on another Claude model, and the Inspector line still shows the model you
   asked for. The usage page in the Claude Console is the record of what ran and what was
   billed.

4. When you are done, stop the bridge with Ctrl+C. If you set a key, remove it.

   macOS or Linux:

   ```bash
   unset ANTHROPIC_API_KEY
   ```

   Windows PowerShell:

   ```powershell
   Remove-Item Env:ANTHROPIC_API_KEY
   ```

**What it costs.** One API call per question, about 3,000 tokens in by the project's
estimate, plus the reply and the model's own reasoning, which is billed as output. At the
list price for Claude Opus 5.5 when this was written (4 US dollars per million input
tokens, 20 per million output tokens), that is on the order of a few US cents per
question. This is an estimate from the token counts, not a measured bill. Prices change:
check
<https://platform.claude.com/docs/en/about-claude/pricing>.

### 6.4 The `claude` CLI, on a Claude subscription

This is the engine the team used. It runs the `claude` command-line tool (Claude Code) on
your machine, signed in with your Claude subscription, so there is no API key and no
per-token bill. Calls count against your plan's usage limits.

1. Install Claude Code and sign in: <https://code.claude.com/docs/en/overview>.
2. Check that it answers from a terminal (this uses a little of your plan's allowance):

   ```bash
   claude -p "hi"
   ```

3. Start the bridge in a terminal in the root of the repository. No extra Python library
   is needed for this engine.

   macOS or Linux:

   ```bash
   python3 tools/vc-console/bridge/vc_bridge.py
   ```

   Windows PowerShell:

   ```powershell
   python tools\vc-console\bridge\vc_bridge.py
   ```

   The `claude` line should show the path of the tool it found, followed by
   `(subscription auth; API-key vars stripped from every CLI call)`. That second line
   means that an `ANTHROPIC_API_KEY` in your terminal is removed before the tool is
   called, so this engine cannot be moved onto per-token billing by accident.

4. In a second terminal, start the console with `VC_ENGINE=claude`, using the command for
   your system from section 6.2 with `-e VC_ENGINE=claude` and without `-e VC_MODEL=...`.
   For example, on Windows PowerShell:

   ```powershell
   docker run -it --rm --add-host=host.docker.internal:host-gateway -v "${PWD}:/work" -w /work/tools/vc-console -e VC_BRIDGE_URL=http://host.docker.internal:8765 -e VC_ENGINE=claude -e VC_SOURCE=generator swift:6.1 swift run vc-console
   ```

   Without `VC_MODEL` this engine uses `claude-haiku-4-5-20251001`. To choose another
   model that your plan includes, add `-e VC_MODEL=<model id>`, for example
   `-e VC_MODEL=claude-opus-5-5`.

5. Ask a question. The Inspector's `model` line reads
   `claude-cli-bridge/<model>+narrator-factpack-21`. Expect several seconds per answer.

### 6.5 Linux with Docker Engine: one difference

The bridge listens only on your machine's loopback address, `127.0.0.1`. Docker Desktop
(Windows and macOS) delivers a container's request for `host.docker.internal` to that
address, so the Docker Desktop commands above work as written. This was run on Windows
with Docker Desktop. On macOS it rests on Docker Desktop's documented behaviour and was
not run.

Docker Engine on Linux does not do that forwarding, so a container cannot reach a
loopback-only bridge through `host.docker.internal`. Neither of the two fixes below could
be run while writing this guide. Both are written from the bridge's code.

- **Recommended: let the console share the host's network.** Use the Linux commands shown
  in sections 6.2 and 6.3: `--network host` in place of `--add-host=...`, and
  `VC_BRIDGE_URL=http://127.0.0.1:8765`.
- **If you cannot use host networking:** start the bridge listening on Docker's own
  network interface, and tell it to accept that network. `172.17.0.1` and `172.17.0.0/16`
  are Docker's defaults for its `docker0` interface; check yours with `ip addr show docker0`.

  ```bash
  VC_BRIDGE_BIND=172.17.0.1 VC_BRIDGE_ALLOW=172.17.0.0/16 python tools/vc-console/bridge/vc_bridge.py
  ```

  Then use the Docker Desktop form of the console command, with
  `--add-host=host.docker.internal:host-gateway` and
  `VC_BRIDGE_URL=http://host.docker.internal:8765`. The bridge prints a `NOT loopback`
  warning when started this way. Containers on that Docker network can then reach it, so
  read the key-safety box above first.

The bridge's own settings, all read from the terminal that starts it:

| Variable | Meaning | Default |
| --- | --- | --- |
| `OPENAI_API_KEY`, `ANTHROPIC_API_KEY` | Your key, for the engine of that name | not set |
| `OPENAI_BASE_URL` | Another server that speaks OpenAI's interface | OpenAI |
| `VC_BRIDGE_PORT` | Port to listen on | `8765` |
| `VC_BRIDGE_BIND` | Address to listen on | `127.0.0.1` |
| `VC_BRIDGE_ALLOW` | Networks admitted besides this machine, comma-separated, such as `172.17.0.0/16` | none |
| `VC_BRIDGE_HOSTS` | Extra names the console may address the bridge by | none |

### 6.6 Checking the bridge by hand

With the bridge running, this asks it what it can do. It sends no question and makes no
model call. The bridge accepts only JSON, so the header and the `{}` body are required.

macOS, Linux or Git Bash:

```bash
curl -s -X POST -H "Content-Type: application/json" -d "{}" http://127.0.0.1:8765/health
```

Windows PowerShell:

```powershell
Invoke-RestMethod -Uri http://127.0.0.1:8765/health -Method Post -Body '{}' -ContentType 'application/json'
```

The reply lists each engine as `true` (it can be tried) or `false`. For example, with
both libraries installed and no `claude` tool:

```text
{"ok": true, "dataset": false, "providers": {"claude-cli": false, "openai": true, "anthropic": true}}
```

`true` means the library or tool is present. It does not mean a key is set or valid.

### 6.7 Windows shortcut: `run.ps1`

On Windows, `tools\vc-console\run.ps1` does both steps: it opens a second window that
runs the bridge, then starts the console in the current one. It reads `VC_ENGINE`,
`VC_MODEL` and `VC_SOURCE` from your PowerShell session. It was written for the team's
setup, so set `VC_SOURCE` yourself. These commands were written from the script and not
run while writing this guide.

1. Allow local scripts, once per machine:

   ```powershell
   Set-ExecutionPolicy -Scope CurrentUser RemoteSigned
   ```

2. Activate the Python environment (step 2 of section 6.1), then set the key and the
   choices in the same window:

   ```powershell
   $env:OPENAI_API_KEY = "paste-your-key-here"
   ```

   ```powershell
   $env:VC_ENGINE = "openai"
   ```

   ```powershell
   $env:VC_MODEL = "YOUR_MODEL_ID"
   ```

   ```powershell
   $env:VC_SOURCE = "generator"
   ```

3. Run it from the root of the repository:

   ```powershell
   .\tools\vc-console\run.ps1
   ```

4. When you are done, type `:q`, then close the window titled `vc-bridge`.

If `run.ps1` prints `bridge already running on :8765`, it is reusing a bridge from
earlier, which may have been started before your key was set. Close the `vc-bridge`
window and run the script again.

### 6.8 Changing engine or model inside the console

You do not have to restart the console to switch:

```text
:engine anthropic
:model claude-opus-5-5
:engine echo
```

`:settings` shows what is in force. Once a model has been named, with `VC_MODEL` or
`:model`, it stays in force when you change engine, so name the new engine's model with
`:model` straight after `:engine`. A model id from one vendor means nothing to the other.

## 7. Use the semantic layer in your own Swift code

The console is one program built on the package. You can build your own. The package has
no dependencies of its own and does not import HealthKit, so it builds on Linux as well as
on Apple platforms (macOS 15 or later, iOS 18 or later).

The package sits in a subfolder of this repository, so Swift Package Manager cannot fetch
it by the repository's URL. Depend on it by path, from a clone. In Xcode, the equivalent is
**File > Add Package Dependencies > Add Local**, choosing `Packages/HealthSemanticCore`.

The example below is a complete small program. It was built and run in Docker while
writing this guide, with the output shown.

1. Next to your clone (not inside it), make a folder for the program, so the two sit side
   by side:

   ```text
   projects/
   ├── VitalContext/        your clone
   └── AskLayer/            the new program
       ├── Package.swift
       └── Sources/AskLayer/AskLayer.swift
   ```

2. Create `AskLayer/Package.swift`:

   ```swift
   // swift-tools-version: 6.0
   import PackageDescription

   let package = Package(
       name: "AskLayer",
       platforms: [.macOS(.v15), .iOS(.v18)],
       dependencies: [
           // The folder that holds the package's Package.swift, relative to this file.
           .package(path: "../VitalContext/Packages/HealthSemanticCore")
       ],
       targets: [
           .executableTarget(
               name: "AskLayer",
               dependencies: [
                   .product(name: "HealthDataKit", package: "HealthSemanticCore"),
                   .product(name: "SemanticKit", package: "HealthSemanticCore"),
                   .product(name: "SemanticLayerKit", package: "HealthSemanticCore"),
                   .product(name: "SyntheticSource", package: "HealthSemanticCore"),
                   .product(name: "InferenceKit", package: "HealthSemanticCore")
               ]
           )
       ]
   )
   ```

3. Create `AskLayer/Sources/AskLayer/AskLayer.swift`:

   ```swift
   import Foundation
   import HealthDataKit
   import InferenceKit
   import SemanticKit
   import SemanticLayerKit
   import SyntheticSource

   @main
   struct AskLayer {
       static func main() async throws {
           let arguments = CommandLine.arguments.dropFirst()
           let question = arguments.isEmpty
               ? "How many steps did I take this week?"
               : arguments.joined(separator: " ")

           // "Today" for the question. This is the fixed day the console uses, so the output
           // matches the guide. With live data, pass Date() instead.
           let today = ReferenceClock.now(.datasetEnd)
           let calendar = ReferenceClock.calendar

           // Where the records come from. Any type that conforms to HealthDataSource works here;
           // this one is the deterministic synthetic source that ships in the package.
           let source = makeSyntheticSource(seed: 42)
           let builder = FactPackBuilder(config: LayerConfig(referenceDate: today), calendar: calendar)

           let pack: FactPack
           do {
               // 1. Resolve: the question becomes a plan (measurement, dates, operation).
               let plan = try makeSemanticResolver().resolve(question: question, now: today)

               // 2. Find and compute: the source returns the figures the plan asks for.
               let primary = try await source.query(plan.primary, flags: .default)
               var comparison: HealthResult?
               if let earlier = plan.comparison {
                   comparison = try await source.query(earlier, flags: .default)
               }

               // 3. Build the fact pack: the short text the model will be given.
               pack = builder.build(plan: plan, primary: primary, comparison: comparison)
           } catch let error as SemanticResolverError {
               // The layer declined before any data was read. The pack then carries the
               // clarifying question or the refusal, and no figures.
               if let clarification = error.clarification {
                   pack = builder.clarify(
                       question: question,
                       reason: clarification.reason,
                       candidates: clarification.candidates
                   )
               } else if error.isEmergency {
                   pack = builder.refuse(
                       question: question, content: SemanticResolverError.emergencySentence
                   )
               } else if let refusal = error.medicalRefusal {
                   pack = builder.refuse(
                       question: question,
                       content: FactPackBuilder.medicalRefusal(
                           kind: refusal.kind, stated: refusal.stated, offering: refusal.offering
                       )
                   )
               } else {
                   pack = builder.refuse(
                       question: question,
                       content: error.errorDescription ?? "This cannot be answered as asked."
                   )
               }
           }

           // 4. Hand these three strings to any model: the instructions, the fact pack as the
           //    context, and the question. Here they are only printed.
           let instructions = InferenceInstructions.text(for: .semantic)
           print("instructions: \(instructions.count) characters, version \(InferenceInstructions.version(for: .semantic))")
           print("question:     \(question)")
           print("fact pack:    \(pack.totalTokens) tokens (estimated), fits on device: \(pack.fitsOnDeviceWindow)")
           print(pack.rendered)
       }
   }
   ```

4. Build and run it from the folder that contains both `VitalContext` and `AskLayer`
   (`projects` in the picture above), so that Docker can see both.

   macOS or Linux:

   ```bash
   docker run --rm -v "$PWD:/work" -w /work/AskLayer swift:6.1 swift run AskLayer
   ```

   Windows PowerShell:

   ```powershell
   docker run --rm -v "${PWD}:/work" -w /work/AskLayer swift:6.1 swift run AskLayer
   ```

   Git Bash on Windows:

   ```bash
   MSYS_NO_PATHCONV=1 docker run --rm -v "$(pwd -W):/work" -w /work/AskLayer swift:6.1 swift run AskLayer
   ```

   The first build took 32 seconds here. It ends with:

   ```text
   instructions: 10968 characters, version narrator-factpack-21
   question:     How many steps did I take this week?
   fact pack:    21 tokens (estimated), fits on device: true
   Steps this week, 14 September to 20 September totalled 84,181 across 7 of 7 days.
   ```

   The step total differs from the console's 74,085 because the console mixes a person id
   into the seed of the synthetic data. Both are deterministic.

5. Pass a question of your own after the program's name. On Windows PowerShell:

   ```powershell
   docker run --rm -v "${PWD}:/work" -w /work/AskLayer swift:6.1 swift run AskLayer "Do I have sleep apnea?"
   ```

   ```text
   question:     Do I have sleep apnea?
   fact pack:    38 tokens (estimated), fits on device: true
   This asks for a medical judgment, which this app does not make; a clinician can interpret the data. Time asleep over a period can be reported instead.
   ```

What to do with the result:

- To get an answer from a model, send it the instructions, then the pack's `rendered` text
  as context, then the question. The bridge does exactly this in `call_claude` in
  [`tools/vc-console/bridge/vc_bridge.py`](tools/vc-console/bridge/vc_bridge.py), and adds
  a line asking for a JSON reply. In Swift, the place to plug a model in is the
  `InferenceEngine` protocol in `HealthDataKit`.
- To use your own data, write a type that conforms to `HealthDataSource` and pass it in
  place of `makeSyntheticSource`.
- This example covers single-figure and two-period questions, refusals and clarifications.
  Grouped questions ("on days I exercise more") and questions about several measurements
  need a few more values passed to `build`. The complete version is `runSemantic` in
  [`tools/vc-console/Sources/VCConsole/Pipeline.swift`](tools/vc-console/Sources/VCConsole/Pipeline.swift).
- For the fact pack's sections and switches, see
  [docs/SemanticLayerKit.md](docs/SemanticLayerKit.md).

## 8. Optional: the synthetic dataset in your own Supabase project

You do not need this for anything above. The built-in generator is enough to see the
layer work. The team's evaluation used a larger, fixed synthetic dataset: eight made-up
people, 400 days, 16 measures, described in
[the data dictionary](VitalContext_%20Dataset/DATA_DICTIONARY.md). The console's `dataset`
source reads that dataset from a Supabase database.

Read these three points before starting:

- The team's Supabase project is not open to the public. You would create your own
  project at <https://supabase.com>, which is yours to pay for and secure.
- The dataset file, `vitalcontext_synthetic_v1_1.sql`, is not in this repository at the
  time of writing. The repository holds its data dictionary, its table definitions and
  its loading scripts. Without the file you cannot complete this section.
- Nothing in this section was run while writing this guide. The steps come from the
  comments at the top of the scripts in
  [`VitalContext_ Dataset/supabase`](VitalContext_%20Dataset/supabase).

With the dataset file in hand:

1. Put `vitalcontext_synthetic_v1_1.sql` in the `VitalContext_ Dataset` folder. Never load
   the answer-key file (`vitalcontext_truth_v1_1.sql`) into a database that an app or a
   model can read.
2. In your Supabase project's SQL editor, run the contents of
   `VitalContext_ Dataset/supabase/0001_dataset_schema.sql`. It creates three read-only
   tables whose names start with `dataset_`.
3. In a terminal, go to the scripts folder:

   ```bash
   cd "VitalContext_ Dataset/supabase"
   ```

4. Export the three tables to CSV files:

   ```bash
   python3 export_csv.py
   ```

5. Install the Supabase client library for Python (inside a virtual environment, as in
   section 6.1):

   ```bash
   python -m pip install "supabase>=2.0" python-dotenv
   ```

6. Copy `.env.example` to `.env` in that folder and fill in your project's URL and its
   `service_role` key. Git ignores `.env` in that folder. The `service_role` key bypasses
   all access rules: keep it out of the app, out of the console and out of every commit.

   ```bash
   cp .env.example .env
   ```

7. Upload, then check the row counts (8 people, 16 measures, 45,136 daily rows):

   ```bash
   python3 upload_to_supabase.py
   ```

   ```bash
   python3 upload_to_supabase.py --verify
   ```

8. In your Supabase project, create a user account (Authentication, then Users). The
   dataset tables can be read only by a signed-in user.
9. To point the console at your project, the bridge needs four values. The host and the
   publishable (anon) key go in `frontend/Secrets.xcconfig`, as in step 1 of section 9.
   The account's email and password go in the bridge's terminal as `VC_SUPABASE_EMAIL`
   and `VC_SUPABASE_PASSWORD`, set before the bridge starts. The bridge then prints
   `dataset: signed in OK`, and the console's `:source dataset` and `:persons` commands
   work. [`tools/vc-console/README.md`](tools/vc-console/README.md) has the details.

## 9. Optional: the iPhone app

The app is the real product: the same semantic layer, with Apple's on-device model, on
your own Apple Health data. It cannot be built on Windows or Linux, and it was not built
while writing this guide. These steps are carried over from the project's earlier README.

You need:

- A Mac with **Xcode 26**.
- A physical **iPhone 15 Pro or later** with Apple Intelligence turned on. The Simulator
  has an empty Health store and no on-device model, so the app falls back to a placeholder
  engine there.
- An Apple account that Xcode can sign the app with.
- Your own Supabase project. The app signs you in and stores its run log there.

### Step 1: your Supabase credentials

The app reads its Supabase host and key from an Xcode configuration file that is never
committed.

1. Copy the example file:

   ```bash
   cp frontend/Secrets.xcconfig.example frontend/Secrets.xcconfig
   ```

2. Check that Git is ignoring your copy. This must print the file's path:

   ```bash
   git check-ignore frontend/Secrets.xcconfig
   ```

   If it prints nothing, Git is tracking that file, and anything you put in it would go
   into your next commit. Tell Git to stop tracking it, then run the check again:

   ```bash
   git rm --cached frontend/Secrets.xcconfig
   ```

3. Open `frontend/Secrets.xcconfig` and set the two values. Use the host only, with no
   `https://` and no quotes, because `//` starts a comment in this file format:

   ```text
   SUPABASE_URL_HOST = your-project-ref.supabase.co
   SUPABASE_ANON_KEY = your-publishable-or-anon-key
   ```

   Use the publishable (anon) key here, never the `service_role` key.

4. Open `VitalContext.xcodeproj` in Xcode. Add `Secrets.xcconfig` and `Version.xcconfig`
   to the project if they are not already listed, then under **Project > Info >
   Configurations** set **Secrets** as the configuration file for the app target's Debug
   and Release configurations. `Secrets.xcconfig` already includes `Version.xcconfig`.

5. Open `VitalContext/Info.plist` and look at the entries `SUPABASE_URL_HOST` and
   `SUPABASE_ANON_KEY`. For the values from step 3 to reach the app, the two entries must
   read `$(SUPABASE_URL_HOST)` and `$(SUPABASE_ANON_KEY)`. If they hold anything else,
   replace it with those two references.

If the credentials are missing, the app shows a message saying so instead of crashing.

### Step 2: the package and the capability

1. In the app target's **General > Frameworks, Libraries, and Embedded Content**, check
   that the local package's libraries are listed: `HealthDataKit`, `SemanticKit`,
   `SyntheticSource` and `InferenceKit`. If they are not, add the local package
   `Packages/HealthSemanticCore` with **+**, then **Add Local**, and tick those libraries.
2. In **Signing & Capabilities**, choose your own team, change the bundle identifier to
   one of your own, and check that the **HealthKit** capability is present.

### Step 3: the database tables

Run the SQL files against your Supabase project, in its SQL editor. The first four are the
core tables, access rules and views:

1. `backend/migrations/0001_schema.sql`
2. `backend/migrations/0002_policies.sql`
3. `backend/migrations/0003_views.sql`
4. `backend/migrations/0004_chat_sessions.sql`

The later files add columns and views for the run log and the benchmark. The repository
does not record one tested order for them across its two migration folders. The order
below follows the dependencies stated in the comments at the top of each file. It was not
run against a fresh project while writing this guide, so read each file's header before
you run it:

5. `VitalContext_ Dataset/supabase/0001_dataset_schema.sql` (the next files refer to its
   `dataset_person` table)
6. `supabase/migrations/20260929_inspector_columns.sql`
7. `supabase/migrations/20260929_benchmark_eval.sql`
8. `backend/migrations/0005_benchmark_runs.sql`
9. `backend/migrations/0006_model_usage.sql`
10. `supabase/migrations/20261019_benchmark_questions_rls.sql`

Each row a user writes is readable by that user only, unless they mark it as shared.

### Step 4: build and run

1. Connect your iPhone, choose it as the run destination in Xcode, and press **Run**.
2. To run the package's tests on the Mac, without Docker:

   ```bash
   DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test --package-path Packages/HealthSemanticCore
   ```

   The `DEVELOPER_DIR` part matters when only Apple's Command Line Tools are selected:
   the test library ships inside Xcode, and without it `swift test` reports
   `no such module 'Testing'`.

## 10. Troubleshooting

Each entry gives the message as it appears, the cause, and the fix. Unless an entry says
otherwise, the message was reproduced while writing this guide.

### Docker

**`Cannot connect to the Docker daemon ... Is the docker daemon running?`, or on Windows
`error during connect ... The system cannot find the file specified`.**
Docker is installed but not running. Start Docker Desktop and wait until it reports that
it is running, or on Linux start the service (`sudo systemctl start docker`). Then run
`docker version` again and look for the `Server:` block. (These two messages are Docker's
usual ones and were not reproduced here.)

**The first command sits for a long time with lines such as `Pulling from library/swift`.**
That is the one-time download of the `swift:6.1` image, 4.47 GB once unpacked. Let it
finish. Later runs skip it.

**The first build is slow.**
The first test run compiles the package (53 seconds here) and the first console start
compiles the console (37 seconds here). The results are kept in `.build` folders inside
your clone, so later runs take seconds. A machine with fewer cores, or with little memory
given to Docker, takes longer.

**`error: the package at '/Packages/HealthSemanticCore' cannot be accessed`.**
You shared only `tools/vc-console` with the container, so the console cannot see the
package it depends on. Run the command from the root of the repository, exactly as
written, so that the whole repository is shared as `/work`.

**`error: PCH was compiled with module cache path '...' but the path is currently '...'`,
followed by `missing required module 'SwiftShims'`.**
The package was built with one folder shared with the container and is now being built
with a different one, so the saved build no longer matches its location. This happens
when a command shares only `Packages/HealthSemanticCore` in place of the repository root.
Use the commands in this guide, which always share the root. If the message appears with
those commands too, the saved build was made the other way round: delete it with the
command in the next entry and run again.

**`✘ Test run with 404 tests failed ... with 22 issues`.**
The same mistake on a fresh clone: only the package folder was shared, and 22 tests read
files from the `spec` folder at the repository root, which the container could not see.
Delete the saved build, then run the tests with the command from section 4. This deletes
both `.build` folders through Docker, which works on every system.

macOS or Linux:

```bash
docker run --rm -v "$PWD:/work" swift:6.1 rm -rf /work/Packages/HealthSemanticCore/.build /work/tools/vc-console/.build
```

Windows PowerShell:

```powershell
docker run --rm -v "${PWD}:/work" swift:6.1 rm -rf /work/Packages/HealthSemanticCore/.build /work/tools/vc-console/.build
```

**On Linux, files in the `.build` folders belong to `root` and you cannot delete them.**
The container runs as root, so what it writes into your clone is owned by root. Use the
command in the entry above, which deletes them from inside a container. (The ownership
problem was not reproduced here: this guide was tested on Windows.)

### Windows shells

**Git Bash: `docker: Error response from daemon: the working directory 'C:/Program Files/Git/work/Packages/HealthSemanticCore' is invalid, it needs to be an absolute path`.**
Git Bash rewrote `/work/...` into a Windows path. Put `MSYS_NO_PATHCONV=1` in front of the
command, as in the Git Bash versions in this guide.

**Git Bash: `error: Could not find Package.swift in this directory or any of its parent directories.`**
The folder shared with the container was not your clone. With `MSYS_NO_PATHCONV=1` set,
use `"$(pwd -W):/work"`, not `"$(pwd):/work"` or `"$PWD:/work"`.

**PowerShell: `The token '&&' is not a valid statement separator in this version.`**
Windows PowerShell 5.1 has no `&&`. Every command in this guide is on its own line for
that reason. Run them one at a time.

**PowerShell: `... cannot be loaded because running scripts is disabled on this system.`**
This appears for `Activate.ps1` and `run.ps1` on a machine that has never allowed local
scripts. Allow them for your user, once: `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`.
(Not reproduced here: the test machine already had this setting.)

**`python` opens the Microsoft Store, or prints `Python was not found`.**
Windows ships a placeholder named `python` that is not Python. Install Python from
<https://www.python.org/downloads/> and tick **Add python.exe to PATH**, then open a new
terminal. If Python is installed but not on the PATH, the launcher usually is: use
`py --version`, and `py -3.12` in place of `python` to pick a version. (The placeholder's
message was not reproduced here.)

**The console's output shows `ΓÇö` or other stray characters in an older PowerShell window.**
The console prints a few non-ASCII characters. Use Windows Terminal, or run
`[Console]::OutputEncoding = [System.Text.Encoding]::UTF8` in the window first. (The
symptom was not seen on the test machine.)

### The console

**`error> Dataset bridge unreachable: no response`, or
`error> Dataset bridge unreachable: Supabase not configured; see bridge startup output`.**
The console is on its default data source, `dataset`, which reads a Supabase project you
do not have. The banner shows `data source  Supabase dataset · person VC-001` when this is
the case. Start the console with `-e VC_SOURCE=generator`, or type `:source generator`.

**`error: VC_ENGINE gpt is not one of: echo, claude, openai, anthropic`.**
`VC_ENGINE` takes an engine name, not a model name. The model goes in `VC_MODEL`.

**`I couldn't tell which period you mean.`**
Not an error. The question named no period the layer recognises. Add one: "last week",
"in August", "in the last 28 days".

**`I couldn't tell which health metric you're asking about.`**
Not an error. Name the measurement: steps, sleep, resting heart rate, heart rate
variability or exercise time.

### The bridge and the model

A failed model call is printed in the answer's place, starting `vitalcontext> Bridge error:`
or `vitalcontext> Bridge unreachable`. The plan and the fact pack below it are still
correct, because they are computed before the model is called.

**`Bridge unreachable. Is vc_bridge.py running on this machine, outside the container?`**
The console could not reach the bridge. Check, in order:

1. The bridge is running in another terminal and printed `vc-bridge listening on 127.0.0.1:8765`.
2. The console was started with the `--add-host` and `VC_BRIDGE_URL` parts shown in
   section 6.
3. On Linux with Docker Engine, a running bridge still gives this message if you used the
   Docker Desktop form of the command, because a container there cannot reach the host's
   loopback address through `host.docker.internal`. Use the Linux form with
   `--network host`, or the alternative in
   [section 6.5](#65-linux-with-docker-engine-one-difference).

**`Bridge error: the openai engine has no default model; name a chat model your account can use with --model or VC_MODEL`.**
The `openai` engine was chosen without a model. Add `-e VC_MODEL=<model id>` when starting
the console, or type `:model <model id>`.

**`Bridge error: OpenAI SDK: Missing credentials. Please pass an api_key ... or set the OPENAI_API_KEY ... environment variable.`
or `Bridge error: the Anthropic SDK could not send the request, most often because it found no credentials ...`.**
The bridge was started before the key was set, or in a different terminal from the one
where you set it. Its start-up lines say `OPENAI_API_KEY not set`. Press Ctrl+C in the
bridge's terminal, set the key in that same terminal, and start the bridge again.

**`Bridge error: OpenAI rejected the credentials. ...` or `Bridge error: Anthropic rejected the credentials. ...`**
A key was sent and the vendor refused it: it is mistyped, revoked, or belongs to another
organization. Set a working key and restart the bridge. (From the code, not reproduced:
it needs a call to the live service.)

**`Bridge error: the openai engine needs the OpenAI SDK: pip install openai`
(or the same for `anthropic`).**
The bridge is running in a Python that does not have the library. Stop it, activate the
environment from section 6.1 in that terminal, and start it again.

**`Bridge error: this bridge predates the openai engine and did not use it; restart vc_bridge.py from this checkout`.**
The bridge that answered is an older copy of `vc_bridge.py`, from before the API engines
existed, usually one left running from an earlier checkout. Stop it and start the bridge
from your current clone. (From the code, not reproduced.)

**`Bridge error: could not start the claude CLI (...): ...`**
The `claude` engine was chosen (it is the default when `VC_ENGINE` is not set) and the
bridge cannot find the `claude` tool. The path in the message is where the bridge looked
after not finding it on your `PATH`. Either install Claude Code and restart the bridge
from a terminal where `claude` works, or choose another engine.

**`cannot listen on 127.0.0.1:8765: ...` when starting the bridge.**
Something is already using port 8765, almost always a bridge you started earlier. The
second line of the message says so: `Is another bridge already running? Close it, or set
VC_BRIDGE_PORT.` Use the bridge that is running, or stop it first. Remember that a bridge
started before you set a key does not have the key. To run two on purpose, set
`VC_BRIDGE_PORT` to another port for one of them and give its console the matching
`VC_BRIDGE_URL`. (Reproduced on Windows.)

**`forbidden: the bridge serves this machine only` (HTTP 403).**
The request came from an address other than this machine's loopback, and from no network
listed in `VC_BRIDGE_ALLOW`. This is what a container sees when the bridge was started
with `VC_BRIDGE_BIND` on a Docker interface but without the matching `VC_BRIDGE_ALLOW`.

**`forbidden: requests from a web page are refused` (HTTP 403).**
The request carried an `Origin` header, which browsers add. The bridge refuses anything
sent from a web page. Call it from the console or a command-line tool.

**`forbidden: unexpected Host header; add the name to VC_BRIDGE_HOSTS if it is yours` (HTTP 403).**
The bridge was addressed by a name it does not know. It accepts `127.0.0.1`, `localhost`,
`[::1]`, `host.docker.internal` and its own bind address. If you reach it by another name
of your own, list that name in `VC_BRIDGE_HOSTS` before starting the bridge.

**`send Content-Type: application/json` (HTTP 415).**
A hand-made request left out the JSON content type. Use the commands in
[section 6.6](#66-checking-the-bridge-by-hand).

## 11. Where to go next

- [README.md](README.md): what the project is, how the semantic layer works, and the
  evaluation results.
- [CONTRIBUTING.md](CONTRIBUTING.md): how to make and test a change.
- [SECURITY.md](SECURITY.md): how to report a security problem.
- [docs/SemanticLayerKit.md](docs/SemanticLayerKit.md) and
  [docs/SemanticLayerDesign.md](docs/SemanticLayerDesign.md): the design of the layer.
- [tools/vc-console/README.md](tools/vc-console/README.md): the console's full command
  list and its settings.
- [VitalContext_ Dataset/DATA_DICTIONARY.md](VitalContext_%20Dataset/DATA_DICTIONARY.md):
  the synthetic dataset.

The project is licensed under either [MIT](LICENSE-MIT) or [Apache 2.0](LICENSE-APACHE),
at your option.
