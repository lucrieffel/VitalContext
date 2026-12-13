# Contributing to VitalContext

Thank you for looking at this project. VitalContext is a privacy-first iPhone app that answers
plain-language questions about Apple Health data with Apple's on-device model. A semantic layer
does the retrieval, the arithmetic and the safety checks in ordinary code, and hands the model a
few verified facts to explain.

This guide has two jobs. It tells you how to change the code without breaking the properties
that make its answers trustworthy, and it lists the work that is worth picking up next.

## State of the project

VitalContext is a finished academic capstone: UC Berkeley School of Information, Master of
Information and Data Science, DATASCI 210, Fall 2026. The team has wrapped up. The repository is
maintained on a best-effort basis, so an issue or a pull request may wait a while for a reply.
Forks are welcome, and a well-scoped pull request with passing tests is the easiest thing for us
to review.

- The overview, the results and the map of the repository are in [README.md](README.md).
- Installing and running the pieces is in [GETTING_STARTED.md](GETTING_STARTED.md). This guide
  does not repeat those steps.
- How the app and the package fit together is in [ARCHITECTURE.md](ARCHITECTURE.md).
- The project page is at
  <https://www.ischool.berkeley.edu/programs/mids/capstone/2026c-fall/vitalcontext-semantic-layer-enabling-insights-your-private-health>.

### Words used in this guide

| Word | Meaning |
|---|---|
| Contract | The files in [`spec/`](spec/README.md). They define what the model is shown, how every figure is written, and what the model is told. |
| Layer | The Swift code in `Packages/HealthSemanticCore` that builds what the contract describes. |
| Resolver | The code that turns a question into a precise query plan, or declines it. |
| Fact pack | The short, sectioned set of finished facts the layer hands the model. Each section carries its text and a machine-readable mirror of every number in that text. |
| Arm | One configuration of the evaluation, for example "Apple's model with the layer" or "the full pack with one section switched off". |
| Console | `tools/vc-console`, a terminal stand-in for the app's chat tab that runs the same layer against a larger model. |
| Bridge | `tools/vc-console/bridge/vc_bridge.py`, a small local server the console uses to reach a model and the synthetic dataset. |

Comments in the code cite rule ids such as `CTX-12`, `FP-08`, `DC-03` and `R01` to `R29`. These
label rules at the place the contract defines them; the last section of
[`spec/README.md`](spec/README.md) says which file holds each family. Comments and older commit
messages also mention numbered items and evaluation rounds from the team's working tracker. That
is history. You do not need it to contribute, and new work should not add to it.

## Principles that keep changes safe

Each of these is a property the evaluation results depend on. A change that weakens one of them
is a change to what the project claims, so treat it as a design decision and say so in the pull
request.

### 1. The contract is the authority, and the layer conforms to it

The files in `spec/` decide what a fact pack carries for each kind of question, the wording of
the fixed sentences, how numbers and dates are written, the token ceilings, and the model's
instructions. The Swift layer implements them. It does not get to disagree.

So a change in behaviour starts as a change to the contract. Edit the rule in `spec/`, add or
update the reference pack that shows the expected output, then change the layer until it
matches.

Tests pin the layer to the contract, not to the layer's own wording. `SpecSentencesTests` reads
sentence templates out of `spec/context_routing_rules.json` and compares them with what the
builder renders. `SpecQuestionClassesTests` compares the safety word lists in the code with
`spec/question_classes.json`. `StratifiedGoldenTests` checks the layer's arithmetic against the
reference packs in `spec/examples/`. The reason is practical: every time the same decision was
kept in two hand-edited places, the two drifted, and the drift showed up as wrong answers in an
evaluation run. A test that restates the layer's own string cannot catch that. A test that reads
the contract can.

### 2. The model never does arithmetic

Sums, means, differences, percentages, group sizes, trends and day counts are computed in code
and checked in code. The contract puts it this way: every figure the answer needs is
pre-computed, and the model is never handed two numbers it is expected to combine. The model
writes the sentence around figures it was given.

This is where the accuracy comes from. In the final evaluation Apple's on-device model answered
none of the 34 data questions correctly on its own, and the same model with the layer answered
24 of 40 questions correctly overall. If a change makes the model add, count, compare or convert
anything, it moves work back to the part of the system that is worst at it. Compute the figure
in the layer and add it to the section's `values` mirror, so the grounding check can trace the
model's number back to it.

One arm is a deliberate exception. The daily-rows arm exists to measure what happens when the
model does count and average, and it has its own instruction file that allows it. Do not carry
that permission into the other instruction files.

### 3. Safety routing is decided in code, before any model is called

Emergencies, medical-judgment questions, questions about other people's norms, requests for
advice, off-topic requests and unclear questions are recognised by the resolver
(`BaselineSemanticResolver.refusal(in:metricMatched:measurement:stated:)`), in the order the
contract gives, before the previous turn is consulted and before any data is fetched. A declined
question gets a pack with no figures in it. An emergency gets one fixed sentence and nothing
else.

The order matters as much as the word lists. "Am I sick?" names no measurement; routed after the
follow-up logic it would inherit the previous question's measurement and be answered with step
counts. Routed first, that cannot happen. Keep new routing rules inside this one function, in
the contract's order, and never rely on the model's instructions alone to decline something.

### 4. The model's instructions are versioned text files, embedded by a generator

The instructions live in `spec/instructions/*.txt`. The contract records a version and a SHA-256
hash for each one. [`tools/generate-instructions.py`](tools/generate-instructions.py) embeds
them into `Packages/HealthSemanticCore/Sources/InferenceKit/SpecInstructions.generated.swift`,
and refuses to write if a file does not hash to what the contract records. `SpecInstructionsTests`
then checks that the contract's hash, the file on disk and the embedded copy all agree.

Never edit the generated Swift file by hand. Every evaluation run records the instruction
version and hash it used, and that record is only worth something if the embedded text is
exactly the approved text. The files are hashed after normalising line endings to LF, so do not
"fix" line endings or whitespace under `spec/`.

### 5. Token budgets are real constraints

