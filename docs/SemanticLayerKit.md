# SemanticLayerKit

A fourth context strategy, `factPack`, and the library behind it. Additive: the `raw`,
`aggregated` and `semantic` arms are unchanged, so every run already logged under them stays
reproducible and directly comparable.

## Why

`BuiltContext` is one string with one token estimate. That cannot answer the project's
secondary question — *which components justify their token cost?* — because there are no
components to price.

A `FactPack` is the same information as priced, individually removable sections:

```
primary       30 tok  [protected]    headline value, trend, or daily series
baseline      25 tok  [ablatable]    "normal for this person" + deviation
coverage       8 tok  [ablatable]    observed vs expected days
provenance    14 tok  [ablatable]    sources and normalization rules applied
limitations    – tok  [ablatable]    caveats, emitted only when they apply
──────────────────────────────────
total         77 / 1200             on-device: fits (3646 usable of 4096)
```

Turning `baseline` off reduces the total by exactly 25 — asserted by a test. That exactness is
what makes an ablation arm a configuration rather than a code fork.

Each section carries `content` (model-facing, formatted) and `values` (a machine-readable
mirror). They must agree, so grounding verification compares numbers to numbers and never
parses prose.

## Using it

```swift
// The default arm, through the existing factory:
let context = makeContextBuilder(.factPack).build(plan: plan, primary: result, comparison: nil)

// Ablating individual sections:
let config = LayerConfig(representation: .full, includeBaselines: false)
let pack = FactPackBuilder(config: config).build(plan: plan, primary: result, comparison: nil)
pack.totalTokens          // priced
pack.allValues            // every number emitted, for grounding
pack.fitsOnDeviceWindow   // against ModelLimits.contextWindowTokens
```

`LayerConfig.hash` is FNV-1a over canonical JSON, deliberately **not** Swift's `hashValue`,
which is seeded per process and would make configurations unjoinable across a sweep.

## Components

| Type | Notes |
|---|---|
| `LayerConfig` | The experimental unit. `A2`/`A3`/`A4` arms via `LayerConfig.arm(_:)`. |
| `FactPackBuilder` | Plan + result → sectioned, budgeted pack. Conforms to `ContextBuilder`. |
| `Baseline` | Rolling **median and MAD**, not mean and σ. Health distributions are heavy-tailed; a test asserts a 10σ outlier shifts the baseline under 5%. |
| `Trend` | **Theil–Sen** slope. `ContextBuilders.swift` left trend "to a smarter builder". |
| `ValueFormatter` | Locale-free and deterministic. Packs contain `6h47m`, never `6.7805`. |
| `TemplateRenderer` | The A5 control: a deterministic answer with no model, isolating what the model adds over assembly. |
| `GroundingVerifier` | Of the numbers the model stated, how many trace to an emitted value? |
| `OnDeviceModel` | The 4,096-token window made explicit; mirrors `ModelLimits`. |

## Two design notes worth knowing

**Ablation switches must fail, not differ.** With `coverageGating` off, a mean divides by days
*expected* rather than days *observed* — counting a charging day as a zero. It produces a
genuinely wrong number on purpose. A switch that disables a component while preserving correct
behaviour measures nothing.

**Grounding precision comes from the literal as written.** `6h47m` reconstructs to `6.783333`,
but it was stated to the nearest minute. Inferring precision from the reconstructed double
demanded a match to 1e-7 against an unrounded mean and reported correct rounding as invented.
`StatedNumber` carries the tolerance with the value.

## Not done

- `stratifiedCompare` and `sourceBreakdown`. The latter needs per-source values; `HealthResult`
  carries source *names* only, which is a data-layer change.
- Weekday-stratified baselines — `MetricDefinition` has no flag for it.
- `clarify` / `refuse` as first-class plan outcomes.
- Grounding **enforcement** mode exists but is unused; only measurement mode runs.
- Nothing is logged yet. `query_runs` would need `config_hash`, `grounding_rate` and
  per-section token counts before the ablation can be analysed rather than just observed.
- Validated only against `SyntheticSource` and a cloud model. Real numbers need a device.
