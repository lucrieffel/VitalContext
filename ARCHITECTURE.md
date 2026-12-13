# VitalContext architecture

How the iPhone app is built, and how it uses the shared Swift package. This documents the
*current* implementation, not aspirations. For what the project is and how the semantic layer
works, read [README.md](README.md) first. For installing and running, see
[GETTING_STARTED.md](GETTING_STARTED.md).

VitalContext answers natural-language questions about a person's health data using Apple's
on-device model, through the Foundation Models framework. While an experiment session is active
it also writes one row per answered question to Supabase, a hosted database. It is research
instrumentation, not a consumer product.

---

## 1. Two-part layout

The code is split so that the core can be built and tested without the iOS app, on a Mac or in
a Linux container.

```text
<repo root>/
├── Packages/HealthSemanticCore/   # Local Swift package: the platform-independent core
│   └── Sources/
│       ├── HealthDataKit/         # Domain types + protocols. Depends on nothing.
│       ├── SemanticKit/           # The resolver: question → QueryPlan, or a typed decline
│       ├── SemanticLayerKit/      # The computation and the fact pack
│       ├── InferenceKit/          # The model behind a protocol, and its instructions
│       └── SyntheticSource/       # Deterministic, seeded stand-in for HealthKit
├── VitalContext/                  # The iOS app's sources
│   └── App/                       # AppEnvironment, Root, Router, Services, ViewModels, Views, …
├── VitalContext.xcodeproj/        # The Xcode project
├── VitalContextTests/             # The app's Xcode test targets
├── VitalContextUITests/
├── spec/                          # The context contract the package conforms to
├── tools/vc-console/              # Terminal stand-in for the chat screen, and benchmark runner
├── backend/migrations/            # Supabase SQL (schema, row-level security, views)
├── supabase/migrations/           # Later Supabase SQL (benchmark tables, flattened columns)
├── VitalContext_ Dataset/         # The synthetic dataset's dictionary and loader scripts
└── frontend/                      # Version.xcconfig, Secrets.xcconfig.example
```

**Invariant:** `HealthSemanticCore` imports neither `HealthKit` nor `UIKit`. It builds and
`swift test`s with no device, no entitlements, and no HealthKit. That property is why the
package exists. Anything platform-specific (HealthKit, SwiftUI, Supabase) lives in the app.

The app target links four of the package's libraries (`HealthDataKit`, `SemanticKit`,
`InferenceKit`, `SyntheticSource`) plus `supabase-swift`. `SemanticLayerKit` reaches the app
through `SemanticKit`, which depends on it, so the app never imports it by name. Almost all
app-side code that touches the package is written behind `#if canImport(HealthDataKit)`, a
historical artifact of building the app before the package was linked; it now always compiles
in.

---

## 2. Layered dependency flow

```text
        Views (SwiftUI)
            │  @ObservedObject
        ViewModels ──────────────► AppEnvironment.shared / UserData.shared
            │                              │
        Services (app)                     │
   ┌────────┼──────────────────┐           │
HealthKitService          PipelineRunner   SupabaseService / ExperimentLogger / Outbox
SupabaseDatasetSource          │           │
   │                           │      (supabase-swift)
   └──── conform ──────────────┤
                               ▼
        HealthSemanticCore (package)
   HealthDataKit  SemanticKit  SemanticLayerKit  InferenceKit  SyntheticSource
```

- **No HealthKit type crosses the `HealthDataSource` boundary.** `HKQuantity`, `HKStatistics`,
  etc. never leave `HealthKitService`; everything above it speaks `HealthDataKit` domain types.
  The same holds for Supabase types and `SupabaseDatasetSource`.
- ViewModels are hung off `AppEnvironment.shared` and observed with `@ObservedObject`. There is
  no `@EnvironmentObject` and no Combine pipelines (only `ObservableObject`/`@Published`).

---

## 3. The package (`HealthSemanticCore`)

This section is a map. The [package README](Packages/HealthSemanticCore/README.md) lists what
each module holds, and "How the semantic layer works" in the root README explains the
mechanism.

### HealthDataKit: the contracts (depends on nothing)

The domain vocabulary and four protocols that everything else implements:

- **Vocabulary:** `HealthMetric`, with 13 cases (resting heart rate, heart rate, step count,
  active energy, exercise time, sleep duration, heart rate variability, respiratory rate, sleep
  onset time, sleep efficiency, workout duration, walking distance, VO2 max), each with a
  `MetricKind` (discrete / cumulative / interval) and a canonical unit; `MetricRegistry`, which
  holds one `MetricDefinition` per metric; `Aggregation`; `BucketGranularity`; `SourcePolicy`;
  `NormalizationFlags` (7 named boolean rules).
- **Query side:** `HealthQuery` (schema version, metric, start/end, aggregation, granularity,
  source policy) and `QueryPlan`. A plan has an operation (`value`, `comparison`, `trend`,
  `extremum`, `series` or `stratifiedCompare`, the last being a grouped comparison), a primary
  query, an optional comparison query, human labels, the resolver version and a confidence. A
  grouped plan also says how the groups are formed (`stratifyBy`), and a plan about a cause
  lists several metrics.
- **Result side:** `MetricBucket`, `Coverage` (expected/observed/missing), `HealthResult`
  (summary, buckets, coverage, sources, and the normalization rules that actually fired).
- **Inference:** `StructuredAnswer`, `InferenceOutput`, `ModelAvailabilityState`.
- **Run settings:** `PeriodBasis` (what "last week" means), `GuardrailPolicy` (how a medical
  question is declined) and `ReferenceClock` (the fixed day and time zone for dataset runs).
- **Protocols:** `HealthDataSource`, `SemanticResolver`, `ContextBuilder`, `InferenceEngine`.
- **`Normalization.apply(to:flags:aggregation:)`**: the bucket-level normalization rules
  (see §7), applied identically by every data source.

### SemanticKit: question → plan

- `BaselineSemanticResolver` (version `semantic-baseline-1`): a keyword and phrase resolver.
  Longest-match metric synonyms ("resting heart rate" beats "heart rate"), period parsing
  (relative phrases, calendar units, absolute dates, the whole record), comparison detection,
  and grouped comparisons. It also does the safety routing: an emergency, a medical judgment,
  advice, a norm for other people or an off-topic request is recognised here, before any model
  is called, and reported as a typed `SemanticResolverError`. A question it cannot place also
  throws; it never guesses a period.
- `makeContextBuilder(_:)` returns one of four builders: **raw** (daily observations, with a
  soft token budget that trims), **aggregated**, **semantic**, and **factPack**. The app offers
  two of them, raw as a control and factPack as the layer under evaluation. The other two are
  earlier builders, kept so that runs logged under them stay reproducible.
- `buildFactPackContext(...)` builds a fact pack with the grouping series and the
  several-measurement set, which the three-argument `ContextBuilder` protocol cannot carry. The
  app calls it for its fact-pack strategy.

### SemanticLayerKit: computation and the fact pack

`FactPackBuilder` assembles a plan and its results into a `FactPack`: sections that each carry
their text, a machine-readable copy of every number and date in that text, and a token count.
The module also holds the measures (usual level, trend, grouped comparison), number formatting,
the wording of declines, the token budget derived from the on-device window (`OnDeviceModel`),
and the grounding check. [`docs/SemanticLayerKit.md`](docs/SemanticLayerKit.md) describes it.

### SyntheticSource: deterministic HealthKit stand-in

`SyntheticSource` conforms to `HealthDataSource` using a seeded SplitMix64 generator on the
project's fixed reference calendar (America/Los_Angeles), so the same seed produces identical
results on any machine. It applies `Normalization` just like the real sources. Reached via
`makeSyntheticSource(seed:)`. It is the stand-in the tests use and the app's offline fallback.
It is not the synthetic dataset the evaluation used (see §4).

### InferenceKit: the model behind a protocol

- `FoundationModelsEngine` (`#if canImport(FoundationModels)`, `@available(iOS/macOS 26)`):
  wraps `SystemLanguageModel`. Reports the specific unavailable reason (device not eligible /
  Apple Intelligence off / model not ready), can prewarm a session, uses **guided generation**
  (`@Generable GeneratedHealthAnswer`) rather than parsing prose, and classifies
  `GenerationError`: `guardrailViolation`/`refusal` → *refused* (not a hallucination),
  `exceededContextWindowSize` → a distinct `contextWindowExceeded` error type. Each question is
  answered in a fresh session.