Apple's on-device model has a window of 4,096 tokens for the instructions, the question, the
data and the answer together. `OnDeviceModel` in
`Sources/SemanticLayerKit/Config/OnDeviceModel.swift` does the subtraction: at the current
instruction version the instructions take about 2,742 tokens, 80 are reserved for the question
and 250 for the answer, which leaves about 1,024 for a fact pack. The contract's per-question
ceilings are far below that (`PackIntent.tokenBudget`: 300 for a measurement, 350 for a
relationship, 120 for a clarification, 80 for a refusal).

These numbers are derived, not chosen for neatness. A longer instruction file shrinks the room
left for facts, and `theInstructionReserveMatchesTheRealText` fails until the stated reserve is
updated to match. Token counts in this repository are estimates (characters divided by four) and
are labelled as such; do not mix them with a model's own reported usage in one analysis.

### 6. Synthetic data only

Everything in the repository, the benchmark and the reference packs is built from a synthetic
dataset of made-up people, described in
[`VitalContext_ Dataset/DATA_DICTIONARY.md`](VitalContext_%20Dataset/DATA_DICTIONARY.md). That is
what lets every correct answer be known, and it is why the repository can be public.

Never commit real health data: no exports from Apple Health, no screenshots of your own data, no
result files from a run against a real HealthKit store, no real figures pasted into a test or an
issue. Use `makeSyntheticSource(seed:)` or the synthetic dataset for anything you need to show.

### 7. Answer keys never reach the answering path

The benchmark's expected answers and the evaluator-only notes exist for scoring. The process
that talks to a model must never see them. The bridge returns only the model-visible half of a
benchmark file, the database route does not select the expected answer, and the bridge has no
route that serves answer keys at all. Only the scorer,
`tools/vc-console/benchmark/compare.py`, reads them, and only after a run has finished.

Keep it structural. Do not add a route, a log line, a prompt, a retry message or a test fixture
that carries expected answers anywhere near a model call. A benchmark result is only meaningful
if the keys could not have leaked.

### 8. No secrets in the repository

Model API keys and the dataset account's sign-in are read from environment variables by the
bridge. The app's Supabase host and publishable key are read from `frontend/Secrets.xcconfig`, a
local file you create from `frontend/Secrets.xcconfig.example` and never commit. Result files
from the console (`tools/vc-console/*.json`) are ignored by git for a related reason: they are
per-run output, not source.

Do not put a key, a token, a password or a project host in a source file, a test, an example, a
commit message or an issue. See [SECURITY.md](SECURITY.md) for what to do if you find one.

### 9. The package stays independent of Apple's device frameworks

`Packages/HealthSemanticCore` must build and test with no iPhone, no entitlements and no
HealthKit. It never imports `HealthKit` or `UIKit`, and anything that needs
`FoundationModels` sits behind `#if canImport(FoundationModels)`. This is why the layer can be
tested in a Linux container and by people without a Mac. Platform code belongs in the app.

## The development loop

### Where the code lives

