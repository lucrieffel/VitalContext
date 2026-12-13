# SemanticLayerKit

The library that builds the **fact pack**: the short, sectioned block of finished facts the
model is given in place of raw data. It is one of the five modules of
[`Packages/HealthSemanticCore`](../Packages/HealthSemanticCore/README.md) and is reached through
a fourth context strategy, `factPack`. Additive: the `raw`, `aggregated` and `semantic`
strategies are unchanged, so every run already logged under them stays reproducible and directly
comparable.

For the whole path from a question to an answer, read
[How the semantic layer works](../README.md#how-the-semantic-layer-works) in the root README
first. This document covers the library's types and the design choices behind them.

## Why

`BuiltContext` is one string with one token estimate. That cannot answer the project's
secondary question, which components justify their token cost, because there are no components
to price.

A `FactPack` is the same information as priced, individually removable sections, always in the
same order:

| Section | What it carries | Can it be switched off? |
|---|---|---|
| `primary` | The headline: the measurement, the period, the figure, and how many days had data | Never |
| `comparison` | The other period's figure, the difference and the direction | Not when the question is a comparison |
| `stratification` | The groups of a grouped comparison | Not when the question is a grouped comparison |
| `coverage` | How much of the period was recorded, when it was not all of it | Yes |
| `baseline` | The person's usual level before the period, and how far the period sits from it | Yes |
| `provenance` | Which kind of device recorded the data | Yes |
| `limitations` | Caution sentences, emitted only when they apply | Yes |

Each section records its own token count. The pack's total is the sum of its sections, and
switching a section off reduces the total by exactly that section's count. Both are asserted by
tests (`tokensSum` and `ablationIsExact` in `SemanticLayerKitTests.swift`). That exactness is
what makes an evaluation setup with one section removed a configuration rather than a code fork.

Each section carries `content` (model-facing, formatted), `values` (a machine-readable mirror of
every number in it) and `dates` (every calendar date it states, as `YYYY-MM-DD`). They must
agree, so grounding verification compares numbers to numbers and dates to dates, and never
parses prose. A figure the pack names and deliberately withholds is stored in `values` as an
explicit null, so "compared and will not say" is distinguishable from "never looked".

## The token budget

Two limits apply to a pack, and they are different things.

The first is the on-device window, which is fixed.
[`OnDeviceModel.swift`](../Packages/HealthSemanticCore/Sources/SemanticLayerKit/Config/OnDeviceModel.swift)
derives what is left of it for a pack:

| | Tokens |
|---|---|
| The on-device model's whole session (`contextWindowTokens`) | 4,096 |
| Reserved for the instructions (`reservedForInstructions`) | 2,742 |
| Reserved for the question (`reservedForQuestion`) | 80 |
| Reserved for the answer (`reservedForOutput`) | 250 |
| **The most a fact pack can occupy** (`maximumContextTokens`) | **1,024** |

The instruction figure is the measured length of the contract's fact-pack instructions, and the
test `theInstructionReserveMatchesTheRealText` fails if the two drift apart. An early version of
this library reserved 120 tokens for a short instruction string, which left 3,646 for a pack.
That figure is out of date wherever it still appears.

The second is the budget a pack is built to, `LayerConfig.tokenBudget`, which is a policy.
`PackIntent` carries the contract's ceilings: 300 tokens for a single measurement or a
data-quality question, 350 for a grouped comparison, 120 for a clarifying reply and 80 for a
decline. A caller can override the budget with `tokenBudgetOverride`, and the console always
does, with a flat default of 1,200 (`OnDeviceModel.defaultContextBudget`). When a pack is over
its budget, optional sections are dropped in a fixed order; a section the question cannot be
answered without is never dropped.

A pack can sit inside its budget and still not fit the window, so both are reported:
`FactPack.fitsOnDeviceWindow` checks the pack against the 1,024, and the console's inspector
prints each section's count, the total against the budget, and a line such as
`fits (1024 usable of 4096)`.

All counts are estimates, characters divided by four (`HeuristicTokenCounter`). Each pack records
which counter produced its numbers, and counts from different counters must not be mixed in one
analysis.

## Using it

```swift
// The default configuration, through the existing factory:
let context = makeContextBuilder(.factPack).build(plan: plan, primary: result, comparison: nil)

// Switching individual sections off:
let config = LayerConfig(representation: .full, includeBaselines: false)
let pack = FactPackBuilder(config: config).build(plan: plan, primary: result, comparison: nil)
pack.totalTokens          // priced
pack.allValues            // every number emitted, for grounding
pack.fitsOnDeviceWindow   // against OnDeviceModel.maximumContextTokens
```

`FactPackBuilder.build` also accepts the second measurement of a grouped comparison (`grouping`),
the set of measurements for a question about a cause (`measurements`) and the 28-day window
before the period (`baseline`). The three-argument `ContextBuilder` protocol cannot carry those,
so the app calls `buildFactPackContext` in `SemanticKit`, and the console calls the builder
directly.

`LayerConfig.hash` is FNV-1a over canonical JSON, deliberately **not** Swift's `hashValue`,
which is seeded per process and would make configurations unjoinable across a sweep.

## Components

| Type | Notes |
|---|---|
| `LayerConfig` | The experimental unit: one evaluation setup is one configuration. `LayerConfig.arm(_:)` returns the four named ones. `A2` gives the model daily rows only. `A3` gives it the primary, comparison, grouping and coverage sections. `A4` is the whole pack. `DEGRADED` is the whole pack without the comparison and baseline evidence and with a lower minimum for a trend. |
| `FactPackBuilder` | Plan + result → sectioned, budgeted pack. Also builds the one-section packs for a decline (`refuse`) and a clarifying reply (`clarify`). `FactPackContextBuilder` wraps it to conform to `ContextBuilder`. |
| `Baseline` | Rolling **median and MAD** (median absolute deviation), not mean and σ. Health distributions are heavy-tailed; a test asserts a 10σ outlier shifts the baseline under 5%. Needs at least 14 recorded days. |
| `Trend` | **Theil–Sen** slope, the median of all pairwise slopes, so one bad day cannot tilt it. Needs at least 5 observations. |
| `Stratification`, `GroupedPeriods` | The grouped comparison: aligns two measurements by day or by week, forms the groups (thirds, or the cut-offs the question names), and reports each group's size, range and figure. |
| `ValueFormatter` | Locale-free and deterministic. Packs contain `6h47m`, never `6.7805`. |
| `RefusalKind` | The wording of each kind of decline, taken from the contract's reference packs. |
| `TemplateRenderer` | A control with no model: a deterministic answer assembled from the pack's values, which isolates what the model adds over assembly. The team's name for this setup was A5. |
| `GroundingVerifier` | Of the numbers and dates the model stated, how many trace to a value the pack emitted? |
| `OnDeviceModel` | The 4,096-token window and what is reserved from it. The app target keeps its own copy, `ModelLimits`, because the package must not depend on the app. |

## Two design notes worth knowing

**Ablation switches must fail, not differ.** With `coverageGating` off, a mean divides by days
*expected* rather than days *observed* — counting a charging day as a zero. It produces a
genuinely wrong number on purpose. A switch that disables a component while preserving correct
behaviour measures nothing.

**Grounding precision comes from the literal as written.** `6h47m` reconstructs to `6.783333`,
but it was stated to the nearest minute. Inferring precision from the reconstructed double
demanded a match to 1e-7 against an unrounded mean and reported correct rounding as invented.
`StatedNumber` carries the tolerance with the value.

## What is built, and what is not

Built:

- **Grouped comparisons.** The plan operation is called `stratifiedCompare` in the code. One
  measurement is reported across groups formed from a second one, in thirds or at the question's
  own cut-offs, by day or by week, or across weekdays against weekends. A night can be paired
  with the day before it.
- **Several measurements over one pair of periods,** for a question about what caused a change
  (`FactPackBuilder+Several.swift`).
- **Decline and clarify packs.** `FactPackBuilder.refuse` and `FactPackBuilder.clarify` build a
  one-section pack with no values and no dates, so a declined question still has a token count
  and a section status.
- **Run logging.** The console writes the configuration hash, the per-section token counts and
  the grounding rate into every row of its results file, and the `query_runs` table has columns
  for them (`backend/migrations/0005_benchmark_runs.sql`). The app's run record does not carry
  those three.
- **On-device runs.** The iPhone app builds its fact pack with this library and hands it to
  Apple's on-device model.

Not built:

- **Three of the contract's operations:** a spread (`distribution`), a streak, and a breakdown by
  recording device (`sourceBreakdown`). The plan has no case for any of them. The last also needs
  per-source values, and `HealthResult` carries source *names* only, which is a data-layer change.
- **The `baseline` section in a running answer.** It is implemented and tested, but neither the
  app nor the console fetches the 28-day window it needs, so no running answer carries it.
- **The `provenance` section.** It is never triggered: a test (`provenanceIsNeverTriggered`)
  records that no pack this build produces includes it.
- **The fields and JSON renderings.** `LayerConfig.rendering` stores the choice, but
  `FactPack.rendered` always joins the sections' prose.
- **The per-question ceilings, applied automatically.** `PackIntent.forOperation` exists to give
  a grouped question the wider ceiling, and only a test calls it.
- **Decline and clarify as plan outcomes.** The resolver signals them by throwing
  `SemanticResolverError`, and each caller converts the error into a pack or a message.
- **Weekday-stratified baselines.** `MetricDefinition` has no flag for it.
- **Grounding enforcement.** `GroundingVerifier.enforce` exists and nothing calls it. Only
  measurement runs, so a number the model invents is counted and not blocked.
- **A real token count.** Every count is the characters-divided-by-four estimate. A counter that
  uses the device's tokenizer would plug in behind the `TokenCounting` protocol.

The open work is described, with where to start, under
[What to go after](../CONTRIBUTING.md#what-to-go-after) in the contributor guide.
