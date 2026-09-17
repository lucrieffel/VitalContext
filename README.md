# VitalContext

A UC Berkeley MIDS (DATASCI 210) capstone. VitalContext answers natural-language questions
about your own HealthKit data using Apple's on-device Foundation Models, and writes a
complete, reproducible experiment row for every question it answers. It is lab equipment for
measuring how much frontier-model accuracy a constrained on-device model can recover through
semantic and context engineering.

## Repository layout

```
VitalContext/
├── backend/migrations/            # Supabase SQL (schema, RLS policies, summary view)
├── Packages/HealthSemanticCore/   # Platform-independent core; builds/tests on any Mac
│   └── Sources/{HealthDataKit, SemanticKit, SyntheticSource, InferenceKit}
├── frontend/                      # Version.xcconfig, Secrets.xcconfig (gitignored)
└── VitalContext/                  # The iOS app (App/ group) + Xcode project
```

## Requirements

- **Xcode 26** (the installed SDK). Do not add packages that target the Xcode 27 beta SDK.
- A **physical iPhone 15 Pro or later** with Apple Intelligence enabled is the source of
  truth for every reported number. The Simulator has an empty HealthKit store, and Foundation
  Models needs Apple silicon with Apple Intelligence — otherwise the app uses `EchoEngine`,
  whose rows are excludable by model identifier.

## Setup

### 1. Supabase credentials (xcconfig)

Credentials are injected through an xcconfig into Info.plist and read from the bundle, never
committed to source.

1. Copy `frontend/Secrets.xcconfig.example` to `frontend/Secrets.xcconfig` (gitignored).
2. Set the values — **host only, no scheme, no quotes** (a `//` in a value starts a comment
   in xcconfig, so `https://…` would truncate):
   ```
   SUPABASE_URL_HOST = your-project-ref.supabase.co
   SUPABASE_ANON_KEY = your-publishable-or-anon-key
   ```
3. In Xcode, add `Secrets.xcconfig` and `Version.xcconfig` to the project, then assign
   **Secrets** as the base configuration for the app target's Debug and Release configs
   (Project ▸ Info ▸ Configurations). `Secrets.xcconfig` already `#include`s `Version.xcconfig`.

If credentials are missing, the app shows a clear message instead of crashing.

### 2. Link the local package

Add `Packages/HealthSemanticCore` to the app target (General ▸ Frameworks, Libraries → + →
Add Local) and link all four libraries: `HealthDataKit`, `SemanticKit`, `SyntheticSource`,
`InferenceKit`.

### 3. Capabilities

Enable **HealthKit** on the app target (Signing & Capabilities). The Info.plist already
declares `NSHealthShareUsageDescription` and `NSHealthUpdateUsageDescription`.

### 4. Backend

Run the SQL in `backend/migrations/` (in order) against a Supabase project — schema, then
RLS policies, then the `condition_summary` view. RLS is owner-only with a `shared` opt-in for
team-wide read; benchmark questions are readable by all authenticated users.

## Testing

```sh
# Swift Testing ships inside Xcode, not the Command Line Tools:
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test \
  --package-path Packages/HealthSemanticCore
```

The package builds and tests with no device, no entitlements, and no HealthKit import.

## Placeholder modules and owners

Each is a deliberately simple baseline reached through a factory, so the swap is one line.

| File / factory                                        | Owner                         | Replaced in |
| ----------------------------------------------------- | ----------------------------- | ----------- |
| `BaselineSemanticResolver` / `makeSemanticResolver()` | semantic-resolver teammate    | ongoing     |
| `ContextBuilders` / `makeContextBuilder(_:)`          | context-engineering teammate  | ongoing     |
| `SyntheticSource` / `makeSyntheticSource(seed:)`      | synthetic-data teammate       | ongoing     |
| `EchoEngine` / `makeInferenceEngine()`                | iOS owner (Foundation Models) | done (Ph 4) |

Benchmark content, ground truth, scoring logic, and results visualization are owned by
teammates and are intentionally not built here.