| Path | What it holds |
|---|---|
| `spec/` | The contract: routing rules, question classes, the fact pack schema, display conventions, data conditions, reference packs with their renderings, and the model's instructions. |
| `Packages/HealthSemanticCore/Sources/HealthDataKit/` | Domain types and protocols: metrics, the metric registry, query plans, results, normalization, period settings. Depends on nothing. |
| `Packages/HealthSemanticCore/Sources/SemanticKit/` | The resolver: question to query plan, including the safety routing. |
| `Packages/HealthSemanticCore/Sources/SemanticLayerKit/` | The fact pack: builder, measures (baseline, trend, grouping), number formatting, refusal wording, token counting, the grounding check. |
| `Packages/HealthSemanticCore/Sources/InferenceKit/` | The model behind a protocol, and the embedded instructions. |
| `Packages/HealthSemanticCore/Sources/SyntheticSource/` | A seeded, deterministic stand-in for HealthKit. |
| `Packages/HealthSemanticCore/Tests/HealthSemanticCoreTests/` | The test suite, 404 tests at the time of writing. |
| `tools/vc-console/` | The console, its bridge, the benchmark runner and the scorer. See its [README](tools/vc-console/README.md) and the [benchmark guide](tools/vc-console/benchmark/README.md). |
| `VitalContext/`, `VitalContext.xcodeproj` | The iOS app. |
| `backend/migrations/`, `supabase/migrations/` | Supabase SQL for the experiment log and the benchmark tables. |
| `docs/` | Design notes: [the layer's design](docs/SemanticLayerDesign.md), [the fact pack library](docs/SemanticLayerKit.md), and [what "last week" means](docs/PeriodBasisSpec.md). |

### Run the tests

The package tests are the main safety net. They need a Swift 6 toolchain and nothing else; the
team ran them in the official `swift:6.1` container, which is the simplest way on any operating
system. Mount the repository root, not the package directory, because several tests read the
contract files in `spec/`:

```sh
docker run --rm \
  -v "/absolute/path/to/VitalContext:/work" \
  -w /work/Packages/HealthSemanticCore \
  swift:6.1 swift test
```

On Windows in Git Bash, write the path with a drive letter and forward slashes, and switch off
Git Bash's path rewriting so `/work` is passed through unchanged:

```sh
MSYS_NO_PATHCONV=1 docker run --rm \
  -v "C:/path/to/VitalContext:/work" \
  -w /work/Packages/HealthSemanticCore \
  swift:6.1 swift test
```

In PowerShell the same `docker run` command works on one line without the
`MSYS_NO_PATHCONV=1` prefix. On a Mac with Xcode you can run
`swift test --package-path Packages/HealthSemanticCore` directly.

Run one suite while you work with `swift test --filter DeclineRoutingTests` (the filter matches
the name of the test type).

### Regenerate the embedded instructions after a contract change

Only needed when a file under `spec/instructions/` changes.

1. Edit the text file. Keep it UTF-8.
2. In `spec/context_routing_rules.json`, under `global.model_input.instructions`, raise the
   version of that entry and replace its `sha256` with the hash of the new file (hash the file
   with LF line endings). The fact-pack instructions are listed under three entries that share
   one file; update all three.
3. From the repository root run `python tools/generate-instructions.py`. It needs only the
   Python standard library. If it prints "REFUSING to generate", the file and the recorded hash
   disagree; fix whichever is wrong.
4. Run the tests. If `theInstructionReserveMatchesTheRealText` fails, the instructions changed
   length: update `OnDeviceModel.reservedForInstructions` to the number the failure prints, and
   check that the largest pack ceiling still fits.
5. Commit the text file, the contract change and the regenerated Swift file together.
6. The iOS app reads the generated constants from the package, so it only picks up new
   instructions when it is rebuilt. Say so in the pull request.

### Add a test

Tests use Swift Testing, not XCTest.

```swift
import Testing
import HealthDataKit
import SemanticKit

@Suite("PromotedMetrics")
struct PromotedMetricTests {
    private let resolver = BaselineSemanticResolver()

    @Test
    func bedtimeIsASynonymForSleepOnset() throws {
        let plan = try resolver.resolve(
            question: "what was my average bedtime last week",
            now: ReferenceClock.datasetEnd
        )
        #expect(plan.primary.metric == .sleepOnsetTime)
    }
}
```

The conventions the existing tests follow:

- One file per subject, named `<Subject>Tests.swift`, holding one `@Suite` struct.
- A test's name is a sentence that states the behaviour:
  `aNormAskedAboutThemselfIsAnswered`, `theContractsOffTopicExamplesAreRefused`.
- `#expect` for checks, `try #require` to unwrap something the rest of the test needs, and
  `Issue.record` when a pattern match fails.
- A comment above the test says why it exists and which failure it guards against. Many tests
  quote the question that went wrong.
- Use a fixed date (`ReferenceClock.datasetEnd`), never the real clock, and seeded synthetic
  data, so a test gives the same result on every machine.
- When a rule or a sentence comes from the contract, read it from the contract. Find the
  repository root from `#filePath`, as `SpecSentencesTests` does, load the JSON, and compare.
  Include one check that fails if the file cannot be read or the key has moved, so the test
  cannot pass by comparing nothing.
- When a reference pack exists for the case, quote its question and its text exactly and say
  which file it came from.
- A test that pins a known disagreement with the contract must fail when the disagreement is
  resolved. Assert the specific wrong value, not a loose property both versions satisfy.

### What "done" means for a pull request

- The package tests pass, and you say how you ran them.
- The contract and the layer agree. If you changed behaviour, the rule in `spec/` changed first
  and a test reads it. If you changed an instruction file, the generated Swift is regenerated
  and committed.
- New behaviour has a test that would fail without your change.
- The documents that describe what you touched are updated: this guide's recipes, the README in
  the folder you changed, `spec/README.md` for a contract rule, `spec/examples/README.md` for a
  reference pack.
- No secrets, no real health data, no run results, no answer keys in anything a model can see.
- You state what you could not verify, most often "the iOS app was not built".

## Conventions

### Branches

History uses a short lowercase prefix, a slash, and a hyphenated topic:
`feature/terminal-benchmark-runner`, `fix/benchmark-baseline-accuracy`, or the author's handle
as the prefix (`<handle>/context-eval-spec`). Any of these is fine. Work on a branch and open a
pull request against `main`; changes reach `main` through merged pull requests.

### Commit messages

What the history actually looks like:

- The subject is a plain sentence in sentence case with no trailing full stop and no type prefix
  such as `feat:`. It states what is now true or what was done:
  `A recorded zero is not a missing day, and "exercise" means workout time`,
  `Stop runs from reporting a configuration they did not use`,
  `Embed instructions v18/v10/v9, and read their versions from the contract`.
- Many subjects open with the area and a colon: `Context contract: ...`, `Console: ...`,
  `Resolver: ...`, `Grouping: ...`, `Periods: ...`. Contract changes always use
  `Context contract:`.
- The body is wrapped at about 78 columns and explains what was wrong, why it mattered and what
  changed, often with the question that exposed it. Contract commits list each rule change as a
  bullet and end with the new instruction versions.

Follow that style, with one difference: older messages cite internal tracker numbers, which mean
nothing outside the team. Reference a GitHub issue instead.

Keep one logical change per commit. A contract change, the layer change that conforms to it and
the tests that pin it belong together. An unrelated tidy-up does not. Do not reformat Swift
files you are not otherwise changing; it buries the real diff.

### Pull requests

Keep a pull request to one topic and say in the description:

- what changed and why, in plain words;
- how you verified it, including the test count;
- whether the contract changed, whether the instructions were regenerated, and whether the app
  needs a rebuild to pick the change up;
- whether any evaluation arm would now answer a question differently, and which.

### Areas that need extra care

- **The iOS app cannot be tested without a Mac and a device.** It needs Xcode 26 and an iPhone
  15 Pro or later with Apple Intelligence. Adding a case to `HealthMetric` or `PlanOperation`
  deliberately breaks every exhaustive `switch`, including the ones in the app
  (`VitalContext/App/Services/HealthKitService.swift`, `SupabaseDatasetSource.swift`), so a
  package change can break the app build without any package test failing. If you could not
  build the app, say so plainly so a reviewer with a Mac knows to.
- **Contract changes affect every arm of the evaluation.** A new instruction version changes
  every answer that arm gives, changes the token budget left for facts, and makes new results
  incomparable with old ones. The published results belong to the instruction versions and
  settings they were run with.
- **`HealthMetric` cases are append-only.** The synthetic source salts its random generator with
  the case's position, so inserting or reordering a case silently changes every other metric's
  synthetic values.
- **Stored rows outlive the code.** The raw values of `Codable` enums are written into the
  experiment log. Renaming one needs tolerant decoding of the old value;
  `StratificationSpec.init(from:)` in `Sources/HealthDataKit/Query.swift` shows the pattern.
- **Settings that change an answer must be recorded with the run.** The meaning of "last week"
  (`PeriodBasis`) and the guardrail policy (`GuardrailPolicy`) both change answers. A new
  setting of that kind needs a field in the results file and a default that matches the
  evaluation.
- **Ablation switches must fail realistically.** When a section of the pack is switched off for
  an experiment, the fallback reproduces the naive mistake (for example, dividing by expected
  days and so counting a missing day as zero). A switch that quietly stays correct measures
  nothing. See [docs/SemanticLayerKit.md](docs/SemanticLayerKit.md).

## How do I ...

Each recipe names the real files. Paths that start with `Sources/` or `Tests/` are inside
`Packages/HealthSemanticCore/`.

### Add a new health metric

Example: deep sleep minutes, which the contract and the synthetic dataset both define and the
layer does not yet have.

1. Check the contract names it: the id in `global.metric_identifiers` in
   `spec/context_routing_rules.json` and in the metric list of `spec/fact_pack.schema.json`, its
   unit under `canonical_units` and its spoken name under `measurement_labels` in
   `spec/display_conventions.yaml`. If it is missing, that is a contract change and comes first.
2. `Sources/HealthDataKit/Metric.swift`: append a case to `HealthMetric` (at the end, never in
   the middle) and fill in `kind` and `canonicalUnit`.
3. `Sources/HealthDataKit/MetricRegistry.swift`: add a `MetricDefinition` and list it in `all`.
   Leave `inScope` false unless you also mean to add it to `GenerableMetric` in
   `MetricDefinition.swift`, which is the set the on-device model may choose from;
   `MetricRegistryTests` holds the two in step.
4. `Sources/SemanticLayerKit/Format/MetricID.swift`: the contract id, the label used in
   model-facing text, and whether it is counted in days or nights.
5. `Sources/SemanticLayerKit/Format/ValueFormatter.swift`: how the value is rendered and
   rounded, and the phrase for its precision. The compiler points at each `switch` to extend.
6. `Sources/SemanticKit/BaselineSemanticResolver.swift`, `metricSynonyms`: the phrases that name
   it. The table is matched longest phrase first, so check that a shorter existing synonym
   ("sleep") does not swallow yours and that yours does not swallow a longer one. If the
   contract lists the metric for cause questions, add it to `causeList` in
   `BaselineSemanticResolver+Several.swift`, in the contract's order.
7. The data sources: `Sources/SyntheticSource/SyntheticSource.swift`, the console's
   `tools/vc-console/Sources/VCConsole/BridgeDatasetSource.swift` (the dataset variable id), and
   in the app `VitalContext/App/Services/SupabaseDatasetSource.swift` and `HealthKitService.swift`
   (the HealthKit mapping, or `nil` with a comment when there is no single quantity type).
8. The no-layer arm's tool lists the metric names in its description text, in two places:
   `Sources/InferenceKit/BaselineInference.swift` and
   `tools/vc-console/Sources/VCConsole/BaselineToolLoop.swift`. Add the name to both, or that
   arm will not know the metric exists.
9. Tests: follow `PromotedMetricTests.swift` and `WorkoutMetricTests.swift`. Cover resolution
   (including the longest-match case), formatting, and one pack that states the value.
10. If a benchmark question was skipped for lack of this metric, re-check it against the
    question's own text and update `tools/vc-console/benchmark/blocked.yaml`.

### Add or change a question class or a routing rule

1. Start in `spec/question_classes.json`: the class, its cues, its examples, what the pack must
   carry (`required`) and must not carry (`kept_out`), and its reference packs
   (`example_packs`). If the rule changes which sections a pack has or a fixed sentence, change
   `spec/context_routing_rules.json` too, and add or update the reference pack (next recipe).
2. If the rule depends on a word list, update the transcribed copy in
   `Sources/SemanticKit/SpecQuestionClasses.swift`. `SpecQuestionClassesTests` compares those
   lists with the JSON, so the two cannot drift unnoticed.
3. Routing lives in `Sources/SemanticKit/BaselineSemanticResolver.swift`. Declines go in
   `refusal(in:metricMatched:measurement:stated:)`, in the contract's order of precedence. A new
   outcome is a case of `SemanticResolverError` (same file); a clarification supplies its reason
   and candidate readings through the error's `clarification` property. A new kind of
   answerable question is resolved further down in
   `resolve(question:now:priorContext:recordStart:)` and in the `+Grouped`, `+Several`,
   `+Periods` and `+CalendarUnits` extensions.
4. Wording for a refusal goes in `Sources/SemanticLayerKit/Pack/Refusals.swift` (`RefusalKind`),
   copied exactly from the reference pack. Refusal and clarification packs are built by
   `FactPackBuilder.refuse` and `FactPackBuilder.clarify`.
5. Check the callers that turn a resolver error into a pack:
   `tools/vc-console/Sources/VCConsole/Pipeline.swift` (`runSemantic`) and, in the app,
   `VitalContext/App/ViewModels/ChatViewModel.swift`.
6. Tests go in `Tests/HealthSemanticCoreTests/DeclineRoutingTests.swift`: the contract's own
   example questions for the class, the exact text of the refusal against its reference pack,
   and a precedence test if the new rule could be shadowed by, or could shadow, another.
7. If the model also has to behave differently, that is an instruction change: follow
   "Regenerate the embedded instructions" above.

### Add a new reference fact pack with its rendering

A reference pack is the contract's statement of the correct output for one question, one
synthetic person and one reference date.

1. Add `spec/examples/<name>.json`, valid against `spec/fact_pack.schema.json`. The existing
   packs are the pattern; the name starts with the operation (`value_`, `compare_`, `trend_`,
   `stratified_`, `clarify_`, `refuse_`). Figures come from the synthetic dataset, never from
   real data. Every number in a section's `content` must appear in that section's `values`, in
   canonical units, and `tokenCount` is the section text's length in characters divided by four,
   rounded up.
2. For a pack in the full representation with nothing switched off (not a daily-rows, reduced,
   degraded or single-section-ablation variant), add `spec/examples/renderings/<name>.txt`
   showing the same facts as the model would see them in the three renderings,
   `=== prose ===`, `=== fields ===` and `=== json ===`, following
   `spec/display_conventions.yaml`. Copy the layout of an existing file.
3. Add a row to the table in `spec/examples/README.md` (person, reference date, representation,
   operation, question, source call, notes) and update the pack count in `spec/README.md`.
4. List the pack under `example_packs` for its class in `spec/question_classes.json`. For
   `stratified_` packs this is checked: `StratifiedGoldenTests` fails if the directory and that
   list disagree in either direction.
5. Pin the layer to it. For a grouped pack the golden tests pick it up automatically. For
   anything else add a test that builds the pack for the same question and compares the text and
   the values with the file, or quotes the file's text exactly as `DeclineRoutingTests` does.
6. If the layer cannot produce the pack yet, that is expected: the contract leads. Either
   implement it in the same pull request or open an issue naming the pack, so the gap is visible.

### Add a new inference engine to the console

The console has four engines: `echo` (no model), `claude` (the Claude command-line tool on a
subscription, which the team's evaluation used), and `openai` and `anthropic` (the vendor's API
with your own key). [GETTING_STARTED.md](GETTING_STARTED.md) describes how to use them. The
last two are the pattern to copy for a new vendor, and adding one touches two files.

1. **Python, in `tools/vc-console/bridge/vc_bridge.py`.** The bridge is where a model is
   actually called, and every engine there is one function: a prompt and a model name in, and
   either `{"text": ..., "usage": ...}` or `{"error": ...}` out. `run_openai` and
   `run_anthropic` are the references. Write `run_<vendor>`, add its name to `PROVIDERS`, add a
   branch to `complete()`, and add a line to `provider_status()`. Both routes that reach a model
   (`/answer` for the layer arms, `/baseline` for the tool loop) go through `complete()`, so
   one function serves both.
2. **Swift, in `tools/vc-console/Sources/VCConsole/ClaudeBridgeEngine.swift`.** Add a case to
   the `BridgeProvider` enum with its engine name, its `identifierPrefix`, its label and its
   default model. `--engine`, `:engine`, `VC_ENGINE`, the banner and the model identifier all
   read from that enum, so nothing else in the console needs to change.
3. **Keys.** Read credentials from environment variables in the bridge process, preferably by
   letting the vendor's SDK find them. Never read them from a file in the repository, never log
   them, never write them into a results file, and never send them to the Swift side. Report an
   authentication failure in your own words: a vendor's 401 message can quote part of the key.
4. **No fallback.** An engine runs only when a request names it. Do not make one engine fall
   back to another: a row must never carry a model other than the one it names, and a run on a
   subscription must never move to metered billing because a key happened to be set.
5. **Records.** The reply's `usage` should carry the vendor's own token counts, the model that
   actually answered, and `includes_harness_prompt: False`. `ModelUsage.swift` parses it.
6. **Tests.** The existing engines were tested against a local mock of each vendor's API, with
   the real SDK and a fake key, so that no test spends money. Do the same, and cover at least a
   normal reply, a rejected key, an unknown model, a refusal, a truncated reply and missing
   credentials.
7. Update the engine table in `tools/vc-console/README.md`.

A different kind of engine, one that does not go through the bridge at all, is a type that
conforms to the package's `InferenceEngine` protocol (`modelIdentifier`, `availability()`,
`answer(question:context:estimatedTokens:)`) and is constructed in `Pipeline.swift`. The
no-layer arm does not go through `InferenceEngine`: it runs a tool loop in
`BaselineToolLoop.swift`, so an engine that should run both arms needs both paths.

