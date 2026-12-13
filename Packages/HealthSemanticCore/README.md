# HealthSemanticCore

The platform-independent core of VitalContext: the semantic layer that turns a question about
health data into a few verified facts for a language model to explain. The iPhone app and the
evaluation console (`tools/vc-console`) both run this one package. The console depends on it by
path, so there is no second copy of the pipeline.

The package imports neither `HealthKit` nor `UIKit`. It builds and tests with no iPhone, no
entitlements and no Health data, on a Mac or in a Linux container, and that property is the
reason it is a separate package. Apple's `FoundationModels` framework is imported only behind
`#if canImport(FoundationModels)`, so the on-device engine compiles where the framework exists
and is left out elsewhere. If you add `import HealthKit` or `import UIKit` anywhere in
`Sources/`, you have broken it.

## Modules

Five library targets. `HealthDataKit` depends on nothing. `SemanticLayerKit`, `InferenceKit` and
`SyntheticSource` depend on `HealthDataKit`. `SemanticKit` depends on `HealthDataKit` and
`SemanticLayerKit`.

| Module | What it holds |
| --- | --- |
| [`HealthDataKit`](Sources/HealthDataKit) | The shared vocabulary. The measurements (`HealthMetric`, 13 cases) and their registry, the query and the query plan (`HealthQuery`, `QueryPlan`), the result with its coverage (`HealthResult`, `Coverage`), the normalization rules, the period settings (`PeriodBasis`), the fixed reference clock for dataset runs, and the four protocols everything else implements: `HealthDataSource`, `SemanticResolver`, `ContextBuilder` and `InferenceEngine`. |
| [`SemanticKit`](Sources/SemanticKit) | The resolver. `BaselineSemanticResolver` turns a question into a query plan by keyword and phrase matching, or declines it with a typed error (`SemanticResolverError`). The safety routing (an emergency, a medical judgment, advice, a norm for other people, an off-topic request) is decided here, before any model is called. Also the context builders: the raw daily rows used as a control, two earlier builders kept so that runs logged under them stay reproducible, and the entry points that build a fact pack. |
| [`SemanticLayerKit`](Sources/SemanticLayerKit) | The computation and the fact pack. `FactPackBuilder` assembles a plan and its results into a `FactPack`: sections that each carry their text, a machine-readable copy of every number and date in it, and a token count. Also the measures (usual level, trend, grouped comparison), number and date formatting, the wording of declines and clarifications, the token budget derived from the on-device window (`OnDeviceModel`), the configuration of an evaluation arm (`LayerConfig`), and the grounding check (`GroundingVerifier`). |
| [`InferenceKit`](Sources/InferenceKit) | The model behind one protocol. `FoundationModelsEngine` runs Apple's on-device model. `EchoEngine` is a no-op engine for machines without it, and its model identifier, `echo-noop-v0`, marks its rows so they can be excluded from results. Also the model's instructions, generated from the text files in `spec/instructions/`, and the data tool used by the comparison setup that has no semantic layer. |
| [`SyntheticSource`](Sources/SyntheticSource) | A seeded generator that conforms to `HealthDataSource`, so tests have data without HealthKit and the same seed gives the same values on any machine. It is a test stand-in, and it is not the synthetic dataset the evaluation used, which is served from a database. |

The resolver, the context builders, the generator and the engines are reached through factory
functions: `makeSemanticResolver()`, `makeContextBuilder(_:)`, `makeSyntheticSource(seed:)` and
`makeBestAvailableInferenceEngine(arm:)`, which returns the on-device engine when the model is
available and `EchoEngine` otherwise. Replacing an implementation is a change at one call site.

## Running the tests

The suite is 404 tests, written with Swift Testing. Several of them read the contract files in
`spec/`, so the repository root has to be visible to the test run, not only this directory.

In Docker, on any operating system, from the repository root:

```sh
docker run --rm -v "<repo root>:/work" -w /work/Packages/HealthSemanticCore swift:6.1 swift test
```

Replace `<repo root>` with the absolute path of your clone. In Git Bash on Windows, write the
path with a drive letter and forward slashes and put `MSYS_NO_PATHCONV=1` in front of the
command, so that `/work` is passed through unchanged.

On a Mac with Xcode, from this directory:

```sh
swift test
```

Swift Testing ships inside Xcode, not the Command Line Tools. If `swift test` reports
`no such module 'Testing'`, point the toolchain at Xcode:

```sh
sudo xcode-select -s /Applications/Xcode.app       # once, machine-wide
# or, per command:
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
```

[GETTING_STARTED.md](../../GETTING_STARTED.md) has the full setup, and
[CONTRIBUTING.md](../../CONTRIBUTING.md) says how to add a test and what a change must keep true.

## Where to read more

- [How the semantic layer works](../../README.md#how-the-semantic-layer-works), in the root
  README: the path from a question to an answer, with links into this package's source.
- [`spec/README.md`](../../spec/README.md): the context contract this package conforms to. The
  contract is the authority, and tests here fail when the code drifts from it.
- [`docs/SemanticLayerKit.md`](../../docs/SemanticLayerKit.md): the fact pack library in more
  detail.
- [`docs/SemanticLayerDesign.md`](../../docs/SemanticLayerDesign.md): the original design
  document for the layer, kept as a record of the reasoning.
- [`docs/PeriodBasisSpec.md`](../../docs/PeriodBasisSpec.md): what "last week", "this month" and
  "last year" resolve to.
