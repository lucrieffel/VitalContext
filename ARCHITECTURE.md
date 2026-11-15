# VitalContext — Architecture

How the app is built today. This documents the *current* implementation, not aspirations.

VitalContext answers natural-language questions about a user's own HealthKit data using
Apple's on-device Foundation Models, and writes one reproducible experiment row per answered
question to Supabase. It is research instrumentation, not a consumer product.

---

## 1. Two-part layout

The code is split so that three teammates who cannot run the iOS app can still build and test
the core on a plain Mac.

```
<repo-root>/
├── HealthSemanticCore/         # Local Swift package — platform-independent core
│   └── Sources/
│       ├── HealthDataKit/      # Domain types + protocols. Depends on nothing.
│       ├── SemanticKit/        # question → QueryPlan → rendered model context
│       ├── SyntheticSource/    # deterministic, seeded stand-in for HealthKit
│       └── InferenceKit/       # Foundation Models behind a protocol (+ EchoEngine)
├── VitalContext/               # The iOS app + Xcode project
│   └── VitalContext/App/       # AppEnvironment, Root, Router, Services, ViewModels, Views, …
├── backend/migrations/         # Supabase SQL (schema, RLS, summary view)
└── frontend/                   # Version.xcconfig, Secrets.xcconfig (gitignored)
```

**Invariant:** `HealthSemanticCore` imports neither `HealthKit` nor `UIKit`. It builds and
`swift test`s with no device, no entitlements, and no HealthKit. That property is why the
package exists. Anything platform-specific (HealthKit, SwiftUI, Supabase) lives in the app.

The app links all four package libraries plus `supabase-swift`. Almost all app-side code that
touches the package is written behind `#if canImport(HealthDataKit)` — a historical artifact
of building the app before the package was linked; it now always compiles in.

---

## 2. Layered dependency flow

```
        Views (SwiftUI)
            │  @ObservedObject
        ViewModels ──────────────► AppEnvironment.shared / UserData.shared
            │                              │
        Services (app)                     │
   ┌────────┼─────────────┐                │
HealthKitService   PipelineRunner   SupabaseService / ExperimentLogger / Outbox
   │                │                      │
   └──── conforms ──┤                 (supabase-swift)
                    ▼
        HealthSemanticCore (package)
   HealthDataKit  SemanticKit  SyntheticSource  InferenceKit
```

- **No HealthKit type crosses the `HealthDataSource` boundary.** `HKQuantity`, `HKStatistics`,
  etc. never leave `HealthKitService`; everything above it speaks `HealthDataKit` domain types.
- ViewModels are hung off `AppEnvironment.shared` and observed with `@ObservedObject`. There is
  no `@EnvironmentObject` and no Combine pipelines (only `ObservableObject`/`@Published`).

---

## 3. The package (`HealthSemanticCore`)

### HealthDataKit — the contracts (depends on nothing)

Frozen domain vocabulary and four protocols that everything else implements:

- **Vocabulary:** `HealthMetric` (restingHeartRate, heartRate, stepCount, activeEnergy,
  exerciseTime, sleepDuration) with `MetricKind` (discrete / cumulative / interval) and a
  canonical unit; `Aggregation`; `BucketGranularity`; `SourcePolicy`; `NormalizationFlags`
  (7 named boolean rules).
- **Query side:** `HealthQuery` (schema version, metric, start/end, aggregation, granularity,
  source policy) and `QueryPlan` (operation, a primary query, an optional first-class
  comparison query, human labels, resolver version, confidence).
- **Result side:** `MetricBucket`, `Coverage` (expected/observed/missing), `HealthResult`
  (summary, buckets, coverage, sources, and the normalization rules that actually fired).
- **Inference:** `StructuredAnswer`, `InferenceOutput`, `ModelAvailabilityState`.
- **Protocols:** `HealthDataSource`, `SemanticResolver`, `ContextBuilder`, `InferenceEngine`.
- **`Normalization.apply(to:flags:aggregation:)`** — the bucket-level normalization rules
  (see §7), applied identically by every data source.

### SemanticKit — question → plan → context