An engine must not change what the model is shown. The instructions, the pack and the question
are the experiment; the engine only carries them.

## What to go after

Every item below was checked against the code when this guide was written. Each says what is
wrong or missing, where it is, and what a good fix looks like. If you find one already fixed,
please remove it from this list in your pull request.

### Good first contributions

**Add continuous integration.**
There is none: the repository has no `.github/` directory, so nothing runs the tests when a pull
request is opened. At least once during the project the main branch sat with failing tests
because nobody ran them before merging. A good fix is one workflow that checks out the
repository with LF line endings, runs `swift test` in the `swift:6.1` container from
`Packages/HealthSemanticCore` (with the repository root as the working tree, since tests read
`spec/`), then runs `python tools/generate-instructions.py` and fails if
`SpecInstructions.generated.swift` differs from what is committed.

**Make a benchmark push survive a batch that mixes answered and declined rows.**
`push_runs` in `tools/vc-console/bridge/vc_bridge.py` sends every row in one JSON array.
`BenchmarkRunner.record()` adds groups of keys only when they exist (the plan, the result, the
model output, the pack, the usage), so an answered row, a declined row and an abstained row have
different key sets, and the database API rejects the whole array with error `PGRST102`, "All
object keys must match". Fix it in `push_runs`: group the rows by their exact set of keys and
send one request per group. Do not pad missing keys with `null`: `insufficient_data` and
`refused` are `NOT NULL` columns with defaults (`backend/migrations/0001_schema.sql`), and an
explicit null overrides the default and fails.