- `EchoEngine`: no-op fallback for Simulator/CI; its model id (`echo-noop-v0`) makes its rows
  trivially excludable from results.
- `InferenceInstructions`: the model's three instruction texts, with a version and a SHA-256
  hash each. They are generated from the files in `spec/instructions/` by
  `tools/generate-instructions.py`, and a test fails if the embedded text and the file differ.
- `runBaselineInference(...)` and `HealthQueryTool`: the comparison with no semantic layer. The
  model is given a tool that returns daily values and decides for itself what to fetch.
- `makeBestAvailableInferenceEngine(arm:)` picks the on-device engine when the model is
  available, else Echo.

The resolver, the context builders, the generator and the engines are reached through factory
functions, so replacing one is a change at one call site.

---

## 4. The app

### Composition root

- **`AppEnvironment.shared`** (`@MainActor`, `ObservableObject`): owns `authViewModel`,
  `chatViewModel`, `historyViewModel`, `setupViewModel`, the two `Router`s, the `Outbox`, the
  `ExperimentLogger`, and the optional `ExperimentStore`. Built once from a single
  `AuthServiceFactory.Selection`, so there is one Supabase client used for auth, row upserts,
  session/run reads, and dataset reads.
- **`UserData.shared`** (`@MainActor`, `ObservableObject`): state persisted in `UserDefaults`.
  It holds `appState` and the run configuration: data source, dataset person, condition, context
  strategy, reference-date mode, the two experimental normalization flags, share-with-team, and
  whether biometric unlock is on. Persisted so a series of runs survives a relaunch.

### Session gating

`AppStateEnum` = `loading | unauthorized | locked | authorized`. `RootView` switches on it:

```text
RootView
  ├─ .loading       → spinner (until AuthViewModel.bootstrap() finishes)
  ├─ .unauthorized  → NavigationStack(UnAuthorizedRouter): Login ⇄ Register
  ├─ .locked        → a saved session waiting for Face ID or Touch ID
  └─ .authorized    → ContentView tab bar: Home · Ask · History · Settings
```

`AuthViewModel` owns every `appState` transition. After sign-in the app offers to unlock a saved
session with Face ID or Touch ID next time (`BiometricService`). Routing is enum-based:
`Router<Route>` holds a `path` and `sheet`; `AuthorizedRouter` / `UnAuthorizedRouter` enumerate
destinations.

### Auth backends

`AuthService` is a protocol with three implementations chosen at launch by
`AuthServiceFactory`:

| Condition | Backend |
| --- | --- |
| supabase-swift present + configured | `SupabaseService` (real) |
| supabase-swift present + Secrets missing | `UnconfiguredAuthService` (clear message) |
| supabase-swift absent | `StubAuthService` (offline shell) |

`SupabaseConfig` reads `SUPABASE_URL_HOST` / `SUPABASE_ANON_KEY` from the bundle (injected via
`Secrets.xcconfig` → Info.plist), adds the `https://` scheme in code, and treats empty or
unsubstituted `$(…)` values as "not configured" (clear message, never a crash).

### Data sources

The Settings tab chooses between two, and `PipelineRunner` reaches both through
`HealthDataSource`:

- **HealthKit** (`HealthKitService`): the person's own Health data. See §8 for what it can read
  today.
- **Synthetic** (`SupabaseDatasetSource`): the project's synthetic dataset, read from the
  `dataset_*` tables in Supabase for one selected person (`VC-001` to `VC-008`). The dataset is
  fixed in the past, 400 days ending 2026-09-20 in America/Los_Angeles, so by default relative
  periods resolve against the dataset's last day and not the wall clock (`ReferenceDateMode`).
  When no Supabase client is configured, the in-package `SyntheticSource` is used instead.

---

## 5. Chats, turns, and the pipeline (`ChatViewModel` → `PipelineRunner`)