- `BaselineSemanticResolver` (version `semantic-baseline-1`): keyword/regex resolver.
  Longest-match metric synonyms ("resting heart rate" beats "heart rate"), temporal parsing
  (yesterday, last night, last week, past N/7/30/90 days), and comparison detection that
  derives an equal-length preceding period. Deliberately dumb so it can be beaten.
- `makeContextBuilder(_:)` returns one of three builders matching the experimental conditions:
  **raw** (daily observations, with a soft token budget that trims), **aggregated** (mean /
  min / max / n / coverage), **semantic** (precomputed difference, percent change, direction,
  coverage).

### SyntheticSource — deterministic HealthKit stand-in

`SyntheticSource` conforms to `HealthDataSource` using a seeded SplitMix64 PRNG on a fixed UTC
calendar, so the same seed produces identical results on any machine. Applies `Normalization`
just like the real source. Reached via `makeSyntheticSource(seed:)`.

### InferenceKit — the model behind a protocol

- `FoundationModelsEngine` (`#if canImport(FoundationModels)`, `@available(iOS/macOS 26)`):
  wraps `SystemLanguageModel`. Reports the specific unavailable reason (device not eligible /
  Apple Intelligence off / model not ready), prewarms a session, uses **guided generation**
  (`@Generable GeneratedHealthAnswer`) rather than parsing prose, and classifies
  `GenerationError` — `guardrailViolation`/`refusal` → *refused* (not a hallucination),
  `exceededContextWindowSize` → a distinct `contextWindowExceeded` error type.
- `EchoEngine`: no-op fallback for Simulator/CI; its model id (`echo-noop-v0`) makes its rows
  trivially excludable from results.
- `InferenceInstructions`: the model's instructions in one versioned constant.
- `makeBestAvailableInferenceEngine()` picks the system engine when available, else Echo.

All resolver / context-builder / synthetic-source / engine implementations are baselines
reached through factory functions, so a teammate's replacement is a one-line swap.

---

## 4. The app

### Composition root

- **`AppEnvironment.shared`** (`@MainActor`, `ObservableObject`): owns `authViewModel`,
  `chatViewModel`, `historyViewModel`, `setupViewModel`, the two `Router`s, the `Outbox`, the
  `ExperimentLogger`, and the optional `ExperimentStore`. Built once from a single
  `AuthServiceFactory.Selection`, so there is one Supabase client used for auth, row upserts,
  and session/run reads. `resetAllViewModels()` is called on sign out.
- **`UserData.shared`** (`@MainActor`, `ObservableObject`): `@AppStorage`-backed persisted
  state — `appState` and the run configuration (data source, condition, context strategy, the
  two experimental normalization flags, share-with-team). Persisted so a sweep survives a
  relaunch.

### Session gating

`AppStateEnum` = `loading | unauthorized | authorized`. `RootView` switches on it:

```
RootView
  ├─ .loading       → spinner (until AuthViewModel.bootstrap() finishes)
  ├─ .unauthorized  → NavigationStack(UnAuthorizedRouter): Login ⇄ Register
  └─ .authorized    → ContentView tab bar: Chat · History · Setup
```

`AuthViewModel` owns every `appState` transition. Routing is enum-based: `Router<Route>` holds
a `path` and `sheet`; `AuthorizedRouter` / `UnAuthorizedRouter` enumerate destinations.

### Auth backends

`AuthService` is a protocol with three implementations chosen at launch by
`AuthServiceFactory`:

| Condition                              | Backend                    |
| -------------------------------------- | -------------------------- |
| supabase-swift present + configured    | `SupabaseService` (real)   |
| supabase-swift present + Secrets missing | `UnconfiguredAuthService` (clear message) |
| supabase-swift absent                  | `StubAuthService` (offline shell) |

`SupabaseConfig` reads `SUPABASE_URL_HOST` / `SUPABASE_ANON_KEY` from the bundle (injected via
`Secrets.xcconfig` → Info.plist), adds the `https://` scheme in code, and treats empty or
unsubstituted `$(…)` values as "not configured" (clear message, never a crash).

---

## 5. Chats, turns, and the pipeline (`ChatViewModel` → `PipelineRunner`)