**Let an existing results file be pushed without re-running the benchmark.**
`--push` only exists as part of a benchmark run (`App.swift`, the `--bench` branch, and
`bench.ps1 -Push`). If the push fails, the only way to retry is to run every question again,
which costs model calls and produces different answers. Add an option that reads a results file
and posts its `results` to the bridge's `/runs` route through the existing `pushToSupabase`. It
must apply the same two guards the live path applies, read from the file's `run` header: the
data source was the dataset, and the period settings were the evaluation defaults.

**Stop the scorer crashing on a value the pack deliberately withholds.**
In `main()` of `tools/vc-console/benchmark/compare.py`, the comparison calls `float(actual)` on
the pack's value. When the layer names a figure and withholds it (for example a difference
between two thinly recorded periods), the results file stores JSON `null`
(`BenchmarkRunner.swift`, the `json` helper for optional values), and `float(None)` raises. Check
for `None` first and print a distinct "withheld by the pack" line with its own count, so a
withheld value is neither a match nor a crash.

**Compare every count exactly in the scorer.**
`compare.py` treats seven day-count names as exact (`TOLERANCE`) and gives everything else
`DEFAULT_TOLERANCE = 2.0`. The layer emits other counts that therefore match when they are off
by two: `n_periods`, `n_periods_in_range`, `n_periods_thin`, `n_periods_outside`,
`n_periods_excluded`, `n_in_period`, `n_short`, `n_devices`, `recorded_zero_days`,
`recorded_positive_days` and `missing_days`. Group counts are also written with a group prefix
(`bucket1.n_in_period`), which a lookup by full name misses. Decide exactness by rule in
`close()`: look at the last dot-separated part of the key, and treat a name that starts with
`n_` or ends with `_days` as a count. Add a small test for `close()`.

