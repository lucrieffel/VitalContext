# HealthSemanticCore

Platform-independent core for VitalContext. It builds and tests on any Mac with **no
iPhone, no entitlements, and no HealthKit**. That property is the reason this package exists:
three teammates who cannot run the iOS app still write and test code against these contracts.

If you add `import HealthKit` or `import UIKit` anywhere in `Sources/`, you have broken it.

## Modules

| Module            | Role                                                          |
| ----------------- | ------------------------------------------------------------- |
| `HealthDataKit`   | Domain types and the four protocols. Depends on nothing.      |
| `SemanticKit`     | Question → `QueryPlan` → rendered model context.              |
| `SyntheticSource` | Deterministic, seeded stand-in for HealthKit.                 |
| `InferenceKit`    | Foundation Models behind a protocol (`EchoEngine` for now).   |

## Placeholders and owners

Each is a deliberately simple baseline, reached through a factory so the swap is one line.

| File / factory                                   | Owner                          | Replaced in |
| ------------------------------------------------ | ------------------------------ | ----------- |
| `BaselineSemanticResolver` / `makeSemanticResolver()` | semantic-resolver teammate | Phase 5     |
| `ContextBuilders` / `makeContextBuilder(_:)`     | context-engineering teammate   | Phase 5     |
| `SyntheticSource` / `makeSyntheticSource(seed:)` | synthetic-data teammate        | ongoing     |
| `EchoEngine` / `makeInferenceEngine()`           | iOS owner (Foundation Models)  | Phase 4     |

## Running tests

Swift Testing ships inside **Xcode**, not the Command Line Tools. If `swift test` reports
`no such module 'Testing'`, point the toolchain at Xcode:

```sh
sudo xcode-select -s /Applications/Xcode.app       # once, machine-wide
# or, per command:
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test
```
