# Period basis: what "last week", "this month" and "last year" mean

This is the specification of how VitalContext reads a phrase that names a calendar unit. The
semantic layer and the console (`tools/vc-console`) have implemented it since 2026-10-30. The
iPhone app resolves periods with the defaults described here, because it builds its resolver
with `makeSemanticResolver()`, but it has no control for changing them and does not record them
with a run. Section 7 says what the app still needs.

Everything below is implemented and tested in
`Packages/HealthSemanticCore/Tests/HealthSemanticCoreTests/PeriodBasisTests.swift` (24 tests).
The dates in this document are that suite's actual expectations, not illustrations.

Ids such as `R01` and `CTX-43` label rules in the context contract. `R01` to `R29` are the rules
of the dataset's oracle, which computed the benchmark's expected figures, and the last section
of [`spec/README.md`](../spec/README.md) says which file defines each family. Ids such as
`SET-06-Q2` name cases in the development benchmark under `tools/vc-console/benchmark/`.

---

## 1. The problem

A question that names a calendar unit without a number has two readings, and the difference is
not small. Asked on **Sunday 20 September 2026** (the dataset's reference day):

| | "last week" |
|---|---|
| calendar week, Monday first | 7–13 September |
| calendar week, Sunday first | 13–19 September |
| the 7 days ending today | 14–20 September |

Those are three different weeks. Before this change the layer always used the third, and the
reason it went unnoticed for two rounds of evaluation is visible above: the reference day is a **Sunday**, so
the seven days ending on it happen to be a Monday-to-Sunday week. On any other reference day —
every real device run, every day of the week a person actually asks — it answered about a week
that had not finished.

"Last month" was worse, because it never coincided: on 20 September it meant **22 August to 20
September**, two thirds of one month and two thirds of another, reported as "last month".

The contract always said otherwise. `context_routing_rules.json` → `reference_clock`: *"'last
week' and 'last month' are the calendar week and month before the current one (R01, R03)"*, and
R01 makes weeks Monday-first. This is the half of the contract's reference-clock rule (CTX-30)
that had never been implemented.

## 2. The rule

**A phrase that names a calendar unit and no number is a calendar unit. A phrase with a number,
or beginning "past", is a span.**

| shape | example | resolves to | the setting applies |
|---|---|---|---|
| `last <unit>` | "last week" | the previous whole unit | **yes** |
| `this <unit>` | "this month" | the current unit so far (partial) | **yes** |
| `past <unit>` | "the past week" | a span back from the reference day | no |
| `<n> <unit>` | "the last 28 days", "six months" | a counted span | no |
| `<unit> or so` | "the last month or so" | a counted span | no |
| named month | "in August", "in October of 2026" | that whole calendar month | no |
| month part | "late July and early August" | the days the contract's month-part rule gives (CTX-43) | no |
| absolute dates | "July 28–August 17" | as given | no |

Two of those rows are judgement calls worth disagreeing with on the record:

- **"past" means a span.** "Over the past week" is the last seven days; "last week" is the week
  that ended. This is ordinary English and it is the same line the contract draws between R04
  ("the last N days") and R01 ("last week"). If the team wants "past week" to follow the setting
  too, it is a two-line change — move the phrase from `relativePeriods` into
  `calendarUnitPhrases`.
- **a counted phrase stays counted,** because the benchmark's answer keys pin it. SET-06-Q2 scores "six
  months" as **182 days**, not six calendar months, and SET-01-Q1 scores "the last 28 days" as
  28 days. If the setting reached those, every key would stop matching.

## 3. The settings

Three independent settings, one per unit. **The default is the calendar, and every evaluation
run uses the default.**

### Weeks — `PeriodBasis.Week`

| value | meaning |
|---|---|
| `calendar-mon` | **Default.** Monday to Sunday. Rule R01, and what the oracle and the answer keys use. |
| `calendar-sun` | Sunday to Saturday. The US convention, and the iOS default in some locales. |
| `rolling-7` | The 7 days ending on the reference day. Not a calendar week. Reproduces pre-2026-10-30 behaviour. |

### Months — `PeriodBasis.Month`

| value | meaning |
|---|---|
| `calendar` | **Default.** The 1st to the last day of the month. |
| `rolling-4-weeks` | The 28 days ending on the reference day. |
| `rolling-30` | The 30 days ending on the reference day. Reproduces pre-2026-10-30 behaviour. |

### Years — `PeriodBasis.Year`

| value | meaning |
|---|---|
| `calendar` | **Default.** 1 January to 31 December. |
| `rolling-52-weeks` | The 364 days ending on the reference day (52 whole weeks). |
| `rolling-365` | The 365 days ending on the reference day. |

`calendar-sun` is deliberately the same choice as the contract's setting `week_start`
(`reference_clock.week_start`: *"A user setting, Monday or Sunday; Monday by default… Evaluation
runs always use Monday"*). `PeriodBasis.Week` is that setting plus the non-calendar option;
`week_start: monday` ≡ `calendar-mon`, `week_start: sunday` ≡ `calendar-sun`. They should not
become two separate settings.

## 4. Worked examples

Reference day **Sunday 20 September 2026**, zone America/Los_Angeles. Windows are shown with an
**inclusive** last day, as the answer keys state them.

### Defaults

| question | window | days | partial |
|---|---|---|---|
| "…last week?" | 2026-09-07 → 2026-09-13 | 7 | no |
| "…this week?" | 2026-09-14 → 2026-09-20 | 7 | no (ends on the reference day) |
| "…last month?" | 2026-08-01 → 2026-08-31 | 31 | no |
| "…this month?" | 2026-09-01 → 2026-09-20 | 20 | **yes** |
| "…last year?" | 2025-01-01 → 2025-12-31 | 365 | no |
| "…this year?" | 2026-01-01 → 2026-09-20 | 263 | **yes** |

### Non-default options

| question | setting | window | days |
|---|---|---|---|
| "…this week?" | `calendar-sun` | 2026-09-20 → 2026-09-20 | 1 |
| "…last week?" | `calendar-sun` | 2026-09-13 → 2026-09-19 | 7 |
| "…last week?" | `rolling-7` | 2026-09-14 → 2026-09-20 | 7 |
| "…last month?" | `rolling-4-weeks` | 2026-08-24 → 2026-09-20 | 28 |
| "…last month?" | `rolling-30` | 2026-08-22 → 2026-09-20 | 30 |
| "…last year?" | `rolling-52-weeks` | 2025-09-22 → 2026-09-20 | 364 |
| "…last year?" | `rolling-365` | 2025-09-21 → 2026-09-20 | 365 |

Note the first row. Under Sunday-first weeks, "this week" asked on a Sunday is **one day**. That
is correct, and it is the clearest argument for `calendar-mon` being the default.

### Unchanged by any setting

| question | window | why |
|---|---|---|
| "…over the last 28 days?" | 2026-08-24 → 2026-09-20 | counted span (SET-01-Q1) |
| "…six-month baseline?" | 2026-03-23 → 2026-09-20 | counted span, 182 days (SET-06-Q2) |
| "…the last three months?" | 2026-06-23 → 2026-09-20 | counted span, 90 days |
| "…over the past week?" | 2026-09-14 → 2026-09-20 | "past" is a span |
| "…in the last month or so?" | 2026-08-22 → 2026-09-20 | an approximation is not a unit |
| "…in August?" | 2026-08-01 → 2026-08-31 | a named month is already calendar (SET-05-Q1) |
| "…late July and early August?" | 2026-07-16 → 2026-08-14 | a month part (CTX-43) |

## 5. Two defects this fixed on the way

**A named month with an explicit year read the wrong year.** The bare-month path looked only
backwards for the most recent occurrence, so asked on 20 September 2026:

- "in September **of 2025**" resolved to September **2026** — 1 September 2026 is on or before
  the reference day, so "most recent September" found it first.
- "in October **of 2026**" resolved to October **2025**.

A window with the right name and the wrong twelve months. An explicit year is now honoured, with
or without "of", and the label carries it ("September 2025"). A bare month with no year still
means the most recent one, which is what SET-05-Q1 is scored on. A stated year in the future
returns that window and the pack reports no data for it, rather than quietly answering about a
year earlier — the same choice the existing code makes for a month that has not finished.

**"Last year" used to abstain.** It was deliberately kept out of the phrase table because it
means the calendar year, which the resolver could not express, and because as a substring it
swallowed any question that merely mentioned it — "the first quarter of last year" became the
trailing year. It is expressible now, so it is read, and the swallowing is handled by a guard
instead: a question naming a part of a year ("quarter", "half") still abstains rather than being
answered with the whole year.

## 6. Partial periods

"This month" on the 20th covers twenty days. The figure is right for the days it covers; what
would be wrong is letting a fifth of a month read as a month. So a current-unit window is marked
partial and the pack says so, in the contract's words (R02, guard `partialPeriod`):

> This month is still in progress, so its figures cover only the days so far.

Only a `this <unit>` phrase under a calendar basis can be partial. A trailing window always ends
on the reference day, and a previous whole unit has finished by definition. "This week" asked on
a Sunday under Monday-first weeks is **not** partial, because it ends on the reference day — the
flag is computed from the dates, not from the word "this".

## 7. What the app needs

The app already resolves with `PeriodBasis.evaluation`, because that is what
`makeSemanticResolver()` defaults to. What it lacks is a setting, a record of the setting with
each run, and tests that pin the wiring. This section describes all three.

### API

`PeriodBasis` lives in **`HealthDataKit`**, so the app already links it.

```swift
let basis = PeriodBasis(week: .calendarMondayFirst, month: .calendar, year: .calendar)
// or simply PeriodBasis.evaluation, which is the same thing

let resolver = makeSemanticResolver(periodBasis: basis)
// or BaselineSemanticResolver(calendar: ReferenceClock.calendar, periodBasis: basis)
```

`PipelineRunner.swift` constructs its resolver through `makeSemanticResolver()`. Passing the
basis is **one argument** at that call site; everything downstream already carries it.

Useful members:

| member | use |
|---|---|
| `PeriodBasis.evaluation` | the default; the value every evaluation run uses |
| `.isEvaluationDefault` | whether this run is comparable with the answer keys |
| `.summary` | one line for a settings row or a log: `weeks calendar-mon · months calendar · years calendar` |
| `.firstWeekday` | 2 for Monday, 1 for Sunday, `nil` when weeks are not calendar weeks |
| `.calendar(basedOn:)` | the reference calendar with the week boundary moved and **the zone left alone** |

It is `Codable`, `Sendable` and `Equatable`, so it can go straight into `UserData` and into a
run record.

### Settings UI

Three pickers, in a "Periods" section. Suggested labels, which match the console's wording so a
bug report means the same thing in both:

- **A week is** — Monday–Sunday *(default)* / Sunday–Saturday / The last 7 days
- **A month is** — Calendar month *(default)* / The last 4 weeks / The last 30 days
- **A year is** — Calendar year *(default)* / The last 52 weeks / The last 365 days

Worth considering: a footnote reading *"Changing these changes what
'last week' means, so answers before and after are not comparable."* The console prints that
warning when the setting leaves the default, and refuses to push such a run to Supabase.

### Storing it with a run

`QueryRunRecord` should carry the basis, for the same reason the console's results file does: two
runs that differ only here asked different questions, and nothing in the figures shows it. The
console writes this into its run header:

```json
"period_basis": {
  "week": "calendar-mon",
  "month": "calendar",
  "year": "calendar",
  "evaluation_default": true
}
```

`evaluation_default` is stored rather than derived, so that changing the default later does not
silently re-label old runs.

**`query_runs` has no column for this yet.** That is a database change, and it is open work:
see "Record the two run settings that change answers" under
[What to go after](../CONTRIBUTING.md#what-to-go-after) in the contributor guide. Until it
exists, an app run and a console run can both record the basis
locally but neither can push it, so a mixed-basis comparison would not be visible in
`v_benchmark_results`. One nullable `jsonb` or three nullable `text` columns would close it.

### Default on device

**Use `PeriodBasis.evaluation` — do not read the device's locale.** `Calendar.current.firstWeekday`
is 1 (Sunday) in `en_US`, so a device that followed the locale would answer "last week" about a
different week from the console and from the answer keys, with nothing in the UI saying so. The
locale is the right default for a calendar app and the wrong one for a benchmark.

### Test checklist

The app's own tests only need the handful that prove the wiring, since the arithmetic is covered
in the package:

1. `"what was my average sleep last week?"` with the reference clock at 2026-09-20 plans
   **2026-09-07 → 2026-09-13**, not 09-14 → 09-20.
2. `"…this month?"` plans 20 days and sets `plan.periodIsPartial == true`.
3. `"…over the last 28 days?"` is unchanged at 28 days with any setting.
4. The resolver the app builds has `periodBasis == .evaluation` unless Settings says otherwise.
5. Changing the setting changes question 1's window and leaves question 3's alone.

## 8. The console, for reference

```text
vc-console --week-basis calendar-sun --month-basis rolling-30 --year-basis rolling-365
```

and interactively:

```text
:weeks  calendar-mon | calendar-sun | rolling-7
:months calendar | rolling-4-weeks | rolling-30
:years  calendar | rolling-52-weeks | rolling-365
```

The banner shows the basis and whether it is the evaluation default. Leaving the default prints a
warning, and `--push` **refuses** a non-default run: its windows are not the ones the answer keys
were computed over, and the figures would look like figures.

## 9. Notes

**DST.** The dataset's zone has a 25-hour day (2025-11-02) and a 23-hour day (2026-03-08). All
boundaries come from `Calendar.dateInterval(of:for:)` in the reference zone and all day counts
from `dateComponents([.day])`, both of which are DST-correct. The rolling options add days with
`date(byAdding: .day)`, not by multiplying 86,400, for the same reason.

**The zone never moves.** Only the week's first day changes with the setting:
`calendar(basedOn:)` copies the calendar it is given rather than building a new one, so the
America/Los_Angeles reference zone survives. There is a test for exactly that, because building
a fresh calendar is the obvious implementation and it silently drops the zone — which is the bug
that used to make every window off by a day in the container.

**Where it lives.** The first six paths are under `Packages/HealthSemanticCore/Sources/`.

| file | what |
|---|---|
| `HealthDataKit/PeriodBasis.swift` | the setting, its options and `calendar(basedOn:)` |
| `SemanticKit/BaselineSemanticResolver+CalendarUnits.swift` | the phrase table and the window builders |
| `SemanticKit/BaselineSemanticResolver+Periods.swift` | `relativePeriods`, now counted spans only |
| `SemanticKit/BaselineSemanticResolver.swift` | `matchWindow` ordering, `Window.isPartial`, the named-month year fix |
| `SemanticLayerKit/Pack/FactPackBuilder.swift` | the partial-period sentence |
| `HealthDataKit/Query.swift` | `QueryPlan.periodIsPartial` |
| `tools/vc-console/Sources/VCConsole/App.swift` | the flags, the three commands, the banner |
| `tools/vc-console/Sources/VCConsole/BenchmarkRunner.swift` | the run header and the push guard |