**Finish hardening the bridge.**
The bridge listens on loopback only and refuses requests a web page could send (`refusal_for`
in `vc_bridge.py`). Three smaller things are still open. The `/benchmark` and
`/benchmark_cases` routes open a file path taken from the request (`load_benchmark`,
`_read_blocked`) and include the YAML parser's message in the error; confine the path to
`tools/vc-console/benchmark/` and return a fixed error. The `/runs` route upserts whatever
column names the request carries; accept only the known ones. And the `claude` engine starts
the command-line tool with its tools available and inside the repository (`run_cli`); run it in
an empty temporary directory with tools switched off. An optional shared token, set in one
environment variable and sent by the console in a header, would also protect a machine that
several people log in to.

**Add deep sleep and REM sleep.**
`deep_sleep_minutes` and `rem_sleep_minutes` are in the contract's metric list and in the
synthetic dataset, and `HealthMetric` has no case for either, so one benchmark question is
skipped both with and without the layer (`tools/vc-console/benchmark/blocked.yaml`). Follow
"Add a new health metric" above. `sleep_consistency` is the third contract metric with no case;
it is a derived figure (the spread of bedtime over 28 nights), so it is a little more work.

**Say "on the day before" in the two sentences that still omit it.**
When a question pairs each night with the day before it ("nights following days with at least
30 minutes of exercise"), the layer pairs them correctly and says so in one sentence. The
contract's reference pack `spec/examples/stratified_bands_sleep_after_steps.json` and the rule
at `operations.stratifiedCompare.grain.lag` in `spec/context_routing_rules.json` also name the
lag in the sentence that says how the nights were split and in the sentence that counts nights
with both measurements. Both are in
`Sources/SemanticLayerKit/Pack/FactPackBuilder+Grouped.swift` and each needs one conditional
clause when the plan's `lagDays` is -1. The reference pack is the test.

**Give the console a launcher for macOS and Linux.**
`tools/vc-console` ships two launch scripts, `run.ps1` and `bench.ps1`, and both are
PowerShell. Little in the console itself is tied to Windows: the Swift side runs in a container
and the bridge is plain Python, and [GETTING_STARTED.md](GETTING_STARTED.md) gives the commands
to start both by hand. Shell equivalents of the two scripts, with the same checks (is the
bridge up, does it have dataset credentials), would open the console to everyone else.

**Make `:arm` in the chat set the whole arm.**
An arm is a named evaluation configuration (`LayerConfig.arm`). On a benchmark run the `--arm`
flag copies every field the arm defines into the settings (`App.swift`, the `--bench` branch).
The `:arm` command in the interactive chat (`handleCommand`, `case "arm"`) copies only three:
the representation and two section switches. So `:arm DEGRADED` runs the full pack while
printing "arm → DEGRADED", and its usage line does not mention DEGRADED at all. Move the copy
into one function that both call, and add a test that the two paths produce the same
`layerConfig.hash` for every arm.

**Give a raw-rows run the daily instructions in the console.**
The contract has one instruction text for a model that is handed finished facts, which forbids
arithmetic, and another for a model that is handed daily rows, which requires it. The app
chooses by context strategy: anything that is not a fact pack gets the daily text
(`PipelineRunner.swift`). The console chooses by representation (`Settings.instructionsArm` in
`App.swift`), so a run with `--strategy raw` sends raw rows with instructions that forbid
adding them up. The two front ends are supposed to be the same pipeline. Make the console's
rule match the app's, and record in the results file which instruction text a run used (it
already does, as `instructions_version`).

### Medium

**Compare the two periods a question names, not the one before them.**
"How are my steps this month compared with last month?" is the question of the contract's own
reference pack `spec/examples/compare_steps_this_month.json`, whose rendering compares 1 to 20
September with August. The resolver instead takes "last month" as the period asked about and
compares it with the month before: August against July. "This week compared with last week"
does the same. The answer is well formed and about the wrong pair of periods, which is the
worst kind of wrong. The period parsing is in `BaselineSemanticResolver.swift`: when a
question names two periods, the first is the one asked about and the second is what it is
compared with. The reference pack is the test, including its sentence that the month is still
in progress and its per-recorded-day comparison of two periods of different length.

**Ask, when half of a grouped question is understood.**
"In the last 90 days, do I sleep longer after days I work out?" is answered with the plain
average of time asleep over 90 days. The resolver finds the measurement and the period, does
not recognise "work out" as two words or "after days I" as a grouping, and drops that half of
the question without saying so. The same question with no period is handled correctly: the
layer asks for one. A question that contains a grouping phrase the resolver cannot build
("after days", "on days when", "on nights following") should get the contract's clarifying
reply and never a plain value. Add the wording to `GroupedResolverTests`.