A **chat** is one conversation that groups an ordered list of **turns**; each turn is one
answered question and one `QueryRunRecord`. Questions within a chat are answered
*independently* — the on-device model gets a fresh session per question (no conversation
memory and no confounding of the experiment), so "context window" is a per-turn measure while
token/latency totals are also rolled up per chat. `ChatViewModel` owns the current chat, its
turns, `send()`, and `newChat()`.

The pipeline itself is one shared implementation in `PipelineRunner`, used by the chat and the
headless harness. Each stage is timed separately with `ContinuousClock`.

```
question
  → SemanticResolver        (SemanticKit)              resolveMs
  → QueryPlan
  → HealthDataSource        (HealthKitService | SyntheticSource,   queryMs
                             chosen by HealthDataSourceProvider from UserData.dataSource)
  → HealthResult (+ Normalization applied)
  → ContextBuilder          (SemanticKit, per UserData.contextStrategy)   contextMs
  → BuiltContext (text + estimated tokens)
  → InferenceEngine         (makeBestAvailableInferenceEngine)     inferenceMs
  → InferenceOutput (prose + guided StructuredAnswer)
  → QueryRunRecord          → ExperimentLogger (fire-and-forget)
```

Every turn (success or failure) is appended to the chat transcript and logged. Each run
carries `session_id` + `turn_index`, and `ChatViewModel` upserts an `experiment_sessions` row
(title, run count, timestamps) per turn — giving full session→run lineage. A pipeline failure
is caught, shown in the transcript, and still logged as a non-crashing error row. The
**Inspector** is driven entirely by a `QueryRunRecord`, so it renders the same for a live turn
or one fetched back from Supabase, and shows per-turn context-window usage against the 4,096-
token limit.

---

## 6. Persistence and logging

- **`ExperimentSessionRecord`**: a `Codable` mirror of `experiment_sessions` (the chat), with
  title, run count, and timestamps. `ExperimentStore` (implemented by `SupabaseService`) upserts
  sessions and fetches sessions + their runs for the History tab.
- **`QueryRunRecord`**: a `Codable` mirror of the `query_runs` table with explicit snake_case
  `CodingKeys`, including `session_id` and `turn_index` for chat lineage. Carries the reproducibility block, artifacts (query plan / health result /
  context text / estimated tokens), output (answer, structured answer, insufficient/refused/
  error), per-stage timings + thermal state, and the `shared` flag. `queryPlan`/`healthResult`
  are optional so failure rows can omit them. `context_rendering` is truncated before insert.
- **`ExperimentLogger`** (`@MainActor`): encodes the record and upserts it via `RowUpserter`,
  keyed on the client-generated UUID so a retry can't duplicate a row. On failure (or when no
  upserter is configured) it enqueues to the outbox. Fire-and-forget — logging never breaks the
  answer.
- **`Outbox`** (`actor`): a JSON file in Application Support holding pending rows; flushed on
  next launch and from the Runs tab's "Sync now".
- **`SupabaseService`** conforms to both `AuthService` and `RowUpserter` (single client). The
  upsert decodes the row JSON into `AnyJSON` and calls `from(table).upsert(_, onConflict:"id")`.

Only derived aggregates and the context string ever leave the device — never raw samples.

---

## 7. Normalization policy

`NormalizationFlags` has seven named rules, but they split into two groups:

- **Five hygiene rules** — unit canonicalization, source dedup, sleep-interval merge, time-zone
  attribution, gap detection — are **always on**, hidden from the UI, and not logged per run.
  They are fixed plumbing. `NormalizationConfig.toFlags()` hard-codes them `true`.
- **Two experimental rules** — outlier flagging (drop values beyond 3σ) and daily-weighted mean
  (equal-weight per day vs sample-weighted over the interval) — are the only toggles shown in
  Setup and the only ones logged, because they change the reported number.

`Normalization.apply` runs bucket-level rules and records which ones actually fired in
`HealthResult.appliedNormalizationRules`. Each rule has a unit test proving that toggling it
changes the output. (Sleep-interval merge and time-zone attribution operate on raw samples and
belong to the device sleep path, which is not yet built.)

---

## 8. HealthKit specifics (`HealthKitService`)