A **chat** is one conversation that groups an ordered list of **turns**; each turn is one
answered question and one `QueryRunRecord`. Questions within a chat are answered
*independently*: the on-device model gets a fresh session per question, so "context window" is
a per-turn measure while token/latency totals are also rolled up per chat. One thing carries
over: a follow-up that names no measurement takes the measurement of the most recent turn that
resolved one (`ConversationAnchor`). `ChatViewModel` owns the current chat, its turns, `send()`,
and `newChat()`.

The pipeline itself is one shared implementation in `PipelineRunner`, used by the chat and the
headless harness. Each stage is timed separately with `ContinuousClock`. It has two paths,
chosen by the **condition** setting.

With the semantic layer (`condition = semantic`):

```text
question
  → SemanticResolver        (SemanticKit)                         resolveMs
  → QueryPlan               (or a SemanticResolverError: decline, clarify, abstain)
  → HealthDataSource        (HealthKitService | SupabaseDatasetSource)   queryMs
  → HealthResult            (+ Normalization applied; plus the grouping series or the
                             other measurements, when the plan asks for them)
  → context                 (fact pack via buildFactPackContext, or raw daily rows)   contextMs
  → BuiltContext            (text + estimated tokens)
  → InferenceEngine         (makeBestAvailableInferenceEngine)    inferenceMs
  → InferenceOutput         (prose + guided StructuredAnswer)
  → QueryRunRecord          → ExperimentLogger (fire-and-forget, only in an active session)
```

Without it (`condition = baseline`), resolve, query and context are skipped. The model is given
the question and a tool (`queryHealthData`), chooses the metric, the window and the aggregation
itself, and works out the answer from the values the tool returns. The record carries no plan
or precomputed result; the log of tool calls stands in for the context string.

The model is given the instructions that match the path: the fact-pack instructions, which
forbid arithmetic, with a fact pack; the daily-rows instructions with raw rows; and the tool
instructions with the tool.

When the resolver declines or cannot place a question, `ChatViewModel` catches the
`SemanticResolverError`, shows its message as the reply without calling the model, and records
an abstain row. Any other failure is caught, shown in the transcript, and recorded as a
non-crashing error row.

Rows are written only while an **experiment session** is active. A session is started and ended
from Settings → Advanced; outside one, the chat works and nothing is uploaded. Inside one, each
run carries `session_id` + `turn_index`, and `ChatViewModel` upserts an `experiment_sessions`
row (title, run count, timestamps) per turn, which gives full session→run lineage. The
**Inspector** is driven entirely by a `QueryRunRecord`, so it renders the same for a live turn
or one fetched back from Supabase. It shows per-turn context usage against the part of the
4,096-token window left for context after the instructions, the question and the answer
(`ModelLimits`, the app's own copy of the package's `OnDeviceModel`).

---

## 6. Persistence and logging

- **`ExperimentSessionRecord`**: a `Codable` mirror of `experiment_sessions` (the chat), with
  title, run count, and timestamps. `ExperimentStore` (implemented by `SupabaseService`) upserts
  sessions and fetches sessions + their runs for the History tab.
- **`QueryRunRecord`**: a `Codable` mirror of the `query_runs` table with explicit snake_case
  `CodingKeys`, including `session_id` and `turn_index` for chat lineage. Carries the
  reproducibility block, artifacts (query plan / health result / context text / estimated
  tokens), output (answer, structured answer, insufficient/refused/error), per-stage timings +
  thermal state, the dataset person, and the `shared` flag. The plan's and the result's main
  scalars are also flattened into columns of their own, so SQL can filter on them.
  `queryPlan`/`healthResult` are optional so failure rows can omit them. `context_rendering` is
  truncated before insert.
- **`ExperimentLogger`** (`@MainActor`): encodes the record and upserts it via `RowUpserter`,
  keyed on the client-generated UUID so a retry can't duplicate a row. On failure (or when no
  upserter is configured) it enqueues to the outbox. Fire-and-forget: logging never breaks the
  answer.
- **`Outbox`** (`actor`): a JSON file in Application Support holding pending rows; flushed on
  next launch and from the History tab's sync button.
- **`SupabaseService`** conforms to `AuthService`, `RowUpserter` and `ExperimentStore` (single
  client). The upsert decodes the row JSON into `AnyJSON` and calls
  `from(table).upsert(_, onConflict:"id")`.

What leaves the device depends on the data source:

- A run on the **synthetic dataset** is logged in full: the question, the plan, the values, the
  context string, the answer and the timings. That data is synthetic and already lives in the
  same database.
- A run on **HealthKit** is redacted before upload (`QueryRunRecord.redactedForHealthKit()`).
  The question, the answer, the context string, the plan, the health values and the source names
  are removed. What remains is the experiment settings, the flattened plan scalars (which
  measurement, which operation, the period and its dates), coverage counts, the rules that fired,
  token estimates, timings, and the error message of a failed run. A session title is stored
  only if the person typed one.

Raw HealthKit samples are never uploaded on either path.

---

## 7. Normalization policy

`NormalizationFlags` has seven named rules, but they split into two groups:

- **Five hygiene rules** (unit canonicalization, source dedup, sleep-interval merge, time-zone
  attribution, gap detection) are **always on**, hidden from the UI, and not logged per run.
  They are fixed plumbing. `NormalizationConfig.toFlags()` hard-codes them `true`.
- **Two experimental rules** are the only toggles shown in Settings and the only ones logged,
  because they change the reported number: outlier flagging (drop values beyond 3σ, off by
  default) and daily-weighted mean (an average is the mean of the daily values, on by default;
  off gives a sample-weighted mean over the interval).

`Normalization.apply` runs bucket-level rules and records which ones actually fired in
`HealthResult.appliedNormalizationRules`. Unit canonicalization, source dedup, outlier flagging,
gap detection and the daily-weighted mean each have a unit test proving that toggling the rule
changes the output. Sleep-interval merge and time-zone attribution operate on raw samples and
belong to the device sleep path, which is not yet built, so those two flags do nothing today.

---

## 8. HealthKit specifics (`HealthKitService`)

- Requests read access for seven types (resting heart rate, heart rate, heart rate variability,
  step count, active energy, exercise time, sleep analysis) and write access for six of them,
  for seeding.
- Queries via `HKStatisticsCollectionQueryDescriptor.result(for:)`, anchored to the user's
  calendar day with `DateComponents` (not fixed 86,400s offsets), `.separateBySource` to
  populate source names. Discrete metrics use `discreteAverage`; cumulative use `cumulativeSum`.
- A statistics query is mapped for nine metrics: the six quantities above, plus respiratory
  rate, walking distance and VO2 max. The read request does not yet include those last three
  types, so they have to be added to it before they can be read on a device.
- Sleep duration, sleep onset time, sleep efficiency and workout duration have no HealthKit path
  yet. A query for one throws, and those measurements are served from the synthetic dataset
  only.
- Coverage is computed from empty buckets. Missing data is a `nil` value, never a throw. A
  denied read is reported as `.unknown`, never as "no history."
- A `seed(metric:days:value:)` method writes known app-attributed samples so a query can be
  validated against a controlled value, and `HeadlessRunner` iterates a list of questions across
  both context strategies with no UI, logging a row each. Neither is wired to a screen in the
  current build.

---

## 9. UI and theme

- Four tabs. **Home**: a greeting, a prompt to ask a question, a rotating set of starter
  questions, and recent conversations. **Ask**: the chat, a multi-turn transcript
  (question/answer bubbles, with a chip marking a turn that was declined or failed), a pinned
  input bar, a "new chat" action,
  and a per-turn **Inspector** sheet (the highest-value screen: run configuration,
  context-window gauge, plan, per-stage timings, results with coverage, sources and rules fired,
  the exact context string, and the structured output, all monospaced). **History**: previous
  chats fetched from Supabase (title, date, turn count), pull-to-refresh, outbox status and
  manual sync, tapping through to a read-only transcript with the same turn view and inspector.
  **Settings**: the account, the data source and dataset person, Health authorization, and sign
  out, with an **Advanced** screen one tap deeper for the research controls: condition, context
  strategy, reference date, the two statistics toggles, share-with-team, starting and ending a
  session, and model availability.
- `Theme` is the single place hex colors and point sizes live: a semantic palette, Dynamic-Type
  scaled fonts that bump 15% on iPad, monospaced variants for the inspector. Views use only
  semantic constants; no raw `.font(.system(size:))` or hex.
- Every top-level `ScrollView` gets `.iPadReadableWidth()`; auth forms use the narrow value.