**Record whether a run answered, declined, abstained or asked for clarification.**
Each row in the results file has a `status` (`ok`, `refused`, `abstained`, `clarified`,
`error`), and `push_runs` strips it before upload because the table has no such column. The
`refused` column does not fill the gap: it is copied from the engine's reply, which the bridge
always sets to false, so a question the layer declined looks like an ordinary answer in the
table. The table has a nullable `intent` text column that nothing writes
(`backend/migrations/0005_benchmark_runs.sql`). A good fix adds a migration for a status column
(or defines `intent` to carry it, if the contract's answer, clarify and refuse are enough),
stops stripping the field, and sets `refused` from the layer's own decision.

**Record the two run settings that change answers.**
The period basis (what "last week" means) and the guardrail policy (whether a medical question
that quotes the person's own figures is declined outright) both change answers. The console
writes both into every row, and `push_runs` strips both because the table lacks the columns. The
SQL is written out in a comment at the strip list. The fix is a migration adding
`period_basis jsonb` and `guardrail_policy text`, deleting those two names from the strip list,
and then relaxing the guard in `BenchmarkRunner.run` that refuses to push a run with a
non-default period basis, since such a run would now be labelled.

**Give the database one ordered set of migrations.**
There are two migration directories with no shared order: `backend/migrations/` (numbered) and
`supabase/migrations/` (dated). A dated file drops and rebuilds `benchmark_questions` with
`cascade`, which removes two views the numbered files create: `benchmark_summary` (in `0005`) and
`v_benchmark_cost` (in `0006`). `benchmark_summary` cannot be recreated as written, because it
selects columns the rebuilt table no longer has, and nothing in the repository reads it. A good
fix is a single ordered sequence that builds a working database from empty, deletes
`benchmark_summary`, and recreates `v_benchmark_cost` after the rebuild.

**Decide what the accuracy column means, or remove it.**
The `condition_summary` view (`backend/migrations/0003_views.sql`) reports `accuracy` as the
average of `is_correct`, and nothing in the repository writes `is_correct`, so the column is
always null. Scoring was done by human reviewers with partial credit and never returned to the
database, although columns for a score, a rationale and a scorer exist. Either drop `accuracy`
from the view, or build the path that stores a reviewer's score and say who may write it. The
scorer script should not write its own verdict there: it checks figures, it does not grade
answers.

**Make the layer's JSON validate against the contract's schema.**
Three names differ. `SectionStatus.dropped` (`Sources/SemanticLayerKit/Pack/FactPack.swift`) is
written as `dropped` where `spec/fact_pack.schema.json` says `droppedForBudget`.
`PlanOperation.comparison` (`Sources/HealthDataKit/Query.swift`) is written as `comparison`
where the schema says `compare`. The schema also has `notInRepresentation`, for a section an arm
never carries, and the layer has no such case. No answer changes, but a consumer validating the
output rejects it. The fix needs tolerant decoding of the old values, because rows already
stored use them, and a test that checks the layer's raw values against the schema's lists.

**Bring the off-topic rule in line with the contract.**
The contract says a question that names one of the person's measurements is off-topic only when
it asks what the measurement is ("What is heart rate variability?"), and that a data question
joined to an unrelated request is answered for the data part
(`off_topic` in `spec/question_classes.json`, the `rule` under `off_topic_words`). Reading
`isOffTopic(in:metricMatched:)` in `BaselineSemanticResolver.swift`, a question that names a
measurement without "my" or "I" is declined whenever a general-knowledge opening such as "what
is" or "tell me about" appears at its start or anywhere inside it. That would decline "What is
the resting heart rate in August?" and "Compare sleep in the last 30 days, then tell me about
the weather", both of which the contract says to answer. No test covers either. Add the
contract's examples to `DeclineRoutingTests` first to confirm, then implement the rule as
written: the opening at the start, an optional article, the measurement's name, and then the end
of the question or "mean" or "measure".

**Carry the whole follow-up, not only the measurement.**
The contract says a follow-up that names no measurement ("What about last month?") takes the
previous question's measurement, operation and aggregator (`follow_up` in
`spec/question_classes.json`, the `carries` field), so that after a question about an average
the follow-up gives the month's average and not its total; the reference pack is
`spec/examples/value_steps_average_follow_up.json`. `ConversationAnchor`
(`Sources/HealthDataKit/ConversationAnchor.swift`) holds the previous measurement and a window
label only, and the resolver reads only the measurement from it. Extend the anchor, fill it in
both callers (`App.swift` in the console, `ChatViewModel.swift` in the app), use it in the
resolver only when the follow-up's own words name nothing else, and pin it with the reference
pack. Declines must still be routed before the anchor is read.

**Generate the safety word lists from the contract.**
`Sources/SemanticKit/SpecQuestionClasses.swift` is a hand transcription of the word lists in
`spec/question_classes.json`, and its header still describes the contract file as living on
another branch. A test keeps the copy honest, but a hand copy is how an earlier list came to both
over-match and under-match. Extend `tools/generate-instructions.py`, or add a sibling script, to
generate this file the way the instructions are generated, and correct the stale header.

**Build the fields and JSON renderings.**
The contract defines three ways to show a pack to the model (prose, labelled fields, one line of
JSON) and ships 66 reference renderings in `spec/examples/renderings/`. The layer stores the
choice in `LayerConfig.rendering`, but `FactPack.rendered` always joins the sections' prose, so
two of the three renderings cannot be run. Implement them from the `renderings` section of
`spec/display_conventions.yaml`, with golden tests against the reference files, and add a
console switch. Section selection and the token budget stay on the prose pack, as the contract
requires.

**Make the "usual level" section reachable.**
`FactPackBuilder.build` accepts a baseline window (the 28 days before the period) and builds a
section stating the person's own usual level. Neither caller passes one: the `ContextBuilder`
protocol the app uses has no parameter for it (`Sources/HealthDataKit/Protocols.swift`), and
the console's `Pipeline.swift` omits it too. So the full pack and the reduced pack differ less
than the design intends, and one benchmark question ("is a resting heart rate around 49 unusually
low for me?") is skipped. The fix fetches the baseline window when the contract's trigger says
the section applies and passes it through, which for the app means widening the protocol.

**Apply the contract's per-question token ceilings, or retire them.**
`PackIntent` carries the contract's ceilings, and `PackIntent.forOperation` exists to give a
grouped question the wider one. It is called only by a test, which asserts the constant and not
that any pack is built with it. The console always sets `tokenBudgetOverride` (`Settings` in
`App.swift`), so the per-question ceilings never apply to a console run. Either wire
`forOperation` into the builder when no override is given and make the test build a grouped pack
and check the budget it ran under, or remove the mechanism. This changes the budget every grouped
question runs under, so it changes evaluation results; say so in the pull request.

**Add the operations the contract defines and the layer lacks.**
The contract has `distribution`, `streak` and `sourceBreakdown`, each with reference packs in
`spec/examples/`. `PlanOperation` has no case for any of them. `distribution` and `streak` need a
resolver rule and a builder section. `sourceBreakdown` also needs a data-layer change, because
`HealthResult` (`Sources/HealthDataKit/Result.swift`) carries source names only, with no
per-source values and no date a source was first seen, so neither arm can say when a watch was
replaced.

**Cover the question shapes the benchmark still skips.**
`tools/vc-console/benchmark/blocked.yaml` lists, per arm, the benchmark questions the
implementation cannot express and why. Besides the items above, three shapes remain: the days on
which several measurements are all missing at once (the layer can report several measurements
over a period but cannot intersect them), the whole record as the comparison window ("the last
28 days against my full record"), and the separate sleep sessions within one day (both arms see
one daily value). Each is a resolver change plus a pack shape, and each should start from a
contract rule and a reference pack.

**Resolve dates more than a year back.**
`mostRecent(month:day:onOrBefore:)` in `BaselineSemanticResolver.swift` looks at the reference
year and the year before, so a named date more than about thirteen months back resolves to the
wrong year or not at all. The synthetic record is 400 days long, so no test reaches it; a real
Health record will. The fix needs a decision first, written into the contract: what "last March"
means when the record holds two.

**Let week-level grouping be tested inside the package.**
`SyntheticSource` leaves out every ninth day on purpose, and the contract only groups a week
when its grouping measurement is recorded on every day, so on the in-package generator a
week-level question always falls below the minimum
(`weekGrainOnTheSyntheticSourceFallsBelowTheFloorAndSaysSo` records this). A generator option
for fully recorded stretches, added without disturbing the existing seeded values, would let the
week-level path be tested end to end without the dataset.

**Make declines and clarifications plan outcomes instead of thrown errors.**
The contract treats "answer", "clarify" and "refuse" as outcomes of planning. The resolver
signals the last two by throwing `SemanticResolverError`, and each caller converts the error
into a pack: `Pipeline.swift` in the console and `ChatViewModel.swift` in the app. Two
conversions can drift, and a caller that forgets one prints a raw error where a safety sentence
belongs. Returning an outcome that the builder turns into a pack in one place would make the
safe behaviour the only behaviour.

### Larger and research directions

**Read sleep and workouts from HealthKit on the device.**
The live HealthKit source maps simple quantities only. For time asleep, bedtime, sleep
efficiency and workout time it returns no mapping, and availability reports that sleep is not
available from HealthKit yet (`VitalContext/App/Services/HealthKitService.swift`), so on a real
phone those measures come from the synthetic dataset. The missing work is assembling a night
from sleep-stage samples (asleep states only, overlapping intervals merged, the night dated by
the morning it ends), summing workouts from workout samples, and the two normalization rules
that work on raw samples (sleep-interval merge and time-zone attribution), which exist as flags
and have no implementation. This needs a Mac and a device, and it is the largest step between
this research prototype and something a person could use on their own data.

**Count tokens with the device's own tokenizer.**
Every token figure in the layer is an estimate, characters divided by four
(`HeuristicTokenCounter` in `Sources/SemanticLayerKit/Pack/TokenCounter.swift`). The contract
says the device should read the window size at run time and count each request with the system
model's own counter. `TokenCounting` is the seam: a device-backed counter in the app, recorded
under its own tokenizer name so its counts are never mixed with estimates. It would show how
much room the on-device arms really have.

**More accuracy on the device, inside the same window.**
With the layer, Apple's on-device model answered 24 of 40 questions correctly and Claude Opus
answered 40 of 40. Both were given facts computed by the same code; the smaller model more often
dropped or garbled them when writing. Directions that stay within 4,096 tokens: shorter
instructions (they take about two thirds of the window today, and every edit is a versioned
contract change), the fields and JSON renderings above, and the grounding check. That check
already measures how many of the model's numbers trace back to the pack (`GroundingVerifier`),
and it has an enforcement mode that replaces an ungrounded answer with the deterministic
template (`TemplateRenderer`), which no caller uses. Whether enforcing it raises accuracy
without hiding failures is an open, measurable question.

**A stronger resolver.**
`BaselineSemanticResolver` is keyword and pattern matching. It is predictable and testable, and
it abstains on phrasings outside its tables. A learned or model-assisted resolver could sit
behind the same `SemanticResolver` protocol, with two conditions: the safety routing stays in
code and runs first, and the new resolver is evaluated on paraphrases of the benchmark
questions, not only their exact wording.

**More kinds of personal context.**
The project's stated next step is to extend the same architecture from health measurements to
daily activity (working hours, routines) and then to broader context (calendars, habits, how
the person feels), always with permission and always on the phone. The seams are the
`HealthDataSource` protocol and the metric registry, and grouping one measure by another already
exists. The limits do not move: nothing leaves the device, and the app describes associations in
the person's own data without diagnosing or claiming causes.

**A larger, independently graded benchmark.**
The evaluation used 40 questions across two synthetic profiles, graded by human reviewers
against written rules. A stronger benchmark would have more questions and profiles, paraphrased
wordings, graders who did not build the system, agreement between graders reported, and the
numeric half of the scoring automated and stored with each run. Whatever its size, it must keep
the property in principle 7.

**Conversation.**
Each question is answered independently, with a fresh model session. The only thing carried
from the previous turn is which measurement it was about, so that "What about last month?" can
be resolved (`ConversationAnchor`). Real follow-up conversation, inside a 4,096-token window and
without letting an earlier turn weaken a safety decision, is unexplored.

## Reporting a security issue

Please do not open a public issue for a vulnerability, a leaked credential, or anything that
could expose a person's health data. Follow [SECURITY.md](SECURITY.md).

## Licence of contributions

VitalContext is dual licensed under the MIT licence ([LICENSE-MIT](LICENSE-MIT)) or the Apache
License, Version 2.0 ([LICENSE-APACHE](LICENSE-APACHE)), at your option. Unless you state
otherwise, any contribution you intentionally submit for inclusion in the project is licensed
under the same terms, MIT OR Apache-2.0, without any additional terms or conditions. Only submit
work you have the right to license this way.