- Requests read access for all six metrics and write access for seeding.
- Queries via `HKStatisticsCollectionQueryDescriptor.result(for:)`, anchored to the user's
  calendar day with `DateComponents` (not fixed 86,400s offsets), `.separateBySource` to
  populate source names. Discrete metrics use `discreteAverage`; cumulative use `cumulativeSum`.
- Coverage is computed from empty buckets. Missing data is a `nil` value, never a throw. A
  denied read is reported as `.unknown`, never as "no history."
- A debug-only `seed(metric:days:value:)` writes known app-attributed samples so a query can be
  validated against a controlled value.
- `HeadlessRunner` iterates a list of questions across every context strategy with no UI,
  logging a row each — the harness mechanism (benchmark *content* is teammate-owned).

---

## 9. UI and theme

- Three tabs. **Chat** — a multi-turn transcript (question/answer bubbles with per-turn metric
  chips), a session metrics header (turns · tokens · avg latency), a pinned input bar, a
  "new chat" action, and a per-turn **Inspector** sheet (the highest-value screen: plan,
  resolved ranges, per-stage timings, thermal state, coverage, sources, rules fired, the exact
  context string, context-window gauge, and structured output — monospaced). **History** —
  previous chats fetched from Supabase (title, date, turn count), pull-to-refresh, outbox status
  + manual sync, tapping through to a read-only transcript with the same turn view and inspector.
  **Setup** — data source / condition / context strategy pickers, the two experimental
  statistics toggles, session controls, model & Health status, and a DEBUG-only developer-tools
  sheet for seeding and the harness.
- `Theme` is the single place hex colors and point sizes live: a semantic palette, Dynamic-Type
  scaled fonts that bump 15% on iPad, monospaced variants for the inspector. Views use only
  semantic constants; no raw `.font(.system(size:))` or hex.
- Every top-level `ScrollView` gets `.iPadReadableWidth()`; auth forms use the narrow value.

---

## 10. Backend (Supabase)

SQL migrations in `backend/migrations/`:

- `profiles`, `experiment_sessions`, `query_runs`, `benchmark_questions` (snake_case columns
  matching the app's records). Migration `0004` adds chat fields: `title` / `run_count` /
  `updated_at` on `experiment_sessions` and `turn_index` on `query_runs`, with indexes for
  session→run lineage.
- **RLS on every table:** rows are owner-only (`user_id = auth.uid()`), with a `shared` boolean
  opting a row into team-wide read; benchmark questions are readable by all authenticated users.
- `condition_summary` view (security_invoker): mean tokens, mean latency, refusal rate, and
  abstain rate grouped by condition and context strategy. It also selects `accuracy`, as
  `avg(is_correct)` — but **nothing in the repo writes `is_correct`**, so that column has been
  null for every row ever written and the view cannot report accuracy today. Scoring happens in
  `benchmark/compare.py` and in the scorecard, by hand, and never returns to the database;
  whether a score belongs there at all is open (`docs/Round4OpenItems.md` item 44).

Inserts are upserts keyed on the client UUID. The scoring columns (`ground_truth`,
`is_correct`, `numeric_error`) are filled in later by the evaluation teammate.

---

## 11. Testing and configuration

- `swift test` on `HealthSemanticCore` covers resolver behavior, synthetic determinism, context
  strategies, the precomputed-difference assertion, and one toggle-changes-output test per
  normalization rule. Swift Testing ships inside Xcode, so run with
  `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test`.
- Supabase credentials come from `frontend/Secrets.xcconfig` (host only, no scheme, gitignored),
  assigned as the target's base configuration and read from Info.plist.
- The Foundation Models engine and real numbers require a physical iPhone 15 Pro or later with
  Apple Intelligence enabled; elsewhere the app falls back to `EchoEngine` and (on Simulator) an
  empty HealthKit store.

---

## 12. Known gaps

- Sleep-duration assembly (category samples, interval merge, noon-cutoff night attribution) and
  its two sample-level normalization rules are not yet implemented.
- Chats group *independent* turns; prior turns are deliberately not fed into the model context.
- Semantic resolver and context builders are intentionally simple baselines, owned by teammates.
