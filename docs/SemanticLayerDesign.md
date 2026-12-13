# VitalContext — Semantic Layer Design

Design document for the layer between `HKHealthStore` and `LanguageModelSession`. This is a
forward design grounded in the code that exists today (`HealthSemanticCore`, see
`ARCHITECTURE.md`). Where the design keeps an existing type, it names it. Where it proposes a
change, it says so and flags a numbered DECISION with a recommendation.

Ground truth is the September 2026 platform state (FoundationModels reached through
`SystemLanguageModel` / `LanguageModelSession`, in-app tool calling via the `Tool` protocol,
measured context window via `SystemLanguageModel().contextSize`, no health assistant-schema
domain). Platform claims are cited to the framework or WWDC session; where a signature is not
verified against the installed SDK the text says "verify".

## About this document

This is a design document from September 2026, kept as a record of the reasoning. It was
written before most of the semantic layer existed, as a reply to a first sketch of the layers,
which is why it addresses its reader as "you" and mentions "the prompt". It does not describe
the code as it is today. For that, read
[How the semantic layer works](../README.md#how-the-semantic-layer-works) in the root README and
[SemanticLayerKit.md](SemanticLayerKit.md). Comments in the package cite this document's section
and decision numbers, so the numbering below is unchanged.

"Grounding fact 1" to "grounding fact 5" refer to a numbered list of platform facts the design
was written against. As the text uses them: (1) in-app tool calling goes through the
Foundation Models `Tool` protocol; (2) the context window and token counts are measured through
the framework, not assumed; (3) there is no system assistant schema for health; (4) guided
generation with a `@Generable` enum constrains the model to legal values; (5) HealthKit does not
disclose whether read access was granted. The platform statements were the author's
understanding at the time and were marked "verify". The figure the project works to for the
on-device window is 4,096 tokens.

What was built differs from this design in the following ways.

- **Decision 1** was taken as recommended. `MetricRegistry` is the source of truth,
  `GenerableMetric` is a five-case projection of it, and a test keeps the two in step.
  `HealthMetric` has grown to 13 cases (§2.3 lists five and four).
- **Decision 2** was not built as three tools. The comparison with no semantic layer has one
  tool, `queryHealthData`, which takes a metric name, a window and an aggregation.
- **Decision 3** was reversed. The default average is the equal-weight mean of the daily values
  (`dailyWeightedMean` on), which is what the benchmark's answer keys use, and the
  sample-weighted mean is the alternative.
- **Decision 4** is not done. Every token count is still characters divided by four.
- **Decision 5** changed shape. There is no `ToolPayload` type. On the semantic path the payload
  became the fact pack, sectioned and budgeted by the kind of question.
- **Decision 6** holds, under other names: "Arm A" and "Arm B" are the `semantic` and `baseline`
  conditions in the code and in the other documents.
- **Decision 7** holds in substance. Emergencies and medical questions are intercepted in the
  resolver, before any data is fetched, and reported as a `SemanticResolverError`. There is no
  `SafetyClass` type.
- **The personal baseline (§2.4)** uses a median and the median absolute deviation, not a mean
  and standard deviation, and the pack carries no verdict such as "typical for me": the context
  contract forbids them. `DerivedMetric` and `TemporalResolver` do not exist as types; the
  period rules are in the resolver and in `PeriodBasis`.
- **Sleep from HealthKit (§4)** is still not built. Sleep is served from the synthetic dataset.
- **The system surface (§7)**, App Intents and Spotlight, was not built.

---

## 0. What already exists, and what this changes

The current pipeline (`PipelineRunner`) is:

```text
question → SemanticResolver → QueryPlan → HealthDataSource → HealthResult
         → ContextBuilder → BuiltContext(text) → InferenceEngine → InferenceOutput
```

The important structural fact: **in the primary pipeline the model never selects data.** The
deterministic `BaselineSemanticResolver` resolves the question to a `QueryPlan`, the data
source executes it, and the model receives a rendered *text* context and only verbalizes it.
Model-driven tool calling exists solely in the separate baseline arm (`HealthQueryTool`,
`BaselineInference.swift`), where the model emits `@Generable Arguments {metric, days,
aggregation}`.

That is a deliberate and correct experimental design: it lets you compare "semantic layer
routes" against "model routes." This document formalizes that split rather than collapsing it.
The layer model below is the same seven-ish layers you already have; the new work is almost
all in **layer 2 (ontology/registry)** and **layer 6 (response payload)**, plus a name for the
tool-calling arm so it stops being an afterthought.

---

## 1. Layer model

Your decomposition is essentially right. I would rename two boundaries and split one. The
table maps each layer to the existing type that owns it.

| # | Layer | Responsibility | Owned by (today) | Failure mode |
|---|-------|----------------|------------------|--------------|
| 0 | Raw access | HealthKit auth, `HKStatisticsCollectionQueryDescriptor`, per-source samples | `HealthKitService` (app) | Auth denied read reported as "no data"; source double-counting |
| 1 | Source abstraction | Erase every HK type to domain types; identical contract for synthetic | `HealthDataSource` protocol | An `HKQuantity` leaks above the boundary and breaks the device-less build |
| 2 | **Ontology / metric registry** | Declarative metric + relation definitions (nouns) | **NEW `MetricRegistry`** (today: derived props on `HealthMetric` enum) | Wrong unit/aggregation semantics baked into a metric; source-priority rule missing |
| 3 | Query grammar (verbs) | The shape of an answerable request | `HealthQuery` + `QueryPlan` + `PlanOperation` | Grammar cannot express a real question, so it is silently coerced to the nearest expressible one |
| 4 | Resolution / normalization | NL → plan; date/tz/DST; unit norm; dedup; zero-vs-missing; coverage gate | `SemanticResolver` + `Normalization.apply` | Confidently-wrong number: mean of sums, partial-day counted as full, DST double-hour |
| 5 | Response shaping / token budget | Compact, provenance-carrying, measured-token payload | `ContextBuilder` → `BuiltContext` | Model states a number it was never given, or context overflows `contextSize` |
| 6 | Exposure surfaces | In-app FoundationModels `Tool`; system App Intents | `HealthQueryTool` (arm B); none for Siri | Two surfaces drift; the model routes to the wrong metric under tool pressure |
| 7 | Telemetry | Reproducible row per turn | `QueryRunRecord` + `ExperimentLogger` | A run cannot be reproduced from its row; the failing layer is not identifiable |

Corrections to the proposed decomposition:

- **You listed "resolution and normalization" as one layer.** Keep them adjacent but distinct.
  Resolution (NL → `QueryPlan`) is *interpretation* and is allowed to be wrong and to carry a
  confidence. Normalization (`Normalization.apply`) is *arithmetic hygiene* and must be
  deterministic and total. Conflating them means a normalization bug looks like a bad
  interpretation in the logs, and you cannot tell which teammate's component regressed.
- **"Exposure surfaces" is where the experiment lives, not a footnote.** Split it explicitly
  into Arm A (semantic-layer-routes: deterministic resolver, model verbalizes) and Arm B
  (model-routes: `Tool` protocol, model selects metric/window/aggregation). They share layers
  0-2 and 7 and diverge at 3-6. Naming this is DECISION 6.
- **Everything else in your list is correct** and already implemented at baseline quality.

---

## 2. The ontology (nouns)

### 2.1 Registry vs enum — DECISION 1

Today `HealthMetric` is a 6-case `enum` and its `kind`/`canonicalUnit` are computed in
switches. The prompt asks for a data-driven registry. These are in tension because a
`@Generable` enum is what *physically constrains* the model to legal metric names during
guided decoding (grounding fact 4: the model cannot emit a metric outside the enum). Throwing
the enum away to get a table loses that guarantee.

**DECISION 1 — how to model the metric vocabulary.**

- **Option A (status quo):** keep the closed `enum`, derive everything. Cheap, model-safe, but
  aliases/ranges/source-priority/sensitivity have nowhere to live and get hardcoded across the
  resolver and context builders.
- **Option B (pure registry):** a `[MetricID: MetricDefinition]` dictionary, `MetricID` a
  `String` newtype. Rich, but the model boundary loses the compile-time closed set unless you
  hand-maintain a parallel enum.
- **Option C (recommended): registry as source of truth, enum as a generated projection.**
  Author metrics once as `MetricDefinition` values in a `MetricRegistry`. Keep a small
  `@Generable enum GenerableMetric` used *only* at the model boundary, and add a test that
  asserts `GenerableMetric.allCases` and `registry.ids` are identical. The registry gives you
  the semantic richness; the enum keeps guided generation honest; the test keeps them in sync.

Recommendation: **C.** It preserves the "model physically cannot name a metric that does not
exist" property (the strongest reason the baseline arm uses `@Generable`) while moving aliases,
ranges, units, source policy and sensitivity into data. The registry is the artifact your three
non-iOS teammates can extend on a plain Mac, which matches the reason `HealthSemanticCore`
exists at all.

### 2.2 `MetricDefinition` type sketch

```swift
public struct MetricDefinition: Sendable, Identifiable {
    public let id: MetricID                      // canonical id, e.g. "resting_heart_rate"
    public let displayName: String               // "Resting heart rate"
    public let aliases: [String]                 // longest-match NL synonyms, lowercased
    public let hkTypeIdentifier: String          // "HKQuantityTypeIdentifierRestingHeartRate"
    public let sampleClass: SampleClass          // .quantity | .category | .workout | .correlation
    public let kind: MetricKind                  // reuse: .discrete | .cumulative | .interval
    public let canonicalUnit: Unit               // domain unit, not HKUnit
    public let unitConversions: [Unit: Double]   // canonical → alt, multiplicative
    public let aggregation: AggregationSemantics // how a value is formed (see 2.3)
    public let validStatistics: Set<Aggregation> // which of mean/sum/min/max/latest/series apply
    public let validGranularities: Set<BucketGranularity>
    public let plausibleRange: ClosedRange<Double>?   // hard bounds; outside → implausible flag
    public let expectedRange: ClosedRange<Double>?    // typical; outside → caveat, not drop
    public let sourcePriority: [SourceClass]     // dedup precedence, e.g. [.watch, .phone, .thirdParty]
    public let dedupRule: DedupRule              // .maxPerInterval | .preferHighestPriority | .none
    public let semanticDescription: String       // one line, LLM-facing, <= ~20 tokens
    public let sensitivity: SensitivityClass     // .routine | .sensitive | .clinical
}

public enum AggregationSemantics: Sendable {
    case cumulativeSum          // steps, energy: value = Σ samples over window
    case discreteAverage        // heart rate: value = mean of instantaneous samples
    case discreteMostRecent     // body mass: value = latest sample in window
    case durationInState        // sleep asleep, exercise time: Σ interval lengths in a state
}
```

`AggregationSemantics` is the field that prevents the canonical bug: it fixes *how the number
is formed from samples*, independent of `Aggregation` (what the caller asked to compute over the
daily series). `cumulativeSum` metrics may be summed across days; `discreteAverage` metrics may
not (mean-of-daily-means is not the sample mean unless coverage is uniform — see section 4).

### 2.3 Scope: five metrics implemented, four tracked

The implementation target is these **five** metrics (the test set). Each is fully populated
below; every value is verified against the HealthKit documentation cited in the notes.
`plausibleRange` bounds are conservative and want a physiology check before shipping.

| id | HK type | kind | AggregationSemantics | canonical unit | validStatistics | plausibleRange | sourcePriority / dedup | sensitivity |
|----|---------|------|----------------------|----------------|-----------------|----------------|------------------------|-------------|
| `resting_heart_rate` | `restingHeartRate` (quantity) | discrete | discreteAverage | count/min | mean, min, max, latest, series | 30…120 | [watch, phone], preferHighestPriority | sensitive |
| `hrv_sdnn` | `heartRateVariabilitySDNN` (quantity) | discrete | discreteAverage | ms | mean, min, max, latest, series | 5…250 | [watch], preferHighestPriority | sensitive |
| `sleep_duration` | `sleepAnalysis` (category) | interval | durationInState | hr | sum(per night), mean, min, max, series | 0…16/night | [watch, phone, thirdParty], mergeIntervals | sensitive |
| `step_count` | `stepCount` (quantity) | cumulative | cumulativeSum | count | sum, mean(of daily sums), min, max, series | 0…60000/day | [watch, phone], preferHighestPriority | routine |
| `exercise_time` | `appleExerciseTime` (quantity) | cumulative | cumulativeSum | min | sum, mean, min, max, series | 0…600/day | [watch, phone], preferHighestPriority | routine |

Notes / doc verification:
- `resting_heart_rate`, `hrv_sdnn`: both use count/time or time units and are **discrete**
  (`HKQuantityAggregationStyle.discreteArithmetic`), so `discreteAverage`. HRV SDNN is measured
  in **milliseconds** (standard deviation of inter-beat RR intervals), per the
  `heartRateVariabilitySDNN` page. Do not sum it; do not average across days without weighting.
- `sleep_duration`: assembled from `HKCategoryValueSleepAnalysis`. The value is Σ duration of the
  **asleep** states (`allAsleepValues` = `asleepCore` + `asleepDeep` + `asleepREM` +
  `asleepUnspecified`), *not* `inBed`. Per the docs, `inBed` samples deliberately **overlap** the
  asleep samples, so summing both double-counts. This is the sleep-specific dedup trap (see §4).
  This path is a known gap today and is the largest net-new build.
- `step_count`, `exercise_time`: cumulative quantities aggregated by `cumulativeSum`.
  `appleExerciseTime` is a cumulative minutes quantity, not an interval assembled from samples.

Semantic coverage of the test set: `discreteAverage` (RHR, HRV), `durationInState` (sleep),
`cumulativeSum` (steps, exercise). The `discreteMostRecent` semantic stays defined in the type
but is not exercised by any in-scope metric; keep it for the deferred/future set.

**Tracked but not implemented** (registry stubs may exist for capability listing; no data path,
no tests, excluded from the benchmark until promoted):

| id | HK type | kind | AggregationSemantics | canonical unit |
|----|---------|------|----------------------|----------------|
| `active_energy` | `activeEnergyBurned` (quantity) | cumulative | cumulativeSum | kcal |
| `respiratory_rate` | `respiratoryRate` (quantity) | discrete | discreteAverage | count/min |
| `time_in_daylight` | `timeInDaylight` (quantity) | cumulative | cumulativeSum | min |
| `walking_speed` | `walkingSpeed` (quantity) | discrete | discreteAverage | m/s |

**Delta from the current `HealthMetric` enum** (`Metric.swift`): the enum today is
`restingHeartRate, heartRate, stepCount, activeEnergy, exerciseTime, sleepDuration`. To hit the
test set: **add** `hrv_sdnn`; **keep** RHR, steps, exercise, sleep (sleep needs its category
data path built); **demote** `heartRate` and `activeEnergy` out of the in-scope set (leave the
existing cases in place, just do not include them in `GenerableMetric` / the benchmark).
`GenerableMetric` (the model-facing projection, DECISION 1) therefore has exactly five cases.

### 2.4 The relational ontology (what makes this a semantic layer)

A lookup table answers "what was X." The relations answer "was X unusual, compared to what, and
why." Model these as declarative data, same as the metrics.

**Domain grouping.** A `Domain` enum tags each metric: `activity, cardio, sleep, body,
nutrition, respiratory, mindfulness, reproductive, mobility`. Used for capability listing
(section 3) and for "how did I sleep / how was my cardio" umbrella questions that fan out to a
domain's metrics.

**Derived metrics.** A `DerivedMetric` carries an id, the base metric ids it depends on, and a
pure reducing function. The layer computes these in Swift; the model never does the arithmetic
(house invariant). Note: the table below is the ontology's shape, not in-scope work — of these,
only `sleep_efficiency` is reachable from the five test metrics, and `time_in_zone` /
`active_to_resting_ratio` depend on `heart_rate` / `active_energy`, which are deferred. Treat
derived metrics as future once the five base metrics land.

| derived id | formula | depends on |
|-----------|---------|-----------|
| `sleep_efficiency` | time asleep ÷ time in bed | sleep stages / in-bed interval |
| `time_in_zone` | Σ minutes with HR in [zₗₒ, zₕᵢ] | `heart_rate`, zone bounds |
| `active_to_resting_ratio` | active energy ÷ basal energy | `active_energy`, `basal_energy` |
| `training_load` | trailing-weighted Σ workout intensity | workout duration × intensity |

**Personal baseline concepts.** A `Baseline` value type: `trailing(days: 30)` mean and SD per
metric, plus `zscore(value)`, `percentile(value)`, and the natural-language predicates
`typicalForMe` (|z| ≤ 1) and `unusualForMe` (|z| ≥ 2). Baselines are computed over the same
`HealthDataSource`, honor coverage (a baseline with < N valid days is `.insufficient`), and are
never shipped to the model as raw series (only the derived z/percentile and a one-line verdict).

**Temporal concepts.** A `TemporalResolver` (section 4) owns: day boundary in the user's
calendar, `firstWeekday`, "this week" (calendar-anchored, partial) vs "last 7 days" (rolling,
complete), workout-relative windows ("during my run"), and sleep-night attribution (a night
spanning two calendar dates is attributed to the wake date by a noon cutoff — the sleep path is
a known gap today).

**Comparison / relationship concepts.** A `Comparison` enum: `vsBaseline, vsPriorPeriod(offset),
vsGoal(target), correlation(otherMetricID)`. `QueryPlan.comparison` already models
`vsPriorPeriod` as a first-class second query; extend `PlanOperation` to carry the others so a
comparison is always a structured second retrieval, never a thing the model infers from a single
number.

---

## 3. The query grammar (verbs)

### 3.1 The three options, scored against your constraints

The choice interacts with two measured budgets: the context window
(`SystemLanguageModel().contextSize`, 4096 on iOS 26 / 8192 on iOS 27, grounding fact 2) and
tool-selection accuracy as tool count grows.

| Option | Schema token cost | Selection accuracy | Expressiveness | Constrains illegal metrics |
|--------|-------------------|--------------------|----------------|----------------------------|
| (a) one tool per question type, closed metric enum | High: N tools × schema each | Degrades as N grows | Low (fixed question shapes) | Yes (enum per tool) |
| (b) small set of parameterized tools | Medium | Good (few tools) | Medium | Yes (`@Generable` enum args) |
| (c) single tool exposing an internal query DSL | Low (one schema) | Best selection (one tool), worst *argument* accuracy | High | Only if DSL fields are `@Generable` enums |

**DECISION 2 — the query grammar for the model-driven arm (Arm B).**

Recommendation: **(b), a small set of parameterized tools**, three of them, and this is close to
what `HealthQueryTool` already is. Rationale tied to your facts:

- With a 4096-token window, (a) is disqualified: five-plus tool schemas plus instructions plus
  the payload can approach half the window before the question arrives. Measure it, but the risk
  is structural.
- (c) minimizes schema tokens and selection ambiguity (one tool) but moves all the difficulty
  into free-form DSL *arguments*, where guided generation helps least and the model most easily
  emits a subtly invalid plan (bad date math, illegal stat-for-metric). You would be
  reintroducing, inside tool arguments, exactly the resolution correctness problems section 4
  exists to remove.
- (b) keeps the model's job to "pick a metric from a closed `@Generable` enum, pick a window,
  pick a legal statistic," and pushes date math and dedup back into the deterministic layer.
  The `@Generable` enum is the mechanism (grounding fact 4) that makes an out-of-ontology metric
  physically undecodable.

### 3.2 The tool set

```swift
// 1. The workhorse. Model picks noun + window + statistic from closed sets.
@Generable struct QueryArgs {
    @Guide(description: "Metric to fetch.") var metric: GenerableMetric        // closed enum
    @Guide(description: "Window relative to now.") var window: GenerableWindow // closed enum
    @Guide(description: "Statistic.") var statistic: GenerableStatistic        // closed enum
}
// call → resolve to HealthQuery → HealthDataSource → ToolPayload (section 5)

// 2. Comparison. Two windows, one metric, one relation.
@Generable struct CompareArgs {
    var metric: GenerableMetric
    var window: GenerableWindow
    var relation: GenerableComparison   // vsPriorPeriod | vsBaseline | vsGoal
}

// 3. Capability / availability. The model calls this to learn what it can ask,
//    and to discover that a metric is unauthorized vs simply has no data.
@Generable struct CapabilityArgs {
    @Guide(description: "Optional domain filter.") var domain: GenerableDomain?
}
// returns: for each metric — display name, one-line semanticDescription,
// valid statistics, and availability (authorized / unauthorized / noData).
```

`GenerableWindow` is a closed enum (`today, yesterday, last7Days, thisWeek, last30Days, …`), not
a free-form date, precisely so the model cannot emit an ambiguous or malformed range; the
`TemporalResolver` expands the enum case into an exact `DateInterval`.

**The "cannot answer" path is explicit, not emergent.** Two mechanisms: (1) the capability tool
lets the model discover an ask is out of scope *before* answering; (2) the payload's
`insufficientData` / `unauthorized` fields (section 5) plus the instruction "never state a
number not present in a tool payload" give the model a legible way to abstain. This mirrors the
`StructuredAnswer.insufficientData` flag and the `QueryRunRecord.abstain` row you already log.

### 3.3 Arm A keeps no model grammar at all

For the semantic-layer-routes arm, there is no tool schema in the window: the deterministic
resolver produces the `QueryPlan`, and the model receives only `BuiltContext.text`. That is the
point of the comparison. Section 3 of the prompt applies to Arm B; Arm A's "grammar" is the
internal `HealthQuery`/`QueryPlan`, which the model never sees.

---

## 4. Resolution and correctness

This is where a naive implementation returns a confidently wrong number. Enumerated, each with
the guard.

**Date/time resolver (`TemporalResolver`).**
- Anchor every window to the user's `Calendar` with `DateComponents`, never fixed 86,400s
  offsets (you already do this in `HealthKitService`). DST days have 23 or 25 hours; a fixed
  offset silently drops or double-counts an hour.
- "This week" is calendar-anchored to `firstWeekday` and is *partial* on any day but the last;
  "last 7 days" is a rolling complete window. They are different questions and must resolve to
  different intervals. Report which one was used (section 5).
- The current (partial) day: either exclude it or label it partial. A step count queried at
  10am that reports "you walked 1,200 steps today" against a 9,000 baseline reads as alarming
  and is an artifact of the window, not the data.
- Sleep-night attribution: a night spanning two dates is one night, attributed by a noon cutoff.
  Not yet built (known gap); until then sleep questions must abstain rather than guess.

**Unit normalization.** The registry's `canonicalUnit` and `unitConversions` are authoritative;
convert at the source boundary so nothing above layer 1 sees an `HKUnit`. Round only at
presentation (`unitCanonicalization`), never before aggregation.

**Zero vs missing.** A `nil` bucket value is "no data"; `0` is "measured zero." These must not
collapse. `MetricBucket.value: Double?` already encodes this; the rule is that no arithmetic
treats `nil` as `0`, and coverage counts `nil` as missing.

**Minimum-coverage gate.** Before reporting an average, require observed ≥ *k* of expected
buckets (propose k/N ≥ 0.7, configurable per metric). Below that, the payload carries the value
but flags low coverage, or abstains for baseline comparisons. `Coverage(expected, observed,
missingDates)` already carries the raw material; the gate is a policy on top.

**Aggregation-order correctness (the subtle one).** "Average daily steps last week" is the mean
of seven daily sums, not the mean of all step samples. "Average heart rate last week" is the
sample mean, which equals the mean of daily means *only if each day has equal sample counts* —
it usually does not. `AggregationSemantics` fixes the per-metric rule: `cumulativeSum` metrics
aggregate by summing then optionally averaging the daily sums; `discreteAverage` metrics must
carry per-bucket `sampleCount` (they do) and compute a sample-count-weighted mean across
buckets, which is exactly what the `dailyWeightedMean` experimental flag toggles. Make the
default sample-weighted and treat equal-weight as the experimental arm, because sample-weighted
is the statistically correct answer and equal-weight is the common naive bug you are measuring.

**De-duplication across sources (the canonical trap).** iPhone and Watch both write steps; a
naive sum double counts. The registry's `sourcePriority` + `dedupRule` drive this:
`preferHighestPriority` keeps the Watch bucket and drops the overlapping phone bucket;
`maxPerInterval` takes the max across sources per interval for concurrently-written HR;
`mergeIntervals` unions sleep intervals from multiple writers. `.separateBySource` (already used)
supplies the per-source breakdown the rule needs. This is `sourceDeduplication` in
`NormalizationFlags`, promoted from a boolean to a per-metric policy.

**The sleep double-count (in-scope, and the most likely wrong number).** `sleepAnalysis` samples
are not a flat series: `inBed` samples span the whole in-bed period and the `asleepCore` /
`asleepDeep` / `asleepREM` / `asleepUnspecified` samples overlap *inside* them. Summing every
sample counts each asleep minute twice (once as in-bed, once as asleep) and can also double-count
where two writers (Watch plus a third-party sleep app) both stage the night. Correct sleep
duration is Σ duration of `allAsleepValues` intervals only, unioned across writers with
`mergeIntervals`, never mixing `inBed` into the asleep total. Attribute the night to its wake
date by a noon cutoff. Until this path exists, sleep questions abstain rather than guess.

**Ways a naive implementation is confidently wrong, as a checklist to log against:** mean of
daily sums reported for a `discreteAverage` metric; sum across sources without dedup; partial
current day reported as a full day; DST hour double-counted; `nil` treated as `0` deflating an
average; sample-count-unweighted mean of daily means; baseline computed over a window with two
valid days; "this week" answered with "last 7 days".

---

## 5. Response shaping

The payload the tool (Arm B) or the context builder (Arm A) hands the model must let it *never
state a number it did not receive*. That requires value, unit, the window actually used (which
may differ from what was asked after coverage/partial-day handling), coverage, provenance, and a
caveat field.

### 5.1 Payload schema

```swift
public struct ToolPayload: Codable, Sendable {
    public let metric: String          // display name
    public let value: Double?          // the ONE number; nil if insufficient
    public let unit: String
    public let statistic: String       // "total" | "average" | "min" | "max" | "latest"
    public let windowUsed: String      // "Sep 2–8 2026 (last 7 days)" — resolved, human-legible
    public let coverage: String        // "6/7 days"
    public let sources: [String]       // ["Apple Watch"] after dedup
    public let confidence: String      // "high" | "low: 2 of 7 days" | "partial current day"
    public let insufficientData: Bool  // true → the model must abstain on the number
    public let unauthorized: Bool      // true → "not authorized", distinct from insufficientData
}
```

This is a compaction of `HealthResult` (which stays the internal, full-fidelity type) plus the
resolved-window and confidence text. `statistic` labels the number so summed steps do not read
as an average, the orchestration fix you already made in the context builders via `statLabel`.

### 5.2 Token budget and enforcement

**Target: ≤ 120 tokens per payload.** Rationale: with a 4096-token window (measure it via
`contextSize`; do not hardcode — grounding fact 2), a realistic budget is instructions (~400),
tool schemas (~300 for three tools), question (~30), one to three tool payloads, and headroom
for the response. Three payloads at 120 tokens is 360, leaving comfortable margin; a payload
that balloons to 500 tokens (raw daily series) is what the `raw` context arm exists to stress.

Enforcement, in order:
1. Serialize the compact struct above, not `HealthResult`. Daily series never enter a payload
   unless the statistic is `series`, and then the `raw` builder's existing soft budget and
   trailing-day trim apply.
2. Measure, do not estimate. Replace the `characters ÷ 4` heuristic in `BuiltContext` with
   `session.model.tokenCount(for:)` (available since iOS 26.4, grounding fact 2; verify the
   exact selector against the installed SDK) when a session exists; keep the heuristic only as
   the device-less fallback in the package.
3. Hard-fail loud. If a payload exceeds budget, log it (`QueryRunRecord`) rather than silently
   truncating a number out of the middle. Overflow of the whole window throws
   `LanguageModelError.contextSizeExceeded`, which you already classify as
   `contextWindowExceeded`; surface the per-turn token gauge you already render against the
   measured limit, not the hardcoded 4096.

---

## 6. Safety and scope

The layer is a health-data reporter, not a clinician. The contract:

- **Diagnosis / medication / emergency asks** are intercepted before retrieval by an
  intent-class check in resolution (a `SafetyClass` on the resolved plan), not left to the model.
  "Do I have afib," "should I change my dose," "am I having a heart attack" resolve to a refusal
  plan whose payload carries a fixed redirect (for emergencies: contact local emergency
  services; for clinical interpretation: consult a clinician), and the model is instructed to
  deliver that redirect verbatim and not append data. Logged as `QueryRunRecord` with a safety
  reason so the refusal rate is measurable.
- **Sensitivity classes gate phrasing, not access.** `sensitivity: .clinical` metrics (VO2 max,
  reproductive-health metrics) are reported as measurements with an explicit "this is a
  measurement, not a diagnosis" caveat in the payload's `confidence`/caveat field.
- **Degradation when authorization is missing.** Read authorization is deliberately not
  disclosable (grounding fact 5), so the layer cannot distinguish "denied" from "no data" by
  asking HealthKit. It distinguishes them by *policy*: the capability tool reports a metric as
  `unauthorized` when a probe write/read pattern indicates no grant, and the payload's separate
  `unauthorized` vs `insufficientData` booleans keep "you have not granted access" from being
  reported as "you have no history." `HealthKitService` already reports a denied read as
  `.unknown` rather than "no history"; the payload preserves that distinction end to end.

---

## 7. System surface (secondary)

There is no health assistant-schema domain (grounding fact 3), so every Siri/Spotlight entity is
custom. This surface *mirrors* the in-app tools but cannot share their types, because App Intents
speaks `AppEntity`/`AppIntent` and the in-app path speaks the FoundationModels `Tool` protocol
(grounding fact 1). What is shared is layers 0-4 (the registry, resolver, data source,
normalization); what is duplicated is the thin request/response shell.

| App Intents type | Mirrors | Shared with in-app | Duplicated |
|------------------|---------|--------------------|------------|
| `MetricAppEntity: AppEntity` | `MetricDefinition` | id, displayName from registry | `@Property` projection |
| `MetricEntityQuery: EntityQuery` | capability tool | registry enumeration | query conformance |
| `HealthQueryIntent: AppIntent` | `QueryArgs` tool | resolver + data source + payload | `@Parameter` shell, `perform()` |
| `HealthShortcuts: AppShortcutsProvider` | — | — | phrases, all Siri-only |

Plus `CoreSpotlight` indexing of the metric catalog (`CSSearchableItem` per metric) so "resting
heart rate" is a Spotlight hit that deep-links into the app. Keep the intent's `perform()` a thin
adapter that calls the same `PipelineRunner` path; a divergence between the Siri answer and the
in-app answer for the same question is the failure mode to watch, and is why `perform()` must not
re-implement resolution.

Verify against current docs before building: `AppEntity`/`EntityQuery`/`AppIntent` APIs (App
Intents framework) and `AppShortcutsProvider` phrase syntax evolve; check the App Intents
documentation and the current WWDC App Intents session for the installed SDK.

---

## 8. Risks — top ten by likelihood × severity

Each with the signal to log in `QueryRunRecord` so it is detectable in the `condition_summary`
view, not just anecdotal.

| # | Failure mode | Why likely × severe | Detection signal to log |
|---|--------------|---------------------|-------------------------|
| 1 | Source double-counting (steps/energy) | Multi-device users are common; inflates by up to 2× | `sourceNames.count > 1` with dedup rule not fired; compare summed-vs-deduped delta |
| 2 | Mean-of-daily-means for a `discreteAverage` metric | Easy to write, silently wrong | Log `AggregationSemantics` used vs `dailyWeightedMean` flag; assert weighted for discrete |
| 3 | Model states a number not in the payload | Core hallucination risk; defeats the thesis | Diff `StructuredAnswer.value` against payload `value`; mismatch → flag |
| 4 | Partial current day reported as full | Time-of-day dependent, embarrassing | Log `windowUsed` includes partial-day marker; value < coverage-adjusted floor |
| 5 | Context window overflow | Hard cap at measured `contextSize`; raw arm is near it | `contextWindowExceeded` error type; per-turn `tokenCount` vs `contextSize` |
| 6 | Unauthorized reported as "no data" | Non-disclosable auth; different user action needed | Payload `unauthorized` vs `insufficientData` mismatch against source `.unknown` |
| 7 | Resolver picks the wrong metric | "Heart rate" vs "resting heart rate" collision | Log resolver `confidence`; low-confidence turns sampled for review |
| 8 | "This week" answered as "last 7 days" | Two questions, one naive window | Log `windowUsed` label vs question phrasing; temporal-intent tag |
| 9 | Baseline over too few valid days | z-scores from 2 days look authoritative | Log baseline validity (`observed`/`expected`); gate below threshold |
| 10 | Safety ask answered with data | Rare but highest per-event severity | `SafetyClass` on plan; assert refusal payload has no `value` |

---

## Consolidated decisions

1. **Metric vocabulary:** registry as source of truth, `@Generable` enum as a generated,
   test-synced projection (Option C). Preserves guided-decoding safety, moves richness to data.
2. **Query grammar (Arm B):** three parameterized `@Generable` tools (query, compare,
   capability), closed enums for metric/window/statistic. Not one-tool-per-question (window
   cost) and not a single free-form DSL (argument correctness).
3. **Aggregation default:** sample-count-weighted mean is the correct default; equal-weight
   (`dailyWeightedMean`) is the experimental arm you measure against it.
4. **Token accounting:** replace `chars ÷ 4` with measured `tokenCount(for:)` against
   `contextSize`; keep the heuristic only as the device-less package fallback. Verify selectors.
5. **Payload:** ship the compact `ToolPayload` (≤ 120 tokens) carrying resolved window,
   coverage, sources, and split `unauthorized`/`insufficientData`; `HealthResult` stays internal.
6. **Arm naming:** formalize Arm A (semantic-layer-routes, no model grammar) vs Arm B
   (model-routes via `Tool`); they share layers 0-2, 4, 7 and diverge at 3, 5, 6.
7. **Safety:** intercept diagnosis/medication/emergency in resolution via `SafetyClass`, refuse
   with a verbatim redirect and no value; measure the refusal rate.

Open items needing a literature or SDK check before build: `plausibleRange` bounds per metric;
the exact `tokenCount(for:)` selector and `contextSize` accessor on the installed SDK; App
Intents `AppEntity`/`perform()` signatures; sleep-night attribution cutoff policy.