---

## 10. Backend (Supabase)

SQL lives in two directories that have no shared order: `backend/migrations/` (numbered) and
`supabase/migrations/` (dated). The dataset's own tables are created by
`VitalContext_ Dataset/supabase/0001_dataset_schema.sql`.

- `profiles`, `experiment_sessions`, `query_runs`, `benchmark_questions` (snake_case columns
  matching the app's records). Migration `0004` adds chat fields: `title` / `run_count` /
  `updated_at` on `experiment_sessions` and `turn_index` on `query_runs`, with indexes for
  session→run lineage. `0005` and `0006` add the columns the console's benchmark runner writes:
  the person, the configuration hash, per-section token counts, the grounding rate, and the
  model's own reported usage.
- The dated files rebuild `benchmark_questions` with the 24 questions of the development
  benchmark, add the flattened plan and result columns the Inspector shows, and create
  `v_benchmark_results`, a view that puts each run beside the expected answer for its question.
- **RLS on every table:** rows are owner-only (`user_id = auth.uid()`), with a `shared` boolean
  opting a row into team-wide read; benchmark questions are readable by all authenticated users.
- `condition_summary` view (security_invoker): mean tokens, mean latency, refusal rate, and
  abstain rate grouped by condition and context strategy. It also selects `accuracy`, as
  `avg(is_correct)`, but **nothing in the repo writes `is_correct`**, so that column has been
  null for every row ever written and the view cannot report accuracy today. Grading was done by
  people, outside the database, and the console's `benchmark/compare.py` only checks computed
  figures against expected ones. Whether a score belongs in the database at all is open work:
  see "Decide what the accuracy column means, or remove it" under
  [What to go after](CONTRIBUTING.md#what-to-go-after) in the contributor guide.

Inserts are upserts keyed on the client UUID. The scoring columns (`ground_truth`,
`is_correct`, `numeric_error`) exist and nothing fills them.

---

## 11. Testing and configuration

- The package's test suite (404 tests, Swift Testing) covers the resolver, period rules, decline
  routing, the fact pack and its measures, normalization, the grounding check, and conformance
  to the contract in `spec/`. It runs in Docker on any operating system, from the repository
  root:

  ```sh
  docker run --rm -v "<repo root>:/work" -w /work/Packages/HealthSemanticCore swift:6.1 swift test
  ```

  On a Mac, run `swift test` in `Packages/HealthSemanticCore`. Swift Testing ships inside Xcode,
  so if the Command Line Tools are selected use
  `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test`.
  [GETTING_STARTED.md](GETTING_STARTED.md) has the details.
- The app's unit-test target (`VitalContextTests`) holds a few tests of the dataset source and
  one that runs the fact-pack strategy through `PipelineRunner`. They need Xcode. The UI-test
  target is the Xcode template. Most of the app's behaviour is tested through the package.
- Supabase credentials come from `frontend/Secrets.xcconfig` (host only, no scheme), which is
  copied from `frontend/Secrets.xcconfig.example`, assigned as the target's base configuration
  and read from Info.plist. It holds a key and must not be committed.
- The Foundation Models engine and real numbers require a physical iPhone 15 Pro or later with
  Apple Intelligence enabled; elsewhere the app falls back to `EchoEngine` and (on Simulator) an
  empty HealthKit store.

---

## 12. Known gaps

- Sleep-duration assembly from HealthKit (category samples, interval merge, noon-cutoff night
  attribution) and its two sample-level normalization rules are not yet implemented, and neither
  is workout time. On the device those measurements come from the synthetic dataset only.
- Chats group *independent* turns; prior turns are deliberately not fed into the model context.
  A follow-up carries over the measurement and nothing else.
- The period settings (`PeriodBasis`) and the medical-question policy (`GuardrailPolicy`) are
  fixed at their defaults in the app. There is no control for them and no column records them;
  [`docs/PeriodBasisSpec.md`](docs/PeriodBasisSpec.md) says what the app needs.
- The resolver is a keyword and phrase matcher by design, and needs a spelled-out question.

The wider list of open work, with where to start on each item, is under
[What to go after](CONTRIBUTING.md#what-to-go-after) in the contributor guide.
